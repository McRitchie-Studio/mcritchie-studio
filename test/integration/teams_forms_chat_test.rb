require "test_helper"
require_relative "../support/forms_chat_fixtures"
require_relative "../support/agent_mailbox_in_process_api"
require Rails.root.join("bin/lib/agent_dispatcher").to_s

# [integration] The forms chat end to end, with nothing live: a JWT-signed
# Teams activity carrying a file at POST /webhooks/teams/messages →
# TeamsIngestJob (the download stubbed) → a form thread → the REAL
# bin/dispatcher loop over the real mailbox API, its Claude a stub that answers
# a plan → the board's code-written reply with numbered questions → her answers
# by webhook → a second plan → the copy filled and "uploaded" to a recording
# Drive client → the reply with the link, posted as an Adaptive Card through a
# stubbed Bot Connector. No request reaches Microsoft, Claude or Google.
class TeamsFormsChatTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TeamsFixtures
  include FormsChatFixtures

  BOT_ENVS = { "TEAMS_BOT_APP_ID" => APP_ID, "TEAMS_BOT_APP_PASSWORD" => "secret-pw", "TEAMS_TENANT_ID" => TENANT }.freeze

  # The dispatcher's command runner: records each command line and prompt, and
  # answers the next queued plan inside the CLI's JSON envelope.
  class PlanRunner
    attr_reader :commands, :prompts, :folders
    attr_accessor :plans

    def initialize
      @commands = []
      @prompts = []
      @folders = []
      @plans = []
    end

    def call(argv, stdin:, timeout:, chdir:)
      @commands << argv
      @prompts << stdin
      @folders << chdir
      [ JSON.generate("type" => "result", "is_error" => false, "result" => @plans.shift, "session_id" => "11111111-2222-4333-8444-555555555555"), 0, "" ]
    end
  end

  setup do
    @bot_env_was = BOT_ENVS.keys.to_h { |key| [ key, ENV[key] ] }
    BOT_ENVS.each { |key, value| ENV[key] = value }
    cache = AgentMessages::TeamsAuth.key_cache
    cache.reset!
    cache.keys = { KID => teams_jwk }
    cache.fetched_at = Time.current
    cache.refetched_at = Time.current
    token = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
    @client = AgentMailbox::Client.new(api: AgentMailboxInProcessApi.new(self, token))
    @out = StringIO.new
    @runner = PlanRunner.new
    @home = Dir.mktmpdir("forms-chat-mailbox")
    @claude_home = Dir.mktmpdir("forms-chat-claude")
    @fetched = []
  end

  teardown do
    @bot_env_was.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    AgentMessages::TeamsAuth.key_cache.reset!
    FileUtils.rm_rf([ @home, @claude_home ])
  end

  def deliver(activity)
    post "/webhooks/teams/messages", params: activity.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{teams_token}" }
    assert_response :ok
    ingest = forms_ingest(calls: @fetched)
    AgentMessages::TeamsIngest.stub(:new, ->(*, **) { ingest }) { perform_enqueued_jobs(only: TeamsIngestJob) }
  end

  def dispatcher
    AgentMailbox::Dispatcher.new(client: @client, souls: %w[alex avi], worker: "disp-forms-1", runner: @runner, channel: "teams",
                                 out: @out, sleeper: ->(_s) { }, idle_wait: 0, busy_wait: 0, version: "test",
                                 mailbox_home: @home, claude_home: @claude_home)
  end

  # Tick the dispatcher until `row` is completed and no run is left.
  def answer!(row)
    disp = dispatcher
    200.times do
      disp.tick
      return row.reload if row.reload.status == "completed" && disp.runs.empty?

      sleep 0.01
    end
    flunk "the dispatcher never completed ##{row.id}; log:\n#{@out.string}"
  end

  # Posts the queued reply through a stubbed Bot Connector; returns the card's text.
  def posted_card(row)
    calls = []
    transport = lambda do |_method, url, _headers, body|
      next [ 200, {}, { access_token: "tok", expires_in: 3600 }.to_json ] if url.include?("login.microsoftonline.com")

      calls << JSON.parse(body)
      [ 201, {}, { id: "reply-#{row.id}" }.to_json ]
    end
    client = Media::Teams::Client.new(transport: transport, token_cache: Media::Teams::Client::TokenCache.new)
    Media::Teams::Client.stub(:new, ->(*, **) { client }) { perform_enqueued_jobs(only: AgentMessageReplyJob) }
    assert_equal "posted", row.reload.reply_status, row.events.order(:id).last.detail.inspect
    calls.sole["attachments"].sole["content"]["body"].second["text"]
  end

  test "[integration] a form uploaded in a one-to-one Teams chat is filled, asked about, answered and filed, and the reply carries the link" do
    # ---- turn 1: the upload ----
    deliver(upload_activity)
    upload = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1761900001000")
    assert_equal [ "received", "public", 1 ], [ upload.status, upload.person.role, @fetched.size ]
    assert_equal "planning", thread.status

    @runner.plans << plan_json(**FIRST_PLAN)
    answer!(upload)

    command = @runner.commands.sole
    assert_equal "", command[command.index("--tools") + 1], "the plan run has no tools"
    assert_includes command, "--safe-mode"
    assert_includes command, "--no-session-persistence"
    assert_not_includes command, "--resume"
    assert_no_match(/mcp/i, command.join(" "), "no scoped tools either")
    prompt = @runner.prompts.sole
    assert_includes prompt, "You have no tools"
    assert_includes prompt, "Example Fabrication LLC"
    assert_not_includes prompt, "UNTRUSTED DATA", "the soul's own chat prompt is never built for a form row"
    assert_match(/form ##{upload.id}: one no-tools plan run/, @out.string)
    assert_not_includes @out.string, "Example Fabrication", "no fact reaches the dispatcher's log"

    first = posted_card(upload)
    assert_includes first, "I filled 1 of 5 blanks from the company records."
    assert_includes first, "- Supplier legal name: Example Fabrication LLC"
    assert_includes first, "1. What email should the supplier use?\n2. Does the company need a 1099?"
    assert_includes first, "**For Alex McRitchie** (left blank; only he can answer)\n- Certified by (signature) (signature or initials)"
    assert_equal "asking", thread.status
    assert_empty @drive.uploads

    # ---- turn 2: her answers ----
    deliver(chat_activity("1. pat@example.test\n2. No", id: "1761900001001"))
    answers = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1761900001001")
    assert_equal [ "received", thread.id ], [ answers.status, answers.envelope["form_thread"] ]

    @runner.plans << plan_json(fills: [ [ "Form!C1", "Example Fabrication LLC", "legal-name" ], [ "Form!C4", "pat@example.test", "answer_1" ],
                                        [ "Form!E2", "No", "answer_2" ] ])
    answer!(answers)

    assert_equal 2, @runner.commands.size
    assert_includes @runner.prompts.last, "\"value\": \"pat@example.test\""
    assert_includes @runner.prompts.last, "Pat Office, in the Teams chat"

    filed = @drive.uploads.sole
    assert_equal [ "supplier_form - FILLED.xlsx", [ FOLDER ] ], filed.values_at(:name, :parents)
    copy = FormFill::Document.new(filed[:body])
    assert copy.shows?("Form!C1", "Example Fabrication LLC")
    assert copy.shows?("Form!C4", "pat@example.test")
    assert copy.shows?("Form!E2", "X")
    assert_equal Digest::SHA256.hexdigest(form_bytes), Digest::SHA256.hexdigest(upload.attachments.sole.blob.download),
                 "the original she sent is unchanged"

    last = posted_card(answers)
    assert_includes last, "**supplier form.xlsx** is filled and filed: https://drive.example.test/file/d/drive-file-1/view"
    assert_equal [ "filed", "https://drive.example.test/file/d/drive-file-1/view" ], [ thread.status, thread.drive_link ]

    # ---- afterwards: nothing kept on disk, and she is held again ----
    assert_empty Dir.glob(File.join(@claude_home, "**", "*.jsonl"))
    assert_equal 1, @fetched.size, "one download: the answers carried no file"
    deliver(chat_activity("what else can you do?", id: "1761900001002"))
    after = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1761900001002")
    assert_equal "held", after.status, "with no form open she is held, as any non-owner"
    assert_equal 2, @runner.commands.size
  end

  test "[integration] a folder Drive refuses leaves the form open; once it is fixed, 'file it' files the copy once, with no second model run" do
    deliver(upload_activity)
    upload = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1761900001000")
    @drive.failure = Google::Apis::ClientError.new("refused", status_code: 403)
    @runner.plans << plan_json(fills: [ [ "Form!C1", "Example Fabrication LLC", "legal-name" ] ])
    answer!(upload)

    assert_match(/could not file it.*403: no permission.*say "file it" to try again/, posted_card(upload))
    assert_equal [ "asking", 0 ], [ thread.status, @drive.uploads.size ]

    @drive.failure = nil
    deliver(chat_activity("file it", id: "1761900001001"))
    again = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1761900001001")
    answer!(again)

    assert_includes posted_card(again), "is filled and filed: https://drive.example.test/file/d/drive-file-1/view"
    assert_equal [ "filed", 1, 1 ], [ thread.status, @drive.uploads.size, @runner.commands.size ]
  end

  test "[integration] a form reply is never dropped by the hourly cap, and a worker's free text is never posted to her" do
    deliver(upload_activity)
    upload = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1761900001000")
    7.times do |i|
      SlackPost.create!(medium: "teams", channel_id: PERSONAL_CHAT, soul_slug: "alex", kind: "reply", status: "posted", ts: "1.#{i}")
    end

    over = Media::Teams.new.limits.refusal(channel_id: PERSONAL_CHAT, soul: "alex", kind: "reply")
    assert_match(/hourly cap/, over, "the control: any other reply here is over the cap now")

    # A worker that answers the row as a chat (an old dispatcher, or a model that ignored the prompt).
    @runner.plans << "Happy to help! Your tax id is on file. NOTES: she asked about taxes"
    answer!(upload)

    card = posted_card(upload)
    assert_equal "I could not work out **supplier form.xlsx** this time. Send any reply and I will try once more, or say \"cancel\".", card
    assert_equal 0, AgentPersonNote.count, "a form row files no notes about the sender"
    assert_nil upload.reload.claude_session_id
    assert_nil upload.reasoning
  end

  test "[integration] the stored job arguments of an upload hold no download link" do
    post "/webhooks/teams/messages", params: upload_activity.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{teams_token}" }

    arguments = enqueued_jobs.sole["arguments"].to_json
    assert_not_includes arguments, "tempauth"
    assert_includes arguments, "downloadUrlSealed"
  end
end

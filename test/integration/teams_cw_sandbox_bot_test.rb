require "test_helper"
require_relative "../support/agent_message_fixtures"
require_relative "../support/teams_fixtures"
require Rails.root.join("db/migrate/20261231210000_link_owner_teams_identity.rb").to_s

# [integration] The Commercial Welding sandbox bot on the SHIPPED config: the
# repo's teams block, the owner linked by LinkOwnerTeamsIdentity, and
# agent_media.yml teams still `enabled: false`. The Bot Connector, the login
# service and the JWKS are local, and no model runs. With the credentials set
# the owner's personal chat is answered and replied to, anyone else is held,
# and another tenant's activity or another bot's token is refused.
class TeamsCwSandboxBotTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include AgentMessageFixtures
  include TeamsFixtures

  SHIPPED = YAML.safe_load_file(AgentMessages::ChannelRoutes::PATH, aliases: false).fetch("teams").freeze
  CW_TENANT = SHIPPED.fetch("tenant_id")
  BOT_ID = SHIPPED.fetch("bot_app_id")
  OWNER = SHIPPED.fetch("owner_aad_object_id")
  ENVS = { "TEAMS_BOT_APP_ID" => BOT_ID, "TEAMS_BOT_APP_PASSWORD" => "not-the-real-secret", "TEAMS_TENANT_ID" => CW_TENANT }.freeze

  setup do
    @envs_were = ENVS.keys.to_h { |k| [ k, ENV[k] ] }
    ENVS.each { |k, v| ENV[k] = v }
    AgentMessages::Answerers.reset! # the real owner-only guard
    # The owner person as production has it before this migration: no Teams identity.
    AgentMessages::TeamsRoutes.current = teams_routes(owner: nil)
    @owner = AgentPerson.seed_owner!
    assert_empty @owner.identities.where(platform: "teams")
    capture_io { LinkOwnerTeamsIdentity.new.up }
    AgentMessages::TeamsRoutes.current = AgentMessages::TeamsRoutes.load
    cache = AgentMessages::TeamsAuth.key_cache
    cache.reset!
    cache.keys = { KID => teams_jwk }
    cache.fetched_at = Time.current
    cache.refetched_at = Time.current # an unknown kid must not reach the network
  end

  teardown do
    @envs_were.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    AgentMessages::TeamsRoutes.reset!
    AgentMessages::Answerers.reset!
    AgentMessages::TeamsAuth.key_cache.reset!
  end

  # A personal-chat message to the sandbox bot, in the Commercial Welding tenant
  # unless `tenant:` says otherwise.
  def personal(text, id:, from_aad:, tenant: CW_TENANT, **extra)
    activity = teams_activity(text: text, id: id, from_aad: from_aad, channel: PERSONAL_CHAT, conversation_type: "personal", **extra)
    activity["recipient"]["id"] = "28:#{BOT_ID}"
    activity["conversation"]["tenantId"] = tenant
    activity["channelData"] = { "tenant" => { "id" => tenant } }
    activity
  end

  def deliver(activity, token: teams_token(aud: BOT_ID))
    post "/webhooks/teams/messages", params: activity.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{token}" }
  end

  # Plays the dispatcher (claim, answer) and the reply job against a stubbed
  # Bot Connector. Answers [ token urls, connector calls ].
  def answer_and_reply(row, text)
    claimed = AgentMessage.claim!(soul: [ row.soul_slug ], worker: "dispatcher-test")
    assert_equal row.id, claimed.message.id
    row.reload.complete!(worker: "dispatcher-test", response_text: text)

    token_urls = []
    calls = []
    transport = lambda do |_method, url, _headers, body|
      if url.include?("login.microsoftonline.com")
        token_urls << url
        next [ 200, {}, { access_token: "tok", expires_in: 3600 }.to_json ]
      end
      calls << [ url, JSON.parse(body) ]
      [ 201, {}, { id: "1767200005009" }.to_json ]
    end
    client = Media::Teams::Client.new(transport: transport, token_cache: Media::Teams::Client::TokenCache.new)
    Media::Teams::Client.stub(:new, ->(*, **) { client }) do
      perform_enqueued_jobs(only: AgentMessageReplyJob)
    end
    [ token_urls, calls ]
  end

  test "[integration] the owner's personal chat is stored for the owner, answered and replied to, with teams.enabled still false" do
    refute Media::Config.current.enabled?("teams"), "this test proves a reply needs the credentials, not agent_media.yml teams.enabled"
    activity = personal("Are you there?", id: "1767200000001", from_aad: OWNER, from_name: "Alex McRitchie")
    assert_enqueued_with(job: TeamsIngestJob) { deliver(activity) }
    assert_response :ok
    perform_enqueued_jobs(only: TeamsIngestJob)

    row = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1767200000001")
    assert_equal [ "received", @owner.id, CW_TENANT, "personal" ],
                 [ row.status, row.person_id, row.guild_id, row.envelope["conversation_type"] ]
    # WHO ANSWERS TODAY: a personal chat routes to teams.mention_soul.
    assert_equal [ SHIPPED.fetch("mention_soul"), "mention" ], [ row.soul_slug, row.routed_by ]
    assert TeamsConversation.installed.exists?(conversation_id: PERSONAL_CHAT), "the chat's reference is kept"

    token_urls, calls = answer_and_reply(row, "Here.")

    assert_equal [ "https://login.microsoftonline.com/#{CW_TENANT}/oauth2/v2.0/token" ], token_urls,
                 "with TEAMS_TENANT_ID set the token is minted in that tenant"
    url, body = calls.sole
    assert url.end_with?("/v3/conversations/#{ERB::Util.url_encode(PERSONAL_CHAT)}/activities/1767200000001"), url
    assert_equal [ "28:#{BOT_ID}", "1767200000001" ], [ body.dig("from", "id"), body["replyToId"] ]
    card = body["attachments"].sole["content"]
    assert_equal Media.display_name(row.soul_slug), card["body"].first["columns"].last["items"].sole["text"],
                 "the card is headed with the soul that answered"
    assert_equal "Here.", card["body"].second["text"]
    assert_equal [ "posted", "1767200005009" ], [ row.reload.reply_status, row.reply_external_id ]
  end

  test "[integration] with TEAMS_TENANT_ID unset the tenant is read from the block and the token is minted at botframework.com" do
    ENV.delete("TEAMS_TENANT_ID")
    deliver(personal("Still there?", id: "1767200000002", from_aad: OWNER))
    assert_response :ok
    perform_enqueued_jobs(only: TeamsIngestJob)

    row = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1767200000002")
    assert_equal [ "received", @owner.id ], [ row.status, row.person_id ]

    token_urls, calls = answer_and_reply(row, "Yes.")

    assert_equal [ "https://login.microsoftonline.com/botframework.com/oauth2/v2.0/token" ], token_urls
    assert_equal 1, calls.length
    assert_equal "posted", row.reload.reply_status
  end

  test "[integration] a personal chat from anyone else in the tenant is held: never claimable, no file fetched, nothing replied" do
    fetched = []
    files = AgentMessages::TeamsFiles.new(fetcher: ->(uri, _io) { fetched << uri })
    ingest = AgentMessages::TeamsIngest.new(files: files)
    activity = personal("Please fill this in", id: "1767200000003", from_aad: "44444444-0000-4000-8000-000000000004",
                                               from_name: "Pat Member", attachments: [ teams_file("vendor form.xlsx") ])
    AgentMessages::TeamsIngest.stub(:new, ->(*, **) { ingest }) do
      deliver(activity)
      assert_response :ok
      perform_enqueued_jobs(only: TeamsIngestJob)
    end

    row = AgentMessage.find_by!(channel: "teams", external_id: "#{PERSONAL_CHAT}:1767200000003")
    assert_equal "held", row.status
    refute_equal @owner.id, row.person_id
    assert_includes row.events.pluck(:kind), "held"
    assert_empty fetched, "a held sender's file is never fetched"
    assert_empty row.attachments
    assert_nil AgentMessage.claim!(soul: AgentMessages::TeamsRoutes.current.routed_souls, worker: "dispatcher-test").message
    assert_no_enqueued_jobs(only: AgentMessageReplyJob)
  end

  test "[integration] an activity from another tenant is acknowledged and dropped: no row, no conversation reference" do
    [ TENANT, "" ].each_with_index do |tenant, i|
      deliver(personal("Hello from elsewhere", id: "176720000001#{i}", from_aad: OWNER, tenant: tenant))
      assert_response :ok
      perform_enqueued_jobs(only: TeamsIngestJob)
    end

    assert_empty AgentMessage.where(channel: "teams")
    assert_empty TeamsConversation.all
  end

  test "[integration] a token whose audience is another bot is a 401 and enqueues nothing" do
    assert_no_enqueued_jobs do
      [ APP_ID, "3cba9c60-0a95-4881-a8cf-ebe77c6eec40", "" ].each do |audience|
        deliver(personal("Hello", id: "1767200000020", from_aad: OWNER), token: teams_token(aud: audience))
        assert_response :unauthorized
      end
    end
    assert_empty AgentMessage.where(channel: "teams")
  end
end

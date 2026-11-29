require "test_helper"
require_relative "../support/agent_message_fixtures"

# [integration] Task owner-chat-actions-for-alex: Alex McRitchie's own chat actions
# with Alex (config/agent_domains.yml owner_desk), end to end with the SHIPPED
# config: a Discord message to @Alex, the dispatcher's claim, context and complete
# over the API with a PROPOSAL block, the confirm line, and the owner's `go`.
#   The owner sees the catalog; a stranger's message is held and never runs
#   (a team or client audience is refused in the registry: agent_domain_registry_test).
#   mint_magic_link → go → one email to the owner's own address, and the posted
#   reply carries no link, in the channel or anywhere in the thread.
#   A stranger's go runs nothing and mints nothing.
#   magic_link_delivery → go → the last send's state.
class AgentOwnerActionsTest < ActionDispatch::IntegrationTest
  include AgentMessageFixtures
  include ActiveJob::TestHelper

  ALEX = AgentPerson::OWNER[:external_id]
  STRANGER = "777000000000000004".freeze
  GUILD_ID = "1332466565203103744".freeze
  CHANNEL = "1332466565203103999".freeze
  ALEX_BOT = "1481150857809760399".freeze

  setup do
    AgentMessages::Answerers.current = AgentMessages::Answerers.load
    AgentProposal.reset_registry!
    owner = AgentPerson.seed_owner!
    owner.set_role!("owner")
    @owner_user = User.find_by("LOWER(email) = ?", AgentPerson::OWNER[:email]) ||
                  User.create!(email: AgentPerson::OWNER[:email], name: "Alex McRitchie")
    owner.update!(user: @owner_user) if owner.user_id.nil?
    token = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
    @auth = { "Authorization" => "Bearer #{token}" }
    @posts = []
    @next_id = 990_000_000_000_100_000
    @previous_transport = AgentMessages::DiscordBot.transport
    AgentMessages::DiscordBot.transport = lambda do |_method, _url, _headers, body|
      @posts << JSON.parse(body)
      [ 200, JSON.generate("id" => (@next_id += 1).to_s) ]
    end
    ActionMailer::Base.deliveries.clear
  end

  teardown { AgentMessages::DiscordBot.transport = @previous_transport }

  def ingest(id, content, author: ALEX, users: [ ALEX_BOT ], reply_to: nil)
    raw = discord_raw(id, content: content, channel: CHANNEL, author: author, users: users, reply_to: reply_to, guild: GUILD_ID)
    AgentMessages::DiscordIngest.new(routes: AgentMessages::Routes.load).call(raw, guild_id: GUILD_ID, source: "discord-gateway")
  end

  def answer(text)
    post claim_api_v1_agent_messages_url, params: { souls: [ "alex" ], worker: "mac-1" }, headers: @auth, as: :json
    data = response.parsed_body["data"]
    get context_api_v1_agent_message_url(data["id"]), params: { worker: "mac-1" }, headers: @auth
    catalog = response.parsed_body.dig("data", "proposals", "catalog").map { |c| c["capability"] }
    post complete_api_v1_agent_message_url(data["id"]), params: { worker: "mac-1", response_text: text }, headers: @auth, as: :json
    assert_response :success
    [ AgentMessage.find(data["id"]), catalog ]
  end

  MINT = "I can email you a sign-in link.\n===PROPOSAL===\n" \
         '{"kind": "operate", "capability": "mint_magic_link", "params": {}, "summary": "Email you a hub sign-in link"}'

  def link_tokens = Studio::Link.where(kind: "magic_link").pluck(:token)

  test "the owner's go mints one link, emails it to his own address, and posts no link in the channel" do
    with_env("DISCORD_AGENT_BOT_TOKEN", "test-token") do
      asked = ingest(7101, "<@#{ALEX_BOT}> send me a magic link")
      assert_equal "alex", asked.soul_slug

      message, catalog = perform_enqueued_jobs { answer(MINT) }
      assert_equal %w[board_status magic_link_delivery mint_magic_link task], catalog
      proposal = AgentProposal.sole
      assert_equal [ "proposed", "operate", "mint_magic_link" ], [ proposal.status, proposal.kind, proposal.capability ]
      assert_includes @posts.last["content"], AgentProposal::CONFIRM_LINE
      reply_id = message.reload.reply_external_id

      # A stranger's go: nothing runs, nothing is minted, nothing posts.
      posts_before = @posts.size
      perform_enqueued_jobs { ingest(7102, "go", author: STRANGER, users: [], reply_to: reply_id) }
      assert_equal posts_before, @posts.size
      assert_equal "proposed", proposal.reload.status
      assert_empty link_tokens

      perform_enqueued_jobs { ingest(7103, "go", users: [], reply_to: reply_id) }
      assert_equal "executed", proposal.reload.status
      tokens = link_tokens
      assert_equal 1, tokens.size, "one mint"
      mail = ActionMailer::Base.deliveries.sole
      assert_equal [ AgentPerson::OWNER[:email] ], mail.to
      assert_includes mail.body.encoded, tokens.sole, "the link went by email"

      reply = @posts.last["content"]
      assert_match(/Sent a one-time sign-in link for mcritchie\.studio to al\*\*\*@mcritchie\.studio/, reply)
      @posts.each do |posted|
        text = posted.to_json
        refute_includes text, tokens.sole, "the token is never posted"
        refute_match(%r{/l/|magic_link/}, text, "no sign-in URL is ever posted")
      end
      refute_includes proposal.result.to_json, tokens.sole, "the stored result keeps no token either"
      assert proposal.result["email_delivery_id"].present?, "the mint is logged with its delivery"
      assert_match(/Alex McRitchie/, proposal.result["confirmed_by"])
      logged = proposal.confirm_message.events.find_by!(kind: "proposal_executed").detail
      assert_equal [ "mint_magic_link", "mcritchie.studio", "al***@mcritchie.studio" ], logged.values_at("operation", "app_host", "to"),
                   "every mint is logged on the go message, address masked"
    end
  end

  test "a stranger's ask never reaches a run: it is held, no proposal is stored, nothing is minted" do
    with_env("DISCORD_AGENT_BOT_TOKEN", "test-token") do
      asked = perform_enqueued_jobs { ingest(7201, "<@#{ALEX_BOT}> send me a magic link", author: STRANGER) }
      refute_equal "received", asked.reload.status, "a stranger's message is not offered to the dispatcher"
      post claim_api_v1_agent_messages_url, params: { souls: [ "alex" ], worker: "mac-1" }, headers: @auth, as: :json
      assert_nil response.parsed_body["data"], "nothing to claim"
      assert_equal 0, AgentProposal.count
      assert_empty link_tokens
    end
  end

  test "magic_link_delivery reports the last send's state after the owner's go" do
    with_env("DISCORD_AGENT_BOT_TOKEN", "test-token") do
      Studio::EmailDelivery.create!(mailer: "UserMailer", action: "magic_link", email_key: "UserMailer#magic_link",
                                    to: "friend@example.com", sent: true, sent_at: Time.zone.parse("2026-11-28 12:00 UTC"))
      ingest(7301, "<@#{ALEX_BOT}> did my friend's link go out?")
      text = "I can check the last send.\n===PROPOSAL===\n" \
             '{"kind": "ask", "capability": "magic_link_delivery", "params": {"email": "Friend@Example.com"}, "summary": "Last sign-in email to friend"}'
      message, = perform_enqueued_jobs { answer(text) }
      perform_enqueued_jobs { ingest(7302, "go", users: [], reply_to: message.reload.reply_external_id) }
      assert_match(/mcritchie\.studio's last sign-in email to fr\*\*\*@example\.com: sent \(2026-11-28 05:00 MST/, @posts.last["content"])
      refute_includes @posts.last["content"], "friend@example.com"
    end
  end
end

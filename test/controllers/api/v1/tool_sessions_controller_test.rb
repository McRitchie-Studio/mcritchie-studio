require "test_helper"
require_relative "../../../support/tool_session_helpers"

# [component] The two tooling-session doors: the mint a root key reaches, and the
# check an app makes. Each refusal carries its code; each check logs one use; no
# token and no key reaches the log.
module Api
  module V1
    class ToolSessionsControllerTest < ActionDispatch::IntegrationTest
      include ToolSessionHelpers

      setup { @key = root_key }

      def mint(key: ROOT_KEY, **body)
        headers = key ? { "Authorization" => "Bearer #{key}" } : {}
        post "/api/v1/tool_sessions", params: { tool: "email-to-prospect", caller: "test-runner" }.merge(body),
                                      headers: headers, as: :json
      end

      def check(token, scope: "cw:prospect_intake", app: "commercial-welding", endpoint: "POST /_studio/prospects")
        post "/api/v1/tool_sessions/verify", params: { token: token, scope: scope, app: app, endpoint: endpoint }, as: :json
      end

      def json = JSON.parse(response.body)

      # ---- the mint ------------------------------------------------------------

      test "a root key mints a one-hour session for its soul's tool" do
        freeze_time do
          assert_difference -> { AgentSession.where(tier: "tool").count }, 1 do
            mint(caller: "lead sweep")
          end

          assert_response :created
          session = AgentSession.find_by!(slug: json.dig("session", "slug"))
          assert_equal session, AgentSession.from_token(json["token"])
          assert_equal({ "slug" => session.slug, "soul" => "hank", "tool" => "email-to-prospect",
                         "scope" => "cw:prospect_intake", "app" => "commercial-welding", "caller" => "lead sweep",
                         "expires_at" => 1.hour.from_now.iso8601,
                         "label" => "hank · email-to-prospect · cw:prospect_intake · 1 hour" }, json["session"])
          assert_equal @key, session.tool_root_key
        end
      end

      test "the scope comes from the registry; a matching one is accepted, another refused" do
        mint(scope: "cw:prospect_intake")
        assert_response :created

        mint(scope: "cw:prospecting")
        assert_response :unprocessable_entity
        assert_equal "wrong_scope", json["code"]
      end

      test "an unknown key, a revoked key and no key each answer 401 bad_root_key" do
        [ "mtrk_unknown", nil ].each do |key|
          mint(key: key)
          assert_response :unauthorized
          assert_equal "bad_root_key", json["code"]
          assert json["error"].present?
        end

        @key.revoke!(by: "test")
        mint
        assert_response :unauthorized
        assert_equal "bad_root_key", json["code"]
      end

      test "a session token is no root key" do
        mint
        mint(key: json["token"])

        assert_response :unauthorized
        assert_equal "bad_root_key", json["code"]
      end

      test "a tool outside the key's soul answers 403 tool_not_registered" do
        %w[books no-such-tool].each do |tool|
          assert_no_difference -> { AgentSession.count } do
            mint(tool: tool)
          end
          assert_response :forbidden
          assert_equal "tool_not_registered", json["code"]
        end
      end

      test "a body without a tool or a caller answers 422 bad_body" do
        [ { tool: "" }, { caller: " " }, { tool: [ "email-to-prospect" ] }, { caller: { name: "x" } } ].each do |body|
          mint(**body)
          assert_response :unprocessable_entity
          assert_equal "bad_body", json["code"]
        end
      end

      # ---- the check -------------------------------------------------------------

      test "a live session checks active and logs one use" do
        session = tool_session(key: @key, caller: "lead sweep")

        assert_difference -> { ToolSessionUse.count }, 1 do
          check(session.token)
        end

        assert_response :ok
        assert_equal({ "active" => true, "session" => session.slug, "soul" => "hank", "tool" => "email-to-prospect",
                       "scope" => "cw:prospect_intake", "app" => "commercial-welding", "caller" => "lead sweep",
                       "expires_at" => session.expires_at.iso8601,
                       "label" => "hank · email-to-prospect · cw:prospect_intake · 1 hour" }, json)
        use = ToolSessionUse.last
        assert_equal [ session.slug, "commercial-welding", "POST /_studio/prospects", "active" ],
                     [ use.agent_session_slug, use.app, use.endpoint, use.outcome ]
        assert use.created_at.present?
      end

      test "each refusal answers 200 with its code and logs the use" do
        session = tool_session(key: @key)
        cases = {
          "wrong_scope" => -> { check(session.token, scope: "cw:prospecting") },
          "wrong_app" => -> { check(session.token, app: "turf-monster") },
          "expired" => -> { travel(61.minutes) { check(session.token) } },
          "unknown" => -> { check("not-a-token") },
          "revoked" => lambda {
            session.revoke!(by: "test")
            check(session.token)
          }
        }

        cases.each do |code, call|
          assert_difference -> { ToolSessionUse.count }, (code == "unknown" ? 0 : 1), code do
            call.call
          end
          assert_response :ok
          assert_equal [ false, code ], [ json["active"], json["code"] ]
          assert json["message"].present?
          refute json.key?("session")
        end
        assert_empty ToolSessionUse.where(agent_session_slug: nil), "an unknown token fills no table"
        assert_equal session.slug, ToolSessionUse.find_by!(outcome: "revoked").agent_session_slug
      end

      test "a session of another tier, and a missing token, are unknown" do
        admin = AgentSession.grant_admin!(soul: "mason")

        check(admin.token)
        assert_equal "unknown", json["code"]

        post "/api/v1/tool_sessions/verify", params: { scope: "cw:prospect_intake", app: "commercial-welding" }, as: :json
        assert_response :ok
        assert_equal "unknown", json["code"]
      end

      test "a session dies with its root key's rotation" do
        session = tool_session(key: @key)
        ToolRootKey.rotate!(soul: "hank", digest: ToolRootKey.digest("new-key"))

        check(session.token)

        assert_equal "revoked", json["code"]
      end

      # ---- what neither reaches ---------------------------------------------------

      test "a tooling session and a root key reach no other hub endpoint" do
        session = tool_session(key: @key)

        [ session.token, ROOT_KEY ].each do |bearer|
          get "/api/v1/tasks", headers: { "Authorization" => "Bearer #{bearer}" }
          assert_includes [ 401, 403 ], response.status
          get "/api/v1/tool_root_keys/hank", headers: { "Authorization" => "Bearer #{bearer}" }
          assert_includes [ 401, 403 ], response.status
        end
        get "/api/v1/tasks", headers: { "Authorization" => "Bearer #{session.token}" }
        assert_response :forbidden
        assert_includes json["error"], "reaches no hub endpoint"
      end

      test "no token and no root key reaches the log" do
        token = nil
        log = capture_log do
          mint
          token = json["token"]
          check(token)
          mint(key: "mtrk_wrong_key_value")
        end

        assert_includes log, "[tool-session] minted"
        refute_includes log, token
        refute_includes log, token.split("--").first
        refute_includes log, ROOT_KEY
        refute_includes log, "mtrk_wrong_key_value"
      end
    end
  end
end

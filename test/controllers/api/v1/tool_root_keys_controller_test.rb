require "test_helper"
require_relative "../../../support/tool_session_helpers"

# [component] Recording a root key's digest on the hub: an admin session only.
module Api
  module V1
    class ToolRootKeysControllerTest < ActionDispatch::IntegrationTest
      include ToolSessionHelpers

      setup do
        @admin = { "Authorization" => "Bearer #{AgentSession.grant_admin!(soul: "steffon").token}" }
        @digest = ToolRootKey.digest(ROOT_KEY)
      end

      def json = JSON.parse(response.body)

      test "an admin records a soul's first key by its digest and reads it back" do
        post "/api/v1/tool_root_keys", params: { soul: "hank", digest: @digest }, headers: @admin, as: :json
        assert_response :created
        assert_equal [ "hank", @digest ], json["data"].values_at("soul", "digest")

        get "/api/v1/tool_root_keys/hank", headers: @admin
        assert_response :ok
        assert_equal @digest, json.dig("data", "digest")
        refute_includes response.body, ROOT_KEY
      end

      test "a second create answers 409 and names the rotation" do
        root_key

        post "/api/v1/tool_root_keys", params: { soul: "hank", digest: "b" * 64 }, headers: @admin, as: :json

        assert_response :conflict
        assert_equal "ROOT_KEY_EXISTS", json["error_code"]
      end

      test "rotate revokes the old key's sessions and answers the count" do
        session = tool_session(key: root_key)

        post "/api/v1/tool_root_keys/rotate", params: { soul: "hank", digest: "b" * 64 }, headers: @admin, as: :json

        assert_response :ok
        assert_equal 1, json.dig("data", "revoked_sessions")
        assert session.reload.revoked?
        assert_equal "b" * 64, ToolRootKey.live_for("hank").key_digest
      end

      test "a bad digest or a soul with no tool answers 422" do
        post "/api/v1/tool_root_keys", params: { soul: "hank", digest: ROOT_KEY }, headers: @admin, as: :json
        assert_response :unprocessable_entity

        post "/api/v1/tool_root_keys", params: { soul: "carl", digest: @digest }, headers: @admin, as: :json
        assert_response :unprocessable_entity
      end

      test "a soul with no live key reads 404" do
        get "/api/v1/tool_root_keys/hank", headers: @admin
        assert_response :not_found
      end

      test "the shared token, a studio login and a root key are each refused" do
        legacy = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
        root_key
        [ legacy, ROOT_KEY ].each do |bearer|
          post "/api/v1/tool_root_keys/rotate", params: { soul: "hank", digest: "b" * 64 },
                                                headers: { "Authorization" => "Bearer #{bearer}" }, as: :json
          assert_includes [ 401, 403 ], response.status
        end
        assert_equal @digest, ToolRootKey.live_for("hank").key_digest
      end
    end
  end
end

require "test_helper"
require Rails.root.join("bin/lib/state_brief").to_s

module Api
  module V1
    # [integration] GET /api/v1/state_brief: the board's answer and the hook's
    # formatter over it, end to end (task one-context-builder).
    class StateBriefsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @headers = {
          "Authorization" => "Bearer #{Rails.application.message_verifier('api_auth').generate('test', purpose: :api_auth, expires_in: 1.hour)}"
        }
      end

      test "[integration] the brief is bearer-gated" do
        get "/api/v1/state_brief"

        assert_response :unauthorized
      end

      test "[integration] the hook's formatter prints the board's answer as the in-flight lines" do
        agent_rows!("pokemon", "carl")
        Task.create!(title: "brief api building task", slug: "brief-api-building", stage: "building", agent_slug: "pokemon")
        Task.create!(title: "brief api submitted task", slug: "brief-api-submitted", stage: "submitted", agent_slug: "carl")

        get "/api/v1/state_brief", headers: @headers

        assert_response :ok
        data = response.parsed_body["data"]
        assert_equal %w[counts red release tasks], data.keys.sort
        text = ::StateBrief.render(data)
        assert_match(/^- building \(\d+\): .*brief-api-building \(pokemon\)/, text)
        assert_match(/^- submitted \(\d+\): .*brief-api-submitted \(carl\)/, text)
        assert_match(/^- release: /, text)
      end
    end
  end
end

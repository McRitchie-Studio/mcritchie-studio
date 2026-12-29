require "test_helper"

module Api
  module V1
    class GateRunsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @task = tasks(:new_task)
        @headers = {
          "Authorization" => "Bearer #{Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)}"
        }
        # A release's gate is an admin-tier write: an admin session, never the shared token.
        admin = AgentSession.create!(soul: "steffon", tier: "admin", issued_by: "operator_grant")
        @admin = { "Authorization" => "Bearer #{admin.token}" }
      end

      test "requires a bearer token" do
        post "/api/v1/gates/task/#{@task.slug}/dor/open", as: :json

        assert_response :unauthorized
      end

      test "open creates an in-flight attempt with NO usage payload required" do
        assert_difference -> { GateRun.count }, 1 do
          post "/api/v1/gates/task/#{@task.slug}/dor/open",
               params: { gate: { actor: "carl" } }, headers: @headers, as: :json
        end

        assert_response :created
        run = GateRun.last
        assert_equal "dor", run.key
        assert_equal 1, run.attempt
        assert run.in_flight?
        assert_equal "carl", run.actor
        assert_equal "system", run.source, "source defaults to system (deterministic marker semantics)"
      end

      test "double-open reuses the in-flight attempt" do
        post "/api/v1/gates/task/#{@task.slug}/dor/open", headers: @headers, as: :json

        assert_no_difference -> { GateRun.count } do
          post "/api/v1/gates/task/#{@task.slug}/dor/open", headers: @headers, as: :json
        end
        assert_response :created
      end

      test "open then sops then close is the happy path" do
        post "/api/v1/gates/task/#{@task.slug}/dor/open", headers: @headers, as: :json
        post "/api/v1/gates/task/#{@task.slug}/dor/sops",
             params: { gate: { sop: { sop: "full-suite", result: "pass", duration_ms: 8123 } } },
             headers: @headers, as: :json
        post "/api/v1/gates/task/#{@task.slug}/dor/close",
             params: { success: true, gate: { sops: [{ sop: "dor-check", result: "pass" }] } },
             headers: @headers, as: :json

        assert_response :created
        run = GateRun.last
        assert_equal "passed", run.status
        assert_equal %w[full-suite dor-check], run.sops.map { |s| s["sop"] }
      end

      test "close without success is rejected" do
        post "/api/v1/gates/task/#{@task.slug}/dor/close", headers: @headers, as: :json

        assert_response :unprocessable_entity
        assert_equal "MISSING_SUCCESS", response.parsed_body["error_code"]
      end

      test "close with success=false records a failed attempt" do
        post "/api/v1/gates/task/#{@task.slug}/dor/close",
             params: { success: false }, headers: @headers, as: :json

        assert_response :created
        assert_equal "failed", GateRun.last.status
      end

      test "[unit] every write on the retired g1_cert key is refused without minting a row" do
        %w[open sops close].each do |verb|
          assert_no_difference -> { GateRun.count }, "#{verb} must not mint a g1_cert row" do
            post "/api/v1/gates/task/#{@task.slug}/g1_cert/#{verb}",
                 params: { success: true, sop: { sop: "mapped-tests", result: "passed" } },
                 headers: @headers, as: :json
          end
          assert_response :unprocessable_entity
          assert_equal "RETIRED_GATE_KEY", response.parsed_body["error_code"], verb
        end
      end

      test "[unit] a retired key's old rows still read back through the index" do
        GateRun.create!(subject_type: "task", subject_slug: @task.slug, key: "g1_cert",
                        attempt: 1, started_at: 1.hour.ago, finished_at: 50.minutes.ago, success: true)

        get "/api/v1/gates/task/#{@task.slug}", headers: @headers, as: :json

        assert_response :success
        assert_equal %w[g1_cert], response.parsed_body["data"].map { |run| run["key"] }
      end

      test "an unknown key is refused, and the refusal lists only the live gates" do
        assert_no_difference -> { GateRun.count } do
          post "/api/v1/gates/task/#{@task.slug}/g0_nothing/open", headers: @headers, as: :json
        end
        assert_equal "INVALID_GATE_KEY", response.parsed_body["error_code"]
        assert_no_match(/g1_cert/, response.parsed_body["error"], "the refusal lists only the live gates")
      end

      test "unknown subject 404s without minting rows" do
        assert_no_difference -> { GateRun.count } do
          post "/api/v1/gates/task/not-a-task/dor/open", headers: @headers, as: :json
        end

        assert_response :not_found
      end

      test "unknown gate key 422s" do
        post "/api/v1/gates/task/#{@task.slug}/g9_vibes/open", headers: @headers, as: :json

        assert_response :unprocessable_entity
        assert_equal "INVALID_GATE_KEY", response.parsed_body["error_code"]
      end

      # Guard catalog row 10.7: the controller holds no grain rule of its own.
      # GateRun's validation refuses on every write that can mint a row, and the
      # 422 carries its sentence.
      test "[integration] a key on the wrong grain answers 422 in the model's words, on open and close" do
        release = Release.create!(state: "assembling")
        wrong = {
          "/api/v1/gates/task/#{@task.slug}/g3_candidate/open" => [{}, /g3_candidate is a release-grain gate, not task/],
          "/api/v1/gates/task/#{@task.slug}/g3_candidate/close" => [{ success: true }, /g3_candidate is a release-grain gate, not task/],
          "/api/v1/gates/release/#{release.slug}/dor/open" => [{}, /dor is a task-grain gate, not release/],
          "/api/v1/gates/task/#{@task.slug}/g3_candidate/sops" =>
            [{ gate: { sop: { sop: "smoke", result: "pass" } } }, /g3_candidate is a release-grain gate, not task/]
        }

        assert_no_difference "GateRun.count" do
          wrong.each do |path, (params, sentence)|
            post path, params: params, headers: path.include?("/gates/release/") ? @admin : @headers, as: :json

            assert_response :unprocessable_entity, path
            assert_equal "VALIDATION_FAILED", response.parsed_body["error_code"], path
            assert_match sentence, response.parsed_body["error"], path
          end
        end
      end

      test "release subjects take release-grain gates" do
        release = Release.create!(state: "assembling")

        post "/api/v1/gates/release/#{release.slug}/g3_candidate/open", headers: @admin, as: :json

        assert_response :created
        run = GateRun.last
        assert_equal "release", run.subject_type
        assert_equal release.slug, run.subject_slug
      end

      test "[integration] the shared token opens no release gate: an admin endpoint answers 403 without a session" do
        release = Release.create!(state: "assembling")

        assert_no_difference "GateRun.count" do
          post "/api/v1/gates/release/#{release.slug}/g3_candidate/open", headers: @headers, as: :json
          assert_response :forbidden
          post "/api/v1/gates/release/#{release.slug}/g3_candidate/close", params: { success: true }, headers: @headers, as: :json
          assert_response :forbidden
        end
        assert_equal "SESSION_FORBIDDEN", response.parsed_body["error_code"]

        get "/api/v1/gates/release/#{release.slug}", headers: @headers, as: :json
        assert_response :ok, "the read is not an admin write"
      end

      test "[unit] a release read carries its stage events for the ship clock; a task read does not" do
        release = Release.create!(state: "assembling")
        ReleaseEvent.create!(release: release, step: "assemble_release", status: "started",
                             occurred_at: Time.utc(2026, 10, 13, 14, 45))
        post "/api/v1/gates/release/#{release.slug}/g3_candidate/open", headers: @admin, as: :json

        get "/api/v1/gates/release/#{release.slug}", headers: @headers, as: :json

        assert_response :ok
        assert_equal %w[g3_candidate], response.parsed_body["data"].map { |r| r["key"] }
        events = response.parsed_body.dig("meta", "release_events")
        assert_equal [%w[assemble_release started]], events.map { |e| [e["step"], e["status"]] }
        assert_equal Time.utc(2026, 10, 13, 14, 45), Time.iso8601(events.first["occurred_at"])

        get "/api/v1/gates/task/#{@task.slug}", headers: @headers, as: :json
        assert_nil response.parsed_body["meta"], "the task read keeps its shape"
      end

      test "index lists a subject's runs chronologically" do
        post "/api/v1/gates/task/#{@task.slug}/dor/open", headers: @headers, as: :json
        post "/api/v1/gates/task/#{@task.slug}/g2b_light/open", headers: @headers, as: :json

        get "/api/v1/gates/task/#{@task.slug}", headers: @headers, as: :json

        assert_response :ok
        keys = response.parsed_body["data"].map { |r| r["key"] }
        assert_equal %w[dor g2b_light], keys
      end
    end
  end
end

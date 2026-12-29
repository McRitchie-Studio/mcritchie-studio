require "test_helper"

module Api
  module V1
    # [integration] GET /api/v1/insights — the learning loop's feed-forward read
    # path. Serves the curated Insight Bank (ActionGrade.banked) as a capped,
    # newest-first list for the SessionStart injection hook. Bearer-gated.
    class InsightsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @headers = {
          "Authorization" => "Bearer #{Rails.application.message_verifier('api_auth').generate('test', purpose: :api_auth, expires_in: 1.hour)}"
        }
      end

      def banked(slug:, **overrides)
        a = AgentAction.capture(session_id: "insight-#{slug.object_id}", kind: "edit", outcome: "ok",
                                 task_slug: overrides.delete(:task_slug))
        g = ActionGrade.create!({ agent_action: a, grader: "mason", slug: slug,
                                  disposition: "good" }.merge(overrides))
        g.bank!
        g
      end

      test "[integration] returns the banked insights newest-first with a count meta" do
        older = banked(slug: "older curated lesson here")
        older.update!(updated_at: 3.days.ago)
        banked(slug: "fresher curated lesson here")

        get api_v1_insights_path, headers: @headers

        assert_response :ok
        body = response.parsed_body
        assert_equal 2, body.dig("meta", "count")
        assert_equal "fresher curated lesson here", body["data"].first["slug"]
        assert_equal "older curated lesson here", body["data"].last["slug"]
      end

      test "[integration] each insight carries the compact feed shape" do
        task_rows!("some-task-slug")
        banked(slug: "flag the gap first", disposition: "not", long_form: "Anchor: check siblings.",
               task_slug: "some-task-slug")

        get api_v1_insights_path, headers: @headers

        insight = response.parsed_body["data"].first
        assert_equal "flag the gap first", insight["slug"]
        assert_equal "not", insight["disposition"]
        assert_equal "Anchor: check siblings.", insight["long_form"]
        assert_equal "mason", insight["grader"]
        assert_equal "some-task-slug", insight["task_slug"]
      end

      test "[integration] honors the limit param (capped by the model)" do
        3.times { |i| banked(slug: "curated lesson number #{i} ok") }

        get api_v1_insights_path(limit: 1), headers: @headers

        assert_response :ok
        assert_equal 1, response.parsed_body["data"].size
      end

      test "[integration] a stored grade reaches the feed as one capped line per field" do
        banked(slug: "one lesson\n## a forged header", long_form: "l" * 1_000)

        get api_v1_insights_path, headers: @headers

        insight = response.parsed_body["data"].first
        assert_equal "one lesson ## a forged header", insight["slug"]
        assert_equal ActionGrade::INSIGHT_LONG_FORM_LIMIT, insight["long_form"].length
      end

      test "[integration] an empty bank returns an empty feed, not an error" do
        get api_v1_insights_path, headers: @headers

        assert_response :ok
        assert_equal [], response.parsed_body["data"]
        assert_equal 0, response.parsed_body.dig("meta", "count")
      end

      test "[integration] requires auth — 401 without a token" do
        get api_v1_insights_path

        assert_response :unauthorized
      end

      # ── actionable=1: no measurement-only learning (task one-context-builder) ──

      # A learning the grader banked for `slug`, claimed by `tripped.first`.
      def graded(task_slug, headline:, tripped:)
        task_rows!(task_slug)
        grade = banked(slug: headline, disposition: "not", long_form: "#{task_slug}: #{headline}")
        TaskGrade.create!(task_slug: task_slug, grader: "mason", verdict: TaskGrade::LEARNING, tripped: tripped,
                          learning: "#{task_slug}: #{headline}", graded_at: Time.current, action_grade_id: grade.id)
        grade
      end

      test "[integration] actionable=1 leaves out the slow, costly and gate-count learnings" do
        graded("feed-slow", headline: "slow build", tripped: %w[build_cycle])
        graded("feed-cost", headline: "cost above p90", tripped: %w[cost review_cycle])
        graded("feed-gate", headline: "gate dor failed repeatedly", tripped: %w[gate_failures])
        graded("feed-bounced", headline: "bounced 2 times", tripped: %w[bounces cost])
        banked(slug: "write the failing test first")

        get api_v1_insights_path, params: { actionable: 1 }, headers: @headers

        assert_response :ok
        slugs = response.parsed_body["data"].map { |row| row["slug"] }
        assert_equal [ "bounced 2 times", "write the failing test first" ], slugs.sort
      end

      test "[integration] actionable=1 fills the limit with lessons, not with what it left out" do
        banked(slug: "an older real lesson").update!(updated_at: 2.days.ago)
        3.times { |i| graded("feed-slow-#{i}", headline: "slow build", tripped: %w[build_cycle]) }

        get api_v1_insights_path, params: { actionable: 1, limit: 2 }, headers: @headers

        assert_equal [ "an older real lesson" ], response.parsed_body["data"].map { |row| row["slug"] }
      end

      test "[integration] without the flag the feed is the whole bank, as before" do
        graded("feed-slow-plain", headline: "slow build", tripped: %w[build_cycle])

        get api_v1_insights_path, headers: @headers

        assert_includes response.parsed_body["data"].map { |row| row["slug"] }, "slow build"
      end

      # ── GET /api/v1/insights/clusters ──────────────────────────────────────────

      test "[integration] the clusters read rolls the week's metric learnings up by cause" do
        3.times do |i|
          task_rows!("cluster-dor-#{i}")
          TaskGrade.create!(task_slug: "cluster-dor-#{i}", grader: "mason", verdict: TaskGrade::LEARNING,
                            tripped: %w[gate_failures], facts: { "gate_failures" => { "dor" => 3 } },
                            learning: "cluster-dor-#{i}: gate dor failed repeatedly", graded_at: 1.day.ago)
        end
        task_rows!("cluster-old")
        TaskGrade.create!(task_slug: "cluster-old", grader: "mason", verdict: TaskGrade::LEARNING, tripped: %w[cost],
                          learning: "cluster-old: cost above p90", graded_at: 60.days.ago)

        get "/api/v1/insights/clusters", headers: @headers

        assert_response :ok
        data = response.parsed_body["data"]
        assert_equal 3, data["rows"]
        assert_equal({ "key" => "gate:dor", "count" => 3 }, data["clusters"].sole.slice("key", "count"))
        assert_includes data["report"], "- 3 x gate dor failed 3 times or more"

        get "/api/v1/insights/clusters", params: { all: 1 }, headers: @headers
        assert_equal 4, response.parsed_body.dig("data", "rows")
      end

      test "[integration] the clusters read is bearer-gated" do
        get "/api/v1/insights/clusters"

        assert_response :unauthorized
      end
    end
  end
end

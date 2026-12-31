require "test_helper"

# [integration] The admin gate over HTTP (Api::AgentSessionGate). A request with
# no session answers 403 on an admin endpoint. The shared token still passes the
# admin gate of the doors a machine process works (SHARED_TOKEN_ADMIN_DOORS), and
# a studio session passes neither.
class AdminGateSharedTokenTest < ActionDispatch::IntegrationTest
  setup do
    token = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
    @shared = { "Authorization" => "Bearer #{token}" }
    @admin = bearer(AgentSession.create!(soul: "steffon", tier: "admin", issued_by: "operator_grant"))
    task = Task.create!(title: "Admin Gate Studio", slug: "admin-gate-studio", stage: "building")
    @studio = bearer(AgentSession.issue_studio!(soul: "pokemon", task: task, issued_by: "task_claim"))
    @release = Release.open!
  end

  def bearer(session) = { "Authorization" => "Bearer #{session.token}" }

  # Every admin-only endpoint, as [verb, path, params].
  def admin_only
    [
      [ :patch, api_v1_agent_path(agents(:alex_agent).slug), { config: { "model" => "forged" } } ],
      [ :post, "/api/v1/gates/release/#{@release.slug}/g3_candidate/open", {} ],
      [ :post, "/api/v1/gates/release/#{@release.slug}/g3_candidate/close", { success: true } ],
      [ :post, "/api/v1/releases/#{@release.slug}/events/ship_gate/start", { event: { actor: "avi" } } ],
      [ :post, "/api/v1/releases/#{@release.slug}/events/ship_gate/complete", { event: { actor: "avi", source: "web" } } ],
      [ :post, "/api/v1/releases/#{@release.slug}/events/ship_gate/fail", { event: { actor: "avi" } } ],
      [ :post, api_v1_release_notes_path, { task_slugs: [ tasks(:new_task).slug ], dry_run: true } ],
      [ :patch, api_v1_slug_rename_path(kind: "people", slug: people(:josh_allen).slug), { slug_to: "forged-slug" } ]
    ]
  end

  # One call at each machine door.
  def machine_doors
    [
      [ :get, api_v1_agent_domain_sessions_path, {} ],
      [ :get, api_v1_client_builds_path, {} ],
      [ :get, api_v1_change_builds_path, {} ],
      [ :get, api_v1_work_items_path, {} ],
      [ :post, "/api/v1/devops_shifts/acquire", { lane: "avi", session: "sess-a", nonce: "n1", label: "t" } ],
      [ :post, "/api/v1/releases/#{@release.slug}/conductor_claim", { role: "assembler", session: "sess-a", nonce: "n1" } ]
    ]
  end

  def call(verb, path, params, headers)
    if verb == :get
      get path, params: params, headers: headers
    else
      send(verb, path, params: params, headers: headers, as: :json)
    end
  end

  test "[integration] a request with no session answers 403 on every admin-only endpoint, and writes nothing" do
    counts = -> { [ ReleaseEvent.count, GateRun.count, agents(:alex_agent).reload.config.to_h["model"], people(:josh_allen).reload.slug ] }
    before = counts.call

    admin_only.each do |verb, path, params|
      call(verb, path, params, @shared)

      assert_response :forbidden, "#{verb} #{path}"
      assert_equal "SESSION_FORBIDDEN", response.parsed_body["error_code"], path
      assert_match "this endpoint needs an admin session; the shared token carries no session", response.parsed_body["error"], path
    end

    assert_equal before, counts.call
  end

  test "[integration] a studio session answers 403 on every admin-only endpoint and every machine door" do
    (admin_only + machine_doors).each do |verb, path, params|
      call(verb, path, params, @studio)

      assert_response :forbidden, "#{verb} #{path}"
      assert_match "pokemon holds a studio session", response.parsed_body["error"], path
    end
  end

  test "[integration] control: an admin session passes the gate on every admin-only endpoint" do
    admin_only.each do |verb, path, params|
      call(verb, path, params, @admin)

      assert_not_equal "SESSION_FORBIDDEN", response.parsed_body["error_code"], "#{verb} #{path}: #{response.body}"
      assert_not_equal 403, response.status, "#{verb} #{path}"
    end
  end

  test "[integration] the shared token and an admin session still pass the gate at each machine door" do
    [ @shared, @admin ].each do |headers|
      machine_doors.each do |verb, path, params|
        call(verb, path, params, headers)

        assert_response :success, "#{verb} #{path}: #{response.body}"
      end
    end
  end
end

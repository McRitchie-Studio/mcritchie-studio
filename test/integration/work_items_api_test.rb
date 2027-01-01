require "test_helper"
require_relative "../support/work_queue_fixtures"

# [integration] The work queue's API: what each credential reaches, the holder's
# token, an app's signed request, the ping that says work waits, and the alert.
class WorkItemsApiTest < ActionDispatch::IntegrationTest
  include WorkQueueFixtures

  KEY = "HEALTH_TOKEN_COMMERCIAL_WELDING".freeze

  setup do
    token = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
    @shared = { "Authorization" => "Bearer #{token}" }
    @was = ENV[KEY]
    ENV[KEY] = "cw-key"
  end

  teardown { @was ? ENV[KEY] = @was : ENV.delete(KEY) }

  def call(path, body = {}, headers = @shared)
    post "/api/v1/#{path}", params: body, headers: headers, as: :json
    response.parsed_body
  end

  def signed(body, app: "commercial-welding", key: "cw-key", at: Time.current.to_i)
    raw = body.is_a?(String) ? body : body.to_json
    post "/api/v1/app_work_items", params: raw, headers: {
      "CONTENT_TYPE" => "application/json", "X-Studio-App" => app, "X-Studio-Timestamp" => at.to_s,
      "X-Studio-Signature" => ErrorAlerts::Signature.sign(raw, timestamp: at, token: key)
    }
    response.parsed_body
  end

  test "queue, claim, renew, complete: the token is answered once and the digest never" do
    made = call("work_items", { kind: "runner-check", app: "mcritchie-studio", revision: "1" })
    assert_response :created
    call("work_items", { kind: "runner-check", app: "mcritchie-studio", revision: "1" })
    assert_response :ok

    claim = call("work_items/claim", { worker: "mac-1", kinds: %w[runner-check] })
    token = claim.dig("meta", "claim_token")
    id = claim.dig("data", "id")
    assert_equal made.dig("data", "id"), id
    refute claim.dig("meta", "more")

    call("work_items/#{id}/renew", { claim_token: token })
    assert_response :ok
    call("work_items/#{id}/complete", { claim_token: "wrong", worker: "mac-1" })
    assert_response :conflict
    done = call("work_items/#{id}/complete", { claim_token: token, result: { ok: true, note: "text" } })
    assert_equal [ "done", { "ok" => true } ], done["data"].values_at("status", "result")

    get "/api/v1/work_items/#{id}", headers: @shared
    refute_match(/#{Regexp.escape(token)}|digest/, response.body)
    get "/api/v1/work_items", params: { status: "done" }, headers: @shared
    assert_equal [ id ], response.parsed_body["data"].map { |row| row["id"] }
  end

  test "an empty claim is a normal 200, and a refusal is no ErrorLog" do
    assert_no_difference("ErrorLog.count") do
      assert_nil call("work_items/claim", { worker: "mac-1", kinds: %w[runner-check] })["data"]
      assert_response :ok
      assert_equal "BAD_POINTER", call("work_items", { kind: "lead-notes", app: "commercial-welding", pointer: "Jane Doe" })["error_code"]
      assert_response :unprocessable_entity
      call("work_items", { kind: "lead-notes", app: "commercial-welding", pointer: { a: 1 }, run_after: [ 1 ] })
      assert_response :unprocessable_entity
    end
  end

  test "a builder's session and no credential reach nothing" do
    task = Task.create!(title: "Work Queue Studio", slug: "work-queue-studio", stage: "building")
    studio = { "Authorization" => "Bearer #{AgentSession.issue_studio!(soul: 'pokemon', task: task, issued_by: 'task_claim').token}" }
    item = check_item!
    [ "work_items", "work_items/claim", "work_items/#{item.id}/complete" ].each do |path|
      call(path, {}, studio)
      assert_response :forbidden, path
      call(path, {}, {})
      assert_response :unauthorized, path
    end
  end

  test "an app's signature queues its own kind about its own record, once" do
    body = { kind: "lead-notes", pointer: "lead:42", revision: "3", app: "turf-monster", requested_by: "x" }
    signed(body)
    assert_response :created
    item = WorkItem.sole
    assert_equal [ "commercial-welding", "app:commercial-welding", "lead:42" ], [ item.app, item.requested_by, item.pointer ]
    signed(body)
    assert_response :ok
    assert_equal 1, WorkItem.count
  end

  test "an app's key opens no other kind, no other app, and none of the queue's other calls" do
    assert_equal "UNKNOWN_APP", signed({ kind: "runner-check", revision: "1" })["error_code"]
    signed({ kind: "lead-notes", pointer: "lead:1" }, app: "turf-monster")
    assert_response :unauthorized
    signed({ kind: "lead-notes", pointer: "lead:1" }, key: "guess")
    assert_response :unauthorized
    signed({ kind: "lead-notes", pointer: "lead:1" }, at: 10.minutes.ago.to_i)
    assert_response :unauthorized
    [ "[]", "{" ].each { |raw| signed(raw); assert_response :unprocessable_entity }
    assert_equal 0, WorkItem.count

    call("work_items/claim", { worker: "x", kinds: %w[lead-notes] }, { "Authorization" => "Bearer cw-key" })
    assert_response :unauthorized
  end

  test "the ping says whether work waits, and a broken queue does not cost the ping" do
    ping = -> { call("agent_dispatchers/ping", { worker: "mac-1", host: "mac" }).dig("meta", "work_waiting") }
    refute ping.call
    check_item!
    assert ping.call
    claim!
    refute ping.call

    WorkQueueConfig.current = Object.new
    assert_difference("ErrorLog.count", 1) { refute ping.call }
    assert_response :ok
  end

  def chat_claim(**extra)
    call("agent_messages/claim", { souls: %w[avi], worker: "mac-1", **extra })["meta"]["work_waiting"]
  end

  # Runs the block on each second the long poll waits, and counts them.
  def polling(&each)
    was = Api::V1::AgentMessagesController.long_poll_sleeper
    count = 0
    Api::V1::AgentMessagesController.long_poll_sleeper = lambda do |seconds|
      travel(seconds.seconds, with_usec: true)
      # The fake clock leaves slivers of a second before the deadline: not a wait.
      next if seconds < 0.01

      count += 1
      each&.call(count)
    end
    result = @poll.call
    [ result, count ]
  ensure
    Api::V1::AgentMessagesController.long_poll_sleeper = was
  end

  test "a chat claim that names its job kinds ends when one is due, and any other waits as before" do
    @poll = -> { chat_claim(wait: 15, work_kinds: %w[runner-check lead-sweep]) }
    assert_equal [ true, 3 ], polling { |tick| check_item! if tick == 3 }
    assert_equal true, chat_claim(work_kinds: %w[runner-check])

    [ {}, { work_kinds: %w[lead-notes] }, { work_kinds: %w[unknown] }, { work_kinds: [] } ].each do |asked|
      @poll = -> { chat_claim(wait: 5, **asked) }
      assert_equal [ false, 5 ], polling, asked.inspect
    end
  end

  test "a kind at its limit hints nothing" do
    2.times { |i| sweep_item!(i) }
    held = claim!
    refute chat_claim(work_kinds: %w[lead-sweep])
    held.item.complete!(token: held.token)
    assert chat_claim(work_kinds: %w[lead-sweep])
  end

  test "a broken queue costs a long poll one ErrorLog, not its messages" do
    WorkQueueConfig.current = Object.new
    @poll = -> { chat_claim(wait: 5, work_kinds: %w[runner-check]) }
    assert_difference("ErrorLog.count", 1) { assert_equal [ false, 5 ], polling }
    assert_response :ok
  end

  test "a dead item alerts once, and clears when an operator drops it" do
    item = check_item!
    item.finish!("dead", actor: "hub", detail: { "code" => "timed_out" })
    alert = AgentMessages::FloorAlert.new
    3.times { alert.call }

    incident = AgentMailboxIncident.where(kind: "work_item_dead").sole
    assert_equal item.id.to_s, incident.subject
    assert_match(/Work item dead: ##{item.id} \(runner-check for mcritchie-studio\).*timed_out.*work_items:requeue ID=#{item.id}/,
                 AgentMessages::FloorAlert.alert_text(incident))
    item.drop!(actor: "operator")
    alert.call
    assert incident.reload.resolved_at
    assert_match(/no longer dead/, AgentMessages::FloorAlert.recovery_text(incident))
  end

  # The params Rails logs, for the requests the block makes, and the rendered log.
  def logged
    io = StringIO.new
    payloads = []
    was = ActionController::Base.logger
    ActionController::Base.logger = ActiveSupport::Logger.new(io)
    ActiveSupport::Notifications.subscribed(->(*, payload) { payloads << payload[:params] }, "start_processing.action_controller") { yield }
    [ payloads, io.string ]
  ensure
    ActionController::Base.logger = was
  end

  test "the request log holds no pointer and no revision, whatever their type, and an operator still reads both" do
    body = { kind: "lead-notes", app: "commercial-welding", pointer: "lead:424242", revision: 737373 }
    payloads, log = logged do
      call("work_items", body)
      signed(body.merge(revision: "737373"))
      signed({ kind: "lead-notes", pointer: "Jane Doe", revision: [ "Jane Doe" ], work_item: { pointer: "Jane Doe" } })
    end

    assert_equal 3, payloads.size
    payloads.each { |params| assert_equal %w[[FILTERED] [FILTERED] lead-notes], params.values_at("pointer", "revision", "kind") }
    refute_match(/424242|737373|Jane/, log + payloads.to_s)
    assert_match(/Parameters: /, log)

    item = WorkItem.sole
    assert_equal "lead:424242", call_get("work_items/#{item.id}").dig("data", "pointer")
    assert_includes item.inspect, "lead:424242"
    line = ActionDispatch::Request.new(Rails.application.env_config.merge(Rack::MockRequest.env_for("/api/v1/work_items?pointer=lead:1&revision=2&kind=x")))
    assert_equal "/api/v1/work_items?pointer=[FILTERED]&revision=[FILTERED]&kind=x", line.filtered_path
    global = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    assert_equal({ "pointer" => "x", "revision" => "y" }, global.filter("pointer" => "x", "revision" => "y"))
  end

  def call_get(path)
    get "/api/v1/#{path}", headers: @shared
    response.parsed_body
  end

  test "a fault reading the dead items is reported, resolves nothing, and leaves the dispatcher alert working" do
    check_item!.finish!("dead", actor: "hub")
    alert = AgentMessages::FloorAlert.new
    alert.call
    AgentDispatcher.ping!({ "worker" => "mac-1", "host" => "mac" })
    AgentDispatcher.update_all(last_seen_at: 1.hour.ago)

    announced = false
    alert.define_singleton_method(:dead_item_checks) { |*| raise ActiveRecord::StatementInvalid, "relation is gone" }
    alert.define_singleton_method(:announce) { |now| announced = true; super(now) }
    assert_difference("ErrorLog.count", 1) { alert.call }

    assert announced
    assert AgentMailboxIncident.unresolved.exists?(kind: "dispatcher_silent")
    assert AgentMailboxIncident.unresolved.exists?(kind: "work_item_dead"), "an unread list clears no alert"
    ErrorLog.stub(:capture!, ->(*) { raise "no log either" }) { alert.call }
  end

  test "the minute's job runs the shipped schedules and the sweep" do
    item = check_item!
    item.update!(expires_at: 1.minute.ago)
    WorkQueueTickJob.perform_now
    assert_equal "skipped", item.reload.status
  end
end

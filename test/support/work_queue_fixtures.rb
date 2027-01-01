# The work queue's tests run on kinds of their own, so they hold whatever
# config/work_queue.yml lists. `lead-notes` has the shape piece B needs: queued by
# an app, about a record. `lead-sweep` may not overlap itself. Nothing here reaches production.
module WorkQueueFixtures
  KINDS = {
    "runner-check" => { "handler" => "runner_check", "apps" => %w[mcritchie-studio], "time_limit" => 60,
                        "side_effects" => "none", "result" => %w[ok] },
    "lead-notes" => { "handler" => "runner_check", "apps" => %w[commercial-welding turf-monster],
                      "enqueue_by" => %w[commercial-welding], "daily_cap" => 3, "pointer" => %w[lead], "tools" => %w[WebSearch],
                      "time_limit" => 900, "side_effects" => "posts notes to the app", "priority" => 5,
                      "result" => %w[ok notes] },
    "lead-sweep" => { "handler" => "runner_check", "apps" => %w[commercial-welding], "time_limit" => 900, "max_running" => 1,
                      "side_effects" => "none", "result" => %w[ok] }
  }.freeze

  def self.config(schedules: {}) = WorkQueueConfig.new("kinds" => KINDS, "schedules" => schedules)

  def self.included(base)
    base.setup { WorkQueueConfig.current = WorkQueueFixtures.config }
    base.teardown { WorkQueueConfig.current = nil }
  end

  def check_item!(revision = SecureRandom.random_number(10**12), **options)
    WorkItem.enqueue!(kind: "runner-check", app: "mcritchie-studio", revision: revision, requested_by: "test", **options).item
  end

  def sweep_item!(revision)
    WorkItem.enqueue!(kind: "lead-sweep", app: "commercial-welding", revision: revision, requested_by: "test").item
  end

  def claim!(worker: "mac-1", kinds: KINDS.keys, **options) = WorkItem.claim!(worker: worker, kinds: kinds, **options)

  def assert_refused(code, &)
    assert_equal code, assert_raises(WorkItem::Refused, &).code
  end
end

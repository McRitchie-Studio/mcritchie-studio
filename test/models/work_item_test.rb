require "test_helper"
require_relative "../support/work_queue_fixtures"

# [unit] WorkItem: the key, the claim, the lease, the fencing token, the attempt
# cap, and the shapes that keep record text out.
class WorkItemTest < ActiveSupport::TestCase
  include WorkQueueFixtures

  LAPSED = WorkItem::LEASE + 1.second

  def lead!(id = 42, **options)
    WorkItem.enqueue!(**{ kind: "lead-notes", app: "commercial-welding", pointer: "lead:#{id}", requested_by: "test" }, **options)
  end

  test "the database's status list is the model's" do
    check = WorkItem.connection.check_constraints(:work_items).find { |c| c.name == "work_items_status_known" }
    assert_equal WorkItem::STATUSES, check.expression.scan(/'([a-z]+)'/).flatten
  end

  test "the same event is one item; a new revision, record or app is another" do
    first = lead!(42, revision: "1")
    again = lead!(42, revision: "1")

    assert first.created
    refute again.created
    assert_equal first.item, again.item
    assert_equal 4, [ first, lead!(42, revision: "2"), lead!(43, revision: "1"), lead!(42, revision: "1", app: "turf-monster") ].map(&:item).uniq.size
    assert_equal 1, first.item.events.count
  end

  test "a finished event stays known, so it does not run again" do
    item = check_item!(7)
    claimed = claim!
    claimed.item.complete!(token: claimed.token)

    assert_equal item, check_item!(7)
    assert_nil claim!.item
  end

  test "a kind at its limit gives no second item, on any Mac, until the first one ends" do
    sweeps = 2.times.map { |i| sweep_item!(i) }
    first = claim!
    refute first.more
    refute WorkItem.waiting?(kinds: %w[lead-sweep])
    assert_nil claim!(worker: "mac-2").item
    assert_equal "runner-check", check_item!.then { claim!(worker: "mac-2").item.kind }, "another kind is free"

    first.item.complete!(token: first.token)
    assert_equal sweeps.last, claim!(worker: "mac-2").item
  end

  test "a lapsed claim of a limited kind is taken over, and still counts" do
    sweeps = 2.times.map { |i| sweep_item!(i) }
    first = claim!
    second = claim!(worker: "mac-2", now: LAPSED.from_now)

    assert_equal [ sweeps.first, 2 ], [ second.item, second.item.attempts ]
    assert_nil claim!(worker: "mac-3", now: LAPSED.from_now).item
    assert_refused("NOT_HOLDER") { first.item.reload.renew!(token: first.token) }
  end

  test "a customer's words fit in no field, and no refusal repeats them" do
    text = "Jane Doe jane@example.com 555 1212"
    { "UNKNOWN_KIND" => { kind: text }, "UNKNOWN_APP" => { app: text }, "BAD_POINTER" => { pointer: text },
      "BAD_REVISION" => { revision: text }, "BAD_RUN_AFTER" => { run_after: text } }.each do |code, field|
      error = assert_raises(WorkItem::Refused, code) { lead!(1, **field) }
      assert_equal code, error.code
      refute_match(/jane/i, error.message)
    end
    %w[lead:jane-doe lead: customer:5 lead:5;x].each { |pointer| assert_refused("BAD_POINTER") { lead!(1, pointer: pointer) } }
    assert_refused("BAD_POINTER") { check_item!(1, pointer: "lead:5") }
    assert_refused("WORKER_REQUIRED") { claim!(worker: text) }

    lead!
    claimed = claim!
    claimed.item.complete!(token: claimed.token, result: { "ok" => true, "notes" => text, "name" => text })
    assert_equal({ "ok" => true }, claimed.item.reload.result)

    check_item!
    claimed = claim!
    assert_refused("UNKNOWN_CODE") { claimed.item.release!(token: claimed.token, code: text) }
    claimed.item.release!(token: claimed.token, code: "handler_failed", error: text)
    refute_match(/jane/i, WorkItem.all.map { |item| item.as_api_json(events: true) }.to_json)
  end

  test "an item with neither a record nor a revision is refused" do
    assert_refused("KEY_REQUIRED") { check_item!(nil) }
  end

  test "an app queues only the kinds that name it, for itself, up to the daily cap" do
    assert_refused("NOT_ALLOWED") { lead!(1, app: "turf-monster", by_app: "turf-monster") }
    assert_refused("NOT_ALLOWED") { lead!(1, app: "turf-monster", by_app: "commercial-welding") }
    3.times { |i| assert lead!(i, by_app: "commercial-welding").created }
    assert_refused("DAILY_CAP") { lead!(9, by_app: "commercial-welding") }
    refute lead!(0, by_app: "commercial-welding").created, "a known event is still answered"
    travel(1.day) { assert lead!(9, by_app: "commercial-welding").created }
  end

  test "the claim takes the highest priority, then the oldest, and never one that is not due or not asked for" do
    old = check_item!(1, run_after: 1.hour.ago)
    check_item!(2, run_after: 1.hour.from_now)
    lead = lead!.item

    assert_nil claim!(kinds: %w[retired]).item
    first = claim!
    assert_equal [ lead, true ], [ first.item, first.more ]
    second = claim!
    assert_equal [ old, false ], [ second.item, second.more ]
    assert_nil claim!.item
  end

  test "a lapsed lease is taken over under a new token, and the old token then changes nothing" do
    item = check_item!
    dead = claim!(worker: "same-name")
    assert_nil claim!(worker: "same-name", now: WorkItem::LEASE.from_now - 5.seconds).item, "the lease still holds"

    travel LAPSED do
      taker = claim!(worker: "same-name")
      assert_equal item, taker.item
      refute_equal dead.token, taker.token
      before = item.reload.attributes

      assert_refused("NOT_HOLDER") { dead.item.renew!(token: dead.token) }
      assert_refused("NOT_HOLDER") { dead.item.complete!(token: dead.token, result: { "ok" => false }) }
      assert_refused("NOT_HOLDER") { dead.item.release!(token: dead.token, code: "handler_failed") }
      assert_equal before, item.reload.attributes

      assert_equal :completed, taker.item.complete!(token: taker.token, result: { "ok" => true })
      assert_refused("NOT_HOLDER") { dead.item.complete!(token: dead.token, result: { "ok" => false }) }
      assert_equal({ "ok" => true }, item.reload.result)
      assert_equal %w[queued claimed lease_expired claimed completed], item.events.map(&:kind)
    end
  end

  test "no token, a blank one or a wrong one opens nothing" do
    check_item!
    item = claim!.item
    [ nil, "", "guess", item.claim_digest ].each { |token| assert_refused("NOT_HOLDER") { item.renew!(token: token) } }
    refute_includes item.as_api_json(events: true).to_json, item.claim_digest
  end

  test "a renewal extends the lease and keeps one event" do
    check_item!
    claimed = claim!
    travel(5.minutes) { claimed.item.renew!(token: claimed.token) }
    travel(8.minutes) { claimed.item.renew!(token: claimed.token) }

    travel(LAPSED) { assert_nil claim!.item }
    assert_equal({ "renewals" => 2 }, claimed.item.events.where(kind: "lease_renewed").sole.detail)
  end

  test "a completion repeated under the same token is one completion" do
    check_item!
    claimed = claim!

    assert_equal %i[completed already_completed], 2.times.map { claimed.item.complete!(token: claimed.token) }
    assert_equal 1, claimed.item.events.where(kind: "completed").count
  end

  test "a failed job waits, is tried three times, and is then dead" do
    item = check_item!
    [ 1.minute, 5.minutes ].each do |delay|
      claimed = claim!
      claimed.item.release!(token: claimed.token, code: "handler_failed", error: "Net::ReadTimeout")
      assert_nil claim!.item
      travel delay + 1.second
    end
    claimed = claim!
    claimed.item.release!(token: claimed.token, code: "timed_out")

    assert_equal [ "dead", 3 ], [ item.reload.status, item.attempts ]
    travel 1.day
    assert_nil claim!.item
  end

  test "a refund code returns the attempt, three times and no more" do
    item = check_item!
    attempts = 4.times.map do
      claimed = claim!
      claimed.item.release!(token: claimed.token, code: "usage_limit")
      travel 6.minutes
      item.reload.attempts
    end
    assert_equal [ 0, 0, 0, 1 ], attempts
  end

  test "a job given back by a stopping worker is free at once" do
    check_item!
    claimed = claim!
    claimed.item.release!(token: claimed.token, code: "worker_stopping")
    assert_equal claimed.item, claim!(worker: "mac-2").item
  end

  test "the sweep buries a lease that lapsed on the last attempt, and forgets old finished rows" do
    item = check_item!
    3.times { claim!; travel LAPSED }
    assert_nil claim!.item
    WorkItem.sweep!
    assert_equal "dead", item.reload.status
    assert_equal "lease_lapsed", item.events.last.detail["code"]

    done = check_item!
    claimed = claim!
    done.complete!(token: claimed.token) if claimed.item == done
    travel WorkItem::RETAIN + 1.day
    WorkItem.sweep!
    refute WorkItem.exists?(done.id)
    assert WorkItem.exists?(item.id), "a dead item waits for an operator"
  end

  test "an operator requeues or drops a dead item, and only a dead one" do
    item = check_item!
    assert_refused("NOT_DEAD") { item.drop!(actor: "operator") }
    item.finish!("dead", actor: "hub")
    item.requeue!(actor: "operator")
    assert_equal item, claim!.item
    item.reload.finish!("dead", actor: "hub")
    item.drop!(actor: "operator")
    assert_equal "dropped", item.reload.status
  end
end

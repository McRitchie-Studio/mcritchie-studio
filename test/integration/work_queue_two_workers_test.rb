require "test_helper"
require "puma"
require "puma/server"
require_relative "../support/work_queue_fixtures"

# [integration] Two Macs, one queue: two dispatcher PROCESSES over HTTP against one
# hub, and the database deciding. Transactional tests are off, so FOR UPDATE SKIP
# LOCKED is really exercised; every row made here is removed.
class WorkQueueTwoWorkersTest < ActiveSupport::TestCase
  include WorkQueueFixtures

  self.use_transactional_tests = false

  WORKER = Rails.root.join("test/support/work_queue_worker.rb").to_s

  setup do
    clean
    @server = Puma::Server.new(Rails.application, nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    port = @server.add_tcp_listener("127.0.0.1", 0).addr[1]
    @url = "http://127.0.0.1:#{port}"
    @server.run
    @token = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
    @workers = {}
  end

  teardown do
    @workers.each_value do |w|
      Process.kill("KILL", w[:pid]) rescue nil # rubocop:disable Style/RescueModifier
      Process.wait(w[:pid]) rescue nil # rubocop:disable Style/RescueModifier
    end
    @server.stop(true)
    clean
  end

  def clean
    WorkItem.delete_all
    AgentDispatcher.where("worker_id LIKE 'twin-%'").delete_all
    LegacyAuthUse.delete_all
  end

  def start(name, seconds: 0.05, ok: true, idle: 0.1)
    log = Tempfile.new(name)
    pid = Process.spawn({ "TEST_TOKEN" => @token }, RbConfig.ruby, WORKER, @url, name, seconds.to_s, ok.to_s, idle.to_s, out: log.path, err: log.path)
    @workers[name] = { pid: pid, log: log }
  end

  def signal(name, sig) = Process.kill(sig, @workers.fetch(name)[:pid])
  def log(name) = File.read(@workers.fetch(name)[:log].path)

  def wait_for(what, seconds: 40)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    # Uncached: the rows change in other processes, which this thread's query
    # cache cannot see.
    until WorkItem.uncached { yield }
      flunk "#{what} never happened\n#{@workers.keys.map { |n| "#{n}:\n#{log(n)}" }.join}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.05
    end
  end

  test "two workers finish every item once, and both take some" do
    items = 40.times.map { |i| check_item!(i) }
    start("twin-a")
    start("twin-b")
    wait_for("40 done") { WorkItem.where(status: "done").count == 40 }

    kinds = WorkItemEvent.where(work_item: items).group(:kind).count
    assert_equal({ "queued" => 40, "claimed" => 40, "completed" => 40 }, kinds)
    share = WorkItem.group(:claimed_by).count
    assert_equal %w[twin-a twin-b], share.keys.sort
    assert_operator share.values.min, :>=, 5, share.inspect
  end

  test "an idle worker, in its 20-second chat poll, starts a new job within seconds" do
    start("twin-a", idle: 20)
    wait_for("the first ping") { AgentDispatcher.exists?(worker_id: "twin-a") }
    times = 5.times.map do |i|
      sleep 1.1 + (i * 0.23) # a different point of the one-second tick each time
      item = check_item!(i)
      wait_for("the pickup") { item.reload.claimed_at }
      wait_for("the end", seconds: 10) { item.reload.status == "done" }
      item.claimed_at - item.created_at
    end
    puts "pickup: #{times.map { |t| t.round(2) }.join(', ')} s" if ENV["SHOW_TIMES"]
    assert_operator times.max, :<, 5, times.inspect
  end

  test "of a kind limited to one, two workers never hold two" do
    items = 12.times.map { |i| sweep_item!(i) }
    start("twin-a")
    start("twin-b")
    wait_for("12 done") { WorkItem.where(status: "done").count == 12 }

    trail = WorkItemEvent.where(work_item: items, kind: %w[claimed completed]).order(:id).pluck(:kind)
    assert_equal %w[claimed completed] * 12, trail, "each claim follows the last one's end"
  end

  test "eight claims at the same instant on a kind limited to one take one item" do
    5.times do |round|
      8.times { |i| sweep_item!((round * 10) + i) }
      gate = Queue.new
      threads = 4.times.map do |i|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            gate.pop
            2.times.map { WorkItem.claim!(worker: "twin-#{i}", kinds: %w[runner-check lead-sweep]).item }
          end
        end
      end
      4.times { gate << :go }
      assert_equal 1, threads.flat_map(&:value).compact.size
      WorkItem.delete_all
    end
  end

  # The takeover's two halves. The lease is wound back instead of waited out.
  def held_by_a(ok:, seconds:)
    item = check_item!(1)
    start("twin-a", seconds: seconds, ok: ok)
    wait_for("the claim") { item.reload.claimed_by == "twin-a" }
    item
  end

  def lapse!(item)
    item.update!(lease_expires_at: 1.second.ago)
    start("twin-b")
    wait_for("the takeover") { item.reload.status == "done" }
    assert_equal [ "twin-b", 2, { "ok" => true } ], [ item.claimed_by, item.attempts, item.result ]
  end

  test "a worker killed mid-job loses it, and the other finishes it" do
    item = held_by_a(ok: false, seconds: 60)
    signal("twin-a", "KILL")
    lapse!(item)
    assert_equal %w[queued claimed lease_expired claimed completed], item.events.map(&:kind)
  end

  test "a worker that slept through its lease wakes with a result, and is refused" do
    item = held_by_a(ok: false, seconds: 1)
    signal("twin-a", "STOP")
    lapse!(item)
    before = item.attributes
    sleep 1

    signal("twin-a", "CONT")
    wait_for("the late report") { log("twin-a").include?("work ##{item.id} dropped: the board refused its report (NOT_HOLDER)") }
    assert_equal before, item.reload.attributes
    assert_equal 1, item.events.where(kind: "completed").count
  end

  test "eight claims at the same instant take eight different items" do
    8.times { |i| check_item!(i) }
    gate = Queue.new
    threads = 4.times.map do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          2.times.map { WorkItem.claim!(worker: "twin-#{i}", kinds: %w[runner-check]).item&.id }
        end
      end
    end
    4.times { gate << :go }
    ids = threads.flat_map(&:value)
    assert_equal WorkItem.ids.sort, ids.compact.sort
  end

  test "one event queued by four callers at once is one item" do
    gate = Queue.new
    threads = 4.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          check_item!(99).id
        end
      end
    end
    4.times { gate << :go }
    assert_equal 1, threads.map(&:value).uniq.size
    assert_equal [ 1, 1 ], [ WorkItem.count, WorkItemEvent.count ]
  end
end

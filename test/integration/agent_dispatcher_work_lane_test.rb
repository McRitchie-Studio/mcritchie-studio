require "test_helper"
require_relative "../support/agent_message_fixtures"
require_relative "../support/agent_mailbox_in_process_api"
require_relative "../support/work_queue_fixtures"
require Rails.root.join("bin/lib/agent_dispatcher").to_s
require Rails.root.join("bin/lib/agent_work_lane").to_s

# [integration] bin/dispatcher's work lane beside its chat lane, against the real
# API in process: the shared cap, chat first, a standby, and what a failing,
# hanging or raising lane does to chat (nothing). The lane's steps run inline here,
# because the test's API session is not thread-safe; the hung-board test uses real
# threads and a stub client.
class AgentDispatcherWorkLaneTest < ActionDispatch::IntegrationTest
  include AgentMessageFixtures
  include WorkQueueFixtures

  DONE = JSON.generate("outcome" => "done", "result" => { "ok" => true })
  Finished = Struct.new(:alive?)
  INLINE = lambda do |&work|
    work.call
    Finished.new(false)
  end

  # A handler or a Claude that answers when told to.
  class Gate
    attr_reader :calls

    def initialize(answer, status: 0, open: true)
      @answer, @status, @open = answer, status, open
      @calls = Queue.new
      @queue = Queue.new
    end

    def open!(count = 20) = count.times { @queue << :go }

    def call(argv, stdin:, timeout:, chdir:, on_pid: nil)
      return [ "board", 0 ] if stdin.nil?

      @calls << { argv: argv, stdin: stdin, timeout: timeout }
      @queue.pop unless @open
      [ @answer, @status, "" ]
    end
  end

  setup do
    token = Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
    @api = AgentMailboxInProcessApi.new(self, token)
    @out = StringIO.new
    @now = Time.now
    @sleeps = []
  end

  def lane(runner: Gate.new(DONE), client: AgentMailbox::WorkClient.new(api: @api), threader: INLINE)
    AgentMailbox::WorkLane.new(client: client, config: WorkQueueFixtures.config, runner: runner, threader: threader)
  end

  def dispatcher(work, claude: Gate.new("Two tasks."), worker: "disp-1", **options)
    AgentMailbox::Dispatcher.new(client: AgentMailbox::Client.new(api: @api), souls: %w[alex avi], worker: worker, runner: claude,
                                 claude_cmd: %w[fake-claude], out: @out, clock: -> { @now }, sleeper: ->(s) { @sleeps << s },
                                 idle_wait: 0, busy_wait: 0, version: "test", work_lane: work, **options)
  end

  def drive(disp, ticks: 300)
    ticks.times do
      disp.tick
      return if yield

      sleep 0.01
    end
    flunk "condition never held; log:\n#{@out.string}"
  end

  # Its kind may run 15 minutes, so the fake clock can move without it being overdue.
  def long_item!(id = 1)
    WorkItem.enqueue!(kind: "lead-notes", app: "commercial-welding", pointer: "lead:#{id}", requested_by: "test").item
  end

  def answered?(*messages) = messages.all? { |m| m.reload.status == "completed" }

  test "it works jobs beside messages, and logs ids and kinds only" do
    items = 4.times.map { check_item! }
    message = agent_message!(soul: "alex")
    disp = dispatcher(lane)

    drive(disp) { items.all? { |i| i.reload.status == "done" } && answered?(message) }

    assert_equal [ { "ok" => true } ], items.map(&:result).uniq
    assert_equal %w[disp-1], items.map(&:claimed_by).uniq
    assert_match(/work ##{items.first.id} claimed \(runner-check, attempt 1\)/, @out.string)
  end

  # Every call the dispatcher makes, as [path, body].
  def record_calls
    calls = []
    @api.define_singleton_method(:http_json) do |method, path, body, bearer:|
      calls << [ path, body ]
      super(method, path, body, bearer: bearer)
    end
    calls
  end

  def job_claims(calls) = calls.count { |path, _| path.end_with?("work_items/claim") }
  def asks(calls) = calls.count { |_, body| body.to_h["work_kinds"] }

  test "an idle lane makes no request of its own: the chat claim carries the news" do
    calls = record_calls
    disp = dispatcher(lane)
    10.times { disp.tick }
    assert_equal [ 0, 10 ], [ job_claims(calls), asks(calls) ]

    check_item!
    3.times { disp.tick }
    assert_equal "claimed", WorkItem.sole.status unless WorkItem.sole.status == "done"
    drive(disp) { WorkItem.sole.status == "done" }
    assert_equal 1, job_claims(calls), "one item, one claim, no empty one after it"
  end

  test "a hint that never leads to a job does not spin the poll" do
    check_item!
    calls = record_calls
    client = AgentMailbox::WorkClient.new(api: @api)
    empty = 0
    client.define_singleton_method(:claim_work) { |**| empty += 1; { "data" => nil } }
    message = agent_message!(soul: "alex")
    disp = dispatcher(lane(client: client))

    60.times { disp.tick }
    limit = AgentMailbox::WorkLane::MISS_LIMIT
    assert_equal limit, empty
    assert_operator asks(calls), :<=, limit + 1
    drive(disp) { answered?(message) }

    @now += AgentMailbox::WorkLane::HINT_REST + 1
    60.times { disp.tick }
    assert_operator empty, :<=, limit + 1, "one more try after each rest"
  end

  test "it asks for no hint it could not act on" do
    calls = record_calls
    jobs = Gate.new(DONE, open: false)
    disp = dispatcher(lane(runner: jobs))
    3.times { check_item! }
    drive(disp) { WorkItem.where(status: "claimed").count == 2 }
    calls.clear
    10.times { disp.tick }
    assert_equal [ 0, 0 ], [ asks(calls), job_claims(calls) ], "two jobs run, so a third may wait"
    jobs.open!
    drive(disp) { WorkItem.where(status: "done").count == 3 }

    calls.clear
    failing = dispatcher(lane(runner: Gate.new("", status: 1)), worker: "disp-2")
    check_item!
    drive(failing) { WorkItem.where(status: "queued", attempts: 1).exists? }
    WorkItem.update_all(run_after: 1.minute.ago)
    calls.clear
    10.times { failing.tick }
    assert_equal 0, job_claims(calls), "its kind rests here"
    refute(calls.any? { |_, body| Array(body["work_kinds"]).include?("runner-check") })
  end

  test "a standby asks about jobs every few seconds, and only while it could take one" do
    AgentDispatcher.ping!({ "worker" => "mac-1", "host" => "mac" })
    AgentDispatcher.ping!({ "worker" => "mini-0", "host" => "mini" })
    AgentDispatcher.set_role!(host: "mini", role: "standby", domains: %w[none])
    message = agent_message!(soul: "alex")
    calls = record_calls
    disp = dispatcher(lane, worker: "mini-1", host: "mini")
    disp.instance_variable_set(:@idle_wait, 20)

    4.times { disp.tick }
    assert_equal [ 3 ], @sleeps.uniq
    assert_equal 4, asks(calls)
    check_item!
    drive(disp) { WorkItem.sole.status == "done" }
    assert_equal "received", message.reload.status

    @sleeps.clear
    calls.clear
    disp.instance_variable_get(:@work).hold
    3.times { disp.tick }
    assert_equal [ [ 20 ], 0 ], [ @sleeps.uniq, calls.count { |path, _| path.include?("claim") } ]
  end

  test "jobs never fill the cap: at most two run, and a waiting chat always finds a slot" do
    6.times { check_item! }
    jobs = Gate.new(DONE, open: false)
    claude = Gate.new("Answer.", open: false)
    disp = dispatcher(lane(runner: jobs), claude: claude)

    10.times { disp.tick }
    assert_equal 2, WorkItem.where(status: "claimed").count

    messages = 5.times.map { agent_message!(soul: "alex") }
    10.times { disp.tick }
    assert_equal 3, disp.runs.size, "2 jobs + 3 chats share the cap of 5"
    jobs.open!
    drive(disp) { disp.runs.size == 5 }
    assert_equal 0, WorkItem.where(status: "claimed").count, "with chats waiting, no job takes a freed slot"
    claude.open!
    drive(disp) { answered?(*messages) && WorkItem.where(status: "done").count == 6 }
  end

  test "with four chats running, a job leaves the last slot to the next chat" do
    check_item!
    4.times { agent_message!(soul: "alex") }
    claude = Gate.new("Answer.", open: false)
    disp = dispatcher(lane, claude: claude)
    WorkItem.update_all(run_after: 1.hour.from_now)
    8.times { disp.tick }
    WorkItem.update_all(run_after: 1.minute.ago)
    @now += 61
    8.times { disp.tick }

    assert_equal [ 4, "queued" ], [ disp.runs.size, WorkItem.sole.status ]
    claude.open!
    drive(disp) { WorkItem.sole.status == "done" }
  end

  test "a standby works jobs and leaves chat to the primary, and does not spin when the primary is gone" do
    AgentDispatcher.ping!({ "worker" => "mac-1", "host" => "mac" })
    AgentDispatcher.ping!({ "worker" => "mini-0", "host" => "mini" })
    AgentDispatcher.set_role!(host: "mini", role: "standby", domains: %w[none])
    item = check_item!
    message = agent_message!(soul: "alex")
    disp = dispatcher(lane, worker: "mini-1", host: "mini")

    drive(disp) { item.reload.status == "done" }
    assert_equal [ "mini-1", "received" ], [ item.claimed_by, message.reload.status ]

    AgentDispatcher.where(host: "mac").update_all(last_seen_at: 1.hour.ago)
    @now += 61
    disp.tick
    @sleeps.clear
    5.times { disp.tick }
    assert_equal 5, @sleeps.size, "each empty answer to a standby is followed by a wait"
    assert_equal "received", message.reload.status
  end

  test "a failing job is given back, its kind rests, and chat goes on" do
    item = check_item!
    message = agent_message!(soul: "alex")
    disp = dispatcher(lane(runner: Gate.new("a customer's words", status: 1)))

    drive(disp) { item.reload.events.any? { |e| e.kind == "released" } && answered?(message) }

    assert_equal [ "queued", 1, "handler_failed" ], [ item.status, item.attempts, item.events.last.detail["code"] ]
    refute disp.paused?, "a job's failure never pauses chat"
    refute_match(/customer/, @out.string + item.as_api_json(events: true).to_json)
    item.update!(run_after: 1.minute.ago)
    @now += 61
    5.times { disp.tick }
    assert_equal 1, item.reload.attempts, "this Mac leaves the kind alone for a while"
  end

  test "a Claude limit in a job returns the attempt and pauses jobs, not chat" do
    item = check_item!
    disp = dispatcher(lane(runner: Gate.new(JSON.generate("outcome" => "usage_limit", "reset_at" => 2.hours.from_now.utc.iso8601))))
    drive(disp) { item.reload.refunds == 1 }

    assert_equal 0, item.attempts
    message = agent_message!(soul: "alex")
    item.update!(run_after: 1.minute.ago)
    @now += 61
    drive(disp) { answered?(message) }
    assert_equal "queued", item.reload.status
  end

  test "a job whose claim was taken over stops, and its result changes nothing" do
    item = long_item!
    jobs = Gate.new(DONE, open: false)
    disp = dispatcher(lane(runner: jobs))
    drive(disp) { item.reload.status == "claimed" }

    item.update!(lease_expires_at: 1.second.ago)
    taker = claim!(worker: "mac-2")
    @now += AgentMailbox::WorkLane::RENEW_EVERY + 1
    disp.tick
    assert_match(/work ##{item.id} dropped: its claim is over \(NOT_HOLDER\)/, @out.string)

    jobs.open!
    5.times { disp.tick }
    assert_equal [ "claimed", "mac-2" ], item.reload.values_at(:status, :claimed_by)
    assert_equal :completed, item.complete!(token: taker.token)
  end

  test "a result the board did not take is sent again, not run again" do
    item = check_item!
    client = AgentMailbox::WorkClient.new(api: @api)
    failures = [ 503, nil ]
    client.define_singleton_method(:complete_work) do |id, **rest|
      failures.empty? ? super(id, **rest) : raise(AgentMailbox::ApiError.new("down", status: failures.shift))
    end
    jobs = Gate.new(DONE)
    disp = dispatcher(lane(runner: jobs, client: client))
    drive(disp) do
      @now += 31
      item.reload.status == "done"
    end
    assert_equal 1, jobs.calls.size
  end

  test "a board that hangs on every job call delays no chat" do
    stuck = Queue.new
    client = Object.new
    client.define_singleton_method(:claim_work) { |**| stuck.pop }
    check_item!
    messages = 3.times.map { agent_message!(soul: "alex") }
    disp = dispatcher(lane(client: client, threader: ->(&work) { Thread.new(&work) }))

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    drive(disp) { answered?(*messages) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
    assert_equal 1, stuck.num_waiting, "the lane's one thread is still stuck, and nothing else is"
  ensure
    stuck << nil
  end

  test "a lane that raises anything is switched off, and chat goes on" do
    %i[beat hear slots wanted hint claiming?].each do |broken|
      work = lane
      work.define_singleton_method(broken) { |*, **| raise NoMethodError, "bug" }
      message = agent_message!(soul: "alex")
      disp = dispatcher(work, worker: "disp-#{broken}")
      drive(disp) { answered?(message) }
      assert_match(/work lane off after NoMethodError; chat goes on/, @out.string)
      @out.truncate(0)
    end
  end

  test "a queue config that will not load leaves a dispatcher with chat only" do
    config = Object.new
    assert_nil AgentMailbox::WorkLane.build(out: @out, client: nil, config: config)
    assert_match(/work lane off: it could not start \(NoMethodError\)/, @out.string)
  end

  test "new code waits for a running job while chat is answered, up to the hold" do
    item = long_item!
    jobs = Gate.new(DONE, open: false)
    digest = "old"
    disp = dispatcher(lane(runner: jobs), fingerprint: -> { digest })
    drive(disp) { item.reload.status == "claimed" }

    digest = "new"
    message = agent_message!(soul: "alex")
    3.times { @now += 61; disp.tick }
    refute disp.stopping?
    drive(disp) { answered?(message) }
    long_item!(2)
    @now += 61
    3.times { disp.tick }
    assert_equal 1, WorkItem.where(status: "claimed").count, "no new job on the old code"

    jobs.open!
    drive(disp) { item.reload.status == "done" }
    @now += 61
    disp.tick
    assert disp.restarting?

    stuck = dispatcher(lane(runner: Gate.new(DONE, open: false)), worker: "disp-2", fingerprint: -> { digest })
    drive(stuck) { WorkItem.where(status: "claimed").exists? }
    digest = "newer"
    2.times { @now += 61; stuck.tick }
    refute stuck.stopping?
    @now += AgentMailbox::Dispatcher::WORK_HOLD
    stuck.tick
    assert stuck.restarting?, "a job that will not end holds new code back only so long"
  end

  test "a stop gives a running job back at once, with its attempt" do
    item = check_item!
    runner = AgentMailbox.method(:run_command)
    work = AgentMailbox::WorkLane.new(client: AgentMailbox::WorkClient.new(api: @api), config: WorkQueueFixtures.config, runner: runner,
                                      command: [ RbConfig.ruby, "-e", "sleep 60" ], threader: INLINE)
    disp = dispatcher(work)
    drive(disp) { item.reload.status == "claimed" }
    sleep 0.2

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    disp.stop!
    disp.shutdown
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
    assert_equal [ "queued", 0 ], item.reload.values_at(:status, :attempts)
    assert_equal "worker_stopping", item.events.last.detail["code"]
    assert_empty AgentMailbox::Children.pids
  end
end

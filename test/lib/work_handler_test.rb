require "test_helper"
require "open3"
require Rails.root.join("bin/lib/agent_work_lane").to_s
require Rails.root.join("bin/lib/work_handler").to_s

# [unit] bin/work-handler and what the lane reads from it.
class WorkHandlerTest < ActiveSupport::TestCase
  BIN = Rails.root.join("bin/work-handler").to_s

  def outcome(output, status = 0) = AgentMailbox::WorkLane.read_outcome(output, status)

  def with_handler(name, &body)
    WorkHandler.stub(:load, ->(_) { Struct.new(:body) { def call(item) = body.call(item) }.new(body) }) { WorkHandler.run(name, {}) }
  end

  test "the runner-check answers done, and an unknown handler or a bad item exits 2" do
    out, _, status = Open3.capture3(BIN, "runner_check", stdin_data: "{}")
    assert_equal [ "done", { "ok" => true } ], outcome(out, status.exitstatus).to_h.values_at(:code, :result)
    [ [ "../agent_mailbox", "{}" ], [ "nope", "{}" ], [ "runner_check", "not json" ] ].each do |name, stdin|
      out, _, status = Open3.capture3(BIN, name, stdin_data: stdin)
      assert_equal [ "", 2 ], [ out, status.exitstatus ]
    end
  end

  test "an error becomes its class, never its message" do
    failed = with_handler("x") { |_| raise ArgumentError, "Jane Doe" }
    assert_equal({ "outcome" => "handler_failed", "error" => "ArgumentError", "fault" => "item" }, failed)
    assert_equal({ "outcome" => "signed_out" }, with_handler("x") { |_| raise WorkHandler::SignedOut })
    reset = Time.utc(2027, 1, 1)
    limited = with_handler("x") { |_| raise WorkHandler::UsageLimit.new(reset_at: reset) }
    assert_equal [ "usage_limit", reset ], outcome(JSON.generate(limited)).to_h.values_at(:code, :reset_at)
  end

  test "the lane reads every other answer as a failure" do
    assert_equal "timed_out", outcome("", nil).code
    assert_equal "handler_failed", outcome('{"outcome":"done"}', 1).code
    [ "", "[]", "3", "{}", '{"outcome":"dead"}', '{"outcome":"usage_limit","reset_at":"soon"}' ].each do |bad|
      assert_equal "bad_answer", outcome(bad).code, bad
    end
  end

  test "a failure says whose it is: the item's when the handler ran, the kind's when it could not" do
    fault = ->(answer) { outcome(JSON.generate(answer)).item_fault? }
    assert fault.call(with_handler("x") { |_| raise "this record is odd" })
    assert outcome("", nil).item_fault?, "a job past its time limit"

    refute fault.call(with_handler("x") { |_| raise NotImplementedError })
    refute fault.call(with_handler("x") { |_| raise WorkHandler::NotReady, "no credential" })
    unloadable = WorkHandler.stub(:load, ->(_) { raise NameError, "uninitialized constant" }) { WorkHandler.run("x", {}) }
    assert_equal({ "outcome" => "handler_failed", "error" => "NameError", "fault" => "kind" }, unloadable)
    refute fault.call(unloadable)
    [ [ "", 1 ], [ "", 127 ], [ "not json", 0 ] ].each { |output, status| refute outcome(output, status).item_fault? }
  end

  # A handler running a child of its own that ignores TERM, as a Claude might.
  JOB = <<~RUBY
    require #{Rails.root.join("bin/lib/work_handler").to_s.inspect}
    def WorkHandler.load(_)
      Object.new.tap do |handler|
        def handler.call(_item)
          AgentMailbox.run_command([ RbConfig.ruby, "--disable-gems", "-e", "trap('TERM', 'IGNORE'); sleep 120" ],
                                   stdin: "", timeout: 120, chdir: "/", on_pid: ->(pid) { sleep 0.5; $stdout.puts pid; $stdout.flush })
        end
      end
    end
    WorkHandler.follow_dispatcher
    WorkHandler.run("x", {})
  RUBY

  def gone?(pid)
    Process.kill(0, pid)
    false
  rescue Errno::ESRCH
    true
  end

  def assert_gone(*pids)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 15
    sleep 0.05 until pids.all? { |pid| gone?(pid) } || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert_empty pids.reject { |pid| gone?(pid) }, "still running"
  ensure
    pids.each { |pid| Process.kill("KILL", pid) unless gone?(pid) }
  end

  # The dispatcher here is a process that starts the job as run_command does, in a
  # process group of its own, and is then killed, so it can pass nothing on.
  test "a job and its children end when their dispatcher is killed" do
    parent = "pid = Process.spawn(RbConfig.ruby, '-e', ARGV[0], pgroup: true); $stdout.puts pid; $stdout.flush; sleep 120"
    out, writer = IO.pipe
    dispatcher = Process.spawn(RbConfig.ruby, "--disable-gems", "-e", parent, JOB, out: writer)
    writer.close
    job, child = 2.times.map { Integer(out.gets) }

    Process.kill("KILL", dispatcher)
    Process.wait(dispatcher)
    assert_gone(job, child)
  end

  # bin/work-handler itself, slowed down as it starts and given a handler that never ends.
  test "a job whose dispatcher dies while the job is still starting ends too" do
    slow = Tempfile.new([ "slow_start", ".rb" ])
    slow.write(<<~RUBY)
      require #{Rails.root.join("bin/lib/work_handler").to_s.inspect}
      def WorkHandler.load(_) = Object.new.tap { |handler| def handler.call(_item) = sleep(120) }
      sleep 1.5
    RUBY
    slow.close
    parent = <<~RUBY
      read, write = IO.pipe
      pid = Process.spawn(ARGV[0], "-r", ARGV[1], ARGV[2], "runner_check", in: read, pgroup: true)
      write.write(%({"id":1,"dispatcher_pid":\#{Process.pid}}))
      write.close
      $stdout.puts pid
      $stdout.flush
      sleep 120
    RUBY
    out, writer = IO.pipe
    dispatcher = Process.spawn(RbConfig.ruby, "--disable-gems", "-e", parent, RbConfig.ruby, slow.path, BIN, out: writer, err: File::NULL)
    writer.close
    job = Integer(out.gets)
    Process.kill("KILL", dispatcher)
    Process.wait(dispatcher)
    refute gone?(job), "the job is still starting"
    assert_gone(job)
  end

  test "a stopped job ends a child that ignores the stop" do
    out, writer = IO.pipe
    job = Process.spawn(RbConfig.ruby, "-e", JOB, out: writer, pgroup: true)
    writer.close
    child = Integer(out.gets)
    Process.kill("TERM", job)
    Process.wait(job)
    assert_gone(child)
  end
end

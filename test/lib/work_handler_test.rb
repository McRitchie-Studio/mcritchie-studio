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
    assert_equal({ "outcome" => "handler_failed", "error" => "ArgumentError" }, failed)
    assert_equal({ "outcome" => "handler_failed", "error" => "NotImplementedError" }, with_handler("x") { |_| raise NotImplementedError })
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
end

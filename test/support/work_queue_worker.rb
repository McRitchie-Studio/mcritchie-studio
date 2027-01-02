# One real bin/dispatcher loop in a process of its own, for
# test/integration/work_queue_two_workers_test.rb: the shipped Dispatcher and
# WorkLane over HTTP, against the test's own server. Only the waits, the token and
# the handler differ from bin/dispatcher.
#
#   ruby work_queue_worker.rb <base url> <worker> <handler seconds> <ok: true|false> <idle wait>
require "tmpdir"
url, worker, seconds, ok, idle = ARGV
ENV["ATOMIC_CAPTURE_URL"] = url
ENV["CLAUDE_PROJECTS_DIR"] = Dir.mktmpdir("work-queue-worker")
require_relative "../../bin/lib/agent_dispatcher"
require_relative "../../bin/lib/agent_work_lane"
require_relative "work_queue_fixtures"

def api
  AgentApi.new(open_timeout: 5, read_timeout: 15).tap { |a| a.define_singleton_method(:token) { ENV.fetch("TEST_TOKEN") } }
end

$stdout.sync = true
handler = "sleep(#{Float(seconds)}); puts %q({\"outcome\":\"done\",\"result\":{\"ok\":#{ok == 'true'}}})"
dispatcher = AgentMailbox::Dispatcher.new(
  client: AgentMailbox::Client.new(api: api), souls: %w[avi], worker: worker, host: worker, version: "test", idle_wait: Float(idle), busy_wait: 0.1,
  work_lane: AgentMailbox::WorkLane.new(client: AgentMailbox::WorkClient.new(api: api),
                                        config: WorkQueueFixtures.config, command: [ RbConfig.ruby, "--disable-gems", "-e", handler ])
)
Signal.trap("TERM") { dispatcher.stop! }
dispatcher.run

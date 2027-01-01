# frozen_string_literal: true

require "json"
require "rbconfig"
require "time"
require_relative "agent_mailbox"
require_relative "../../lib/work_queue_config"

# bin/dispatcher's second lane: jobs from the hub's shared work queue, beside the
# chat messages (docs/agents/system/work-queue.md). Every dispatcher works it,
# primary or standby.
#
# CHAT COMES FIRST, by construction:
#   - None of the methods the dispatcher's loop calls waits, #shutdown apart. Every
#     board call for a job is made on the lane's own thread, with the lane's own
#     client, so a slow or broken queue never holds up a chat.
#   - A job is a child process (bin/work-handler), so a handler that crashes,
#     exits or hangs takes nothing with it.
#   - At most JOB_CAP jobs run at once, and one is claimed only while a slot stays
#     free for the next chat (Dispatcher#work_beat).
module AgentMailbox
  # The queue's endpoints. A call returns the parsed body or raises ApiError.
  class WorkClient < Client
    def initialize(api: AgentApi.new(open_timeout: 5, read_timeout: 15)) = super

    def claim_work(worker:, kinds:) = call(:post, "/api/v1/work_items/claim", { "worker" => worker, "kinds" => kinds })
    def renew_work(id, token:) = holder(id, "renew", token)
    def complete_work(id, token:, result:) = holder(id, "complete", token, "result" => result)
    def release_work(id, token:, code:, error: nil) = holder(id, "release", token, { "code" => code, "error" => error }.compact)

    private

    # The token goes in the body, never in a URL.
    def holder(id, verb, token, body = {})
      call(:post, "/api/v1/work_items/#{Integer(id)}/#{verb}", body.merge("claim_token" => token))
    end
  end

  class WorkLane
    JOB_CAP = 2
    RENEW_EVERY = 180
    # A renew or a report the board did not answer is tried again after this long.
    RETRY_EVERY = 30
    # How long a finished job's report is retried. The lease outlives it.
    REPORT_FOR = 8 * 60
    # After a failed job this Mac leaves its kind alone this long. The other Mac
    # may still take it.
    FAILURE_PAUSE = 5 * 60
    # After a Claude limit that names no reset, or a signed-out CLI.
    LIMIT_PAUSE = 15 * 60
    # After this many claims in a row that found nothing, no hint is asked for
    # during HINT_REST. The ping still brings work.
    MISS_LIMIT = 3
    HINT_REST = 30
    # Past the time limit, run_command stops the child itself. This is the margin
    # after which the lane stops waiting for that.
    OVERDUE = (2 * KILL_GRACE) + 60
    # The whole of a shutdown's board calls.
    SHUTDOWN_WAIT = 20
    HANDLER = File.join(REPO_ROOT, "bin/work-handler")

    # outcome: done, or a release code. error: an exception's class, never its text.
    Outcome = Struct.new(:code, :result, :error, :reset_at, keyword_init: true) do
      def done? = code == "done"
    end
    Job = Struct.new(:id, :kind, :token, :thread, :pid, :started_at, :renewed_at, :outcome, :finished_at, :tried_at,
                     keyword_init: true)

    # The lane, or nil with one log line when it cannot be built: the dispatcher
    # then answers chat as it did before the lane existed.
    def self.build(out: $stdout, **options)
      new(**options)
    rescue StandardError => e
      out.puts "#{Time.now.utc.iso8601} work lane off: it could not start (#{e.class}); chat is unaffected"
      nil
    end

    def initialize(client: WorkClient.new, config: WorkQueueConfig.load, command: [ RbConfig.ruby, HANDLER ],
                   runner: AgentMailbox.method(:run_command), threader: ->(&work) { Thread.new(&work) })
      @client = client
      @kinds = config.kinds
      @command = command
      @runner = runner
      @threader = threader
      @jobs = []
      @due = false
      @held = false
      @claiming = false
      @paused_until = nil
      @kind_paused = {}
      @misses = 0
      @rest_until = nil
    end

    # The dispatcher's own worker id, clock and log.
    def attach(worker:, clock:, log:)
      @worker = worker
      @clock = clock
      @log = log
    end

    # The ping's answer: does work wait?
    def hear(waiting) = @due = waiting == true

    # The kinds this lane could claim on its next beat, for the chat claim to watch
    # (work_kinds). None while it is claiming, full, paused or resting, so a hint is
    # asked for only when it can be acted on, and the long poll cannot spin.
    def wanted(room:)
      now = @clock.call
      return [] if @claiming || !room || @due || @held || @jobs.size >= JOB_CAP || paused?
      return [] if @rest_until && now < @rest_until

      open_kinds(now)
    end

    # The chat claim's answer to #wanted. A quiet one shows that hints do end.
    def hint(waiting) = waiting ? @due = true : @misses = 0

    def claiming? = @claiming

    # Slots this lane holds of the dispatcher's cap, one being claimed included.
    def slots = @jobs.size + (@claiming ? 1 : 0)

    # No new claims from here on; the jobs in flight go on.
    def hold = @held = true
    def resume = @held = false

    # Once a tick, from the dispatcher's loop. room: a job may take a slot now.
    def beat(room:)
      return if @step&.alive?

      claim = room && @due && !@held && @jobs.size < JOB_CAP && !paused?
      return if !claim && @jobs.empty?

      @claiming = claim
      @step = @threader.call { step(claim) }
    end

    # Stop the jobs in flight and give them back, within SHUTDOWN_WAIT.
    def shutdown
      hold
      return if @jobs.empty? && !@step&.alive?

      closer = @threader.call { close }
      closer.join(SHUTDOWN_WAIT) if closer.respond_to?(:join)
    end

    private

    def step(claim)
      now = @clock.call
      @jobs.dup.each { |job| tend(job, now) }
      claim_one if claim
    rescue StandardError => e
      @log.call("work lane step failed (#{e.class})")
    ensure
      @claiming = false
    end

    def tend(job, now)
      collect(job, now)
      return report(job, now) if job.outcome && due?(job.tried_at, RETRY_EVERY, now)

      renew(job, now) if due?(job.renewed_at, RENEW_EVERY, now)
    rescue StandardError => e
      @log.call("work ##{job.id} tending failed (#{e.class})")
    end

    def due?(at, every, now) = at.nil? || now - at >= every

    def collect(job, now)
      return if job.outcome

      if !job.thread.alive?
        job.outcome = job.thread.value
      elsif now - job.started_at > @kinds.fetch(job.kind).time_limit + OVERDUE
        stop(job, "KILL")
        job.outcome = Outcome.new(code: "timed_out")
      else
        return
      end
      job.finished_at = now
    end

    # Tell the board how it ended. No answer: keep the job and try again, because
    # giving up would run its side effects a second time. A refusal ends it: the
    # claim is another worker's now.
    def report(job, now)
      job.tried_at = now
      outcome = job.outcome
      if outcome.done?
        @client.complete_work(job.id, token: job.token, result: outcome.result)
        @log.call("work ##{job.id} done")
      else
        @client.release_work(job.id, token: job.token, code: outcome.code, error: outcome.error)
        @log.call("work ##{job.id} given back (#{[ outcome.code, outcome.error ].compact.join(' ')})")
        pause_after(job, now)
      end
      @jobs.delete(job)
    rescue ApiError => e
      return drop(job, "the board refused its report", e) if refusal?(e)

      @log.call("work ##{job.id} report not delivered (HTTP #{e.status || 'none'})")
      drop(job, "its report was never delivered", e) if now - job.finished_at > REPORT_FOR
    end

    def renew(job, now)
      @client.renew_work(job.id, token: job.token)
      job.renewed_at = now
    rescue ApiError => e
      # Lost: another worker may hold it, so this one stops at once.
      if refusal?(e)
        stop(job)
        return drop(job, "its claim is over", e)
      end
      job.renewed_at = now - RENEW_EVERY + RETRY_EVERY
    end

    def drop(job, why, error)
      @jobs.delete(job)
      @log.call("work ##{job.id} dropped: #{why} (#{error.code || error.status || 'no answer'})")
    end

    # 429 and 401 are the board busy or the login stale, not the claim refused.
    def refusal?(error) = [ 404, 409, 422 ].include?(error.status)

    def pause_after(job, now)
      case job.outcome.code
      when "usage_limit", "signed_out"
        @paused_until = [ job.outcome.reset_at, now + LIMIT_PAUSE ].compact.first
        @log.call("work paused until #{@paused_until.utc.iso8601} (#{job.outcome.code})")
      when "worker_stopping" then nil
      else @kind_paused[job.kind] = now + FAILURE_PAUSE
      end
    end

    def paused? = !@paused_until.nil? && @clock.call < @paused_until

    def claim_one
      now = @clock.call
      kinds = open_kinds(now)
      # Nothing more until the next ping, unless this answer says more waits.
      @due = false
      return if kinds.empty?

      @misses += 1
      @rest_until = now + HINT_REST if @misses >= MISS_LIMIT
      answer = @client.claim_work(worker: @worker, kinds: kinds)
      return unless answer["data"]

      @misses = 0
      @rest_until = nil
      @due = answer.dig("meta", "more") == true
      start(answer["data"], answer.dig("meta", "claim_token"), now)
    rescue ApiError => e
      @log.call("work claim failed (HTTP #{e.status || 'none'}); trying again later")
    end

    def open_kinds(now) = @kinds.keys.reject { |kind| @kind_paused[kind]&.> now }

    def start(item, token, now)
      kind = @kinds.fetch(item["kind"])
      job = Job.new(id: item["id"], kind: kind.name, token: token, started_at: now, renewed_at: now)
      payload = JSON.generate(item.slice("id", "kind", "app", "pointer", "unique_key", "attempts").merge("tools" => kind.tools))
      job.thread = Thread.new do
        Thread.current.report_on_exception = false
        output, status, = @runner.call(@command + [ kind.handler ], stdin: payload, timeout: kind.time_limit,
                                                                    chdir: REPO_ROOT, on_pid: ->(pid) { job.pid = pid })
        self.class.read_outcome(output, status)
      rescue StandardError => e
        Outcome.new(code: "handler_failed", error: e.class.name)
      end
      @jobs << job
      @log.call("work ##{job.id} claimed (#{kind.name}, attempt #{item['attempts']})")
    end

    # What bin/work-handler wrote: one JSON object. Its other output is dropped,
    # because it may quote a record.
    def self.read_outcome(output, status)
      return Outcome.new(code: "timed_out") if status.nil?
      return Outcome.new(code: "handler_failed") unless status.zero?

      data = JSON.parse(output)
      code = data.fetch("outcome")
      return Outcome.new(code: "bad_answer") unless %w[done handler_failed usage_limit signed_out].include?(code)

      reset = data["reset_at"] && Time.iso8601(data["reset_at"])
      Outcome.new(code: code, result: data["result"] || {}, error: data["error"], reset_at: reset)
    rescue JSON::ParserError, KeyError, ArgumentError, TypeError, NoMethodError
      Outcome.new(code: "bad_answer")
    end

    def stop(job, signal = "TERM")
      AgentMailbox.signal_group(job.pid, signal) if job.pid && job.thread.alive?
    end

    def close
      @step.join(SHUTDOWN_WAIT) if @step.respond_to?(:join) && @step != Thread.current
      now = @clock.call
      @jobs.each { |job| collect(job, now) }
      running = @jobs.reject(&:outcome)
      running.each { |job| stop(job) }
      running.each { |job| job.thread.join(3) || stop(job, "KILL") }
      running.each { |job| job.outcome = Outcome.new(code: "worker_stopping") }
      @jobs.dup.each do |job|
        job.finished_at ||= now
        report(job, now)
      end
    rescue StandardError => e
      @log.call("work lane shutdown failed (#{e.class}); its leases lapse on their own")
    end
  end
end

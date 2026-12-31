# frozen_string_literal: true

require "time"

# HttpRetry: the one place the bin/ API clients wait out an HTTP 429.
#
#   response = HttpRetry.call { http.request(req) }
#
# The block makes ONE request and returns what Net::HTTP returned (anything with
# #code, and #[] for headers). A 429 means the server did not run the request, so
# sending it again is safe for any verb. HttpRetry waits as long as the server's
# `Retry-After` says (seconds, or an HTTP date), never longer than the cap, and
# runs the block again: RETRIES times at most. The last answer is returned as it
# came, a 429 included, so each caller still reports a refusal in its own words.
#
#   retries:  how many times to send it again (default 2)
#   cap:      the longest single wait in seconds (default 30). The hub's throttle
#             answers Retry-After 60 for a 60-second window, so two capped waits
#             outlast it.
#   deadline: the read deadline the caller already runs under, when it has one.
#             Under FAST seconds the caller chose to fail fast (a hook, a
#             narration call): no retry at all. Otherwise no wait is longer.
#   on_wait:  ->(seconds, attempt) { } for a caller that wants to say it is waiting
#
#   HTTP_RETRY=off            no retry: the first answer is returned (tests, hooks)
#   HTTP_RETRY_MAX_WAIT=<n>   lowers the cap for every caller in the process
#
# A test in test/lib/http_retry_test.rb holds every bin/lib file that sends a
# request to this helper, or to a named reason it does not use it.
module HttpRetry
  RETRIES = 2
  CAP = 30
  # The wait when Retry-After is missing or unreadable, doubled each attempt.
  FALLBACK = 2
  # A deadline under this many seconds means "fail fast": never sleep for it.
  FAST = 10
  STATUS = 429

  class << self
    # The sleep, replaceable in tests: ->(seconds) { }.
    attr_writer :sleeper

    def sleeper = @sleeper || Kernel.method(:sleep)
  end

  module_function

  def call(retries: RETRIES, cap: CAP, deadline: nil, on_wait: nil, env: ENV, now: -> { Time.now })
    if deadline
      retries = 0 if deadline.to_f < FAST
      cap = [cap.to_f, deadline.to_f].min
    end
    attempt = 0
    loop do
      response = yield
      return response unless throttled?(response) && attempt < retries && env["HTTP_RETRY"] != "off"

      attempt += 1
      seconds = wait(response, attempt: attempt, cap: ceiling(cap, env), now: now.call)
      on_wait&.call(seconds, attempt)
      HttpRetry.sleeper.call(seconds) if seconds.positive?
    end
  end

  def throttled?(response)
    response.respond_to?(:code) && response.code.to_i == STATUS
  end

  # Seconds to wait before attempt +attempt+: the server's Retry-After when it
  # can be read, else FALLBACK doubling; never negative, never above +cap+.
  def wait(response, attempt:, cap: CAP, now: Time.now)
    asked = retry_after(response, now: now)
    seconds = asked || (FALLBACK * (2**(attempt - 1)))
    seconds.clamp(0, cap.to_f)
  end

  # The Retry-After header in seconds, or nil: an integer or decimal count, or
  # an HTTP date measured from +now+.
  def retry_after(response, now: Time.now)
    value = (response["Retry-After"] if response.respond_to?(:[])).to_s.strip
    return nil if value.empty?
    return value.to_f if value.match?(/\A\d+(\.\d+)?\z/)

    Time.httpdate(value) - now
  rescue ArgumentError
    nil
  end

  def ceiling(cap, env)
    override = env["HTTP_RETRY_MAX_WAIT"].to_s.strip
    override.match?(/\A\d+(\.\d+)?\z/) ? [cap.to_f, override.to_f].min : cap.to_f
  end
end

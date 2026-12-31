# frozen_string_literal: true

# [unit] bin/lib/http_retry.rb: the bin/ API clients wait out an HTTP 429 as the
# server's Retry-After says, never longer than the cap, and give up after the
# retry count with the last answer as it came. Also the guard that holds every
# bin/lib file that sends a request to the helper, and one request through
# TaskBoard over a real socket.
#
#   ruby -Itest test/lib/http_retry_test.rb

require "minitest/autorun"
require "socket"
require "json"
require_relative "../../bin/lib/http_retry"
require_relative "../../bin/lib/task_board"

class HttpRetryTest < Minitest::Test
  Answer = Struct.new(:code, :headers) do
    def [](name) = headers[name]
  end

  NOW = Time.utc(2026, 12, 30, 18, 0, 0)
  LIB = File.expand_path("../../bin/lib", __dir__)

  # Files that send a request and do not use the helper, each with its reason.
  EXEMPT = {
    "egnyte_cli.rb" => "paces every call and retries a 429 itself (Egnyte's spike arrest)",
    "app_contract.rb" => "a status probe: the code it reads is the answer",
    "agent_media.rb" => "a streamed download read inside the request's block"
  }.freeze

  def setup
    @slept = []
    HttpRetry.sleeper = ->(seconds) { @slept << seconds }
  end

  def teardown
    HttpRetry.sleeper = nil
  end

  def throttled(retry_after = nil) = Answer.new("429", { "Retry-After" => retry_after })
  def ok = Answer.new("200", {})

  def run_with(answers, **opts)
    calls = 0
    last = HttpRetry.call(env: {}, now: -> { NOW }, **opts) do
      calls += 1
      answers.shift
    end
    [ last, calls ]
  end

  def test_an_answer_that_is_not_a_429_is_returned_at_once
    [ "200", "404", "500", "503" ].each do |code|
      last, calls = run_with([ Answer.new(code, { "Retry-After" => "9" }) ])
      assert_equal [ code, 1 ], [ last.code, calls ]
    end
    assert_empty @slept
  end

  def test_a_429_waits_the_servers_retry_after_and_sends_again
    last, calls = run_with([ throttled("3"), ok ])
    assert_equal [ "200", 2 ], [ last.code, calls ]
    assert_equal [ 3.0 ], @slept
  end

  def test_retry_after_as_an_http_date_is_measured_from_now
    last, = run_with([ throttled((NOW + 12).httpdate), ok ])
    assert_equal "200", last.code
    assert_equal [ 12.0 ], @slept
  end

  def test_a_wait_is_never_longer_than_the_cap
    run_with([ throttled("600"), throttled("600"), ok ])
    assert_equal [ 30.0, 30.0 ], @slept

    @slept.clear
    run_with([ throttled("600"), ok ], cap: 4)
    assert_equal [ 4.0 ], @slept
  end

  def test_it_gives_up_after_the_retry_count_and_returns_the_429
    last, calls = run_with([ throttled("1"), throttled("1"), throttled("1"), ok ])
    assert_equal [ "429", 3 ], [ last.code, calls ], "two retries, then the last answer as it came"
    assert_equal [ 1.0, 1.0 ], @slept

    @slept.clear
    last, calls = run_with([ throttled("1"), throttled("1") ], retries: 1)
    assert_equal [ "429", 2, [ 1.0 ] ], [ last.code, calls, @slept ]
  end

  def test_a_missing_or_unreadable_retry_after_falls_back_and_doubles
    run_with([ throttled, throttled("soon"), ok ])
    assert_equal [ 2.0, 4.0 ], @slept
  end

  def test_a_retry_after_in_the_past_does_not_sleep
    last, calls = run_with([ throttled((NOW - 60).httpdate), ok ])
    assert_equal [ "200", 2 ], [ last.code, calls ]
    assert_empty @slept
  end

  def test_the_environment_turns_it_off_or_lowers_the_cap
    calls = 0
    last = HttpRetry.call(env: { "HTTP_RETRY" => "off" }) { calls += 1; throttled("1") }
    assert_equal [ "429", 1 ], [ last.code, calls ]
    assert_empty @slept

    HttpRetry.call(env: { "HTTP_RETRY_MAX_WAIT" => "5" }) { @slept.empty? ? throttled("600") : ok }
    assert_equal [ 5.0 ], @slept
    assert_equal 30.0, HttpRetry.ceiling(30, { "HTTP_RETRY_MAX_WAIT" => "90" }), "the override only lowers the cap"
  end

  def test_a_caller_on_a_short_deadline_is_never_made_to_wait
    last, calls = run_with([ throttled("1"), ok ], deadline: 2)
    assert_equal [ "429", 1 ], [ last.code, calls ], "a hook's two-second call fails fast"
    assert_empty @slept

    run_with([ throttled("600"), ok ], deadline: 15)
    assert_equal [ 15.0 ], @slept, "a longer deadline caps the wait"
    @slept.clear
    run_with([ throttled("600"), ok ], deadline: nil)
    assert_equal [ 30.0 ], @slept
  end

  def test_the_caller_can_say_it_is_waiting
    said = []
    run_with([ throttled("7"), ok ], on_wait: ->(seconds, attempt) { said << [ seconds, attempt ] })
    assert_equal [ [ 7.0, 1 ] ], said
  end

  # ---- the wiring -------------------------------------------------------------

  # One board request over a real socket: the first answer is a 429 with
  # Retry-After, the second a 200. TaskBoard sends it twice and waits in between.
  def test_a_board_request_waits_out_a_429_over_a_real_socket
    server = TCPServer.new("127.0.0.1", 0)
    seen = []
    thread = Thread.new do
      2.times do |i|
        sock = server.accept
        seen << sock.gets.to_s.strip
        nil while (line = sock.gets) && line != "\r\n"
        body = i.zero? ? '{"error":"Too many requests"}' : '{"data":[]}'
        sock.write("HTTP/1.1 #{i.zero? ? '429 Too Many Requests' : '200 OK'}\r\nRetry-After: 7\r\n" \
                   "Content-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        sock.close
      end
    end

    answer = TaskBoard.request(:get, "/api/v1/tasks", base_url: "http://127.0.0.1:#{server.addr[1]}", token: "not-a-secret")

    assert_equal "200", answer.code
    assert_equal [ "GET /api/v1/tasks HTTP/1.1" ] * 2, seen
    assert_equal [ 7.0 ], @slept
  ensure
    thread&.kill
    server&.close
  end

  def test_every_bin_lib_file_that_sends_a_request_uses_the_helper_or_names_why_not
    senders = Dir[File.join(LIB, "**", "*.rb")].select do |path|
      File.read(path).lines.reject { |l| l.strip.start_with?("#") }
          .any? { |l| l.match?(/\b(http|h)\.(request|get|post)\(|Net::HTTP\.(get|post|get_response|post_form)\b/) }
    end
    assert_operator senders.size, :>=, 15, "the scan found the request sites"

    unguarded = senders.reject { |path| File.read(path).include?("HttpRetry.call") }.map { |p| p.delete_prefix("#{LIB}/") }
    assert_equal EXEMPT.keys.sort, unguarded.sort,
                 "a bin/lib file sends a request without HttpRetry.call: wrap it, or add it to EXEMPT with its reason"
  end
end

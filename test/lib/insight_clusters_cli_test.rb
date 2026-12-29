# frozen_string_literal: true

# bin/insight-clusters, Mason's weekly read of the cause clusters (task
# one-context-builder). [integration] the real script against a localhost stub of
# the board: which window it asks for, what it prints, and that it writes nothing.

require "minitest/autorun"
require "open3"
require "json"
require "socket"
require "rbconfig"
require_relative "../support/session_env"

class InsightClustersCliTest < Minitest::Test
  BIN = File.expand_path("../../bin/insight-clusters", __dir__)
  DATA = { "rows" => 5, "clusters" => [ { "key" => "gate:dor", "count" => 4 } ],
           "report" => "Cause clusters, 2026-12-21 to 2026-12-28: 5 measurement-only learning(s).\n- 4 x gate dor failed 3 times or more" }.freeze

  def run_cli(*args, status: "200 OK", data: DATA)
    server = TCPServer.new("127.0.0.1", 0)
    requests = []
    thread = Thread.new { serve(server, requests, status, data) }
    env = SessionEnv.neutralized("TASK_API_BASE" => "http://127.0.0.1:#{server.addr[1]}", "AGENT_API_SECRET" => "test-secret")
    out, err, exit_status = Open3.capture3(env, RbConfig.ruby, BIN, *args)
    [ requests, out, err, exit_status ]
  ensure
    server&.close
    thread&.join(1)
  end

  def serve(server, requests, status, data)
    loop do
      client = server.accept
      line = client.gets
      (client.close; next) if line.nil?

      method, path, = line.split(" ")
      length = 0
      while (h = client.gets) && h != "\r\n"
        length = h.split(":", 2).last.to_i if h.downcase.start_with?("content-length:")
      end
      client.read(length) if length.positive?
      requests << "#{method} #{path}"
      code, payload = path == "/api/v1/auth" ? [ "200 OK", { "token" => "stub" } ] : [ status, { "data" => data } ]
      body = JSON.generate(payload)
      client.write("HTTP/1.1 #{code}\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
      client.close
    end
  rescue IOError, Errno::EBADF, Errno::ECONNRESET
    nil
  end

  def test_integration_the_default_read_is_the_last_seven_days_and_prints_the_report
    requests, out, _err, status = run_cli

    assert_equal 0, status.exitstatus
    assert_equal DATA["report"], out.strip
    assert_includes requests, "GET /api/v1/insights/clusters?days=7"
    assert_empty requests.grep(/\A(?:POST|PATCH|PUT|DELETE) /) - [ "POST /api/v1/auth" ], "it only reads"
  end

  def test_integration_the_window_flags_reach_the_board
    assert_includes run_cli("--days", "30").first, "GET /api/v1/insights/clusters?days=30"
    assert_includes run_cli("--all").first, "GET /api/v1/insights/clusters?all=1"
  end

  def test_integration_json_prints_the_data
    _requests, out, = run_cli("--json")

    assert_equal 4, JSON.parse(out).dig("clusters", 0, "count")
  end

  def test_integration_a_bad_flag_is_refused_before_any_request
    requests, _out, err, status = run_cli("--days", "soon")

    assert_equal 3, status.exitstatus
    assert_includes err, "--days needs a whole number"
    assert_empty requests
  end

  def test_integration_a_board_that_predates_the_endpoint_is_a_named_failure
    _requests, out, err, status = run_cli(status: "404 Not Found", data: nil)

    assert_equal 1, status.exitstatus
    assert_empty out
    assert_includes err, "404"
  end
end

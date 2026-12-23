# frozen_string_literal: true

# bin/magic-link driven end to end against a stub HTTP server on a real loopback
# socket: the CLI asks the JSON mint, prints the standard /l/<token> line, and
# prints NO link when the server is down. No Rails, no network beyond loopback.
# History: task magic-link-standard.

require "minitest/autorun"
require "open3"
require "rbconfig"
require "socket"

class MagicLinkCliTest < Minitest::Test
  SCRIPT = File.expand_path("../../bin/magic-link", __dir__)

  def with_mint_server
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    seen = []
    thread = Thread.new do
      client = server.accept
      seen << client.gets.to_s
      while (line = client.gets) && line != "\r\n"; end
      body = %({"url":"http://localhost:#{port}/l/AbCdEf123","expires_at":"2026-12-22T03:03:15Z"})
      client.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
      client.close
    end
    yield port, seen
  ensure
    thread&.kill
    server&.close
  end

  def run_cli(*args)
    Open3.capture3(RbConfig.ruby, SCRIPT, *args)
  end

  # [unit] the CLI asks the encoded JSON mint and prints the link and its Denver expiry
  def test_prints_the_standard_link_from_the_running_server
    with_mint_server do |port, seen|
      out, err, status = run_cli(port.to_s, "/admin/leads")

      assert status.success?, err
      assert_equal ["Magic Link: http://localhost:#{port}/l/AbCdEf123", "Expires: 2026-12-21 8:03 PM MST"],
                   out.lines.map(&:chomp)
      assert_includes seen.first, "GET /_studio/local_review.json?return_to=%2Fadmin%2Fleads "
    end
  end

  # [unit] a server that is down prints no link and exits non-zero
  def test_server_down_prints_no_link
    port = TCPServer.new("127.0.0.1", 0).then { |s| s.addr[1].tap { s.close } }
    out, err, status = run_cli(port.to_s, "/admin/leads")

    assert_equal 1, status.exitstatus
    assert_empty out
    assert_match(/no server answers on localhost:#{port}/, err)
  end

  # [unit] --task takes no positional arguments: a usage error, exit 2, nothing minted
  def test_task_mode_refuses_positional_arguments
    out, err, status = run_cli("--task", "some-task", "3000", "/")

    assert_equal 2, status.exitstatus
    assert_empty out
    assert_match(/--task <slug>/, err)
  end
end

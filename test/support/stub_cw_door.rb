# frozen_string_literal: true

require "json"
require "socket"
require "time"
require_relative "tool_session_sandbox"

# StubCwDoor: a minimal HTTP/1.1 server for the lead jobs' tests (lead-sweep,
# research, validate): the hub's mint and one CW endpoint on one port. It records
# each request. The mint answers 201 to the fake root key and hands out
# FAKE-SESSION-TOKEN-<n>. The endpoint accepts only the NEWEST minted token;
# `refusals` is a queue of codes it refuses with first, one per request.
#
#   StubCwDoor.new { |method, body| [ 200, { "leads" => [] } ] }
class StubCwDoor
  SESSION = "FAKE-SESSION-TOKEN"

  attr_reader :requests, :port

  def initialize(refusals: [], refusal_status: 401, &answer)
    @refusals = refusals.dup
    @refusal_status = refusal_status
    @answer = answer
    @requests = []
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @thread = Thread.new { loop { serve(@server.accept) } }
  end

  def url = "http://127.0.0.1:#{@port}"
  def mints = requests.select { |r| r[:path] == ToolSession::MINT_PATH }
  def doors = requests.reject { |r| r[:path] == ToolSession::MINT_PATH }
  def posts = doors.select { |r| r[:method] == "POST" }.map { |r| JSON.parse(r[:body]) }

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve(sock)
    line = sock.gets.to_s
    headers = {}
    while (h = sock.gets) && h != "\r\n"
      k, v = h.split(":", 2)
      headers[k.downcase] = v.to_s.strip
    end
    body = headers["content-length"] ? sock.read(headers["content-length"].to_i) : nil
    method, path = line.split(" ")
    @requests << { method: method, path: path, auth: headers["authorization"], body: body }
    status, payload = if path == ToolSession::MINT_PATH then mint(headers, body)
                      elsif @refusals.any? then [ @refusal_status, { "error" => "refused", "code" => @refusals.shift } ]
                      elsif headers["authorization"] != "Bearer #{SESSION}-#{mints.size}"
                        [ 401, { "error" => "no such session", "code" => "unknown" } ]
                      else @answer.call(method, body)
                      end
    text = JSON.generate(payload)
    sock.write("HTTP/1.1 #{status} X\r\nContent-Type: application/json\r\nContent-Length: #{text.bytesize}\r\n" \
               "Connection: close\r\n\r\n#{text}")
  ensure
    sock.close
  end

  def mint(headers, body)
    return [ 401, { "error" => "no", "code" => "bad_root_key" } ] unless headers["authorization"] == "Bearer #{ToolSessionSandbox::FAKE_ROOT_KEY}"

    asked = JSON.parse(body)
    [ 201, { "token" => "#{SESSION}-#{mints.size}",
             "session" => { "slug" => "sess-#{mints.size}", "soul" => "hank", "tool" => asked["tool"],
                            "scope" => "cw:prospecting", "app" => "commercial-welding", "caller" => asked["caller"],
                            "expires_at" => (Time.now + 3600).utc.iso8601,
                            "label" => "hank · #{asked['tool']} · cw:prospecting · 1 hour" } } ]
  end
end

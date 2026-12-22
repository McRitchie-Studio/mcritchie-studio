# frozen_string_literal: true

# Standalone coverage for bin/lib/magic_link.rb, the judgment behind
# bin/magic-link: the one standard Magic Link (http://localhost:<port>/l/<token>,
# destination held in the Studio::Link record) an agent hands Alex McRitchie.
# Every seam is stubbed: no server, no network, no sockets.
# History: task magic-link-standard.

require "minitest/autorun"
require "tmpdir"
require_relative "../../bin/lib/magic_link"

class MagicLinkTest < Minitest::Test
  TOKEN_URL = "http://localhost:4501/l/HkJjqSJgPpKpTEKX"
  BODY = %({"url":"#{TOKEN_URL}","expires_at":"2026-12-22T03:03:15Z"}).freeze

  App = Struct.new(:slug, :port) do
    def port_range = port && (port...(port + 100))
  end

  class Catalog
    APPS = [App.new("commercial-welding", 4500), App.new("mcritchie-studio", 3000)].freeze
    def self.apps = APPS
    def self.app(slug) = APPS.find { |a| a.slug == slug }
  end

  def resolve(target, listening: [], env: {}, cwd: Dir.pwd)
    MagicLink.resolve(target, cwd: cwd, env_reader: ->(_) { env },
                              listening: ->(port) { listening.include?(port) }, catalog: Catalog)
  end

  # [unit] port lookup: a number is the port, a loopback URL gives its port
  def test_resolve_takes_a_number_or_a_loopback_url
    assert_equal 4501, resolve("4501").port
    assert_equal 4501, resolve("localhost:4501").port
    assert_equal 3016, resolve("http://127.0.0.1:3016/admin").port
  end

  # [unit] port lookup: the primary port wins when it listens, else the first listener in the block
  def test_resolve_app_slug_from_the_catalog_block
    assert_equal 4500, resolve("commercial-welding", listening: [4500, 4501]).port
    assert_equal 4501, resolve("commercial-welding", listening: [4501, 4503]).port
  end

  # [unit] port lookup: inside a desk of that app, the desk's APP_PORT wins
  def test_resolve_prefers_the_desk_port_for_its_own_app
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, ".env.agent-stack"), "APP_SLUG=mcritchie-studio\nAPP_PORT=3007\n")
      sub = File.join(dir, "app", "models")
      FileUtils.mkdir_p(sub)

      target = MagicLink.resolve("mcritchie-studio", cwd: sub, listening: ->(_) { true }, catalog: Catalog)
      assert_equal 3007, target.port
      # Another app from the same desk still resolves through the catalog.
      other = MagicLink.resolve("commercial-welding", cwd: sub, listening: ->(p) { p == 4501 }, catalog: Catalog)
      assert_equal 4501, other.port
    end
  end

  # [unit] port lookup: an unknown app or a silent block is an error, never a guess
  def test_resolve_refuses_unknown_app_and_silent_block
    err = assert_raises(MagicLink::Error) { resolve("nope") }
    assert_match(/unknown app "nope"/, err.message)

    err = assert_raises(MagicLink::Error) { resolve("commercial-welding") }
    assert_match(/no commercial-welding server is listening on ports 4500-4599/, err.message)
  end

  # [unit] path encoding: the return_to is form-encoded and made absolute
  def test_endpoint_encodes_the_path
    assert_equal "http://localhost:4501/_studio/local_review.json?return_to=%2Fadmin%2Fleads",
                 MagicLink.endpoint(4501, "/admin/leads")
    assert_equal "http://localhost:4501/_studio/local_review.json?return_to=%2Fa%3Fb%3D1%26c%3D2%23x",
                 MagicLink.endpoint(4501, "a?b=1&c=2#x")
    assert_match(/&email=a%40b\.co\z/, MagicLink.endpoint(1, "/", email: "a@b.co"))
    assert_equal "/", MagicLink.normalize_path(nil)
  end

  # [unit] JSON parse: a loopback /l/<token> with expiry is the only pass
  def test_parse_accepts_a_loopback_token_url
    r = MagicLink.parse(status: 200, body: BODY)

    assert r.ok?
    assert_equal TOKEN_URL, r.url
    assert_equal "2026-12-22T03:03:15Z", r.expires_at
    assert MagicLink.parse(status: 200, body: %({"url":"http://localhost:3101/magic_link/abc"})).ok?
  end

  # [unit] JSON parse: an old mint URL, an off-box host, HTML, or a 404 is refused
  def test_parse_refuses_anything_else
    refute MagicLink.parse(status: 200, body: %({"url":"http://localhost:1/_studio/local_review?return_to=/"})).ok?
    refute MagicLink.parse(status: 200, body: %({"url":"https://mcritchie.studio/l/abc"})).ok?
    assert_match(/not JSON/, MagicLink.parse(status: 200, body: "<html>").error)
    assert_match(/404/, MagicLink.parse(status: 404, body: "").error)
    assert_match(/500/, MagicLink.parse(status: 500, body: "").error)
    assert_match(/redirect with no JSON/, MagicLink.parse(status: 302, body: "").error)
  end

  # [unit] server-down refusal: a refused connection prints no link
  def test_mint_refuses_when_the_server_is_down
    r = MagicLink.mint("4599", "/x", http: ->(*) { raise Errno::ECONNREFUSED })

    refute r.ok?
    assert_nil r.url
    assert_match(/no server answers on localhost:4599/, r.error)
  end

  # [unit] mint: hits the encoded JSON endpoint and returns the server's link
  def test_mint_asks_the_server_and_returns_its_link
    seen = nil
    r = MagicLink.mint("4501", "/admin/leads", http: lambda { |url, _t|
      seen = url
      [200, BODY]
    })

    assert r.ok?
    assert_equal TOKEN_URL, r.url
    assert_equal MagicLink.endpoint(4501, "/admin/leads"), seen
  end

  # [unit] the output names the link and its expiry in Denver time
  def test_lines_show_denver_expiry
    lines = MagicLink.lines(MagicLink.parse(status: 200, body: BODY))

    assert_equal "Magic Link: #{TOKEN_URL}", lines.first
    assert_equal "Expires: 2026-12-21 8:03 PM MST", lines.last
  end

  # [unit] begin line: a desk server that answers gets the minted /l/<token> line
  def test_begin_line_prints_the_minted_link_when_the_server_answers
    seen = nil
    line = MagicLink.begin_line("mcritchie-studio", "http://localhost:3007/admin/style", http: lambda { |url, _t|
      seen = url
      [200, BODY]
    })

    assert_equal "magic link: #{TOKEN_URL} (expires 2026-12-21 8:03 PM MST)", line
    assert_equal MagicLink.endpoint(3007, "/admin/style"), seen
  end

  # [unit] begin line: no server yet means a hint, never a mint URL
  def test_begin_line_hints_when_the_server_is_down
    down = ->(*) { raise Errno::ECONNREFUSED }

    assert_equal "magic link: none yet; once the server runs, run bin/magic-link mcritchie-studio /",
                 MagicLink.begin_line("mcritchie-studio", "http://localhost:3007", http: down)
    assert_equal "magic link: none yet; once the server runs, run bin/magic-link cw '/a?b=1'",
                 MagicLink.begin_line("cw", "http://localhost:3007/a?b=1", http: down)
    refute_match(/local_review/, MagicLink.begin_line("x", "https://qa.example.com/", http: down))
  end
end

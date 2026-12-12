# frozen_string_literal: true

# [unit] bin/lib/egnyte_cli.rb — the agents' Egnyte API client
# (docs/agents/modules/egnyte.md). No network, no 1Password, no secret cache:
# EgnyteCli.http, .secret, .token_store and .sleeper are fakes, and every
# value is invented except the domain and folder names the CLI is pinned to.
#
#   ruby -Itest test/lib/egnyte_cli_test.rb

require "minitest/autorun"
require "json"
require "stringio"
require "tmpdir"
require "time"
require_relative "../../bin/lib/egnyte_cli"

class EgnyteCliTest < Minitest::Test
  SECRETS = { "api-key" => "inventedkey", "api-secret" => "inventedsecret",
              "username" => "agent@example.test", "password" => "invented-password" }.freeze
  ME = { "username" => "mcritchie", "email" => "agent@example.test", "user_type" => "admin" }.freeze
  HR = "/Shared/Businesses/Commercial Welding LLC/Human Resouces"
  HR_URL = "/fs/Shared/Businesses/Commercial%20Welding%20LLC/Human%20Resouces"

  class MemoryStore
    attr_accessor :data, :cleared

    def read = data
    def write(d) = self.data = d
    def clear = (self.cleared = true) && self.data = nil
  end

  def setup
    EgnyteCli.reset!
    @calls = []
    @routes = { "GET /userinfo" => [200, ME] }
    @token_posts = 0
    @token_replies = []
    @store = MemoryStore.new
    @sleeps = []
    EgnyteCli.secret = ->(_vault, _item, field) { SECRETS.fetch(field) }
    EgnyteCli.token_store = @store
    EgnyteCli.sleeper = ->(s) { @sleeps << s }
    EgnyteCli.http = lambda do |method, url, headers, body|
      @calls << { method:, url:, headers:, body: }
      if url.end_with?("/puboauth/token")
        if (held = @token_replies.shift)
          next [held[0], JSON.generate(held[1])]
        end

        @token_posts += 1
        next [200, JSON.generate(access_token: "tok#{@token_posts}", expires_in: 2_592_000)]
      end
      key = "#{method} #{url.delete_prefix(EgnyteCli::API)}"
      reply = @routes[key]
      reply = reply.shift if reply.is_a?(Array) && reply.first.is_a?(Array)
      status, data = reply || [404, { "errorMessage" => "no route #{key}" }]
      [status, data.is_a?(String) ? data : JSON.generate(data)]
    end
    @out = StringIO.new
    EgnyteCli.out = @out
  end

  def teardown = EgnyteCli.reset!

  def route(key, status, data) = @routes[key] = [status, data]
  def api_calls = @calls.reject { |c| c[:url].include?("/puboauth/") }
  def writes = api_calls.reject { |c| c[:method] == "GET" }
  def file_meta(path, size: 5) = { "path" => path, "name" => File.basename(path), "is_folder" => false, "size" => size }
  def folder_meta(path) = { "path" => path, "name" => File.basename(path), "is_folder" => true, "folders" => [], "files" => [] }

  # ── the token ──────────────────────────────────────────────────────────

  def test_token_uses_the_password_grant_with_the_client_secret_and_is_cached
    EgnyteCli.whoami
    post = @calls.find { |c| c[:url].end_with?("/puboauth/token") }
    form = URI.decode_www_form(post[:body]).to_h
    assert_equal "password", form["grant_type"]
    assert_equal "inventedsecret", form["client_secret"], "Egnyte refuses the grant without the client secret"
    assert_equal "https://welding.egnyte.com/puboauth/token", post[:url]
    assert_equal "tok1", @store.data["access_token"]
    assert_equal "welding.egnyte.com", @store.data["domain"]
    assert_operator Time.iso8601(@store.data["expires_at"]), :>, Time.now + (29 * 86_400)
  end

  def test_a_cached_token_is_reused_and_one_near_expiry_is_renewed
    @store.data = { "domain" => "welding.egnyte.com", "access_token" => "cached", "expires_at" => (Time.now + 86_400 * 10).utc.iso8601 }
    EgnyteCli.whoami
    assert_equal 0, @token_posts
    assert_equal "Bearer cached", api_calls.last[:headers]["Authorization"]

    EgnyteCli.reset!
    setup_again_with(@store.tap { |s| s.data = s.data.merge("expires_at" => (Time.now + 3600).utc.iso8601) })
    EgnyteCli.whoami
    assert_equal 1, @token_posts
  end

  def test_a_401_mints_a_fresh_token_once
    @store.data = { "domain" => "welding.egnyte.com", "access_token" => "stale", "expires_at" => (Time.now + 86_400 * 10).utc.iso8601 }
    @routes["GET /userinfo"] = [[401, {}], [200, ME]]
    assert_equal "mcritchie", EgnyteCli.whoami["username"]
    assert @store.cleared
    assert_equal 1, @token_posts
  end

  def test_a_refused_sign_in_names_the_troubleshooting_section
    EgnyteCli.http = ->(*) { [403, JSON.generate(message: "Invalid client credentials were supplied.")] }
    error = assert_raises(EgnyteCli::Error) { EgnyteCli.whoami }
    assert_match(/Invalid client credentials/, error.message)
    assert_match(/Troubleshooting/, error.message)
  end

  def test_rate_limit_answers_are_retried_and_calls_are_paced
    @routes["GET /userinfo"] = [[429, { fault: { faultstring: "Spike arrest violation" } }], [200, ME]]
    assert_equal "mcritchie", EgnyteCli.whoami["username"]
    assert_includes @sleeps, 1
    EgnyteCli.reset!
    setup_again_with(@store)
    @routes["GET /userinfo"] = [[429, {}]] * 5
    error = assert_raises(EgnyteCli::Error) { EgnyteCli.whoami }
    assert_match(/rate limit held after 3 retries/, error.message)
  end

  def test_the_sign_in_after_a_401_is_paced_and_retries_a_rate_limit
    @store.data = { "domain" => "welding.egnyte.com", "access_token" => "stale", "expires_at" => (Time.now + 86_400 * 10).utc.iso8601 }
    @routes["GET /userinfo"] = [[401, {}], [200, ME]]
    @token_replies = [[429, { fault: { faultstring: "Spike arrest violation" } }]]
    assert_equal "mcritchie", EgnyteCli.whoami["username"]
    assert_equal 1, @token_posts, "the 429 on the sign-in was retried, not raised"
    assert_equal 2, @calls.count { |c| c[:url].end_with?("/puboauth/token") }
    assert_includes @sleeps, 1, "the retry waited like any other call's"
    pacing = @sleeps.reject { |s| s.is_a?(Integer) }
    assert_equal @calls.size - 1, pacing.size, "every call after the first, the sign-ins too, waited for MIN_GAP"
    assert(pacing.all? { |s| s.positive? && s <= EgnyteCli::MIN_GAP })
  end

  def test_a_sign_in_that_stays_rate_limited_gives_up_after_the_retries
    @token_replies = [[429, {}]] * 5
    error = assert_raises(EgnyteCli::Error) { EgnyteCli.whoami }
    assert_match(/rate limit held after 3 retries/, error.message)
    assert_equal 4, @calls.size
    assert_empty api_calls
  end

  def test_a_bad_cached_expiry_counts_as_expired
    ["not-a-time", nil, 12_345, ""].each do |bad|
      EgnyteCli.reset!
      setup_again_with(@store.tap { |s| s.data = { "domain" => "welding.egnyte.com", "access_token" => "cached", "expires_at" => bad } })
      before = @token_posts
      assert_equal "mcritchie", EgnyteCli.whoami["username"], bad.inspect
      assert_equal before + 1, @token_posts, "#{bad.inspect} mints a new token"
      assert_operator Time.iso8601(@store.data["expires_at"]), :>, Time.now
    end
    @store.data = ["not", "a", "hash"]
    EgnyteCli.reset!
    setup_again_with(@store)
    assert_equal "mcritchie", EgnyteCli.whoami["username"]
  end

  def test_an_error_that_is_not_ours_exits_1_with_one_line
    require_relative "../../bin/lib/secret_cache"
    unsafe = SecretCache::Unsafe
    EgnyteCli.token_store = Object.new.tap do |o|
      o.define_singleton_method(:read) { raise unsafe, "cache folder is group-readable\nsecond line" }
    end
    out, err = capture_io { assert_equal 1, EgnyteCli.run("whoami", [], EgnyteCli.default_options) }
    assert_equal "bin/egnyte: SecretCache::Unsafe: cache folder is group-readable\n", err
    assert_empty out
    refute_match(/\.rb:\d+/, err, "no backtrace")

    EgnyteCli.reset!
    setup_again_with(@store)
    EgnyteCli.http = ->(*) { raise Errno::ECONNRESET }
    _out, err = capture_io { assert_equal 1, EgnyteCli.run("whoami", [], EgnyteCli.default_options) }
    assert_equal 1, err.lines.size
    assert_match(/ECONNRESET/, err)
  end

  def test_no_call_leaves_the_welding_domain
    error = assert_raises(EgnyteCli::Error) { EgnyteCli.request("GET", "https://evil.example.test/pubapi/v1/userinfo") }
    assert_match(/outside https:\/\/welding.egnyte.com/, error.message)
  end

  # ── paths and walls ────────────────────────────────────────────────────

  def test_paths_must_start_shared_or_private_and_never_climb
    assert_equal "/Shared/a", EgnyteCli.path!("Shared/a/")
    [nil, "/Users/x", "/Shared/../Private/x", "/Sharedx"].each do |bad|
      assert_raises(EgnyteCli::Error, bad.inspect) { EgnyteCli.path!(bad) }
    end
  end

  def test_nothing_is_written_into_another_users_private_folder
    Dir.mktmpdir do |dir|
      local = File.join(dir, "a.txt").tap { |f| File.write(f, "hello") }
      error = assert_raises(EgnyteCli::Error) { EgnyteCli.put(local, "/Private/someoneelse") }
      assert_match(%r{only /Private/mcritchie is writable}, error.message)
    end
    assert_empty writes
  end

  def test_structure_folders_are_never_moved_or_deleted
    ["/Shared/Businesses/Commercial Welding LLC", "/Shared/Businesses"].each do |path|
      assert_raises(EgnyteCli::Error) { EgnyteCli.remove(path, yes: true, recursive: true) }
      assert_raises(EgnyteCli::Error) { EgnyteCli.move(path, "#{HR}/x") }
    end
    assert_empty writes
  end

  def test_put_as_cannot_climb_out_of_the_folder
    Dir.mktmpdir do |dir|
      local = File.join(dir, "a.txt").tap { |f| File.write(f, "hello") }
      route("GET #{HR_URL}?list_content=false", 200, folder_meta(HR))
      ["../../../../Private/someoneelse/a.txt", "sub/a.txt", ".."].each do |name|
        error = assert_raises(EgnyteCli::Error, name) { EgnyteCli.put(local, HR, as: name) }
        assert_match(/no '\/'|segments are not allowed/, error.message)
      end
    end
    assert_empty writes
  end

  # ── get ────────────────────────────────────────────────────────────────

  def get_routes(body)
    route("GET #{HR_URL}/a.txt?list_content=false", 200, file_meta("#{HR}/a.txt"))
    route("GET /fs-content#{HR_URL.delete_prefix('/fs')}/a.txt", 200, body)
  end

  def downloads = api_calls.count { |c| c[:url].include?("/fs-content/") }

  def test_get_writes_the_download_0600
    get_routes("secret payroll")
    Dir.mktmpdir do |dir|
      File.umask.then do |old|
        File.umask(0o022)
        assert_match(/a.txt \(14 bytes\)/, EgnyteCli.get("#{HR}/a.txt", to: dir))
      ensure
        File.umask(old)
      end
      target = File.join(dir, "a.txt")
      assert_equal "secret payroll", File.read(target)
      assert_equal 0o600, File.stat(target).mode & 0o777
      assert_equal ["a.txt"], Dir.children(dir), "no temporary file is left behind"
    end
  end

  def test_get_refuses_to_replace_a_local_file_without_overwrite
    get_routes("new")
    Dir.mktmpdir do |dir|
      target = File.join(dir, "a.txt").tap { |f| File.write(f, "mine") }
      File.chmod(0o644, target)
      error = assert_raises(EgnyteCli::Error) { EgnyteCli.get("#{HR}/a.txt", to: dir) }
      assert_match(/already exists; pass --overwrite/, error.message)
      assert_equal "mine", File.read(target)
      assert_equal 0, downloads, "nothing is downloaded when the answer is no"

      EgnyteCli.get("#{HR}/a.txt", to: dir, overwrite: true)
      assert_equal "new", File.read(target)
      assert_equal 0o600, File.stat(target).mode & 0o777, "a replaced file is 0600 too"
    end
  end

  def test_get_does_not_write_through_a_symlink
    get_routes("new")
    Dir.mktmpdir do |dir|
      elsewhere = File.join(dir, "elsewhere").tap { |f| File.write(f, "keep") }
      File.symlink(elsewhere, File.join(dir, "a.txt"))
      assert_raises(EgnyteCli::Error) { EgnyteCli.get("#{HR}/a.txt", to: dir) }
      EgnyteCli.get("#{HR}/a.txt", to: dir, overwrite: true)
      assert_equal "keep", File.read(elsewhere), "the link is replaced, not followed"
      refute File.symlink?(File.join(dir, "a.txt"))
    end
  end

  # ── writes ─────────────────────────────────────────────────────────────

  def test_put_uploads_and_checks_the_size_egnyte_reports
    Dir.mktmpdir do |dir|
      local = File.join(dir, "Handbook · V1.0.pdf").tap { |f| File.write(f, "hello") }
      target_url = "#{HR_URL}/Handbook%20%C2%B7%20V1.0.pdf"
      route("GET #{HR_URL}?list_content=false", 200, folder_meta(HR))
      @routes["GET #{target_url}?list_content=false"] = [[404, {}], [200, file_meta("#{HR}/x", size: 5)]]
      route("POST /fs-content#{target_url.delete_prefix('/fs')}", 200, { "entry_id" => "e1" })
      assert_match(/uploaded .*Handbook · V1.0.pdf \(5 bytes, entry e1\)/, EgnyteCli.put(local, HR))
      upload = writes.last
      assert_equal "hello", upload[:body]
      assert_equal "application/octet-stream", upload[:headers]["Content-Type"]
    end
  end

  def test_put_refuses_to_overwrite_without_the_flag
    Dir.mktmpdir do |dir|
      local = File.join(dir, "a.txt").tap { |f| File.write(f, "hello") }
      route("GET #{HR_URL}?list_content=false", 200, folder_meta(HR))
      route("GET #{HR_URL}/a.txt?list_content=false", 200, file_meta("#{HR}/a.txt"))
      error = assert_raises(EgnyteCli::Error) { EgnyteCli.put(local, HR) }
      assert_match(/already exists; pass --overwrite/, error.message)
      assert_empty writes
    end
  end

  def test_move_and_copy_never_land_on_an_existing_path
    route("GET #{HR_URL}/a.txt?list_content=false", 200, file_meta("#{HR}/a.txt"))
    route("GET #{HR_URL}/b.txt?list_content=false", 200, file_meta("#{HR}/b.txt"))
    assert_raises(EgnyteCli::Error) { EgnyteCli.move("#{HR}/a.txt", "#{HR}/b.txt") }
    assert_raises(EgnyteCli::Error) { EgnyteCli.copy("#{HR}/a.txt", "#{HR}/b.txt") }
    assert_empty writes
  end

  def test_move_posts_the_move_action_with_the_full_destination
    route("GET #{HR_URL}/a.txt?list_content=false", 200, file_meta("#{HR}/a.txt"))
    route("GET #{HR_URL}?list_content=false", 200, folder_meta(HR))
    route("POST #{HR_URL}/a.txt", 200, {})
    assert_equal "moved #{HR}/a.txt → #{HR}/c.txt", EgnyteCli.move("#{HR}/a.txt", "#{HR}/c.txt")
    assert_equal({ "action" => "move", "destination" => "#{HR}/c.txt" }, JSON.parse(writes.last[:body]))
  end

  def test_rm_is_a_dry_run_without_yes_and_a_folder_needs_recursive
    route("GET #{HR_URL}/Old?list_content=false", 200, folder_meta("#{HR}/Old"))
    assert_raises(EgnyteCli::Error) { EgnyteCli.remove("#{HR}/Old", yes: true) }
    assert_match(/DRY RUN/, EgnyteCli.remove("#{HR}/Old", recursive: true))
    assert_empty writes
    route("DELETE #{HR_URL}/Old", 200, {})
    assert_match(/in Egnyte's trash/, EgnyteCli.remove("#{HR}/Old", recursive: true, yes: true))
    assert_equal "DELETE", writes.last[:method]
  end

  def test_mkdir_with_parents_makes_each_missing_level
    route("GET #{HR_URL}?list_content=false", 200, folder_meta(HR))
    route("POST #{HR_URL}/A", 200, {})
    route("POST #{HR_URL}/A/B", 200, {})
    EgnyteCli.mkdir("#{HR}/A/B", parents: true)
    assert_equal ["#{HR_URL}/A", "#{HR_URL}/A/B"].map { |p| "#{EgnyteCli::API}#{p}" }, writes.map { |c| c[:url] }
    assert(writes.all? { |c| JSON.parse(c[:body]) == { "action" => "add_folder" } })
  end

  def test_run_maps_a_refusal_to_exit_1_and_an_unknown_verb_to_exit_2
    _out, err = capture_io do
      assert_equal 1, EgnyteCli.run("rm", ["/Shared/Businesses"], EgnyteCli.default_options)
      assert_equal 2, EgnyteCli.run("explode", [], EgnyteCli.default_options)
    end
    assert_match(/unknown verb "explode"/, err)
  end

  private

  def setup_again_with(store)
    routes = @routes
    calls = @calls
    setup
    @routes = routes
    @calls = calls
    @store = store
    EgnyteCli.token_store = store
  end
end

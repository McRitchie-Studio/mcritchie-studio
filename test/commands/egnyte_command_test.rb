# frozen_string_literal: true

# [integration] bin/egnyte driven as a process: a stub bin/secret
# (EGNYTE_SECRET_BIN) and a JSON route file standing in for Egnyte at the HTTP
# layer (EGNYTE_CLI_STAND_IN), with the token held in memory. No 1Password read,
# no secret-cache write, and no request leaves the machine. Values are invented.
#
#   ruby -Itest test/commands/egnyte_command_test.rb

require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"

class EgnyteCommandTest < Minitest::Test
  BIN = File.expand_path("../../bin/egnyte", __dir__)
  HR = "/fs/Shared/Businesses/Commercial%20Welding%20LLC/Human%20Resouces"

  def setup
    @root = Dir.mktmpdir("egnyte-command")
    @secret_log = File.join(@root, "secret.log")
    @secret_bin = File.join(@root, "secret")
    File.write(@secret_bin, <<~SH)
      #!/bin/sh
      echo "$1|$2|$3" >> "#{@secret_log}"
      case "$3" in
        api-key) echo "inventedkey" ;;
        api-secret) echo "inventedsecret" ;;
        username) echo "agent@example.test" ;;
        password) echo "invented-password" ;;
        *) exit 1 ;;
      esac
    SH
    FileUtils.chmod(0o755, @secret_bin)
    @routes = File.join(@root, "routes.json")
    File.write(@routes, JSON.generate(
      "TOKEN" => [200, { access_token: "tok", expires_in: 2_592_000 }],
      "GET /userinfo" => [200, { username: "mcritchie", email: "agent@example.test", user_type: "admin" }],
      "GET #{HR}" => [200, { path: "/Shared/Businesses/Commercial Welding LLC/Human Resouces", is_folder: true,
                             folders: [{ name: "Employee Onboarding" }], files: [{ name: "Org.pdf", size: 9 }] }],
      "GET #{HR}/Org.pdf?list_content=false" => [200, { path: "/Shared/x/Org.pdf", name: "Org.pdf", is_folder: false, size: 9 }],
      "GET /fs-content#{HR.delete_prefix('/fs')}/Org.pdf" => [200, "org chart"]
    ))
  end

  def teardown = FileUtils.rm_rf(@root)

  def run_cli(*args)
    env = { "EGNYTE_SECRET_BIN" => @secret_bin, "EGNYTE_CLI_STAND_IN" => @routes }
    Open3.capture3(env, "ruby", BIN, *args)
  end

  def test_ls_reads_a_folder_end_to_end
    out, err, status = run_cli("ls", "/Shared/Businesses/Commercial Welding LLC/Human Resouces")
    assert status.success?, err
    assert_match %r{Employee Onboarding/}, out
    assert_match(/Org.pdf  9 bytes/, out)
    reads = File.read(@secret_log)
    assert_includes reads, "studio-applications|egnyte.commercial-welding.applications|api-secret"
    assert_includes reads, "studio-applications|egnyte.bot.commercial-welding|password"
    refute_match(/invented-password|inventedsecret/, out + err, "no secret is printed")
  end

  def test_whoami_and_a_guarded_write_refusal
    out, _err, status = run_cli("whoami")
    assert status.success?
    assert_match(/mcritchie <agent@example.test> admin on welding.egnyte.com/, out)

    _out, err, status = run_cli("rm", "/Shared/Businesses/Commercial Welding LLC", "--yes", "--recursive")
    assert_equal 1, status.exitstatus
    assert_match(/structure; never moved, renamed or deleted/, err)
    refute_match(/DELETE/, File.exist?("#{@routes}.log") ? File.read("#{@routes}.log") : "")
  end

  def test_get_saves_0600_and_refuses_to_replace_a_local_file_without_overwrite
    dir = File.join(@root, "downloads")
    remote = "/Shared/Businesses/Commercial Welding LLC/Human Resouces/Org.pdf"
    target = File.join(dir, "Org.pdf")

    out, err, status = run_cli("get", remote, "--to", dir)
    assert status.success?, err
    assert_match(/Org.pdf \(9 bytes\)/, out)
    assert_equal "org chart", File.read(target)
    assert_equal 0o600, File.stat(target).mode & 0o777

    File.write(target, "my edits")
    _out, err, status = run_cli("get", remote, "--to", dir)
    assert_equal 1, status.exitstatus
    assert_match(/already exists; pass --overwrite/, err)
    assert_equal "my edits", File.read(target)
    assert_equal 1, File.read("#{@routes}.log").scan("/fs-content/").size, "the refusal downloads nothing"

    _out, err, status = run_cli("get", remote, "--to", dir, "--overwrite")
    assert status.success?, err
    assert_equal "org chart", File.read(target)
  end

  def test_usage_and_a_bad_flag_exit_2
    _out, _err, status = run_cli
    assert_equal 2, status.exitstatus
    _out, err, status = run_cli("ls", "/Shared", "--bogus")
    assert_equal 2, status.exitstatus
    assert_match(/invalid option/, err)
  end
end

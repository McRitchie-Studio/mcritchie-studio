# frozen_string_literal: true

# [integration] bin/outlook driven as a process: a stub bin/secret
# (OUTLOOK_SECRET_BIN) and a JSON route file standing in for Microsoft at the
# HTTP layer (OUTLOOK_STAND_IN). No 1Password read and no request leaves the
# machine. Every value here is invented.
#
#   ruby -Itest test/commands/outlook_command_test.rb

require "minitest/autorun"
require "base64"
require "json"
require "open3"
require "tmpdir"
require "fileutils"

class OutlookCommandTest < Minitest::Test
  BIN = File.expand_path("../../bin/outlook", __dir__)
  BOX = "/users/amcritchie%40commercialweldingusa.com"

  def setup
    @root = Dir.mktmpdir("outlook-command")
    @secret_log = File.join(@root, "secret.log")
    @secret_bin = File.join(@root, "secret")
    File.write(@secret_bin, <<~SH)
      #!/bin/sh
      echo "$1 $2 $3" >> "#{@secret_log}"
      case "$3" in
        client-id) echo "11111111-2222-3333-4444-555555555555" ;;
        secret-value) echo "inv~ented-secret" ;;
        secret-expires) echo "2099-01-01" ;;
        *) exit 1 ;;
      esac
    SH
    FileUtils.chmod(0o755, @secret_bin)
    @routes = File.join(@root, "routes.json")
    jwt = "h.#{Base64.urlsafe_encode64(JSON.generate(roles: ['Mail.Read']), padding: false)}.s"
    message = { id: "m1", receivedDateTime: "2026-11-28T17:12:21Z", subject: "Invented invoice", isRead: false,
                from: { emailAddress: { name: "Vendor", address: "vendor@example.test" } }, bodyPreview: "Balance due" }
    latest = "GET #{BOX}/mailFolders/inbox/messages?%24top=1&%24orderby=receivedDateTime%20desc&%24select=#{list_fields}"
    File.write(@routes, JSON.generate(
      "TOKEN" => [200, { access_token: jwt }],
      latest => [200, { value: [message] }]
    ))
  end

  def teardown = FileUtils.rm_rf(@root)

  # The stand-in keys on the exact URL; build the $select the CLI sends.
  def list_fields
    require_relative "../../bin/lib/outlook_cli"
    URI.encode_www_form_component(OutlookCli::LIST_FIELDS)
  end

  def run_cli(*args)
    env = { "OUTLOOK_SECRET_BIN" => @secret_bin, "OUTLOOK_STAND_IN" => @routes }
    Open3.capture3(env, "ruby", BIN, *args)
  end

  def test_latest_reads_the_newest_message_end_to_end
    out, err, status = run_cli("latest", "-n", "1")
    assert status.success?, err
    assert_includes out, "Vendor <vendor@example.test>"
    assert_includes out, "Invented invoice  [unread]"
    assert_includes out, "id: m1"
    assert_equal ["studio-applications microsoft.industries.applications client-id",
                  "studio-applications microsoft.industries.applications secret-value"], File.readlines(@secret_log, chomp: true)
    methods = File.readlines("#{@routes}.log", chomp: true).map { |l| l.split.first }
    assert_equal %w[POST GET], methods
  end

  def test_the_secret_never_reaches_the_output
    out, err, = run_cli("latest", "-n", "1", "--json")
    refute_includes out + err, "inv~ented-secret"
  end

  def test_a_mailbox_outside_the_list_exits_1_without_a_request
    _, err, status = run_cli("latest", "--mailbox", "crew@commercialweldingusa.com")
    assert_equal 1, status.exitstatus
    assert_match(/not a mailbox this CLI may read/, err)
    refute File.exist?("#{@routes}.log")
    refute File.exist?(@secret_log)
  end

  def test_no_verb_is_usage_exit_2
    out, _, status = run_cli
    assert_equal 2, status.exitstatus
    assert_includes out, "usage: bin/outlook"
  end

  def test_an_unknown_flag_is_refused
    _, err, status = run_cli("latest", "--send")
    refute status.success?
    assert_match(/invalid option: --send/, err)
  end
end

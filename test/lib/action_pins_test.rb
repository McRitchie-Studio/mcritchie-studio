# frozen_string_literal: true

# [unit] bin/lib/action_pins.rb and bin/action-pins: the reactive updater for the
# GitHub Actions SHA pins. `bump` moves every pin of one action to one tag, SHA
# and `# vX.Y.Z` comment together, and what it writes passes the pin guard
# (test/lib/workflow_action_pin_test.rb). GitHub is a stub: no network.
#
#   ruby -Itest test/lib/action_pins_test.rb

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "../../bin/lib/action_pins"
require_relative "workflow_action_pin_test"

class ActionPinsTest < Minitest::Test
  OLD = "3d3c42e5aac5ba805825da76410c181273ba90b1"
  NEW = "aaaaaaaaaabbbbbbbbbbccccccccccdddddddddd"
  TAGGED = "1111111111222222222233333333334444444444"
  BIN = File.expand_path("../../bin/action-pins", __dir__)

  WORKFLOW = <<~YAML
    jobs:
      ci:
        uses: ./.github/workflows/reusable-ci.yml
      org:
        uses: McRitchie-Studio/mcritchie-studio/.github/workflows/reusable-ci.yml@main
      test:
        steps:
          - uses: actions/checkout@#{OLD} # v7.0.1
          - name: cache
            uses: actions/cache/restore@#{OLD} # v4 (restore only)
          - uses: "actions/checkout@#{OLD}" # v7.0.1
          - uses: ruby/setup-ruby@#{OLD} # v1.200.0
          - uses: docker://ghcr.io/x/y@sha256:#{'a' * 64}
  YAML

  def setup
    @root = Dir.mktmpdir("action-pins")
    FileUtils.mkdir_p(File.join(@root, ".github/workflows"))
    FileUtils.mkdir_p(File.join(@root, ".github/actions/setup"))
    @file = File.join(@root, ".github/workflows/ci.yml")
    File.write(@file, WORKFLOW)
    File.write(File.join(@root, ".github/actions/setup/action.yml"),
               "runs:\n  steps:\n    - uses: actions/checkout@#{OLD} # v7.0.1\n")
  end

  def teardown = FileUtils.rm_rf(@root)

  def guard_offenders(text) = WorkflowActionPinTest.new("x").unpinned(text)

  def test_pins_reads_every_sha_pin_and_nothing_else
    pins = ActionPins.pins(@root)
    assert_equal %w[actions/checkout actions/checkout actions/cache actions/checkout ruby/setup-ruby],
                 pins.map(&:action)
    assert_equal "/restore", pins.find { |p| p.action == "actions/cache" }.path
    assert_equal({ [ OLD, "v7.0.1" ] => 3 }, ActionPins.summary(@root)["actions/checkout"])
  end

  def test_bump_moves_every_pin_of_one_action_sha_and_comment_together
    changed = ActionPins.bump(@root, "actions/checkout", tag: "v7.1.0", sha: NEW)

    assert_equal 3, changed.size
    text = File.read(@file)
    assert_includes text, "      - uses: actions/checkout@#{NEW} # v7.1.0\n"
    assert_includes text, "      - uses: \"actions/checkout@#{NEW}\" # v7.1.0\n", "a quoted value keeps its quotes"
    assert_includes File.read(File.join(@root, ".github/actions/setup/action.yml")), "actions/checkout@#{NEW} # v7.1.0"
    assert_includes text, "ruby/setup-ruby@#{OLD} # v1.200.0", "another action is not touched"
    assert_includes text, "actions/cache/restore@#{OLD} # v4 (restore only)"
    assert_includes text, "reusable-ci.yml@main", "a same-org workflow is not touched"
    assert_empty guard_offenders(text), "what bump writes passes the pin guard"
    assert_empty ActionPins.bump(@root, "actions/checkout", tag: "v7.1.0", sha: NEW), "a second run changes nothing"
  end

  def test_bump_keeps_a_sub_path_and_the_comments_note
    ActionPins.bump(@root, "actions/cache", tag: "v5.0.0", sha: NEW)
    assert_includes File.read(@file), "        uses: actions/cache/restore@#{NEW} # v5.0.0 (restore only)\n"
    assert_empty guard_offenders(File.read(@file))
  end

  def test_a_dry_run_writes_nothing
    changed = ActionPins.bump(@root, "actions/checkout", tag: "v7.1.0", sha: NEW, write: false)
    assert_equal 3, changed.size
    assert_equal WORKFLOW, File.read(@file)
  end

  def test_bump_refuses_a_short_sha_and_a_branch_name
    assert_raises(ActionPins::Error) { ActionPins.bump(@root, "actions/checkout", tag: "v7.1.0", sha: "abc123") }
    assert_raises(ActionPins::Error) { ActionPins.bump(@root, "actions/checkout", tag: "main", sha: NEW) }
    assert_equal WORKFLOW, File.read(@file)
  end

  def test_resolve_prefers_the_commit_an_annotated_tag_points_at
    asked = []
    remote = lambda do |url, *patterns|
      asked << [ url, patterns ]
      "#{TAGGED}\trefs/tags/v7.1.0\n#{NEW}\trefs/tags/v7.1.0^{}\n"
    end
    assert_equal NEW, ActionPins.resolve("actions/checkout", "v7.1.0", ls_remote: remote)
    assert_equal [ [ "https://github.com/actions/checkout", [ "refs/tags/v7.1.0", "refs/tags/v7.1.0^{}" ] ] ], asked
    assert_equal TAGGED, ActionPins.resolve("actions/checkout", "v7.1.0", ls_remote: ->(*) { "#{TAGGED}\trefs/tags/v7.1.0\n" })
  end

  # The lookup is by the EXACT ref. A remote may answer more rows than were asked for; a row whose ref only starts
  # or ends like the tag (a longer tag, a release candidate, a nested ref) is not the tag, in any row order.
  def test_resolve_reads_only_the_exact_ref_whatever_else_the_remote_answers
    near = [ "#{OLD}\trefs/tags/v7.1.0-rc1", "#{OLD}\trefs/tags/v7.1.0-rc1^{}", "#{OLD}\trefs/tags/v7.1.00",
             "#{OLD}\trefs/tags/v7.1", "#{OLD}\trefs/tags/nested/refs/tags/v7.1.0^{}", "#{OLD}\trefs/heads/v7.1.0" ]
    exact = [ "#{TAGGED}\trefs/tags/v7.1.0", "#{NEW}\trefs/tags/v7.1.0^{}" ]
    [ near + exact, exact + near, [ near[0], exact[1], near[1], exact[0], *near[2..] ] ].each do |rows|
      assert_equal NEW, ActionPins.resolve("actions/checkout", "v7.1.0", ls_remote: ->(*) { "#{rows.join("\n")}\n" })
    end
    assert_equal TAGGED, ActionPins.resolve("actions/checkout", "v7.1.0", ls_remote: ->(*) { "#{[ *near, exact[0] ].join("\n")}\n" })
    error = assert_raises(ActionPins::Error) { ActionPins.resolve("actions/checkout", "v7.1.0", ls_remote: ->(*) { "#{near.join("\n")}\n" }) }
    assert_equal "actions/checkout has no tag v7.1.0", error.message
  end

  def test_resolve_refuses_a_missing_tag_a_branch_and_a_bad_name
    error = assert_raises(ActionPins::Error) { ActionPins.resolve("actions/checkout", "v9.9.9", ls_remote: ->(*) { "" }) }
    assert_equal "actions/checkout has no tag v9.9.9", error.message
    never = ->(*) { flunk "GitHub must not be asked" }
    assert_raises(ActionPins::Error) { ActionPins.resolve("actions/checkout", "main", ls_remote: never) }
    assert_raises(ActionPins::Error) { ActionPins.resolve("https://evil.example/x", "v1", ls_remote: never) }
  end

  def test_latest_is_the_highest_full_release_by_number_not_by_text
    remote = ->(*) { "a\trefs/tags/v4\n#{OLD}\trefs/tags/v7.9.0\n#{NEW}\trefs/tags/v7.10.0\n#{NEW}\trefs/tags/v7.10.0^{}\n#{OLD}\trefs/tags/v8.0.0-beta\n" }
    assert_equal "v7.10.0", ActionPins.latest("actions/checkout", ls_remote: remote)
    assert_nil ActionPins.latest("actions/checkout", ls_remote: ->(*) { "" })
  end

  def test_the_command_lists_offline_and_refuses_unknown_arguments
    out, err, status = Open3.capture3(RbConfig.ruby, BIN, "list", chdir: @root)
    assert status.success?, err
    assert_match(/^actions\/checkout\s+v7\.0\.1\s+#{OLD}\s+\(3 lines\)$/, out)

    _, _, status = Open3.capture3(RbConfig.ruby, BIN, "bump", "actions/checkout", chdir: @root)
    assert_equal 2, status.exitstatus
    _, _, status = Open3.capture3(RbConfig.ruby, BIN, "bump", "actions/checkout", "v7.1.0", "--bogus", chdir: @root)
    refute status.success?
    _, _, status = Open3.capture3(RbConfig.ruby, BIN, "bump", "actions/checkout", "main", chdir: @root)
    assert_equal 1, status.exitstatus, "a branch name is refused before GitHub is asked"
    assert_equal WORKFLOW, File.read(@file)
  end

  # The real tree: every pin the guard accepts is one this reader sees, so a
  # bump cannot leave a line of the action behind.
  def test_the_reader_sees_every_pinned_line_in_this_repo
    root = File.expand_path("../..", __dir__)
    pinned_lines = ActionPins.files(root).sum do |file|
      File.read(file).each_line.count { |l| l.match?(/^\s*(?:-\s*)?uses:\s*["']?[\w.-]+\/[\w.-]+[^@\s]*@\h{40}/) }
    end
    assert_operator pinned_lines, :>, 20
    assert_equal pinned_lines, ActionPins.pins(root).size
    assert_empty ActionPins.pins(root).reject(&:version), "every pin carries its release in the comment"
  end
end

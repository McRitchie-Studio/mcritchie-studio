# frozen_string_literal: true

# `bin/release retro` with no RETRO_DOCS_DIR: the standalone CLI resolves
# Release::Retro.private_dir itself, writes outside the public hub, and commits
# nothing. Split from release_cli_retro_test.rb (a frozen append hotspot).
require_relative "release_cli_harness"

class ReleaseCliRetroPrivateDirTest < ReleaseCliHarness
  def test_retro_default_dir_is_the_private_agent_tree
    require "tmpdir"
    Dir.mktmpdir do |dir|
      setup = %(ENV.delete('RETRO_DOCS_DIR'); ENV['CLAUDE_PROJECTS_DIR'] = #{dir.inspect}; #{RETRO_STUB}) +
              %(; def commit_artifact_to_accepted(*) = raise("a private retro is never committed"))
      out = run_cli(["rel-retro", "--yes"], call: "retro", setup: setup)
      assert File.exist?(File.join(dir, ".agents/epics/retros/retro-rel-retro.md")), "retro lands privately: #{out}"
    end
  end
end

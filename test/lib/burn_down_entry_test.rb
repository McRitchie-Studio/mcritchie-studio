# frozen_string_literal: true

# [unit] "go" in a fresh clone of the hub reaches the burn-down SOP.
#
# The path a cold agent follows on a Mac that has nothing but the clone:
#   Claude Code auto-loads <clone>/CLAUDE.md; Codex reads <clone>/AGENTS.md
#     -> both say: no /Users/alex/projects/AGENTS.md means a fresh Mac, and "go" means
#        read docs/agents/agents/steffon/sops/burn-down.md (by PATH: bin/sop needs Ruby 3,
#        and a blank Mac has the system's 2.6)
#     -> the SOP: run log, owner touches, bin/ecosystem-build --preflight, the build, the
#        state restore, verify, and the last step that turns the notes into fixes.
# On a working Mac the same name resolves through the registry: bin/sop burn-down.
#
# Until 2026-12-28 the hub had no root CLAUDE.md or AGENTS.md, the protocol was a 684-line
# system page with no registry line, and bin/sop knew no burn-down name.
# History: task burn-down-says-go.
require "minitest/autorun"
require "open3"
require "rbconfig"
require_relative "../../bin/lib/sop_registry"

class BurnDownEntryTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SOP = "docs/agents/agents/steffon/sops/burn-down.md"
  TEMPLATE = "docs/agents/system/burn-down-runs/TEMPLATE.md"
  ENTRY_DOCS = %w[CLAUDE.md AGENTS.md].freeze

  def read(rel) = File.read(File.join(ROOT, rel), encoding: "UTF-8")

  # --- the name ---------------------------------------------------------------

  def test_burn_down_is_a_registered_sop_owned_by_steffon
    entry = SopRegistry.resolve(SopRegistry.entries(ROOT), "burn-down")

    refute_nil entry, "bin/sop knows no `burn-down`"
    assert_equal SOP, entry.path
    assert_equal "Steffon", entry.owner
    refute_nil entry.summary, "the SOP carries a registry line, so Start Here says what it is for"
  end

  def test_bin_sop_resolves_the_name_and_its_spoken_forms
    [ "burn-down", "burn down", "Burn Down" ].each do |name|
      out, status = Open3.capture2e(RbConfig.ruby, File.join(ROOT, "bin/sop"), "--root", ROOT, name)

      assert status.success?, "bin/sop #{name.inspect}: #{out}"
      assert_equal File.join(ROOT, SOP), out.strip
    end
  end

  def test_the_old_system_page_is_gone_and_nothing_names_it
    refute File.exist?(File.join(ROOT, "docs/agents/system/house-burn-down.md")), "one home for the protocol"
    hits = Dir.glob("{README.md,CLAUDE.md,AGENTS.md,Brewfile,bin/**/*,config/**/*,docs/**/*.md,db/seeds/*.rb}", base: ROOT)
              .select { |rel| File.file?(File.join(ROOT, rel)) }
              .select { |rel| File.read(File.join(ROOT, rel), encoding: "UTF-8", invalid: :replace).include?("house-burn-down") }

    assert_empty hits, "these still name the retired page: #{hits.join(', ')}"
  end

  # --- the fresh-clone entry ----------------------------------------------------

  def test_both_entry_docs_send_go_on_a_fresh_mac_to_the_sop_by_path
    ENTRY_DOCS.each do |doc|
      text = read(doc)

      assert_includes text, SOP, "#{doc} names the SOP file by its path in the clone"
      assert File.file?(File.join(ROOT, SOP)), "the path #{doc} names exists in the clone"
      assert_match(/"go" means: run the burn-down SOP/, text, doc)
      assert_includes text, "/Users/alex/projects/AGENTS.md", "#{doc} says how to tell a fresh Mac from a working one"
      assert_match(/does not exist/, text, doc)
      assert_includes text, "bin/ecosystem-build --preflight", "#{doc} names the first command"
      assert_match(/Ruby 3/, text, "#{doc} says why the path and not bin/sop")
    end
  end

  # Every hub session and every desk loads the root CLAUDE.md, so it stays thin and
  # carries no operating rule of its own.
  def test_the_entry_docs_stay_thin_and_defer_on_a_working_mac
    ENTRY_DOCS.each do |doc|
      text = read(doc)

      assert_operator text.lines.count, :<=, 40, "#{doc} is the fresh-clone entry, not a second operating model"
      assert_operator text.bytesize, :<=, 2_000, doc
      assert_match(/adds nothing to (it|them)/, text, doc)
      refute_match(/@AGENTS\.md|bin\/task begin/, text, "#{doc} must not restate or import the operating model")
    end
  end

  # --- the SOP ----------------------------------------------------------------

  def test_the_sop_is_about_120_lines
    assert_operator read(SOP).lines.count, :<=, 140, "the protocol was cut from 684 lines; the script owns the detail"
  end

  def test_the_sop_walks_go_from_the_preflight_to_the_restore
    text = read(SOP)
    steps = [ "## Step 0: start the run log", "## Step 1: owner touches", "## Step 2: go", "## Step 4: restore the agent state",
              "## Step 5: verify", "## Step 6: close the run, notes become fixes" ]

    positions = steps.map { |heading| text.index(heading) }
    refute_includes positions, nil, "a step heading is missing: #{steps.zip(positions).select { |_, at| at.nil? }.map(&:first)}"
    assert_equal positions.sort, positions, "the steps are in order"
    assert_includes text, "bin/ecosystem-build --preflight"
    assert_includes text, "bin/agents-backup restore-all", "the state restore is named as a step (card backup-restores-whole-state builds it)"
    assert_includes text, "exit code 1", "the SOP says what a red line does to the build"
  end

  # Alex McRitchie's ruling, 2026-12-28: each run takes notes and is a refactor event.
  def test_the_sop_makes_each_run_a_refactor_event
    text = read(SOP)

    assert_match(/a run is a refactor event/i, text)
    assert_includes text, TEMPLATE.delete_prefix("docs/agents/system/"), "the SOP links the run-log template"
    last_step = text[/## Step 6:.*?(?=^## )/m]
    assert_match(/script change/, last_step)
    assert_match(/change to this page/, last_step)
    assert_match(/waived/, last_step)
    assert_match(/one PR/, last_step, "the fixes ship with the log, in the same pass")
    assert_match(/^## Run history$/, text)
  end

  def test_the_run_log_template_records_what_the_ruling_asks_for
    text = read(TEMPLATE)

    [ "Friction", "## Owner touches", "## Not restored", "## Totals", "Start", "End" ].each do |part|
      assert_includes text, part
    end
    assert_match(/no secret/i, text, "the hub is a public repo")
  end

  def test_every_relative_link_in_the_new_pages_resolves
    [ SOP, TEMPLATE, *ENTRY_DOCS ].each do |rel|
      read(rel).scan(/\]\(([^)#\s]+)(?:#[^)]*)?\)/).flatten.reject { |href| href.start_with?("http") }.each do |href|
        target = File.expand_path(href, File.dirname(File.join(ROOT, rel)))
        assert File.exist?(target), "#{rel} links #{href}, which does not exist"
      end
    end
  end
end

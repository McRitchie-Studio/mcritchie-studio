# frozen_string_literal: true

# bin/agent-worktree's DESK AUDIT: which desks the sweep sees and judges, how `remove` finds
# one.
#   1. snapshot sees worktrees outside <repo>/.worktrees/, wherever git registered them.
#   2. `cleanup --reclaim` must not withhold EVERY discovered-repo desk for lack of a bound
#     task.
#   3. `remove` does not normalize `_` to `-` before looking.
# Real git repos in a tmpdir; `load`ed in a subprocess, except `remove`, which runs the binary.
# History: task desk-audit-sees-every-desk.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "../support/session_env"

class AgentWorktreeDeskDiscoveryTest < Minitest::Test
  BIN = File.expand_path("../../bin/agent-worktree", __dir__)

  GIT_IDENTITY = {
    "GIT_AUTHOR_NAME" => "Desk Test", "GIT_AUTHOR_EMAIL" => "desk@test.invalid",
    "GIT_COMMITTER_NAME" => "Desk Test", "GIT_COMMITTER_EMAIL" => "desk@test.invalid"
  }.freeze

  def setup
    # realpath: git reports worktree paths realpath'd, and /var and /tmp are symlinks on macOS.
    @root = File.realpath(Dir.mktmpdir("desk-discovery"))
  end

  def teardown
    FileUtils.rm_rf(@root) if @root
  end

  # --- 1. snapshot sees a worktree wherever git registered it ---------------------------

  def test_snapshot_finds_worktrees_registered_outside_the_managed_tree
    hub = init_repo("mcritchie-studio")
    gem = init_repo("gem-lib")
    git!(hub, "worktree", "add", "-q", File.join(@root, "scratch", "hub-scratch-desk"), "-b", "feat/hub-scratch")
    git!(gem, "worktree", "add", "-q", File.join(@root, ".worktrees", "gem-lib", "projects-root-desk"), "-b", "feat/pr")
    git!(hub, "worktree", "add", "-q", File.join(hub, ".worktrees", "managed-desk"), "-b", "feat/managed")

    out = run_in_script(<<~RUBY)
      records = stack_records
      print records.map { |r| [worktree_label(r), r[:dir]] }.sort.inspect
    RUBY

    assert_equal [
      ["gem-lib/projects-root-desk", File.join(@root, ".worktrees", "gem-lib", "projects-root-desk")],
      ["mcritchie-studio/hub-scratch-desk", File.join(@root, "scratch", "hub-scratch-desk")],
      ["mcritchie-studio/managed-desk", File.join(hub, ".worktrees", "managed-desk")]
    ].inspect, out,
                 "every git-registered worktree is a desk of its REAL repo, wherever it lives — and " \
                 "the primary checkouts themselves are not desks"
  end

  # The ledger keys on the path string: listing one desk twice (glob + git) or under a new
  # spelling would open a second DeskRecord for a desk it already tracks.
  def test_a_managed_desk_git_also_lists_is_enumerated_once_under_its_glob_path
    hub = init_repo("mcritchie-studio")
    git!(hub, "worktree", "add", "-q", File.join(hub, ".worktrees", "managed-desk"), "-b", "feat/managed")

    out = run_in_script(<<~RUBY)
      print stack_dirs(apps.fetch("mcritchie-studio")).inspect
    RUBY

    assert_equal [File.join(hub, ".worktrees", "managed-desk")].inspect, out
  end

  # --- 2. reclaim judges a discovered repo's desk by git -------------------------------

  def test_reclaim_nominates_a_clean_merged_pushed_idle_discovered_desk_and_names_each_hold
    gem = gem_with_origin
    desk(gem, "clean-merged") do |dir|
      commit!(dir, "landed.txt")
      git!(dir, "push", "-q", "origin", "HEAD:refs/heads/feat/clean-merged", "HEAD:refs/heads/main")
    end
    desk(gem, "dirty-desk") { |dir| File.write(File.join(dir, "scratch.txt"), "wip") }
    desk(gem, "unpushed-desk") { |dir| commit!(dir, "local-only.txt") }
    desk(gem, "unmerged-desk") do |dir|
      commit!(dir, "in-review.txt")
      git!(dir, "push", "-q", "origin", "HEAD:refs/heads/feat/unmerged-desk")
    end
    git!(gem, "fetch", "-q", "origin")

    out = partition(idle: true)

    assert_includes out, "FREE gem-lib/clean-merged",
                    "clean, nothing unpushed, merged into origin/main, no open PR, idle: reclaimable"
    assert_match %r{HELD gem-lib/dirty-desk: tree is dirty}, out
    assert_match %r{HELD gem-lib/unpushed-desk: 1 commit\(s\) on HEAD are on no remote \(unpushed\)}, out
    assert_match %r{HELD gem-lib/unmerged-desk: unmerged: HEAD is not contained in origin/main}, out
    assert_match %r{RATIONALE gem-lib/clean-merged: merged into origin/main, nothing unpushed, tree clean}, out
  end

  def test_the_idle_window_still_holds_a_fresh_discovered_desk_git_would_clear
    gem = gem_with_origin
    desk(gem, "fresh-desk") { |_dir| nil }

    out = partition(idle: false)

    assert_match %r{HELD gem-lib/fresh-desk: the desk is only .* idle window}, out,
                 "git clearing a desk is not permission to skip the age guard: a fresh desk is " \
                 "git-identical to a merged one"
  end

  def test_an_open_pr_or_an_unanswerable_github_holds_a_discovered_desk
    gem = gem_with_origin
    desk(gem, "pr-desk") { |_dir| nil }

    open_pr = partition(idle: true, env: { "AGENT_WORKTREE_OPEN_PR" => "41" })
    no_gh = partition(idle: true, env: { "AGENT_WORKTREE_OPEN_PR" => "unavailable" })

    assert_match %r{HELD gem-lib/pr-desk: an OPEN pull request \(#41\)}, open_pr
    assert_match %r{HELD gem-lib/pr-desk: could not ask GitHub .* no board record to fall back on}, no_gh,
                 "a bound desk falls back on its board record when gh is out; a discovered desk has none"
  end

  def test_a_discovered_ship_workspace_stays_withheld
    gem = gem_with_origin
    git!(gem, "worktree", "add", "-q", "--detach", File.join(gem, ".worktrees", "_ship"), "origin/main")

    out = partition(idle: true, env: { "AGENT_WORKTREE_RELEASE_CLAIM" => "none" })

    assert_match %r{HELD gem-lib/_ship: a release workspace \(_ship\) in a discovered repo stays withheld}, out
  end

  # --- review rework: the ways the widened sweep could call an in-use desk safe ----------

  # Carl's reproduction. A REGISTERED app now lists every worktree git knows, including
  # Claude Code's `.claude/worktrees/*` — unbound, so the unbound fail-open read it FREE
  # while a session worked in it. Listed, yes; nominated, never.
  def test_a_desk_outside_the_managed_root_is_listed_but_never_nominated
    hub = repo_with_origin("mcritchie-studio")
    desk(hub, "cc-session", at: File.join(hub, ".claude", "worktrees", "cc-session")) { |_dir| nil }
    desk(hub, "managed-twin") { |_dir| nil }
    gem = repo_with_origin("gem-lib")
    desk(gem, "projects-root-desk", at: File.join(@root, ".worktrees", "gem-lib", "projects-root-desk")) { |_dir| nil }

    hub_out = partition(idle: true, app: "mcritchie-studio")
    gem_out = partition(idle: true)

    assert_match %r{HELD mcritchie-studio/cc-session: outside the managed desk root .* remove it deliberately}, hub_out
    assert_includes hub_out, "FREE mcritchie-studio/managed-twin",
                    "control: the same clean, merged, idle desk inside .worktrees is still nominated"
    assert_match %r{HELD gem-lib/projects-root-desk: outside the managed desk root}, gem_out
  end

  # desk-ledger-stops-ghosting. The registry the board syncs from marks each desk with the
  # SAME verdict the reclaim hold reads, so the board can list a scratch worktree without
  # opening a ledger episode it would never see closed (DeskRecord.sync!).
  def test_the_snapshot_marks_each_desk_managed_or_not_and_counts_the_unmanaged
    hub = repo_with_origin("mcritchie-studio")
    desk(hub, "cc-session", at: File.join(hub, ".claude", "worktrees", "cc-session")) { |_dir| nil }
    desk(hub, "managed-twin") { |_dir| nil }

    out = run_in_script(<<~RUBY, env: { "AGENT_WORKTREE_OPEN_PR" => "none", "AGENT_WORKTREE_TASK_JSON" => nil })
      payload = snapshot_payload
      flags = payload["worktrees"].map { |w| [w["label"], w["managed"]] }.sort
      print({ flags: flags, unmanaged: payload["summary"]["unmanaged"] }.inspect)
    RUBY

    assert_equal({ flags: [["mcritchie-studio/cc-session", false], ["mcritchie-studio/managed-twin", true]],
                   unmanaged: 1 }.inspect, out)
  end

  # Steffon's reproduction. A two-repo task cuts `feat/<slug>` in both repos; a cache keyed
  # on the branch alone handed the hub's "no open PR" to the gem desk.
  def test_the_open_pr_answer_is_never_shared_across_repos_on_one_branch_name
    out = run_in_script(<<~RUBY)
      def compute_open_pr_for_branch(record, _branch)
        record[:app]["repo"].end_with?("gem-lib") ? [:open, "12"] : [:none, nil]
      end
      hub = { app: { "repo" => "/p/mcritchie-studio" }, branch: "feat/two-repo", dir: "/p/mcritchie-studio/.worktrees/two-repo" }
      gem = { app: { "repo" => "/p/gem-lib" }, branch: "feat/two-repo", dir: "/p/gem-lib/.worktrees/two-repo" }
      print [open_pr_for_branch(hub), open_pr_for_branch(gem)].inspect
    RUBY

    assert_equal '[[:none, nil], [:open, "12"]]', out,
                 "the gem desk's own open PR must be asked about, not read from the hub's answer"
  end

  # A branch NAME is reused — a squash-merged branch keeps taking commits — so only a PR
  # merged at exactly the desk's HEAD vouches for it.
  def test_a_merged_pr_counts_only_when_its_head_is_the_desks_head
    head = "a" * 40
    out = run_in_script(<<~RUBY, env: { "AGENT_WORKTREE_MERGED_PR" => nil })
      def command_available?(_n) = true
      def github_repo_slug(_d) = "o/gem-lib"
      def git_value(_d, *_a) = #{head.inspect}
      PRS = { stale: '[{"number":7,"headRefOid":"#{"b" * 40}"}]', current: '[{"number":9,"headRefOid":"#{head}"}]' }
      def capture_status(*_a) = [true, PRS.fetch($which), ""]
      record = { dir: "/p/gem-lib/.worktrees/d", branch: "feat/d" }
      $which = :stale
      stale = merged_pr_for_branch(record)
      $which = :current
      print [stale, merged_pr_for_branch(record)].inspect
    RUBY

    assert_equal '[[:none, nil], [:merged, "9"]]', out,
                 "a PR merged at an older commit of the same branch says nothing about the commits in the desk"
  end

  # An idle, clean, merged desk can still hold a hand-edited `.env.local`: gitignored, so
  # `git status --porcelain` is blind to it, and a teardown deletes it.
  def test_gitignored_work_edited_since_the_desk_was_cut_holds_it
    gem = repo_with_origin("gem-lib", ignore: ".env*\ntmp/\n")
    desk(gem, "env-edited") { |dir| File.write(File.join(dir, ".env.local"), "SECRET=mine") }
    desk(gem, "tmp-only") { |dir| FileUtils.mkdir_p(File.join(dir, "tmp")) && File.write(File.join(dir, "tmp", "x"), "1") }

    out = partition(idle: true, age: 2 * 3600)

    assert_match %r{HELD gem-lib/env-edited: gitignored work changed since the desk was cut \(\.env\.local\)}, out
    assert_includes out, "FREE gem-lib/tmp-only", "regenerable ignored paths (tmp/) never hold a desk"
  end

  # [unit] desk-branch-db-reclaim (cleanup audit 2026-11-28, A4; system audit 2026-11-02,
  # finding 18). Generated residue held 93 desks the sweep could never reclaim: engine
  # test/dummy/tmp/ (76), a hub playwright/ holding only .auth and .cache (11), and an empty
  # nested .worktrees/ (6). All three are tool output; none is a builder's work. Each desk
  # has no baseline (legacy mtime rule), so every planted path is "touched since the cut".
  def test_generated_residue_never_holds_a_desk
    gem = repo_with_origin("gem-lib",
                           ignore: "test/dummy/tmp/\nplaywright/.auth/\nplaywright/.cache/\n.worktrees/\nnotes/\n")
    plant = lambda do |dir, rel, body = "x"|
      FileUtils.mkdir_p(File.dirname(File.join(dir, rel)))
      File.write(File.join(dir, rel), body)
    end
    # The engine tracks its dummy app, so git lists test/dummy/tmp/ itself, as on a real desk.
    plant.call(gem, "test/dummy/config.ru", "")
    git!(gem, "add", "-A")
    git!(gem, "commit", "-q", "-m", "dummy app")
    git!(gem, "push", "-q", "origin", "main")
    desk(gem, "dummy-tmp") { |dir| plant.call(dir, "test/dummy/tmp/storage/ab/blob") }
    desk(gem, "pw-output") do |dir|
      plant.call(dir, "playwright/.auth/state.json", "{}")
      plant.call(dir, "playwright/.cache/x/y.bin")
    end
    desk(gem, "empty-nest") { |dir| FileUtils.mkdir_p(File.join(dir, ".worktrees")) }
    # Controls: hand-written ignored work still holds, wherever it sits.
    desk(gem, "full-nest") { |dir| plant.call(dir, ".worktrees/inner/plan.md", "mine") }
    desk(gem, "notes") { |dir| plant.call(dir, "notes/plan.md", "mine") }

    out = partition(idle: true, age: 2 * 3600)

    assert_includes out, "FREE gem-lib/dummy-tmp", "an engine dummy app's tmp/ is test output"
    assert_includes out, "FREE gem-lib/pw-output", "a playwright/ holding only .auth and .cache is test output"
    assert_includes out, "FREE gem-lib/empty-nest", "an ignored directory with no files holds nothing"
    assert_match %r{HELD gem-lib/full-nest: gitignored work changed}, out
    assert_match %r{HELD gem-lib/notes: gitignored work changed since the desk was cut \(notes/\)}, out
  end

  # [unit] turf-vault keeps its program keypairs in the gitignored target/deploy/. target/ is
  # build output, but a teardown of a desk whose target/ holds a keypair deletes the key, so
  # such a target/ is never regenerable. A target/ with no keypair still is (the control).
  def test_a_target_holding_program_keypairs_holds_the_desk
    gem = repo_with_origin("gem-lib", ignore: "target\n")
    desk(gem, "keys") do |dir|
      FileUtils.mkdir_p(File.join(dir, "target", "deploy"))
      File.write(File.join(dir, "target", "deploy", "turf_vault-keypair.json"), "[1,2,3]")
    end
    desk(gem, "build-only") do |dir|
      FileUtils.mkdir_p(File.join(dir, "target", "debug"))
      File.write(File.join(dir, "target", "debug", "lib.rlib"), "x")
    end

    out = partition(idle: true, age: 2 * 3600)

    assert_match %r{HELD gem-lib/keys: gitignored work changed since the desk was cut \(target/\)}, out
    assert_includes out, "FREE gem-lib/build-only", "plain build output never holds a desk"
  end

  # [unit] The playwright/ rule reads what is INSIDE the folder: a hand-written file there,
  # outside the test-output subfolders, still holds the desk.
  def test_a_hand_written_file_in_playwright_still_holds_the_desk
    gem = repo_with_origin("gem-lib", ignore: "playwright/\n")
    desk(gem, "pw-hand") do |dir|
      FileUtils.mkdir_p(File.join(dir, "playwright", ".auth"))
      File.write(File.join(dir, "playwright", ".auth", "state.json"), "{}")
      File.write(File.join(dir, "playwright", "scratch.spec.js"), "test('mine')")
    end

    out = partition(idle: true, age: 2 * 3600)

    assert_match %r{HELD gem-lib/pw-hand: gitignored work changed since the desk was cut \(playwright/\)}, out
  end

  # Guard catalog row 5.4: a desk records its gitignored digests at the cut, and the hold
  # compares only hand-written paths. Every file below is written NOW, after a stubbed
  # 2h-old cut, so the old mtime rule would hold all four desks: that is the control.
  def test_a_desk_with_a_baseline_holds_only_hand_written_paths_changed_since_the_cut
    gem = repo_with_origin("gem-lib",
                           ignore: ".env*\nconfig/master.key\nGemfile.lock\nplaywright/.auth/\ntest/dummy/public/\n")
    # The parents are tracked, as in a real repo, so git lists the ignored paths themselves.
    { "config/application.rb" => "", "playwright/playwright.config.js" => "", "test/dummy/config.ru" => "" }.each do |rel, body|
      FileUtils.mkdir_p(File.dirname(File.join(gem, rel)))
      File.write(File.join(gem, rel), body)
    end
    git!(gem, "add", "-A")
    git!(gem, "commit", "-q", "-m", "tracked parents")
    git!(gem, "push", "-q", "origin", "main")
    key = ->(dir, body) { FileUtils.mkdir_p(File.join(dir, "config")) && File.write(File.join(dir, "config", "master.key"), body) }
    copied = desk(gem, "copied-at-cut") { |dir| key.call(dir, "k") }
    edited = desk(gem, "edited-after-cut") { |dir| key.call(dir, "k") }
    added = desk(gem, "added-after-cut") { |_dir| nil }
    regenerated = desk(gem, "regenerated") { |_dir| nil }
    [copied, edited, added, regenerated].each do |dir|
      assert_equal "true", run_in_script("print record_ignored_baseline(#{dir.inspect})"), "FLOOR: #{dir} recorded"
    end

    key.call(copied, "k") # rewritten with the same content: a new mtime, the same digest
    key.call(edited, "changed by hand")
    File.write(File.join(added, ".env.local"), "SECRET=mine")
    File.write(File.join(regenerated, "Gemfile.lock"), "GEM\n")
    FileUtils.mkdir_p(File.join(regenerated, "playwright", ".auth"))
    File.write(File.join(regenerated, "playwright", ".auth", "state.json"), "{}")
    FileUtils.mkdir_p(File.join(regenerated, "test", "dummy", "public"))
    File.write(File.join(regenerated, "test", "dummy", "public", "app.css"), "body{}")

    out = partition(idle: true, age: 2 * 3600)

    assert_includes out, "FREE gem-lib/copied-at-cut", "a file copied in at the cut matches its own digest"
    assert_match %r{HELD gem-lib/edited-after-cut: gitignored work changed since the desk was cut \(config/master\.key\)}, out
    assert_match %r{HELD gem-lib/added-after-cut: gitignored work changed since the desk was cut \(\.env\.local\)}, out
    assert_includes out, "FREE gem-lib/regenerated", "regenerable output never holds a desk"
  end

  # The wiring: `new` records the baseline only for a desk it cut in this run, so a resume
  # (begin re-runs `new` every time) never blesses edits made since the cut.
  def test_new_records_the_baseline_only_for_a_desk_it_cut
    body = File.read(BIN)[/when "new"(.*?)\n  when "/m, 1]
    refute_nil body, "could not isolate the new block"
    assert_match(/ensure_git_worktree\(app, task, type\) do \|cut_dir, cut_branch\|\n\s+cut_here = true/, body)
    assert_includes body, "record_ignored_baseline(dir) if cut_here"
  end

  # --- 3. remove finds the desk by its real name first ---------------------------------

  def test_remove_resolves_a_desk_whose_slug_holds_an_underscore
    gem = gem_with_origin
    desk(gem, "studio-s3-ignores-qa_env") { |_dir| nil }

    out, err, = Open3.capture3(env, "ruby", BIN, "remove", "gem-lib", "studio-s3-ignores-qa_env")
    said = "#{out}#{err}"

    refute_includes said, "missing worktree", "the desk exists; normalizing `_` to `-` looked elsewhere"
    assert_includes said, "gem-lib/studio-s3-ignores-qa_env"
    assert Dir.exist?(File.join(gem, ".worktrees", "studio-s3-ignores-qa_env")), "a dry run destroys nothing"
  end

  def test_remove_still_normalizes_a_name_no_desk_matches_exactly
    gem = gem_with_origin
    desk(gem, "plain-desk") { |_dir| nil }

    out, err, = Open3.capture3(env, "ruby", BIN, "remove", "gem-lib", "Plain_Desk")

    refute_includes "#{out}#{err}", "missing worktree"
    assert_includes "#{out}#{err}", "gem-lib/plain-desk"
  end

  # A path must BE a desk: the primary checkout was accepted as a remove candidate.
  def test_remove_refuses_a_path_that_is_not_one_of_the_apps_desks
    gem = gem_with_origin
    desk(gem, "a-real-desk") { |_dir| nil }

    out, err, = Open3.capture3(env, "ruby", BIN, "remove", "gem-lib", gem)
    said = "#{out}#{err}"

    assert_includes said, "not a desk of gem-lib: #{gem}"
    refute_includes said, "remove candidate"
  end

  def test_the_primary_checkout_is_refused_however_it_is_reached
    gem = gem_with_origin

    # The app is built inline, not looked up: a lookup that aborted ("unknown app") would also
    # read as REFUSED and prove nothing — measured, it did exactly that.
    out = run_in_script(<<~RUBY)
      app = { "slug" => "gem-lib", "repo" => #{gem.inspect} }
      verdicts = [#{(gem + "/").inspect}, #{File.join(gem, ".worktrees", "a-desk").inspect}].map do |dir|
        refuse_primary_checkout!(app, dir)
        "ALLOWED"
      rescue SystemExit
        "REFUSED"
      end
      print verdicts.inspect
    RUBY

    assert_equal '["REFUSED", "ALLOWED"]', out,
                 "the primary is refused however it is spelled, and a desk is not — the guard must not " \
                 "depend on stack_dirs happening to exclude the primary"
  end

  private

  def env(extra = {})
    SessionEnv.neutralized.merge(GIT_IDENTITY).merge("PROJECTS_DIR" => @root, "AGENT_WORKTREE_DESK_SYNC" => "off")
              .merge(extra)
  end

  def git!(dir, *args)
    out, err, status = Open3.capture3(env, "git", "-C", dir, *args)
    raise "git #{args.join(" ")} failed in #{dir}: #{err}" unless status.success?

    out
  end

  def commit!(dir, file)
    File.write(File.join(dir, file), file)
    git!(dir, "add", file)
    git!(dir, "commit", "-q", "-m", file)
  end

  def init_repo(name)
    dir = File.join(@root, name)
    FileUtils.mkdir_p(dir)
    git!(dir, "init", "-q", "-b", "main")
    commit!(dir, "README")
    dir
  end

  # A discovered repo (not in the registry) with a bare origin, main pushed, origin/HEAD set.
  def gem_with_origin = repo_with_origin("gem-lib")

  def repo_with_origin(name, ignore: nil)
    origin = File.join(@root, "origins", "#{name}.git")
    FileUtils.mkdir_p(origin)
    git!(origin, "init", "-q", "--bare", "-b", "main")
    repo = init_repo(name)
    if ignore
      File.write(File.join(repo, ".gitignore"), ignore.gsub("\\n", "\n"))
      git!(repo, "add", ".gitignore")
      git!(repo, "commit", "-q", "-m", "ignore")
    end
    git!(repo, "remote", "add", "origin", origin)
    git!(repo, "push", "-q", "-u", "origin", "main")
    git!(repo, "remote", "set-head", "origin", "main")
    repo
  end

  def desk(repo, name, at: nil)
    dir = at || File.join(repo, ".worktrees", name)
    git!(repo, "worktree", "add", "-q", dir, "-b", "feat/#{name}", "origin/main")
    yield dir
    dir
  end

  # The sweep's own partition over the gem repo, one line per desk. `idle: true` stubs the
  # desk AGE and MTIME seams only — every other guard runs for real.
  # `age:` is the desk's stubbed age in seconds; the ignored-work check measures edits
  # against it, so a test that plants a file NOW passes an age that puts the cut before it.
  def partition(idle:, env: {}, app: "gem-lib", age: 10 * 86_400)
    stubs = idle ? "def desk_age_seconds(_r) = #{age}\ndef desk_touched_recently?(_r) = false\n" : ""
    run_in_script(<<~RUBY, env: { "AGENT_WORKTREE_OPEN_PR" => "none", "AGENT_WORKTREE_TASK_JSON" => nil }.merge(env))
      #{stubs}
      free, withheld = cleanup_partition(sweep_app_for(#{app.inspect}))
      lines = free.map { |r| "FREE \#{worktree_label(r)}" } +
              free.map { |r| "RATIONALE \#{worktree_label(r)}: \#{reclaim_evidence(r)[:rationale]}" } +
              withheld.map { |r, reason| "HELD \#{worktree_label(r)}: \#{reason}" }
      print lines.join("\\n")
    RUBY
  end

  def run_in_script(body, env: {})
    out, err, status = Open3.capture3(env(env), "ruby", "-e", "load #{BIN.inspect}\n#{body}")
    flunk "agent-worktree subprocess failed (exit #{status.exitstatus}):\n#{err}" unless status.success?

    out.strip
  end
end

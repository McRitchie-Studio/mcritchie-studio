require "securerandom"

class Release
  # Pure decision logic for the multi-repo `bin/release ship` ("Run Deployment").
  #
  # Like Release::GemfileRepin this is deliberately IO-free: no git, no gem push,
  # no bundle, no network. It takes plans/listings/text in and returns
  # symbols/booleans/arrays out, so the git + gem + bundle orchestration stays in
  # bin/release and ALL the sequencing/version/ordering decisions stay here, unit
  # tested. (bin/release `require`s this file directly — it has no Rails deps.)
  #
  # The five decisions a multi-repo ship turns on:
  #   * which prod-deploy adapter handles a repo            (strategy_handler)
  #   * the hub-before-satellites app order                 (ordered_app_groups)
  #   * which of a consumer's gems still need re-pinning     (gems_to_repin)
  #   * whether a gem version must still be published        (publish_needed?)
  #   * the QA-frozen SHA to ship for a repo (or fall back)  (frozen_sha)
  # Plus the PREPARE-side gem decisions (the producer-first publish moved up in
  # front of the pre-QA gate — publish-gems-before-qa):
  #   * what a consumer Gemfile needs for a published gem    (consumer_bump_action)
  #   * the stranded-work guard on an unbumped gem repo      (stranded_gem_work?)
  module ShipSequence
    module_function

    # The ecosystem hub. Release::Ordering already sorts gems before apps, but NOT
    # the hub before the satellites — the hub (SSO/source-of-truth) ships first so
    # a satellite never goes live against a hub that hasn't caught up.
    HUB = "mcritchie-studio"

    # The prod_deploy `strategy` → the bin/release handler that runs it. Raises on
    # an unregistered strategy so a typo in config/release_repos.yml fails loudly
    # at ship time rather than silently skipping a repo's deploy.
    #   * git_push_heroku — the conductor ref-pushes the frozen SHA to a Heroku
    #     git remote and smokes /up itself (rolio).
    #   * repo_script     — the conductor shells out to the repo's own deploy
    #     script in a ship workspace (turf-monster).
    #   * github_actions  — the conductor dispatches a GitHub Actions workflow and
    #     WATCHES it; the workflow does the Heroku push + hard /up smoke server-
    #     side (the hub — DevOps v2 Phase 2). The production Environment's
    #     required-reviewer approval was removed 2026-07-20, so the dispatched run
    #     deploys straight through — the ship-confirm is launching bin/release ship.
    #   * static_cloudflare — the conductor builds the app's static site in a ship
    #     workspace at the frozen SHA, uploads it to the app's R2 bucket, writes a
    #     release marker naming the SHA, and smokes /up and the marker from the
    #     Cloudflare host (bin/lib/static_cloudflare.rb; rantly first).
    STRATEGY_HANDLERS = {
      "git_push_heroku" => :git_push_heroku,
      "repo_script" => :repo_script,
      "github_actions" => :github_actions,
      "static_cloudflare" => :static_cloudflare
    }.freeze

    # Is there a production deployment target at all? An app may legitimately
    # have NO `prod_deploy` (turf-vault: no Heroku app exists). That is a
    # first-class case, NOT a misconfiguration — ship advances its main and
    # dispatches nothing, rather than aborting mid-ship the way a bogus adapter
    # naming a non-existent `bin/deploy` did on 2026-08-22 (after
    # push_frozen_main had already moved origin/main).
    #
    # A blank/absent strategy is "no target"; anything else goes to
    # strategy_handler, which still raises on an UNKNOWN strategy — a typo must
    # never be read as "nothing to deploy".
    def deploy_target?(adapter)
      # Plain Ruby, NOT .present? — bin/release.rb loads this model STANDALONE,
      # outside Rails, so ActiveSupport core extensions are not there.
      !(adapter || {})["strategy"].to_s.strip.empty?
    end

    # THE DEPLOY-TARGET PREFLIGHT — every registered deploy COMMAND must exist
    # before the ship moves ANY repo's main.
    #
    # The 2026-08-22 wedge: chain-ops declared `command: bin/deploy` for a script
    # that never existed. Nothing checked until ship RAN it, and by then
    # push_frozen_main had already advanced chain-ops' origin/main — so the abort
    # left main moved, the deploy un-run, and turf-monster unable to ship in the
    # same release. Checking up front turns that mid-ship wedge into a refusal
    # with nothing moved.
    #
    # PURE — the existence probe is INJECTED as a block (repo, command) -> bool,
    # so this is testable with no filesystem and no sibling checkouts, and the
    # shell owns the I/O. Returns the human-readable reasons, empty when clean.
    # Only `repo_script` declares a command; the other strategies name a remote or
    # a workflow, which cannot be probed on disk.
    def missing_deploy_commands(groups)
      Array(groups).filter_map do |group|
        adapter = group["prod_deploy"] || {}
        next unless adapter["strategy"].to_s == "repo_script"

        command = adapter["command"].to_s.strip
        next "#{group['repo']}: prod_deploy is repo_script but names no `command`" if command.empty?
        next if yield(group["repo"], command)

        "#{group['repo']}: prod_deploy.command #{command} does not exist"
      end
    end

    def strategy_handler(adapter)
      STRATEGY_HANDLERS.fetch(adapter.to_s) do
        known = STRATEGY_HANDLERS.keys.join(", ")
        raise ArgumentError, "unknown prod_deploy strategy: #{adapter.inspect} (known: #{known})"
      end
    end

    # --- github_actions deploy: WHICH run did our dispatch create? -------------
    #
    # bin/release's dispatch_and_watch fires `gh workflow run` and must then WATCH
    # the run it created — but `gh workflow run` prints no run id, and `gh run list
    # --limit 1` returns the newest run, which BEFORE ours registers is a PRIOR
    # concluded run of the same workflow (prod deploys repeat). Watching that stale
    # run would read a wrong verdict → a FALSE-GREEN production deploy.
    #
    # GitHub run ids increase monotonically, so the choice is: given the newest id
    # snapshotted BEFORE dispatch (`before_id`) and a newest id read during the
    # poll (`latest_id`), the dispatched run is the first `latest_id` STRICTLY
    # GREATER than `before_id`. This is the pure decision; the I/O (the two `gh run
    # list` reads, the retries, the sleeps) stays in the shell.
    #
    # FAILS CLOSED — nil in, nil out. `before_id` is nil when the shell could not
    # read the pre-dispatch snapshot (gh failed), and `latest_id` is nil on a
    # transient poll-read failure; either way NO run is selected, so the shell
    # aborts (or keeps polling) rather than latch the wrong run. `before_id` of 0
    # is the GENUINE empty case (the workflow had no prior runs) — the first run,
    # any id > 0, is then ours.
    def new_run_id(before_id, latest_id)
      return nil if before_id.nil? || latest_id.nil?

      latest_id > before_id ? latest_id : nil
    end

    # --- github_actions deploy: WHICH run is ours, by correlation id ----------
    #
    # THE GAP new_run_id CANNOT CLOSE (guard-catalog row 7.4). "The first run
    # strictly newer than the snapshot" is ours only while nobody else dispatches
    # the same workflow inside the window. A second conductor, a hand dispatch, or
    # a rollback racing a ship each register a run that is ALSO newer than the
    # snapshot, and `--limit 1` hands back whichever is newest — so the conductor
    # watches someone else's deploy and reports its verdict as ours. On
    # prod-deploy.yml that is a production verdict about the wrong SHA.
    #
    # BY CONSTRUCTION, NOT BY TIMING. Each dispatch carries a fresh
    # `correlation_id` input, and every workflow dispatch_and_watch drives declares
    # `run-name: … [${{ inputs.correlation_id }}]`, so GitHub stamps the id into
    # the run's displayTitle. The poll then selects the run whose title carries
    # OUR marker; a concurrent run carries a different one and cannot match. The
    # strictly-greater check stays as a second, independent belt.
    #
    # The id is hex, so the marker needs no escaping inside the jq string below.
    CORRELATION_INPUT = "correlation_id"

    def correlation_id(random: SecureRandom)
      "dw-#{random.hex(8)}"
    end

    # The literal the workflows' run-name wraps the id in: `[<id>]`. Bracketed so
    # one id can never match as a substring of a longer one's title by accident.
    def run_name_marker(cid)
      "[#{cid}]"
    end

    # The `gh run list --jq` filter that answers "our run's id": the newest run
    # (gh lists newest first) whose displayTitle carries the marker, or EMPTY when
    # none does yet — which the shell maps to 0, the same "no run yet" the
    # unfiltered read reports, so the poll and both aborts read it unchanged.
    def correlated_run_jq(cid)
      %(map(select((.displayTitle // "") | contains(#{run_name_marker(cid).inspect}))) | .[0].databaseId // empty)
    end

    # A WORKFLOW WITHOUT THE INPUT. `gh workflow run` dispatches the workflow file on
    # the DEFAULT branch, and GitHub refuses a dispatch naming an input that file
    # does not declare: `HTTP 422: Unexpected inputs provided: ["correlation_id"]`.
    # A 422 creates no run. The shell refuses there and never re-dispatches without
    # the id, so a run is only ever selected by its marker. Matched narrowly (the
    # refusal AND the input's name) so no other dispatch failure reads as this one.
    def correlation_input_rejected?(gh_output)
      out = gh_output.to_s
      out.include?("Unexpected inputs") && out.include?(CORRELATION_INPUT)
    end

    # --- github_actions deploy: the fallback watcher's per-poll STATE verdict ---
    #
    # When `gh run watch` DIES on a transient blip (a real GitHub `connection reset
    # by peer` / HTTP 500 mid-watch, seen LIVE on run 29450907913), bin/release's
    # run_concluded_success? falls back to re-reading the run's own state. This is
    # the pure decision that turns one `gh run view --json status,conclusion` read
    # into a verdict; the polling/sleeping IO stays in the shell.
    #
    # THE BUG THIS FIXES: a prod-deploy run can report a LIVE non-terminal status —
    # `waiting`, `queued`, or `in_progress` — for far longer than a short poll budget.
    # (Historically a `production` Environment required reviewer held it `waiting` for
    # as long as the operator took to click — 3h34m in the incident — before that
    # approval was removed 2026-07-20.) The old fallback polled only for `status ==
    # "completed"` on a 20×5s=100s budget, so a blip during that pause read the
    # still-live run as "never concluded" and failed the ship CLOSED over a run that
    # was simply not done. `completed` is the ONLY terminal status GitHub reports;
    # every other status (`waiting`, `queued`, `in_progress`, and any GitHub might
    # add) means the run is still LIVE.
    #
    #   * :success — completed + success → the deploy landed.
    #   * :failed  — completed + a non-success conclusion (failure/cancelled/
    #                timed_out/…) → a genuine terminal failure; fail closed PROMPTLY.
    #   * :pending — any non-`completed` status → the run is still live (paused for
    #                approval, queued, or running); KEEP WAITING. A mid-approval
    #                pause of ANY length is not a failed deploy. This is the fix.
    #
    # Note the asymmetry that keeps it fail-closed: an empty/unknown CONCLUSION on a
    # `completed` run is :failed (a completed run with no success is not a success),
    # while an empty/unknown STATUS is :pending (not completed = not concluded). The
    # shell's stuck-timeout — not this classifier — bounds an UNOBSERVABLE run (one
    # `gh run view` cannot read at all): reading a live status is affirmative proof
    # the run is alive, so an observable run holds exactly as `gh run watch` would.
    def run_watch_verdict(status, conclusion)
      return :pending unless status.to_s.strip == "completed"

      conclusion.to_s.strip == "success" ? :success : :failed
    end

    # Is the run PAUSED on a deployment-protection gate? The `waiting` status is
    # GitHub's signal for a protection rule holding a deployment (a required reviewer
    # or a wait timer). The `production` Environment's required-reviewer approval was
    # REMOVED on 2026-07-20 (task remove-prod-deploy-approval), so a normal prod run
    # no longer reaches `waiting`; this stays as defense-in-depth should a protection
    # rule ever be re-added — the status alone detects it, with no extra
    # `actions/runs/<id>/pending_deployments` read. Used only to tell the operator WHY
    # the watcher is holding (see run_concluded_success?); the run/skip decision is
    # run_watch_verdict's.
    def approval_pause?(status)
      status.to_s.strip == "waiting"
    end

    # --- github_actions deploy: the DISPATCH ARGV, and the abort when the run it
    # --- should have created NEVER APPEARS -------------------------------------
    #
    # THE DEFECT (rel-20260907-14cff2, measured). `bin/release prepare` printed
    # `gh workflow run qa-deploy.yml -f sha=0a0cc23`, GitHub created NO run, `gh`
    # emitted NO error and exited 0, and the conductor fell through to polling a QA
    # app that was still serving the OLD tree. The app was fine — it had simply
    # never been redeployed — so the boot poll timed out and prepare reported
    # "mcritchie-studio never returned /up 200 — QA is NOT green", remedy "retry
    # `bin/qa-server deploy`". Both are wrong. An identical manual dispatch of the
    # same workflow and SHA worked immediately. Cost: a whole prepare re-run, which
    # superseded an already-published studio-engine version.
    #
    # WHY A LONGER BOOT POLL IS THE WRONG FIX, emphatically. The app booted. A
    # bigger window polls the same stale tree for longer and then tells the same
    # lie. The missing fact is not "did it boot" but "was a run ever created", and
    # that is knowable in seconds — the shell already polls for exactly that run id
    # (new_run_id). The bug was never DETECTING nothing; it was reporting nothing
    # as a boot timeout.
    #
    # ONE SOURCE FOR THE COMMAND. dispatch_argv builds the argv the shell RUNS, and
    # undispatched_run_abort quotes that same builder — so the command an operator
    # is handed to reproduce the failure is, by construction, the command that
    # failed. A hand-written copy in the message would drift the first time an
    # input is added, and an operator pasting a subtly different dispatch would
    # conclude the workflow is fine.
    def dispatch_argv(workflow, inputs = {})
      argv = ["gh", "workflow", "run", workflow.to_s]
      (inputs || {}).each { |name, value| argv.push("-f", "#{name}=#{value}") }
      argv
    end

    # The operator-facing ABORT for a dispatch that created no run. Its PRECONDITION
    # is that the LAST post-dispatch read of the run list SUCCEEDED — because this
    # message asserts, as fact, that GitHub holds no run for it, and only the most
    # recent observation can support a claim about the run list's current state. An
    # EARLIER read that answered is not enough and never was: a read taken before
    # GitHub could have registered the run shows no new run for a reason that has
    # nothing to do with whether one exists. When the poll's last read FAILED, the
    # shell owes the operator unreadable_run_list_abort below, not this one: nil
    # run_id has two causes and only one of them is "no run exists". It must NAME three things, because the
    # incident above cost an hour for want of each:
    #   * the WORKFLOW — which dispatch silently did nothing,
    #   * the SHA      — which tree was supposed to go out (and therefore which
    #                    tree the app is still serving), and
    #   * the COMMAND  — the exact line to re-run by hand, which is how the defect
    #                    was originally distinguished from a broken app at all.
    # It also says, in the operator's words, what the failure is NOT: this is the
    # message that has to stop the next reader from retrying `bin/qa-server deploy`
    # or lengthening a boot poll against an app that was never redeployed.
    def undispatched_run_abort(workflow, inputs = {})
      command = dispatch_argv(workflow, inputs).join(" ")
      sha = (inputs || {})["sha"] || (inputs || {})[:sha]
      <<~MSG.strip
        #{workflow} was dispatched but GitHub registered NO run for it — the deploy NEVER RAN.
            workflow: #{workflow}
            sha:      #{sha.to_s.strip.empty? ? '(none supplied)' : sha}
            command:  #{command}
          This is NOT a boot timeout and NOT a slow dyno. Nothing was deployed, so the app is
          still serving its OLD tree and a /up poll would only confirm that old tree is healthy.
          Do NOT retry `bin/qa-server deploy` and do NOT lengthen the boot poll.
          Re-run the dispatch by hand and confirm a run appears, then re-run the release:
            #{command}
            gh run list --workflow #{workflow} --limit 3
      MSG
    end

    # The SECOND reason run_id comes back nil — and the reason this is a separate
    # message rather than a branch inside the one above.
    #
    # THE TWO CAUSES (measured in review of the abort above, before it shipped).
    # bin/release's registration poll ends with nil `run_id` when EITHER
    #   * its reads SUCCEEDED and none ever showed a run newer than the
    #     pre-dispatch snapshot — GitHub genuinely holds no run, OR
    #   * its reads FAILED (`gh run list` non-zero → correlated_run_id nil →
    #     new_run_id nil) — the run list could not be observed.
    # They are the same nil and they are OPPOSITE facts. The first supports
    # "the deploy NEVER RAN"; the second supports nothing, because nothing was
    # seen. Printing the first message for the second case tells an operator the
    # production deploy did not happen — and hands them a dispatch command to
    # re-run — while that deploy may be in flight. That is a SECOND production
    # deploy ordered on the strength of a read that never succeeded.
    #
    # WHICH CAUSE IT WAS IS DECIDED BY THE LAST READ, and the two are not cleanly
    # "all succeeded" versus "all failed" — a poll can do both in turn. The common
    # mixed shape is a read that answers early, before GitHub has registered
    # anything, followed by failures once an App installation token expires
    # mid-poll (they expire ~hourly by design; the poll is ~60s wide). That early
    # read observed nothing about whether a run exists, so it must not buy the
    # NEVER-RAN claim: the poll ended unable to see the run list, which is this
    # message's case.
    #
    # SO THIS MESSAGE REPORTS THE OBSERVATION, NOT A VERDICT. It says what was
    # attempted, what could not be read, and that the state of the deploy is
    # UNKNOWN — then makes the remedy a CHECK rather than a re-dispatch. The
    # difference between the two remedies is the whole point: "re-run the
    # dispatch" is safe only once you know no run exists, and that is exactly
    # what this failure could not establish.
    #
    # The three labelled facts are the same three, for the same reason — and the
    # command is quoted from the same dispatch_argv builder, so it is still, by
    # construction, the command that ran.
    def unreadable_run_list_abort(workflow, inputs = {})
      command = dispatch_argv(workflow, inputs).join(" ")
      sha = (inputs || {})["sha"] || (inputs || {})[:sha]
      <<~MSG.strip
        #{workflow} was dispatched and the run list could NOT be read afterwards — whether a run
        was created is UNKNOWN.
            workflow: #{workflow}
            sha:      #{sha.to_s.strip.empty? ? '(none supplied)' : sha}
            command:  #{command}
          The post-dispatch `gh run list` was still FAILING when the poll gave up, so this is a
          failure to OBSERVE GitHub — it is NOT a report that the deploy did not happen.
          A run may exist and be deploying right now.
          Do NOT re-dispatch on the strength of this message: a blind re-dispatch can land a second
          deploy on top of a live one.
          CHECK FIRST, and re-dispatch only if no run for this SHA is there:
            gh auth status
            gh run list --workflow #{workflow} --limit 5
          If a run IS listed, WATCH it — do not dispatch another:
            gh run watch <that run id> --exit-status
          Only if the list comes back readable AND empty of a run for this SHA, dispatch by hand:
            #{command}
      MSG
    end

    # --- post-ship accepted re-baseline: should we advance origin/accepted? -----
    #
    # After a ship fast-forwards a repo's `main` to the frozen SHA, that repo's
    # persistent `accepted` integration branch (feature branches are cut from and
    # PR into it) is left STALE behind `main` — nothing re-baselines it, so the
    # conductor has had to run `git push origin origin/main:refs/heads/accepted` by
    # hand after every ship. bin/release now does it automatically (advance_accepted),
    # and this is the pure guard for that advance. DevOps v2 Phase 3, Slice 1.
    #
    # TRUE only when BOTH hold:
    #   * the repo HAS an origin/accepted (`accepted_exists`) — the post-v2 accepted
    #     ladder. A repo without one (rolio/turf, pre-Phase-5) is a clean NO-OP:
    #     this returns false and the caller pushes nothing, AND
    #   * there is a frozen SHA to push. Blank is never advanced — the caller's main
    #     push would already have aborted on a blank SHA, but the guard owns the
    #     decision, so it stays honest on its own.
    #
    # The I/O — the `ls-remote` existence probe against the remote and the
    # fail-closed (no --force) ref push — stays in bin/release's advance_accepted;
    # only the yes/no lives here.
    def advance_accepted?(sha:, accepted_exists:)
      return false unless accepted_exists

      !sha.to_s.strip.empty?
    end

    # --- WHY a fail-closed advance refused: accepted AHEAD vs genuinely DIVERGED -
    #
    # A refused (non-fast-forward) advance has TWO very different causes, and the
    # advice for one is destructive to the other:
    #
    #   :ahead    — accepted is missing NOTHING that shipped; it simply carries
    #               MORE. The normal consequence of a review pass merging PRs into
    #               accepted while a ship runs (different lanes, explicitly
    #               supported). Correct action: NOTHING.
    #   :diverged — accepted is genuinely missing shipped content. Correct action:
    #               MERGE main into accepted. Never a bare ref push, which would
    #               discard accepted's own commits.
    #
    # REGRESSION (rel-20260720-1fc111): the CLI called every refusal "DIVERGED" and
    # suggested `git push origin <sha>:refs/heads/accepted`. accepted was AHEAD, and
    # that command would have destroyed two concurrently-merged PRs.
    #
    # Two independent AHEAD signals, because topology alone is not enough:
    #   * main_is_ancestor  — plain ancestry: main is reachable from accepted.
    #   * main_tree_absorbed — CONTENT: main's tree is already in accepted's
    #     history. Load-bearing because the sweep merges accepted INTO release, so
    #     main ends up a MERGE COMMIT whose tree equals the accepted head it came
    #     from — and that merge commit is never in accepted's history, so ancestry
    #     is FALSE while nothing is actually missing.
    #
    # Each signal is TRI-STATE — :affirmed, :refuted, or :unknown — never a bare
    # boolean. The defect this method exists to fix was itself an ABSENCE of signal
    # (a non-fast-forward, which only says "not a fast-forward") read as a POSITIVE
    # one ("accepted has diverged"). Collapsing an unreadable git state into
    # :refuted would rebuild that same bug one layer down, so a signal we could not
    # READ says so, and the caller reports uncertainty instead of asserting a
    # confident verdict it cannot support.
    #
    # Resolution order:
    #   * ANY :affirmed ⇒ :ahead. Positive proof of absorption settles it; a second
    #     unreadable signal cannot subtract from evidence already in hand.
    #   * else ANY :unknown ⇒ :unknown. We cannot tell — say so, advise verification.
    #   * else (BOTH :refuted) ⇒ :diverged. Only proven-absent content is divergence.
    #
    # NARRATIVE DRIFT since #588 (publish-gems-before-qa, da71d865): its
    # bump_consumer_locks_for_qa commits consumer Gemfile.lock bumps onto `release`
    # during prepare, so for ANY gem-carrying release the frozen main's tree
    # legitimately differs from accepted's head tree. main_tree_absorbed is then
    # correctly :refuted and such a refusal lands on :diverged. That is a TRUE
    # verdict — the two changes compose correctly — but it means :ahead is now the
    # RARER outcome on the hub and :diverged a routine one. Do not read a run of
    # :diverged verdicts as this classifier regressing; check whether the release
    # carried a gem first.
    #
    # The git reads live in bin/release's advance_accepted; only the verdict here.
    def accepted_relation(main_is_ancestor:, main_tree_absorbed:)
      return :ahead if main_is_ancestor == :affirmed || main_tree_absorbed == :affirmed
      return :unknown if main_is_ancestor == :unknown || main_tree_absorbed == :unknown

      :diverged
    end

    # The app deploy groups with the hub pulled to the front, the rest left in
    # their incoming (producer-first) order. Stable: a non-hub group keeps its
    # relative position. Accepts symbol- OR string-keyed groups (repo_plan returns
    # symbols on the record side; the CLI sees string keys after JSON).
    def ordered_app_groups(app_groups)
      hub, rest = Array(app_groups).partition { |group| group_repo(group) == HUB }
      hub + rest
    end

    # The subset of `published_gem_names` whose line in `gemfile_text` still points
    # at a branch/source (so prod must be re-pinned to the published version before
    # it deploys). Composes GemfileRepin so the "what's a source ref" rule lives in
    # exactly one place. Already-pinned gems drop out → an idempotent re-pin pass.
    def gems_to_repin(published_gem_names, gemfile_text)
      Array(published_gem_names).select do |gem_name|
        Release::GemfileRepin.references_branch?(gemfile_text, gem_name)
      end
    end

    # --- prepare-side consumer bump: what does THIS Gemfile need? --------------
    #
    # prepare publishes gem members BEFORE the pre-QA gate and QA deploy (the
    # producer-first sequence, moved up from ship), then bumps each consumer's
    # COMMITTED Gemfile.lock on its release branch so CI, QA, and prod all build
    # the same lock. Per consumer × published gem, exactly one of:
    #   * :absent         — the Gemfile never declares the gem; touch nothing.
    #   * :rewrite_source — the line is a branch/source ref; re-pin it to the
    #                       published version (GemfileRepin.rewrite) + bump the lock.
    #   * :rewrite_pin    — a plain version pin the NEW version ESCAPES
    #                       (0.11.0 vs "~> 0.10"); rewrite the constraint
    #                       (GemfileRepin.rewrite_pin) + bump the lock.
    #   * :lock_only      — the pin already allows the new version (the standard
    #                       `~> x.y` patch/minor case); bump ONLY the lock.
    def consumer_bump_action(gemfile_text, gem_name, version)
      text = gemfile_text.to_s
      return :absent unless Release::GemfileRepin.gem_line_for(text, gem_name)
      return :rewrite_source if Release::GemfileRepin.references_branch?(text, gem_name)

      # The pin is rewritten ONLY UPWARD — to a version strictly newer than it names. A
      # version the pin allows is :lock_only; a version that ESCAPES it is :rewrite_pin ONLY
      # when the escape is upward. A below-floor (backward) version escapes downward: never
      # rewrite the pin down to it (the silent-downgrade sibling of stranded_gem_work?) —
      # leave the pin, :lock_only. In a well-formed pipeline the upstream strictly-newer guard
      # guarantees `version` is ahead; this is the transform owning that invariant itself.
      requirements = Release::GemfileRepin.version_requirements(text, gem_name)
      return :lock_only if Release::GemfileRepin.constraint_allows?(requirements, version)

      Release::GemfileRepin.escapes_upward?(requirements, version) ? :rewrite_pin : :lock_only
    end

    # The Gemfile text after the bump `consumer_bump_action` decided — the one
    # transform the shell applies per published gem before `bundle lock`.
    # :lock_only/:absent return the text unchanged (idempotent by construction).
    def bumped_gemfile(gemfile_text, gem_name, version)
      case consumer_bump_action(gemfile_text, gem_name, version)
      when :rewrite_source then Release::GemfileRepin.rewrite(gemfile_text, gem_name, version)
      when :rewrite_pin    then Release::GemfileRepin.rewrite_pin(gemfile_text, gem_name, version)
      else gemfile_text.to_s
      end
    end

    # The Gemfile text a consumer COMMITS for `version` of a published gem.
    #
    # A final: what bumped_gemfile decides, with a candidate floor (see below)
    # rewritten to the final's `"~> A.B"`.
    # A candidate (`x.y.z.rcN`): the SAME text the final would get whenever that
    # text admits the candidate, which is every in-range bump, so the Gemfile does
    # not change and the candidate rides the lock alone. When the final's pin would
    # exclude its own candidate (the final escapes the pin, or the line is a source
    # ref), the line carries GemfileRepin.candidate_range instead.
    def locked_gemfile(gemfile_text, gem_name, version)
      text = Release::GemfileRepin.drop_candidate(gemfile_text, gem_name)
      unless Release::GemCandidate.candidate?(version)
        return Release::GemfileRepin.rewrite_pin(text, gem_name, version) if Release::GemfileRepin.prerelease_requirement(text, gem_name)

        return bumped_gemfile(text, gem_name, version)
      end

      case consumer_bump_action(text, gem_name, Release::GemCandidate.final_of(version))
      when :rewrite_source, :rewrite_pin then Release::GemfileRepin.rewrite_candidate_range(text, gem_name, version)
      else text
      end
    end

    # The Gemfile `bundle lock` RESOLVES a candidate from: the committed text plus
    # the exact candidate requirement. Written, locked, and replaced by the
    # committed text before anything is staged.
    def resolving_gemfile(committed_text, gem_name, version)
      return committed_text.to_s unless Release::GemCandidate.candidate?(version)

      Release::GemfileRepin.pin_candidate(committed_text, gem_name, version)
    end

    # Does the committed line admit `version`? What makes a candidate line usable.
    def line_admits?(gemfile_text, gem_name, version)
      Release::GemfileRepin.constraint_allows?(Release::GemfileRepin.version_requirements(gemfile_text, gem_name), version)
    end

    # The published gems a consumer must re-lock before it deploys: its Gemfile line
    # is a source ref or names a prerelease, or its lock resolves a prerelease. The
    # lock is the usual witness: a candidate normally changes nothing in the Gemfile.
    def gems_to_relock(published_gem_names, gemfile_text, lockfile_text = "")
      Array(published_gem_names).select do |gem_name|
        Release::GemfileRepin.references_branch?(gemfile_text, gem_name) ||
          Release::GemfileRepin.prerelease_requirement(gemfile_text, gem_name) ||
          prerelease_locked?(lockfile_text, gem_name)
      end
    end

    def prerelease_locked?(lockfile_text, gem_name)
      prerelease_version?(locked_version(lockfile_text, gem_name))
    end

    # False for nil or blank. A version nobody can parse is not a release.
    def prerelease_version?(version)
      text = version.to_s.strip
      !text.empty? && Gem::Version.new(text).prerelease?
    rescue ArgumentError
      true
    end

    # The body of a Gemfile.lock's `GEM` sections — the RubyGems-sourced
    # resolutions only.
    #
    # A lockfile's top-level blocks (`GEM`, `PATH`, `GIT`, `PLATFORMS`,
    # `DEPENDENCIES`, `CHECKSUMS`, `BUNDLED WITH`) all start at column 0, and
    # `PATH`/`GIT` carry their OWN `specs:` list at the very same four-space
    # indent as `GEM`'s. So indent alone cannot tell a published gem from a
    # path- or git-sourced one — which matters most in `repin_consumers`, whose
    # whole job is Gemfiles that reference a branch. Sectioning first means a
    # `path:`/`git:` consumer can never satisfy a guard whose question is
    # "did the version we PUBLISHED TO RUBYGEMS land here?".
    def gem_sections(lockfile_text)
      lockfile_sections(lockfile_text, "GEM")
    end

    # The body of a Gemfile.lock's `PATH` sections — the exact complement of
    # `gem_sections`, and the one place a gem's OWN version shows up in its OWN
    # lockfile.
    #
    # WHY THIS EXISTS (the trap it closes): studio-engine bundles ITSELF as a path
    # gem, so its lock opens `PATH / remote: . / specs: / studio-engine (0.38.0)`
    # and the name never appears in a `GEM` section at all. `locked_version` is
    # deliberately GEM-only, so it answers nil for studio-engine in studio-engine
    # — correct for its own question ("did the version we PUBLISHED land here?"),
    # useless for this one ("did the version we just WROTE land here?"). Asserting
    # the version-bump commit's lockfile through the GEM-only read would have
    # looked like a working guard and asserted nothing.
    def path_sections(lockfile_text)
      lockfile_sections(lockfile_text, "PATH")
    end

    # The version `gem_name` resolves to in the lock's PATH sections, or nil.
    # Same spec-row grammar as `locked_version` — see its notes on indent depth,
    # platform suffixes, and why disagreeing rows return nil.
    def path_locked_version(lockfile_text, gem_name)
      spec_version(path_sections(lockfile_text), gem_name)
    end

    # Shared section walker. A lockfile's top-level blocks all start at column 0,
    # so a header line opens a section and the next column-0 line closes it.
    def lockfile_sections(lockfile_text, header)
      inside = false
      lockfile_text.to_s.lines.each_with_object([]) do |line, kept|
        if line.match?(/^\S/)
          inside = line.start_with?(header)
          next
        end
        kept << line if inside
      end.join
    end

    # The version `gem_name` RESOLVES TO in a Gemfile.lock's GEM section, or nil
    # when it does not resolve there at all. This is the READ-BACK behind
    # `lock_bump_landed?` — the shell asserts the version it just asked for
    # instead of inferring it.
    #
    # WHICH LINE. Within a GEM section a gem is named at three depths and only
    # one is a resolution:
    #   * 4 spaces — `    studio-engine (0.31.0)`   the SPEC. What we want.
    #   * 6 spaces — `      studio-engine (~> 0.30)` another spec's REQUIREMENT.
    #   * 2 spaces — `  studio-engine (~> 0.30)`     the DEPENDENCIES section.
    #
    # PLATFORM SUFFIXES. A native gem gets ONE SPEC ROW PER PLATFORM, and the
    # platform rides inside the parens: `ffi (1.17.4-aarch64-linux-gnu)`. The
    # version is everything BEFORE THE FIRST HYPHEN — that is not a guess, it is
    # Bundler's own lockfile grammar (LockfileParser::NAME_VERSION splits on
    # exactly that), so this agrees with Bundler by construction rather than by
    # resemblance. `Gem::Version.correct?` cannot be used to tell the two apart:
    # it ACCEPTS "1.17.4-aarch64-linux-gnu" (a hyphen reads as `.pre.`).
    #
    # The rows must AGREE. Every platform row of one gem carries the same
    # version; if they ever disagree the lock is not something we should be
    # asserting against, so return nil and let the caller fail closed.
    def locked_version(lockfile_text, gem_name)
      spec_version(gem_sections(lockfile_text), gem_name)
    end

    # The spec-row read shared by `locked_version` (GEM) and `path_locked_version`
    # (PATH): 4-space spec rows only, platform suffix stripped, nil unless every
    # row agrees.
    def spec_version(section_text, gem_name)
      raws = section_text
             .scan(/^ {4}#{Regexp.escape(gem_name.to_s)} \(([^()]+)\)$/)
             .flatten
      # Plain Ruby only — bin/release requires this file with no Rails loaded,
      # so no `presence`/`blank?` here.
      versions = raws.map { |raw| raw.strip.split("-", 2).first.to_s.strip }
                     .reject(&:empty?)
                     .uniq
      versions.size == 1 ? versions.first : nil
    end

    # TRUE when a `bundle lock --update <gem>` actually landed `version` in the
    # lock. FALSE is the case this exists for.
    #
    # WHY THIS IS NOT "did the working tree change" (the bug it closes,
    # rel-20260809-3b8f3d): bin/release used to read `git status --porcelain` after
    # the bundle and, seeing NO diff, report "lock already at <gem> <version> —
    # nothing to commit (idempotent re-run)". An unchanged lock means only that the
    # resolver produced the same lock as before, and that is equally true when
    #   (a) the lock really was already at the new version, and
    #   (b) the resolver COULD NOT SEE the new version — the RubyGems index had not
    #       propagated in the seconds since our own `gem push`.
    # Case (b) reported success while leaving the consumer on the OLD gem. Turf
    # rode QA on studio-engine 0.30.0 while the release record asserted 0.31.0, and
    # because its tree never changed the pre-QA gate CREDITED its identical-tree
    # green, so no CI run ever contradicted it either. The two states are
    # indistinguishable from the diff and trivially distinguishable from the lock —
    # so read the lock.
    def lock_bump_landed?(lockfile_text, gem_name, version)
      resolved = locked_version(lockfile_text, gem_name)
      return false if resolved.nil? || version.to_s.strip.empty?

      Gem::Version.new(resolved) == Gem::Version.new(version.to_s.strip)
    rescue ArgumentError
      # An unparseable version on either side is not a match we can vouch for.
      false
    end

    # --- prepare-side STRANDED-WORK guard: commits past the tag, version unbumped
    #
    # THE SILENT-SKIP HAZARD this closes: a gem repo's origin/release can carry
    # commits PAST the last published tag while its version_file still declares
    # the already-published number. publish_needed? then answers false ("already
    # live — skip"), consumers bundle the OLD gem, and the new commits silently
    # ride NOWHERE — the failure mode that stranded 9 engine commits with every
    # gate green. The guard turns that silence into a loud prepare abort.
    #
    # TRUE (stranded — BLOCK) only when BOTH hold:
    #   * commits exist past the last published tag (`ahead_commits` non-empty), AND
    #   * the version at origin/release did NOT ADVANCE past the tag's version.
    # NO prior tag (`tag_version` blank) is the first-ever publish — nothing to
    # strand behind.
    #
    # THE INVARIANT IS ORDERING, NOT EQUALITY. An earlier cut of this guard asked
    # `version == tag`, which is only the most obvious SPELLING of the violation
    # and let the worst vector through: a BACKWARD version (0.9.0 against tag
    # 0.10.0) passed the guard, publish_needed? answered false (0.9.0 is already
    # on RubyGems), phase 2 printed "already live — skip", and the consumer pin
    # was rewritten DOWNWARD — a production downgrade with every gate green and
    # the real commits stranded. `0.10` vs `0.10.0` slipped through the same hole
    # from the other side. So compare with Gem::Version (SEMANTIC, not textual)
    # and assert the positive property: did this version actually advance?
    #
    # FAIL-SAFE on unparseable input: a version we cannot order cannot PROVE it
    # advanced, so ArgumentError resolves to `true` (block) — never to publish.
    def stranded_gem_work?(ahead_commits:, version:, tag_version:)
      commits = Array(ahead_commits).map(&:to_s).map(&:strip).reject(&:empty?)
      return false if commits.empty?

      tag = tag_version.to_s.strip
      return false if tag.empty?

      begin
        Gem::Version.new(version.to_s.strip) <= Gem::Version.new(tag)
      rescue ArgumentError
        true
      end
    end

    # The loud, ACTIONABLE abort for stranded_gem_work?: name the repo, the
    # stranded commits, and the exact fix (bump the version_file through its own
    # PR, then re-run prepare) — never a bare "refusing".
    #
    # `tag_version` is REQUIRED and distinct from `version`: the guard now fires
    # on ordering, so the two genuinely differ in the backward case (version
    # 0.9.0, tag 0.10.0). Printing `version` as the tag — correct only while the
    # guard fired solely on equality — would have told the operator the tag was
    # v0.9.0 and buried the downgrade the message exists to expose.
    def stranded_gem_message(repo, ahead_commits:, version:, version_file:, tag_version:)
      commits = Array(ahead_commits).map(&:to_s).map(&:strip).reject(&:empty?)
      sample  = commits.first(10).map { |c| "      #{c}" }.join("\n")
      more    = commits.size > 10 ? "\n      (+#{commits.size - 10} more)" : ""
      tag     = tag_version.to_s.strip
      behind  = begin
        Gem::Version.new(version.to_s.strip) < Gem::Version.new(tag)
      rescue ArgumentError
        false
      end
      verdict = if behind
                  "#{version_file} declares #{version}, which is BEHIND the published tag — publishing " \
                    "would DOWNGRADE consumers to an older gem"
                else
                  "#{version_file} still declares #{version} — publishing would silently SKIP " \
                    "(\"already live\") and QA/prod consumers would bundle the OLD gem"
                end
      "#{repo} origin/release carries #{commits.size} commit(s) past the last published tag " \
        "v#{tag} while #{verdict}, STRANDING these commits:\n#{sample}#{more}\n" \
        "  Bump the version in #{repo}/#{version_file} PAST #{tag} — the RELEASE owns this number, NOT a " \
        "PR (bin/dor-check refuses a PR that edits #{version_file}), so commit it directly onto the gem " \
        "repo's accepted/release yourself, then re-run `bin/release prepare`."
    end

    # --- resuming a PARTIAL ship: the re-pin must be idempotent BY IDENTITY -----
    #
    # THE WEDGE this closes (reproduced on real git, 2026-07-12 — jasper, PR #517):
    # auto-re-pin mints a NEW commit on top of the frozen SHA and advances the ship
    # SHA to it — but `qa_shas` (the release record) still holds the ORIGINAL frozen
    # SHA, and nothing ever rewrites it. So a ship that publishes the gems, pushes
    # the re-pin, and THEN dies (a failed deploy, a dropped connection) leaves:
    #   origin/release = repin₁   ·   qa_shas = frozen   ·   gems already published
    # The retry re-derives its ship SHA from `qa_shas`, resets the workspace to
    # `frozen`, finds the frozen tree's Gemfile still branch-ref'd, decides a re-pin
    # is needed — and then sees origin/release ≠ frozen and treats ITS OWN re-pin as
    # un-QA'd drift: "re-run `bin/release prepare` to re-QA". After the gems have
    # published. The ship cannot be resumed. And underneath that guard sits a second
    # failure: the retry would mint repin₂ — a DIFFERENT commit object with the same
    # tree — whose push is non-fast-forward against repin₁, so it fails there too
    # (verified by neutralizing the guard). The ship's own banner promises "re-pins
    # are idempotent". They were not.
    #
    # THE FIX: make the re-pin idempotent BY IDENTITY. Before treating a moved
    # origin/release as drift, ask whether it IS the re-pin this run would have
    # written — and if so, REUSE it (ship that commit) instead of minting a rival.
    #
    # It qualifies ONLY on all three, and FAILS CLOSED on anything else — this
    # decides what reaches PRODUCTION, and "close enough" is not a standard:
    #   * ANCESTRY — the frozen SHA is an ancestor of the head, so the head is
    #     frozen PLUS something, never a divergent line of development.
    #   * SHAPE — that something touches ONLY Gemfile/Gemfile.lock. This is the
    #     original guard's real intent, preserved exactly: no code may ride to prod
    #     un-QA'd under cover of a re-pin.
    #   * IDENTITY — the head's Gemfile is BYTE-IDENTICAL to what this run would
    #     write (the frozen Gemfile with the published pins applied). Not merely
    #     "no branch refs remain" — that weaker test would wave through a Gemfile
    #     someone pinned to the WRONG version, and prod would build it.
    # A commit that satisfies all three is, by construction, the commit this run was
    # about to create. Shipping it is not a guess; it is the same act, completed.
    REPIN_FILES = %w[Gemfile Gemfile.lock].freeze

    def resumable_repin?(ancestor:, changed_files:, head_gemfile:, expected_gemfile:)
      return false unless ancestor

      files = Array(changed_files).map(&:to_s).map(&:strip).reject(&:empty?)
      return false if files.empty?          # nothing changed — not a re-pin at all
      return false if (files - REPIN_FILES).any? # code rode along — NOT a mechanical re-pin

      expected = expected_gemfile.to_s
      return false if expected.empty?

      head_gemfile.to_s == expected
    end

    # Should we publish `version`? No when it is already LIVE on RubyGems (an
    # idempotent skip — the gem made it in a prior run). `remote_versions` is the
    # RubyGems versions listing from /api/v1/versions/<gem>.json: an array of
    # { "number" => ... } entries, all LIVE — RubyGems excludes yanked versions
    # from the listing entirely (there is no `yanked` field). It also accepts a
    # plain array of version strings (the `gem list` shape). A yanked number is
    # simply absent → publish_needed? is true → ship attempts the push → RubyGems
    # rejects re-pushing it → publish_gem aborts. That is the yank safety, and it
    # fails closed at `gem push`, so there is no listing-based yanked? check.
    def publish_needed?(version, remote_versions)
      !live_numbers(remote_versions).include?(version.to_s)
    end

    # The QA-frozen SHA to ship for `repo` — the value `bin/release prepare`
    # recorded under release.metadata["qa_shas"] (apps AND gems both freeze their
    # origin/release HEAD there). Returns the frozen SHA string when present, or
    # nil to SIGNAL the caller to fall back to resolving origin/release HEAD live
    # — for a repo absent from qa_shas, or one prepared before SHA recording. Pure:
    # the live git fallback stays in bin/release's frozen_sha_for, which delegates
    # this decision here so the shell keeps no branching of its own. A blank
    # recorded value reads as absent (fall back). Accepts string- or symbol-keyed
    # qa_shas (the CLI passes JSON string keys; the record side may use symbols).
    def frozen_sha(qa_shas, repo)
      shas = qa_shas || {}
      sha = (shas[repo] || shas[repo.to_s] || shas[repo.to_sym]).to_s
      sha.empty? ? nil : sha
    end

    # --- G4: the tree-verdict READ (devops-v3 §5, the one-verdict rule) ---------
    #
    # One tree earns one verdict. G4 runs nothing and consults no record of its own:
    # it READS GitHub CI's settled verdict for the frozen ship SHA's TREE, resolved
    # exactly as G3 resolves the release tip's (bin/release.rb#resolve_release_ci_verdict):
    # the SHA's own run, polled to a conclusion, or a same-SHA / same-tree green
    # credited from the accepted head. The I/O stays in bin/release; these two pure
    # helpers classify what was read, so the gate's SOP names the verdict's SOURCE
    # and its abort names WHAT IT READ.
    #
    # The self-skip against G3's `qa_gates` record (ship_gate_skip? / auditor_red?)
    # is gone with the local suite it used to spare: a record of a suite nothing
    # re-runs cannot skip anything, and a read of CI for the frozen tree is the
    # verdict itself. G3's record stays on the release as the audit trail only.
    #
    # The kinds, and the gate result each carries:
    #   :green      — the SHA's own run concluded green                     → PASS
    #   :credited   — a same-SHA or same-tree green vouched for the tree    → PASS
    #   :red        — a check failed or was cancelled                       → ABORT (a broken frozen commit)
    #   :unreadable — the API refused the read (401/403)                    → ABORT (a token fault; never polled)
    #   :diverged   — the tree shares neither SHA nor tree with the accepted
    #                 head, so no earlier green could vouch for it, AND its own
    #                 run gave no green within the poll bound                → ABORT (names the divergence)
    #   :held       — pending / none / unverified past the poll bound       → ABORT (let CI conclude, re-run)
    #
    # Exactly two kinds pass. Every other kind fails CLOSED — including every
    # no-data state — because a false green here ships an untested tree to prod.
    def ship_gate_kind(ci, credited: false, diverged: false)
      state = ci.is_a?(Hash) ? ci[:state] : nil
      return credited ? :credited : :green if state == :green
      return :red if state == :red
      return :unreadable if state == :unreadable

      diverged ? :diverged : :held
    end

    def ship_gate_pass?(kind)
      %i[green credited].include?(kind)
    end

    # The SOURCE of a green verdict, for the gate SOP: the credit note CiStatus /
    # tree_credit_note wrote (which names the accepted head, the shared tree, or the
    # completed runs that covered the pending duplicates), or the SHA's own run.
    # Never blank, so a SOP always says where its green came from.
    def verdict_source(ci, credited: false)
      return "the SHA's own run, polled to a settled conclusion" unless credited

      note = ci.is_a?(Hash) ? ci[:credited].to_s.strip : ""
      "credited — #{note.empty? ? 'source not recorded' : note}"
    end

    # --- resuming a KILLED ship: is the frozen SHA ALREADY live on prod? --------
    #
    # THE STRAND THIS ANSWERS (hit twice — Slice-4, rel-20260716-2a2075). For the
    # github_actions hub, `bin/release ship` DISPATCHES prod-deploy.yml and then
    # WATCHES the run as a long-lived process. GitHub Actions owns the Heroku push +
    # /up smoke INDEPENDENTLY of that watcher, so when the harness/OS KILLS the
    # watch process (an IOError, stream-closed) the DEPLOY still lands — push_frozen_
    # main already advanced main, accepted auto-advanced, prod is live — but the
    # record+seal+install steps (Conductor.ship!, the smoke seal, install-agent-docs)
    # NEVER run, and the board strands at `assembled`. Both `bin/release finalize`
    # (record the skipped steps) and a `ship` RE-RUN (skip the redundant re-dispatch)
    # turn on this one question, so it lives here, pure and unit-tested.
    #
    # TRUE only on AFFIRMATIVE, strategy-appropriate proof the frozen SHA deployed —
    # this decides what gets marked `shipped`, so it FAILS CLOSED on anything less.
    #
    # CRITICAL: `main_at_sha` (origin/main == frozen) is NOT proof of deployment on
    # its own, because the caller runs push_frozen_main — which advances origin/main
    # to the frozen SHA — BEFORE the actual prod deploy. So on a normal FIRST ship
    # main_at_sha is already true while prod still serves the OLD build (and its /up
    # still returns 200). The distinguishing signal must come from the deploy itself:
    #   * github_actions — main advanced to the SHA (main_at_sha), prod /up is 200
    #     (up_ok), AND a prod-deploy run FOR THE SHA concluded success (run_success,
    #     from prod_run_succeeded?, which matches headSha == the frozen SHA). That
    #     SHA-matched run is exactly the verdict a killed watcher lost, and it does
    #     NOT exist yet on a first ship (the dispatch happens after this check) — so
    #     it cleanly tells a re-run's landed deploy from a first ship's advanced main.
    #   * git_push_heroku / repo_script — the deploy runs INLINE (a Heroku-remote
    #     push / the repo's own script), so there is no dispatched run to consult AND
    #     main_at_sha proves nothing. Each needs its OWN deployed-marker AT the SHA
    #     (deployed_at_sha — the Heroku release SHA / turf's mainnet-release marker).
    #     Absent it this stays false and the caller re-runs the deploy: an inline
    #     re-run is cheap and idempotent (a same-SHA Heroku push is "up-to-date"; a
    #     repo_script self-gates + self-rolls-back), where a false "already shipped"
    #     is not — so failing closed here costs nothing and buys safety.
    # Every unknown strategy is false (never mark an unrecognized deploy shipped).
    def deploy_already_succeeded?(strategy:, up_ok:, main_at_sha: false,
                                  run_success: nil, deployed_at_sha: nil)
      return false unless up_ok == true

      case strategy.to_s
      when "github_actions" then main_at_sha == true && run_success == true
      when "git_push_heroku", "repo_script", "static_cloudflare" then deployed_at_sha == true
      else false
      end
    end

    # WHICH CONDITION WAS NOT MET — the phrase the finalize refusal prints beside a
    # repo it could not confirm. "" when every condition held.
    #
    # WHY THE REFUSAL OWES ONE. `refusing to finalize — NOT confirmed live on prod:
    # turf-monster @ ba098b6` names the repo and stops, so the reader learns that
    # something is unproven and nothing about WHICH thing — and the remedies are
    # opposite: a prod that is genuinely down wants a deploy, a registry row that
    # names no Heroku app wants one line of YAML. That second failure is NEW with
    # the marker above and is otherwise INVISIBLE: a repo_script app with no
    # `heroku_app` refuses forever, silently, exactly as if its deploy had never
    # landed. A guard that can create a state it cannot describe is not finished.
    #
    # Ordered by what the caller checks first, so the phrase names the FIRST unmet
    # condition rather than the most interesting one.
    def deploy_gap_reason(strategy:, up_ok:, main_at_sha: false, run_success: nil,
                          deployed_at_sha: nil, heroku_app: "", workflow: "", smoke_url: "")
      return "" if deploy_already_succeeded?(strategy: strategy, up_ok: up_ok, main_at_sha: main_at_sha,
                                             run_success: run_success, deployed_at_sha: deployed_at_sha)
      return up_gap_reason(strategy, smoke_url) unless up_ok == true

      case strategy.to_s
      when "github_actions"
        next_reason_for_workflow(main_at_sha, workflow)
      when "static_cloudflare"
        "the host's static-release.json does not name the frozen SHA (the upload did not finish, " \
          "or the host still points at the old origin)"
      when "git_push_heroku", "repo_script"
        if heroku_app.to_s.strip.empty?
          "its #{strategy} adapter names no Heroku app — add `prod_deploy.heroku_app:` to " \
            "#{REGISTRY_FILE} (a git_push_heroku `remote:` is read automatically)"
        else
          "#{heroku_app}'s newest Heroku Deploy is not a succeeded `Deploy <frozen sha>`, or a " \
            "rollback or other non-config release sits on top of it (config-only releases are tolerated)"
        end
      else
        "unknown prod_deploy strategy #{strategy.to_s.inspect} — no deploy is ever confirmed for one"
      end
    end

    # TWO WAYS `up_ok` IS FALSE, AND ONLY ONE OF THEM IS A PROBE.
    #
    # bin/release.rb#prod_up_ok? opens with `return false if url.empty?`, so a blank
    # smoke URL answers FALSE WITHOUT CURLING ANYTHING — and #group_smoke_url returns
    # blank for any NON-HUB app whose adapter declares no `smoke_url`. Both paths
    # arrive here as the same bare `false`.
    #
    # WHY THAT ONE SENTENCE MATTERS MORE THAN IT LOOKS. `deploy_already_succeeded?`
    # opens with `return false unless up_ok == true`, for EVERY strategy — so an app
    # in that state can never be confirmed, however healthy prod is. That is not
    # fail-CLOSED, it is fail-DEAD: fail-closed means "no proof yet", and this state
    # admits no proof at all. Printing "prod /up did not answer 200" about it sends
    # the reader to a production incident that does not exist, and the remedy they
    # reach for — re-deploy — is the long outcome this whole guard exists to avoid.
    #
    # Measured 2026-09-22 on turf-monster (repo_script, no smoke_url): finalize
    # refused with that sentence while GET https://turfmonster.media/up returned 200.
    # It outlives turf-monster — tax-studio is repo_script and lands here too — so the
    # branch names the missing key, exactly as the heroku_app branch below does.
    def up_gap_reason(strategy, smoke_url)
      return "prod /up did not answer 200" unless smoke_url.to_s.strip.empty?

      "its #{strategy} adapter declares no smoke_url, so NO /up probe was made and this " \
        "repo can never be confirmed — add `prod_deploy.smoke_url:` to #{REGISTRY_FILE} " \
        "(the hub's own row is exempt: it falls back to PROD_URL)"
    end

    def next_reason_for_workflow(main_at_sha, workflow)
      return "origin/main is not at the frozen SHA" unless main_at_sha == true

      wf = workflow.to_s.strip
      "no successful #{wf.empty? ? 'prod-deploy' : wf} run whose headSha is the frozen SHA"
    end

    # --- finalize's two proofs beyond "live": main-only repos and dark apps ----
    #
    # THE STRAND (rel-20261222-4011e2). Every app deployed, and finalize still
    # refused two of them for reasons that were not true failures:
    #   * turf-vault has NO prod_deploy by design (config/release_repos.yml: the
    #     safety boundary; the ship only moves its `main`). deploy_already_succeeded?
    #     opens with `up_ok == true`, and a repo with no smoke_url never probes, so
    #     it was fail-DEAD: no state of the world could confirm it.
    #   * dads-app's newest Heroku release was `Deploy c2fc0285` (the frozen SHA),
    #     but its one Eco dyno had used the month's dyno-hour pool, so the Heroku
    #     router answered every request 503 with code=H82 until the pool reset.
    #     The deploy landed; the app was dark for a reason no deploy can fix.

    # The ship's own proof for a repo with no prod_deploy: push_frozen_main moved
    # origin/main to the frozen SHA, and nothing else happens. So origin/main at the
    # SHA, or past it (a later release moved it on), is the whole proof.
    # `main_carries` is that read (bin/release.rb#main_carries?); anything but true is
    # unproven. A repo WITH a strategy never takes this path.
    def no_deploy_target_confirmed?(strategy:, main_carries:)
      strategy.to_s.strip.empty? && main_carries == true
    end

    # Heroku's own router page for code H82 ("You've used up your dyno hour pool"),
    # as it answered GET https://greigmcritchie.com/up on 2026-12-22: status 503,
    # `via: 2.0 heroku-router`, and a body whose <title> is "Application&#39;s dyno
    # hours exhausted Error". The iframe it embeds is the GENERIC
    # application-error.html, so the title is the one part that names H82.
    #
    # WHY THE /up BODY AND NOT `heroku logs`. The body is the router's answer to the
    # very request the guard just made, read in the same moment. The router log
    # does carry `code=H82` verbatim, but it is a separate authenticated CLI read of
    # a ring buffer (1,500 lines, which a busy or a quiet app can rotate away or
    # never fill), and a log line can be tied to our probe only by its timestamp.
    # The app cannot serve this page itself: its dyno is not running.
    H82_TITLE = %r{<title>[^<]*dyno hours exhausted[^<]*</title>}i
    DARK_REASON_H82 = "eco_quota_h82".freeze

    def heroku_h82_response?(code:, body:)
      code.to_s.strip == "503" && H82_TITLE.match?(body.to_s)
    end

    # DEPLOYED-DARK: the frozen SHA IS the app's deploy (deployed_at_sha, the same
    # Heroku marker the live proof reads) and the only thing between it and a 200
    # is the router's H82. Every other non-200 (a 500, a 503 for H10 or H12, a
    # timeout) is not dark: it may be our deploy failing, so it still refuses.
    # Heroku strategies only: a static_cloudflare or github_actions app has no H82.
    def deployed_dark?(strategy:, up_ok:, deployed_at_sha:, h82:)
      %w[git_push_heroku repo_script].include?(strategy.to_s) &&
        up_ok != true && deployed_at_sha == true && h82 == true
    end

    # How a repo's frozen SHA is confirmed, or nil when it is not:
    #   :live      — deploy_already_succeeded? (the strict proof, /up 200 included)
    #   :main_only — no prod_deploy, and origin/main carries the SHA
    #   :dark      — deployed_dark?, ONLY when the caller allows it (finalize and the
    #                ship's re-dispatch skip; never `bin/release cycle`'s prod verify,
    #                which asks whether production SERVES the SHA)
    def deploy_confirmation(strategy:, up_ok:, main_at_sha: false, main_carries: nil, run_success: nil,
                            deployed_at_sha: nil, h82: false, allow_dark: false)
      return :live if deploy_already_succeeded?(strategy: strategy, up_ok: up_ok, main_at_sha: main_at_sha,
                                                run_success: run_success, deployed_at_sha: deployed_at_sha)
      return :main_only if no_deploy_target_confirmed?(strategy: strategy, main_carries: main_carries)
      return :dark if allow_dark && deployed_dark?(strategy: strategy, up_ok: up_ok,
                                                   deployed_at_sha: deployed_at_sha, h82: h82)

      nil
    end

    # The refusal phrase for a repo deploy_confirmation did not confirm, in the
    # order a reader needs it: a main-only repo's one condition; a Heroku app whose
    # deploy IS the SHA but whose /up is some other non-200 (named with its code, so
    # nobody reads it as dark); then deploy_gap_reason's existing chain.
    def confirmation_gap_reason(strategy:, up_ok:, main_carries: nil, deployed_at_sha: nil, up_code: nil, **rest)
      if strategy.to_s.strip.empty?
        return "no prod_deploy declared (the ship only moves its `main`), and origin/main does not carry " \
               "the frozen SHA#{main_carries.nil? ? ' (origin/main could not be read)' : ''}"
      end

      if %w[git_push_heroku repo_script].include?(strategy.to_s) && up_ok != true && deployed_at_sha == true &&
         !rest[:smoke_url].to_s.strip.empty?
        code = up_code.to_s.strip
        return "prod /up answered #{code.empty? ? 'no response' : code} although the frozen SHA is the newest " \
               "Heroku Deploy — not the router's H82 dyno-hours page, so it is not dark; it may be the deploy failing"
      end

      deploy_gap_reason(strategy: strategy, up_ok: up_ok, deployed_at_sha: deployed_at_sha, **rest)
    end

    # The seal's honest line for the dark apps: they deployed, and nothing smoked them.
    def dark_apps_seal_note(dark)
      entries = (dark || {}).to_h
      return nil if entries.empty?

      names = entries.map { |repo, info| "#{repo} @ #{(info || {})['sha'].to_s[0, 7]}" }.join(", ")
      "deployed dark, not smoked: #{names} (Heroku H82, Eco dyno hours exhausted)"
    end

    # --- the INLINE strategies' deployed-marker (deployed_at_sha) --------------
    #
    # THE STRAND THIS CLOSES. deploy_already_succeeded? above requires
    # `deployed_at_sha == true` for git_push_heroku and repo_script — correctly,
    # since main_at_sha proves nothing for a deploy that runs AFTER main advances.
    # But bin/release's caller never COMPUTED one: it passed strategy, up_ok,
    # main_at_sha and run_success, so the argument defaulted to nil, `nil == true`
    # was false, and the predicate could never return true for an inline-deploy app.
    # Measured on rel-20260921-e59955: `bin/release ship --finalize-only` refused for
    # turf-monster while `heroku releases` showed the frozen SHA as the CURRENT
    # release, so a killed ship had to RE-DEPLOY — re-running turf-monster's full
    # suite — instead of finalizing. Exactly backwards: an inline deploy is the LONG
    # one, so it is where a killed watcher is most likely and finalize most valuable.
    #
    # WHERE THE APP NAME COMES FROM, and why it is not a new registry key everywhere.
    # A git_push_heroku adapter ALREADY names its target — `remote:
    # https://git.heroku.com/<app>.git` is the thing ship pushes to, so it cannot
    # drift silently: a wrong value deploys to the wrong place, loudly. Deriving the
    # app from it adds no second source of truth. A repo_script adapter names only a
    # command, and the script may not deploy to Heroku at all, so there it must be
    # DECLARED (`prod_deploy.heroku_app:`). Explicit wins where both exist.
    #
    # Returns "" when the adapter names no Heroku app — which keeps the caller's
    # behaviour exactly as it is today (no marker → false → re-deploy), rather than
    # guessing an app name and reading a stranger's release list.
    # The deploy registry, named ONCE so the remedy below and the test that checks it
    # agree by construction. Release::Repos::CONFIG_PATH is the Rails-side reader's
    # Pathname; this model loads standalone inside bin/release, with no Rails and no
    # Rails.root, so it carries the repo-relative spelling itself.
    REGISTRY_FILE = "config/release_repos.yml".freeze

    HEROKU_GIT_REMOTE = %r{\Ahttps://git\.heroku\.com/([a-z0-9][a-z0-9-]*)\.git\z}i

    def heroku_app_for(adapter)
      record = adapter.is_a?(Hash) ? adapter : {}
      declared = (record["heroku_app"] || record[:heroku_app]).to_s.strip
      return declared unless declared.empty?

      remote = (record["remote"] || record[:remote]).to_s.strip
      remote[HEROKU_GIT_REMOTE, 1].to_s
    end

    # `Deploy <sha>` — how Heroku describes a release created by a git push.
    # MEASURED 2026-09-22 against turf-monster-mainnet: v285 `Deploy 0988886c`,
    # status `succeeded`, current true. The short form is 8 hex characters; the
    # floor of 7 here rejects a truncated or garbled description rather than letting
    # a 2-character prefix match half the repository.
    DEPLOY_DESCRIPTION = /\ADeploy\s+([0-9a-f]{7,40})\b/i

    # Is `sha` the build Heroku is SERVING? `releases` is `heroku releases --json`
    # for the app. TRUE only when the CURRENT release is a SUCCEEDED deploy whose
    # description names the SHA.
    #
    # IT DOES NOT WALK BACK TO AN OLDER `Deploy` ROW, and that restraint is the
    # whole safety of this function. A later release can be harmless (a config-var
    # change leaves the slug alone) or decisive (`Rollback to v283` replaces it),
    # and telling those apart by parsing English descriptions is precisely the
    # inference that manufactures a false green. So anything other than "the current
    # release IS our deploy" reads as false, the caller re-deploys, and that costs a
    # same-SHA push that Heroku answers "up-to-date" — the trade deploy_already_
    # succeeded? already chose: a redundant re-verify beats a false green.
    #
    # The exceptions are the post-ship reads — `bin/release cycle`'s prod verify and
    # the finalize guard — which walk back past an allow-list of config-only releases
    # and nothing else (heroku_live_at_sha_through_config? below); this guard does not.
    #
    # FAILS CLOSED on everything else too: a blank sha, an empty or unreadable list,
    # no release flagged current, a non-succeeded status, a description that is not
    # a deploy, or a prefix that does not match.
    def heroku_release_at_sha?(releases, sha)
      target = sha.to_s.strip.downcase
      return false if target.length < 7

      current = Array(releases).find do |release|
        record = release.is_a?(Hash) ? release : {}
        (record["current"] || record[:current]) == true
      end
      return false unless current

      return false unless (current["status"] || current[:status]).to_s == "succeeded"

      match = DEPLOY_DESCRIPTION.match((current["description"] || current[:description]).to_s)
      return false unless match

      short = match[1].downcase
      short.length <= target.length && target.start_with?(short)
    end

    # Heroku release descriptions that change config or add-on attachments and
    # leave the slug alone, so the deploy before them is still what serves. An
    # ALLOW-list, anchored both ends: anything not on it (`Rollback to v283`, a
    # `Deploy`, a pipeline `Promote`, a wording Heroku adds later) is not one.
    CONFIG_ONLY_DESCRIPTIONS = [
      /\A(?:Set|Remove) [A-Z0-9_]+(?:, [A-Z0-9_]+)* config vars?\z/,
      /\AUpdate [A-Z0-9_]+(?:, [A-Z0-9_]+)* by [\w.@-]+\z/,
      /\A(?:Attach|Detach) [A-Z0-9_]+ \(@ref:[\w.-]+\) resource\z/
    ].freeze

    def config_only_release?(description)
      text = description.to_s.strip
      CONFIG_ONLY_DESCRIPTIONS.any? { |pattern| pattern.match?(text) }
    end

    # The POST-SHIP form of heroku_release_at_sha?, for `bin/release cycle`'s prod
    # verify and the finalize guard (deploy_app's re-dispatch skip keeps the strict
    # current-release rule above).
    # Right after a healthy ship the current release is often NOT the deploy:
    # turf-monster's bin/deploy runs `heroku config:set EXPECTED_IDL_HASH` after the
    # push on an IDL bump, and a credential or add-on rotation does the same. So,
    # newest first: every release newer than the deploy must be a config-only change
    # (CONFIG_ONLY_DESCRIPTIONS); the first `Deploy` row reached must be SUCCEEDED and
    # name `sha`. A rollback, an unknown description, another deploy, or running off
    # the end of the list answers false (fails closed, as above).
    def heroku_live_at_sha_through_config?(releases, sha)
      target = sha.to_s.strip.downcase
      return false if target.length < 7

      rows = Array(releases).select { |r| r.is_a?(Hash) }
      rows = rows.sort_by { |r| -(r["version"] || r[:version]).to_i } if rows.all? { |r| (r["version"] || r[:version]).to_i.positive? }
      rows.each do |release|
        description = (release["description"] || release[:description]).to_s
        match = DEPLOY_DESCRIPTION.match(description)
        if match
          return false unless (release["status"] || release[:status]).to_s == "succeeded"

          short = match[1].downcase
          return short.length <= target.length && target.start_with?(short)
        end
        return false unless config_only_release?(description)
      end
      false
    end

    # Did a prod-deploy run FOR `sha` conclude success? `runs` is the `gh run list`
    # for the deploy workflow — an array of { "headSha", "status", "conclusion" }.
    # A `workflow_dispatch` run's headSha is the ref HEAD at dispatch, and
    # push_frozen_main advances main to the frozen SHA BEFORE the dispatch, so the
    # run that deployed the frozen SHA carries headSha == sha — that is how the
    # right run is identified WITHOUT reading workflow_dispatch inputs (which gh
    # does not surface in `run list`). TRUE iff some matching run is completed +
    # success (run_watch_verdict owns that per-run read). FAILS CLOSED: a blank
    # sha, an empty/garbled list, or no SHA match → false (re-verify beats a false
    # green).
    def prod_run_succeeded?(runs, sha)
      target = sha.to_s.strip
      return false if target.empty?

      Array(runs).any? do |run|
        record = run.is_a?(Hash) ? run : {}
        head = (record["headSha"] || record[:headSha]).to_s.strip
        next false unless head == target

        run_watch_verdict(record["status"] || record[:status],
                          record["conclusion"] || record[:conclusion]) == :success
      end
    end

    # --- finalize: WHICH record+seal+install steps did the killed ship skip? -----
    #
    # Given the release's post-deploy state, the ordered steps `bin/release finalize`
    # still needs to run — so a finalize does ONLY the missing work, and a re-run on
    # an already-finalized release is an EMPTY list (a clean no-op: no double Discord
    # notes, no double records). The steps themselves are individually idempotent
    # (Conductor.ship! skips already-shipped members via idempotency keys; the seal
    # + install-docs are idempotent), but post_release_notes DELIVERS to Discord on
    # EVERY call — so this is the guard that keeps a second finalize from re-posting.
    #   * :seal  — the prod smoke seal was never recorded (release has no seal).
    #   * :ship  — Conductor.ship! has work left: the release is not `shipped`, OR
    #     it is shipped but member tasks are still unflipped (the kill landed
    #     MID-member-cadence). Release#ship! resumes the stragglers in that case and
    #     is a safe re-run; it ONLY raises "already terminal" once state==shipped AND
    #     every member is shipped — which is exactly when :ship drops out here.
    #   * :notes — release notes were never delivered (release_notes not completed).
    # :seal precedes :ship precedes :notes so the seal is recorded before the notes
    # read it, exactly as the live ship orders steps 5c → 6. The primary-restore +
    # install-agent-docs steps are idempotent file ops the CLI rides along whenever
    # ANY step is pending; they are not gated here.
    #
    # AND THEY MUST NOT BE, which is worth stating because the omission reads like one.
    # This list has a SECOND job: conductor_work_remaining derives from it, so anything
    # added here extends the deployer claim's cover. It is tempting to add the file ops
    # for exactly that reason — they run AFTER notes flips work_remaining false, so the
    # claim can lapse while they are still going. Adding them breaks the renewer.
    # `restore_primaries` legitimately REFUSES a primary carrying uncommitted work, and
    # that refusal is a CORRECT outcome, so a `done[:restore]` predicate has no truthful
    # value: true on a refusal is a lie, and false leaves finalize_pending? reporting
    # work forever — conductor_work_remaining never goes false and the renewer NEVER
    # STOPS, which is the 12-hour orphaned claim /tasks/release-renewer-outlives-ship
    # was opened to fix. Same shape as the `abandoned` short-circuit the claims
    # controller flags as "REQUIRED, not defensive". Every step here must be a durable
    # release FACT; these two are best-effort local file ops, and there is no
    # ReleaseEvent step for either. Reasoning + the priced alternative:
    # /tasks/cover-renewer-payload-guard.
    FINALIZE_ORDER = %i[seal ship notes].freeze

    def finalize_pending?(state:, sealed:, notes_completed:, members_all_shipped: true)
      done = {
        seal: sealed == true,
        ship: state.to_s == "shipped" && members_all_shipped == true,
        notes: notes_completed == true
      }
      FINALIZE_ORDER.reject { |step| done[step] }
    end

    # --- ship preflight -------------------------------------------------------
    #
    # HISTORY — why this is no longer a GATE for apps (2026-07-12). ship used to
    # fast-forward each app repo's `main` in the SHARED PRIMARY and run the
    # satellites' bin/deploy there, so it REFUSED a primary that was dirty or off
    # `main`. That refusal aborted a real production ship AFTER the gems had
    # published, because a concurrent feature session had staged work in the
    # primary — work nobody may discard. The deploy now runs from its own
    # workspace (Release::GateWorkspace, role "ship") and advances `main` with a
    # ref push that reads no working tree at all, so an app primary's state is
    # simply NOT INPUT to the ship any more. What was an abort is now an ADVISORY
    # (advisory_message): the ship says it isn't reading the tree, prints the
    # rescue, and deploys.
    #
    # This detector is the PURE half of that advisory: the I/O (git rev-parse /
    # status) lives in bin/release's ship_preflight, which hands the gathered
    # states here.
    #
    # `states` is an array of string-keyed hashes, one per repo:
    #   { "repo" => ..., "branch" => <current branch>,
    #     "dirty" => <bool>, "dirty_files" => [paths], "tracked_dirty" => [paths] }
    # `dirty` is optional — if absent it's inferred from a non-empty dirty_files.
    # Returns the OFFENDERS (repos not on `main` OR with a dirty tree), each as:
    #   { "repo" =>, "branch" =>, "on_main" => <bool>, "dirty" => <bool>,
    #     "dirty_files" => [paths] }
    # An empty result means every checkout is on a clean `main`.
    def preflight_offenders(states)
      Array(states).filter_map do |s|
        branch    = (s["branch"] || s[:branch]).to_s
        all_files = Array(s["dirty_files"] || s[:dirty_files]).map(&:to_s).reject(&:empty?)
        # Drop KNOWN-GENERATED artifacts (a `bin/release retro` doc) — they routinely
        # sit uncommitted in the deploy checkout and counting them as dirt blocked
        # EVERY ship's fast-forward.
        # Narrow allowlist (see GENERATED_ARTIFACT_GLOBS), NOT a blanket docs/
        # ignore — any other dirty file still gates the ship.
        files = all_files.reject { |f| generated_artifact?(f) }
        dirty = if all_files.any?
                  # A concrete file list is authoritative: dirty IFF a non-
                  # generated file remains after the allowlist.
                  files.any?
                elsif s.key?("dirty") || s.key?(:dirty)
                  # No file list given — honor an explicit dirty flag (legacy shape).
                  !!(s["dirty"] || s[:dirty])
                else
                  false
                end
        on_main = branch == "main"
        next if on_main && !dirty

        { "repo" => (s["repo"] || s[:repo]).to_s, "branch" => branch,
          "on_main" => on_main, "dirty" => dirty, "dirty_files" => files }
      end
    end

    # Generated artifacts that routinely sit UNCOMMITTED in a deploy checkout but
    # are NOT real code dirt, so the ship preflight must not count them as dirty
    # (they blocked EVERY ship's fast-forward otherwise):
    #   * docs/agents/audits/retro-rel-*.md     — written by `bin/release retro`
    # A NARROW allowlist of globs, NOT a blanket docs/ ignore: any other dirty
    # file — including other docs — still gates a gem build.
    GENERATED_ARTIFACT_GLOBS = [
      "docs/agents/audits/retro-rel-*.md"
    ].freeze

    # The worktree parent — the gate + ship workspaces, and the agent worktrees,
    # all live under it. Every app repo gitignores it, but that is a CONVENTION
    # (a newly-onboarded repo can miss the .gitignore line), and if it is ever
    # missed the ship's own `.worktrees/_ship` would show up in `git status` as
    # the operator's "stranded work" — the advisory would name it, and the rescue
    # command would COMMIT THE WORKSPACE INTO GIT. It is tooling output by
    # definition, never anyone's work, so it can never count as dirt.
    WORKSPACE_DIR = ".worktrees".freeze

    # Whether a repo-root-relative `path` (as `git status --porcelain` emits it)
    # is a known generated artifact. Pure string match (File.fnmatch touches no
    # filesystem); FNM_PATHNAME keeps `*` from spanning `/`, so the glob can't
    # over-ignore a nested path. A blank path is never an artifact. `git status`
    # reports an untracked DIRECTORY with a trailing slash (`.worktrees/`), so the
    # path is normalized before matching.
    def generated_artifact?(path)
      p = path.to_s.strip.chomp("/")
      return false if p.empty?
      return true if p == WORKSPACE_DIR || p.start_with?("#{WORKSPACE_DIR}/")

      GENERATED_ARTIFACT_GLOBS.any? { |glob| File.fnmatch?(glob, p, File::FNM_PATHNAME) }
    end

    # The app-primary ADVISORY (never an abort). The ship does not read these
    # trees — it deploys from its own workspace at the frozen SHA — so a dirty or
    # off-main primary is now just a note, plus the rescue for the operator who
    # WANTS it clean. Says what the ship is doing so nobody reads the note as a
    # failure. nil when every primary is already clean (print nothing).
    def advisory_message(offenders, at: Time.now, root: "<projects>")
      list = Array(offenders)
      return nil if list.empty?

      lines = list.flat_map do |o|
        ["  - #{o['repo']}: #{offender_reasons(o).join('; ')}"] +
          rescue_commands(o, at: at, root: root).map { |c| "      #{c}" }
      end
      "  ⚠ app primary checkout(s) NOT on a clean `main` — the ship does NOT read them " \
        "(it deploys from its own workspace at the frozen SHA), so this is a NOTE, not a blocker:\n" \
        "#{lines.join("\n")}\n" \
        "    Nothing here is discarded, and nothing is stashed. The commands above park the work on a " \
        "labeled branch if you want the primary clean; a live session's work is safe either way."
    end

    # The ONE primary dependency the ship still has: a GEM artifact is BUILT from
    # the gem repo's primary checkout (`git checkout <frozen>` there, then `gem
    # build`), and `gem build` packages the files it finds ON DISK. So a MODIFIED
    # TRACKED file in a gem primary would be PUBLISHED — a wrong-code release,
    # irreversible (RubyGems forbids re-pushing a version). That is worth an abort;
    # nothing else about a primary is.
    #
    # Narrow ON PURPOSE — tracked modifications only:
    #   * untracked files are NOT packaged (the gemspec's file list is `git
    #     ls-files`), so they are not a correctness hazard and must not gate a ship;
    #   * the branch does not matter (the build detaches to the frozen SHA anyway).
    # An empty result means no gem would package local dirt — safe to build.
    def gem_build_offenders(states)
      Array(states).filter_map do |s|
        files = Array(s["tracked_dirty"] || s[:tracked_dirty]).map(&:to_s).reject(&:empty?)
        files = files.reject { |f| generated_artifact?(f) }
        next if files.empty?

        { "repo" => (s["repo"] || s[:repo]).to_s, "branch" => (s["branch"] || s[:branch]).to_s,
          "on_main" => true, "dirty" => true, "dirty_files" => files }
      end
    end

    # The loud, ACTIONABLE abort for gem_build_offenders. It leads with the stakes
    # (this would publish your uncommitted code) and hands over the exact rescue —
    # never "stash or discard", which is how a live session's work gets destroyed.
    def gem_build_message(offenders, at: Time.now, root: "<projects>")
      lines = Array(offenders).flat_map do |o|
        files  = Array(o["dirty_files"])
        sample = files.first(5).join(", ")
        more   = files.size > 5 ? " (+#{files.size - 5} more)" : ""
        ["  - #{o['repo']}: modified tracked file(s)#{sample.empty? ? '' : ": #{sample}#{more}"}"] +
          rescue_commands(o, at: at, root: root).map { |c| "      #{c}" }
      end
      "ship aborted BEFORE publishing anything — a gem repo's primary has uncommitted changes to TRACKED " \
        "files, and `gem build` packages what is on disk, so those edits would be PUBLISHED to RubyGems " \
        "(a version can never be re-pushed):\n" \
        "#{lines.join("\n")}\n" \
        "  The commands above COMMIT that work to a labeled branch — nothing is stashed and nothing is " \
        "discarded (it may be a live session's). Then re-run `bin/release ship`."
    end

    # The rescue: park a primary's stranded work on a LABELED BRANCH and hand the
    # checkout back clean. Commit, never stash and never discard — the work may
    # belong to a live agent session, and a stash is easy to lose (and its message
    # is only a push-time label).
    #
    # THE ONE RESCUE. Every surface that shows an operator a dirty primary prints
    # THIS (the ship preflight's advisory, the gem-build abort, and
    # RestorePrimary's post-ship refusal) — because a tool that says "never stash"
    # in one breath and "stash/discard the changes" in the next is worse than one
    # that says nothing, and an operator does what the tool tells them.
    #
    # Pure: `at:` and `root:` are injectable — `at:` so the branch name is
    # deterministic under test, `root:` so the caller can hand over PASTE-READY
    # paths instead of a `<projects>` placeholder the operator must substitute by
    # hand at the worst possible moment.
    def rescue_commands(offender, at: Time.now, root: "<projects>")
      repo   = (offender["repo"] || offender[:repo]).to_s
      path   = "#{root}/#{repo}"
      branch = "rescue/#{repo}-#{at.strftime('%Y%m%d-%H%M%S')}"
      dirty  = offender["dirty"] || offender[:dirty]
      return ["git -C #{path} checkout main   # (clean tree — just leave the review branch)"] unless dirty

      [
        "git -C #{path} switch -c #{branch}   # carries the work over, discards nothing",
        "git -C #{path} add -A && git -C #{path} commit -m 'rescue: stranded primary work'",
        "git -C #{path} switch main   # primary is clean again; the work lives on #{branch}"
      ]
    end

    # --- internals -----------------------------------------------------------

    def offender_reasons(offender)
      reasons = []
      reasons << "on '#{offender['branch']}', not 'main'" unless offender["on_main"]
      if offender["dirty"]
        files  = Array(offender["dirty_files"])
        sample = files.first(5).join(", ")
        more   = files.size > 5 ? " (+#{files.size - 5} more)" : ""
        reasons << "dirty tree#{sample.empty? ? '' : ": #{sample}#{more}"}"
      end
      reasons
    end

    def group_repo(group)
      (group[:repo] || group["repo"]).to_s
    end

    # The version numbers in a RubyGems listing. The listing is already live-only
    # (yanked versions don't appear), so this is a straight map to number strings.
    def live_numbers(remote_versions)
      Array(remote_versions).map { |entry| version_number(entry) }
    end

    # The version string out of either a {"number" => "x"} hash (the versions API
    # shape) or a bare "x" (the `gem list` shape).
    def version_number(entry)
      (entry.is_a?(Hash) ? (entry["number"] || entry[:number]) : entry).to_s
    end
  end
end

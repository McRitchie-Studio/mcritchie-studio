class Release
  # Orchestrates the release-record lifecycle behind the `bin/release` CLI (and
  # the "Prepare release" / "Run Deployment" kickoffs). The git + deploy mechanics
  # live in the CLI; this owns the record state so it stays testable and
  # deterministic regardless of who/what runs it.
  module Conductor
    module_function

    # --- the sweep (Avi's self-healing qa-release, steps 1–3) --------------

    # DETECT the work a qa-release run should sweep onto the next release: every
    # `reviewed` task (whether or not its PR is merged yet — `merged` says which)
    # plus any `assembled` STRAGGLER — a member of no/another release (a prior RC
    # shipped/aborted without it) that must re-ride the current candidate. A PURE
    # read, so the CLI previews it under --dry-run. Returns
    # { "reviewed" => [tasks], "stragglers" => [tasks], "parked" => [tasks] } in
    # board order. Both sweepable lists empty + no active release ⇒ qa-release is an
    # idempotent no-op.
    #
    # PARKED REPOS ARE HELD, NOT SWEPT. A task naming ANY repo the registry parks
    # (Release::Ladder.parked: a `dormant` repo, tax-studio `planned`) is
    # withheld from both sweepable lists and reported under "parked"
    # instead, so curate! — which sweeps reviewed + stragglers — cannot attach it,
    # and nothing downstream (repo_plan, the promote, the deploy) ever sees its repo.
    # A task that ALSO names a live repo is held whole: sweeping only its live half
    # would stamp it assembled/shipped for a repo that never moved. `bin/release
    # prepare` reads "parked" to print the HELD line (Release::SweepPlan#compute).
    #
    # ONE TRAIN AT A TIME (release-trains-design.md §2). `train:` names the train this
    # sweep assembles (default: the hub, so every argument-less caller reads exactly
    # the hub's queue). A task that rides ANOTHER train (Task#release_train) is HELD
    # out of both sweepable lists and reported under "other_train" instead, so the
    # hub never promotes an app train's repo and an app train never sweeps hub work.
    # `release` defaults to that train's current release.
    def sweep_candidates(release = CURRENT_RELEASE, train: Release::DEFAULT_TRAIN)
      release = Release.current(train) if release.equal?(CURRENT_RELEASE)
      # A task ALREADY attached to this train's current release keeps riding it
      # whatever its repos say (a member swept before its app's train existed), so
      # the train never strands its own member.
      reviewed, other_reviewed = Task.where(stage: "reviewed").order(:position).to_a
                                     .partition { |task| task.release_train == train || (release && task.release_slug == release.slug) }
      reviewed, parked_reviewed = reviewed.partition { |task| parked_repos(task).empty? }
      stragglers, parked_stragglers = straggler_tasks(release, train: train).partition { |task| parked_repos(task).empty? }
      {
        "reviewed"    => reviewed,
        "stragglers"  => stragglers,
        "parked"      => parked_reviewed + parked_stragglers,
        "other_train" => other_reviewed + other_train_stragglers(release, train: train)
      }
    end

    # [{ "repo", "train", "slug" }] for every repo another train's ACTIVE release
    # holds (a member names it): the read bin/release takes BEFORE the promote, so the
    # sweep HOLDS a candidate naming one of these repos instead of promoting its
    # `accepted` and then failing at Release#add (release-trains-design.md §2).
    def repos_held_by_other_trains(train = Release::DEFAULT_TRAIN)
      Release.held_repos(except_train: train).map do |repo, release|
        { "repo" => repo, "train" => release.train, "slug" => release.slug }
      end
    end

    # The default for sweep_candidates' / straggler_tasks' `release`: "the train's
    # current release", told apart from an explicit nil (no active release).
    CURRENT_RELEASE = Object.new.freeze

    # { repo => ladder } for every repo this task names that the registry parks —
    # empty for a task the conductor may sweep. One rule for detection and for the
    # record-time backstop (validate_member_repos_sweepable!).
    def parked_repos(task)
      Release::Ladder.parked(Release::Repos.config).slice(*task.release_repos)
    end

    # The `assembled` tasks NOT riding the given (current) release: a prior
    # cycle's leftovers. With no active release EVERY assembled task is a
    # straggler (assembled work always belongs on the next candidate). NULL-safe
    # by hand: `where.not(release_slug: nil-slug)` would match nothing under SQL
    # null semantics.
    #
    # Only stragglers that ride `train` (Task#release_train): an assembled task that
    # rides another train is that train's straggler, never this one's.
    def straggler_tasks(release = CURRENT_RELEASE, train: Release::DEFAULT_TRAIN)
      assembled_off_release(release, train: train).select { |task| task.release_train == train }
    end

    # The assembled leftovers that ride ANOTHER train — the "other_train" half of the
    # straggler read, so the CLI can name them on a HELD line.
    def other_train_stragglers(release = CURRENT_RELEASE, train: Release::DEFAULT_TRAIN)
      assembled_off_release(release, train: train).reject { |task| task.release_train == train }
    end

    def assembled_off_release(release, train:)
      release = Release.current(train) if release.equal?(CURRENT_RELEASE)
      scope = Task.where(stage: "assembled")
      scope = scope.where("release_slug IS NULL OR release_slug != ?", release.slug) if release
      scope.order(:position).to_a
    end

    # SWEEP one task onto the active release (opening one if none): attach it
    # (release_slug + `merged: "release"`) WITHOUT moving its stage — the
    # membership write `bin/release merge`/`prepare` record after `gh pr merge`.
    # The `reviewed → assembled` flip is deferred to qa_green! (QA-green only).
    # Returns the release.
    #
    # Idempotent AND crash-safe: a member already stamped `merged` ("release" OR
    # "main") is left untouched — sweep! never regresses a `merged: "main"`
    # member (an interrupted Steffon ship) back to "release". That promise is
    # absolute across releases: the short-circuit below covers CURRENT-release
    # members, and Release#add refuses the main→release downgrade when a LATER
    # release re-adopts a cross-release straggler. A member attached but
    # NOT yet merged-stamped (a pre-`merged`-field row, or a half-recorded batch)
    # is re-run through `add`, which heals the stamp.
    #
    # `override: true` is the audited `bin/release merge --override` escape
    # hatch: a NOT-yet-`reviewed` target is first flipped to `reviewed` with
    # Current.task_event_review_bypass stamped onto that transition
    # (Task#write_stage_event), so the review skip leaves a `review_bypassed`
    # paper-trail row on the audit spine — never a silent skip — and the swept
    # member then rides the standard reviewed→assembled QA-green flip. The flag
    # resets in `ensure` so it can't leak onto a later (in-process) transition.
    #
    # `train:` is the train whose release the task joins (default: the hub, exactly
    # as before trains). Release#add refuses a task whose repo another active train
    # holds. sweep! does NOT refuse a task routed to another train: the sweep read
    # (sweep_candidates) and bin/release's plan hold those, while a slug an operator
    # NAMES (curate!'s task_slugs) is curation, exactly as before trains.
    def sweep!(task, override: false, train: Release::DEFAULT_TRAIN)
      release = Release.current_or_open!(train)
      stamp_session_mascot(release)
      # The first sweep IS the start of assembly — record it so the stage
      # timeline stamps `assembling` (tracker node 2 goes live) without relying
      # on a separate agent post. Idempotent across the whole sweep wave.
      unless release.event_started?("assemble_release")
        record_event!(
          release: release,
          step: "assemble_release",
          status: "started",
          source: "conductor",
          idempotency_key: "#{release.slug}:assemble_release:started"
        )
      end
      record_assembly_intent!(task)
      member = release.tasks.find_by(slug: task.slug)
      target = member || task
      # Already swept (or further along — ff'd to main): nothing to do, and
      # nothing may be regressed.
      return release if member && member.merged.present?

      # Only flag a genuine bypass: an override on an already-eligible target
      # changes nothing, so it records no skip.
      if override && !%w[reviewed assembled].include?(target.stage)
        begin
          Current.task_event_review_bypass = true
          target.update!(stage: "reviewed")
        ensure
          Current.task_event_review_bypass = nil
        end
      end

      release.add(target, override: override)
      release.reload
    end

    # The QA-GREEN flip (Avi's qa-release, step 6): QA booted + smoked green,
    # so every swept `reviewed` member flips to `assembled` (merged stays
    # "release" — matrix: assembled+release = QA-green, waiting on Avi) and the
    # release itself assembles. On a QA-deploy FAILURE this is simply never
    # called — members stay `reviewed` (+ merged "release") for the next
    # self-healing run. Idempotent: already-`assembled` members (stragglers, or
    # a re-run) don't move again; assemble! no-ops on an assembled release.
    #
    # `usage_by_slug` is the optional best-effort per-member usage for the
    # reviewed→assembled flip (captured locally by `bin/release prepare`; the
    # flip runs on prod, transcript-less). Each flip runs inside
    # Current.with_task_event_usage so the assembled TaskEvent carries it; a
    # missing entry records the deterministic spine only.
    def qa_green!(release, usage_by_slug: {}, qa_url: nil)
      usage_by_slug ||= {}
      Release.transaction do
        # Revive `tested_at`: reaching qa_green! IS the QA-green verdict (the
        # g3_candidate gate closes green immediately after). Stamped at the top of
        # the transaction so it precedes the assembled/qa_deployed stamps written
        # INSIDE this same block.
        #
        # This is NOT a wall-clock guarantee, and nothing here should claim one:
        # assembling_started_at was already stamped back at MERGE time (sweep!),
        # and qa_deploy_started_at before the QA deploy — so both precede tested_at
        # chronologically even though Release::STAGES lists them after it. The
        # stamps are a LOGICAL stage order, deliberately out of chronological
        # order, which is why `current_stage` is MONOTONIC over them.
        #
        # stamp_stage! is the model's single stamp seam: it validates the stage
        # name and is first-write-wins, so a re-run of a green sweep never moves it.
        release.stamp_stage!("tested")
        # Flip PRODUCER-FIRST (gems before consumers, honoring dependencies) so
        # the assembled column's positions land in the same order the conductor
        # publishes/deploys in — each stage flip stamps the member's board rank.
        pending = Release::Ordering.producer_first(release.tasks.where(stage: "reviewed").to_a)
        # PER-REPO EVIDENCE (Release::MemberEvidence): a member is stamped
        # `assembled` only for a candidate that landed something for EVERY repo it
        # names. A member spanning a repo this run never promoted or QA-deployed is
        # HELD at `reviewed` — the state the sweep is already self-healing from — so
        # the next run picks it up once its missing repo rides. Silent flips are what
        # let 2026-08-13's task claim QA on a repo the candidate never touched.
        held = release.unproven_members(pending, stamp: "assembled")
        (pending - held).each do |task|
          Current.with_task_event_usage(usage_by_slug[task.slug]) { task.assemble! }
        end
        assemble!(release)
        # Stamp Live-on-QA (deploy_qa:completed → `qa_deployed`) HERE — atomic
        # with the member flip — so the /deployments tracker only reaches "Live
        # on QA" green once the members are ACTUALLY `assembled`. bin/release used
        # to stamp it a step EARLIER (record_qa_deploy, before this flip and
        # before the post-deploy hooks), so a viewer saw a green "Live on QA"
        # while the members were still `reviewed`, and a failure in that gap left
        # a lying all-green release. `qa_url` comes from the caller (real prepare)
        # or the URL record_qa_url already persisted; blank in the model/test path
        # (no real QA deploy) → nothing stamped, exactly as before.
        live_url = qa_url.presence || release.qa_url.presence
        if live_url
          record_event!(
            release: release,
            step: "deploy_qa",
            status: "completed",
            source: "conductor",
            url: live_url,
            idempotency_key: "#{release.slug}:deploy_qa:#{live_url}:completed"
          )
        end
      end
      release.reload
    end

    # BLOCK-ON-REGRESSION (Avi's pre-QA gate): the tier tests on
    # origin/release caught a regression, so the offending task is EJECTED from
    # the candidate — detached (release_slug + `merged` cleared) and blocked for
    # rework with the feedback as a qa_feedback Activity — while the REST of the
    # RC rides on untouched. Clearing `merged` pairs with the documented git
    # remediation (revert the member's merge commit on `release`, never a
    # force-push): after the revert its PR is genuinely off the branch, so the
    # next sweep of the reworked task correctly re-merges. Returns the task.
    def eject!(task, feedback: nil, by: "avi")
      Task.transaction do
        task.update!(release_slug: nil, merged: nil)
        task.block!(by: by, kind: "rework")
        if feedback.present?
          # `kind` on the ACTIVITY, mirroring bin/task block. The block_kind COLUMN
          # is wiped by the builder's compliant resubmission, so this row is the only
          # durable record of what kind of block this was — and the two-bounce circuit
          # breaker (bin/lib/bounce_ledger.rb) reads exactly this field to tell a
          # send-back from an environment blocker or from an escalation. An ejection
          # IS a send-back to the builder, so it counts.
          Activity.create!(task_slug: task.slug, activity_type: "qa_feedback",
                           agent_slug: by.presence, description: feedback,
                           metadata: { "kind" => "rework" })
        end
      end
      task
    end

    # Stamp the git-location on a set of members — the `merged: "main"` write
    # Steffon's `bin/release ship` records per repo right after that repo's
    # `release → main` fast-forward lands on origin (matrix: assembled+main =
    # ff'd, prod-deploy in flight). An interrupted ship run reads this to skip
    # re-ff'ing; Task#ship! re-stamps "main" at the record step regardless, so a
    # missed stamp degrades to the git no-op, never a wrong deploy. Validated by
    # Task's `merged` inclusion — an unknown location raises. Returns the slugs.
    def record_merged!(slugs:, merged:)
      list = Array(slugs)
      Task.where(slug: list).find_each do |task|
        task.update!(merged: merged)
        Release.refresh_merged_cache(task)
      end
      list
    end

    # The sweep/assembly bookend: the assembly window OPENS when the task is swept
    # onto the release train (Avi's qa-release), before QA-green concludes it.
    # This gives analytics an explicit start timestamp for the assembly window
    # instead of relying only on the reviewed→assembled transition. Idempotent
    # through Task#record_intent_event.
    #
    # The intent is the board's live "who is QA-ing the RC" avatar, so its actor is
    # the assembled stage's owner, Avi (DEPLOY_LANE_ACTORS), unless the caller names
    # one. It once defaulted to the task's last REVIEWER, and on 2026-10-16 two
    # cards in one release each showed their own reviewer (carl, shannon) as the
    # live QA soul. Never derive it from the reviewer or from the session that ran
    # the release command.
    def record_assembly_intent!(task, actor: nil)
      return nil unless task&.stage == "reviewed"

      actor = actor.to_s.strip.presence || DEPLOY_LANE_ACTORS["assembled"]
      task.record_intent_event(to_stage: "assembled", actor: actor, source: "conductor")
    end

    # Pre-flight REVIEW-GATE screen for the sweep (`bin/release merge`/`prepare`)
    # — the decision the CLI runs over the requested slugs BEFORE any `gh pr
    # merge`, so an unreviewed PR can't be merged onto `release` by accident (the
    # incident: PR #138 merged straight in during the scheduled wait). A PURE
    # read: it only CLASSIFIES; the bypass itself is RECORDED later, on the audit
    # spine, when sweep! flips an overridden target (see sweep!). Each slug is
    # one of:
    #   "eligible"   — sweepable: `reviewed` (passed review) or `assembled`
    #                  (a straggler re-riding the next candidate)
    #   "blocked"    — NOT sweepable and no --override → the run must abort
    #   "overridden" — NOT sweepable but --override given → proceeds, audited at sweep!
    #   "missing"    — no such task on the board
    # Returns a JSON-serializable decision:
    #   { rows: [{slug, stage, status}], blocked:[slug], overridden:[slug],
    #     missing:[slug], proceed: bool }  (proceed=false iff any slug is blocked).
    def screen_merge(slugs, override: false)
      rows = Array(slugs).map do |slug|
        task   = Task.find_by(slug: slug)
        status =
          if task.nil?                                        then "missing"
          elsif %w[reviewed assembled].include?(task.stage)   then "eligible"
          elsif override                                      then "overridden"
          else                                                     "blocked"
          end
        { "slug" => slug, "stage" => task&.stage, "status" => status }
      end
      pick = ->(s) { rows.select { |r| r["status"] == s }.map { |r| r["slug"] } }
      {
        "rows"       => rows,
        "blocked"    => pick.call("blocked"),
        "overridden" => pick.call("overridden"),
        "missing"    => pick.call("missing"),
        "proceed"    => rows.none? { |r| r["status"] == "blocked" }
      }
    end

    # The SYNCHRONOUS record-side qa-release: sweep (curate!) then QA-green flip
    # (qa_green!) in one transaction — for model-driven flows and tests, where
    # there is no real QA deploy between the two halves. The production caller
    # `bin/release prepare` runs the halves SPLIT: curate! (sweep) → git merges +
    # QA deploy + wait_for_boot → qa_green! ONLY once QA is confirmed up — so a
    # QA failure leaves the swept members `reviewed` for the next self-healing
    # run. Atomic: an ineligible or unknown-repo member raises and rolls the
    # whole prepare! back. Returns the release (nil when there is nothing to
    # sweep and none is active — the idempotent no-op).
    def prepare!(task_slugs: [], slug: nil, usage_by_slug: {})
      Release.transaction do
        release = curate!(task_slugs: task_slugs, slug: slug)
        return release unless release

        qa_green!(release, usage_by_slug: usage_by_slug)
        release
      end
    end

    # The SWEEP half of prepare! — steps 1–3 of the self-healing qa-release:
    # detect the work (sweep_candidates), ensure a release exists, and sweep!
    # each detected task onto it (attach + `merged: "release"`; stages do NOT
    # move — qa_green! owns the flip). With explicit `task_slugs` the sweep is
    # narrowed to those tasks (operator curation); with none it sweeps EVERY
    # `reviewed` task + `assembled` straggler. Nothing detected and nothing
    # active → nil (the idempotent no-op).
    #
    # SELF-ATOMIC: wraps its own body in a transaction. The atomicity can't be
    # borrowed from prepare!'s wrapper, because the production caller
    # `bin/release prepare` invokes curate! STANDALONE (its own process, no outer
    # DB txn). Without the wrapper a validate_members! raise AFTER sweep! has
    # opened a candidate and attached members would strand a half-curated release
    # on the board — and the single-active-release rule then makes that stranded
    # RC block every other session. The transaction rolls the whole curation back
    # instead. Nested inside prepare!'s transaction, AR joins the outer txn, so
    # this is a no-op wrapper there. Producer-first. Returns the active release,
    # or nil when none is active and nothing was swept.
    def curate!(task_slugs: [], slug: nil)
      Release.transaction do
        slugs = Array(task_slugs).compact
        tasks =
          if slugs.any?
            Task.where(slug: slugs).to_a
          else
            candidates = sweep_candidates
            candidates["reviewed"] + candidates["stragglers"]
          end
        if tasks.any?
          Release.open!(slug: slug) if slug.present? && Release.current.nil?
          Release::Ordering.producer_first(tasks).each { |task| sweep!(task) }
        end

        release = Release.current
        stamp_session_mascot(release)

        # Repo-aware eligibility: a release can't deploy a repo it doesn't know how
        # to deploy. An unknown-repo member raises here, rolling the whole curation
        # back (the opened candidate + the swept members) via the wrapper
        # transaction above.
        validate_members!(release) if release
        release
      end
    end

    # Flip the swept, QA-deployed RC assembling→assembled — the release-state half
    # of qa_green! (which also flips the reviewed MEMBERS). Idempotent: a no-op
    # when the release is already assembled, so re-running against an in-flight RC
    # (no new members) never errors. Reached LAST, after wait_for_boot confirms
    # the QA dyno is up, so a slow boot can't leave the RC flipped `assembled`
    # against an app that isn't actually serving.
    def assemble!(release)
      release.assemble! if release.state == "assembling"
      record_event!(
        release: release,
        step: "assemble_release",
        status: "completed",
        source: "conductor",
        idempotency_key: "#{release.slug}:assemble_release:completed"
      )
      unless release.event_started?("qa_smoke")
        record_event!(
          release: release,
          step: "qa_smoke",
          status: "started",
          source: "conductor",
          idempotency_key: "#{release.slug}:qa_smoke:started"
        )
      end
      record_event!(
        release: release,
        step: "qa_smoke",
        status: "completed",
        source: "conductor",
        idempotency_key: "#{release.slug}:qa_smoke:completed"
      )
      release
    end

    # Guard: every member must classify to a known release_kind (:gem or :app) in
    # EVERY repo it names. Raises ArgumentError naming the offending members, which
    # rolls the whole curation back (curate! / the CLI's batch sweep both run it
    # inside their transaction), so a refusal leaves the members `reviewed` and the
    # RC unopened.
    #
    # The SWEEP-TIME refusal that seam anticipated is now here:
    # validate_member_pr_coverage! below, sharing its rule with
    # `Release::SweepPlan.repo_coverage_gap` so the CLI's pre-promote screen and this
    # record-time backstop cannot drift apart. A member that still slips both is
    # caught one stage later by the per-repo evidence guard (Release::MemberEvidence):
    # it can be swept, but it cannot be STAMPED `assembled`/`shipped` for a repo the
    # run landed nothing for.
    def validate_members!(release)
      validate_member_repos_known!(release)
      validate_member_repos_sweepable!(release)
      validate_member_pr_coverage!(release)
    end

    # THE PARKED-REPO BACKSTOP. The sweep HOLDS a task naming a parked repo before it
    # is ever attached (sweep_candidates here, Release::SweepPlan in the CLI), so a
    # member reaching this check came in by another door: `curate!` or `bin/release
    # merge` naming it explicitly, or a caller that skipped the plan. Refused here,
    # inside the sweep's transaction, so the attach rolls back and the task stays
    # where it was — the conductor never promotes or deploys a repo it does not sweep.
    def validate_member_repos_sweepable!(release)
      named = release.ordered_members.filter_map do |task|
        parked = parked_repos(task)
        next if parked.empty?

        "#{task.slug} (#{parked.map { |repo, ladder| "#{repo} (ladder: #{ladder})" }.join(', ')})"
      end
      return if named.none?

      raise ArgumentError,
            "release #{release.slug} refuses member(s) naming a parked repo: #{named.join('; ')} — the " \
            "conductor sweeps three-rung repos only (Release::Ladder.sweepable), and the self-healing sweep " \
            "HOLDS such a task at its stage. Re-ladder the repo in config/release_repos.yml, or drop it " \
            "from the task's devops.repositories."
    end

    # An :unknown repo is in neither registry section of config/release_repos.yml,
    # so the conductor has no adapter to ship it. Checked over EVERY repo a member
    # names — a task whose SECOND repo is unregistered was previously waved through
    # on the strength of its first.
    def validate_member_repos_known!(release)
      named = release.ordered_members.filter_map do |task|
        unknown = member_unknown_repos(task)
        "#{task.slug} (#{unknown.join(', ')})" if unknown.any?
      end
      return if named.none?

      raise ArgumentError,
            "release #{release.slug} can't deploy unknown repo(s): #{named.join(', ')} — " \
            "register the repo in config/release_repos.yml or fix the task's repo"
    end

    # The repos a member names that the registry can't classify. The member's PRIMARY
    # repo is judged by Task#release_kind, exactly as before — a `library` shape
    # vouches for its own repo even when the registry hasn't seen it — while every
    # ADDITIONAL repo is judged by the registry directly. A member with no repo at
    # all reads as one unknown ("no repo"), the pre-existing message.
    def member_unknown_repos(task)
      return [ "no repo" ] if task.release_repos.empty?

      task.release_repos.select do |repo|
        next false if repo == task.release_repo && task.release_kind != :unknown

        Release::Repos.kind(repo) == :unknown
      end
    end

    # THE RECORD-TIME REFUSAL: a member naming more than one repo must carry a
    # recorded PR url for every repo it names (Task#repos_missing_pr_url, which is
    # `Release::SweepPlan.repo_coverage_gap` — ONE rule, so the CLI's pre-promote
    # screen and this backstop cannot answer differently). Without a PR per repo
    # there is no evidence the second repo's code ever reached `accepted`, and the
    # pipeline has already proven it will not notice: 2026-08-13, where turf's PR had
    # nowhere to live and the task shipped anyway.
    #
    # WHERE THIS ACTUALLY BITES, stated exactly — an earlier draft of this comment
    # claimed a coverage it did not have, which is the same class of defect as the
    # bug it guards. validate_members! has three live callers, and all three now run
    # this: `bin/release prepare`'s batch sweep (batch_sweep_with_plan_ruby),
    # `bin/release merge`'s batch sweep (batch_sweep_ruby — which had NO member
    # validation at all before this slice), and Conductor.curate! (reached from
    # prepare!, the model-driven path the tests drive). Each runs inside a
    # transaction, so a raise rolls the sweep back and leaves the members `reviewed`.
    #
    # It is a BACKSTOP, not the front line: `bin/release prepare` and `bin/release
    # merge` both reach the same verdict from the pure plan BEFORE they promote
    # anything, which is the seam where nothing has moved yet. This copy is what
    # catches a member that arrives at the record without passing that screen.
    # NOT `task.repos_missing_pr_url` — that is the REPORT, and it deliberately
    # bypasses the gem and `size < 2` exemptions to answer "which repos have no PR
    # on record?" Asking it here would refuse a single-repo member with no PR and
    # every gem release, wedging the lane over gaps that are the review lane's
    # problem or impossible by construction. This is a GATE, so it asks the gate's
    # question through SweepPlan's rule — the same verdict prepare/merge reach from
    # the pure plan. See Release::SweepPlan.repo_coverage_gap.
    def validate_member_pr_coverage!(release)
      offenders = release.ordered_members.filter_map do |task|
        # Derived PRs fill the gaps (devops-v3 piece 4a): a repo whose PR exists
        # on the task branch but was never recorded is covered, not refused.
        missing = Release::SweepPlan.repo_coverage_gap(repos: task.release_repos,
                                                       pr_repos: task.derived_release_pr_urls.keys,
                                                       kind: task.release_kind)
        "#{task.slug} (no PR url for #{missing.join(', ')})" if missing.any?
      end
      return if offenders.none?

      raise ArgumentError,
            "release #{release.slug} refuses multi-repo member(s) with an incomplete PR record: " \
            "#{offenders.join(', ')} — the sweep would promote only the repo(s) it can see and " \
            "stamp the task shipped for the rest. Record the missing PR " \
            "(`bin/task update <slug> --pr-url-for <repo>=<url>`), or drop the repo from the " \
            "task's devops.repositories if it carries no work."
    end

    # The per-member release plan the CLI consumes, in producer-first order:
    # each entry is { slug, branch, kind ("gem"/"app"), repo, version,
    # post_deploy_cmd, merged }. `branch` is the member's feature branch (apps
    # merge it; gems have none and ride the record). `version` is the gem's
    # declared version (nil for apps, and nil for gems when the version_file
    # isn't reachable — the CLI resolves it locally at publish time).
    # `post_deploy_cmd` is the optional one-off command (a shell/rake line) the
    # pipeline runs on the deployed app AFTER it boots — on the QA app in
    # `prepare`, the prod app in `ship` (nil when the task declares none).
    # `merged` is the git-location (Task::MERGED_STATES — nil/"release"/"main"),
    # the crash-recovery signal an interrupted deploy heartbeat reads. This is
    # what `bin/release` reads to skip the merge for gems, publish them
    # producer-first at ship, and run the post-deploy hook.
    def member_plan(release)
      release.ordered_members.map do |task|
        kind = task.release_kind
        {
          slug: task.slug,
          # Apps merge their feature branch; gems have none — they ride the record
          # and publish by version. (A gem task may still carry a branch from the
          # slug trickle-down, so null it here rather than rely on it being unset.)
          branch: kind == :gem ? nil : task.devops_field("branch"),
          kind: kind.to_s,
          # The THREE fields Release::GemVersion derives a bump from, carried so
          # `bin/release prepare` can allocate the gem version at step 4d instead
          # of the conductor typing it into the version_file by hand. Distinct
          # from `kind` above, which is the RELEASE kind (gem/app); this is the
          # TASK kind (feature/bug/chore) the bump table is keyed on.
          task_kind: task.devops_field("kind").to_s,
          risk_tags: Array(task.devops_field("risk_tags")).map(&:to_s),
          gem_bump: task.devops_field("gem_bump").to_s,
          repo: task.release_repo,
          # EVERY repo the member ships through, and the PR that landed each one.
          # `repo` above is only the PRIMARY (the gem-vs-app kind is derived from
          # it); planning a promote/deploy set from it is what shipped a task while
          # one of its repos never left `accepted` — see Task#release_repos.
          repos: task.release_repos,
          pr_urls: task.release_pr_urls,
          version: kind == :gem ? Release::Repos.gem_version(task.release_repo) : nil,
          post_deploy_cmd: task.devops_field("post_deploy_cmd"),
          merged: task.merged
        }
      end
    end

    # The per-REPO deploy plan the multi-repo conductor consumes: member_plan
    # (already producer-first) fanned out over EVERY repo each member names, then
    # collapsed into one entry per repo, in the same producer-first order (group_by
    # preserves first-appearance, so gem repos — whose members lead member_plan —
    # stay first).
    #
    # THE FAN-OUT IS THE FIX. This used to `group_by { member[:repo] }` — the
    # SINGULAR primary — so a two-repo member produced ONE group and the second repo
    # was never in the plan at all. Nothing downstream could notice: the promote, the
    # pre-QA gate, the QA deploy and the ship each faithfully processed the plan they
    # were given (2026-08-13, turf-monster). A member that spans repos now appears
    # in EACH of its repos' groups.
    #
    # Two per-member fields are re-derived FOR THE GROUP'S REPO rather than carried
    # from the primary, because a fanned-out member is now read once per repo:
    #   * `version` — the gem version to publish is the GROUP's gem's version
    #     (read off the group's repo), never the primary's.
    #   * `post_deploy_cmd` — kept ONLY on the member's primary group. A declared
    #     command is written for one app; running it once per repo the task happens
    #     to name would fire a hub rake task at turf's dyno.
    # Each entry is { repo, kind, members, release_branch, qa_app, prod_deploy } where:
    #   * GEM repos carry nil release_branch/qa_app/prod_deploy — a gem is
    #     published, not deployed, and rides the release as a record (no branch).
    #   * APP repos carry the persistent `release` branch (the same name in every
    #     repo), the qa-server key, and the prod_deploy adapter read from
    #     config/release_repos.yml.
    #   * LOCK-ONLY app repos (Release::LockOnlyConsumers) follow the members'
    #     groups with `members: []`: an engine app whose `accepted` carries only
    #     the release tooling's lock bumps, recorded on the release by prepare.
    #     It is promoted, QA'd and deployed like any app; nothing is stamped.
    # All keys are symbol-keyed and the values are JSON-serializable.
    def repo_plan(release)
      pairs = member_plan(release).flat_map do |member|
        Array(member[:repos]).presence&.map { |repo| [ repo, member ] } || [ [ member[:repo], member ] ]
      end

      member_groups(pairs) + lock_only_groups(release, pairs.map(&:first).uniq)
    end

    # The memberless app group for each lock-only repo the release recorded and
    # its members do not already name. A repo the registry no longer lists as an
    # app is dropped rather than deployed without an adapter.
    def lock_only_groups(release, planned)
      Release::LockOnlyConsumers.extra_repos(release.metadata, planned).filter_map do |repo|
        next unless Release::Repos.app?(repo)

        {
          repo: repo,
          kind: :app,
          members: [],
          lock_only: true,
          release_branch: Release::BRANCH,
          qa_app: Release::Repos.qa_app(repo),
          prod_deploy: Release::Repos.prod_deploy(repo)
        }
      end
    end

    def member_groups(pairs)
      pairs.group_by(&:first).map do |repo, entries|
        gem = Release::Repos.gem?(repo)
        members = entries.map do |(_repo, member)|
          member.merge(
            version: gem ? Release::Repos.gem_version(repo) : nil,
            post_deploy_cmd: member[:repo] == repo ? member[:post_deploy_cmd] : nil
          )
        end
        {
          repo: repo,
          kind: Release::Repos.kind(repo),
          members: members,
          release_branch: gem ? nil : Release::BRANCH,
          qa_app: gem ? nil : Release::Repos.qa_app(repo),
          prod_deploy: gem ? nil : Release::Repos.prod_deploy(repo)
        }
      end
    end

    # Stamp the deployed commit + flip the RC to shipped first, then flip member
    # tasks to shipped one at a time. The release-state commit is intentionally
    # first so the live /deployments board shows the fresh Last Release as soon
    # as prod is deployed; the member cadence is controlled by +member_pause+.
    # `usage_by_slug` is the optional best-effort per-member usage (model/tokens/
    # cost), captured by `bin/release ship` from the conductor's LOCAL session
    # transcript and keyed by task slug. It rides onto each member's shipped
    # TaskEvent (Release#ship! sets Current.with_task_event_usage per task). A
    # missing/blank entry → that member's shipped event records the spine only.
    def ship!(release:, deployed_sha:, by: nil, production_url: nil, usage_by_slug: {}, member_pause: 0)
      release.update!(
        deployed_sha: deployed_sha,
        production_url: production_url.presence || release.production_url
      )
      unless release.event_started?("deploy_prod")
        record_event!(
          release: release,
          step: "deploy_prod",
          status: "started",
          source: "conductor",
          actor: by,
          sha: deployed_sha,
          url: production_url.presence || release.production_url,
          idempotency_key: "#{release.slug}:deploy_prod:started"
        )
      end
      record_event!(
        release: release,
        step: "deploy_prod",
        status: "completed",
        source: "conductor",
        actor: by,
        sha: deployed_sha,
        url: production_url.presence || release.production_url,
        idempotency_key: "#{release.slug}:deploy_prod:completed"
      )
      release.ship!(by: by, usage_by_slug: usage_by_slug, member_pause: member_pause)
      # Re-stamp AFTER the ship commits so the read-only "Last Release" wears the
      # mascot of whoever actually ran the deploy (a handoff swaps it). Defensive
      # by design (see stamp_session_mascot) — a mascot stamp must never undo a
      # completed, irreversible prod ship.
      stamp_session_mascot(release)
      release
    end

    # The reviewed tasks eligible to ride the next release.
    def eligible_tasks
      Task.where(stage: "reviewed").order(:position).to_a
    end

    def eligible_task_slugs
      eligible_tasks.map(&:slug)
    end

    # Record the QA deployment URL on the release (the deploy itself is run by
    # bin/qa-server). Lets the board's current-release header link straight to QA
    # while the candidate is still in flight. It deliberately does NOT stamp the
    # stage-advancing `deploy_qa:completed` event — that lands in qa_green!,
    # atomic with the reviewed→assembled member flip, so "Live on QA" green never
    # precedes the members actually being assembled (see qa_green!).
    def record_qa_url(release:, qa_url:)
      release.update!(qa_url: qa_url)
      release
    end

    # Persist the per-repo SHAs deployed to QA onto the release, so the board (and
    # ship) can show exactly which commit each repo's QA app is running. `shas` is
    # a { repo => sha } hash; MERGED into the existing metadata["qa_shas"].
    #
    # NON-CLOBBERING by design: a blank/empty incoming value is IGNORED, never
    # written. A partial `prepare` (e.g. from a gem-less box that can't resolve a
    # sibling's origin/release HEAD) passes "" for the repos it couldn't freeze;
    # without this guard a re-run would overwrite a previously-frozen GOOD SHA with
    # "", and `ship`'s frozen_sha_for would then fall back to live origin/release
    # HEAD — the exact post-prepare drift the freeze exists to prevent. Non-blank
    # values still update in place; brand-new repo keys are still added.
    def record_qa_shas(release:, shas:)
      meta = release.metadata.deep_dup
      existing = meta["qa_shas"].is_a?(Hash) ? meta["qa_shas"] : {}
      shas.to_h.each do |repo, sha|
        sha = sha.to_s
        existing[repo.to_s] = sha unless sha.empty?
      end
      meta["qa_shas"] = existing
      release.update!(metadata: meta)
      release
    end

    # Persist which apps are LIVE on production, and at which SHA — written by
    # `bin/release ship` as each app's deploy (and its smoke) lands, so a ship whose
    # satellites deploy concurrently and fail partway leaves a record naming exactly
    # the apps that went live (task faster-steadier-production-ship). MERGED into
    # metadata["deployed_apps"] as { repo => { "sha" =>, "at" => } }; a blank SHA is
    # ignored. shipped_shas says where `main` moved; this says what production runs.
    def record_deployed_apps(release:, deployed:, at: Time.current)
      meta = release.metadata.deep_dup
      existing = meta["deployed_apps"].is_a?(Hash) ? meta["deployed_apps"] : {}
      deployed.to_h.each do |repo, sha|
        sha = sha.to_s
        existing[repo.to_s] = { "sha" => sha, "at" => at.iso8601 } unless sha.empty?
      end
      meta["deployed_apps"] = existing
      release.update!(metadata: meta)
      release
    end

    # Persist the per-repo SHAs fast-forwarded onto `main` — the SHIP half of
    # record_qa_shas, written by `bin/release ship` right after each repo's
    # `release → main` push lands on origin (beside the `merged: "main"` stamp).
    # `shas` is a { repo => sha } hash, MERGED into metadata["shipped_shas"] and
    # non-clobbering exactly as record_qa_shas is (a blank value is ignored, never
    # written over a good one).
    #
    # This is the release's ONLY durable per-repo record of what actually reached
    # production, and Release#ship! now requires it before stamping a member
    # `shipped`. Before it existed, ship's per-repo work left no trace on the record
    # at all: `deployed_sha` is a single column, so a run that ff'd three repos and
    # skipped a fourth looked identical to one that shipped everything — which is
    # how a task was stamped shipped+main while turf's `main` never moved.
    #
    # THE CLI CALL SITES ARE LIVE: `bin/release ship` writes this from
    # `ship_evidence` — the { repo => sha } map push_frozen_main fills as each
    # repo's `main` ref update is accepted by origin — in the SAME conductor call
    # that ships the members, and `finalize` writes the same map from its
    # measured-against-prod verdict so a resumed ship carries the stronger proof
    # rather than jamming its members at `assembled`.
    #
    # A lock-only app the release DROPPED (Release::LockOnlyConsumers) is never
    # recorded, and an entry an earlier run wrote for it is removed: the release
    # did not ship it, so `bin/release rollback` must not read its SHA as this
    # release's production (review F2 of release-ships-lock-only-consumers).
    def record_shipped_shas(release:, shas:)
      meta = release.metadata.deep_dup
      existing = meta["shipped_shas"].is_a?(Hash) ? meta["shipped_shas"] : {}
      gone = Release::LockOnlyConsumers.dropped_repos(meta)
      shas.to_h.each do |repo, sha|
        sha = sha.to_s
        existing[repo.to_s] = sha unless sha.empty?
      end
      gone.each { |repo| existing.delete(repo) }
      meta["shipped_shas"] = existing
      release.update!(metadata: meta)
      release
    end

    # Persist the apps this run confirmed DEPLOYED-DARK: their newest Heroku Deploy
    # is the frozen SHA and the router answers H82 (Eco dyno hours exhausted), so
    # they deployed and nothing smoked them (Release::ShipSequence.deployed_dark?).
    #   metadata["dark_apps"][repo] = { "sha" =>, "reason" => "eco_quota_h82", "at" => }
    # MERGED by repo, as shipped_shas is: a later finalize that finds nothing dark
    # must not erase what an earlier read measured. An empty `dark` writes nothing.
    def record_dark_apps(release:, dark:)
      entries = dark.to_h.to_h { |repo, info| [ repo.to_s, info.to_h.transform_keys(&:to_s) ] }
                    .reject { |repo, info| repo.empty? || info["sha"].to_s.empty? }
      return release if entries.empty?

      meta = release.metadata.deep_dup
      existing = meta["dark_apps"].is_a?(Hash) ? meta["dark_apps"] : {}
      meta["dark_apps"] = existing.merge(entries)
      # deployed_apps says what production runs; a dark app's row there carries the
      # reason too, so no reader of that key takes it for a serving app.
      deployed = meta["deployed_apps"]
      if deployed.is_a?(Hash)
        entries.each { |repo, info| deployed[repo]["dark"] = info["reason"].to_s if deployed[repo].is_a?(Hash) }
      end
      release.update!(metadata: meta)
      release
    end

    # Persist the members whose own code is NOT in what this release pushed to
    # `main` (Release::MemberContainment): { slug => note }. Written by `bin/release
    # ship` and `finalize` in the same conductor call as record_shipped_shas, right
    # before ship!, and read by Release#ship!, which leaves each one at its stage.
    #
    # REPLACED, never merged: the holds are a verdict of THIS run's git reads, so a
    # finalize that re-asks and now finds a member contained must be able to clear
    # it. (shipped_shas merges because a repo's main never moves backwards; a hold
    # can be lifted.)
    #
    # `checked` is every member slug the CLI's plan snapshot covered — the members
    # the check gave a verdict, held or not. Release#ship! FAILS CLOSED on it: a
    # live member outside that list joined after the snapshot (Release#add reopens
    # an assembled release mid-ship — the 2026-10-28 incident's own path, where
    # moms-app-mail-from-team was swept in after the ship began) and is held as
    # unchecked. Replaced each run too, so finalize's fresh snapshot covers it. A
    # release with no recorded list (the model-driven path) holds nothing extra.
    def record_ship_holds(release:, holds:, checked: nil)
      meta = release.metadata.deep_dup
      meta["ship_holds"] = holds.to_h.to_h { |slug, note| [ slug.to_s, note.to_s ] }
                                .reject { |slug, note| slug.empty? || note.empty? }
      meta["ship_checked"] = Array(checked).map(&:to_s).reject(&:empty?).uniq unless checked.nil?
      release.update!(metadata: meta)
      release
    end

    # Persist WHAT THE G3 PRE-QA GATE ACTUALLY CERTIFIED, per repo:
    #   metadata["qa_gates"][repo] = { "sha" =>, "cmd" =>, "ok" => true,
    #                                  "ci" => { "state" =>, "checks" => [...],
    #                                            "count" =>, "reason" => } }
    #
    # The "ci" half is GitHub CI's verdict for the SAME SHA — the conclusion the G3
    # gate DERIVED its result from since DevOps v2 Phase 3 (bin/release's ci_verdict;
    # CiStatus.for_sha). Beyond "state" its keys are best-effort colour: "checks"
    # (the failing/pending names), "count" (a green's check count), "reason" (why a
    # verdict was unverified), "credited" (the credited source when the gate
    # credited an existing green instead of awaiting a duplicate run: a
    # fast-forwarded promote's own completed greens — bin/release's
    # ci_credit_verdict — or, the live batch-PR shape, the accepted head's green
    # vouching for the merge commit's IDENTICAL TREE, with both SHAs + the shared
    # tree named — ci_tree_credit_verdict) — each present only when the gate had
    # it. Recorded so a DISAGREEMENT is auditable after the
    # run instead of scrolling past in a terminal, and so agreement data accrues
    # release over release.
    #
    # NOTHING GATES ON THIS RECORD. It is the release's audit trail of what G3
    # concluded — the G4 ship gate reads GitHub CI for the frozen ship SHA's tree
    # itself (bin/release test_gate → resolve_release_ci_verdict), so a record
    # here can neither skip nor arm the ship gate, and a missing one costs only the
    # audit line. The self-skip it used to license (ship_gate_skip?) went with the
    # local suite it spared. Written by bin/release's pre_qa_gate on EVERY verdict:
    # ok:true beside a green CI, ok:false beside anything else, so a red G3 is
    # recorded as failed rather than silently un-stamped.
    #
    # Keyed by repo and MERGED, like record_qa_shas: a re-run of `prepare` (the
    # sweep is self-healing) re-certifies and overwrites its own repo's record,
    # while leaving the other repos' verdicts from this run intact.
    def record_qa_gate(release:, repo:, sha:, cmd:, ok:, ci: nil)
      meta = release.metadata.deep_dup
      gates = meta["qa_gates"].is_a?(Hash) ? meta["qa_gates"] : {}
      record = { "sha" => sha.to_s, "cmd" => cmd.to_s, "ok" => ok ? true : false }
      record["ci"] = ci.to_h.transform_keys(&:to_s) if ci.is_a?(Hash) && ci.any?
      gates[repo.to_s] = record
      meta["qa_gates"] = gates
      release.update!(metadata: meta)
      release
    end

    # The canonical role owner of each Deploy-lane stage — the actor stamped on the
    # OPEN intent when the CLI doesn't pass one. Mirrors StageAgentsHelper::STAGE_OWNER
    # (the view-layer backfill for actor-less completed transitions): Avi
    # (Product Owner) QAs the assembled RC via qa-release, Steffon (Platform Engineer)
    # runs the ship. Kept here, on the record side, so `record_deploy_intents!`
    # defaults the actor without reaching into a helper.
    DEPLOY_LANE_ACTORS = { "assembled" => "avi", "shipped" => "steffon" }.freeze

    # Record the Deploy-lane OPEN intents that drive the live "who's on it now" crew
    # ticker on /deployments + the consolidated Stage Timeline
    # (StageAgentsHelper#in_progress_work reads the open intent for the member's NEXT
    # pipeline stage): who is QA-ing the RC (Avi → assembled) and who is shipping
    # it (Steffon → shipped) RIGHT NOW, recorded the moment `bin/release prepare` / `ship`
    # starts that lane's work. This is the Deploy mirror of `bin/reviewer-select`,
    # which records the primary/light pair → reviewed by default. Without it the QA/ship
    # crew slots render as empty dashed placeholders until the transition lands — the
    # 2026-06-25 incident where the conductor had to hand-run `bin/task intent --to
    # shipped --actor avi` and an unfilled ship slot slipped through mid-deploy.
    #
    # Records an OPEN intent for EVERY member of `release`. Append-only + idempotent
    # BY CONSTRUCTION (record_intent_event): an identical OPEN intent is REUSED rather
    # than stacked, and it is superseded once the member's REAL transition lands — so a
    # re-run never duplicates a row. `actor` defaults to the stage's canonical role
    # owner (DEPLOY_LANE_ACTORS). Returns the slugs that carry a (new or reused) intent.
    #
    # The two lanes record DIFFERENTLY because the QA window does not map cleanly onto a
    # pipeline transition:
    #   * shipped (what `bin/release ship` fires) → a plain Steffon → shipped intent,
    #     superseded when `ship!` lands the shipped transition.
    #   * assembled (what `bin/release prepare` fires) → the Avi QA intent via
    #     #record_qa_intent. A swept member is still `reviewed` at prepare time (the
    #     flip waits for QA-green), so the plain toward-`assembled` intent renders;
    #     an already-`assembled` member (a straggler / re-run) gets the qa-marked
    #     toward-`shipped` intent instead so it still reads as LIVE QA.
    def record_deploy_intents!(release, to_stage:, actor: nil)
      return [] unless release

      to_stage = to_stage.to_s
      actor = (actor.presence || DEPLOY_LANE_ACTORS[to_stage]).to_s.strip.presence
      release.ordered_members.filter_map do |task|
        event = to_stage == "assembled" ? record_qa_intent(task, actor: actor) : task.record_intent_event(to_stage: to_stage, actor: actor)
        task.slug if event
      end
    end

    # The Avi assembled-QA intent — the live "who's QA-ing the RC now" ticker that
    # `bin/release prepare` fires, per member stage:
    #   * still `reviewed` (THE standard flow: swept onto the RC, flip deferred to
    #     QA-green) → the plain toward-`assembled` intent renders, since
    #     NEXT_PIPELINE_STAGE[reviewed] == assembled and no assembled transition
    #     exists yet; qa_green!'s flip supersedes it.
    #   * already `assembled` (a straggler re-riding the RC, or a re-run after the
    #     QA-green flip landed) → a toward-`assembled` intent would (a) no-op in
    #     record_intent_event (the transition exists) and (b) read off the wrong
    #     (next) stage on the board — so record the QA intent toward `shipped` with
    #     the `qa` marker instead. It is superseded by the SHIP — the real
    #     transition that ENDS QA — and the board (StageAgentsHelper#open_deploy_intent)
    #     re-homes the marked intent into the ASSEMBLED lane, distinct from Avi's
    #     unmarked ship intent.
    # Idempotent + superseded-on-real-transition either way. Returns the intent (nil
    # once the member has shipped, so a shipped member's prepare call no-ops).
    def record_qa_intent(task, actor:)
      if task.stage == "assembled"
        task.record_intent_event(to_stage: "shipped", actor: actor, qa: true)
      else
        task.record_intent_event(to_stage: "assembled", actor: actor)
      end
    end

    # THE QA START — the one call that says "Avi is QA-ing this release now".
    # `bin/release prepare` fires it the moment the sweep has recorded the members,
    # BEFORE the pre-QA gate, the gem publish and the QA deploy. Those steps can wait
    # an hour on CI, and until 2026-11-27 the crew intent waited behind them: the
    # cards showed no QA crew for the whole wait.
    #
    # It does, for `release`:
    #   1. stamps the conductor session's mascot (the Next card's face);
    #   2. records Avi's QA intent on every member (record_deploy_intents!), so each
    #      card's crew shows him live;
    #   3. pushes the Releases card and the app ladder (DeploymentsBroadcaster), so
    #      the Next half shows the open candidate at once.
    # Idempotent: the mascot stamp and the intents reuse what is there, so a re-run
    # adds nothing. Returns { "slug", "state", "members", "intents" }, or nil when
    # `release` is nil or not active (a shipped release is never QA-started).
    def start_qa!(release, actor: DEPLOY_LANE_ACTORS["assembled"])
      return nil unless release&.active?

      stamp_session_mascot(release)
      intents = record_deploy_intents!(release, to_stage: "assembled", actor: actor)
      broadcast_qa_start
      { "slug" => release.slug, "state" => release.state,
        "members" => release.ordered_members.size, "intents" => intents.size }
    end

    # Seam: the board push, isolated so a unit test can count it. Never raises:
    # Studio::Cable.safe_broadcast swallows a cable failure, and a missing
    # broadcaster (a stripped-down runner) is a no-op.
    def broadcast_qa_start
      DeploymentsBroadcaster.app_ladder if defined?(DeploymentsBroadcaster)
    rescue StandardError => e
      Rails.logger.warn("[release-qa-start] broadcast failed (non-fatal): #{e.class}: #{e.message}")
    end

    # Record a [post-deploy] outcome line on a member task's devops.checks_run —
    # the audit trail for the command the release pipeline ran on the deployed app
    # (`bin/release prepare` → QA app, `ship` → prod app). IDEMPOTENT: a re-run
    # REPLACES the prior line for the SAME command+app instead of piling up
    # duplicates (post-deploy commands are expected idempotent, so prepare/ship are
    # re-runnable) — the recorded line always reflects the LAST outcome. Does NOT
    # change stage, so it writes no TaskEvent. Returns the updated checks_run array.
    def record_post_deploy_check(task_slug:, app:, cmd:, ok:, at: Time.current)
      task   = Task.find_by!(slug: task_slug)
      meta   = task.metadata.deep_dup
      devops = meta["devops"].is_a?(Hash) ? meta["devops"] : {}
      checks = Array(devops["checks_run"]).map(&:to_s)

      signature = "[post-deploy] #{cmd} on #{app}"
      checks.reject! { |line| line == signature || line.start_with?("#{signature} ") }
      checks << "#{signature} → #{ok ? 'ok' : 'FAILED'} (#{at.utc.iso8601})"

      devops["checks_run"] = checks
      meta["devops"] = devops
      task.update!(metadata: meta)
      checks
    end

    # `owner_grant` belongs to the web Approve alone, so it is not passed on from
    # here: an event recorded through the conductor never names an approver.
    def record_event!(release:, step:, status:, **attrs)
      release.record_event!(step: step, status: status, **attrs.except(:owner_grant))
    end

    # Build + deliver release notes for a shipped release — reusing the exact
    # Formatter + DiscordClient behind POST /api/v1/release_notes. Delivers rich
    # embeds when the release fits the card cap, else the plain-text fallback (the
    # Formatter#discord_payload chooser decides); DiscordClient splits either across
    # as many messages as Discord's limits need. Non-fatal by design: a missing
    # webhook or delivery error returns the message without delivering, so it never
    # fails an already-completed ship — but the REAL error rides back in `error:`
    # so bin/release prints it instead of guessing (rel-20260925-3b1f5c printed
    # "webhook unset?" for what was a 400 on a 2790-char message).
    # Returns { message:, delivered:, error:, messages: } — message is the text
    # render, kept for preview; messages is the planned split (see #release_notes_plan).
    #
    # ONCE PER RELEASE. A ship or finalize re-run reaches this again on the same
    # release, and it used to post the notes a second time (2026-10-27). Notes
    # Discord already took are SKIPPED: nothing is posted, the delivery record is
    # left as it is, and the result says so (already_delivered: true, delivered:
    # false, because this call delivered nothing). A FAILED delivery is not a
    # delivery, so a re-run after one still posts. A deliberate second post is
    # `bin/release notes <release> --post --force` (repost_release_notes).
    def post_release_notes(release:, app: "mcritchie-studio", environment: "production", dry_run: false)
      if release.release_notes_delivered?
        formatter = release_notes_formatter(release: release, app: app, environment: environment)
        return { message: formatter.message, delivered: false, already_delivered: true, error: nil,
                 messages: release_notes_plan(formatter) }
      end

      unless release.event_started?("release_notes")
        record_event!(
          release: release,
          step: "release_notes",
          status: "started",
          source: "conductor",
          idempotency_key: "#{release.slug}:release_notes:started"
        )
      end

      result = deliver_release_notes(release: release, app: app, environment: environment, dry_run: dry_run)

      record_event!(
        release: release,
        step: "release_notes",
        status: "completed",
        source: "conductor",
        idempotency_key: "#{release.slug}:release_notes:completed",
        metadata: notes_delivery_metadata(result)
      )
      # A retried post (finalize) finds the completed event already written; its
      # delivery still has to land on it.
      record_notes_delivery!(release, result)

      result.merge(already_delivered: false)
    end

    # Tell a shipped release on Slack (ReleaseNotes::SlackAnnouncement): one
    # summary in #general as Mason, one post per shipped app in its
    # channel as that app's soul, and the smoke verdict in that post's thread.
    # `smoke` is what `bin/release announce` checked on production, per repo.
    # Each post is keyed, so a re-run sends only what never went out. NEVER
    # raises: a Slack failure (or any other) comes back in the result, because
    # this runs after an irreversible ship. Returns the result's hash (line:
    # "Slack posts: N sent / M failed", sent, failed, posts).
    def announce_release(release:, smoke: {}, dry_run: false)
      ReleaseNotes::SlackAnnouncement.new(release: release, smoke: smoke).call(dry_run: dry_run).to_h
    rescue StandardError => e
      Rails.logger.warn("[release-slack] announce for #{release&.slug} failed (non-fatal): #{e.class}: #{e.message}")
      ErrorLog.capture!(e) rescue nil # rubocop:disable Style/RescueModifier
      { line: "Slack posts: 0 sent / 1 failed (#{e.class.name.demodulize}: #{e.message.to_s[0, 200]})", sent: 0,
        failed: 1, posts: [] }
    end

    # Re-post a release's notes on demand (`bin/release notes <release> --post`),
    # e.g. after a delivery failed. Writes NO new release event — the ship's own
    # release_notes step already completed; a delivery here is recorded ON that
    # event (metadata.delivered). dry_run (the CLI default) builds and measures the
    # split without sending.
    #
    # REFUSES a repost over notes already delivered unless force: — the repost exists
    # for a delivery that FAILED, and a second post of a good one is a duplicate in
    # the channel. The refusal is a result, not a raise: { refused: true, … }.
    # already_delivered: rides back either way, so a preview can say so.
    def repost_release_notes(release:, app: "mcritchie-studio", environment: "production", dry_run: true, force: false)
      already = release.release_notes_delivered?
      refused = already && !dry_run && !force
      result = deliver_release_notes(release: release, app: app, environment: environment, dry_run: dry_run || refused)
      record_notes_delivery!(release, result) if result[:delivered]
      result.merge(already_delivered: already, refused: refused)
    end

    def notes_delivery_metadata(result)
      { "delivered" => result[:delivered] ? true : false, "messages" => Array(result[:messages]).size }
    end

    # Record a delivery on the release's completed release_notes event. A delivered
    # true is never downgraded — a later failed or dry run does not un-deliver notes
    # Discord already took. With no completed event yet (a repost on a release whose
    # ship never reached the notes step) the delivery gets one, so it is not lost.
    def record_notes_delivery!(release, result)
      event = release.release_events.for_step("release_notes").completed.chronological.last
      return if event && event.metadata["delivered"] == true && !result[:delivered]

      meta = notes_delivery_metadata(result)
      meta["delivered_at"] = Time.current.iso8601 if result[:delivered]
      if event
        event.update!(metadata: event.metadata.merge(meta))
      else
        record_event!(release: release, step: "release_notes", status: "completed", source: "conductor",
                      idempotency_key: "#{release.slug}:release_notes:completed", metadata: meta)
      end
    end

    # The messages a delivery would POST, measured against Discord's limits — one
    # row per message: content length, embed count, summed embed text.
    def release_notes_plan(formatter)
      ReleaseNotes::DiscordClient.messages(**formatter.discord_payload).map do |body|
        embeds = Array(body[:embeds])
        {
          content_chars: ReleaseNotes::DiscordClient.discord_length(body[:content]),
          embeds: embeds.size,
          embed_chars: embeds.sum { |embed| ReleaseNotes::DiscordClient.embed_length(embed) }
        }
      end
    end

    def release_notes_formatter(release:, app:, environment:)
      ReleaseNotes::Formatter.new(
        app: app,
        environment: environment,
        release: release.slug,
        sha: release.deployed_sha,
        url: release.production_url,
        tasks: release.tasks.order(:position).to_a,
        # The post-ship smoke seal (bin/release step 5c recorded it BEFORE this), so
        # the notes body + Discord carry the SAME 🟢/🔴 verdict the board shows. nil
        # when unsealed (a manual / pre-seal ship) → the seal line is simply omitted.
        seal: release.smoke_seal,
        lock_only_lines: Release::LockOnlyConsumers.notes_lines(release.metadata || {})
      )
    end

    def deliver_release_notes(release:, app:, environment:, dry_run:)
      formatter = release_notes_formatter(release: release, app: app, environment: environment)
      result = { message: formatter.message, delivered: false, error: nil, messages: release_notes_plan(formatter) }
      return result if dry_run

      begin
        # The release_notes home (config/agent_media.yml: discord #releases,
        # the release-notes webhook, else the deploy webhook).
        Media.post(Media.home(purpose: :release_notes), **formatter.discord_payload)
        result[:delivered] = true
      rescue StandardError => e
        # Defense in depth: this runs AFTER an irreversible prod deploy + ship!,
        # so a notification failure (missing webhook, HTTP error, or any
        # transport blip) must never raise. Swallow + log, and hand the real
        # cause back to the caller; the ship stands.
        Rails.logger.warn("[release-notes] delivery failed (non-fatal): #{e.class}: #{e.message}")
        result[:error] = "#{e.class.name.demodulize}: #{e.message}"
      end
      result
    end

    # --- archive (the DevOps loop's conclusion: shipped → archived) ----------

    # The shipped tasks NOT carried by the last shipped release — exactly the set
    # `bin/release archive` would archive. A PURE read (no mutation), so it backs
    # the CLI's --dry-run preview. The operator-confirmed rule: archive every
    # `shipped` task that is NOT a member of Release.last_shipped. Pre-conductor
    # shipped tasks (no release_slug → in no release) fall in this set; the last
    # release's own members stay shipped as the board's read-only "Last Release".
    #
    # PER TRAIN (release-trains-design.md §2): each train keeps its own last shipped
    # release's members, so archiving after a hub ship never empties an app train's
    # "Last Release", and the reverse. With only the hub train this is the old rule.
    def archivable_completed_slugs
      keep = last_shipped_member_slugs
      Task.where(stage: "shipped").where.not(slug: keep).pluck(:slug)
    end

    # The members of every train's last shipped release, hub first.
    def last_shipped_member_slugs
      trains = [ Release::DEFAULT_TRAIN ] + Release.where(state: "shipped").distinct.pluck(:train)
      trains.uniq.flat_map { |train| Release.last_shipped(train)&.tasks&.pluck(:slug) || [] }.uniq
    end

    # Archive every shipped task not carried by the last shipped release
    # (archivable_completed_slugs), leaving ONLY that release's members as the
    # board's "Last Release". NEVER touches active (designed…assembled) or blocked
    # tasks — they're outside the `shipped` scope by construction. Idempotent: a
    # re-run finds nothing new to archive. Returns
    # { archived: [slugs], kept: [slugs], count: N } (kept = the last-release
    # member slugs left as shipped; archived is in the order they were archived).
    #
    # TWO THINGS HERE ARE ABOUT THE LIVE BOARD, not the records, and both used to
    # be the other way round:
    #
    #   ORDER — `Task.ordered` is the board column's own ordering, so the batch
    #   archives from the TOP of the Shipped column down. `find_each` ordered by
    #   primary key, i.e. oldest-first, which is the BOTTOM card first: the column
    #   visibly unzipped upward.
    #
    #   NO WRAPPING TRANSACTION — each archive! commits on its own so its
    #   after_commit broadcast reaches /deployments immediately, `pause` seconds
    #   after the one before it. A transaction around the batch held every
    #   broadcast until the single commit, so the whole column vanished in one
    #   frame no matter what cadence a caller asked for. The cost is that a
    #   mid-batch failure no longer rolls back the tasks already archived — which
    #   is why this is idempotent: re-run it and it finishes the remainder.
    #
    # `pause` defaults to 0 (tests and any programmatic caller run at full speed);
    # `bin/release archive` passes the operator-facing cadence.
    def archive_completed!(pause: 0)
      kept     = last_shipped_member_slugs
      pause    = pause.to_f
      archived = []
      clock    = nil
      Task.where(slug: archivable_completed_slugs).ordered.each do |task|
        clock&.wait_for_beat(archived.size) { |seconds| pause_between_archives(seconds) }
        task.archive!
        archived << task.slug
        # The beat starts when the FIRST card leaves — the query and this first write
        # come before it and must not eat into the gap the operator sees.
        clock ||= Release::BeatClock.new(pause)
      end
      { archived: archived, kept: kept, count: archived.size }
    end

    # Seam: the archive cadence, isolated so a unit test can record the pauses
    # without sleeping (mirrors Release#pause_between_member_shipments).
    def pause_between_archives(seconds)
      sleep(seconds)
    end

    # --- conductor mascot ------------------------------------------------------

    # Stamp the running conductor SESSION's Pokémon mascot onto `release` so the
    # deployments board shows who's working it. The session id rides in on
    # Current.conductor_session_id (set by bin/release's heroku-run payload, since
    # local shell env doesn't cross the boundary). A no-op when no session is in
    # context — so non-conductor callers (the board, model-driven flows) never
    # stamp. DEFENSIVE: the stamp runs alongside (and, at ship, AFTER) irreversible
    # deploy ops, so any failure is swallowed + logged — a mascot must never break
    # a release. Returns the release.
    def stamp_session_mascot(release)
      return release unless release

      sid = Current.conductor_session_id.to_s.strip
      return release if sid.empty?

      release.stamp_conductor_mascot!(sid)
    rescue StandardError => e
      Rails.logger.warn("[release-mascot] stamp failed (non-fatal): #{e.class}: #{e.message}")
      release
    end
  end
end

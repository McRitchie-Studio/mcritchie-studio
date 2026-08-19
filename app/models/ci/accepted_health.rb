module Ci
  # The `accepted` branch's CI health across every three-rung repo — the board's
  # read of the same fact the sweep refuses to promote past.
  #
  # WHY THIS EXISTS SEPARATELY FROM THE SWEEP. bin/release asks GitHub directly
  # (refuse_red_accepted! → ci_verdict), deliberately: a conductor call is a prod
  # board connection and the merge flow asserts it resolves in exactly one read.
  # The BOARD has no such constraint and the opposite need — it renders on every
  # page load — so it reads the INGESTED rows instead. Ci::BranchGate.verdict is
  # already that reader, and it is entirely DB-backed (GithubWorkflowRun via
  # Ci::ReviewGate#latest_ci_sha and #check_runs_payload), so this costs queries
  # rather than round-trips.
  #
  # The two can therefore disagree for a moment — the webhook lands a run after
  # GitHub already knows it — and that is the correct trade for a display. The
  # GUARD is bin/release's; this is the early warning that stops a sweep being
  # the first time anyone hears about it.
  #
  # :none IS NOT GREEN, and the distinction is the whole point. It means nothing
  # has been ingested for that branch — a repo that never certifies `accepted`
  # looks identical to a healthy one unless the display says so out loud.
  # certify-accepted-everywhere tracks the repos still in that state.
  class AcceptedHealth
    Row = Struct.new(:repo, :state, :sha, keyword_init: true) do
      def green? = state == :green
      def red? = %i[red conflicted].include?(state)
      # Neither green nor asserted-red: pending, none, unverified. Rendered as a
      # third thing rather than folded into either, because folding it into green
      # is the silence this class exists to end, and folding it into red would
      # cry wolf on every repo mid-run.
      def unknown? = !green? && !red?
    end

    class << self
      # Every registered three-rung repo, gems and apps alike, in a stable order
      # so the strip does not reshuffle between page loads.
      def repos
        (Release::Repos.gem_repos + Release::Repos.app_repos).uniq.sort
      end

      # A repo with no declared CI workflow can NEVER carry a verdict —
      # BranchGate fails closed to :none on an unresolved workflow, by design. So
      # it is split out rather than rendered as a permanently grey chip: a state
      # that can never change is noise, and noise is what teaches people to stop
      # reading a status strip.
      #
      # NOT SILENTLY DROPPED, though. Hiding it would make "this repo lost its
      # workflow" look identical to "this repo was never in the list", which is
      # the same silence :none exists to end one level down. The view names them.
      # Measured 2026-08-18: solana-studio is the only one, and it is a gem with
      # no release_check either.
      def wired?(repo)
        GithubWorkflowRun.ci_workflow_for(repo).present?
      end

      def unwired
        repos.reject { |repo| wired?(repo) }
      end

      def rows(branch: "accepted")
        repos.select { |repo| wired?(repo) }.map do |repo|
          verdict = Ci::BranchGate.verdict(repo, branch)
          Row.new(repo: repo, state: verdict[:state]&.to_sym, sha: verdict[:sha])
        end
      end

      # The headline: what the strip says when it has one line to say it. RED
      # wins over everything — an asserted failure is the only state that stops a
      # sweep, so it is the only one worth interrupting anyone for.
      def summary(rows)
        return :red if rows.any?(&:red?)
        return :unknown if rows.empty? || rows.any?(&:unknown?)

        :green
      end
    end
  end
end

# frozen_string_literal: true

class Release
  # Prepare's guard against joining a release that another session is SHIPPING.
  #
  # THE INCIDENT (2026-11-27, 9:44p Denver). A `bin/release prepare` started while the
  # previous release was still active but already in its ship: its `deployer` claim
  # was live, and its `shipped` stamp was three minutes away. Prepare read that
  # release as Release.current, took its free `assembler` claim, and swept seven new
  # tasks onto it. The ship then stamped the release shipped. The seven tasks rode a
  # shipped release: the Releases card showed "none active" for the whole QA run, its
  # Last half counted them as shipped, and Avi's crew intent found no current release.
  #
  # THE RULE. A release whose `deployer` claim is LIVE is shipping, and prepare must not
  # sweep onto it. Prepare waits for that ship to finish (the release then leaves the
  # active states, and the next sweep opens a fresh candidate), and refuses, before any
  # write, when the wait runs out.
  #
  # WHY THE LIVE CLAIM AND NOT THE SHIP STAMPS. confirming_started_at and
  # prod_deploy_started_at stay set after a ship aborts. A self-healing prepare re-run
  # on that release (a re-freeze after a red ship gate) is legitimate, and a
  # stamp-based guard would block it. The deployer claim lapses within one lease of
  # its session stopping, so "live" means a ship is running now.
  #
  # IO-free and Rails-free: bin/release `require_relative`s it, and the CLI injects the
  # board read, the clock and the sleep.
  module ShipInFlight
    module_function

    DEFAULT_WAIT_SECONDS = 2700
    DEFAULT_POLL_SECONDS = 60

    # The sentence naming why `release` is shipping, or nil when it is not.
    #   release         — the detect read's "release" hash ({ "slug", "state" }) or nil
    #   deployer_holder — ReleaseClaimCli#holder(slug, "deployer"): a Hash, nil, or
    #                     :unreadable. An unreadable claim is NOT a ship: the claim
    #                     telemetry fails open everywhere else in bin/release.
    def reason(release, deployer_holder)
      return nil unless release.is_a?(Hash) && !release["slug"].to_s.strip.empty?
      return nil unless deployer_holder.is_a?(Hash) && deployer_holder["live"]

      who = deployer_holder["label"].to_s.strip
      who = deployer_holder["session"].to_s.strip if who.empty?
      "its ship is running (a live deployer claim#{who.empty? ? '' : " held by #{who}"})"
    end

    # Poll the board until `slug` is no longer the active release.
    #   read    — -> { detect_hash } (the prepare detect read; "release" is the active one)
    #   holder  — ->(slug) { deployer holder } (re-read each poll: a ship that died
    #             mid-way lapses its claim, and prepare may then re-run on that release)
    #   clock   — -> { Float seconds }; sleeper — ->(seconds) { }
    # Returns [outcome, detect]:
    #   :cleared — the release shipped or left the active states; detect is the fresh read
    #   :stalled — the release is still active but its deployer claim lapsed (the ship
    #              stopped); prepare continues on it as a normal self-healing re-run
    #   :timeout — the ship is still running at the deadline
    def wait(slug:, read:, holder:, clock:, sleeper:,
             wait_seconds: DEFAULT_WAIT_SECONDS, poll_seconds: DEFAULT_POLL_SECONDS)
      deadline = clock.call + wait_seconds
      loop do
        detect = read.call
        active = detect["release"]
        return [:cleared, detect] if active.nil? || active["slug"] != slug
        # Mid-wait a ship WAS seen live, so an unreadable claim read is not a stop:
        # keep waiting (the fail-open stays at entry only).
        claim = holder.call(slug)
        return [:stalled, detect] if claim != :unreadable && reason(active, claim).nil?
        return [:timeout, detect] if clock.call >= deadline

        sleeper.call(poll_seconds)
      end
    end
  end
end

# frozen_string_literal: true

require "test_helper"

# [unit] Release::ShipInFlight — prepare never sweeps onto a release being shipped
# (task qa-start-and-magic-link; the 2026-11-27 9:44p race, where a prepare swept
# seven tasks onto a release three minutes before its ship stamped it shipped).
class Release::ShipInFlightTest < ActiveSupport::TestCase
  RELEASE = { "slug" => "rel-20261128-4e6c24", "state" => "assembled" }.freeze
  LIVE = { "live" => true, "label" => "ship-cw-night-cycle", "session" => "da9c5f79" }.freeze

  test "[unit] a live deployer claim on the active release is a ship in flight" do
    assert_match(/live deployer claim held by ship-cw-night-cycle/, Release::ShipInFlight.reason(RELEASE, LIVE))
  end

  test "[unit] a lapsed, missing or unreadable deployer claim is not a ship" do
    assert_nil Release::ShipInFlight.reason(RELEASE, LIVE.merge("live" => false)), "a lapsed claim: the ship stopped"
    assert_nil Release::ShipInFlight.reason(RELEASE, nil), "no claim row"
    assert_nil Release::ShipInFlight.reason(RELEASE, :unreadable), "the claim read fails open, like every claim read"
    assert_nil Release::ShipInFlight.reason(nil, LIVE), "no active release"
  end

  # A scripted board: each poll pops the next detect read.
  def run_wait(reads, holders, wait_seconds: 300)
    now = 0.0
    sleeps = []
    outcome = Release::ShipInFlight.wait(
      slug: RELEASE["slug"], wait_seconds: wait_seconds, poll_seconds: 60,
      read: -> { reads.shift }, holder: ->(_slug) { holders.shift },
      clock: -> { now }, sleeper: ->(sec) { sleeps << sec; now += sec }
    )
    [outcome, sleeps]
  end

  test "[unit] wait returns :cleared with the fresh read once the release ships" do
    fresh = { "release" => nil, "tasks" => [ { "slug" => "a" } ] }
    (outcome, detect), sleeps = run_wait([ { "release" => RELEASE }, fresh ], [ LIVE ])

    assert_equal :cleared, outcome
    assert_same fresh, detect, "prepare continues from the read taken after the ship"
    assert_equal [ 60 ], sleeps
  end

  test "[unit] wait returns :cleared when another release is now the active one" do
    other = { "release" => { "slug" => "rel-next" } }
    (outcome, _detect), = run_wait([ other ], [])
    assert_equal :cleared, outcome
  end

  test "[unit] wait returns :stalled when the ship stops and its claim lapses" do
    (outcome, _detect), = run_wait([ { "release" => RELEASE } ], [ LIVE.merge("live" => false) ])
    assert_equal :stalled, outcome, "a stopped ship leaves a release a self-healing prepare may re-run on"
  end

  test "[unit] an unreadable claim read mid-wait keeps waiting, never reads as a stopped ship" do
    reads = Array.new(10) { { "release" => RELEASE } }
    (outcome, _detect), sleeps = run_wait(reads, [ :unreadable, :unreadable, LIVE.merge("live" => false) ])
    assert_equal [ :stalled, [ 60, 60 ] ], [ outcome, sleeps ], "only the readable lapse after two failed reads stops it"

    (outcome, _detect), = run_wait(reads, Array.new(10) { :unreadable }, wait_seconds: 120)
    assert_equal :timeout, outcome, "a board that stays unreadable refuses at the deadline"
  end

  test "[unit] wait returns :timeout while the ship is still running at the deadline" do
    reads = Array.new(10) { { "release" => RELEASE } }
    (outcome, _detect), sleeps = run_wait(reads, Array.new(10) { LIVE }, wait_seconds: 120)

    assert_equal :timeout, outcome
    assert_equal [ 60, 60 ], sleeps, "bounded: it stops polling at the deadline"
  end
end

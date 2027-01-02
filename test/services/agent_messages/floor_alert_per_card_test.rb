require "test_helper"

# [unit] The floor alert's two per-card checks (AgentMessages::FloorAlert):
#
#   submitted_unclaimed   a submitted card, DoR green, no review claim for 30 min:
#                         one incident naming the slug, one ops post carrying the
#                         review launch line, one recovery when a claim appears or
#                         the card leaves submitted. Controls: a red DoR, a card
#                         submitted 29 min ago, and a live claim open nothing.
#   change_build_refused  a designed change card the launcher could not start: one
#                         incident per card, recovered when the start succeeds.
#
# Discord is a recording transport; nothing leaves the process.
class AgentMessages::FloorAlertPerCardTest < ActiveSupport::TestCase
  OPS = "900000000000000778".freeze

  class Recorder
    attr_reader :posts

    def initialize = @posts = []

    def call(_method, _url, _headers, body)
      @posts << JSON.parse(body)["content"]
      [ 200, JSON.generate("id" => "1#{@posts.size}") ]
    end
  end

  setup do
    @recorder = Recorder.new
    bot = AgentMessages::DiscordBot.new(token: "test-token", transport: @recorder)
    routes = AgentMessages::Routes.new("discord" => { "guilds" => {} })
    home = Media::Home.new(medium: "discord", channel: "ops", spec: { "id" => OPS }, source: "test")
    @floor = AgentMessages::FloorAlert.new(routes: routes, bot: bot, logger: Logger.new(nil), home: home)
    @t0 = Time.current
  end

  def submitted!(slug, at: @t0 - 31.minutes, dor: true)
    task = Task.create!(title: "Card #{slug}", slug: slug, stage: "designed", priority: 1)
    task.update_columns(stage: "submitted", submitted_at: at, pr_url: "https://github.com/McRitchie-Studio/mcritchie-studio/pull/9#{task.id}")
    unless dor.nil?
      GateRun.create!(subject_type: "task", subject_slug: slug, key: "dor", attempt: 1, started_at: at, finished_at: at,
                      success: dor)
    end
    task
  end

  def claim!(slug, at: @t0)
    TaskReviewClaim.create!(task_slug: slug, acquired_at: at, claim_expires_at: at + 3.hours, holder_agent: "carl",
                            claimed_session: "s-1", claim_nonce: "n-1")
  end

  def unclaimed = AgentMailboxIncident.where(kind: "submitted_unclaimed")

  test "a green-DoR card unclaimed for 30 minutes opens one incident naming it and posts the launch line once" do
    submitted!("waits-for-review")

    @floor.call(now: @t0)
    @floor.call(now: @t0 + 1.minute)

    incident = unclaimed.sole
    assert_equal "waits-for-review", incident.subject
    assert incident.open?
    assert_equal 1, @recorder.posts.size, "one alert per card, not one a minute"
    text = @recorder.posts.first
    assert_match(/Review not started: `waits-for-review` has sat submitted with a green DoR and no review claim for 31 min/, text)
    assert_includes text, "bin/task review-claim acquire waits-for-review --agent carl"
    assert_includes text, "SOP pr-review, single-task entry"
  end

  test "a review claim recovers the incident, and the recovery posts once" do
    submitted!("gets-claimed")
    @floor.call(now: @t0)

    claim!("gets-claimed", at: @t0 + 2.minutes)
    @floor.call(now: @t0 + 3.minutes)
    @floor.call(now: @t0 + 4.minutes)

    incident = unclaimed.sole
    refute incident.open?
    assert_equal 2, @recorder.posts.size
    assert_match(/`gets-claimed` no longer waits for review/, @recorder.posts.last)
  end

  test "a card that leaves submitted recovers its incident" do
    task = submitted!("gets-merged")
    @floor.call(now: @t0)
    task.update_columns(stage: "reviewed")

    @floor.call(now: @t0 + 1.minute)

    refute unclaimed.sole.open?
  end

  test "controls: a red DoR, no DoR, 29 minutes, a live claim, a blocked card and a recently released claim open nothing" do
    submitted!("red-dor", dor: false)
    submitted!("no-dor", dor: nil)
    submitted!("too-soon", at: @t0 - 29.minutes)
    submitted!("under-review")
    claim!("under-review", at: @t0 - 40.minutes)
    submitted!("blocked-card").update_columns(blocked_at: @t0 - 1.hour)
    submitted!("just-released")
    # TaskReviewClaim.drop nils the lease fields on release; only updated_at dates it.
    TaskReviewClaim.create!(task_slug: "just-released", updated_at: @t0 - 5.minutes)

    checks = @floor.call(now: @t0)

    assert_empty unclaimed
    assert_empty checks.select { |c| c.kind == "submitted_unclaimed" }
    assert_empty @recorder.posts
  end

  test "a claim released over 30 minutes ago no longer holds the alert back" do
    submitted!("released-long-ago")
    TaskReviewClaim.create!(task_slug: "released-long-ago", updated_at: @t0 - 31.minutes)

    @floor.call(now: @t0)

    assert_equal %w[released-long-ago], unclaimed.unresolved.pluck(:subject)
  end

  test "two waiting cards are two incidents, each resolving on its own" do
    submitted!("first-card")
    submitted!("second-card")
    @floor.call(now: @t0)
    assert_equal %w[first-card second-card], unclaimed.unresolved.order(:subject).pluck(:subject)

    claim!("first-card")
    @floor.call(now: @t0 + 1.minute)

    assert_equal %w[second-card], unclaimed.unresolved.pluck(:subject)
    assert_equal 3, @recorder.posts.size, "two alerts and one recovery"
  end

  test "a per-card incident never shares the floor-wide kinds' one-open-per-kind slot" do
    submitted!("beside-floor")
    AgentMailboxIncident.create!(kind: "message_waiting", detail: {}, opened_at: @t0)

    @floor.call(now: @t0)

    assert unclaimed.sole.open?
    assert_raises(ActiveRecord::RecordInvalid) { AgentMailboxIncident.create!(kind: "submitted_unclaimed", detail: {}, opened_at: @t0) }
    assert_raises(ActiveRecord::RecordInvalid) { AgentMailboxIncident.create!(kind: "message_waiting", subject: "x", detail: {}, opened_at: @t0) }
  end

  test "a refused change build opens one incident naming the card, and a started build recovers it" do
    task = Task.create!(title: "Dark toggle", slug: "dark-toggle", stage: "designed", priority: 1,
                        metadata: { "devops" => { "change_build" => { "state" => "refused", "attempts" => 1,
                                                                      "refused_reason" => "bin/task begin exited 1: no desk slot" } } })
    @floor.call(now: @t0)
    @floor.call(now: @t0 + 1.minute)

    incident = AgentMailboxIncident.where(kind: "change_build_refused").sole
    assert_equal "dark-toggle", incident.subject
    assert_equal 1, @recorder.posts.size
    assert_match(/Change build not started: .*`dark-toggle` \(bin\/task begin exited 1: no desk slot\)/, @recorder.posts.first)
    assert_includes @recorder.posts.first, "task begin dark-toggle --agent pokemon"

    task.update!(metadata: { "devops" => { "change_build" => { "state" => "started", "attempts" => 2 } } })
    @floor.call(now: @t0 + 2.minutes)

    refute incident.reload.open?
    assert_match(/`dark-toggle` no longer waits for its build/, @recorder.posts.last)
  end

  test "control: a designed card with no refusal opens no change_build_refused incident" do
    Task.create!(title: "Never refused", slug: "never-refused", stage: "designed", priority: 1,
                 metadata: { "devops" => { "change_build" => { "state" => "starting", "attempts" => 1 } } })

    @floor.call(now: @t0)

    assert_empty AgentMailboxIncident.where(kind: "change_build_refused")
  end

  test "a failed change builder opens one incident naming the card, its desk and log; a submit recovers it" do
    desk = "/Users/alex/projects/mcritchie-studio/.worktrees/owner-card"
    task = Task.create!(title: "Owner card", slug: "owner-card", stage: "building", priority: 1,
                        metadata: { "devops" => { "change_build" => {
                          "state" => "started", "attempts" => 1, "desk" => desk,
                          "builder" => { "state" => "failed", "attempts" => 2, "reason" => "it ran past 90 minutes and was stopped",
                                         "log" => "/Users/alex/.client-builds/change-builders/owner-card/r.log" } } } })
    @floor.call(now: @t0)

    incident = AgentMailboxIncident.where(kind: "change_build_refused").sole
    assert_equal "owner-card", incident.subject
    post = @recorder.posts.sole
    assert_match(/\AChange builder failed: the headless builder for `owner-card` stopped short of submitted \(it ran past 90 minutes/, post)
    assert_includes post, "attempt 2 of 2"
    assert_includes post, "log /Users/alex/.client-builds/change-builders/owner-card/r.log"
    assert_includes post, "No attempts left. Continue it by hand: `cd #{desk} && claude --agent pokemon"

    task.update_columns(stage: "submitted")
    @floor.call(now: @t0 + 1.minute)
    refute incident.reload.open?
    assert_match(/`owner-card` no longer waits for its build: it started, its builder submitted it/, @recorder.posts.last)
  end

  test "a failed builder with a retry due names no hand launch line, so no second builder shares the desk" do
    Task.create!(title: "Retry card", slug: "retry-card", stage: "building", priority: 1,
                 metadata: { "devops" => { "change_build" => { "state" => "started", "desk" => "/tmp/d",
                                                               "builder" => { "state" => "failed", "attempts" => 1 } } } })
    @floor.call(now: @t0)

    post = @recorder.posts.sole
    assert_includes post, "attempt 1 of 2"
    assert_includes post, "retries it by itself 10 minutes after the failure; do not start a builder by hand"
    refute_includes post, "claude --agent pokemon"
  end

  test "control: a running or submitted builder opens no incident" do
    %w[running submitted].each do |state|
      Task.create!(title: "B #{state}", slug: "builder-#{state}", stage: "building", priority: 1,
                   metadata: { "devops" => { "change_build" => { "state" => "started", "builder" => { "state" => state } } } })
    end
    @floor.call(now: @t0)
    assert_empty AgentMailboxIncident.where(kind: "change_build_refused")
  end

  test "a fault in any other read is reported, clears nothing, and leaves the dispatcher alert working" do
    submitted!("still-waits")
    @floor.call(now: @t0)
    AgentDispatcher.ping!({ "worker" => "mac-1", "host" => "mac" })
    AgentDispatcher.update_all(last_seen_at: @t0 - 1.hour)

    %i[waiting_check harness_check unclaimed_checks refused_checks dead_item_checks].each do |read|
      AgentMailboxIncident.where(kind: "dispatcher_silent").delete_all
      @recorder.posts.clear
      floor = @floor.clone
      floor.define_singleton_method(read) { |*| raise ActiveRecord::StatementInvalid, "broken read" }
      assert_difference("ErrorLog.count", 1, read) { floor.call(now: @t0 + 1.minute) }
      assert(@recorder.posts.any? { |text| text.start_with?("Agent dispatcher silent") }, read)
      assert unclaimed.sole.open?, read
    end
  end

  test "a fault pruning old dispatchers, or reading the dispatcher, stops no other alert" do
    submitted!("waits-too")
    AgentDispatcher.stub(:prune!, ->(**) { raise "prune" }) do
      @floor.define_singleton_method(:dispatcher_check) { |*| raise "read" }
      assert_difference("ErrorLog.count", 2) { @floor.call(now: @t0) }
    end
    assert unclaimed.sole.open?
  end
end

# One job for any Mac to take (docs/agents/system/work-queue.md). bin/dispatcher
# claims it, runs its kind's handler and reports back. Solid Queue runs jobs on
# the hub's own dynos; this queue is for work that needs a Mac.
#
#   queued ──claim──▶ claimed ──complete──▶ done
#     ▲                 │  └─lease lapses, attempts < cap──▶ claimable again
#     └────release──────┘  └─attempts = cap──▶ dead (alerts once)
#   queued ──expires, or a newer slot of its schedule──▶ skipped
#   dead ──requeue!──▶ queued      dead ──drop!──▶ dropped
#
# THE CLAIM TOKEN fences the claim, not the worker's name. Each claim mints a new
# token, answers it once and keeps its digest; renew, complete and release check
# it under the row lock. So a worker that lost its lease changes nothing, even one
# that shares the new holder's name.
#
# NO RECORD TEXT, by shape. An item holds a kind and an app from
# config/work_queue.yml, a pointer (`<type>:<id>`), a key the hub builds, codes
# from a fixed list, and a result of declared numbers and booleans. A caller has
# no field that takes a sentence.
class WorkItem < ApplicationRecord
  STATUSES = %w[queued claimed done skipped dead dropped].freeze
  # The holder renews every 3 minutes (AgentMailbox::WorkLane::RENEW_EVERY).
  LEASE = 10.minutes
  MAX_ATTEMPTS = 3
  # Wait before the next try, by attempts used.
  RETRY_DELAYS = [ 1.minute, 5.minutes ].freeze
  # Why a job was given back. The refund codes say nothing against the job, so
  # they return the attempt, MAX_REFUNDS times.
  RELEASE_CODES = %w[handler_failed timed_out bad_answer usage_limit signed_out worker_stopping].freeze
  REFUND_CODES = %w[usage_limit signed_out worker_stopping].freeze
  MAX_REFUNDS = 3
  REFUND_DELAY = 5.minutes
  # Finished rows are kept this long. The key is remembered as long as the row.
  RETAIN = 90.days
  MAX_DELAY = 30.days
  DAY_ZONE = "America/Denver".freeze

  POINTER = /\A(?<type>[a-z][a-z0-9_]{0,39}):(?:\d{1,18}|\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/
  # What tells two events on one record apart: a number, a time or a digest.
  REVISION = /\A(?:\d{1,18}|\d{4}-\d\d-\d\d(?:T\d\d:\d\d:\d\d(?:\.\d{1,9})?(?:Z|[+-]\d\d:\d\d))?|\h{16,64})\z/
  # Held while a claim counts the running items of a kind with a max_running.
  LIMIT_LOCK = "work_items.max_running".freeze
  WORKER = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,199}\z/
  ERROR_CLASS = /\A[A-Z][A-Za-z0-9_:]{0,79}\z/

  class Refused < StandardError
    attr_reader :code

    def initialize(message, code:)
      super(message)
      @code = code
    end
  end

  Enqueued = Struct.new(:item, :created, keyword_init: true)
  # token: the claim token, answered this once. more: another item is due.
  Claimed = Struct.new(:item, :token, :more, keyword_init: true)

  has_many :events, -> { order(:id) }, class_name: "WorkItemEvent", dependent: :delete_all, inverse_of: :work_item

  validates :kind, :app, :unique_key, :requested_by, :run_after, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :pointer, format: { with: POINTER }, allow_nil: true

  scope :newest_first, -> { order(id: :desc) }
  scope :unexpired, ->(now) { where("work_items.expires_at IS NULL OR work_items.expires_at > ?", now) }

  class << self
    # Queue one job. The same kind, app, pointer and revision is the same event:
    # it answers the item that exists. by_app: the satellite that signed the
    # request, held to the kind's enqueue_by and daily_cap.
    def enqueue!(kind:, app:, requested_by:, pointer: nil, revision: nil, run_after: nil, by_app: nil, now: Time.current)
      spec = spec!(kind, app)
      pointer = pointer.to_s.presence
      revision = revision.to_s.presence
      check_pointer!(spec, pointer)
      refuse!("BAD_REVISION", "revision must be a number, an ISO time or a hex digest") unless revision.nil? || revision.match?(REVISION)
      refuse!("KEY_REQUIRED", "an item needs a pointer or a revision to tell it from the next one") unless pointer || revision

      if by_app && !(by_app == app.to_s && spec.enqueue_by.include?(by_app))
        refuse!("NOT_ALLOWED", "#{by_app} may not queue #{spec.name} for #{app}")
      end
      key = [ app, pointer, ("@#{revision}" if revision) ].compact.join("/")
      insert!(spec, app: app, pointer: pointer, unique_key: key, requested_by: requested_by,
                    run_after: start_time(run_after, now), cap: by_app && spec.daily_cap, now: now)
    end

    # One item per slot of a schedule (WorkSchedules), whoever asks.
    def enqueue_slot!(schedule, slot, now: Time.current)
      spec = spec!(schedule.kind, schedule.app)
      insert!(spec, app: schedule.app, unique_key: "slot/#{schedule.name}/#{slot.utc.iso8601}", schedule: schedule.name,
                    requested_by: "schedule:#{schedule.name}", run_after: slot,
                    expires_at: schedule.late_by && (slot + schedule.late_by), now: now)
    end

    # What a worker that runs `kinds` may take now: queued and due, or claimed
    # under a lapsed lease with attempts left. Of a kind at its max_running, only
    # the lapsed ones: a takeover adds none.
    def claimable(kinds: WorkQueueConfig.current.kinds.keys, now: Time.current)
      limited(kinds).inject(where(kind: kinds), &:below_limit).unexpired(now)
                        .where("(work_items.status = 'queued' AND work_items.run_after <= :now) OR " \
                               "(work_items.status = 'claimed' AND work_items.lease_expires_at < :now " \
                               "AND work_items.attempts < :cap)", now: now, cap: MAX_ATTEMPTS)
                        .order(priority: :desc, run_after: :asc, id: :asc)
    end

    # May a worker that runs `kinds` claim something now? Uncached: the long poll
    # asks again and again in one request.
    def waiting?(kinds:, now: Time.current)
      kinds = known(kinds)
      kinds.any? && uncached { claimable(kinds: kinds, now: now).exists? }
    end

    # Every claim held counts, a lapsed one too, because its holder may still renew.
    def below_limit(spec)
      where("work_items.status = 'claimed' OR work_items.kind <> :kind OR " \
            "(SELECT COUNT(*) FROM work_items held WHERE held.kind = :kind AND held.status = 'claimed') < :max",
            kind: spec.name, max: spec.max_running)
    end

    # One item, or none. FOR UPDATE SKIP LOCKED: two workers calling at once
    # neither wait for each other nor get the same row. When a kind has a
    # max_running, they take turns: the count and the claim happen under one lock.
    def claim!(worker:, kinds:, now: Time.current)
      worker = worker!(worker)
      kinds = known(kinds)
      token = LeaseKey.mint
      item = transaction do
        connection.execute("SELECT pg_advisory_xact_lock(hashtext('#{LIMIT_LOCK}'))") if limited(kinds).any?
        row = claimable(kinds: kinds, now: now).lock("FOR UPDATE SKIP LOCKED").first
        row&.take!(worker, token, now)
        row
      end
      Claimed.new(item: item, token: (token if item), more: !item.nil? && waiting?(kinds: kinds, now: now))
    end

    # The minute's housekeeping (WorkQueueTickJob): what expired unrun, what ran
    # out of attempts, and what is old enough to forget.
    def sweep!(now: Time.current)
      lapsed = where(status: "claimed").where("lease_expires_at < ?", now)
      transaction do
        where(status: "queued").or(lapsed).where("expires_at <= ?", now).lock("FOR UPDATE SKIP LOCKED")
                               .each { |item| item.finish!("skipped", actor: "hub", detail: { "code" => "expired" }, now: now) }
        lapsed.where("attempts >= ?", MAX_ATTEMPTS).lock("FOR UPDATE SKIP LOCKED")
              .each { |item| item.finish!("dead", actor: "hub", detail: { "code" => "lease_lapsed" }, now: now) }
      end
      where(status: %w[done skipped dropped]).where("finished_at < ?", now - RETAIN).delete_all
    end

    def refuse!(code, message) = raise(Refused.new(message, code: code))

    private

    def known(kinds) = Array(kinds).map(&:to_s) & WorkQueueConfig.current.kinds.keys
    def limited(kinds) = WorkQueueConfig.current.kinds.values_at(*kinds).compact.select(&:max_running)

    def spec!(kind, app)
      spec = WorkQueueConfig.current.kind(kind)
      refuse!("UNKNOWN_KIND", "that kind is not in config/work_queue.yml") unless spec
      refuse!("UNKNOWN_APP", "#{spec.name} does not run for that app") unless spec.apps.include?(app.to_s)
      spec
    end

    # The refusals never repeat what was sent: it may be a customer's words.
    def check_pointer!(spec, pointer)
      return if pointer.nil?

      type = pointer.match(POINTER)&.[](:type)
      refuse!("BAD_POINTER", "pointer must be `<type>:<id>` with a number or a UUID as the id") unless type
      refuse!("BAD_POINTER", "#{spec.name} does not take that record type") unless spec.pointer.include?(type)
    end

    def worker!(worker)
      worker = worker.to_s.strip
      worker.match?(WORKER) ? worker : refuse!("WORKER_REQUIRED", "worker must be a machine-made name")
    end

    def start_time(value, now)
      return now if value.blank?

      time = value.acts_like?(:time) ? value : Time.iso8601(value.to_s)
      refuse!("BAD_RUN_AFTER", "run_after is more than #{MAX_DELAY.inspect} away") if time > now + MAX_DELAY
      time
    rescue ArgumentError
      refuse!("BAD_RUN_AFTER", "run_after must be an ISO 8601 time")
    end

    # The unique index decides a race between two callers with one event.
    def insert!(spec, unique_key:, now:, cap: nil, **attrs)
      known = find_by(kind: spec.name, unique_key: unique_key)
      return Enqueued.new(item: known, created: false) if known

      refuse!("DAILY_CAP", "#{attrs[:app]} has queued its #{cap} #{spec.name} items for today") if cap && queued_today(spec, attrs[:app], now) >= cap
      item = transaction(requires_new: true) do
        create!(kind: spec.name, unique_key: unique_key, priority: spec.priority, created_at: now, **attrs).tap do |row|
          row.record!("queued", actor: row.requested_by, now: now)
        end
      end
      Enqueued.new(item: item, created: true)
    rescue ActiveRecord::RecordNotUnique
      Enqueued.new(item: find_by!(kind: spec.name, unique_key: unique_key), created: false)
    end

    def queued_today(spec, app, now)
      where(kind: spec.name, app: app).where(created_at: now.in_time_zone(DAY_ZONE).beginning_of_day..).count
    end
  end

  # Stamp a claim on this locked row (claim!).
  def take!(worker, token, now)
    lost = claimed_by if status == "claimed"
    update!(status: "claimed", claimed_by: worker, claimed_at: now, lease_expires_at: now + LEASE,
            claim_digest: LeaseKey.digest(token), attempts: attempts + 1)
    record!("lease_expired", actor: lost, now: now) if lost
    record!("claimed", actor: worker, detail: { "attempt" => attempts }, now: now)
  end

  # Extend the lease. A holder whose lease lapsed but was not taken still holds it.
  def renew!(token:, now: Time.current)
    with_claim(token) do
      update!(lease_expires_at: now + LEASE)
      last = events.reorder(id: :desc).first
      if last&.kind == "lease_renewed"
        last.update!(detail: { "renewals" => last.detail["renewals"].to_i + 1 })
      else
        record!("lease_renewed", actor: claimed_by, detail: { "renewals" => 1 }, now: now)
      end
    end
  end

  # Record the result. A repeat under the same token changes nothing, so a worker
  # may retry a call whose answer it lost. Returns :completed or :already_completed.
  def complete!(token:, result: {}, now: Time.current)
    transaction do
      lock!
      next :already_completed if status == "done" && LeaseKey.match?(claim_digest, token)

      check_claim!(token)
      self.result = declared(result)
      finish!("done", actor: claimed_by, event: "completed", detail: { "attempt" => attempts }, now: now)
      :completed
    end
  end

  # Give the job back for another try, on this Mac or another.
  def release!(token:, code:, error: nil, now: Time.current)
    self.class.refuse!("UNKNOWN_CODE", "code must be one of #{RELEASE_CODES.join(', ')}") unless RELEASE_CODES.include?(code.to_s)

    with_claim(token) do
      worker = claimed_by
      refund = REFUND_CODES.include?(code.to_s) && refunds < MAX_REFUNDS
      detail = { "code" => code.to_s, "error" => error.to_s[ERROR_CLASS], "refunded" => (true if refund) }.compact
      record!("released", actor: worker, detail: detail, now: now)
      next finish!("dead", actor: "hub", detail: detail, now: now) if !refund && attempts >= MAX_ATTEMPTS

      delay = refund ? REFUND_DELAY : RETRY_DELAYS.fetch(attempts - 1, RETRY_DELAYS.last)
      delay = 0 if code.to_s == "worker_stopping"
      update!(status: "queued", claimed_by: nil, claimed_at: nil, lease_expires_at: nil, claim_digest: nil,
              run_after: now + delay, attempts: refund ? attempts - 1 : attempts, refunds: refund ? refunds + 1 : refunds)
    end
  end

  # An operator's two answers to a dead job (bin/rails work_items:requeue, :drop).
  def requeue!(actor:, now: Time.current)
    from_dead do
      update!(status: "queued", attempts: 0, refunds: 0, run_after: now, expires_at: nil, finished_at: nil,
              claimed_by: nil, claimed_at: nil, lease_expires_at: nil, claim_digest: nil)
      record!("requeued", actor: actor, now: now)
    end
  end

  def drop!(actor:, now: Time.current)
    from_dead { finish!("dropped", actor: actor, now: now) }
  end

  # Close this locked row. A done row keeps its digest, for complete!'s repeat;
  # any other end voids the token.
  def finish!(status, actor:, event: status, detail: {}, now: Time.current)
    update!(status: status, finished_at: now, lease_expires_at: nil, claim_digest: (claim_digest if status == "done"))
    record!(event, actor: actor, detail: detail, now: now)
  end

  def record!(kind, actor:, detail: {}, now: Time.current)
    events.create!(kind: kind, actor: actor, detail: detail, created_at: now)
  end

  # Never the claim's digest.
  def as_api_json(events: false)
    data = slice(:id, :kind, :app, :pointer, :unique_key, :schedule, :requested_by, :status, :priority, :run_after,
                 :expires_at, :attempts, :refunds, :claimed_by, :claimed_at, :lease_expires_at, :result, :finished_at,
                 :created_at).as_json
    data["events"] = self.events.map(&:as_api_json) if events
    data
  end

  private

  def with_claim(token)
    transaction do
      lock!
      check_claim!(token)
      yield
    end
    self
  end

  def check_claim!(token)
    return if status == "claimed" && LeaseKey.match?(claim_digest, token)

    self.class.refuse!("NOT_HOLDER", "item #{id} is #{status}, and this claim on it is over")
  end

  def from_dead
    transaction do
      lock!
      self.class.refuse!("NOT_DEAD", "item #{id} is #{status}, not dead") unless status == "dead"
      yield
    end
    self
  end

  # Only the names the kind declares, only numbers and booleans.
  def declared(result)
    names = WorkQueueConfig.current.kind(kind)&.result || []
    (result || {}).to_h.transform_keys(&:to_s).slice(*names).select do |_, value|
      value == true || value == false || value.is_a?(Integer) || (value.is_a?(Float) && value.finite?)
    end
  end
end

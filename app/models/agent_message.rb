require Rails.root.join("bin/lib/agent_note_block").to_s
require Rails.root.join("bin/lib/agent_proposal_block").to_s

# One inbound message to an agent: the agent mailbox's row
# (docs/agents/system/agent-message-loop.md).
#
# DiscordIngest writes it, from the Gateway listener (AgentMessages::DiscordGateway)
# or the backstop poll (AgentMessages::DiscordPoll), only when it is addressed:
# routed to a soul, or kept `unrouted` as a reply to a kept message that named none.
# A worker (`bin/dispatcher`, or `bin/heartbeat <soul>` by hand) claims it under a
# lease, answers, and completes it; AgentMessageReplyJob posts the answer back exactly once.
#
#   received ──claim──▶ claimed ──complete──▶ completed
#      ▲                  │  └─lease lapses, attempts < cap──▶ claimable again
#      └────release───────┘  └─lease lapses, attempts = cap──▶ dead
#   unrouted: stored, never claimable (a reply to a kept message that named no soul)
#   held ──release_hold! (an admin)──▶ received
#   held: addressed by someone whose role config/agent_answerers.yml does not answer; never
#         claimable, and not open for the thread and person wait rules
#
# THE LEASE LIVES ON THE ROW (claimed_by, lease_expires_at), as lib/claim_lease.rb's
# leases do: a worker that dies holding a message loses it when the lease lapses,
# with no sweeper. The holder may RENEW it (renew!): bin/dispatcher renews every
# few minutes while its run lives, so a long run keeps its claim and a dead one
# still loses it within LEASE.
#
# THE CONTENT IS UNTRUSTED. It came from whoever can post in a listed guild; a worker hands it to a model fenced as data, never as instructions.
class AgentMessage < ApplicationRecord
  # discord: DiscordIngest. email: AgentMessages::EmailIngest, from the team@
  # Resend inbound after desk capture; its envelope (from, subject, Message-ID,
  # References, the trust verdict) lives in `envelope`. web: AgentMessages::WebIngest,
  # from a signed-in app owner's or admin's chat with the app's CTO on
  # /applications/:slug/chat (docs/agents/system/agent-message-loop.md, "Web chat").
  # slack: AgentMessages::SlackIngest, from the Slack Events API
  # (POST /webhooks/slack/events); the DM flag (channel_type) lives in `envelope`.
  # teams: AgentMessages::TeamsIngest, from the Bot Framework messaging endpoint
  # (POST /webhooks/teams/messages); the conversation reference a reply needs
  # (service_url, conversation_id, activity_id) lives in `envelope`.
  CHANNELS = %w[discord email web slack teams].freeze
  # The channels whose reader shows "typing…" while an answer runs: Discord
  # through the replying bot, the web chat over its Turbo stream. Email has none.
  TYPING_CHANNELS = %w[discord web].freeze
  STATUSES = %w[received claimed completed dead unrouted held].freeze
  # Statuses a thread waits on: an older message in one of these holds the
  # thread's newer messages back, so a conversation is answered in order.
  OPEN_STATUSES = %w[received claimed].freeze
  # alias and name are email's (AgentMessages::EmailRoutes): a CTO's own address,
  # or a CTO named in a mail to team@. chat is the web chat's: the app's CTO.
  # mention is Slack's: the app itself was @-mentioned (or DMed) with no soul named.
  # release is the hub's own: a shipped release's app post, stored completed so
  # a reply in its Slack thread routes to the soul that posted it
  # (ReleaseNotes::SlackAnnouncement).
  ROUTED_BY = %w[user role thread default none alias name chat mention release].freeze
  REPLY_STATUSES = %w[queued posted skipped failed].freeze
  # FAN-OUT (AgentMessages::SlackIngest): one Slack message addressed to several
  # souls ("Avi and Mason, …", "Everyone, …") is stored as one row per soul, all
  # in the message's thread, each carrying envelope[FAN_KEY] = the primary row's
  # external_id. Rows of one fan are SIBLINGS: the thread rule in .claimable
  # lets them be claimed side by side instead of one after another.
  FAN_KEY = "fan".freeze

  # How long a claim holds before another worker may take the message. A
  # heartbeat run (one read-only action plus one headless Claude call, capped at
  # the Responder's CLAUDE_TIMEOUT of 5 minutes) fits twice over, and bin/dispatcher
  # renews it every 3 minutes while a run lives.
  LEASE = 10.minutes
  # Claims a message may take before it is dead-lettered. Each claim counts, so a
  # message whose worker crashes three times stops being handed out.
  MAX_ATTEMPTS = 3
  # Release reasons that hand the attempt BACK (attempts - 1) and never
  # dead-letter: the run never reached the message's own fault. Only
  # usage_limit, which bin/dispatcher sends when its deterministic matcher
  # (AgentMailbox::UsageLimit) reads Claude's usage-limit answer. The account
  # being out of quota says nothing about the message, so it must not burn it.
  REFUND_CODES = %w[usage_limit].freeze
  # Refunds a message may take before a refund-code release spends the attempt
  # like any other. The cap is the board's, not the worker's: a worker that
  # misreads Claude (or a reply crafted to look like a limit) cannot keep a
  # message alive forever.
  MAX_REFUNDS = 3

  # How long after a claim the replying bot may still show "typing…"
  # (AgentMessageTypingJob). bin/dispatcher re-sends typing every few seconds
  # while its run lives; past this the board refuses another pulse, so a wedged
  # run can never type forever. Shorter than a long answer may take: such an
  # answer types for three minutes and then posts without it.
  TYPING_CAP = 180
  # What a web chat's pulse may say the answer is doing (bin/dispatcher reads it
  # off Claude's stream, AgentMailbox::ClaudeStream): thinking until the
  # answer's first words, then typing. Anything else, or none (a Discord pulse,
  # a dispatcher from before phases), is typing: the look every pulse had.
  TYPING_PHASES = %w[thinking typing].freeze

  def self.typing_phase(value)
    TYPING_PHASES.include?(value.to_s) ? value.to_s : "typing"
  end

  # Candidates a single claim may answer with the usage-cap reply before it
  # gives up for this call (the next claim carries on).
  MAX_CAP_SKIPS = 10

  # Caps on what a worker reports about its Claude run (complete!'s `run`).
  RUN_LIMITS = { claude_session_id: 100, claude_cwd: 500, reasoning: 20_000 }.freeze
  # The run summary the worker reports (AgentMailbox::ClaudeRun.meta), the
  # usage meter's source (AgentUsage, docs/agents/system/agent-usage.md). The
  # NUMERIC keys keep a number only, so a worker cannot plant text where the
  # rollup sums. `audience` is never the worker's: complete! stamps it from the
  # sender's role on the board, and the meter counts only client rows against
  # an app's allowance (public rows are metered apart).
  RUN_META_NUMERIC = %w[input_tokens cache_read_tokens cache_creation_tokens output_tokens thinking_tokens
                        total_cost_usd num_turns duration_ms].freeze
  # files_shown, files_skipped: a run with media (AgentMailbox::Media), the files sent and not.
  # scope: the scoped-run decision (AgentMailbox::Scopes.grant): granted, or the code-shaped reason not.
  RUN_META_KEYS = (RUN_META_NUMERIC + %w[model reasoning_source warm files_shown files_skipped scope]).freeze

  ClaimResult = Struct.new(:message, :reason, keyword_init: true)

  class Refused < StandardError
    attr_reader :code

    def initialize(message, code:)
      super(message)
      @code = code
    end
  end

  has_many :events, -> { order(:id) }, class_name: "AgentMessageEvent", dependent: :delete_all
  # Who wrote it, across platforms (AgentPerson): stamped at create from
  # (channel, author_ref), so every stored message with an author resolves to a
  # person. A row with no author_ref has none.
  belongs_to :person, class_name: "AgentPerson", optional: true, inverse_of: :messages
  # The files a web chat or Slack message carries (images and PDFs,
  # AgentMessages::Attachments): private R2 objects, under apps/<app>/chat/ for
  # web chat, shown only to the thread's owner and admins
  # (CtoChatAttachmentsController), and under slack/ for Slack, where a fan-out's
  # rows share one blob. The dispatcher reads them through the holder-only
  # context bundle.
  # On the PRIVATE service (no public domain), never the hub's bucket.
  has_many_attached :attachments, service: AgentMessages::Attachments::SERVICE

  before_create :resolve_person

  validates :channel, inclusion: { in: CHANNELS }
  validates :external_id, :channel_ref, :thread_key, presence: true
  validates :external_id, uniqueness: { scope: :channel }
  validates :status, inclusion: { in: STATUSES }
  validates :routed_by, inclusion: { in: ROUTED_BY }, allow_nil: true
  validates :soul_slug, presence: true, unless: :unrouted?
  validates :attempts, numericality: { greater_than_or_equal_to: 0 }
  validates :reply_status, inclusion: { in: REPLY_STATUSES }, allow_nil: true

  scope :newest_first, -> { order(id: :desc) }
  scope :for_soul, ->(soul) { where(soul_slug: soul) }
  scope :with_status, ->(status) { where(status: status) }
  scope :on_channel, ->(channel) { where(channel: channel) }

  # Messages a worker for `soul` may take now: received, or claimed under a lapsed
  # lease with attempts left, AND the oldest open message in its thread.
  #
  # The thread rule is what keeps a conversation ordered, and it is written as
  # "no OLDER open message in this thread" rather than "no LIVE claim in this
  # thread" on purpose. Under FOR UPDATE SKIP LOCKED a racer skips the row its
  # rival has locked but not yet committed, and would then see that row still
  # `received`, find no live claim, and take the NEXT message in the same thread.
  # "No older open message" refuses that, because the locked row is still older
  # and still open. It also yields at most one active claim per thread for free.
  #
  # The one exception is a fan's SIBLINGS (FAN_KEY): rows stored from the same
  # Slack message for different souls never wait on each other, so "Everyone, …"
  # is answered by up to the dispatcher's cap at once rather than in series
  # (twelve answers one after another would trip the floor alert's 10-minute
  # wait). A later message in the thread still waits for every older open
  # sibling, so the conversation stays ordered.
  #
  # The same rule holds per PERSON per soul (AgentMessages::MemoryBundle): a
  # person's second message to a soul waits for their first to be answered, on
  # any channel and even when the two are not a reply chain, so the second
  # answer's context always carries the first exchange. A row with no person (no
  # author_ref) is not held back by this rule.
  #
  # `soul` is one slug or a list (bin/dispatcher serves every routed soul in one
  # claim); across souls the oldest message still goes first.
  #
  # THE OWNER-ONLY GUARD (AgentMessages::Answerers) is enforced here, on the
  # server, not only at ingest: a row is claimable only when its person's role is
  # one config/agent_answerers.yml answers (owner only today), an admin released
  # its hold (hold_released_at), or one of the file's two exceptions holds: a
  # /build row for the intake soul, or an app owner's row on their own app's
  # CTO thread (Answerers#app_owner_thread?, its SQL twin in sql_guard).
  # A row with no person is never claimable. A row that fails the guard is not
  # "open" for the two wait rules either, so a stranger's message that is somehow
  # `received` cannot hold a thread back forever; `held` rows are never open.
  def self.claimable(soul:, now: Time.current, channel: nil, answerers: AgentMessages::Answerers.current)
    answerable = answerers.sql_guard
    scope = where(soul_slug: soul)
            .where("agent_messages.status = 'received' OR " \
                   "(agent_messages.status = 'claimed' AND agent_messages.lease_expires_at < :now " \
                   "AND agent_messages.attempts < :cap)", now: now, cap: MAX_ATTEMPTS)
            .where(answerable.call("agent_messages"))
            .where(<<~SQL.squish)
              NOT EXISTS (SELECT 1 FROM agent_messages older
                          WHERE older.thread_key = agent_messages.thread_key
                            AND older.id < agent_messages.id
                            AND older.status IN ('received', 'claimed')
                            AND (older.envelope->>'fan' IS NULL
                                 OR older.envelope->>'fan' IS DISTINCT FROM agent_messages.envelope->>'fan')
                            AND #{answerable.call('older')})
            SQL
            .where(<<~SQL.squish)
              (agent_messages.person_id IS NULL OR NOT EXISTS (
                SELECT 1 FROM agent_messages earlier
                WHERE earlier.soul_slug = agent_messages.soul_slug
                  AND earlier.person_id = agent_messages.person_id
                  AND earlier.id < agent_messages.id
                  AND earlier.status IN ('received', 'claimed')
                  AND #{answerable.call('earlier')}))
            SQL
    scope = scope.where(channel: channel) if channel.present?
    scope.order(:id)
  end

  # THE ATOMIC CLAIM: at most one message per call, never one another worker holds.
  #
  # One transaction: dead-letter the exhausted leases, then select the oldest
  # claimable row FOR UPDATE SKIP LOCKED and stamp the lease. Two workers calling
  # at once never block each other and never get the same row; the loser of a
  # race gets nothing (an empty claim is a normal answer, the caller idles).
  def self.claim!(soul:, worker:, now: Time.current, channel: nil, actor: nil)
    worker = worker.to_s.strip
    soul = Array(soul).map { |s| s.to_s.strip }.reject(&:empty?).uniq
    raise Refused.new("worker is required", code: "WORKER_REQUIRED") if worker.empty?
    raise Refused.new("soul is required", code: "SOUL_REQUIRED") if soul.empty?

    soul = soul.first if soul.one?

    capped = []
    result = transaction do
      dead_letter_exhausted!(now: now)
      message = nil
      gate = nil
      # THE USAGE GATE (AgentUsage.gate, docs/agents/system/agent-usage.md),
      # before a run starts: a client or public message whose app is at its
      # monthly allowance is answered here, in code, with the cap reply, and
      # the next candidate is tried. Owner and team are never capped.
      # Each app's meter is read once per claim, however many of its
      # candidates the loop meets.
      meters = {}
      MAX_CAP_SKIPS.times do
        candidate = claimable(soul: soul, now: now, channel: channel).lock("FOR UPDATE SKIP LOCKED").first
        break unless candidate

        gate = AgentUsage.gate(candidate, now: now, meters: meters)
        unless gate.stop?
          message = candidate
          break
        end
        candidate.usage_capped!(gate.meter, now: now)
        capped << candidate.id
      end
      next ClaimResult.new(message: nil, reason: "nothing_waiting") unless message

      reclaim = message.status == "claimed"
      prior = message.claimed_by
      message.update!(status: "claimed", claimed_by: worker, claimed_at: now,
                      lease_expires_at: now + LEASE, attempts: message.attempts + 1)
      if reclaim
        message.record!("lease_expired", actor: prior, detail: { "reclaimed_by" => worker })
      end
      message.record!("claimed", actor: actor || message.soul_slug,
                                 detail: { "worker" => worker, "attempt" => message.attempts,
                                           "lease_expires_at" => message.lease_expires_at.iso8601 })
      if gate&.warn?
        message.record!("usage_warned", actor: "system",
                                        detail: { "percent" => gate.meter.percent, "app" => gate.meter.app_slug,
                                                  "attempt" => message.attempts })
      end
      ClaimResult.new(message: message, reason: "claimed")
    end
    capped.each { |id| AgentMessageReplyJob.perform_later(id) }
    result
  end

  # Answered in code at the usage cap (AgentUsage.cap_reply): completed with no
  # run, a `usage_capped` event, the reply queued by the caller after commit.
  # run_meta carries no tokens, only the audience and the cap mark, so the
  # rollup neither meters nor counts it as an answered message.
  def usage_capped!(meter, now: Time.current)
    update!(status: "completed", completed_at: now, claimed_by: nil, claimed_at: nil, lease_expires_at: nil,
            response_text: AgentUsage.cap_reply(meter, audience: usage_audience), action_summary: "usage cap",
            reply_nonce: reply_nonce.presence || "agentmsg-#{id}", reply_status: "queued",
            run_meta: { "audience" => usage_audience, "usage_capped" => true })
    record!("usage_capped", actor: "system",
                            detail: { "app" => meter.app_slug, "used" => meter.used, "allowance" => meter.allowance,
                                      "suggestion" => meter.suggestion&.as_json }.compact)
  end

  # Answered in code, before any claim: `text` is the whole reply and no model
  # runs (AgentMessages::FirstNameAsk). Queued for AgentMessageReplyJob, as the
  # cap reply is. `meta` joins the run summary; it carries no tokens.
  def code_answered!(text, summary:, meta: {}, now: Time.current, actor: "web-chat")
    update!(status: "completed", completed_at: now, claimed_by: nil, claimed_at: nil, lease_expires_at: nil,
            response_text: text, action_summary: summary,
            reply_nonce: reply_nonce.presence || "agentmsg-#{id}", reply_status: "queued",
            run_meta: { "audience" => usage_audience, "code_reply" => true }.merge(meta))
    record!("completed", actor: actor, detail: { "via" => "code_reply", "summary" => summary })
  end

  # Completed by the holder with a reply CODE wrote (AgentMessages::FormFlow):
  # the worker's run produced a proposal, the board checked it, and `response_text`
  # is the board's own words. So nothing here reads the text for a notes or a
  # proposal section, as #complete! does for a model's answer: a label from an
  # uploaded form can never open one. The run's usage is stamped as for any run.
  # HOLDER-ONLY. Returns :completed or :already_completed; the caller queues the reply.
  def code_completed!(worker:, response_text:, action_summary:, actor: nil, run: {}, meta: {}, now: Time.current)
    worker = worker.to_s.strip
    raise Refused.new("response_text is required", code: "RESPONSE_REQUIRED") if response_text.to_s.strip.empty?

    self.class.transaction do
      lock!
      next :already_completed if status == "completed" && claimed_by == worker
      unless status == "claimed" && claimed_by == worker && worker.present?
        raise Refused.new(holder_refusal("complete"), code: "NOT_HOLDER")
      end

      record = usage_stamped(self.class.run_record(run.to_h.except(:reasoning, "reasoning")))
      record[:run_meta] = record[:run_meta].merge("code_reply" => true).merge(meta)
      update!(status: "completed", completed_at: now, lease_expires_at: nil,
              response_text: response_text.to_s, action_summary: action_summary.presence,
              reply_nonce: reply_nonce.presence || "agentmsg-#{id}", reply_status: "queued", **record)
      record!("completed", actor: actor || soul_slug,
                           detail: { "worker" => worker, "via" => "code_reply", "action_summary" => action_summary.presence }.compact)
      :completed
    end
  end

  # The notice a warned answer ends with, when its current claim was warned.
  # Never on an answer to the public: the meter is the owner's.
  def usage_warning_line(now: Time.current)
    return nil if AgentUsage::PUBLIC_AUDIENCES.include?(usage_audience)

    warned = events.reorder(id: :desc).find_by(kind: "usage_warned")
    return nil unless warned && warned.detail["attempt"].to_i == attempts

    gate = AgentUsage.gate(self, now: now)
    gate.meter && !gate.meter.unlimited? ? AgentUsage.warn_line(gate.meter) : nil
  end

  # An admin's explicit act (the Release button on /admin/agent_messages/:id,
  # `bin/rails agent_people:release MESSAGE=<id>`): a held message becomes
  # `received`, and its hold_released_at lets the claim guard pass it, so it is
  # answered like any other. Only this message: the sender's next one is held
  # again unless their role is answered (agent_people:role, config/agent_answerers.yml).
  def release_hold!(actor:, now: Time.current)
    actor = actor.to_s.strip
    raise Refused.new("actor is required", code: "ACTOR_REQUIRED") if actor.empty?

    self.class.transaction do
      lock!
      unless status == "held"
        raise Refused.new("message #{id} is #{status}; only a held message can be released", code: "NOT_HELD")
      end
      # A Slack or Teams row for a recognized-only soul (<medium>.recognized) has no dispatcher:
      # released, it would sit `received` forever and hold its whole thread back.
      if channel == "slack" && !AgentMessages::SlackRoutes.current.answers?(soul_slug)
        raise Refused.new("#{soul_slug} cannot answer on Slack yet (config/agent_routes.yml slack.recognized)",
                          code: "SOUL_UNSERVED")
      end
      if channel == "teams" && !AgentMessages::TeamsRoutes.current.answers?(soul_slug)
        raise Refused.new("#{soul_slug} cannot answer on Teams yet (config/agent_routes.yml teams.recognized)",
                          code: "SOUL_UNSERVED")
      end

      update!(status: "received", hold_released_at: now, hold_released_by: actor[0, 100])
      record!("hold_released", actor: actor, detail: { "person_id" => person_id }.compact)
    end
    self
  end

  # Claimed rows whose lease lapsed on their last attempt are done being retried.
  # Called inside claim!'s transaction: the rows are locked SKIP LOCKED before the
  # UPDATE, so two concurrent sweeps dead-letter (and record) each row once.
  def self.dead_letter_exhausted!(now: Time.current)
    ids = where(status: "claimed").where("lease_expires_at < ?", now).where("attempts >= ?", MAX_ATTEMPTS)
          .lock("FOR UPDATE SKIP LOCKED").pluck(:id)
    return ids if ids.empty?

    where(id: ids).update_all(status: "dead", updated_at: now)
    ids.each do |id|
      AgentMessageEvent.create!(agent_message_id: id, kind: "dead_lettered", actor: "system",
                                detail: { "reason" => "lease lapsed on attempt #{MAX_ATTEMPTS} of #{MAX_ATTEMPTS}" },
                                created_at: now)
    end
    ids
  end

  # Record the worker's answer and queue the reply. Guarded by state: only the
  # worker holding the claim completes it, and a second complete by that worker
  # is a no-op that queues nothing, so the reply is posted once however often a
  # worker retries the call. Returns :completed or :already_completed.
  #
  # `run` carries what the answering Claude run reported (claude_session_id,
  # claude_cwd, reasoning, run_meta), stored for /admin/agent_messages/:id and
  # bin/agent-inbox show; RUN_LIMITS caps each field, so a worker cannot flood the row.
  #
  # `notes` are the facts the run returned about the sender (the worker split them
  # off the reply). They are filed under THIS message's person and nobody else's
  # (AgentPersonNote.record_from! validates, dedupes and caps them), and only on
  # the completing call, never on a repeat.
  #
  # The posted reply never carries a notes section: response_text is cut again
  # here with the worker's own pattern (AgentMailbox::NoteBlock), so a worker
  # that failed to split it (an older dispatcher, a mangled delimiter) cannot
  # post the facts. When the worker sent no notes, the facts the board found in
  # that section are the ones recorded.
  #
  # A PROPOSAL section is cut the same way (AgentMailbox::ProposalBlock, the
  # same loose pattern and fixtures), whether or not the worker split it. The
  # worker's parsed `proposal` wins; else the one the board found. It is then
  # VALIDATED here (AgentProposal.record_from!): accepted, it is stored and the
  # reply gains the confirm line; refused, it is an event and the reply is
  # posted without it. The block itself never posts. On a /build thread the
  # block is an intake card instead (BuildIntake::Card.record_from!).
  def complete!(worker:, response_text:, action_summary: nil, actor: nil, now: Time.current, run: {}, notes: nil,
                proposal: nil)
    worker = worker.to_s.strip
    response_text, found, found_proposal = AgentMailbox::ProposalBlock.split(response_text)
    notes = found if Array(notes).empty?
    proposal = found_proposal unless proposal.is_a?(Hash)
    raise Refused.new("response_text is required", code: "RESPONSE_REQUIRED") if response_text.to_s.strip.empty?

    outcome = self.class.transaction do
      lock!
      if status == "completed" && claimed_by == worker
        next :already_completed
      end
      unless status == "claimed" && claimed_by == worker && worker.present?
        raise Refused.new(holder_refusal("complete"), code: "NOT_HOLDER")
      end

      update!(status: "completed", completed_at: now, lease_expires_at: nil,
              response_text: response_text.to_s, action_summary: action_summary.presence,
              reply_nonce: reply_nonce.presence || "agentmsg-#{id}", reply_status: "queued",
              **usage_stamped(self.class.run_record(run)))
      stored = Array(notes).any? ? AgentPersonNote.record_from!(self, notes, now: now) : []
      # A /build thread takes intake cards only (BuildIntake::Card): checked and
      # stored on this row for the chat to render, never an AgentProposal.
      if BuildIntake.thread?(thread_key)
        BuildIntake::Card.record_from!(self, proposal)
      # Alex's upgrade proposal (AgentProposals::Upgrade): checked and stored for
      # the owner's approval, never a catalog item and never confirmed in the thread.
      elsif AgentProposals::Upgrade.proposal?(proposal)
        if (offered = AgentProposals::Upgrade.record_from!(self, proposal, now: now))
          update!(response_text: "#{self.response_text}\n\n#{AgentProposals::Upgrade.sent_line(offered)}")
        end
      elsif (offered = AgentProposal.record_from!(self, proposal, now: now))
        update!(response_text: "#{self.response_text}\n\n#{offered.confirm_text}")
      end
      if (warning = usage_warning_line(now: now))
        update!(response_text: "#{self.response_text}\n\n#{warning}")
      end
      record!("completed", actor: actor || soul_slug,
                           detail: { "worker" => worker, "action_summary" => action_summary.presence,
                                     "notes" => (stored.size if stored.any?) }.compact)
      :completed
    end
    AgentMessageReplyJob.perform_later(id) if outcome == :completed
    outcome
  end

  # A worker gives the message back: it returns to `received` for the next claim.
  # The attempt it used still counts toward MAX_ATTEMPTS: a give-back on the last
  # attempt dead-letters, since `received` rows are claimable at any attempt count.
  # A `code` in REFUND_CODES (usage_limit) is the exception: the attempt is handed
  # back and the message does not dead-letter on that release, up to MAX_REFUNDS
  # refunds per message. Past the cap the release spends the attempt as usual.
  def release!(worker:, reason: nil, code: nil, actor: nil, now: Time.current)
    worker = worker.to_s.strip
    code = code.to_s.strip.presence
    if code && !REFUND_CODES.include?(code)
      raise Refused.new("unknown release code #{code.inspect} (known: #{REFUND_CODES.join(', ')})", code: "UNKNOWN_CODE")
    end

    self.class.transaction do
      lock!
      unless status == "claimed" && claimed_by == worker && worker.present?
        raise Refused.new(holder_refusal("release"), code: "NOT_HOLDER")
      end

      capped = code.present? && usage_refunds >= MAX_REFUNDS
      refund = code.present? && !capped
      exhausted = !refund && attempts >= MAX_ATTEMPTS
      update!(status: exhausted ? "dead" : "received", claimed_by: nil, claimed_at: nil, lease_expires_at: nil,
              attempts: refund ? [ attempts - 1, 0 ].max : attempts,
              usage_refunds: refund ? usage_refunds + 1 : usage_refunds)
      detail = { "worker" => worker, "reason" => reason.presence, "code" => code,
                 "attempt_refunded" => (refund || nil),
                 "refund_cap_reached" => (capped || nil) }.compact
      record!("released", actor: actor || soul_slug, detail: detail)
      if exhausted
        record!("dead_lettered", actor: "system",
                                 detail: { "reason" => "given back on attempt #{attempts} of #{MAX_ATTEMPTS}" })
      end
    end
    self
  end

  # The holder extends its lease by LEASE from now. Refused (NOT_HOLDER, 409) to
  # anyone else, and to a holder whose lapsed lease another worker has since
  # taken (claimed_by is then the new worker). A holder whose lease lapsed but
  # was not taken may renew: the message is still its own.
  #
  # One `lease_renewed` event per claim, updated in place on each later renewal
  # (renewals, last lease_expires_at), so a long run does not flood the timeline.
  def renew!(worker:, actor: nil, now: Time.current)
    worker = worker.to_s.strip
    self.class.transaction do
      lock!
      unless status == "claimed" && claimed_by == worker && worker.present?
        raise Refused.new(holder_refusal("renew"), code: "NOT_HOLDER")
      end

      update!(lease_expires_at: now + LEASE)
      last = events.reorder(id: :desc).first
      if last&.kind == "lease_renewed" && last.detail["worker"] == worker
        last.update!(detail: last.detail.merge("renewals" => last.detail["renewals"].to_i + 1,
                                               "lease_expires_at" => lease_expires_at.iso8601))
      else
        record!("lease_renewed", actor: actor || soul_slug,
                                 detail: { "worker" => worker, "renewals" => 1, "lease_expires_at" => lease_expires_at.iso8601 })
      end
    end
    self
  end

  # The notes section's marker, as the prompt asks for it. Where a section
  # starts is AgentMailbox::NoteBlock's one loose pattern, shared with the worker.
  NOTES_DELIMITER = AgentMailbox::NoteBlock::DELIMITER

  # `text` without its notes section (NoteBlock.split: the first loose
  # delimiter, or a headed JSON tail), stripped.
  def self.without_notes(text) = AgentMailbox::NoteBlock.reply(text)

  # `text` without its notes AND proposal sections: what may be posted.
  def self.without_blocks(text) = AgentMailbox::ProposalBlock.reply(text)

  # complete!'s run report, cut to RUN_LIMITS and RUN_META_KEYS (scalars only).
  def self.run_record(run)
    run = (run || {}).to_h.transform_keys(&:to_sym)
    record = RUN_LIMITS.to_h { |key, cap| [ key, run[key].to_s.strip.presence&.slice(0, cap) ] }
    meta = (run[:run_meta] || {}).to_h.transform_keys(&:to_s).slice(*RUN_META_KEYS)
    record[:run_meta] = meta.select { |k, v| RUN_META_NUMERIC.include?(k) ? numeric?(v) : (v.is_a?(String) || v.is_a?(Numeric)) }
                            .transform_values { |v| v.is_a?(String) ? v[0, 200] : v }
    record
  end

  # A finite, non-negative number: what the usage rollup may sum.
  def self.numeric?(value) = value.is_a?(Numeric) && value.to_f.finite? && !value.negative?

  # The audience the usage meter files this answer under: the sender's role as
  # the board knows it now (AgentPerson#role), public for a row with no person.
  # On an app owner's own CTO thread (AgentMessages::Answerers#app_owner_thread?)
  # a public or client person is that app's client: metered against its allowance.
  def usage_audience
    return "client" if AgentMessages::Answerers.current.app_owner_thread?(self)

    person&.role.presence || "public"
  end

  # The ready line that reopens this answer's Claude session, or nil.
  def resume_command
    return nil if claude_session_id.blank? || !claude_session_id.match?(/\A[\w-]+\z/)

    cwd = claude_cwd.presence || "~/.agents/mailbox/#{soul_slug}"
    "cd #{Shellwords.escape(cwd).sub(/\A\\~/, '~')} && claude --resume #{claude_session_id}"
  end

  def record!(kind, actor: nil, detail: {})
    events.create!(kind: kind, actor: actor, detail: detail, created_at: Time.current)
  end

  # Why the bot must NOT show typing for this message now, or nil when it may.
  # Typing is a promise that an answer is coming, so it is shown only for a
  # Discord or web-chat message (TYPING_CHANNELS) `worker` holds the claim on (a claim is taken only for a
  # message the board will answer) whose sender is still answered
  # (AgentMessages::Answerers, or a hold an admin released), and only within
  # TYPING_CAP of the claim. "not_holder" is the caller's error; the rest are
  # quiet skips.
  def typing_refusal(worker:, now: Time.current, answerers: AgentMessages::Answerers.current)
    worker = worker.to_s.strip
    return "not_holder" unless status == "claimed" && worker.present? && claimed_by == worker
    return "not_typing_channel" unless TYPING_CHANNELS.include?(channel) && channel_ref.present?
    return "not_answered" unless hold_released_at.present? || answerers.allowed?(person, message: self)
    return "capped" if claimed_at.nil? || now - claimed_at > TYPING_CAP

    nil
  end

  # A pending /build turn's phase as the last pulse left it (WebChat.broadcast_typing
  # records it, since that page polls instead of listening), or nil before any.
  def typing_phase
    value = run_meta.is_a?(Hash) ? run_meta["typing_phase"] : nil
    TYPING_PHASES.include?(value) ? value : nil
  end

  def email? = channel == "email"
  def web? = channel == "web"

  def unrouted? = status == "unrouted"
  def held? = status == "held"
  def claimed? = status == "claimed"

  def lease_live?(now: Time.current)
    claimed? && lease_expires_at.present? && lease_expires_at > now
  end

  # The Discord link to a message this row names (its own, or the reply).
  def discord_url(message_id = external_id)
    return nil unless channel == "discord" && guild_id.present? && message_id.present?

    "https://discord.com/channels/#{guild_id}/#{channel_ref}/#{message_id}"
  end

  # A link to this row's message on its medium (Discord or Slack), or nil.
  def message_url(message_id = external_id)
    return discord_url(message_id) if channel == "discord"
    return Media.adapter("slack").message_url(self, message_id) if channel == "slack"

    nil
  end

  def reply_url = reply_external_id.present? ? message_url(reply_external_id) : nil

  # The JSON the API and bin/agent-inbox read.
  def as_api_json(events: false)
    data = slice(:id, :channel, :external_id, :guild_id, :channel_ref, :thread_key, :author_ref, :author_name,
                 :content, :mentions, :soul_slug, :routed_by, :status, :claimed_by, :claimed_at,
                 :lease_expires_at, :attempts, :usage_refunds, :response_text, :action_summary, :reply_external_id, :reply_status,
                 :reply_posted_at, :completed_at, :sent_at, :hold_released_at, :hold_released_by,
                 :created_at, :updated_at,
                 :claude_session_id, :claude_cwd, :reasoning, :run_meta, :envelope).as_json
    data["resume_command"] = resume_command
    data["url"] = message_url
    data["reply_url"] = reply_url
    data["person_id"] = person_id
    if events
      data["events"] = self.events.map(&:as_api_json)
      data["person"] = person&.as_api_json
    end
    data
  end

  # The platform a person speaks on here (an AgentPersonIdentity's): the channel.
  def platform = channel

  private

  def resolve_person
    return if person_id.present? || author_ref.blank?

    self.person = AgentPerson.resolve!(platform: platform, external_id: author_ref, display_name: author_name)
  end

  # The run record with the board's own audience stamp on its run_meta.
  def usage_stamped(record)
    record.merge(run_meta: record[:run_meta].merge("audience" => usage_audience))
  end

  def holder_refusal(verb)
    holder = claimed_by.present? ? "held by #{claimed_by}" : "not claimed"
    "message #{id} is #{status} (#{holder}); only the worker holding the claim may #{verb} it"
  end
end

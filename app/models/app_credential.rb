# A satellite app's own bearer credential to a hub API: today the agent chat
# (Api::V1::AgentChatsController; docs/agents/system/agent-message-loop.md,
# "Satellite chat"), the read-only QuickBooks window
# (Api::V1::QuickbooksReadsController) and the invoice endpoint beside it
# (Api::V1::QuickbooksInvoicesController). It names an APP, never a user or a soul:
# what the app may reach is config/agent_routes.yml's `web: apps:` allow-list for
# agent-chat, config/quickbooks_reads.yml for qbo-read, config/quickbooks_writes.yml for
# qbo-invoice. A credential works for its one purpose only.
#
# THE SECRET IS NEVER STORED. issue! returns it once, with the row; the row keeps
# its SHA-256 digest. A secret is 256 random bits, so the digest is looked up by
# index and compared in constant time. Minting again for the same app and purpose
# revokes the live one (one credential per app per purpose), so a rotation is
# mint, file, set the app's config, done.
class AppCredential < ApplicationRecord
  # agent-chat: Api::V1::AgentChatsController. qbo-read: Api::V1::QuickbooksReadsController,
  # a satellite's read-only window on the hub's QuickBooks companies (config/quickbooks_reads.yml).
  # qbo-invoice: Api::V1::QuickbooksInvoicesController, which creates an invoice and never sends one (config/quickbooks_writes.yml).
  PURPOSES = %w[agent-chat qbo-read qbo-invoice].freeze
  # The prefix every secret carries, so a leaked one is recognisable in a scan.
  PREFIX = { "agent-chat" => "hubchat_", "qbo-read" => "hubqbo_", "qbo-invoice" => "hubqbi_" }.freeze
  # The config var the app keeps its secret in, by purpose (app_credentials:mint names it).
  ENV_NAME = { "agent-chat" => "AGENT_CHAT_TOKEN", "qbo-read" => "HUB_QBO_TOKEN", "qbo-invoice" => "HUB_QBO_INVOICE_TOKEN" }.freeze
  SLUG = /\A[a-z0-9][a-z0-9-]{0,62}\z/
  # last_used_at is written at most this often, so a polling app is not a write
  # per poll.
  TOUCH_EVERY = 5.minutes

  validates :app_slug, format: { with: SLUG }
  validates :purpose, inclusion: { in: PURPOSES }
  validates :token_digest, presence: true, uniqueness: true

  scope :live, -> { where(revoked_at: nil) }

  def self.digest(secret) = Digest::SHA256.hexdigest(secret.to_s)

  # [row, secret]: the secret is in no row and no log; hand it to the operator once.
  def self.issue!(app_slug:, purpose:, label: nil, issued_by: nil, now: Time.current)
    secret = "#{PREFIX.fetch(purpose.to_s)}#{SecureRandom.urlsafe_base64(32)}"
    row = transaction do
      live.where(app_slug: app_slug.to_s, purpose: purpose.to_s).find_each { |old| old.revoke!(by: issued_by || "rotation", now: now) }
      create!(app_slug: app_slug.to_s, purpose: purpose.to_s, token_digest: digest(secret), label: label.presence,
              issued_by: issued_by.presence)
    end
    [ row, secret ]
  end

  # The live credential `secret` names for `purpose`, or nil.
  def self.authenticate(secret, purpose:, now: Time.current)
    secret = secret.to_s
    return nil if secret.empty? || secret.length > 200

    wanted = digest(secret)
    row = live.find_by(purpose: purpose.to_s, token_digest: wanted)
    return nil unless row && ActiveSupport::SecurityUtils.secure_compare(row.token_digest, wanted)

    row.touch_used!(now)
    row
  end

  def revoke!(by: nil, now: Time.current)
    update!(revoked_at: now, revoked_by: by.presence)
  end

  def revoked? = revoked_at.present?

  def touch_used!(now = Time.current)
    return if last_used_at && last_used_at > now - TOUCH_EVERY

    update_column(:last_used_at, now)
  end
end

# One soul's root key for tooling sessions (docs/agents/agents/steffon/sops/tool-root-key.md).
# The key itself lives in the soul's 1Password silo; this row holds its SHA-256
# digest and nothing else. A root key reaches one door, the mint
# (POST /api/v1/tool_sessions), and mints sessions only for the tools
# config/tools.yml registers under its soul.
#
# A soul has one live key. Rotating revokes the old key and every live session it
# minted, in one transaction, then records the new digest.
class ToolRootKey < ApplicationRecord
  DIGEST = /\A\h{64}\z/

  has_many :agent_sessions, dependent: :nullify

  validates :key_digest, presence: true, uniqueness: true, format: { with: DIGEST, message: "is not a SHA-256 hex digest" }
  validate :soul_owns_a_tool

  before_validation { self.soul = Task.canonical_soul(soul) if soul.present? }

  scope :live, -> { where(revoked_at: nil) }

  class Exists < StandardError; end

  def self.digest(key) = Digest::SHA256.hexdigest(key.to_s)

  # The live key a presented bearer names, or nil.
  def self.authenticate(key)
    key.to_s.strip.empty? ? nil : live.find_by(key_digest: digest(key.to_s.strip))
  end

  def self.live_for(soul) = live.where(soul: Task.canonical_soul(soul)).order(:created_at).last

  # The first key of a soul. A soul that already holds a live key rotates instead.
  def self.register!(soul:, digest:)
    transaction do
      raise Exists, "#{Task.canonical_soul(soul)} already holds a live root key; rotate it" if live_for(soul)

      create!(soul: soul, key_digest: digest.to_s.downcase)
    end
  end

  # Replace a soul's key: revoke each live one with the sessions it minted, then
  # record the new digest. Returns [the new key, the count of sessions revoked].
  def self.rotate!(soul:, digest:, by: "rotation")
    transaction do
      fresh = new(soul: soul, key_digest: digest.to_s.downcase)
      fresh.validate!
      ended = live.where(soul: fresh.soul).sum { |key| key.revoke!(by: by, rotated: true) }
      fresh.save!
      [ fresh, ended ]
    end
  end

  def revoked? = revoked_at.present?

  # Ends the key and every live session it minted. Returns the count of sessions.
  def revoke!(by:, rotated: false)
    return 0 if revoked?

    now = Time.current
    transaction do
      update_columns(revoked_at: now, revoked_by: by.to_s.presence, rotated_at: (now if rotated), updated_at: now)
      AgentSession.unrevoked.where(tool_root_key_id: id)
                  .update_all(revoked_at: now, revoked_by: "root key #{rotated ? "rotated" : "revoked"}", updated_at: now)
    end
  end

  # What the API and the script show; the digest is not the key.
  def summary
    { "soul" => soul, "digest" => key_digest, "created_at" => created_at&.iso8601,
      "rotated_at" => rotated_at&.iso8601, "revoked_at" => revoked_at&.iso8601 }
  end

  private

  def soul_owns_a_tool
    if !Task.soul?(soul)
      errors.add(:soul, "#{soul.inspect} is not a soul in config/souls.yml")
    elsif ToolRegistry.souls.exclude?(soul)
      errors.add(:soul, "#{soul} owns no tool in config/tools.yml")
    end
  end
end

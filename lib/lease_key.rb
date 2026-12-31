# The secret that proves a lease is the caller's: minted when the lease is taken,
# answered once, and kept only as a SHA-256. A worker's name is caller-asserted
# and two processes may share one, so the name alone proves nothing. Used by
# AgentDomainSession (the lease key) and WorkItem (the claim token).
module LeaseKey
  module_function

  def mint = SecureRandom.urlsafe_base64(32)
  def digest(key) = Digest::SHA256.hexdigest(key.to_s)

  # A blank digest (never taken, or given up) matches nothing.
  def match?(kept, key)
    return false if kept.blank? || key.to_s.empty?

    ActiveSupport::SecurityUtils.secure_compare(kept, digest(key))
  end
end

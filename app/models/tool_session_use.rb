# One check of a tooling session: an app asked the hub whether a token is good
# (POST /api/v1/tool_sessions/verify). `outcome` is "active" or the refusal code.
# A token that names no tooling session writes no row (the controller logs a
# line), so the slug is set on every row the check writes. Never the token.
class ToolSessionUse < ApplicationRecord
  ACTIVE = "active".freeze
  LIMIT = 200

  belongs_to :agent_session, foreign_key: :agent_session_slug, primary_key: :slug, optional: true

  validates :outcome, presence: true

  before_validation do
    self.app = app.to_s.first(LIMIT).presence
    self.endpoint = endpoint.to_s.first(LIMIT).presence
    self.created_at ||= Time.current
  end
end

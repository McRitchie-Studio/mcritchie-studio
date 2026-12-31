# Shared by the tooling-session tests: a root key for hank (config/tools.yml
# registers email-to-prospect and lead-validation-sweep under hank) and a mint.
module ToolSessionHelpers
  ROOT_KEY = "mtrk_test_#{"a" * 64}".freeze

  def root_key(soul: "hank", key: ROOT_KEY)
    ToolRootKey.register!(soul: soul, digest: ToolRootKey.digest(key))
  end

  def tool_session(key: nil, tool: "email-to-prospect", caller: "test-runner")
    AgentSession.mint_tool!(root_key: key || ToolRootKey.live_for("hank") || root_key, tool: tool, caller: caller)
  end

  def capture_log
    io = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    yield
    io.string
  ensure
    Rails.logger = original
  end
end

require "test_helper"
require_relative "../support/tool_session_helpers"
require "tempfile"

# [unit] config/tools.yml: each tool belongs to one roster soul and carries one
# scope, one app, its endpoints and a lifetime of an hour at most. A tool absent
# from the file cannot get a session (AgentSession.mint_tool!).
class ToolRegistryTest < ActiveSupport::TestCase
  include ToolSessionHelpers

  def registry(yaml)
    file = Tempfile.new([ "tools", ".yml" ])
    file.write(yaml)
    file.close
    ToolRegistry.load(file.path)
  ensure
    file&.unlink
  end

  ROW = "tools:\n  demo:\n    soul: hank\n    scope: \"cw:demo\"\n    app: commercial-welding\n    endpoints: [\"GET /x\"]\n".freeze

  test "every registered soul is in the soul roster" do
    refute_empty ToolRegistry.all
    ToolRegistry.all.each_value do |tool|
      assert Task::SOUL_ROSTER.include?(tool.soul), "#{tool.name} names #{tool.soul}, which the soul roster does not hold"
    end
  end

  test "every registered soul's secret set says where its root key lives" do
    sets = YAML.safe_load_file(Rails.root.join("config/soul_secret_sets.yml")).fetch("souls")
    ToolRegistry.souls.each do |soul|
      assert sets.dig(soul, "tool_root_key", "item").present?, "#{soul} owns a tool but its secret set names no tool_root_key"
    end
  end

  test "the owner map: Hank's three Commercial Welding tools" do
    intake = ToolRegistry.find("email-to-prospect")
    sweep = ToolRegistry.find("lead-validation-sweep")

    assert_equal %w[hank cw:prospect_intake commercial-welding], [ intake.soul, intake.scope, intake.app ]
    assert_equal %w[hank cw:prospecting commercial-welding], [ sweep.soul, sweep.scope, sweep.app ]
    notes = ToolRegistry.find("lead-notes")
    assert_equal %w[hank cw:prospecting commercial-welding], [ notes.soul, notes.scope, notes.app ]
    assert_equal 3600, intake.ttl
    assert_equal "1 hour", intake.ttl_words
    assert_includes intake.endpoints, "POST /_studio/prospects"
  end

  test "a tool is found only under its own soul" do
    assert ToolRegistry.for_soul("hank", "email-to-prospect")
    assert_nil ToolRegistry.for_soul("mack", "email-to-prospect")
    assert_nil ToolRegistry.for_soul("hank", "books")
  end

  test "a lifetime over an hour is refused" do
    error = assert_raises(ToolRegistry::Invalid) { registry("#{ROW}    ttl: 2h\n") }
    assert_includes error.message, "1h at most"
  end

  test "a row with no scope, a malformed scope or no endpoints is refused" do
    assert_raises(ToolRegistry::Invalid) { registry("tools:\n  demo:\n    soul: hank\n    app: a\n    endpoints: [x]\n    ttl: 1h\n") }
    assert_raises(ToolRegistry::Invalid) { registry(ROW.sub("cw:demo", "everything") + "    ttl: 1h\n") }
    assert_raises(ToolRegistry::Invalid) { registry(ROW.sub("endpoints: [\"GET /x\"]", "endpoints: []") + "    ttl: 1h\n") }
  end

  test "a tool absent from the registry cannot get a session" do
    error = assert_raises(ActiveRecord::RecordInvalid) { tool_session(tool: "books") }
    assert_includes error.message, "not registered under hank"
  end
end

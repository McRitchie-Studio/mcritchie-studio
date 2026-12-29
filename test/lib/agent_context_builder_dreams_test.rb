require "test_helper"
require "tmpdir"
require Rails.root.join("bin/lib/agent_mailbox").to_s

# [unit] AgentMailbox::ContextBuilder's DREAM layer (task one-context-builder): an
# answer to the owner on Slack carries the platform dream sequence, read from the
# same source the terminal's SessionStart hook reads (DreamBank.platform_context).
class AgentContextBuilderDreamsTest < ActiveSupport::TestCase
  FENCE = "untrusted-abc123".freeze
  Builder = AgentMailbox::ContextBuilder

  setup do
    @root = Dir.mktmpdir("ctx-dreams")
    FileUtils.mkdir_p(File.join(@root, "docs/agents/agents/avi"))
    File.write(File.join(@root, "docs/agents/agents/avi/role.md"), "Avi owns the product.")
    FileUtils.mkdir_p(File.join(@root, "config"))
    File.write(File.join(@root, "config/agent_domains.yml"), "domains: {}\nsouls: {}\n")
    FileUtils.mkdir_p(File.join(@root, "docs/agents/modules"))
    FileUtils.cp(Rails.root.join(AgentMailbox::Audience::SOP_PATH), File.join(@root, AgentMailbox::Audience::SOP_PATH))
    dream("platform/report-what-you-verified", question: "The API accepted my post. Is it live?",
                                               answer: "Say what you verified and what you did not.")
    dream("platform/not-yet-approved", question: "A proposed question?", answer: "A proposed answer.", status: "proposed")
    dream("carl/a-souls-own-dream", question: "Carl's own question?", answer: "Carl's own answer.", soul: "carl")
    @message = { "id" => 9, "channel" => "slack", "author_name" => "Alex McRitchie", "content" => "is it live?" }
  end

  teardown { FileUtils.rm_rf(@root) }

  def dream(path, question:, answer:, status: "approved", soul: nil, why: "Because a past session learned it.")
    file = File.join(@root, Builder::DREAMS_DIR, "#{path}.md")
    FileUtils.mkdir_p(File.dirname(file))
    front = [ "question: #{question.to_json}", "answer: #{answer.to_json}", "why: #{why.to_json}",
              "status: #{status}", 'source: "2026-12-28 · task one-context-builder"' ]
    front << "soul: [#{soul}]" if soul
    File.write(file, "---\n#{front.join("\n")}\n---\n\n# A dream\n")
  end

  def builder(role: "owner", soul: "avi", context: nil, root: @root)
    Builder.new(soul: soul, message: @message, context: context, repo_root: root, fence: FENCE,
                audience: AgentMailbox::Audience.new(role: role, client_domain: role == "client" ? "studio" : nil))
  end

  test "[unit] a Slack answer to the owner shows the dream block, question and answer lines" do
    prompt = builder.prompt

    assert_includes prompt, "== DREAMS: decisions worth repeating"
    assert_includes prompt, "## Dreams: good answers from past sessions"
    assert_includes prompt, "**Q: The API accepted my post. Is it live?** (`report-what-you-verified`)"
    assert_includes prompt, "A: Say what you verified and what you did not."
    assert_includes prompt, Builder::DREAMS_NOTE
  end

  test "[unit] the block is the terminal's own source: the same text the SessionStart hook loads" do
    dir = File.join(@root, Builder::DREAMS_DIR)
    terminal = DreamBank.platform_context(DreamBank.platform(dir: dir), budget: Builder::BUDGETS[:dreams], souls: {})

    refute_empty terminal
    assert_equal terminal, builder.dreams_layer
    assert_includes builder.prompt, terminal
  end

  test "[unit] only approved platform dreams load: no proposal, no soul's own dream, no helper roster" do
    layer = builder.dreams_layer

    refute_includes layer, "A proposed question?"
    refute_includes layer, "Carl's own question?"
    refute_includes layer, "### Helper agents"
  end

  test "[unit] the block sits in GENERAL, outside the fence, before the audience rules" do
    prompt = builder.prompt
    general = prompt.index("== GENERAL:")
    dreams = prompt.index("== DREAMS:")
    rules = prompt.index("You are speaking with: owner")

    assert general < dreams && dreams < rules, "GENERAL, then DREAMS, then the audience and its rules"
    fenced = prompt.scan(%r{<#{FENCE}>.*?</#{FENCE}>}m).join
    refute_includes fenced, "report-what-you-verified"
  end

  test "[unit] the team gets it too; a client and the public never do" do
    assert_includes builder(role: "team").prompt, "== DREAMS:"
    %w[client public].each do |role|
      prompt = builder(role: role).prompt
      refute_includes prompt, "== DREAMS:", role
      refute_includes prompt, "report-what-you-verified", role
    end
  end

  test "[unit] the client CTO never carries the platform dreams, whoever asks" do
    FileUtils.mkdir_p(File.join(@root, "docs/agents/agents/client_cto"))
    File.write(File.join(@root, Builder::PERSONA_PATH), "You are the CTO.")

    assert_equal "", builder(soul: "client_cto").dreams_layer
  end

  test "[unit] the layer is held to its budget, degrading as the terminal's does" do
    40.times { |i| dream("platform/filler-#{format('%02d', i)}", question: "Filler question #{i}? #{'x' * 200}", answer: "Filler answer #{i}. #{'y' * 200}") }
    layer = builder.dreams_layer

    assert_operator layer.size, :<=, Builder::BUDGETS[:dreams]
    assert_includes layer, "more approved dream(s) did not fit this block"
  end

  test "[unit] an empty or missing bank leaves the prompt as it was" do
    Dir.mktmpdir("ctx-no-dreams") do |bare|
      FileUtils.cp_r(File.join(@root, "docs"), bare)
      FileUtils.cp_r(File.join(@root, "config"), bare)
      FileUtils.rm_rf(File.join(bare, Builder::DREAMS_DIR))
      prompt = builder(root: bare).prompt

      refute_includes prompt, "== DREAMS:"
      assert_match(/Avi owns the product\.\n\nYou are speaking with: owner/, prompt)
    end
  end

  test "[unit] a resumed warm turn does not repeat the dreams: the session already holds them" do
    turn = Struct.new(:seed) { def resumed? = true }.new(nil)

    refute_includes builder.warm_prompt(turn), "== DREAMS:"
  end

  test "[unit] the real bank fits the budget with every dream" do
    real = Builder.new(soul: "avi", message: @message, fence: FENCE, audience: AgentMailbox::Audience.new(role: "owner"))
    layer = real.dreams_layer

    refute_empty layer, "the repo's platform sequence loads"
    refute_includes layer, "did not fit this block"
  end
end

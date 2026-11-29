require "test_helper"
require_relative "../../bin/lib/agent_domain_registry"

# [unit] The domain registry (config/agent_domains.yml through
# AgentMailbox::DomainRegistry): the shipped file loads, each front door sees
# only its own catalog filtered by audience, and a proposal is refused unless
# it names this soul's own capability, fits the schema and may be requested.
class AgentDomainRegistryTest < ActiveSupport::TestCase
  Audience = AgentMailbox::Audience

  def setup
    @registry = AgentMailbox::DomainRegistry.load
    @owner = Audience.new(role: "owner")
    @team = Audience.new(role: "team")
    @public = Audience.new(role: "public")
  end

  def ask(name, params = {}) = { "kind" => "ask", "capability" => name, "params" => params, "summary" => "s" }

  def change(params = {})
    { "kind" => "change", "capability" => "task", "summary" => "Footer toggle",
      "params" => { "title" => "Footer Theme Toggle Added", "accept" => [ "The footer toggles light and dark" ],
                    "test" => [ "[unit] the toggle renders" ] }.merge(params) }
  end

  def test_the_shipped_registry_names_each_front_door
    assert_equal "mcritchie_studio", @registry.front_door("avi")["key"], "Avi, the studio's CTO, is its front door"
    assert_equal "Avi", @registry.reply_name("avi")
    assert_equal "turf_monster", @registry.front_door("turf_monster")["key"]
    assert_equal "owner_desk", @registry.front_door("alex")["key"], "alex fronts only the owner's own chat actions"
    assert_nil @registry.reply_name("alex"), "his replies stay unsigned"
    assert_equal "mcritchie_studio", @registry.domain_key_for("alex"), "the DOMAIN layer mapping still loads"
    assert_equal "Turf", @registry.reply_name("turf_monster")
    assert_includes @registry.shapes, "backend", "shapes come from config/feature_shapes.yml"
  end

  def test_the_catalog_is_the_souls_own_and_filtered_by_audience
    avi = @registry.catalog("avi", audience: @owner).map { |c| c["capability"] }
    turf = @registry.catalog("turf_monster", audience: @owner).map { |c| c["capability"] }
    assert_equal %w[board_status recently_shipped release_status usage task], avi
    assert_equal %w[signups_and_errors usage contests cancel_contest create_contest task], turf
    assert_equal %w[board_status magic_link_delivery mint_magic_link task],
                 @registry.catalog("alex", audience: @owner).map { |c| c["capability"] }, "the owner's chat actions"
    assert_empty @registry.catalog("alex", audience: @team), "anyone but the owner sees no alex catalog"
    assert_empty @registry.catalog("alex", audience: Audience.new(role: "client", client_domain: "mcritchie_studio"))
    assert_equal %w[board_status recently_shipped release_status usage task],
                 @registry.catalog("avi", audience: @team).map { |c| c["capability"] }
    assert_equal %w[usage task], @registry.catalog("turf_monster", audience: @team).map { |c| c["capability"] },
                 "signups, the contests read and every operation are owner-only"
    assert_empty @registry.catalog("avi", audience: @public)
    joined = @registry.catalog("avi", audience: @owner).inspect + @registry.catalog("turf_monster", audience: @owner).inspect
    refute_match(/welding/i, joined, "an internal domain is never named in a catalog")
  end

  def test_release_status_is_a_team_ask_with_no_params
    spec = @registry.ask("avi", "release_status")
    assert_equal "release_status", spec["query"]
    assert_equal "mcritchie-studio", spec["app"]
    assert_includes AgentProposals::Queries::NAMES, spec["query"], "the registry names a query the code has"
    verdict = @registry.validate(soul: "avi", audience: @team, proposal: ask("release_status"))
    assert verdict.ok?, verdict.reason
    assert_equal({}, verdict.proposal["params"])
    refute @registry.validate(soul: "avi", audience: @team, proposal: ask("release_status", "slug" => "x")).ok?,
           "no param is accepted"
    refute @registry.validate(soul: "avi", audience: Audience.new(role: "client", client_domain: "mcritchie_studio"),
                              proposal: ask("release_status")).ok?, "a client may not ask it"
    refute @registry.validate(soul: "alex", audience: @owner, proposal: ask("release_status")).ok?,
           "alex proposes only his own catalog"
  end

  def test_a_valid_ask_is_normalized_with_its_default
    verdict = @registry.validate(soul: "avi", audience: @owner, proposal: ask("recently_shipped"))
    assert verdict.ok?, verdict.reason
    assert_equal({ "days" => 7 }, verdict.proposal["params"])
    verdict = @registry.validate(soul: "avi", audience: @owner, proposal: ask("recently_shipped", "days" => "3"))
    assert_equal({ "days" => 3 }, verdict.proposal["params"])
  end

  def test_an_unknown_capability_is_refused
    verdict = @registry.validate(soul: "avi", audience: @owner, proposal: ask("drop_tables"))
    refute verdict.ok?
    assert_match(/not in mcritchie_studio's catalog/, verdict.reason)
  end

  def test_another_domains_capability_is_refused
    verdict = @registry.validate(soul: "avi", audience: @owner, proposal: ask("signups_and_errors"))
    refute verdict.ok?, "Avi cannot propose Turf's query"
    verdict = @registry.validate(soul: "turf_monster", audience: @owner, proposal: ask("board_status"))
    refute verdict.ok?, "Turf cannot propose Avi's query"
  end

  def test_an_insufficient_audience_is_refused
    verdict = @registry.validate(soul: "turf_monster", audience: @team, proposal: ask("signups_and_errors"))
    refute verdict.ok?
    assert_match(/team may not request ask signups_and_errors/, verdict.reason)
    refute @registry.validate(soul: "avi", audience: @public, proposal: change).ok?
    refute @registry.validate(soul: "avi", audience: nil, proposal: ask("board_status")).ok?, "no audience fails closed"
  end

  def test_a_client_may_request_a_change_only_in_its_own_domain
    turf_client = Audience.new(role: "client", client_domain: "turf_monster")
    assert @registry.validate(soul: "turf_monster", audience: turf_client, proposal: change).ok?
    refute @registry.validate(soul: "avi", audience: turf_client, proposal: change).ok?
    refute @registry.validate(soul: "turf_monster", audience: turf_client, proposal: ask("signups_and_errors")).ok?
  end

  def test_params_must_fit_the_schema
    refute @registry.validate(soul: "avi", audience: @owner, proposal: ask("recently_shipped", "days" => 31)).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: ask("recently_shipped", "days" => "7; DROP")).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: ask("board_status", "sql" => "x")).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: ask("board_status").merge("params" => "x")).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: change("shape" => "rocket")).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: change("accept" => [])).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: change("test" => %w[a b c d e f])).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: { "kind" => "deploy", "capability" => "x" }).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: "go").ok?
  end

  def test_a_change_takes_the_template_defaults_and_plain_text
    verdict = @registry.validate(soul: "avi", audience: @owner,
                                 proposal: change("title" => "Footer <@123> Toggle\nNow").merge("summary" => "@everyone hi"))
    assert verdict.ok?, verdict.reason
    params = verdict.proposal["params"]
    assert_equal "feature", params["kind"]
    assert_equal "backend", params["shape"]
    assert_equal "Footer Toggle Now", params["title"]
    assert_equal "hi", verdict.proposal["summary"]
  end

  def operate(name, params) = { "kind" => "operate", "capability" => name, "params" => params, "summary" => "s" }

  def test_operate_names_only_the_catalogs_operations
    refute @registry.validate(soul: "turf_monster", audience: @owner, proposal: operate("content_build", {})).ok?
    refute @registry.validate(soul: "avi", audience: @owner, proposal: operate("cancel_contest", { "contest" => "x" })).ok?,
           "Avi cannot propose Turf's operation"
    assert_equal %w[cancel_contest create_contest],
                 @registry.catalog("turf_monster", audience: @owner).select { |c| c["kind"] == "operate" }.map { |c| c["capability"] }
  end

  def test_operate_is_owner_only_to_request
    verdict = @registry.validate(soul: "turf_monster", audience: @team, proposal: operate("cancel_contest", { "contest" => "wk-8" }))
    refute verdict.ok?
    assert_match(/may not request operate cancel_contest/, verdict.reason)
  end

  def test_operate_params_are_bounded_and_defaulted
    verdict = @registry.validate(soul: "turf_monster", audience: @owner, proposal: operate("cancel_contest", { "contest" => "nfl-weeks-8-10" }))
    assert verdict.ok?, verdict.reason
    assert_equal({ "contest" => "nfl-weeks-8-10", "paid_entries" => "none" }, verdict.proposal["params"])

    { { "contest" => "x", "paid_entries" => "both" } => /paid_entries must be one of/,
      { "paid_entries" => "refund" } => /contest is required/,
      { "contest" => "x", "sql" => "DROP" } => /unknown param/ }.each do |params, reason|
      refused = @registry.validate(soul: "turf_monster", audience: @owner, proposal: operate("cancel_contest", params))
      refute refused.ok?, params.inspect
      assert_match reason, refused.reason
    end

    created = @registry.validate(soul: "turf_monster", audience: @owner, proposal: operate("create_contest", { "week" => 10, "weeks" => 3 }))
    assert created.ok?, created.reason
    assert_equal({ "week" => 10, "weeks" => 3, "season" => "regular", "contest_type" => "medium" }, created.proposal["params"])
    refute @registry.validate(soul: "turf_monster", audience: @owner, proposal: operate("create_contest", { "week" => 10, "weeks" => 4 })).ok?
    refute @registry.validate(soul: "turf_monster", audience: @owner, proposal: operate("create_contest", { "weeks" => 2 })).ok?
  end

  # [unit] task owner-chat-actions-for-alex: Alex's catalog is the owner's alone.
  def test_alex_owner_actions_are_owner_only_and_bounded
    minted = @registry.validate(soul: "alex", audience: @owner, proposal: operate("mint_magic_link", {}))
    assert minted.ok?, minted.reason
    assert_equal({ "app_host" => "mcritchie.studio" }, minted.proposal["params"])
    assert_equal "owner_desk", minted.proposal["domain"]
    refute @registry.validate(soul: "alex", audience: @owner, proposal: operate("mint_magic_link", { "app_host" => "turf.monster" })).ok?,
           "only the hub mints"
    refute @registry.validate(soul: "alex", audience: @owner, proposal: operate("mint_magic_link", { "email" => "x@y.z" })).ok?,
           "the recipient is never a param: the link goes to the owner's own address"

    delivery = @registry.validate(soul: "alex", audience: @owner, proposal: ask("magic_link_delivery", { "email" => "a@b.co" }))
    assert delivery.ok?, delivery.reason
    refute @registry.validate(soul: "alex", audience: @owner, proposal: ask("magic_link_delivery")).ok?, "email is required"
    assert @registry.validate(soul: "alex", audience: @owner, proposal: change).ok?
    assert @registry.validate(soul: "alex", audience: @owner, proposal: ask("board_status")).ok?

    [ @team, @public, Audience.new(role: "client", client_domain: "mcritchie_studio") ].each do |audience|
      [ operate("mint_magic_link", {}), ask("magic_link_delivery", { "email" => "a@b.co" }), change, ask("board_status") ].each do |proposal|
        refute @registry.validate(soul: "alex", audience: audience, proposal: proposal).ok?, "#{audience.label}: #{proposal['capability']}"
      end
    end
    refute_includes AgentPerson.client_domains, "owner_desk", "no client is ever placed in the owner desk"
  end

  def test_every_operate_entry_names_a_known_operation
    @registry.domains.each_value do |domain|
      (domain.dig("capabilities", "operate") || {}).each do |name, spec|
        assert_includes AgentProposals::Operations::NAMES, spec["operation"], "#{name} names an operation the board runs"
        assert_equal "owner", spec["min_audience"], "#{name}: an operation is the owner's to request"
      end
    end
  end

  # Avi's card risk note came back "System tests or shared layouts may depen": a
  # 40-character cap cut mid-word. A risk line now holds a real note, and any
  # field over its cap ends at a word boundary with an ellipsis.
  def test_a_risk_note_is_kept_whole_and_an_over_long_field_clips_at_a_word_boundary
    note = "System tests or shared layouts may depend on the current admin sidebar links"
    verdict = @registry.validate(soul: "avi", audience: @owner, proposal: change("risk" => [ note ]))
    assert verdict.ok?, verdict.reason
    assert_equal [ note ], verdict.proposal["params"]["risk"]

    long = ("word " * 60).strip + " tail"
    risk = @registry.validate(soul: "avi", audience: @owner, proposal: change("risk" => [ long ])).proposal["params"]["risk"].sole
    assert_operator risk.length, :<=, AgentMailbox::DomainRegistry::RISK_MAX
    assert risk.end_with?("word…"), "ends on a whole word, then the ellipsis: #{risk.inspect}"
  end

  def test_clip_keeps_short_text_ends_on_whole_words_and_cuts_one_giant_word
    registry = @registry
    clip = ->(text, max) { registry.send(:clip, text, max) }
    assert_equal "short", clip.call("short", 40)
    assert_equal "System tests or shared layouts may…", clip.call("System tests or shared layouts may depend on it", 40)
    assert_equal "abc, def…", clip.call("abc, def, ghi", 11)
    assert_equal "#{'x' * 9}…", clip.call("x" * 30, 10), "one word longer than the cap is cut, still within it"
    assert_equal "#{"x" * 30}…", clip.call("#{"x" * 30} #{"y" * 30}", 40), "the whole first word, not half of the second"
  end
end

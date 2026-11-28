# frozen_string_literal: true

require "test_helper"
require_relative "../lib/release_cli_harness"

# [integration] prepare's QA start, run against this database (task
# qa-start-and-magic-link). The snippet is the real bin/release start_qa_ruby; only the
# heroku transport is skipped. Once the sweep has recorded the members, Avi is on every
# member's crew and the Releases card's Next half renders the open candidate.
class ReleaseQaStartTest < ActionDispatch::IntegrationTest
  class Cli < ReleaseCliHarness; end

  def start_qa(rel_slug)
    ruby = Cli.new("qa_start").eval_helper(%(start_qa_ruby(#{rel_slug.inspect})))
    out, = capture_io { eval(ruby, TOPLEVEL_BINDING.dup, "bin/release start_qa") } # rubocop:disable Security/Eval
    JSON.parse(out.lines.last)
  end

  def swept_member(label)
    task = Task.create!(title: "qa start #{label} member task", stage: "reviewed",
                        metadata: { "devops" => { "shape" => "backend", "repositories" => [ "mcritchie-studio" ] } })
    [ task, Release::Conductor.sweep!(task) ]
  end

  test "[integration] the prepare QA-start snippet puts Avi on the crew of the swept release" do
    Release.delete_all
    member, rel = swept_member("crew")

    out = start_qa(rel.slug)

    assert_equal rel.slug, out["slug"]
    assert_equal 1, out["intents"]
    assert_equal "avi", member.reload.open_intent_for("assembled")&.actor
  end

  test "[integration] the QA-start snippet records nothing on a shipped release" do
    Release.delete_all
    member, rel = swept_member("shipped")
    rel.update_columns(state: "shipped")
    before = member.task_events.intents.count # the sweep's own assembly intent

    assert_equal({}, start_qa(rel.slug))
    assert_equal before, member.reload.task_events.intents.count, "a shipped release is never QA-started"
  end

  test "[integration] the Releases card's Next half renders the QA-started candidate" do
    Release.delete_all
    _member, rel = swept_member("card")
    start_qa(rel.slug)

    html = ApplicationController.render(partial: "tasks/release_summary_card",
                                        locals: { current_release: Release.current, last_release: nil, cards: [] })
    doc = Nokogiri::HTML(html)

    assert_equal "open", doc.at_css("[data-test='release-summary-next']")["data-state"]
    refute_match(/none active/, doc.at_css("[data-test='release-summary-next']").text)
    assert_equal rel.slug, Release.current&.slug
  end
end

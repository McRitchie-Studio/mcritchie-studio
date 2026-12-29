# frozen_string_literal: true

require "test_helper"

# docs/agents/modules/task-board-api.md is the board API's reference, and its Endpoints
# table drifted: an audit found eleven task routes it never listed. This holds the
# table to config/routes.rb both ways: a row names a real route, and every /api/v1/tasks
# route has a row.
class TaskBoardApiRoutesTest < ActiveSupport::TestCase
  DOC = "docs/agents/modules/task-board-api.md"
  BASE = "/api/v1"
  ROW = /\A\|(?<verbs>[^|]+)\|\s*`(?<path>\/[^`]*)`\s*\|/

  # [[verb, path], ...] from the table under "## Endpoints".
  def documented(text = Rails.root.join(DOC).read)
    section = text[/^## Endpoints\n(.*?)(?=^## )/m, 1].to_s
    section.each_line.filter_map { |line| ROW.match(line) }.flat_map do |row|
      row[:verbs].scan(/`([A-Z]+)`/).flatten.map { |verb| [verb, "#{BASE}#{row[:path]}"] }
    end
  end

  def served
    Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      [route.verb, path] if path.start_with?("#{BASE}/") && route.verb.present?
    end
  end

  test "[integration] every endpoint the doc lists is a route" do
    assert_operator documented.size, :>=, 30, "the Endpoints table of #{DOC} was not read"

    missing = documented - served

    assert_empty missing, "#{DOC} lists endpoints that config/routes.rb does not serve: " \
                          "#{missing.map { |pair| pair.join(" ") }.join(", ")}"
  end

  test "[integration] every /api/v1/tasks route is in the doc's Endpoints table" do
    task_routes = served.select { |_verb, path| path == "#{BASE}/tasks" || path.start_with?("#{BASE}/tasks/") }

    assert_operator task_routes.size, :>=, 20
    unlisted = task_routes - documented

    assert_empty unlisted, "config/routes.rb serves task routes that #{DOC} does not list: " \
                           "#{unlisted.map { |pair| pair.join(" ") }.join(", ")}. Add a row to its Endpoints table."
  end

  # Not inert: a row for a route that does not exist is read as an endpoint.
  test "[unit] the table reader sees a row for a route that does not exist" do
    text = "## Endpoints\n\n| `POST` | `/tasks/:slug/start` | Start |\n| `PATCH`/`PUT` | `/tasks/:slug` | Update |\n\n## Next\n"

    assert_equal [["POST", "/api/v1/tasks/:slug/start"], ["PATCH", "/api/v1/tasks/:slug"], ["PUT", "/api/v1/tasks/:slug"]],
                 documented(text)
    assert_equal [["POST", "/api/v1/tasks/:slug/start"]], documented(text) - served
  end
end

require "test_helper"

# [integration] POST /chat is gone (task hub-pipeline-loose-ends). It was a
# session-only widget that called a model on every post; the page at GET /chat is
# the engine's agent chat and never used it. A removed door keeps a test: no route
# answers the post, signed in or not, the service it called does not exist, and
# no throttle is left counting a path nothing serves.
class ChatPostRemovedTest < ActionDispatch::IntegrationTest
  test "[integration] POST /chat answers 404 for a visitor and for an admin" do
    post "/chat", params: { message: "hello" }, as: :json
    assert_response :not_found

    log_in_as(users(:alex))
    post "/chat", params: { message: "hello" }, as: :json
    assert_response :not_found
  end

  test "[integration] no route, action, service or throttle is left behind" do
    posts = Rails.application.routes.routes.select { |r| r.path.spec.to_s == "/chat(.:format)" }.map(&:verb)
    assert_equal [ "GET" ], posts
    assert_not ChatController.action_methods.include?("create")
    assert_nil "Chat::AlexResponder".safe_constantize
    assert_empty Rack::Attack.throttles.keys.grep(/\Achat/)
  end

  test "[integration] GET /chat still serves the page" do
    get "/chat"
    assert_includes [ 200, 302 ], response.status
  end
end

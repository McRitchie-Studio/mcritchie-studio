# frozen_string_literal: true

require "test_helper"

# [integration] The page carries one CSRF token pair. studio-engine's head partial
# emits it; the hub layout emitted it a second time (task console-and-budget-gate).
# Forgery protection is off in test, where csrf_meta_tags prints nothing, so this
# turns it on for the request.
class LayoutCsrfMetaTest < ActionDispatch::IntegrationTest
  setup do
    @was = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  teardown { ActionController::Base.allow_forgery_protection = @was }

  test "the layout emits the csrf token once" do
    get packages_path

    assert_response :success
    assert_select "meta[name='csrf-token']", 1
    assert_select "meta[name='csrf-param']", 1
  end
end

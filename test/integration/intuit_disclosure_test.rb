require "test_helper"
require "support/quickbooks_connect_fakes"

# [component] Intuit's disclosure sits beside each QuickBooks Connect: on the
# admin's QuickBooks card on /integrations and on /admin/quickbooks.
# INTUIT_BRANDING=false removes it from both.
class IntuitDisclosureTest < ActionDispatch::IntegrationTest
  include QuickbooksConnectFakes

  DISCLOSURE = "[data-test='intuit-disclosure']".freeze

  setup { log_in_as users(:alex) }
  teardown do
    ENV.delete("INTUIT_BRANDING")
    reset_quickbooks_connect
  end

  test "[component] the disclosure shows on both QuickBooks surfaces by default" do
    ENV.delete("INTUIT_BRANDING")
    get admin_quickbooks_path
    assert_select DISCLOSURE, text: /provided by Intuit Payments Inc\./
    get integrations_path
    assert_select "[data-test='quickbooks-connection'] #{DISCLOSURE}", text: /provided by Intuit Payments Inc\./
  end

  test "[component] INTUIT_BRANDING=false hides it everywhere" do
    ENV["INTUIT_BRANDING"] = "false"
    get admin_quickbooks_path
    assert_response :success
    assert_select DISCLOSURE, count: 0
    get integrations_path
    assert_select "[data-test='quickbooks-connection']"
    assert_select DISCLOSURE, count: 0
    assert_no_match(/Intuit Payments/, response.body)
  end
end

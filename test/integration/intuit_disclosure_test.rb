require "test_helper"
require "support/quickbooks_connect_fakes"

# [component] Intuit's disclosure sits on the QuickBooks card on /integrations
# and on /admin/quickbooks. INTUIT_BRANDING=false removes it from both; the
# functional copy that names Intuit (sign in with Intuit, the Intuit app) stays.
class IntuitDisclosureTest < ActionDispatch::IntegrationTest
  include QuickbooksConnectFakes

  DISCLOSURE = "[data-test='intuit-disclosure']".freeze
  CARD = "[data-test='integration-entry'][data-entry='quickbooks']".freeze

  setup { log_in_as users(:alex) }
  teardown { reset_quickbooks_connect }

  test "[component] the disclosure shows on both QuickBooks surfaces by default" do
    with_quickbooks_env do
      with_intuit_branding(nil) do
        get admin_quickbooks_path
        assert_select DISCLOSURE, count: 1, text: /provided by Intuit Payments Inc\./
        get integrations_path
        assert_select "#{CARD} #{DISCLOSURE}", count: 1, text: /provided by Intuit Payments Inc\./
        assert_select DISCLOSURE, { count: 1 }, "only the QuickBooks card carries it"
      end
    end
  end

  test "[component] INTUIT_BRANDING=false hides it on both, and the Intuit sign-in copy stays" do
    with_quickbooks_env do
      with_intuit_branding("false") do
        get admin_quickbooks_path
        assert_response :success
        assert_select DISCLOSURE, count: 0
        assert_select "p", text: /signing in with Intuit/
        get integrations_path
        assert_select "#{CARD} [data-test='quickbooks-connection']"
        assert_select DISCLOSURE, count: 0
      end
    end
  end
end

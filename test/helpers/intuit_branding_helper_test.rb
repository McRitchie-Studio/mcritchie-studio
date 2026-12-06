require "test_helper"
require "support/quickbooks_connect_fakes"

# [unit] The Intuit disclosure's off switch: INTUIT_BRANDING unset or "true"
# shows it; "false" (any case, any spacing) hides it.
class IntuitBrandingHelperTest < ActionView::TestCase
  include QuickbooksConnectFakes

  test "[unit] branding is on by default and when true" do
    with_intuit_branding(nil) { assert intuit_branding? }
    with_intuit_branding("true") { assert intuit_branding? }
  end

  test "[unit] false turns branding off" do
    [ "false", "FALSE", " false " ].each do |value|
      with_intuit_branding(value) { assert_not intuit_branding?, value.inspect }
    end
  end

  test "[unit] the disclosure carries Intuit's exact wording, and is nil when off" do
    with_intuit_branding(nil) { assert_includes intuit_disclosure, "provided by Intuit Payments Inc." }
    with_intuit_branding("false") { assert_nil intuit_disclosure }
  end
end

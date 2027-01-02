require "test_helper"
require "support/quickbooks_connect_fakes"

# [component] /privacy covers the QuickBooks connection Intuit's review reads:
# reads, creates invoices and never sends or charges, admins only, tokens encrypted, the AI provider gets only what a
# staff request needs, and the data is never sold or used to train. And the
# Intuit disclosure sits above the QuickBooks card's action row.
class PrivacyQuickbooksTest < ActionDispatch::IntegrationTest
  include QuickbooksConnectFakes

  test "[component] /privacy has the QuickBooks Online section with its promises" do
    get privacy_path
    assert_response :success
    section = css_select("[data-test='quickbooks-privacy']").first
    assert section, "the QuickBooks section renders"
    text = section.text.squish
    assert_includes text, "16. QuickBooks Online (Intuit)"
    assert_includes text, "What we write: invoices, and nothing else"
    assert_includes text, "never emails or prints an invoice, never charges anyone"
    refute_includes text, "We only read"
    assert_includes text, "only to our administrators"
    assert_includes text, "stored encrypted"
    assert_includes text, "use it to train any AI model"
    assert_select "h2", text: "17. Contact"
    assert_select "a, li", text: /Business systems we connect for ourselves/
  end

  test "[component] the Intuit disclosure renders before the QuickBooks card's action row" do
    log_in_as users(:alex)
    with_quickbooks_env do
      with_intuit_branding(nil) do
        get integrations_path
        card = css_select("[data-test='integration-entry'][data-entry='quickbooks']").first.to_html
        disclosure_at = card.index("data-test=\"intuit-disclosure\"")
        connect_at = card.index("data-test=\"quickbooks-connection\"")
        assert disclosure_at && connect_at, "both the disclosure and the connect row render"
        assert_operator disclosure_at, :<, connect_at, "the disclosure sits above the action row"
      end
    end
  ensure
    reset_quickbooks_connect
  end
end

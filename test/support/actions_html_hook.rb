# frozen_string_literal: true

require "minitest/mock"

# ActionsHtmlHook: runs a request with studio-engine's actions_html warning hook armed and
# returns the call sites that still pass actions_html to studio/_page_header. On an engine
# that drops actions_html (task engine-deprecation-ledger) the strict locals refuse it, so
# the page errors and assert_response catches it; the stub runs only while the hook exists.
module ActionsHtmlHook
  def capture_actions_html_sites
    sites = []
    unless Studio::PageHeader.respond_to?(:deprecate_actions_html)
      yield
      return sites
    end

    Studio::PageHeader.stub(:warning_enabled?, true) do
      Studio::PageHeader.stub(:deprecate_actions_html, ->(site: nil, **) { sites << site }) { yield }
    end
    sites
  end
end

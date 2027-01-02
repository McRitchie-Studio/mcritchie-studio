require "test_helper"
require Rails.root.join("db/migrate/20261231234500_create_quickbooks_invoice_requests")

# [unit] QuickbooksInvoiceRequest's status list is the one the database holds.
class QuickbooksInvoiceRequestTest < ActiveSupport::TestCase
  test "[unit] the status CHECK lists exactly STATUSES" do
    check = QuickbooksInvoiceRequest.connection.check_constraints("quickbooks_invoice_requests").find { _1.name == "quickbooks_invoice_requests_status_known" }
    assert_equal QuickbooksInvoiceRequest::STATUSES.sort, check.expression.scan(/'(\w+)'/).flatten.sort
  end

  def request = @request ||= QuickbooksInvoiceRequest.create!(app_slug: "commercial-welding", request_id: "aaaaaaaa-1", realm_id: "1", customer_id: "7017",
                                                              amount: 10, description: "x", asked_by: "admin@example.com")

  test "[unit] a lapsed call ends while the next one holds the claim: that claim survives, even after a reload" do
    first = QuickbooksInvoiceRequest.find(request.id)
    assert first.claim!
    travel QuickbooksInvoiceRequest::CLAIM + 2.seconds
    second = QuickbooksInvoiceRequest.find(request.id)
    assert second.claim!
    first.reload
    assert_not first.may_send?
    assert_not first.update_held(status: "refused")
    first.release!
    assert_equal [ second.claimed_until, "asked" ], request.reload.then { [ _1.claimed_until, _1.status ] }
    assert_not QuickbooksInvoiceRequest.find(request.id).claim!
    second.release!
    assert_nil request.reload.claimed_until
  end

  test "[unit] one create's timeouts leave half of the time a call keeps for it" do
    timeouts = Quickbooks::InvoiceWriter::TIMEOUTS
    assert_equal 0, timeouts[:max_retries]
    worst = (timeouts[:open_timeout] * 2) + timeouts[:write_timeout] + timeouts[:read_timeout]
    assert_operator worst * 2, :<=, QuickbooksInvoiceRequest::SEND_TIME
    assert_operator QuickbooksInvoiceRequest::SEND_TIME, :<, QuickbooksInvoiceRequest::CLAIM
  end

  test "[unit] the migration will not roll back over an invoice that was sent or made" do
    request
    %w[sent created].each do |status|
      request.update!(status:)
      assert_raises(ActiveRecord::IrreversibleMigration) { CreateQuickbooksInvoiceRequests.new.down }
      assert QuickbooksInvoiceRequest.exists?(request.id)
    end
  end
end

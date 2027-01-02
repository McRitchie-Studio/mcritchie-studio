# One invoice a satellite app asked the hub to create in QuickBooks
# (Api::V1::QuickbooksInvoicesController, Quickbooks::InvoiceCreation). The
# caller names it with its own request_id, unique per app, and the row is saved
# before Intuit is called, so a double click or a retry after a timeout finds
# this row and never makes a second invoice. It is also the record of who
# asked, for how much, and the intuit_tid Intuit answered with.
#
# status:
#   asked    nothing was sent to Intuit yet
#   sent     the invoice was sent and no answer is stored: it MAY exist. Only
#            a retry of the same request id settles it
#   created  QuickBooks holds it (qbo_invoice_id, doc_number, total, balance)
#   refused  QuickBooks refused it: nothing was made, and a retry may try again
class QuickbooksInvoiceRequest < ApplicationRecord
  STATUSES = %w[asked sent created refused].freeze
  REQUEST_ID = /\A[A-Za-z0-9-]{8,64}\z/
  # How long one call holds the row. A call can outlive it: a read may take 80
  # seconds (Net::HTTP repeats a timed-out GET once), a long list is several
  # reads, and the token refresh waits on a lock. So the call looks at its claim
  # after the token, after every read and just before the create, and sends only
  # while SEND_TIME of it is left. One create's timeouts add up to 30 seconds
  # (Quickbooks::InvoiceWriter::TIMEOUTS, the open one counted twice: TCP, then
  # TLS); SEND_TIME is double that, because the read timeout is per read of the
  # socket. So no create is under way once a claim has lapsed, and no second
  # call can send beside the first. An app that gives up on a request counts on
  # this bound: its last ask, plus CLAIM.
  CLAIM = 2.minutes
  SEND_TIME = 60.seconds
  ASK = %w[customer_id amount percent contract_price description].freeze

  enum :status, STATUSES.index_with(&:itself), validate: true

  validates :app_slug, :realm_id, :customer_id, :description, :asked_by, presence: true
  validates :request_id, format: { with: REQUEST_ID }, uniqueness: { scope: :app_slug }
  validates :amount, numericality: { greater_than: 0 }

  # Whether `other` (an unsaved row) asks for this same invoice.
  def same_ask?(other) = realm_id == other.realm_id && ASK.all? { self[_1] == other[_1] }

  # Takes the row for one call; false while another call holds it.
  def claim!(now: Time.current)
    mine = (now + CLAIM).round(0)
    taken = self.class.where(id: id).where("claimed_until IS NULL OR claimed_until < ?", now).update_all(claimed_until: mine)
    reload
    @claim = mine if taken == 1
    taken == 1
  end

  # Whether this call may still send. Its claim is the one it took (@claim),
  # never the column, which a reload may have filled with a later call's.
  def may_send?(now: Time.current) = @claim.present? && @claim - now >= SEND_TIME

  # Writes the changes only while this call's own claim stands on the row; false
  # (and nothing written) once another call has taken it over.
  def update_held(changes)
    with_lock do
      held = @claim.present? && claimed_until == @claim
      update!(changes) if held
      held
    end
  end

  # Lets go of this call's own claim, never of a later one's.
  def release!
    self.class.where(id: id, claimed_until: @claim).update_all(claimed_until: nil) if @claim
    @claim = nil
    reload
  end

  # Intuit's `requestid` for the current attempt (at most 50 characters). It
  # changes only when Intuit said plainly that the last attempt made nothing.
  def intuit_request_id = Digest::SHA256.hexdigest("#{app_slug}/#{request_id}/#{attempt}")[0, 40]

  # The words in the invoice's private note (staff only, never on the
  # customer's copy) that find it again after a lost answer.
  def marker = "#{app_slug} request #{request_id}"

  def as_invoice
    { "request_id" => request_id, "id" => qbo_invoice_id, "number" => doc_number.to_s, "date" => txn_date&.iso8601,
      "total" => total&.to_s("F"), "balance" => balance&.to_s("F"), "customer_id" => customer_id, "customer_name" => customer_name,
      "intuit_tid" => intuit_tid, "sent" => false }
  end
end

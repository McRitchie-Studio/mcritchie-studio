module Quickbooks
  # Creates one invoice in a satellite's own QuickBooks company, at most once
  # per request id, and never sends it (Alex McRitchie, 2026-12-31).
  #
  #   WHAT IT SAYS. One line of the company's service item (config/
  #   quickbooks_writes.yml, found by name): for a percent, quantity = the
  #   fraction and unit price = the contract price, as the shop's own percentage
  #   invoices are; for a plain amount, quantity 1. Non-taxable, the configured
  #   terms, dated today in Denver, the company's own default message to
  #   customers, billed to the QuickBooks customer or PROJECT given. EmailStatus
  #   and PrintStatus are NotSet and online card and bank payment are off: a
  #   person turns those on, and sends it, in QuickBooks.
  #
  #   ITS NUMBER. Intuit leaves the number EMPTY when the company's custom
  #   transaction numbers are on and none is sent, and refuses a number in use
  #   (fault 6140). So with them on, it takes one more than the highest plain
  #   number on the company's invoices, sales receipts and credit memos (they
  #   share one sequence). If somebody takes that number first, Intuit refuses
  #   it, nothing is made, and the next number is tried. With them off,
  #   QuickBooks numbers the invoice itself.
  #
  #   AT MOST ONCE. The row (QuickbooksInvoiceRequest) keeps the exact payload
  #   before it is sent. A retry of a request with no stored answer first looks
  #   in QuickBooks for an invoice carrying this request's marker, then sends
  #   the SAME payload under the SAME Intuit `requestid`. One call at a time
  #   holds the row; a call that has run too long stops before it sends anything
  #   (#in_time!, QuickbooksInvoiceRequest::CLAIM), and one that lost its claim
  #   writes nothing but an invoice Intuit made.
  class InvoiceCreation
    # The ask itself is bad (plain words); no row, nothing sent.
    class Invalid < StandardError; end
    class InProgress < StandardError; end
    # The request id was used for a different invoice.
    class Mismatch < StandardError; end
    # Nothing was sent: QuickBooks could not be read.
    class Unavailable < StandardError; end
    # Nothing was made, and the same ask will be refused again until somebody
    # fixes what the message names.
    class Refused < StandardError; end
    # It may have been made. Retry with the same request id.
    class Uncertain < StandardError; end

    CUSTOMER_ID = ProjectActuals::CUSTOMER_ID
    MONEY = /\A\d{1,9}(\.\d{1,2})?\z/
    PERCENT = /\A\d{1,3}(\.\d{1,4})?\z/
    DESCRIPTION_LIMIT = 1000
    ASKED_BY_LIMIT = 120
    # A longer "number" is a date or an import's own key, not the sequence.
    PLAIN_NUMBER = /\A\d{1,7}\z/
    NUMBERED = %w[Invoice SalesReceipt CreditMemo].freeze
    FIRST_NUMBER = 1001
    NUMBER_TRIES = 3
    ZONE = "America/Denver".freeze
    TOO_LATE = "QuickBooks took too long to answer; try again".freeze

    def initialize(connection:, app_slug:, settings:, ask:)
      @connection = connection
      @settings = settings
      @ask = build(app_slug, ask.to_h.stringify_keys)
    end

    # The request's row: the one this request id already has, or a new one.
    def request
      @request ||= begin
        row = find_row || save_row
        raise Mismatch, "That request id was already used for a different invoice" unless row.same_ask?(@ask)

        row
      end
    end

    # The row, created. Raises one of the errors above otherwise.
    def call
      return request if request.created?
      raise InProgress, "That invoice is being created now" unless request.claim!

      begin
        request.created? ? request : create
      ensure
        request.release!
      end
    end

    private

    def find_row = QuickbooksInvoiceRequest.find_by(app_slug: @ask.app_slug, request_id: @ask.request_id)

    def save_row
      @ask.class.transaction(requires_new: true) { @ask.save! }
      @ask
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      find_row || raise
    end

    def create
      resending = request.sent?
      return request if resending && adopt

      tries = 0
      begin
        prepare unless resending
        client = writer
        in_time!
        store(client.create(request.payload, request_id: request.intuit_request_id))
      rescue InvoiceWriter::DuplicateNumber => e
        return request if adopt

        refuse(e.message)
        resending = false
        raise Refused, e.message if (tries += 1) >= NUMBER_TRIES

        retry
      end
    rescue InvoiceWriter::Uncertain => e
      request.update_held(error_message: e.message, intuit_tid: writer.last_intuit_tid)
      raise Uncertain, e.message
    rescue InvoiceWriter::Refused => e
      # A resend refused for access or rate says nothing about the first send.
      raise Uncertain, e.message if resending && e.status != 400

      refuse(e.message)
      raise Refused, e.message
    rescue OAuthClient::Error => e
      # Read again: a call that took over a lapsed claim may have sent it.
      request.reload
      raise (request.sent? || request.created? ? Uncertain : Unavailable), e.message
    end

    # Uncertain once another call holds the row: it may be sending.
    def refuse(message)
      held = request.update_held(status: "refused", error_message: message, intuit_tid: writer.last_intuit_tid)
      raise Uncertain, TOO_LATE unless held
    end

    # A fresh attempt: its number and payload, saved as "sent" before the send.
    def prepare
      preferences = read("select * from Preferences").first&.dig("SalesFormsPrefs") || {}
      customer = one!("Customer", "Id", request.customer_id, "QuickBooks has no active customer or project #{request.customer_id}")
      number = next_number unless preferences["CustomTxnNumbers"] == false
      payload = {
        "CustomerRef" => { "value" => request.customer_id },
        "TxnDate" => Time.current.in_time_zone(ZONE).to_date.iso8601,
        "SalesTermRef" => { "value" => named!("Term", @settings.fetch("term"))["Id"] },
        "Line" => [ line(named!("Item", @settings.fetch("item"))["Id"]) ],
        "PrivateNote" => "Created by #{request.marker}, asked by #{request.asked_by}. Not sent.",
        "EmailStatus" => "NotSet", "PrintStatus" => "NotSet",
        "AllowOnlineCreditCardPayment" => false, "AllowOnlineACHPayment" => false
      }
      payload["DocNumber"] = number if number
      payload["CustomerMemo"] = { "value" => preferences["DefaultCustomerMessage"] } if preferences["DefaultCustomerMessage"].present?
      hold!(status: "sent", attempt: request.attempt + 1, doc_number: number, payload:,
            customer_name: customer["DisplayName"], error_message: nil)
    end

    def line(item_id)
      quantity, price = request.percent ? [ request.percent / 100, request.contract_price ] : [ 1, request.amount ]
      { "DetailType" => "SalesItemLineDetail", "Amount" => request.amount.to_f, "Description" => request.description,
        "SalesItemLineDetail" => { "ItemRef" => { "value" => item_id }, "Qty" => quantity.to_f, "UnitPrice" => price.to_f,
                                   "TaxCodeRef" => { "value" => "NON" } } }
    end

    def named!(entity, name)
      one!(entity, "Name", name, "QuickBooks has no active #{entity == 'Term' ? 'payment terms' : 'service item'} named \"#{name}\"")
    end

    # The one active row, or Refused: nothing has been sent.
    def one!(entity, field, value, refusal)
      rows = read("select * from #{entity} where #{field} = '#{value.to_s.gsub(/['\\]/) { "\\#{_1}" }}'").reject { _1["Active"] == false }
      return rows.sole if rows.one?

      message = rows.empty? ? refusal : "QuickBooks has more than one active #{entity.downcase} named \"#{value}\""
      hold!(status: "refused", error_message: message)
      raise Refused, message
    end

    def next_number
      used = NUMBERED.flat_map { |entity| read("select * from #{entity}").map { _1["DocNumber"].to_s } }
      ((used.grep(PLAIN_NUMBER).map(&:to_i).max || (FIRST_NUMBER - 1)) + 1).to_s
    end

    # The invoice a lost answer left behind, found by its marker.
    def adopt
      found = read("select * from Invoice where CustomerRef = '#{request.customer_id}'")
                    .find { _1["PrivateNote"].to_s.include?("#{request.marker},") }
      store(found) if found
    end

    def store(invoice)
      request.update!(status: "created", qbo_invoice_id: invoice["Id"].to_s, doc_number: invoice["DocNumber"].presence,
                      txn_date: invoice["TxnDate"], total: invoice["TotalAmt"], balance: invoice["Balance"],
                      intuit_tid: writer.last_intuit_tid || reader.last_intuit_tid, error_message: nil)
      request
    end

    def read(statement)
      reader.query(statement).tap { in_time! }
    end

    # Stops a call that may no longer send: after the token, after every read and
    # just before every create.
    def in_time!
      raise OAuthClient::Error, TOO_LATE unless request.may_send?
    end

    def hold!(changes)
      raise OAuthClient::Error, TOO_LATE unless request.update_held(changes)
    end

    def token = (@token ||= OAuthClient.access_token(@connection).tap { in_time! })
    def access = { token:, realm_id: @connection.realm_id, environment: @connection.environment }
    def reader = (@reader ||= Reader.new(**access))
    def writer = (@writer ||= InvoiceWriter.new(**access))

    # The ask as an unsaved row; Invalid in plain words when it is bad.
    def build(app_slug, ask)
      invalid!("request_id must be 8 to 64 letters, digits or dashes") unless QuickbooksInvoiceRequest::REQUEST_ID.match?(ask["request_id"].to_s)
      invalid!("customer_id must be a QuickBooks id (digits)") unless CUSTOMER_ID.match?(ask["customer_id"].to_s)
      amount = money(ask["amount"], "amount")
      invalid!("amount is over the limit of $#{max_amount.to_i} for one invoice") if amount > max_amount

      QuickbooksInvoiceRequest.new(app_slug:, realm_id: @connection.realm_id, request_id: ask["request_id"].to_s,
                                   customer_id: ask["customer_id"].to_s, amount:, **percentage(ask, amount),
                                   description: words(ask, "description", DESCRIPTION_LIMIT), asked_by: words(ask, "asked_by", ASKED_BY_LIMIT))
    end

    # percent and contract_price come together, and must make the amount.
    def percentage(ask, amount)
      return {} if ask.values_at("percent", "contract_price").all?(&:blank?)

      invalid!("percent must be above 0 and at most 100, with up to 4 decimals") unless PERCENT.match?(ask["percent"].to_s)
      percent = BigDecimal(ask["percent"].to_s)
      invalid!("percent must be above 0 and at most 100, with up to 4 decimals") unless percent.positive? && percent <= 100
      contract_price = money(ask["contract_price"], "contract_price")
      unless (contract_price * percent / 100).round(2) == amount
        invalid!("amount is not #{ask['percent']}% of the contract price")
      end
      { percent:, contract_price: }
    end

    def money(value, name)
      invalid!("#{name} must be dollars above 0, with up to 2 decimals") unless MONEY.match?(value.to_s) && BigDecimal(value.to_s).positive?

      BigDecimal(value.to_s)
    end

    def words(ask, name, limit)
      text = ask[name].to_s.strip
      invalid!("#{name} is required, up to #{limit} characters") if text.empty? || text.length > limit

      text
    end

    def max_amount = BigDecimal(@settings.fetch("max_amount").to_s)
    def invalid!(message) = raise(Invalid, message)
  end
end

module Api
  module V1
    # A satellite creates one invoice in its own QuickBooks company (Alex
    # McRitchie, 2026-12-31: the app may create invoices, "but dont send them").
    #
    #   POST /api/v1/quickbooks/invoices
    #        {request_id, customer_id, amount, description, asked_by[, percent, contract_price]}
    #     201 {invoice: {id, number, date, total, balance, ...}} the invoice was made
    #     200 the same, for a request id whose invoice already exists
    #     422 INVALID              the ask is bad; nothing was sent
    #     422 QUICKBOOKS_REFUSED   nothing was made; the message says why
    #     409 REQUEST_MISMATCH     the request id was used for another invoice
    #     409 IN_PROGRESS          that request is being made now
    #     503 QUICKBOOKS_UNAVAILABLE, NOT_CONNECTED  nothing was sent
    #     503 QUICKBOOKS_UNCERTAIN it may have been made: retry the SAME request id
    #     anything else (a 500, a timeout) is as uncertain: retry the same way
    #
    # AUTH is the app's qbo-invoice AppCredential and its entry in
    # config/quickbooks_writes.yml. A qbo-read credential never reaches it. It
    # creates and nothing else: no update, delete, send or payment is routed
    # (Quickbooks::InvoiceWriter, Quickbooks::InvoiceCreation).
    class QuickbooksInvoicesController < BaseController
      include Api::SatelliteQuickbooks
      satellite_quickbooks purpose: "qbo-invoice", config: "config/quickbooks_writes.yml", may: "create invoices in", sole: true
      wrap_parameters false # a second copy of the ask, in the log too

      ASK = %i[request_id customer_id amount percent contract_price description asked_by].freeze

      # What the request log may show; the rest of the ask is a customer's business.
      LOGGED = %w[controller action format request_id].freeze

      def create
        creation = Quickbooks::InvoiceCreation.new(connection: @connection, app_slug: @credential.app_slug, settings: @app,
                                                   ask: params.permit(*ASK))
        row = creation.request
        existed = row.created?
        rescue_and_log(target: row) { creation.call }
        render json: { invoice: row.as_invoice }, status: existed ? :ok : :created
      end

      # Masks the ask before Rails logs it, whatever its JSON types (the config
      # filter rewrites only Strings).
      def process_action(*)
        logged = request.filtered_parameters
        logged.each_key { logged[_1] = "[FILTERED]" unless LOGGED.include?(_1) }
        super
      end
      private :process_action

      {
        Quickbooks::InvoiceCreation::Invalid => [ :unprocessable_entity, "INVALID" ],
        Quickbooks::InvoiceCreation::Refused => [ :unprocessable_entity, "QUICKBOOKS_REFUSED" ],
        Quickbooks::InvoiceCreation::Mismatch => [ :conflict, "REQUEST_MISMATCH" ],
        Quickbooks::InvoiceCreation::InProgress => [ :conflict, "IN_PROGRESS" ],
        Quickbooks::InvoiceCreation::Unavailable => [ :service_unavailable, "QUICKBOOKS_UNAVAILABLE" ],
        Quickbooks::InvoiceCreation::Uncertain => [ :service_unavailable, "QUICKBOOKS_UNCERTAIN" ]
      }.each do |error, (status, error_code)|
        rescue_from(error) { |e| render_error(e.message, status:, error_code:) }
      end
    end
  end
end

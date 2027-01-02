module Api
  module V1
    # A satellite's read-only window on a hub QuickBooks company (Alex McRitchie,
    # 2026-12-27: the hub holds the Intuit keys; commercial-welding reads its
    # project actuals through here and never holds them).
    #
    #   GET /api/v1/quickbooks/project_actuals?customer_id=17[&since=YYYY-MM-DD]
    #       200 Quickbooks::ProjectActuals#call · 422 bad customer_id or since
    #   GET /api/v1/quickbooks/vendors
    #       200 {vendors: Quickbooks::VendorList#call}
    #   503 when the app's company is not connected, or Intuit refuses (the
    #       message names Intuit's answer and its intuit_tid, never a token)
    #
    # AUTH is the calling APP's own bearer credential (AppCredential, purpose
    # qbo-read), never an agent session or a user: 401 without a live one, 403
    # for an app config/quickbooks_reads.yml does not list. Only GET is routed;
    # every read goes through Quickbooks::Reader, which can only GET and runs
    # only a plain SELECT, so nothing here can change the books.
    class QuickbooksReadsController < BaseController
      include Api::SatelliteQuickbooks
      satellite_quickbooks purpose: "qbo-read", config: "config/quickbooks_reads.yml", may: "read"

      def project_actuals
        render json: Quickbooks::ProjectActuals.new(reader, customer_id: params[:customer_id], since: params[:since]).call
      rescue ArgumentError => e
        render_error(e.message, status: :unprocessable_entity, error_code: "INVALID")
      end

      def vendors
        render json: { vendors: Quickbooks::VendorList.new(reader).call, read_at: Time.current.utc.iso8601 }
      end

      rescue_from Quickbooks::OAuthClient::Error do |e|
        render_error("QuickBooks could not be read: #{e.message}", status: :service_unavailable, error_code: "QUICKBOOKS_UNAVAILABLE")
      end

      private

      def reader = (@reader ||= Quickbooks::Reader.new(@connection))
    end
  end
end

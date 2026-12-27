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
      CONFIG = Rails.root.join("config/quickbooks_reads.yml")

      skip_before_action :authenticate_api!
      before_action :authenticate_app!
      before_action :load_connection!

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

      def self.apps = YAML.safe_load_file(CONFIG) || {}

      private

      def reader = (@reader ||= Quickbooks::Reader.new(@connection))

      def authenticate_app!
        token = request.headers["Authorization"].to_s[/\ABearer\s+(\S+)\z/, 1]
        @credential = AppCredential.authenticate(token, purpose: "qbo-read")
        return render_error("An app's qbo-read credential is required", status: :unauthorized, error_code: "UNAUTHORIZED") unless @credential

        @app = self.class.apps[@credential.app_slug]
        render_error("#{@credential.app_slug} may not read QuickBooks", status: :forbidden, error_code: "FORBIDDEN") unless @app
      end

      def load_connection!
        company = @app["company"].to_s
        @connection = QuickbooksConnection.readable.find { _1.company_name == company }
        return if @connection

        render_error("#{company} is not connected to the hub's QuickBooks", status: :service_unavailable, error_code: "NOT_CONNECTED")
      end
    end
  end
end

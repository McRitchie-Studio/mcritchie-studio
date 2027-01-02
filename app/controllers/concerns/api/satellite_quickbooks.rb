module Api
  # What the satellite QuickBooks endpoints share: the calling APP's own bearer
  # credential (AppCredential, one purpose per controller), its entry in that
  # controller's own allow-list, and the connected company the entry names.
  # Sets @credential, @app (the entry) and @connection.
  #
  # `sole: true` (a write) also refuses when the hub holds more than one company
  # of that name: a read takes the newest, a write must not guess.
  #
  #   satellite_quickbooks purpose: "qbo-read", config: "config/quickbooks_reads.yml", may: "read"
  module SatelliteQuickbooks
    extend ActiveSupport::Concern

    included do
      class_attribute :satellite_purpose, :satellite_config, :satellite_verb, :satellite_sole, instance_writer: false
      skip_before_action :authenticate_api!
      before_action :authenticate_app!
      before_action :load_connection!
    end

    class_methods do
      def satellite_quickbooks(purpose:, config:, may:, sole: false)
        self.satellite_purpose = purpose
        self.satellite_config = Rails.root.join(config)
        self.satellite_verb = may
        self.satellite_sole = sole
      end

      def apps = YAML.safe_load_file(satellite_config) || {}
    end

    private

    def authenticate_app!
      token = request.headers["Authorization"].to_s[/\ABearer\s+(\S+)\z/, 1]
      @credential = AppCredential.authenticate(token, purpose: satellite_purpose)
      return render_error("An app's #{satellite_purpose} credential is required", status: :unauthorized, error_code: "UNAUTHORIZED") unless @credential

      @app = self.class.apps[@credential.app_slug]
      render_error("#{@credential.app_slug} may not #{satellite_verb} QuickBooks", status: :forbidden, error_code: "FORBIDDEN") unless @app
    end

    def load_connection!
      company = @app["company"].to_s
      if satellite_sole && QuickbooksConnection.where(company_name: company).many?
        return render_error("More than one QuickBooks company named #{company} is connected to the hub", status: :service_unavailable, error_code: "NOT_CONNECTED")
      end

      @connection = QuickbooksConnection.readable.find { _1.company_name == company }
      return if @connection

      render_error("#{company} is not connected to the hub's QuickBooks", status: :service_unavailable, error_code: "NOT_CONNECTED")
    end
  end
end

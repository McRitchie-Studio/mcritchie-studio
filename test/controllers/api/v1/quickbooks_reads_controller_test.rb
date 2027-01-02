require "test_helper"
require "support/quickbooks_connect_fakes"

module Api
  module V1
    # [integration] A satellite's read-only QuickBooks window
    # (Api::V1::QuickbooksReadsController): GET project_actuals and vendors under
    # the app's own qbo-read credential, Intuit a stand-in with synthetic figures.
    # The guard half: only GET is routed, every Intuit call is a GET, and any
    # other bearer (an agent-chat credential, an unlisted app) is refused.
    class QuickbooksReadsControllerTest < ActionDispatch::IntegrationTest
      include QuickbooksConnectFakes

      BILL = { Id: "201", TxnDate: "2026-11-18", VendorRef: { value: "56", name: "Synthetic Gas" },
               Line: [ { Id: "1", Amount: 343.22, DetailType: "AccountBasedExpenseLineDetail", Description: "Argon",
                         AccountBasedExpenseLineDetail: { AccountRef: { value: "80", name: "Direct materials" }, CustomerRef: { value: "17" } } },
                       { Id: "2", Amount: 99.0, DetailType: "AccountBasedExpenseLineDetail",
                         AccountBasedExpenseLineDetail: { AccountRef: { value: "80", name: "Direct materials" }, CustomerRef: { value: "18" } } } ] }.freeze
      CARD = { Id: "301", TxnDate: "2026-11-16", PaymentType: "CreditCard", EntityRef: { value: "60", name: "Synthetic Pipe" },
               Line: [ { Id: "1", Amount: 1541.77, DetailType: "AccountBasedExpenseLineDetail",
                         AccountBasedExpenseLineDetail: { AccountRef: { value: "80", name: "Direct materials" }, CustomerRef: { value: "17" } } } ] }.freeze
      REFUND = { Id: "302", TxnDate: "2026-11-20", PaymentType: "CreditCard", Credit: true, EntityRef: { value: "60", name: "Synthetic Pipe" },
                 Line: [ { Id: "1", Amount: 41.77, DetailType: "AccountBasedExpenseLineDetail",
                           AccountBasedExpenseLineDetail: { AccountRef: { value: "80", name: "Direct materials" }, CustomerRef: { value: "17" } } } ] }.freeze
      CREDIT = { Id: "401", TxnDate: "2026-11-21", VendorRef: { value: "56", name: "Synthetic Gas" },
                 Line: [ { Id: "1", Amount: 43.22, DetailType: "AccountBasedExpenseLineDetail",
                           AccountBasedExpenseLineDetail: { AccountRef: { value: "80", name: "Direct materials" }, CustomerRef: { value: "17" } } } ] }.freeze
      INVOICE = { Id: "900", DocNumber: "1009", TxnDate: "2026-11-24", TotalAmt: 33651.2, Balance: 33651.2, CustomerRef: { value: "17" } }.freeze
      VENDORS = [ { Id: "60", DisplayName: "Synthetic Pipe", WebAddr: { URI: "https://pipe.example" }, Active: true },
                  { Id: "56", DisplayName: "Synthetic Gas", PrimaryEmailAddr: { Address: "ap@gas.example" }, Active: true },
                  { Id: "70", DisplayName: "A Person", PrimaryEmailAddr: { Address: "someone@gmail.com" }, Active: false } ].freeze

      setup do
        with_quickbooks_env { quickbooks_tokens([ 200, quickbooks_grant(access_token: "a-page") ]) }
        store_quickbooks(company_name: "Commercial Welding LLC")
        _row, @secret = AppCredential.issue!(app_slug: "commercial-welding", purpose: "qbo-read")
        @queries = []
        rows = { "Bill" => [ BILL ], "Purchase" => [ CARD, REFUND ], "VendorCredit" => [ CREDIT ], "Invoice" => [ INVOICE ], "Vendor" => VENDORS }
        Quickbooks::Reader.http = lambda do |url, _token|
          statement = URI.decode_www_form(URI(url).query).to_h.fetch("query")
          @queries << statement
          entity = statement[/from (\w+)/, 1]
          [ 200, JSON.generate(QueryResponse: { entity => rows.fetch(entity, []) }) ]
        end
      end

      teardown { reset_quickbooks_connect }

      def headers(secret = @secret) = { "Authorization" => "Bearer #{secret}" }

      def get_actuals(**params)
        with_quickbooks_env { get api_v1_quickbooks_project_actuals_path, params: { customer_id: "17", since: "2026-11-01" }.merge(params), headers: headers }
      end

      test "[integration] project_actuals returns the project's cost lines, netted credits, and invoices" do
        get_actuals
        assert_response :ok
        body = response.parsed_body

        assert_equal %w[purchase bill purchase vendor_credit], body["lines"].map { _1["txn"] }
        assert_equal %w[1541.77 343.22 -41.77 -43.22], body["lines"].map { _1["amount"] }
        assert_equal [ "Synthetic Pipe", "Synthetic Gas" ], body["lines"].first(2).map { _1["vendor"] }
        assert_equal [ "60", "56" ], body["lines"].first(2).map { _1["vendor_id"] }
        assert_equal "CreditCard", body["lines"].first["payment_type"]
        assert_equal "Argon", body["lines"].second["memo"]
        assert_equal [ { "id" => "900", "number" => "1009", "date" => "2026-11-24", "total" => "33651.2", "balance" => "33651.2" } ], body["invoices"]
        assert_includes @queries.first, "select * from Bill where TxnDate >= '2026-11-01'"
        assert_includes @queries.last, "select * from Invoice where CustomerRef = '17'"
      end

      test "[integration] vendors lists the vendor table's seed, with a website from WebAddr or a business email" do
        with_quickbooks_env { get api_v1_quickbooks_vendors_path, headers: headers }
        assert_response :ok
        vendors = response.parsed_body["vendors"]

        assert_equal [ "A Person", "Synthetic Gas", "Synthetic Pipe" ], vendors.map { _1["name"] }
        assert_equal [ nil, "https://gas.example", "https://pipe.example" ], vendors.map { _1["website"] }
        assert_equal [ false, true, true ], vendors.map { _1["active"] }
      end

      test "[integration] a bad customer id or date is refused before Intuit is asked" do
        get_actuals(customer_id: "17 or 1=1")
        assert_response :unprocessable_entity
        get_actuals(since: "yesterday")
        assert_response :unprocessable_entity
        assert_empty @queries
      end

      test "[guard] no credential, another purpose's credential, or an unlisted app is refused" do
        get api_v1_quickbooks_vendors_path
        assert_response :unauthorized

        _row, chat = AppCredential.issue!(app_slug: "commercial-welding", purpose: "agent-chat")
        get api_v1_quickbooks_vendors_path, headers: headers(chat)
        assert_response :unauthorized

        _row, invoice = AppCredential.issue!(app_slug: "commercial-welding", purpose: "qbo-invoice")
        get api_v1_quickbooks_vendors_path, headers: headers(invoice)
        assert_response :unauthorized

        _row, other = AppCredential.issue!(app_slug: "turf-monster", purpose: "qbo-read")
        get api_v1_quickbooks_vendors_path, headers: headers(other)
        assert_response :forbidden
        assert_empty @queries
      end

      test "[guard] the window is GET only: no write verb reaches it" do
        %i[post put patch delete].each do |verb|
          send(verb, "/api/v1/quickbooks/project_actuals", params: { customer_id: "17" }, headers: headers)
          assert_includes [ 404, 405 ], response.status, "#{verb.upcase} must not route"
        end
        quickbooks_routes = Rails.application.routes.routes.select { _1.path.spec.to_s.start_with?("/api/v1/quickbooks") }
        reads, writes = quickbooks_routes.partition { _1.defaults[:controller] == "api/v1/quickbooks_reads" }
        assert_equal [ "GET" ], reads.map(&:verb).uniq
        assert_equal [ [ "POST", "api/v1/quickbooks_invoices", "create" ] ], writes.map { [ _1.verb, *_1.defaults.values_at(:controller, :action) ] },
                     "the invoice create is the only QuickBooks write routed"
        assert_empty @queries
      end

      test "[integration] a company the hub has not connected answers 503" do
        QuickbooksConnection.delete_all
        get_actuals
        assert_response :service_unavailable
        assert_equal "NOT_CONNECTED", response.parsed_body["error_code"]
      end
    end
  end
end

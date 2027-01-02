require "test_helper"
require "support/quickbooks_connect_fakes"

module Api
  module V1
    # [integration] A satellite creates one invoice in its own QuickBooks company
    # (Api::V1::QuickbooksInvoicesController, Quickbooks::InvoiceCreation). The
    # fake company below behaves as Intuit does where it matters: it answers a
    # repeated requestid with the first answer, and refuses a number in use.
    class QuickbooksInvoicesControllerTest < ActionDispatch::IntegrationTest
      include QuickbooksConnectFakes

      ASK = { request_id: "11111111-aaaa-4bbb-8ccc-000000000001", customer_id: "7017", amount: "7300.00", percent: "50", contract_price: "14600.00",
              description: "Welding Services (Checkpoint payment, 50%)", asked_by: "admin@example.com" }.freeze

      setup do
        with_quickbooks_env { quickbooks_tokens([ 200, quickbooks_grant(access_token: "a-page") ]) }
        store_quickbooks(company_name: "Commercial Welding LLC")
        _row, @secret = AppCredential.issue!(app_slug: "commercial-welding", purpose: "qbo-invoice")
        @posts = []
        @by_requestid = {}
        @rows = {
          "Preferences" => [ { SalesFormsPrefs: { CustomTxnNumbers: true, DefaultCustomerMessage: "Thank you." } } ],
          "Customer" => [ { Id: "7017", DisplayName: "Synthetic Job", Active: true, IsProject: true } ],
          "Item" => [ { Id: "702", Name: "Welding Services (Fixed Bid)", Active: true } ],
          "Term" => [ { Id: "705", Name: "Due on receipt", Active: true } ],
          "Invoice" => [ { Id: "1", DocNumber: "5036" }, { Id: "2", DocNumber: "5009" }, { Id: "3", DocNumber: "API-TEST-1" }, { Id: "4", DocNumber: "20261124" } ],
          "SalesReceipt" => [ { Id: "5", DocNumber: "5040" } ]
        }
        Quickbooks::Reader.http = lambda do |url, _token|
          statement = URI.decode_www_form(URI(url).query).to_h.fetch("query")
          entity = statement[/from (\w+)/, 1]
          rows = @rows.fetch(entity, [])
          rows = rows.select { _1[:Name] == statement[/Name = '(.+?)'/, 1] } if statement.include?("Name = ")
          rows = rows.select { _1[:Id] == statement[/Id = '(.+?)'/, 1] } if entity == "Customer"
          [ 200, JSON.generate(QueryResponse: { entity => rows }), "1-read" ]
        end
        intuit { |payload| book(payload) }
      end

      teardown { reset_quickbooks_connect }

      # The fake create: `answer` decides what a NEW requestid gets.
      def intuit(&answer)
        Quickbooks::InvoiceWriter.http = lambda do |url, _token, payload|
          id = URI.decode_www_form(URI(url).query).to_h.fetch("requestid")
          @posts << [ id, payload ]
          @by_requestid[id] ||= answer.call(payload)
        end
      end

      # Puts the invoice on the books, or refuses a number in use.
      def book(payload)
        if @rows["Invoice"].any? { _1[:DocNumber] == payload["DocNumber"] }
          return [ 400, JSON.generate(Fault: { Error: [ { Message: "Duplicate Document Number Error", code: "6140" } ] }), "1-dup" ]
        end

        total = payload["Line"].sum { _1["Amount"] }
        row = payload.symbolize_keys.merge(Id: (900 + @rows["Invoice"].size).to_s, TotalAmt: total, Balance: total)
        @rows["Invoice"] += [ row ]
        [ 200, JSON.generate(Invoice: row), "1-made" ]
      end

      def booked = @rows["Invoice"].select { _1[:PrivateNote] }

      def ask(secret: @secret, **params)
        with_quickbooks_env do
          post api_v1_quickbooks_invoices_path, params: ASK.merge(params).compact, headers: { "Authorization" => "Bearer #{secret}" }, as: :json
        end
        response.parsed_body
      end

      test "[integration] a percent of the contract price becomes one unsent invoice with the next free number" do
        invoice = ask["invoice"]
        assert_response :created
        assert_equal({ "number" => "5041", "total" => "7300.0", "balance" => "7300.0", "customer_id" => "7017", "customer_name" => "Synthetic Job",
                       "intuit_tid" => "1-made", "sent" => false },
                     invoice.slice("number", "total", "balance", "customer_id", "customer_name", "intuit_tid", "sent"))
        assert_equal booked.sole[:Id], invoice["id"]
        assert_equal Time.current.in_time_zone("America/Denver").to_date.iso8601, invoice["date"]

        payload = @posts.sole.last
        line = payload["Line"].sole
        assert_equal({ "ItemRef" => { "value" => "702" }, "Qty" => 0.5, "UnitPrice" => 14_600.0, "TaxCodeRef" => { "value" => "NON" } }, line["SalesItemLineDetail"])
        assert_equal [ 7300.0, ASK[:description] ], line.values_at("Amount", "Description")
        assert_equal({ "value" => "7017" }, payload["CustomerRef"])
        assert_equal({ "value" => "705" }, payload["SalesTermRef"])
        assert_equal({ "value" => "Thank you." }, payload["CustomerMemo"])
        assert_equal %w[NotSet NotSet], payload.values_at("EmailStatus", "PrintStatus")
        assert_equal [ false, false ], payload.values_at("AllowOnlineCreditCardPayment", "AllowOnlineACHPayment")

        row = QuickbooksInvoiceRequest.sole
        assert row.created?
        assert_equal [ "commercial-welding", "admin@example.com", "1-made", nil ], [ row.app_slug, row.asked_by, row.intuit_tid, row.claimed_until ]
      end

      test "[integration] a plain amount is quantity 1 at that price" do
        ask(amount: "1234.56", percent: nil, contract_price: nil)
        assert_response :created
        detail = @posts.sole.last["Line"].sole["SalesItemLineDetail"]
        assert_equal [ 1.0, 1234.56 ], detail.values_at("Qty", "UnitPrice")
      end

      test "[integration] the same request id again returns the same invoice and asks Intuit nothing" do
        first = ask["invoice"]
        again = ask["invoice"]
        assert_response :ok
        assert_equal first, again
        assert_equal 1, @posts.size
        assert_equal 1, booked.size
      end

      test "[integration] an answer lost after Intuit made the invoice: the retry finds it, and makes no second one" do
        intuit { |payload| book(payload); raise Quickbooks::InvoiceWriter::Uncertain, "Intuit's answer was lost: Net::ReadTimeout" }
        assert_equal "QUICKBOOKS_UNCERTAIN", ask["error_code"]
        assert_response :service_unavailable
        assert QuickbooksInvoiceRequest.sole.sent?
        assert_equal "QuickbooksInvoiceRequest", ErrorLog.order(:id).last.target_type

        invoice = ask["invoice"]
        assert_response :created
        assert_equal booked.sole[:Id], invoice["id"]
        assert_equal 1, @posts.size, "found by its marker; nothing is posted again"
      end

      test "[integration] an answer lost before the invoice shows: the retry resends the same payload under the same requestid" do
        intuit { |_| [ 503, "{}", "1-down" ] }
        ask
        assert_response :service_unavailable
        @by_requestid.clear
        intuit { |payload| book(payload) }
        travel 1.day do
          ask
        end
        assert_response :created
        assert_equal 2, @posts.size
        assert_equal @posts.first, @posts.last, "same requestid, same body, same date and number"
      end

      test "[integration] a resend refused for rate or access stays uncertain, never 'nothing was made'" do
        intuit { |_| [ 503, "{}", nil ] }
        ask
        @by_requestid.clear
        intuit { |_| [ 429, "{}", nil ] }
        assert_equal "QUICKBOOKS_UNCERTAIN", ask["error_code"]
        assert QuickbooksInvoiceRequest.sole.sent?
      end

      test "[integration] a number somebody took first is refused by Intuit, and the next one is used" do
        taken = false
        intuit do |payload|
          @rows["Invoice"] += [ { Id: "77", DocNumber: "5041" } ] unless taken
          taken = true
          book(payload)
        end
        assert_equal "5042", ask["invoice"]["number"]
        assert_equal 2, @posts.map(&:first).uniq.size, "a new attempt has a new requestid: Intuit would repeat the refusal"
        assert_equal 1, booked.size
      end

      test "[integration] with custom numbers off, QuickBooks numbers the invoice itself" do
        @rows["Preferences"] = [ { SalesFormsPrefs: { CustomTxnNumbers: false } } ]
        ask
        assert_response :created
        refute @posts.sole.last.key?("DocNumber")
      end

      test "[integration] a missing item, term or customer is refused in plain words with nothing sent, and a retry works once it is fixed" do
        { "Item" => "no active service item named \"Welding Services (Fixed Bid)\"", "Term" => "no active payment terms named \"Due on receipt\"",
          "Customer" => "no active customer or project 7017" }.each do |entity, words|
          kept = @rows.delete(entity)
          body = ask
          assert_response :unprocessable_entity
          assert_equal "QUICKBOOKS_REFUSED", body["error_code"]
          assert_includes body["error"], words
          @rows[entity] = kept
        end
        assert_empty @posts
        ask
        assert_response :created
      end

      test "[integration] two active items of that name are refused rather than guessed" do
        @rows["Item"] += [ { Id: "9", Name: "Welding Services (Fixed Bid)", Active: true } ]
        assert_includes ask["error"], "more than one active item"
        assert_empty @posts
      end

      test "[integration] Intuit's refusal says nothing was made, in Intuit's words" do
        intuit { |_| [ 400, JSON.generate(Fault: { Error: [ { Message: "Business Validation Error", code: "6000" } ] }), "1-no" ] }
        body = ask
        assert_response :unprocessable_entity
        assert_equal "QUICKBOOKS_REFUSED", body["error_code"]
        assert_includes body["error"], "Business Validation Error"
        assert QuickbooksInvoiceRequest.sole.refused?
      end

      test "[integration] a read that fails before the send made nothing" do
        Quickbooks::Reader.http = ->(*) { [ 500, "{}", nil ] }
        assert_equal "QUICKBOOKS_UNAVAILABLE", ask["error_code"]
        assert_response :service_unavailable
        assert_empty @posts
        assert QuickbooksInvoiceRequest.sole.asked?
      end

      test "[integration] a request id used for another invoice, or held by a call under way, answers 409" do
        ask
        assert_equal "REQUEST_MISMATCH", ask(amount: "1460.00", percent: "10")["error_code"]
        assert_response :conflict

        other = "22222222-aaaa-4bbb-8ccc-000000000002"
        intuit do |_|
          assert_equal "IN_PROGRESS", nested_ask(other)
          [ 503, "{}", nil ]
        end
        ask(request_id: other)
        assert_equal 2, @posts.size, "the second click reached no create"
      end

      test "[integration] a call whose reads outlast its claim sends nothing, and the retry beside it makes the one invoice" do
        answer = Quickbooks::Reader.http
        reads = 0
        Quickbooks::Reader.http = lambda do |url, token|
          if (reads += 1) == 7 # the first call's last read: it hangs until its claim has lapsed
            travel 3.minutes
            assert_nil nested_ask(ASK[:request_id]), "the retry is taken, and makes it"
          end
          answer.call(url, token)
        end
        assert_equal "QUICKBOOKS_UNCERTAIN", ask["error_code"], "the row was sent by the other call"
        assert_equal [ 1, 1 ], [ @posts.size, booked.size ]
        assert QuickbooksInvoiceRequest.sole.created?
        assert_equal booked.sole[:Id], ask["invoice"]["id"]
      end

      test "[integration] a call too slow to send says nothing was made, and frees the request" do
        answer = Quickbooks::Reader.http
        Quickbooks::Reader.http = ->(url, token) { travel 20.seconds; answer.call(url, token) }
        assert_equal "QUICKBOOKS_UNAVAILABLE", ask["error_code"]
        assert_empty @posts
        Quickbooks::Reader.http = answer
        ask
        assert_response :created
      end

      test "[integration] a call that finds its claim taken over neither ends that claim nor rewrites the row" do
        answer = Quickbooks::Reader.http
        theirs = nil
        Quickbooks::Reader.http = lambda do |url, token|
          unless theirs
            travel 3.minutes # this call's claim lapses, and another call takes the row and sends
            other = QuickbooksInvoiceRequest.sole
            assert other.claim!
            other.update_held(status: "sent")
            theirs = other.claimed_until
          end
          answer.call(url, token)
        end
        assert_equal "QUICKBOOKS_UNCERTAIN", ask["error_code"]
        assert_empty @posts
        assert_equal [ theirs, "sent" ], QuickbooksInvoiceRequest.pick(:claimed_until, :status)
        assert_equal "IN_PROGRESS", ask["error_code"], "a third call is kept out"
      end

      test "[integration] a token that took too long stops the call, a resend included" do
        intuit { |_| [ 503, "{}", nil ] }
        ask
        grant = Quickbooks::OAuthClient.http
        Quickbooks::OAuthClient.http = ->(*args) { travel 70.seconds; grant.call(*args) }
        Quickbooks::Reader.http = ->(*) { flunk "nothing is read after a late token" }
        assert_equal "QUICKBOOKS_UNCERTAIN", ask["error_code"]
        assert_equal 1, @posts.size
      end

      test "[integration] two connected companies of the configured name: nobody can say which, so nothing is made" do
        store_quickbooks(realm_id: "1234500000000002", company_name: "Commercial Welding LLC")
        body = ask
        assert_response :service_unavailable
        assert_equal "NOT_CONNECTED", body["error_code"]
        assert_match "More than one QuickBooks company", body["error"]
        assert_empty @posts
        assert_equal 0, QuickbooksInvoiceRequest.count
      end

      test "[integration] the request log names the request and nothing of the ask" do
        io = StringIO.new
        logger = ActionController::Base.logger
        ActionController::Base.logger = ActiveSupport::Logger.new(io)
        ask(customer_id: 7017, amount: 7300.0) # numbers, not strings
        line = io.string[/Parameters: .*/]
        assert_includes line, ASK[:request_id]
        assert_no_match(/7017|7300|14600|Checkpoint payment|admin@/, line)
        assert_equal 1, line.scan("request_id").size, "no second copy under a wrapper key"
      ensure
        ActionController::Base.logger = logger
      end

      # A second click while the first is at Intuit, through its own session.
      def nested_ask(request_id)
        session = open_session
        session.post api_v1_quickbooks_invoices_path, params: ASK.merge(request_id:), headers: { "Authorization" => "Bearer #{@secret}" }, as: :json
        session.response.parsed_body["error_code"]
      end

      test "[integration] a bad ask is refused before anything is saved or asked" do
        [ { request_id: "short" }, { customer_id: "7017 or 1=1" }, { amount: "0" }, { amount: "-5" }, { amount: "1e9" }, { amount: "10.001" },
          { amount: "1000000.01", percent: nil, contract_price: nil }, { percent: "0" }, { percent: "101" }, { percent: "50", contract_price: nil },
          { amount: "7300.01" }, { description: " " }, { asked_by: nil } ].each do |bad|
          assert_equal "INVALID", ask(**bad)["error_code"], bad.inspect
          assert_response :unprocessable_entity
        end
        assert_empty @posts
        assert_equal 0, QuickbooksInvoiceRequest.count
      end

      test "[guard] the read credential, no credential, or an app not on the write list creates nothing" do
        _row, read = AppCredential.issue!(app_slug: "commercial-welding", purpose: "qbo-read")
        ask(secret: read)
        assert_response :unauthorized
        ask(secret: "nope")
        assert_response :unauthorized
        _row, other = AppCredential.issue!(app_slug: "turf-monster", purpose: "qbo-invoice")
        ask(secret: other)
        assert_response :forbidden
        assert_empty @posts
      end

      test "[integration] a company the hub has not connected answers 503" do
        QuickbooksConnection.delete_all
        assert_equal "NOT_CONNECTED", ask["error_code"]
      end
    end
  end
end

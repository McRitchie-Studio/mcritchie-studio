require "net/http"
require "uri"
require "json"

module Quickbooks
  # Reads a connected QuickBooks Online company: its CompanyInfo, its
  # ProfitAndLoss report for a date range, its month-end balances and one
  # account's ledger. Every call is a GET with a bearer
  # access token; the Reader holds no write path, so nothing here can change a
  # company's books (the one write is Quickbooks::InvoiceWriter's). Intuit's error is said plainly ("Intuit answered 403: ...").
  #
  # The API host follows the connection's environment (sandbox or production).
  # Every request names minorversion=75: Intuit retired minor versions 1-74 in
  # August 2025 and serves 75 to anything older, so 75 is the floor and the
  # schema these readers parse.
  #
  # The access token comes from OAuthClient.access_token (one refresh, under
  # the row's lock) the first time a Reader needs it, and lives only as long as
  # the Reader. A caller that already holds a fresh access token (the callback,
  # straight from the code exchange) passes `token:`, `realm_id:` and
  # `environment:` and spends no refresh.
  #
  # INTUIT_TID. Intuit stamps every answer with an `intuit_tid` header, the id
  # its support asks for. The Reader keeps the last one (#last_intuit_tid) and
  # names it in its error, so a failed read can be traced at Intuit.
  class Reader
    API_URLS = { "sandbox" => "https://sandbox-quickbooks.api.intuit.com",
                 "production" => "https://quickbooks.api.intuit.com" }.freeze
    MINOR_VERSION = 75

    Company = Struct.new(:name, :legal_name, :country, :fiscal_year_start_month, keyword_init: true)
    # One top-level block of the report: Income, Expenses, NetIncome, ...
    Section = Struct.new(:group, :name, :total, keyword_init: true)
    ProfitAndLoss = Struct.new(:start_date, :end_date, :currency, :basis, :sections, keyword_init: true) do
      def net_income = sections.find { _1.group == "NetIncome" }&.total
      def empty? = sections.empty?
    end

    class << self
      # Stand-in for every read: (url, access_token) -> [status, body]. nil
      # means Intuit itself. Set in tests, the e2e lane and a local demo only.
      attr_accessor :http
    end

    attr_reader :realm_id, :environment, :last_intuit_tid

    def initialize(connection = nil, token: nil, realm_id: nil, environment: nil, oauth: OAuthClient)
      raise ArgumentError, "a Reader needs a connection or an access token and realm id" if connection.nil? && (token.nil? || realm_id.blank?)

      @connection = connection
      @token = token
      @realm_id = (realm_id || connection.realm_id).to_s
      @environment = (environment || connection&.environment).to_s
      raise ArgumentError, "unknown QuickBooks environment #{@environment.inspect}" unless API_URLS.key?(@environment)

      @oauth = oauth
    end

    def base_url = "#{API_URLS.fetch(environment)}/v3/company/#{ERB::Util.url_encode(realm_id)}"

    def company_info
      info = get_json("/companyinfo/#{ERB::Util.url_encode(realm_id)}")["CompanyInfo"] || {}
      Company.new(name: info["CompanyName"].presence, legal_name: info["LegalName"].presence,
                  country: info["Country"].presence, fiscal_year_start_month: info["FiscalYearStartMonth"].presence)
    end

    # The ProfitAndLoss report from start_date to end_date (Dates), totals per
    # top-level section. accounting_method: "Accrual" or "Cash"; nil leaves
    # the company's own preference.
    def profit_and_loss(start_date:, end_date:, accounting_method: nil)
      start_date, end_date = start_date.to_date, end_date.to_date
      raise ArgumentError, "the report ends before it starts" if end_date < start_date
      raise ArgumentError, "accounting_method is Accrual or Cash" unless [ nil, "Accrual", "Cash" ].include?(accounting_method)

      query = { start_date: start_date.iso8601, end_date: end_date.iso8601, accounting_method: }.compact
      json = get_json("/reports/ProfitAndLoss", query)
      header = json["Header"] || {}
      options = Array(header["Option"]).to_h { [ _1["Name"], _1["Value"] ] }
      sections = options["NoReportData"] == "true" ? [] : Array(json.dig("Rows", "Row")).filter_map { section(_1) }
      ProfitAndLoss.new(start_date: parse_date(header["StartPeriod"]) || start_date, end_date: parse_date(header["EndPeriod"]) || end_date,
                        currency: header["Currency"].presence, basis: header["ReportBasis"].presence, sections:)
    end

    # { account id => cents } from the BalanceSheet report on one day, in each
    # account's own sign (a card's balance owed is positive). An account the
    # report leaves out holds zero. Account#CurrentBalance is today's figure, so
    # it cannot answer for a month end.
    def account_balances(as_of:)
      day = as_of.to_date.iso8601
      json = get_json("/reports/BalanceSheet", start_date: day, end_date: day, accounting_method: "Accrual")
      report_rows(json).each_with_object({}) do |cells, balances|
        id, value = cells.first&.dig("id").presence, amount(cells.last&.dig("value"))
        balances[id] = cents(value) if id && value
      end
    end

    # One account's GeneralLedger lines, in the account's own sign. Intuit
    # answers the columns in its own order, whatever order is asked, so each is
    # found by its ColKey; a missing one raises rather than shifting the rest.
    LEDGER_COLUMNS = { date: "tx_date", type: "txn_type", name: "name", split: "split_acc", cleared: "is_cleared", cents: "subt_nat_amount" }.freeze

    def ledger(account_id:, start_date:, end_date:)
      json = get_json("/reports/GeneralLedger", start_date: start_date.to_date.iso8601, end_date: end_date.to_date.iso8601,
                                                account: account_id, accounting_method: "Accrual", columns: LEDGER_COLUMNS.values.join(","))
      keys = Array(json.dig("Columns", "Column")).map { |c| Array(c["MetaData"]).find { _1["Name"] == "ColKey" }&.dig("Value") }
      rows = report_rows(json, headers: false)
      at = LEDGER_COLUMNS.transform_values { |key| keys.index(key) }
      raise OAuthClient::Error, "the GeneralLedger report came back without #{at.select { _2.nil? }.keys.join(', ')}" if rows.any? && at.value?(nil)

      rows.filter_map do |cells|
        date = parse_date(cells[at[:date]]&.dig("value")) or next # the "Beginning Balance" row
        text = at.slice(:type, :name, :split, :cleared).transform_values { |i| cells[i]&.dig("value").to_s }
        { date:, id: cells[at[:type]]&.dig("id").presence, cents: cents(amount(cells[at[:cents]]&.dig("value")) || 0), **text }
      end
    end

    # SELECT_ONLY: the Accounting API's query language reads only, but the Reader
    # still refuses anything that is not one plain SELECT, so no caller can pass
    # a statement through it. Pages by STARTPOSITION/MAXRESULTS and returns every
    # row of `entity` (Bill, Purchase, Vendor, ...) as Intuit sent it.
    SELECT_ONLY = /\Aselect \* from (?<entity>[A-Z][A-Za-z]{1,40})(?: where [^;]{1,500}?)?\z/
    QUERY_PAGE = 1000
    QUERY_PAGES = 20

    def query(statement)
      statement = statement.to_s.strip.squeeze(" ")
      match = SELECT_ONLY.match(statement) or raise ArgumentError, "the Reader runs one plain SELECT, nothing else"

      entity = match[:entity]
      (0...QUERY_PAGES).each_with_object([]) do |page, rows|
        batch = Array(get_json("/query", query: "#{statement} startposition #{(page * QUERY_PAGE) + 1} maxresults #{QUERY_PAGE}")
                        .dig("QueryResponse", entity))
        rows.concat(batch)
        break rows if batch.size < QUERY_PAGE
      end
    end

    private

    def section(row)
      cells = row.dig("Summary", "ColData") or return nil
      name = cells.first&.dig("value").presence || row.dig("Header", "ColData", 0, "value").presence || row["group"].to_s
      Section.new(group: row["group"].presence, name:, total: amount(cells.last&.dig("value")))
    end

    # Every row's cells, depth first. A parent account's own balance sits in its
    # section's header, so the balance sheet reads headers too.
    def report_rows(node, headers: true)
      Array(node.dig("Rows", "Row")).flat_map do |row|
        [ row["ColData"], (row.dig("Header", "ColData") if headers) ].compact + report_rows(row, headers:)
      end
    end

    def cents(value) = (value * 100).round.to_i

    def amount(value)
      BigDecimal(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def parse_date(value)
      value.present? ? Date.iso8601(value.to_s) : nil
    rescue Date::Error
      nil
    end

    def token = (@token ||= @oauth.access_token(@connection))

    # The JSON of a 200, or OAuthClient::Error with Intuit's message.
    def get_json(path, query = {})
      url = "#{base_url}#{path}?#{URI.encode_www_form(query.merge(minorversion: MINOR_VERSION))}"
      status, body, @last_intuit_tid = get(url, token)
      json = JSON.parse(body.to_s) rescue {}
      json = {} unless json.is_a?(Hash)
      raise OAuthClient::Error, "Intuit answered #{status}: #{fault(json)}#{" (intuit_tid #{@last_intuit_tid})" if @last_intuit_tid.present?}" unless status == 200

      json
    end

    def fault(json)
      error = Array((json["Fault"] || json["fault"] || {}).then { _1["Error"] || _1["error"] }).first || {}
      error["Message"] || error["message"] || json["error"] || "no detail"
    end

    # [status, body, intuit_tid]. A stand-in may answer two elements.
    def get(url, token)
      return self.class.http.call(url, token) if self.class.http

      uri = URI(url)
      request = Net::HTTP::Get.new(uri)
      request["Authorization"] = "Bearer #{token}"
      request["Accept"] = "application/json"
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) { _1.request(request) }
      [ response.code.to_i, response.body, response["intuit_tid"].presence ]
    rescue *OAuthClient::NETWORK_ERRORS => e
      raise OAuthClient::Error, "Intuit could not be reached: #{e.class}"
    end
  end
end

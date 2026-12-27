module Quickbooks
  # What one QuickBooks project (a Customer row, IsProject) has actually cost and
  # billed, for a satellite's "Time and Materials" card (commercial-welding
  # Shop::ExpectedVsActual; GET /api/v1/quickbooks/project_actuals). Read only:
  # every call is a Quickbooks::Reader SELECT.
  #
  #   lines     every Bill, Purchase (card, cash, check) and VendorCredit line
  #             whose line CustomerRef is the project. A vendor credit, and a
  #             card purchase marked Credit (a refund), count negative, so a sum
  #             nets them.
  #   invoices  the project's Invoices: number, date, total, balance.
  #
  # Intuit's query language cannot filter on a line's CustomerRef, so the
  # transactions dated on or after `since` are read and their lines filtered
  # here. A small shop's year is a few pages.
  class ProjectActuals
    COST_ENTITIES = %w[Bill Purchase VendorCredit].freeze
    CUSTOMER_ID = /\A\d{1,20}\z/
    DEFAULT_SINCE = 400.days

    def initialize(reader, customer_id:, since: nil)
      @reader = reader
      @customer_id = customer_id.to_s
      raise ArgumentError, "customer_id must be a QuickBooks id (digits)" unless CUSTOMER_ID.match?(@customer_id)

      @since = (since.presence && Date.iso8601(since.to_s)) || (Date.current - DEFAULT_SINCE)
    rescue Date::Error
      raise ArgumentError, "since must be YYYY-MM-DD"
    end

    def call
      lines = COST_ENTITIES.flat_map do |entity|
        @reader.query("select * from #{entity} where TxnDate >= '#{@since.iso8601}'").flat_map { lines_of(entity, _1) }
      end
      invoices = @reader.query("select * from Invoice where CustomerRef = '#{@customer_id}'").map { invoice(_1) }
      { "customer_id" => @customer_id, "since" => @since.iso8601, "lines" => lines.sort_by { [ _1["date"].to_s, _1["id"] ] },
        "invoices" => invoices.sort_by { _1["date"].to_s }, "read_at" => Time.current.utc.iso8601 }
    end

    private

    def lines_of(entity, txn)
      sign = entity == "VendorCredit" || (entity == "Purchase" && txn["Credit"]) ? -1 : 1
      vendor = entity == "Purchase" ? txn["EntityRef"] : txn["VendorRef"]
      Array(txn["Line"]).filter_map do |line|
        detail = line["AccountBasedExpenseLineDetail"] || line["ItemBasedExpenseLineDetail"]
        next unless detail && detail.dig("CustomerRef", "value").to_s == @customer_id

        account = detail.dig("AccountRef", "name") || (detail["ItemRef"] && "Item: #{detail.dig('ItemRef', 'name')}")
        { "txn" => entity.underscore, "id" => "#{txn['Id']}-#{line['Id'] || line['LineNum']}", "date" => txn["TxnDate"],
          "vendor" => vendor&.dig("name").to_s, "vendor_id" => vendor&.dig("value")&.to_s, "account" => account.to_s,
          "amount" => (BigDecimal(line["Amount"].to_s) * sign).to_s("F"),
          "payment_type" => (txn["PaymentType"] if entity == "Purchase"), "memo" => line["Description"].presence || txn["PrivateNote"].presence }
      end
    end

    def invoice(row)
      { "id" => row["Id"].to_s, "number" => row["DocNumber"].to_s, "date" => row["TxnDate"],
        "total" => BigDecimal(row["TotalAmt"].to_s).to_s("F"), "balance" => BigDecimal(row["Balance"].to_s).to_s("F") }
    end
  end
end

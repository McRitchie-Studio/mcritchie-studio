# frozen_string_literal: true

require "test_helper"
require_relative "../../support/books_fixtures"
require_relative "../../support/quickbooks_connect_fakes"

# Quickbooks::BooksAudit, the reconciliation behind `bin/books reconcile`. Every
# company, payee and figure is made up; no test reaches Intuit.
class Quickbooks::BooksAuditTest < ActiveSupport::TestCase
  include BooksFixtures
  include QuickbooksConnectFakes

  Conn = Struct.new(:company_name, :accounts, :failure)

  # Quickbooks::Reader's three reads, over a hash of accounts.
  class FakeReader
    def initialize(conn) = @conn = conn

    def account_balances(as_of:)
      raise Quickbooks::OAuthClient::Error, @conn.failure if @conn.failure

      @conn.accounts.to_h { |a| [ a[:id], a[:balance] ] }
    end

    def query(_) = @conn.accounts.map { |a| { "Id" => a[:id], "Name" => a[:name], "AccountType" => a[:type], "AccountSubType" => a[:sub] } }

    def ledger(account_id:, start_date:, end_date:)
      (@conn.accounts.find { |a| a[:id] == account_id }[:lines] || []).select { |l| l[:date].between?(start_date, end_date) }
    end
  end

  def line(date, type, cents, id: "1", name: "", split: "", cleared: "C") = { date: Date.parse(date), type:, id:, name:, split:, cleared:, cents: }

  def bank(balance, *lines, id: "10", name: "Savings  (1234)") = { id:, name:, type: "Bank", sub: "Checking", balance:, lines: }

  def company(name, *accounts, failure: nil) = Conn.new(name, accounts, failure)

  def audit(*companies, which: "all") = Quickbooks::BooksAudit.new("2026-01", connections: companies, config: books_config, reader: FakeReader).call(which)

  def statement!(closing, to: "2026-01-31")
    book_statement!(account: "savings", from: "2026-01-01", to:, opening: 0, lines: [ [ "2026-01-05", closing, "DEPOSIT", "revenue", nil ] ])
  end

  test "[unit] a balance ties, is off by the difference, or has no statement" do
    balance = -> { audit(company("Acme LLC", bank(500_00))).dig("companies", 0, "balances", 0) }

    assert_equal "no_statement", balance.call["status"]
    statement!(500_00)
    assert_equal "ties", balance.call["status"]
    BookStatement.sole.update!(closing_cents: 450_00)
    assert_equal [ "off", 50_00 ], balance.call.values_at("status", "off_cents")
  end

  test "[unit] a statement that stops before month end proves nothing, and says how far it goes" do
    statement!(500_00, to: "2026-01-30")
    assert_equal [ "no_statement", "2026-01-30" ], audit(company("Acme LLC", bank(500_00))).dig("companies", 0, "balances", 0).values_at("status", "statements_through")
  end

  test "[unit] a card with no filed statement is listed, never dropped" do
    card = { id: "20", name: "Card (9999)", type: "Credit Card", sub: "CreditCard", balance: 80_00, lines: [] }
    assert_equal [ "Card (9999)", "no_statement" ], audit(company("Acme LLC", card)).dig("companies", 0, "balances", 0).values_at("account", "status")
  end

  test "[unit] an expense beside a bill payment for the same amount is one duplicate; each payment explains only one" do
    found = audit(company("Acme LLC", bank(0,
      line("2026-01-10", "Bill Payment (Check)", -75_00, id: "1", name: "Pipe Co"), line("2026-01-12", "Expense", -75_00, id: "2"),
      line("2026-01-13", "Expense", -75_00, id: "3")))).dig("companies", 0, "duplicates")

    assert_equal [ [ "2", "1", "Pipe Co" ] ], found.map { |d| [ d["added"]["id"], d["recorded"]["id"], d["name"] ] }
  end

  test "[unit] January still sees December: the audit reads a full year back" do
    found = audit(company("Acme LLC", bank(0,
      line("2025-12-10", "Bill Payment (Check)", -75_00, id: "1"), line("2025-12-12", "Expense", -75_00, id: "2")))).dig("companies", 0, "duplicates")
    assert_equal [ "2" ], found.map { |d| d["added"]["id"] }
  end

  test "[unit] the closest expense pairs with the payment, not the first one listed" do
    found = audit(company("Acme LLC", bank(0,
      line("2026-01-10", "Expense", -75_00, id: "2", name: "Pipe Co"), line("2026-01-12", "Expense", -75_00, id: "3", name: "Pipe Co"),
      line("2026-01-12", "Bill Payment (Check)", -75_00, id: "1", name: "Pipe Co")))).dig("companies", 0)
    assert_equal [ "3" ], found["duplicates"].map { |d| d["added"]["id"] }
    assert_equal [ "2" ], found["paid_twice"].map { |d| d["added"]["id"] }, "the other bank line may be a real second payment"
  end

  test "[unit] the same amount over a week apart, or two plain expenses, is not a duplicate" do
    found = audit(company("Acme LLC", bank(0,
      line("2026-01-02", "Bill Payment (Check)", -75_00), line("2026-01-20", "Expense", -75_00),
      line("2026-01-05", "Expense", -5_00), line("2026-01-05", "Expense", -5_00)))).dig("companies", 0, "duplicates")
    assert_empty found
  end

  test "[unit] a card payment entered twice is found once, in the bank account it left" do
    card = { id: "20", name: "Card (9999)", type: "Credit Card", sub: "CreditCard", balance: 0,
             lines: [ line("2026-01-10", "Credit Card Payment", -40_00, id: "1"), line("2026-01-10", "Expense", -40_00, id: "2") ] }
    checking = bank(0, line("2026-01-10", "Credit Card Payment", -40_00, id: "1"), line("2026-01-10", "Expense", -40_00, id: "2"))
    assert_equal [ "Savings (1234)" ], audit(company("Acme LLC", checking, card)).dig("companies", 0, "duplicates").map { |d| d["account"] }
  end

  test "[unit] money between companies must show on both sides; a name suffix is the same party" do
    paid = company("Acme LLC", bank(0, line("2026-01-05", "Expense", -90_00, name: "Birch Farm LLC (Client)")))
    got = company("Birch Farm LLC", bank(0, line("2026-01-08", "Deposit", 90_00)))
    silent = company("Birch Farm LLC", bank(0))

    assert_empty audit(paid, got).dig("companies", 0, "intercompany")
    one_sided = audit(paid, silent).dig("companies", 0, "intercompany").sole
    assert_equal [ "Birch Farm LLC", -90_00, false ], one_sided.values_at("other", "cents", "in_transit")
  end

  test "[unit] one receipt answers for one payment, so the second of two equal payments is one-sided" do
    sent = ->(date, id) { line(date, "Expense", -90_00, id:, name: "Birch Farm LLC") }
    got = company("Birch Farm LLC", bank(0, line("2026-01-08", "Deposit", 90_00, name: "Acme LLC")))
    found = audit(company("Acme LLC", bank(0, sent.("2026-01-05", "1"), sent.("2026-01-08", "2"))), got)["companies"].map { |c| c["intercompany"] }
    assert_equal [ [ "2" ], [] ], found.map { |list| list.map { |i| i["line"]["id"] } }
  end

  test "[unit] a payment through Undeposited Funds counts once, and stays flagged while it sits there" do
    holding = { id: "30", name: "Undeposited funds", type: "Other Current Asset", sub: "UndepositedFunds", balance: 20_00, lines: [
      line("2026-01-05", "Payment", 90_00, name: "Acme LLC"), line("2026-01-08", "Deposit", -90_00), line("2026-01-10", "Payment", 20_00)
    ] }
    birch = company("Birch Farm LLC", bank(90_00, line("2026-01-08", "Deposit", 90_00, name: "Acme LLC", split: "Undeposited funds")), holding)
    acme = company("Acme LLC", bank(0, line("2026-01-05", "Expense", -90_00, name: "Birch Farm LLC")))
    report = audit(birch, acme)["companies"].first

    assert_empty report["intercompany"]
    assert_equal [ 20_00, 20_00 ], report["undeposited"].sole.values_at("cents", "aged_cents")
    assert_equal [ "Savings (1234)" ], report["balances"].map { |b| b["account"] }, "Undeposited Funds has no bank statement to tie to"
  end

  test "[unit] a bank account below zero is named" do
    assert_equal [ -3_00 ], audit(company("Acme LLC", bank(-3_00))).dig("companies", 0, "negative").map { |n| n["cents"] }
  end

  test "[unit] a company Intuit refuses is reported on its own, and the rest still run" do
    report = audit(company("Acme LLC", failure: "Intuit answered 401"), company("Birch Farm LLC", bank(1_00)))
    assert_equal "Intuit answered 401", report["companies"].first["error"]
    assert_equal 1, report["companies"].last["balances"].size
    assert_equal [ "Acme LLC" ], report["not_read"]
  end

  test "[unit] one company is picked by words of its name, and an unknown name lists the choices" do
    both = [ company("Acme LLC", bank(0)), company("Birch Farm LLC", bank(0)) ]
    assert_equal [ "Birch Farm LLC" ], audit(*both, which: "birch-farm")["companies"].map { |c| c["company"] }
    assert_match(/Acme LLC, Birch Farm LLC/, assert_raises(Quickbooks::BooksAudit::Error) { audit(*both, which: "zed") }.message)
  end

  test "[integration] bin/books reconcile answers through the export, every Intuit call a read" do
    statement!(500_00)
    col = ->(key) { { MetaData: [ { Name: "ColKey", Value: key } ] } }
    with_quickbooks_env do
      quickbooks_tokens
      store_quickbooks(company_name: "Acme LLC")
      quickbooks_reads(
        "/reports/BalanceSheet" => [ 200, { Rows: { Row: [ { Header: { ColData: [ { value: "Bank" }, { value: "" } ] }, Rows: { Row: [
          { ColData: [ { value: "Savings", id: "10" }, { value: "500.00" } ] } ] } } ] } } ],
        "/query" => [ 200, { QueryResponse: { Account: [ { Id: "10", Name: "Savings (1234)", AccountType: "Bank", AccountSubType: "Savings" } ] } } ],
        "/reports/GeneralLedger" => [ 200, { Columns: { Column: %w[tx_date txn_type name split_acc is_cleared subt_nat_amount].map(&col) }, Rows: { Row: [ { Rows: { Row: [
          { ColData: [ { value: "Beginning Balance" }, {}, {}, {}, {}, {} ] },
          { ColData: [ { value: "2026-01-05" }, { value: "Deposit", id: "7" }, { value: "" }, { value: "Sales" }, { value: "C" }, { value: "500.00" } ] } ] } } ] } } ]
      )
      answer = Books::Export.call({ "verb" => "reconcile", "entity" => "all", "month" => "2026-01" }, config: books_config)

      assert_equal "ties", answer.dig("companies", 0, "balances", 0, "status"), answer.inspect
      assert_equal 3, quickbooks_read_requests.size
      assert_match(/no connected QuickBooks company/, Books::Export.call({ "verb" => "reconcile", "entity" => "zed", "month" => "2026-01" }, config: books_config)["error"])
    end
  ensure
    reset_quickbooks_connect
  end
end

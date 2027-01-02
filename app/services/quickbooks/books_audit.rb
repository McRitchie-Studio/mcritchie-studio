# frozen_string_literal: true

module Quickbooks
  # The reconciliation behind `bin/books reconcile`: QuickBooks read against the
  # filed bank statements, and the connected companies read against each other.
  # It only reads (Reader holds GETs only) and it writes nothing here either.
  # SOP: docs/agents/agents/mack/sops/reconcile-the-books.md.
  #
  #   balances      each bank and card account's month-end balance against the
  #                 BookStatement that ends that day: ties, off, or no_statement
  #   duplicates    an expense and a bill payment, card payment or transfer for the
  #                 same amount out of the same account within a few days: a bank line
  #                 that was Added when it should have been Matched
  #   paid_twice    a further expense to that payee for that amount: two bank lines and
  #                 one recorded payment, so the vendor may really have been paid twice
  #   intercompany  money one company's books say went to or came from another
  #                 connected company, with no matching line in that company's books
  #   undeposited   money still in Undeposited Funds after UNDEPOSITED_DAYS
  #   negative      a bank account below zero in the books
  #
  # A finding is a question for a person, never proof: the API shows what is in the
  # books, not the bank lines still waiting For Review.
  class BooksAudit
    DUPLICATE_DAYS = 7
    INTERCOMPANY_DAYS = 10
    UNDEPOSITED_DAYS = 7
    # A full year back from the month, so January still sees December's findings.
    LOOK_BACK_MONTHS = 11
    ALREADY_RECORDED = /\A(Bill Payment|Credit Card Payment|Transfer)/
    ADDED = /\A(Expense|Check)\z/

    Error = Class.new(StandardError)

    # cash: cents into (+) or out of (-) the company, whatever the account's own sign.
    Line = Struct.new(:date, :type, :id, :name, :split, :cleared, :cash, keyword_init: true)
    Account = Struct.new(:id, :name, :kind, :balance, :lines, keyword_init: true) do
      def bank? = kind == "Bank"
      def last4 = name[/\((\d{4})\)/, 1]
    end
    Company = Struct.new(:name, :accounts, :error, keyword_init: true)

    def initialize(month, connections: QuickbooksConnection.order(:id).to_a, config: Books::Config.current, reader: Reader)
      @start, @end = Books.month_range(month)
      @month, @connections, @config, @reader = month, connections, config, reader
    end

    # which: "all", or words of a connected company's name ("studio", "east-49th").
    def call(which = "all")
      wanted = select(which)
      @companies = @connections.map { |c| load_company(c) }
      shown = @companies.select { |c| wanted.include?(c.name) }
      { "month" => @month, "companies" => shown.map { |c| report(c) },
        "not_read" => @companies.select(&:error).map(&:name) }
    end

    private

    def select(which)
      words = which.to_s.downcase.tr("-", " ").strip
      names = @connections.map(&:company_name)
      found = words == "all" ? names : names.select { |n| n.downcase.include?(words) }
      raise Error, "no connected QuickBooks company matches #{which.inspect} (have: #{names.join(', ')})" if found.empty? || words.empty?

      found
    end

    # One company Intuit will not answer for is reported on its own; the rest go on.
    def load_company(connection)
      reader = @reader.new(connection)
      balances = reader.account_balances(as_of: @end)
      accounts = reader.query("select * from Account").filter_map do |row|
        kind = kind_of(row) or next
        sign = kind == "Credit Card" ? -1 : 1
        lines = reader.ledger(account_id: row["Id"], start_date: @start.months_ago(LOOK_BACK_MONTHS), end_date: @end).map do |l|
          Line.new(**l.slice(:date, :type, :id, :name, :split, :cleared), cash: l[:cents] * sign)
        end
        Account.new(id: row["Id"], name: row["Name"].to_s.squish, kind:, balance: balances.fetch(row["Id"], 0), lines:)
      end
      Company.new(name: connection.company_name, accounts:)
    rescue OAuthClient::Error => e
      Company.new(name: connection.company_name, accounts: [], error: e.message)
    end

    def kind_of(row)
      return "Undeposited" if row["AccountSubType"] == "UndepositedFunds"

      row["AccountType"] if [ "Bank", "Credit Card" ].include?(row["AccountType"])
    end

    def report(company)
      return { "company" => company.name, "error" => company.error } if company.error

      money = company.accounts.reject { |a| a.kind == "Undeposited" }
      duplicates = money.to_h { |a| [ a, duplicates(a) ] }
      { "company" => company.name,
        "balances" => money.reject { |a| a.balance.zero? && a.lines.empty? }.map { |a| balance(a) },
        "duplicates" => duplicates.values.flatten,
        "paid_twice" => duplicates.flat_map { |a, found| paid_twice(a, found) },
        "intercompany" => intercompany(company),
        "undeposited" => company.accounts.select { |a| a.kind == "Undeposited" }.filter_map { |a| undeposited(a) },
        "negative" => money.select { |a| a.bank? && a.balance.negative? }.map { |a| { "account" => a.name, "cents" => a.balance } } }
    end

    def balance(account)
      statements = statements_for(account)
      closing = statements.find { |s| s.period_end == @end }&.closing_cents
      # A statement is filed as the bank prints it. Only bank statements are
      # filed today; a card's would have to be read for its sign first.
      closing = nil unless account.bank?
      { "account" => account.name, "kind" => account.kind, "books_cents" => account.balance, "statement_cents" => closing,
        "status" => closing.nil? ? "no_statement" : (closing == account.balance ? "ties" : "off"),
        "off_cents" => closing && (account.balance - closing),
        "statements_through" => statements.map(&:period_end).max&.iso8601,
        "uncleared" => account.lines.count { |l| l.cleared.blank? } }
    end

    def statements_for(account)
      owners = @config.entities.filter_map { |e| (a = account.last4 && e.account_for_last4(account.last4)) && [ e.key, a.key ] }
      return [] unless owners.one?

      BookStatement.for_entity(owners.sole.first).where(account_key: owners.sole.last).to_a
    end

    # Each recorded payment explains at most one added expense. The closest pairs
    # settle first (same payee, then fewest days apart), so a second expense for
    # the same amount cannot take the twin of a better match.
    def duplicates(account)
      added = account.lines.select { |l| l.type.match?(ADDED) && l.cash.negative? }
      recorded = account.lines.select { |l| l.type.match?(ALREADY_RECORDED) }
      pairs = added.product(recorded).select { |a, r| a.cash == r.cash && near?(a, r, DUPLICATE_DAYS) }
      taken = Set.new
      pairs.sort_by { |a, r| [ party(a.name) == party(r.name) ? 0 : 1, (a.date - r.date).abs, a.date, a.id.to_i ] }
           .select { |pair| pair.none? { |l| taken.include?(l.object_id) } && pair.each { |l| taken << l.object_id } }
           .sort_by { |a, _| [ a.date, a.id.to_i ] }
           .map { |a, r| pair(account, a, r) }
    end

    # Two plain expenses alone are not flagged (a usage bill charges the same
    # amount many times); a payment recorded against a bill is what makes a second one odd.
    def paid_twice(account, found)
      explained = found.map { |d| d["added"]["id"] }
      recorded = account.lines.select { |l| l.type.start_with?("Bill Payment") }
      account.lines.select { |l| l.type.match?(ADDED) && l.cash.negative? && explained.exclude?(l.id) }.filter_map do |a|
        r = recorded.find { |l| l.cash == a.cash && near?(a, l, DUPLICATE_DAYS) && a.name.present? && party(a.name) == party(l.name) }
        pair(account, a, r) if r
      end
    end

    def pair(account, added, recorded)
      { "account" => account.name, "cents" => added.cash.abs, "name" => added.name.presence || recorded.name,
        "added" => describe(added), "recorded" => describe(recorded) }
    end

    # Each line in the other books answers for one line here, earliest first: two
    # equal payments against one receipt leave one of them one-sided.
    def intercompany(company)
      others = @companies.reject { |c| c.name == company.name || c.error }
      unused = Hash.new { |h, c| h[c] = outside(c).map(&:last).sort_by(&:date) }.compare_by_identity
      outside(company).sort_by { |_, l| l.date }.filter_map do |account, line|
        other = others.find { |c| same_party?(line.name, c.name) } or next
        at = unused[other].index { |l| l.cash == -line.cash && near?(l, line, INTERCOMPANY_DAYS) }
        next if at && unused[other].delete_at(at)

        { "account" => account.name, "cents" => line.cash, "other" => other.name, "line" => describe(line),
          "in_transit" => (@end - line.date) < INTERCOMPANY_DAYS }
      end
    end

    # Undeposited Funds sees a payment first and the bank sees it again as a
    # Deposit; count it once, where it arrived.
    def outside(company)
      holding = company.accounts.select { |a| a.kind == "Undeposited" }.map(&:name)
      company.accounts.flat_map do |a|
        a.lines.reject { |l| a.kind == "Undeposited" ? l.cash.negative? : holding.include?(l.split.to_s.squish) }.map { |l| [ a, l ] }
      end
    end

    # "Commercial Welding LLC" and "Commercial Welding LLC (Client)" are one party.
    def same_party?(name, company) = name.present? && party(name).start_with?(party(company))

    def party(name) = name.to_s.downcase.gsub(/\(.*?\)|\b(llc|inc)\b|[[:punct:]]/, " ").squish

    # First in, first out: what arrived before the cutoff and has not left by month end.
    def undeposited(account)
      cutoff = @end - UNDEPOSITED_DAYS
      opening = account.balance - account.lines.sum(&:cash)
      arrived = opening + account.lines.select { |l| l.cash.positive? && l.date <= cutoff }.sum(&:cash)
      aged = arrived + account.lines.select { |l| l.cash.negative? }.sum(&:cash)
      { "account" => account.name, "cents" => account.balance, "aged_cents" => [ aged, 0 ].max } unless account.balance.zero?
    end

    def near?(one, two, days) = (one.date - two.date).abs <= days

    def describe(line) = { "id" => line.id, "type" => line.type, "date" => line.date.iso8601 }
  end
end

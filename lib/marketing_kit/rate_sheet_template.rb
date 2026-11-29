# frozen_string_literal: true

module MarketingKit
  # The Rate Sheet template (task kit-rate-sheet-template; Alex McRitchie 2026-11-28, from Commercial Welding's "2026
  # Rate Sheet and Terms": "we need a rate sheet template"). Two pages and no cover: the rates on the first, as titled
  # tables with a note line under each, and the brand's terms of service on the second, drawn as the proposal draws
  # them. Built when the spec has a rate_sheet section; its dark: true adds the Dark tone. With no sections in the
  # spec, every rate is a [field].
  #
  #   rate_sheet:
  #     title: 2026 Rate Sheet                 subtitle: Fabrication / Welding Services     effective: January 1, 2026
  #     sections:
  #       - title: Labor
  #         heads: [Service, Hourly rate|Weekdays, Overtime rate|Weekends, nights, holidays]
  #         rows: [[Welding and fabrication, $130|10 hours a day, $175|Beyond 10 hours a day]]
  #         notes: [Field work is charged door to door, with a 2-hour minimum.]
  #
  # A "|" in a head or a rate starts its small second line.
  class RateSheetTemplate < WordTemplate
    KIND = :rates

    DEFAULT_SECTIONS = [
      { title: "[Service group]", heads: ["[Service]", "[Rate]|[Unit or hours]", "[Overtime rate]|[When it applies]"],
        rows: [["[Service]", "[$0]", "[$0]"], ["[Service]", "[$0]", "[N/A]"]], notes: ["[Minimums, what time is charged, and what it includes]"] },
      { title: "[Fees]", heads: ["[Charge]", "[Charge]"], rows: [["[Fee]", "[$0 per day]"], ["[Fee]", "[$0 per delivery]"]], notes: [] }
    ].freeze

    def payload
      rs = @spec.rate_sheet || {}
      effective = rs[:effective].presence || "Month D, YYYY"
      frame({}).merge(
        kind: "rates",
        no_cover: true,
        motto: rs[:motto]&.upcase || @spec.proposal[:motto]&.upcase,
        header: "RATE SHEET  [Effective #{effective}]",
        headings: { rates: ["Rate sheet", rs[:title].presence || "[Year] Rate Sheet"],
                    terms: ["Terms of service", "Terms and conditions"] },
        cover: { number: "" },
        rates: { subtitle: rs[:subtitle].presence || "[What these rates cover]", effective: effective,
                 sections: sections(rs[:sections]), contact: contact },
        terms: terms(rs.fetch(:terms_of_service) { @spec.proposal[:terms_of_service] })
      )
    end

    private

    def sections(given)
      list = Array(given).presence || DEFAULT_SECTIONS
      list.map do |s|
        heads = Array(s[:heads]).map { |h| lines(h) }
        { title: s[:title].to_s, heads: heads, rows: Array(s[:rows]).map { |r| Array(r).map { |v| lines(v) } }, notes: Array(s[:notes]) }
      end
    end

    # "$130|10 hours a day" draws as the rate with a small grey line under it.
    # An empty value is one empty line, never none: the drawer reads line 0 of every cell (Carl's note on the rate sheet).
    def lines(value) = value.to_s.split("|").map(&:strip).presence || [""]

    # The proposal's contact line: phone | email.
    def contact = [@spec.contact[:phone], @spec.contact[:proposals_email] || @spec.contact[:email]].compact.join(" | ").presence
  end
end

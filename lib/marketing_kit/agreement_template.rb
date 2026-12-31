# frozen_string_literal: true

module MarketingKit
  # What the Services Agreement and the Lease Agreement share (task agreement-schedule-and-lease-templates): no cover;
  # the title, the date and the two parties, an optional terms table (the services and their price, or the premises and
  # the rent), the clauses drawn as the terms page draws them, and a signature block for each side. A subclass names
  # its section of the spec and its words; the section's own keys win. Clauses take the terms shape (groups of
  # [title, text]); none given leaves [fields].
  class AgreementTemplate < WordTemplate
    SCHEDULE_KEYS = %i[title heads rows total note].freeze

    # Checked on load, so a malformed table fails before anything is drawn.
    def self.validate_schedule!(schedule, label)
      return if schedule.nil?
      raise Error, "#{label}: schedule must be a mapping" unless schedule.is_a?(Hash)

      unknown = schedule.keys - SCHEDULE_KEYS
      raise Error, "#{label}: unknown schedule key #{unknown.join(', ')}" if unknown.any?

      rows = schedule[:rows]
      unless rows.is_a?(Array) && rows.any? && rows.all? { |r| r.is_a?(Array) && r.size == 2 }
        raise Error, "#{label}: schedule.rows must be a list of [name, text] pairs"
      end
      %i[heads total].each do |key|
        pair = schedule[key]
        raise Error, "#{label}: schedule.#{key} must be a pair" unless pair.nil? || (pair.is_a?(Array) && pair.size == 2)
      end
    end

    def payload
      s = section
      frame({}).merge(
        kind: "agreement",
        no_cover: true,
        motto: s[:motto]&.upcase || @spec.proposal[:motto]&.upcase,
        header: "#{words[:title].upcase}  #{other_name}",
        headings: { agreement: [words[:label], s[:title].presence || words[:title]] },
        cover: { number: "" },
        agreement: {
          lead: s[:lead].presence || words[:lead],
          parties: [[words[:brand_role], @spec.legal_name, s[:address].presence || @spec.contact[:address].presence || "[Mailing address]"],
                    [words[:other_role], other_name,
                     s.dig(:client, :address).presence || "[Mailing address]"]],
          after: s[:after].presence || words[:after],
          closing: s[:closing].presence || "The Parties agree to the terms above and have caused this Agreement to be signed " \
                                           "by their authorized officers.",
          signers: Array(s[:signers]).map(&:to_s).presence || [s.dig(:client, :name).presence || words[:other_role], @spec.legal_name]
        }.merge(schedule),
        clauses: terms(s[:clauses]) || placeholder_clauses
      )
    end

    private

    def other_name = section.dig(:client, :name).presence || "[#{words[:other_role]} name]"

    # No key at all when there is no table, so a spec without one draws exactly what it did before.
    def schedule
      sch = section[:schedule] || default_schedule or return {}

      { schedule: { title: sch[:title].presence || words[:schedule_title], heads: Array(sch[:heads]).map(&:to_s),
                    rows: sch[:rows].map { |r| r.map(&:to_s) }, total: sch[:total]&.map(&:to_s), note: sch[:note].presence }.compact }
    end

    def default_schedule = nil
    def placeholder_clauses = PLACEHOLDER_TERMS
  end
end

# frozen_string_literal: true

module MarketingKit
  # A form template (task kit-agreement-and-terms-templates; Alex McRitchie 2026-11-28, from Commercial Welding's
  # Material Procurement Form and Work Ticket: "this too"). No cover: the form's title, then its blocks, top to bottom.
  # The spec's forms: list builds one template per form ("<SHORT> <title> Template"; dark: true adds the Dark one;
  # version: tags its name), so the next form (an accident report, say) is spec, not code.
  #
  #   forms:
  #     - title: Material Procurement Form
  #       version: V1.0
  #       blocks:
  #         - fields: [Project code (PO), Project name, "Material|☐ Carbon   ☐ Stainless   ☐ Aluminum"]
  #           heads: [Client, Job]            # optional: a label over each column of boxes
  #         - box: Description of work         # a tall box to write in; height: inches; note: a line under it
  #         - table: { heads: [Line, Qty, Item, Verified], widths: [0.5, 0.6, 0, 0.8], rows: 20, check: Verified,
  #                    numbered: true, prefill: [[Welding rig|incl. fuel]], total: Total equipment }
  #         - total: Work ticket total          # a large label over a line for the sum
  #         - text: "By signing this ticket..."
  #         - sign: [Client]                    # signature blocks (Signature, Printed name, Date)
  #         - page_break: true
  #         - terms: true                       # the brand's terms: the form's own terms_of_service, else the
  #                                             # terms document's, else the proposal's
  #
  # A field's "|" gives its printed choices; a cell's "|" a small grey second line; a 0 width takes the space left.
  # The shorthand fields: and table: at the top level (no blocks:) is one fields block and one table block.
  class FormTemplate < WordTemplate
    KIND = :form
    BLOCKS = %i[fields box table total text sign page_break terms].freeze

    def initialize(spec, form, tone: :light)
      super(spec, tone: tone)
      @form = form || {}
      raise Error, "a form needs a title" if title.blank?
    end

    def title = @form[:title].to_s.strip

    def name = "#{@spec.short} #{title} Template#{' (Dark)' if dark?}"

    def version = @form[:version].presence

    def payload
      frame({}).merge(
        kind: "form",
        no_cover: true,
        motto: @spec.proposal[:motto]&.upcase,
        header: @form[:header].presence || title.upcase,
        headings: { form: [@form[:label].presence || "Form", title], terms: ["Terms of service", "Terms and conditions"] },
        cover: { number: "" },
        form: { blocks: blocks },
        terms: terms(@form.fetch(:terms_of_service) { (@spec.terms_document || {})[:terms_of_service] || @spec.proposal[:terms_of_service] })
      )
    end

    private

    def blocks
      given = Array(@form[:blocks]).presence || [({ fields: @form[:fields] } if @form[:fields]), ({ table: @form[:table] } if @form[:table])].compact
      given.map { |b| block(b) }
    end

    def block(b)
      type = BLOCKS.find { |k| b.key?(k) } or raise Error, "#{title}: a block needs one of #{BLOCKS.join(', ')} (got #{b.keys.join(', ')})"
      case type
      when :fields then { type: "fields", fields: Array(b[:fields]).map { |f| split(f) }, heads: Array(b[:heads]).map(&:to_s) }
      when :box then { type: "box", title: b[:box].to_s, height: Float(b.fetch(:height, 1.4)), note: b[:note] }
      when :table then table(b[:table] || {})
      when :total then { type: "total", label: b[:total].to_s }
      when :text then { type: "text", text: b[:text].to_s }
      when :sign then { type: "sign", signers: Array(b[:sign]).map(&:to_s).presence || ["Client"] }
      else { type: type.to_s }
      end
    end

    def table(t)
      heads = Array(t[:heads]).map(&:to_s).presence || ["Line", "[Column]", "[Column]"]
      { type: "table", heads: heads.map { |h| split(h) }, widths: Array(t[:widths]).map { |w| Float(w) }.presence,
        rows: Integer(t.fetch(:rows, 15)).clamp(1, 40), numbered: t.fetch(:numbered) { heads.first.casecmp?("line") },
        check: t.fetch(:check) { heads.last if heads.last.casecmp?("verified") }, prefill: Array(t[:prefill]).map { |r| Array(r).map { |c| split(c) } },
        total: t[:total] }
    end

    # An empty value is one empty part, never none: the drawer reads part 0 of every cell.
    def split(value) = value.to_s.split("|", 2).map(&:strip).presence || [""]
  end
end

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
  #         - sign: [Client]                    # a signature line per signer, the date beside it; labels: [Print name,
  #                                             #   Signature, Date] sets the lines of one row instead
  #         - para: "Dear [Name]:"              # body text (fields allowed); align: right
  #         - address: [Concentra, 5855 East 45th Avenue]   # an address block, one line each
  #         - pairs: [[Position, Welding tech], [Benefits, [Health, Dental]]]   # label beside value(s)
  #         - checklist: Termination items      # items: [Truck keys, Gas card], ☐ before each, two columns; note:
  #         - page_break: true
  #         - terms: true                       # the brand's terms: the form's own terms_of_service, else the
  #                                             # terms document's, else the proposal's
  #   heading: false                            # no title at the top (a letter opens with its date and address)
  #
  # A field's "|" gives its printed choices; a cell's "|" a small grey second line; a 0 width takes the space left.
  # The shorthand fields: and table: at the top level (no blocks:) is one fields block and one table block.
  class FormTemplate < WordTemplate
    KIND = :form
    BLOCKS = %i[fields box table total text para address pairs checklist sign page_break terms].freeze

    def initialize(spec, form, tone: :light)
      super(spec, tone: tone)
      @form = form || {}
      raise Error, "a form needs a title" if title.blank?
      # A form named for a kind ("Proposal") would take that template's name and, on publish, its file (Carl's note).
      raise Error, "form title #{title.inspect} is a template kind's name; pick another" if Layout::TEMPLATE_KINDS.values.any? { |k| k.casecmp?(title) }
      raise Error, "#{title}: version #{version.inspect} must look like V1.0" if version && "#{Layout::VERSION_SEPARATOR}#{version}" !~ Layout::VERSION_TAG
    end

    def title = @form[:title].to_s.strip

    def name = "#{@spec.short} #{title} Template#{' (Dark)' if dark?}"

    # version: tags both tones; version_dark: (optional) tags the Dark one alone, so a light-only change bumps only the
    # light name (task kit-light-photo-band-covers).
    def version = ((dark? && @form[:version_dark].presence) || @form[:version].presence)&.to_s

    # The one line the kit's Start Here and tracker give this template: the spec's about:, else by its shape.
    def about
      return @form[:about] if @form[:about].present?
      return "a letter: fill the orange [fields], then sign and send" if @form[:heading] == false
      return "a checklist to tick off" if Array(@form[:blocks]).any? { |b| b.is_a?(Hash) && b.key?(:checklist) }

      "a one-page form to fill in by hand or on screen"
    end

    def payload
      the_terms = terms(@form.fetch(:terms_of_service) { (@spec.terms_document || {})[:terms_of_service] || @spec.proposal[:terms_of_service] })
      raise Error, "#{title}: a terms block, but the spec has no terms_of_service" if the_terms.nil? && blocks.any? { |b| b[:type] == "terms" }

      frame({}).merge(
        kind: "form",
        no_cover: true,
        motto: @spec.proposal[:motto]&.upcase,
        header: @form[:header].presence || title.upcase,
        headings: { form: [@form[:label].presence || "Form", title], terms: ["Terms of service", "Terms and conditions"] },
        cover: { number: "" },
        form: { blocks: blocks, heading: @form.fetch(:heading, true) },
        terms: the_terms
      )
    end

    private

    def blocks
      given = Array(@form[:blocks]).presence || [({ fields: @form[:fields] } if @form[:fields]), ({ table: @form[:table] } if @form[:table])].compact
      given.filter_map { |b| block(b) }
    end

    # One block per entry, named by exactly one kind; page_break: false and terms: false draw nothing.
    def block(b)
      raise Error, "#{title}: each block is a mapping, such as { box: Notes } (got #{b.inspect})" unless b.is_a?(Hash)

      kinds = BLOCKS.select { |k| b.key?(k) }
      raise Error, "#{title}: a block needs one of #{BLOCKS.join(', ')} (got #{b.keys.join(', ')})" if kinds.empty?
      raise Error, "#{title}: a block names one kind, not #{kinds.join(' and ')}" if kinds.size > 1

      type = kinds.first
      return if %i[page_break terms].include?(type) && b[type] == false
      case type
      when :fields then { type: "fields", fields: Array(b[:fields]).map { |f| split(f) }, heads: Array(b[:heads]).map(&:to_s) }
      when :box then { type: "box", title: b[:box].to_s, height: Float(b.fetch(:height, 1.4)), note: b[:note] }
      when :table then table(b[:table] || {})
      when :total then { type: "total", label: b[:total].to_s }
      when :text then { type: "text", text: b[:text].to_s }
      when :para then { type: "para", text: b[:para].to_s, align: b[:align].to_s.presence }
      when :address then { type: "address", lines: Array(b[:address]).map(&:to_s) }
      when :pairs then { type: "pairs", pairs: Array(b[:pairs]).map { |pr| [pr[0].to_s, Array(pr[1]).map(&:to_s)] } }
      when :checklist then { type: "checklist", title: b[:checklist].to_s, note: b[:note], items: Array(b[:items]).map(&:to_s) }
      when :sign then { type: "sign", signers: Array(b[:sign]).map(&:to_s).presence || ["Client"], labels: Array(b[:labels]).map(&:to_s).presence }
      else { type: type.to_s }
      end
    end

    def table(t)
      heads = Array(t[:heads]).map(&:to_s).presence || ["Line", "[Column]", "[Column]"]
      raise Error, "#{title}: a table has #{heads.size} heads but #{Array(t[:widths]).size} widths" if t[:widths] && Array(t[:widths]).size != heads.size
      { type: "table", heads: heads.map { |h| split(h) }, widths: Array(t[:widths]).map { |w| Float(w) }.presence,
        rows: Integer(t.fetch(:rows, 15)).clamp(1, 40), numbered: t.fetch(:numbered) { heads.first.casecmp?("line") },
        check: t.fetch(:check) { heads.last if heads.last.casecmp?("verified") }, prefill: Array(t[:prefill]).map { |r| Array(r).map { |c| split(c) } },
        total: t[:total] }
    end

    # An empty value is one empty part, never none: the drawer reads part 0 of every cell.
    def split(value) = value.to_s.split("|", 2).map(&:strip).presence || [""]
  end
end

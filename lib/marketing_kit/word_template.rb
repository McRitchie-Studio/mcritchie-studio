# frozen_string_literal: true

module MarketingKit
  # What every Word-file template of a kit shares (task cw-process-standard-template): the tone (light, or dark on the
  # brand's dark colour, Alex McRitchie 2026-11-27), the colours and the logo it draws with, and its name. Drive's HTML
  # import drops page breaks, headers and footers, so these templates are Word files Drive converts to Google Docs,
  # drawn by script/marketing_kit/office.py. Ruby decides every word and colour; the script only lays them out. A value
  # in [brackets] is a field the person filling it in replaces, drawn in the accent colour.
  class WordTemplate
    INK = "#1F2933"
    GREY = "#6B7785"
    LINE = "#C9D6E3"
    DARK = { ink: "#DCE3EA", grey: "#8E9DAE", hair: "#24364A" }.freeze
    TONES = %i[light dark].freeze
    # The terms a template draws when the spec gives none: every word a field.
    PLACEHOLDER_TERMS = { intro: ["[Who these terms cover, and how the Client accepts them]"],
                          groups: [{ title: nil, items: [["[Term]", "[What the term says]"], ["[Term]", "[What the term says]"]] }],
                          closing: nil }.freeze

    def initialize(spec, tone: :light)
      raise Error, "unknown #{self.class.name.demodulize} tone #{tone.inspect}" unless TONES.include?(tone)

      @spec = spec
      @tone = tone
    end

    def dark? = @tone == :dark

    # The light tone of a light_tone: print spec: white first, for print (Alex McRitchie 2026-11-30).
    # light_tone: band is the same white document with a short photo band across the cover's top (Alex McRitchie
    # 2026-12-02), so print? holds for it too and band? marks the cover photo.
    def print? = !dark? && @spec.white_light?

    def band? = !dark? && @spec.light_tone == "band"

    # "<SHORT> <Kind> Template", and " (Dark)" for the dark tone.
    def name = "#{Layout.template_name(@spec.short, self.class::KIND)}#{' (Dark)' if dark?}"

    private

    def c(key) = @spec.colour(key)

    # The parts every document payload carries; the dark tone swaps the page, the colours and the logo.
    def frame(images)
      images = print? ? images.slice(*(band? ? [:cover] : [])) : images # white first: no opening photo but the band
      base = { font: @spec.fonts[:family], legal_name: @spec.legal_name,
               colours: { primary: c(:primary), accent: c(:accent), dark: c(:dark), ink: INK, grey: GREY, line: LINE, white: "#FFFFFF" },
               images: { logo: @spec.logo_png(:horizontal, :light), icon: @spec.logo_png(:icon, :light) }.merge(images).merge(cover_logo_image) }
                   .merge(cover_style)
      return base unless dark?

      base.merge(page: c(:dark), hair: DARK[:hair],
                 colours: base[:colours].merge(primary: "#FFFFFF", accent: c(:accent_on_dark), ink: DARK[:ink], grey: DARK[:grey]),
                 images: base[:images].merge(logo: @spec.logo_png(:horizontal, :dark)))
    end

    # document_cover: full_bleed (Alex McRitchie 2026-11-28): the cover photo runs to the page's top, left and right
    # edges with the white logo on it. Nothing is added for the default cover, so its payload is unchanged.
    # light_tone: print (Alex McRitchie 2026-11-30) wins for the light tone: plain marks a white cover with the colour
    # logo and no photo, and section openers set on white; the payload carries no opening photo.
    def cover_style
      return { plain: true, cover_band: true } if band?
      return { plain: true } if print?
      return {} unless @spec.data[:document_cover].to_s == "full_bleed"

      { full_bleed: true }
    end

    # The white logo for a full-bleed cover: the photo under it is always shaded dark.
    def cover_logo_image = cover_style[:full_bleed] || cover_style[:cover_band] ? { cover_logo: @spec.logo_png(:horizontal, :dark) } : {}

    # The brand's terms page, shared by the proposal and the rate sheet: a lead, the terms in titled groups (flat
    # items make one untitled group) and an optional closing line; nil when the spec has no terms.
    def terms(tos)
      return unless tos

      groups = Array(tos[:groups]).map { |g| { title: g[:title], items: Array(g[:items]) } }
      groups = [{ title: nil, items: Array(tos[:items]) }] if groups.empty?
      { intro: Array(tos[:intro]), groups: groups.reject { |g| g[:items].empty? }, closing: tos[:closing] }
    end

    # Where each opening photo's crop sits: 0 keeps its top (or left), 1 its bottom.
    def focus(given, keys)
      given ||= {}
      keys.to_h { |k| [k, Float(given.fetch(k, 0.5)).clamp(0.0, 1.0)] }
    end
  end
end

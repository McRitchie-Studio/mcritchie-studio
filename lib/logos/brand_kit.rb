# frozen_string_literal: true

require_relative "navbar_logo"

module Logos
  # A brand's KIT as the gallery shows it beside its logos: its colour PALETTE
  # (one ordered list of named colours), its TYPEFACE hierarchy (at most four
  # levels, the most prominent first) and, for a brand that has them, its ALT
  # COLOURS. All are read from the brand's `palette:`, `typefaces:` and
  # `alt_palette:` in config/logo_brands.yml and checked on load, so bad data
  # fails here and not in a page. Nothing here draws a logo: a logo's own fills
  # stay per tone in the style's `tones` (Logos::NavbarLogo).
  #
  #   kit = Logos::BrandKit.new("studio")
  #   kit.palette.first     # => #<data Swatch name="Ink", hex="#1A1535">
  #   kit.typefaces.first   # => #<data Typeface role="Display", family="Montserrat", weight=800, label=nil>
  #   kit.typefaces.first.name  # => "Montserrat ExtraBold"
  class BrandKit
    Error = NavbarLogo::Error

    Swatch = Data.define(:name, :hex)

    # One alt colour (task brand-kit-alt-colors): a colour for organizing things (charts, calendars, labels), never for
    # the logo. Kept out of #palette on purpose: the edit panel, the spectrum and the motion accent all read #palette,
    # so an alt colour cannot reach a logo. `use` is the group it belongs to.
    AltSwatch = Data.define(:name, :hex, :use)
    ALT_USES = { "accent" => "Accents", "status" => "Status", "neutral" => "Neutral" }.freeze

    # One level of the hierarchy. A level set in a served font has a family and a weight and is named by them; a
    # level set in the brand's own traced lettering has neither, only a label that says so.
    Typeface = Data.define(:role, :family, :weight, :label) do
      def traced? = family.nil?
      def name = traced? ? label : "#{family} #{WEIGHT_NAMES.fetch(weight)}"
    end

    MAX_LEVELS = 4
    # The only face the hub serves (studio-engine vendors Montserrat as a variable font, every weight from 100 to
    # 900). A family the page cannot render in its own face is refused, not shown in a fallback.
    FAMILIES = %w[Montserrat].freeze
    WEIGHT_NAMES = { 100 => "Thin", 200 => "ExtraLight", 300 => "Light", 400 => "Regular", 500 => "Medium",
                     600 => "SemiBold", 700 => "Bold", 800 => "ExtraBold", 900 => "Black" }.freeze
    SWATCH_KEYS = %w[hex name].freeze
    ALT_SWATCH_KEYS = %w[hex name use].freeze
    TYPEFACE_KEYS = %w[role family weight label].freeze

    attr_reader :brand, :palette, :alt_palette, :typefaces

    def self.all = NavbarLogo.brands.map { |brand| new(brand) }

    def initialize(brand, styles: NavbarLogo.styles)
      @brand = brand.to_s
      style = styles[@brand] or raise Error, "unknown brand #{@brand.inspect}: expected one of #{styles.keys.join(', ')}"
      @palette = checked_palette(style["palette"]).freeze
      @alt_palette = checked_alt_palette(style["alt_palette"]).freeze
      @typefaces = checked_typefaces(style["typefaces"]).freeze
    end

    # The alt colours by group, in ALT_USES order, as { "Accents" => [swatches] }; a group with none is left out.
    def alt_groups
      ALT_USES.map { |use, title| [title, alt_palette.select { |swatch| swatch.use == use }] }.to_h.reject { |_, swatches| swatches.empty? }
    end

    private

    def checked_palette(given)
      refuse("palette must be a list of at least one {name, hex}, got #{given.inspect[0, 80]}") unless given.is_a?(Array) && given.any?
      given.map do |entry|
        refuse("each palette colour must be a map of name and hex, got #{entry.inspect[0, 80]}") unless entry.is_a?(Hash) && entry.keys.sort == SWATCH_KEYS
        Swatch.new(name: word(entry["name"], "palette colour name"), hex: hex(entry["hex"]))
      end
    end

    # Optional: no key is no alt colours. A key that is there must hold some, and none may repeat a colour the brand has.
    def checked_alt_palette(given)
      return [] if given.nil?

      refuse("alt_palette must be a list of at least one {name, hex, use}, got #{given.inspect[0, 80]}") unless given.is_a?(Array) && given.any?
      swatches = given.map do |entry|
        refuse("each alt colour must be a map of name, hex and use, got #{entry.inspect[0, 80]}") unless entry.is_a?(Hash) && entry.keys.sort == ALT_SWATCH_KEYS
        refuse("alt colour use must be one of #{ALT_USES.keys.join(', ')}, got #{entry['use'].inspect}") unless ALT_USES.key?(entry["use"])
        AltSwatch.new(name: word(entry["name"], "alt colour name"), hex: hex(entry["hex"]), use: entry["use"])
      end
      repeated = (palette + swatches).map { |swatch| swatch.hex.upcase }.tally.find { |_, count| count > 1 }&.first
      refuse("alt colour #{repeated} is already one of the brand's colours") if repeated
      swatches
    end

    def checked_typefaces(given)
      unless given.is_a?(Array) && given.size.between?(1, MAX_LEVELS)
        refuse("typefaces must be a list of 1 to #{MAX_LEVELS} levels, got #{given.inspect[0, 80]}")
      end
      given.map { |entry| typeface(entry) }
    end

    def typeface(entry)
      unless entry.is_a?(Hash) && (entry.keys - TYPEFACE_KEYS).empty? && entry.key?("role")
        refuse("each typeface must be a map of #{TYPEFACE_KEYS.join(', ')} with a role, got #{entry.inspect[0, 80]}")
      end
      role = word(entry["role"], "typeface role")
      return traced(role, entry) if entry["family"].nil?

      refuse("typeface #{role}: family must be one of #{FAMILIES.join(', ')}, got #{entry['family'].inspect}") unless FAMILIES.include?(entry["family"])
      refuse("typeface #{role}: weight must be one of #{WEIGHT_NAMES.keys.join(', ')}, got #{entry['weight'].inspect}") unless WEIGHT_NAMES.key?(entry["weight"])
      refuse("typeface #{role}: a level in a font takes no label") if entry.key?("label")
      Typeface.new(role:, family: entry["family"], weight: entry["weight"], label: nil)
    end

    # A level with no font is the brand's own traced lettering: it says so in its label and has no weight.
    def traced(role, entry)
      refuse("typeface #{role}: a level with no family is traced lettering, so it takes no weight") if entry.key?("weight")
      Typeface.new(role:, family: nil, weight: nil, label: word(entry["label"], "typeface #{role} label"))
    end

    def word(value, what)
      value.is_a?(String) && value.match?(/\A[^\s<>&"'][^<>&"\n]*\z/) ? value : refuse("#{what} must be plain words, got #{value.inspect[0, 80]}")
    end

    def hex(value) = NavbarLogo::HEX.match?(value.to_s) && value.is_a?(String) ? value : refuse("#{value.inspect} is not a #hex colour")

    def refuse(message) = raise(Error, "brand #{brand}: #{message}")
  end
end

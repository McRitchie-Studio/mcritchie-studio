# frozen_string_literal: true

require "yaml"
require "date"

module MarketingKit
  # One brand's marketing kit, read from a YAML spec and checked on load, so bad
  # data fails here and not halfway through a Drive publish. The spec is the
  # kit's single source: every renderer reads it and nothing else. A brand's own
  # spec does not live in this (public) repo; it travels with its kit in Drive
  # (see the marketing-kit SOP). script/marketing_kit/kit.example.yml is the
  # worked example.
  #
  #   spec = MarketingKit::Spec.load("kit.yml")
  #   spec.colour(:primary)   # => "#2D5E8E"
  #   spec.logo_png(:full, :dark)  # => "/abs/logos/png/full_dark.png"
  class Spec
    HEX = /\A#[0-9A-F]{6}\z/i
    HOSTNAME = /\A(?=.{1,253}\z)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]\z/i
    # The palette keys every renderer draws with. Anything else in the palette is
    # shown in the guidelines but never drawn with.
    REQUIRED_COLOURS = %i[primary accent dark].freeze
    LIGHT_TONES = %w[photo print band].freeze
    # What the company offers decides the agreement its kit carries: it sells services, or it leases property.
    OFFERINGS = %w[services lease].freeze
    # An optional colour a brand leaves out falls back to the one it stands in
    # for: a deep shade to its base, and title (page, document and slide titles)
    # to primary, so a spec without it renders exactly as before.
    COLOUR_FALLBACK = { accent_on_dark: :accent, primary_deep: :primary, accent_deep: :accent, title: :primary }.freeze
    OPTIONAL_COLOURS = COLOUR_FALLBACK.keys.freeze
    MAX_SWATCHES = 8
    LOGO_TYPES = %i[full horizontal icon].freeze
    REQUIRED_PNGS = [[:full, :light], [:full, :dark], [:horizontal, :light], [:horizontal, :dark], [:icon, :light]].freeze
    PHOTO_SLOTS = %i[cover guidelines_cover template_hero template_band proposal_cover proposal_about proposal_why
                     process_cover general_cover general_band band_cover slide_cover slide_half slide_full slide_spot slide_quote].freeze

    attr_reader :path, :data, :root

    def self.load(path)
      path = File.expand_path(path)
      raise Error, "no kit spec at #{path}" unless File.file?(path)

      data = YAML.safe_load_file(path, permitted_classes: [Date], aliases: false)
      raise Error, "#{path}: the spec must be a YAML mapping" unless data.is_a?(Hash)

      new(data, root: File.dirname(path), path: path)
    end

    def initialize(data, root:, path: nil)
      @data = deep_symbolize(data)
      @root = root
      @path = path
      validate!
    end

    def name = data.fetch(:name)
    def short = data.fetch(:short)
    def legal_name = data[:legal_name] || name
    def tagline = data.fetch(:tagline)
    def owner = data.fetch(:owner)
    def updated = data[:updated].to_s.presence || Date.today.iso8601
    def lines = Array(data[:lines])
    def one_sentence = data.fetch(:one_sentence)
    def pitch = data.fetch(:pitch)
    def voice = data.fetch(:voice)
    def ideas = Array(data[:ideas])
    def contact = data.fetch(:contact)
    def fonts = { family: "Montserrat", fallback: "Arial", heading: 800, subhead: 700, body: 400 }.merge(data[:fonts] || {})
    def drive = data.fetch(:drive)
    def slides = data[:slides] || {}
    def general_template = data[:general_template] || {}
    # How the light tone of the Word templates opens (Alex McRitchie 2026-11-30: brand documents are white first, because
    # he prints about 80% of them): photo (the default) opens on the cover and section photos; print opens on white,
    # with the colour logo and no photo. The dark tone is not affected.
    def light_tone = (data[:light_tone] || "photo").to_s

    # print and band both set the light tone's pages on white; band keeps a short photo band across the cover's top
    # (Alex McRitchie 2026-12-02: "even shorter to save more ink").
    def white_light? = %w[print band].include?(light_tone)
    def proposal = data[:proposal] || {}
    # The Process Standard template's words, or nil: a kit builds the template only when its spec has this section.
    def process_standard = data[:process_standard]
    # The Rate Sheet template's rates, or nil: a kit builds the template only when its spec has this section.
    def rate_sheet = data[:rate_sheet]
    # What the company offers, services or lease (Alex McRitchie 2026-12-31: a new brand is asked which it is), or nil.
    # It builds that agreement even when the spec has no section for it.
    def offering = data[:offering]&.to_s
    # The agreement and Terms of Service templates' words, or nil: each is built only when its section is present or
    # the offering calls for it.
    def services_agreement = data[:services_agreement] || (offering == "services" ? {} : nil)
    def lease_agreement = data[:lease_agreement] || (offering == "lease" ? {} : nil)
    def terms_document = data[:terms_document]
    # The form templates (FormTemplate): one per entry, each with a title.
    def forms = Array(data[:forms])

    # A template's version tag, from template_versions (Alex McRitchie 2026-11-28: "make all the versions with a V1.0
    # as we can iterate"): keyed by template, a dark one by its own key (proposal_dark) or else its kind's. Nil when the
    # spec sets none, and the name stays untagged.
    def template_version(key, dark: false)
      versions = data[:template_versions] || {}
      (dark && versions[:"#{key}_dark"]) || versions[key.to_sym]
    end
    def tracker = data[:tracker] || {}
    # The Sheet template's options: sections (three swatch names or palette keys) picks its head colours,
    # title (a swatch name or key) its title colour, icon (light or dark) which icon it shows, and
    # title_align (center or bottom) where the title sits beside it.
    def sheet = data[:sheet] || {}
    def start_here = data[:start_here] || {}
    def brand_guide = data[:brand_guide] || {}

    def root_name = drive[:root_name] || "Brand Kit: #{name}"
    # Workspace domains the root is shared with as writers (drive.share_domains).
    def share_domains = Array(drive[:share_domains]).map { |d| d.to_s.downcase }

    # The people a kit's root is shared with: drive.share_with, plus the two the
    # standing rule names for everything we make (Alex McRitchie, 2026-11-10):
    # the admin of the owning Workspace (alex@<drive.subject's domain>) and
    # alex@mcritchie.studio.
    ALWAYS_SHARE = "alex@mcritchie.studio"

    def share_with
      admin = "alex@#{drive[:subject].to_s.split('@').last}"
      (Array(drive[:share_with]) + [admin, ALWAYS_SHARE]).map { |e| e.to_s.downcase }.uniq
    end
    # The brand's key on /branding_kits (config/logo_brands.yml), if it has one: a publish prints the command that records
    # the kit there (BrandMarketingKit, task marketing-kit-on-logos), owned by drive.subject.
    def logo_brand = data[:brand].presence&.to_s
    def owner = drive[:subject].to_s.downcase

    def palette = data.fetch(:palette)

    # The brand's alt colours by group, read from its /branding_kits data, so the kit and the hub cannot disagree. Empty for a
    # kit with no `brand:` or a brand with none (Logos::BrandKit#alt_groups, task brand-kit-alt-colors).
    def alt_groups = logo_brand ? Logos::BrandKit.new(logo_brand).alt_groups : {}

    def colour(key)
      hit = palette.find { |c| swatch_keys(c).include?(key) }
      return hit[:hex].upcase if hit

      colour(COLOUR_FALLBACK.fetch(key) { raise Error, "no #{key} colour" })
    end

    def logo_png(type, tone) = logo_file(:png, "#{type}_#{tone}.png")
    def logo_svg(type, tone) = logo_file(:svg, "#{type}_#{tone}.svg")
    def icon_512 = logo_file(:png, "icon_512.png")

    # Every logo file the kit carries: [absolute path, drive file name]. PNGs are
    # required where REQUIRED_PNGS says; everything else is carried when present.
    def logo_files
      Dir[File.join(logos_dir, "{svg,png}", "*.{svg,png}")].sort.map { |p| [p, "#{short}_logo_#{File.basename(p)}"] }
    end

    def logos_dir = absolute(data.dig(:logos, :dir) || "logos")
    def photos_dir = absolute(data.dig(:photos, :dir) || "photos")
    def photos = Array(data.dig(:photos, :items))
    def photo_style = data.dig(:photos, :style)
    def favourite_photos = Array(data.dig(:photos, :favourites))
    def guideline_photos = Array(data.dig(:photos, :guidelines_grid)).first(6)

    def photo_path(file) = File.join(photos_dir, file)
    def photo_name(file) = "#{short}_photo_#{file}"

    # A named photo slot (slide_cover, proposal_about, …) falls back to the cover.
    def slot(name)
      file = data.dig(:photos, :slots, name) || data.dig(:photos, :slots, :cover)
      photo_path(file)
    end

    def quick_grab_logos
      Array(data[:quick_grab_logos] || %w[full_light.png full_dark.png horizontal_light.png horizontal_dark.png icon_512.png])
    end

    private

    def logo_file(kind, base) = File.join(logos_dir, kind.to_s, base)

    # A swatch's key may be one key or a list, so one colour can serve two jobs
    # (key: [accent, title]) without showing twice in the palette.
    def swatch_keys(swatch) = Array(swatch[:key]).map(&:to_sym)

    def absolute(p) = File.expand_path(p, root)

    def validate!
      missing = %i[name short tagline owner one_sentence pitch voice contact palette drive].reject { |k| data[k].present? }
      raise Error, "#{label}: missing #{missing.join(', ')}" if missing.any?
      raise Error, "#{label}: short must be 1-6 letters or digits" unless short.to_s.match?(/\A[A-Za-z0-9]{1,6}\z/)
      raise Error, "#{label}: drive.subject is required" if drive[:subject].blank?
      validate_share_domains!
      if logo_brand && !Logos::NavbarLogo.brands.include?(logo_brand)
        raise Error, "#{label}: brand #{logo_brand} is not a /branding_kits brand (#{Logos::NavbarLogo.brands.join(', ')})"
      end

      raise Error, "#{label}: light_tone is photo, print or band, not #{data[:light_tone].inspect}" unless LIGHT_TONES.include?(light_tone)

      validate_agreements!
      validate_palette!
      validate_sheet!
      validate_logos!
      validate_photos!
    end

    def validate_share_domains!
      list = drive[:share_domains]
      return if list.nil?
      raise Error, "#{label}: drive.share_domains must be a list of domains" unless list.is_a?(Array)

      bad = list.reject { |d| d.is_a?(String) && d.match?(HOSTNAME) }
      raise Error, "#{label}: drive.share_domains takes plain domains (example.com), not #{bad.map(&:inspect).join(', ')}" if bad.any?
    end

    def validate_agreements!
      unless offering.nil? || OFFERINGS.include?(offering)
        raise Error, "#{label}: offering is services or lease, not #{data[:offering].inspect}"
      end
      if offering == "lease" && data[:services_agreement]
        raise Error, "#{label}: offering: lease builds a lease agreement; remove services_agreement, or remove offering to build both"
      end
      if offering == "services" && data[:lease_agreement]
        raise Error, "#{label}: offering: services builds a services agreement; remove lease_agreement, or remove offering to build both"
      end

      %i[services_agreement lease_agreement].each do |key|
        section = data[key]
        next if section.nil?
        raise Error, "#{label}: #{key} must be a mapping" unless section.is_a?(Hash)
        raise Error, "#{label}: #{key}.client must be a mapping" unless section[:client].nil? || section[:client].is_a?(Hash)

        AgreementTemplate.validate_schedule!(section[:schedule], "#{label}: #{key}")
      end
    end

    def validate_palette!
      raise Error, "#{label}: palette must be a list" unless palette.is_a?(Array)
      raise Error, "#{label}: at most #{MAX_SWATCHES} swatches" if palette.size > MAX_SWATCHES

      palette.each do |c|
        raise Error, "#{label}: swatch #{c[:name].inspect} needs a name and a #RRGGBB hex" unless c[:name].present? && c[:hex].to_s.match?(HEX)
      end
      keys = palette.flat_map { |c| swatch_keys(c) }
      unknown = keys - REQUIRED_COLOURS - OPTIONAL_COLOURS
      raise Error, "#{label}: unknown palette key #{unknown.join(', ')}" if unknown.any?
      raise Error, "#{label}: palette key used twice" if keys.uniq.size != keys.size

      absent = REQUIRED_COLOURS - keys
      raise Error, "#{label}: palette needs #{absent.join(', ')} keys" if absent.any?
    end

    def validate_sheet!
      sections = sheet[:sections]
      unless sections.nil? || (sections.is_a?(Array) && sections.size == 3)
        raise Error, "#{label}: sheet.sections takes exactly three swatch names or palette keys"
      end
      if sheet[:title_align] && !%w[center bottom].include?(sheet[:title_align].to_s)
        raise Error, "#{label}: sheet.title_align is center or bottom, not #{sheet[:title_align].inspect}"
      end
      if sheet[:icon] && !%w[light dark].include?(sheet[:icon].to_s)
        raise Error, "#{label}: sheet.icon is light or dark, not #{sheet[:icon].inspect}"
      end

      template = SheetTemplate.new(self)
      template.sections
      template.title_colour
      raise Error, "#{label}: sheet.icon #{sheet[:icon]} needs #{template.icon.delete_prefix("#{root}/")}" unless File.file?(template.icon)
    end

    def validate_logos!
      absent = REQUIRED_PNGS.map { |t, tone| logo_png(t, tone) }.reject { |p| File.file?(p) }
      raise Error, "#{label}: missing logo files #{absent.map { |p| p.delete_prefix("#{root}/") }.join(', ')}" if absent.any?
    end

    def validate_photos!
      named = photos.map { |p| p[:file] }
      raise Error, "#{label}: every photo needs a file and a subject" unless photos.all? { |p| p[:file].present? && p[:subject].present? }

      refs = favourite_photos + guideline_photos + (data.dig(:photos, :slots) || {}).values
      stray = refs.uniq - named
      raise Error, "#{label}: photos named but not listed in photos.items: #{stray.join(', ')}" if stray.any?
      raise Error, "#{label}: photos.slots.cover is required" if data.dig(:photos, :slots, :cover).blank?

      unknown = (data.dig(:photos, :slots) || {}).keys - PHOTO_SLOTS
      raise Error, "#{label}: unknown photo slot #{unknown.join(', ')}" if unknown.any?

      absent = named.reject { |f| File.file?(photo_path(f)) }
      raise Error, "#{label}: missing photo files #{absent.join(', ')}" if absent.any?

      %i[clients_logos clients_logos_dark].each do |key|
        logos = proposal[key].presence
        raise Error, "#{label}: proposal.#{key} #{logos} is not in #{photos_dir}" if logos && !File.file?(photo_path(logos))
      end
      Array(proposal[:credential_badges]).each do |badge|
        badge.values_at(:logo, :logo_dark).compact_blank.each do |file|
          raise Error, "#{label}: credential badge logo #{file} is not in #{photos_dir}" unless File.file?(photo_path(file))
        end
      end
    end

    def label = path ? File.basename(path) : "kit spec"

    def deep_symbolize(v)
      case v
      when Hash then v.to_h { |k, x| [k.to_sym, deep_symbolize(x)] }
      when Array then v.map { |x| deep_symbolize(x) }
      else v
      end
    end
  end
end

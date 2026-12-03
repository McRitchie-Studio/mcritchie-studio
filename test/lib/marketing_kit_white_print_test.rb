# frozen_string_literal: true

require "test_helper"
require "zip"
require_relative "../support/marketing_kit_fixtures"

# [unit] White-first print templates (task kit-white-print-templates; Alex McRitchie 2026-11-30: brand documents are
# white first, because he prints about 80% of them). The spec's light_tone: print draws every light Word template on
# white: a cover with the colour logo and no photo, and the photo openers set on white. It overrides
# document_cover: full_bleed for the light tone only; the (Dark) templates stay exactly as they were.
class MarketingKitWhitePrintTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  PRINT = ->(d) { d["light_tone"] = "print"; d["document_cover"] = "full_bleed"; d["general_template"]["dark"] = true }
  PHOTO_SLOTS = %i[cover about why].freeze

  def light_templates(spec)
    [MarketingKit::ProposalTemplate.new(spec), MarketingKit::ProcessStandardTemplate.new(spec), MarketingKit::GeneralDocTemplate.new(spec)]
  end

  def dark_templates(spec)
    [MarketingKit::ProposalTemplate.new(spec, tone: :dark), MarketingKit::ProcessStandardTemplate.new(spec, tone: :dark),
     MarketingKit::GeneralDocTemplate.new(spec, tone: :dark)]
  end

  test "light_tone: print gives every light template a plain white cover: no photo, no dark fill, the colour logo" do
    load_kit(edit: PRINT) do |spec|
      light_templates(spec).each do |t|
        p = t.payload
        assert p[:plain], "#{t.name} is plain"
        refute p.key?(:full_bleed), "#{t.name} ignores the full-bleed photo cover"
        refute p.key?(:page), "#{t.name} has no page fill"
        assert_empty PHOTO_SLOTS & p[:images].keys, "#{t.name} carries no opening photo"
        refute p[:images].key?(:cover_logo), "#{t.name} needs no white logo"
        assert_equal spec.logo_png(:horizontal, :light), p.dig(:images, :logo), "#{t.name} draws the colour logo"
      end
    end
  end

  test "the light Doc is named as the kit's Doc template, the same sections as the Dark one" do
    load_kit(edit: PRINT) do |spec|
      light, dark = MarketingKit::GeneralDocTemplate.new(spec), MarketingKit::GeneralDocTemplate.new(spec, tone: :dark)
      assert_equal "RF Doc Template", light.name
      assert_equal dark.payload[:headings], light.payload[:headings]
      assert_equal dark.payload[:general], light.payload[:general]
    end
  end

  test "the dark payloads are unchanged by light_tone: print" do
    with_kit(edit: ->(d) { d["document_cover"] = "full_bleed"; d["general_template"]["dark"] = true }) do |path|
      before = dark_templates(MarketingKit::Spec.load(path)).map(&:payload)
      data = YAML.safe_load_file(path, permitted_classes: [Date, Symbol]).merge("light_tone" => "print")
      File.write(path, data.to_yaml)
      after = dark_templates(MarketingKit::Spec.load(path)).map(&:payload)
      assert_equal before, after
      assert(after.all? { |p| p[:full_bleed] && p[:page] }, "the dark tone keeps its full-bleed photo cover and its page fill")
    end
  end

  test "a spec without the key keeps its light payloads as they were" do
    load_kit(edit: ->(d) { d["document_cover"] = "full_bleed" }) do |spec|
      p = MarketingKit::ProposalTemplate.new(spec).payload
      refute p.key?(:plain)
      assert p[:full_bleed]
      assert_equal PHOTO_SLOTS, PHOTO_SLOTS & p[:images].keys
    end
    load_kit { |spec| refute MarketingKit::ProcessStandardTemplate.new(spec).payload.key?(:plain) }
  end

  test "light_tone takes photo, print or band" do
    error = assert_raises(MarketingKit::Error) { load_kit(edit: ->(d) { d["light_tone"] = "white" }) { nil } }
    assert_match(/light_tone is photo, print or band/, error.message)
  end

  # Task kit-light-photo-band-covers (Alex McRitchie 2026-12-02): the white document keeps a short photo band
  # across the cover's top, with the white logo on it; every other page stays white.
  BAND = ->(d) { PRINT.call(d); d["light_tone"] = "band" }

  test "light_tone: band gives every light cover a thin photo strip with the white logo, and nothing else a photo" do
    load_kit(edit: BAND) do |spec|
      light_templates(spec).each do |t|
        p = t.payload
        assert p[:plain], "#{t.name} sets its sections on white"
        assert_equal({ height: 1.65, page_height: 1.0 }, p[:cover_band], "#{t.name} opens on the thin default strip")
        refute p.key?(:full_bleed), "#{t.name} is not the tall full-bleed cover"
        refute p.key?(:page), "#{t.name} has no page fill"
        assert_equal [:cover], PHOTO_SLOTS & p[:images].keys, "#{t.name} carries the cover photo only"
        assert_equal spec.logo_png(:horizontal, :dark), p.dig(:images, :cover_logo), "#{t.name} draws the white logo into the strip"
      end
    end
  end

  test "photos.slots.band_cover and band: { height:, focus: } set one strip for every light cover; Dark keeps its own" do
    edit = lambda do |d|
      BAND.call(d)
      d["photos"]["slots"]["band_cover"] = d["photos"]["items"].last["file"]
      d["band"] = { "height" => 9, "page_height" => 0.2, "focus" => 0.6 }
    end
    load_kit(edit: edit) do |spec|
      light_templates(spec).each do |t|
        assert_equal spec.slot(:band_cover), t.payload.dig(:images, :cover), "#{t.name} uses the band photo"
        assert_equal({ height: 4.0, page_height: 0.8, focus: 0.6 }, t.payload[:cover_band], "#{t.name}: heights are clamped")
      end
      dark_templates(spec).each { |t| refute_equal spec.slot(:band_cover), t.payload.dig(:images, :cover), "#{t.name} keeps its cover" }
    end
  end

  test "the band Doc's cover is the title and subtitle alone; the proposal and process standard keep their details" do
    load_kit(edit: BAND) do |spec|
      cover = MarketingKit::GeneralDocTemplate.new(spec).payload[:cover]
      assert cover[:simple]
      refute cover.key?(:label)
      refute cover.key?(:meta)
      assert_equal ["[Document title]", "[A one-line subtitle]"], cover.values_at(:title, :subtitle)
      refute MarketingKit::ProcessStandardTemplate.new(spec).payload[:cover][:simple]
      refute MarketingKit::ProposalTemplate.new(spec).payload[:cover][:simple]
      assert MarketingKit::GeneralDocTemplate.new(spec, tone: :dark).payload[:cover].key?(:meta), "the Dark Doc keeps its details row"
    end
  end

  test "a form's version_dark tags the Dark one alone" do
    load_kit(edit: ->(d) { d["forms"] = [{ "title" => "Work Ticket", "version" => "V1.1", "version_dark" => "V1.0", "fields" => ["Job #"] }] }) do |spec|
      assert_equal "V1.1", MarketingKit::FormTemplate.new(spec, spec.data[:forms].first).version
      assert_equal "V1.0", MarketingKit::FormTemplate.new(spec, spec.data[:forms].first, tone: :dark).version
    end
  end

  test "the dark payloads are unchanged by light_tone: band" do
    with_kit(edit: ->(d) { d["document_cover"] = "full_bleed"; d["general_template"]["dark"] = true }) do |path|
      before = dark_templates(MarketingKit::Spec.load(path)).map(&:payload)
      data = YAML.safe_load_file(path, permitted_classes: [Date, Symbol]).merge("light_tone" => "band")
      File.write(path, data.to_yaml)
      assert_equal before, dark_templates(MarketingKit::Spec.load(path)).map(&:payload)
    end
  end
end

# [component] office.py draws a white cover and white section openers for a plain payload: no photo floated behind
# the text, no page background, and the cover and opener words still in place.
class MarketingKitWhitePrintDrawTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  def drawn(edit: MarketingKitWhitePrintTest::PRINT)
    with_kit(edit: edit) do |path|
      Dir.glob(File.join(File.dirname(path), "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      yield spec, MarketingKit::Office.new(spec), File.dirname(path)
    end
  end

  def xml(file) = Zip::File.open(file) { |z| z.read("word/document.xml").force_encoding("UTF-8") }

  test "the light proposal opens on white, and its about and why openers carry no photo" do
    drawn do |_spec, office, dir|
      doc = xml(office.write_proposal(File.join(dir, "p.docx")))
      refute_includes doc, 'behindDoc="1"', "no photo behind the cover or an opener"
      refute_includes doc, "<w:background", "a white page"
      ["PROPOSAL", "[Project name]", "ABOUT US", "WHY CHOOSE US", "PREPARED FOR"].each { |t| assert_includes doc, t }
    end
  end

  test "the light process standard and Doc open on white; the Dark Doc keeps its photos" do
    drawn do |spec, office, dir|
      ps = xml(office.write_document(File.join(dir, "ps.docx"), MarketingKit::ProcessStandardTemplate.new(spec)))
      gd = xml(office.write_document(File.join(dir, "gd.docx"), MarketingKit::GeneralDocTemplate.new(spec)))
      [ps, gd].each do |doc|
        refute_includes doc, 'behindDoc="1"'
        refute_includes doc, "<w:background"
      end
      ["[Document title]", "[One line on what this section covers]"].each { |t| assert_includes gd, t }
      dark = xml(office.write_document(File.join(dir, "gdd.docx"), MarketingKit::GeneralDocTemplate.new(spec, tone: :dark)))
      assert_equal 2, dark.scan('behindDoc="1"').size, "the Dark Doc's cover and second section still open on a photo"
    end
  end

  test "the band cover floats one photo behind the cover only" do
    drawn(edit: MarketingKitWhitePrintTest::BAND) do |spec, office, dir|
      [office.write_proposal(File.join(dir, "p.docx")),
       office.write_document(File.join(dir, "ps.docx"), MarketingKit::ProcessStandardTemplate.new(spec)),
       office.write_document(File.join(dir, "gd.docx"), MarketingKit::GeneralDocTemplate.new(spec))].each do |file|
        doc = xml(file)
        assert_equal 1, doc.scan('behindDoc="1"').size, "#{File.basename(file)}: the band, and no opener photo"
        refute_includes doc, "<w:background"
      end
      # A template with no cover (rate sheet, form) floats the strip in its first page's header, and keeps the running
      # header for the pages after.
      rs = office.write_document(File.join(dir, "rs.docx"), MarketingKit::RateSheetTemplate.new(spec))
      Zip::File.open(rs) do |z|
        names = z.entries.map(&:name).grep(%r{\Aword/header\d*\.xml\z})
        headers = names.map { |n| z.read(n).force_encoding("UTF-8") }
        assert_equal 1, headers.count { |h| h.include?('behindDoc="1"') }, "one header (the first page's) carries the strip"
        assert_includes z.read("word/settings.xml") + z.read("word/document.xml"), "titlePg", "the first page has its own header"
      end
      refute_includes xml(rs), 'behindDoc="1"', "the body has no floating photo"
      gd_file = office.write_document(File.join(dir, "gd2.docx"), MarketingKit::GeneralDocTemplate.new(spec))
      primary, accent = spec.colour(:primary).delete("#").upcase, spec.colour(:accent).delete("#").upcase
      styles = Zip::File.open(gd_file) { |z| z.read("word/styles.xml").force_encoding("UTF-8") }
      %w[Title Subtitle Heading1 Heading2 Heading3].each do |id|
        st = styles[%r{<w:style [^>]*w:styleId="#{id}".*?</w:style>}m]
        assert_includes st, %(w:val="#{primary}"), "#{id} is in the brand's blue"
        refute_match(/themeColor|asciiTheme/, st, "#{id} carries no Word theme colour or font")
      end
      gd = xml(gd_file)
      assert_includes gd, %(w:pStyle w:val="Title"), "the cover title is a Title"
      assert_includes gd, %(w:pStyle w:val="Heading1"), "a section title is a Heading 1"
      run_of = ->(text) { gd[%r{<w:r>(?:(?!</w:r>).)*#{Regexp.escape(text)}}m] }
      assert_includes run_of.call("[Document title]"), primary, "the title field is blue, not orange"
      assert_includes run_of.call("[A point]"), primary, "a body field is blue"
      assert_includes run_of.call("[SECTION LABEL]"), accent, "the section label keeps the orange"
      gd = xml(gd_file)
      assert_includes gd, "[Document title]"
      ["[DOCUMENT TYPE]", "PREPARED FOR", "VERSION"].each { |w| refute_includes gd, w, "the band Doc's cover drops #{w}" }
    end
  end
end

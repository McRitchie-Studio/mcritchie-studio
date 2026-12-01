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

  test "light_tone takes photo or print" do
    error = assert_raises(MarketingKit::Error) { load_kit(edit: ->(d) { d["light_tone"] = "white" }) { nil } }
    assert_match(/light_tone is photo or print/, error.message)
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
end

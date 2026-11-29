# frozen_string_literal: true

require "test_helper"
require "zip"
require_relative "../support/marketing_kit_fixtures"

# [unit] Full-bleed covers and dark-first decks (task full-bleed-dark-covers; Alex McRitchie 2026-11-28: "the image
# covers most of the opening page ... flush" and "docs and slides prioritize dark mode. Sheets should be light"). The
# spec's document_cover: full_bleed marks every document payload and adds the white logo; slides.dark marks the deck.
# A spec that sets neither keeps today's payloads.
class MarketingKitFullBleedTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  FULL_BLEED = ->(d) { d["document_cover"] = "full_bleed"; d["slides"] = (d["slides"] || {}).merge("dark" => true) }

  test "full_bleed rides every document payload with the white logo, in both tones" do
    load_kit(edit: FULL_BLEED) do |spec|
      [MarketingKit::ProposalTemplate.new(spec), MarketingKit::ProposalTemplate.new(spec, tone: :dark),
       MarketingKit::ProcessStandardTemplate.new(spec), MarketingKit::GeneralDocTemplate.new(spec, tone: :dark)].each do |t|
        p = t.payload
        assert p[:full_bleed], "#{t.name} is full-bleed"
        assert_equal spec.logo_png(:horizontal, :dark), p.dig(:images, :cover_logo), "#{t.name} puts the white logo on the photo"
      end
    end
  end

  test "a spec with neither key keeps the payloads as they were" do
    load_kit do |spec|
      p = MarketingKit::ProposalTemplate.new(spec).payload
      refute p.key?(:full_bleed)
      refute p[:images].key?(:cover_logo)
      office = MarketingKit::Office.new(spec)
      assert_equal spec.logo_png(:horizontal, :light), office.slides_payload.dig(:images, :logo_horizontal_light)
    end
  end

  test "a dark deck's payload swaps in the white footer logo" do
    load_kit(edit: FULL_BLEED) do |spec|
      assert_equal spec.logo_png(:horizontal, :dark), MarketingKit::Office.new(spec).slides_payload.dig(:images, :logo_horizontal_light)
    end
  end
end

# [component] office.py draws a full-bleed cover (the photo anchored to the page's top-left corner, the page's full
# width, behind the text) and a dark deck (a dark background on every slide).
class MarketingKitFullBleedDrawTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  test "the cover photo is anchored to the page at full width; a dark deck colours every slide" do
    with_kit(edit: MarketingKitFullBleedTest::FULL_BLEED) do |path|
      dir = File.dirname(path)
      Dir.glob(File.join(dir, "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      office = MarketingKit::Office.new(spec)

      doc = Zip::File.open(office.write_proposal(File.join(dir, "p.docx"), tone: :dark)) { |z| z.read("word/document.xml") }
      cover = doc[/<wp:anchor.*?<\/wp:anchor>/m]
      assert_includes cover, '<wp:positionH relativeFrom="page"><wp:posOffset>0</wp:posOffset>'
      assert_includes cover, '<wp:positionV relativeFrom="page"><wp:posOffset>0</wp:posOffset>'
      assert_includes cover, %(cx="#{(8.5 * 914_400).to_i}"), "the page's full 8.5in width"

      deck = office.write_slides(File.join(dir, "s.pptx"))
      slides = Zip::File.open(deck) { |z| z.entries.map(&:name).grep(%r{\Appt/slides/slide\d+\.xml\z}).map { |n| z.read(n) } }
      dark = spec.colour(:dark).delete("#")
      assert_equal 12, slides.size
      assert(slides.all? { |x| x.include?("<p:bg>") && x.include?(dark) }, "every slide has the dark background")
    end
  end
end

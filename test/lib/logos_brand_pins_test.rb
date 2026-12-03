# frozen_string_literal: true

# [unit] One byte pin per brand (task welding-llc-and-v2-helmet): SHA-256 over EVERYTHING the library draws for the
# brand: every Navbar Logo (3 rules x 3 texts x 3 tones, with and without guides), every Stacked Logo (each form it
# draws x 3 texts x 3 tones, with and without guides) and its icon in each tone. The combined digests in
# logos_navbar_logo_test.rb and logos_stacked_logo_test.rb mix brands, so when one brand changes by design they all
# move; these say WHICH brand moved. Taken on `accepted` at e1a81a86b, before this task changed anything.

require "digest"
require "minitest/autorun"
require_relative "../../lib/logos/navbar_logo"
require_relative "../../lib/logos/stacked_logo"

class LogosBrandPinsTest < Minitest::Test
  Navbar = Logos::NavbarLogo
  Stacked = Logos::StackedLogo
  DIGESTS = {
    # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
    # 2026-10-14 12:16: "the icons need to have the margins cleaned up"); was 76cfc2cf…. Industries did not move.
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 18c873e9….
    "studio" => "ed1a9755e382b561d4e7255e6c6afc799f92e8d4c41a4fea9b119a87d71fc5ac",
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was dcdca124….
    "industries" => "d26b478be6c8c8221b921854a3266c319a93dfcf1526b0bf950ee48ca5178d7f",
    # Re-taken DELIBERATELY by task logo-original-and-alt, when Turf Monster's Alt became its single-colour head (turf_mono in the brand green) so Alt is one solid colour per part for every brand; the three-colour head is now its Original; was 2b18c47c….
    # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
    # 2026-10-14 12:16: "the icons need to have the margins cleaned up"); was 0015bbd7…. Industries did not move.
    # Re-taken DELIBERATELY by task turf-two-lines-and-welding-blue, when Turf Monster gained the two-line form beside its
    # own one line (Alex McRitchie 2026-10-28, Option A); its existing drawings did not move: without the two-line ones
    # the digest is still c1f383a9….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 33478879….
    "turf" => "58455ca1228d3dd0cab8f68659cb53c3630156ab970b6a7fb1d69770f6a8efb3",
    # Re-taken DELIBERATELY by task welding-llc-and-v2-helmet (v1's whole name, COMMERCIAL WELDING
    # LLC; was d1411cdd…); by its review fix (the stacked WELDING LLC word gap; was 854451d3…); by
    # task stacked-rule-of-three (every icon's box became its ink, Logos::IconInk; was 5b868519…);
    # and by task turf-two-lines-and-welding-blue (Alt on a dark page drew the Original's helmet,
    # its tagline took Spark Orange; was 4e2f0a55…). Each on Alex McRitchie's call.
    # History: task turf-two-lines-and-welding-blue.
    # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the helmet's rim became one width and its peaks moved onto the midline; was 42dff7bd….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 73733173….
    "welding" => "4365a070a9980ebfe526651628d84cb7abf4040a89da39dbe3f84babf95cdac3",
    # Added by task welding-llc-and-v2-helmet: Commercial Welding v2 as it first shipped.
    # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
    # 2026-10-14 12:16: "the icons need to have the margins cleaned up"); was 63a49eae…. Industries did not move.
    # Re-taken DELIBERATELY by task turf-two-lines-and-welding-blue, as v1 above (the dark drawings and icon only); was
    # 08ebb18f….
    # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the helmet's rim became one width and its peaks moved onto the midline, and v2's lens frame became the middle third; was 683dd0cf….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 83b592a3….
    "welding_v2" => "d698869cfa6cb27dc2b0816b9b6a1166f2780b208ff87d4fe9e260f9a8d02cc3",
    # Added by task cooling-brand-kit: Colorado Commercial Cooling as it first shipped (the mountain range traced by
    # script/trace_cooling_icon.rb; 3-2-1 sizing that landscape icon by its width).
    # Re-taken DELIBERATELY in the same task, when the name became COLORADO COMMERCIAL COOLING (an ending of two
    # Montserrat words) and the tagline was dropped (Alex McRitchie 2026-12-03: "'Colorado' line 1 and on line 2
    # 'Commercial Cooling'"); was bf9a4d2b…. No other brand moved.
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 8a754f85….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when its Stacked Logo gained the snowflake ornament (Alex McRitchie
    # 2026-12-03: "your missing the snow flake detail"); its Navbar Logos and icons did not move; was 5cf7ef10….
    "cooling" => "51405fe8ee63eea617ae55c964fb805c29735143a8dabc5b9bcbd7872b3a5a46"
  }.freeze

  def self.drawings(brand)
    navbar = Navbar.new(brand)
    stacked = Stacked.new(brand)
    flags = [false, true]
    navbars = Navbar::RULES.keys.product(Navbar::TEXTS, Navbar::TONES, flags).map do |rule, text, tone, guides|
      "#{brand}-navbar-rule#{rule}-#{text}-#{tone}-#{guides}\n#{navbar.svg(rule:, text:, tone:, guides:)}"
    end
    stackeds = stacked.forms.product(Navbar::TEXTS, Navbar::TONES, flags).map do |form, text, tone, guides|
      "#{brand}-stacked-#{form}-#{text}-#{tone}-#{guides}\n#{stacked.svg(form:, text:, tone:, guides:)}"
    end
    navbars + stackeds + Navbar::TONES.map { |tone| "#{brand}-icon-#{tone}\n#{navbar.icon_svg(tone:)}" }
  end

  def self.digest(brand) = Digest::SHA256.hexdigest(drawings(brand).join)

  def test_each_brand_draws_exactly_what_it_drew_when_pinned
    assert_equal DIGESTS, Navbar.brands.to_h { |brand| [brand, self.class.digest(brand)] }
  end

  # Task logo-original-and-alt: every ORIGINAL drawing of each brand that has one (light and dark: the watermark has
  # no colouring), pinned as first shipped. DIGESTS above are the Alt drawings, which that task left as they were.
  ORIGINAL_DIGESTS = {
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 164e879a….
    "industries" => "1b52a88e0bfdcd28f3463e90ea710428e04c54acef9e44127a97865df21a8cc1",
    # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
    # 2026-10-14 12:16: "the icons need to have the margins cleaned up"); was 9ba3b7bf…. Industries did not move.
    # Re-taken DELIBERATELY by task turf-two-lines-and-welding-blue, when Turf Monster gained the two-line form beside its
    # own one line (Alex McRitchie 2026-10-28, Option A); its existing drawings did not move: without the two-line ones
    # the digest is still 3c80db67….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 7f23ccfc….
    "turf" => "629b5e69cf7d6bdefad8f9a4c8c44903ba009c51a9f2e14afa3990a74f4a5f5e",
    # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
    # 2026-10-14 12:16: "the icons need to have the margins cleaned up"); was 0f1083dc…. Industries did not move.
    # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the helmet's rim became one width and its peaks moved onto the midline; was 18303e01….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was 34d48fba….
    "welding" => "01f014f9e8c7b30953d977502336e1bb37dd12e71356d94f84463d9be66274f2",
    # Re-taken DELIBERATELY by task kit-export-and-clear-lens, when v2's Original lens window became a hole in the
    # silhouette, not an opaque white shape (Alex McRitchie 2026-10-12: "remove the white of the lens so I can see it clear"); was
    # 7635ac2b…. Every other pin, Alt and Original, did not move by a byte.
    # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
    # 2026-10-14 12:16: "the icons need to have the margins cleaned up"); was da4a25d2…. Industries did not move.
    # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the helmet's rim became one width and its peaks moved onto the midline, and v2's lens frame became the middle third; was c7edf77b….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was b40aa5b7….
    "welding_v2" => "e95934e578439d76484a00100a16c3b781f0326213d8ea631f9663e67710e2a9",
    # Added by task cooling-brand-kit: the two-colour range (blue faces under white ridges, the ridges navy on light).
    # Re-taken DELIBERATELY in the same task, when the name became COLORADO COMMERCIAL COOLING (an ending of two
    # Montserrat words) and the tagline was dropped (Alex McRitchie 2026-12-03: "'Colorado' line 1 and on line 2
    # 'Commercial Cooling'"); was 0efb0f0f…. No other brand moved.
    # Re-taken DELIBERATELY by task cooling-brand-kit, when every Stacked Logo's foot became its last line's lowest
    # ink, not its baseline (round letters were cut off); its Navbar Logos and icons did not move; was c7ac2329….
    # Re-taken DELIBERATELY by task cooling-brand-kit, when its Stacked Logo gained the snowflake ornament (Alex McRitchie
    # 2026-12-03: "your missing the snow flake detail"); its Navbar Logos and icons did not move; was 9c80b4f1….
    "cooling" => "01f5e08a254b3edbcfa71e34ba8387be5609c2ead54088ad2db48962c4f67a1e"
  }.freeze

  def self.original_drawings(brand)
    navbar = Navbar.new(brand)
    stacked = Stacked.new(brand)
    flags = [false, true]
    navbars = Navbar::RULES.keys.product(Navbar::TEXTS, Navbar::BAKED, flags).map do |rule, text, tone, guides|
      "#{brand}-navbar-rule#{rule}-#{text}-#{tone}-original-#{guides}\n#{navbar.svg(rule:, text:, tone:, guides:, colouring: :original)}"
    end
    stackeds = stacked.forms.product(Navbar::TEXTS, Navbar::BAKED, flags).map do |form, text, tone, guides|
      "#{brand}-stacked-#{form}-#{text}-#{tone}-original-#{guides}\n#{stacked.svg(form:, text:, tone:, guides:, colouring: :original)}"
    end
    navbars + stackeds + Navbar::BAKED.map { |tone| "#{brand}-icon-#{tone}-original\n#{navbar.icon_svg(tone:, colouring: :original)}" }
  end

  def test_each_original_draws_exactly_what_it_drew_when_pinned
    originals = Navbar.brands.select { |brand| Navbar.new(brand).original? }
    assert_equal ORIGINAL_DIGESTS, originals.to_h { |brand| [brand, Digest::SHA256.hexdigest(self.class.original_drawings(brand).join)] }
  end
end

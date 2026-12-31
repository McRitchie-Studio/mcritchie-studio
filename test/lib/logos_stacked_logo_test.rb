# frozen_string_literal: true

# [unit] Logos::StackedLogo (task logo-tabs-icon-and-stacked): the 3-2-1
# geometry of the two-line and the one-line form, the computed tracking, the
# text versions and tones it shares with the Navbar Logo, the guide drawing,
# the vector-only output, and the refusals.

require "digest"
require "minitest/autorun"
require "nokogiri"
require_relative "../../lib/logos/navbar_logo"
require_relative "../../lib/logos/stacked_logo"

class LogosStackedLogoTest < Minitest::Test
  Stacked = Logos::StackedLogo
  Navbar = Logos::NavbarLogo
  U = Stacked::U
  # Width / height, from the prototype (earlier-labs/ms_gen_vertical.py) and the closed forms 3n / (1.8n + 8) and,
  # for the one-line form, 3n / (1.8n + 5), where n is the big line's ink width in cap heights.
  RATIOS = {
    ["studio", :first] => 1.078, ["studio", :homogeneous] => 1.078, ["studio", :second] => 1.056,
    ["industries", :first] => 1.073, ["industries", :homogeneous] => 1.073, ["industries", :second] => 1.056
  }.freeze

  # SHA-256 over every stacked logo WITHOUT guides in its brand's own form (3 texts x 3 tones each, "<key>\n<svg>") and
  # every icon (4 brands x 3 tones). The single digest over all four brands (6b40237f…, taken on `accepted` at 4368b9183)
  # was split by task navbar-spacing-and-rotated-guides, when item 4c gave the one-line name the Navbar Logo's new word
  # gap: the two-line brands' digest was taken BEFORE that change and still holds, so they did not move by a byte; Turf
  # Monster's one-line logos and every tagline-form logo were re-taken deliberately after it.
  # The brands ICON_DIGEST and TAGLINE_DIGEST were taken over; a brand added later is pinned on its own in
  # logos_brand_pins_test.rb.
  PINNED = %w[studio industries turf welding].freeze
  # Re-taken DELIBERATELY by task welding-llc-and-v2-helmet, when Commercial Welding v1 took its whole name, COMMERCIAL WELDING LLC (Alex McRitchie, item 5); were f066b3ee… (two-line) and cc5f5a64… (tagline). Studio and Industries did not move (logos_brand_pins_test.rb).
  # Re-taken again by its review fix (v1's WELDING LLC word gap); was 56b61a90…. Studio and Industries did not move.
  # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
  # 2026-10-14 12:16): Studio, Turf Monster and Commercial Welding moved, Industries did not; was 96644c91….
  # Re-taken DELIBERATELY by task turf-two-lines-and-welding-blue: Commercial Welding's dark drawings draw the two-colour
  # helmet (Alex McRitchie 2026-10-28); was d1307be4…; every other drawing in it is byte for byte as before (the per-brand pins say which).
  # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the Commercial Welding helmet's rim became one width and its peaks moved onto the midline; was e04bfca7….
  # Re-taken DELIBERATELY by task cooling-brand-kit: the stacked foot is the last line's lowest ink; was 0ab38bf5….
  TWO_LINE_DIGEST = "b206efd5096f3022551239f5b5e737c3d0be4d224e00ee87cd84e2ae6c734df1"
  # Re-taken DELIBERATELY by task logo-original-and-alt, when Turf Monster's Alt became its single-colour head (turf_mono in the brand green); was b21a2b80….
  # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
  # 2026-10-14 12:16): Studio, Turf Monster and Commercial Welding moved, Industries did not; was e2af15cd….
  # Re-taken DELIBERATELY by task cooling-brand-kit: the stacked foot is the last line's lowest ink; was c87bf0cd….
  ONE_LINE_DIGEST = "ce4aa57071f676f5698134ca0162f2528f1aaa28b56e3395ee7d80eacb33c489"
  # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
  # 2026-10-14 12:16): Studio, Turf Monster and Commercial Welding moved, Industries did not; was 4a47fdc7….
  # Re-taken DELIBERATELY by task turf-two-lines-and-welding-blue: Commercial Welding's dark drawings draw the two-colour
  # helmet (Alex McRitchie 2026-10-28) and v1's tagline is Spark Orange, as the client's logo sets it; was 435ae8ae…;
  # every other drawing in it is byte for byte as before.
  # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the Commercial Welding helmet's rim became one width and its peaks moved onto the midline; was 190c7eda….
  # Re-taken DELIBERATELY by task cooling-brand-kit: the stacked foot is the last line's lowest ink; was 28009869….
  TAGLINE_DIGEST = "5ee3ea2523c62e2951958f5af9fabd45036ed2d8de50960954ce186a5d9d6f7c"
  # Re-taken DELIBERATELY by task logo-original-and-alt, when Turf Monster's Alt became its single-colour head; was 4196eaad….
  # Re-taken DELIBERATELY by task stacked-rule-of-three, when every icon's box became its ink (Logos::IconInk; Alex McRitchie
  # 2026-10-14 12:16): Studio, Turf Monster and Commercial Welding moved, Industries did not; was c3b29586….
  # Re-taken DELIBERATELY by task turf-two-lines-and-welding-blue: Commercial Welding's dark icon is its two-colour
  # helmet (Alex McRitchie 2026-10-28); was 45621d6a…; every other icon is byte for byte as before.
  # Re-taken DELIBERATELY by task welding-helmet-even-rim, when the Commercial Welding helmet's rim became one width and its peaks moved onto the midline; was 570d5e38….
  ICON_DIGEST = "b90ff2c374cfba971be49805058374a27a890f2fe883166c7bbd17a8148db543"
  # Width / height of the tagline form, measured (task stacked-tagline-and-ghost-grid). Each equals 3n / (1.8n + 8), n the
  # name's ink width in cap heights: the tagline form is as tall as the two-line form (icon 0.6W, then 2u, 3u, 2u, 1u).
  # Re-measured when task navbar-spacing-and-rotated-guides made the word gap half a cap height (it sets the name as
  # the one-line form does). Before: studio 1.2708 / 1.2645 / 1.2609, industries 1.3270 / 1.3214 / 1.3215, welding 1.2838.
  TAGLINE_RATIOS = {
    ["studio", :homogeneous] => 1.2736, ["studio", :first] => 1.2674, ["studio", :second] => 1.2638,
    ["industries", :homogeneous] => 1.3290, ["industries", :first] => 1.3235, ["industries", :second] => 1.3236,
    ["welding", :homogeneous] => 1.3284, ["welding", :first] => 1.3284, ["welding", :second] => 1.3284   # 1.2867 before LLC
  }.freeze
  TAGLINES = { "studio" => "BUILD SMARTER", "industries" => "BUILD BETTER", "east49" => "BUILD BETTER", "welding" => "BUILDING STRONG CONNECTIONS", "turf" => nil,
               "welding_v2" => "BUILDING STRONG CONNECTIONS", "cooling" => "COOLING SYSTEMS" }.freeze

  def stacked(brand) = (@stacked ||= {})[brand] ||= Stacked.new(brand)
  def doc(svg) = Nokogiri::XML(svg) { |config| config.strict }
  def refusal(&) = assert_raises(Navbar::Error, &).message

  # A word of the brand's name set at 1u with no tracking, in `text`'s weights: its own ink width, in design units. A
  # tagline line (word 2) is never set this way.
  def natural_width(brand, word, text)
    logo = stacked(brand)
    return 0 if word == 2

    weight = logo.send(:edited_weights, text, Navbar::NO_EDITS)[word]
    logo.send(:place, logo.send(:letters, logo.instance_variable_get(:@words)[word], weight), U, 0, word, 0).last
  end
  def style(brand, **changes) = { "x" => Navbar.styles.fetch(brand).merge(changes.transform_keys(&:to_s)) }
  def glyph(char, weight) = Navbar.glyphs.fetch(weight.to_s).fetch("glyphs").fetch(char)

  # [left ink edge, right ink edge] of a run of placed letters set from `glyphs` (same order).
  def ink(placed, glyphs)
    [placed.first[:x] + glyphs.first["l"] * placed.first[:cap], placed.last[:x] + glyphs.last["r"] * placed.last[:cap]]
  end

  def test_the_box_matches_the_prototype_and_the_closed_form
    RATIOS.each do |(brand, text), ratio|
      box = stacked(brand).layout(text:)
      assert_in_delta ratio, box.width / box.height, 0.01, "#{brand} #{text}"
      _, _, width, height = doc(stacked(brand).svg(text:)).root["viewBox"].split.map(&:to_f)
      assert_in_delta ratio, width / height, 0.01, "#{brand} #{text} viewBox"
    end
    Navbar::TEXTS.each do |text|
      box = stacked("turf").layout(text:)
      assert_in_delta 1.28, box.width / box.height, 0.02, "turf #{text}"
      assert_in_delta 3 * (box.width / (3 * U)) / (1.8 * (box.width / (3 * U)) + 5), box.width / box.edges.last, 1e-9, "turf #{text}: the one-line closed form"
    end
  end

  def test_welding_meets_the_closed_form_on_its_own_letterings_width
    word = Navbar.letterings.fetch("welding").fetch("words").fetch("COMMERCIAL")
    n = word[0...-1].sum { |letter| letter["adv"] } + word.last["r"] - word.first["l"]   # the big line's ink width in cap heights
    Navbar::TEXTS.each do |text|
      box = stacked("welding").layout(text:)
      assert_in_delta n * 3 * U, box.width, 1e-9, text
      assert_in_delta 3 * n / (1.8 * n + 8), box.width / box.edges.last, 1e-9, text
    end
  end

  def test_two_lines_stack_as_icon_2u_big_line_3u_2u_small_line_1u
    box = stacked("studio").layout(text: :first)
    assert_equal :two_line, box.form
    big = "McRITCHIE".chars.map { |char| glyph(char, 800) }
    assert_in_delta big[0...-1].sum { |g| g["adv"] } * 3 * U + (big.last["r"] - big.first["l"]) * 3 * U, box.width, 1e-9, "the big line's ink is the width"
    assert_in_delta 0.6 * box.width, box.icon_height, 1e-9
    top = box.icon_height
    assert_equal [0, top, top + 2 * U, top + 5 * U, top + 7 * U, top + 8 * U], box.edges
    assert_in_delta 0.6 * box.width + 8 * U, box.edges.last, 1e-9

    first, second = box.letters.partition { |letter| letter[:word].zero? }
    assert_equal [[top + 5 * U, 3 * U]], first.map { |l| [l[:baseline], l[:cap]] }.uniq, "the big line: capitals 3u, on the fourth edge"
    assert_equal [[top + 8 * U, U]], second.map { |l| [l[:baseline], l[:cap]] }.uniq, "the small line: capitals 1u, on the last edge"
    left, right = ink(first, big)
    assert_in_delta 0, left, 1e-9
    assert_in_delta box.width, right, 1e-9

    paths = doc(stacked("studio").svg(text: :first)).css("path[transform]")
    assert_equal ["scale(120.0000)"] * 9 + ["scale(40.0000)"] * 6, paths.map { |p| p["transform"][/scale.*/] }
    assert_equal [format("%.2f", top + 5 * U)] * 9 + [format("%.2f", top + 8 * U)] * 6, paths.map { |p| p["transform"][/,([\d.]+)\)/, 1] }
  end

  def test_the_small_line_is_tracked_between_letters_to_60_percent_and_centred
    { "studio" => [:first, 300], "industries" => [:second, 700] }.each do |brand, (text, weight)|
      box = stacked(brand).layout(text:)
      small = box.letters.select { |letter| letter[:word] == 1 }
      glyphs = stacked(brand).words[1].chars.map { |char| glyph(char, weight) }
      left, right = ink(small, glyphs)
      assert_in_delta 0.6 * box.width, right - left, 1e-9, "#{brand}: 60% of the big line"
      assert_in_delta box.icon_height, right - left, 1e-9, "#{brand}: the icon is as tall as the small line is wide"
      assert_in_delta box.width / 2, (left + right) / 2, 1e-9, "#{brand}: centred, so nothing trails the last letter"

      steps = small.each_cons(2).zip(glyphs).map { |(a, b), g| (b[:x] - a[:x]) / U - g["adv"] }
      assert_operator steps.min, :>, 0, "#{brand}: tracked out, never in"
      steps.each { |step| assert_in_delta steps.first, step, 1e-9, "#{brand}: the same space between every pair" }
      natural = glyphs[0...-1].sum { |g| g["adv"] } + glyphs.last["r"] - glyphs.first["l"]
      assert_in_delta (0.6 * box.width / U - natural) / (glyphs.size - 1), steps.first, 1e-9, brand
    end
  end

  def test_the_one_line_form_sets_the_whole_name_as_the_navbar_logo_does
    box = stacked("turf").layout(text: :second)
    assert_equal :one_line, box.form
    assert_equal :one_line, stacked("turf").form
    assert_in_delta 0.6 * box.width, box.icon_height, 1e-9
    assert_equal [0, box.icon_height, box.icon_height + 2 * U, box.icon_height + 5 * U], box.edges
    assert_in_delta 0.6 * box.width + 5 * U, box.edges.last, 1e-9
    assert_equal [[box.edges.last, 3 * U]], box.letters.map { |l| [l[:baseline], l[:cap]] }.uniq, "one line, capitals 3u"

    navbar = Navbar.new("turf").layout(rule: 4, text: :second)
    scale = 3 * U / navbar.cap
    assert_equal 11, box.letters.size
    box.letters.zip(navbar.letters).each do |mine, theirs|
      assert_equal [theirs[:d], theirs[:word]], [mine[:d], mine[:word]]
      assert_in_delta (theirs[:x] - navbar.name_left) * scale, mine[:x], 1e-6, "the brand's tracking and word gap, at this size"
    end
    assert_in_delta (navbar.width - navbar.name_left) * scale, box.width, 1e-6
  end

  def test_everything_is_centred_and_the_icon_is_scaled_to_its_height
    Navbar.brands.product(Navbar::TONES).each do |brand, tone|
      box = stacked(brand).layout(text: :first, tone:)
      key = { %w[welding dark] => "welding_original", %w[welding watermark] => "welding_mono", %w[turf watermark] => "turf_mono", %w[turf light] => "turf_mono", %w[turf dark] => "turf_mono",
              %w[welding_v2 dark] => "welding_v2_original", %w[welding_v2 watermark] => "welding_v2_mono" }.fetch([brand, tone.to_s], brand == "east49" ? "industries" : brand)
      icon = Navbar.icons.fetch(key)
      icon_width = icon["w"] * box.icon_height / icon["h"]
      assert_in_delta (box.width - icon_width) / 2, box.icon_left, 1e-9, "#{brand} #{tone}"

      root = doc(stacked(brand).svg(text: :first, tone:)).root
      group = tone == :watermark ? root.element_children.first.element_children.first : root.element_children.first
      assert_equal format("translate(%.2f,0)", box.icon_left), group["transform"], "#{brand} #{tone}"
      assert_equal format("scale(%.5f)", box.icon_height / icon["h"]), group.element_children.first["transform"], "#{brand} #{tone}"
      assert_equal icon.fetch("layers").map { |l| l["d"] }, group.css("path").map { |p| p["d"] }, "#{brand} #{tone}"
    end
  end

  def test_text_versions_and_tones_take_the_navbar_logos_weights_and_fills
    Navbar.brands.product(Navbar::TEXTS, Navbar::TONES).each do |brand, text, tone|
      next if stacked(brand).form == :three_line   # its lines differ from the Navbar Logo's: #test_the_three_line_form_*
      mine = doc(stacked(brand).svg(text:, tone:))
      mine.css("g.ornament").each(&:remove)   # the Stacked Logo's own ornament: #test_the_ornament_*
      theirs = doc(Navbar.new(brand).svg(rule: 4, text:, tone:))
      look = ->(xml, css) { xml.css(css).map { |p| [p["d"], p["fill"], p["fill-rule"]] } }
      where = "#{brand} #{text} #{tone}"
      assert_equal look.(theirs, "path[transform]"), look.(mine, "path[transform]"), "#{where}: the same letters in the same fills"
      assert_equal look.(theirs, "path:not([transform])"), look.(mine, "path:not([transform])"), "#{where}: the same icon layers and fills"
      assert_operator look.(mine, "path[transform]").size, :>=, 11, where
    end
  end

  def test_a_logo_without_guides_is_paths_only_in_its_own_box
    Navbar.brands.product(Navbar::TEXTS, Navbar::TONES).each do |brand, text, tone|
      svg = stacked(brand).svg(text:, tone:)
      xml = doc(svg)
      box = stacked(brand).layout(text:, tone:)
      where = "#{brand} #{text} #{tone}"
      assert_empty xml.errors, where
      assert_equal %w[g path svg], xml.xpath("//*").map(&:name).uniq.sort, where
      refute_match(/href|url\(|@font-face|<style|data:|<text|<image|<line/, svg, where)
      assert_equal format("0 0 %.2f %.2f", box.width, box.height), xml.root["viewBox"], where
      assert_equal [format("%.2f", box.width), format("%.2f", box.height)], [xml.root["width"], xml.root["height"]], where
    end
    assert_equal stacked("studio").svg, stacked("studio").svg(text: :homogeneous, tone: :light, guides: false), "the defaults"
  end

  def test_a_watermark_is_one_fill_inside_one_translucent_group
    Navbar.brands.each do |brand|
      svg = stacked(brand).svg(text: :first, tone: :watermark)
      xml = doc(svg)
      assert_equal [["g", "0.6"]], xml.root.element_children.map { |node| [node.name, node["opacity"]] }, brand
      assert_equal 1, svg.scan("opacity").size, brand
      assert_equal ["#FFFFFF"], xml.css("path").map { |p| p["fill"] }.uniq, brand
    end
  end

  # Every guide drawing: [brand, form, tone].
  def guided = Navbar.brands.flat_map { |brand| stacked(brand).forms.product(Navbar::TONES).map { |form, tone| [brand, form, tone] } }

  def ghost_fill(brand, tone) = tone == :watermark ? "#FFFFFF" : Navbar.styles.fetch(brand).fetch("tones").fetch(tone.to_s).fetch("text")

  # The ruler's copies, by baseline: { baseline => letters drawn at 1u right of the logo }.
  def ruler_rows(xml, box)
    xml.css("g.guide-ghosts > path").select { |p| p["transform"][/translate\(([-\d.]+),/, 1].to_f > box.width }
       .group_by { |p| p["transform"][/,([-\d.]+)\)/, 1].to_f }
  end

  def test_guides_are_the_logo_untouched_then_a_ghost_group_then_a_line_group
    guided.each do |brand, form, tone|
      where = "#{brand} #{form} #{tone}"
      plain = stacked(brand).svg(form:, tone:, text: :first)
      svg = stacked(brand).svg(form:, tone:, text: :first, guides: true)
      xml = doc(svg).remove_namespaces!
      assert_includes svg, plain[/<svg[^>]*>(.*)<\/svg>/, 1], "#{where}: the logo itself, to the byte"
      ghosts, lines = xml.root.element_children.to_a.last(2)
      assert_equal [["g", "guide-ghosts"], ["g", "guide-lines"]], [ghosts, lines].map { |g| [g.name, g["class"]] }, where
      assert_equal Stacked::GHOST_OPACITY.fetch(tone).to_s, ghosts["opacity"], where
      assert_operator ghosts["opacity"].to_f, :<, 0.4, "#{where}: the ghosts are faint"
      assert_equal [ghost_fill(brand, tone)], ghosts.css("path").map { |p| p["fill"] }.uniq, "#{where}: the logo's own text colour"
      refute_includes svg[svg.index('<g class="guide-ghosts"')..svg.index('<g class="guide-lines"')], Stacked::GUIDE, "#{where}: no ghost in the guide magenta"
      assert_equal %w[line text], lines.element_children.map(&:name).uniq.sort, "#{where}: lines and numbers only"
      assert_equal [Stacked::GUIDE], (lines.css("line").map { |l| l["stroke"] } + lines.css("text").map { |t| t["fill"] }).uniq, where
      assert_equal ["1.0"], lines.css("line").map { |l| l["stroke-width"] }.uniq, "#{where}: thinner than the 1.5 before"
      assert_empty xml.css("g[opacity] g.guide-ghosts, g[opacity] g.guide-lines"), "#{where}: never inside a watermark's group"
    end
  end

  def test_the_ruler_stacks_one_copy_of_the_small_line_per_unit_numbered_in_each_band
    { "studio" => [:two_line, "STUDIO"], "industries" => [:tagline, "BUILD BETTER"], "welding" => [:tagline, "BUILDING STRONG CONNECTIONS"],
      "turf" => [:one_line, "Turf Monster"] }.each do |brand, (form, line)|
      box = stacked(brand).layout(form:, text: :first)
      xml = doc(stacked(brand).svg(form:, text: :first, guides: true)).remove_namespaces!
      rows = ruler_rows(xml, box)
      bands = form == :one_line ? [2, 3] : [2, 3, 2, 1]
      tops = box.edges.drop(1)
      expected = bands.zip(tops).flat_map { |size, top| (1..size).map { |row| (top + row * U).round(2) } }
      assert_equal expected, rows.keys.sort, "#{brand}: a copy on every unit from the icon's foot to the logo's foot, edge to edge"
      assert_in_delta box.edges.last, rows.keys.max, 0.01, brand
      rows.each_value do |copy|
        assert_equal [format("scale(%.4f)", U)], copy.map { |p| p["transform"][/scale.*/] }.uniq, "#{brand}: each copy is 1u"
        assert_equal line.delete(" ").size, copy.size, "#{brand}: the whole small line"
      end
      numbers = xml.css("g.guide-lines text").map(&:text)
      assert_equal ["1"] + bands.flat_map { |size| (1..size).map(&:to_s) }, [numbers.last] + numbers[0...-1], "#{brand}: 1-2, 1-2-3, 1-2, 1, and the icon's 1"
    end
  end

  # Item 4a (task navbar-spacing-and-rotated-guides): the ruler's copies were set untracked, so each was narrower than
  # the real small line. Each copy is now the small line exactly as the logo sets it, and exactly as wide.
  def test_each_ruler_copy_is_the_small_line_with_its_tracking_and_as_wide
    guided.each do |brand, form, tone|
      box = stacked(brand).layout(form:, tone:, text: :second)
      xml = doc(stacked(brand).svg(form:, tone:, text: :second, guides: true)).remove_namespaces!
      where = "#{brand} #{form} #{tone}"
      real = small_line(box).reject { |l| l[:d].empty? }
      real_width = box.line_width * real.first[:cap]
      small = if form == :one_line then box.width
              elsif form == :three_line then Navbar.styles.dig(brand, "lines", "second", "width") * box.width   # its art's own share
              else [0.6 * box.width, natural_width(brand, real.first[:word], :second)].max
              end
      assert_in_delta(small, real_width, 1e-6, "#{where}: the real small line's ink width (60%, or a wider word's own)")
      ruler_rows(xml, box).each do |baseline, copy|
        assert_equal real.map { |l| l[:d] }, copy.map { |p| p["d"] }, "#{where} #{baseline}: the whole small line"
        xs = copy.map { |p| translate(p).first }
        real.zip(xs).each do |letter, x|
          assert_in_delta (letter[:x] - real.first[:x]) * U / letter[:cap], x - xs.first, 0.02, "#{where}: the same steps as the real line, at 1u"
        end
        ink = box.line.reject { |l| l[:d].empty? }
        copy_width = xs.last + ink.last[:r] * U - (xs.first + ink.first[:l] * U)
        assert_in_delta real_width * U / real.first[:cap], copy_width, 0.02, "#{where}: as wide as the real line at 1u"
        assert_in_delta box.width + Stacked::RULER_X, xs.first + ink.first[:l] * U, 0.02, "#{where}: from the ruler's left edge"
      end
    end
  end

  def icon_box(brand, tone, box)
    key = { %w[welding dark] => "welding_original", %w[welding watermark] => "welding_mono", %w[turf watermark] => "turf_mono", %w[turf light] => "turf_mono", %w[turf dark] => "turf_mono",
              %w[welding_v2 dark] => "welding_v2_original", %w[welding_v2 watermark] => "welding_v2_mono" }.fetch([brand, tone.to_s], brand == "east49" ? "industries" : brand)
    icon = Navbar.icons.fetch(key)
    [box.icon_left, 0, box.icon_left + icon["w"] * box.icon_height / icon["h"], box.icon_height]
  end

  def translate(node) = node["transform"][/translate\(([-\d.]+),([-\d.]+)\)/, 0].then { |t| t.scan(/[-\d.]+/).map(&:to_f) }

  # The small line as the logo itself draws it: the second word, the tagline, or in the one-line form the whole name.
  def small_line(box) = box.letters.select { |l| { two_line: [1], tagline: [2], one_line: [0, 1], three_line: [1] }.fetch(box.form).include?(l[:word]) }
  # The forms set in the 3-2-1 bands (every gap 2u, the small line 1u); the three-line form takes its brand's measured sizes.
  def banded(brand) = stacked(brand).forms - [:three_line]

  # Task cooling-brand-kit (the coordinator, 2026-12-03, on review-brand/stacked-dark-on-1A1535.png: "its letters look
  # cut off at the baseline, the G and the C bowls especially"). The box ended on the last line's baseline, so every
  # round letter's dip below it (0.0198 of a cap in Montserrat 800) was cut off, in every brand. The foot is now the
  # last line's lowest ink. Checked here against the letters' own path data, not the library's measure: the largest y
  # any letter's path names (on-curve or control point), which for these glyphs is the bottom of the bowl.
  def test_the_box_reaches_the_last_lines_lowest_ink_in_every_form_and_tone
    number = /[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?/
    # [the lowest on-curve point, the lowest point of any kind]: the ink's foot lies between them (a cubic's control
    # points reach past its curve; Montserrat's bowls bottom out on an on-curve point, so for it the two agree).
    lowest = lambda do |d|
      segments = d.scan(/([A-Za-z])([^A-Za-z]*)/).map { |command, numbers| [command.upcase, numbers.scan(number).map(&:to_f)] }
      ys = ->(only_ends) do
        segments.flat_map do |command, n|
          step = { "Q" => 4, "C" => 6 }.fetch(command, 2)
          next n if command == "V"
          next [] if %w[H Z].include?(command)
          only_ends ? n.each_slice(step).map(&:last) : n.each_slice(2).map(&:last)
        end.max.to_f
      end
      [ys.(true), ys.(false)]
    end
    dipped = 0
    Navbar.brands.each do |brand|
      stacked(brand).forms.product(Navbar::TEXTS, Navbar::TONES, Stacked::PROPORTIONS).each do |form, text, tone, proportion|
        box = stacked(brand).layout(form:, text:, tone:, proportion:)
        where = "#{brand} #{form} #{text} #{tone} #{proportion}"
        last = box.letters.select { |l| (l[:baseline] - box.edges.last).abs < 1e-9 && !l[:d].empty? }
        refute_empty last, where
        on_curve, any = last.map { |l| lowest.(l[:d]).map { |y| y * l[:cap] } }.transpose.map(&:max)
        assert_operator box.foot, :>=, box.edges.last + [on_curve, 0].max - 1e-6, "#{where}: no letter's ink below the foot"
        assert_operator box.foot, :<=, box.edges.last + [any, 0].max + 1e-6, "#{where}: and no margin below the ink"
        dip = on_curve
        assert_in_delta box.ornament ? box.ornament[:y] + box.ornament[:height] : box.foot, box.height, 1e-9, "#{where}: the box ends on its lowest ink"
        _, _, _, height = doc(stacked(brand).svg(form:, text:, tone:, proportion:)).root["viewBox"].split.map(&:to_f)
        assert_in_delta box.height, height, 0.006, "#{where}: the viewBox reaches it"
        dipped += 1 if dip.positive?
      end
    end
    assert_operator dipped, :>, 0, "some last line has a round letter, so the box grew below its baseline"
    cooling = stacked("cooling").layout(text: :second)
    assert_in_delta 0.0115 * cooling.letters.last[:cap], cooling.foot - cooling.edges.last, 1e-3, "COOLING SYSTEMS' O, G and S, Montserrat 500"
  end

  # Task cooling-brand-kit (Alex McRitchie 2026-12-03: "your missing the snow flake detail"): Colorado Commercial
  # Cooling's snowflake and its two rules, the library's one STACKED ORNAMENT. Every point of the ornament's ink, after
  # its transform, lies inside the viewBox, in every form, text, tone, colouring and proportion; the flake's foot is the
  # box's foot (its box is its ink), and it sits under the last line, centred, its rules level with its middle.
  def test_the_ornament_ink_sits_inside_the_viewbox_in_every_form_and_tone
    logo = stacked("cooling")
    icon = Navbar.icons.fetch("cooling_snowflake")
    points = ->(d) { d.scan(/[-+]?(?:\d+\.?\d*|\.\d+)/).map(&:to_f).each_slice(2).to_a }
    logo.forms.product(Navbar::TEXTS, Navbar::TONES, Stacked::PROPORTIONS, logo.colourings).each do |form, text, tone, proportion, colouring|
      where = "cooling #{form} #{text} #{tone} #{proportion} #{colouring}"
      box = logo.layout(form:, text:, tone:, proportion:, colouring:)
      root = doc(logo.svg(form:, text:, tone:, proportion:, colouring:)).root
      _, _, width, height = root["viewBox"].split.map(&:to_f)
      ornament = root.at_css("g.ornament") or flunk("#{where}: no ornament")
      mark, *rules = ornament.element_children
      dx, dy = mark["transform"][/translate\(([^)]+)\)/, 1].split(",").map(&:to_f)
      scale = mark.element_children.first["transform"][/scale\(([^)]+)\)/, 1].to_f
      ink = points.(mark.at_css("path")["d"]).map { |x, y| [dx + (x * scale), dy + (y * scale)] } + rules.flat_map { |r| points.(r["d"]) }
      xs, ys = ink.transpose
      assert_operator xs.min, :>=, 0, where
      assert_operator xs.max, :<=, width + 0.01, where
      assert_operator ys.min, :>=, box.foot - 1e-6, "#{where}: under the last line's ink"
      assert_in_delta height, ys.max, 0.01, "#{where}: the flake's foot is the box's foot"
      assert_in_delta width / 2, dx + (icon["w"] * scale / 2), 0.01, "#{where}: centred"
      assert_equal 2, rules.size, where
      rules.each { |r| assert_in_delta dy, points.(r["d"]).map(&:last).min, 0.01, "#{where}: a rule level with the flake's flat top" }
      fill = { %w[light original] => "#0477BE", %w[dark original] => "#0477BE", %w[light alt] => "#011733", %w[dark alt] => "#FFFFFF" }
               .fetch([tone.to_s, colouring.to_s], logo.watermark["fill"])
      assert_equal [fill], ornament.css("path").map { |p| p["fill"] }.uniq, "#{where}: one fill"
    end
  end

  # Review zap (task cooling-brand-kit): the second line's side rules sit inside the box under both small lines; Match
  # tracks COMMERCIAL out to W, so it draws none rather than rules past the box's edges.
  def test_the_three_line_side_rules_stay_inside_the_box_under_every_small_line
    logo = stacked("cooling")
    Stacked::SMALL_LINES.product(Stacked::PROPORTIONS) do |small_line, proportion|
      box = logo.layout(form: :three_line, small_line:, proportion:)
      assert_equal(small_line == :match ? 0 : 2, box.side_rules.size, "#{small_line} #{proportion}")
      box.side_rules.each { |x, _, w, _| assert_operator(x, :>=, 0); assert_operator(x + w, :<=, box.width + 1e-6) }
    end
  end

  # Alex McRitchie 2026-12-03: "for the CCC lets try to make the stack with three plus the lower half snowflake". The
  # source's three lines, each at the size its art measures (style `lines:`, shares of COLORADO's ink width W):
  # COLORADO as the Navbar Logo sets it, COMMERCIAL in the second word's fill between two rules, COOLING SYSTEMS.
  def test_the_three_line_form_sets_the_sources_lines_at_their_measured_sizes
    logo = stacked("cooling")
    lines = Navbar.styles.fetch("cooling").fetch("lines")
    two, three = lines.values_at("second", "third")
    navbar = Navbar.new("cooling")
    Navbar::TEXTS.product(Navbar::TONES, Stacked::PROPORTIONS).each do |text, tone, proportion|
      where = "cooling #{text} #{tone} #{proportion}"
      box = logo.layout(text:, tone:, proportion:)
      w = box.width
      words = box.letters.group_by { |l| l[:word] }
      weights = logo.send(:edited_weights, text, Navbar::NO_EDITS)
      assert_equal navbar.send(:letters, "COLORADO", weights[0]).map { |g| g["d"] }, words[0].map { |l| l[:d] }, "#{where}: COLORADO"
      assert_equal [Stacked::BIG * U], words[0].map { |l| l[:cap] }.uniq, where
      assert_equal navbar.send(:letters, "COMMERCIAL", weights[1]).map { |g| g["d"] }, words[1].map { |l| l[:d] }, "#{where}: COMMERCIAL alone"
      assert_equal "COOLING SYSTEMS".chars.map { |c| glyph(c, Stacked::TAGLINE_WEIGHT)["d"] }, words[2].map { |l| l[:d] }, "#{where}: the tagline"
      [[1, two, "COMMERCIAL", weights[1]], [2, three, "COOLING SYSTEMS", Stacked::TAGLINE_WEIGHT]].each do |index, line, chars, weight|
        glyphs = index == 1 ? navbar.send(:letters, chars, weight) : chars.chars.map { |c| glyph(c, weight) }
        left, right = ink(words[index], glyphs)
        assert_in_delta line["cap"] * w, words[index].first[:cap], 1e-9, "#{where}: line #{index + 1}'s capitals"
        assert_in_delta line["width"] * w, right - left, 1e-6, "#{where}: line #{index + 1} tracked to its share"
        assert_in_delta w / 2, (left + right) / 2, 1e-6, "#{where}: line #{index + 1} centred"
      end
      icon_bottom, top = box.edges.values_at(1, 2)
      assert_in_delta lines.dig("icon", "gap") * w, top - icon_bottom, 1e-9, where
      assert_in_delta two["gap"] * w, box.edges[4] - box.edges[3], 1e-9, where
      assert_in_delta three["gap"] * w, box.edges[6] - box.edges[5], 1e-9, where
      assert_equal box.edges[3..].values_at(0, 2, 4), [words[0], words[1], words[2]].map { |run| run.first[:baseline] }, "#{where}: each line on its band's baseline"
      assert_in_delta lines.dig("icon", "width") * w, box.icon_width, 1e-9, where unless proportion == :rule_of_three

      left, right = ink(words[1], navbar.send(:letters, "COMMERCIAL", weights[1]))
      rule = two.fetch("rule")
      assert_equal 2, box.side_rules.size, where
      (rx, ry, rw, rh), (sx, sy, sw, sh) = box.side_rules
      assert_in_delta rule["length"] * w, rw, 1e-9, where
      assert_in_delta rule["thickness"] * w, rh, 1e-9, where
      assert_in_delta left - (rule["gap"] * w), rx + rw, 1e-6, "#{where}: the left rule, gap from COMMERCIAL"
      assert_in_delta right + (rule["gap"] * w), sx, 1e-6, "#{where}: the right rule"
      assert_equal [ry, rw, rh], [sy, sw, sh], "#{where}: a matched pair"
      assert_in_delta box.edges[5] - (two["cap"] * w / 2), ry + (rh / 2), 1e-6, "#{where}: level with COMMERCIAL's middle"
      assert_operator rx, :>=, 0, where
      assert_operator sx + sw, :<=, w, where
    end
    root = doc(logo.svg(text: :second, tone: :dark))
    commercial = root.css("path[transform]").select { |p| p["fill"] == "#F56809" }
    assert_equal 10, commercial.size, "COMMERCIAL leads in Signal Orange"
    assert_equal 2, root.css("path:not([transform])").count { |p| p["fill"] == "#F56809" }, "its two rules too"
    assert_equal 8 + 14, root.css("path[transform]").count { |p| p["fill"] == "#FFFFFF" }, "COLORADO and COOLING SYSTEMS (its space draws nothing) in the text's white"
    hidden = logo.layout(edits: { tagline: { visible: false } })
    assert_equal logo.layout.height, hidden.height, "hiding the tagline keeps every band"
    assert_equal 18, hidden.letters.size, "COLORADO and COMMERCIAL only"
  end

  def test_a_bad_three_line_style_is_refused_when_the_brand_loads
    cooling = Navbar.styles.fetch("cooling")
    lines = cooling.fetch("lines")
    {
      style("studio", lines:) => /lines is for `stacked: three_line` only/,
      style("cooling", tagline: nil) => /stacked: three_line needs a tagline/,
      style("cooling", tagline: "SYSTEMS") => /the tagline must begin with the rest of the name, "COOLING"/,
      style("cooling", lines: lines.except("third")) => /lines must be a map of icon \(width, gap\), second/,
      style("cooling", lines: lines.merge("third" => { "cap" => 0.03, "width" => 0.7 })) => /lines must be a map/,
      style("cooling", lines: lines.merge("third" => lines["third"].merge("width" => 1.2))) => /lines.third.width must be at most/,
      style("cooling", lines: lines.merge("icon" => { "width" => 0, "gap" => 0.03 })) => /lines.icon.width must be a share/,
      style("cooling", lines: lines.merge("second" => lines["second"].merge("rule" => { "length" => 0.3, "thickness" => 0.01, "gap" => 0.05 }))) => /lines.second and its rules span/
    }.each { |styles, message| assert_match message, refusal { Stacked.new("x", styles:) } }
  end

  def test_the_ornament_is_opt_in_and_stacked_only
    assert_equal %w[cooling], Navbar.brands.select { |brand| stacked(brand).layout.ornament }, "no other brand has one"
    refute_includes Navbar.new("cooling").svg(rule: 4), "ornament", "never in the Navbar Logo"
    refute_includes Navbar.new("cooling").icon_svg, "cooling_snowflake", "never in the Icon"
    big = stacked("cooling").layout(text: :second)
    assert_in_delta 0.128 * big.width, big.ornament[:width], 1e-9, "a share of the big line's width"
  end

  # Alex McRitchie 2026-12-03: "to save space cut out the top of the snow flake": the flake is cut along a level line
  # through its centre and only the lower half kept. Its flat top is the box's top and where the rules run; it is
  # mirror-symmetric left to right, and keeps the whole flake's width (its lower diagonal arms reach as far).
  def test_the_snowflake_is_its_lower_half_symmetric_left_to_right
    flake = Navbar.icons.fetch("cooling_snowflake")
    points = flake.fetch("layers").first.fetch("d").scan(/[-+]?(?:\d+\.?\d*|\.\d+)/).map(&:to_f).each_slice(2).to_a
    points.each do |x, y|
      assert points.any? { |mx, my| (mx - (flake["w"] - x)).abs < 0.02 && (my - y).abs < 0.02 }, "#{x},#{y} has its mirror"
    end
    assert_equal 0, flake["rule_y"], "the rules run along the cut"
    top = points.select { |_, y| y.abs < 1e-9 }.map(&:first)
    assert_operator top.max - top.min, :>, 20, "a flat top: the cut ring's straight edge"
    assert_in_delta 100, flake["h"], 0.01, "the bottom arm's reach, no more: nothing above the centre"
  end

  def test_a_bad_ornament_is_refused_when_the_brand_loads
    style = ->(ornament) { Navbar.styles.merge("cooling" => Navbar.styles.fetch("cooling").merge("ornament" => ornament)) }
    good = Navbar.styles.fetch("cooling").fetch("ornament")
    [[good.merge("size" => 1), /must be a map of icon, width, gap, rule, original/],
     [good.merge("icon" => "cooling_original"), /icon cooling_original must have one layer/],
     [good.merge("width" => 0), /width must be a share/],
     [good.merge("rule" => { "length" => 0.5, "thickness" => 0.01, "gap" => 0.05 }), /more than all of it/],
     [good.merge("rule" => { "length" => 0.2 }), /rule must be a map of length, thickness, gap/],
     [good.except("original"), /needs an original fill/]].each do |ornament, message|
      assert_match message, refusal { Stacked.new("cooling", styles: style.(ornament)) }
    end
    no_original = Navbar.styles.fetch("studio").merge("ornament" => good)
    assert_match(/has an original fill, but the brand has no Original/, refusal { Stacked.new("studio", styles: Navbar.styles.merge("studio" => no_original)) })
  end

  # Task cooling-brand-kit: Colorado Commercial Cooling's mountain range is about three times as wide as it is tall, so
  # as tall as the small line is wide it would overhang the name (1.76 of COLORADO's width). 3-2-1 sizes such an icon by
  # its WIDTH instead: as wide as the small line, its height from its own aspect. The proof is the same small line,
  # laid flat above the icon rather than turned beside it, under a bracket ticked at the icon's two edges.
  def test_an_icon_too_wide_for_its_height_takes_its_width
    icon = Navbar.icons.fetch("cooling")
    assert_operator icon["w"] / icon["h"], :>, 2.5, "the mountain range is landscape"
    # Colorado Commercial Cooling as it first stacked, on two lines (its own form is now three lines, sized from its art).
    two = Stacked.new("x", styles: { "x" => Navbar.styles.fetch("cooling").except("stacked", "lines", "tagline") })
    assert_equal [:two_line], two.forms
    %i[two_line].product(Navbar::TONES).each do |form, tone|
      where = "cooling #{form} #{tone}"
      box = two.layout(form:, tone:, text: :first)
      assert_equal :width, box.icon_side, where
      # COMMERCIAL COOLING at 1u is already wider than 60% of COLORADO, so it is set at its own width (as Turf Monster's
      # "Monster" is), and the icon is that wide.
      assert_operator box.line_width * U, :>, Stacked::SPAN * box.width, where
      assert_in_delta box.line_width * U, box.icon_width, 1e-6, "#{where}: the small line is the icon's width"
      assert_in_delta box.icon_width * icon["h"] / icon["w"], box.icon_height, 1e-9, "#{where}: its height from its aspect"
      assert_in_delta (box.width - box.icon_width) / 2, box.icon_left, 1e-9, "#{where}: centred"

      xml = doc(two.svg(form:, tone:, text: :first, guides: true)).remove_namespaces!
      proof = xml.css("g.guide-ghosts > g.guide-proof")
      assert_equal 1, proof.size, where
      assert_nil proof.first["transform"], "#{where}: not turned"
      paths = proof.first.css("path")
      caps = paths.map { |p| p["transform"][/scale\(([\d.]+)\)/, 1].to_f }.uniq
      assert_equal 1, caps.size, where
      assert_in_delta U, caps.first, 0.01, "#{where}: the small line at its own 1u"
      assert_equal [format("%.2f", -Stacked::PROOF_GAP)], paths.map { |p| translate(p).last }.uniq.map { |y| format("%.2f", y) }, "#{where}: its baseline above the icon"
      run = box.line.reject { |l| l[:d].empty? }
      first_ink = translate(paths.first).first + (run.first[:l] * caps.first)
      last_ink = translate(paths.last).first + (run.last[:r] * caps.first)
      assert_in_delta box.icon_left, first_ink, 0.02, "#{where}: from the icon's left edge"
      assert_in_delta box.icon_left + box.icon_width, last_ink, 0.02, "#{where}: to its right edge"

      bracket_y = -Stacked::PROOF_GAP - caps.first - Stacked::BRACKET_GAP
      drawn = xml.css("g.guide-lines line").map { |l| %w[x1 y1 x2 y2].map { |k| l[k].to_f } }
      [[box.icon_left, bracket_y, box.icon_left + box.icon_width, bracket_y],
       [box.icon_left, bracket_y, box.icon_left, bracket_y + Stacked::TICK]].each do |line|
        assert(drawn.any? { |got| line.zip(got).all? { |want, have| (want - have).abs < 0.02 } }, "#{where}: the bracket #{line.inspect}")
      end
      _, top, = xml.root["viewBox"].split.map(&:to_f)
      label = xml.css("g.guide-lines text").last
      assert_equal "1", label.text, where
      assert_operator top, :<, label["y"].to_f - Stacked::GUIDE_FONT + 0.01, "#{where}: the 1 above the bracket is inside the drawing"
    end
  end

  # Item 4a (task navbar-spacing-and-rotated-guides): Alex McRitchie's annotated screenshot asked for the line ITSELF, spaced
  # exactly as in the logo, turned 90 degrees beside the icon, not its letters spelled downwards in a column. Review
  # of PR 2042 (Carl, activity-17641) still holds: it stands beside the icon, on the plate, never on the icon.
  def test_the_small_line_turned_on_end_spans_the_icon_beside_it
    guided.each do |brand, form, tone|
      box = stacked(brand).layout(form:, tone:, text: :first)
      next if box.icon_side == :width   # a landscape icon's proof lies flat (#test_an_icon_too_wide_for_its_height_takes_its_width)

      xml = doc(stacked(brand).svg(form:, tone:, text: :first, guides: true)).remove_namespaces!
      where = "#{brand} #{form} #{tone}"
      proof = xml.css("g.guide-ghosts > g.guide-proof")
      assert_equal 1, proof.size, "#{where}: one turned copy, inside the ghosts' translucent group"
      x, y = translate(proof.first)
      assert_match(/\Atranslate\([-\d.]+,[-\d.]+\) rotate\(-90\)\z/, proof.first["transform"], "#{where}: a quarter turn, so it reads bottom to top")
      left, top, _, bottom = icon_box(brand, tone, box)
      assert_in_delta left - Stacked::PROOF_GAP, x, 0.01, "#{where}: its baseline half a unit left of the icon's box"
      assert_in_delta bottom, y, 0.01, "#{where}: it starts at the icon's foot"

      real = small_line(box)
      paths = proof.first.css("path")
      assert_equal real.map { |l| l[:d] }.reject(&:empty?), paths.map { |p| p["d"] }, "#{where}: the small line's letters, in order"
      cap = paths.map { |p| p["transform"][/scale\(([\d.]+)\)/, 1].to_f }.uniq
      assert_equal 1, cap.size, where
      cap = cap.first
      expected_cap = form == :one_line ? 0.6 * 3 * U : U
      assert_in_delta expected_cap, cap, 0.01, "#{where}: #{form == :one_line ? 'the name at 60% of its size' : 'the small line at its own 1u'}"
      inked = real.reject { |l| l[:d].empty? }
      scale = cap / inked.first[:cap]
      paths.zip(inked).each do |path, letter|
        assert_in_delta (letter[:x] - inked.first[:x]) * scale, translate(path).first - translate(paths.first).first, 0.02,
                        "#{where}: the logo's own spacing, tracking and word gap included"
      end
      ends = box.line.reject { |l| l[:d].empty? }.then { |run| [run.first[:x] + run.first[:l], run.last[:x] + run.last[:r]] }
      assert_in_delta 0, ends.first * cap, 0.01, "#{where}: its first letter's ink is on the icon's foot"
      assert_in_delta bottom - top, ends.last * cap, 0.01, "#{where}: its last letter's ink is on the icon's top: as long as the icon is tall"
      assert_operator x, :<, left, "#{where}: on the plate, never over the icon"

      lines = xml.css("g.guide-lines line")
      bands, rest = lines.partition { |l| l["x1"] == "-20.00" }
      assert_equal box.edges.map { |edge| format("%.2f", edge) }, bands.map { |l| l["y1"] }, "#{where}: a line at each band boundary"
      bracket_x = x - cap - Stacked::BRACKET_GAP
      expected = [[box.width / 2, -20, box.width / 2, box.height + 20], [bracket_x, 0, bracket_x, box.icon_height],
                  [bracket_x, 0, bracket_x + Stacked::TICK, 0], [bracket_x, box.icon_height, bracket_x + Stacked::TICK, box.icon_height]]
      assert_equal expected.size, rest.size, where
      expected.zip(rest).each do |line, drawn|
        line.zip(%w[x1 y1 x2 y2].map { |k| drawn[k].to_f }).each do |want, got|
          assert_in_delta want, got, 0.02, "#{where}: the centre line, and a bracket ticked at the icon's top and foot"
        end
      end
      assert_operator bands.first["x2"].to_f, :>, ruler_rows(xml, box).values.flatten.map { |p| p["transform"][/translate\(([-\d.]+),/, 1].to_f }.max, "#{where}: across the ruler"
      label = xml.css("g.guide-lines text").last
      assert_equal ["1", format("%.2f", box.width / 2 + 10), "-10.00"], [label.text, label["x"], label["y"]], "#{where}: a 1 at the icon's top"
      _, _, width, = xml.root["viewBox"].split.map(&:to_f)
      assert_operator xml.root["viewBox"].split.first.to_f, :<=, bracket_x - 20 + 0.01, "#{where}: the bracket is inside the drawing (x is read at 2 places)"
      assert_operator width, :>, box.width, where
    end
  end

  def test_the_line_is_the_small_line_at_a_cap_of_one
    { ["studio", :two_line] => 1, ["industries", :tagline] => 2, ["turf", :one_line] => nil }.each do |(brand, form), word|
      box = stacked(brand).layout(form:, text: :second)
      real = small_line(box)
      assert_equal real.map { |l| l[:d] }, box.line.map { |l| l[:d] }, brand
      first = real.first
      box.line.zip(real).each { |mine, theirs| assert_in_delta (theirs[:x] - first[:x]) / theirs[:cap], mine[:x] - box.line.first[:x], 1e-9, brand }
      assert_in_delta 0, box.line.first[:x] + box.line.first[:l], 1e-9, "#{brand}: its ink starts at 0"
      width = form == :one_line ? box.width / (3 * U) : 0.6 * box.width / U
      assert_in_delta width, box.line_width, 1e-9, "#{brand}: the small line's ink width, at a cap of 1"
      assert(word.nil? || real.all? { |l| l[:word] == word }, brand)
    end
  end

  def test_the_guide_drawing_reaches_past_the_ruler
    box = stacked("industries").layout(text: :first)
    xml = doc(stacked("industries").svg(text: :first, guides: true))
    right = Stacked::RULER_X + box.line_width * U + 40
    assert_equal format("-40 -40 %.2f %.2f", box.width + 40 + right, box.height + 80), xml.root["viewBox"], "the column fits in the usual pad"
  end

  def test_a_second_word_wider_than_its_first_is_refused_by_name_never_drawn_tighter
    message = refusal { Stacked.new("x", styles: style("turf", name: "Tu Monster", stacked: "two_line")) }
    assert_equal "brand x: the second word \"Monster\" cannot sit under the first word (it is 116% already): " \
                 "set `stacked: one_line` in the brand's style", message
    assert_match(/second word "A" cannot sit under the first word \(it has one letter\): set `stacked: one_line`/,
                 refusal { Stacked.new("x", styles: style("studio", name: "McRITCHIE A")) })
    assert_equal :one_line, Stacked.new("x", styles: style("studio", name: "McRITCHIE A", stacked: "one_line")).form
    assert_equal [:one_line], Stacked.new("x", styles: style("turf", name: "Tu Monster")).forms, "no two lines it cannot draw"
  end

  # Option A (Alex McRitchie 2026-10-28): "Monster" is 68% of "Turf", so it is set at its own width, centred under
  # "Turf", never tracked in; the 3-2-1 icon is as tall as it is wide.
  def test_a_second_word_already_over_60_percent_is_set_at_its_own_width_centred
    turf = stacked("turf")
    assert_equal :one_line, turf.form, "the brand's own form stays one line"
    assert_equal %i[one_line two_line], turf.forms
    box = turf.layout(text: :first, form: :two_line)
    natural = natural_width("turf", 1, :first)
    assert_operator natural, :>, 0.6 * box.width
    assert_in_delta natural, box.line_width * U, 1e-6, "untracked: its own ink width"
    assert_in_delta natural, box.icon_height, 1e-6, "3-2-1: the icon is as tall as the small word is wide"
    small = box.letters.select { |letter| letter[:cap] == U }
    left = small.first[:x] + box.line.first[:l] * U
    assert_in_delta (box.width - natural) / 2, left, 1e-6, "centred under the first word"
    assert_equal 2 + 3 + 2 + 1, (box.edges.last - box.icon_height) / U, "icon, 2u, Turf 3u, 2u, Monster 1u"
    assert_match(/<svg/, turf.svg(form: :two_line, proportion: :rule_of_three))
  end

  def test_a_second_word_under_60_percent_is_still_tracked_out_to_60_percent
    box = stacked("industries").layout(text: :first)
    assert_in_delta 0.6 * box.width / U, box.line_width, 1e-9
    assert_in_delta 0.6 * box.width, box.icon_height, 1e-9
  end

  def test_other_refusals_name_what_is_wrong
    ["stacked", "One_line", 1, true, ["one_line"]].each do |form|
      assert_match(/brand x: stacked must be one of two_line, one_line, three_line, got/, refusal { Stacked.new("x", styles: style("studio", stacked: form)) }, form.inspect)
    end
    assert_match(/unknown text :third: expected one of homogeneous, first, second/, refusal { stacked("studio").svg(text: :third) })
    assert_match(/unknown tone :sepia: expected one of light, dark, watermark/, refusal { stacked("studio").svg(tone: :sepia) })
    assert_match(/unknown brand "acme"/, refusal { Stacked.new("acme") })
    assert_equal "a stacked logo takes text, tone, form, proportion, small_line, letter_spacing, guides, edits, colouring and icon_colouring, not rule: it has no rule", refusal { stacked("studio").svg(rule: 4) }
    assert_equal "a stacked logo takes text, tone, form, proportion, small_line, letter_spacing, edits, colouring and icon_colouring, not rule: it has no rule", refusal { stacked("studio").layout(rule: 3, text: :first) }
    assert_match(/takes text, tone, form, proportion, small_line, letter_spacing, guides, edits, colouring and icon_colouring, not rule, weight/, refusal { stacked("studio").svg(tone: :dark, rule: 4, weight: 800) })
    assert_match(/takes text, tone, form, proportion, small_line, letter_spacing, edits, colouring and icon_colouring, not guides/, refusal { stacked("studio").layout(guides: true) })

    # Studio's icon stretched three times as wide, its box trimmed to the stretched ink (an icon's box is its ink). It
    # was refused as "too wide to stack (2.22 of the name's width at this height)" until task cooling-brand-kit; now
    # 3-2-1 sizes it by its width, as wide as the small line (#test_an_icon_too_wide_for_its_height_takes_its_width).
    studio = Navbar.icons.fetch("studio")
    wide = Navbar.icons.merge("studio" => Logos::IconInk.trim(studio.merge("transform" => "scale(3,1) #{studio['transform']}")))
    box = Stacked.new("studio", icons: wide).layout(text: :first)
    assert_equal :width, box.icon_side
    assert_in_delta Stacked::SPAN * box.width, box.icon_width, 1e-9
    refute_respond_to stacked("studio"), :examples
    assert_respond_to Navbar.new("studio"), :examples
  end

  def test_every_shipped_brand_stacks_in_the_form_its_style_names
    assert_equal({ "studio" => :two_line, "industries" => :two_line, "east49" => :two_line, "turf" => :one_line, "welding" => :two_line,
                   "welding_v2" => :two_line, "cooling" => :three_line },
                 Navbar.brands.to_h { |brand| [brand, stacked(brand).form] })
  end

  def own_form(brands)
    brands.flat_map do |brand|
      Navbar::TEXTS.product(Navbar::TONES).map { |text, tone| "#{brand}-stacked-#{text}-#{tone}\n#{stacked(brand).svg(text:, tone:)}" }
    end
  end

  def test_every_stacked_logo_and_icon_without_guides_is_unchanged_to_the_byte
    two_line = own_form(%w[studio industries welding])
    assert_equal 27, two_line.size
    assert_equal TWO_LINE_DIGEST, Digest::SHA256.hexdigest(two_line.join), "the two-line form"
    assert_equal ONE_LINE_DIGEST, Digest::SHA256.hexdigest(own_form(%w[turf]).join)
    taglines = (TAGLINES.compact.keys & PINNED).flat_map do |brand|
      Navbar::TEXTS.product(Navbar::TONES).map { |text, tone| "#{brand}-stacked-tagline-#{text}-#{tone}\n#{stacked(brand).svg(form: :tagline, text:, tone:)}" }
    end
    assert_equal 27, taglines.size
    assert_equal TAGLINE_DIGEST, Digest::SHA256.hexdigest(taglines.join)
    icons = PINNED.flat_map { |brand| Navbar::TONES.map { |tone| "#{brand}-icon-#{tone}\n#{Navbar.new(brand).icon_svg(tone:)}" } }
    assert_equal ICON_DIGEST, Digest::SHA256.hexdigest(icons.join)
  end

  # Task welding-llc-and-v2-helmet (review fix): tracked out as the two-line small line, Commercial Welding v1's ending
  # read "WELDINGLLC": its word gap had one tracking step plus the kit's 0.4305 (50 units against 38 between letters).
  # A word gap inside a traced ending now takes the tracking twice, plus the kit's gap, and the line still spans 60%.
  def test_a_tracked_traced_ending_keeps_its_word_gap_wider_than_its_letter_gaps
    box = stacked("welding").layout(form: :two_line)
    words = Navbar.letterings.fetch("welding").fetch("words")
    glyphs = words.fetch("WELDING") + words.fetch("LLC")
    small = box.letters.select { |letter| letter[:cap] == U }
    assert_equal glyphs.size, small.size
    inks = small.zip(glyphs).map { |letter, g| [letter[:x] + g["l"] * U, letter[:x] + g["r"] * U] }
    gaps = inks.each_cons(2).map { |left, right| right[0] - left[1] }
    joint = words.fetch("WELDING").size - 1
    natural = glyphs.each_cons(2).map { |g, following| (g["adv"] - g["r"] + following["l"]) * U }
    tracking = gaps.first - natural.first
    letter_gaps = gaps.each_index.reject { |i| i == joint }
    letter_gaps.each { |i| assert_in_delta natural[i] + tracking, gaps[i], 1e-6, "letter gap #{i}: its own space plus one step" }
    space = Navbar.letterings.fetch("welding").dig("spaces", "WELDING LLC") * U
    assert_in_delta space + 2 * tracking, gaps[joint], 1e-6, "the word gap: the kit's gap plus two tracking steps"
    assert_operator gaps[joint], :>=, space + tracking, "never smaller than one step plus the kit's gap"
    assert_operator gaps[joint], :>, 1.8 * letter_gaps.map { |i| gaps[i] }.max, "it reads as a word gap"
    assert_in_delta Stacked::SPAN * box.width, inks.last[1] - inks.first[0], 1e-6, "still tracked to 60% of the big line"
  end

  # Task stacked-tagline-and-ghost-grid: the tagline is data, in capitals with no full stop.
  def test_each_brand_has_its_tagline_or_none
    assert_equal TAGLINES, Navbar.brands.to_h { |brand| [brand, stacked(brand).tagline] }
    TAGLINES.compact.each_value { |line| assert_equal line.upcase, line and refute line.end_with?(".") }
  end

  def test_a_tagline_with_a_character_the_glyph_data_lacks_or_a_bad_shape_is_refused
    assert_equal "brand x: no glyph for \"Ü\" at weight 500 in the glyph data", refusal { Stacked.new("x", styles: style("studio", tagline: "BÜILD")) }
    ["", " BUILD", "BUILD ", "BUILD  BETTER", "BUILD\nBETTER", 7, ["BUILD"]].each do |line|
      message = refusal { Stacked.new("x", styles: style("studio", tagline: line)) }
      assert_match(/brand x: (tagline must be words separated by single spaces|no glyph for)/, message, line.inspect)
    end
    assert_nil Stacked.new("x", styles: style("studio", tagline: nil)).tagline
  end

  def test_the_tagline_forms_ratio_is_measured_and_meets_the_closed_form
    TAGLINE_RATIOS.each do |(brand, text), ratio|
      box = stacked(brand).layout(text:, form: :tagline)
      n = box.width / (3 * U)
      assert_in_delta ratio, box.width / box.edges.last, 5e-5, "#{brand} #{text}: measured"
      assert_in_delta 3 * n / (1.8 * n + 8), box.width / box.edges.last, 1e-9, "#{brand} #{text}: the closed form"
      _, _, width, height = doc(stacked(brand).svg(text:, form: :tagline)).root["viewBox"].split.map(&:to_f)
      assert_in_delta box.width / box.height, width / height, 5e-4, "#{brand} #{text} viewBox: the bands and the last line's dip"
    end
  end

  def test_the_tagline_form_stacks_icon_2u_name_3u_2u_tagline_1u
    TAGLINE_RATIOS.each_key do |brand, text|
      box = stacked(brand).layout(text:, form: :tagline)
      where = "#{brand} #{text}"
      assert_equal :tagline, box.form, where
      top = box.icon_height
      assert_equal [0, top, top + 2 * U, top + 5 * U, top + 7 * U, top + 8 * U], box.edges, where
      assert_in_delta 0.6 * box.width + 8 * U, box.edges.last, 1e-9, where
      name, line = box.letters.partition { |letter| letter[:word] < 2 }
      assert_equal [[top + 5 * U, 3 * U]], name.map { |l| [l[:baseline], l[:cap]] }.uniq, "#{where}: the name, capitals 3u"
      assert_equal [[top + 8 * U, U, "nonzero"]], line.map { |l| [l[:baseline], l[:cap], l[:fill_rule]] }.uniq, "#{where}: the tagline, capitals 1u"
      assert_equal TAGLINES.fetch(brand).chars.map { |char| glyph(char, 500)["d"] }, line.map { |l| l[:d] }, "#{where}: Montserrat 500"

      glyphs = TAGLINES.fetch(brand).chars.map { |char| glyph(char, 500) }
      left, right = ink(line, glyphs)
      assert_in_delta 0.6 * box.width, right - left, 1e-9, "#{where}: exactly 60% of the name"
      assert_in_delta box.icon_height, right - left, 1e-9, "#{where}: the icon is as tall as the tagline is wide"
      assert_in_delta box.width / 2, (left + right) / 2, 1e-9, "#{where}: centred on the name"
      steps = line.each_cons(2).zip(glyphs).map { |(a, b), g| (b[:x] - a[:x]) / U - g["adv"] }
      assert_operator steps.min, :>, 0, "#{where}: tracked out, never in"
      steps.each { |step| assert_in_delta steps.first, step, 1e-9, "#{where}: the same space between every pair, a space included" }
    end
  end

  def test_the_tagline_forms_name_is_the_one_line_name
    TAGLINE_RATIOS.each_key do |brand, text|
      mine = stacked(brand).layout(text:, form: :tagline).letters.reject { |letter| letter[:word] == 2 }
      navbar = Navbar.new(brand).layout(rule: 4, text:)
      scale = 3 * U / navbar.cap
      assert_equal navbar.letters.map { |l| [l[:d], l[:word]] }, mine.map { |l| [l[:d], l[:word]] }, "#{brand} #{text}"
      mine.zip(navbar.letters).each do |letter, theirs|
        assert_in_delta (theirs[:x] - navbar.name_left) * scale, letter[:x], 1e-6, "#{brand} #{text}: both words, the word gap and tracking"
      end
    end
  end

  def test_the_tagline_is_quiet_in_light_and_dark_and_the_watermarks_one_fill
    { "studio" => ["#1A1535", "#FFFFFF"], "industries" => ["#41464D", "#D3D6DA"], "welding" => ["#D7602E", "#D7602E"] }.each do |brand, (light, dark)|
      line = ->(tone) { doc(stacked(brand).svg(form: :tagline, tone:, text: :first)).css("path[transform]").to_a.last(TAGLINES.fetch(brand).delete(" ").size) }
      assert_equal [light], line.(:light).map { |p| p["fill"] }.uniq, brand
      assert_equal [dark], line.(:dark).map { |p| p["fill"] }.uniq, brand
      assert_equal ["#FFFFFF"], line.(:watermark).map { |p| p["fill"] }.uniq, brand
      assert_equal ["nonzero"], line.(:light).map { |p| p["fill-rule"] }.uniq, "#{brand}: font outlines"
    end
    names = doc(stacked("welding").svg(form: :tagline)).css("path[transform]").to_a.first(17)
    assert_equal ["evenodd"], names.map { |p| p["fill-rule"] }.uniq, "welding's own lettering keeps its fill rule"
    assert_equal 1, stacked("studio").svg(form: :tagline, tone: :watermark).scan("opacity").size, "one translucent group"
  end

  def test_the_tagline_form_draws_only_paths_in_its_own_box
    TAGLINE_RATIOS.each_key do |brand, text|
      box = stacked(brand).layout(text:, form: :tagline)
      xml = doc(stacked(brand).svg(text:, form: :tagline))
      assert_equal %w[g path svg], xml.xpath("//*").map(&:name).uniq.sort
      assert_equal format("0 0 %.2f %.2f", box.width, box.height), xml.root["viewBox"]
    end
  end

  def test_a_tagline_too_wide_to_track_or_a_form_the_brand_lacks_is_refused
    message = refusal { Stacked.new("x", styles: style("studio", tagline: "BUILDING STRONG CONNECTIONS EVERY DAY")) }
    assert_match(/\Abrand x: the tagline "BUILDING STRONG CONNECTIONS EVERY DAY" cannot be tracked out to 60% of the name's width \(it is \d+% already\)/, message)
    assert_match(/brand x: the tagline "B" cannot be tracked out .* \(it has one letter\)/, refusal { Stacked.new("x", styles: style("studio", tagline: "B")) })
    assert_equal "brand turf: no stacked form :tagline (it has no tagline)", refusal { stacked("turf").svg(form: :tagline) }
    assert_equal "brand studio: no stacked form :one_line (it draws two_line and tagline)", refusal { stacked("studio").layout(form: :one_line) }
    assert_equal "brand studio: no stacked form \"tagline\" (it draws two_line and tagline)", refusal { stacked("studio").svg(form: "tagline") }
    assert_equal({ "studio" => %i[two_line tagline], "industries" => %i[two_line tagline], "east49" => %i[two_line tagline], "turf" => %i[one_line two_line], "welding" => %i[two_line tagline],
                   "welding_v2" => %i[two_line tagline], "cooling" => %i[three_line] },
                 Navbar.brands.to_h { |brand| [brand, stacked(brand).forms] })
    assert_equal stacked("studio").svg, stacked("studio").svg(form: :two_line), "a brand's own form is the default"
  end

  # Task stacked-rule-of-three: the RULE OF THREE proportion. Three copies of the icon side by side span the big line's
  # ink width W, so the icon is W/3 wide, centred, as tall as its own aspect makes it. Every gap stays 2u, as in 3-2-1
  # (Alex McRitchie 2026-10-14 12:07: "space of 2 vertically between"), and the lines are set exactly as in 3-2-1.
  def test_the_rule_of_three_draws_the_icon_a_third_of_the_name_wide_and_keeps_the_2u_gaps
    Navbar.brands.each do |brand|
      banded(brand).product(Navbar::TONES) do |form, tone|
        three = stacked(brand).layout(form:, tone:, proportion: :rule_of_three)
        old = stacked(brand).layout(form:, tone:)
        why = "#{brand} #{form} #{tone}"
        assert_equal :rule_of_three, three.proportion
        assert_in_delta three.width / 3, three.icon_width, 1e-9, "#{why}: the icon is a third of the name's width"
        assert_in_delta three.width / 3, three.icon_left, 1e-9, "#{why}: centred, the middle of three"
        icon = Navbar.icons.fetch(stacked(brand).send(:icon_key, stacked(brand).send(:look, tone, :alt)))
        assert_in_delta three.icon_width * icon.fetch("h") / icon.fetch("w"), three.icon_height, 1e-9, "#{why}: the icon keeps its aspect"
        gaps = three.edges.each_cons(2).map { |top, bottom| ((bottom - top) / U).round(9) }.drop(1)
        assert_equal(form == :one_line ? [2, 3] : [2, 3, 2, 1], gaps, "#{why}: icon, 2u, big line 3u(, 2u, small line 1u)")
        assert_equal old.edges.drop(1).map { |y| (y - old.icon_height).round(6) }, three.edges.drop(1).map { |y| (y - three.icon_height).round(6) },
                     "#{why}: below the icon, the bands are 3-2-1's"
        assert_equal old.width, three.width, "#{why}: the name is as wide"
        assert_equal old.letters.map { |l| [l[:x], l[:cap]] }, three.letters.map { |l| [l[:x], l[:cap]] }, "#{why}: the letters keep their setting"
        assert_equal old.line, three.line
        assert_equal format("0 0 %.2f %.2f", three.width, three.height), doc(stacked(brand).svg(form:, tone:, proportion: :rule_of_three)).root["viewBox"]
      end
    end
  end

  def test_three_two_one_is_the_default_and_draws_exactly_as_before
    Navbar.brands.each do |brand|
      stacked(brand).forms.product(Navbar::TEXTS, [false, true]) do |form, text, guides|
        assert_equal stacked(brand).svg(form:, text:, guides:), stacked(brand).svg(form:, text:, guides:, proportion: :three_two_one), "#{brand} #{form} #{text} #{guides}"
      end
      box = stacked(brand).layout
      assert_equal :three_two_one, box.proportion
      # Colorado Commercial Cooling's mountain range is too wide to be that tall, so it takes the 60% as its width.
      if box.form == :three_line
        assert_in_delta Navbar.styles.dig(brand, "lines", "icon", "width") * box.width, box.icon_width, 1e-9, brand
      elsif box.icon_side == :width
        assert_in_delta box.line_width * U, box.icon_width, 1e-6, brand   # Colorado Commercial Cooling: as wide as its small line
      else
        assert_in_delta Stacked::SPAN * box.width, box.icon_height, 1e-9
      end
    end
  end

  def test_commercial_welding_v2s_hood_is_smaller_under_the_rule_of_three
    %i[two_line tagline].product(Navbar::TONES) do |form, tone|
      three = stacked("welding_v2").layout(form:, tone:, proportion: :rule_of_three)
      old = stacked("welding_v2").layout(form:, tone:)
      assert_operator three.icon_width, :<, 0.7 * old.icon_width, "#{form} #{tone}: the hood Alex McRitchie found too big is visibly smaller"
      assert_operator three.icon_height, :<, 0.7 * old.icon_height, "#{form} #{tone}"
    end
  end

  def test_the_rule_of_threes_guides_draw_three_icons_across_the_name
    Navbar.brands.each do |brand|
      banded(brand).each do |form|
        box = stacked(brand).layout(form:, proportion: :rule_of_three)
        xml = doc(stacked(brand).svg(form:, guides: true, proportion: :rule_of_three))
        thirds = xml.css("g.guide-third")
        assert_equal 2, thirds.size, "#{brand} #{form}: a ghost icon either side of the real one"
        assert_equal [box.icon_left - box.icon_width, box.icon_left + box.icon_width].map { |x| format("translate(%.2f,0)", x) }, thirds.map { |g| g["transform"] }
        assert thirds.all? { |g| g.ancestors("g.guide-ghosts").any? }, "the ghosts are translucent"
        assert_equal %w[1 2 3], xml.css("text[data-third]").map(&:text)
        verticals = xml.css("g.guide-lines line").select { |l| l["x1"] == l["x2"] }.map { |l| l["x1"].to_f }
        assert_equal (0..3).map { |i| (i * box.width / 3).round(2) }, verticals, "#{brand} #{form}: a line at each third, the name's edges included"
        assert_empty xml.css("g.guide-proof"), "no turned line: the icon's height is not the small line's width"
        ruler = xml.css("g.guide-lines text").reject { |t| t["data-third"] }.map(&:text)
        assert_equal(form == :one_line ? %w[1 2 1 2 3] : %w[1 2 1 2 3 1 2 1], ruler, "#{brand} #{form}: the ruler counts each band")
      end
    end
  end

  def test_an_unknown_proportion_is_refused
    assert_equal "unknown proportion :golden: expected one of three_two_one, rule_of_three", refusal { stacked("studio").svg(proportion: :golden) }
    assert_equal 'unknown proportion "rule_of_three": expected one of three_two_one, rule_of_three', refusal { stacked("studio").layout(proportion: "rule_of_three") }
  end
  # TASK STACKED-LINE-WIDTH-AND-SPACING. Alex McRitchie, on Turf Monster's two lines with guides on: "I want to add a new
  # setting where the letters on the stack match ... some extra space in the 'Monster' would make it match the 'turf'.
  # ... I actually would like there to be some extra space with the turf also so the letters aren't touching."

  # Every brand and small-line form it draws, with Match: the small line's ink spans the big line's ink exactly.
  def test_match_tracks_the_small_line_out_to_the_big_lines_ink_width
    Navbar.brands.product(%i[two_line tagline], %i[as_styled open]).each do |brand, form, spacing|
      next unless stacked(brand).forms.include?(form)

      box = stacked(brand).layout(form:, small_line: :match, letter_spacing: spacing, text: :first)
      assert_in_delta box.width, box.line_width * U, 0.5, "#{brand} #{form} #{spacing}: the small line is as wide as the big line"
      left = small_line(box).first[:x] + box.line.first[:l] * U
      assert_in_delta 0, left, 0.5, "#{brand} #{form}: its ink starts at the big line's left ink edge"
    end
  end

  # Turf Monster's "Monster" is 68% of "Turf" and set at its own width under 3-2-1; Match spreads it to Turf's width.
  def test_match_spreads_monster_to_turfs_width
    three = stacked("turf").layout(form: :two_line)
    match = stacked("turf").layout(form: :two_line, small_line: :match)
    assert_operator three.line_width * U, :<, 0.7 * three.width
    assert_in_delta match.width, match.line_width * U, 0.5
  end

  # Match never makes the icon grow: the 3-2-1 icon keeps the height the 3-2-1 small line gives it, and the guide
  # drawing turns that 3-2-1 line on end beside it. The rule of three's icon comes from the name alone.
  def test_match_keeps_the_icon_its_3_2_1_size
    Navbar.brands.product(%i[two_line tagline], Stacked::PROPORTIONS).each do |brand, form, proportion|
      next unless stacked(brand).forms.include?(form)

      three = stacked(brand).layout(form:, proportion:, text: :first)
      match = stacked(brand).layout(form:, proportion:, small_line: :match, text: :first)
      assert_equal [three.icon_width, three.icon_height, three.edges], [match.icon_width, match.icon_height, match.edges], "#{brand} #{form} #{proportion}"
      assert_equal [three.line, three.line_width], [match.proof, match.proof_width], "#{brand} #{form}: the proof is the 3-2-1 line"
    end
    xml = doc(stacked("turf").svg(form: :two_line, small_line: :match, guides: true))
    assert_equal 1, xml.css("g.guide-proof").size
  end

  # The big line's ink boxes, per word, at its cap: [left, right] for each letter.
  def ink_boxes(brand, box, text)
    logo = stacked(brand)
    weights = logo.send(:edited_weights, text, Navbar::NO_EDITS)
    words = %i[two_line three_line].include?(box.form) ? [0] : [0, 1]
    words.map do |index|
      glyphs = logo.send(:letters, logo.words[index], weights[index])
      placed = box.letters.select { |l| l[:word] == index && l[:cap] == Stacked::BIG * U }
      assert_equal glyphs.size, placed.size
      placed.zip(glyphs).map { |l, g| [l[:x] + g["l"] * l[:cap], l[:x] + g["r"] * l[:cap]] }
    end
  end

  # Open: in every brand, form and text, no two adjacent letters' ink boxes overlap or touch; each pair keeps at least
  # OPEN_GAP of the cap height between them.
  def test_open_leaves_a_clear_gap_between_every_pair_of_adjacent_letters
    Navbar.brands.each do |brand|
      stacked(brand).forms.product(Navbar::TEXTS).each do |form, text|
        box = stacked(brand).layout(form:, text:, letter_spacing: :open)
        ink_boxes(brand, box, text).each do |boxes|
          boxes.each_cons(2) do |(_, right), (left, _)|
            assert_operator left - right, :>=, Stacked::OPEN_GAP * Stacked::BIG * U - 1e-6, "#{brand} #{form} #{text}: a pair is closer than OPEN_GAP"
          end
        end
      end
    end
  end

  # The case Alex McRitchie saw: at the brand's -0.025 em, Turf's r and f touch. Open lifts it by the least that clears
  # that pair, so the tightest pair sits exactly OPEN_GAP apart.
  def test_open_separates_turfs_touching_letters_by_the_least_amount
    styled = ink_boxes("turf", stacked("turf").layout(form: :two_line), :homogeneous).first
    open = ink_boxes("turf", stacked("turf").layout(form: :two_line, letter_spacing: :open), :homogeneous).first
    gaps = ->(boxes) { boxes.each_cons(2).map { |(_, right), (left, _)| left - right } }
    assert_operator gaps.(styled).min, :<=, 0, "as styled, two of Turf's letters' ink touches"
    assert_in_delta Stacked::OPEN_GAP * Stacked::BIG * U, gaps.(open).min, 1e-6
  end

  # A brand whose letters already clear OPEN_GAP draws exactly as styled under Open.
  def test_open_changes_nothing_where_the_letters_are_already_apart
    %w[studio industries].each do |brand|
      assert_equal stacked(brand).svg(text: :first), stacked(brand).svg(text: :first, letter_spacing: :open), brand
    end
    refute_equal stacked("turf").svg(form: :two_line), stacked("turf").svg(form: :two_line, letter_spacing: :open)
  end

  # Match and Open draw their guide drawings in both proportions, and the ruler's copies are the Match line itself.
  def test_match_and_open_draw_their_guides_in_both_proportions
    Navbar.brands.product(Stacked::PROPORTIONS).each do |brand, proportion|
      logo = stacked(brand)
      logo.forms.each do |form|
        svg = logo.svg(form:, proportion:, small_line: :match, letter_spacing: :open, guides: true)
        xml = doc(svg)
        assert_equal 1, xml.css("g.guide-ghosts").size, "#{brand} #{form} #{proportion}"
        box = logo.layout(form:, proportion:, small_line: :match, letter_spacing: :open)
        assert_operator xml.root["viewBox"].split[2].to_f, :>=, box.width + Stacked::RULER_X + box.line_width * U, "the ruler copies are the matched line"
      end
    end
  end

  def test_an_unknown_small_line_or_letter_spacing_is_refused
    assert_equal "unknown small line :wide: expected one of three_two_one, match", refusal { stacked("studio").svg(small_line: :wide) }
    assert_equal 'unknown letter spacing "open": expected one of as_styled, open', refusal { stacked("studio").layout(letter_spacing: "open") }
  end
end

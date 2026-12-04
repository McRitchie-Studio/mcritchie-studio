# frozen_string_literal: true

module Logos
  # Draws a brand's Stacked Logo: the icon above the name, in one of two PROPORTIONS (task stacked-rule-of-three): the
  # 3-2-1 method (the default) or the rule of three.
  # It is the Navbar Logo's brand (the same style, icons, letters, checks, text
  # versions and tones) on another layout, so it inherits all of those.
  #
  #   Logos::StackedLogo.new("studio").svg(text: :first, tone: :dark)
  #
  # Let u be the small word's cap height.
  #
  #   two_line (default)  the first word is the big line (capitals 3u); the
  #                       second is the small line (capitals 1u), tracked out
  #                       between its letters to 60% of the big line's ink
  #                       width; the icon is as tall as the small line is wide.
  #                       Top to bottom: icon, 2u, big line, 2u, small line.
  #   one_line            (style `stacked: one_line`) the whole name on one line
  #                       at 3u, set as the Navbar Logo sets it; the icon is 60%
  #                       of the name's width tall. Top to bottom: icon, 2u, name.
  #   tagline             (a brand whose style has a `tagline`) the name as
  #                       one_line sets it, then 2u, then the tagline at 1u in
  #                       Montserrat 500, tracked out between its characters (a
  #                       space is one) to 60% of the name's ink width; the icon
  #                       is as tall as the tagline is wide. The tagline takes the
  #                       tone's `quiet` fill (`text` without one).
  #   three_line          (style `stacked: three_line`, with a `tagline` and a `lines:` map; task cooling-brand-kit,
  #                       Colorado Commercial Cooling's COLORADO / COMMERCIAL / COOLING SYSTEMS) the first word as the
  #                       big line at 3u; then the ending's FIRST word alone, in the second word's fill; then the
  #                       tagline, in its fill. The ending's later words must begin the tagline, so the stack still
  #                       says the whole name (COMMERCIAL, then COOLING SYSTEMS). Its sizes are the brand's own art's,
  #                       not the 3-2-1 bands: `lines:` gives each share of the big line's ink width W, measured on the
  #                       source (#checked_lines). The icon is `icon.width` of W wide, `icon.gap` above the big line.
  #                       The brand's only form; the Navbar Logo still sets the whole name on one line.
  #
  # Every form draws in either proportion (`proportion:`), which sets only the icon's size; the lines and the 2u
  # gaps above are the same in both (Alex McRitchie 2026-10-14 12:07: "space of 2 vertically between").
  #
  #   three_two_one (default)  as above: the icon's height comes from the small line's width; every gap is 2u. An
  #                            icon so wide that, that tall, it would overhang the name (a landscape mark, such as
  #                            Colorado Commercial Cooling's mountain range) takes its WIDTH from the small line
  #                            instead: as wide as the small line is wide, its height following its aspect.
  #   rule_of_three            three copies of the icon side by side span exactly the big line's ink width W, so the
  #                            icon is W/3 wide (its height follows from its own aspect), centred. Top to bottom:
  #                            icon, 2u, big line(, 2u, small line).
  #
  # Two more settings (task stacked-line-width-and-spacing), each with today's drawing as its default:
  #
  #   small_line      three_two_one (default)  the small line (the second word, or the tagline) as above: tracked out to
  #                                            SPAN of the big line, or at its own width when it is already wider.
  #                   match                    tracked out until its ink spans exactly the big line's ink width. The
  #                                            3-2-1 icon keeps the height 3-2-1 gives it (as tall as the 3-2-1 small
  #                                            line is wide), so Match never makes the icon grow; the guide drawing's
  #                                            turned line is that 3-2-1 line, which is what sized the icon. The rule
  #                                            of three sizes the icon from the name, so Match does not touch it.
  #   letter_spacing  as_styled (default)      the big line at the brand's own `tracking`.
  #                   open                     the big line tracked out just enough that no two adjacent letters' ink
  #                                            comes within OPEN_GAP of each other (#open_tracking). A brand whose
  #                                            letters are already that far apart draws exactly as styled.
  #
  # The operator's edits (NavbarLogo#checked_edits) also reach the tagline: its
  # colour, its weight (in place of TAGLINE_WEIGHT; still tracked out to 60%,
  # so it is as wide as before), and `visible: false`, which leaves every band
  # where it was and simply does not draw the tagline.
  #
  # A brand's own form (`form`) is the default; `forms` lists every form it can
  # draw. Everything is centred on the big line, whose ink is the logo's width.
  # Rules, forms and guides: docs/topics/logos.md. Outside Rails, require
  # navbar_logo first (the app autoloads both).
  class StackedLogo < NavbarLogo
    U = 40.0                                   # one unit, in design units
    BIG = 3                                    # the big line's capitals, in u
    GAP = 2                                    # every gap, in u
    SPAN = 0.6                                 # the small line's width, and the icon's height, as a share of the big line's width
    FORMS = %w[two_line one_line three_line].freeze   # a style's own form; `tagline` is offered beside the first two, never named in a style
    TAGLINE_WEIGHT = 500                       # every brand's tagline is Montserrat at this weight
    PROPORTIONS = %i[three_two_one rule_of_three].freeze   # the first is the default
    THIRDS = 3                                 # rule_of_three: this many icons side by side are as wide as the big line
    SMALL_LINES = %i[three_two_one match].freeze   # the first is the default
    LETTER_SPACINGS = %i[as_styled open].freeze    # the first is the default
    # Open's least ink-to-ink gap between adjacent letters of the big line, in cap heights: the tightest pair any
    # brand here already draws as styled with no letter touching (A to L of COMMERCIAL in Commercial Welding's own
    # lettering: 0.040; Montserrat's tightest untracked, C to H of McRITCHIE, is 0.054). So Open sets no pair tighter
    # than a brand here already accepts, and lifts a word no further than that pair needs. Turf Monster's
    # -0.025 em puts r and f of "Turf" 0.002 cap heights INTO each other; Open lifts the whole word by the one amount
    # that brings that, its tightest pair, to 0.040 (from -0.036 to +0.007 cap heights of tracking).
    OPEN_GAP = 0.04
    # The guide drawing (the reel's ghost-copy grid): a ruler of the small line's copies beside the logo, its numbers
    # between the two, and the small line itself turned on end beside the icon. Distances are in design units.
    GUIDE_PAD = { left: 40, top: 40, right: 40, bottom: 40 }.freeze   # `right` is past the ruler
    GUIDE_FONT = 32                            # the ruler numbers: 0.8u, so the widest drawing (a tagline ruler of tracked copies) fits 1028 px at 9 px labels
    NUMBER_X = 50                              # a ruler number's centre, right of the logo
    RULER_X = 90                               # the ruler's left ink edge, right of the logo
    PROOF_GAP = 0.5 * U                        # the turned line's baseline, left of the icon's box
    BRACKET_GAP = 12                           # the bracket, left of the turned line's cap line
    TICK = 12                                  # the bracket's ticks at the icon's top and foot

    # `edges`: every horizontal boundary, top to bottom. `letters` carry their own baseline and cap. `line` is the
    # small line exactly as the logo sets it (the second word, the tagline, or in the one-line form the whole name),
    # tracking and word gap included, at a cap of 1 with its ink from x = 0, `line_width` wide; each letter carries
    # its glyph's ink edges `l` and `r`. The ruler's ghosts and the icon-height proof are copies of it.
    # `icon_width` is the icon's drawn width, and `proportion` the proportion it was laid out in.
    # `proof` and `proof_width` are the line the icon-height proof turns on end: `line` itself, except under Match,
    # where it is the small line as 3-2-1 sets it (the icon's height comes from that line's width). `icon_side` is the
    # side of the icon 3-2-1 sized from that line: :height, or :width for an icon too wide to take its height from it
    # (its proof then lies flat above the icon); nil in the rule of three.
    # `foot` is the last line's lowest ink; `height` is the logo's foot: `foot`, or the ornament's, where the brand has
    # one. `ornament` is nil, or the mark's box { x:, y:, width:, height: } and its `rules`, each [x, y, width, height].
    Layout = Struct.new(:form, :proportion, :small_line, :letter_spacing, :width, :height, :icon_width, :icon_height, :icon_left, :edges,
                        :letters, :line, :line_width, :proof, :proof_width, :icon_side, :foot, :ornament, :side_rules, keyword_init: true)

    # A brand's optional STACKED ORNAMENT (style `ornament:`; task cooling-brand-kit, Colorado Commercial Cooling's
    # snowflake): a small mark centred under the last line, a rule either side of it, drawn in the Stacked Logo only.
    # Every length is a share of the big line's ink width W, as the brand's own art measures it.
    #   icon    a single-layer icon in the icon data (its box is its ink), the mark
    #   width   the mark's width
    #   gap     from the last line's lowest ink to the mark's top
    #   rule    optional { length, thickness, gap }: a rule each side, `gap` from the mark, through the icon's
    #           `rule_y` (down from its top; the box's middle when the icon gives none), kept inside the mark's rows
    #   (a three-line brand's `lines.second.rule` draws a rule either side of its second line the same way: ORNAMENT_RULE_KEYS)
    #   original  the mark's (and rules') fill in the Original colouring; in Alt it takes the icon's own colour (an icon
    #           colour edit included), and in a watermark the one fill, as the icon does
    ORNAMENT_KEYS = %w[icon width gap rule original].freeze
    ORNAMENT_RULE_KEYS = %w[length thickness gap].freeze
    # The three-line form's measured sizes (style `lines:`), every number a share of the big line's ink width.
    LINES_KEYS = { "icon" => %w[width gap], "second" => %w[cap width gap rule], "third" => %w[cap width gap] }.freeze

    undef_method :examples                     # the Navbar Logo's list: its keys name a rule, which this has none of

    # A name the form cannot set is refused here, with the rest of the brand's data, not at draw time.
    def initialize(brand, icons: self.class.icons, **rest)
      super
      @ornament = checked_ornament(icons)
      form = @style["stacked"] || FORMS.first
      raise Error, "brand #{brand}: stacked must be one of #{FORMS.join(', ')}, got #{form.inspect}" unless FORMS.include?(form)

      @form = form.to_sym
      @tagline = checked_tagline
      @lines = checked_lines
      @forms = @form == :three_line ? [:three_line] : [@form, (:two_line if @form == :one_line), (:tagline if @tagline)].compact
      @forms.delete(:two_line) unless @form != :one_line || two_line_draws?
      TEXTS.product(TONES, forms) { |text, tone, each| layout(text:, tone:, form: each) }
      TEXTS.product(BAKED, forms) { |text, tone, each| layout(text:, tone:, form: each, colouring: :original) } if original?
    end

    # :two_line or :one_line
    attr_reader :form

    # The brand's tagline as the logo sets it ("BUILD SMARTER"), or nil when the style names none.
    attr_reader :tagline

    # Every form this brand draws, its own first: [:two_line, :tagline], or [:one_line] for a brand with no tagline. A
    # one-line brand also draws two lines when its second word fits under its first (Turf Monster: [:one_line, :two_line]).
    attr_reader :forms

    # The geometry alone, in design units (x = 0 is the big line's left ink edge, y = 0 the icon's top).
    # A keyword it does not take (the Navbar Logo's `rule:` above all) is refused like any other bad choice.
    def layout(text: :homogeneous, tone: :light, form: self.form, proportion: PROPORTIONS.first, small_line: SMALL_LINES.first,
               letter_spacing: LETTER_SPACINGS.first, edits: NO_EDITS, colouring: :alt, icon_colouring: nil, **unknown)
      check_keywords(unknown, "text, tone, form, proportion, small_line, letter_spacing, edits, colouring and icon_colouring")
      look = look(tone, icon_colouring || colouring)   # the icon's: only the icon's size depends on the look
      check_text(text)
      check_form(form)
      check_proportion(proportion)
      check_setting(small_line, SMALL_LINES, "small line")
      check_setting(letter_spacing, LETTER_SPACINGS, "letter spacing")
      edits = checked_edits(edits)
      return three_line_layout(look, text, proportion, small_line, letter_spacing, edits) if form == :three_line

      first, second = @words.zip(edited_weights(text, edits)).map { |word, weight| letters(word, weight) }
      tracking = letter_spacing == :open ? open_tracking(form == :two_line ? [first] : [first, second]) : @tracking
      cap = BIG * U
      big, width = place(first, cap, 0, 0, tracking)
      unless form == :two_line
        rest, width = place(second, cap, width + GAP_CAPS * cap, 1, tracking)   # the Navbar Logo's word gap
        big += rest
      end
      weight = edits.dig(:tagline, :weight) || TAGLINE_WEIGHT
      set_small = lambda do |span|
        { tagline: -> { tagline_line(width, weight, span) }, two_line: -> { second_line(second, width, span) } }[form]&.call
      end
      small = set_small.call(small_line == :match ? 1.0 : SPAN)
      icon_width, icon_height, icon_side = icon_box(look, width, proportion, form == :two_line ? [SPAN * width, place(second, U, 0, 1, 0).last].max : SPAN * width)
      edges = [0, icon_height, icon_height + GAP * U, icon_height + (GAP + BIG) * U]
      placed = big.map { |letter| letter.merge(baseline: edges.last, cap:) }
      line = [big, first + second, cap]
      proof = nil
      last = [big, cap]
      if small
        edges += [edges.last + GAP * U, edges.last + (GAP + 1) * U]
        placed += small.map { |letter| letter.merge(baseline: edges.last, cap: U) } unless form == :tagline && edits.dig(:tagline, :visible) == false
        glyphs = form == :tagline ? tagline_glyphs(weight) : second
        line = [small, glyphs, U]
        last = [small, U]
        proof = unit_line(set_small.call(SPAN), glyphs, U) if small_line == :match
      end
      line, line_width = unit_line(*line)
      proof, proof_width = proof || [line, line_width]
      # The logo's foot is the last line's lowest INK, not its baseline: a round letter (O, C, G, S) dips about 1% of a
      # cap height below the baseline, and a box that stopped at the baseline cut it off (task cooling-brand-kit). A
      # hidden tagline still sets the foot, so hiding it never moves the box.
      letters, line_cap = last
      foot = edges.last + ([letters.map { |letter| ink_foot(letter[:d]) }.max.to_f, 0.0].max * line_cap)
      ornament = ornament_box(width, foot)
      Layout.new(form:, proportion:, small_line:, letter_spacing:, width:, height: ornament ? ornament[:y] + ornament[:height] : foot,
                 foot:, ornament:, icon_width:, icon_height:,
                 icon_left: (width - icon_width) / 2, edges:, letters: placed, line:, line_width:, proof:, proof_width:, icon_side:)
    end

    def svg(text: :homogeneous, tone: :light, guides: false, form: self.form, proportion: PROPORTIONS.first, small_line: SMALL_LINES.first,
            letter_spacing: LETTER_SPACINGS.first, edits: NO_EDITS, colouring: :alt, icon_colouring: nil, **unknown)
      check_keywords(unknown, "text, tone, form, proportion, small_line, letter_spacing, guides, edits, colouring and icon_colouring")
      look = look(tone, colouring)
      icon_look = look(tone, icon_colouring || colouring)
      edits = edits_in(look, edits, icon_look)
      box = layout(text:, tone:, form:, proportion:, small_line:, letter_spacing:, edits:, colouring:, icon_colouring:)
      render(box, box.height, text, look, guides, edits, icon_look)
    end

    private

    # The style's optional `tagline`: words of characters the glyph data has at TAGLINE_WEIGHT, or nothing at all.
    def checked_tagline
      line = @style["tagline"]
      return if line.nil?
      unless line.is_a?(String) && line.match?(/\A\S+(?: \S+)*\z/)
        raise Error, "brand #{brand}: tagline must be words separated by single spaces, got #{line.inspect[0, 80]}"
      end

      line.each_char { |char| check_path(glyph(char, TAGLINE_WEIGHT)["d"], "nonzero", "the tagline") }
      line
    end

    def check_keywords(unknown, taken)
      return if unknown.empty?

      raise Error, "a stacked logo takes #{taken}, not #{unknown.keys.join(', ')}: it has no rule"
    end

    def tagline_glyphs(weight = TAGLINE_WEIGHT) = tagline.each_char.map { |char| glyph(char, weight) }

    # THE THREE-LINE FORM (see the class comment). Every size comes from `lines:` as a share of the big line's ink
    # width W. Top to bottom: icon, icon.gap, big line (3u), second.gap, the ending's first word (cap second.cap,
    # tracked to second.width), third.gap, the tagline (cap third.cap, tracked to third.width). Match tracks both small
    # lines to W. The guides' line and proof are the second line, at a cap of 1.
    def three_line_layout(look, text, proportion, small_line, letter_spacing, edits)
      first_weight, second_weight = edited_weights(text, edits)
      first = letters(@words.first, first_weight)
      second = letters(@words.last.split.first, second_weight)
      weight = edits.dig(:tagline, :weight) || TAGLINE_WEIGHT
      cap = BIG * U
      big, width = place(first, cap, 0, 0, letter_spacing == :open ? open_tracking([first]) : @tracking)
      icon, two, three = @lines.values_at("icon", "second", "third")
      two_cap = two["cap"] * width
      three_cap = three["cap"] * width
      match = small_line == :match
      middle = tracked(second, width, 1, span: match ? 1.0 : two["width"], cap: two_cap) do |why|
        "the second line #{@words.last.split.first.inspect} cannot be tracked out to #{(two['width'] * 100).round}% of the first word's width (#{why})"
      end
      bottom = tagline_line(width, weight, match ? 1.0 : three["width"], cap: three_cap)
      icon_width, icon_height, icon_side = icon_box(look, width, proportion, icon["width"] * width)
      top = icon_height + (icon["gap"] * width)
      edges = [0, icon_height, top, top + cap, top + cap + (two["gap"] * width), top + cap + (two["gap"] * width) + two_cap]
      edges += [edges.last + (three["gap"] * width), edges.last + (three["gap"] * width) + three_cap]
      placed = big.map { |letter| letter.merge(baseline: edges[3], cap:) } + middle.map { |letter| letter.merge(baseline: edges[5], cap: two_cap) }
      placed += bottom.map { |letter| letter.merge(baseline: edges[7], cap: three_cap) } unless edits.dig(:tagline, :visible) == false
      line, line_width = unit_line(middle, second, two_cap)
      foot = edges.last + ([bottom.map { |letter| ink_foot(letter[:d]) }.max.to_f, 0.0].max * three_cap)   # a hidden tagline still sets it
      ornament = ornament_box(width, foot)
      Layout.new(form: :three_line, proportion:, small_line:, letter_spacing:, width:, height: ornament ? ornament[:y] + ornament[:height] : foot,
                 foot:, ornament:, icon_width:, icon_height:, icon_left: (width - icon_width) / 2, edges:, letters: placed, line:,
                 line_width:, proof: line, proof_width: line_width, icon_side:, side_rules: match ? [] : side_rules(middle, second, two, edges[5] - (two_cap / 2), two_cap, width))
    end

    # A rule either side of the second line's ink (`lines.second.rule`), level with its capitals' middle, or none.
    # Under Match the line spans W and its rules would fall outside the box, so the layout draws none (review zap).
    def side_rules(placed, glyphs, two, middle, cap, width)
      rule = two["rule"] or return []
      left = placed.first[:x] + (glyphs.first["l"] * cap)
      right = placed.last[:x] + (glyphs.last["r"] * cap)
      length, thick, gap = rule.values_at("length", "thickness", "gap").map { |share| share * width }
      y = middle - (thick / 2)
      [[left - gap - length, y, length, thick], [right + gap, y, length, thick]]
    end

    # The style's `lines:` (LINES_KEYS), checked when the brand loads: given exactly when `stacked: three_line`, with a
    # tagline that the ending's later words begin, every share positive and no line wider than the big line.
    def checked_lines
      given = @style["lines"]
      bad = ->(why) { raise Error, "brand #{brand}: #{why}" }
      unless @form == :three_line
        bad.("lines is for `stacked: three_line` only") if given
        return
      end
      bad.("stacked: three_line needs a tagline, its third line") unless @tagline
      later = @words.last.split.drop(1)
      unless @tagline.split.first(later.size) == later
        bad.("the three-line form sets #{@words.last.split.first.inspect} alone, so the tagline must begin with the rest of the name, #{later.join(' ').inspect}")
      end
      unless given.is_a?(Hash) && given.keys.sort == LINES_KEYS.keys.sort &&
             given.all? { |key, line| line.is_a?(Hash) && (line.keys - LINES_KEYS[key]).empty? && (LINES_KEYS[key] - %w[rule] - line.keys).empty? }
        bad.("lines must be a map of #{LINES_KEYS.map { |key, keys| "#{key} (#{keys.join(', ')})" }.join(', ')}, got #{given.inspect[0, 80]}")
      end
      positive = ->(value) { value.is_a?(Numeric) && value.positive? && value.finite? }
      given.each do |key, line|
        line.except("rule").each { |name, value| bad.("lines.#{key}.#{name} must be a share of the big line's width greater than 0, got #{value.inspect}") unless positive.(value) }
        bad.("lines.#{key}.width must be at most the big line's width, got #{line['width']}") if line["width"] > 1
      end
      if (rule = given["second"]["rule"])
        bad.("lines.second.rule must be a map of #{ORNAMENT_RULE_KEYS.join(', ')}") unless rule.is_a?(Hash) && rule.keys.sort == ORNAMENT_RULE_KEYS.sort && rule.values.all?(&positive)
        span = given["second"]["width"] + (2 * (rule["gap"] + rule["length"]))
        bad.("lines.second and its rules span #{format('%g', span.round(4))} of the big line's width: more than all of it") if span > 1
      end
      given
    end

    # Placed letters set at `cap` from their glyphs, brought to a cap of 1 with the first letter's ink at x = 0. Each
    # keeps its glyph's ink edges. Returns them and the run's ink width (at a cap of 1).
    def unit_line(placed, glyphs, cap)
      left = placed.first[:x] + glyphs.first["l"] * cap
      letters = placed.zip(glyphs).map { |letter, g| letter.except(:baseline, :cap).merge(x: (letter[:x] - left) / cap, l: g["l"], r: g["r"]) }
      [letters, letters.last[:x] + letters.last[:r]]
    end

    def check_proportion(proportion)
      return if PROPORTIONS.include?(proportion)

      raise Error, "unknown proportion #{proportion.inspect[0, 40]}: expected one of #{PROPORTIONS.join(', ')}"
    end

    def check_setting(value, known, name)
      return if known.include?(value)

      raise Error, "unknown #{name} #{value.inspect[0, 40]}: expected one of #{known.join(', ')}"
    end

    # OPEN LETTER SPACING: the least tracking (in cap heights, never less than the brand's own) at which every adjacent
    # pair of letters within each word has at least OPEN_GAP between its ink. A pair's ink gap is the first letter's
    # advance past its right ink edge, plus the next letter's left side bearing, plus the tracking once per step
    # (twice at a traced word gap, NavbarLogo#steps): solving that for the gap OPEN_GAP gives the pair's own least
    # tracking, and the word takes the largest. The boxes are each letter's horizontal ink extent, so a pair whose boxes
    # clear OPEN_GAP cannot touch however its shapes interlock.
    def open_tracking(words)
      needed = words.flat_map do |word|
        word.each_cons(2).map { |left, right| (OPEN_GAP - (left["adv"] - left["r"] + right["l"])) / steps(left) }
      end
      [@tracking, *needed].max
    end

    def check_form(form)
      return if forms.include?(form)

      why = form == :tagline ? "it has no tagline" : "it draws #{forms.join(' and ')}"
      raise Error, "brand #{brand}: no stacked form #{form.inspect} (#{why})"
    end

    # The small word, centred, with the same computed space added between each pair of letters and none after the last.
    # A word already wider than SPAN of the first is set at its own width instead, never tracked in (Turf Monster's
    # "Monster" is 68% of "Turf"; Alex McRitchie 2026-10-28 chose this over spreading it to the first word's width). A
    # word wider than the first word itself cannot sit under it.
    # Under Match (`span` 1) it is tracked out to the first word's whole width instead.
    def second_line(word, width, span = SPAN)
      tracked(word, width, 1, span:, natural_over: true) do |why|
        "the second word #{@words[1].inspect} cannot sit under the first word (#{why}): set `stacked: one_line` in the brand's style"
      end
    end

    # Whether the two-line form draws for this brand: its second word fits under its first, and the icon over it, in
    # every text and tone the constructor checks.
    def two_line_draws?
      TEXTS.product(TONES) { |text, tone| layout(text:, tone:, form: :two_line) }
      TEXTS.product(BAKED) { |text, tone| layout(text:, tone:, form: :two_line, colouring: :original) } if original?
      true
    rescue Error
      false
    end

    # The tagline, set like the small word: Montserrat at TAGLINE_WEIGHT (or its edited weight), every character (a
    # space too) one glyph. Its paths are font outlines, so they keep the font's fill rule whatever the name is set in.
    def tagline_line(width, weight = TAGLINE_WEIGHT, span = SPAN, cap: U)
      tracked(tagline_glyphs(weight), width, 2, span:, cap:) do |why|
        "the tagline #{tagline.inspect} cannot be tracked out to #{(span * 100).round}% of the name's width (#{why}): " \
          "shorten it, or leave it out of the brand's style"
      end.map { |letter| letter.merge(fill_rule: "nonzero") }
    end

    # A run of glyphs at 1u, tracked out between them to `span` (SPAN unless Match) of `width` and centred on it. Never
    # tracked in: the block words the refusal when the run is already wider, or cannot be tracked at all. With
    # `natural_over`, a run already wider than the span (but no wider than `width`) is set at its own width, centred.
    def tracked(glyphs, width, index, span: SPAN, natural_over: false, cap: U)
      target = span * width
      natural = place(glyphs, cap, 0, index, 0).last   # its ink width: `place` starts the ink at 0
      gaps = glyphs.size - 1
      steps = glyphs[0...-1].sum { |glyph| steps(glyph) }   # a word gap inside a traced ending takes two (NavbarLogo#place)
      return place(glyphs, cap, (width - natural) / 2, index, 0).first if natural_over && natural > target && natural <= width && gaps.positive?
      if natural > target || gaps.zero?
        raise Error, "brand #{brand}: #{yield(gaps.zero? ? 'it has one letter' : "it is #{(100 * natural / width).round}% already")}"
      end

      place(glyphs, cap, (width - target) / 2, index, (target - natural) / (steps * cap)).first
    end

    # [each icon layer role's fill, [first word's, second word's, the tagline's fill]]: the tagline is quiet, unless
    # its colour is edited.
    def fills(look, text, edits = NO_EDITS, icon_look = look)
      icon, colours = super
      return [icon, colours + [@watermark["fill"]]] if look == :watermark

      baked = tone_style(look)
      tagline = edits.dig(:tagline, :colour) || baked.fetch("quiet", baked.fetch("text"))
      [icon, colours + [original_look?(look) ? gradient_ref(look, tagline) : tagline]]
    end

    # [the icon's width, its height, the side the small line sized] over a big line `width` wide. 3-2-1: as tall as
    # the small line is wide (`small`: SPAN of the width, or a small word set at its own wider width); an icon that
    # tall would overhang the name, so it is as WIDE as the small line instead (task cooling-brand-kit: no brand
    # drew such an icon before, so no drawing moved). Rule of three: a third of the width, as tall as its aspect makes it.
    def icon_box(look, width, proportion, small = SPAN * width)
      icon = @icons.fetch(look)
      if proportion == :rule_of_three
        wide = width / THIRDS
        return [wide, wide * icon.fetch("h") / icon.fetch("w"), nil]
      end

      wide = icon.fetch("w") * small / icon.fetch("h")   # this arithmetic, in this order: every pinned drawing is its bytes
      return [small, small * icon.fetch("h") / icon.fetch("w"), :width] if wide > width

      [wide, small, :height]
    end

    def drawing(box, icon_look, icon_fills, colours)
      icon = icon_markup(@icons.fetch(icon_look), icon_fills, box.icon_height)
      %(<g transform="translate(#{f(box.icon_left)},0)">#{icon}</g>) +
        box.letters.map { |l| letter_markup(l, l[:baseline], l[:cap], colours[l[:word]]) }.join +
        Array(box.side_rules).map { |x, y, w, h| rect_path(x, y, w, h, colours[1]) }.join +
        ornament_markup(box, icon_look, icon_fills)
    end

    # The ornament's mark and rules in one fill: the style's `original` in an Original icon colouring, else the colour
    # the icon's own first layer takes (its Alt colour, an icon colour edit, a watermark's one fill).
    def ornament_markup(box, icon_look, icon_fills)
      mark = box.ornament or return ""
      fill = original_look?(icon_look) ? @ornament["original"] : icon_fills[@icons.fetch(icon_look).fetch("layers").first["role"]]
      shape = icon_markup(@ornament_icon, Hash.new(fill), mark[:height])
      rules = mark[:rules].map { |x, y, w, h| rect_path(x, y, w, h, fill) }
      %(<g class="ornament"><g transform="translate(#{f(mark[:x])},#{f(mark[:y])})">#{shape}</g>#{rules.join}</g>)
    end

    # A filled rectangle as a path (no strokes: a logo is paths only).
    def rect_path(x, y, w, h, fill)
      %(<path d="M#{f(x)},#{f(y)}L#{f(x + w)},#{f(y)}L#{f(x + w)},#{f(y + h)}L#{f(x)},#{f(y + h)}Z" fill="#{paint(fill)}" fill-rule="nonzero"/>)
    end

    # The ornament's box under a big line `width` wide whose last line's ink ends at `foot`, or nil for a brand with none.
    def ornament_box(width, foot)
      return unless @ornament

      mark_width = @ornament["width"] * width
      mark_height = mark_width * @ornament_icon.fetch("h") / @ornament_icon.fetch("w")
      rule_y = @ornament_icon.fetch("rule_y", @ornament_icon.fetch("h") / 2.0)   # where the rules cross the mark: its centre
      x = (width - mark_width) / 2
      y = foot + (@ornament["gap"] * width)
      rules = []
      if (rule = @ornament["rule"])
        length = rule["length"] * width
        thick = rule["thickness"] * width
        gap = rule["gap"] * width
        # Centred on the icon's `rule_y`, but never past the mark's own rows: a rule at a flat cut (rule_y 0) lies level
        # with it, its top on the mark's top, so the rules and the cut read as one line and add no height.
        middle = (y + (mark_height * rule_y / @ornament_icon.fetch("h")) - (thick / 2)).clamp(y, y + mark_height - thick)
        rules = [[x - gap - length, middle, length, thick], [x + mark_width + gap, middle, length, thick]]
      end
      { x:, y:, width: mark_width, height: mark_height, rules: }
    end

    # The style's optional `ornament:`, checked when the brand loads (ORNAMENT_KEYS): a single-layer icon, positive
    # shares, rules that fit inside the big line, an Original fill only for a brand with an Original.
    def checked_ornament(icons)
      given = @style["ornament"] or return
      bad = ->(why) { raise Error, "brand #{brand}: ornament #{why}" }
      bad.("must be a map of #{ORNAMENT_KEYS.join(', ')}, got #{given.inspect[0, 80]}") unless given.is_a?(Hash) && (given.keys - ORNAMENT_KEYS).empty?
      @ornament_icon = checked_icon(given["icon"], icons)
      bad.("icon #{given['icon']} must have one layer") unless @ornament_icon.fetch("layers").size == 1
      rule_y = @ornament_icon.fetch("rule_y", @ornament_icon.fetch("h") / 2.0)
      bad.("icon #{given['icon']}'s rule_y must lie inside its box, got #{rule_y.inspect}") unless rule_y.is_a?(Numeric) && rule_y.between?(0, @ornament_icon.fetch("h"))
      positive = ->(value) { value.is_a?(Numeric) && value.positive? && value.finite? }
      %w[width gap].each { |key| bad.("#{key} must be a share of the big line's width greater than 0, got #{given[key].inspect}") unless positive.(given[key]) }
      if (rule = given["rule"])
        bad.("rule must be a map of #{ORNAMENT_RULE_KEYS.join(', ')}") unless rule.is_a?(Hash) && rule.keys.sort == ORNAMENT_RULE_KEYS.sort && rule.values.all?(&positive)
        span = given["width"] + (2 * (rule["gap"] + rule["length"]))
        bad.("and its rules span #{format('%g', span.round(4))} of the big line's width: more than all of it") if span > 1
      end
      if original?
        bad.("needs an original fill, a #hex colour, since the brand has an Original") unless HEX.match?(given["original"].to_s)
      elsif given.key?("original")
        bad.("has an original fill, but the brand has no Original")
      end
      given
    end

    # The guide drawing: the logo, then the ghosts in one translucent group (all on the plate, beside the logo), then
    # the lines and numbers in their own group. The drawing reaches past the ruler, and left past the turned line's bracket.
    # The rule of three proves its icon instead (#thirds_render).
    def render(box, height, text, look, guides, edits = NO_EDITS, icon_look = look)
      return super unless guides

      body = toned(look, drawing(box, icon_look, *fills(look, text, edits, icon_look)))
      return thirds_render(box, height, body, look, icon_look) if box.proportion == :rule_of_three

      ghosts = ghost_group(look, ruler_markup(box, ghost_fill(look)) + proof_markup(box, ghost_fill(look)))
      flat = box.icon_side == :width
      left = flat ? GUIDE_PAD[:left] : [GUIDE_PAD[:left], GUIDE_PAD[:left] / 2 - bracket_x(box)].max   # room for the turned line and its bracket
      top = flat ? GUIDE_PAD[:top] - flat_label_y(box) : GUIDE_PAD[:top]   # room for the flat line, its bracket and the 1
      document(with_defs(def_look(look, icon_look), body + ghosts + line_group(guide_markup(box))), box.width, height, **GUIDE_PAD, left:, top:,
               right: ruler_right(box) - box.width + GUIDE_PAD[:right])
    end

    def ruler_right(box) = box.width + RULER_X + box.line_width * U

    # Each band under the icon as [top, bottom, its size in units].
    def bands(box) = box.edges.drop(1).each_cons(2).map { |top, bottom| [top, bottom, ((bottom - top) / U).round] }

    # The ruler: one copy of the small line per unit, edge to edge, from the icon's foot to the logo's foot. Each copy
    # is the small line exactly as the logo sets it, tracking included, so it is exactly as wide as the real one.
    def ruler_markup(box, fill)
      bands(box).flat_map do |top, _, size|
        (1..size).map { |row| box.line.map { |l| letter_markup(l.merge(x: box.width + RULER_X + l[:x] * U), top + row * U, U, fill) }.join }
      end.join
    end

    # The icon-height proof: the small line, set exactly as the logo sets it, turned a quarter turn to read bottom to
    # top, its baseline PROOF_GAP left of the icon's box and its ink from the icon's foot to the icon's top. It stands on
    # the plate, never on the icon, so it reads wherever the icon is filled. In the two-line and tagline forms it is
    # the small line at its own size (1u): the icon is as tall as the small line is wide, by construction. The one-line
    # form has no small line, so it is the whole name at the size whose width is the icon's height (60% of the name).
    # Under Match it is the small line as 3-2-1 would set it (Layout#proof), which is what sized the icon.
    # An icon sized by its width (Layout#icon_side :width) is proved the same way, not turned: the line lies flat,
    # its baseline PROOF_GAP above the icon's top and its ink from the icon's left edge to its right, under a bracket
    # ticked at both edges.
    def proof_cap(box) = (box.icon_side == :width ? box.icon_width : box.icon_height) / box.proof_width
    def proof_x(box) = box.icon_left - PROOF_GAP

    def proof_markup(box, fill)
      cap = proof_cap(box)
      if box.icon_side == :width
        letters = box.proof.map { |letter| letter_markup(letter.merge(x: box.icon_left + letter[:x] * cap), -PROOF_GAP, cap, fill) }.join
        return %(<g class="guide-proof">#{letters}</g>)
      end

      letters = box.proof.map { |letter| letter_markup(letter.merge(x: letter[:x] * cap), 0, cap, fill) }.join
      %(<g class="guide-proof" transform="translate(#{f(proof_x(box))},#{f(box.icon_height)}) rotate(-90)">#{letters}</g>)
    end

    def bracket_x(box) = proof_x(box) - proof_cap(box) - BRACKET_GAP
    def bracket_y(box) = -PROOF_GAP - proof_cap(box) - BRACKET_GAP   # the flat line's bracket, above its cap line
    def flat_label_y(box) = bracket_y(box) - TICK                      # the 1 above that bracket

    # A bracket beside the turned line, its ticks at the icon's top and foot: the line is as long as the icon is tall.
    # Over a flat line, its ticks at the icon's left and right edges: the line is as long as the icon is wide.
    def bracket_markup(box)
      if box.icon_side == :width
        y = bracket_y(box)
        left = box.icon_left
        right = box.icon_left + box.icon_width
        return [guide_line(left, y, right, y), guide_line(left, y, left, y + TICK), guide_line(right, y, right, y + TICK)]
      end

      x = bracket_x(box)
      [guide_line(x, 0, x, box.icon_height), guide_line(x, 0, x + TICK, 0), guide_line(x, box.icon_height, x + TICK, box.icon_height)]
    end

    # A line at each band boundary, across the logo and the ruler; the icon's centre line; the turned line's bracket;
    # each ruler copy's number; and a 1 at the icon's top (above the flat line's bracket, when the line lies flat).
    def guide_markup(box)
      top = box.icon_side == :width ? flat_label_y(box) : -10
      lines = edge_lines(box) + [guide_line(box.width / 2, [-20, top].min, box.width / 2, box.height + 20)]
      (lines + bracket_markup(box) + ruler_numbers(box) + [guide_label(box.width / 2 + 10, top, 1)]).join
    end

    def edge_lines(box) = box.edges.map { |y| guide_line(-20, y, ruler_right(box) + 20, y) }

    def ruler_numbers(box)
      bands(box).flat_map do |top, _, size|
        (1..size).map { |row| guide_label(box.width + NUMBER_X, top + (row - 0.5) * U + GUIDE_FONT * 0.35, row, %( text-anchor="middle")) }
      end
    end

    # THE RULE OF THREE'S GUIDE DRAWING, as the reel draws it: two ghost copies of the icon either side of the real one,
    # the three edge to edge across the name's ink; a vertical line at each third, numbered 1 2 3 above; the ruler of
    # small-line copies beside the logo, which counts each 2u gap; and a line at each band boundary. No turned line:
    # the icon's height is its own aspect's, not the small line's width.
    def thirds_render(box, height, body, look, icon_look)
      fill = ghost_fill(look)
      ghosts = ghost_group(look, thirds_ghosts(box, icon_look, fill) + ruler_markup(box, fill))
      document(with_defs(def_look(look, icon_look), body + ghosts + line_group(thirds_guide_markup(box))), box.width, height, **GUIDE_PAD,
               right: ruler_right(box) - box.width + GUIDE_PAD[:right])
    end

    # The icon, solid in the ghost fill, in the first and the last third (the real icon is the middle one).
    def thirds_ghosts(box, icon_look, fill)
      icon = @icons.fetch(icon_look)
      [box.icon_left - box.icon_width, box.icon_left + box.icon_width].map do |x|
        %(<g class="guide-third" transform="translate(#{f(x)},0)">#{icon_markup(icon, Hash.new(fill), box.icon_height)}</g>)
      end.join
    end

    def thirds_guide_markup(box)
      thirds = (0..THIRDS).map { |i| guide_line(i * box.icon_width, -20, i * box.icon_width, box.height + 20) }
      numbers = (1..THIRDS).map { |i| guide_label((i - 0.5) * box.icon_width, -10, i, %( text-anchor="middle" data-third="#{i}")) }
      (edge_lines(box) + thirds + ruler_numbers(box) + numbers).join
    end
  end
end

# Logos

> **When to read this:** Drawing a brand's Navbar Logo, icon or Stacked Logo,
> adding a brand or a weight to the logo data, building on `Logos::NavbarLogo`
> or `Logos::StackedLogo`, or changing the logo gallery at `/branding_kits`. Colours
> and the live navbar are in [`theme.md`](theme.md).

A brand has three logo types, all drawn from the same data:

| Type | Drawn by | What it is |
|------|----------|------------|
| Icon | `Logos::NavbarLogo#icon_svg` | the icon alone ([below](#the-icon-alone)) |
| Navbar Logo | `Logos::NavbarLogo#svg` | the icon, then the name on one line (the main logo) |
| Stacked Logo | `Logos::StackedLogo#svg` | the icon above the name ([below](#the-stacked-logo)) |

The **Navbar Logo** (the main logo) is drawn from two things: an ICON (vector
path layers) and a NAME (a first word and an ending, everything after it: one word, or several). `Logos::NavbarLogo`
(`lib/logos/navbar_logo.rb`) returns it as an SVG. It reads no database and
loads no font: the letters are outlines shipped as data, Montserrat's or the
brand's own traced lettering.

```ruby
logo = Logos::NavbarLogo.new("industries")
logo.svg(rule: 4, text: :second, tone: :dark)   # => "<svg …>"
logo.layout(rule: 3, text: :first)              # the geometry alone
logo.svg(rule: 4, text: :second, tone: :watermark)   # one colour, slightly transparent
logo.examples                                   # all 24 light and dark: 12 logos, each with its guide drawing
logo.icon_svg(tone: :dark)                      # the icon alone
Logos::StackedLogo.new("industries").svg(text: :first, tone: :light)   # the icon above the name
```

A logo has no background. The SVG is transparent wherever it draws nothing, in
every tone.

## Original and Alt colourings

Every logo type has a **colouring** (task logo-original-and-alt; Alex McRitchie,
2026-10-11: "when building the marketing kit we need the original"):

| Colouring | What it draws | From |
|-----------|---------------|------|
| **Original** | the brand's true art, as its kit draws it: its own icon, fills and name colours, per tone | the style's `original:` (`light`, `dark`) |
| **Alt** | one solid colour per part: today's logos, unchanged to the byte | the style's `tones` |

```ruby
logo.svg(rule: 3, tone: :dark, colouring: :original)   # Alt is the default
logo.icon_svg(colouring: :original)
logo.original?        # false for Studio
logo.colourings       # [:original, :alt], or [:alt]
```

- A brand whose logo is solid colour has **no original**: Studio. Asking for
  its Original raises `Logos::NavbarLogo::Error` (an SVG route answers 422);
  its pages show Alt, offer Original disabled, and say "McRitchie Studio's logo
  is solid colour, so it has no separate original."
- The **watermark** is always the single-colour version: colouring does not
  apply to it, and an Original asked of a watermark is the watermark.
- **Word edits apply in Original and Alt; the icon's colour in Alt only.**
  (Task logo-compare-and-original-edits, Alex McRitchie 2026-10-11 23:06: to colour
  welding_v2's words he had to switch to Alt, which swapped the helmet for its
  single-colour version.) An Original's words take the picked colour and
  weight, and its icon stays the brand's art. An original ICON is the brand's
  own art, so the library refuses an icon colour with it and `Logos::Variant`
  drops one (still checked); the Edit panel's Icon row says so and links to the
  Icon tab in Alt (`?type=icon&colouring=alt`), whose Save as default makes the
  kit icon every logo draws. Not `?icon_colouring=alt`: a kit choice saves no
  icon colouring, so a Navbar or Stacked save would drop the Alt icon on reload.
- The guide drawings' ghost copies stay the brand's Alt text colour: a ghost is
  a solid ruler.
- Each SVG route takes `?colouring=original|alt` (Alt unless asked, so every
  existing URL serves what it served). An Original's file is named
  `-original` (`welding-navbar-rule3-first-dark-original.svg`) and its
  accessible label ends `original colouring`; an Alt file and label are as before.

The brands' originals:

| Brand | Original | Alt |
|-------|----------|-----|
| `studio` | none | the chest, one colour |
| `industries` | the kit's own `mcritchie_icon_light.svg` and `_dark.svg` (05_icon): steel gradient, flat edge, ruler ticks; the leading word in the kit wordmark's steel gradient, the other in gunmetal `#41464D` (light) or light steel `#D3D6DA` (dark), as the kit's horizontal logos set them | the set square flat, two solid layers |
| `east49` | its live logo (`mcritchie-industries` `public/east49th_*.svg`), which draws `industries`' steel icon and wordmark gradient | as `industries` |
| `turf` | the three-colour head trace; ink `#1A1535` and green on light, white and green on dark | the head's linework alone (`turf_mono`) in the brand green `#4BAF50` |
| `welding` | the kit's square logo (`COM - Square - Large.png`), traced: a blue silhouette, the opaque white right half and lens window over it, the orange spark; one icon for both tones, since the white fill holds the helmet on a dark page; the name in the kit's blue `#2D5E8E` with the orange `#D7602E` accent and tagline on light, and white with the orange on dark (the kit has no dark lettering) | the two-colour helmet on light; on dark the Original's trace in the kit's colours, so the blue half stays (Alex McRitchie 2026-10-28) |
| `welding_v2` | v1's Original with the v2 derivation ([below](#commercial-welding-v2)), its lens window cut clear (see-through, not white) | v2's helmet as before |
| `cooling` | the client PNG's two-colour mountain range (`cooling_original`): blue `#0477BE` faces under white ridges on dark, the ridges in navy `#011733` on light | the whole range in one colour (`cooling`): navy on light, white on dark |

**Turf Monster's Alt changed on purpose.** Alt means one solid colour per part
for every brand; Turf's Alt was its three-colour head, which is now its
Original. Its brand pin and the digests that mix it were re-taken in their own
commit; no other brand's Alt moved by a byte (`test/lib/logos_brand_pins_test.rb`
pins every brand's Alt drawings and, separately, every Original).

### Gradients in an original

An original's fill may be `url(#<id>)`, but only when its own icon data
declares that gradient in `defs`: a list of
`{ id, units, x1, y1, x2, y2, stops: [{ offset, colour }] }`, a
`linearGradient` with a lower-case id, `units` of `userSpaceOnUse` or
`objectBoundingBox`, finite numeric coordinates, and two or more stops of a
`#hex` colour at an offset from 0 to 1. Anything else, or a url naming a
gradient the icon does not declare, is refused when the brand loads; every
other fill (and every Alt fill) stays `#hex`. The drawing declares the
gradients it uses in one `<defs>`, each id written as
`<icon key>-<8 hex of a digest of the drawing>-<id>`, so two logos on one page
never share an id and the same drawing is the same bytes every time. A
gradient for the name is in a letter's own units (cap top `y = -1`, baseline
`0`), since each letter is drawn scaled from its glyph. An icon layer may also
be stroked (`"paint": "stroke"`, with a `stroke_width` greater than 0): the
Industries kit's ruler ticks.

## The three rules

The icon is 300 design units tall and split into equal rows. The name is
centred on the icon in all three.

| Rule | Rows | Capitals | Where the name sits |
|------|------|----------|---------------------|
| Rule of 3 (`rule: 3`) | 3 | 1 row (a third of the icon) | the middle row |
| Rule of 4 (`rule: 4`) | 4 | 2 rows (half the icon) | the middle two rows |
| Rule of 6 (`rule: 6`) | 6 | 4 rows (two thirds of the icon) | the middle four rows, one row above and below |

- **The two gaps are equal.** The gap from the icon's box to the name's ink and
  the gap from the first word's ink to the second's are each half a cap height
  (`GAP_CAPS = 0.5`), on every rule. Until task navbar-spacing-and-rotated-guides
  the icon gap was half the first letter's ink (0.38 to 0.58 cap heights by
  brand) and the word gap was the font's space (0.367; Commercial Welding's
  lettering 0.351), which read tight between the words. Kerning is off.
- `tracking` in a brand's style adds space after every letter, in em (negative
  tightens). It is converted to cap heights with the glyph data's own
  `cap_height_em`. It never widens the word gap or the logo's right edge: a
  word ends at its last letter's ink.
- `text:` is `:homogeneous` (one weight, one colour), `:first` or `:second`
  (that word leads). A brand highlights by **weight** (leading word heavy, the
  other light) or by **colour** (both heavy, leading word in the accent).
- `tone:` is `:light` or `:dark`, the background the logo sits on, or
  `:watermark` (below). The geometry is the same; only the fills change.

## The watermark tone

`tone: :watermark` draws the whole logo in ONE colour, slightly transparent, for
placing over a photograph.

- Every path, icon layers and both words, takes one fill: `#FFFFFF` unless the
  style says otherwise.
- The logo sits in a single `<g opacity="…">`, `0.6` by default. The opacity is
  on the group and never on a path, so overlapping layers do not compound.
- The box is the dark logo's where both draw the same icon. Commercial
  Welding's dark tone draws its two-colour helmet and its watermark the
  single-colour one, whose aspect differs by a hair, so its watermark box is
  its own.
- The text versions still apply. A brand that leads by weight keeps its two
  weights. A brand that leads by colour has only one colour here, so its three
  text versions are the same drawing.
- Guides are drawn at full strength, outside the group.
- The icon is the brand's own, every layer in the one fill, unless the style
  names another (`watermark.icon_key`). Studio's icon is one layer, and the
  Industries edge merges into its triangle, so neither names one. Turf Monster's
  three solid layers would fill in as a blob, so it draws `turf_mono` (the
  head's linework); Commercial Welding draws `welding_mono`.

A style's optional `watermark:` map sets it:

| Key | Default | Must be |
|-----|---------|---------|
| `fill` | `#FFFFFF` | a `#hex` colour |
| `opacity` | `0.6` | a number greater than 0 and at most 1 |
| `icon_key` | the brand's `icon` | a key in the icon data |

Any other key, or a value outside these, raises `Logos::NavbarLogo::Error`.
`examples` and the rake task draw the light and dark tones only.

The rules guide a new build. They are not a pass/fail gate on an existing kit.

## The icon alone

`logo.icon_svg(tone:)` returns the brand's icon with nothing beside it: the
same layers, the same fills and the same per-tone icon the Navbar Logo draws.

- Its viewBox is the icon's own box, `0 0 <w> <h>` from the icon data, not the
  300-unit logo box.
- `tone:` is `:light` (the default), `:dark` or `:watermark`. A watermark icon is
  one fill inside one translucent group, like a watermark logo, and draws the
  style's `watermark.icon_key` when it names one.
- It is paths only, with a transparent background. There is no guide drawing.
- `logo.watermark` returns the checked watermark settings (`fill`, `opacity`,
  and `icon_key` when set).
- `colouring:` and `edits:` draw it in Original or Alt and with its colour
  edit (`{ icon: { colour: "#635BB2" } }`, Alt icon only); any other part's edit is
  refused.

### The icon is the atomic unit

Alex McRitchie, 2026-10-11 19:23, on a /branding_kits row whose Stacked Logo (saved in Alt)
showed the white single-colour helmet beside an Original Navbar and Icon:
"Lets make sure the icon is distributed across the other logos. In a way the
icon can act as an atomic unit that is used elsewhere." (Task
kit-icon-atomic-unit.)

So a brand's kit saves ONE icon (`icon_choice`: a colouring and the icon's
colour), and every Navbar and Stacked Logo draws that icon. Their own
colouring then governs the **words** (the name and the tagline) only.

- **The library.** `svg(..., colouring:, icon_colouring:)` on both logos draws
  the icon in `icon_colouring` and the words in `colouring`. Left out, the
  icon takes the words' colouring, which is every drawing exactly as before
  (the byte pins hold). The icon's colour edit follows the icon's colouring,
  the word edits apply to the words in either colouring. The layout follows the icon drawn
  (its width), and the gradients a drawing declares come from whichever part
  is Original (an Alt part is all `#hex`). The watermark is one colour, so it
  ignores both. A dark page draws the dark tone of each part's colouring.
- **The page.** On the Navbar and Stacked tabs the icon is, in order: the URL's
  icon params (`?icon_colouring=`, and `?icon_colour=` while the kit has an
  icon), for exploring; else the kit's icon; else the tab's own colouring and
  icon edit, as before. Under a kit icon the tab says "The icon is the kit's
  (…), so Colouring here sets the words", and the Edit panel's Icon row shows
  the kit icon and its colour with "Uses the kit icon. Change it on the Icon
  tab." When the URL explores another icon, the row is the picker again and
  the tab offers **Back to the kit icon**.
- **Saving.** The Icon tab has its own control row with **Save as default**,
  an Edit panel of the Icon row alone, and the Kit choice card (no text
  version), whose **Clear saved choice** clears the kit icon. A Navbar or
  Stacked choice saved while the kit has an icon stores no icon colour of its
  own; an older choice that carries one keeps working, and the kit icon wins
  when it is drawn.
- **The table.** With a kit icon, each /branding_kits row draws it in its Icon,
  Navbar and Stacked tiles. Without one, the Icon tile is the brand's icon in
  the page's colouring (its Original where it has one), and a saved Navbar or
  Stacked choice is drawn exactly as saved, its own icon included, as its brand
  page, Kit card, SVG route and kit export draw it (task
  logos-index-download-formats, Alex McRitchie 2026-10-27: the table drew
  Commercial Welding v2's Alt Stacked choice with the Original helmet, a logo
  no other page drew).

## The Stacked Logo

`Logos::StackedLogo` (`lib/logos/stacked_logo.rb`) draws the icon above the
name on the **3-2-1 method**, or in the **rule of three** proportion
([below](#the-rule-of-three-proportion)). It subclasses `Logos::NavbarLogo`, so the style,
the icons, the letters, the checks, the three text versions and the three tones
are the same; only the layout differs. It has no rule.

```ruby
stacked = Logos::StackedLogo.new("studio")
stacked.svg(text: :first, tone: :dark)   # => "<svg …>"
stacked.svg(text: :first, guides: true)  # the construction drawing
stacked.layout(text: :second)            # the geometry alone
stacked.form                             # => :two_line (the brand's own form, the default)
stacked.forms                            # => [:two_line, :tagline]
stacked.svg(form: :tagline)              # icon, name, tagline
stacked.tagline                          # => "BUILD SMARTER"
stacked.svg(proportion: :rule_of_three)  # the icon a third of the name's width
```

Let **u** be the small word's cap height (40 design units).

| Form | Top to bottom | Width | Height |
|------|---------------|-------|--------|
| `two_line` (the default) | icon, 2u, the first word at 3u, 2u, the second word at 1u | the first word's ink, W | max(0.6W, the second word's width) + 8u |
| `one_line` (`stacked: one_line` in the style) | icon, 2u, the whole name at 3u | the name's ink, W | 0.6W + 5u |
| `tagline` (a brand with a `tagline`, beside its own form) | icon, 2u, the whole name at 3u, 2u, the tagline at 1u | the name's ink, W | 0.6W + 8u |

A one-line brand is offered `two_line` beside its own form when the two-line form draws for it (Turf Monster:
`[:one_line, :two_line]`). The heights are the 3-2-1 proportion's; the rule of three's are [below](#the-rule-of-three-proportion).

**The foot is the last line's ink.** The heights above run to the last line's baseline (`Layout#edges.last`), and the
closed forms below are of those bands. The box itself (`Layout#height`, the viewBox) runs on to the last line's lowest
ink: a round letter (C, G, O, S) dips 0.0198 of a cap height below the baseline in Montserrat 800 (0.0115 at 500), and
a box that stopped at the baseline cut every such bowl off, in every brand (task cooling-brand-kit; Colorado Commercial
Cooling's COMMERCIAL COOLING showed it). The dip is measured exactly from the letters' path data (`NavbarLogo#ink_foot`:
on-curve points and each curve's turning point). A hidden tagline still sets it, so hiding the tagline never moves the
box. `test_the_box_reaches_the_last_lines_lowest_ink_in_every_form_and_tone` holds it for every brand, form, text, tone
and proportion. The Navbar Logo is unaffected: its name sits inside the icon's rows. `Layout#foot` keeps the last
line's ink foot; `Layout#height` is the foot of a brand's ornament where it has one ([below](#the-stacked-ornament)).

### The stacked ornament

A brand may opt in to one small mark under its Stacked Logo, with a rule either side (style `ornament:`; task
cooling-brand-kit, Colorado Commercial Cooling's snowflake). A brand without the key draws exactly as before; the
per-brand pins prove it. The keys, every length a share of the big line's ink width:

| Key | What |
|-----|------|
| `icon` | a single-layer icon from the icon data, its box its ink: the mark |
| `width` | the mark's width |
| `gap` | from the last line's lowest ink (`Layout#foot`) to the mark's top |
| `rule` | optional `{ length, thickness, gap }`: a rule each side, `gap` from the mark, through the icon's `rule_y` (down from its top; its middle when the icon gives none), kept inside the mark's rows |
| `original` | the mark's fill in an Original icon colouring (required when the brand has an Original, refused when not) |

In Alt the mark and rules take the colour of the icon's first layer (an icon colour edit included); in a watermark,
the one watermark fill. It is drawn in every Stacked Logo form, text, tone and proportion, as `<g class="ornament">`
after the letters. It is **never** in the Navbar Logo or the Icon: at navbar height the mark would be a few pixels,
too small to read. The mark's foot is the box's foot (`Layout#ornament`, `Layout#height`). A bad key is refused when
the brand loads. Tests: `test_the_ornament_ink_sits_inside_the_viewbox_in_every_form_and_tone`,
`test_the_ornament_is_opt_in_and_stacked_only`, `test_a_bad_ornament_is_refused_when_the_brand_loads`.

- **Two lines.** The second word is tracked out until its ink is exactly 60% of
  the first word's ink width. The tracking is computed, added between letters
  only, and never after the last. The brand's own `tracking` is not added to it.
  A second word already wider than 60% is set at its own width, centred, and
  never tracked in (Turf Monster's "Monster" is 68% of "Turf"; Alex McRitchie
  2026-10-28 chose this over spreading it to the first word's width).
- **The icon** is as tall as the small word is wide, 0.6W (or the wider word's
  own width), and scaled to that. An icon that tall would overhang the name is
  as wide as the small word instead ([Colorado Commercial Cooling](#colorado-commercial-cooling)).
- **Centring.** The icon and the small word are centred on the big line.
- **One line.** The name is set exactly as the Navbar Logo sets it, with the
  brand's tracking and word gap, and the icon is 60% of its width tall. Turf
  Monster uses it: "Monster" is already 68% as wide as "Turf", so it cannot be
  tracked out under it.
- **Width over height** is 3n / (1.8n + 8) for two lines and 3n / (1.8n + 5) for
  one, where n is the big line's ink width in cap heights. Studio measures
  1.078 with the first word leading and 1.056 with the second; Industries 1.073
  and 1.056; Turf Monster 1.289 (1.285 before the word gap was half a cap).
- **A lettering brand** (Commercial Welding) stacks in two lines: its traced
  letters carry their own advances, so the small word can be tracked.
- **With tagline.** The name is set exactly as the one-line form sets it (both
  words, the word gap, the brand's tracking and lettering). The tagline is
  the small line: Montserrat 500 for every brand (Commercial Welding's own
  tagline lettering is not traced yet), tracked between its characters, a space
  being one, until its ink is exactly 60% of the name's; the icon is as tall as
  the tagline is wide. The three text versions and the tones apply to the name;
  the tagline takes the tone's `quiet` fill (`text` without one), and the
  watermark's one fill. Width over height is 3n / (1.8n + 8), n the name's ink
  width in cap heights: Studio 1.271 homogeneous, Industries 1.327, Commercial
  Welding v1 1.328 (1.287 before it took LLC, and v2's 1.287 now: the closed
  form does not depend on the icon) (`TAGLINE_RATIOS` in
  `test/lib/logos_stacked_logo_test.rb`).
  Turf Monster has no tagline, so it has no tagline form. Colorado Commercial Cooling's tagline is its third line,
  so it has no tagline form either.
- **Three lines** (`three_line`; style `stacked: three_line` with a `tagline` and a `lines:` map). The first word as
  the big line at 3u, then the ending's FIRST word alone, in the second word's fill, then the tagline, in its fill.
  The ending's later words must begin the tagline, so the stack still says the whole name. The sizes are the brand's
  own art's, not the 3-2-1 bands, every one a share of the big line's ink width W:

  | `lines:` key | What |
  |--------------|------|
  | `icon` `{ width, gap }` | the icon's width, and the gap from it to the big line |
  | `second` `{ cap, width, gap, rule }` | the second line's cap height, its tracked ink width, the gap above it; `rule` (optional, as the [ornament's](#the-stacked-ornament)) draws a rule either side, level with its capitals' middle, in its fill |
  | `third` `{ cap, width, gap }` | the tagline's, likewise |

  It is the brand's only form. Match tracks both small lines to W and drops the second line's side rules, which would then fall outside the box; open letter spacing and the rule of three apply
  as in the other forms; hiding the tagline keeps every band. The ruler and the proof use the second line. A bad
  `lines:` (or one without `stacked: three_line`) is refused when the brand loads. Only Colorado Commercial Cooling
  draws it ([below](#colorado-commercial-cooling)).

### The rule of three proportion

Alex McRitchie, 2026-10-14 11:43, from the reel "How to use the rule of three in logo
design": Commercial Welding v2's stacked hood is drawn too big, and he wants a
smaller icon as an option beside the 3-2-1 look (task stacked-rule-of-three).

Every form draws in either **proportion** (`proportion:` on `layout` and
`svg`; `StackedLogo::PROPORTIONS`). `three_two_one` is the default, and draws
exactly what it drew before, to the byte. `rule_of_three` changes only the
icon's size; the lines and the 2u gaps are exactly as above (the big line at
3u, the small line at 1u tracked out to 60% of W). Alex McRitchie, 12:07 the same day,
on the first build's 3u gaps: "space of 2 vertically between".

| Proportion | Icon | Every gap | Height (two lines, tagline) | Height (one line) |
|------------|------|-----------|-----------------------------|-------------------|
| `three_two_one` (default) | as tall as the small line is wide (0.6W, or a wider second word's own width); its width follows its aspect. An icon that would then overhang the name is as WIDE as the small line instead, its height following ([Colorado Commercial Cooling](#colorado-commercial-cooling)) | 2u | 0.6W + 8u (two lines: max(0.6W, the second word's width) + 8u) | 0.6W + 5u |
| `rule_of_three` | W/3 wide, centred; its height `a`·W/3 follows its aspect `a` (h/w) | 2u | `a`·W/3 + 8u | `a`·W/3 + 5u |

- **Three icons span the name.** Three copies of the icon side by side are
  exactly as wide as the big line's ink, so the real icon is the middle one.
- **The icon's height** comes from its own aspect, so a tall icon is taller
  than it is wide, and each tone's icon (Commercial Welding v2's dark Alt
  helmet is the Original's trace) is a third of W wide in its own aspect.
  Commercial Welding v2's helmet drops from about 553 to 348 design units wide
  (two lines, light). The icon's box is its ink ([below](#an-icons-box-is-its-ink)),
  so the third is the hood's own width, edge to edge.
- **Never too wide.** A third of W never overhangs the name, so a landscape
  icon needs no width rule here as it does in 3-2-1.
- **The guide drawing** (`guides: true`) draws two ghost copies of the icon
  either side of the real one (`<g class="guide-third">`, in the ghost group),
  a vertical guide line at each third from the name's left ink edge to its
  right, numbered 1 2 3 above the icons (`data-third`), the ruler of small-line
  copies beside the logo (2, 3, 2, 1, as in 3-2-1), and a line at
  each band boundary. It draws no turned line and no bracket: the icon's
  height is not the small line's width here.
- An unknown proportion is refused: "unknown proportion :golden: expected one
  of three_two_one, rule_of_three".

### Small line and letter spacing

Alex McRitchie, 2026-10-29, on Turf Monster's two lines with guides on: "I want to
add a new setting where the letters on the stack match ... some extra space in the
'Monster' would make it match the 'turf'. ... I actually would like there to be some
extra space with the turf also so the letters aren't touching" (task
stacked-line-width-and-spacing). Two settings, each on `layout` and `svg`, each
with today's drawing as its default (byte-identical):

| Setting | Values | What it does |
|---------|--------|--------------|
| `small_line:` (`StackedLogo::SMALL_LINES`) | `three_two_one` (default), `match` | Match tracks the small line (the second word, or the tagline) out until its ink spans exactly the big line's ink width. |
| `letter_spacing:` (`StackedLogo::LETTER_SPACINGS`) | `as_styled` (default), `open` | Open tracks the big line out by the least amount that leaves every adjacent pair of letters at least `OPEN_GAP` (0.04 cap heights: the tightest pair any brand here draws as styled, A to L of COMMERCIAL in Commercial Welding's lettering) apart, ink box to ink box. A brand already that open draws as styled. |

- **Match never grows the icon.** The 3-2-1 icon stays as tall as the 3-2-1 small
  line is wide; the guide drawing turns that 3-2-1 line on end beside it. The rule
  of three sizes the icon from the name, so Match leaves it alone.
- **Open on Turf Monster:** at -0.025 em the r and f of "Turf" overlap by 0.002
  cap heights; Open moves the word's tracking from -0.036 to +0.007 cap heights.
- The brand page's Stacked tab has a Small line row (not in the one-line form)
  and a Letter spacing row. The kit stores `small_line: "match"` and
  `letter_spacing: "open"` only when chosen; a choice without them reads as 3-2-1
  and As styled.

`Logos::StackedLogo.new` refuses, with `Logos::NavbarLogo::Error`:

- a two-line brand whose second word is wider than its first, or has one
  letter. The message names the brand and says to set `stacked: one_line`.
  Negative tracking is never drawn.
- a `stacked` value other than `two_line` or `one_line`;
- a `tagline` that is not words separated by single spaces, has a character
  the glyph data lacks at weight 500, or is already wider than 60% of the name
  (named by brand; never tracked in);
- a form the brand does not draw: "brand turf: no stacked form :tagline (it
  has no tagline)";
- a keyword `svg` or `layout` does not take, `rule:` above all: "a stacked
  logo takes text, tone, form, proportion, small_line, letter_spacing, guides,
  edits, colouring and icon_colouring, not rule: it has no rule".

In 3-2-1, `guides: true` returns the construction drawing, on the method of the 3-2-1
reel: every measurement is proved with **ghost copies** of the small line (the
second word; the tagline; in the one-line form the whole name), each set
exactly as the logo sets it, tracking and word gap included. The layout keeps
that line once, at a cap of 1 (`line`, `line_width`), and both proofs copy it:

- **The ruler.** Right of the logo, one copy per unit at 1u, edge to edge, from
  the icon's foot to the logo's foot: 2 beside the first gap, 3 beside the big
  line, 2 beside the second gap, 1 beside the small line (the one-line form
  stops after the 3). Each copy is exactly as wide as the real small line (the
  one-line form's, a third of the name). The copies are numbered 1-2, 1-2-3,
  1-2, 1 between the logo and the ruler, so each band can be counted. Until
  task navbar-spacing-and-rotated-guides the copies were untracked, so each was
  narrower than the line it copied.
- **The icon's height.** ONE copy of the small line turned a quarter turn
  (`rotate(-90)`, in `<g class="guide-proof">`), reading from bottom to top, its
  baseline half a unit left of the icon's box (`PROOF_GAP`), its first letter's
  ink on the icon's foot and its last letter's ink on the icon's top. In the
  two-line and tagline forms it is the small line at its own 1u, so its length
  is the icon's height by construction, and the 3-2-1 rule shows. The one-line
  form has no small line, so its copy is the whole name at the size whose width
  is the icon's height (60% of the name, 1.8u). A magenta bracket beside it is
  ticked at the icon's top and foot. It stands on the background, never on the icon,
  so it reads whatever the icon is filled with (review of PR 2042: drawn over the
  icon it vanished, 1.02-1.32:1). Alex McRitchie's item 4a replaced the column of letters
  spelled downwards that stood here before. A vertical line runs through the
  logo's centre, and a 1 marks the icon's top.
- **Lines** only at band boundaries, across the logo and the ruler.

The ghosts are the logo's own text colour (the watermark's fill in a
watermark), at `GHOST_OPACITY` (0.25 on light, 0.22 on dark and watermark),
inside one `<g class="guide-ghosts">`, every one of them on the background. They
measure 1.4:1 to 2.2:1 against the hub card the gallery shows them on (white in
the light theme, #3C3853 in the dark theme and the watermark context), and the
logo's text is more than twice that
(`test/helpers/logos_helper_test.rb`). The lines (1.0 design units) and the
numbers (32, 0.8u: the tracked ruler made Industries' tagline drawing need
1127 px at 28) are in the guide magenta, inside `<g class="guide-lines">`. Both
groups sit outside a watermark's translucent group, and the logo inside the
drawing is the plain logo to the byte. `examples` is not defined on a
Stacked Logo, and the rake task writes Navbar Logos only.

## The brands

| Brand | Icon | Name set in | Leads by | Tagline |
|-------|------|-------------|----------|---------|
| `studio` | traced chest, one layer | Montserrat 800 and 300 | weight | BUILD SMARTER |
| `industries` | kit set square, two layers, drawn flat in Alt; the kit's steel in the Original | Montserrat 700 and 300 | weight | BUILD BETTER |
| `east49` (East 49th Industrial) | `industries`' set square, the same icon data | Montserrat 700 and 300: EAST 49TH (`first_words: 2`), then INDUSTRIAL | weight (EAST 49TH, `kit_text: first`) | BUILD BETTER |
| `turf` | traced head: three solid layers in the Original, its linework alone in Alt and as a watermark | Montserrat 800, tracking -0.025 em | colour | none |
| `welding` (Commercial Welding v1) | traced helmet: two colours on light, one on dark | its own traced lettering: COMMERCIAL WELDING LLC | colour | BUILDING STRONG CONNECTIONS |
| `welding_v2` (Commercial Welding v2) | v1's helmet, centred and with the lens moved down ([below](#commercial-welding-v2)) | v1's lettering: COMMERCIAL WELDING | colour | BUILDING STRONG CONNECTIONS |
| `cooling` (Colorado Commercial Cooling) | a mountain range traced from the client's PNG by measured edges ([below](#colorado-commercial-cooling)) | Montserrat 800: COLORADO COMMERCIAL COOLING (an ending of two words); stacked on three lines | colour (COMMERCIAL COOLING in orange) | COOLING SYSTEMS, the Stacked Logo's third line |

A style's optional `title` is the brand's name in the gallery and in every
logo's accessible label ("Commercial Welding v1"), where the name's own words
would not tell two versions of a brand apart. Without one, the name's words are
put in reading case ("McRitchie Industries").

Four things a style may ask for beyond an icon and two Montserrat weights:

- **Its own lettering** (`lettering: welding`). The name's words are looked
  up whole in `brand_lettering.json` and drawn from the brand's traced letters.
  There is one weight, so the brand must use `highlight: colour`; the fill rule
  is the lettering's own (`evenodd`: a traced letter carries its counters as
  sub-paths). Its word gap is half a cap height like every brand's.
  `highlight: weight`, a `tracking`, or a word the lettering does not hold is
  refused.
- **A lead of several words** (`first_words: 2`, 1 unless given). East 49th
  Industrial's name leads with EAST 49TH, two words set the half cap height
  apart, and ends with INDUSTRIAL (task east-49th-branding-kit). "First word" on
  this page and in the edit panel means the whole lead. At least one word must
  be left for the ending.
- **An ending of several words.** A name is two parts: its first word and its
  ending, everything after it, which may be several words. The ending is one
  word to the logo (one colour and one weight, the half-cap gap only before it,
  the small line of the two-line Stacked Logo). Inside it, each pair of words is
  set apart by the brand's space, ink to ink, in cap heights. In Montserrat that
  is the half cap height (`GAP_CAPS`) that parts the first word from the
  ending, so the name is evenly spaced: COLORADO COMMERCIAL COOLING is
  COLORADO, then the ending COMMERCIAL COOLING (task cooling-brand-kit; until
  then a Montserrat name was refused unless it was exactly two words). In a
  brand's own lettering it is the lettering's `spaces`: `COMMERCIAL WELDING
  LLC` is COMMERCIAL, then WELDING LLC set `spaces["WELDING LLC"]` apart (the
  kit's space, 0.4305, 39.61 px at the PNG's 92 px cap height). Tracked out (the two-line Stacked Logo's small
  line), that word gap takes the tracking twice on top of the kit's gap, so it
  stays plainly wider than the letter gaps: WELDING LLC, never WELDINGLLC. A
  traced pair with no space in the data is refused.
- **Tracking** (`tracking: -0.025`), above. Montserrat brands only.
- **An icon per tone** (`icon_key:` inside a tone). Commercial Welding's dark
  tone draws `welding_original` (v2: `welding_v2_original`), the Original's
  trace in the kit's colours: blue half, opaque white half, orange spark,
  because the Alt helmet's white half is transparent and the client's helmet
  keeps its blue half on a dark page too (Alex McRitchie 2026-10-28: "Lets add
  the blue to both"; until then it drew the single-colour `welding_mono`, which
  is now the watermark's alone). A tone that names none draws the brand's `icon`.
- **A kit's default text version** (`kit_text:`, optional): the text version
  (`homogeneous`, `first` or `second`) the brand's kit draws until a choice is
  saved, in place of `BrandKit::DEFAULTS`. Commercial Welding v1 is
  `homogeneous`, the whole name in Welding Blue as the client's own logo sets
  it (`Logos (1).zip`, `commercial-welding-logo-full.jpg`, 2026-10-28, byte for
  byte the kit traced here; its tagline is Spark Orange, the tones' `quiet`).
  The tone's icon sets that tone's geometry, so `layout` takes `tone:` too.

A style's optional `note` is the line its brand page shows about where the art
came from.

### Commercial Welding v2

Alex McRitchie's item 5 (task welding-llc-and-v2-helmet): a second Commercial Welding
brand to compare his tweaks with the original, listed in the row after v1. Its
helmet (`welding_v2`; `welding_v2_original` on dark, and `welding_v2_mono` as the watermark) is
derived from v1's traced helmet by `Logos::WeldingV2`
(`lib/logos/welding_v2.rb`); `bin/rails logos:welding_v2` writes it to
`lib/logos/data/brand_icons_welding_v2.json`, and a test fails if the file is
not exactly what the derivation writes. The steps, on each tone's own trace:

1. **Find the parts.** The outer helmet is the widest sub-path of any layer.
   The HALVES layer holds the white half (the taller) and the window (the
   other): on the Alt helmets it is the `primary` layer, the two as holes in
   it beside the outer helmet; on the Original it is the `white` layer, the
   two as opaque shapes over the blue silhouette (`blue`, the outer helmet).
   The orange spark is the `accent` layer; on the single-colour helmet it is
   cut into the window's own contour.
2. **Its box is its ink.** Until task stacked-rule-of-three the box was
   widened (426 to 443.75) so the midline, where the helmet's two halves meet,
   was the box's centre; that left about 17 units of empty box on one side,
   and the hood looked off-centre in its box (Alex McRitchie 2026-10-14 12:07: "there's
   some extra space on the right side"). That step is gone: each helmet keeps
   v1's trimmed ink box ([An icon's box is its ink](#an-icons-box-is-its-ink)),
   425.06 x 481 in colour, 425.54 x 482.74 single-colour, and a v1 source that
   carries its trim's translate is read in its box.
3. **Move the lens.** In the rule of 3 the icon is three rows of the ink box,
   about 160 units each. The window is 145.8 tall, shorter than a row, so it
   cannot sit on both row lines; it is centred on the middle row instead: down
   23.42 (23.49 single-colour), leaving about 7 units of the row above and
   below it. The spark moves with it. The blue frame around the window is the notch
   the white half's contour makes around it; that contour's on-curve points
   within 40 units of the window (the band is 16 to 20 thick) move down with
   it, each curve's control points following their own end, so the band keeps
   its width and the rest of the white half stays put.
4. **Clear the lens** (task kit-export-and-clear-lens; Alex McRitchie 2026-10-12: "remove
   the white of the lens so I can see it clear"). The window is always written
   as a hole in the outer helmet's layer (even-odd), so the page shows through
   it. The Alt helmets already held it so; the Original's trace drew it as an
   opaque white shape in its `white` layer, so there it moves into the blue
   silhouette (`WeldingV2#clear_lens`). The white right half stays opaque (it
   holds the helmet on a dark page); the frame, the spark and the outer edge do
   not change. v1's Original keeps its white window. The parser reads the
   cleared helmet back the same way (the window may be the outer layer's
   second sub-path), so the derivation's measures still hold on v2's data.

**v2's Original** (`welding_v2_original`) is the same derivation run on v1's
Original (`welding_original`), in its own box: the trace is at about twice
the scale (975 tall), so the measures above (2, 20 and 40 units) are taken at
its scale (`WeldingV2#scaled`; v1's own numbers are unchanged). Its box is its
ink, 857.98 x 973.84 (it was widened to 892.30 before), its lens down 47.44,
and its window cut clear (step 4): its `blue` layer is the silhouette with the
window as a hole, its `white` layer the white half alone. Only welding_v2's
Original pin moved for it (`test/lib/logos_brand_pins_test.rb`).

**The even rim** (task welding-helmet-even-rim, Alex McRitchie 2026-11-25). The
trace tapered the blue rim round the white half from about 34 units on the right
side (Original scale) to about 12 at the midline. v1's three helmets were
redrawn once, and v2 re-derived from them: the outline's top and bottom peaks
moved onto the blue/white line (a horizontal warp, sides and width fixed); the
white half's edge is the outline, ears trimmed, inset by the right side's width
(34.70 Original, 16.26 Alt, 17.07 mono), cut at the midline and round the lens
frame; the right ear keeps the trace's white ear. The redraw is in the data, not
a rake step. `test/lib/logos_welding_rim_test.rb` holds it on all six helmets.

**v2 in thirds** (same task). v2's lens frame is the rule of 3's middle row: its
outer edges are the row lines, so the white above it, the frame with the lens,
and the white below it are one row each. The lens, frame and spark scale
together about the midline (0.8822 Alt, 0.8823 Original, 0.8859 mono). This
replaces step 2's "lens centred on the middle row"; `Logos::WeldingV2#place`
does it, and `test/lib/logos_welding_v2_test.rb` measures it.

`test/lib/logos_welding_v2_test.rb` measures each step again on the shipped
data, for all three helmets: the helmet flush with its box on every side, the lens's
shape unchanged and centred on the middle row, the spark and frame moved with
it and nothing else moved down. Its logos are v1's in every other respect
(palette, tagline, lettering, tones), with the name COMMERCIAL WELDING.

### Colorado Commercial Cooling

Task cooling-brand-kit (Alex McRitchie, 2026-12-03: "a branding kit cleanup for CCC"). The app
`colorado-commercial-cooling` drew its navbar logo as a raster PNG with its navy ground baked in. Its source,
`colorado-commercial-cooling-systems-logo.png` (1248 x 760, opaque navy), stacks a mountain range, COLORADO in a wide
heavy white sans, COMMERCIAL in spaced orange capitals between two orange rules, COOLING SYSTEMS in spaced white
capitals, and a blue rule with a blue snowflake.

**The icon** is traced by `script/trace_cooling_icon.rb`, by hand, never in CI (there is no potrace here; nothing
was installed). The mountains are flat colour on flat navy, so the script measures them:

1. ImageMagick writes the PNG's pixels as raw RGBA; the range is every pixel above row 300, where COLORADO starts.
2. Each pixel is unmixed by least squares into its share of the PNG's three colours, navy `#011733`, white and blue
   `#0477BE` (medians sampled from the PNG), so an anti-aliased edge pixel says how far the edge crosses it. That
   gives two coverage fields: white, and not-navy (the whole range).
3. Each field's half-coverage contour is traced by marching squares, each crossing interpolated on its cell edge, so
   an edge sits where the blend is half and half.
4. The range is straight-edged, so each contour is straightened by Douglas-Peucker at 0.75 px; a speck under 6 px²
   is dropped. Absolute `M`/`L`/`Z` paths, even-odd (the navy between the ridges is a hole), boxed to their ink.

`cooling_original` is the two layers, `blue` (the whole range) under `white` (the ridges and snow faces); `cooling`
is the whole range as one layer, which Alt and the watermark draw. 658.45 x 224.38 units, 116 + 95 points.

**The name.** Alex McRitchie, 2026-12-03, on the first build (COLORADO over COMMERCIAL, with COOLING SYSTEMS only in
the tagline form): "this doesn't have the 'cooling systems'. Lets try 'Colorado' line 1 and on line 2 'Commercial
Cooling'". So the name is COLORADO COMMERCIAL COOLING: COLORADO is the first word and COMMERCIAL COOLING the ending, an
ending of two Montserrat words ([above](#the-brands)). The brand leads by colour, the ending in Signal Orange
`#F56809`, and its kit draws the ending leading (`kit_text: second`) until a choice is saved. The Navbar Logo reads
COLORADO COMMERCIAL COOLING on one line, its three words evenly spaced. Every word is Montserrat 800: the source's
COMMERCIAL is a lighter spaced face, which the colour highlight cannot set (it draws both parts heavy).

**Three lines.** Then: "for the CCC lets try to make the stack with three plus the lower half snowflake". The Stacked
Logo is the source's three lines in the [three-line form](#the-stacked-logo): COLORADO; COMMERCIAL alone, in orange
between two orange rules; and the tagline COOLING SYSTEMS, which carries the name's last word, in the text's white or
navy (Montserrat 500, the tagline weight). The Navbar Logo did not change: the third line is the tagline, so the name
stays COLORADO COMMERCIAL COOLING. Every size is measured on the PNG as a share of COLORADO's 1116 px of ink: the
range 656 px wide (0.588), 41 px above COLORADO (0.0367); COMMERCIAL's capitals 47 px (0.0421), 709 px wide
(0.6353), 42 px under COLORADO (0.0376), its rules 157 px long (0.1407), 6 px thick (0.0054), 32 px off (0.0287);
COOLING SYSTEMS' capitals 36 px (0.0323), 817 px wide (0.7321), 38 px under COMMERCIAL (0.034). COLORADO itself stays
3u in Montserrat 800, a little taller against its width than the source's wider face. The source's gaps are about half
the 3-2-1's 2u, which is why the form takes its sizes from the art. It replaced the two-line form, whose 3-2-1 for a
landscape icon (below) the library keeps.

**The 3-2-1 for a landscape icon.** The range is about three times as wide as it is tall: as tall as the small line
is wide, it would overhang COLORADO, which the library refused as "too wide to stack". So 3-2-1 now sizes such an
icon by its WIDTH: as wide as the small line (60% of the big line, or a wider small line's own width), its height
from its aspect (`Layout#icon_side` is `:width`, else `:height`). Here the small line, COMMERCIAL COOLING, sets the
range's width (when the brand stacked on two lines). The source's range is 0.59 of COLORADO's width. The guide drawing proves it with the same small line laid flat above the icon, under a bracket
ticked at the icon's two edges, and the 1 above the bracket. No brand drew such an icon before, so no other drawing
moved (`test/lib/logos_brand_pins_test.rb`).

**The snowflake.** Alex McRitchie, 2026-12-03: "your missing the snow flake detail", then "to save space cut out the
top of the snow flake". The source's bottom detail, a Glacier Blue snowflake under the wordmark with a thin blue rule
each side, is the brand's [stacked ornament](#the-stacked-ornament). As in the client's navbar logo, only the flake's
lower half shows: it is cut along a level line through its centre, and its flat top and the two rules form one level
line. The source's flake is a blurry, lopsided AI raster, so it is DRAWN, not traced: `script/draw_cooling_snowflake.rb`
draws six symmetric arms (one pointing down, as the source's stem does), each a bar with two pairs of V branches, round
a small open hexagon, then keeps the half below the centre (`rule_y` 0: the rules run along the cut). Filled polygons
only, no strokes, symmetric left to right. The sizes are measured on the PNG, as shares of COLORADO's 1116 px of ink:
the flake 143 px wide (0.128), each rule 310 px long (0.2778) and 5 px thick (0.0045), 27 px from the flake (0.0242).
The cut sits 42 px under COOLING SYSTEMS (0.0376), as in the source. Glacier Blue in the Original; the range's own
colour in Alt. Stacked Logo only. The three-line Stacked Logo is 1056.23 x 639.74 units: 13.3% shorter than the
two-line one with the whole flake (737.77), 3.5% shorter than with the half flake (662.75).

## Pure vector

A logo is `<svg>`, `<g>` and `<path>` only: no live text, no picture, no font,
no external reference. Its viewBox is its own box, `0 0 <width> 300`.

`guides: true` returns a separate construction drawing: the row edges, the
icon's right edge, the name's left ink edge, the row numbers, and ghost copies
of the name one row tall in every row, as the rule-of-thirds reel draws them.
Rule of 3: a copy above and below the real name make three. Rule of 4: four
copies, two of them behind the two-row name. Rule of 6: six copies, four of them
behind the four-row name. Above the drawing, a bracket labelled ½ spans each of
the two equal gaps (after the icon, between the words), so the reader sees they
match. The ghosts are the logo's text colour, faint, in `<g class="guide-ghosts">`
BEHIND the logo; the lines (1.0) and numbers (30; 40 on the rule of 6, whose
drawing is the widest, so it still fits the 1028 px frame at 9 px labels) are in
`<g class="guide-lines">`. That drawing does use
`<line>` and `<text>`, so it is for looking at, never for shipping. The
combined pins cover logos WITHOUT guides (SHA-256 tests in
`test/lib/logos_navbar_logo_test.rb` and `test/lib/logos_stacked_logo_test.rb`);
`test/lib/logos_brand_pins_test.rb` pins each brand on its own, over everything
it draws, guides and icons included, so a change by design to one brand shows
which brand moved and that no other did.

## The rake task

```bash
bin/rails 'logos:navbar[industries]'            # writes tmp/logos/industries/*.svg, prints each path
bin/rails 'logos:navbar[studio,/some/dir]'      # or into a directory you name
```

It writes 36 files per brand, named
`<brand>-rule<3|4|6>-<homogeneous|first|second>-<light|dark>[-guides].svg`.

## The gallery

The gallery was at `/logos` until 2026-12-31 (task east-49th-branding-kit). An old
link redirects to the same path under `/branding_kits`, query kept. The route
helpers, controllers and files keep their `logos` names.

An admin gallery (`LogosController`) shows the library's output. Its one store
is each brand's **kit record** ([below](#the-kit-record)): the Navbar and
Stacked Logo the brand uses, and its original artwork. It is linked from the
admin sidebar as **Branding Kits**; the page's own heading still says Logos.

| Route | Shows |
|-------|-------|
| `/branding_kits` | One row per brand in `config/logo_brands.yml`. Its **Logos** cell is one tight cluster (`logos/_cluster`): the **Stacked** Logo as a square on the left, the **Navbar** Logo beside it (each the brand's saved kit choice, its badge marked **Saved**, else its default: the Stacked Logo in its own form with the first word leading, the Navbar Logo on the rule of 4 with the second word leading), and the **Icon** as a small square under the Navbar Logo (with a saved kit icon all three draw it; without one each draws exactly what its brand page draws, so a saved choice keeps the icon it was saved with), each a tile with a badge naming its type and linking to its tab of the brand page. The brand cell says when its kit was saved, and under that holds the row's **Download Navbar**, **Download Stacked** and **Download Icon**, each the logo as shown ([below](#the-tables-downloads)). The header's **Download** control (PNG, SVG or JPEG; PNG unless `?download_format=` asks) sets every row's links. From the `xl` breakpoint the cluster never wraps: a Navbar Logo wider than the column's right side (Colorado Commercial Cooling's) scales down in its tile instead of dropping under the square. Then its **Typeface** hierarchy and its **Colours** (below). |
| `/branding_kits/compare` | **Two brands' kits side by side** ([below](#comparing-two-kits)): `?left=` and `?right=` (Commercial Welding v1 and v2 unless asked), `?type=`, and the shared `?rule=`, `?form=`, `?colouring=`, `?context=` and `?grid=1`. |
| `/branding_kits/:brand` | The brand's page, **tabbed by logo type**: `?type=icon`, `navbar` (the default) or `stacked`. Each tab shows ONE logo beside the edit panel, then the **Download card** ([below](#the-download-card)) beside the controls: PNG or SVG at six standard sizes or a custom Width × Height, any tone (Copy SVG is on `/branding_kits/compare` only). Under them: **Kit choice** (on the Icon tab, the kit icon), the **Kit** and **Kit originals** cards, then the brand's **Colours** and **Typefaces**, its **Spectrum** and its **Type Scale**. |
| `/branding_kits/:brand/icon` | The icon as `image/svg+xml`. Params: `tone`, `colouring` (`original`, `alt`), `icon_colour`. Named `<brand>-icon-<tone>[-original].svg`. |
| `/branding_kits/:brand/navbar` | One Navbar Logo. Params: `rule` (`3`, `4`, `6`), `text` (`homogeneous`, `first`, `second`), `tone` (`light`, `dark`, `watermark`), `guides` (`0`, `1`). Named `<brand>-navbar-rule<3|4|6>-<text>-<tone>[-guides].svg`. |
| `/branding_kits/:brand/stacked` | One Stacked Logo. Params: `form` (`two_line`, `one_line`, `tagline`: only those the brand draws; absent is its own), `proportion` (`three_two_one`, the default, or `rule_of_three`), `small_line` (`three_two_one`, the default, or `match`), `letter_spacing` (`as_styled`, the default, or `open`), `text`, `tone`, `guides`. Named `<brand>-stacked-<two-line|one-line|tagline>[-rule-of-three][-match][-open]-<text>-<tone>[-guides].svg`. |

On the three SVG routes a param the type does not take is not read, and
`download=1` sends the file as an attachment. The type is the route's own: a
`?type=` in the query string cannot change it.

**The kit is the default** (task kit-export-and-clear-lens). Asked with no
CHOICE param (only `tone` and `download`), a brand with a saved kit (an Icon,
Navbar or Stacked choice) answers with its kit's logo of that type in that
tone, exactly as the Kit card and the [kit export](#the-kit-export) draw it
(`BrandKit#variant`: the saved choice with the kit icon, or the brand's default
for a type nothing is saved for). Any choice param (`rule`, `form`, `text`,
`colouring`, `icon_colouring`, `guides` or an edit param;
`LogosController::KIT_OVERRIDES`) means the caller says what it wants, and an
absent one then takes the library's default (so `/navbar?rule=4` is the rule
of 4, homogeneous, Alt). A brand with nothing saved, or a kit its data can no
longer draw, answers byte for byte as before (`/navbar` alone is the rule of 3).
The `X-Logo-Source` header says which: `kit` or `params`. Because of this the
gallery's own icon URLs always name their colouring, Alt included
(`Logos::Variant#params`), so a gallery picture is never read as the kit.

### Colours and typefaces

A brand's kit as the gallery shows it is data in `config/logo_brands.yml`, read
and checked by `Logos::BrandKit` (`lib/logos/brand_kit.rb`):

- **`palette:`** is the brand's one ordered list of named colours, `{ name, hex }`.
  There is no split by light, dark or watermark: those are the logos' fills
  (`tones`, `watermark`), which stay per tone because a dark-text logo still
  needs a light-text version on a dark page. Each colour shows as a swatch with
  its name and hex; a click copies the hex (`logos/_palette`, `data-copy-hex`). In the /branding_kits table the swatches are
  small, four to a column, the columns running sideways in a strip that scrolls inside its cell, so a brand with
  any number of colours keeps its row's height. Studio has five
  (Ink, Violet, Deep Violet, Violet Mist, White), Industries the marketing kit's
  eight, Turf Monster seven and Commercial Welding four.
- **`alt_palette:`** is optional: the brand's alt colours, for organizing things
  (charts, calendars, folders, labels), `{ name, hex, use }`, where `use` is
  `accent`, `status` or `neutral`. They show on the brand page in their own
  card, grouped by use (`logos/_alt_palette`), in the kit zip's README and in the
  marketing kit's Brand Guide (`MarketingKit::Spec#alt_groups`). They
  are never in the logo: the edit panel, the spectrum and the motion accent read
  `palette:` only, and an alt colour that repeats a palette hex is refused.
  Commercial Welding (v1 and v2) is the first brand with them. To give another
  brand its own: start from its core colours, add hues the core lacks, put the
  accents in an order where neighbours are easy to tell apart (check normal and
  colour-blind vision), get Alex McRitchie's yes, then add the list to
  `config/logo_brands.yml`.
- **`typefaces:`** is the brand's typeface hierarchy, most prominent first, at
  most four levels of `{ role, family, weight }`. `family` must be a face the
  hub serves (Montserrat, which studio-engine vendors as a variable font), and
  `weight` 100 to 900 in hundreds; the level is named by both ("Montserrat
  ExtraBold"). A level set in the brand's own traced lettering (Commercial
  Welding's Display) has no family and no weight, only a `label`. Each level
  shows its name in its own face at a size that steps down with the level
  (`LogosHelper::LOGO_TYPEFACE_SIZES`), under its role; a traced level shows a
  small picture of the brand's name in its lettering instead (`logos/_typefaces`).
  The /branding_kits table lists every level under its role, each named by its family only, one line at one size, no
  weight; a traced face reads "Traced lettering", with no picture.

A palette colour's hex passes the library's own `#hex` guard, and every name
and role must be plain words; anything else raises `Logos::NavbarLogo::Error`
when the kit is loaded.

### Spectrum

Under the kit, the brand page (`/branding_kits/:brand` only, not the index or compare)
shows every palette colour as a **spectrum**: an eleven-step ramp, 50 (lightest)
to 950 (darkest), built by `Logos::Spectrum` (`lib/logos/spectrum.rb`) and drawn
by `logos/_spectrum`. Nothing is stored; the ramps are worked out from
`palette:` on every request, so a new brand or a changed hex gets its spectrum
at once.

- The ramp is built in OKLCH. Lightness follows one fixed curve
  (`Spectrum::LIGHTNESS`); the hue stays the colour's own; chroma tapers toward
  either end.
- The brand's hex sits **unchanged** on the step nearest its own lightness,
  marked Brand: Commercial Welding's Welding Blue lands on 700, Spark Orange on
  500, Ember on 400.
- A colour with almost no chroma (white, black, a grey) is a **neutral**: it
  holds one faint chroma at every step. A grey keeps its own slight hue; white
  or black borrows the hue of the brand's **lead colour**, the first colour in
  `palette:` order that has one. Palette order therefore decides which way a
  brand's whites and blacks lean.
- Each step is a copy button like a palette swatch (`data-copy-hex`). It shows
  its step, its hex, and the WCAG contrast of whichever of white or black text
  reads better on it, graded AA (4.5:1) or AA Large (3:1).
- **Copy CSS tokens** copies every step as a custom property,
  `--<brand>-<colour>-<step>` (`--welding-v2-welding-blue-700: #2D5E8E;`).

### Type Scale

Under the spectrum, the brand page shows its **type scale**: every text role as
a multiple of one body size, built by `Logos::TypeScale`
(`lib/logos/type_scale.rb`) and drawn by `logos/_type_scale`. It follows the
font-sizing reel Alex McRitchie sent on 2026-10-28
(instagram.com/reel/DeovSkExOpE). Nothing is stored.

| Role | Multiple | Social post, 1080 wide (24 px base) | Web: public pages (16 px base) | Admin & ops (14 px base) |
|---|---|---|---|---|
| Title | 6x | 144 px | 96 px | 84 px |
| Heading | 3x | 72 px | 48 px | 42 px |
| Subhead | 1.5x | 36 px | 24 px | 21 px |
| Body | 1x | 24 px | 16 px | 14 px |
| Fine print | 3/4x | 18 px | 12 px | 10.5 px |

- The multiples belong to the kit; the base belongs to the surface. 24 px is
  the reel's minimum body size on a 1080-wide post, so a social post never
  sets text below 18 px. An app's public pages use 16 px and its admin and ops
  pages 14 px (Alex McRitchie's option B, 2026-10-28).
- **It is the standard for every app.** studio-engine draws the same roles as
  `type-title` to `type-fine`, on `Studio.type_base`, with `type-dense` for the
  admin base (engine README "Type scale"). The card's **App settings** are the
  four `Studio.type_*` lines an app's `config/initializers/studio.rb` takes;
  `kit.json` carries the same values as `type_scale` (`BrandKitInstall`), the
  kit.zip README lists them, `logos:install` prints them, and the
  [brand-kit-rollout](../agents/agents/alex/sops/brand-kit-rollout.md) SOP sets
  them in each app (step 4a).
- **The hub draws it everywhere** (task `hub-adopts-type-scale`):
  `app/assets/tailwind/type_scale.css` folds every Tailwind `text-*` size onto
  the five steps (`text-3xs`..`text-xs` fine print, `text-sm`/`text-base` body,
  `text-lg`..`text-2xl` subhead, `text-3xl`/`text-4xl` heading, `text-5xl` and
  up title), so no view spells a size of its own and none sets a pixel size.
  The layout puts `type-dense` on `<body>` of every admin-only page (anything
  `AdminWall` walls for everyone else), and `config/initializers/studio.rb`
  reads the four settings from `public/brand/kit.json`, so a reinstalled kit
  moves the app with no edit.
- The title and heading are set in the brand's first typeface level that has a
  font; subhead, body and fine print in its **Text** level, else its last level
  with a font. Commercial Welding's display level is traced lettering, so every
  role there is Montserrat Medium. A brand with no font at all takes
  Montserrat Regular. The weights the app settings carry are the title's face
  and the body's.
- **Copy CSS tokens** copies the scale as custom properties,
  `--<brand>-text-<role>` for the web, `--<brand>-social-text-<role>` and
  `--<brand>-dense-text-<role>` (`--welding-v2-dense-text-fine-print: 10.5px;`),
  with the brand slugged as the spectrum slugs it.

### Context is the hub theme

There are **no plates**: every logo on `/branding_kits` and `/branding_kits/:brand` sits on the
page's own background. The **Context** control (`logos/_context_form`, its
behaviour in `app/javascript/logo_gallery.js`) drives the hub's own theme, the
engine's one theme state, which the moon icon also uses (`$store.theme.set()`, which
sets the root's `dark` class, the store and `localStorage` `theme` together, under
the engine's crossfade):

- **Light** and **Dark** set the hub theme. Both pages render each logo's light
  and dark versions and CSS on `html.dark` shows the one that matches
  (`LogosHelper#logo_themed_images`), so a change needs no request and the
  first paint already shows the right logos.
- **Watermark** sets the theme to dark and loads the page with
  `?context=watermark`, which shows the watermark logos. Choosing Light or Dark
  there, or turning the theme light with the moon icon, loads the page without it.
- **On load with no context param** the page leaves the theme as it is and shows
  that theme's logos; the control reads the theme and follows it if it changes.
  An explicit `?context=light`, `dark` or `watermark` is in that theme from the
  first paint: the page sets `content_for :html_theme`, the hub layout renders it
  on `<html>` (`data-theme-context`, and `class="dark"` for dark), and
  `app/javascript/theme_context.js`, a classic script in the head after the
  engine's pre-paint script, stores the theme (localStorage `theme`) and settles
  the class before anything paints. A Turbo visit is synced by `logo_gallery.js`
  (`data-logo-theme`). Only `watermark` is carried in the page's links; light and
  dark are the hub's, which every page keeps.
- Downloads, and Compare's Copy SVG, give the version shown: each logo has a pair per tone,
  and the theme shows the matching pair. **Copy SVG** (on `/branding_kits/compare`; the brand page has none) carries only its logo's URL
  (`data-copy-svg`, the Download's without `download=1`) and fetches the SVG on
  click (`logo_gallery.js`), so the page carries no SVG of its own (`/branding_kits/turf`
  went from about 1.5 MB to about 0.26 MB). The clipboard write starts inside the
  click with a promise of the text (`ClipboardItem`), as Safari requires, and falls
  back to fetch-then-`writeText`; the button says Copied or Copy failed.

### The Colouring control

Beside Context on `/branding_kits` and on a brand page, **Colouring: Original | Alt**
(`logos/_colouring_control`, plain links) switches every logo on the page, its
downloads and its copies. A brand page opens on the brand's Original where it
has one (or its saved kit choice's colouring); the table shows each brand's
Original where it has one (a saved choice in its own colouring) unless
`?colouring=alt` asks for Alt. The page's `?colouring=` is kept across every
other control, the breadcrumb and the brand links, and even on Studio's pages,
so it comes back on the next brand. The Context notes say what each colouring
is, and that a watermark has none.

### The brand page's tabs and controls

| Tab | Shows | Its own controls |
|-----|-------|------------------|
| Icon | the icon, once | none |
| Navbar Logo | one logo on one rule, and one sentence stating that rule | **Rule** (`?rule=3`, `4` or `6`; the page shows the rule of 4 unless asked), **Words** and **Show guides** |
| Stacked Logo | one logo in one form and proportion, and a short paragraph stating the proportion's method and that form | **Form** (`?form=`: "Two lines" or "One line", the brand's own and the default, and "With tagline" (`tagline`) where the brand has one; a brand without one says so in one line), **Proportion** (`?proportion=`: "3-2-1" or "Rule of three"; the kit's saved one is the default, else 3-2-1), **Words** and **Show guides** |
| Motion | the kit's Navbar or Stacked Logo played in a motion preset ([The Motion tab](#the-motion-tab)) | **Preset**, **Logo** (Navbar or Stacked), Play / Pause, a scrubber, Replay and **Speed** |

**One logo, not three** (task logo-download-card, Alex McRitchie 2026-10-14: the three text versions add little now the
edit panel sets each word's colour and weight). The Navbar and Stacked tabs draw the tab's one logo in one text
version. **Words** (`?text=homogeneous`, `first` or `second`) picks it; the default is the kit's saved text
version, else the brand's (`BrandKit::DEFAULTS`). It stays a control because the edit panel's "As styled" colour
and weight read from it. `?text=` is the tab's own: a link to another tab drops it, so that tab opens on its own
kit's. **Save as default** and the **Kit choice** card save the Words pick (the card's own Text select is gone).

**Layout: a header, then the page in quarters** (task brand-page-split-layout, Alex McRitchie 2026-10-27). The
header holds the breadcrumb (the brand's name, the page heading, at crumb size), the type tabs, and Context at the far
right, with the kit's save line under it. Under it, on every tab, the logo sits beside the edit panel, the two one
height; then the Download card beside the controls card (one line per control, its name on the left and its options on
the right: Colouring, the tab's Rule or Form and Proportion, Words, Guidelines (Show or Hide); then Save as default, the
kit-default line, Compare and Edit parts). The page carries no words about the logo, and the edit panel no intro: the
method, guides and context sentences, the brand's note and the panel's paragraph were dropped. With guidelines shown,
the drawing takes the top row and the edit panel is put away (and Edit parts with it); the panel stays in the row
invisible, inert and hidden from assistive tech, so the row keeps its height and Show and Hide never move the page.
A drawing is drawn up to 280 px tall (`LOGO_GUIDE_HEIGHTS`), or taller where its labels would otherwise fall below 9 px:
the tagline form takes up to about 467 px (`logo_height`). The Icon tab has no guide drawing. On a phone everything is
one column.

**The Download card**: Format and Tone side by side, each centred in its half, PNG first and chosen, the tones Dark
first. Size, centred, is six standard sizes per type (`Logos::PngSizes::STANDARD`: the icon's 32, 64, 180, 256, 512
and 1024; the Navbar and Stacked Logos' 200 to 4800 wide), each named by its long side, and Custom. Width × Height,
centred, always shows the PNG's size: a standard size fills it, and typing a side picks Custom. **Keep aspect ratio**
sits beside it and is live only on Custom: on, the side last typed sets the other; off, both are free, the logo is
fitted inside that canvas, centred, and a dotted outline on the page's logo shows the canvas (`app/javascript/
logo_download.js`, `customSize` and `outlineRect`). There is no 1:1 square toggle: Custom N × N without Keep aspect
ratio pads the icon to a square. A PNG is transparent (the card has no Background). One full-width Download button
gives the file; the brand page has no Copy SVG (Compare keeps its own).

- The tabs are links in a `nav` (`aria-label="Logo type"`); the current one
  carries `aria-current="page"`. The Rule control is a `role="group"` of three
  links; the current one carries `aria-current="true"`. All are `.btn` links.
  They, and Download (and Compare's Copy SVG), have a focus ring fixed per hub theme,
  because the engine's own ring (`--color-cta` at 70%) is too faint on the
  light theme's white card. A chosen control carries a transparent border, so
  it is the same size as the others.
- The **Context** control is on every tab and on the index ([above](#context-is-the-hub-theme)).
  It is a GET form; its **Apply** button is inside a `<noscript>`, so it shows
  only with JavaScript off.
- **Every control keeps every other control's setting.** `type`, `context`,
  `rule`, `form` and `guides` are all read on every tab, and every link and the form
  are built from `LogosHelper#logo_page_params`, which leaves the defaults
  (Navbar Logo, the theme's logos, rule of 4, the brand's own form, guides off) out of the URL. So a rule picked
  on the Navbar tab is still picked after a visit to the Icon tab. The
  **Logos** breadcrumb back to the table keeps the watermark.
- **Guide drawings fit first, and scroll only below a readable size.** With
  guides on, a drawing scales to its frame like any logo, up to a height cap
  (`LogosHelper::LOGO_GUIDE_HEIGHTS`: 132 px for a Navbar Logo, 540 px for a
  Stacked Logo, whose ruler makes it wider). It also has a least width of its own,
  `LogosHelper#logo_guide_min_width`, computed from its viewBox: the width at
  which its labels are 9 px tall (`LOGO_GUIDE_LABEL_PX`). Below that width the
  drawing stops shrinking and its frame scrolls sideways inside itself. The
  widest least width is 993 px (McRitchie Industries, with tagline), under the
  1028 px frame of a 1280 px page, so nothing scrolls there; on a phone every
  drawing does. The exception is Colorado Commercial Cooling, whose landscape
  icon and three-word name make its Navbar Logo's guide drawings wider on every
  rule (1132 px on the rule of 3, 1548 on the 4, 1473 on the 6): they scroll. The page body never scrolls sideways.
- **A guide frame is a tab stop only while it scrolls.** It is served with
  `tabindex="0"` and `data-scroll-tab-stop`; `app/javascript/scroll_tab_stop.js`
  removes the attribute when the drawing fits and restores it when it does
  not, and checks again when the theme swaps the drawing. With JavaScript off
  it stays a tab stop.
- Download gives the logo as shown, in the tone the Download card picks (the
  page's tone first: the watermark in the watermark context).
- Every image's accessible name states its type, its text version (and rule)
  and its context (and a Stacked Logo's form): "McRitchie Industries stacked
  logo, with tagline, first word leads, dark".
- In the watermark context, the Navbar and Stacked tabs of a brand that leads
  by colour say its Words choice makes no difference there.
- The index table is a table from the `xl` breakpoint up, and a stack of
  labelled cells below it; its wrapper scrolls sideways if a row ever outgrows
  it. On a phone the cluster's right column wraps under the Stacked square.
- A brand whose name cannot be stacked keeps its row on the index: its Stacked
  tile reads "Not drawn." and the library's reason. Its own Stacked Logo
  tab answers 422 with the same reason.

- An unknown brand is a 404. Any other param the library or the parser refuses
  (an unknown `type`, `context`, `rule`, `form`, `text`, `tone`, `guides` or
  `download`, a `form` the brand does not draw, or an edit param it refuses)
  is a 422 whose body is the reason in plain text.
- `Logos::Variant` (`lib/logos/variant.rb`) reads the params and gives each logo
  its type, its filename and its accessible name. `Variant.logo(brand, type)`
  builds the library object that draws a type.
- The watermark is shown on the hub's dark card (#3C3853); the default, white
  at 0.6, measures about 5:1 there, and `test/helpers/logos_helper_test.rb`
  holds every brand's watermark to 3:1.
- The logo routes have no `.svg` extension. An extension sets the request format,
  and the admin wall answers a non-HTML format with a bare 401 or 403.
- The Industries icon is drawn flat (two solid layers), without the marketing
  kit's steel gradient and tick marks. Turf Monster's head and Commercial
  Welding's helmet and lettering are auto-traced from pictures. Each brand's
  `note` says so on its page.

### The Motion tab

`/branding_kits/<brand>?type=motion` (task logo-motion-presets; epic logo-motion, phase 1) plays the brand's own kit logo in
one of the motion presets Alex McRitchie picked on Logo Motion Lab II (2026-10-28). The list is
`Logos::MotionPreset` (`lib/logos/motion_preset.rb`); each preset is a builder in
`app/javascript/logo_motion_presets.js`, ported from the Lab's one-brand sketches
(`.agents/epics/logo-motion-ideas/mock-2/films`) to measure the parts at runtime, so none has per-brand code:

| Preset | Idea | What it does |
|--------|------|--------------|
| Pop and slide | I1 | a dot opens into the icon through a circle mask at the frame's centre; the icon slides home and the name emerges from its edge |
| Stack build | I2 | the icon drops in, the name rises out of its baseline, the small line tracks out |
| Match-cut build | I16 | dot, line, flash (the ground cuts to the accent), seam; the icon opens from the seam |
| Shape morph | I22 | a circle morphs into the icon's first layer; the other layers open from it |
| Tracking breath | I23 | the name draws in from a wide spread, the small line breathes out, the icon rises last |
| Dots to mark | I18 | an accent dot splits into six that orbit and merge; the one dot flies into the icon |
| Particle resolve | I8 | the welding Spark resolve in the brand's accent, settling on the icon's first layer's outline |
| Weight flick | I17 | the name rises at weight 300 and flicks to the kit's weights; only where the lettering has weights (not Commercial Welding's traced name) |

**The logo is the kit's.** The tab plays the kit's saved Navbar or Stacked Logo exactly as the Kit card draws it
(`BrandKit#variant`, with the kit's icon), fetched as SVG from its `/navbar` or `/stacked` route in the tone the hub
theme shows, and mounted inline. `app/javascript/logo_motion.js` splits it the Lab's way: the first child that is not
`<defs>` is the icon (each of its paths a layer), a letter drawn at scale 90 or more is the name, the rest the small
line. A preset's "last layer" (a spark, a highlight) is the icon's last path where it has more than one. Particles and
dots use the brand's accent (`Logos::MotionPreset.accent`: the tone's `accent`, else the palette's most saturated
colour). Weight flick also fetches the same logo with both words at weight 300 and morphs each letter to the kit's.

**GSAP** 3.13.0 with MorphSVGPlugin and CustomEase is vendored in `vendor/javascript` and pinned in
`config/importmap.rb` with no preload. They are UMD builds, which assign `window.window`: a TypeError inside an ES
module, so `logo_motion.js` loads each as a classic `<script>` from the URL its pin resolves to, and only on a page
with a Motion tab. The CSP's `script-src 'self'` covers them.

**Controls.** Preset and Logo are links (`?preset=`, `?logo=`; the kit's saved motion, else Pop and slide on the
Stacked Logo). Under the stage: Play / Pause, a scrubber (it pauses and seeks), Replay and Speed (1×, ½×, ¼×). The
motion plays once and holds the finished logo. Under `prefers-reduced-motion` the stage shows the finished logo and Play
runs it once. Until the stage mounts, and with JavaScript off, the frame shows the finished logo as a picture. **Save as
default** stores `{"preset", "logo"}` as the kit's `motion_choice` (`BrandKit#save_motion`, through `PATCH
/branding_kits/<brand>/kit/choice` with `type=motion`), which moves `saved_at`, shows on the kit status line ("motion: Pop and
slide on the Stacked Logo") and rides `kit.json`; **Clear saved motion** takes it away.

### The Download card

Alex McRitchie, 2026-10-14: "some integrations have very specific size requirements and don't accept SVGs". Every tab has
one **Download** card (`logos/_download_card`, `app/javascript/logo_download.js`):

- **Format** | **Tone**, a half each and centred (task brand-page-split-layout): PNG (the default) or SVG; Dark,
  Light or Watermark (every tone, on every page; it starts on the page's). One full-width **Download** button
  follows both. The brand page has no Copy SVG; `/branding_kits/compare` keeps it.
- **Size** (PNG): the type's six standard sizes, `Logos::PngSizes::STANDARD`, each named by its long side (its use
  in the title), then **Custom**. The Icon's are 32, 64, 180 (Apple touch), 256, 512 (the default) and 1024, each
  setting its long side in its **true aspect** (Studio's chest at 512 is 512 × 416); an icon within 1% of square
  (Industries) is N × N. The Navbar and Stacked Logos' are widths 200, 400, 800 (the default), 1200, 2400 and
  4800, the height following; they are never square. The full list (`Logos::PngSizes.presets`) still feeds the
  /branding_kits table.
- **Width × Height**, centred under Size, always shows the PNG's size; typing in it picks Custom. **Keep aspect
  ratio** sits beside it, enabled only for Custom: on, the side last typed sets the other; off, both sides are as
  typed and the logo is fitted, centred, inside that canvas, and a dotted outline on the page's logo shows the
  canvas. There is no 1:1 toggle: Custom N × N with Keep aspect ratio off pads an icon to a square. A side
  rounds to the nearest pixel, halves up, never below 1, in Ruby and JavaScript alike; no side passes 8192.
- **No Background**: the card's PNG is transparent. A JPEG, filled white or black, is the /branding_kits table's.
- **The PNG is drawn in the browser**: the SVG from its own URL, its root sized to the target, loaded as an
  image, drawn on a canvas of exactly the chosen pixels, saved with `toBlob` as the SVG's name plus
  `-<w>x<h>.png`. The logo's words are outlined paths, so no font is needed, and the SVG is same-origin, so
  the canvas is never tainted. No server route and no native dependency.
- Without JavaScript the card is the Tone row and one Download SVG link.
- Every SVG the gallery and the kit export serve is already the icon's true ink box; only this card makes a PNG
  at a chosen size, so a padded square is made here alone (Custom, aspect not kept).

### The table's downloads

Alex McRitchie, 2026-10-27. Each `/branding_kits` row's brand cell has **Download Navbar**, **Download Stacked** and
**Download Icon** (`logos/_index_downloads`), each the logo its tile shows, one link per tone (the one matching the
hub theme shows). The header's **Download** control picks the format for every row: **PNG** (the default), **SVG**
or **JPEG**, kept as `?download_format=` and carried by every gallery link (brand pages and Compare too), so the
table opens on it again.

- Every link's `href` is the logo's SVG download. In SVG, or with JavaScript off, the link does its own work; the
  control is served hidden and `app/javascript/logo_download.js` shows it, since without the script there is no
  PNG to offer.
- PNG and JPEG are drawn in the browser exactly as the Download card draws them: the SVG fetched from its own URL,
  its size read from its `viewBox`, drawn at the type's **default preset** (`Logos::PngSizes.default_size`: 800 px
  wide for the Navbar and Stacked Logos; the icon's long side 512, its true aspect, or 512 × 512 when it is
  square), and saved as the SVG's name plus `-<w>x<h>.png` or `.jpg`.
- A PNG is transparent. A JPEG has no transparency, so it is filled with the tone's solid background
  (`Logos::PngSizes::BACKGROUNDS`: white behind the light logo, black behind the dark one and
  the watermark).
- Each link's accessible name is the server's (`Download: <logo>`, with `, kit choice` for a saved choice), and the
  script puts the format in front of it (`Download PNG, 800 px wide: <logo>, kit choice`), so the saved cue is kept.

Under the brand's name, right of its slug and downloads (stacked below them on a phone), the row has one chip per app the kit feeds, then one for its Google marketing kit
([which apps have the kit](#which-apps-have-the-kit)): the app's emoji or the Google Drive mark, the name (cut to the
chip) and a status mark on the right: a check for **Applied** or **Up to date**, an amber triangle for **Kit
changed**, a hollow ring for **Not applied** or **No Google kit** (`logos/_kit_chips`, `BrandKitStatusHelper`). The
chip's accessible name is its name and status in words; its title adds the dates. An app's chip opens the app's page,
a Google kit's its Drive folder in a new tab; No Google kit opens nothing.

### Editing a logo's parts

Alex McRitchie's item 4b (task logo-part-editor): the rules give the sizes, spacing and
shapes; the operator picks the colours and weights. The Navbar Logo and
Stacked Logo tabs draw ONE **Edit** panel (`logos/_edit_panel`), with the same
rows in the same order on both, in Original and in Alt; **Edit parts** in the
controls row jumps to it (`#edit`), since on a phone it sits below the logo and
the Download card. One row per part:

| Part | Row shows | Colour | Weight | Visible |
|------|-----------|--------|--------|---------|
| Icon | — | yes: the icon's `primary` layer, or its first layer when it has none (Turf Monster's outline); every other layer keeps its styled fill, and the row says which | — | — |
| First word | the brand's first word (McRITCHIE, Turf, COMMERCIAL) | yes, in every text version | 300 to 800; disabled, with a one-line reason, for traced lettering | — |
| Ending | the brand's ending (STUDIO, INDUSTRIES, Monster, WELDING …) | yes, in every text version | as the first word | — |
| Tagline | the tagline (Stacked tab, tagline form only) | yes | 300 to 800 (Montserrat, so traced brands too) | Shown or Hidden |

The rules:

- **A colour is one of the brand's palette hexes** (`palette:` in
  `config/logo_brands.yml`), matched in any case and drawn in the palette's
  spelling. Anything else is refused.
- **A weight is one of `NavbarLogo::EDIT_WEIGHTS`** (300, 400, 500, 600, 700,
  800). A brand set in its own traced lettering has one weight, so its words
  refuse a weight; its tagline, set in Montserrat, takes one.
- **Geometry never moves**, except that a heavier word is wider: the layout
  reflows by the same rules (the gaps stay half a cap height; a stacked icon is
  still 60% of the name's width). A heavier tagline is still tracked out to
  60%, so it is as wide as before. **A hidden tagline** leaves every band where
  it was and is simply not drawn: the logo keeps its box. A weight that
  cannot be drawn in the current rule or form is offered disabled, and a URL
  that asks for one shows the logos as styled with the reason.
- **The logo changes at once**, in every tone, with its downloads and copy. An edited file is named
  `…-custom.svg` and its accessible name ends ", edited".
- **Watermark**: a watermark is one colour by definition, so edits do not apply
  there; the panel says so, and the edits stay in the URL for Light and Dark.
  The Icon tab takes no edits.
- **Contrast**: the operator may pick a colour that disappears on the current
  theme. Under 3:1 against the page's background, the row shows a one-line
  warning, measured again when the hub theme turns.
- **No edits draws exactly what it drew before**, byte for byte (the per-brand
  pins).

The edits live in the URL, one param per setting
(`Logos::Variant::EDIT_PARAMS`): `icon_colour`, `first_colour`, `first_weight`,
`ending_colour`, `ending_weight`, `tagline_colour`, `tagline_weight` and
`tagline_visible=0`. A colour is its hex without the `#`
(`?first_colour=635BB2`). Every other control carries them
(`logo_page_params`); **Reset** drops only them. The SVG endpoints take the
same params, so a download is the logo as shown. A bad value is a 422 naming
it. The panel is a GET form; `app/javascript/logo_editor.js` submits it on a
change, leaves blank fields out of the URL, keeps the scroll, and measures the
contrast; with JavaScript off it has an **Apply** button.

In the library, `NavbarLogo#svg` and `StackedLogo#svg` (and `#layout`) take
`edits:`, a map such as `{ first: { colour: "#635BB2", weight: 600 },
tagline: { visible: false } }`, checked by `#checked_edits`;
`#refusal(edits, rule:)` or `(edits, form:)` says why a set cannot be drawn.

To keep an edited logo as the brand's own, save it as the **kit choice**
([below](#the-kit-record)).

### Comparing two kits

Alex McRitchie, 2026-10-11 23:06: "a new button/drop down for comparing two marketing
kits. That way I can compare the marketing kits for Commercial Welding V1 vs
V2. I also want a grid to be showable." (Task logo-compare-and-original-edits.)

**Compare kits** on `/branding_kits` opens `/branding_kits/compare?left=welding&right=welding_v2`;
**Compare** on a brand page opens that brand on the left and its other version
(`welding` and `welding_v2` are one family: the key less `_vN`), else the next
brand, on the right, on the tab's type (`LogoComparison.partner`).

- **Two dropdowns** pick any two brands (a plain GET form with a **Compare**
  button; **Swap sides** trades them). An unknown brand is a 404, an unknown
  control a plain-text 422.
- **Each side draws its brand's kit default** for the type: its saved choice
  (rule or form, text version, colouring, edits) and the kit's icon, exactly as
  its brand page opens on them, else the brand's style (`LogoComparison`). Above
  it: the brand's name (linking to its tab), its kit status, and a line saying
  "Kit default: …" or "Brand style (no … saved): …".
- **The shared controls** change both sides at once: Context, Colouring, the
  type tabs, and the Rule (Navbar) or Form (Stacked; every form either side
  draws) and Proportion (Stacked; every brand draws both). Each offers **Kit default**, which drops the param so each side goes
  back to its own. A side that cannot take a control (a form its name does not
  draw, an Original for Studio) keeps its own and says so; saved word edits the
  page's rule cannot draw are left out with the reason.
- **One scale.** Each Navbar or Stacked drawing is drawn at a width that is its
  share of the wider drawing's (`LogoComparison#widths`), in frames of equal
  width, feet aligned, so sizes compare directly. Icons share no unit, so each
  fits its frame.
- **Show grid** (`?grid=1`, Navbar and Stacked) swaps both sides for their
  construction guide drawings, the brand pages' Show guides. Every Navbar guide
  drawing is 410 design units tall, so at one scale the two are one height and
  their rows line up; a Stacked pair shares its units and its foot, so the name
  and tagline bands line up and the icons differ above them.
- Side by side from the `md` breakpoint (a subgrid keeps the two drawings on
  one line whatever each heading says); one above the other on a phone.
  Each side has its own **Download** and **Copy SVG**. Admin only.

## The kit record

`BrandKit` (`app/models/brand_kit.rb`, table `brand_kits`; task
brand-kit-record) is what the operator has SAVED for a brand: one row per
brand of `config/logo_brands.yml`, created on its first save (no seed rows).
It is not `Logos::BrandKit`, which reads the palette and typefaces from the
YAML and stores nothing; those stay in the YAML for now.

| Column | Holds |
|--------|-------|
| `brand` | the style key (`studio`, `welding_v2`), unique |
| `icon_choice` | `{"colouring" => "original", "edits" => {}}` or `{"colouring" => "alt", "edits" => {"icon_colour" => "D7602E"}}`: the icon every logo draws ([the atomic unit](#the-icon-is-the-atomic-unit)), or null |
| `navbar_choice` | `{"rule" => 4, "text" => "second", "colouring" => "alt", "edits" => {"first_colour" => "635BB2"}}`, or null for the default |
| `motion_choice` | `{"preset" => "pop_slide", "logo" => "stacked"}`: the motion preset the brand's logo plays and the logo it plays on ([The Motion tab](#the-motion-tab)), or null |
| `stacked_choice` | `{"form" => "tagline", "proportion" => "rule_of_three", "text" => "first", "colouring" => "original", "edits" => {}}`, or null. `proportion` is stored only for the rule of three: absent is 3-2-1, so a choice saved before it reloads unchanged |
| `notes` | the operator's own words on the kit |
| `updated_by` | the admin who changed it last (email) |
| `saved_at` | when an Icon, Navbar or Stacked choice, or the motion choice, was last saved or cleared: the kit's version, which `kit.json` carries. Notes and originals move `updated_at`, never this, and neither does a logo-library or brand-style change that redraws the kit ([Which apps have the kit](#which-apps-have-the-kit)) (task brand-kit-applied-status; backfilled from `updated_at` for kits saved before it) |
| `originals` | Active Storage attachments: the original artwork |

A choice's `colouring` is optional: one saved before colourings has none and
is read as `alt`, what it showed then (no migration). Under a kit icon, a
Navbar or Stacked choice's `colouring` is its words'.

**A choice is the page's own params.** Its `edits` are the edit panel's URL
params (`Logos::Variant::EDIT_PARAMS`), and both saving and drawing read a
choice through `Logos::Variant.parse` and the logo's `#refusal`, so a saved
choice can never hold what the page could not draw. A choice is stored in one
spelling (`BrandKit.choice_of`): a hex in capitals, a weight and a visibility
as strings, and only the edits the type shows (a Navbar Logo drops the
tagline's; a Stacked Logo keeps them only in the tagline form). It is stored in
the flat URL spelling because a jsonb column hands back STRING keys while
`#checked_edits` takes symbols: reading goes through `Logos::Variant.edits`
first. If the brand's data later changes so a saved EDIT cannot be drawn (a
palette colour taken out), loading drops that edit (`BrandKit#stale_edits`),
draws the rest, and the brand page names what was left out; the table and
page never 422 for it, and only a choice being written is checked strictly,
so a stale one never refuses another save. A choice whose rule, form or text
is itself refused is shown as the refusal in its cell and on the Kit card;
save again or clear it.

**The saved choice is the tab's default** (task logo-original-and-alt, item 9;
Alex McRitchie: "The goal of the logo modification is to set the defaults"). A Navbar or
Stacked tab whose type the kit has saved opens on it: its rule or form, its
colouring, its edits, and its text version marked **Kit default**
(`BrandKit#page_defaults`, read by `LogoBrandPage`). URL params override it one
by one for exploring; the edits override as one set (any edit param replaces
the saved edits). Under the controls the tab says **Showing the kit default**,
or **Changed from the kit default · Back to kit default** (the bare tab), or,
with nothing saved, that it shows the brand's style. Links leave out a rule,
form or edits equal to the page's default, so each tab reads its own saved
choice. The Edit panel's **Reset** goes back to the kit default's edits, and to
the brand's style only when none is saved; **Clear saved choice** goes all the
way back.

**Saving.** On the Icon, Navbar and Stacked tabs, **Save as default** in the tab's
control row saves the tab as shown (rule or form, colouring, edits) with the
kit's current text version, and lands on the bare tab, which opens on it. The
**Kit choice** card below saves the same with the text version picked in its
select (it starts on the saved one, else the default: second word leads for
the Navbar Logo, first for the Stacked), and lands on the bare tab at the card,
with a line saying what was saved. **Clear saved choice** puts the brand back on its default.
The brand page's header says `Kit: saved <date> by <who>` (the saver's user
name, else their email's local part; the title adds the email) while an Icon,
Navbar or Stacked choice is saved, and `Kit: not saved yet` otherwise, notes and
originals included; ` · originals: N` follows when the kit holds any. Its date
is `saved_at`. The /branding_kits table does not show this line: its brand cell
column lists the apps the kit feeds ([which apps have the kit](#which-apps-have-the-kit)). Clear lands on the tab at the Kit
choice card (`#kit-choice`). Its **Kit** card shows the three choices (Icon, Navbar, Stacked) in the page's tone, each with
**Open on its tab** and **Download**, and the kit's notes; its **Download kit** button gives them all as files
([the kit export](#the-kit-export)).

**Originals.** The **Kit originals** card ("The originals the logos were
derived from.") uploads one or more files, lists each with its name, type,
size and upload date, shows an SVG, PNG or JPEG as a picture, and has a
**Download** and a **Delete** for each. Delete takes two steps with no script:
it opens a disclosure (`<details>`) asking "Delete <file> from the kit?", whose
own **Delete <file>** button removes it, and the same control reads Cancel to
close it. A file must be an SVG, PNG, JPEG, PDF
or ZIP, read from its BYTES (Marcel), never its name, and at most 25 MB; one
bad file refuses the whole upload. They are stored by Active Storage on the
hub's service (R2: `amazon` in production, `amazon_dev` on desks), and
served only through the admin wall (`BrandKitsController#original`), never by
an Active Storage URL, with a `sandbox` CSP and `nosniff`, so a script in an
SVG never runs on the hub's origin. Only pictures are served inline; a
download is an attachment. A deleted original is purged to the bucket's trash
(StudioTrashS3, three days).

| Route (`BrandKitsController`, admin only) | Does |
|------|------|
| `PATCH /branding_kits/:brand/kit/choice` | saves `type` (`icon`, `navbar`, `stacked`) with `rule` or `form`, `text`, `colouring` and the edit params (an icon keeps `icon_colour` alone) |
| `DELETE /branding_kits/:brand/kit/choice` | clears `type`'s choice |
| `PATCH /branding_kits/:brand/kit` | saves `notes` |
| `POST /branding_kits/:brand/kit/originals` | uploads `originals[]` |
| `GET /branding_kits/:brand/kit/originals/:id` | one original (`download=1` for an attachment) |
| `DELETE /branding_kits/:brand/kit/originals/:id` | removes one |

Every write is a CSRF-protected form post and lands back on the brand page
with the page's settings; a refused choice or note is a plain-text 422 naming
what was refused, and a refused upload draws the brand page again (422, on the
tab and context the form carried; `LogoBrandPage`) with the reason in the Kit
originals card. A failed write is logged against the kit (`rescue_and_log`;
a kit not yet saved is not named, since the log would save it); an unknown brand or original is a 404. A visitor is sent to log in
and a non-admin is turned away by the admin wall, writes and reads alike.

## The kit export

Task kit-export-and-clear-lens (Alex McRitchie 2026-10-12 00:55: his Commercial Welding
site drew an old navbar, not the one his kit saves). `BrandKitExport`
(`app/models/brand_kit_export.rb`) gives a kit as files. Each is what the Kit
card shows: the saved Icon, Navbar Logo and Stacked Logo, each drawing the kit
icon, or the brand's default for a type nothing is saved for.

| Route (`LogosController`, admin only) | Gives |
|------|------|
| `GET /branding_kits/:brand/kit.zip` | `<brand>-kit.zip`: a `<brand>-kit/` folder holding `README.md` and the nine files below. The **Download kit** button on every brand page tab's Kit card links here. |
| `GET /branding_kits/:brand/kit/<type>-<tone>.svg` | One file, always the CURRENT kit choice: `icon-light.svg`, `icon-dark.svg`, `icon-watermark.svg`, `navbar-light.svg`, `navbar-dark.svg`, `navbar-watermark.svg`, `stacked-light.svg`, `stacked-dark.svg`, `stacked-watermark.svg`. Inline, or `download=1` for an attachment named `<brand>-<file>`. Any other name is a 404. |

`light` is for a light background, `dark` for a dark one, `watermark` is one
colour, slightly transparent. The README lists each file (saved or default,
and its accessible name), the palette, any alt colours, the typefaces, who saved the kit and
when (UTC), and the stable URLs at the host it was downloaded from. A logo the
brand cannot draw is left out of the zip and named in the README as not
drawn; a single file the brand cannot draw is a 422 with the reason.

With no params, the plain routes agree with the kit files once a kit is saved:
`/branding_kits/welding_v2/navbar?tone=dark` and `/branding_kits/welding_v2/kit/navbar-dark.svg`
are the same bytes.

### How an app takes its logo from the kit

1. **Save the kit** on the hub: on `/branding_kits/<brand>`, save the Icon, Navbar and
   Stacked choices (Save as default, or the Kit choice card). The Kit card
   shows what the app will get.
2. **Take the files.** Either a person clicks **Download kit** and commits
   the SVGs into the app (for example under `public/brand/`, named as they
   come: `navbar-light.svg`, `navbar-dark.svg`, `icon-light.svg`, …), or the
   app's build fetches the stable URLs. Use the files as they are; never
   hand-edit a copy (that is how a site ends up showing an old navbar).
3. **Pick the tone by the background**: `navbar-dark.svg` on a dark navbar,
   `navbar-light.svg` on a light one; the icon files for a favicon or avatar,
   the stacked ones for a hero or a footer.
4. **When the kit changes**, download or fetch again. The URLs never change;
   their content follows the saved kit.

### Installing a kit into an app

`bin/rails logos:install BRAND=<brand> [DEST=<dir>]` (`BrandKitInstall`) writes
the brand's kit, as THIS database holds it, into `DEST` (default this app's
`public/brand/`): every file `BrandKitExport::FILES` names, byte-equal to what
`/branding_kits/<brand>/kit/<file>` serves, plus `kit.json`, the brand and the three
choices the files were drawn from (`null` for a default), the kit's `motion` choice (`{"preset", "logo"}`, `null`
for none), and the kit's
`saved_at` (ISO 8601 UTC seconds, `null` for a kit never saved), and the brand's
`type_scale`: the four `Studio.type_*` settings the app's initializer takes
([Type Scale](#type-scale)), which the task also prints. A file already right
is not rewritten, so a second run changes nothing. Point `DEST` at another
app's `public/brand/` to roll a kit out there.

The kit lives in production's database, so on a desk first save the same
choices into the desk's row (copy them from production's `/branding_kits/<brand>` or
its `kit.json`), then install and commit the files.
`test/models/brand_kit_install_test.rb` redraws the hub's committed files from
their `kit.json`, so a logo-library change that moves a byte says "run
logos:install" rather than shipping stale files.

The hub itself runs on the `studio` kit (task studio-adopts-its-kit; last
reinstalled from production's kit saved 2026-10-15 06:42Z, task
studio-kit-reinstall): the navbar draws the kit's Navbar Logo lockup
(`Studio.navbar_wordmark`, `navbar-light.svg` / `navbar-dark.svg`), the footer
draws the kit's Stacked Logo (the site footer's `lockup` fact,
`stacked-light.svg` / `stacked-dark.svg`, task footer-stacked-logo; an engine
without the fact draws the icon and the name instead), the sign-in card draws
`icon-light.svg` (application.css swaps in `icon-dark.svg` on a dark page)
beside the name in HTML text, the SSO logo is
`icon-dark.svg` (the one tone that reads on both themes in the 20px slot
another app's sign-in card gives it), and `icon.png` is rasterized from `icon-dark.svg`
with `node script/brand_png.cjs <svg> <out.png> <size> [background] [safe-zone]`
(Chromium draws it, the same engine the browser renders the SVG with; vips is absent here).
It adds no margin: the icon's box is its ink, so the ink touches two opposite
edges of the square (`test/lib/brand_favicon_test.rb`; Alex McRitchie 2026-10-14 12:14
found the old favicon small, with 32 px empty at the top of 256 and 10 at the
sides from the script's 4% padding and Studio's 2-unit trace margin). The favicon draws the SMALL-SIZE MARK instead
(task footer-stacked-logo): `public/favicon-mark.svg`, written by `bin/rails logos:favicon_mark BRAND=studio`
from `Logos::SmallMark`, which derives it from the traced icon by dropping every island smaller than 2% of the
icon's box (the sparkles, side dashes and loose coins) and trimming it to its ink. It is FIT in the square, never
cropped: the long side touches two edges, centred, transparent elsewhere (Alex McRitchie 08:22: "The goal is to make the
favicon large so it's easy to spot"; 09:05 rejected a crop that clipped the chest as "cut off"). Its colour is `icon-dark.svg`'s.
A mark is checked at 64, 32 and 16 px, the submark convention: at tab size those details draw as specks, and since
they set the full icon's box, the chest filled only about 70% of the tab. Alex McRitchie 2026-10-15 08:10, of the old
chest-only favicon: "That is the correct size". Then `node script/brand_png.cjs public/favicon-mark.svg
public/favicon.png 256`. `test/lib/logos_small_mark_test.rb` fails when the committed mark drifts from the data,
and `test/lib/brand_favicon_test.rb` when a loose speck sets the favicon's box or the mark is clipped. Everything else (the kit icon, the
navbar, the footer, the sign-in card, `icon.png`) keeps the full icon. The PWA
`icon.png` alone keeps a 0.16 safe zone (`… public/icon.png 512 '#1A1535' 0.16`,
artwork about 346 of 512): the manifest serves it as maskable, and Android
crops a maskable icon to a circle.
The last-resort link preview, `public/og.png` (task link-preview-stacked-logo), is
`stacked-dark.svg` alone, 430 px tall and centred on 1200 × 630 `#1A1535`
(Alex McRitchie 2026-10-20: "just the stack logo for simplicity"). `brand_png.cjs` draws only
squares, so it is ImageMagick: `magick -size 1200x630 'xc:#1A1535' \( +size -background none
-density 300 public/brand/stacked-dark.svg -resize x430 \) -gravity center -composite
-depth 8 -strip PNG24:public/og.png`. The `+size` is load-bearing: without it the canvas's
`-size` leaks into the SVG read, the logo layer comes out 819 × 430 instead of 458 × 430, and
the wordmark falls off the frame, leaving only the chest. Look at the result.
`test/integration/link_preview_adoption_test.rb` fails when it is not 1200 × 630, the
large-card shape unfurlers expect.

### Which apps have the kit

Task brand-kit-applied-status (Alex McRitchie 2026-10-27). `BrandKitApp` (table `brand_kit_apps`) links a kit to an
app: a kit feeds many apps, and an app may take many kits (Commercial Welding v1 and v2 both feed
`commercial-welding`). `brand` is the kit's brand key, not a foreign key (a kit row is only created on its first
save); `app_slug` is a slug FK to `apps`. `used_at` and `used_by` say when and by whom the kit was last applied, and
`applied_saved_at` the kit `saved_at` that application carried. `BrandKitApp#status`:

| Status | When |
|--------|------|
| **Applied** | applied, and the applied version (`applied_saved_at`, else `used_at`) is at or after the kit's `saved_at`, to the second |
| **Kit changed** | the kit was saved after the app last applied it |
| **Not applied** | never applied (no `used_at`) |

The /branding_kits brand cell (a chip per link, under the name) and the app's page (`/applications/<slug>`, its **Brand kit** card; the brand links to
`/branding_kits` for an admin) show it. Record an application on the hub's production database, once the app's live
`/brand/kit.json` names the version:

```bash
bin/rails logos:applied BRAND=<brand> APP=<app slug> [AT=<time>] [BY=<who>] [SAVED_AT=<kit.json saved_at>]
```

It creates the link if needed. The migration seeded `studio → mcritchie-studio`, `industries →
mcritchie-industries`, `turf → turf-monster`, and `welding` and `welding_v2 → commercial-welding`, skipping an app
with no row. Only the hub's link was stamped, and only where its committed `public/brand/kit.json` equals the studio
kit's saved choices; every other app reads Not applied until it is rolled out. The whole procedure is Alex's
[`brand-kit-rollout`](../agents/agents/alex/sops/brand-kit-rollout.md). Nothing polls an app's `kit.json` yet;
the SOP reads it by hand.

The status reads only `saved_at`, so a change to the logo library or a brand's style that redraws a kit without a save
(task turf-two-lines-and-welding-blue redrew Commercial Welding's dark helmet and v1's name) leaves every app Applied.
Save the kit again to flag its apps, or run the rollout for them by hand.

### Which brands have a Google kit

Task marketing-kit-on-logos (Alex McRitchie 2026-10-28). `BrandMarketingKit` (table `brand_marketing_kits`) records
a brand's Google marketing kit, the Drive folder `bin/marketing-kit publish` builds (Alex's
[`marketing-kit`](../agents/agents/alex/sops/marketing-kit.md) SOP), the same way `BrandKitApp` records an app. One
row per brand; `brand` is the brand key, not a foreign key. `drive_url` is the kit's root folder (only a
`https://drive.google.com/` link is accepted), `owner` the Google account that owns it (`team@<domain>`, the spec's `drive.subject`),
`published_at` and `published_by` the last publish, and `published_saved_at` the kit `saved_at` it carried.
`BrandMarketingKit#status`:

| Status | When |
|--------|------|
| **Up to date** | the published version (`published_saved_at`, else `published_at`) is at or after the kit's `saved_at`, to the second; also a brand whose logos were never saved |
| **Kit changed** | the brand's logos were saved after the last publish |
| **No Google kit** | the brand has no row |

The /branding_kits brand cell shows it on every brand, after the app chips: one chip with the Google Drive mark,
the owner and the status mark, opening the folder in a new tab. Only the
logos are watched: the kit's colours, words and photos live in its private spec, which the hub never sees. A real
publish of a spec with a `brand:` key prints the command; run it on the hub's production database:

```bash
bin/rails logos:marketing_kit BRAND=<brand> URL=<drive folder url> [OWNER=<team@domain>] [AT=<time>] [BY=<who>] [SAVED_AT=<time>]
```

It creates the row if needed. Nothing is seeded: a kit's folder id is client data, and this repo is public.

**Access.** Every route is behind the admin wall, like the rest of `/branding_kits`;
it is not public (opening it to the world is Alex McRitchie's call). A build fetch needs
an admin's signed-in hub session cookie (sign in with a magic link, keep the
cookie jar, then `curl -sS -b <jar> -o kit.zip -w '%{http_code} %{content_type}' https://mcritchie.studio/branding_kits/<brand>/kit.zip`).
Without one the hub answers with a 302 to sign-in, not the file, and `curl -f`
does not fail on a 302, so a fetch must check for `200` and `image/svg+xml` or
`application/zip` itself (do not follow redirects). There is no API-token door
yet.

## The data

| File | Holds |
|------|-------|
| `config/logo_brands.yml` | Each brand's name, tagline, icon, highlight, weights or lettering, tracking, stacked form, note, fills, watermark, palette, optional alt colours (`alt_palette`) and typeface hierarchy. Add a brand here. |
| `lib/logos/data/brand_icons.json` | Studio's and Industries' icon layers: a path, a role (`primary`, `edge`) and a fill rule each. |
| `lib/logos/data/brand_icons_turf_welding.json` | The same format for `turf` (roles `outline`, `body`, `light`), `welding` (`primary`, `accent`) and `welding_mono` (`primary`). |
| `lib/logos/data/brand_icons_turf_mono.json` | `turf_mono` (`primary`, `evenodd`): the head's silhouette with the body cut out, which leaves the linework. |
| `lib/logos/data/brand_icons_originals.json` | The originals' own icons: `welding_original` (`blue`, `white`, `accent`; traced from the kit's square PNG by potrace in a scratch Python outside the repo, never in CI) and `industries_original_light` / `_dark` (`primary` with the `steel` gradient, `edge`, and the stroked `ticks`; the kit's SVG paths unchanged, with `defs`). |
| `lib/logos/data/brand_icons_cooling_snowflake.json` | `cooling_snowflake` (`primary`), Colorado Commercial Cooling's [stacked ornament](#the-stacked-ornament), written by `script/draw_cooling_snowflake.rb`; rerun the script, never edit the file. |
| `lib/logos/data/brand_icons_cooling.json` | `cooling` (`primary`) and `cooling_original` (`blue`, `white`), written by `script/trace_cooling_icon.rb` from the client's PNG ([above](#colorado-commercial-cooling)); rerun the script, never edit the file. |
| `lib/logos/data/brand_icons_welding_v2.json` | `welding_v2`, `welding_v2_mono` and `welding_v2_original`, written by `bin/rails logos:welding_v2` ([above](#commercial-welding-v2)); edit the derivation, never the file. The library reads the seven icon files as one set. |
| `lib/logos/data/brand_lettering.json` | A brand's own lettering: per word, a list of letters (`d`, `adv`, `l`, `r`) in the glyph file's units, plus the `fill_rule` and `spaces`, the kit's space between two words as it sets them (`"WELDING LLC"`: 0.4305 cap heights, ink to ink), which an ending of several words uses. `"COMMERCIAL WELDING"` is kept for the record; the equal-gap rule sets the first word's gap. Commercial Welding's words (COMMERCIAL, WELDING, LLC) are traced from the kit's text-only PNG by the prototype's potrace method (`traced_words`), which reproduces COMMERCIAL and WELDING byte for byte; it runs by hand, never in CI. |
| `lib/logos/data/montserrat_glyphs.json` | Letter outlines for weights 300 to 800, 95 ASCII glyphs each. Cap height is 1, the baseline is y = 0, y grows downward. Letters fill `nonzero`. |
| `lib/logos/data/extract_glyphs.py` | The script that made the glyph file. It needs Python with fonttools and brotli and the engine's Montserrat file; it runs by hand, never in CI. |

A brand that is not in the data, a rule other than 3, 4 or 6, a name of fewer
than two words, and a
character with no glyph each raise
`Logos::NavbarLogo::Error` with the reason. A fill that is not a `#hex` colour
is refused too.

### An icon's box is its ink

Alex McRitchie, 2026-10-14 12:16: "The icons need to have the margins cleaned up so we
don't have extra variables when building out the logos and themes." (Task
stacked-rule-of-three.) Every icon's box (`w`, `h`: the viewBox of the icon
alone, and the size every logo scales and centres it by) is exactly its ink.
`Logos::IconInk` (`lib/logos/icon_ink.rb`) is the one primitive that measures
and trims it; nothing downstream (the Navbar and Stacked Logos, the icon alone,
the kit export, `script/brand_png.cjs`) handles a margin of its own.

- **Measured exactly**: every on-curve point and every cubic's turning points,
  after the icon's `transform`; a stroked layer reaches half its stroke width
  past its path. Only absolute `M`, `L`, `C` and `Z` path data can be measured
  (all the shipped data is); anything else is refused.
- **Trimmed without touching a path**: `IconInk.trim` sets `w` and `h` to the
  ink and puts a translate before the icon's `transform` (folded into a leading
  translate where there is one). Studio's trace now carries
  `translate(-2,-1.81)`, Turf Monster's `translate(-5.1,-54.35)`, Commercial
  Welding's `translate(0.05,-1)` and `translate(-0.4,-0.23)`; Industries' kit
  paths were already their box and did not change.
- **Enforced at intake**: `Logos::NavbarLogo.new` refuses an icon whose box
  differs from its ink by more than half a unit on any side ("icon studio's box
  is not its ink (margins left 5, …): trim it with Logos::IconInk.trim"). Add
  an icon to the data, then run `bin/rails logos:trim_icons`, which trims every
  icon data file in place and re-derives Commercial Welding v2's helmets (whose
  derivation trims its own output).
- **What moved** when the margins were cleaned: every drawing of Studio, Turf
  Monster, Commercial Welding v1 and v2 (Navbar, Stacked and icon, Alt and
  Original); Industries did not move by a byte. The per-brand pins in
  `test/lib/logos_brand_pins_test.rb` were re-taken with the reason.
- **No record to migrate**: a saved kit (`BrandKit`) stores choices (rule,
  form, colouring, edits), never icon geometry, so nothing in a database needs
  the trim; the committed `public/brand/` files and favicons were redrawn.

## What the data may contain

Paths, fill rules and transforms are written into the SVG as they stand, so
`Logos::NavbarLogo.new` checks every one its brand will draw (each tone's icon,
the watermark's included, and every letter) and raises `Logos::NavbarLogo::Error` before anything is
drawn:

| Value | Must be |
|-------|---------|
| a path `d` (icon layer, glyph, traced letter) | a string of SVG path characters only: the command letters `MLHVCSQTAZ` in either case, digits, space, comma, dot, minus, plus, and `e`/`E` for exponents |
| a `fill_rule` (icon layer, lettering) | `nonzero` or `evenodd` |
| an icon's `transform`, when present | `translate`, `scale`, `rotate` or `matrix` calls with numeric arguments, separated by single spaces |
| an icon's box (`w`, `h`) | its ink, within half a unit on every side ([above](#an-icons-box-is-its-ink)) |
| an icon's `defs`, when present | linear gradients only, as [above](#gradients-in-an-original) |
| an icon layer's `paint`, when present | `fill` or `stroke`; a stroked layer needs a `stroke_width` greater than 0, a filled one takes none |
| an original's tone | a map of `icon_key`, `text`, `quiet`, `accent` and `icon`, with a `text`, an `icon` filling every layer of its icon, and an `accent` when a word leads by colour; every fill a `#hex` or a declared gradient |

The patterns are anchored at both ends (`\A…\z`), so a value that only starts
clean, or ends in a newline, is refused. New art comes in through these files,
so a new icon or lettering needs no code change, only data that passes.

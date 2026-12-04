# frozen_string_literal: true

# Draws Colorado Commercial Cooling's snowflake (task cooling-brand-kit) into
# lib/logos/data/brand_icons_cooling_snowflake.json. It runs by hand, never in CI:
#
#   ruby script/draw_cooling_snowflake.rb > lib/logos/data/brand_icons_cooling_snowflake.json
#
# The client's PNG has a small blue snowflake under the wordmark, but it is a blurry, lopsided raster, so it is not
# traced: it is DRAWN here, symmetric, in the source's style (Alex McRitchie 2026-12-03: "your missing the snow flake
# detail"). A six-armed flake, one arm pointing straight down as the source's stem does, each arm a bar with two pairs
# of V branches round a small open hexagon, then CUT along a level line through its centre: only the lower half is kept
# (Alex McRitchie 2026-12-03: "to save space cut out the top of the snow flake"; the client's navbar logo shows the flake
# hanging below its rules the same way). The flat cut is the box's top; the flake stays symmetric left to right. Every part is a filled polygon (no strokes), wound the same way,
# so `nonzero` unions them; the centre's inner hexagon is wound the other way, so it is a hole. Absolute M/L/Z only,
# and the box is the ink (docs/topics/logos.md, "An icon's box is its ink").
require "json"

R = 100.0             # an arm's reach from the centre to its tip
BAR = 7.0             # an arm's half-width
RING_OUT = 22.0       # the open centre: an outer hexagon ...
RING_IN = 12.0        # ... with a hexagonal hole
BRANCHES = [[46.0, 30.0], [72.0, 20.0]].freeze   # [where on the arm, branch length], one V pair each
BRANCH_ANGLE = 50.0   # degrees between the arm and each branch, opening outward
BRANCH_BAR = 6.0      # a branch's half-width

def rotate((x, y), degrees)
  r = degrees * Math::PI / 180
  [(x * Math.cos(r)) - (y * Math.sin(r)), (x * Math.sin(r)) + (y * Math.cos(r))]
end

def area(points) = points.each_with_index.sum { |(x1, y1), i| x2, y2 = points[(i + 1) % points.size]; (x1 * y2) - (x2 * y1) } / 2.0

# Every polygon wound positive (clockwise on screen, y down), except holes.
def wound(points, positive: true) = (area(points).positive? == positive) ? points : points.reverse

# A bar from `from` to `to` (points), `half` wide on each side.
def bar(from, to, half)
  dx = to[0] - from[0]
  dy = to[1] - from[1]
  length = Math.hypot(dx, dy)
  nx = -dy / length * half
  ny = dx / length * half
  wound([[from[0] + nx, from[1] + ny], [to[0] + nx, to[1] + ny], [to[0] - nx, to[1] - ny], [from[0] - nx, from[1] - ny]])
end

# One arm pointing along +y (down), its V branches opening outward toward its tip.
def arm
  shapes = [bar([0, RING_OUT - 4], [0, R], BAR)]
  BRANCHES.each do |at, length|
    [-1, 1].each do |side|
      tip = rotate([0, length], side * BRANCH_ANGLE)
      shapes << bar([0, at], [tip[0], at + tip[1]], BRANCH_BAR)
    end
  end
  shapes
end

hexagon = ->(radius) { (0...6).map { |k| rotate([0, radius], k * 60) } }
# Sutherland-Hodgman against the half-plane y >= 0 (y down: below the centre). A convex polygon stays convex and keeps
# its winding, so the ring's hole is still a hole.
def lower_half(points)
  out = []
  points.each_with_index do |(x1, y1), i|
    x2, y2 = points[(i + 1) % points.size]
    out << [x1, y1] if y1 >= 0
    out << [x1 + ((x2 - x1) * (0 - y1) / (y2 - y1)), 0.0] if (y1 >= 0) != (y2 >= 0)
  end
  out
end

polygons = (0...6).flat_map { |k| arm.map { |shape| shape.map { |point| rotate(point, k * 60) } } }
polygons << wound(hexagon.(RING_OUT))
polygons << wound(hexagon.(RING_IN), positive: false)
polygons = polygons.map { |pts| lower_half(pts) }.select { |pts| pts.size >= 3 && area(pts).abs > 1e-6 }

xs = polygons.flatten(1).map(&:first)
ys = polygons.flatten(1).map(&:last)
fmt = ->(n) { format("%.2f", n).sub(/\.?0+\z/, "").sub(/\A-0\z/, "0") }
d = polygons.map { |pts| "M" + pts.map { |x, y| "#{fmt.(x - xs.min)},#{fmt.(y - ys.min)}" }.join("L") + "Z" }.join
data = {
  "cooling_snowflake" => {
    "w" => (xs.max - xs.min).round(2),
    "h" => (ys.max - ys.min).round(2),
    # Where the ornament's rules run, down from the box's top: the cut, through the flake's centre.
    "rule_y" => (-ys.min).round(2).abs,
    "source" => "drawn by script/draw_cooling_snowflake.rb, symmetric, in the style of the snowflake on the client's " \
                "colorado-commercial-cooling-systems-logo.png (six arms, two V branch pairs each, an open centre), cut through its centre, the lower half kept; " \
                "Colorado Commercial Cooling's stacked ornament",
    "layers" => [{ "role" => "primary", "fill_rule" => "nonzero", "d" => d }]
  }
}
puts JSON.pretty_generate(data)

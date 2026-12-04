# frozen_string_literal: true

# Traces Colorado Commercial Cooling's mountain range (task cooling-brand-kit) from the client's logo PNG into
# lib/logos/data/brand_icons_cooling.json. It runs by hand, never in CI:
#
#   ruby script/trace_cooling_icon.rb <colorado-commercial-cooling-systems-logo.png> > lib/logos/data/brand_icons_cooling.json
#
# No potrace or vtracer: the mountains are flat colour on a flat navy ground, so the method is measurement.
#
# 1. Read the PNG's pixels (ImageMagick writes them as raw RGBA). The mountains are every pixel above ROWS_ABOVE,
#    where "COLORADO" starts.
# 2. Unmix each pixel. The art has three colours, all sampled from the PNG (medians): navy NAVY, white WHITE and the
#    faces' blue BLUE. An anti-aliased edge pixel is a blend of two of them, so each pixel is solved, by least
#    squares, for its share of each colour (the shares sum to 1). This gives two coverage fields: WHITE's share, and
#    the share that is not navy (white plus blue: the whole mountain).
# 3. Trace each field's 0.5 contour by marching squares, with each crossing placed on its cell edge by linear
#    interpolation, so an edge lands where the blend is half and half: sub-pixel, not a staircase.
# 4. Straighten: the mountains are straight-edged, so each closed contour is simplified by Douglas-Peucker to
#    TOLERANCE pixels, and a contour enclosing less than MIN_AREA square pixels (a speck of noise) is dropped.
# 5. Write absolute M/L/Z paths in the PNG's pixels, moved so the icon's box is its ink (docs/topics/logos.md,
#    "An icon's box is its ink"): `cooling_original` (two layers: `blue`, the whole mountain, then `white`, the
#    ridges and snow faces over it; the Original) and `cooling` (the whole mountain as one layer; Alt and the
#    watermark, since Alt is already one colour).
#
# The layers fill even-odd, so a contour inside another is a hole: the navy between the ridges is see-through.
require "json"
require "open3"

NAVY = [0x01, 0x17, 0x33].freeze
WHITE = [0xFF, 0xFF, 0xFF].freeze
BLUE = [0x04, 0x77, 0xBE].freeze
ROWS_ABOVE = 300
TOLERANCE = 0.75
MIN_AREA = 6.0

png = ARGV[0] or abort "usage: ruby script/trace_cooling_icon.rb <logo.png>"
size, status = Open3.capture2("magick", "identify", "-format", "%w %h", png)
abort "magick identify failed" unless status.success?
width, height = size.split.map(&:to_i)
raw, status = Open3.capture2("magick", png, "-depth", "8", "RGBA:-", binmode: true)
abort "magick failed" unless status.success?
bytes = raw.unpack("C*")
rows = [height, ROWS_ABOVE].min

# Step 2: least-squares shares of WHITE and BLUE in p = NAVY + w (WHITE - NAVY) + b (BLUE - NAVY).
u = WHITE.zip(NAVY).map { |a, n| a - n }
v = BLUE.zip(NAVY).map { |a, n| a - n }
uu = u.sum { |x| x * x }
vv = v.sum { |x| x * x }
uv = u.zip(v).sum { |a, b| a * b }
det = (uu * vv) - (uv * uv)

white_field = Array.new(rows) { Array.new(width, 0.0) }
mountain_field = Array.new(rows) { Array.new(width, 0.0) }
rows.times do |y|
  width.times do |x|
    i = ((y * width) + x) * 4
    alpha = bytes[i + 3] / 255.0
    d = (0..2).map { |c| ((bytes[i + c] * alpha) + (NAVY[c] * (1 - alpha))) - NAVY[c] }
    du = d.zip(u).sum { |a, b| a * b }
    dv = d.zip(v).sum { |a, b| a * b }
    w = ((vv * du) - (uv * dv)) / det
    b = ((uu * dv) - (uv * du)) / det
    w = w.clamp(0.0, 1.0)
    b = b.clamp(0.0, 1.0)
    white_field[y][x] = w
    mountain_field[y][x] = [w + b, 1.0].min
  end
end

# Step 3: marching squares at 0.5. The field is padded with zeros, so every contour closes. A crossing is keyed by
# its cell edge, so the segments link into loops.
def contours(field, level = 0.5)
  h = field.size + 2
  w = field[0].size + 2
  at = ->(x, y) { (x.zero? || y.zero? || x == w - 1 || y == h - 1) ? 0.0 : field[y - 1][x - 1] }
  point = lambda do |edge|
    kind, x, y = edge
    if kind == :h # between (x, y) and (x + 1, y)
      a = at.(x, y)
      b = at.(x + 1, y)
      [x + ((level - a) / (b - a)) - 1, y - 1.0]
    else # :v, between (x, y) and (x, y + 1)
      a = at.(x, y)
      b = at.(x, y + 1)
      [x - 1.0, y + ((level - a) / (b - a)) - 1]
    end
  end
  links = Hash.new { |hash, key| hash[key] = [] }
  (h - 1).times do |y|
    (w - 1).times do |x|
      tl = at.(x, y) >= level ? 1 : 0
      tr = at.(x + 1, y) >= level ? 1 : 0
      br = at.(x + 1, y + 1) >= level ? 1 : 0
      bl = at.(x, y + 1) >= level ? 1 : 0
      code = (tl << 3) | (tr << 2) | (br << 1) | bl
      next if code.zero? || code == 15

      top = [:h, x, y]
      right = [:v, x + 1, y]
      bottom = [:h, x, y + 1]
      left = [:v, x, y]
      centre = (at.(x, y) + at.(x + 1, y) + at.(x + 1, y + 1) + at.(x, y + 1)) / 4.0
      pairs =
        case code
        when 1, 14 then [[left, bottom]]
        when 2, 13 then [[bottom, right]]
        when 3, 12 then [[left, right]]
        when 4, 11 then [[top, right]]
        when 6, 9 then [[top, bottom]]
        when 7, 8 then [[left, top]]
        when 5 then centre >= level ? [[left, top], [bottom, right]] : [[left, bottom], [top, right]]
        when 10 then centre >= level ? [[left, bottom], [top, right]] : [[left, top], [bottom, right]]
        end
      pairs.each do |a, b|
        links[a] << b
        links[b] << a
      end
    end
  end
  loops = []
  seen = {}
  links.each_key do |start|
    next if seen[start]

    loop_edges = [start]
    seen[start] = true
    previous = nil
    current = start
    loop do
      nxt = links[current].find { |e| e != previous && !seen[e] } || links[current].find { |e| e != previous }
      break if nxt.nil? || nxt == start

      seen[nxt] = true
      loop_edges << nxt
      previous = current
      current = nxt
    end
    loops << loop_edges.map { |e| point.(e) }
  end
  loops
end

def area(points)
  points.each_with_index.sum { |(x1, y1), i| x2, y2 = points[(i + 1) % points.size]; (x1 * y2) - (x2 * y1) } / 2.0
end

def distance(p, a, b)
  dx = b[0] - a[0]
  dy = b[1] - a[1]
  length = Math.hypot(dx, dy)
  return Math.hypot(p[0] - a[0], p[1] - a[1]) if length.zero?

  ((dx * (a[1] - p[1])) - ((a[0] - p[0]) * dy)).abs / length
end

def simplify(points, tolerance)
  return points if points.size < 3

  far = (1...(points.size - 1)).max_by { |i| distance(points[i], points[0], points[-1]) }
  return [points[0], points[-1]] if distance(points[far], points[0], points[-1]) <= tolerance

  simplify(points[0..far], tolerance)[0...-1] + simplify(points[far..], tolerance)
end

# Step 4: a closed loop is split at its two most distant points, so Douglas-Peucker keeps its corners.
def straighten(loop_points, tolerance)
  first = loop_points.max_by { |p| p[0] + (p[1] * 0.001) }
  i = loop_points.index(first)
  j = (0...loop_points.size).max_by { |k| Math.hypot(loop_points[k][0] - first[0], loop_points[k][1] - first[1]) }
  i, j = j, i if j < i
  a = simplify(loop_points[i..j], tolerance)
  b = simplify(loop_points[j..] + loop_points[..i], tolerance)
  a[0...-1] + b[0...-1]
end

shapes = { white: white_field, mountain: mountain_field }.transform_values do |field|
  contours(field).filter_map do |loop_points|
    next if area(loop_points).abs < MIN_AREA

    straight = straighten(loop_points, TOLERANCE)
    straight if straight.size >= 3 && area(straight).abs >= MIN_AREA
  end
end

all = shapes.values.flatten(2)
min_x = all.map(&:first).min
min_y = all.map(&:last).min
max_x = all.map(&:first).max
max_y = all.map(&:last).max
fmt = ->(n) { format("%.2f", n).sub(/\.?0+\z/, "") }
path = lambda do |loops|
  loops.map { |pts| "M" + pts.map { |x, y| "#{fmt.(x - min_x)},#{fmt.(y - min_y)}" }.join("L") + "Z" }.join
end
box = { "w" => (max_x - min_x).round(2), "h" => (max_y - min_y).round(2) }
source = "traced from colorado-commercial-cooling-systems-logo.png (1248 x 760) by script/trace_cooling_icon.rb: " \
         "pixels unmixed into navy #{format('#%02X%02X%02X', *NAVY)}, white and blue #{format('#%02X%02X%02X', *BLUE)}, " \
         "0.5 contours by marching squares, straightened by Douglas-Peucker at #{TOLERANCE} px"
data = {
  "cooling" => box.merge(
    "source" => "#{source}; the whole mountain as one single-colour layer",
    "layers" => [{ "role" => "primary", "fill_rule" => "evenodd", "d" => path.(shapes[:mountain]) }]
  ),
  "cooling_original" => box.merge(
    "source" => "#{source}; the whole mountain, then the white ridges and snow faces over it",
    "layers" => [
      { "role" => "blue", "fill_rule" => "evenodd", "d" => path.(shapes[:mountain]) },
      { "role" => "white", "fill_rule" => "evenodd", "d" => path.(shapes[:white]) }
    ]
  )
}
puts JSON.pretty_generate(data)

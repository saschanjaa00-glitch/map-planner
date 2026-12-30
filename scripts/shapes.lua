-- The ready-made shapes of the dropdown. Everything here is computed once from constants and never changes.
--
-- Each shape lives in a box from -1 to 1, with y pointing down as in the game:
--   outline  the corners, in order around the shape
--   fill     the same area as a triangle strip, which is what rendering.draw_polygon takes
--   lines    optional: lines inside the outline, drawn thinner
local shapes = {}

-- The order in the dropdown.
shapes.NAMES = { "heart", "hexagon", "ruby", "star", "flower", "crescent", "crown", "house", "diamond", "triangle", "octagon", "cross" }
shapes.DEFAULT = "heart"

local LIST = {}

-- A strip that runs from the middle to each corner and back. Works whenever every corner can be seen from the middle.
local function fan(outline, x, y)
  local strip, middle = {}, { x = x or 0, y = y or 0 }
  for _, corner in ipairs(outline) do
    strip[#strip + 1] = corner
    strip[#strip + 1] = middle
  end
  strip[#strip + 1] = outline[1]
  return strip
end

local function list_of(...)
  local numbers, points = { ... }, {}
  for i = 1, #numbers, 2 do points[#points + 1] = { x = numbers[i], y = numbers[i + 1] } end
  return points
end

local function around(count, radius_at, turn)
  local points = {}
  for i = 0, count - 1 do
    local angle = 2 * math.pi * i / count + (turn or 0)
    local radius = radius_at(i, angle)
    points[#points + 1] = { x = radius * math.sin(angle), y = -radius * math.cos(angle) }
  end
  return points
end

local function regular(count, turn)
  return around(count, function() return 1 end, turn)
end

local function add(name, outline, middle_y, lines)
  LIST[name] = { outline = outline, fill = fan(outline, 0, middle_y), lines = lines }
end

local heart = {}
for i = 0, 47 do
  local angle = 2 * math.pi * i / 48
  heart[#heart + 1] = {
    x = math.sin(angle) ^ 3,
    y = -(13 * math.cos(angle) - 5 * math.cos(2 * angle) - 2 * math.cos(3 * angle) - math.cos(4 * angle)) / 16 - 0.16
  }
end
add("heart", heart)

add("hexagon", regular(6, math.pi / 6))
add("octagon", regular(8, math.pi / 8))
add("triangle", list_of(0, -0.9, 1, 0.83, -1, 0.83), 0.2)
add("diamond", list_of(0, -1, 0.7, 0, 0, 1, -0.7, 0))
add("star", around(10, function(i) return i % 2 == 0 and 1 or 0.42 end))
add("flower", around(60, function(_, angle) return 0.5 + 0.5 * math.sqrt(math.abs(math.cos(2.5 * angle))) end))
add("cross", list_of(-0.33, -1, 0.33, -1, 0.33, -0.33, 1, -0.33, 1, 0.33, 0.33, 0.33, 0.33, 1, -0.33, 1, -0.33, 0.33, -1, 0.33, -1, -0.33, -0.33, -0.33))
add("crown", list_of(-0.85, 0.75, -1, -0.55, -0.47, -0.05, 0, -0.85, 0.47, -0.05, 1, -0.55, 0.85, 0.75), 0.55)
add("house", list_of(0, -0.95, 1, -0.1, 0.72, -0.1, 0.72, 0.85, -0.72, 0.85, -0.72, -0.1, -1, -0.1), -0.1,
  { list_of(-0.22, 0.85, -0.22, 0.3, 0.22, 0.3, 0.22, 0.85) })
add("ruby", list_of(-0.55, -0.75, 0.55, -0.75, 1, -0.25, 0, 0.9, -1, -0.25), 0, {
  list_of(-1, -0.25, 1, -0.25),
  list_of(-0.55, -0.75, -0.4, -0.25, 0, 0.9, 0.4, -0.25, 0.55, -0.75),
  list_of(-0.4, -0.25, 0, -0.75, 0.4, -0.25)
})

-- The crescent is the band between two arcs that meet in its tips, so its strip goes back and forth between them.
local outer, inner = {}, {}
local opening = math.pi / 4
local hollow = 0.42 -- how far the inner circle sits to the right of the outer one
local tip = { x = math.cos(opening), y = math.sin(opening) }
local radius = math.sqrt((tip.x - hollow) ^ 2 + tip.y ^ 2)
local first = math.atan2(tip.y, tip.x - hollow)
for i = 0, 24 do
  local a = opening + (2 * math.pi - 2 * opening) * i / 24
  outer[#outer + 1] = { x = math.cos(a), y = math.sin(a) }
  a = first + (2 * math.pi - 2 * first) * i / 24
  inner[#inner + 1] = { x = hollow + radius * math.cos(a), y = radius * math.sin(a) }
end
local crescent = { outline = {}, fill = {} }
for i = 1, 25 do
  crescent.outline[i] = { x = outer[i].x + 0.12, y = outer[i].y }
  crescent.fill[#crescent.fill + 1] = { x = outer[i].x + 0.12, y = outer[i].y }
  if i > 1 and i < 25 then crescent.fill[#crescent.fill + 1] = { x = inner[i].x + 0.12, y = inner[i].y } end
end
for i = 24, 2, -1 do crescent.outline[#crescent.outline + 1] = { x = inner[i].x + 0.12, y = inner[i].y } end
LIST.crescent = crescent

function shapes.is_name(name)
  return LIST[name] ~= nil
end

-- Moves a list of corners to its place on the map.
local function place(points, middle, size)
  local placed = {}
  for i, point in ipairs(points) do placed[i] = { x = middle.x + point.x * size, y = middle.y + point.y * size } end
  return placed
end

function shapes.size(middle, edge)
  return math.max(math.abs(edge.x - middle.x), math.abs(edge.y - middle.y))
end

function shapes.outline(name, middle, edge)
  return place(LIST[name].outline, middle, shapes.size(middle, edge))
end

function shapes.fill(name, middle, edge)
  return place(LIST[name].fill, middle, shapes.size(middle, edge))
end

function shapes.lines(name, middle, edge)
  local result = {}
  for i, line in ipairs(LIST[name].lines or {}) do result[i] = place(line, middle, shapes.size(middle, edge)) end
  return result
end

return shapes

-- The looks a line can have besides solid: dashed, dotted, wavy, and lines that read as rails, belts or bots.
--
-- Each look places its parts by the distance along the path, so it runs evenly around corners and curves. All sizes are
-- in line widths, which keeps a thick line and a thin one alike.
local strokes = {}

strokes.STYLES = { "solid", "dashed", "dotted", "wavy", "rail", "belt", "bots" }

-- How far a look reaches to either side of the path, in line widths.
local REACH = { solid = 0.5, dashed = 0.5, dotted = 0.6, wavy = 2, rail = 2, belt = 2, bots = 3.5 }
local MAX_PARTS = 150 -- of one line. On a longer one the parts are spread out instead, so no drawing gets heavy.
local BOT = "map-planner-bot"

function strokes.is_style(name) return REACH[name] ~= nil end

function strokes.reach(style) return REACH[style or "solid"] end

-- The path ---------------------------------------------------------------------------------------------------------------

-- Drops points that lie on top of each other, which have no direction.
local function measure(points)
  local path = { points = { points[1] }, at = { 0 }, length = 0 }
  for i = 2, #points do
    local a, b = path.points[#path.points], points[i]
    local step = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    if step > 1e-6 then
      path.length = path.length + step
      path.points[#path.points + 1], path.at[#path.at + 1] = b, path.length
    end
  end
  return path
end

-- Returns a function that gives position and direction at a distance. The distances have to come in rising order.
local function walker(path)
  local i = 1
  return function(distance)
    while i < #path.points - 1 and path.at[i + 1] < distance do i = i + 1 end
    local a, b = path.points[i], path.points[i + 1]
    local step = path.at[i + 1] - path.at[i]
    local t = math.max(0, math.min(1, (distance - path.at[i]) / step))
    return { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t }, (b.x - a.x) / step, (b.y - a.y) / step
  end
end

-- along and aside are distances in tiles from a position, seen in the direction dx, dy.
local function beside(at, dx, dy, along, aside)
  return { x = at.x + dx * along - dy * aside, y = at.y + dy * along + dx * aside }
end

-- A line at an even distance beside the path. At sharp corners it is cut a little short instead of shooting out.
local function parallel(path, aside, closed)
  local result, points = {}, path.points
  local count = #points
  local function direction(i)
    local a, b = points[i], points[i + 1]
    local step = path.at[i + 1] - path.at[i]
    return (b.x - a.x) / step, (b.y - a.y) / step
  end
  for i, point in ipairs(points) do
    local before = i > 1 and i - 1 or closed and count - 1 or 1
    local after = i < count and i or closed and 1 or count - 1
    local x1, y1 = direction(before)
    local x2, y2 = direction(after)
    local x, y = x1 + x2, y1 + y2
    local size = math.sqrt(x * x + y * y)
    if size < 0.1 then x, y, size = x2, y2, 1 end
    local stretch = math.min(1.5, 2 / size)
    result[i] = beside(point, x / size, y / size, 0, aside * stretch)
  end
  return result
end

-- The path as strips of triangles for a polygon, with round ends and round corners. Unlike lines and dots it has no places
-- where two pieces lie on top of each other, which would show in a see-through line. nil when there is nothing but a point.
local STRIP_POINTS = 800 -- a longer strip is cut into several
local END_STEPS = 4
local GENTLE_TURN = 0.3 -- in radians. Below that a corner needs no rounding
function strokes.strips(points, width)
  local path = measure(points)
  local list, count, half = path.points, #path.points, width / 2
  if count < 2 then return nil end
  local first, last = list[1], list[count]
  local closed = count > 3 and math.abs(first.x - last.x) < 1e-6 and math.abs(first.y - last.y) < 1e-6
  local strips, strip = {}, {}
  local function add(a, b) strip[#strip + 1], strip[#strip + 2] = a, b end
  local function direction(i)
    local step = path.at[i + 1] - path.at[i]
    return (list[i + 1].x - list[i].x) / step, (list[i + 1].y - list[i].y) / step, step
  end
  -- The two sides are always added in the same order, the left one first.
  local function corner(at, before, after)
    local x1, y1, length1 = direction(before)
    local x2, y2, length2 = direction(after)
    local turn = math.atan2(x1 * y2 - y1 * x2, x1 * x2 + y1 * y2)
    local x, y = x1 + x2, y1 + y2
    local size = math.sqrt(x * x + y * y)
    if math.abs(turn) < GENTLE_TURN then
      local reach = half * 2 / size
      return add(beside(at, x / size, y / size, 0, -reach), beside(at, x / size, y / size, 0, reach))
    end
    -- The inner side has one point where the two edges meet, as far in as the pieces allow. The outer side goes around.
    local side = turn > 0 and 1 or -1
    local inner = at
    if size > 0.01 then
      local reach = math.min(half * 2 / size, math.max(half, math.min(length1, length2)))
      inner = beside(at, x / size, y / size, 0, side * reach)
    end
    local steps = math.max(1, math.ceil(math.abs(turn) / 0.4))
    for step = 0, steps do
      local angle = turn * step / steps
      local cos, sin = math.cos(angle), math.sin(angle)
      local outer = beside(at, x1 * cos - y1 * sin, x1 * sin + y1 * cos, 0, -side * half)
      if side > 0 then add(outer, inner) else add(inner, outer) end
    end
  end
  local function round_end(at, dx, dy, from, to)
    for step = from, to, from < to and 1 or -1 do
      local angle = math.abs(step) / END_STEPS * math.pi / 2
      local along, aside = math.sin(angle) * half * (step < 0 and -1 or 1), math.cos(angle) * half
      add(beside(at, dx, dy, along, -aside), beside(at, dx, dy, along, aside))
    end
  end
  if closed then corner(first, count - 1, 1) else
    local dx, dy = direction(1)
    round_end(first, dx, dy, -END_STEPS, 0)
  end
  local start = { strip[#strip - 1], strip[#strip] }
  if closed then strip = start end
  for i = 2, count - 1 do
    corner(list[i], i - 1, i)
    if #strip >= STRIP_POINTS then
      strips[#strips + 1] = strip
      strip = { strip[#strip - 1], strip[#strip] }
    end
  end
  if closed then corner(first, count - 1, 1) else
    local dx, dy = direction(count - 1)
    round_end(last, dx, dy, 0, END_STEPS)
  end
  strips[#strips + 1] = strip
  return strips
end

-- The looks --------------------------------------------------------------------------------------------------------------

-- pen.path(points, width), pen.line(from, to, width), pen.dot(at, width) and pen.sprite(sprite, at, size) do the drawing.
-- w is the line width in tiles.
local looks = {}

-- How many steps of about this size fit, and the size that makes them come out even.
local function divide(length, size, most)
  local count = math.max(1, math.min(most or MAX_PARTS, math.floor(length / size + 0.5)))
  return count, length / count
end

function looks.dashed(pen, path, w, closed)
  -- An open line ends with a dash, a closed one with the gap before the first dash.
  local count, step = divide(path.length + (closed and 0 or 2 * w), 5 * w)
  local dash = step * 0.6
  if count == 1 then dash = path.length end
  for i = 0, count - 1 do
    local from, to = i * step, math.min(path.length, i * step + dash)
    local walk, piece = walker(path), {}
    piece[1] = walk(from)
    for k, at in ipairs(path.at) do
      if at > from and at < to then piece[#piece + 1] = path.points[k] end
    end
    piece[#piece + 1] = walk(to)
    if #piece == 2 then pen.line(piece[1], piece[2], w) else pen.path(piece, w) end
  end
end

function looks.dotted(pen, path, w, closed)
  local count, step = divide(path.length, 2.4 * w)
  local walk = walker(path)
  for i = 0, closed and count - 1 or count do pen.dot((walk(i * step)), 1.2 * w) end
end

function looks.wavy(pen, path, w)
  local count, step = divide(path.length, 9 * w, MAX_PARTS / 3)
  local detail = math.max(6, math.min(10, math.floor(2 * MAX_PARTS / count))) -- pieces of one wave
  local height = math.min(1.5 * w, step / 5)
  local walk, points = walker(path), {}
  for i = 0, count * detail do
    local at, dx, dy = walk(i * step / detail)
    points[#points + 1] = beside(at, dx, dy, 0, math.sin(i / detail * 2 * math.pi) * height)
  end
  pen.path(points, w)
end

function looks.rail(pen, path, w, closed)
  local count, step = divide(path.length, 2.2 * w)
  local walk = walker(path)
  for i = 0, count - 1 do
    local at, dx, dy = walk((i + 0.5) * step)
    pen.line(beside(at, dx, dy, 0, -2 * w), beside(at, dx, dy, 0, 2 * w), 0.7 * w)
  end
  for _, side in ipairs({ -1.15, 1.15 }) do pen.path(parallel(path, side * w, closed), 0.5 * w) end
end

function looks.belt(pen, path, w, closed)
  for _, side in ipairs({ -1.75, 1.75 }) do pen.path(parallel(path, side * w, closed), 0.5 * w) end
  local count, step = divide(path.length, 2.8 * w)
  local walk = walker(path)
  for i = 0, count - 1 do
    -- An arrowhead that points the way the line was drawn.
    local at, dx, dy = walk((i + 0.5) * step)
    local tip = beside(at, dx, dy, 0.5 * w, 0)
    local ends = { beside(at, dx, dy, -0.4 * w, -0.9 * w), beside(at, dx, dy, -0.4 * w, 0.9 * w) }
    if pen.see_through then
      pen.path({ ends[1], tip, ends[2] }, 0.55 * w)
    else
      for _, from in ipairs(ends) do pen.line(from, tip, 0.55 * w) end
      pen.dot(tip, 0.55 * w)
    end
  end
end

function looks.bots(pen, path, w)
  local count, step = divide(path.length, 1.8 * w)
  -- Bots at even distances with a trail of small dots between them.
  local bots, apart = divide(path.length, 20 * w, MAX_PARTS / 5)
  local walk = walker(path)
  for i = 0, count do
    local at = i * step
    local away = math.abs(at % apart - apart / 2)
    if away > 4 * w then pen.dot((walk(at)), 0.7 * w) end
  end
  walk = walker(path)
  for i = 0, bots - 1 do pen.sprite(BOT, (walk((i + 0.5) * apart)), 7 * w) end
end

-- Returns false when there is nothing to draw but a point.
function strokes.draw(style, pen, points, w, closed)
  local path = measure(points)
  if #path.points < 2 then return false end
  looks[style](pen, path, w, closed)
  return true
end

return strokes

-- The geometry of free shapes: dots that are joined by straight lines or by curves.
--
-- A path is a list of points, three for each dot: the handle before it, the dot itself and the handle after it. A handle
-- pulls the line towards itself, as in drawing programs (a cubic Bezier curve). One that lies on its dot does nothing, so
-- a line between two such dots is straight.
local paths = {}

paths.MAX_DOTS = 200
local MAX_PIECES = 800      -- of one outline
local MAX_FILL_PIECES = 160 -- of the outline that the inside is worked out from
local MAX_CROSSINGS = 300
local EPSILON = 1e-6

function paths.count(points) return #points / 3 end

-- The dot with a number, and with a side of -1 or 1 the handle before or after it.
function paths.dot(points, number, side) return points[number * 3 - 1 + (side or 0)] end

local function round(value) return math.floor(value * 100 + 0.5) / 100 end

local function place(points, number, side, x, y)
  points[number * 3 - 1 + side] = { x = round(x), y = round(y) }
end

function paths.copy(points)
  local result = {}
  for i, point in ipairs(points) do result[i] = { x = point.x, y = point.y } end
  return result
end

local function apart(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

function paths.has_handle(points, number, side)
  return apart(paths.dot(points, number, side), paths.dot(points, number)) > 0.005
end

function paths.is_curved(points, number)
  return paths.has_handle(points, number, -1) or paths.has_handle(points, number, 1)
end

-- Whether the two handles of a dot lie on one line through it, so that the curve runs through without a corner.
function paths.is_smooth(points, number)
  if not (paths.has_handle(points, number, -1) and paths.has_handle(points, number, 1)) then return false end
  local before, dot, after = paths.dot(points, number, -1), paths.dot(points, number), paths.dot(points, number, 1)
  local x1, y1, x2, y2 = dot.x - before.x, dot.y - before.y, after.x - dot.x, after.y - dot.y
  return (x1 * x2 + y1 * y2) / (apart(before, dot) * apart(dot, after)) > 0.99
end

-- Changing ---------------------------------------------------------------------------------------------------------------

function paths.add(points, at)
  for _ = 1, 3 do points[#points + 1] = { x = at.x, y = at.y } end
end

function paths.make_corner(points, number)
  local dot = paths.dot(points, number)
  for side = -1, 1, 2 do place(points, number, side, dot.x, dot.y) end
end

-- Gives a dot the handles that carry the line smoothly from the dot before it to the one after it.
function paths.make_curve(points, number, closed)
  local count, dot = paths.count(points), paths.dot(points, number)
  local before = number > 1 and number - 1 or closed and count or nil
  local after = number < count and number + 1 or closed and 1 or nil
  before, after = before and paths.dot(points, before), after and paths.dot(points, after)
  paths.make_corner(points, number)
  if not before and not after then return end
  local x, y = (after or dot).x - (before or dot).x, (after or dot).y - (before or dot).y
  local length = math.sqrt(x * x + y * y)
  if length < EPSILON then
    -- Both neighbors lie in the same place: the curve passes at a right angle to the way there.
    x, y = dot.y - before.y, before.x - dot.x
    length = math.sqrt(x * x + y * y)
    if length < EPSILON then return end
  end
  if before then
    local reach = apart(before, dot) / 3 / length
    place(points, number, -1, dot.x - x * reach, dot.y - y * reach)
  end
  if after then
    local reach = apart(after, dot) / 3 / length
    place(points, number, 1, dot.x + x * reach, dot.y + y * reach)
  end
end

-- Pulls out both handles of a dot at once, one to a position and the other the opposite way.
function paths.pull(points, number, at)
  local dot = paths.dot(points, number)
  place(points, number, 1, at.x, at.y)
  place(points, number, -1, 2 * dot.x - at.x, 2 * dot.y - at.y)
end

function paths.move_dot(points, number, dx, dy)
  for side = -1, 1 do
    local point = paths.dot(points, number, side)
    place(points, number, side, point.x + dx, point.y + dy)
  end
end

-- Moves one handle. With keep_smooth the other one turns along and keeps its length.
function paths.move_handle(points, number, side, at, keep_smooth)
  place(points, number, side, at.x, at.y)
  if not keep_smooth then return end
  local dot, other = paths.dot(points, number), paths.dot(points, number, -side)
  local length = apart(at, dot)
  if length < 0.01 then return end
  local reach = apart(other, dot) / length
  place(points, number, -side, dot.x - (at.x - dot.x) * reach, dot.y - (at.y - dot.y) * reach)
end

function paths.remove_dot(points, number)
  for _ = 1, 3 do table.remove(points, number * 3 - 2) end
end

local function between(a, b, t) return { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t } end

-- The four points that make the line after a dot.
local function piece(points, number)
  local following = number < paths.count(points) and number + 1 or 1
  return paths.dot(points, number), paths.dot(points, number, 1), paths.dot(points, following, -1), paths.dot(points, following), following
end

local function piece_count(points, closed)
  return paths.count(points) - (closed and 0 or 1)
end

local function is_straight(points, number)
  local _, _, _, _, following = piece(points, number)
  return not paths.has_handle(points, number, 1) and not paths.has_handle(points, following, -1)
end

-- Puts a new dot on the line after a dot, without changing how the line runs. Returns its number.
function paths.split(points, number, t)
  local a, b, c, d, following = piece(points, number)
  if is_straight(points, number) then
    local at = between(a, d, t)
    for _ = 1, 3 do table.insert(points, number * 3 + 1, { x = round(at.x), y = round(at.y) }) end
    return number + 1
  end
  local ab, bc, cd = between(a, b, t), between(b, c, t), between(c, d, t)
  local before, after = between(ab, bc, t), between(bc, cd, t)
  local at = between(before, after, t)
  place(points, number, 1, ab.x, ab.y)
  place(points, following, -1, cd.x, cd.y)
  for i, point in ipairs({ before, at, after }) do table.insert(points, number * 3 + i, { x = round(point.x), y = round(point.y) }) end
  return number + 1
end

-- Reading ----------------------------------------------------------------------------------------------------------------

local function on_curve(a, b, c, d, t)
  local s = 1 - t
  local wa, wb, wc, wd = s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t
  return { x = a.x * wa + b.x * wb + c.x * wc + d.x * wd, y = a.y * wa + b.y * wb + c.y * wc + d.y * wd }
end

-- How many straight pieces a curve takes to look round.
local function steps(points, number, tolerance, most)
  if is_straight(points, number) then return 1 end
  local a, b, c, d = piece(points, number)
  local x = math.max(math.abs(a.x - 2 * b.x + c.x), math.abs(b.x - 2 * c.x + d.x))
  local y = math.max(math.abs(a.y - 2 * b.y + c.y), math.abs(b.y - 2 * c.y + d.y))
  local bend = math.sqrt(x * x + y * y)
  return math.max(math.min(2, most), math.min(most, math.ceil(math.sqrt(0.75 * bend / tolerance))))
end

-- The path as a list of corners. A closed one ends where it starts.
local function flatten(points, closed, tolerance, budget)
  local pieces = piece_count(points, closed)
  local most = math.max(1, math.min(48, math.floor(budget / math.max(1, pieces))))
  local first = paths.dot(points, 1)
  local result = { { x = first.x, y = first.y } }
  for number = 1, pieces do
    local a, b, c, d = piece(points, number)
    local count = steps(points, number, tolerance, most)
    for i = 1, count - 1 do result[#result + 1] = on_curve(a, b, c, d, i / count) end
    result[#result + 1] = { x = d.x, y = d.y }
  end
  return result
end

-- width is the width of the line in tiles: a thick line needs less detail than a thin one of the same size.
function paths.outline(points, closed, width)
  return flatten(points, closed, math.max(0.01, width / 12), MAX_PIECES)
end

-- The spot on the line nearest to a position: the number of the dot before it, how far along it is (0 to 1), and how far away.
function paths.nearest(points, closed, at)
  local number, share, away
  for i = 1, piece_count(points, closed) do
    local a, b, c, d = piece(points, i)
    local count = is_straight(points, i) and 1 or 24
    local from = a
    for k = 1, count do
      local to = k == count and d or on_curve(a, b, c, d, k / count)
      local dx, dy = to.x - from.x, to.y - from.y
      local length = dx * dx + dy * dy
      local t = length > 0 and math.max(0, math.min(1, ((at.x - from.x) * dx + (at.y - from.y) * dy) / length)) or 0
      local distance = apart(at, { x = from.x + dx * t, y = from.y + dy * t })
      if not away or distance < away then number, share, away = i, (k - 1 + t) / count, distance end
      from = to
    end
  end
  return number, share, away
end

-- The inside --------------------------------------------------------------------------------------------------------------

-- Heights at which two edges cross each other.
local function add_crossings(edges, heights)
  local found = 0
  for i, one in ipairs(edges) do
    for k = i + 1, #edges do
      local two = edges[k]
      local top, bottom = math.max(one.y1, two.y1), math.min(one.y2, two.y2)
      if bottom - top > EPSILON then
        local before = one.x1 + (top - one.y1) * one.slope - two.x1 - (top - two.y1) * two.slope
        local after = one.x1 + (bottom - one.y1) * one.slope - two.x1 - (bottom - two.y1) * two.slope
        if before * after < 0 then
          heights[#heights + 1] = top + (bottom - top) * before / (before - after)
          found = found + 1
          if found >= MAX_CROSSINGS then return end
        end
      end
    end
  end
end

-- The inside of a closed path as one triangle strip, which is what rendering.draw_polygon takes. It is cut into level bands
-- at every corner, because the shape may be hollow or cross itself. Where it does, every second area is left open.
-- Returns nil when there is no inside.
function paths.fill(points, width)
  local outline = flatten(points, true, math.max(0.02, width / 6), MAX_FILL_PIECES)
  local edges, heights = {}, {}
  for i = 2, #outline do
    local a, b = outline[i - 1], outline[i]
    if a.y > b.y then a, b = b, a end
    if b.y - a.y > EPSILON then edges[#edges + 1] = { x1 = a.x, y1 = a.y, y2 = b.y, slope = (b.x - a.x) / (b.y - a.y) } end
    heights[#heights + 1] = outline[i].y
  end
  add_crossings(edges, heights)
  table.sort(heights)
  local strips, open = {}, {}
  local top = heights[1]
  for _, bottom in ipairs(heights) do
    if bottom - top > EPSILON then
      local middle, sides = (top + bottom) / 2, {}
      for index, edge in ipairs(edges) do
        if edge.y1 < middle and edge.y2 > middle then
          sides[#sides + 1] = {
            index = index, x = edge.x1 + (middle - edge.y1) * edge.slope,
            top = edge.x1 + (top - edge.y1) * edge.slope, bottom = edge.x1 + (bottom - edge.y1) * edge.slope
          }
        end
      end
      table.sort(sides, function(a, b) if a.x ~= b.x then return a.x < b.x end return a.index < b.index end)
      local still_open = {}
      for i = 1, #sides - 1, 2 do
        local left, right = sides[i], sides[i + 1]
        -- A band that goes on where one above it ended makes its strip longer.
        local strip
        for _, candidate in ipairs(open) do
          if not candidate.taken and math.abs(candidate.left - left.top) < 1e-4 and math.abs(candidate.right - right.top) < 1e-4 then
            strip = candidate
            strip.taken = true
            break
          end
        end
        if not strip then
          strip = { corners = { { x = left.top, y = top }, { x = right.top, y = top } } }
          strips[#strips + 1] = strip.corners
        end
        strip.corners[#strip.corners + 1] = { x = left.bottom, y = bottom }
        strip.corners[#strip.corners + 1] = { x = right.bottom, y = bottom }
        still_open[#still_open + 1] = { corners = strip.corners, left = left.bottom, right = right.bottom }
      end
      open, top = still_open, bottom
    end
  end
  -- Strips are joined by naming the last corner and the next first one twice, which makes triangles without any area.
  local result
  for _, strip in ipairs(strips) do
    if not result then result = {}
    else
      result[#result + 1] = result[#result]
      result[#result + 1] = strip[1]
    end
    for _, corner in ipairs(strip) do result[#result + 1] = corner end
  end
  return result
end

return paths

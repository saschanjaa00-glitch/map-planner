-- Takes a part out of a drawing, for the eraser with Shift held.
--
-- A drawing that has lost a part becomes a shape of the type "cut". It is still one drawing, made of what is left:
--   points   the points of all remaining lines, one line after the other
--   pieces   one entry for each of those lines:
--              count    how many of the points belong to it
--              closed   true for an outline that is still whole. Its last point is the first one again
--              head     the length of the arrowhead at its last point, if it has one
--              thin     true for the thinner lines inside a ready-made shape
--   inside   what is left of a filled inside, or nil: { x, y, rows }. x and y say how far it has been moved since.
--            A row is { height, left, right, left, right, ... }: the parts of that height that are filled. Between two rows
--            the sides are straight. Rows never change once they are made, so copies of a shape may share them.
local paths = require("scripts.paths")
local shapes = require("scripts.shapes")
local strokes = require("scripts.strokes")

local cutting = {}

local CIRCLE_CORNERS = 96
local BESIDE = 0.002     -- how far above and below a corner the rows lie, since the width may jump there
local MAX_ROWS = 1200    -- of one inside. Beyond that it gets a little coarser
local MAX_STRIP = 800    -- corners of one polygon
-- Where the rows of a round hole lie, in shares of its radius.
local HOLE_ROWS = { -1, -0.97, -0.88, -0.72, -0.5, -0.25, 0, 0.25, 0.5, 0.72, 0.88, 0.97, 1 }

local function round(value) return math.floor(value * 100 + 0.5) / 100 end

local function apart(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

-- The part of the way from a to b that lies within a distance of the way from p to q, as two shares. nil when none does.
-- What lies that near is a round-ended bar without any hollow, so it is always one part.
local function covered(a, b, p, q, distance)
  local dx, dy = b.x - a.x, b.y - a.y
  local way = dx * dx + dy * dy
  local low, high
  local function widen(from, to)
    if from <= to and to >= 0 and from <= 1 then
      low, high = math.min(low or 1, math.max(0, from)), math.max(high or 0, math.min(1, to))
    end
  end
  local function near_end(c)
    local x, y = a.x - c.x, a.y - c.y
    local away = x * x + y * y - distance * distance
    if way < 1e-12 then
      if away <= 0 then widen(0, 1) end
      return
    end
    local half = x * dx + y * dy
    local root = half * half - way * away
    if root < 0 then return end
    root = math.sqrt(root)
    widen((-half - root) / way, (-half + root) / way)
  end
  near_end(p)
  local length = apart(p, q)
  if length > 0 then
    near_end(q)
    local ux, uy = (q.x - p.x) / length, (q.y - p.y) / length
    local from, to = 0, 1
    local function between(start, change, least, most)
      if math.abs(change) < 1e-9 then
        if start < least or start > most then from, to = 1, 0 end
        return
      end
      local one, two = (least - start) / change, (most - start) / change
      from, to = math.max(from, math.min(one, two)), math.min(to, math.max(one, two))
    end
    local x, y = a.x - p.x, a.y - p.y
    between(x * ux + y * uy, dx * ux + dy * uy, 0, length)
    between(y * ux - x * uy, dy * ux - dx * uy, -distance, distance)
    widen(from, to)
  end
  return low, high
end

-- Rows -------------------------------------------------------------------------------------------------------------------

local function overlap(a, i, b, k) return a[i + 1] > b[k] and b[k + 1] > a[i] end

-- What is filled between two rows, as a list of { top left, top right, bottom left, bottom right }. Where one part turns
-- into two, the hollow between them starts in a point. A part without a counterpart ends in a point.
local function bands(top, bottom)
  local list = {}
  if #top == #bottom then
    for i = 2, #top, 2 do list[#list + 1] = { top[i], top[i + 1], bottom[i], bottom[i + 1] } end
    return list
  end
  -- The share of part i of one row that belongs to part k of the other.
  local function share(a, i, b, k)
    local left, right = a[i], a[i + 1]
    if k > 2 and overlap(a, i, b, k - 2) then left = math.max(left, math.min(right, (b[k - 1] + b[k]) / 2)) end
    if k + 2 < #b and overlap(a, i, b, k + 2) then right = math.min(right, math.max(left, (b[k + 1] + b[k + 2]) / 2)) end
    return left, right
  end
  local met = {}
  for i = 2, #top, 2 do
    local alone = true
    for k = 2, #bottom, 2 do
      if overlap(top, i, bottom, k) then
        alone, met[k] = false, true
        local a, b = share(top, i, bottom, k)
        local c, d = share(bottom, k, top, i)
        list[#list + 1] = { a, b, c, d }
      end
    end
    if alone then
      local middle = (top[i] + top[i + 1]) / 2
      list[#list + 1] = { top[i], top[i + 1], middle, middle }
    end
  end
  for k = 2, #bottom, 2 do
    if not met[k] then
      local middle = (bottom[k] + bottom[k + 1]) / 2
      list[#list + 1] = { middle, middle, bottom[k], bottom[k + 1] }
    end
  end
  return list
end

-- The row at a height between two others.
local function row_between(top, bottom, height)
  local share = (height - top[1]) / (bottom[1] - top[1])
  local parts = {}
  for _, band in ipairs(bands(top, bottom)) do
    parts[#parts + 1] = { band[1] + (band[3] - band[1]) * share, band[2] + (band[4] - band[2]) * share }
  end
  table.sort(parts, function(a, b) return a[1] < b[1] end)
  local row = { height }
  for _, part in ipairs(parts) do
    if #row > 1 and part[1] <= row[#row] + 1e-6 then row[#row] = math.max(row[#row], part[2])
    else row[#row + 1], row[#row + 2] = part[1], part[2] end
  end
  return row
end

-- Leaves out the rows that lie on straight sides between their neighbors anyway.
local MAX_SKIPPED = 12
local function thin_out(rows, tolerance)
  if #rows < 3 then return rows end
  local function fits(from, to)
    local a, b = rows[from], rows[to]
    if #a ~= #b then return false end
    for i = from + 1, to - 1 do
      local row = rows[i]
      if #row ~= #a then return false end
      local share = (row[1] - a[1]) / (b[1] - a[1])
      for k = 2, #row do
        if math.abs(a[k] + (b[k] - a[k]) * share - row[k]) > tolerance then return false end
      end
    end
    return true
  end
  local result, last = { rows[1] }, 1
  for i = 2, #rows - 1 do
    if i + 1 - last > MAX_SKIPPED or not fits(last, i + 1) then result[#result + 1], last = rows[i], i end
  end
  result[#result + 1] = rows[#rows]
  return result
end

-- Nothing is filled above the first part and below the last one.
local function trim(rows)
  local first, last = 1, #rows
  while first <= last and #rows[first] == 1 do first = first + 1 end
  while last >= first and #rows[last] == 1 do last = last - 1 end
  if first == 1 and last == #rows then return rows end
  local kept = {}
  for i = first, last do kept[#kept + 1] = rows[i] end
  return kept
end

-- The inside of a closed outline. Where it crosses itself, every second area is left open.
local function rows_of(outline, extra)
  local heights = {}
  for _, point in ipairs(outline) do heights[#heights + 1] = point.y end
  table.sort(heights)
  local top, bottom = heights[1], heights[#heights]
  for i = 1, extra do heights[#heights + 1] = top + (bottom - top) * i / (extra + 1) end
  table.sort(heights)
  local rows = {}
  local function add(height)
    if height <= top or height >= bottom or #rows > 0 and height - rows[#rows][1] < 0.001 then return end
    local sides, last = {}, outline[#outline]
    for _, point in ipairs(outline) do
      if (point.y > height) ~= (last.y > height) then
        sides[#sides + 1] = point.x + (last.x - point.x) * (height - point.y) / (last.y - point.y)
      end
      last = point
    end
    table.sort(sides)
    local row = { height }
    for i = 1, #sides - 1, 2 do row[#row + 1], row[#row + 2] = sides[i], sides[i + 1] end
    rows[#rows + 1] = row
  end
  for _, height in ipairs(heights) do
    add(height - BESIDE)
    add(height + BESIDE)
  end
  return trim(thin_out(rows, 0.002))
end

local function without(row, left, right)
  local result, changed = { row[1] }, false
  for i = 2, #row, 2 do
    local a, b = row[i], row[i + 1]
    if right <= a or left >= b then result[#result + 1], result[#result + 2] = a, b
    else
      changed = true
      if left - a > 0.005 then result[#result + 1], result[#result + 2] = a, left end
      if b - right > 0.005 then result[#result + 1], result[#result + 2] = right, b end
    end
  end
  return result, changed
end

-- The rows that are left after a sweep. nil when it takes nothing.
local function cut_rows(rows, p, q, radius)
  local first, last = rows[1], rows[#rows]
  local top, bottom = math.min(p.y, q.y) - radius, math.max(p.y, q.y) + radius
  if not first or bottom < first[1] or top > last[1] then return nil end
  local heights = { top - 2 * BESIDE, bottom + 2 * BESIDE }
  for _, share in ipairs(HOLE_ROWS) do
    heights[#heights + 1] = p.y + share * radius
    if q.y ~= p.y then heights[#heights + 1] = q.y + share * radius end
  end
  local count = math.min(40, math.floor((bottom - top) / radius * 2))
  for i = 1, count do heights[#heights + 1] = top + (bottom - top) * i / (count + 1) end
  table.sort(heights)

  local left, right = math.min(p.x, q.x) - radius - 1, math.max(p.x, q.x) + radius + 1
  -- Only the rows around the sweep change, from the last one above it to the first one below.
  local from_row, to_row = 1, #rows
  while from_row < #rows and rows[from_row + 1][1] < heights[1] do from_row = from_row + 1 end
  while to_row > 1 and rows[to_row - 1][1] > heights[#heights] do to_row = to_row - 1 end
  local result, changed = {}, false
  local function add(row)
    if row[1] >= top and row[1] <= bottom then
      local from, to = covered({ x = left, y = row[1] }, { x = right, y = row[1] }, p, q, radius)
      if from and to > from then
        local cut
        row, cut = without(row, left + (right - left) * from, left + (right - left) * to)
        changed = changed or cut
      end
    end
    result[#result + 1] = row
  end
  local next_height = 1
  for i = from_row, to_row do
    local row, above = rows[i], i > from_row and rows[i - 1] or nil
    while heights[next_height] and heights[next_height] < row[1] - 0.001 do
      local height = heights[next_height]
      if above and height > above[1] + 0.001 and height > result[#result][1] + 0.001 then add(row_between(above, row, height)) end
      next_height = next_height + 1
    end
    add(row)
  end
  if not changed then return nil end
  local tolerance = math.max(0.004, radius / 40)
  local new = {}
  for i = 1, from_row - 1 do new[i] = rows[i] end
  for _, row in ipairs(thin_out(result, tolerance)) do
    local rounded = { math.floor(row[1] * 1000 + 0.5) / 1000 }
    for k = 2, #row do rounded[k] = round(row[k]) end
    new[#new + 1] = rounded
  end
  for i = to_row + 1, #rows do new[#new + 1] = rows[i] end
  while #new > MAX_ROWS and tolerance < radius do
    tolerance = tolerance * 2
    new = thin_out(new, tolerance)
  end
  return trim(new)
end

-- The inside as triangle strips, which is what rendering.draw_polygon takes.
function cutting.strips(inside)
  local strips, strip = {}, nil
  local function corner(x, y) strip[#strip + 1] = { x = x + inside.x, y = y + inside.y } end
  local chains, open = {}, {}
  for i = 2, #inside.rows do
    local top, bottom = inside.rows[i - 1], inside.rows[i]
    local still_open = {}
    for _, band in ipairs(bands(top, bottom)) do
      -- A band that goes on where one above it ended makes its strip longer.
      local chain
      for _, candidate in ipairs(open) do
        if candidate.left == band[1] and candidate.right == band[2] then chain = candidate break end
      end
      if not chain or #chain.corners > MAX_STRIP / 2 then
        chain = { corners = { { band[1], top[1] }, { band[2], top[1] } } }
        chains[#chains + 1] = chain.corners
      end
      local corners = chain.corners
      corners[#corners + 1] = { band[3], bottom[1] }
      corners[#corners + 1] = { band[4], bottom[1] }
      still_open[#still_open + 1] = { corners = corners, left = band[3], right = band[4] }
    end
    open = still_open
  end
  -- Strips are joined by naming the last corner and the next first one twice, which makes triangles without any area.
  for _, chain in ipairs(chains) do
    if not strip or #strip + #chain + 2 > MAX_STRIP then
      strip = {}
      strips[#strips + 1] = strip
    else
      strip[#strip + 1] = strip[#strip]
      corner(chain[1][1], chain[1][2])
    end
    for _, at in ipairs(chain) do corner(at[1], at[2]) end
  end
  return strips
end

function cutting.is_inside(inside, position)
  local x, y = position.x - inside.x, position.y - inside.y
  for i = 2, #inside.rows do
    local top, bottom = inside.rows[i - 1], inside.rows[i]
    if y >= top[1] and y <= bottom[1] and bottom[1] > top[1] then
      local row = row_between(top, bottom, y)
      for k = 2, #row, 2 do
        if x >= row[k] and x <= row[k + 1] then return true end
      end
      return false
    end
  end
  return false
end

-- Lines ------------------------------------------------------------------------------------------------------------------

local function closed_line(outline)
  outline[#outline + 1] = outline[1]
  return { points = outline, closed = true }
end

-- The length of an arrowhead.
function cutting.arrowhead(width, length) return math.min(width / 32 * 5, length * 0.6) end

-- The lines and the inside a shape is made of.
local function parts(shape)
  local kind, points = shape.type, shape.points
  local outline
  if kind == "cut" then
    local lines, at = {}, 0
    for i, piece in ipairs(shape.pieces) do
      local line = { points = {}, closed = piece.closed, head = piece.head, thin = piece.thin }
      for k = 1, piece.count do line.points[k] = points[at + k] end
      lines[i], at = line, at + piece.count
    end
    return lines, shape.inside
  elseif kind == "free" or kind == "line" then return { { points = points } }
  elseif kind == "arrow" then
    local length = apart(points[1], points[2])
    return { { points = points, head = length > 0 and cutting.arrowhead(shape.width, length) or nil } }
  elseif kind == "square" then
    local a, b = points[1], points[2]
    outline = { { x = a.x, y = a.y }, { x = b.x, y = a.y }, { x = b.x, y = b.y }, { x = a.x, y = b.y } }
  elseif kind == "circle" then
    local middle, radius = points[1], apart(points[1], points[2])
    outline = {}
    for i = 1, CIRCLE_CORNERS do
      local angle = 2 * math.pi * i / CIRCLE_CORNERS
      outline[i] = { x = middle.x + math.cos(angle) * radius, y = middle.y + math.sin(angle) * radius }
    end
  elseif kind == "preset" then outline = shapes.outline(shape.preset, points[1], points[2])
  elseif kind == "path" then
    outline = paths.outline(points, shape.closed, shape.width / 32)
    if not shape.closed then return { { points = outline } } end
    if #outline > 1 and apart(outline[1], outline[#outline]) < 1e-6 then outline[#outline] = nil end
  else
    return nil -- words and icons
  end
  local inside
  if shape.filled then inside = { x = 0, y = 0, rows = rows_of(outline, kind == "path" and 64 or 0) } end
  local lines = {}
  if kind == "preset" then
    for _, line in ipairs(shapes.lines(shape.preset, points[1], points[2])) do lines[#lines + 1] = { points = line, thin = true } end
  end
  lines[#lines + 1] = closed_line(outline)
  return lines, inside
end

local function length_of(points)
  local length = 0
  for i = 2, #points do length = length + apart(points[i - 1], points[i]) end
  return length
end

-- Adds what is left of a line to a list. Returns true when the sweep takes some of it.
local function cut_line(line, p, q, radius, width, result)
  local points, head, changed = line.points, line.head, false
  if #points == 1 then
    if covered(points[1], points[1], p, q, radius + width / 2) then return true end
    result[#result + 1] = line
    return false
  end
  if head then
    local tip, before = points[#points], points[#points - 1]
    local length = apart(before, tip)
    local share = math.min(1, head / math.max(length, 1e-6))
    local base = { x = tip.x + (before.x - tip.x) * share, y = tip.y + (before.y - tip.y) * share }
    if covered(base, tip, p, q, radius + head * 0.25) then
      -- An arrowhead goes as a whole.
      changed, head = true, nil
      local shaft = {}
      for i = 1, #points - 1 do shaft[i] = points[i] end
      shaft[#shaft + 1] = base
      points = shaft
    end
  end
  local distance = radius + width * math.min(2, strokes.reach(line.look))
  local pieces, piece = {}, {}
  local function finish(at_end)
    if #piece > 1 and length_of(piece) > math.max(0.02, width / 8) then
      pieces[#pieces + 1] = { points = piece, thin = line.thin, head = at_end and head or nil, at_end = at_end }
    end
    piece = {}
  end
  local starts_whole
  for i = 2, #points do
    local a, b = points[i - 1], points[i]
    local from, to = covered(a, b, p, q, distance)
    if from and to - from < 1e-9 then from = nil end -- it only brushes past
    if #piece == 0 and (not from or from > 0) then piece[1] = a end
    if i == 2 then starts_whole = #piece > 0 end
    if not from then piece[#piece + 1] = b else
      changed = true
      if from > 0 then piece[#piece + 1] = { x = a.x + (b.x - a.x) * from, y = a.y + (b.y - a.y) * from } end
      finish(false)
      if to < 1 then piece = { { x = a.x + (b.x - a.x) * to, y = a.y + (b.y - a.y) * to }, b } end
    end
  end
  if not changed then
    result[#result + 1] = line
    return false
  end
  finish(true)
  -- An outline starts somewhere, but that is no gap.
  local first, last = pieces[1], pieces[#pieces]
  if line.closed and #pieces > 1 and starts_whole and last.at_end and apart(first.points[1], last.points[#last.points]) < 1e-6 then
    for i = 2, #first.points do last.points[#last.points + 1] = first.points[i] end
    table.remove(pieces, 1)
  end
  for _, left in ipairs(pieces) do result[#result + 1] = left end
  return true
end

-- Whether the eraser can take a part of such a shape. Words and icons stay whole.
function cutting.can_cut(shape) return shape.type ~= "text" and shape.type ~= "icon" end

-- What is left of a shape when a round eraser sweeps from p to q: a new shape, or false when it is all gone. nil when the
-- sweep takes nothing of it.
function cutting.cut(shape, p, q, radius)
  local lines, inside = parts(shape)
  if not lines then return nil end
  local width, left, changed = shape.width / 32, {}, false
  for _, line in ipairs(lines) do
    line.look = not line.thin and shape.line or nil
    if cut_line(line, p, q, radius, line.thin and width * 0.6 or width, left) then changed = true end
  end
  if inside then
    local x, y = inside.x, inside.y
    local rows = cut_rows(inside.rows, { x = p.x - x, y = p.y - y }, { x = q.x - x, y = q.y - y }, radius)
    if rows then
      changed = true
      inside = #rows > 1 and { x = x, y = y, rows = rows } or nil
    end
  end
  if not changed then return nil end
  if #left == 0 and not inside then return false end
  local points, pieces = {}, {}
  for i, line in ipairs(left) do
    for _, point in ipairs(line.points) do points[#points + 1] = { x = round(point.x), y = round(point.y) } end
    pieces[i] = { count = #line.points, closed = line.closed, head = line.head, thin = line.thin }
  end
  return {
    type = "cut", surface = shape.surface, points = points, pieces = pieces, inside = inside, color = shape.color, width = shape.width,
    line = shape.line, filled = inside ~= nil, fill = inside and shape.fill or nil, opacity = shape.opacity, objects = {}
  }
end

-- Calls visit(points, piece) for every line of a cut shape.
function cutting.each_line(shape, visit)
  local at = 0
  for _, piece in ipairs(shape.pieces) do
    local points = {}
    for i = 1, piece.count do points[i] = shape.points[at + i] end
    at = at + piece.count
    visit(points, piece)
  end
end

return cutting

-- Turns stored shapes into render objects, and answers geometry questions about them.
--
-- A shape is plain data:
--   type     "free", "line", "arrow", "square", "circle", "preset", "path", "cut", "text" or "icon"
--   surface  surface index
--   points   list of {x, y}. free: the whole stroke. line and arrow: start, end. square: two corners.
--            circle and preset: the middle and a point on the edge. text and icon: the middle.
--            path: three for each dot, see paths.lua. cut: what the eraser has left, see cutting.lua
--   color    {r, g, b, a}
--   width    line width in pixels (32 per tile)
--   line     how the line looks, one of strokes.STYLES. nil when it is solid
--   filled   square, circle, preset and closed path only
--   closed   path only, whether the last dot is joined to the first
--   fill     the color of the inside, like color. nil when it is the same as the border
--   preset   preset only, the name of a ready-made shape in shapes.lua
--   sprite   icon only, a sprite path such as "item/iron-plate"
--   text     text only, the words
--   size     icon and text, the height in tiles
--   opacity  of the plan it is on, below 1. nil when it is not see-through
--   objects  the LuaRenderObjects that show it
--   simple   true when it shows as a solid line for now, because its plan has grown very heavy
--   box      the box around it, set once the shape is part of a plan
local color = require("scripts.color")
local cutting = require("scripts.cutting")
local paths = require("scripts.paths")
local shapes = require("scripts.shapes")
local strokes = require("scripts.strokes")

local drawing = {}

local FILL_ALPHA = 0.35
local MIN_CHART_WIDTH = 16 -- half a tile, so that a thin line drawn up close can still be found on the map
local CIRCLE_CORNERS = 64 -- of a circle whose line is not solid
local FONT_HEIGHT = 18 -- of the font the game uses for words in the world, in pixels
local MISSING_SPRITE = "utility/questionmark"

function drawing.distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function distance_to_segment(p, a, b)
  local dx, dy = b.x - a.x, b.y - a.y
  local length = dx * dx + dy * dy
  if length == 0 then return drawing.distance(p, a) end
  local t = math.max(0, math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
  return drawing.distance(p, { x = a.x + t * dx, y = a.y + t * dy })
end

local function corners(shape)
  local a, b = shape.points[1], shape.points[2]
  return { x = math.min(a.x, b.x), y = math.min(a.y, b.y) }, { x = math.max(a.x, b.x), y = math.max(a.y, b.y) }
end

-- Rendering ------------------------------------------------------------------------------------------------------------

-- A render object shows either in the world or on the map, never in both. So each part is drawn twice: once without a
-- render mode, which means the world, and once for the map ("chart").
local function fade(params, opacity)
  local c = params.color
  if c then params.color = { r = c.r * opacity, g = c.g * opacity, b = c.b * opacity, a = (c.a or 1) * opacity }
  else params.tint = { r = opacity, g = opacity, b = opacity, a = opacity } end
end

local function each_view(shape, force, viewers, on_ground, draw)
  for _, chart in ipairs({ false, true }) do
    local seen_by = chart and viewers or on_ground or viewers
    local function common(params)
      params.surface = shape.surface
      params.forces = { force }
      params.players = seen_by
      -- An empty player list means "everyone" to the game. Only when nobody at all wants to see the plan is the object
      -- switched off; who sees it is otherwise decided by the player list alone.
      params.visible = #seen_by > 0
      if chart then params.render_mode = "chart" end
      if shape.opacity then fade(params, shape.opacity) end
      return params
    end
    draw(common, chart and math.max(shape.width or 0, MIN_CHART_WIDTH) or shape.width)
  end
end

local function add_line(shape, common, from, to, width)
  shape.objects[#shape.objects + 1] = rendering.draw_line(common({ color = shape.color, width = width, from = from, to = to }))
end

-- A dot as wide as the line, which closes the gap where two pieces of a stroke meet at an angle.
local function add_dot(shape, common, at, width)
  shape.objects[#shape.objects + 1] = rendering.draw_circle(common({ color = shape.color, radius = width / 64, filled = true, target = at }))
end

local function turns(a, b, c)
  local x1, y1, x2, y2 = b.x - a.x, b.y - a.y, c.x - b.x, c.y - b.y
  local lengths = math.sqrt((x1 * x1 + y1 * y1) * (x2 * x2 + y2 * y2))
  return lengths > 0 and (x1 * x2 + y1 * y2) / lengths < 0.97
end

local renderers = {}

-- What the eraser has left of a circle or a curve has many corners, which a strip joins without a seam.
local function add_path(shape, common, points, width)
  local strips = (shape.opacity or shape.type == "cut") and strokes.strips(points, width / 32)
  if strips then
    for _, strip in ipairs(strips) do
      shape.objects[#shape.objects + 1] = rendering.draw_polygon(common({ color = shape.color, vertices = strip }))
    end
    return
  end
  add_dot(shape, common, points[1], width)
  for i = 2, #points do
    add_line(shape, common, points[i - 1], points[i], width)
    if i == #points or turns(points[i - 1], points[i], points[i + 1]) then add_dot(shape, common, points[i], width) end
  end
end

local function add_sprite(shape, common, sprite, at, size)
  local function draw(name) return rendering.draw_sprite(common({ sprite = name, target = at, sprite_width = size, sprite_height = size })) end
  -- The game calls some paths valid and then refuses to draw them, such as those to a file.
  local drawn, object = false, nil
  if helpers.is_valid_sprite_path(sprite) then drawn, object = pcall(draw, sprite) end
  shape.objects[#shape.objects + 1] = drawn and object or draw(MISSING_SPRITE)
end

-- The line of a shape in the look it has. closed means that the last point is the first one again.
local function add_stroke(shape, common, points, width, closed)
  if shape.line and not shape.simple then
    local pen = {
      see_through = shape.opacity ~= nil,
      path = function(piece, w) add_path(shape, common, piece, w * 32) end,
      line = function(from, to, w) add_line(shape, common, from, to, w * 32) end,
      dot = function(at, w) add_dot(shape, common, at, w * 32) end,
      sprite = function(sprite, at, size) add_sprite(shape, common, sprite, at, size) end
    }
    if strokes.draw(shape.line, pen, points, width / 32, closed) then return end
  end
  add_path(shape, common, points, width)
end

function renderers.free(shape, common, width)
  add_stroke(shape, common, shape.points, width)
end

function renderers.preset(shape, common, width)
  local middle, edge = shape.points[1], shape.points[2]
  if shape.filled then
    shape.objects[#shape.objects + 1] = rendering.draw_polygon(common({
      color = color.see_through(shape.fill or shape.color, FILL_ALPHA), vertices = shapes.fill(shape.preset, middle, edge)
    }))
  end
  for _, line in ipairs(shapes.lines(shape.preset, middle, edge)) do add_path(shape, common, line, width * 0.6) end
  local outline = shapes.outline(shape.preset, middle, edge)
  outline[#outline + 1] = outline[1]
  add_stroke(shape, common, outline, width, true)
end

function renderers.path(shape, common, width)
  if shape.filled and shape.closed then
    local strip = paths.fill(shape.points, shape.width / 32)
    if strip then
      shape.objects[#shape.objects + 1] = rendering.draw_polygon(common({
        color = color.see_through(shape.fill or shape.color, FILL_ALPHA), vertices = strip
      }))
    end
  end
  add_stroke(shape, common, paths.outline(shape.points, shape.closed, shape.width / 32), width, shape.closed)
end

function renderers.line(shape, common, width)
  if shape.line then return add_stroke(shape, common, shape.points, width) end
  add_line(shape, common, shape.points[1], shape.points[2], width)
end

-- head is the length of the arrowhead, for an arrow that has lost a part of its line.
function renderers.arrow(shape, common, width, points, head)
  points = points or shape.points
  local from, tip = points[1], points[#points]
  local length = drawing.distance(from, tip)
  if length == 0 then return end
  local dx, dy = (tip.x - from.x) / length, (tip.y - from.y) / length
  head = math.min(head and head * width / shape.width or cutting.arrowhead(width, length), length)
  local half = head * 0.45
  local base = { x = tip.x - dx * head, y = tip.y - dy * head }
  -- The line runs a little into the head, so no gap shows between the two. In a see-through arrow that would show.
  local into = shape.opacity and 0 or head * 0.1
  if shape.line then add_stroke(shape, common, { from, base }, width)
  else add_line(shape, common, from, { x = base.x + dx * into, y = base.y + dy * into }, math.min(width, half * 32)) end
  shape.objects[#shape.objects + 1] = rendering.draw_polygon(common({
    color = shape.color,
    vertices = {
      tip,
      { x = base.x - dy * half, y = base.y + dx * half },
      { x = base.x + dy * half, y = base.y - dx * half }
    }
  }))
end

function renderers.cut(shape, common, width)
  if shape.inside then
    for _, strip in ipairs(cutting.strips(shape.inside)) do
      shape.objects[#shape.objects + 1] = rendering.draw_polygon(common({
        color = color.see_through(shape.fill or shape.color, FILL_ALPHA), vertices = strip
      }))
    end
  end
  cutting.each_line(shape, function(points, piece)
    if piece.head then renderers.arrow(shape, common, width, points, piece.head)
    elseif piece.thin then add_path(shape, common, points, width * 0.6)
    else add_stroke(shape, common, points, width, piece.closed) end
  end)
end

function renderers.square(shape, common, width)
  local left_top, right_bottom = corners(shape)
  if shape.filled then
    shape.objects[#shape.objects + 1] = rendering.draw_rectangle(common({
      color = color.see_through(shape.fill or shape.color, FILL_ALPHA), filled = true, left_top = left_top, right_bottom = right_bottom
    }))
  end
  if shape.line then
    local a, b = left_top, right_bottom
    return add_stroke(shape, common, { a, { x = b.x, y = a.y }, b, { x = a.x, y = b.y }, a }, width, true)
  end
  shape.objects[#shape.objects + 1] = rendering.draw_rectangle(common({
    color = shape.color, width = width, filled = false, left_top = left_top, right_bottom = right_bottom
  }))
end

function renderers.circle(shape, common, width)
  local radius = drawing.distance(shape.points[1], shape.points[2])
  if shape.filled then
    shape.objects[#shape.objects + 1] = rendering.draw_circle(common({
      color = color.see_through(shape.fill or shape.color, FILL_ALPHA), filled = true, radius = radius, target = shape.points[1]
    }))
  end
  if shape.line then
    local points, middle = {}, shape.points[1]
    for i = 0, CIRCLE_CORNERS do
      local angle = i / CIRCLE_CORNERS * 2 * math.pi
      points[#points + 1] = { x = middle.x + math.cos(angle) * radius, y = middle.y + math.sin(angle) * radius }
    end
    return add_stroke(shape, common, points, width, true)
  end
  shape.objects[#shape.objects + 1] = rendering.draw_circle(common({
    color = shape.color, width = width, filled = false, radius = radius, target = shape.points[1]
  }))
end

function renderers.text(shape, common)
  shape.objects[#shape.objects + 1] = rendering.draw_text(common({
    text = shape.text, color = shape.color, target = shape.points[1], scale = shape.size * 32 / FONT_HEIGHT,
    alignment = "center", vertical_alignment = "middle"
  }))
end

function renderers.icon(shape, common)
  add_sprite(shape, common, shape.sprite, shape.points[1], shape.size)
end

function drawing.is_type(name)
  return renderers[name] ~= nil
end

function drawing.destroy(shape)
  for _, object in pairs(shape.objects or {}) do
    if object.valid then object.destroy() end
  end
  shape.objects = {}
end

-- viewers is the list of LuaPlayers who want to see the shape, on_ground the list of those who want to see it in the world
-- as well. Without that list it is all of them.
function drawing.render(shape, force, viewers, on_ground)
  drawing.destroy(shape)
  if not game.get_surface(shape.surface) then return end
  each_view(shape, force, viewers, on_ground, function(common, width) renderers[shape.type](shape, common, width) end)
end

-- Adds only the newest piece of a stroke that is still being drawn, so a long stroke stays cheap. It is solid until the
-- mouse button is released.
function drawing.render_last_segment(shape, force, viewers, on_ground)
  local points = shape.points
  each_view(shape, force, viewers, on_ground, function(common, width)
    if #points > 1 then add_line(shape, common, points[#points - 1], points[#points], width) end
    if #points == 1 or not shape.opacity then add_dot(shape, common, points[#points], width) end
  end)
end

function drawing.set_viewers(shape, viewers, on_ground)
  for _, object in pairs(shape.objects) do
    if object.valid then
      local seen_by = object.render_mode == "chart" and viewers or on_ground
      if #seen_by > 0 then object.players = seen_by end
      object.visible = #seen_by > 0
    end
  end
end

-- Geometry -------------------------------------------------------------------------------------------------------------

-- Half the width and half the height of an icon or a text. The game doesn't tell how wide a text is, so that is a good guess
-- from the number of letters.
local function half_size(shape)
  if shape.type == "icon" then return shape.size / 2, shape.size / 2 end
  local letters = #shape.text:gsub("[\128-\191]", "")
  return math.max(1, letters) * shape.size * 0.24, shape.size / 2
end

-- The smallest upright box around the shape. Kept with a finished shape, it makes the search for one to erase quick.
function drawing.box(shape)
  local inside = shape.inside
  local first = shape.points[1] or { x = inside.x + inside.rows[1][2], y = inside.y + inside.rows[1][1] }
  local box = { left = first.x, top = first.y, right = first.x, bottom = first.y }
  for _, point in ipairs(shape.points) do
    box.left, box.right = math.min(box.left, point.x), math.max(box.right, point.x)
    box.top, box.bottom = math.min(box.top, point.y), math.max(box.bottom, point.y)
  end
  if shape.type == "icon" or shape.type == "text" then
    local x, y = half_size(shape)
    return { left = first.x - x, top = first.y - y, right = first.x + x, bottom = first.y + y }
  end
  local margin = shape.width / 32 * strokes.reach(shape.line)
  if shape.type == "cut" then
    if inside then
      local rows = inside.rows
      box.top, box.bottom = math.min(box.top, inside.y + rows[1][1]), math.max(box.bottom, inside.y + rows[#rows][1])
      for _, row in ipairs(rows) do
        if #row > 1 then box.left, box.right = math.min(box.left, inside.x + row[2]), math.max(box.right, inside.x + row[#row]) end
      end
    end
    for _, piece in ipairs(shape.pieces) do margin = math.max(margin, (piece.head or 0) * 0.45) end
  end
  if shape.type == "preset" then
    margin = margin + shapes.size(first, shape.points[2])
    box.left, box.right, box.top, box.bottom = first.x, first.x, first.y, first.y
  elseif shape.type == "circle" then
    margin = margin + drawing.distance(first, shape.points[2])
    box.left, box.right, box.top, box.bottom = first.x, first.x, first.y, first.y
  end
  return { left = box.left - margin, top = box.top - margin, right = box.right + margin, bottom = box.bottom + margin }
end

-- Whether a sweep between two positions comes near enough to be worth a closer look.
function drawing.is_near(shape, from, to, reach)
  local box = shape.box
  return math.max(from.x, to.x) >= box.left - reach and math.min(from.x, to.x) <= box.right + reach
    and math.max(from.y, to.y) >= box.top - reach and math.min(from.y, to.y) <= box.bottom + reach
end

-- The part of a straight sweep that runs through the box of a shape, as two shares of its length. nil when it misses.
function drawing.part_in_box(shape, from, to, reach)
  local box, first, last = shape.box, 0, 1
  for _, side in ipairs({ { from.x, to.x, box.left, box.right }, { from.y, to.y, box.top, box.bottom } }) do
    local start, way, low, high = side[1], side[2] - side[1], side[3] - reach, side[4] + reach
    if way == 0 then
      if start < low or start > high then return nil end
    else
      local a, b = (low - start) / way, (high - start) / way
      first, last = math.max(first, math.min(a, b)), math.min(last, math.max(a, b))
    end
  end
  if first > last then return nil end
  return first, last
end

-- Whether a point lies inside a closed outline: a line from it to the right crosses the edge an odd number of times.
local function is_inside(position, outline)
  local inside, last = false, outline[#outline]
  for _, point in ipairs(outline) do
    if (point.y > position.y) ~= (last.y > position.y)
      and position.x < (last.x - point.x) * (position.y - point.y) / (last.y - point.y) + point.x then inside = not inside end
    last = point
  end
  return inside
end

-- The corners of a shape that has to be worked out first. For many questions about the same one, ask for them once.
function drawing.outline(shape)
  if shape.type == "path" then return paths.outline(shape.points, shape.closed, shape.width / 32) end
  return nil
end

-- Whether a point lies on the shape, give or take the reach (in tiles).
function drawing.touches(shape, position, reach, outline)
  local points = shape.points
  if shape.type == "icon" or shape.type == "text" then
    local x, y = half_size(shape)
    return math.abs(position.x - points[1].x) <= x + reach and math.abs(position.y - points[1].y) <= y + reach
  end
  reach = reach + shape.width / 32 * strokes.reach(shape.line)
  if shape.type == "circle" then
    local radius = drawing.distance(points[1], points[2])
    local away = drawing.distance(points[1], position)
    if shape.filled then return away <= radius + reach end
    return math.abs(away - radius) <= reach
  end
  if shape.type == "square" then
    local a, b = corners(shape)
    if position.x < a.x - reach or position.x > b.x + reach or position.y < a.y - reach or position.y > b.y + reach then return false end
    if shape.filled then return true end
    return position.x <= a.x + reach or position.x >= b.x - reach or position.y <= a.y + reach or position.y >= b.y - reach
  end
  if shape.type == "preset" then
    points = shapes.outline(shape.preset, points[1], points[2])
    if shape.filled and is_inside(position, points) then return true end
    points[#points + 1] = points[1]
  elseif shape.type == "path" then
    points = outline or drawing.outline(shape)
    if shape.filled and shape.closed and is_inside(position, points) then return true end
  end
  if shape.type == "cut" then
    if shape.inside and cutting.is_inside(shape.inside, position) then return true end
    local at = 0
    for _, piece in ipairs(shape.pieces) do
      for i = at + 2, at + piece.count do
        if distance_to_segment(position, points[i - 1], points[i]) <= reach then return true end
      end
      at = at + piece.count
    end
    return false
  end
  for i = 2, #points do
    if distance_to_segment(position, points[i - 1], points[i]) <= reach then return true end
  end
  return #points == 1 and drawing.distance(position, points[1]) <= reach
end

-- Whether a point lies in the middle of an outline that is not filled. Good enough to take hold of it, too little to erase it.
function drawing.surrounds(shape, position)
  local points = shape.points
  if shape.type == "square" then
    local a, b = corners(shape)
    return position.x >= a.x and position.x <= b.x and position.y >= a.y and position.y <= b.y
  elseif shape.type == "circle" then
    return drawing.distance(points[1], position) <= drawing.distance(points[1], points[2])
  elseif shape.type == "preset" then
    return is_inside(position, shapes.outline(shape.preset, points[1], points[2]))
  elseif shape.type == "path" then
    return shape.closed and is_inside(position, drawing.outline(shape)) or false
  end
  return false
end

-- Drops the points of a stroke that lie closer than the tolerance to the line without them (Ramer-Douglas-Peucker).
function drawing.simplify(points, tolerance)
  if #points < 3 then return points end
  local keep = { [1] = true, [#points] = true }
  local stack = { { 1, #points } }
  while #stack > 0 do
    local span = table.remove(stack)
    local first, last = span[1], span[2]
    local furthest, index = tolerance, nil
    for i = first + 1, last - 1 do
      local away = distance_to_segment(points[i], points[first], points[last])
      if away > furthest then furthest, index = away, i end
    end
    if index then
      keep[index] = true
      stack[#stack + 1] = { first, index }
      stack[#stack + 1] = { index, last }
    end
  end
  local result = {}
  for i, point in ipairs(points) do
    if keep[i] then result[#result + 1] = point end
  end
  return result
end

return drawing

-- The mouse: the drawing tool in the player's hand, and what happens while its button is held.
--
-- The tool is a selection tool that reports the start, every move and the end of a drag. Those reports can go missing
-- while a save loads or on a slow connection, so every step here also copes without the ones before it.
local cutting = require("scripts.cutting")
local drawing = require("scripts.drawing")
local paths = require("scripts.paths")
local plans = require("scripts.plans")
local shapes = require("scripts.shapes")

local input = {}

input.TOOLS = { "free", "line", "arrow", "square", "circle", "preset", "path", "points", "text", "icon", "move", "eraser" }

-- Each tool has an item of its own in the hand, so the mouse shows which one is active.
function input.item_of(tool) return "map-planner-tool-" .. tool end

local IS_TOOL_ITEM = {}
for _, tool in ipairs(input.TOOLS) do IS_TOOL_ITEM[input.item_of(tool)] = true end

function input.is_tool_item(name) return IS_TOOL_ITEM[name] == true end

local LINE_PIXELS = { 4, 8, 14 } -- how thick a thin, medium and thick line looks on the screen at the zoom it is drawn at
local ICON_PIXELS = 40
local TEXT_PIXELS = { 16, 24, 40 } -- how high small, medium and large letters look, in the same way
local CLICK_PIXELS = 6        -- a shorter drag than this counts as a click
local ERASER_PIXELS = 10
local PART_PIXELS = { 7, 14, 28 } -- the radius of the small, medium and large eraser that takes only a part
local DOT_PIXELS = 10         -- how near to a dot of a free shape counts as on it
local STROKE_STEP_PIXELS = 3
local MAX_STROKE_POINTS = 2000
local MAX_HISTORY = 200

-- Tiles that a number of screen pixels cover at the player's zoom. This is why a line drawn on the zoomed-out map is
-- thick enough to be seen there, and one drawn up close stays fine.
local function tiles(player, pixels)
  return pixels / (32 * math.max(1 / 64, math.min(4, player.zoom)))
end

local function point(position)
  return { x = math.floor(position.x * 100 + 0.5) / 100, y = math.floor(position.y * 100 + 0.5) / 100 }
end

-- The tool in the hand -------------------------------------------------------------------------------------------------

local function holds_tool(player)
  local stack = player.cursor_stack
  return stack ~= nil and stack.valid_for_read and IS_TOOL_ITEM[stack.name] == true
end

-- The icon stamp needs an icon first, and stays out of the hand while the player picks another one.
local function wants_tool(data)
  return data.tool ~= nil and not (data.tool == "icon" and (data.icon == nil or data.picking_icon))
end

local function clear_guides(guides)
  for _, object in pairs(guides) do
    if object.valid then object.destroy() end
  end
end

-- Ends a drag as if it had never begun. A drawing on the move goes back to where it was.
local function clear_drag(player, data)
  local drag = data.drag
  data.drag = nil
  if not drag then return end
  if drag.shape then drawing.destroy(drag.shape) end
  if drag.guides then clear_guides(drag.guides) end
  local held = drag.held
  if held and (held.dx ~= 0 or held.dy ~= 0) then
    plans.move_shape(player.force, plans.find(player, held.plan), held.shape, -held.dx, -held.dy)
  end
end

local function clear_first_point(data)
  if data.first_point then clear_guides(data.first_point.guides) end
  data.first_point = nil
end

-- Puts the tool in the hand or takes it away, whichever the active tool asks for.
function input.sync_hand(player)
  local data = plans.player_data(player)
  if wants_tool(data) then
    local item = input.item_of(data.tool)
    if holds_tool(player) then
      if player.cursor_stack.name ~= item then player.cursor_stack.set_stack({ name = item, count = 1 }) end
      return
    end
    if not player.cursor_stack or not player.clear_cursor() then
      data.tool = nil
      player.create_local_flying_text({ text = { "map-planner.hand-full" }, create_at_cursor = true })
      return
    end
    player.cursor_stack.set_stack({ name = item, count = 1 })
  elseif holds_tool(player) then
    player.cursor_stack.clear()
  end
end

-- Returns true when the list of plans changed.
function input.set_tool(player, tool)
  local data = plans.player_data(player)
  clear_drag(player, data)
  -- Words that are typed but not yet confirmed are kept, not lost.
  local changed = input.finish_text(player)
  -- So are the dots placed so far.
  if input.finish_path(player) then changed = true end
  clear_first_point(data)
  if data.edit then clear_guides(data.edit.guides) end
  data.edit = nil
  data.tool = tool
  data.pressed = nil
  data.picking_icon = nil
  input.sync_hand(player)
  return changed
end

-- Before a surface disappears: whatever is being drawn on it goes with it.
function input.forget_surface(player, surface_index)
  local data = plans.player_data(player)
  if data.drag and data.drag.surface == surface_index then
    data.drag.held = nil
    clear_drag(player, data)
  end
  if data.first_point and data.first_point.surface == surface_index then clear_first_point(data) end
  if data.pending_text and data.pending_text.surface == surface_index then input.cancel_text(player) end
  if data.path and data.path.shape.surface == surface_index then input.cancel_path(player) end
  if data.edit and data.edit.surface == surface_index then
    clear_guides(data.edit.guides)
    data.edit = nil
  end
end

-- Before a change of sides: a held drawing stays where it is and unconfirmed words are dropped, because the plans they
-- belong to are out of reach from here on.
function input.let_go(player)
  local data = plans.player_data(player)
  if data.drag then data.drag.held = nil end
  input.cancel_text(player)
  input.cancel_path(player)
  input.set_tool(player, nil)
end

-- The hand changed for a reason outside this mod, such as Q. Returns true when that ended drawing.
function input.on_cursor_changed(player)
  local data = plans.player_data(player)
  if not wants_tool(data) or holds_tool(player) then return false end
  local tool = data.tool
  input.set_tool(player, nil)
  data.lost_tool = { tool = tool, tick = game.tick }
  return true
end

-- Opening the map empties the hand in some cases. If that is what just ended drawing, it goes on.
function input.on_controller_changed(player)
  local data = plans.player_data(player)
  local lost = data.lost_tool
  data.lost_tool = nil
  if not lost or lost.tick ~= game.tick or data.tool then return false end
  input.set_tool(player, lost.tool)
  return true
end

-- Tools whose shapes have an inside that can be filled.
function input.can_fill(tool)
  return tool == "square" or tool == "circle" or tool == "preset" or tool == "path"
end

-- Tools that draw a line, which has a thickness and a look.
function input.has_line(tool)
  return tool == "free" or tool == "line" or tool == "arrow" or input.can_fill(tool)
end

-- The tools for free shapes, whose options follow what is on the map.
function input.uses_dots(player)
  local tool = plans.player_data(player).tool
  return tool == "path" or tool == "points"
end

function input.preset(player)
  return plans.player_data(player).preset or shapes.DEFAULT
end

function input.set_icon(player, signal)
  local data = plans.player_data(player)
  data.picking_icon = nil
  if signal and signal.type == "item" or signal and signal.type == nil then
    if IS_TOOL_ITEM[signal.name] then
      -- Clicking the icon slot with the tool in hand offers the tool itself. Empty the hand so the next click opens the list.
      data.picking_icon = true
      input.sync_hand(player)
      return
    end
  end
  data.icon = input.plain_signal(signal)
  input.sync_hand(player)
end

-- Only what the icon needs. A quality is an object of the game, which is gone when its mod is.
function input.plain_signal(signal)
  return signal and signal.name and { type = signal.type, name = signal.name } or nil
end

function input.sprite_of(signal)
  local kind = signal.type or "item"
  if kind == "virtual" then kind = "virtual-signal" end
  return kind .. "/" .. signal.name
end

-- Drawing --------------------------------------------------------------------------------------------------------------

-- Every shape is drawn from corner to corner, so it grows the way the mouse goes. A circle or ready-made shape keeps its
-- proportions, and is stored as its middle and a point on its edge.
local function around_middle(from, to)
  local dx, dy = to.x - from.x, to.y - from.y
  local radius = math.max(math.abs(dx), math.abs(dy)) / 2
  local middle = { x = from.x + (dx < 0 and -radius or radius), y = from.y + (dy < 0 and -radius or radius) }
  return { middle, { x = middle.x + radius, y = middle.y } }
end

local function new_shape(player, data, surface, points)
  if data.tool == "circle" or data.tool == "preset" then points = around_middle(points[1], points[2]) end
  local shape = { type = data.tool, surface = surface.index, points = points, objects = {} }
  if data.tool == "icon" then
    shape.sprite = input.sprite_of(data.icon)
    shape.size = math.max(1, tiles(player, ICON_PIXELS))
  elseif data.tool == "text" then
    local c = data.selected_color
    shape.color = { r = c.r, g = c.g, b = c.b, a = c.a }
    shape.size = tiles(player, TEXT_PIXELS[data.text_size or 2])
  else
    local c = data.selected_color
    shape.color = { r = c.r, g = c.g, b = c.b, a = c.a }
    shape.width = 32 * tiles(player, LINE_PIXELS[data.thickness or 1])
    shape.line = data.line -- nil for a solid one
    shape.filled = data.filled and input.can_fill(data.tool)
    local fill = shape.filled and data.fill_color
    if fill then shape.fill = { r = fill.r, g = fill.g, b = fill.b, a = fill.a } end
    if data.tool == "preset" then shape.preset = input.preset(player) end
  end
  local plan = plans.find(player, data.active_plan)
  shape.opacity = plan and plan.opacity
  return shape
end

local function remember(data, entry)
  local history = data.history
  history[#history + 1] = entry
  if #history > MAX_HISTORY then table.remove(history, 1) end
end

local function tell(player, message)
  player.create_local_flying_text({ text = { message }, create_at_cursor = true })
end

local function commit(player, data, shape)
  local plan, changed = plans.ensure_active(player)
  drawing.destroy(shape)
  local before, warned = plans.fullness(plan)
  if before >= 1 then
    tell(player, "map-planner.plan-full")
    return changed
  end
  local id = plans.add_shape(player.force, plan, shape)
  remember(data, { plan = plan.id, shape = id })
  local _, warn = plans.fullness(plan)
  if warn and not warned then tell(player, "map-planner.plan-almost-full") end
  return changed
end

-- Text -----------------------------------------------------------------------------------------------------------------

-- A click sets the place, and gui.lua opens a field there for the words. Until they are confirmed only this player sees
-- them, with a cursor behind them.
local function show_text(player, data)
  local shape = data.pending_text
  shape.text = (data.text or "") .. "|"
  drawing.render(shape, player.force, { player })
end

-- The game says where on the screen the mouse is only when a key goes down, so that is noted for the text field.
function input.on_mouse_down(player, event)
  local data = plans.player_data(player)
  if data.tool == "text" then data.mouse_down = { at = event.cursor_position, screen = event.cursor_display_location } end
end

-- Where a spot in the world is on the player's screen.
function input.screen_position(player, at)
  local down = plans.player_data(player).mouse_down
  if down and drawing.distance(down.at, at) <= tiles(player, CLICK_PIXELS) then return down.screen end
  local pixels, size = 1 / tiles(player, 1), player.display_resolution
  return { x = size.width / 2 + (at.x - player.position.x) * pixels, y = size.height / 2 + (at.y - player.position.y) * pixels }
end

function input.cancel_text(player)
  local data = plans.player_data(player)
  if data.pending_text then drawing.destroy(data.pending_text) end
  data.pending_text, data.text = nil, nil
end

local function start_text(player, data, surface, at)
  data.pending_text = new_shape(player, data, surface, { at })
  show_text(player, data)
end

function input.set_text(player, text)
  local data = plans.player_data(player)
  data.text = plans.clean_text(text)
  if data.pending_text then show_text(player, data) end
end

-- Words that are being typed change along with the choice.
function input.set_text_size(player, size)
  local data = plans.player_data(player)
  local shape = data.pending_text
  if shape then shape.size = shape.size * TEXT_PIXELS[size] / TEXT_PIXELS[data.text_size or 2] end
  data.text_size = size
  if shape then show_text(player, data) end
end

-- Puts the typed words on the plan. Returns true when the list of plans changed.
function input.finish_text(player)
  local data = plans.player_data(player)
  local shape, text = data.pending_text, data.text
  if not shape then return false end
  data.pending_text, data.text = nil, nil
  drawing.destroy(shape)
  if not text then return false end
  shape.text = text
  return commit(player, data, shape)
end

-- Snapping -------------------------------------------------------------------------------------------------------------

-- Holding Shift makes the game report the "alternative" selection.
local function snaps(event)
  return event.selection_mode == defines.selection_mode.alt_select
end

-- Holding Ctrl and Shift is the "super forced" one.
local function is_box(event)
  return event.selection_mode == defines.selection_mode.super_forced_select
end

local function is_reverse(event)
  return event.selection_mode == defines.selection_mode.reverse_select or event.selection_mode == defines.selection_mode.alt_reverse_select
end

local function nearest(value, step)
  return math.floor(value / step + 0.5) * step
end

local function to_grid(position, step)
  return { x = nearest(position.x, step), y = nearest(position.y, step) }
end

local function tile_middle(position)
  return { x = math.floor(position.x) + 0.5, y = math.floor(position.y) + 0.5 }
end

local function sign(value) return value < 0 and -1 or 1 end

-- The start and end of a shape on the grid, and its size in words. Returns nil while there is nothing to see yet.
local function snap_two_points(tool, start, at)
  local from = to_grid(start, 1)
  local dx, dy = at.x - from.x, at.y - from.y
  local width, height = math.abs(dx), math.abs(dy)
  if tool == "circle" or tool == "preset" then
    local size = nearest(math.max(width, height), 1)
    if size == 0 then return nil end
    return from, { x = from.x + sign(dx) * size, y = from.y + sign(dy) * size }, string.format("%d x %d", size, size)
  elseif tool == "square" then
    -- Nearly square means square. Anything longer keeps its own two sides.
    if math.min(width, height) > 0.8 * math.max(width, height) then width = math.max(width, height) height = width end
    width, height = nearest(width, 1), nearest(height, 1)
    if width == 0 or height == 0 then return nil end
    return from, { x = from.x + sign(dx) * width, y = from.y + sign(dy) * height }, string.format("%d x %d", width, height)
  end
  -- Lines and arrows: level, upright or diagonal, whichever is closest.
  if height < 0.414 * width then height = 0
  elseif width < 0.414 * height then width = 0
  else width = (width + height) / 2 height = width end
  width, height = nearest(width, 1), nearest(height, 1)
  if width == 0 and height == 0 then return nil end
  return from, { x = from.x + sign(dx) * width, y = from.y + sign(dy) * height }, string.format("%d", math.max(width, height))
end

-- The size in tiles next to the mouse, for the player who is drawing.
local function show_size(player, data, surface, at, size)
  local guides = {}
  for _, chart in ipairs({ false, true }) do
    guides[#guides + 1] = rendering.draw_text({
      text = size, color = { 1, 1, 1 }, surface = surface, scale = tiles(player, 20) * 32 / 18, render_mode = chart and "chart" or nil,
      target = { x = at.x + tiles(player, 14), y = at.y + tiles(player, 14) }, forces = { player.force }, players = { player }
    })
  end
  data.drag.guides = guides
end

-- What can't be seen can't be moved or erased by accident.
local function visible_plan(player, data)
  local plan = plans.find(player, data.active_plan)
  return plan and plans.is_shown(player, plan) and plan or nil
end

-- Free shapes ------------------------------------------------------------------------------------------------------------

-- data.path is the shape whose dots are being placed, which only its player sees until it is finished:
--   shape    the shape so far
--   bent     [number] = true for dots whose handles the player has pulled out by hand
--   held     the dot under the mouse button, with closing or ending when it was one that is there already
--   guides   the dots, the handles and the line to the mouse
-- data.edit is the finished shape whose dots are being changed:
--   plan, shape, surface   which one it is
--   dot      the chosen dot, which shows its handles
--   held     what is under the mouse button: side (0 for the dot, -1 or 1 for a handle), from, before (the points as they were)
--   points   the points the guides were drawn for
local GUIDE_COLOR = { 1, 1, 1 }
local CHOSEN_COLOR = { 1, 0.82, 0.25 }
local HANDLE_COLOR = { 0.45, 0.75, 1 }
local SHADE_COLOR = { 0, 0, 0, 0.55 }
local BOX_COLOR = { 0.14, 0.12, 0.11, 0.15 } -- the inside of the box that will be erased

-- Dots with a thin shade around them, so they show on any ground.
local function show_dots(player, surface, points, chosen, to_mouse)
  local guides = {}
  for _, chart in ipairs({ false, true }) do
    local function common(params)
      params.surface, params.forces, params.players = surface, { player.force }, { player }
      if chart then params.render_mode = "chart" end
      return params
    end
    local function line(from, to, tint)
      guides[#guides + 1] = rendering.draw_line(common({ color = tint, width = 32 * tiles(player, 1.5), from = from, to = to }))
    end
    local function dot(at, pixels, tint)
      guides[#guides + 1] = rendering.draw_circle(common({ color = SHADE_COLOR, radius = tiles(player, pixels + 1.5), filled = true, target = at }))
      guides[#guides + 1] = rendering.draw_circle(common({ color = tint, radius = tiles(player, pixels), filled = true, target = at }))
    end
    if to_mouse then line(points[#points - 1], { type = "cursor" }, GUIDE_COLOR) end
    if chosen then
      for side = -1, 1, 2 do
        if paths.has_handle(points, chosen, side) then
          line(paths.dot(points, chosen), paths.dot(points, chosen, side), HANDLE_COLOR)
          dot(paths.dot(points, chosen, side), 4, HANDLE_COLOR)
        end
      end
    end
    for number = 1, paths.count(points) do dot(paths.dot(points, number), 4.5, number == chosen and CHOSEN_COLOR or GUIDE_COLOR) end
  end
  return guides
end

local function show_path(player, data)
  local path = data.path
  clear_guides(path.guides)
  drawing.destroy(path.shape)
  if #path.shape.points > 3 then drawing.render(path.shape, player.force, { player }) end
  path.zoom = player.zoom
  path.guides = show_dots(player, path.shape.surface, path.shape.points, paths.count(path.shape.points), not path.shape.closed)
end

-- With curves chosen, every dot that has not been bent by hand is.
local function bend_path(data)
  local path = data.path
  local points = path.shape.points
  for number = 1, paths.count(points) do
    if not path.bent[number] then
      if data.curved then paths.make_curve(points, number, path.shape.closed) else paths.make_corner(points, number) end
    end
  end
end

function input.cancel_path(player)
  local data = plans.player_data(player)
  local path = data.path
  data.path = nil
  if not path then return end
  clear_guides(path.guides)
  drawing.destroy(path.shape)
end

-- Puts the shape on the plan as it is. One that was not closed is a line. Returns true when the list of plans changed.
function input.finish_path(player)
  local data = plans.player_data(player)
  local path = data.path
  if not path then return false end
  local shape = path.shape
  bend_path(data)
  input.cancel_path(player)
  if paths.count(shape.points) < 2 then return false end
  shape.filled = shape.closed and data.filled or false
  if not shape.filled then shape.fill = nil end
  return commit(player, data, shape)
end

function input.can_finish_path(player)
  local path = plans.player_data(player).path
  return path ~= nil and paths.count(path.shape.points) >= 2
end

function input.set_curved(player, curved)
  local data = plans.player_data(player)
  data.curved = curved
  if not data.path then return end
  bend_path(data)
  show_path(player, data)
end

-- The mouse button goes down: on the first dot it closes the shape, on the last one it ends the line, anywhere else it
-- makes a new dot.
local function press_path(player, data, surface, at)
  local changed = false
  if data.path and data.path.shape.surface ~= surface.index then changed = input.finish_path(player) end
  local reach = tiles(player, DOT_PIXELS)
  local path = data.path
  if path then
    local points = path.shape.points
    local count = paths.count(points)
    path.held = { number = count + 1 }
    if count >= 2 and drawing.distance(paths.dot(points, 1), at) <= reach then
      path.held = { number = 1, closing = true }
    elseif drawing.distance(paths.dot(points, count), at) <= reach then
      path.held = { number = count, ending = true }
    elseif count >= paths.MAX_DOTS then
      path.held = nil
      tell(player, "map-planner.too-many-dots")
    else
      paths.add(points, at)
    end
  else
    local plan, new = plans.ensure_active(player)
    changed = changed or new
    if plans.fullness(plan) >= 1 then
      tell(player, "map-planner.plan-full")
      return changed
    end
    local shape = new_shape(player, data, surface, {})
    shape.closed = false
    paths.add(shape.points, at)
    data.path = { shape = shape, bent = {}, guides = {}, held = { number = 1 } }
  end
  bend_path(data)
  show_path(player, data)
  return changed
end

-- Pulling at a new dot bends the line there.
local function drag_path(player, data, at)
  local path = data.path
  local held = path and path.held
  if not held or held.ending then return end
  local points = path.shape.points
  if not held.pulled and drawing.distance(paths.dot(points, held.number), at) < tiles(player, CLICK_PIXELS) then return end
  held.pulled = true
  path.bent[held.number] = true
  path.shape.closed = held.closing or false
  paths.pull(points, held.number, at)
  bend_path(data)
  show_path(player, data)
end

local function release_path(player, data, snap)
  local path = data.path
  local held = path and path.held
  if not held then return false end
  path.held = nil
  local points = path.shape.points
  if held.closing then
    path.shape.closed = true
    return input.finish_path(player)
  elseif held.ending then
    if paths.count(points) >= 2 then return input.finish_path(player) end
    return false
  end
  if snap and not held.pulled then
    local dot = paths.dot(points, held.number)
    local at = to_grid(dot, 1)
    paths.move_dot(points, held.number, at.x - dot.x, at.y - dot.y)
    bend_path(data)
    show_path(player, data)
  end
  return false
end

local function undo_dot(player, data)
  local path = data.path
  local count = paths.count(path.shape.points)
  if count == 1 then return input.cancel_path(player) end
  path.held, path.bent[count], path.shape.closed = nil, nil, false
  paths.remove_dot(path.shape.points, count)
  bend_path(data)
  show_path(player, data)
end

-- Changing free shapes ---------------------------------------------------------------------------------------------------

local function clear_edit(data)
  if data.edit then clear_guides(data.edit.guides) end
  data.edit = nil
end

-- The shape that is being changed and its plan, or nil when it is gone or out of sight.
local function edited(player, data)
  local edit = data.edit
  local plan = edit and visible_plan(player, data)
  local shape = plan and plan.id == edit.plan and plan.shapes[edit.shape] or nil
  return shape, plan
end

local function show_edit(player, data)
  local edit, shape = data.edit, edited(player, data)
  if not shape then return clear_edit(data) end
  if edit.dot and edit.dot > paths.count(shape.points) then edit.dot = nil end
  clear_guides(edit.guides)
  edit.points, edit.zoom = shape.points, player.zoom
  edit.guides = show_dots(player, shape.surface, shape.points, edit.dot)
end

-- Gives the shape new points and keeps the old ones for undo, unless a drag has more to come.
local function change_points(player, data, points, before)
  local edit = data.edit
  if not plans.reshape(player.force, plans.find(player, edit.plan), edit.shape, points) then return clear_edit(data) end
  if before then remember(data, { plan = edit.plan, shape = edit.shape, points = before }) end
  show_edit(player, data)
end

-- The dot of the chosen shape nearest to a position, if one is within reach.
local function dot_at(points, at, reach)
  local found, nearest_one
  for number = 1, paths.count(points) do
    local away = drawing.distance(paths.dot(points, number), at)
    if away <= reach and (not found or away < nearest_one) then found, nearest_one = number, away end
  end
  return found
end

local function press_edit(player, data, surface, at)
  local reach = tiles(player, DOT_PIXELS)
  local shape = edited(player, data)
  if shape and shape.surface == surface.index then
    local edit, points = data.edit, shape.points
    edit.held = nil
    if edit.dot and edit.dot <= paths.count(points) then
      for side = 1, -1, -2 do
        if paths.has_handle(points, edit.dot, side) and drawing.distance(paths.dot(points, edit.dot, side), at) <= reach then
          edit.held = { side = side, from = at, before = points, smooth = paths.is_smooth(points, edit.dot) }
          return
        end
      end
    end
    local number = dot_at(points, at, reach)
    if number then
      edit.dot, edit.held = number, { side = 0, from = at, before = points }
      return show_edit(player, data)
    end
    local before_it, share, away = paths.nearest(points, shape.closed, at)
    if before_it and away <= reach + shape.width / 64 then
      if paths.count(points) >= paths.MAX_DOTS then return tell(player, "map-planner.too-many-dots") end
      local new = paths.copy(points)
      edit.dot = paths.split(new, before_it, share)
      edit.held = { side = 0, from = at, before = points, added = true }
      return change_points(player, data, new)
    end
  end
  clear_edit(data)
  local plan = visible_plan(player, data)
  if not plan then return end
  local id = plans.shape_to_move(plan, surface.index, at, reach, "path")
  if id then
    data.edit = { plan = plan.id, shape = id, surface = surface.index, guides = {} }
    show_edit(player, data)
  elseif plans.shape_at(plan, surface.index, at, reach) then
    tell(player, "map-planner.not-a-free-shape")
  end
end

local function drag_edit(player, data, at, snap)
  local edit = data.edit
  local held, shape = edit and edit.held, edited(player, data)
  if not held or not shape or not edit.dot or edit.dot > paths.count(shape.points) then return end
  if not held.moved and drawing.distance(held.from, at) < tiles(player, CLICK_PIXELS) then return end
  held.moved = true
  local points = paths.copy(shape.points)
  if held.side == 0 then
    held.start = held.start or paths.dot(points, edit.dot)
    local now, to = paths.dot(points, edit.dot), { x = held.start.x + at.x - held.from.x, y = held.start.y + at.y - held.from.y }
    if snap then to = to_grid(to, 1) end
    paths.move_dot(points, edit.dot, to.x - now.x, to.y - now.y)
  else
    -- Shift bends one side only, which makes a corner.
    paths.move_handle(points, edit.dot, held.side, at, held.smooth and not snap)
  end
  change_points(player, data, points)
end

local function release_edit(player, data, snap)
  local edit = data.edit
  local held = edit and edit.held
  if not held then return end
  edit.held = nil
  if held.moved or held.added then
    if edited(player, data) then remember(data, { plan = edit.plan, shape = edit.shape, points = held.before }) end
  elseif snap and held.side == 0 then
    input.toggle_curve(player)
  end
end

-- What can be done with the chosen dot: nil without one, else whether it is a curve and whether it can be taken away.
function input.chosen_dot(player)
  local data = plans.player_data(player)
  local shape = edited(player, data)
  local dot = shape and data.edit.dot
  if not dot or dot > paths.count(shape.points) then return nil end
  return { curved = paths.is_curved(shape.points, dot), removable = paths.count(shape.points) > 2 }
end

-- Turns the chosen dot from a corner into a curve, or back.
function input.toggle_curve(player)
  local data = plans.player_data(player)
  local chosen, shape = input.chosen_dot(player), edited(player, data)
  if not chosen then return end
  local points = paths.copy(shape.points)
  if chosen.curved then paths.make_corner(points, data.edit.dot) else paths.make_curve(points, data.edit.dot, shape.closed) end
  change_points(player, data, points, shape.points)
end

function input.remove_dot(player)
  local data = plans.player_data(player)
  local chosen, shape = input.chosen_dot(player), edited(player, data)
  if not chosen or not chosen.removable then return end
  local points, number = paths.copy(shape.points), data.edit.dot
  paths.remove_dot(points, number)
  data.edit.dot, data.edit.held = nil, nil
  change_points(player, data, points, shape.points)
end

-- The right mouse button ends the line that is being drawn, or takes away the dot under the mouse.
function input.on_reverse(player, event)
  if not IS_TOOL_ITEM[event.item] then return false end
  local data = plans.player_data(player)
  if data.tool == "path" then return input.finish_path(player) end
  local shape = data.tool == "points" and edited(player, data)
  if not shape or shape.surface ~= event.surface.index then return false end
  local number = dot_at(shape.points, point(event.cursor_position), tiles(player, DOT_PIXELS))
  if number then
    data.edit.dot = number
    input.remove_dot(player)
    if data.edit then show_edit(player, data) end
  end
  return false
end

-- Keeps the dots as large as they should look, and in place when a teammate or undo has changed the shape. Runs every few
-- ticks. Returns true when the chosen dot may be another one now.
function input.refresh_dots(player)
  local data = plans.player_data(player)
  local path, edit = data.path, data.edit
  if path and path.zoom ~= player.zoom then show_path(player, data) end
  if not edit then return false end
  local shape = edited(player, data)
  if shape and shape.points == edit.points and edit.zoom == player.zoom then return false end
  show_edit(player, data)
  return true
end

-- Moving ---------------------------------------------------------------------------------------------------------------

local function take_hold(player, data, surface, at)
  local plan = visible_plan(player, data)
  local id = plan and plans.shape_to_move(plan, surface.index, at, tiles(player, ERASER_PIXELS))
  if id then data.drag.held = { plan = plan.id, shape = id, dx = 0, dy = 0 } end
end

local function move_held(player, drag, at, snap)
  local held = drag.held
  if not held then return end
  local dx, dy = at.x - drag.start.x, at.y - drag.start.y
  if snap then dx, dy = nearest(dx, 1), nearest(dy, 1) end
  if dx == held.dx and dy == held.dy then return end
  if plans.move_shape(player.force, plans.find(player, held.plan), held.shape, dx - held.dx, dy - held.dy) then
    held.dx, held.dy = dx, dy
  else
    drag.held = nil -- a teammate has erased it in the meantime
  end
end

-- Erasing --------------------------------------------------------------------------------------------------------------

-- The size of the eraser that takes a part, as a ring around the mouse. Only this player sees it.
local function show_eraser(player, drag, surface, radius)
  if drag.ring == radius then return end
  if drag.guides then clear_guides(drag.guides) end
  drag.guides, drag.ring = nil, radius
  if not radius then return end
  local guides = {}
  for _, chart in ipairs({ false, true }) do
    for _, ring in ipairs({ { tiles(player, 1), SHADE_COLOR }, { 0, GUIDE_COLOR } }) do
      guides[#guides + 1] = rendering.draw_circle({
        color = ring[2], radius = radius + ring[1], width = 32 * tiles(player, 1.5), filled = false, target = { type = "cursor" },
        surface = surface, forces = { player.force }, players = { player }, render_mode = chart and "chart" or nil
      })
    end
  end
  drag.guides = guides
end

-- The box that will be erased, from where the button went down to the mouse. Only this player sees it.
local function show_box(player, drag, surface, at)
  if drag.guides then clear_guides(drag.guides) end
  local guides = {}
  for _, chart in ipairs({ false, true }) do
    local function add(color, pixels)
      guides[#guides + 1] = rendering.draw_rectangle({
        color = color, filled = not pixels, width = pixels and 32 * tiles(player, pixels) or nil, left_top = drag.start, right_bottom = at,
        surface = surface, forces = { player.force }, players = { player }, render_mode = chart and "chart" or nil
      })
    end
    add(BOX_COLOR)
    add(SHADE_COLOR, 3.5)
    add(GUIDE_COLOR, 1.5)
  end
  drag.guides, drag.ring = guides, nil
end

-- Everything one press of the button erases is one step for undo:
--   erased  [id] = { shape, left } for each drawing that was there before the press. shape is how it was, and left holds
--           the ids of what the press has left of it
--   origin  [id] = the drawing that a part came from
local function erase_log(data, plan)
  local drag = data.drag
  local log = drag and drag.log
  return function(id, was, ids)
    if not log then
      log = { plan = plan.id, erased = {}, origin = {} }
      if drag then drag.log = log end
      remember(data, log)
    end
    local origin = log.origin[id] or id
    local entry = log.erased[origin]
    if not entry then
      entry = { shape = was, left = {} }
      log.erased[origin] = entry
    end
    entry.left[id] = nil
    for _, part in ipairs(ids) do entry.left[part], log.origin[part] = true, origin end
  end
end

-- A click takes the newest drawing under the mouse. A sweep takes everything between the last reported position and this
-- one, so a quick movement leaves nothing standing in between. With part, only what lies under the eraser goes.
local function erase(player, data, surface, from, to, part)
  local plan = visible_plan(player, data)
  if not plan then return end
  local changed = erase_log(data, plan)
  local radius = part and tiles(player, PART_PIXELS[data.eraser_size or 2]) or nil
  if data.drag then show_eraser(player, data.drag, surface, radius) end
  if part then
    plans.erase_part(player.force, plan, surface.index, cutting.sweep(from, to, radius), false, changed)
    return
  end
  local reach = tiles(player, ERASER_PIXELS)
  local found = drawing.distance(from, to) == 0 and { plans.shape_at(plan, surface.index, to, reach) }
    or plans.shapes_along(plan, surface.index, from, to, reach)
  for _, id in ipairs(found) do
    local was = plans.snapshot(plan, id)
    plans.remove_shape(plan, id)
    changed(id, was, {})
  end
end

local function erase_box(player, data, surface, from, to)
  local plan = visible_plan(player, data)
  if not plan or drawing.distance(from, to) < tiles(player, CLICK_PIXELS) then return end
  plans.erase_part(player.force, plan, surface.index, cutting.box(from, to), true, erase_log(data, plan))
end

-- Brings back what one press of the button has erased, in place of the parts it was split into. A drawing that someone
-- else has deleted since stays away.
local function undo_erasing(player, plan, erased)
  local any = false
  for id, entry in pairs(erased) do
    local left = entry.left or not entry.gone and { [id] = true } or {} -- the second is from version 1.12.0
    local back = next(left) == nil
    for part in pairs(left) do
      if plan and plan.shapes[part] then back = true end
    end
    if plan and back then
      for part in pairs(left) do plans.remove_shape(plan, part) end
      if plans.put_shape(player.force, plan, id, entry.shape) then any = true end
    end
  end
  return any
end

-- Whoever uses a tool on the ground wants to see the plans there. Returns true when they were hidden.
function input.reveal_ground(player, event)
  local data = plans.player_data(player)
  if not data.map_only or not IS_TOOL_ITEM[event.item] or player.render_mode == defines.render_mode.chart then return false end
  plans.set_map_only(player, false)
  return true
end

-- Returns true when the list of plans changed.
function input.on_start(player, event)
  if not IS_TOOL_ITEM[event.item] then return false end
  local data = plans.player_data(player)
  if not wants_tool(data) or is_reverse(event) then return false end
  clear_drag(player, data)
  local start = point(event.position)
  if data.tool == "path" then
    data.pressed = true
    return press_path(player, data, event.surface, start)
  elseif data.tool == "points" then
    press_edit(player, data, event.surface, start)
    data.pressed = true
    return false
  end
  data.drag = { surface = event.surface.index, start = start, last = start }
  if data.tool == "eraser" then
    -- A box stays one until the button is let go, even when the keys are let go first.
    if is_box(event) then data.drag.box = true
    else erase(player, data, event.surface, start, start, snaps(event)) end
    return false
  elseif data.tool == "move" then
    take_hold(player, data, event.surface, start)
    return false
  end
  local plan, changed = plans.ensure_active(player)
  if plans.fullness(plan) >= 1 then
    -- Said before anything is drawn, and once for each press of the button.
    data.drag.blocked = true
    tell(player, "map-planner.plan-full")
    return changed
  end
  if data.tool == "free" then
    data.drag.shape = new_shape(player, data, event.surface, { start })
    drawing.render_last_segment(data.drag.shape, player.force, plans.viewers(player.force, plan.id))
  end
  return changed
end

function input.on_change(player, event)
  if not IS_TOOL_ITEM[event.item] then return false end
  local data = plans.player_data(player)
  if not wants_tool(data) or data.tool == "icon" or data.tool == "text" or is_reverse(event) then return false end
  if data.tool == "path" then
    drag_path(player, data, point(event.cursor_position))
    return false
  elseif data.tool == "points" then
    drag_edit(player, data, point(event.cursor_position), snaps(event))
    return false
  end
  local changed = false
  if not data.drag or data.drag.surface ~= event.surface.index then changed = input.on_start(player, event) end
  local drag, at = data.drag, point(event.cursor_position)
  if drag.blocked then return changed end

  if data.tool == "eraser" then
    if is_box(event) and not drag.log then drag.box = true end
    if drag.box then
      show_box(player, drag, event.surface, at)
      return changed
    end
    -- Small movements are gathered, because the eraser is round and covers them anyway.
    if drag.ring and snaps(event) and drawing.distance(drag.last, at) < drag.ring / 3 then return changed end
    erase(player, data, event.surface, drag.last, at, snaps(event))
    drag.last = at
    return changed
  elseif data.tool == "move" then
    move_held(player, drag, at, snaps(event))
    return false
  end

  local plan = plans.ensure_active(player)
  local viewers, on_ground = plans.viewers(player.force, plan.id)
  if data.tool == "free" then
    local points = drag.shape.points
    if #points < MAX_STROKE_POINTS and drawing.distance(points[#points], at) >= tiles(player, STROKE_STEP_PIXELS) then
      points[#points + 1] = at
      drawing.render_last_segment(drag.shape, player.force, viewers, on_ground)
    end
  else
    if drag.shape then drawing.destroy(drag.shape) end
    if drag.guides then clear_guides(drag.guides) end
    drag.shape, drag.guides = nil, nil
    if drawing.distance(drag.start, at) >= tiles(player, CLICK_PIXELS) then
      local from, to, size = drag.start, at, nil
      if snaps(event) then from, to, size = snap_two_points(data.tool, drag.start, at) end
      if from then
        drag.shape = new_shape(player, data, event.surface, { from, to })
        drawing.render(drag.shape, player.force, viewers, on_ground)
        if size then show_size(player, data, event.surface, at, size) end
      end
    end
  end
  return changed
end

function input.on_cancel(player, event)
  if not IS_TOOL_ITEM[event.item] then return end
  local data = plans.player_data(player)
  clear_drag(player, data)
  if data.path then data.path.held = nil end
  if data.edit then release_edit(player, data, false) end
  data.pressed = nil
end

-- After a first click: a dot where the shape starts, and a thin line from there to the mouse. Only this player sees it.
local function set_first_point(player, data, surface, at)
  clear_first_point(data)
  local guides = {}
  for _, chart in ipairs({ false, true }) do
    local function common(params)
      params.color, params.surface = data.selected_color, surface
      params.forces, params.players = { player.force }, { player }
      if chart then params.render_mode = "chart" end
      return params
    end
    guides[#guides + 1] = rendering.draw_circle(common({ radius = tiles(player, 5), filled = true, target = at }))
    guides[#guides + 1] = rendering.draw_line(common({ width = 32 * tiles(player, 1.5), from = at, to = { type = "cursor" } }))
  end
  data.first_point = { surface = surface.index, position = at, guides = guides }
end

local function finish_two_points(player, data, event, start, at)
  local click = drawing.distance(start, at) < tiles(player, CLICK_PIXELS)
  local first = data.first_point
  if click then
    if not first or first.surface ~= event.surface.index then
      set_first_point(player, data, event.surface, at)
      return false
    end
    start = first.position
    if drawing.distance(start, at) < tiles(player, CLICK_PIXELS) then return false end
  end
  clear_first_point(data)
  if snaps(event) then start, at = snap_two_points(data.tool, start, at) end
  if not start then return false end
  return commit(player, data, new_shape(player, data, event.surface, { start, at }))
end

function input.on_finish(player, event)
  if not IS_TOOL_ITEM[event.item] then return false end
  local data = plans.player_data(player)
  if not wants_tool(data) then return false end
  if data.tool == "path" or data.tool == "points" then
    -- The press may have gone missing on the way.
    local start, at, changed = point(event.position), point(event.cursor_position), false
    if data.tool == "path" then
      if not data.pressed then changed = press_path(player, data, event.surface, start) end
      data.pressed = nil
      drag_path(player, data, at)
      return release_path(player, data, snaps(event)) or changed
    end
    if not data.pressed then press_edit(player, data, event.surface, start) end
    data.pressed = nil
    drag_edit(player, data, at, snaps(event))
    release_edit(player, data, snaps(event))
    return false
  end
  local drag = data.drag
  if drag and drag.surface ~= event.surface.index then
    clear_drag(player, data)
    drag = nil
  end
  if drag and drag.blocked then
    clear_drag(player, data)
    return false
  end
  local start, at = drag and drag.start or point(event.position), point(event.cursor_position)
  local changed = false

  if data.tool == "eraser" then
    -- The press has already erased here, so letting go in the same place must not take the next drawing below it.
    local from = drag and drag.last or start
    if drag and drag.box or not (drag and drag.log) and is_box(event) then erase_box(player, data, event.surface, start, at)
    elseif not drag or drawing.distance(from, at) > 0 then erase(player, data, event.surface, from, at, snaps(event)) end
  elseif data.tool == "move" then
    if not drag then
      data.drag = { surface = event.surface.index, start = start, last = start }
      drag = data.drag
      take_hold(player, data, event.surface, start)
    end
    move_held(player, drag, at, snaps(event))
    local held = drag.held
    drag.held = nil -- it stays where it is now
    if held and (held.dx ~= 0 or held.dy ~= 0) then remember(data, held) end
  elseif data.tool == "text" then
    changed = input.finish_text(player)
    start_text(player, data, event.surface, snaps(event) and tile_middle(at) or at)
  elseif data.tool == "icon" then
    changed = commit(player, data, new_shape(player, data, event.surface, { snaps(event) and tile_middle(at) or at }))
  elseif data.tool == "free" then
    local shape = drag and drag.shape or new_shape(player, data, event.surface, { start })
    local points = shape.points
    if drawing.distance(points[#points], at) > 0 then points[#points + 1] = at end
    shape.points = drawing.simplify(points, tiles(player, 0.75))
    changed = commit(player, data, shape)
    if drag then drag.shape = nil end
  else
    changed = finish_two_points(player, data, event, start, at)
  end
  clear_drag(player, data)
  return changed
end

-- Undo -----------------------------------------------------------------------------------------------------------------

-- Takes back the newest thing the player did: a drawing disappears, a moved one goes back. What is gone already is skipped.
function input.undo(player)
  local data = plans.player_data(player)
  if data.first_point then
    clear_first_point(data)
    return true
  end
  if data.pending_text then
    input.cancel_text(player)
    return true
  end
  if data.path then
    undo_dot(player, data)
    return true
  end
  while #data.history > 0 do
    local entry = table.remove(data.history)
    local plan = plans.find(player, entry.plan)
    if entry.erased then
      if undo_erasing(player, plan, entry.erased) then
        input.refresh_dots(player)
        return true
      end
    elseif entry.points then
      if plans.reshape(player.force, plan, entry.shape, entry.points) then
        input.refresh_dots(player)
        return true
      end
    elseif entry.dx then
      if plans.move_shape(player.force, plan, entry.shape, -entry.dx, -entry.dy) then return true end
    elseif plans.remove_shape(plan, entry.shape) then
      return true
    end
  end
  return false
end

-- Only while the drawing tool is in the hand. A player may set this key to the same one as the game's undo. Then the game
-- takes back the player's last building as well, which is put right again straight afterwards, in on_game_undo.
function input.on_undo_key(player)
  local data = plans.player_data(player)
  data.undo_key_tick = nil
  if not (data.tool and holds_tool(player)) then return end
  input.undo(player)
  if player.undo_redo_stack.get_undo_item_count() > 0 then data.undo_key_tick = game.tick end
end

function input.on_game_undo(player)
  local data = plans.player_data(player)
  local tick = data.undo_key_tick
  data.undo_key_tick = nil
  if tick and game.tick - tick <= 1 then player.undo_redo_stack.redo() end
end

return input

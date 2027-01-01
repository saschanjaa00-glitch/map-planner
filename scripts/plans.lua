-- Plan layers: who owns them, who sees them, and how they travel as text.
--
-- storage.forces[force.index]   = { plans = { [id] = plan }, next_plan_id }
-- plan                          = { id, name, creator, private, shapes = { [id] = shape }, next_shape_id }
--                                 parts is the number of render objects it is made of.
--                                 waiting, while a big import is still being drawn, is the list of shapes to come, and
--                                 waiting_from the first of them that has not been drawn yet.
--                                 opacity is a number below 1 for a see-through plan, and nil for an ordinary one. After a
--                                 change, repaint is true until every shape has followed.
--                                 creator is a player index. A plan is private at first, and exists for its creator only.
--                                 A shared one can be seen, drawn on and renamed by the whole force. Its creator can delete
--                                 it. Anyone else only takes it off their own list.
-- storage.players[player.index] = the player's own settings, see plans.player_data
-- storage.loading               = true while any plan has shapes waiting or to repaint
require("util") -- adds table.deepcopy
local color = require("scripts.color")
local cutting = require("scripts.cutting")
local drawing = require("scripts.drawing")
local paths = require("scripts.paths")
local shapes = require("scripts.shapes")
local strokes = require("scripts.strokes")

local plans = {}

-- A plan is marked with the oldest format that knows everything in it, so an older version of the mod can say that it is
-- too old instead of calling the plan broken.
local FORMAT = 1
local NEWEST_FORMAT = 5
local FORMAT_OF_TYPE = { preset = 2, text = 3, path = 4, cut = 5 }
local MAX_NAME_LENGTH = 60
local MAX_IMPORT_LENGTH = 2000000
local MAX_JSON_LENGTH = 16000000
local MAX_JSON_DEPTH = 32
local MAX_IMPORT_SHAPES = 20000
local MAX_IMPORT_POINTS = 100000
local MAX_COORDINATE = 1000000
local MAX_WIDTH = 4096
local MAX_ICON_SIZE = 512
local MAX_TEXT_SIZE = 512
local MAX_TEXT_LENGTH = 120
-- A plan is full at this many render objects, or at as many drawings as an import takes. Only an import can go beyond the
-- first, and then its lines with a look of their own show as solid ones.
local MAX_PARTS = 200000
local ALMOST_FULL = 0.9
-- An import or a copy is drawn this many render objects at a time: the first lot at once, the rest tick by tick.
local PARTS_AT_ONCE, PARTS_PER_TICK = 4000, 500
local REPAINTS_PER_TICK = 800 -- render objects taken away and drawn
plans.MIN_OPACITY = 0.1 -- less would look as if the plan were gone

-- Storage --------------------------------------------------------------------------------------------------------------

function plans.with_everwood()
  return (script.active_mods["everwood-core"] or script.active_mods["lunas-core"]) ~= nil
end

function plans.init_storage()
  storage.forces = storage.forces or {}
  storage.players = storage.players or {}
end

function plans.force_data(force)
  local data = storage.forces[force.index]
  if not data then
    data = { plans = {}, next_plan_id = 1 }
    storage.forces[force.index] = data
  end
  return data
end

function plans.player_data(player)
  local data = storage.players[player.index]
  if not data then
    local selected = color.default(plans.with_everwood())
    data = {
      selected_color = selected,          -- {r, g, b, a}, 0.0 to 1.0
      hsv = color.to_hsv(selected),       -- the slider positions, kept apart because grey has no hue
      tool = nil,                         -- the active shape or tool, nil when none is
      fill_color = nil,                   -- the same two for the inside of shapes. nil until the player picks one: like the border
      fill_hsv = nil,
      curved = false,                     -- whether the dots of a free shape are joined by curves
      edits_fill = false,                 -- whether the color picker changes the fill instead of the border
      presets = {},                       -- [index] = "#RRGGBB" for the color squares this player has changed
      picker = nil,                       -- what the color box changes: "chosen" for border or fill, or the index of a square
      picker_hsv = nil,                   -- its slider positions while it changes a square
      filled = false,
      thickness = 1,                      -- of lines, 1 to 3
      text_size = 2,                      -- of letters, 1 to 3
      line = nil,                         -- the look of lines, nil for solid
      preset = nil,                       -- the chosen ready-made shape, nil for the first
      icon = nil,                         -- the chosen SignalID
      active_plan = nil,                  -- the plan the player draws on
      show_all = true,                    -- the master toggle
      map_only = false,                   -- whether the plans show only on the map and not on the ground
      visible_plans = {},                 -- [plan id] = false when this player has hidden the plan
      removed_plans = {},                 -- [plan id] = true when this player has taken a teammate's plan off their list
      history = {}                        -- what the player has drawn, moved and erased, newest last, for undo
    }
    storage.players[player.index] = data
  end
  return data
end

-- Visibility -----------------------------------------------------------------------------------------------------------

function plans.is_enabled(player, plan_id)
  return plans.player_data(player).visible_plans[plan_id] ~= false
end

-- Whether the player sees the plan right now.
function plans.is_shown(player, plan)
  return plans.can_use(player, plan) and plans.player_data(player).show_all and plans.is_enabled(player, plan.id)
end

-- Everyone on the force who may see the plan and wants to, whether online or not.
function plans.viewers(force, plan_id)
  local viewers, on_ground, plan = {}, {}, plans.get(force, plan_id)
  for _, player in pairs(force.players) do
    if plans.is_shown(player, plan) then
      viewers[#viewers + 1] = player
      if not plans.player_data(player).map_only then on_ground[#on_ground + 1] = player end
    end
  end
  return viewers, on_ground
end

function plans.sync_plan(force, plan)
  local viewers, on_ground = plans.viewers(force, plan.id)
  for _, shape in pairs(plan.shapes) do drawing.set_viewers(shape, viewers, on_ground) end
end

function plans.sync_force(force)
  for _, plan in pairs(plans.force_data(force).plans) do plans.sync_plan(force, plan) end
end

function plans.set_enabled(player, plan_id, enabled)
  local plan = plans.find(player, plan_id)
  if not plan then return end
  if enabled then plans.player_data(player).visible_plans[plan_id] = nil
  else plans.player_data(player).visible_plans[plan_id] = false end
  plans.sync_plan(player.force, plan)
end

-- Whether the player sees no plan at all, because all are hidden at once or each one is.
function plans.all_hidden(player)
  if not plans.player_data(player).show_all then return true end
  local list = plans.list(player)
  for _, plan in ipairs(list) do
    if plans.is_enabled(player, plan.id) then return false end
  end
  return #list > 0
end

function plans.set_map_only(player, map_only)
  plans.player_data(player).map_only = map_only
  plans.sync_force(player.force)
end

-- Hiding everything remembers which plans were on, and showing brings those back. If none were on, all come back.
function plans.set_show_all(player, show_all)
  local data = plans.player_data(player)
  data.show_all = show_all
  if show_all and plans.all_hidden(player) then
    for _, plan in ipairs(plans.list(player)) do data.visible_plans[plan.id] = nil end
  end
  plans.sync_force(player.force)
end

-- Plans ----------------------------------------------------------------------------------------------------------------

function plans.get(force, plan_id)
  return plan_id and plans.force_data(force).plans[plan_id] or nil
end

-- Whether the plan exists for this player: it is their own, or it is shared and they have not taken it off their list.
function plans.can_use(player, plan)
  if plan.creator == player.index then return true end
  local removed = plans.player_data(player).removed_plans
  return not plan.private and not (removed and removed[plan.id])
end

-- Like get, but finds only what the player may use. Everything a player asks for goes through here.
function plans.find(player, plan_id)
  local plan = plans.get(player.force, plan_id)
  return plan and plans.can_use(player, plan) and plan or nil
end

-- The plans a player may use, oldest first.
function plans.list(player)
  local list = {}
  for _, plan in pairs(plans.force_data(player.force).plans) do
    if plans.can_use(player, plan) then list[#list + 1] = plan end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end

-- Only the creator can take a plan out of the team's hands. One without a creator belongs to whoever asks first.
function plans.can_make_private(player, plan)
  return plan.creator == nil or plan.creator == player.index or storage.players[plan.creator] == nil
end

function plans.set_private(player, plan_id, private)
  local plan = plans.find(player, plan_id)
  if not plan or (private and not plans.can_make_private(player, plan)) then return end
  if private then plan.creator = player.index
  else
    -- Sharing a plan brings it back to those who had taken it off their list.
    for _, member in pairs(player.force.players) do
      local removed = plans.player_data(member).removed_plans
      if removed then removed[plan_id] = nil end
    end
  end
  plan.private = private or nil
  plans.sync_plan(player.force, plan)
end

-- Cuts a text to a number of bytes without splitting a letter that takes several of them.
local function shorten(text, length)
  if #text <= length then return text end
  while length > 0 and text:byte(length + 1) >= 128 and text:byte(length + 1) < 192 do length = length - 1 end
  return text:sub(1, length)
end

local function clean(text, length)
  local start = type(text) == "string" and text:find("[^%s%c]")
  if not start then return nil end
  -- Cut before anything else, because trimming a text of millions of spaces would take minutes.
  local result = shorten(text:sub(start, start + length + 3), length):gsub("%c", " "):match("^(.-)%s*$")
  return result ~= "" and result or nil
end

-- Both return nil when nothing is left.
function plans.clean_name(text) return clean(text, MAX_NAME_LENGTH) end
function plans.clean_text(text) return clean(text, MAX_TEXT_LENGTH) end

-- Nobody else sees a new plan until its creator shares it.
function plans.create(player, name)
  local data = plans.force_data(player.force)
  local id = data.next_plan_id
  data.next_plan_id = id + 1
  local plan = { id = id, name = plans.clean_name(name) or ("Plan " .. id), creator = player.index, private = true, shapes = {}, next_shape_id = 1 }
  data.plans[id] = plan
  return plan
end

-- Belongs to the plan, so a whole team sees a shared plan alike. The drawings follow in the next ticks.
function plans.set_opacity(player, plan_id, opacity)
  local plan = plans.find(player, plan_id)
  if not plan then return end
  opacity = math.max(plans.MIN_OPACITY, math.min(1, math.floor(opacity * 100 + 0.5) / 100))
  plan.opacity = opacity < 1 and opacity or nil
  plan.repaint, storage.loading = true, true
end

function plans.rename(player, plan_id, name)
  local plan, new_name = plans.find(player, plan_id), plans.clean_name(name)
  if plan and new_name then plan.name = new_name end
end

-- Deletes a plan of one's own. A teammate's plan only disappears for the player who asks.
function plans.delete(player, plan_id)
  local plan, force = plans.find(player, plan_id), player.force
  if not plan then return end
  if not plans.can_make_private(player, plan) then
    local data = plans.player_data(player)
    data.removed_plans = data.removed_plans or {}
    data.removed_plans[plan_id] = true
    data.visible_plans[plan_id] = nil
    if data.active_plan == plan_id then data.active_plan = nil end
    plans.sync_plan(force, plan)
    return
  end
  for _, shape in pairs(plan.shapes) do drawing.destroy(shape) end
  plans.force_data(force).plans[plan_id] = nil
  for _, member in pairs(force.players) do
    local data = plans.player_data(member)
    data.visible_plans[plan_id] = nil
    if data.removed_plans then data.removed_plans[plan_id] = nil end
    if data.active_plan == plan_id then data.active_plan = nil end
  end
end

-- The plan the player draws on: the chosen one, else the newest of their own, else a new one. Never one of a teammate that
-- they have not chosen, because then the whole team would see the drawing.
-- A second result of true means that a plan or a setting changed and the windows need a refresh.
function plans.ensure_active(player)
  local data = plans.player_data(player)
  local plan = plans.find(player, data.active_plan)
  local changed = false
  if not plan then
    for _, other in ipairs(plans.list(player)) do
      if other.creator == player.index then plan = other end
    end
    plan = plan or plans.create(player)
    data.active_plan = plan.id
    changed = true
  end
  -- Drawing on a plan you have hidden would look as if nothing happened, so it is shown again.
  if not data.show_all or not plans.is_enabled(player, plan.id) then
    if not data.show_all then
      -- Only this plan comes back; the others stay hidden as they were.
      for _, other in ipairs(plans.list(player)) do data.visible_plans[other.id] = false end
      data.show_all = true
    end
    data.visible_plans[plan.id] = nil
    plans.sync_force(player.force)
    changed = true
  end
  return plan, changed
end

-- Shapes ---------------------------------------------------------------------------------------------------------------

-- How many shapes of a big import are still to come.
function plans.waiting(plan)
  return plan.waiting and #plan.waiting - plan.waiting_from + 1 or 0
end

-- The share of a big import that is there already, in percent. nil when all of it is.
function plans.progress(plan)
  return plan.waiting and math.floor((plan.waiting_from - 1) / #plan.waiting * 100) or nil
end

-- How full a plan is, 1 being the most it can take. The second result tells whether it is time for a warning.
function plans.fullness(plan)
  local share = math.max((plan.parts or 0) / MAX_PARTS, (table_size(plan.shapes) + plans.waiting(plan)) / MAX_IMPORT_SHAPES)
  return share, share >= ALMOST_FULL
end

function plans.add_shape(force, plan, shape)
  local id = plan.next_shape_id
  plan.next_shape_id = id + 1
  shape.box = drawing.box(shape)
  shape.opacity = plan.opacity
  shape.simple = shape.line and (plan.parts or 0) > MAX_PARTS or nil
  plan.shapes[id] = shape
  drawing.render(shape, force, plans.viewers(force, plan.id))
  plan.parts = (plan.parts or 0) + #shape.objects
  return id
end

function plans.remove_shape(plan, shape_id)
  local shape = plan and plan.shapes[shape_id]
  if not shape then return false end
  plan.parts = math.max(0, (plan.parts or 0) - #shape.objects)
  drawing.destroy(shape)
  plan.shapes[shape_id] = nil
  return true
end

-- A shape as it is now, to bring it back later. The points can be shared, because a change always makes new ones.
function plans.snapshot(plan, shape_id)
  local copy = {}
  for key, value in pairs(plan.shapes[shape_id]) do
    if key ~= "objects" and key ~= "simple" then copy[key] = value end
  end
  copy.objects = {}
  return copy
end

-- Puts another shape in the place of one, or back in its place when it is gone.
function plans.put_shape(force, plan, shape_id, shape)
  if not game.get_surface(shape.surface) then return false end
  plans.remove_shape(plan, shape_id)
  shape.box = drawing.box(shape)
  shape.opacity = plan.opacity
  shape.simple = shape.line and (plan.parts or 0) > MAX_PARTS or nil
  plan.shapes[shape_id] = shape
  drawing.render(shape, force, plans.viewers(force, plan.id))
  plan.parts = (plan.parts or 0) + #shape.objects
  return true
end

local function shifted(points, dx, dy)
  local result = {}
  for i, point in ipairs(points) do
    -- Rounded, so that many small moves don't add up to an odd remainder.
    result[i] = { x = math.floor((point.x + dx) * 100 + 0.5) / 100, y = math.floor((point.y + dy) * 100 + 0.5) / 100 }
  end
  return result
end

function plans.move_shape(force, plan, shape_id, dx, dy)
  local shape = plan and plan.shapes[shape_id]
  if not shape then return false end
  shape.points = shifted(shape.points, dx, dy)
  local inside = shape.inside
  if inside then
    local at = shifted({ inside }, dx, dy)[1]
    shape.inside = { x = at.x, y = at.y, rows = inside.rows }
  end
  shape.box = drawing.box(shape)
  drawing.render(shape, force, plans.viewers(force, plan.id))
  return true
end

-- Gives a free shape other points. Returns false when it is gone.
function plans.reshape(force, plan, shape_id, points)
  local shape = plan and plan.shapes[shape_id]
  if not shape or shape.type ~= "path" then return false end
  plan.parts = math.max(0, (plan.parts or 0) - #shape.objects)
  shape.points = points
  shape.box = drawing.box(shape)
  drawing.render(shape, force, plans.viewers(force, plan.id))
  plan.parts = plan.parts + #shape.objects
  return true
end

-- The shape to take hold of at a position: the newest one there, else the smallest outline around it. With a kind, only
-- shapes of that type.
function plans.shape_to_move(plan, surface_index, position, reach, kind)
  local found = plans.shape_at(plan, surface_index, position, reach, kind)
  if found then return found end
  local smallest
  for id, shape in pairs(plan.shapes) do
    if shape.surface == surface_index and (not kind or shape.type == kind) and drawing.is_near(shape, position, position, 0) and drawing.surrounds(shape, position) then
      local area = (shape.box.right - shape.box.left) * (shape.box.bottom - shape.box.top)
      if not smallest or area < smallest then found, smallest = id, area end
    end
  end
  return found
end

-- The newest shape at a position, or nil.
function plans.shape_at(plan, surface_index, position, reach, kind)
  local found
  for id, shape in pairs(plan.shapes) do
    if shape.surface == surface_index and (not found or id > found) and (not kind or shape.type == kind) and drawing.is_near(shape, position, position, reach)
      and drawing.touches(shape, position, reach) then found = id end
  end
  return found
end

-- Every shape that a straight sweep between two positions touches.
function plans.shapes_along(plan, surface_index, from, to, reach)
  local found = {}
  local length = drawing.distance(from, to)
  for id, shape in pairs(plan.shapes) do
    local first, last
    if shape.surface == surface_index and drawing.is_near(shape, from, to, reach) then
      first, last = drawing.part_in_box(shape, from, to, reach)
    end
    if first then
      local outline = drawing.outline(shape)
      local steps = math.max(1, math.min(1000, math.ceil(length * (last - first) / reach)))
      for step = 0, steps do
        local t = first + (last - first) * step / steps
        if drawing.touches(shape, { x = from.x + (to.x - from.x) * t, y = from.y + (to.y - from.y) * t }, reach, outline) then
          found[#found + 1] = id
          break
        end
      end
    end
  end
  return found
end

-- Takes away what an eraser from cutting.lua covers. What is left of a drawing becomes one drawing for each part.
-- changed(id, was, ids) is called for every shape it takes something of, with a copy of the shape as it was and the ids of
-- what there is now in its place. With whole, words and icons whose middle is covered go too. Otherwise they stay.
function plans.erase_part(force, plan, surface_index, eraser, whole, changed)
  local near = {}
  for id, shape in pairs(plan.shapes) do
    if shape.surface == surface_index and (whole or cutting.can_cut(shape)) and drawing.is_near(shape, eraser.from, eraser.to, eraser.radius) then
      near[#near + 1] = id
    end
  end
  table.sort(near)
  for _, id in ipairs(near) do
    local shape, left = plan.shapes[id], nil
    if cutting.can_cut(shape) then left = cutting.cut(shape, eraser)
    elseif eraser.covered(shape.points[1], shape.points[1], 0) then left = false end
    if left ~= nil then
      local was, ids = plans.snapshot(plan, id), {}
      if left then
        local split = cutting.split(left)
        -- An import takes no more drawings than this.
        if table_size(plan.shapes) + plans.waiting(plan) + #split - 1 > MAX_IMPORT_SHAPES then split = { left } end
        for i, part in ipairs(split) do
          if i == 1 then
            plans.put_shape(force, plan, id, part)
            ids[1] = id
          else ids[i] = plans.add_shape(force, plan, part) end
        end
      else plans.remove_shape(plan, id) end
      changed(id, was, ids)
    end
  end
end

-- Draws the next waiting shapes of a plan, up to a number of render objects.
local function load_some(force, plan, parts)
  local list, i = plan.waiting, plan.waiting_from
  while list[i] and parts > 0 do
    -- Its surface may have been deleted since.
    if game.get_surface(list[i].surface) then
      plans.add_shape(force, plan, list[i])
      parts = parts - #list[i].objects
    end
    parts, i = parts - 1, i + 1
  end
  plan.waiting_from = i
  if not list[i] then plan.waiting, plan.waiting_from = nil, nil end
end

local function add_shapes(force, plan, list)
  if #list == 0 then return end
  plan.waiting, plan.waiting_from = list, 1
  load_some(force, plan, PARTS_AT_ONCE)
  if plan.waiting then storage.loading = true end
end

-- Gives the next shapes the opacity of their plan, up to a number of render objects.
local function repaint_some(force, plan, parts)
  local viewers, on_ground = plans.viewers(force, plan.id)
  for _, shape in pairs(plan.shapes) do
    if shape.opacity ~= plan.opacity then
      if parts <= 0 then return end
      shape.opacity = plan.opacity
      local before = #shape.objects
      drawing.render(shape, force, viewers, on_ground)
      plan.parts = math.max(0, (plan.parts or 0) - before) + #shape.objects
      parts = parts - before - #shape.objects - 1
    end
  end
  plan.repaint = nil
end

-- Runs every tick. changed(force, plan) is called for every plan that has got further with loading.
function plans.load_waiting(changed)
  if not storage.loading then return end
  storage.loading = nil
  for force_index, data in pairs(storage.forces) do
    for _, plan in pairs(data.plans) do
      if plan.waiting then
        local force = game.forces[force_index]
        load_some(force, plan, PARTS_PER_TICK)
        if plan.waiting then storage.loading = true end
        changed(force, plan)
      end
      if plan.repaint then
        repaint_some(game.forces[force_index], plan, REPAINTS_PER_TICK)
        if plan.repaint then storage.loading = true end
      end
    end
  end
end

-- A copy of a plan that belongs to the player alone until they share it. The original is hidden for them, because the two
-- lie exactly on top of each other and a change to the copy could not be seen.
function plans.duplicate(player, plan_id)
  local original = plans.find(player, plan_id)
  if not original or original.waiting then return nil end
  local suffix = " (copy)"
  local copy = plans.create(player, shorten(original.name, MAX_NAME_LENGTH - #suffix) .. suffix)
  copy.private, copy.opacity = true, original.opacity
  local ids, copies = {}, {}
  for id in pairs(original.shapes) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local shape = {}
    for key, value in pairs(original.shapes[id]) do
      if key ~= "objects" and key ~= "simple" then shape[key] = type(value) == "table" and table.deepcopy(value) or value end
    end
    shape.objects = {}
    copies[#copies + 1] = shape
  end
  add_shapes(player.force, copy, copies)
  plans.set_enabled(player, plan_id, false)
  return copy
end

-- Upkeep ---------------------------------------------------------------------------------------------------------------

-- Draws a plan anew. With a surface index, only what lies on that surface.
function plans.redraw_plan(force, plan, surface_index)
  local viewers, on_ground = plans.viewers(force, plan.id)
  local parts = 0
  for _, shape in pairs(plan.shapes) do
    if not surface_index or shape.surface == surface_index then drawing.render(shape, force, viewers, on_ground) end
    parts = parts + #shape.objects
  end
  plan.parts = parts -- plans from before 1.8.1 have not been counted yet
end

function plans.redraw_all(surface_index)
  for _, force in pairs(game.forces) do
    if storage.forces[force.index] then
      for _, plan in pairs(storage.forces[force.index].plans) do plans.redraw_plan(force, plan, surface_index) end
    end
  end
end

function plans.forget_surface(surface_index)
  for _, data in pairs(storage.forces) do
    for _, plan in pairs(data.plans) do
      for id, shape in pairs(plan.shapes) do
        if shape.surface == surface_index then plans.remove_shape(plan, id) end
      end
    end
  end
end

-- The plans of a force that is about to disappear move to the force that takes it over, together with each player's
-- own settings for them.
function plans.merge_forces(source_index, source_players, destination)
  local source = storage.forces[source_index]
  if not source then return end
  local target, new_ids = plans.force_data(destination), {}
  local old_ids = {}
  for id in pairs(source.plans) do old_ids[#old_ids + 1] = id end
  table.sort(old_ids)
  for _, old_id in ipairs(old_ids) do
    local plan = source.plans[old_id]
    plan.id = target.next_plan_id
    target.next_plan_id = plan.id + 1
    target.plans[plan.id] = plan
    new_ids[old_id] = plan.id
  end
  for _, player_index in pairs(source_players) do
    local data = storage.players[player_index]
    if data then
      local visible = {}
      for old_id, value in pairs(data.visible_plans) do
        if new_ids[old_id] then visible[new_ids[old_id]] = value end
      end
      local removed = {}
      for old_id in pairs(data.removed_plans or {}) do
        if new_ids[old_id] then removed[new_ids[old_id]] = true end
      end
      data.removed_plans = removed
      data.visible_plans = visible
      data.active_plan = data.active_plan and new_ids[data.active_plan]
      data.renaming, data.confirm_delete = nil, nil
      local history = {}
      for _, entry in ipairs(data.history) do
        if new_ids[entry.plan] then
          entry.plan = new_ids[entry.plan]
          history[#history + 1] = entry
        end
      end
      data.history = history
    end
  end
  storage.forces[source_index] = nil
end

-- Private plans go with a player who changes sides, shared ones stay with the team. Plan ids belong to a force, so the
-- player's other settings start anew.
function plans.player_changed_force(player, old_force_index)
  local data = plans.player_data(player)
  data.active_plan, data.visible_plans, data.removed_plans, data.history = nil, {}, {}, {}
  data.renaming, data.confirm_delete = nil, nil
  local old, new = storage.forces[old_force_index], plans.force_data(player.force)
  if not old or old == new then return end
  local own = {}
  for id, plan in pairs(old.plans) do
    if plan.private and plan.creator == player.index then own[#own + 1] = id end
  end
  table.sort(own)
  for _, id in ipairs(own) do
    local plan = old.plans[id]
    old.plans[id] = nil
    plan.id = new.next_plan_id
    new.next_plan_id = plan.id + 1
    new.plans[plan.id] = plan
    plans.redraw_plan(player.force, plan)
  end
end

-- Nobody else could ever reach the private plans of a player who is removed from the game.
function plans.forget_player(player_index)
  for _, data in pairs(storage.forces) do
    for id, plan in pairs(data.plans) do
      if plan.private and plan.creator == player_index then
        for _, shape in pairs(plan.shapes) do drawing.destroy(shape) end
        data.plans[id] = nil
      end
    end
  end
  storage.players[player_index] = nil
end

-- Export and import ----------------------------------------------------------------------------------------------------

local function round(value)
  return math.floor(value * 100 + 0.5) / 100
end

-- The text is JSON, compressed and written as base64 by the game's own encoder. Import also takes the bare JSON.
function plans.export(player, plan_id)
  local plan = plans.find(player, plan_id)
  if not plan or plan.waiting then return nil end
  local entries, ids, format = {}, {}, FORMAT
  for id in pairs(plan.shapes) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local shape = plan.shapes[id]
    local surface = game.get_surface(shape.surface)
    if surface then
      local points = {}
      for _, point in ipairs(shape.points) do
        points[#points + 1] = round(point.x)
        points[#points + 1] = round(point.y)
      end
      local inside
      if shape.inside then
        inside = {}
        for i, row in ipairs(shape.inside.rows) do
          inside[i] = { math.floor((row[1] + shape.inside.y) * 1000 + 0.5) / 1000 }
          for k = 2, #row do inside[i][k] = round(row[k] + shape.inside.x) end
        end
      end
      format = math.max(format, FORMAT_OF_TYPE[shape.type] or FORMAT)
      entries[#entries + 1] = {
        type = shape.type,
        surface = surface.name,
        points = points,
        color = shape.color and color.to_hex(shape.color) or nil,
        width = shape.width and round(shape.width) or nil,
        line = shape.line,
        filled = shape.filled or nil,
        fill = shape.filled and shape.fill and color.to_hex(shape.fill) or nil,
        preset = shape.preset,
        closed = shape.closed or nil,
        pieces = shape.pieces,
        inside = inside,
        sprite = shape.sprite,
        text = shape.text,
        size = shape.size and round(shape.size) or nil
      }
    end
  end
  return helpers.encode_string(helpers.table_to_json({ map_planner = format, name = plan.name, opacity = plan.opacity, shapes = entries }))
end

-- True for an ordinary number between the limits. Rules out NaN as well, which fails every comparison.
local function number_within(value, low, high)
  return type(value) == "number" and value >= low and value <= high
end

local POINTS_NEEDED = { free = 1, line = 2, arrow = 2, square = 2, circle = 2, preset = 2, path = 6, cut = 0, text = 1, icon = 1 }
local ANY_NUMBER = { free = true, path = true, cut = true }

-- What the eraser has left of a shape. Returns nil when the lines or the inside don't make sense.
local function read_cut(entry, points)
  local pieces, inside, total, numbers = {}, nil, 0, 0
  if type(entry.pieces) ~= "table" then return nil end
  for i, piece in ipairs(entry.pieces) do
    if type(piece) ~= "table" or not number_within(piece.count, 1, #points) or piece.count % 1 ~= 0 then return nil end
    if piece.head ~= nil and not number_within(piece.head, 0, MAX_WIDTH) then return nil end
    pieces[i] = { count = piece.count, head = piece.head, closed = piece.closed == true or nil, thin = piece.thin == true or nil }
    total = total + piece.count
  end
  if total ~= #points then return nil end
  if entry.inside ~= nil then
    if type(entry.inside) ~= "table" or #entry.inside < 2 then return nil end
    local rows = {}
    for i, row in ipairs(entry.inside) do
      if type(row) ~= "table" or #row % 2 ~= 1 then return nil end
      rows[i] = {}
      for k, value in ipairs(row) do
        if not number_within(value, -MAX_COORDINATE, MAX_COORDINATE) or k > 2 and value < row[k - 1] then return nil end
        rows[i][k] = value
      end
      if i > 1 and row[1] <= rows[i - 1][1] then return nil end
      numbers = numbers + #row
    end
    if #rows[1] == 1 or #rows[#rows] == 1 then return nil end
    inside = { x = 0, y = 0, rows = rows }
  end
  if #points == 0 and not inside then return nil end
  return pieces, inside, numbers
end

-- Returns the shape and how many numbers it holds besides its points.
local function read_shape(entry, player)
  if type(entry) ~= "table" or type(entry.type) ~= "string" or not drawing.is_type(entry.type) then return nil end
  if type(entry.points) ~= "table" then return nil end
  local points, count = {}, #entry.points
  if count % 2 ~= 0 then return nil end
  for i = 1, count, 2 do
    local x, y = entry.points[i], entry.points[i + 1]
    if not (number_within(x, -MAX_COORDINATE, MAX_COORDINATE) and number_within(y, -MAX_COORDINATE, MAX_COORDINATE)) then return nil end
    points[#points + 1] = { x = x, y = y }
  end
  local needed = POINTS_NEEDED[entry.type]
  if #points < needed or (not ANY_NUMBER[entry.type] and #points ~= needed) then return nil end

  if entry.type == "path" and (#points % 3 ~= 0 or #points > 3 * paths.MAX_DOTS) then return nil end

  -- A planet this save doesn't have: the shape goes where the player is looking.
  local pieces, inside, numbers
  if entry.type == "cut" then
    pieces, inside, numbers = read_cut(entry, points)
    if not pieces then return nil end
  end
  local surface = type(entry.surface) == "string" and game.get_surface(entry.surface) or player.surface
  local shape = { type = entry.type, surface = surface.index, points = points, objects = {} }
  if entry.type == "icon" then
    if type(entry.sprite) ~= "string" or #entry.sprite > 250 or not number_within(entry.size, 0.1, MAX_ICON_SIZE) then return nil end
    shape.sprite, shape.size = entry.sprite, entry.size
  elseif entry.type == "text" then
    shape.color, shape.text, shape.size = color.from_hex(entry.color), plans.clean_text(entry.text), entry.size
    if not shape.color or not shape.text or not number_within(entry.size, 0.1, MAX_TEXT_SIZE) then return nil end
  else
    shape.color = color.from_hex(entry.color)
    if not shape.color or not number_within(entry.width, 0.1, MAX_WIDTH) then return nil end
    shape.width = entry.width
    if entry.line ~= nil then
      if type(entry.line) ~= "string" or not strokes.is_style(entry.line) then return nil end
      if entry.line ~= "solid" then shape.line = entry.line end
    end
    shape.filled = entry.filled == true and (entry.type == "square" or entry.type == "circle" or entry.type == "preset" or entry.type == "path" and entry.closed == true or inside ~= nil)
    shape.pieces, shape.inside = pieces, inside
    if shape.filled and entry.fill ~= nil then
      shape.fill = color.from_hex(entry.fill)
      if not shape.fill then return nil end
    end
    if entry.type == "path" then shape.closed = entry.closed == true end
    if entry.type == "preset" then
      if type(entry.preset) ~= "string" or not shapes.is_name(entry.preset) then return nil end
      shape.preset = entry.preset
    end
  end
  return shape, numbers
end

-- The game itself crashes on JSON with a hundred thousand brackets inside each other, so those are counted first. Brackets
-- inside words don't count.
local function is_too_deep(json)
  local depth, at = 0, 1
  while true do
    at = json:find('["%[%]{}]', at)
    if not at then return false end
    local sign = json:sub(at, at)
    if sign == '"' then
      repeat
        at = json:find('["\\]', at + 1)
        if not at then return false end
        local escaped = json:sub(at, at) == "\\"
        if escaped then at = at + 1 end
      until not escaped
    elseif sign == "[" or sign == "{" then
      depth = depth + 1
      if depth > MAX_JSON_DEPTH then return true end
    else
      depth = math.max(0, depth - 1)
    end
    at = at + 1
  end
end

local function trim(text)
  local first, last = text:find("%S"), #text
  if not first then return "" end
  while text:find("^%s", last) do last = last - 1 end
  return text:sub(first, last)
end

-- Returns the new plan, or nil and the locale key of what went wrong. Nothing is created unless every shape is sound.
function plans.import(player, text)
  text = type(text) == "string" and trim(text) or ""
  if text == "" then return nil, "map-planner.import-empty" end
  if #text > MAX_IMPORT_LENGTH then return nil, "map-planner.import-too-large" end
  local json = text:sub(1, 1) == "{" and text or helpers.decode_string(text)
  if json and #json > MAX_JSON_LENGTH then return nil, "map-planner.import-too-large" end
  local data = json and not is_too_deep(json) and helpers.json_to_table(json)
  if type(data) ~= "table" or not data.map_planner or type(data.shapes) ~= "table" then return nil, "map-planner.import-invalid" end
  if not number_within(data.map_planner, FORMAT, NEWEST_FORMAT) then return nil, "map-planner.import-newer" end
  if #data.shapes > MAX_IMPORT_SHAPES then return nil, "map-planner.import-too-large" end
  local sound, point_count = {}, 0
  for _, entry in ipairs(data.shapes) do
    local shape, numbers = read_shape(entry, player)
    if not shape then return nil, "map-planner.import-invalid" end
    point_count = point_count + #shape.points + (numbers or 0) / 2
    if point_count > MAX_IMPORT_POINTS then return nil, "map-planner.import-too-large" end
    sound[#sound + 1] = shape
  end
  local plan = plans.create(player, data.name)
  if number_within(data.opacity, plans.MIN_OPACITY, 0.99) then plan.opacity = round(data.opacity) end
  add_shapes(player.force, plan, sound)
  return plan
end

return plans

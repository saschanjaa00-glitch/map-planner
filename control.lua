-- Map Planner. This file only connects the game's events to the modules in scripts/.
--
-- All state is in `storage`. The local variables at the top of any file hold modules, functions and constants that never
-- change while the game runs, so every player in a multiplayer game computes the same thing.
local gui = require("scripts.gui")
local input = require("scripts.input")
local plans = require("scripts.plans")

-- Setup ----------------------------------------------------------------------------------------------------------------

local function set_up_player(player)
  plans.player_data(player)
  gui.add_button(player)
end

script.on_init(function()
  plans.init_storage()
  for _, player in pairs(game.players) do set_up_player(player) end
end)

-- Handlers are registered below, outside any function, so they are in place after loading too. The mod keeps no
-- metatables and no copies of `storage`, which leaves nothing to restore here.
script.on_load(function() end)

script.on_configuration_changed(function()
  plans.init_storage()
  for _, player in pairs(game.players) do
    plans.player_data(player)
    local data = plans.player_data(player)
    data.icon = input.plain_signal(data.icon)
    if data.icon and not helpers.is_valid_sprite_path(input.sprite_of(data.icon)) then data.icon = nil end
    gui.rebuild(player)
  end
  -- An icon from a mod that was removed is drawn as a question mark, and comes back when the mod does.
  plans.redraw_all()
end)

-- Players and forces ---------------------------------------------------------------------------------------------------

script.on_event(defines.events.on_player_created, function(event)
  set_up_player(game.get_player(event.player_index))
end)

script.on_event(defines.events.on_player_joined_game, function(event)
  local player = game.get_player(event.player_index)
  set_up_player(player)
  plans.sync_force(player.force)
  gui.refresh_plans(player)
end)

script.on_event(defines.events.on_player_left_game, function(event)
  local player = game.get_player(event.player_index)
  local changed = input.set_tool(player, nil)
  gui.refresh_tools(player)
  if changed then gui.refresh_force(player.force) end
end)

script.on_event(defines.events.on_player_removed, function(event)
  plans.forget_player(event.player_index)
end)

script.on_event(defines.events.on_player_changed_force, function(event)
  local player = game.get_player(event.player_index)
  input.let_go(player)
  -- While two forces merge, the players are moved first. Their settings are carried over in on_forces_merging.
  if not (event.force.valid and storage.merging == event.force.index) then
    if event.force.valid then plans.player_changed_force(player, event.force.index) end
    if event.force.valid then plans.sync_force(event.force) end
    plans.sync_force(player.force)
  end
  gui.refresh_tools(player)
  gui.refresh_plans(player)
end)

script.on_event(defines.events.on_forces_merging, function(event)
  local members = {}
  for _, player in pairs(event.source.players) do members[#members + 1] = player.index end
  storage.merging = event.source.index
  plans.merge_forces(event.source.index, members, event.destination)
end)

script.on_event(defines.events.on_forces_merged, function(event)
  storage.merging = nil
  plans.redraw_all()
  gui.refresh_force(event.destination)
end)

-- Surfaces -------------------------------------------------------------------------------------------------------------

script.on_event(defines.events.on_pre_surface_deleted, function(event)
  for _, player in pairs(game.players) do
    input.forget_surface(player, event.surface_index)
    gui.refresh_tools(player)
  end
  plans.forget_surface(event.surface_index)
end)

script.on_event(defines.events.on_surface_cleared, function(event)
  plans.redraw_all(event.surface_index)
end)

-- The mouse ------------------------------------------------------------------------------------------------------------

-- Runs one of the drawing steps and shows a changed list of plans to the whole team.
local function mouse(step)
  return function(event)
    local player = game.get_player(event.player_index)
    if input.reveal_ground(player, event) then gui.refresh_plans(player) end
    if step(player, event) then gui.refresh_force(player.force) end
  end
end

script.on_event(defines.events.on_player_start_selected_area, mouse(input.on_start))
script.on_event(defines.events.on_player_change_selected_area, mouse(input.on_change))
script.on_event(defines.events.on_player_cancel_selected_area, mouse(input.on_cancel))

local function finish(event)
  mouse(input.on_finish)(event)
  local player = game.get_player(event.player_index)
  gui.open_typing(player)
  if input.uses_dots(player) then gui.refresh_tools(player) end
end

local function finish_reverse(event)
  mouse(input.on_reverse)(event)
  gui.refresh_tools(game.get_player(event.player_index))
end

script.on_event(defines.events.on_player_selected_area, finish)
script.on_event(defines.events.on_player_alt_selected_area, finish) -- with Shift held
script.on_event(defines.events.on_player_super_forced_selected_area, finish) -- with Ctrl and Shift held
script.on_event(defines.events.on_player_reverse_selected_area, finish_reverse)
script.on_event(defines.events.on_player_alt_reverse_selected_area, finish_reverse)

script.on_event(defines.events.on_player_cursor_stack_changed, function(event)
  local player = game.get_player(event.player_index)
  if input.on_cursor_changed(player) then
    gui.refresh_tools(player)
    gui.refresh_force(player.force) -- typed words may have started a new plan
  end
end)

script.on_event(defines.events.on_player_controller_changed, function(event)
  local player = game.get_player(event.player_index)
  if input.on_controller_changed(player) then gui.refresh_tools(player) end
end)

-- The tool belongs in the hand only, so one that is dropped on the ground vanishes.
script.on_event(defines.events.on_player_dropped_item, function(event)
  local entity = event.entity
  if entity and entity.valid and entity.stack.valid_for_read and input.is_tool_item(entity.stack.name) then entity.destroy() end
end)

-- Keys and shortcut ----------------------------------------------------------------------------------------------------

script.on_event("map-planner-toggle", function(event)
  gui.toggle(game.get_player(event.player_index))
end)

script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name == "map-planner-toggle" then gui.toggle(game.get_player(event.player_index)) end
end)

script.on_event("map-planner-mouse-down", function(event)
  local player = game.get_player(event.player_index)
  input.on_mouse_down(player, event)
  gui.on_mouse_down(player, event.cursor_display_location)
end)

script.on_event("map-planner-undo", function(event)
  local player = game.get_player(event.player_index)
  input.on_undo_key(player)
  gui.refresh_tools(player)
end)

script.on_event(defines.events.on_undo_applied, function(event)
  input.on_game_undo(game.get_player(event.player_index))
end)

gui.register_events()

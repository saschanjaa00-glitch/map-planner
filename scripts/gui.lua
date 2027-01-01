-- The top-left button, the planner window and the window for sharing.
--
-- Every element that reacts carries the name of its handler in its tags ("map_planner"). The handlers are in the
-- tables at the end of the file, one table per kind of event.
local mod_gui = require("mod-gui")
local color = require("scripts.color")
local input = require("scripts.input")
local plans = require("scripts.plans")
local shapes = require("scripts.shapes")
local strokes = require("scripts.strokes")

local gui = {}

local BUTTON = "map_planner_button"
local WINDOW = "map_planner_window"
local SHARE = "map_planner_share"
local PICKER = "map_planner_picker"
local WHEEL = "map_planner_wheel"
local TYPING = "map_planner_typing"
local PAD = "map_planner_wheel_pad"

-- These go with the styles in data-final-fixes.lua.
local NAME_WIDTH = 160
local SCROLL_BAR_WIDTH = 12
local PLANS_WITHOUT_SCROLLING = 6
-- The field for typing on the map, about as large as it comes out, and its distance from the spot.
local TYPING_WIDTH, TYPING_HEIGHT, TYPING_GAP = 324, 72, 20
-- Where the wheel lies in the color box, and how large a cell of it is.
local WHEEL_LEFT, WHEEL_TOP, WHEEL_CELL = 74, 52, 8
local PAD_REST_TICKS = 30
local MIN_OPACITY = plans.MIN_OPACITY * 100
local WINDOW_WIDTH = 364 -- the planner and the color box, with their frames

local TOOL_SPRITES = {
  free = "map-planner-free",
  line = "utility/line_icon",
  arrow = "map-planner-arrow",
  square = "utility/brush_square_shape",
  circle = "utility/brush_circle_shape",
  preset = "map-planner-shapes",
  path = "map-planner-path",
  points = "map-planner-points",
  text = "map-planner-text",
  icon = "utility/custom_tag_icon",
  move = "map-planner-move",
  eraser = "map-planner-eraser"
}

local function get_window(player)
  local window = player.gui.screen[WINDOW]
  return window and window.valid and window or nil
end

-- Finds a named element anywhere below another one, except among the hundreds of cells of the color wheel.
local function find(root, name)
  if root.name == name then return root end
  if root.name == WHEEL then return nil end
  for _, child in pairs(root.children) do
    local found = find(child, name)
    if found then return found end
  end
  return nil
end

-- A thin line between sections. Everwood has one of its own, drawn for wooden windows.
local function add_divider(parent)
  if helpers.is_valid_sprite_path("lunas-line-wood") then
    local row = parent.add({ type = "flow", style = "map_planner_row" })
    row.add({ type = "empty-widget", style = "map_planner_filler" })
    row.add({ type = "sprite", sprite = "lunas-line-wood" })
    row.add({ type = "empty-widget", style = "map_planner_filler" })
  else
    parent.add({ type = "line", direction = "horizontal" })
  end
end

-- The color box stays beside the planner, so it has nothing to drag.
local function add_title_bar(window, caption, close_action, fixed)
  local bar = window.add({ type = "flow", style = "map_planner_row" })
  if not fixed then bar.drag_target = window end
  bar.add({ type = "label", name = "map_planner_title", style = "frame_title", caption = caption, ignored_by_interaction = true })
  bar.add({ type = "empty-widget", style = fixed and "map_planner_filler" or "map_planner_drag_handle", ignored_by_interaction = true })
  bar.add({
    type = "sprite-button", style = "frame_action_button", sprite = "utility/close",
    tooltip = { "gui.close" }, tags = { map_planner = close_action }
  })
end

-- Building -------------------------------------------------------------------------------------------------------------

local function build_tools(parent, data)
  parent.add({ type = "label", name = "map_planner_tool_name", style = "map_planner_heading" })
  local row = parent.add({ type = "table", name = "map_planner_tools", column_count = 6, style = "map_planner_tool_table" })
  for _, tool in ipairs(input.TOOLS) do
    row.add({
      type = "sprite-button", name = "map_planner_tool_" .. tool, style = "map_planner_tool_button", sprite = TOOL_SPRITES[tool],
      tooltip = { "map-planner.tool-tooltip", { "map-planner.tool-" .. tool }, { "map-planner.help-" .. tool } },
      tags = { map_planner = "tool", tool = tool }
    })
  end
  -- One row of a fixed height for whatever the tool can be told, so nothing below it moves when the tool changes.
  local options = parent.add({ type = "flow", name = "map_planner_options", style = "map_planner_options" })
  options.add({
    type = "checkbox", name = "map_planner_filled", style = "map_planner_filled", state = data.filled, caption = { "map-planner.filled" },
    tooltip = { "map-planner.filled-tooltip" }, tags = { map_planner = "filled" }
  })
  options.add({
    type = "checkbox", name = "map_planner_curved", style = "map_planner_curved", state = false, caption = { "map-planner.curved" },
    tooltip = { "map-planner.curved-tooltip" }, tags = { map_planner = "curved" }
  })
  options.add({
    type = "button", name = "map_planner_finish", style = "map_planner_finish", caption = { "map-planner.finish" },
    tooltip = { "map-planner.finish-tooltip" }, tags = { map_planner = "finish_path" }
  })
  options.add({ type = "label", name = "map_planner_points_hint", caption = { "map-planner.points-hint" } })
  options.add({
    type = "button", name = "map_planner_bend", style = "map_planner_half_button", tooltip = { "map-planner.bend-tooltip" },
    tags = { map_planner = "bend" }
  })
  options.add({
    type = "button", name = "map_planner_remove_dot", style = "map_planner_half_button", caption = { "map-planner.remove-dot" },
    tooltip = { "map-planner.remove-dot-tooltip" }, tags = { map_planner = "remove_dot" }
  })
  options.add({ type = "label", name = "map_planner_eraser_hint", caption = { "map-planner.eraser-hint" } })
  options.add({ type = "label", name = "map_planner_text_hint", caption = { "map-planner.text-hint" } })
  options.add({ type = "label", name = "map_planner_icon_caption", style = "map_planner_side_label", caption = { "map-planner.icon" } })
  local names = {}
  for i, name in ipairs(shapes.NAMES) do names[i] = { "map-planner.shape-" .. name } end
  options.add({ type = "drop-down", name = "map_planner_shape", style = "map_planner_dropdown", items = names, tags = { map_planner = "shape" } })
  options.add({
    type = "choose-elem-button", name = "map_planner_icon", style = "map_planner_icon_button", elem_type = "signal", signal = data.icon,
    tags = { map_planner = "icon" }
  })
  local thicknesses = parent.add({ type = "flow", style = "map_planner_row" })
  for thickness = 1, 3 do
    thicknesses.add({
      type = "sprite-button", name = "map_planner_thickness_" .. thickness, style = "map_planner_thickness_button",
      sprite = "map-planner-thickness-" .. thickness, tooltip = { "map-planner.thickness-" .. thickness },
      tags = { map_planner = "thickness", thickness = thickness }
    })
  end
  local lines = parent.add({ type = "flow", style = "map_planner_lines" })
  for _, line in ipairs(strokes.STYLES) do
    lines.add({
      type = "sprite-button", name = "map_planner_line_" .. line, style = "map_planner_line_button", sprite = "map-planner-line-" .. line,
      tooltip = { "map-planner.line-" .. (line == "bots" and plans.with_everwood() and "owls" or line) }, tags = { map_planner = "line", line = line }
    })
  end
  local actions = parent.add({ type = "flow", style = "map_planner_row" })
  actions.add({
    type = "button", style = "map_planner_half_button", caption = { "map-planner.undo" }, tooltip = { "map-planner.undo-tooltip" },
    tags = { map_planner = "undo" }
  })
  actions.add({
    type = "button", name = "map_planner_show_all", style = "map_planner_half_button", tooltip = { "map-planner.show-all-tooltip" },
    tags = { map_planner = "show_all" }
  })
end

-- A button showing one color. Button styles can't change color while the game runs, but a full progress bar can.
local function add_color_button(parent, name, style, tags, tooltip)
  local button = parent.add({ type = "button", name = name, style = style, tooltip = tooltip, tags = tags })
  button.add({ type = "progressbar", name = "color", style = style .. "_color", value = 1, ignored_by_interaction = true })
end

local function build_color(parent)
  parent.add({ type = "label", style = "map_planner_heading", caption = { "map-planner.color" } })
  -- One row for each color. The one that is chosen here is the one the color squares change.
  for _, target in ipairs({ "border", "fill" }) do
    local row = parent.add({ type = "flow", style = "map_planner_row" })
    row.add({
      type = "radiobutton", name = "map_planner_" .. target, style = "map_planner_side_radio", state = false,
      caption = { "map-planner." .. target }, tooltip = { "map-planner." .. target .. "-tooltip" }, tags = { map_planner = "target", target = target }
    })
    add_color_button(row, "map_planner_preview_" .. target, "map_planner_preview", { map_planner = "wheel_for", target = target }, { "map-planner.preview-tooltip" })
    row.add({
      type = "textfield", name = "map_planner_hex_" .. target, style = "map_planner_hex", tooltip = { "map-planner.hex-tooltip" },
      tags = { map_planner = "hex", target = target }
    })
  end
  local presets = parent.add({ type = "flow", style = "map_planner_swatches" })
  for index in ipairs(color.presets(plans.with_everwood())) do
    add_color_button(presets, "map_planner_swatch_" .. index, "map_planner_swatch", { map_planner = "preset", index = index })
  end
end

local function build_wheel(parent)
  local row = parent.add({ type = "flow", style = "map_planner_row" })
  row.add({ type = "empty-widget", style = "map_planner_filler" })
  local frame = row.add({ type = "frame", style = "map_planner_wheel" })
  row.add({ type = "empty-widget", style = "map_planner_filler" })
  local radius = color.WHEEL_RADIUS
  local cells = frame.add({ type = "table", name = WHEEL, style = "map_planner_wheel_table", column_count = 2 * radius + 1 })
  for y = -radius, radius do
    for x = -radius, radius do
      if color.on_wheel(x, y) then
        cells.add({ type = "sprite-button", name = x .. "," .. y, style = "map_planner_wheel_cell", tags = { map_planner = "wheel", x = x, y = y } })
      else
        cells.add({ type = "empty-widget", style = "map_planner_wheel_gap" })
      end
    end
  end
end

local function build_picker(parent)
  build_wheel(parent)
  local row = parent.add({ type = "flow", style = "map_planner_row" })
  row.add({ type = "progressbar", name = "map_planner_picker_preview", style = "map_planner_preview_color", value = 1 })
  row.add({
    type = "textfield", name = "map_planner_picker_hex", style = "map_planner_field", tooltip = { "map-planner.hex-tooltip" },
    tags = { map_planner = "picker_hex" }
  })
  local sliders = parent.add({ type = "table", column_count = 3, style = "map_planner_slider_table" })
  for _, channel in ipairs({ "h", "s", "v" }) do
    local maximum = channel == "h" and 360 or 100
    sliders.add({ type = "label", style = "map_planner_side_label", caption = { "map-planner.channel-" .. channel } })
    sliders.add({
      type = "slider", name = "map_planner_slider_" .. channel, style = "map_planner_slider",
      minimum_value = 0, maximum_value = maximum, value_step = 1, tags = { map_planner = "slider", channel = channel }
    })
    sliders.add({
      type = "textfield", name = "map_planner_number_" .. channel, style = "map_planner_number",
      numeric = true, allow_decimal = false, allow_negative = false, tags = { map_planner = "number", channel = channel, maximum = maximum }
    })
  end
  parent.add({
    type = "button", name = "map_planner_reset", style = "map_planner_full_button", caption = { "map-planner.reset" },
    tooltip = { "map-planner.reset-tooltip" }, tags = { map_planner = "reset" }
  })
end

local function build_plans(parent)
  parent.add({ type = "label", style = "map_planner_heading", caption = { "map-planner.plans" } })
  parent.add({
    type = "checkbox", name = "map_planner_on_ground", state = true, caption = { "map-planner.on-ground" },
    tooltip = { "map-planner.on-ground-tooltip" }, tags = { map_planner = "on_ground" }
  })
  local opacity = parent.add({ type = "flow", style = "map_planner_row" })
  opacity.add({ type = "label", style = "map_planner_side_label", caption = { "map-planner.opacity" }, tooltip = { "map-planner.opacity-tooltip" } })
  opacity.add({
    type = "slider", name = "map_planner_opacity", style = "map_planner_slider", tooltip = { "map-planner.opacity-tooltip" },
    minimum_value = MIN_OPACITY, maximum_value = 100, value_step = 1, tags = { map_planner = "opacity" }
  })
  opacity.add({
    type = "textfield", name = "map_planner_opacity_number", style = "map_planner_number", tooltip = { "map-planner.opacity-tooltip" },
    numeric = true, allow_decimal = false, allow_negative = false, tags = { map_planner = "opacity" }
  })
  parent.add({ type = "scroll-pane", name = "map_planner_plans", style = "map_planner_plans", horizontal_scroll_policy = "never" })
  parent.add({ type = "button", style = "map_planner_wide_button", caption = { "map-planner.new-plan" }, tags = { map_planner = "new_plan" } })
  local row = parent.add({ type = "flow", style = "map_planner_row" })
  row.add({
    type = "button", name = "map_planner_duplicate", style = "map_planner_third_button", caption = { "map-planner.duplicate" },
    tooltip = { "map-planner.duplicate-tooltip" }, tags = { map_planner = "duplicate" }
  })
  row.add({
    type = "button", name = "map_planner_export", style = "map_planner_third_button", caption = { "map-planner.export" },
    tooltip = { "map-planner.export-tooltip" }, tags = { map_planner = "export" }
  })
  row.add({
    type = "button", style = "map_planner_third_button", caption = { "map-planner.import" },
    tooltip = { "map-planner.import-tooltip" }, tags = { map_planner = "import" }
  })
end

-- Refreshing -----------------------------------------------------------------------------------------------------------

-- Set while the mod itself closes the field, which the game may report in the same way as Escape.
local closing_typing = false

local function close_typing(player)
  local frame = player.gui.screen[TYPING]
  if not frame then return end
  closing_typing = true
  frame.destroy()
  closing_typing = false
end

function gui.refresh_tools(player)
  if not plans.player_data(player).pending_text then close_typing(player) end
  local window = get_window(player)
  if not window then return end
  local data = plans.player_data(player)
  for _, tool in ipairs(input.TOOLS) do
    find(window, "map_planner_tool_" .. tool).toggled = data.tool == tool
  end
  find(window, "map_planner_tool_name").caption = data.tool and { "map-planner.tool-" .. data.tool } or { "map-planner.no-tool" }
  local filled = find(window, "map_planner_filled")
  filled.enabled, filled.state = input.can_fill(data.tool), data.filled
  -- Without a tool everything can be set up for the next one.
  local has_line = not data.tool or input.has_line(data.tool)
  -- With the text tool the three thicknesses are three sizes of letters.
  local letters = data.tool == "text"
  -- With the eraser they are the size of what goes when Shift is held.
  local eraser = data.tool == "eraser"
  local chosen = letters and (data.text_size or 2) or eraser and (data.eraser_size or 2) or data.thickness or 1
  local kind = letters and "letters-" or "thickness-"
  for thickness = 1, 3 do
    local button = find(window, "map_planner_thickness_" .. thickness)
    button.toggled, button.enabled = chosen == thickness, letters or eraser or has_line
    button.sprite, button.tooltip = "map-planner-" .. kind .. thickness, { "map-planner." .. (eraser and "eraser-" or kind) .. thickness }
  end
  for _, line in ipairs(strokes.STYLES) do
    local button = find(window, "map_planner_line_" .. line)
    button.toggled, button.enabled = (data.line or "solid") == line, has_line
  end
  local preset, text, icon = data.tool == "preset", data.tool == "text", data.tool == "icon"
  local path, dot = data.tool == "path", input.chosen_dot(player)
  filled.visible = not text and not icon and data.tool ~= "points" and not eraser
  find(window, "map_planner_eraser_hint").visible = eraser
  local curved, finish = find(window, "map_planner_curved"), find(window, "map_planner_finish")
  curved.visible, curved.state = path, data.curved or false
  finish.visible, finish.enabled = path, input.can_finish_path(player)
  local bend, remove = find(window, "map_planner_bend"), find(window, "map_planner_remove_dot")
  find(window, "map_planner_points_hint").visible = data.tool == "points" and not dot
  bend.visible, remove.visible = dot ~= nil, dot ~= nil
  bend.caption = { dot and dot.curved and "map-planner.make-corner" or "map-planner.make-curve" }
  remove.enabled = dot ~= nil and dot.removable
  find(window, "map_planner_text_hint").visible = text
  find(window, "map_planner_icon_caption").visible = icon
  local shape = find(window, "map_planner_shape")
  shape.visible = preset
  for i, name in ipairs(shapes.NAMES) do
    if name == input.preset(player) then shape.selected_index = i end
  end
  find(window, "map_planner_icon").visible = icon
  find(window, "map_planner_icon").elem_value = data.icon
  gui.refresh_color(player)
end

-- After a click with the text tool: a field right below the spot, ready for typing.
function gui.open_typing(player)
  local shape = plans.player_data(player).pending_text
  close_typing(player)
  if not shape then return end
  local frame = player.gui.screen.add({ type = "frame", name = TYPING, direction = "vertical", style = "map_planner_typing", tags = { map_planner = "typing" } })
  frame.add({ type = "label", caption = { "map-planner.type-here" } })
  local row = frame.add({ type = "flow", style = "map_planner_row" })
  local field = row.add({ type = "textfield", name = "map_planner_label", style = "map_planner_field", tags = { map_planner = "label" } })
  row.add({
    type = "sprite-button", name = "map_planner_text_done", style = "map_planner_small_button", sprite = "utility/check_mark",
    tooltip = { "map-planner.text-done" }, tags = { map_planner = "text_done" }
  })
  row.add({
    type = "sprite-button", name = "map_planner_text_cancel", style = "map_planner_small_button", sprite = "utility/trash",
    tooltip = { "map-planner.text-cancel" }, tags = { map_planner = "text_cancel" }
  })
  local at, scale, screen = input.screen_position(player, shape.points[1]), player.display_scale, player.display_resolution
  local width, height = TYPING_WIDTH * scale, TYPING_HEIGHT * scale
  -- Below the words, or above them at the bottom of the screen, and never over the edge.
  local y = at.y + TYPING_GAP * scale
  if y + height > screen.height then y = at.y - TYPING_GAP * scale - height end
  frame.location = {
    x = math.floor(math.max(0, math.min(screen.width - width, at.x - width / 2))),
    y = math.floor(math.max(0, y))
  }
  -- Being the open window is what makes Escape close it.
  player.opened = frame
  field.focus()
end

-- Lines, text and the like have no inside, so with those tools the picker always changes the border.
local function edits_fill(data)
  return data.edits_fill and (not data.tool or input.can_fill(data.tool)) or false
end

local function standard_preset(index)
  return color.presets(plans.with_everwood())[index]
end

local function preset_hex(data, index)
  return data.presets and data.presets[index] or standard_preset(index)
end

local function chosen_target(data)
  return edits_fill(data) and "fill" or "border"
end

-- A target is "border", "fill" or the index of a color square. Returns its color and its slider positions.
local function color_of(data, target)
  if target == "border" or target == "fill" and not data.fill_color then return data.selected_color, data.hsv end
  if target == "fill" then return data.fill_color, data.fill_hsv end
  local value = color.from_hex(preset_hex(data, target))
  return value, data.picker_hsv or color.to_hsv(value)
end

local function picker_target(data)
  return data.picker == "chosen" and chosen_target(data) or data.picker
end

local function get_picker(player)
  local picker = player.gui.screen[PICKER]
  return picker and picker.valid and picker or nil
end

-- The ring on the wheel covers 3 by 3 cells, each showing its part of the picture.
local function move_marker(wheel, x, y)
  local old = wheel.tags
  if old.x == x and old.y == y then return end
  local function each(cx, cy, sprite)
    for dy = -1, 1 do
      for dx = -1, 1 do
        local cell = color.on_wheel(cx + dx, cy + dy) and wheel[(cx + dx) .. "," .. (cy + dy)]
        if cell then cell.sprite = sprite and "map-planner-marker-" .. (dx + 2) .. "-" .. (dy + 2) or "" end
      end
    end
  end
  if old.x then each(old.x, old.y, false) end
  each(x, y, true)
  wheel.tags = { x = x, y = y }
end

local function refresh_picker(player, except)
  local picker, data = get_picker(player), plans.player_data(player)
  if not picker then return end
  local target = picker_target(data)
  local value, hsv = color_of(data, target)
  local is_preset = type(target) == "number"
  find(picker, "map_planner_title").caption = { "map-planner.picker-" .. (is_preset and "preset" or target) }
  find(picker, "map_planner_picker_preview").style.color = value
  local hex = find(picker, "map_planner_picker_hex")
  if hex ~= except then hex.text = color.to_hex(value) end
  for _, channel in ipairs({ "h", "s", "v" }) do
    local slider, number = find(picker, "map_planner_slider_" .. channel), find(picker, "map_planner_number_" .. channel)
    if slider ~= except then slider.slider_value = hsv[channel] end
    if number ~= except then number.text = tostring(hsv[channel]) end
  end
  move_marker(find(picker, WHEEL), color.to_wheel(hsv.h, hsv.s))
  -- A click into the box may have brought it in front of the pad.
  local pad = player.gui.screen[PAD]
  if pad and not (data.wheel_drag and data.wheel_drag.moving) then pad.bring_to_front() end
  local reset = find(picker, "map_planner_reset")
  reset.visible = is_preset
  reset.enabled = is_preset and preset_hex(data, target) ~= standard_preset(target)
end

-- except is the element the player is using right now, which must not be written to under their hands.
function gui.refresh_color(player, except)
  local window = get_window(player)
  if not window then return end
  local data = plans.player_data(player)
  local chosen, can_fill = chosen_target(data), not data.tool or input.can_fill(data.tool)
  for _, target in ipairs({ "border", "fill" }) do
    local value = color_of(data, target)
    local radio, preview = find(window, "map_planner_" .. target), find(window, "map_planner_preview_" .. target)
    local hex = find(window, "map_planner_hex_" .. target)
    preview.color.style.color = value
    radio.state = target == chosen
    if hex ~= except then hex.text = color.to_hex(value) end
    if target == "fill" then radio.enabled, preview.enabled, hex.enabled = can_fill, can_fill, can_fill end
  end
  for index in ipairs(color.presets(plans.with_everwood())) do
    local swatch, hex = find(window, "map_planner_swatch_" .. index), preset_hex(data, index)
    swatch.color.style.color = color.from_hex(hex)
    swatch.tooltip = { "map-planner.preset-tooltip", hex }
  end
  find(window, "map_planner_filled").state = data.filled
  refresh_picker(player, except)
end

local function refresh_show_all(player, window)
  find(window, "map_planner_show_all").caption = { plans.all_hidden(player) and "map-planner.show-all" or "map-planner.hide-all" }
end

-- The opacity belongs to the plan that is drawn on.
local function refresh_opacity(player, except)
  local window = get_window(player)
  if not window then return end
  local plan = plans.find(player, plans.player_data(player).active_plan)
  local slider, number = find(window, "map_planner_opacity"), find(window, "map_planner_opacity_number")
  local percent = math.floor((plan and plan.opacity or 1) * 100 + 0.5)
  slider.enabled, number.enabled = plan ~= nil, plan ~= nil
  if slider ~= except then slider.slider_value = percent end
  if number ~= except then number.text = tostring(percent) end
end

local function set_opacity(player, percent, except)
  plans.set_opacity(player, plans.player_data(player).active_plan, percent / 100)
  for _, member in pairs(player.force.connected_players) do refresh_opacity(member, member == player and except or nil) end
end

-- The name of a plan, with how far it has got while a big import is still coming in.
local function plan_caption(plan)
  local progress = plans.progress(plan)
  return progress and { "map-planner.loading", plan.name, tostring(progress) } or plan.name
end

function gui.refresh_plans(player)
  local window = get_window(player)
  if not window then return end
  local data = plans.player_data(player)
  refresh_show_all(player, window)
  find(window, "map_planner_on_ground").state = not data.map_only
  refresh_opacity(player)
  local pane = find(window, "map_planner_plans")
  pane.clear()
  local list = plans.list(player)
  local active = plans.find(player, data.active_plan)
  local chosen = active ~= nil and not active.waiting
  find(window, "map_planner_export").enabled = chosen
  find(window, "map_planner_duplicate").enabled = chosen
  if #list == 0 then
    pane.add({ type = "label", style = "map_planner_plans_note", caption = { "map-planner.no-plans" } })
    return
  end
  -- The scroll bar of a long list takes its room from the names, so the buttons stay in view.
  local name_width = #list > PLANS_WITHOUT_SCROLLING and NAME_WIDTH - SCROLL_BAR_WIDTH or NAME_WIDTH
  local rows = pane.add({ type = "table", column_count = 6, style = "map_planner_plan_table" })
  for _, plan in ipairs(list) do
    rows.add({
      type = "radiobutton", style = "map_planner_radio", state = data.active_plan == plan.id, tooltip = { "map-planner.draw-here" },
      tags = { map_planner = "activate", plan = plan.id }
    })
    rows.add({
      type = "checkbox", style = "map_planner_check", state = plans.is_enabled(player, plan.id), enabled = data.show_all, tooltip = { "map-planner.visible-tooltip" },
      tags = { map_planner = "visible", plan = plan.id }
    })
    if data.renaming == plan.id then
      local field = rows.add({
        type = "textfield", name = "map_planner_rename_field", style = "map_planner_plan_textfield", text = plan.name,
        tags = { map_planner = "rename", plan = plan.id }
      })
      field.style.width = name_width
      field.focus()
      field.select_all()
    else
      local label = rows.add({
        type = "label", name = "map_planner_name_" .. plan.id, style = "map_planner_plan_name", caption = plan_caption(plan), tooltip = plan.name
      })
      label.style.width = name_width
    end
    -- Lit up like the active tool while the plan is shared, and plain while it is not.
    local may_switch = plan.private or plans.can_make_private(player, plan)
    rows.add({
      type = "sprite-button", style = "map_planner_small_button", toggled = not plan.private,
      sprite = plan.private and "map-planner-private" or "map-planner-shared",
      tooltip = { plan.private and "map-planner.private-tooltip" or may_switch and "map-planner.shared-tooltip" or "map-planner.shared-by-other" },
      tags = { map_planner = "sharing", plan = plan.id }
    })
    rows.add({
      type = "sprite-button", style = "map_planner_small_button",
      sprite = data.renaming == plan.id and "utility/check_mark" or "utility/rename_icon",
      tooltip = { data.renaming == plan.id and "map-planner.rename-confirm" or "map-planner.rename" },
      tags = { map_planner = "rename", plan = plan.id }
    })
    -- Deleting takes the plan away from the whole team, so it needs a second click. A teammate's plan only leaves the list
    -- of the player who clicks.
    local way = plan.private and "-private" or not may_switch and "-from-list" or ""
    if data.confirm_delete == plan.id then
      rows.add({
        type = "sprite-button", style = "map_planner_delete_button", sprite = "utility/check_mark_white",
        tooltip = { "map-planner.delete-confirm" .. way }, tags = { map_planner = "delete", plan = plan.id }
      })
    else
      rows.add({
        type = "sprite-button", style = "map_planner_small_button", sprite = "utility/trash",
        tooltip = { "map-planner.delete" .. way }, tags = { map_planner = "delete", plan = plan.id }
      })
    end
  end
end

-- The list of plans is shared, so a change shows in every open window of the force. A teammate who is just typing a
-- new name keeps what they have typed.
function gui.refresh_force(force)
  for _, player in pairs(force.connected_players) do
    local window = get_window(player)
    if window then
      local field = find(window, "map_planner_rename_field")
      local typed = field and field.text
      gui.refresh_plans(player)
      field = typed and find(window, "map_planner_rename_field")
      if field then field.text = typed end
    end
  end
end

-- Every tick while a big import is coming in. Only the name changes, until the plan is complete.
local function show_progress(force, plan)
  if not plan.waiting then return gui.refresh_force(force) end
  for _, player in pairs(force.connected_players) do
    local window = plans.can_use(player, plan) and get_window(player)
    local pane = window and find(window, "map_planner_plans")
    local label = pane and find(pane, "map_planner_name_" .. plan.id)
    if label then label.caption = plan_caption(plan) end
  end
end

local function load_waiting() plans.load_waiting(show_progress) end

-- Opening and closing --------------------------------------------------------------------------------------------------

function gui.add_button(player)
  local flow = mod_gui.get_button_flow(player)
  if flow[BUTTON] then flow[BUTTON].destroy() end
  flow.add({
    type = "sprite-button", name = BUTTON, style = mod_gui.button_style, sprite = "map-planner-planner",
    mouse_button_filter = { "left", "right" },
    tooltip = { "map-planner.button-tooltip" }, toggled = get_window(player) ~= nil, tags = { map_planner = "toggle" }
  })
end

local function show_open(player, open)
  local button = mod_gui.get_button_flow(player)[BUTTON]
  if button then button.toggled = open end
  player.set_shortcut_toggled("map-planner-toggle", open)
end

local send_pad_home

-- Beside the planner: on the right, or on the left when there is no room.
local function place_picker(player)
  local picker, window = get_picker(player), get_window(player)
  if not picker or not window then return end
  local width = math.floor(WINDOW_WIDTH * player.display_scale + 0.5)
  local x = window.location.x + width
  if x + width > player.display_resolution.width and window.location.x >= width then x = window.location.x - width end
  picker.location = { x = x, y = window.location.y }
  send_pad_home(player)
end

-- Without slider positions they are worked out from the color.
local function store_color(player, target, value, hsv, except)
  local data = plans.player_data(player)
  local _, old = color_of(data, target)
  hsv = hsv or color.to_hsv(value, old)
  if target == "fill" then
    -- Nobody picks a fill to see nothing of it.
    data.fill_color, data.fill_hsv, data.filled = value, hsv, true
  elseif target == "border" then
    data.selected_color, data.hsv = value, hsv
  else
    data.presets = data.presets or {} -- games from before 1.6 have none
    data.presets[target], data.picker_hsv = color.to_hex(value), hsv
  end
  gui.refresh_color(player, except)
end

local function set_channels(player, channels, except)
  local data = plans.player_data(player)
  local target = picker_target(data)
  if not target then return end
  local _, old = color_of(data, target)
  local hsv = { h = channels.h or old.h, s = channels.s or old.s, v = channels.v or old.v }
  store_color(player, target, color.from_hsv(hsv.h, hsv.s, hsv.v), hsv, except)
end

-- Dragging on the wheel. The game doesn't report the mouse while a button is held, but it does report a frame that is being
-- dragged. So an invisible frame lies over the wheel. How far it is dragged tells where the mouse has gone since the
-- button went down, and afterwards it goes back. Where it can't be dragged, the cells below still take clicks.

local function pad_home(player)
  local picker, scale = get_picker(player), player.display_scale
  return { x = math.floor(picker.location.x + WHEEL_LEFT * scale + 0.5), y = math.floor(picker.location.y + WHEEL_TOP * scale + 0.5) }
end

function send_pad_home(player)
  local pad = player.gui.screen[PAD]
  if pad and get_picker(player) then pad.location = pad_home(player) end
end

-- x and y of a spot on the screen, in cells from the middle of the wheel.
local function cells_from_middle(player, spot)
  local home, size = pad_home(player), WHEEL_CELL * player.display_scale
  local middle = (color.WHEEL_RADIUS + 0.5) * size
  return (spot.x - home.x - middle) / size, (spot.y - home.y - middle) / size
end

local function is_over_wheel(player, spot)
  local x, y = cells_from_middle(player, spot)
  return math.max(math.abs(x), math.abs(y)) <= color.WHEEL_RADIUS + 0.5
end

local function pick_from_wheel(player, x, y)
  local data = plans.player_data(player)
  if not data.picker then return end
  local _, old = color_of(data, picker_target(data))
  local h, s = color.from_wheel(x, y)
  -- Black would stay black wherever the player clicks.
  set_channels(player, { h = h, s = s, v = old.v == 0 and 100 or nil })
end

function gui.on_mouse_down(player, spot)
  local pad = player.gui.screen[PAD]
  if not pad or not get_picker(player) then return end
  local data = plans.player_data(player)
  if is_over_wheel(player, spot) then
    data.wheel_drag = { from = spot, pad = pad.location, tick = game.tick }
    pick_from_wheel(player, cells_from_middle(player, spot))
  else
    data.wheel_drag = nil
    send_pad_home(player)
  end
end

local function on_pad_dragged(player, location)
  local data, home = plans.player_data(player), get_picker(player) and pad_home(player)
  if not home or not data.picker or location.x == home.x and location.y == home.y then return end
  local drag = data.wheel_drag
  if not drag then
    -- The button went down unnoticed. Then the ring moves along with the mouse from where it is.
    local _, hsv = color_of(data, picker_target(data))
    local angle, radius = math.rad(hsv.h), hsv.s / 100 * color.WHEEL_RADIUS
    local x, y = math.cos(angle) * radius, math.sin(angle) * radius
    local size = WHEEL_CELL * player.display_scale
    local middle = (color.WHEEL_RADIUS + 0.5) * size
    drag = { from = { x = home.x + middle + x * size, y = home.y + middle + y * size }, pad = home }
    data.wheel_drag = drag
  elseif drag.rested then
    -- The pad went back while the button was still down. Depending on how the game counts, it now goes on from there or
    -- jumps back to the mouse. Whichever is nearer tells.
    local function away(spot) return math.abs(location.x - spot.x) + math.abs(location.y - spot.y) end
    if away(home) < away(drag.rested) then
      drag.pad = { x = drag.pad.x + home.x - drag.rested.x, y = drag.pad.y + home.y - drag.rested.y }
    end
    drag.rested = nil
  end
  drag.tick, drag.last, drag.moving = game.tick, { x = location.x, y = location.y }, true
  pick_from_wheel(player, cells_from_middle(player, {
    x = drag.from.x + location.x - drag.pad.x, y = drag.from.y + location.y - drag.pad.y
  }))
end

-- Nothing reports the end of a drag for certain, so a pad that has not moved for a while goes back over the wheel.
local function rest_pads()
  for index, data in pairs(storage.players) do
    local drag = data.wheel_drag
    if drag and drag.moving and game.tick - drag.tick >= PAD_REST_TICKS then
      drag.rested, drag.moving = drag.last, nil
      local player = game.get_player(index)
      if player then send_pad_home(player) end
    end
  end
end

-- The dots of free shapes follow the zoom and what teammates do.
local function refresh_dots()
  for index, data in pairs(storage.players) do
    if data.path or data.edit then
      local player = game.get_player(index)
      if player and input.refresh_dots(player) then gui.refresh_tools(player) end
    end
  end
end

local function close_picker(player)
  local picker, data = get_picker(player), plans.player_data(player)
  if picker then picker.destroy() end
  local pad = player.gui.screen[PAD]
  if pad then pad.destroy() end
  data.picker, data.picker_hsv, data.wheel_drag = nil, nil, nil
end

-- target is "chosen" for the border or the fill, whichever is chosen, or the index of a color square.
local function open_picker(player, target)
  local data = plans.player_data(player)
  data.picker, data.picker_hsv = target, nil
  if not get_picker(player) then
    local picker = player.gui.screen.add({ type = "frame", name = PICKER, direction = "vertical", style = "map_planner_window" })
    add_title_bar(picker, "", "close_picker", true)
    local body = picker.add({ type = "frame", direction = "vertical", style = "map_planner_body" })
    build_picker(body.add({ type = "flow", direction = "vertical", style = "map_planner_column" }))
    -- Left over when something else has removed the color box.
    if player.gui.screen[PAD] then player.gui.screen[PAD].destroy() end
    local pad = player.gui.screen.add({ type = "frame", name = PAD, style = "map_planner_wheel_pad" })
    local handle = pad.add({ type = "empty-widget", name = "map_planner_wheel_handle", style = "map_planner_wheel_handle", tags = { map_planner = "wheel_pad" } })
    handle.drag_target = pad
    place_picker(player)
  end
  gui.refresh_color(player)
end

function gui.close_share(player)
  local window = player.gui.screen[SHARE]
  if window then window.destroy() end
end

function gui.open(player)
  if get_window(player) then return end
  local data = plans.player_data(player)
  local window = player.gui.screen.add({ type = "frame", name = WINDOW, direction = "vertical", style = "map_planner_window" })
  add_title_bar(window, { "map-planner.title" }, "toggle")
  local body = window.add({ type = "frame", direction = "vertical", style = "map_planner_body" })
  local column = body.add({ type = "flow", direction = "vertical", style = "map_planner_column" })
  build_tools(column, data)
  add_divider(column)
  build_color(column)
  add_divider(column)
  build_plans(column)
  window.location = data.window_location or { x = math.floor(12 * player.display_scale), y = math.floor(90 * player.display_scale) }
  gui.refresh_tools(player)
  gui.refresh_color(player)
  gui.refresh_plans(player)
  show_open(player, true)
end

function gui.close(player)
  local data = plans.player_data(player)
  local window = get_window(player)
  if window then
    data.window_location = window.location
    window.destroy()
  end
  data.renaming, data.confirm_delete = nil, nil
  close_picker(player)
  gui.close_share(player)
  if input.set_tool(player, nil) then gui.refresh_force(player.force) end
  close_typing(player)
  show_open(player, false)
end

function gui.toggle(player)
  if get_window(player) then gui.close(player) else gui.open(player) end
end

-- After an update of the mod or a change of the mod list: the same windows, built anew.
function gui.rebuild(player)
  local open = get_window(player) ~= nil
  gui.close(player)
  gui.add_button(player)
  if open then gui.open(player) end
end

local function open_share(player, caption, note)
  gui.close_share(player)
  local window = player.gui.screen.add({ type = "frame", name = SHARE, direction = "vertical", style = "map_planner_share_window" })
  add_title_bar(window, caption, "close_share")
  local body = window.add({ type = "frame", direction = "vertical", style = "map_planner_body" })
  local column = body.add({ type = "flow", direction = "vertical", style = "map_planner_share_column" })
  column.add({ type = "label", style = "map_planner_note", caption = note })
  local box = column.add({ type = "text-box", name = "map_planner_text", style = "map_planner_textbox" })
  box.word_wrap = true
  window.force_auto_center()
  return column, box
end

-- Handlers -------------------------------------------------------------------------------------------------------------

local click, checked, value_changed, text_changed, confirmed, elem_changed, selected, closed = {}, {}, {}, {}, {}, {}, {}, {}

-- The button in the corner of the screen: left for the planner, right to hide or show all plans without it.
function click.toggle(player, _, event)
  if event.button == defines.mouse_button_type.right then
    plans.set_show_all(player, plans.all_hidden(player))
    gui.refresh_plans(player)
  else
    gui.toggle(player)
  end
end
function click.close_share(player) gui.close_share(player) end

function click.tool(player, element)
  local data, tool = plans.player_data(player), element.tags.tool
  -- The active tool's button puts it down again, unless the player only wants the icon stamp back in the hand.
  if data.tool == tool and not data.picking_icon then tool = nil end
  local changed = input.set_tool(player, tool)
  gui.refresh_tools(player)
  if changed then gui.refresh_force(player.force) end
end

function click.thickness(player, element)
  local data, size = plans.player_data(player), element.tags.thickness
  if data.tool == "text" then
    input.set_text_size(player, size)
    -- The click took the keyboard away from the field.
    local typing = player.gui.screen[TYPING]
    if typing then find(typing, "map_planner_label").focus() end
  elseif data.tool == "eraser" then
    data.eraser_size = size
  else
    data.thickness = size
  end
  gui.refresh_tools(player)
end

function click.line(player, element)
  local line = element.tags.line
  plans.player_data(player).line = line ~= "solid" and line or nil
  gui.refresh_tools(player)
end

function click.undo(player)
  input.undo(player)
  gui.refresh_tools(player)
end

function click.finish_path(player)
  local changed = input.finish_path(player)
  gui.refresh_tools(player)
  if changed then gui.refresh_force(player.force) end
end

function click.bend(player)
  input.toggle_curve(player)
  gui.refresh_tools(player)
end

function click.remove_dot(player)
  input.remove_dot(player)
  gui.refresh_tools(player)
end

function checked.curved(player, element) input.set_curved(player, element.state) end

function click.show_all(player)
  plans.set_show_all(player, plans.all_hidden(player))
  gui.refresh_plans(player)
end

-- With Ctrl the square itself is changed, without it the square's color is used.
function click.preset(player, element, event)
  local data, index = plans.player_data(player), element.tags.index
  if not event.control then
    store_color(player, chosen_target(data), color.from_hex(preset_hex(data, index)))
  elseif data.picker == index then
    close_picker(player)
  else
    open_picker(player, index)
  end
end

function click.new_plan(player)
  plans.player_data(player).active_plan = plans.create(player).id
  gui.refresh_force(player.force)
end

local function finish_rename(player, plan_id)
  local data = plans.player_data(player)
  local field = find(get_window(player), "map_planner_rename_field")
  if field then plans.rename(player, plan_id, field.text) end
  data.renaming = nil
  gui.refresh_force(player.force)
end

function click.rename(player, element)
  -- The text field has the same tags as its button; a click into it is no reason to finish.
  if element.type ~= "sprite-button" then return end
  local data, plan_id = plans.player_data(player), element.tags.plan
  if data.renaming == plan_id then return finish_rename(player, plan_id) end
  data.renaming, data.confirm_delete = plan_id, nil
  gui.refresh_plans(player)
end

function confirmed.rename(player, element) finish_rename(player, element.tags.plan) end

function click.sharing(player, element)
  local plan = plans.find(player, element.tags.plan)
  if not plan then return end
  if not plan.private and not plans.can_make_private(player, plan) then
    player.create_local_flying_text({ text = { "map-planner.not-yours" }, create_at_cursor = true })
    return
  end
  plans.set_private(player, plan.id, not plan.private)
  gui.refresh_force(player.force)
end

function click.delete(player, element)
  local data, plan_id = plans.player_data(player), element.tags.plan
  if data.confirm_delete == plan_id then
    data.confirm_delete = nil
    plans.delete(player, plan_id)
    gui.refresh_force(player.force)
  else
    data.confirm_delete = plan_id
    gui.refresh_plans(player)
  end
end

function click.duplicate(player)
  local data = plans.player_data(player)
  local copy = plans.duplicate(player, data.active_plan)
  if not copy then return end
  data.active_plan = copy.id
  gui.refresh_plans(player)
end

click["export"] = function(player)
  local text = plans.export(player, plans.player_data(player).active_plan)
  if not text then return end
  local _, box = open_share(player, { "map-planner.export-title" }, { "map-planner.export-note" })
  box.text = text
  box.read_only = true
  box.focus()
  box.select_all()
end

click["import"] = function(player)
  local column, box = open_share(player, { "map-planner.import-title" }, { "map-planner.import-note" })
  column.add({ type = "label", name = "map_planner_error", style = "map_planner_error", visible = false })
  column.add({ type = "button", style = "map_planner_wide_button", caption = { "map-planner.import-confirm" }, tags = { map_planner = "import_confirm" } })
  box.focus()
end

function click.import_confirm(player)
  local window = player.gui.screen[SHARE]
  if not window then return end
  local plan, problem = plans.import(player, find(window, "map_planner_text").text)
  if plan then
    plans.player_data(player).active_plan = plan.id
    gui.close_share(player)
    gui.refresh_force(player.force)
  else
    local label = find(window, "map_planner_error")
    label.caption, label.visible = { problem }, true
  end
end

function checked.filled(player, element) plans.player_data(player).filled = element.state end

function checked.on_ground(player, element) plans.set_map_only(player, not element.state) end

function checked.activate(player, element)
  plans.player_data(player).active_plan = element.tags.plan
  gui.refresh_plans(player)
end

function checked.visible(player, element)
  plans.set_enabled(player, element.tags.plan, element.state)
  refresh_show_all(player, get_window(player))
end

-- Colour changes touch the colour and nothing else: the active tool stays as it is.
function click.wheel(player, element) pick_from_wheel(player, element.tags.x, element.tags.y) end

-- The button was released over the pad.
function click.wheel_pad(player, pad, event)
  if not get_picker(player) then return pad.parent.destroy() end
  local data = plans.player_data(player)
  if data.wheel_drag or is_over_wheel(player, event.cursor_display_location) then
    pick_from_wheel(player, cells_from_middle(player, event.cursor_display_location))
  end
  data.wheel_drag = nil
  send_pad_home(player)
end

function click.close_picker(player) close_picker(player) end

function click.reset(player)
  local data = plans.player_data(player)
  local index = data.picker
  if type(index) ~= "number" then return end
  if data.presets then data.presets[index] = nil end
  data.picker_hsv = nil
  gui.refresh_color(player)
end

local function set_target(player, element)
  local data = plans.player_data(player)
  local fill = element.tags.target == "fill"
  if fill and data.tool and not input.can_fill(data.tool) then return end
  data.edits_fill = fill
  gui.refresh_color(player, element)
end

-- A click into a code field chooses its row, too.
click.target, checked.target, click.hex = set_target, set_target, set_target

-- The colored field in front of a code opens the color box for its row, and closes it again.
function click.wheel_for(player, element)
  local data = plans.player_data(player)
  if data.picker == "chosen" and chosen_target(data) == element.tags.target then return close_picker(player) end
  set_target(player, element)
  open_picker(player, "chosen")
end

function value_changed.slider(player, element) set_channels(player, { [element.tags.channel] = element.slider_value }, element) end

function text_changed.number(player, element)
  local value = tonumber(element.text)
  if value then set_channels(player, { [element.tags.channel] = math.min(value, element.tags.maximum) }, element) end
end

function text_changed.hex(player, element)
  local value = color.from_hex(element.text)
  if not value then return end
  plans.player_data(player).edits_fill = element.tags.target == "fill"
  store_color(player, element.tags.target, value, nil, element)
end

function text_changed.picker_hex(player, element)
  local value, target = color.from_hex(element.text), picker_target(plans.player_data(player))
  if value and target then store_color(player, target, value, nil, element) end
end

function value_changed.opacity(player, element) set_opacity(player, element.slider_value, element) end

-- The first digit of a number is too little on its own, so it waits for the next one.
function text_changed.opacity(player, element)
  local value = tonumber(element.text)
  if value and value >= MIN_OPACITY then set_opacity(player, math.min(value, 100), element) end
end

-- Enter puts the tidy form of the value back into the field.
function confirmed.opacity(player) refresh_opacity(player) end
function confirmed.number(player) gui.refresh_color(player) end
function confirmed.hex(player) gui.refresh_color(player) end
function confirmed.picker_hex(player) gui.refresh_color(player) end

function text_changed.label(player, element) input.set_text(player, element.text) end

-- Enter puts the words on the plan. The tool stays in the hand for the next one.
function confirmed.label(player)
  local changed = input.finish_text(player)
  gui.refresh_tools(player)
  if changed then gui.refresh_force(player.force) end
end

click.text_done = confirmed.label

function click.text_cancel(player)
  input.cancel_text(player)
  gui.refresh_tools(player)
end

-- Escape discards the words, like the button. The tool stays in the hand.
function closed.typing(player)
  if not closing_typing then click.text_cancel(player) end
end

function elem_changed.icon(player, element)
  input.set_icon(player, element.elem_value)
  gui.refresh_tools(player)
end

function selected.shape(player, element)
  plans.player_data(player).preset = shapes.NAMES[element.selected_index]
end

-- Events ---------------------------------------------------------------------------------------------------------------

local HANDLERS = {
  [defines.events.on_gui_click] = click,
  [defines.events.on_gui_checked_state_changed] = checked,
  [defines.events.on_gui_value_changed] = value_changed,
  [defines.events.on_gui_text_changed] = text_changed,
  [defines.events.on_gui_confirmed] = confirmed,
  [defines.events.on_gui_elem_changed] = elem_changed,
  [defines.events.on_gui_selection_state_changed] = selected,
  [defines.events.on_gui_closed] = closed
}

local function dispatch(event)
  local element = event.element
  if not (element and element.valid) or element.get_mod() ~= script.mod_name then return end
  local action = element.tags.map_planner
  local handler = action and HANDLERS[event.name][action]
  if handler then handler(game.get_player(event.player_index), element, event) end
end

function gui.register_events()
  for event_id in pairs(HANDLERS) do script.on_event(event_id, dispatch) end
  script.on_event(defines.events.on_gui_location_changed, function(event)
    local element, player = event.element, game.get_player(event.player_index)
    if not element.valid or element.get_mod() ~= script.mod_name then return end
    if element.name == WINDOW then place_picker(player)
    elseif element.name == PAD then on_pad_dragged(player, element.location) end
  end)
  script.on_nth_tick(15, function()
    rest_pads()
    refresh_dots()
  end)
  script.on_nth_tick(1, load_waiting)
end

return gui

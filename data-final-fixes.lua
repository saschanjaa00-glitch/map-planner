-- Every style the window uses has a name of its own here, so the scripts never need to know which look is active.
-- Without Legends of Everwood the styles come from the game. With it, the game's styles already carry Everwood's wood and
-- parchment, and the pieces Everwood made for its own windows (plank buttons, lettering) are used on top of that.
local styles = data.raw["gui-style"]["default"]
local color = require("scripts.color")
local strokes = require("scripts.strokes")
local WHITE = "__core__/graphics/white-square.png"

local everwood = (mods["everwood-core"] or mods["lunas-core"]) ~= nil
local plank = everwood and styles.lunas_plank_button ~= nil
local heading_font = everwood and data.raw.font["lunas-head"] and "lunas-head" or "default-bold"

local function white(tint)
  return { filename = WHITE, position = { 0, 0 }, size = { 10, 10 }, scale = 1, tint = tint }
end

-- The game has no pictures for these, so they come with the mod: black like the game's own, or in Everwood's colors.
for _, name in ipairs({ "free", "arrow", "shapes", "path", "points", "text", "move", "eraser", "shared", "private" }) do
  data:extend({
    {
      type = "sprite",
      name = "map-planner-" .. name,
      filename = "__map-planner__/graphics/" .. name .. (everwood and "-everwood" or "") .. ".png",
      size = 64,
      scale = 0.5,
      flags = { "gui-icon" }
    }
  })
end

-- Everything in the planner window keeps to one width and one left column, so all rows start and end on the same lines.
-- The width is chosen to come out even: 6 tools, 10 colors, 3 buttons or 2 buttons in a row all fill it to the pixel.
local WIDTH = 316
local SIDE = 72 -- the left column: captions, the Filled box and the choice of border or fill
local GAP, SMALL_GAP = 8, 4
local FIELD = WIDTH - SIDE - GAP
local NUMBER = 48
local SHARE_WIDTH = 440

local function in_the_middle(columns)
  local result = {}
  for i = 1, columns do result[i] = { column = i, alignment = "middle-left" } end
  return result
end

-- The buttons for the thickness and the look of lines, and for the size of letters.
local function line_picture(name)
  data:extend({
    {
      type = "sprite",
      name = "map-planner-" .. name,
      filename = "__map-planner__/graphics/" .. name .. (everwood and "-everwood" or "") .. ".png",
      size = { 96, 64 },
      scale = 0.5,
      flags = { "gui-icon" }
    }
  })
end
for size = 1, 3 do
  line_picture("thickness-" .. size)
  line_picture("letters-" .. size)
end
for _, line in ipairs(strokes.STYLES) do line_picture("line-" .. line) end

-- The bot on bot lines: the game's logistic robot, which is an owl in Everwood. Only the lowest layer of its icon, without
-- the marks some mods add to it.
local robot = data.raw.item["logistic-robot"]
local robot_icon = robot and (robot.icons and robot.icons[1] or robot)
if robot_icon and robot_icon.icon then
  data:extend({ { type = "sprite", name = "map-planner-bot", filename = robot_icon.icon, size = robot_icon.icon_size or robot.icon_size or 64 } })
end

-- The game's own pictures for tools, as they look with all mods applied.
local pictures = data.raw["utility-sprites"]["default"]
local function game_picture(name)
  local picture = pictures[name]
  return picture.filename, picture.size or picture.width
end

-- The planner's own button.
data:extend({
  {
    type = "sprite",
    name = "map-planner-planner",
    filename = "__map-planner__/graphics/planner" .. (everwood and "-everwood" or "") .. ".png",
    size = 96,
    scale = 1 / 3,
    flags = { "gui-icon" }
  }
})

-- The item in the hand looks like the tool's button. The game's look has black buttons, which would get lost on the map and
-- on the ground, so there the hand gets the same pictures in white with a thin dark edge.
for _, tool in ipairs({ "free", "line", "arrow", "square", "circle", "preset", "path", "points", "text", "icon", "move", "eraser" }) do
  local item, sprite = data.raw["selection-tool"]["map-planner-tool-" .. tool], data.raw.sprite["map-planner-" .. (tool == "preset" and "shapes" or tool)]
  local from_game = ({ line = "line_icon", square = "brush_square_shape", circle = "brush_circle_shape", icon = "custom_tag_icon" })[tool]
  if not everwood then item.icon, item.icon_size = "__map-planner__/graphics/hand-" .. tool .. ".png", 64
  elseif from_game then item.icon, item.icon_size = game_picture(from_game)
  else item.icon, item.icon_size = sprite.filename, sprite.size end
end

-- The windows have no width of their own: they fit themselves around the column, whatever the frames of a look take up.
styles.map_planner_window = { type = "frame_style", parent = "frame" }
styles.map_planner_typing = { type = "frame_style", parent = "frame", padding = 8 }
styles.map_planner_share_window = { type = "frame_style", parent = "frame" }
styles.map_planner_body = { type = "frame_style", parent = "inside_shallow_frame_with_padding", horizontally_stretchable = "on" }
styles.map_planner_column = { type = "vertical_flow_style", parent = "vertical_flow", vertical_spacing = GAP, width = WIDTH }
styles.map_planner_share_column = { type = "vertical_flow_style", parent = "vertical_flow", vertical_spacing = GAP, width = SHARE_WIDTH }
styles.map_planner_row = { type = "horizontal_flow_style", parent = "horizontal_flow", vertical_align = "center", horizontal_spacing = GAP }
styles.map_planner_options = { type = "horizontal_flow_style", parent = "map_planner_row", height = 28 }
styles.map_planner_swatches = { type = "horizontal_flow_style", parent = "horizontal_flow", horizontal_spacing = SMALL_GAP }
styles.map_planner_lines = { type = "horizontal_flow_style", parent = "horizontal_flow", horizontal_spacing = 6 }
styles.map_planner_tool_table = { type = "table_style", parent = "table", horizontal_spacing = GAP, vertical_spacing = SMALL_GAP }
styles.map_planner_slider_table = {
  type = "table_style", parent = "table", horizontal_spacing = GAP, vertical_spacing = SMALL_GAP, column_alignments = in_the_middle(3)
}
styles.map_planner_plan_table = {
  type = "table_style", parent = "table", horizontal_spacing = GAP, vertical_spacing = SMALL_GAP, column_alignments = in_the_middle(6)
}
styles.map_planner_drag_handle = { type = "empty_widget_style", parent = "draggable_space_header", height = 24, horizontally_stretchable = "on" }
styles.map_planner_filler = { type = "empty_widget_style", parent = "empty_widget", horizontally_stretchable = "on" }

styles.map_planner_heading = { type = "label_style", parent = "label", font = heading_font }
styles.map_planner_side_label = { type = "label_style", parent = "label", width = SIDE }
styles.map_planner_error = {
  type = "label_style", parent = "label", font_color = { 1, 0.45, 0.4 }, single_line = false, maximal_width = SHARE_WIDTH
}
styles.map_planner_note = { type = "label_style", parent = "label", single_line = false, maximal_width = SHARE_WIDTH }
styles.map_planner_plans_note = { type = "label_style", parent = "label", single_line = false, maximal_width = WIDTH }
-- The width of these two is set in gui.lua, because it depends on whether the list scrolls.
styles.map_planner_plan_name = { type = "label_style", parent = "label", single_line = true }
styles.map_planner_plan_textfield = { type = "textbox_style", parent = "textbox" }
styles.map_planner_number = { type = "textbox_style", parent = "textbox", width = NUMBER, horizontal_align = "center" }
styles.map_planner_field = { type = "textbox_style", parent = "textbox", width = FIELD }
styles.map_planner_hex = { type = "textbox_style", parent = "textbox", width = FIELD - SIDE - GAP }
styles.map_planner_textbox = { type = "textbox_style", parent = "textbox", width = SHARE_WIDTH, height = 180 }
styles.map_planner_slider = { type = "slider_style", parent = "slider", width = FIELD - GAP - NUMBER }
styles.map_planner_filled = { type = "checkbox_style", parent = "checkbox", width = SIDE }
styles.map_planner_curved = { type = "checkbox_style", parent = "checkbox", width = 104 }
styles.map_planner_finish = { type = "button_style", parent = "button", width = FIELD - GAP - 104 }
styles.map_planner_side_radio = { type = "radiobutton_style", parent = "radiobutton", width = SIDE }
styles.map_planner_check = { type = "checkbox_style", parent = "checkbox", width = 16 }
styles.map_planner_radio = { type = "radiobutton_style", parent = "radiobutton", width = 16 }

styles.map_planner_dropdown = { type = "dropdown_style", parent = "dropdown", width = FIELD }

styles.map_planner_tool_button = { type = "button_style", parent = "tool_button", width = (WIDTH - 5 * GAP) / 6, height = 36, padding = 3 }
styles.map_planner_thickness_button = { type = "button_style", parent = "tool_button", width = (WIDTH - 2 * GAP) / 3, height = 28, padding = 2 }
styles.map_planner_line_button = { type = "button_style", parent = "tool_button", width = (WIDTH - 6 * 6) / 7, height = 28, padding = 2 }
styles.map_planner_icon_button = { type = "button_style", parent = "slot_button", size = 28 }
styles.map_planner_small_button = { type = "button_style", parent = "tool_button", size = 28, padding = 2 }
styles.map_planner_delete_button = { type = "button_style", parent = "tool_button_red", size = 28, padding = 2 }
styles.map_planner_half_button = { type = "button_style", parent = "button", width = (WIDTH - GAP) / 2 }
styles.map_planner_full_button = { type = "button_style", parent = "button", width = WIDTH }
styles.map_planner_third_button = { type = "button_style", parent = "button", width = (WIDTH - 2 * GAP) / 3 }
-- Everwood's planks have wide ends, so they suit the buttons that have a row to themselves.
styles.map_planner_wide_button = { type = "button_style", parent = plank and "lunas_plank_button" or "button", horizontally_stretchable = "on" }
styles.map_planner_plans = {
  type = "scroll_pane_style", parent = "scroll_pane", maximal_height = 200, horizontally_stretchable = "on", extra_padding_when_activated = 0
}

-- A color that changes while the game runs is shown by a full progress bar, inside a button that takes the clicks.
local function color_button(name, width)
  styles[name] = {
    type = "button_style", parent = "button", width = width, height = 28, padding = 0,
    default_graphical_set = {}, hovered_graphical_set = {}, clicked_graphical_set = {}, disabled_graphical_set = {}
  }
  styles[name .. "_color"] = {
    type = "progressbar_style", width = width, height = 28, bar_width = 28,
    color = { 1, 1, 1 }, bar = white(), bar_background = white({ 0.1, 0.1, 0.1 })
  }
end

color_button("map_planner_preview", SIDE)
color_button("map_planner_swatch", (WIDTH - 9 * SMALL_GAP) / 10)

-- The color wheel: a picture with a grid of invisible buttons on it, since the game doesn't tell where in a picture a
-- player clicks. The ring that marks the color is cut into 3 by 3 pieces, one for each button it covers.
local CELL = 8
local CELLS = 2 * color.WHEEL_RADIUS + 1
local WHEEL = CELLS * CELL
styles.map_planner_wheel = {
  type = "frame_style", parent = "frame", padding = 0, size = WHEEL,
  graphical_set = { base = { center = { filename = "__map-planner__/graphics/wheel.png", position = { 0, 0 }, size = { 2 * WHEEL, 2 * WHEEL } } } }
}
-- The invisible frame over the wheel that is dragged in its place.
styles.map_planner_wheel_pad = { type = "frame_style", parent = "frame", padding = 0, size = WHEEL, graphical_set = {} }
styles.map_planner_wheel_handle = { type = "empty_widget_style", parent = "draggable_space", size = WHEEL, margin = 0, graphical_set = {} }
styles.map_planner_wheel_table = { type = "table_style", parent = "table", padding = 0, cell_padding = 0, horizontal_spacing = 0, vertical_spacing = 0 }
styles.map_planner_wheel_gap = { type = "empty_widget_style", parent = "empty_widget", size = CELL }
styles.map_planner_wheel_cell = {
  type = "button_style", parent = "button", size = CELL, padding = 0,
  default_graphical_set = {}, hovered_graphical_set = {}, clicked_graphical_set = {}, disabled_graphical_set = {}
}
for x = 1, 3 do
  for y = 1, 3 do
    data:extend({
      {
        type = "sprite",
        name = "map-planner-marker-" .. x .. "-" .. y,
        filename = "__map-planner__/graphics/marker.png",
        position = { (x - 1) * 16, (y - 1) * 16 },
        size = 16,
        scale = 0.5,
        flags = { "gui-icon" }
      }
    })
  end
end

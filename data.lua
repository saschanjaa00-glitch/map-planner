-- The drawing tool, the keys and the shortcut. The styles are in data-final-fixes.lua.
-- A pencil, black like the game's own pictures, or a brush in color when Legends of Everwood gives the game its look.
local PICTURE = "__map-planner__/graphics/planner" .. ((mods["everwood-core"] or mods["lunas-core"]) and "-everwood" or "") .. ".png"

-- The mod draws its own live preview, so the game's selection box stays invisible.
local function selection()
  return {
    border_color = { 0, 0, 0, 0 },
    chart_color = { 0, 0, 0, 0 },
    cursor_box_type = "copy",
    mode = { "nothing" },
    draw_selection_counts = false
  }
end

-- One for each tool, so that the mouse shows which one is active. The pictures follow in data-final-fixes.lua.
for index, tool in ipairs({ "free", "line", "arrow", "square", "circle", "preset", "path", "points", "text", "icon", "move", "eraser" }) do
  data:extend({
    {
      type = "selection-tool",
      name = "map-planner-tool-" .. tool,
      localised_name = { "map-planner.tool-" .. tool },
      icon = PICTURE,
      icon_size = 96,
      flags = { "only-in-cursor", "not-stackable", "spawnable" },
      hidden = true,
      subgroup = "tool",
      order = "z[map-planner]-" .. string.char(96 + index),
      stack_size = 1,
      select = selection(),
      alt_select = selection(),
      -- The right mouse button ends a line, or removes a dot.
      reverse_select = (tool == "path" or tool == "points") and selection() or nil,
      alt_reverse_select = (tool == "path" or tool == "points") and selection() or nil,
      -- The eraser takes everything in a box with Ctrl and Shift held.
      super_forced_select = tool == "eraser" and selection() or nil,
      skip_fog_of_war = false,
      -- Raises the start, change and cancel events while the mouse button is held, which is what freehand drawing follows.
      send_pre_selection_events = true
    }
  })
end

data:extend({
  {
    type = "custom-input",
    name = "map-planner-toggle",
    key_sequence = "ALT + M",
    consuming = "none",
    enabled_while_spectating = false
  },
  {
    -- A key of its own, so that Ctrl+Z always and only belongs to the game's undo. Alt+Z belongs to the NVIDIA overlay.
    type = "custom-input",
    name = "map-planner-undo",
    key_sequence = "CONTROL + ALT + Z",
    consuming = "game-only"
  },
  {
    -- Tells where on the screen the mouse button goes down, for the text tool and the color wheel.
    type = "custom-input",
    name = "map-planner-mouse-down",
    key_sequence = "",
    linked_game_control = "select-for-blueprint",
    consuming = "none"
  },
  {
    type = "shortcut",
    name = "map-planner-toggle",
    order = "z[map-planner]",
    action = "lua",
    toggleable = true,
    associated_control_input = "map-planner-toggle",
    icon = PICTURE,
    icon_size = 96,
    small_icon = PICTURE,
    small_icon_size = 96
  }
})

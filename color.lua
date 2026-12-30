-- Colour conversions. Everything here is a pure function or a constant, so the data stage can use this file too.
local color = {}

local STANDARD = {
  "#FFFFFF", "#1E1E1E", "#E5484D", "#F2994A", "#FFD23F",
  "#4CBB5E", "#2EC4B6", "#3E8EF7", "#9B5DE5", "#F277B5"
}

-- Taken from Legends of Everwood: cream lettering and plum ink, berry, copper, brass, leaf, the turquoise and pink of the
-- crystals, moonwater, and the violet of the night lands.
local EVERWOOD = {
  "#FFF1D6", "#3F2433", "#B23A5E", "#C9723F", "#F2BC5E",
  "#A3CC6A", "#5CCFC2", "#8FC1F0", "#7E5BC8", "#FA7ACE"
}

function color.presets(everwood)
  return everwood and EVERWOOD or STANDARD
end

-- What a new player starts with: the yellow of the row.
function color.default(everwood)
  return color.from_hex(color.presets(everwood)[5])
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

-- h is 0 to 360, s and v are 0 to 100. Returns Factorio's {r, g, b, a} with values from 0.0 to 1.0.
function color.from_hsv(h, s, v)
  h = clamp(h, 0, 360) % 360
  s = clamp(s, 0, 100) / 100
  v = clamp(v, 0, 100) / 100
  local chroma = v * s
  local sector = h / 60
  local second = chroma * (1 - math.abs(sector % 2 - 1))
  local base = v - chroma
  local r, g, b
  if sector < 1 then r, g, b = chroma, second, 0
  elseif sector < 2 then r, g, b = second, chroma, 0
  elseif sector < 3 then r, g, b = 0, chroma, second
  elseif sector < 4 then r, g, b = 0, second, chroma
  elseif sector < 5 then r, g, b = second, 0, chroma
  else r, g, b = chroma, 0, second end
  return { r = r + base, g = g + base, b = b + base, a = 1 }
end

-- Grey has no hue and black has no saturation. The optional previous HSV keeps those sliders where they were.
function color.to_hsv(c, previous)
  local high = math.max(c.r, c.g, c.b)
  local low = math.min(c.r, c.g, c.b)
  local delta = high - low
  local h = previous and previous.h or 0
  local s = previous and previous.s or 0
  if delta > 0 then
    if high == c.r then h = 60 * (((c.g - c.b) / delta) % 6)
    elseif high == c.g then h = 60 * ((c.b - c.r) / delta + 2)
    else h = 60 * ((c.r - c.g) / delta + 4) end
  end
  if high > 0 then s = delta / high * 100 end
  return { h = math.floor(h + 0.5), s = math.floor(s + 0.5), v = math.floor(high * 100 + 0.5) }
end

-- The color wheel is a round grid of cells. The hue runs clockwise from the right, the saturation from the middle outwards.
color.WHEEL_RADIUS = 13 -- cells from the middle to the rim, so the grid is 27 cells wide

-- x and y count from the middle.
function color.on_wheel(x, y)
  return x * x + y * y <= (color.WHEEL_RADIUS + 0.5) ^ 2
end

-- Returns hue and saturation. x and y may lie between cells, and beyond the rim it is the color at the rim.
function color.from_wheel(x, y)
  local hue = math.floor(math.deg(math.atan2(y, x)) + 0.5) % 360
  return hue, math.min(100, math.floor(math.sqrt(x * x + y * y) / color.WHEEL_RADIUS * 100 + 0.5))
end

function color.to_wheel(h, s)
  local angle, radius = math.rad(h), s / 100 * color.WHEEL_RADIUS
  while true do
    local x, y = math.floor(math.cos(angle) * radius + 0.5), math.floor(math.sin(angle) * radius + 0.5)
    if color.on_wheel(x, y) then return x, y end
    radius = radius - 0.25 -- rounding has pushed it just over the rim
  end
end

-- Accepts "#00FFAA", "00FFAA" and the short "#0FA". Returns nil for anything else.
function color.from_hex(text)
  if type(text) ~= "string" then return nil end
  local digits = text:match("^%s*#?(%x+)%s*$")
  if not digits then return nil end
  if #digits == 3 then digits = digits:gsub("%x", "%0%0") end
  if #digits ~= 6 then return nil end
  return {
    r = tonumber(digits:sub(1, 2), 16) / 255,
    g = tonumber(digits:sub(3, 4), 16) / 255,
    b = tonumber(digits:sub(5, 6), 16) / 255,
    a = 1
  }
end

function color.to_hex(c)
  local function byte(value) return math.floor(clamp(value, 0, 1) * 255 + 0.5) end
  return string.format("#%02X%02X%02X", byte(c.r), byte(c.g), byte(c.b))
end

-- A see-through version for filled areas. Rendering expects the colour channels to be multiplied by the alpha.
function color.see_through(c, alpha)
  return { r = c.r * alpha, g = c.g * alpha, b = c.b * alpha, a = alpha }
end

return color

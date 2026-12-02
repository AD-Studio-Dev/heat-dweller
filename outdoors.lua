-- The Roof and The Sky are open air: no perimeter walls, no storage boxes. This module
-- holds their look: the Roof's weathered brick floor (built in code, 32x32 px drawn at
-- 2x like the other tiles), its drifting wind and ash, and the Sky's radiant glow.
---@diagnostic disable: undefined-global
local Outdoors = {}

function Outdoors.isOpenAir(floorType)
  return floorType == 'roof' or floorType == 'sky'
end

----------------------------------------------------------------------
-- Roof brick floor
----------------------------------------------------------------------

Outdoors.BRICK_LIGHT = { 0x7a, 0x49, 0x42 } -- #7a4942, the rim of doors_008_the_roof.png
Outdoors.BRICK_DARK = { 0x63, 0x3a, 0x34 }  -- #633a34
Outdoors.MORTAR = { 0x3d, 0x21, 0x1d }      -- #3d211d
Outdoors.TILE_PIXELS = 32 -- drawn at 2x: 64 px on screen

local BRICK_W, BRICK_H = 16, 8

local function roll(x, y, salt)
  local h = (x * 73 + y * 151 + salt * 311) % 997
  h = (h * h * 31 + x * 17 + y * 29 + salt) % 1009
  return h / 1009
end

local function clampByte(value)
  return math.max(0, math.min(255, math.floor(value + 0.5)))
end

-- Colour (0-255 each) of pixel (x, y) of the 32x32 tile. It wraps, so tiles join seamlessly.
function Outdoors.brickPixel(x, y)
  local row = math.floor(y / BRICK_H)
  local offset = (row % 2 == 1) and BRICK_W / 2 or 0
  local localX = (x - offset) % Outdoors.TILE_PIXELS
  local localY = y % BRICK_H
  if localY == BRICK_H - 1 or localX % BRICK_W == BRICK_W - 1 then
    local mortar = Outdoors.MORTAR
    local wear = roll(x, y, 5) < 0.12 and 6 or 0 -- chipped mortar
    return mortar[1] + wear, mortar[2] + wear, mortar[3] + wear
  end
  local brickId = math.floor(localX / BRICK_W)
  local base = ((row + brickId) % 2 == 0) and Outdoors.BRICK_LIGHT or Outdoors.BRICK_DARK
  local shade = 0
  if localY == 0 then
    shade = 7 -- sun catching the top edge
  end
  local chance = roll(x, y, 1)
  if chance < 0.07 then
    shade = shade - 11
  elseif chance > 0.94 then
    shade = shade + 9
  end
  if roll(x, y, 2) < 0.012 then -- a grimy speck
    local mortar = Outdoors.MORTAR
    return mortar[1] + 8, mortar[2] + 4, mortar[3] + 4
  end
  return clampByte(base[1] + shade), clampByte(base[2] + shade * 0.7),
    clampByte(base[3] + shade * 0.7)
end

-- Returns a nearest-filtered image, or nil if it can't be built (the old floor draws).
function Outdoors.makeBrickImage()
  local ok, image = pcall(function()
    local size = Outdoors.TILE_PIXELS
    local data = love.image.newImageData(size, size)
    for y = 0, size - 1 do
      for x = 0, size - 1 do
        local r, g, b = Outdoors.brickPixel(x, y)
        data:setPixel(x, y, r / 255, g / 255, b / 255, 1)
      end
    end
    local built = love.graphics.newImage(data)
    built:setFilter('nearest', 'nearest')
    return built
  end)
  return ok and image or nil
end

----------------------------------------------------------------------
-- Wind and ash (Roof). Drawn under enemies and bullets; nothing here keeps state.
----------------------------------------------------------------------

Outdoors.WISPS, Outdoors.SPECKS = 12, 16
Outdoors.WISP_ALPHA_LOW, Outdoors.WISP_ALPHA_HIGH = 0.12, 0.16

function Outdoors.drawWind(world, time)
  local width, height = world.width, world.height
  local previousWidth = love.graphics.getLineWidth()
  love.graphics.setLineWidth(2)
  for index = 1, Outdoors.WISPS do
    local speed = 42 + (index * 37) % 50
    local length = 130 + (index * 53) % 150
    local cycle = width + length * 2
    local x = (time * speed + index * 397) % cycle - length
    local y = (index * 211) % (height - 120) + 60 + math.sin(time * 0.6 + index) * 10
    local alpha = Outdoors.WISP_ALPHA_LOW
      + (Outdoors.WISP_ALPHA_HIGH - Outdoors.WISP_ALPHA_LOW) * ((index * 7) % 5) / 4
    love.graphics.setColor(0.92, 0.85, 0.8, alpha)
    -- a long diagonal streak, bowed a little, trailing up and back from the front
    love.graphics.line(
      math.floor(x), math.floor(y),
      math.floor(x - length * 0.35), math.floor(y - length * 0.08 + 6),
      math.floor(x - length * 0.7), math.floor(y - length * 0.2),
      math.floor(x - length), math.floor(y - length * 0.3 - 4))
  end
  love.graphics.setLineWidth(previousWidth)

  for index = 1, Outdoors.SPECKS do
    local drift = 18 + (index * 13) % 22
    local x = (time * drift + index * 251) % (width + 40) - 20
    local y = ((index * 131) % height + time * (5 + (index * 5) % 9)
      + math.sin(time * 0.9 + index * 1.7) * 14) % height
    local twinkle = 0.5 + 0.5 * math.sin(time * 1.3 + index * 2.1) -- fades in and out
    if index % 3 == 0 then
      love.graphics.setColor(0.2, 0.17, 0.17, 0.5 * twinkle)
    else
      love.graphics.setColor(0.78, 0.74, 0.72, 0.45 * twinkle)
    end
    love.graphics.rectangle('fill', math.floor(x), math.floor(y), 2, 2)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

----------------------------------------------------------------------
-- Sky glow
----------------------------------------------------------------------

Outdoors.SKY_BASE = { 0.784, 0.886, 0.980 } -- #c8e2fa
Outdoors.SKY_TILE = { 0.863, 0.933, 1.0 }   -- #dceeff

function Outdoors.drawSkyGlow(world, time)
  local pulse = 0.85 + 0.15 * math.sin(time * 0.7)
  for step = 1, 7 do
    love.graphics.setColor(1, 1, 1, 0.045 * pulse)
    love.graphics.ellipse('fill', world.width / 2, world.height * 0.4,
      world.width * (0.12 + step * 0.075), world.height * (0.12 + step * 0.07))
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Outdoors
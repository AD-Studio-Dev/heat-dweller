-- Enemy fly art from resources/gfx/monsters/fly.png: 64x32, a 2x2 grid of 32x16 frames.
-- Top row: the two wing frames of the Fly. Bottom row: those of the Aggressive Fly.
-- This only replaces how flies look; fly.lua and aggressive_fly.lua still run them. If the
-- sheet is missing or isn't 64x32, FlyArt.draw() returns false and the fly draws itself.
---@diagnostic disable: undefined-global
local FlyArt = {}

local PATH = 'resources/gfx/monsters/fly.png'
local CELL_WIDTH, CELL_HEIGHT, FRAMES, SCALE, FPS = 32, 16, 2, 2, 14

local image, quads
local flies = setmetatable({}, { __mode = 'k' }) -- fly -> { row, lastX, facingLeft, time }

function FlyArt.load()
  image, quads = nil, nil
  if not love.filesystem.getInfo(PATH) then
    print('Missing image: ' .. PATH)
    return
  end
  local sheet = love.graphics.newImage(PATH)
  local width, height = sheet:getDimensions()
  if width ~= CELL_WIDTH * FRAMES or height ~= CELL_HEIGHT * 2 then
    print(string.format('%s should be 64x32, found %sx%s', PATH, tostring(width), tostring(height)))
    return
  end
  sheet:setFilter('nearest', 'nearest')
  image, quads = sheet, {}
  for row = 1, 2 do
    quads[row] = {}
    for frame = 1, FRAMES do
      quads[row][frame] = love.graphics.newQuad((frame - 1) * CELL_WIDTH,
        (row - 1) * CELL_HEIGHT, CELL_WIDTH, CELL_HEIGHT, width, height)
    end
  end
end

-- Call when main.lua creates a fly. Returns the fly.
function FlyArt.register(fly, aggressive)
  if fly then
    flies[fly] = { row = aggressive and 2 or 1, time = math.random() }
  end
  return fly
end

function FlyArt.draw(fly, camera)
  local state = flies[fly]
  if not state or not image then
    return false
  end
  if fly.alive == false then
    return true
  end
  local now = love.timer.getTime()
  if (fly.zapTimer or 0) <= 0 then -- zapped flies stop flapping
    state.time = state.time + math.min(0.1, now - (state.now or now))
    if state.lastX and math.abs(fly.x - state.lastX) > 0.4 then
      state.facingLeft = fly.x < state.lastX
    end
    state.lastX = fly.x
  end
  state.now = now
  local x, y = math.floor(fly.x - camera.x), math.floor(fly.y - camera.y)
  love.graphics.setColor(0, 0, 0, 0.25)
  love.graphics.ellipse('fill', x, y + 20, 14, 5)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(image, quads[state.row][1 + math.floor(state.time * FPS) % FRAMES], x, y, 0,
    state.facingLeft and -SCALE or SCALE, SCALE, CELL_WIDTH / 2, CELL_HEIGHT / 2)
  return true
end

return FlyArt
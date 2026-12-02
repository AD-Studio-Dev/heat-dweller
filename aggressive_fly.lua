-- Aggressive Fly: behaves exactly like a regular Fly (appear animation, drifting
-- physics with acceleration and drag, periodic dash, recovery, contact damage),
-- except that when it is "tracking" it homes in on the player instead of
-- wandering to random points. Only the sprite sheet and the chase differ.
-- Spawned by Panicker and Puffer instead of a plain Fly.
---@diagnostic disable: undefined-global
local Fly = require('fly')

local AggressiveFly = {}
AggressiveFly.__index = AggressiveFly
setmetatable(AggressiveFly, { __index = Fly }) -- everything not overridden comes from Fly

-- Uses the bottom row of fly.png (see fly.lua): two 32x16 wing frames.
local FRAME_COUNT = 2
local ROW_Y = 16
local FPS = 14

local image
local quads = {}

function AggressiveFly.load()
  if image then
    return
  end
  Fly.load()
  image = Fly.image
  local imageWidth, imageHeight = image:getDimensions()
  for index = 1, FRAME_COUNT do
    quads[index] = love.graphics.newQuad((index - 1) * Fly.FRAME_WIDTH, ROW_Y,
      Fly.FRAME_WIDTH, Fly.FRAME_HEIGHT, imageWidth, imageHeight)
  end
end

-- Same constructor shape as Fly: AggressiveFly:new(x, y)
function AggressiveFly:new(x, y)
  AggressiveFly.load()
  local fly = Fly:new(x, y) -- same stats, health, speed, dash timings as a regular Fly
  fly.kind = 'aggressivefly'
  fly.selfDrawn = true
  fly.animationTime = 0
  return setmetatable(fly, AggressiveFly)
end

-- Fly:update calls updateDrift() to pick a direction while tracking. A regular fly
-- picks random points to wander to; this one heads straight for the player.
function AggressiveFly:updateDrift()
  local target = self.chaseTarget
  if not target then
    return 0, 0
  end
  local dx, dy = target.x - self.x, target.y - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance > 0 then
    return dx / distance, dy / distance
  end
  return 0, 0
end

function AggressiveFly:update(dt, player, world)
  self.chaseTarget = player
  self.animationTime = (self.animationTime or 0) + dt
  return Fly.update(self, dt, player, world)
end

function AggressiveFly:draw(camera)
  if not self.alive then
    return
  end
  local frame = math.floor(self.animationTime * FPS) % FRAME_COUNT + 1
  self:drawFrame(image, quads[frame], camera)
end

return AggressiveFly
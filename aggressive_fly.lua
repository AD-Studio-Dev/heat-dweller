-- Aggressive Fly: behaves like a regular Fly (appear animation, drifting physics
-- with acceleration and drag, contact damage), except that it steadily homes in on
-- the player with only a slight wobble, and is faster. No dashing.
-- Only the sprite sheet, speed and chase differ.
-- Spawned by Panicker and Puffer instead of a plain Fly.
---@diagnostic disable: undefined-global
local Fly = require('fly')

local AggressiveFly = {}
AggressiveFly.__index = AggressiveFly
setmetatable(AggressiveFly, { __index = Fly }) -- everything not overridden comes from Fly

-- Uses the bottom row of fly.png (see fly.lua): two 32x16 wing frames.
local FRAME_COUNT = 2
local ROW_Y = 16
local FPS = 20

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
  local fly = Fly:new(x, y) -- same stats and health as a regular Fly
  fly.speed = AggressiveFly.CHASE_SPEED
  fly.kind = 'aggressivefly'
  fly.selfDrawn = true
  fly.animationTime = 0
  return setmetatable(fly, AggressiveFly)
end

AggressiveFly.CHASE_SPEED = 220 -- px/s (a regular Fly's base was 285 with its dash)
AggressiveFly.WOBBLE = 0.25      -- radians of sideways wander; 0 = dead straight
AggressiveFly.WOBBLE_INTERVAL = 0.35

-- Fly:update calls updateDrift() to pick a direction while tracking. A regular fly
-- wanders; this one heads for the player, bending off-line by a small, slowly
-- changing angle so it doesn't look robotic.
function AggressiveFly:updateDrift(dt)
  local target = self.chaseTarget
  if not target then
    return 0, 0
  end
  self.wobbleTimer = (self.wobbleTimer or 0) - dt
  if self.wobbleTimer <= 0 then
    self.wobble = (math.random() * 2 - 1) * AggressiveFly.WOBBLE
    self.wobbleTimer = AggressiveFly.WOBBLE_INTERVAL
  end
  local dx, dy = target.x - self.x, target.y - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance > 0 then
    local angle = math.atan2(dy, dx) + (self.wobble or 0)
    return math.cos(angle), math.sin(angle)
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
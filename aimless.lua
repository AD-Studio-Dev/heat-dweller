-- Aimless enemy: shuffles slowly around the room with no goal, picking a new cardinal
-- direction (or a short hesitation) every second or so. Ignores the player, bounces off
-- walls and solid obstacles, and hurts on contact.
---@diagnostic disable: undefined-global
local Wet = require('wet')

local Aimless = {}
Aimless.__index = Aimless

local SHEET_PATH = 'resources/gfx/monsters/aimless.png'
local SHEET_W, SHEET_H = 256, 64
local CELL = 32
local SPRITE_SCALE = 2
local FRAMES_PER_ROW = 8
local FPS = 7 -- slow, heavy shuffle to match SPEED
local WALL_MARGIN = 64 + 24

local SPEED = 65
local TURN_MIN, TURN_MAX = 0.6, 1.8 -- seconds before it picks a new direction
local IDLE_MIN, IDLE_MAX = 0.25, 0.45 -- brief hesitation between wanders
local IDLE_CHANCE = 0.2
local HITBOX = 44 -- collision box against walls and solid obstacles

local image
local rows = { {}, {} } -- row 1: Y=0 (vertical pacing), row 2: Y=32 (horizontal pacing)
local quadsBuilt = false

-- PixelGrid's unwrapped draw, so the -2 mirror (moving left) keeps its sign.
local function rawDraw(...)
  local ok, PixelGrid = pcall(require, 'pixelgrid')
  local draw = ok and type(PixelGrid) == 'table' and PixelGrid.raw and PixelGrid.raw.draw
  return (draw or love.graphics.draw)(...)
end

local function buildQuads()
  if quadsBuilt then
    return
  end
  quadsBuilt = true
  for row = 0, 1 do
    for column = 0, FRAMES_PER_ROW - 1 do
      rows[row + 1][column + 1] = love.graphics.newQuad(
        column * CELL, row * CELL, CELL, CELL, SHEET_W, SHEET_H
      )
    end
  end
end

-- Call once from initializeMenu so the sheet is ready.
function Aimless.load()
  buildQuads()
  if not image then
    image = love.graphics.newImage(SHEET_PATH)
    image:setFilter('nearest', 'nearest')
  end
end

-- Any of the four cardinal directions, or (20%) a short hesitation standing still.
local function pickDirection(self)
  self.dirX, self.dirY = 0, 0
  if love.math.random() < IDLE_CHANCE then
    self.turnTimer = IDLE_MIN + love.math.random() * (IDLE_MAX - IDLE_MIN)
    return
  end
  local choice = love.math.random(1, 4) -- 1 up, 2 down, 3 left, 4 right
  if choice == 1 then
    self.dirY = -1
  elseif choice == 2 then
    self.dirY = 1
  elseif choice == 3 then
    self.dirX = -1
  else
    self.dirX = 1
  end
  self.horizontal = self.dirX ~= 0
  if self.horizontal then
    self.facingLeft = self.dirX < 0
  end
  self.turnTimer = TURN_MIN + love.math.random() * (TURN_MAX - TURN_MIN)
end

local function blockedAt(x, y, world)
  if not world then
    return false
  end
  local half = HITBOX / 2
  for _, obstacle in ipairs(world.solidObstacles or {}) do
    if x + half > obstacle.x and x - half < obstacle.x + obstacle.width
        and y + half > obstacle.y and y - half < obstacle.y + obstacle.height then
      return true
    end
  end
  return false
end

function Aimless.new(config)
  config = config or {}
  buildQuads()
  local self = setmetatable({
    kind = 'aimless',
    selfDrawn = true,
    x = config.x or 800,
    y = config.y or 600,
    width = 64,
    height = 64,
    health = config.health or 9,
    lastHealth = config.health or 9,
    hitFlashTimer = 0,
    maxHealth = config.health or 9,
    damage = config.damage or 0.5,
    speed = config.speed or SPEED,
    contactRadius = config.contactRadius or 44,
    attackCooldown = 0,
    attackInterval = 0.75,
    animationTime = 0,
    alive = true,
    dirX = 0,
    dirY = 0,
    turnTimer = 0,
    horizontal = false,
    facingLeft = false,
  }, Aimless)
  pickDirection(self)
  return self
end

function Aimless:update(dt, player, world)
  if not self.alive then
    return nil
  end
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  local speedScale = Wet.update(self, dt)
  if self.dirX ~= 0 or self.dirY ~= 0 then
    self.animationTime = self.animationTime + dt -- legs only shuffle while walking
  end
  self.attackCooldown = math.max(0, self.attackCooldown - dt)

  self.turnTimer = self.turnTimer - dt
  if self.turnTimer <= 0 then
    pickDirection(self)
  end

  local stepX = self.dirX * self.speed * speedScale * dt
  local stepY = self.dirY * self.speed * speedScale * dt
  if stepX ~= 0 then
    if blockedAt(self.x + stepX, self.y, world) then
      self.dirX = -self.dirX -- bounce off furniture
      self.facingLeft = self.dirX < 0
    else
      self.x = self.x + stepX
    end
  end
  if stepY ~= 0 then
    if blockedAt(self.x, self.y + stepY, world) then
      self.dirY = -self.dirY
    else
      self.y = self.y + stepY
    end
  end

  if world then
    local maxX, maxY = world.width - WALL_MARGIN, world.height - WALL_MARGIN
    if self.x < WALL_MARGIN then
      self.x, self.dirX = WALL_MARGIN, math.abs(self.dirX)
    elseif self.x > maxX then
      self.x, self.dirX = maxX, -math.abs(self.dirX)
    end
    if self.y < WALL_MARGIN then
      self.y, self.dirY = WALL_MARGIN, math.abs(self.dirY)
    elseif self.y > maxY then
      self.y, self.dirY = maxY, -math.abs(self.dirY)
    end
  end

  if player then
    local dx, dy = player.x - self.x, player.y - self.y
    if math.sqrt(dx * dx + dy * dy) <= self.contactRadius and self.attackCooldown <= 0 then
      player:takeDamage(self.damage)
      self.attackCooldown = self.attackInterval
    end
  end
  return nil
end

function Aimless:draw(camera)
  if not self.alive then
    return
  end
  camera = camera or { x = 0, y = 0 }
  local row = rows[self.horizontal and 2 or 1]
  local walking = self.dirX ~= 0 or self.dirY ~= 0
  local frame = walking and (math.floor(self.animationTime * FPS) % FRAMES_PER_ROW + 1) or 1
  local scaleX = (self.horizontal and self.facingLeft) and -SPRITE_SCALE or SPRITE_SCALE
  love.graphics.setColor(1, 1, 1, 1)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end
  rawDraw(
    image, row[frame],
    math.floor(self.x - camera.x), math.floor(self.y - camera.y),
    0, scaleX, SPRITE_SCALE, CELL / 2, CELL / 2
  )
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end
end

return Aimless
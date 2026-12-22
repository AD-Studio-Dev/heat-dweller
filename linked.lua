-- Linked enemy: two Aimless bodies joined by a sagging, swinging fleshy tether.
-- Each half wanders on its own (slowly, with springy velocity) but the tether keeps them
-- 60-96 px apart, so the gap widens and narrows as they move. One 10 HP entity: its
-- x / y is the midpoint of the pair and its width covers both bodies, so hits on either
-- half (or the cord) damage it.
-- Art: resources/gfx/monsters/aimless.png (256x64, 8x2 cells of 32x32: row 1 vertical walk,
-- row 2 horizontal walk, mirrored when moving left) and linked_tether.png (8x14: a
-- 8x5 cord piece at y = 0 and an 8x5 bloody tip at y = 9, bloody edge on the left).
---@diagnostic disable: undefined-global
local Wet = require('wet')

local Linked = {}
Linked.__index = Linked

local BODY_PATH = 'resources/gfx/monsters/aimless.png'
local TETHER_PATH = 'resources/gfx/monsters/linked_tether.png'
local BODY_SHEET_W, BODY_SHEET_H = 256, 64
local TETHER_SHEET_W, TETHER_SHEET_H = 8, 14
local CELL = 32
local FRAMES_PER_ROW = 8
local SPRITE_SCALE = 2
local FPS = 7
local WALL_MARGIN = 64 + 24
local HITBOX = 44

local SPEED_MIN, SPEED_MAX = 65, 85
local TURN_MIN, TURN_MAX = 0.6, 1.8
local IDLE_MIN, IDLE_MAX = 0.25, 0.45
local IDLE_CHANCE = 0.2
local VELOCITY_FOLLOW = 6   -- how quickly a body's velocity follows its wanted direction
local MIN_DISTANCE, MAX_DISTANCE = 60, 96
local START_DISTANCE = 72

local SEGMENTS = 9
local TETHER_DROP = 4        -- the cord attaches this many px below each body's centre
local SWING_FOLLOW = 7       -- 1/s; how fast the cord's swing catches up (velocity lag)

local bodyImage, tetherImage
local bodyRows = { {}, {} }
local middleQuad, tipQuad
local quadsBuilt = false

local function buildQuads()
  if quadsBuilt then
    return
  end
  quadsBuilt = true
  for row = 0, 1 do
    for column = 0, FRAMES_PER_ROW - 1 do
      bodyRows[row + 1][column + 1] = love.graphics.newQuad(
        column * CELL, row * CELL, CELL, CELL, BODY_SHEET_W, BODY_SHEET_H)
    end
  end
  middleQuad = love.graphics.newQuad(0, 0, 8, 5, TETHER_SHEET_W, TETHER_SHEET_H)
  tipQuad = love.graphics.newQuad(0, 9, 8, 5, TETHER_SHEET_W, TETHER_SHEET_H)
end

-- Call once from initializeMenu so the sheets are ready.
function Linked.load()
  buildQuads()
  if not bodyImage then
    bodyImage = love.graphics.newImage(BODY_PATH)
    bodyImage:setFilter('nearest', 'nearest')
  end
  if not tetherImage then
    tetherImage = love.graphics.newImage(TETHER_PATH)
    tetherImage:setFilter('nearest', 'nearest')
  end
end

-- PixelGrid's unwrapped draw, so the -2 mirror and the rotated cord keep exact scales.
local rawDrawFunction
local function rawDraw(...)
  if rawDrawFunction == nil then
    local ok, PixelGrid = pcall(require, 'pixelgrid')
    rawDrawFunction = (ok and type(PixelGrid) == 'table' and PixelGrid.raw
      and PixelGrid.raw.draw) or love.graphics.draw
  end
  return rawDrawFunction(...)
end

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end -- LuaJIT / 5.3+

local function random(a, b)
  return a + love.math.random() * (b - a)
end

-- Cardinal direction, or (20%) a short hesitation; same wandering as Aimless.
local function pickDirection(body)
  body.dirX, body.dirY = 0, 0
  if love.math.random() < IDLE_CHANCE then
    body.turnTimer = random(IDLE_MIN, IDLE_MAX)
    return
  end
  local choice = love.math.random(1, 4)
  if choice == 1 then
    body.dirY = -1
  elseif choice == 2 then
    body.dirY = 1
  elseif choice == 3 then
    body.dirX = -1
  else
    body.dirX = 1
  end
  body.horizontal = body.dirX ~= 0
  if body.horizontal then
    body.facingLeft = body.dirX < 0
  end
  body.turnTimer = random(TURN_MIN, TURN_MAX)
end

local function newBody(x, y)
  local body = {
    x = x, y = y, vx = 0, vy = 0,
    dirX = 0, dirY = 0, turnTimer = 0,
    horizontal = false, facingLeft = false,
    speed = random(SPEED_MIN, SPEED_MAX),
    animationTime = 0,
  }
  pickDirection(body)
  return body
end

local function blockedAt(x, y, world)
  if not world then
    return false
  end
  if x < WALL_MARGIN or x > world.width - WALL_MARGIN
      or y < WALL_MARGIN or y > world.height - WALL_MARGIN then
    return true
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

-- Moves one body by (stepX, stepY), axis by axis. Returns whether either axis was blocked.
local function moveBody(body, stepX, stepY, world)
  local hitX, hitY = false, false
  if stepX ~= 0 then
    if blockedAt(body.x + stepX, body.y, world) then
      hitX = true
    else
      body.x = body.x + stepX
    end
  end
  if stepY ~= 0 then
    if blockedAt(body.x, body.y + stepY, world) then
      hitY = true
    else
      body.y = body.y + stepY
    end
  end
  return hitX, hitY
end

function Linked.new(config)
  config = config or {}
  buildQuads()
  local x, y = config.x or 800, config.y or 600
  local half = START_DISTANCE / 2
  local self = setmetatable({
    kind = 'linked',
    selfDrawn = true,
    handlesKnockback = true, -- both halves are pushed together (see update)
    x = x,
    y = y,
    width = START_DISTANCE + 64, -- hitbox covers both bodies
    height = 64,
    health = config.health or 10,
    lastHealth = config.health or 10,
    hitFlashTimer = 0,
    maxHealth = config.health or 10,
    damage = config.damage or 0.5,
    contactRadius = config.contactRadius or 44,
    attackCooldown = 0,
    attackInterval = 0.75,
    animationTime = 0,
    alive = true,
    bodyA = config.bodyA or newBody(x - half, y),
    bodyB = config.bodyB or newBody(x + half, y),
    swingX = 0,
    swingY = 0,
  }, Linked)
  return self
end

local function updateBody(self, body, dt, world, speedScale)
  body.turnTimer = body.turnTimer - dt
  if body.turnTimer <= 0 then
    pickDirection(body)
  end
  local moving = body.dirX ~= 0 or body.dirY ~= 0
  if moving then
    body.animationTime = body.animationTime + dt -- legs only shuffle while walking
  end
  local follow = 1 - math.exp(-VELOCITY_FOLLOW * dt)
  body.vx = body.vx + (body.dirX * body.speed * speedScale - body.vx) * follow
  body.vy = body.vy + (body.dirY * body.speed * speedScale - body.vy) * follow
  local hitX, hitY = moveBody(body, body.vx * dt, body.vy * dt, world)
  if hitX then
    body.dirX, body.vx = -body.dirX, -body.vx * 0.5 -- bounce off walls and furniture
    body.facingLeft = body.dirX < 0
  end
  if hitY then
    body.dirY, body.vy = -body.dirY, -body.vy * 0.5
  end
end

-- Keeps the halves 60-96 px apart and turns a body around when the cord goes taut.
local function applyTether(self, dt, world)
  local a, b = self.bodyA, self.bodyB
  local dx, dy = b.x - a.x, b.y - a.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance < 0.001 then
    dx, dy, distance = 1, 0, 1
  end
  local nx, ny = dx / distance, dy / distance
  local correction
  if distance > MAX_DISTANCE then
    correction = (distance - MAX_DISTANCE) * 0.5 * math.min(1, 14 * dt) -- A moves toward B
  elseif distance < MIN_DISTANCE then
    correction = -(MIN_DISTANCE - distance) * 0.5 * math.min(1, 14 * dt)
  end
  if correction then
    moveBody(a, nx * correction, ny * correction, world)
    moveBody(b, -nx * correction, -ny * correction, world)
  end
  if distance > MAX_DISTANCE - 8 then -- taut: anyone still walking away turns back
    for _, pair in ipairs({ { a, nx, ny }, { b, -nx, -ny } }) do
      local body, toX, toY = pair[1], pair[2], pair[3]
      if body.dirX * toX + body.dirY * toY < 0 then
        if math.abs(toX) > math.abs(toY) then
          body.dirX, body.dirY = toX > 0 and 1 or -1, 0
          body.horizontal, body.facingLeft = true, toX < 0
        else
          body.dirX, body.dirY = 0, toY > 0 and 1 or -1
          body.horizontal = false
        end
        body.turnTimer = random(0.4, 0.9)
      end
    end
  end
end

function Linked:update(dt, player, world)
  if not self.alive then
    return nil
  end
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  local speedScale = Wet.update(self, dt)
  self.animationTime = self.animationTime + dt
  self.attackCooldown = math.max(0, self.attackCooldown - dt)

  local a, b = self.bodyA, self.bodyB
  -- Knockback (set by Knockback when Matthew's shots land) pushes both halves.
  if self.knockbackVX or self.knockbackVY then
    local kx, ky = (self.knockbackVX or 0) * dt, (self.knockbackVY or 0) * dt
    moveBody(a, kx, ky, world)
    moveBody(b, kx, ky, world)
    local damping = math.exp(-12 * dt)
    self.knockbackVX, self.knockbackVY = (self.knockbackVX or 0) * damping, (self.knockbackVY or 0) * damping
    if self.knockbackVX ^ 2 + self.knockbackVY ^ 2 < 25 then
      self.knockbackVX, self.knockbackVY = nil, nil
    end
  end

  updateBody(self, a, dt, world, speedScale)
  updateBody(self, b, dt, world, speedScale)
  applyTether(self, dt, world)

  -- Pair state for hit tests and drawing.
  local dx, dy = b.x - a.x, b.y - a.y
  local distance = math.sqrt(dx * dx + dy * dy)
  self.x, self.y = (a.x + b.x) / 2, (a.y + b.y) / 2
  self.width = distance + 64

  -- Cord swing lags behind the bodies' average velocity.
  local follow = 1 - math.exp(-SWING_FOLLOW * dt)
  local targetX = -(a.vx + b.vx) / 2 * 0.22
  local targetY = -(a.vy + b.vy) / 2 * 0.12
  self.swingX = self.swingX + (targetX - self.swingX) * follow
  self.swingY = self.swingY + (targetY - self.swingY) * follow

  if player and self.attackCooldown <= 0 then
    for _, body in ipairs({ a, b }) do
      local px, py = player.x - body.x, player.y - body.y
      if math.sqrt(px * px + py * py) <= self.contactRadius then
        player:takeDamage(self.damage)
        self.attackCooldown = self.attackInterval
        break
      end
    end
  end
  return nil
end

-- Point and tangent on the quadratic Bezier p0 -> p1 -> p2.
local function bezier(p0, p1, p2, t)
  local u = 1 - t
  local x = u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]
  local y = u * u * p0[2] + 2 * u * t * p1[2] + t * t * p2[2]
  local tx = 2 * u * (p1[1] - p0[1]) + 2 * t * (p2[1] - p1[1])
  local ty = 2 * u * (p1[2] - p0[2]) + 2 * t * (p2[2] - p1[2])
  return x, y, atan2(ty, tx)
end

function Linked:drawTether(camera)
  local a, b = self.bodyA, self.bodyB
  local p0 = { a.x - camera.x, a.y + TETHER_DROP - camera.y }
  local p2 = { b.x - camera.x, b.y + TETHER_DROP - camera.y }
  local dx, dy = p2[1] - p0[1], p2[2] - p0[2]
  local distance = math.sqrt(dx * dx + dy * dy)
  -- Sag deepens as the bodies close in; the Bezier midpoint drops by `sag`, so the
  -- control point goes 2 * sag below the chord's midpoint.
  local sag = math.max(10, 52 - distance * 0.42)
  local p1 = {
    (p0[1] + p2[1]) / 2 + self.swingX * 2,
    (p0[2] + p2[2]) / 2 + sag * 2 + self.swingY * 2,
  }
  for index = 1, SEGMENTS do
    local t = (index - 1) / (SEGMENTS - 1)
    local x, y, angle = bezier(p0, p1, p2, t)
    local quad, scaleX = middleQuad, SPRITE_SCALE
    if index == 1 then
      quad = tipQuad -- bloody end plugs into bodyA
    elseif index == SEGMENTS then
      quad, scaleX = tipQuad, -SPRITE_SCALE -- mirrored: bloody end against bodyB
    end
    rawDraw(tetherImage, quad, math.floor(x), math.floor(y), angle,
      scaleX, SPRITE_SCALE, 4, 2.5)
  end
end

local function drawBody(body, camera)
  local row = bodyRows[body.horizontal and 2 or 1]
  local walking = body.dirX ~= 0 or body.dirY ~= 0
  local frame = walking and (math.floor(body.animationTime * FPS) % FRAMES_PER_ROW + 1) or 1
  local scaleX = (body.horizontal and body.facingLeft) and -SPRITE_SCALE or SPRITE_SCALE
  rawDraw(bodyImage, row[frame], math.floor(body.x - camera.x), math.floor(body.y - camera.y),
    0, scaleX, SPRITE_SCALE, CELL / 2, CELL / 2)
end

function Linked:draw(camera)
  if not self.alive then
    return
  end
  camera = camera or { x = 0, y = 0 }
  love.graphics.setColor(1, 1, 1, 1)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end
  self:drawTether(camera) -- behind both bodies
  local first, second = self.bodyA, self.bodyB
  if second.y < first.y then
    first, second = second, first
  end
  drawBody(first, camera)
  drawBody(second, camera)
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end
end

return Linked
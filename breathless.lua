-- Breathless, Panicker and Puffer: one module for all three (panicker.lua and
-- puffer.lua were merged in here). Each flees the player and drops a fly every few
-- seconds. Below 50% health the head breaks off as a crying, tear-shooting drifter
-- and the body wanders blindly.
--
-- Strength tiers (TIERS below), weakest to strongest:
--   Breathless  14 HP, plain flies, head fires 1 tear
--   Panicker    22 HP, aggressive flies, head fires a 2-shot spread
--   Puffer      32 HP, aggressive flies, head fires a 3-shot aimed fan
--
-- Head tears are drawn with resources/gfx/effects/sweat_attack_enemy.png (white,
-- untinted), falling back to the old blue circles if the file is missing.
---@diagnostic disable: undefined-global
local Breathless = {}
Breathless.__index = Breathless

-- Same 256 x 128 layout for every variant
local SHEET_PATHS = {
  breathless = 'resources/gfx/monsters/breathless.png',
  panicker = 'resources/gfx/monsters/panicker.png',
  puffer = 'resources/gfx/monsters/puffer.png',
}
local SHEET_W, SHEET_H = 256, 128
local CELL = 32
local SPRITE_SCALE = 2
-- Head lift in pixels above the body's origin (spritesheet default was 6; +16 raises it higher). Change this to adjust.
local HEAD_OFFSET_Y = 22
local WALL_MARGIN = 64 + 24

local HEAD_FPS = 10
local FORWARD_FPS = 12
local SIDE_FPS = 12

local WANDER_SPEED = 55
local SPAWN_PAUSE = 0.4
local MOVE_EPSILON = 0.01
local HEAD_POP_DURATION = 0.24
local COUGH_SFX_PATHS = {
  'resources/sfx/breathless_cough.wav',
  'resources/sfx/breathless_gurgle.wav',
}
local COUGH_PITCH = { breathless = 1.08, panicker = 1.0, puffer = 0.88 }
local coughSfx
local coughSfxAttempted = false
local registerSfxSource

local HEAD_DRIFT_SPEED = 45
local HEAD_RADIUS = 22
local HEAD_CONTACT_DAMAGE = 0.5
local TEAR_RADIUS = 7
local TEAR_DAMAGE = 0.5
local TEAR_LIFETIME = 3

-- Per-variant strength. `shots` / `spread` shape the detached head's volley:
-- `spread` is the angle in radians between neighbouring shots.
local TIERS = {
  breathless = {
    health = 14, fleeSpeed = 115, spawnInterval = 3.2, tearInterval = 1.6, tearSpeed = 215,
    fly = 'fly', shots = 1, spread = 0,
  },
  panicker = {
    health = 22, fleeSpeed = 145, spawnInterval = 2.6, tearInterval = 1.25, tearSpeed = 250,
    fly = 'aggressive_fly', shots = 2, spread = 0.26,
  },
  puffer = {
    health = 32, fleeSpeed = 105, spawnInterval = 2.2, tearInterval = 1.05, tearSpeed = 270,
    fly = 'aggressive_fly', shots = 3, spread = 0.24,
  },
}
Breathless.TIERS = TIERS

local function tierOf(self)
  return TIERS[self.kind] or TIERS.breathless
end

function Breathless.setSfxRegistrar(registrar)
  registerSfxSource = registrar
end

local function playCough(kind)
  if not coughSfxAttempted then
    if not (love and love.audio and love.filesystem) then
      return
    end
    coughSfxAttempted = true
    for _, path in ipairs(COUGH_SFX_PATHS) do
      if love.filesystem.getInfo(path) then
        local ok, source = pcall(love.audio.newSource, path, 'static')
        if ok and source then
          coughSfx = (registerSfxSource and registerSfxSource(source)) or source
          break
        end
        print('Could not load ' .. path .. ': ' .. tostring(source))
      end
    end
  end

  if coughSfx then
    coughSfx:stop()
    coughSfx:setPitch((COUGH_PITCH[kind] or 1) + (math.random() * 0.08 - 0.04))
    coughSfx:play()
  end
end

-- Enemy sweat sprite for the head's tears; false once a load has failed.
local TEAR_SPRITE_PATH = 'resources/gfx/effects/sweat_attack_enemy.png'
local tearSprite

local function getTearSprite()
  if tearSprite == nil then
    tearSprite = false
    if love.filesystem.getInfo(TEAR_SPRITE_PATH) then
      local ok, image = pcall(love.graphics.newImage, TEAR_SPRITE_PATH)
      if ok and image then
        image:setFilter('nearest', 'nearest')
        tearSprite = image
      end
    else
      print('Enemy sweat sprite missing: ' .. TEAR_SPRITE_PATH)
    end
  end
  return tearSprite or nil
end

local images = {} -- one image per variant, loaded on first use
local headQuads = {}
local forwardQuads = {}
local sideQuads = {}
local quadsBuilt = false

local function quad(x, y)
  return love.graphics.newQuad(x, y, CELL, CELL, SHEET_W, SHEET_H)
end

local function buildQuads()
  if quadsBuilt then
    return
  end
  quadsBuilt = true

  -- Head Frame 1..6: row Y=0, X=0..160.
  for index = 0, 5 do
    headQuads[index + 1] = quad(index * CELL, 0)
  end

  -- Body Forward Walk 1..9: (192,0), (224,0), then row Y=32, X=0..192.
  forwardQuads[1] = quad(192, 0)
  forwardQuads[2] = quad(224, 0)
  for index = 0, 6 do
    forwardQuads[3 + index] = quad(index * CELL, 32)
  end

  -- Body Right Walk 1..7: (224,32), then row Y=64, X=0..160.
  sideQuads[1] = quad(224, 32)
  for index = 0, 5 do
    sideQuads[2 + index] = quad(index * CELL, 64)
  end
end

local function getImage(kind)
  local image = images[kind]
  if not image then
    local path = SHEET_PATHS[kind] or SHEET_PATHS.breathless
    image = love.graphics.newImage(path)
    image:setFilter('nearest', 'nearest')
    images[kind] = image
  end
  return image
end

-- Call once from love.load / initializeMenu so the sheets are ready.
function Breathless.load()
  buildQuads()
  for kind in pairs(SHEET_PATHS) do
    getImage(kind)
  end
  getTearSprite()
end

function Breathless.new(config)
  config = config or {}
  buildQuads()
  local kind = TIERS[config.kind] and config.kind or 'breathless'
  local health = config.health or TIERS[kind].health
  return setmetatable({
    kind = kind,
    selfDrawn = true, -- main.lua calls enemy:draw(camera) instead of renderer:drawEnemy
    x = config.x or 1100,
    y = config.y or 600,
    width = 64,
    height = 64,
    health = health,
    lastHealth = health,
    hitFlashTimer = 0,
    maxHealth = config.maxHealth or health,
    alive = true,
    state = 'fleeing', -- fleeing | spawning | wandering
    vx = 0,
    vy = 0,
    animationTime = 0,
    headTime = 0,
    headPopTimer = 0,
    spawnTimer = TIERS[kind].spawnInterval,
    pauseTimer = 0,
    decapitated = false,
    head = nil,
    tears = {},
    wanderTimer = 0,
    attackCooldown = 0,
    damage = config.damage or 0.5,
    contactRadius = config.contactRadius or 40,
  }, Breathless)
end

-- Panicker (middle tier) and Puffer (strongest tier): same creature, own sheet.
function Breathless.newPanicker(config)
  config = config or {}
  config.kind = 'panicker'
  return Breathless.new(config)
end

function Breathless.newPuffer(config)
  config = config or {}
  config.kind = 'puffer'
  return Breathless.new(config)
end

local function clampToRoom(self, world)
  self.x = math.max(WALL_MARGIN, math.min(world.width - WALL_MARGIN, self.x))
  self.y = math.max(WALL_MARGIN, math.min(world.height - WALL_MARGIN, self.y))
end

local function pickWanderDirection(self)
  local angle = love.math.random() * math.pi * 2
  self.vx = math.cos(angle) * WANDER_SPEED
  self.vy = math.sin(angle) * WANDER_SPEED
  self.wanderTimer = 0.6 + love.math.random() * 1.2
  if love.math.random() < 0.2 then -- clumsy pauses
    self.vx, self.vy = 0, 0
  end
end

function Breathless:decapitate()
  self.decapitated = true
  self.state = 'wandering'
  self.pauseTimer = 0
  local angle = love.math.random() * math.pi * 2
  self.head = {
    x = self.x,
    y = math.floor(self.y - HEAD_OFFSET_Y),
    vx = math.cos(angle) * HEAD_DRIFT_SPEED,
    vy = math.sin(angle) * HEAD_DRIFT_SPEED,
    tearTimer = 0.8,
    animationTime = 0,
    contactCooldown = 0,
  }
  pickWanderDirection(self)
end

local function updateHead(self, dt, player, world)
  local head = self.head
  head.animationTime = head.animationTime + dt
  head.contactCooldown = math.max(0, head.contactCooldown - dt)
  head.x = head.x + head.vx * dt
  head.y = head.y + head.vy * dt

  local minX, maxX = WALL_MARGIN, world.width - WALL_MARGIN
  local minY, maxY = WALL_MARGIN, world.height - WALL_MARGIN
  if head.x < minX then
    head.x, head.vx = minX, math.abs(head.vx)
  elseif head.x > maxX then
    head.x, head.vx = maxX, -math.abs(head.vx)
  end
  if head.y < minY then
    head.y, head.vy = minY, math.abs(head.vy)
  elseif head.y > maxY then
    head.y, head.vy = maxY, -math.abs(head.vy)
  end

  head.tearTimer = head.tearTimer - dt
  if head.tearTimer <= 0 then
    local tier = tierOf(self)
    head.tearTimer = tier.tearInterval
    local dx, dy = player.x - head.x, player.y - (head.y + 8)
    if dx * dx + dy * dy > 0 then
      -- Aimed at Matthew; Panicker splits it into 2, Puffer into a 3-shot fan.
      local aim = math.atan2(dy, dx)
      local middle = (tier.shots + 1) / 2
      for shot = 1, tier.shots do
        local angle = aim + (shot - middle) * tier.spread
        self.tears[#self.tears + 1] = {
          x = head.x,
          y = head.y + 8,
          vx = math.cos(angle) * tier.tearSpeed,
          vy = math.sin(angle) * tier.tearSpeed,
          life = TEAR_LIFETIME,
        }
      end
    end
  end

  local dx, dy = player.x - head.x, player.y - head.y
  if head.contactCooldown <= 0 and dx * dx + dy * dy <= (HEAD_RADIUS + 20) ^ 2 then
    player:takeDamage(HEAD_CONTACT_DAMAGE)
    head.contactCooldown = 0.75
  end
end

local function updateTears(self, dt, player, world)
  for index = #self.tears, 1, -1 do
    local tear = self.tears[index]
    tear.x = tear.x + tear.vx * dt
    tear.y = tear.y + tear.vy * dt
    tear.life = tear.life - dt

    local remove = tear.life <= 0
      or tear.x < 64 or tear.x > world.width - 64
      or tear.y < 64 or tear.y > world.height - 64
    if not remove then
      local dx, dy = player.x - tear.x, player.y - tear.y
      if dx * dx + dy * dy <= (TEAR_RADIUS + 20) ^ 2 then
        player:takeDamage(TEAR_DAMAGE)
        remove = true
      end
    end
    if remove then
      table.remove(self.tears, index)
    end
  end
end

-- Returns a list of spawned enemies (main.lua appends them to the room).
function Breathless:update(dt, player, world)
  if not self.alive then
    return nil
  end

  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  local spawned
  self.animationTime = self.animationTime + dt
  self.headTime = self.headTime + dt
  self.headPopTimer = math.max(0, self.headPopTimer - dt)
  self.attackCooldown = math.max(0, self.attackCooldown - dt)

  if not self.decapitated and self.health < self.maxHealth * 0.5 then
    self:decapitate()
  end

  local tier = tierOf(self)
  if self.state == 'fleeing' then
    -- Exact inverse of the direction toward the player.
    local toTargetX, toTargetY = player.x - self.x, player.y - self.y
    local distance = math.sqrt(toTargetX * toTargetX + toTargetY * toTargetY)
    if distance > 0 then
      self.vx = -toTargetX / distance * tier.fleeSpeed
      self.vy = -toTargetY / distance * tier.fleeSpeed
    else
      self.vx, self.vy = 0, 0
    end
    self.x = self.x + self.vx * dt
    self.y = self.y + self.vy * dt
    clampToRoom(self, world)

    self.spawnTimer = self.spawnTimer - dt
    if self.spawnTimer <= 0 then
      self.state = 'spawning'
      self.pauseTimer = SPAWN_PAUSE
      self.vx, self.vy = 0, 0
      self.headPopTimer = HEAD_POP_DURATION
      playCough(self.kind)
      -- Breathless spawns plain flies; Panicker and Puffer spawn Aggressive Flies.
      local FlyClass = require(tier.fly)
      local fly = FlyClass:new(self.x, self.y - HEAD_OFFSET_Y)
      local launchX, launchY = player.x - fly.x, player.y - fly.y
      local launchLength = math.sqrt(launchX * launchX + launchY * launchY)
      if launchLength > 0 then
        fly:launch(launchX / launchLength, launchY / launchLength, 260)
      end
      spawned = { fly }
    end
  elseif self.state == 'spawning' then
    self.vx, self.vy = 0, 0
    self.pauseTimer = self.pauseTimer - dt
    if self.pauseTimer <= 0 then
      self.state = 'fleeing'
      self.spawnTimer = tier.spawnInterval
    end
  elseif self.state == 'wandering' then
    self.wanderTimer = self.wanderTimer - dt
    if self.wanderTimer <= 0 then
      pickWanderDirection(self)
    end
    self.x = self.x + self.vx * dt
    self.y = self.y + self.vy * dt
    local beforeX, beforeY = self.x, self.y
    clampToRoom(self, world)
    if self.x ~= beforeX then self.vx = -self.vx end
    if self.y ~= beforeY then self.vy = -self.vy end

    -- Blind body still hurts on contact.
    local dx, dy = player.x - self.x, player.y - self.y
    if self.attackCooldown <= 0 and dx * dx + dy * dy <= self.contactRadius ^ 2 then
      player:takeDamage(self.damage)
      self.attackCooldown = 0.75
    end
  end

  if self.head then
    updateHead(self, dt, player, world)
  end
  updateTears(self, dt, player, world)

  return spawned
end

local function isMoving(self)
  return math.abs(self.vx) > MOVE_EPSILON or math.abs(self.vy) > MOVE_EPSILON
end

local function headFrameIndex(moving, time)
  if not moving then
    return 1 -- Head Frame 1 only while idle
  end
  return 2 + math.floor(time * HEAD_FPS) % 5 -- Head Frame 2..6
end

function Breathless:getBodyQuad()
  if math.abs(self.vx) > math.abs(self.vy) then
    local index = math.floor(self.animationTime * SIDE_FPS) % #sideQuads + 1
    return sideQuads[index], self.vx > 0 and -SPRITE_SCALE or SPRITE_SCALE
  end
  local index = math.floor(self.animationTime * FORWARD_FPS) % #forwardQuads + 1
  return forwardQuads[index], SPRITE_SCALE
end

function Breathless:draw(camera)
  if not self.alive then
    return
  end
  camera = camera or { x = 0, y = 0 }
  local image = getImage(self.kind)

  love.graphics.setColor(1, 1, 1, 1)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end
  local bodyQuad, scaleX
  if isMoving(self) then
    bodyQuad, scaleX = self:getBodyQuad()
  else
    bodyQuad, scaleX = forwardQuads[1], SPRITE_SCALE
  end
  local bodyX = math.floor(self.x - camera.x)
  local bodyY = math.floor(self.y - camera.y)
  love.graphics.draw(image, bodyQuad, bodyX, bodyY, 0, scaleX, SPRITE_SCALE, CELL / 2, CELL / 2)

  if not self.decapitated then
    local headY = math.floor(self.y - HEAD_OFFSET_Y)
    local frame = headFrameIndex(isMoving(self), self.headTime)
    local pop = self.headPopTimer > 0
      and math.sin((1 - self.headPopTimer / HEAD_POP_DURATION) * math.pi) or 0
    love.graphics.draw(
      image, headQuads[frame], bodyX, math.floor(headY - camera.y),
      0, scaleX * (1 - 0.08 * pop), SPRITE_SCALE * (1 + 0.16 * pop),
      CELL / 2, CELL / 2
    )
  elseif self.head then
    -- Detached head: no offset, always crying/animated.
    local head = self.head
    local frame = 2 + math.floor(head.animationTime * HEAD_FPS) % 5
    love.graphics.draw(
      image, headQuads[frame], math.floor(head.x - camera.x), math.floor(head.y - camera.y),
      0, SPRITE_SCALE, SPRITE_SCALE, CELL / 2, CELL / 2
    )
  end
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end

  local sprite = getTearSprite()
  for _, tear in ipairs(self.tears) do
    local tearX, tearY = math.floor(tear.x - camera.x), math.floor(tear.y - camera.y)
    if sprite then
      -- Whole-number scale that best fits the tear's diameter (keeps the pixel grid).
      local width, height = sprite:getDimensions()
      local scale = math.max(1, math.floor(TEAR_RADIUS * 2 / math.max(width, height) + 0.5))
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.draw(sprite, tearX, tearY, 0, scale, scale, math.floor(width / 2), math.floor(height / 2))
    else
      love.graphics.setColor(0.45, 0.75, 1, 0.95)
      love.graphics.circle('fill', tearX, tearY, TEAR_RADIUS)
      love.graphics.setColor(0.85, 0.95, 1, 0.9)
      love.graphics.circle('fill', tearX - 2, tearY - 2, 2)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Breathless
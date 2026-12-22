-- Breathless: walks straight at the player. Every few seconds
-- it stops dead, its head bounces Brimstone-style, and it either coughs up a
-- plain fly or spits an aimed sweat tear. One phase: it stays intact until it dies.
--
-- Sweat tears are drawn with resources/gfx/effects/sweat_attack_enemy.png (white,
-- untinted), falling back to blue circles if the file is missing.
---@diagnostic disable: undefined-global
local Breathless = {}
Breathless.__index = Breathless

local SHEET_PATH = 'resources/gfx/monsters/breathless.png'
local SHEET_W, SHEET_H = 256, 96
local CELL = 32
local SPRITE_SCALE = 2
-- Height of the head cell's center above the body's center, in screen pixels.
-- Lower = head sits lower (2 = one sprite pixel). The neck pivot is drawn
-- (NECK_Y - CELL / 2) * SPRITE_SCALE = 28 pixels below this point.
local HEAD_OFFSET_Y = 34
-- The bouncing head pivots on its neck, this many texels down the 32x32 cell.
local NECK_Y = CELL - 2
local WALL_MARGIN = 64 + 24
-- True: side frames draw as-is moving right and are mirrored moving left.
local SIDE_ART_FACES_RIGHT = true

local FORWARD_FPS = 12
local SIDE_FPS = 12

local HEALTH = 9
local CONTACT_DAMAGE = 0.5
local CONTACT_RADIUS = 40
local CONTACT_COOLDOWN = 0.75

local CHASE_SPEED = 210    -- pixels/s; 0.60 of Matthew's 1.00 (350 px/s)
local ANIMATE_SPEED = 12   -- slower than this shows the standing frame

local ATTACK_INTERVAL = 3.2
local FLY_CHANCE = 0.5     -- otherwise it spits sweat
local FLY_LAUNCH_SPEED = 260
local SPAWN_PAUSE = 0.4

-- Head bounce: a decaying sine wave (up, down, up, down...), ending at neutral.
local HEAD_POP_DURATION = 0.45
local BOUNCE_DAMPING = 4.5
local BOUNCE_OSCILLATIONS = 5 -- half-waves; a whole number so it ends on zero
local BOUNCE_LIFT = 8         -- pixels; peaks near 5, inside the 8 px shoulder overlap
local BOUNCE_STRETCH_Y = 0.40
local BOUNCE_STRETCH_X = 0.28

local TEAR_RADIUS = 7
local TEAR_DAMAGE = 0.5
local TEAR_SPEED = 215
local TEAR_LIFETIME = 3

local ROAR_MIN, ROAR_MAX = 3.5, 6.0
local PITCH_VARIATION = 0.04
local SFX_PATHS = {
  cough = 'resources/sfx/breathless_cough.wav',
  shoot = 'resources/sfx/breathless_shoot.wav',
  roar = 'resources/sfx/breathless_roar.wav',
  death = 'resources/sfx/breathless_death.wav',
  death2 = 'resources/sfx/breathless_death_2.wav',
}
local sounds = {}
local soundsLoaded = false
local registerSfxSource

function Breathless.setSfxRegistrar(registrar)
  registerSfxSource = registrar
end

-- Loaded on the first spawn, so the registrar has been set by then.
local function loadSounds()
  if soundsLoaded or not (love and love.audio and love.filesystem) then
    return
  end
  soundsLoaded = true
  for name, path in pairs(SFX_PATHS) do
    if love.filesystem.getInfo(path) then
      local ok, source = pcall(love.audio.newSource, path, 'static')
      if ok and source then
        sounds[name] = (registerSfxSource and registerSfxSource(source)) or source
      else
        print('Could not load ' .. path .. ': ' .. tostring(source))
      end
    else
      print('Breathless sound missing: ' .. path)
    end
  end
end

local function playSound(name)
  local source = sounds[name]
  if source then
    source:stop()
    source:setPitch(1 + (love.math.random() * 2 - 1) * PITCH_VARIATION)
    source:play()
  end
end

local function nextRoarDelay()
  return ROAR_MIN + love.math.random() * (ROAR_MAX - ROAR_MIN)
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

local sheet -- loaded on first use
local headQuad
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

  -- Single head frame.
  headQuad = quad(0, 0)
  -- Forward walk, 8 frames on row Y=32.
  for index = 0, 7 do
    forwardQuads[index + 1] = quad(index * CELL, 32)
  end
  -- Side walk, 7 frames on row Y=64.
  for index = 0, 6 do
    sideQuads[index + 1] = quad(index * CELL, 64)
  end
end

local function getImage()
  if not sheet then
    sheet = love.graphics.newImage(SHEET_PATH)
    sheet:setFilter('nearest', 'nearest')
  end
  return sheet
end

-- PixelGrid's unwrapped draw, so the head's fractional squash isn't rounded away.
local pixelGridModule
local function rawDraw(...)
  if pixelGridModule == nil then
    pixelGridModule = false
    for _, name in ipairs({ 'pixelgrid', 'pixel_grid' }) do
      local ok, module = pcall(require, name)
      if ok and type(module) == 'table' then
        pixelGridModule = module
        break
      end
    end
  end
  local draw = pixelGridModule and pixelGridModule.raw and pixelGridModule.raw.draw
  return (draw or love.graphics.draw)(...)
end

-- Call once from love.load / initializeMenu so the sheet is ready.
function Breathless.load()
  buildQuads()
  getImage()
  getTearSprite()
end

-- `health` is the value the hit left it at: a hit that takes it to -15 or lower is an
-- overkill, which leaves nothing behind. Otherwise 50% to leave an Aimless (main.lua
-- spawns it from View.onEnemyKilled when `splitIntoAimless` is set).
local OVERKILL_HEALTH = -15
local AIMLESS_CHANCE = 0.5

local function playDeath(self, health)
  if not self.deathPlayed then
    self.deathPlayed = true
    self.splitIntoAimless = (health or 0) > OVERKILL_HEALTH
      and love.math.random() < AIMLESS_CHANCE
    playSound(love.math.random() < 0.5 and 'death' or 'death2')
  end
end

-- `health` is stored as `_health` and routed through here, so the death sound
-- plays the moment anything drops it to 0, even if the room removes the enemy
-- before its next update.
local instanceMeta = {
  __index = function(self, key)
    if key == 'health' then
      return rawget(self, '_health')
    end
    return Breathless[key]
  end,
  __newindex = function(self, key, value)
    if key ~= 'health' then
      rawset(self, key, value)
      return
    end
    rawset(self, '_health', value)
    if value <= 0 then
      playDeath(self, value)
    end
  end,
}

function Breathless.new(config)
  config = config or {}
  buildQuads()
  loadSounds()
  local health = config.health or HEALTH
  return setmetatable({
    kind = 'breathless',
    selfDrawn = true, -- main.lua calls enemy:draw(camera) instead of renderer:drawEnemy
    x = config.x or 1100,
    y = config.y or 600,
    width = 64,
    height = 64,
    _health = health,
    lastHealth = health,
    hitFlashTimer = 0,
    maxHealth = config.maxHealth or health,
    alive = true,
    state = 'chasing', -- chasing | spawning
    vx = 0,
    vy = 0,
    sideways = false,
    animationTime = 0,
    headPopTimer = 0,
    spawnTimer = ATTACK_INTERVAL,
    pauseTimer = 0,
    roarTimer = nextRoarDelay(),
    deathPlayed = false,
    tears = {},
    attackCooldown = 0,
    damage = config.damage or CONTACT_DAMAGE,
    contactRadius = config.contactRadius or CONTACT_RADIUS,
  }, instanceMeta)
end

-- Old room spawners may still call these; both now make a normal Breathless.
Breathless.newPanicker = Breathless.new
Breathless.newPuffer = Breathless.new

local function chase(self, player)
  local dx, dy = player.x - self.x, player.y - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance < 4 then -- on top of the player: hold still instead of jittering
    self.vx, self.vy = 0, 0
    return
  end
  self.vx = dx / distance * CHASE_SPEED
  self.vy = dy / distance * CHASE_SPEED
end

local function move(self, dt, world)
  local x, y = self.x + self.vx * dt, self.y + self.vy * dt
  self.x = math.max(WALL_MARGIN, math.min(world.width - WALL_MARGIN, x))
  self.y = math.max(WALL_MARGIN, math.min(world.height - WALL_MARGIN, y))
  -- No walk animation into a wall.
  if self.x ~= x then self.vx = 0 end
  if self.y ~= y then self.vy = 0 end
end

local function spitSweat(self, player)
  local x, y = self.x, math.max(64, self.y - HEAD_OFFSET_Y + 8)
  local angle = math.atan2(player.y - y, player.x - x)
  self.tears[#self.tears + 1] = {
    x = x,
    y = y,
    vx = math.cos(angle) * TEAR_SPEED,
    vy = math.sin(angle) * TEAR_SPEED,
    life = TEAR_LIFETIME,
  }
  playSound('shoot')
end

local function coughFly(self, player)
  local FlyClass = require('fly')
  local fly = FlyClass:new(self.x, self.y - HEAD_OFFSET_Y)
  local launchX, launchY = player.x - fly.x, player.y - fly.y
  local length = math.sqrt(launchX * launchX + launchY * launchY)
  if length > 0 then
    fly:launch(launchX / length, launchY / length, FLY_LAUNCH_SPEED)
  end
  playSound('cough')
  return fly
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
  if self.health <= 0 then
    playDeath(self, self.health)
    return nil
  end

  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  self.animationTime = self.animationTime + dt
  self.headPopTimer = math.max(0, self.headPopTimer - dt)
  self.attackCooldown = math.max(0, self.attackCooldown - dt)

  local spawned
  if self.state == 'chasing' then
    chase(self, player)

    self.roarTimer = self.roarTimer - dt
    if self.roarTimer <= 0 then
      self.roarTimer = nextRoarDelay()
      playSound('roar')
    end

    self.spawnTimer = self.spawnTimer - dt
    if self.spawnTimer <= 0 then
      self.state = 'spawning'
      self.pauseTimer = SPAWN_PAUSE
      self.vx, self.vy = 0, 0
      self.headPopTimer = HEAD_POP_DURATION
      if love.math.random() < FLY_CHANCE then
        spawned = { coughFly(self, player) }
      else
        spitSweat(self, player)
      end
    end
  else -- spawning: stand still
    self.pauseTimer = self.pauseTimer - dt
    if self.pauseTimer <= 0 then
      self.state = 'chasing'
      self.spawnTimer = ATTACK_INTERVAL
    end
  end
  move(self, dt, world)

  -- Pick side or forward walk, with a margin so diagonals don't flicker.
  local ax, ay = math.abs(self.vx), math.abs(self.vy)
  if ax > ay * 1.15 then
    self.sideways = true
  elseif ay > ax * 1.15 then
    self.sideways = false
  end

  local dx, dy = player.x - self.x, player.y - self.y
  if self.attackCooldown <= 0 and dx * dx + dy * dy <= self.contactRadius ^ 2 then
    player:takeDamage(self.damage)
    self.attackCooldown = CONTACT_COOLDOWN
  end

  updateTears(self, dt, player, world)

  return spawned
end

local function isMoving(self)
  return self.vx * self.vx + self.vy * self.vy > ANIMATE_SPEED * ANIMATE_SPEED
end

function Breathless:getBodyQuad()
  if not isMoving(self) then
    return forwardQuads[1], SPRITE_SCALE
  end
  if self.sideways then
    local index = math.floor(self.animationTime * SIDE_FPS) % #sideQuads + 1
    local mirrored = (self.vx > 0) ~= SIDE_ART_FACES_RIGHT
    return sideQuads[index], mirrored and -SPRITE_SCALE or SPRITE_SCALE
  end
  local index = math.floor(self.animationTime * FORWARD_FPS) % #forwardQuads + 1
  return forwardQuads[index], SPRITE_SCALE
end

-- Current bounce: positive = up and stretched, negative = down and squashed.
function Breathless:getHeadBounce()
  if self.headPopTimer <= 0 then
    return 0
  end
  local p = 1 - self.headPopTimer / HEAD_POP_DURATION
  return math.exp(-BOUNCE_DAMPING * p) * math.sin(p * math.pi * BOUNCE_OSCILLATIONS)
end

function Breathless:draw(camera)
  if not self.alive then
    return
  end
  camera = camera or { x = 0, y = 0 }
  local image = getImage()

  love.graphics.setColor(1, 1, 1, 1)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end
  local bodyQuad, scaleX = self:getBodyQuad()
  local bodyX = math.floor(self.x - camera.x)
  local bodyY = math.floor(self.y - camera.y)
  love.graphics.draw(image, bodyQuad, bodyX, bodyY, 0, scaleX, SPRITE_SCALE, CELL / 2, CELL / 2)

  -- Positioned from the body's snapped position, so it never jitters against it.
  local bounce = self:getHeadBounce()
  local neckY = bodyY - HEAD_OFFSET_Y + (NECK_Y - CELL / 2) * SPRITE_SCALE
  rawDraw(
    image, headQuad, bodyX, math.floor(neckY - BOUNCE_LIFT * bounce + 0.5), 0,
    scaleX * (1 - BOUNCE_STRETCH_X * bounce),
    SPRITE_SCALE * (1 + BOUNCE_STRETCH_Y * bounce),
    CELL / 2, NECK_Y
  )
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
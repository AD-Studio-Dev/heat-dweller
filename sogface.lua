-- Sogface: a floating boss that bounces diagonally around the room, then puffs
-- its cheeks and spits a burst of water.
--
-- Sprite sheet: resources/gfx/bosses/sogface.png, a horizontal strip
-- of six equal frames (frameW = width / 6, frameH = height), nearest filtering:
--   1 idle squished (wide grin)      2 idle stretched (tall grin)
--   3 puffed-cheek wind-up           4 small "O" transition
--   5 wide-open "O" spit             6 post-spit exhausted hold
--
-- Variant: 25% of spawns are the Sewer Champion (resources/gfx/bosses/sogface_sewer.png,
-- same six-frame layout): +25% max HP, murky olive tears, and one guaranteed bonus
-- pickup on defeat (main.lua reads `bonusPickup`).
--
-- Soggies: every other spit ejects 2 Soggy minions from its mouth (at most
-- MAX_SOGGIES alive). resources/gfx/monsters/soggy.png is a 2-frame horizontal
-- strip; they float toward Matthew over obstacles, can be shot, and all pop when
-- Sogface dies. main.lua adds them to the shot / foam targets (getSoggyTargets).
--
-- Shots (and the Sewer Champion's, tinted olive) are drawn with
-- resources/gfx/effects/sweat_attack_enemy.png, falling back to water blobs.
--
-- Sound effects (resources/sfx/, loaded once when this module is first required):
--   sogface_inhale.wav / sogface_inhale_2.wav  cheek-puff telegraph (frames 3-4)
--   sogface_spit.wav / sogface_spit_2.wav      the spit burst (frames 5-6)
--
-- Everything lives in this module (state, projectiles, puddles, drawing) so
-- main.lua only needs one reference (View.sogface) and no new top-level locals.
---@diagnostic disable: undefined-global
local PixelGrid = require('pixelgrid')
local Sogface = {}
Sogface.__index = Sogface

Sogface.SHEET_PATHS = {
  normal = 'resources/gfx/bosses/sogface.png',
  sewer = 'resources/gfx/bosses/sogface_sewer.png',
}
Sogface.SHEET_PATH = Sogface.SHEET_PATHS.normal
Sogface.VARIANT_NORMAL, Sogface.VARIANT_SEWER = 'normal', 'sewer'

local FRAME_COUNT = 6
local FRAME_IDLE_WIDE, FRAME_IDLE_TALL = 1, 2
local FRAME_WINDUP, FRAME_POP, FRAME_SPIT, FRAME_EXHAUSTED = 3, 4, 5, 6

-- Tuning ---------------------------------------------------------------------
local DRAW_SCALE = 3              -- 64 px frame -> 192 px on screen
local RADIUS = 68                 -- body hitbox (circle)
local BASE_HEALTH = 115           -- Basement (Sewer Champion: 144)
local FLOOR_TWO_HEALTH = 145      -- Living Room (Sewer Champion: 181)
local WALL_INSET = 64             -- one tile of wall frame around the room
local WALL_REACH = 0.75           -- fraction of RADIUS allowed to touch the wall

local SPEED_X, SPEED_Y = 140, 110 -- steady diagonal drift (px / s)
local SLOW_FACTOR = 0.25          -- drift speed during wind-up / spit / exhaustion

local IDLE_MIN, IDLE_MAX = 1.8, 2.5
local WINDUP_TIME = 1.2
local POP_TIME = 0.08
local SPIT_TIME = 0.25
local EXHAUST_TIME = 1.1
local EXHAUST_RAMP = 0.4          -- last part of the hold eases speed back up

local WATER_COLOR = { 0.31, 0.765, 0.969 }   -- #4FC3F7
local WATER_DARK = { 0.12, 0.5, 0.8 }
local WATER_SHINE = { 0.85, 0.96, 1 }
-- Sewer Champion: murky olive tears, with a darker rim and a dull highlight.
local SEWER_COLOR = { 0.48, 0.55, 0.41 }
local SEWER_DARK = { 0.29, 0.33, 0.25 }
local SEWER_SHINE = { 0.78, 0.84, 0.7 }
local SEWER_CHANCE = 0.25             -- chance a spawned Sogface is the Sewer Champion
local SEWER_HEALTH_MULTIPLIER = 1.25  -- +25% max HP
local RING_COUNT, RING_SPEED = 8, 250
local FAN_COUNT, FAN_SPREAD, FAN_SPEED = 5, 0.24, 300
local PROJECTILE_RADIUS = 11
local PROJECTILE_LIFE = 3.4
local PROJECTILE_DAMAGE = 10      -- half a heart (20 HP per heart)
local CONTACT_DAMAGE = 10
local CONTACT_COOLDOWN = 1.0
local MAX_PUDDLES = 36
local PUDDLE_LIFE = 4.0

local IDLE_FREQ = 2.6              -- idle squash / stretch speed (rad / s)
local IDLE_AMPLITUDE = 0.045       -- idle scaleX / scaleY swing
local IDLE_BOB = 2                 -- idle vertical float, in px
-- Wall-bounce jelly: a damped spring on the scale offsets. Stiffness sets how fast it
-- wobbles, damping how quickly it settles (lower damping = more wobbles).
local IMPACT_AMOUNT = 0.34
local IMPACT_STIFFNESS = 260
local IMPACT_DAMPING = 9
local IMPACT_LIMIT = 0.5
local HIT_FLASH_TIME = 0.12

-- Hit knockback: each hit adds a small push away from the shot that decays back to
-- the normal cruise drift (vx / vy keep their speed, so he is never pinned).
local HIT_PUSH = 65               -- px / s added per hit
local HIT_PUSH_MAX = 120          -- cap when several shots land at once
local HIT_PUSH_DECAY = math.log(20) / 0.35 -- 95% of the push gone after 0.35 s
local HIT_SQUASH = 0.08           -- impactX / impactY jolt per hit

-- Soggy minions (resources/gfx/monsters/soggy.png) -------------------------------
local SOGGY_PATH = 'resources/gfx/monsters/soggy.png'
local SOGGY_FRAMES = 2
local SOGGY_SCALE = 2
local SOGGY_PER_SPIT = 2
local MAX_SOGGIES = 4
local SOGGY_HEALTH = 14
local SOGGY_RADIUS = 20
local SOGGY_SPEED = 85            -- chase speed toward Matthew
local SOGGY_STEER = 2.2           -- how fast the burst turns into the chase (1 / s)
local SOGGY_BURST = 230           -- ejection speed out of the mouth
local SOGGY_DAMAGE = 10           -- half a heart
local SOGGY_CONTACT_COOLDOWN = 0.9
local SOGGY_KNOCKBACK = 110
local SOGGY_FLASH_TIME = 0.11
local SOGGY_TWEEN_RATE = math.pi / 0.65 -- frame 1 / frame 2 swap every 0.65 s
local SOGGY_SQUASH = 0.06
local SOGGY_BOB = 2.5
local SEWER_TINT = { 0.72, 0.85, 0.62, 1 } -- Sewer Champion's soggies and shots

-- Enemy sweat sprite for Sogface's shots.
local SHOT_SPRITE_PATH = 'resources/gfx/effects/sweat_attack_enemy.png'

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

-- Sound effects ----------------------------------------------------------------

-- Static sources, loaded once at module startup. A missing file only means no sound.
local function loadSfx(path)
  if not (love and love.audio and love.filesystem) then
    return nil
  end
  if not love.filesystem.getInfo(path) then
    print('Sogface sound effect missing: ' .. path)
    return nil
  end
  local ok, source = pcall(love.audio.newSource, path, 'static')
  if not ok or not source then
    print('Sogface sound effect could not be loaded: ' .. path .. ': ' .. tostring(source))
    return nil
  end
  return source
end

local function loadSfxGroup(paths)
  local group = {}
  for _, path in ipairs(paths) do
    group[#group + 1] = loadSfx(path)
  end
  return group
end

Sogface.sfx = {
  inhale = loadSfxGroup({
    'resources/sfx/sogface_inhale.wav',
    'resources/sfx/sogface_inhale_2.wav',
  }),
  spit = loadSfxGroup({
    'resources/sfx/sogface_spit.wav',
    'resources/sfx/sogface_spit_2.wav',
  }),
}

-- Every loaded source, so main.lua can register them with the SFX volume setting.
function Sogface.getSfxSources()
  local sources = {}
  for _, group in pairs(Sogface.sfx) do
    for _, source in ipairs(group) do
      sources[#sources + 1] = source
    end
  end
  return sources
end

-- Plays a random clip from the group at a subtle random pitch (0.95 - 1.05).
-- stop() rewinds the source, so a repeat always starts from the beginning.
local function playRandomSfx(group)
  if #group == 0 then
    return
  end
  local source = group[math.random(1, #group)]
  source:stop()
  source:setPitch(0.95 + math.random() * 0.1)
  source:play()
end

-- Assets ---------------------------------------------------------------------

-- Loads (once) and returns the sprite sheet for a variant:
-- { image, frameW, frameH, quads }. A missing Sewer Champion sheet falls back to the
-- normal sheet, so the variant stays playable. Returns nil if no sheet loads at all.
function Sogface.loadAssets(variant)
  if not Sogface.SHEET_PATHS[variant] then
    variant = Sogface.VARIANT_NORMAL
  end
  Sogface.sheets = Sogface.sheets or {}
  local cached = Sogface.sheets[variant]
  if cached ~= nil then
    return cached or nil
  end
  Sogface.sheets[variant] = false -- remember a failed load so we do not retry every spawn

  local path = Sogface.SHEET_PATHS[variant]
  if not love.filesystem.getInfo(path) then
    print('Sogface sprite sheet missing: ' .. path)
    if variant ~= Sogface.VARIANT_NORMAL then
      Sogface.sheets[variant] = Sogface.loadAssets(Sogface.VARIANT_NORMAL) or false
    end
    return Sogface.sheets[variant] or nil
  end
  local ok, image = pcall(love.graphics.newImage, path)
  if not ok or not image then
    print('Sogface sprite sheet could not be loaded: ' .. tostring(image))
    if variant ~= Sogface.VARIANT_NORMAL then
      Sogface.sheets[variant] = Sogface.loadAssets(Sogface.VARIANT_NORMAL) or false
    end
    return Sogface.sheets[variant] or nil
  end
  image:setFilter('nearest', 'nearest')
  local imageWidth, imageHeight = image:getWidth(), image:getHeight()
  local sheet = {
    path = path,
    image = image,
    frameW = imageWidth / FRAME_COUNT,
    frameH = imageHeight,
    quads = {},
  }
  for index = 1, FRAME_COUNT do
    sheet.quads[index] = love.graphics.newQuad(
      (index - 1) * sheet.frameW, 0, sheet.frameW, sheet.frameH,
      imageWidth, imageHeight
    )
  end
  Sogface.sheets[variant] = sheet
  if variant == Sogface.VARIANT_NORMAL then -- keep the old single-sheet fields
    Sogface.image, Sogface.frameW, Sogface.frameH, Sogface.quads = image, sheet.frameW, sheet.frameH, sheet.quads
  end
  return sheet
end

-- Frame 1 as a standalone image, for the boss HP bar and the boss intro card.
function Sogface.getPortrait(variant)
  if not Sogface.SHEET_PATHS[variant] then
    variant = Sogface.VARIANT_NORMAL
  end
  Sogface.portraits = Sogface.portraits or {}
  if Sogface.portraits[variant] ~= nil then
    return Sogface.portraits[variant] or nil
  end
  Sogface.portraits[variant] = false
  local sheet = Sogface.loadAssets(variant)
  if not sheet then
    return nil
  end
  local ok, portrait = pcall(function()
    local source = love.image.newImageData(sheet.path)
    local frameW, frameH = math.floor(sheet.frameW), math.floor(sheet.frameH)
    local cropped = love.image.newImageData(frameW, frameH)
    cropped:paste(source, 0, 0, 0, 0, frameW, frameH)
    local image = love.graphics.newImage(cropped)
    image:setFilter('nearest', 'nearest')
    return image
  end)
  if ok then
    Sogface.portraits[variant] = portrait
    return portrait
  end
  return nil
end

-- Loads an optional image once (nearest filter); nil if missing or broken.
local optionalImages = {}
local function loadOptionalImage(path)
  if optionalImages[path] == nil then
    optionalImages[path] = false
    if love.filesystem.getInfo(path) then
      local ok, image = pcall(love.graphics.newImage, path)
      if ok and image then
        image:setFilter('nearest', 'nearest')
        optionalImages[path] = image
      else
        print('Sogface asset could not be loaded: ' .. path)
      end
    else
      print('Sogface asset missing: ' .. path)
    end
  end
  return optionalImages[path] or nil
end

-- soggy.png as { image, frameW, frameH, quads }, or nil (drawn as blobs instead).
function Sogface.loadSoggySheet()
  if Sogface.soggySheet ~= nil then
    return Sogface.soggySheet or nil
  end
  Sogface.soggySheet = false
  local image = loadOptionalImage(SOGGY_PATH)
  if image then
    local width, height = image:getDimensions()
    local sheet = { image = image, frameW = width / SOGGY_FRAMES, frameH = height, quads = {} }
    for index = 1, SOGGY_FRAMES do
      sheet.quads[index] = love.graphics.newQuad(
        (index - 1) * sheet.frameW, 0, sheet.frameW, sheet.frameH, width, height)
    end
    Sogface.soggySheet = sheet
  end
  return Sogface.soggySheet or nil
end

-- Construction ---------------------------------------------------------------

local function randomIdleTime()
  return IDLE_MIN + math.random() * (IDLE_MAX - IDLE_MIN)
end

-- `options.variant` ('normal' or 'sewer') forces a variant (debugging, tests);
-- otherwise there is a 25% chance of the Sewer Champion.
function Sogface.new(world, options)
  local variant = options and options.variant
  if not Sogface.SHEET_PATHS[variant] then
    variant = math.random() < SEWER_CHANCE and Sogface.VARIANT_SEWER or Sogface.VARIANT_NORMAL
  end
  local sewer = variant == Sogface.VARIANT_SEWER
  Sogface.loadAssets(variant)
  Sogface.loadSoggySheet()
  loadOptionalImage(SHOT_SPRITE_PATH)
  local health = BASE_HEALTH
  if (world.floorIndex or 1) >= 2 then
    health = FLOOR_TWO_HEALTH
  end
  if sewer then
    health = math.floor(health * SEWER_HEALTH_MULTIPLIER + 0.5)
  end
  local directionX = math.random(0, 1) == 0 and -1 or 1
  local directionY = math.random(0, 1) == 0 and -1 or 1

  return setmetatable({
    kind = 'sogface',
    variant = variant,
    sewerChampion = sewer,
    bonusPickup = sewer, -- main.lua drops one guaranteed heart / coin / key on defeat
    world = world,
    x = world.width / 2,
    y = world.height / 2,
    width = RADIUS * 2,
    height = RADIUS * 2,
    radius = RADIUS,
    health = health,
    maxHealth = health,
    alive = true,
    ignoresObstacles = true, -- it floats over box blocks and furniture
    vx = SPEED_X * directionX,
    vy = SPEED_Y * directionY,
    state = 'idle',
    stateDuration = 0,
    stateTimer = randomIdleTime(),
    animationTime = 0,
    attackCount = 0,
    contactCooldown = 0,
    hitFlashTimer = 0,
    impactX = 0,
    impactY = 0,
    impactVX = 0,
    impactVY = 0,
    bobY = 0,
    sx = 1,
    sy = 1,
    pushVX = 0,
    pushVY = 0,
    projectiles = {},
    puddles = {},
    soggies = {},
    soggyPops = {},
  }, Sogface)
end

-- Combat interface (same shape as the other bosses) --------------------------

function Sogface:isInvulnerable()
  return not self.alive
end

-- Unit direction a hit pushes something at (x, y): along the shot's flight when the
-- caller passes the projectile (a table with vx / vy), away from a point when it
-- passes coordinates, otherwise away from where Matthew was last seen.
local function hitDirection(x, y, source, sourceY, fallbackX, fallbackY)
  local dx, dy
  if type(source) == 'table' then
    if source.vx and source.vy and (source.vx ~= 0 or source.vy ~= 0) then
      dx, dy = source.vx, source.vy
    elseif source.x and source.y then
      dx, dy = x - source.x, y - source.y
    end
  elseif type(source) == 'number' and type(sourceY) == 'number' then
    dx, dy = x - source, y - sourceY
  end
  if not dx and fallbackX then
    dx, dy = x - fallbackX, y - fallbackY
  end
  local length = dx and math.sqrt(dx * dx + dy * dy) or 0
  if length < 0.001 then
    return 0, 0
  end
  return dx / length, dy / length
end

-- A subtle shove plus a squash along the hit axis. Melee / knockback items can call
-- this directly with their own strength (px / s).
function Sogface:applyKnockback(dirX, dirY, strength)
  if not self.alive or (dirX == 0 and dirY == 0) then
    return
  end
  strength = strength or HIT_PUSH
  self.pushVX = self.pushVX + dirX * strength
  self.pushVY = self.pushVY + dirY * strength
  local speed = math.sqrt(self.pushVX * self.pushVX + self.pushVY * self.pushVY)
  if speed > HIT_PUSH_MAX then
    self.pushVX, self.pushVY = self.pushVX / speed * HIT_PUSH_MAX, self.pushVY / speed * HIT_PUSH_MAX
  end
  -- Squashed along the push: hit from the side -> narrower, from above -> shorter.
  local alongX, alongY = math.abs(dirX), math.abs(dirY)
  self.impactX = self.impactX - HIT_SQUASH * alongX + HIT_SQUASH * 0.6 * alongY
  self.impactY = self.impactY - HIT_SQUASH * alongY + HIT_SQUASH * 0.6 * alongX
end

-- Returns true when this hit kills it. `source` (optional) is the projectile, or
-- sourceX / sourceY a point the hit came from; used for the knockback direction.
function Sogface:takeDamage(amount, source, sourceY)
  if not self.alive then
    return false
  end
  self.hitFlashTimer = HIT_FLASH_TIME
  self.health = math.max(0, self.health - (amount or 0))
  if self.health <= 0 then
    self.alive = false
    self.projectiles = {}
    self.pushVX, self.pushVY = 0, 0
    self:popAllSoggies()
    return true
  end
  local dirX, dirY = hitDirection(self.x, self.y, source, sourceY, self.lastPlayerX, self.lastPlayerY)
  self:applyKnockback(dirX, dirY, HIT_PUSH)
  return false
end

-- Soggies ----------------------------------------------------------------------

local Soggy = {}
Soggy.__index = Soggy

function Soggy:isInvulnerable()
  return not self.alive
end

-- Returns true when this hit kills it (it pops).
function Soggy:takeDamage(amount, source, sourceY)
  if not self.alive then
    return false
  end
  self.health = math.max(0, self.health - (amount or 0))
  self.hitFlashTimer = SOGGY_FLASH_TIME
  local owner = self.owner
  local dirX, dirY = hitDirection(self.x, self.y, source, sourceY,
    owner and owner.lastPlayerX, owner and owner.lastPlayerY)
  self.vx = self.vx + dirX * SOGGY_KNOCKBACK
  self.vy = self.vy + dirY * SOGGY_KNOCKBACK
  if self.health <= 0 then
    self.alive = false
    if owner then
      owner:addSoggyPop(self)
    end
    return true
  end
  return false
end

function Sogface:addSoggyPop(soggy)
  self.soggyPops[#self.soggyPops + 1] = { x = soggy.x, y = soggy.y, timer = 0.3, duration = 0.3 }
end

function Sogface:popAllSoggies()
  for _, soggy in ipairs(self.soggies) do
    if soggy.alive then
      soggy.alive = false
      self:addSoggyPop(soggy)
    end
  end
  self.soggies = {}
end

function Sogface:countSoggies()
  local count = 0
  for _, soggy in ipairs(self.soggies) do
    if soggy.alive then
      count = count + 1
    end
  end
  return count
end

-- Living Soggies, for main.lua's shot and foam targets. Same tables every call.
function Sogface:getSoggyTargets()
  local targets = {}
  for _, soggy in ipairs(self.soggies) do
    if soggy.alive then
      targets[#targets + 1] = soggy
    end
  end
  return targets
end

-- Spits up to SOGGY_PER_SPIT Soggies out of the mouth, fanned away from Matthew's
-- side so they burst out and then curl back toward him.
function Sogface:spawnSoggies(player, mouthY)
  local room = MAX_SOGGIES - self:countSoggies()
  local count = math.min(SOGGY_PER_SPIT, room)
  if count <= 0 then
    return
  end
  local aim = player and atan2(player.y - mouthY, player.x - self.x) or math.pi / 2
  for index = 1, count do
    local angle = aim + (index - (count + 1) / 2) * 1.3 + (math.random() - 0.5) * 0.3
    self.soggies[#self.soggies + 1] = setmetatable({
      kind = 'soggy',
      owner = self,
      x = self.x + math.cos(angle) * self.radius * 0.4,
      y = mouthY + math.sin(angle) * self.radius * 0.2,
      vx = math.cos(angle) * SOGGY_BURST,
      vy = math.sin(angle) * SOGGY_BURST,
      radius = SOGGY_RADIUS,
      width = SOGGY_RADIUS * 2,
      height = SOGGY_RADIUS * 2,
      health = SOGGY_HEALTH,
      maxHealth = SOGGY_HEALTH,
      alive = true,
      ignoresObstacles = true, -- floats over box blocks and furniture
      contactCooldown = 0.4,
      hitFlashTimer = 0,
      phase = math.random() * math.pi * 2,
      animationTime = 0,
    }, Soggy)
  end
end

function Sogface:updateSoggies(dt, player)
  for index = #self.soggyPops, 1, -1 do
    local pop = self.soggyPops[index]
    pop.timer = pop.timer - dt
    if pop.timer <= 0 then
      table.remove(self.soggyPops, index)
    end
  end

  local world = self.world
  local reach = WALL_INSET + SOGGY_RADIUS
  local steer = math.min(1, dt * SOGGY_STEER)
  local playerRadius = player and math.max(player.width or 32, player.height or 32) / 2 or 0
  for index = #self.soggies, 1, -1 do
    local soggy = self.soggies[index]
    if not soggy.alive then
      table.remove(self.soggies, index)
    else
      soggy.animationTime = soggy.animationTime + dt
      soggy.hitFlashTimer = math.max(0, soggy.hitFlashTimer - dt)
      soggy.contactCooldown = math.max(0, soggy.contactCooldown - dt)

      -- Ease from the current velocity (burst / knockback) into a float toward Matthew.
      local desiredX, desiredY = 0, 0
      if player then
        local dx, dy = player.x - soggy.x, player.y - soggy.y
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance > 1 then
          desiredX, desiredY = dx / distance * SOGGY_SPEED, dy / distance * SOGGY_SPEED
        end
      end
      soggy.vx = soggy.vx + (desiredX - soggy.vx) * steer
      soggy.vy = soggy.vy + (desiredY - soggy.vy) * steer

      -- Keep a little apart from each other so they don't merge into one blob.
      for _, other in ipairs(self.soggies) do
        if other ~= soggy and other.alive then
          local dx, dy = soggy.x - other.x, soggy.y - other.y
          local distanceSquared = dx * dx + dy * dy
          local minimum = SOGGY_RADIUS * 1.8
          if distanceSquared > 0.01 and distanceSquared < minimum * minimum then
            local distance = math.sqrt(distanceSquared)
            local push = (minimum - distance) * 4
            soggy.vx = soggy.vx + dx / distance * push * dt * 10
            soggy.vy = soggy.vy + dy / distance * push * dt * 10
          end
        end
      end

      soggy.x = math.max(reach, math.min(world.width - reach, soggy.x + soggy.vx * dt))
      soggy.y = math.max(reach, math.min(world.height - reach, soggy.y + soggy.vy * dt))

      if player and soggy.contactCooldown <= 0 then
        local dx, dy = player.x - soggy.x, player.y - soggy.y
        local contact = SOGGY_RADIUS + playerRadius * 0.8
        if dx * dx + dy * dy <= contact * contact then
          player:takeDamage(SOGGY_DAMAGE)
          soggy.contactCooldown = SOGGY_CONTACT_COOLDOWN
        end
      end
    end
  end
end

-- State machine --------------------------------------------------------------

-- Water / olive-green colours for tears and puddles.
function Sogface:getPalette()
  if self.variant == Sogface.VARIANT_SEWER then
    return SEWER_COLOR, SEWER_DARK, SEWER_SHINE
  end
  return WATER_COLOR, WATER_DARK, WATER_SHINE
end

function Sogface:setState(state, duration)
  self.state = state
  self.stateDuration = duration
  self.stateTimer = duration
  if state == 'windup' then
    playRandomSfx(Sogface.sfx.inhale) -- cheek-puff telegraph (frames 3-4)
  elseif state == 'spit' then
    playRandomSfx(Sogface.sfx.spit) -- the burst (frames 5-6)
    -- Recoil pop: snap narrow and tall, then ease back to normal.
    self.sx, self.sy = 0.91, 1.11
    if self.onScreenShake then
      self.onScreenShake(5, 'sogface_spit')
    end
  end
end

function Sogface:fire(player)
  self.attackCount = self.attackCount + 1
  local mouthY = self.y + self.radius * 0.3
  local angles, speed = {}, RING_SPEED

  if self.attackCount % 2 == 1 then
    -- 8-way ring; every other ring is rotated half a step so gaps move around.
    local offset = (math.floor(self.attackCount / 2) % 2) * (math.pi / RING_COUNT)
    for index = 0, RING_COUNT - 1 do
      angles[#angles + 1] = offset + index * (math.pi * 2 / RING_COUNT)
    end
  else
    -- Aimed fan toward the player.
    local aim = atan2(player.y - mouthY, player.x - self.x)
    local middle = (FAN_COUNT + 1) / 2
    for index = 1, FAN_COUNT do
      angles[#angles + 1] = aim + (index - middle) * FAN_SPREAD
    end
    speed = FAN_SPEED
  end

  -- Every other spit also coughs up Soggies (capped at MAX_SOGGIES alive).
  if self.attackCount % 2 == 0 then
    self:spawnSoggies(player, mouthY)
  end

  for _, angle in ipairs(angles) do
    self.projectiles[#self.projectiles + 1] = {
      x = self.x + math.cos(angle) * self.radius * 0.5,
      y = mouthY + math.sin(angle) * self.radius * 0.3,
      vx = math.cos(angle) * speed,
      vy = math.sin(angle) * speed,
      angle = angle,
      radius = PROJECTILE_RADIUS,
      life = PROJECTILE_LIFE,
      age = 0,
    }
  end
end

-- Projectiles and puddles ----------------------------------------------------

function Sogface:addPuddle(x, y)
  local puddles = self.puddles
  puddles[#puddles + 1] = {
    x = x, y = y,
    radius = 14 + math.random() * 8,
    life = PUDDLE_LIFE,
  }
  while #puddles > MAX_PUDDLES do
    table.remove(puddles, 1)
  end
end

local function pointInSolid(x, y, margin, solids)
  for _, rect in ipairs(solids or {}) do
    if x > rect.x - margin and x < rect.x + rect.width + margin
        and y > rect.y - margin and y < rect.y + rect.height + margin then
      return true
    end
  end
  return false
end

function Sogface:updateProjectiles(dt, player, solids)
  for index = #self.puddles, 1, -1 do
    local puddle = self.puddles[index]
    puddle.life = puddle.life - dt
    if puddle.life <= 0 then
      table.remove(self.puddles, index)
    end
  end

  if not player then
    return
  end
  local world = self.world
  local playerRadius = math.max(player.width or 32, player.height or 32) / 2 * 0.75
  local edge = WALL_INSET + 4
  for index = #self.projectiles, 1, -1 do
    local projectile = self.projectiles[index]
    projectile.x = projectile.x + projectile.vx * dt
    projectile.y = projectile.y + projectile.vy * dt
    projectile.life = projectile.life - dt
    projectile.age = projectile.age + dt

    local finished = projectile.life <= 0
    local offsetX, offsetY = player.x - projectile.x, player.y - projectile.y
    local hitRange = playerRadius + projectile.radius
    if offsetX * offsetX + offsetY * offsetY <= hitRange * hitRange then
      player:takeDamage(PROJECTILE_DAMAGE)
      finished = true
    elseif projectile.x < edge or projectile.x > world.width - edge
        or projectile.y < edge or projectile.y > world.height - edge
        or pointInSolid(projectile.x, projectile.y, projectile.radius * 0.5, solids) then
      finished = true
    end

    if finished then
      self:addPuddle(projectile.x, projectile.y)
      table.remove(self.projectiles, index)
    end
  end
end

-- Update ---------------------------------------------------------------------

function Sogface:update(dt, player, solids)
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  self:updateProjectiles(dt, player, solids)
  if not self.alive then
    if #self.soggies > 0 then
      self:popAllSoggies() -- killed some other way: the minions go with him
    end
    self:updateSoggies(dt, nil)
    return
  end
  if player then
    self.lastPlayerX, self.lastPlayerY = player.x, player.y
  end
  self:updateSoggies(dt, player)

  self.animationTime = self.animationTime + dt
  self.contactCooldown = math.max(0, self.contactCooldown - dt)
  self.stateTimer = self.stateTimer - dt

  local moveFactor = 1
  local state = self.state
  if state == 'idle' then
    if self.stateTimer <= 0 then
      self:setState('windup', WINDUP_TIME)
    end
  elseif state == 'windup' then
    moveFactor = SLOW_FACTOR
    if self.stateTimer <= 0 then
      self:setState('pop', POP_TIME)
    end
  elseif state == 'pop' then
    moveFactor = SLOW_FACTOR
    if self.stateTimer <= 0 then
      self:setState('spit', SPIT_TIME)
      self:fire(player)
    end
  elseif state == 'spit' then
    moveFactor = SLOW_FACTOR
    if self.stateTimer <= 0 then
      self:setState('exhausted', EXHAUST_TIME)
    end
  elseif state == 'exhausted' then
    local ramp = 1 - math.max(0, math.min(1, self.stateTimer / EXHAUST_RAMP))
    moveFactor = SLOW_FACTOR + (1 - SLOW_FACTOR) * ramp * ramp
    if self.stateTimer <= 0 then
      self:setState('idle', randomIdleTime())
    end
  end

  -- Diagonal drift; bounce off the room's walls.
  local world = self.world
  local reach = WALL_INSET + self.radius * WALL_REACH
  local minX, maxX = reach, world.width - reach
  local minY, maxY = reach, world.height - reach
  -- Hit knockback rides on top of the cruise drift and decays smoothly.
  local pushDecay = math.exp(-HIT_PUSH_DECAY * dt)
  self.pushVX, self.pushVY = (self.pushVX or 0) * pushDecay, (self.pushVY or 0) * pushDecay
  self.x = self.x + (self.vx * moveFactor + self.pushVX) * dt
  self.y = self.y + (self.vy * moveFactor + self.pushVY) * dt

  local hitX, hitY = false, false
  if self.x < minX then
    self.x, self.vx, hitX = minX, math.abs(self.vx), true
    self.pushVX = math.max(0, self.pushVX) -- a shove never pins him to a wall
  elseif self.x > maxX then
    self.x, self.vx, hitX = maxX, -math.abs(self.vx), true
    self.pushVX = math.min(0, self.pushVX)
  end
  if self.y < minY then
    self.y, self.vy, hitY = minY, math.abs(self.vy), true
    self.pushVY = math.max(0, self.pushVY)
  elseif self.y > maxY then
    self.y, self.vy, hitY = maxY, -math.abs(self.vy), true
    self.pushVY = math.min(0, self.pushVY)
  end
  if hitX then -- squashed against a side wall: narrower, taller
    self.impactX = self.impactX - IMPACT_AMOUNT
    self.impactY = self.impactY + IMPACT_AMOUNT * 0.9
  end
  if hitY then -- squashed against floor / ceiling wall: wider, shorter
    self.impactY = self.impactY - IMPACT_AMOUNT
    self.impactX = self.impactX + IMPACT_AMOUNT * 0.9
  end
  -- Damped spring back to rest (semi-implicit Euler, sub-stepped for stability).
  local steps = math.max(1, math.ceil(dt / (1 / 120)))
  local step = dt / steps
  for _ = 1, steps do
    self.impactVX = self.impactVX
      + (-IMPACT_STIFFNESS * self.impactX - IMPACT_DAMPING * self.impactVX) * step
    self.impactVY = self.impactVY
      + (-IMPACT_STIFFNESS * self.impactY - IMPACT_DAMPING * self.impactVY) * step
    self.impactX = self.impactX + self.impactVX * step
    self.impactY = self.impactY + self.impactVY * step
  end
  self.impactX = math.max(-IMPACT_LIMIT, math.min(IMPACT_LIMIT, self.impactX))
  self.impactY = math.max(-IMPACT_LIMIT, math.min(IMPACT_LIMIT, self.impactY))

  -- Ease the displayed scale toward the pose's target.
  local targetX, targetY = self:getTargetScale()
  local ease = math.min(1, dt * (self.state == 'spit' and 12 or 18))
  self.sx = self.sx + (targetX - self.sx) * ease
  self.sy = self.sy + (targetY - self.sy) * ease
  -- Squished = sitting low, stretched = floating high, so the bob rides the same wave.
  local bobTarget = 0
  if self.state == 'idle' then
    bobTarget = math.sin(self.animationTime * IDLE_FREQ) * IDLE_BOB
  end
  self.bobY = self.bobY + (bobTarget - self.bobY) * ease

  -- Touching the body hurts.
  if player and self.contactCooldown <= 0 then
    local offsetX, offsetY = player.x - self.x, player.y - self.y
    local playerRadius = math.max(player.width or 32, player.height or 32) / 2
    local contact = self.radius * 0.9 + playerRadius * 0.8
    if offsetX * offsetX + offsetY * offsetY <= contact * contact then
      player:takeDamage(CONTACT_DAMAGE)
      self.contactCooldown = CONTACT_COOLDOWN
    end
  end
end

-- Pose ------------------------------------------------------------------------

-- Idle tween: scaleX = 1 + s*0.055, scaleY = 1 - s*0.055 with s = sin(t*2.6).
-- s >= 0 is squished wide (frame 1), s < 0 is stretched tall (frame 2).
function Sogface:getIdleScale()
  local wave = math.sin(self.animationTime * IDLE_FREQ)
  return 1 + wave * IDLE_AMPLITUDE, 1 - wave * IDLE_AMPLITUDE
end

function Sogface:getTargetScale()
  local state = self.state
  if state == 'idle' then
    return self:getIdleScale()
  elseif state == 'windup' then
    local progress = math.max(0, math.min(1,
      1 - math.max(0, self.stateTimer) / self.stateDuration))
    local eased = progress < 0.5 and 4 * progress * progress * progress
      or 1 - ((-2 * progress + 2) ^ 3) / 2
    return 1 + 0.09 * eased, 1 + 0.07 * eased
  elseif state == 'pop' then
    return 1.14, 1.12
  elseif state == 'exhausted' then
    return 1.05, 0.93 -- slumped
  end
  return 1, 1
end

-- 1-based index into the six-frame strip.
function Sogface:getFrameIndex()
  if not self.alive then
    return FRAME_EXHAUSTED
  end
  local state = self.state
  if state == 'windup' then
    return FRAME_WINDUP
  elseif state == 'pop' then
    return FRAME_POP
  elseif state == 'spit' then
    return FRAME_SPIT
  elseif state == 'exhausted' then
    return FRAME_EXHAUSTED
  end
  local scaleX, scaleY = self:getIdleScale()
  if scaleX >= 1 then
    return FRAME_IDLE_WIDE
  elseif scaleY > 1 then
    return FRAME_IDLE_TALL
  end
  return FRAME_IDLE_WIDE
end

-- Drawing ----------------------------------------------------------------------

-- One shot: the enemy sweat sprite (white, or olive for the Sewer Champion) at the
-- whole-number scale closest to the shot's diameter; water blob if it is missing.
local function drawWater(projectile, cameraX, cameraY, color, dark, shine, tint)
  local x = math.floor(projectile.x - cameraX)
  local y = math.floor(projectile.y - cameraY)
  local radius = projectile.radius
  local sprite = loadOptionalImage(SHOT_SPRITE_PATH)
  if sprite then
    local width, height = sprite:getDimensions()
    local scale = math.max(1, math.floor(radius * 2 / math.max(width, height) + 0.5))
    tint = tint or { 1, 1, 1, 1 }
    love.graphics.setColor(tint[1], tint[2], tint[3], tint[4] or 1)
    love.graphics.draw(sprite, x, y, 0, scale, scale, math.floor(width / 2), math.floor(height / 2))
    return
  end
  love.graphics.push()
  love.graphics.translate(x, y)
  love.graphics.rotate(projectile.angle or 0)
  love.graphics.setColor(dark[1], dark[2], dark[3], 1)
  love.graphics.ellipse('fill', 0, 0, radius * 1.3 + 2, radius * 0.9 + 2)
  love.graphics.setColor(color[1], color[2], color[3], 1)
  love.graphics.ellipse('fill', 0, 0, radius * 1.3, radius * 0.9)
  love.graphics.setColor(shine[1], shine[2], shine[3], 0.9)
  love.graphics.ellipse('fill', radius * 0.25, -radius * 0.25, radius * 0.4, radius * 0.22)
  love.graphics.pop()
end

function Sogface:draw(camera)
  local cameraX, cameraY = camera and camera.x or 0, camera and camera.y or 0
  local waterColor, waterDark, waterShine = self:getPalette()

  -- Puddles lie on the floor, under everything.
  for _, puddle in ipairs(self.puddles) do
    local fade = math.min(1, puddle.life / 1.2)
    love.graphics.setColor(waterColor[1], waterColor[2], waterColor[3], 0.42 * fade)
    love.graphics.ellipse('fill',
      math.floor(puddle.x - cameraX), math.floor(puddle.y - cameraY),
      puddle.radius, puddle.radius * 0.5)
    love.graphics.setColor(waterShine[1], waterShine[2], waterShine[3], 0.25 * fade)
    love.graphics.ellipse('line',
      math.floor(puddle.x - cameraX), math.floor(puddle.y - cameraY),
      puddle.radius, puddle.radius * 0.5)
  end

  local sheet = Sogface.loadAssets(self.variant)
  local image = sheet and sheet.image
  local screenX = math.floor(self.x - cameraX)
  local screenY = math.floor(self.y - cameraY)

  local alpha, scaleX, scaleY = 1, self.sx + self.impactX, self.sy + self.impactY
  local dying = self.deathSequence ~= nil
  if dying then
    local sequence = self.deathSequence
    local progress = 1 - math.max(0, sequence.timer) / sequence.duration
    alpha = 1 - progress
    scaleX = scaleX * (1 + progress * 0.3)
    scaleY = scaleY * (1 - progress * 0.4)
  end

  do
    -- Soft shadow so the floating body reads against the floor.
    love.graphics.setColor(0, 0, 0, 0.22 * alpha)
    love.graphics.ellipse('fill', screenX, screenY + math.floor(self.radius * 0.95),
      self.radius * 0.8, 11)

    local bodyY = screenY + math.floor((self.bobY or 0) + 0.5)
    local shakeX = 0
    if self.state == 'windup' and self.alive then
      local progress = 1 - math.max(0, self.stateTimer) / self.stateDuration
      shakeX = math.floor(math.sin(self.animationTime * 50) * 2.5 * progress + 0.5)
    end

    local Renderer = require('renderer')
    local previousShader
    if self.hitFlashTimer > 0 then
      previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / HIT_FLASH_TIME))
    end
    if image then
      local quad = sheet.quads[self:getFrameIndex()]
      local originX, originY = sheet.frameW / 2, sheet.frameH / 2
      local drawX = screenX + shakeX
      love.graphics.setColor(1, 1, 1, alpha)
      local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
      draw(image, quad, drawX, bodyY, 0,
        scaleX * DRAW_SCALE, scaleY * DRAW_SCALE, originX, originY)
    else
      -- Sprite sheet missing: a plain blue blob so the fight is still playable.
      love.graphics.setColor(waterDark[1], waterDark[2], waterDark[3], alpha)
      love.graphics.ellipse('fill', screenX + shakeX, bodyY,
        self.radius * scaleX, self.radius * scaleY)
    end
    if self.hitFlashTimer > 0 then
      Renderer.endRedFlash(previousShader)
    end
  end

  self:drawSoggies(cameraX, cameraY)

  local shotTint = self.variant == Sogface.VARIANT_SEWER and SEWER_TINT or nil
  for _, projectile in ipairs(self.projectiles) do
    drawWater(projectile, cameraX, cameraY, waterColor, waterDark, waterShine, shotTint)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Soggies: two frames swapped on a slow sine (frame 1 while it rises, frame 2 while it
-- falls) with a matching squash-and-stretch and a gentle float; red flash when hit.
function Sogface:drawSoggies(cameraX, cameraY)
  local sheet = Sogface.loadSoggySheet()
  local tint = self.variant == Sogface.VARIANT_SEWER and SEWER_TINT or { 1, 1, 1, 1 }
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  for _, soggy in ipairs(self.soggies) do
    if soggy.alive then
      local wave = math.sin(soggy.phase + soggy.animationTime * SOGGY_TWEEN_RATE)
      local scaleX, scaleY = 1 + wave * SOGGY_SQUASH, 1 - wave * SOGGY_SQUASH
      local bob = math.floor(math.sin(soggy.phase + soggy.animationTime * SOGGY_TWEEN_RATE * 0.5)
        * SOGGY_BOB + 0.5)
      local x = math.floor(soggy.x - cameraX)
      local y = math.floor(soggy.y - cameraY)

      love.graphics.setColor(0, 0, 0, 0.2)
      love.graphics.ellipse('fill', x, y + SOGGY_RADIUS, SOGGY_RADIUS * 0.75, 6)

      love.graphics.setColor(tint[1], tint[2], tint[3], tint[4] or 1)
      local Renderer = require('renderer')
      local previousShader
      if soggy.hitFlashTimer > 0 then
        previousShader = Renderer.beginRedFlash(math.min(1, soggy.hitFlashTimer / SOGGY_FLASH_TIME))
      end
      if sheet then
        local frame = wave >= 0 and 1 or 2
        draw(sheet.image, sheet.quads[frame], x, y + bob, 0,
          scaleX * SOGGY_SCALE, scaleY * SOGGY_SCALE, sheet.frameW / 2, sheet.frameH / 2)
      else
        love.graphics.ellipse('fill', x, y + bob, SOGGY_RADIUS * scaleX, SOGGY_RADIUS * scaleY)
      end
      if soggy.hitFlashTimer > 0 then
        Renderer.endRedFlash(previousShader)
      end
    end
  end

  -- Pops: a quick expanding, fading ring where a Soggy burst.
  for _, pop in ipairs(self.soggyPops) do
    local progress = 1 - pop.timer / pop.duration
    local x, y = math.floor(pop.x - cameraX), math.floor(pop.y - cameraY)
    love.graphics.setColor(tint[1] * 0.75, tint[2] * 0.8, tint[3] * 0.85, (1 - progress) * 0.8)
    love.graphics.setLineWidth(3)
    love.graphics.circle('line', x, y, SOGGY_RADIUS * (0.6 + progress * 0.9))
    love.graphics.setLineWidth(1)
    for drop = 0, 5 do
      local angle = drop * math.pi / 3 + 0.3
      local distance = SOGGY_RADIUS * (0.4 + progress * 1.2)
      love.graphics.circle('fill', math.floor(x + math.cos(angle) * distance),
        math.floor(y + math.sin(angle) * distance), 3 * (1 - progress) + 1)
    end
  end
end

return Sogface
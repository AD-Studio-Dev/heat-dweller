-- The Attic boss, Dummy: an armless purple witch on a flying broom.
--
-- Dummy is a boss held in View.dummy. His sweat shots live in `dummy.projectiles`, which
-- Mr. Buh already knows how to block.
--
-- Spawn: enter (charges in from off-screen) -> fly.
-- Cycle: fly -> (usually) wind -> burst -> aim -> dash (two wrapping passes, then off the
-- screen a third time) -> offscreen -> return (charges back in and brakes) ->
-- dizzy -> recoil -> fly ...
---@diagnostic disable: undefined-global
local Attic = {}
local PixelGrid = require('pixelgrid')

local SCALE = 2 -- dummy.png and the shots; pixelgrid.lua only allows whole-number scales
local HIT_FLASH_TIME = 0.11

local SHEET_PATH = 'resources/gfx/bosses/dummy.png'
-- { x, y, width, height } of each piece, measured from the sheet.
local PIECES = {
  frown = { 5, 7, 70, 66 },    -- flying, dizzy
  laugh = { 85, 7, 70, 66 },   -- sweat burst
  side = { 166, 2, 70, 70 },   -- profile, dashing (drawn facing left on the sheet)
  hat = { 246, 3, 69, 69 },
  body = { 15, 92, 56, 63 },
  stick = { 5, 164, 69, 9 },
  bristles = { 2, 177, 29, 46 },
}
-- Where each piece's centre sits, in sheet pixels from Dummy's position, facing right.
local LAYOUT = {
  stick = { 0, 34 },
  bristles = { -42, 34 },
  body = { -2, 20 },
  head = { 2, -22 },
  hat = { -2, -56 },
  sideHat = { -4, -56 }, -- profile: brim sits above the purple eye
}
local SQUASH_PIVOT_Y = 52 -- squash and stretch keep his feet still, like a door's threshold

-- Stepping matches the doors. Attic.load() reads the real values from renderer.lua.
local STEP_FPS = 15
local DOOR_SQUASH = { { 1.16, 0.80 }, { 0.90, 1.14 }, { 1.03, 0.96 }, { 0.99, 1.02 } }
-- { scaleX, scaleY } per 15 FPS step.
local SQUASH = {
  windup = { { 1.04, 0.96 }, { 1.09, 0.91 }, { 1.14, 0.86 }, { 1.18, 0.82 } }, -- holds
  launch = { { 0.80, 1.14 }, { 1.30, 0.76 }, { 1.22, 0.84 }, { 1.16, 0.88 } }, -- holds
  wrap = { { 0.74, 1.22 }, { 1.30, 0.78 }, { 1.20, 0.85 } },
  stop = nil, -- ending a dash, and the burst: the door's own squash (set in Attic.load)
  recover = { { 1.12, 0.86 }, { 0.88, 1.14 }, { 1.05, 0.95 }, { 0.98, 1.02 } },
  hit = { { 1.06, 0.95 }, { 0.97, 1.03 } },
  brake = { { 0.86, 1.12 }, { 0.82, 1.15 }, { 0.90, 1.08 } }, -- leaning back, holds
}
SQUASH.stop = DOOR_SQUASH

local function loadImage(...)
  for _, path in ipairs({ ... }) do
    if love.filesystem.getInfo(path) then
      local ok, image = pcall(love.graphics.newImage, path)
      if ok then
        image:setFilter('nearest', 'nearest')
        return image, path
      end
      print('Could not load ' .. path .. ': ' .. tostring(image))
    end
  end
  print('Missing image: ' .. tostring((...)))
  return nil
end

-- The intro and health bar portrait: the frowning head wearing the hat.
local function buildPortrait()
  local data = love.image.newImageData(SHEET_PATH)
  local width, height = 76, 105
  local out = love.image.newImageData(width, height)
  local function paste(piece, offset)
    local x, y, w, h = piece[1], piece[2], piece[3], piece[4]
    -- The portrait faces left (as the art does), so the x offsets are mirrored.
    local left = math.floor(width / 2 - offset[1] - w / 2)
    local top = math.floor(offset[2] + 100 - h / 2)
    for row = 0, h - 1 do
      for column = 0, w - 1 do
        local r, g, b, a = data:getPixel(x + column, y + row)
        local tx, ty = left + column, top + row
        if a > 0.5 and tx >= 0 and ty >= 0 and tx < width and ty < height then
          out:setPixel(tx, ty, r, g, b, a)
        end
      end
    end
  end
  paste(PIECES.frown, LAYOUT.head)
  paste(PIECES.hat, LAYOUT.hat)
  local image = love.graphics.newImage(out)
  image:setFilter('nearest', 'nearest')
  return image, love.graphics.newQuad(0, 0, width, height, width, height)
end

local art = { quads = {} }
local loaded = false

function Attic.load()
  if loaded then
    return
  end
  loaded = true

  local Renderer = require('renderer')
  STEP_FPS = Renderer.DOOR_STEP_FPS or STEP_FPS
  SQUASH.stop = Renderer.DOOR_SQUASH_STEPS or DOOR_SQUASH

  art.sheet = loadImage(SHEET_PATH)
  if art.sheet then
    local sheetWidth, sheetHeight = art.sheet:getDimensions()
    for name, piece in pairs(PIECES) do
      art.quads[name] = love.graphics.newQuad(
        piece[1], piece[2], piece[3], piece[4], sheetWidth, sheetHeight)
    end
    local ok, image, quad = pcall(buildPortrait)
    if ok then
      art.portrait, art.portraitQuad = image, quad
    else
      art.portrait, art.portraitQuad = art.sheet, art.quads.frown
    end
  end
  art.shot = loadImage('resources/gfx/effects/sweat_attack_enemy.png',
    'resources/gfx/sweat_attack_enemy.png')
  art.large = loadImage('resources/gfx/effects/sweat_attack_enemy_large.png',
    'resources/gfx/sweat_attack_enemy_large.png')
  art.homing = loadImage('resources/gfx/effects/sweat_attack_homing.png',
    'resources/gfx/sweat_attack_homing.png')
end

function Attic.dummyPortrait()
  Attic.load()
  return art.portrait, art.portraitQuad
end

local function roomBounds(world, marginX, marginTop, marginBottom)
  local wall = world.wall or 0
  return wall + marginX, world.width - wall - marginX,
    wall + (marginTop or marginX), world.height - wall - (marginBottom or marginTop or marginX)
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function toward(fromX, fromY, toX, toY)
  local dx, dy = toX - fromX, toY - fromY
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance < 0.001 then
    return 0, 1, 0
  end
  return dx / distance, dy / distance, distance
end

local function touching(entity, player, radius)
  local dx, dy = player.x - entity.x, player.y - entity.y
  local reach = radius + 22
  return dx * dx + dy * dy <= reach * reach
end

local function randomBetween(low, high)
  return low + math.random() * (high - low)
end

----------------------------------------------------------------------
-- Dummy
----------------------------------------------------------------------

local DUMMY_HEALTH = 500
local CONTACT_RADIUS = 46
local CONTACT_GRACE = 1.0
local HIT_HALF_WIDTH, HIT_HALF_HEIGHT = 64, 92

local FLY_SPEED = 150
local FIRST_FLY, FLY_LOW, FLY_HIGH = 1.4, 1.4, 2.2

local BURST_CHANCE = 0.75
local WIND_TIME, BURST_TIME = 0.45, 0.7
local BURST_LOW, BURST_HIGH = 8, 10
local BURST_LARGE = 3 -- this many of each burst are large shots
local BURST_SPREAD = math.rad(38) -- either side of the aim

local AIM_TIME = 1.05
local AIM_GLIDE_SPEED = 620
local DASH_PASSES = 3
local HORIZONTAL_CHANCE = 0.75
local DASH_SPEED_X, DASH_SPEED_Y = 780, 640
local DASH_MARGIN = 170 -- how far past the room he flies before wrapping
local CURVE_MIN, CURVE_MAX = 20, 70 -- sideways bow of the dash line, px

local OFFSCREEN_TIME = 0.5 -- wait before charging back in; the warning line shows
local BRAKE_DISTANCE = 260 -- he starts screeching to a halt this far from the stop
local BRAKE_MIN_SPEED = 90
local RETURN_STOP = 0.3 -- where the last charge stops, as a fraction in from its edge

local DIZZY_TIME, RECOIL_TIME = 1.8, 0.9
local RECOIL_SPEED = 170

local SHOT_DAMAGE = 10
local SHOT_KINDS = {
  sweat = { radius = 10, life = 5 },
  large = { radius = 18, life = 5 },
  homing = { radius = 11, life = 3.8 },
}
local DRIP_INTERVAL = 0.34
local DRIP_SPEED = 260
local DRIP_MIN_DISTANCE = 130 -- no drips point blank
local HOMING_CHANCE, HOMING_LIMIT = 0.2, 2
local HOMING_SPEED, HOMING_TURN, HOMING_TIME = 210, math.rad(95), 2.2

local Dummy = {}
Dummy.__index = Dummy
Attic.Dummy = Dummy

function Dummy.new(world)
  Attic.load()
  return setmetatable({
    kind = 'dummy',
    x = -DASH_MARGIN, y = world.height * 0.4, -- off-screen until the entrance
    health = DUMMY_HEALTH, maxHealth = DUMMY_HEALTH, alive = true,
    radius = CONTACT_RADIUS, width = HIT_HALF_WIDTH * 2, height = HIT_HALF_HEIGHT * 2,
    ignoresObstacles = true, -- he flies
    state = 'enter', stateTimer = 0, along = -DASH_MARGIN, braking = false,
    animationTime = 0, age = 0, hitFlashTimer = 0, facingLeft = false,
    targetX = world.width / 2, targetY = world.height * 0.4,
    axis = 'x', direction = 1, lineCross = world.height / 2, curve = 0,
    startAlong = 0, travelled = 0, pass = 0, shotTimer = 0,
    driftX = 0, driftY = 0,
    squashName = nil, squashTime = 0,
    projectiles = {},
  }, Dummy)
end

function Dummy:squash(name)
  self.squashName, self.squashTime = name, 0
end

function Dummy:takeDamage(amount)
  if not self.alive then
    return false
  end
  self.health = math.max(0, self.health - math.max(0, tonumber(amount) or 0))
  self.hitFlashTimer = HIT_FLASH_TIME
  if self.health <= 0 then
    self:die()
    return true
  end
  if not self.squashName then
    self:squash('hit')
  end
  return false
end

-- Die inside the room, even mid-wrap, so the death sequence and drops can be seen.
function Dummy:die()
  self.alive = false
  self.projectiles = {}
  if self.roomLeft then
    self.x = clamp(self.x, self.roomLeft, self.roomRight)
    self.y = clamp(self.y, self.roomTop, self.roomBottom)
  end
end

function Dummy:getHitbox()
  return self.x, self.y, HIT_HALF_WIDTH, HIT_HALF_HEIGHT
end

----------------------------------------------------------------------
-- Dash path
----------------------------------------------------------------------

-- Length of the axis he is dashing along, and the margin-to-margin wrap period.
local function dashSpan(self, world)
  local size = self.axis == 'x' and world.width or world.height
  return -DASH_MARGIN, size + DASH_MARGIN * 2
end

-- World position at `along` on the warned line. The bow is zero at both wrap points, so
-- he re-enters exactly on the line he left, and every pass repeats the same curve.
function Dummy:linePoint(along, world)
  local low, period = dashSpan(self, world)
  local cross = self.lineCross + math.sin((along - low) / period * math.pi) * self.curve
  if self.axis == 'x' then
    return along, cross
  end
  return cross, along
end

function Dummy:beginAim(player, world)
  local horizontal = math.random() < HORIZONTAL_CHANCE
  self.axis = horizontal and 'x' or 'y'
  local left, right, top, bottom = roomBounds(world, 90, 100, 100)
  local jitter = randomBetween(-70, 70)
  self.curve = randomBetween(CURVE_MIN, CURVE_MAX) * (math.random() < 0.5 and -1 or 1)
  -- Start from the end of the room farther from the player and dash towards them.
  if horizontal then
    self.lineCross = clamp(player.y + jitter, top, bottom) - self.curve * 0.7
    self.direction = player.x < world.width / 2 and -1 or 1
    self.startAlong = self.direction > 0 and left or right
  else
    self.lineCross = clamp(player.x + jitter, left, right) - self.curve * 0.7
    self.direction = player.y < world.height / 2 and -1 or 1
    self.startAlong = self.direction > 0 and top or bottom
  end
  self.travelled, self.pass, self.shotTimer = 0, 0, DRIP_INTERVAL
  self.state, self.stateTimer = 'aim', AIM_TIME
  self:squash('windup')
end

-- One frame of a charge along the line towards `stopAlong`: full speed, then braking.
-- Returns true once he has stopped there.
function Dummy:charge(dt, world, stopAlong)
  local speed = self.axis == 'x' and DASH_SPEED_X or DASH_SPEED_Y
  local remaining = (stopAlong - self.along) * self.direction
  if remaining < BRAKE_DISTANCE then
    if not self.braking then
      self.braking = true
      self:squash('brake')
    end
    speed = math.max(BRAKE_MIN_SPEED,
      speed * math.sqrt(math.max(0, remaining) / BRAKE_DISTANCE))
  end
  local arrived = remaining <= speed * dt
  self.along = arrived and stopAlong or self.along + self.direction * speed * dt
  self.x, self.y = self:linePoint(self.along, world)
  return arrived
end

-- The off-screen point he charges in from.
function Dummy:entryAlong(world)
  local low, period = dashSpan(self, world)
  return self.direction > 0 and low or low + period
end

-- First appearance: a flat charge in from the side away from the player.
function Dummy:beginEntrance(player, world)
  local fromLeft = player.x >= world.width / 2
  self.axis, self.curve = 'x', 0
  self.direction = fromLeft and 1 or -1
  self.lineCross = world.height * (player.y < world.height / 2 and 0.62 or 0.38)
  self.stopAlong = fromLeft and self.roomLeft + 120 or self.roomRight - 120
  self.along = self:entryAlong(world)
  self.x, self.y = self:linePoint(self.along, world)
  self.braking = false
  self.state = 'enter'
  self:squash('launch')
end

-- After the third exit: back in along the same line, to stop inside the room.
function Dummy:beginReturn(world)
  local size = self.axis == 'x' and world.width or world.height
  self.stopAlong = size * (self.direction > 0 and RETURN_STOP or 1 - RETURN_STOP)
  self.along = self:entryAlong(world)
  self.x, self.y = self:linePoint(self.along, world)
  self.braking, self.shotTimer = false, DRIP_INTERVAL
  self.state = 'return'
  self:squash('launch')
end

----------------------------------------------------------------------
-- Sweat
----------------------------------------------------------------------

function Dummy:fireShot(x, y, angle, speed, kind)
  local spec = SHOT_KINDS[kind]
  self.projectiles[#self.projectiles + 1] = {
    x = x, y = y,
    velocityX = math.cos(angle) * speed, velocityY = math.sin(angle) * speed,
    radius = spec.radius, damage = SHOT_DAMAGE, kind = kind, age = 0, alive = true,
  }
end

local function homingCount(shots)
  local count = 0
  for _, shot in ipairs(shots) do
    if shot.kind == 'homing' then
      count = count + 1
    end
  end
  return count
end

-- One drop flung at Matthew while dashing (downwards if he is below a sideways dash).
function Dummy:drip(player, world)
  local left, right, top, bottom = roomBounds(world, 8)
  if self.x < left or self.x > right or self.y < top or self.y > bottom then
    return -- mid-wrap: nothing fires from outside the room
  end
  local dirX, dirY, distance = toward(self.x, self.y, player.x, player.y)
  if distance < DRIP_MIN_DISTANCE then
    return
  end
  local homing = math.random() < HOMING_CHANCE and homingCount(self.projectiles) < HOMING_LIMIT
  self:fireShot(self.x + dirX * 30, self.y + dirY * 30, math.atan2(dirY, dirX),
    homing and HOMING_SPEED or DRIP_SPEED, homing and 'homing' or 'sweat')
end

-- Monstro-style: a ragged cone of small and large shots at mixed speeds.
function Dummy:fireBurst(player)
  local aim = math.atan2(player.y - self.y, player.x - self.x)
  local count = math.random(BURST_LOW, BURST_HIGH)
  for index = 1, count do
    local large = index <= BURST_LARGE
    self:fireShot(self.x, self.y - 16,
      aim + randomBetween(-BURST_SPREAD, BURST_SPREAD),
      large and randomBetween(170, 250) or randomBetween(200, 340),
      large and 'large' or 'sweat')
  end
end

local function hitsSolid(shot, solids)
  for _, rect in ipairs(solids or {}) do
    if shot.x >= rect.x and shot.x <= rect.x + rect.width
        and shot.y >= rect.y and shot.y <= rect.y + rect.height then
      return true
    end
  end
  return false
end

function Dummy:updateShots(dt, player, world)
  local left, right, top, bottom = roomBounds(world, 0)
  for index = #self.projectiles, 1, -1 do
    local shot = self.projectiles[index]
    local spec = SHOT_KINDS[shot.kind] or SHOT_KINDS.sweat
    shot.age = (shot.age or 0) + dt
    if shot.kind == 'homing' and shot.age < HOMING_TIME then
      -- Turns slowly and only for a while, so it can be sidestepped.
      local heading = math.atan2(shot.velocityY, shot.velocityX)
      local wanted = math.atan2(player.y - shot.y, player.x - shot.x)
      local difference = (wanted - heading + math.pi) % (math.pi * 2) - math.pi
      heading = heading + clamp(difference, -HOMING_TURN * dt, HOMING_TURN * dt)
      local speed = math.sqrt(shot.velocityX ^ 2 + shot.velocityY ^ 2)
      shot.velocityX, shot.velocityY = math.cos(heading) * speed, math.sin(heading) * speed
    end
    shot.x = shot.x + shot.velocityX * dt
    shot.y = shot.y + shot.velocityY * dt
    if shot.alive ~= false then
      if touching(shot, player, shot.radius) then
        player:takeDamage(shot.damage or SHOT_DAMAGE, 'boss')
        shot.alive = false
      elseif shot.age >= spec.life or shot.x < left or shot.x > right
          or shot.y < top or shot.y > bottom or hitsSolid(shot, world.solidObstacles) then
        shot.alive = false
      end
    end
    if shot.alive == false then
      table.remove(self.projectiles, index)
    end
  end
end

----------------------------------------------------------------------
-- Update
----------------------------------------------------------------------

-- Glides towards a point; returns true on arrival.
function Dummy:glide(dt, targetX, targetY, speed)
  local dirX, dirY, distance = toward(self.x, self.y, targetX, targetY)
  local step = math.min(distance, speed * dt)
  self.x, self.y = self.x + dirX * step, self.y + dirY * step
  return distance - step < 1
end

function Dummy:beginFly(duration)
  self.state, self.stateTimer = 'fly', duration or randomBetween(FLY_LOW, FLY_HIGH)
end

-- States in profile, on the dash line.
local CHARGING = { aim = true, dash = true, offscreen = true, ['return'] = true, enter = true }

-- He watches Matthew, except while lining up and flying a sideways dash, when he looks
-- where he is going.
function Dummy:updateFacing(player)
  if CHARGING[self.state] and self.axis == 'x' then
    self.facingLeft = self.direction < 0
  else
    self.facingLeft = player.x < self.x
  end
end

function Dummy:update(dt, player, world)
  self.world = world
  self.roomLeft, self.roomRight, self.roomTop, self.roomBottom =
    roomBounds(world, 90, 110, 110)
  if self.health <= 0 and self.alive then -- something lowered health directly
    self:die()
  end
  if not self.alive then
    self.projectiles = {}
    return
  end

  if not self.started then
    self.started = true
    self:beginEntrance(player, world)
  end

  self.age = self.age + dt
  self.animationTime = self.animationTime + dt
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  self.squashTime = (self.squashTime or 0) + dt
  self.stateTimer = (self.stateTimer or 0) - dt

  -- A resumed save keeps the state but not the charge's progress: start the charge again.
  if not self.stopAlong then
    if self.state == 'enter' then
      self:beginEntrance(player, world)
    elseif self.state == 'return' then
      self:beginReturn(world)
    end
  end

  if self.state == 'enter' then
    if self:charge(dt, world, self.stopAlong) then
      self.age = 0 -- contact grace counts from when he has arrived
      self.targetX, self.targetY = self.x, self.y
      self:beginFly(FIRST_FLY)
      self:squash('stop')
    end
  elseif self.state == 'offscreen' then
    if self.stateTimer <= 0 then
      self:beginReturn(world)
    end
  elseif self.state == 'return' then
    local arrived = self:charge(dt, world, self.stopAlong)
    if arrived then
      self.state, self.stateTimer = 'dizzy', DIZZY_TIME
      self:squash('stop')
    elseif not self.braking then
      self.shotTimer = self.shotTimer - dt
      if self.shotTimer <= 0 then
        self.shotTimer = DRIP_INTERVAL
        self:drip(player, world)
      end
    end
  elseif self.state == 'aim' then
    local x, y = self:linePoint(self.startAlong, world)
    local arrived = self:glide(dt, x, y, AIM_GLIDE_SPEED)
    if self.stateTimer <= 0 and arrived then
      self.state = 'dash'
      self:squash('launch')
    end
  elseif self.state == 'dash' then
    local low, period = dashSpan(self, world)
    local speed = self.axis == 'x' and DASH_SPEED_X or DASH_SPEED_Y
    -- Distance to the first exit; the last pass ends off-screen instead of wrapping.
    local first = self.direction > 0 and (low + period - self.startAlong)
      or (self.startAlong - low)
    local exit = first + period * (DASH_PASSES - 1)
    self.travelled = math.min(exit, self.travelled + speed * dt)
    if self.travelled >= exit then
      self.x, self.y = self:linePoint(
        self.direction > 0 and low + period or low, world)
      self.state, self.stateTimer = 'offscreen', OFFSCREEN_TIME
    else
      local raw = self.startAlong + self.direction * self.travelled
      self.x, self.y = self:linePoint(low + (raw - low) % period, world)
      -- Count wraps: each time he reappears on the far side.
      local wraps = math.max(0, math.floor((self.travelled - first) / period) + 1)
      if wraps > self.pass then
        self.pass = wraps
        self:squash('wrap')
      end
      self.shotTimer = self.shotTimer - dt
      if self.shotTimer <= 0 then
        self.shotTimer = DRIP_INTERVAL
        self:drip(player, world)
      end
    end
  elseif self.state == 'dizzy' then
    if self.stateTimer <= 0 then
      -- Leave sideways off the dash line, towards the roomier side.
      local centreX, centreY = world.width / 2, world.height / 2
      local angle
      if self.axis == 'x' then
        angle = (self.y < centreY and 1 or -1) * math.pi / 2
      else
        angle = self.x < centreX and 0 or math.pi
      end
      angle = angle + randomBetween(-0.7, 0.7)
      self.driftX, self.driftY = math.cos(angle), math.sin(angle)
      self.state, self.stateTimer = 'recoil', RECOIL_TIME
      self:squash('recover')
    end
  elseif self.state == 'recoil' then
    self.x = clamp(self.x + self.driftX * RECOIL_SPEED * dt, self.roomLeft, self.roomRight)
    self.y = clamp(self.y + self.driftY * RECOIL_SPEED * dt, self.roomTop, self.roomBottom)
    if self.stateTimer <= 0 then
      self.targetX, self.targetY = self.x, self.y
      self:beginFly()
    end
  elseif self.state == 'wind' then
    if self.stateTimer <= 0 then
      self:fireBurst(player)
      self.state, self.stateTimer = 'burst', BURST_TIME
      self:squash('stop')
    end
  elseif self.state == 'burst' then
    if self.stateTimer <= 0 then
      self:beginAim(player, world)
    end
  else -- fly (also catches any unknown state from an old save)
    self.state = 'fly'
    if self:glide(dt, self.targetX, self.targetY, FLY_SPEED) then
      self.targetX = randomBetween(self.roomLeft, self.roomRight)
      self.targetY = randomBetween(self.roomTop, self.roomBottom)
    end
    if self.stateTimer <= 0 then
      if math.random() < BURST_CHANCE then
        self.state, self.stateTimer = 'wind', WIND_TIME
        self:squash('windup')
      else
        self:beginAim(player, world)
      end
    end
  end

  self:updateFacing(player)
  self:updateShots(dt, player, world)
  -- The entrance never hurts; the return charge does, like any dash.
  if self.state ~= 'enter' and self.age > CONTACT_GRACE and touching(self, player, CONTACT_RADIUS) then
    player:takeDamage(nil, 'boss')
  end
end

----------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------

-- Snaps to whole source pixels, as the sliding door halves do.
local function snapArt(value)
  return math.floor(value / SCALE + 0.5) * SCALE
end

local function stepOf(time)
  return math.floor(time * STEP_FPS + 1e-6)
end

function Dummy:squashScale()
  local steps = self.squashName and SQUASH[self.squashName]
  if steps then
    local index = stepOf(self.squashTime or 0) + 1
    local holds = self.squashName == 'windup' and (self.state == 'aim' or self.state == 'wind')
      or self.squashName == 'launch'
        and (self.state == 'dash' or self.state == 'return' or self.state == 'enter')
      or self.squashName == 'brake' and (self.state == 'return' or self.state == 'enter')
    if steps[index] then
      return steps[index][1], steps[index][2]
    elseif holds then
      return steps[#steps][1], steps[#steps][2]
    end
  end
  -- Idle flight: a gentle stepped breathe.
  local breathe = math.sin(stepOf(self.animationTime) / STEP_FPS * 6) * 0.035
  return 1 + breathe, 1 - breathe
end

function Dummy:bobOffset()
  if CHARGING[self.state] and self.state ~= 'aim' then
    return 0 -- stays on the warned line
  end
  return math.floor(math.sin(stepOf(self.animationTime) / STEP_FPS * 4) * 4 + 0.5) * SCALE
end

local function drawWarningLine(self, camera)
  local world = self.world
  if (self.state ~= 'aim' and self.state ~= 'offscreen') or not world then
    return
  end
  local low, period = dashSpan(self, world)
  local points = {}
  for index = 0, 48 do
    local x, y = self:linePoint(low + period * index / 48, world)
    points[#points + 1] = x - camera.x
    points[#points + 1] = y - camera.y
  end
  local lit = stepOf(self.animationTime) % 4 < 2
  local previousWidth = love.graphics.getLineWidth()
  love.graphics.setLineWidth(36)
  love.graphics.setColor(1, 0.05, 0.05, lit and 0.2 or 0.12)
  love.graphics.line(points)
  love.graphics.setLineWidth(6)
  love.graphics.setColor(1, 0.1, 0.08, lit and 0.95 or 0.6)
  love.graphics.line(points)
  love.graphics.setLineWidth(previousWidth)
end

function Dummy:drawShots(camera)
  for _, shot in ipairs(self.projectiles) do
    local x = snapArt(shot.x - camera.x)
    local y = snapArt(shot.y - camera.y)
    local image = shot.kind == 'homing' and art.homing
      or shot.kind == 'large' and art.large or art.shot
    love.graphics.setColor(1, 1, 1, 1)
    if image then
      love.graphics.draw(image, x, y, 0, SCALE, SCALE,
        image:getWidth() / 2, image:getHeight() / 2)
    else
      love.graphics.setColor(shot.kind == 'homing' and 0.7 or 0.55, 0.8, 1, 1)
      love.graphics.circle('fill', x, y, shot.radius)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Every piece is placed in sheet pixels inside one transform, so the squash deforms him
-- as a whole. The raw calls keep PixelGrid from rounding the fractional scale away.
function Dummy:drawBody(x, y, scaleX, scaleY)
  local raw = PixelGrid.raw
  local draw = raw and raw.draw or love.graphics.draw
  local scale = raw and raw.scale or love.graphics.scale
  local mirror = self.facingLeft and -1 or 1
  local head = 'frown'
  if CHARGING[self.state] then
    head = 'side'
  elseif self.state == 'wind' or self.state == 'burst' then
    head = 'laugh'
  end

  love.graphics.push()
  love.graphics.translate(x, y + SQUASH_PIVOT_Y * SCALE)
  scale(scaleX, scaleY)
  local function piece(name, place)
    local size = PIECES[name]
    local offsetX = place[1] * SCALE * mirror
    local offsetY = (place[2] - SQUASH_PIVOT_Y) * SCALE
    -- LAYOUT is written for Dummy facing right. The heads, hat and body are drawn
    -- facing left on the sheet, so they flip against the broom, which faces right.
    local flip = (name == 'stick' or name == 'bristles') and mirror or -mirror
    if art.sheet then
      draw(art.sheet, art.quads[name], offsetX, offsetY, 0, flip * SCALE, SCALE,
        size[3] / 2, size[4] / 2)
    else
      love.graphics.rectangle('fill', offsetX - size[3], offsetY - size[4],
        size[3] * SCALE, size[4] * SCALE)
    end
  end
  piece('stick', LAYOUT.stick)
  piece('bristles', LAYOUT.bristles)
  piece('body', LAYOUT.body)
  piece(head, LAYOUT.head)
  -- The hat always goes on after the head, so its brim sits on top.
  if head == 'side' then
    piece('hat', LAYOUT.sideHat)
  else
    piece('hat', LAYOUT.hat)
  end
  love.graphics.pop()
end

function Dummy:draw(camera)
  local x, y = self.x - camera.x, self.y - camera.y
  local alpha, shake = 1, 0
  local scaleX, scaleY = self:squashScale()
  if self.deathSequence then
    local remaining = self.deathSequence.timer / self.deathSequence.duration
    local step = stepOf(self.deathSequence.duration - self.deathSequence.timer)
    alpha, shake = remaining, (step % 2 == 0 and -4 or 4)
    local pose = SQUASH.stop[step % #SQUASH.stop + 1]
    scaleX, scaleY = pose[1], pose[2]
  elseif self.state == 'dizzy' then
    shake = (math.floor(stepOf(self.animationTime) / 2) % 4 - 1.5) * 4
  end

  drawWarningLine(self, camera)
  love.graphics.setColor(0, 0, 0, 0.28 * alpha)
  love.graphics.ellipse('fill', snapArt(x), snapArt(y + 128), 60, 14)

  local drawX, drawY = snapArt(x + shake), snapArt(y + self:bobOffset())
  love.graphics.setColor(1, 1, 1, alpha)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / HIT_FLASH_TIME))
  end
  self:drawBody(drawX, drawY, scaleX, scaleY)
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end

  if self.state == 'dizzy' and self.alive then -- stars circling the hat
    local turn = stepOf(self.animationTime) / STEP_FPS * 5
    for index = 0, 2 do
      local angle = turn + index * math.pi * 2 / 3
      local starX = snapArt(drawX + math.cos(angle) * 58)
      local starY = snapArt(drawY - 190 + math.sin(angle) * 14)
      love.graphics.setColor(1, 0.86, 0.3, 1)
      love.graphics.rectangle('fill', starX - 6, starY - 2, 12, 4)
      love.graphics.rectangle('fill', starX - 2, starY - 6, 4, 12)
    end
  end

  self:drawShots(camera)
  love.graphics.setColor(1, 1, 1, 1)
end

----------------------------------------------------------------------
-- Saves from before Dummy
----------------------------------------------------------------------

-- Turns a saved run's Malice room into Dummy's and drops Dread. Malice's shadow minions
-- were saved separately and are simply not restored.
function Attic.migrateSave(snapshot)
  for _, room in pairs(snapshot.rooms or {}) do
    if room.bossType == 'malice' then
      room.bossType = 'dummy'
      room.name = "Dummy's Rafters"
    end
    local list = room.enemies or {}
    for index = #list, 1, -1 do
      if list[index].type == 'dread' then
        table.remove(list, index)
      elseif list[index].type == 'malice' then
        list[index].type = 'dummy'
      end
    end
  end
  local saved = snapshot.enemies or {}
  for index = #saved, 1, -1 do
    if saved[index].kind == 'dread' then
      table.remove(saved, index)
    end
  end
  if snapshot.malice and not snapshot.dummy then
    local old = snapshot.malice -- only the fight's progress carries over
    snapshot.dummy = { health = old.health, maxHealth = old.maxHealth, alive = old.alive }
  end
end

return Attic
-- The Attic: its boss Malice, the three shadow minions she summons, and Dread.
--
-- Minions and Dread are ordinary entries in main.lua's `enemies` list (selfDrawn, with
-- update/draw/takeDamage). Malice is a boss held in View.malice. Her blood shots live in
-- `malice.projectiles`, which Mr. Buh already knows how to block.
---@diagnostic disable: undefined-global
local Attic = {}
local PixelGrid = require('pixelgrid')

local function raw(path)
  if not love.filesystem.getInfo(path) then
    print('Missing image: ' .. path)
    return nil
  end
  local ok, image = pcall(love.graphics.newImage, path)
  if not ok then
    print('Could not load ' .. path .. ': ' .. tostring(image))
    return nil
  end
  image:setFilter('nearest', 'nearest')
  return image
end

local SHEETS = {
  malice = { path = 'resources/gfx/bosses/malice.png', width = 96, height = 128, frames = 3 },
  malice_head = { path = 'resources/gfx/bosses/malice_head.png',
    width = 96, height = 96, frames = 1 },
  malice_minion_small = { path = 'resources/gfx/monsters/malice_minion_small.png',
    width = 32, height = 24, frames = 10 },
  malice_minion_medium = { path = 'resources/gfx/monsters/malice_minion_medium.png',
    width = 32, height = 32, frames = 6 },
  malice_minion_tall = { path = 'resources/gfx/monsters/malice_minion_tall.png',
    width = 32, height = 48, frames = 12 },
  dread = { path = 'resources/gfx/monsters/dread.png', width = 48, height = 64, frames = 12 },
}
local SCALE = 2 -- every sheet here; pixelgrid.lua only allows whole-number scales
local HIT_FLASH_TIME = 0.11

-- The visible pixels of each frame, measured from the art, so hitboxes sit where the
-- sprite is. Each box is { centre x, centre y, half width, half height } in sheet pixels
-- from the frame's centre. Frames that can't be measured use the whole frame.
local function measureFrames(sheet)
  local boxes = {}
  for frame = 1, sheet.frames do
    boxes[frame] = { 0, 0, sheet.width / 2, sheet.height / 2 }
  end
  if not sheet.image then
    return boxes
  end
  pcall(function()
    local data = love.image.newImageData(sheet.path)
    local dataWidth, dataHeight = data:getDimensions()
    for frame = 1, sheet.frames do
      local startX = (frame - 1) * sheet.width
      local left, right, top, bottom
      for y = 0, math.min(sheet.height, dataHeight) - 1 do
        for x = 0, sheet.width - 1 do
          if startX + x < dataWidth then
            local _, _, _, alpha = data:getPixel(startX + x, y)
            if alpha > 0.25 then -- faint glows and shadows don't count
              left, right = math.min(left or x, x), math.max(right or x, x)
              top, bottom = math.min(top or y, y), math.max(bottom or y, y)
            end
          end
        end
      end
      if left then
        boxes[frame] = {
          (left + right + 1) / 2 - sheet.width / 2, (top + bottom + 1) / 2 - sheet.height / 2,
          (right - left + 1) / 2, (bottom - top + 1) / 2,
        }
      end
    end
  end)
  return boxes
end

local loaded = false
local timerFont

function Attic.load()
  if loaded then
    return
  end
  loaded = true
  for _, sheet in pairs(SHEETS) do
    sheet.image = raw(sheet.path)
    sheet.quads = {}
    if sheet.image then
      local imageWidth, imageHeight = sheet.image:getDimensions()
      for frame = 1, sheet.frames do
        sheet.quads[frame] = love.graphics.newQuad(
          (frame - 1) * sheet.width, 0, sheet.width, sheet.height, imageWidth, imageHeight)
      end
    end
    sheet.boxes = measureFrames(sheet)
  end
  local ok, font = pcall(love.graphics.newFont, 'resources/font/smallfont.ttf', 26)
  timerFont = ok and font or nil
end

-- Draws `frame` of a sheet centred on (x, y). A missing sheet becomes a dark box.
local function drawFrame(name, frame, x, y, mirrored)
  local sheet = SHEETS[name]
  if sheet.image then
    love.graphics.draw(sheet.image, sheet.quads[frame], math.floor(x), math.floor(y), 0,
      mirrored and -SCALE or SCALE, SCALE, sheet.width / 2, sheet.height / 2)
  else
    love.graphics.rectangle('fill', math.floor(x - sheet.width / 2),
      math.floor(y - sheet.height / 2), sheet.width, sheet.height)
  end
end

-- World-space hitbox of `frame` drawn centred on (x, y): centre x, centre y, half
-- width, half height. sweat_projectile.lua asks for this through getHitbox().
local function hitbox(name, frame, x, y, mirrored)
  local box = SHEETS[name].boxes[frame]
  return x + (mirrored and -box[1] or box[1]) * SCALE, y + box[2] * SCALE,
    box[3] * SCALE, box[4] * SCALE
end

function Attic.malicePortrait()
  Attic.load()
  return SHEETS.malice.image, SHEETS.malice.quads[1]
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

local function takeDamage(self, amount)
  if not self.alive then
    return false
  end
  self.health = math.max(0, self.health - (tonumber(amount) or 0))
  self.hitFlashTimer = HIT_FLASH_TIME
  if self.health <= 0 then
    self.alive = false
    return true
  end
  return false
end

----------------------------------------------------------------------
-- Shadow minions
----------------------------------------------------------------------

local MINION_KINDS = {
  -- squished and twitchy: short, fast hops in random directions
  malice_minion_small = { health = 18, speed = 150, radius = 18, width = 44, height = 34,
    fps = 14, turnLow = 0.25, turnHigh = 0.7, shadow = 20 },
  -- a slower wanderer
  malice_minion_medium = { health = 35, speed = 85, radius = 24, width = 50, height = 52,
    fps = 9, turnLow = 1.0, turnHigh = 2.2, shadow = 28 },
  -- hunts the player
  malice_minion_tall = { health = 55, speed = 125, radius = 24, width = 46, height = 78,
    fps = 12, chases = true, shadow = 42 },
}
local MINION_TYPES = { 'malice_minion_small', 'malice_minion_medium', 'malice_minion_tall' }
local MINION_EMERGE_TIME = 0.6 -- rising out of the floor; harmless until done

local Minion = {}
Minion.__index = Minion
Attic.Minion = Minion

function Minion.new(minionType, x, y)
  Attic.load()
  local spec = assert(MINION_KINDS[minionType], 'Unknown minion: ' .. tostring(minionType))
  return setmetatable({
    kind = minionType, selfDrawn = true, summoned = true,
    x = x, y = y, health = spec.health, maxHealth = spec.health, alive = true,
    hitFlashTimer = 0,
    radius = spec.radius, width = spec.width, height = spec.height, speed = spec.speed,
    emergeTimer = MINION_EMERGE_TIME, animationTime = math.random(), turnTimer = 0,
    dirX = 0, dirY = 0, facingLeft = false,
  }, Minion)
end

Minion.takeDamage = takeDamage

function Minion:update(dt, player, world)
  if not self.alive then
    return
  end
  if self.health <= 0 then -- something lowered health directly
    self.alive = false
    return
  end
  local spec = MINION_KINDS[self.kind]
  self.animationTime = self.animationTime + dt
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  if self.emergeTimer > 0 then
    self.emergeTimer = math.max(0, self.emergeTimer - dt)
    return
  end

  if spec.chases then
    self.dirX, self.dirY = toward(self.x, self.y, player.x, player.y)
  else
    self.turnTimer = self.turnTimer - dt
    if self.turnTimer <= 0 then
      local angle = math.random() * math.pi * 2
      self.dirX, self.dirY = math.cos(angle), math.sin(angle)
      self.turnTimer = randomBetween(spec.turnLow, spec.turnHigh)
    end
  end
  self.x = self.x + self.dirX * self.speed * dt
  self.y = self.y + self.dirY * self.speed * dt

  -- Wanderers bounce off the room's edges.
  local left, right, top, bottom = roomBounds(world, self.radius)
  if self.x < left or self.x > right then
    self.x = clamp(self.x, left, right)
    self.dirX = -self.dirX
  end
  if self.y < top or self.y > bottom then
    self.y = clamp(self.y, top, bottom)
    self.dirY = -self.dirY
  end
  if math.abs(self.dirX) > 0.2 then
    self.facingLeft = self.dirX < 0
  end

  if touching(self, player, self.radius) then
    player:takeDamage(10)
  end
end

function Minion:frame()
  return 1 + math.floor(self.animationTime * MINION_KINDS[self.kind].fps)
    % SHEETS[self.kind].frames
end

-- How far below its position the sprite is drawn while rising out of the floor.
function Minion:riseOffset()
  return self.emergeTimer / MINION_EMERGE_TIME * 20
end

function Minion:getHitbox()
  return hitbox(self.kind, self:frame(), self.x, self.y + self:riseOffset(), self.facingLeft)
end

function Minion:draw(camera)
  if not self.alive then
    return
  end
  local spec = MINION_KINDS[self.kind]
  local x, y = self.x - camera.x, self.y - camera.y
  local rise = self.emergeTimer / MINION_EMERGE_TIME
  love.graphics.setColor(0, 0, 0, 0.3)
  love.graphics.ellipse('fill', math.floor(x), math.floor(y + spec.shadow), 20, 6)
  love.graphics.setColor(1, 1, 1, 1 - rise * 0.8)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / HIT_FLASH_TIME))
  end
  drawFrame(self.kind, self:frame(), x, y + self:riseOffset(), self.facingLeft)
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

----------------------------------------------------------------------
-- Dread
----------------------------------------------------------------------

local DREAD_HEALTH, DREAD_RADIUS = 60, 26
local DREAD_CHASE_TIME, DREAD_CHASE_SPEED = 5, 95
local DREAD_COUNTDOWN, DREAD_WANDER_SPEED = 10, 80
local DREAD_FAINT_ALPHA = 0.15
local DREAD_SPRINT_MIN, DREAD_SPRINT_FACTOR = 900, 2.4 -- px/s, and times the player's speed
local DREAD_SPRINT_DAMAGE = 20 -- the punishment hit is a whole heart
local DREAD_RECOVER_TIME = 1.2
local DREAD_WALK_FPS = 10

local Dread = {}
Dread.__index = Dread
Attic.Dread = Dread

-- States: chase -> countdown -> berserk -> recover -> chase ...
function Dread.new(definition)
  Attic.load()
  return setmetatable({
    kind = 'dread', selfDrawn = true,
    x = definition.x, y = definition.y,
    health = DREAD_HEALTH, maxHealth = DREAD_HEALTH, alive = true,
    hitFlashTimer = 0,
    radius = DREAD_RADIUS, width = 56, height = 96, speed = DREAD_CHASE_SPEED,
    state = 'chase', stateTimer = DREAD_CHASE_TIME, animationTime = 0, turnTimer = 0,
    dirX = 0, dirY = 1, facingLeft = false, sideways = false,
  }, Dread)
end

Dread.takeDamage = takeDamage

function Dread:setState(state, duration)
  self.state, self.stateTimer, self.turnTimer = state, duration or 0, 0
end

function Dread:update(dt, player, world)
  if not self.alive then
    return
  end
  if self.health <= 0 then
    self.alive = false
    return
  end
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  -- The sprint can't be blocked by furniture, so the hit always arrives.
  self.ignoresObstacles = self.state == 'berserk' or nil
  local animationRate = 1

  if self.state == 'countdown' then
    self.stateTimer = math.max(0, self.stateTimer - dt)
    self.turnTimer = self.turnTimer - dt
    if self.turnTimer <= 0 then
      local angle = math.random() * math.pi * 2
      self.dirX, self.dirY = math.cos(angle), math.sin(angle)
      self.turnTimer = randomBetween(0.8, 1.8)
    end
    self:walk(dt, DREAD_WANDER_SPEED, world)
    if self.stateTimer <= 0 then
      self:setState('berserk')
      self.ignoresObstacles = true
    end
  elseif self.state == 'berserk' then
    animationRate = 3
    local dirX, dirY, distance = toward(self.x, self.y, player.x, player.y)
    self.dirX, self.dirY = dirX, dirY
    local speed = math.max(DREAD_SPRINT_MIN, (player.getSpeed and player:getSpeed() or player.speed or 350)
      * DREAD_SPRINT_FACTOR)
    local step = math.min(speed * dt, distance) -- never overshoots
    self.x, self.y = self.x + dirX * step, self.y + dirY * step
    self:face()
    -- takeDamage refuses while the player is invulnerable; he stays on them until it lands.
    if touching(self, player, DREAD_RADIUS) and player:takeDamage(DREAD_SPRINT_DAMAGE) then
      self:setState('recover', DREAD_RECOVER_TIME)
    end
  elseif self.state == 'recover' then
    animationRate = 0
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 then
      self:setState('chase', DREAD_CHASE_TIME)
    end
  else -- chase (also catches any unknown state from an old save)
    self.state = 'chase'
    self.stateTimer = (self.stateTimer or DREAD_CHASE_TIME) - dt
    self.dirX, self.dirY = toward(self.x, self.y, player.x, player.y)
    self:walk(dt, DREAD_CHASE_SPEED, world)
    if touching(self, player, DREAD_RADIUS) then
      player:takeDamage(10)
    end
    if self.stateTimer <= 0 then
      self:setState('countdown', DREAD_COUNTDOWN)
    end
  end
  self.animationTime = self.animationTime + dt * animationRate
end

function Dread:face()
  self.sideways = math.abs(self.dirX) > math.abs(self.dirY)
  if self.sideways then
    self.facingLeft = self.dirX < 0
  end
end

function Dread:walk(dt, speed, world)
  self.x = self.x + self.dirX * speed * dt
  self.y = self.y + self.dirY * speed * dt
  local left, right, top, bottom = roomBounds(world, DREAD_RADIUS)
  if self.x < left or self.x > right then
    self.x = clamp(self.x, left, right)
    self.dirX = -self.dirX
  end
  if self.y < top or self.y > bottom then
    self.y = clamp(self.y, top, bottom)
    self.dirY = -self.dirY
  end
  self:face()
end

-- Frames 1-8: walking toward the camera. Frames 9-12: side walk (mirrored going left).
function Dread:frame()
  local step = math.floor(self.animationTime * DREAD_WALK_FPS)
  if self.sideways then
    return 9 + step % 4
  end
  return 1 + step % 8
end

function Dread:alpha()
  return self.state == 'countdown' and DREAD_FAINT_ALPHA or 1
end

function Dread:getHitbox()
  return hitbox('dread', self:frame(), self.x, self.y, self.sideways and self.facingLeft)
end

-- "10.0" down to "0.0", or nil when no countdown is showing.
function Dread:timerText()
  if self.state ~= 'countdown' then
    return nil
  end
  return string.format('%.1f', math.ceil(self.stateTimer * 10 - 1e-6) / 10)
end

function Dread:draw(camera)
  if not self.alive then
    return
  end
  local x, y = math.floor(self.x - camera.x), math.floor(self.y - camera.y)
  local alpha = self:alpha()
  love.graphics.setColor(0, 0, 0, 0.3 * alpha)
  love.graphics.ellipse('fill', x, y + 58, 28, 8)
  if self.state == 'berserk' then
    love.graphics.setColor(1, 0.55, 0.55, 1)
  else
    love.graphics.setColor(1, 1, 1, alpha)
  end
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / HIT_FLASH_TIME))
  end
  drawFrame('dread', self:frame(), x, y, self.sideways and self.facingLeft)
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end

  local text = self:timerText()
  if text then
    local previous = love.graphics.getFont and love.graphics.getFont()
    if timerFont then
      love.graphics.setFont(timerFont)
    end
    local top = y - 64 - 34
    love.graphics.setColor(0, 0, 0, 0.85)
    for _, offset in ipairs({ { -2, 0 }, { 2, 0 }, { 0, -2 }, { 0, 2 } }) do
      love.graphics.printf(text, x - 60 + offset[1], top + offset[2], 120, 'center')
    end
    love.graphics.setColor(1, 0.08, 0.06, 1)
    love.graphics.printf(text, x - 60, top, 120, 'center')
    if timerFont and previous then
      love.graphics.setFont(previous)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

----------------------------------------------------------------------
-- Malice
----------------------------------------------------------------------

local MALICE_HEALTH = 620
local MALICE_CONTACT_RADIUS = 60
local MALICE_DRIFT_SPEED = 80
local MALICE_DRIFT_LOW, MALICE_DRIFT_HIGH = 1.6, 2.6
local MALICE_TELEGRAPH_TIME, MALICE_ATTACK_TIME = 0.65, 0.75
local MALICE_FIRST_DRIFT, MALICE_CONTACT_GRACE = 1.5, 1.0
local MALICE_SAFE_START = 230 -- she never starts closer than this to the player
local SHOT_RADIUS, SHOT_DAMAGE, SHOT_LIFETIME = 10, 10, 5
local SPREAD_COUNT, SPREAD_ANGLE, SPREAD_SPEED = 5, math.rad(15), 300
local SECOND_VOLLEY_DELAY = 0.3
local BURST_COUNT, BURST_SPEED = 14, 220
local SUMMON_CHANCE, MINION_LIMIT = 0.4, 5
local SUMMON_MIN_DISTANCE = 190 -- from the player
local MALICE_ARMOR_DECAY = 55
local MALICE_PHASE_TWO_THRESHOLD = MALICE_HEALTH * 0.5
local MALICE_PHASE_TRANSITION_TIME = 0.85
local MALICE_CHARGE_SPEED = 640
local MALICE_CHARGE_PAUSE = 0.28

local Malice = {}
Malice.__index = Malice
Attic.Malice = Malice

function Malice.new(world)
  Attic.load()
  return setmetatable({
    kind = 'malice',
    x = world.width / 2, y = world.height * 0.4,
    health = MALICE_HEALTH, maxHealth = MALICE_HEALTH, alive = true,
    radius = MALICE_CONTACT_RADIUS, width = 120, height = 180,
    ignoresObstacles = true, -- she floats
    state = 'drift', stateTimer = MALICE_FIRST_DRIFT, attack = 'spread',
    animationTime = 0, age = 0, targetX = world.width / 2, targetY = world.height * 0.4,
    phase = 1, phaseTransitionTimer = 0, armorLoad = 0, facingLeft = false,
    hitFlashTimer = 0,
    volleyTimer = nil,
    projectiles = {}, particles = {},
  }, Malice)
end

function Malice:takeDamage(amount)
  if not self.alive or (self.phaseTransitionTimer or 0) > 0 then
    return false
  end
  local incoming = math.max(0, tonumber(amount) or 0)
  local armorScale = 1 / (1 + math.max(0, (self.armorLoad or 0) - 35) / 45)
  local mitigated = incoming * math.max(0.22, armorScale)
  if self.phase ~= 2 then
    mitigated = math.min(mitigated, math.max(0, self.health - MALICE_PHASE_TWO_THRESHOLD))
  end
  self.armorLoad = (self.armorLoad or 0) + mitigated
  self.health = math.max(0, self.health - mitigated)
  self.hitFlashTimer = HIT_FLASH_TIME
  if self.health <= 0 then
    self.alive = false
    return true
  end
  return false
end

-- Frame 1 drifting, 2 charging up, 3 attacking.
function Malice:frame()
  if self.state == 'telegraph' then
    return 2
  elseif self.state == 'attack' then
    return 3
  end
  return 1
end

function Malice:bobOffset()
  return math.sin(self.animationTime * 2.4) * 7
end

function Malice:getHitbox()
  if self.phase == 2 then
    return hitbox('malice_head', 1, self.x, self.y + self:bobOffset(), self.facingLeft)
  end
  return hitbox('malice', self:frame(), self.x, self.y + self:bobOffset(), false)
end

local function livingMinions(enemies)
  local count = 0
  for _, enemy in ipairs(enemies) do
    if enemy.summoned and enemy.alive then
      count = count + 1
    end
  end
  return count
end

function Malice:dismissMinions(enemies)
  for _, enemy in ipairs(enemies or {}) do
    if enemy.summoned then
      enemy.alive = false
    end
  end
end

function Malice:enterPhaseTwo(enemies)
  self.phase = 2
  self.phaseTransitionTimer = MALICE_PHASE_TRANSITION_TIME
  self.projectiles = {}
  self.particles = {}
  self:dismissMinions(enemies)
  self.state, self.stateTimer = 'p2_drift', 0.9
  self.particleTimer, self.afterimageTimer = 0, 0
  self.chargePauseTimer, self.chargeDashIndex = 0, 0
  for index = 1, 36 do
    local angle = math.random() * math.pi * 2
    local speed = randomBetween(90, 260)
    local life = randomBetween(0.35, 0.75)
    self.particles[#self.particles + 1] = {
      worldX = self.x, worldY = self.y + self:bobOffset(),
      velocityX = math.cos(angle) * speed, velocityY = math.sin(angle) * speed,
      life = life, maxLife = life, size = math.random(2, 5) * 2,
      crimson = math.random() < 0.65,
    }
  end
end

function Malice:fireShot(angle, speed, kind)
  self.projectiles[#self.projectiles + 1] = {
    x = self.x, y = self.y + 10,
    velocityX = math.cos(angle) * speed, velocityY = math.sin(angle) * speed,
    radius = kind == 'shadow_orb' and 12 or SHOT_RADIUS,
    damage = SHOT_DAMAGE, kind = kind or 'blood', age = 0, alive = true,
  }
end

function Malice:fireFan(player, speed, kind)
  local aim = math.atan2(player.y - (self.y + 10), player.x - self.x)
  for index = 1, SPREAD_COUNT do
    self:fireShot(aim + (index - (SPREAD_COUNT + 1) / 2) * SPREAD_ANGLE,
      speed or SPREAD_SPEED, kind)
  end
end

function Malice:fireShadowRing()
  for index = 0, 15 do
    self:fireShot(index / 16 * math.pi * 2, 240, 'shadow_orb')
  end
end

function Malice:fireShadowVolley(player)
  local aim = math.atan2(player.y - (self.y + 10), player.x - self.x)
  for index = 1, 5 do
    self:fireShot(aim + (index - 3) * math.rad(12), 330, 'shadow_orb')
  end
end

function Malice:beginCharge(player, world, dashIndex)
  local left, right, top, bottom = roomBounds(world, 96, 96, 96)
  self.chargeDashIndex = dashIndex
  self.chargePauseTimer = 0
  local aimX, aimY = clamp(player.x, left, right), clamp(player.y, top, bottom)
  local aimDirX, aimDirY = toward(self.x, self.y, aimX, aimY)
  self.chargeTargetX = clamp(aimX + aimDirX * 96, left, right)
  self.chargeTargetY = clamp(aimY + aimDirY * 96, top, bottom)
  self.chargeDirX, self.chargeDirY = toward(
    self.x, self.y, self.chargeTargetX, self.chargeTargetY)
  if math.abs(self.chargeDirX) > 0.01 then
    self.facingLeft = self.chargeDirX < 0
  end
  self.state, self.stateTimer = 'p2_charge', 0
end

-- A ring with one shot aimed straight at the player.
function Malice:fireBurst(player)
  local aim = math.atan2(player.y - (self.y + 10), player.x - self.x)
  for index = 0, BURST_COUNT - 1 do
    self:fireShot(aim + index / BURST_COUNT * math.pi * 2, BURST_SPEED)
  end
end

-- 2-3 minions rise around her, never on top of the player, up to MINION_LIMIT alive.
function Malice:summon(player, world, enemies)
  local count = math.min(math.random(2, 3), MINION_LIMIT - livingMinions(enemies))
  local left, right, top, bottom = roomBounds(world, 40)
  for _ = 1, count do
    local x, y
    for _ = 1, 20 do
      local angle = math.random() * math.pi * 2
      local distance = randomBetween(110, 240)
      x = clamp(self.x + math.cos(angle) * distance, left, right)
      y = clamp(self.y + math.sin(angle) * distance, top, bottom)
      if (x - player.x) ^ 2 + (y - player.y) ^ 2 >= SUMMON_MIN_DISTANCE ^ 2 then
        break
      end
    end
    if (x - player.x) ^ 2 + (y - player.y) ^ 2 < SUMMON_MIN_DISTANCE ^ 2 then
      -- unlucky: use the corner farthest from the player
      x = player.x < (left + right) / 2 and right or left
      y = player.y < (top + bottom) / 2 and bottom or top
    end
    enemies[#enemies + 1] = Minion.new(MINION_TYPES[math.random(#MINION_TYPES)], x, y)
  end
end

function Malice:chooseAttack(enemies)
  -- Summoning needs room for at least two, and never happens twice in a row.
  if self.attack ~= 'summon' and livingMinions(enemies) <= MINION_LIMIT - 2
      and math.random() < SUMMON_CHANCE then
    return 'summon'
  end
  return math.random() < 0.5 and 'spread' or 'burst'
end

function Malice:updateParticles(dt)
  if self.state == 'telegraph' or self.state == 'p2_telegraph' then
    self.particleTimer = (self.particleTimer or 0) + dt
    while self.particleTimer >= 0.015 do
      self.particleTimer = self.particleTimer - 0.015
      local angle = math.random() * math.pi * 2
      local distance = randomBetween(90, 160)
      local life = randomBetween(0.25, 0.45)
      self.particles[#self.particles + 1] = {
        offsetX = math.cos(angle) * distance, offsetY = math.sin(angle) * distance,
        life = life, maxLife = life, size = math.random(2, 4) * 2,
        crimson = math.random() < 0.55,
      }
    end
  elseif self.state == 'p2_charge' and (self.chargePauseTimer or 0) <= 0 then
    self.afterimageTimer = (self.afterimageTimer or 0) + dt
    while self.afterimageTimer >= 0.035 do
      self.afterimageTimer = self.afterimageTimer - 0.035
      local life = randomBetween(0.18, 0.32)
      self.particles[#self.particles + 1] = {
        worldX = self.x, worldY = self.y + self:bobOffset(),
        velocityX = randomBetween(-35, 35), velocityY = randomBetween(-35, 35),
        life = life, maxLife = life, size = math.random(3, 6) * 2,
        crimson = math.random() < 0.75,
      }
    end
  end
  for index = #self.particles, 1, -1 do
    local particle = self.particles[index]
    particle.life = particle.life - dt
    if particle.worldX then
      particle.worldX = particle.worldX + particle.velocityX * dt
      particle.worldY = particle.worldY + particle.velocityY * dt
      particle.velocityX, particle.velocityY =
        particle.velocityX * math.exp(-1.5 * dt), particle.velocityY * math.exp(-1.5 * dt)
    end
    if particle.life <= 0 then
      table.remove(self.particles, index)
    end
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

function Malice:updateShots(dt, player, world)
  local left, right, top, bottom = roomBounds(world, 0)
  for index = #self.projectiles, 1, -1 do
    local shot = self.projectiles[index]
    shot.age = shot.age + dt
    shot.x = shot.x + shot.velocityX * dt
    shot.y = shot.y + shot.velocityY * dt
    if touching(shot, player, shot.radius) then
      player:takeDamage(shot.damage or SHOT_DAMAGE, 'boss')
      shot.alive = false
    elseif shot.age >= SHOT_LIFETIME or shot.x < left or shot.x > right
        or shot.y < top or shot.y > bottom or hitsSolid(shot, world.solidObstacles) then
      shot.alive = false
    end
    if shot.alive == false then
      table.remove(self.projectiles, index)
    end
  end
end

-- `enemies` is main.lua's live enemy list; summoned minions are added to it.
function Malice:update(dt, player, world, enemies)
  self.armorLoad = math.max(0, (self.armorLoad or 0) - MALICE_ARMOR_DECAY * dt)
  self.phaseTransitionTimer = math.max(0, (self.phaseTransitionTimer or 0) - dt)
  if self.health <= 0 then
    self.alive = false
  end
  if not self.alive then -- her shots and shadows go with her
    self.projectiles, self.particles = {}, {}
    self:dismissMinions(enemies)
    return
  end

  if not self.started then
    self.started = true
    if (player.x - self.x) ^ 2 + (player.y - self.y) ^ 2 < MALICE_SAFE_START ^ 2 then
      -- The player came in next to her: start across the room instead.
      local left, right = roomBounds(world, 220)
      self.x = player.x < world.width / 2 and right or left
    end
    self.targetX, self.targetY = self.x, self.y
  end

  self.age = self.age + dt
  self.animationTime = self.animationTime + dt
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  self.stateTimer = (self.stateTimer or 0) - dt

  if self.phase ~= 2 and self.health <= self.maxHealth * 0.5 then
    self:enterPhaseTwo(enemies)
  end

  if self.phase == 2 then
    if self.state == 'p2_drift' then
      local left, right, top, bottom = roomBounds(world, 96, 96, 96)
      local dirX, dirY = toward(self.x, self.y, player.x, player.y)
      self.x = clamp(self.x + dirX * 135 * dt, left, right)
      self.y = clamp(self.y + dirY * 135 * dt, top, bottom)
      if math.abs(dirX) > 0.01 then
        self.facingLeft = dirX < 0
      end
      if self.stateTimer <= 0 then
        self.state, self.stateTimer = 'p2_telegraph', 0.55
        self.particleTimer = 0
      end
    elseif self.state == 'p2_telegraph' then
      if self.stateTimer <= 0 then
        self:beginCharge(player, world, 1)
      end
    elseif self.state == 'p2_charge' then
      if (self.chargePauseTimer or 0) > 0 then
        self.chargePauseTimer = math.max(0, self.chargePauseTimer - dt)
        if self.chargePauseTimer <= 0 then
          self:beginCharge(player, world, 2)
        end
      else
        local left, right, top, bottom = roomBounds(world, 96, 96, 96)
        local _, _, distance = toward(self.x, self.y, self.chargeTargetX, self.chargeTargetY)
        local step = math.min(distance, MALICE_CHARGE_SPEED * dt)
        local nextX = self.x + self.chargeDirX * step
        local nextY = self.y + self.chargeDirY * step
        local clampedX = clamp(nextX, left, right)
        local clampedY = clamp(nextY, top, bottom)
        local hitBoundary = clampedX ~= nextX or clampedY ~= nextY
        self.x, self.y = clampedX, clampedY
        if math.abs(self.chargeDirX) > 0.01 then
          self.facingLeft = self.chargeDirX < 0
        end
        if distance <= step or hitBoundary then
          if self.chargeDashIndex == 1 then
            self.chargePauseTimer = MALICE_CHARGE_PAUSE
          else
            self.state, self.stateTimer = 'p2_burst', 0.32
            self:fireShadowRing()
          end
        end
      end
    elseif self.state == 'p2_burst' then
      if self.stateTimer <= 0 then
        self:fireShadowVolley(player)
        self.state, self.stateTimer = 'p2_drift', randomBetween(1.1, 1.7)
      end
    else
      self.state, self.stateTimer = 'p2_drift', randomBetween(1.1, 1.7)
    end
  elseif self.state == 'drift' then
    local left, right, top, bottom = roomBounds(world, 110, 120, 150)
    local dirX, dirY, distance = toward(self.x, self.y, self.targetX, self.targetY)
    if distance < 12 then
      self.targetX = randomBetween(left, right)
      self.targetY = randomBetween(top, bottom)
    else
      local step = math.min(distance, MALICE_DRIFT_SPEED * dt)
      self.x, self.y = self.x + dirX * step, self.y + dirY * step
    end
    if self.stateTimer <= 0 then
      self.attack = self:chooseAttack(enemies)
      self.state, self.stateTimer = 'telegraph', MALICE_TELEGRAPH_TIME
    end
  elseif self.state == 'telegraph' then
    if self.stateTimer <= 0 then
      self.state, self.stateTimer = 'attack', MALICE_ATTACK_TIME
      if self.attack == 'summon' then
        self:summon(player, world, enemies)
      elseif self.attack == 'burst' then
        self:fireBurst(player)
      else
        self:fireFan(player)
        self.volleyTimer = SECOND_VOLLEY_DELAY
      end
    end
  else
    if self.volleyTimer then
      self.volleyTimer = self.volleyTimer - dt
      if self.volleyTimer <= 0 then
        self.volleyTimer = nil
        self:fireFan(player)
      end
    end
    if self.stateTimer <= 0 then
      self.volleyTimer = nil
      self.state = 'drift'
      self.stateTimer = randomBetween(MALICE_DRIFT_LOW, MALICE_DRIFT_HIGH)
    end
  end

  self:updateParticles(dt)
  self:updateShots(dt, player, world)
  if self.age > MALICE_CONTACT_GRACE and touching(self, player, MALICE_CONTACT_RADIUS) then
    player:takeDamage(nil, 'boss')
  end
end

function Malice:draw(camera)
  local x, y = self.x - camera.x, self.y - camera.y
  local bob = self:bobOffset()
  local alpha, shake = 1, 0
  if self.deathSequence then
    local remaining = self.deathSequence.timer / self.deathSequence.duration
    alpha, shake = remaining, math.random(-4, 4)
  end

  love.graphics.setColor(0, 0, 0, 0.28 * alpha)
  love.graphics.ellipse('fill', math.floor(x), math.floor(y + (self.phase == 2 and 84 or 122)),
    self.phase == 2 and 48 or 62 - bob, 14)

  love.graphics.setColor(1, 1, 1, alpha)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / HIT_FLASH_TIME))
  end
  if self.phase == 2 then
    local sheet = SHEETS.malice_head
    local pulse = math.sin(self.animationTime * 5.2)
    local scaleX, scaleY = 1 + pulse * 0.025, 1 - pulse * 0.025
    if self.state == 'p2_telegraph' then
      local telegraph = 1 - clamp(self.stateTimer / 0.55, 0, 1)
      scaleX, scaleY = scaleX * (1 + 0.045 * telegraph), scaleY * (1 - 0.09 * telegraph)
    elseif self.state == 'p2_charge' and (self.chargePauseTimer or 0) <= 0 then
      scaleX, scaleY = scaleX * 1.1, scaleY * 0.94
    end
    if sheet.image then
      local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
      draw(sheet.image, sheet.quads[1], math.floor(x + shake), math.floor(y + bob), 0,
        (self.facingLeft and -1 or 1) * SCALE * scaleX, SCALE * scaleY,
        sheet.width / 2, sheet.height / 2)
    else
      love.graphics.rectangle('fill', math.floor(x + shake - sheet.width * scaleX),
        math.floor(y + bob - sheet.height * scaleY),
        sheet.width * 2 * scaleX, sheet.height * 2 * scaleY)
    end
  else
    drawFrame('malice', self:frame(), x + shake, y + bob)
  end
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end

  for _, particle in ipairs(self.particles) do
    local remaining = particle.life / particle.maxLife
    if particle.crimson then
      love.graphics.setColor(0.72, 0.03, 0.1, 1 - remaining * 0.4)
    else
      love.graphics.setColor(0.09, 0.02, 0.06, 1 - remaining * 0.4)
    end
    local particleX, particleY
    if particle.worldX then
      particleX, particleY = particle.worldX - camera.x, particle.worldY - camera.y
    else
      particleX = x + particle.offsetX * remaining
      particleY = y + bob + particle.offsetY * remaining
    end
    love.graphics.rectangle('fill',
      math.floor(particleX - particle.size / 2),
      math.floor(particleY - particle.size / 2), particle.size, particle.size)
  end

  for _, shot in ipairs(self.projectiles) do
    local shotX, shotY = shot.x - camera.x, shot.y - camera.y
    local shadowOrb = shot.kind == 'shadow_orb'
    love.graphics.setColor(shadowOrb and 0.12 or 0.35, 0, shadowOrb and 0.08 or 0.04, 0.55)
    love.graphics.circle('fill', math.floor(shotX - shot.velocityX * 0.035),
      math.floor(shotY - shot.velocityY * 0.035), shot.radius - 3)
    love.graphics.setColor(shadowOrb and 0.1 or 0.22, 0, shadowOrb and 0.06 or 0.03, 1)
    love.graphics.circle('fill', math.floor(shotX), math.floor(shotY), shot.radius + 2)
    love.graphics.setColor(shadowOrb and 0.55 or 0.76, 0.03, shadowOrb and 0.42 or 0.09, 1)
    love.graphics.circle('fill', math.floor(shotX), math.floor(shotY), shot.radius)
    love.graphics.setColor(1, 0.42, 0.4, 1)
    love.graphics.circle('fill', math.floor(shotX - 3), math.floor(shotY - 3), 3)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

----------------------------------------------------------------------
-- Saving a fight in progress
----------------------------------------------------------------------

local MINION_SAVE_FIELDS = { 'kind', 'x', 'y', 'health' }

-- Summoned minions aren't in the room's own enemy list, so they are saved separately.
function Attic.packMinions(enemies)
  local packed = {}
  for _, enemy in ipairs(enemies) do
    if enemy.summoned and enemy.alive then
      local entry = {}
      for _, field in ipairs(MINION_SAVE_FIELDS) do
        entry[field] = enemy[field]
      end
      packed[#packed + 1] = entry
    end
  end
  return packed
end

function Attic.restoreMinions(packed, enemies)
  for _, entry in ipairs(packed or {}) do
    if MINION_KINDS[entry.kind] then
      local minion = Minion.new(entry.kind, entry.x, entry.y)
      minion.health = entry.health or minion.health
      enemies[#enemies + 1] = minion
    end
  end
end

return Attic
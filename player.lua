-- Player movement and animation state.
local Atlas = require('atlas') -- only read for the loaded sheet's side-walk range
local Player = {}
Player.__index = Player

-- Item-driven transformations. An evolution is active while the player owns the
-- item (matched by items.xml id or name). Costume and projectile art live in
-- renderer.lua, keyed by the same evolution name.
Player.EVOLUTIONS = {
  burnt_chilli = {
    itemId = 1,
    itemName = 'Burnt Chilli',
    damageBonus = 0,       -- flat, added before the multiplier
    damageMultiplier = 1.3, -- applied to the total
  },
  -- Playdough Shotgun: x1.9 damage, and each shot is a 5-pellet cone (main.lua's
  -- View.fireShotgun) whose pellets deal 0.5x damage each.
  playdough_shotgun = {
    itemId = 7,
    itemName = 'Playdough Shotgun',
    damageMultiplier = 1.9,
    pelletDamageMultiplier = 0.5,
  },
}

-- Costume-only items: no stat changes here, renderer.lua just reads the flag.
local COLD_SWEAT = { itemId = 31, itemName = 'Cold Sweat' }

-- Matthew fires 2.75 sweat shots a second before fire-rate items.
Player.BASE_SHOTS_PER_SECOND = 2.75
Player.MAX_SHOTS_PER_SECOND = 5.25
-- Base move speed in px/s. The HUD shows it as 1.00.
Player.BASE_SPEED = 350
Player.SPEED_SCALE = Player.BASE_SPEED
-- Base range in px: 6.50 tiles of 64 px (Repentance's 6.50). The HUD shows tiles.
Player.RANGE_TILE = 64
Player.BASE_RANGE = 416
Player.MIN_SPEED = 0.4
Player.MIN_MAX_HEALTH = 20
Player.MAX_MAX_HEALTH = 200

-- Full-body hurt sequence, played in order. Every step draws the same 32x48
-- hurt frame; `shape` stretches or squishes it at draw time (renderer.lua, feet
-- stay planted) and `flash` tints it. nil means unchanged.
Player.HURT_STEP_SECONDS = 0.05
Player.HURT_FINAL_FRAMES = 2 -- the last (untinted) hurt frame lasts this many frames at 60 fps
Player.HURT_SHAPES = { -- multipliers on the normal sprite scale
  stretch = { x = 0.85, y = 1.2 },  -- taller and thinner
  squish = { x = 1.2, y = 0.75 },   -- shorter and wider
}
Player.HURT_STEPS = {
  { shape = 'stretch', flash = 'red' },
  { shape = 'stretch', flash = 'white' },
  { shape = 'squish', flash = 'yellow' },
  { shape = 'squish', flash = 'red' },
  { flash = 'white' },
  { shape = 'squish', flash = 'yellow' },
  { duration = Player.HURT_FINAL_FRAMES / 60 }, -- untinted, unscaled; then the blink starts
}
Player.HURT_DURATION = 0
for _, step in ipairs(Player.HURT_STEPS) do
  step.duration = step.duration or Player.HURT_STEP_SECONDS
  Player.HURT_DURATION = Player.HURT_DURATION + step.duration
end

-- Death: the slumped frame stays at least this long (main.lua also waits for the
-- death sound and some of the death loop), with a red flash on the way in only.
Player.DEATH_DURATION = 1.0
Player.DEATH_FLASH_SECONDS = 0.08

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(value, maximum))
end

local function getSpeedCap(player)
  return player.baseSpeed * 2
end

-- Damage as shown anywhere (HUD, character select, pause menu, victory screen): the
-- exact value, never rounded to tenths; only trailing zeros go (3, 2.5, 7.6, 11.4).
-- `signed` adds a + to positive numbers (stat changes).
function Player.formatDamage(value, signed)
  value = tonumber(value) or 0
  local text = string.format('%.2f', value) -- Found HUD style: always 2 decimals
  if text == '-0.00' then
    text = '0.00'
  end
  if signed and value > 0 then
    text = '+' .. text
  end
  return text
end

function Player.new(config)
  config = config or {}

  local player = {
    x = config.startX or 800,
    y = config.startY or 600,
    width = config.width or 64,
    height = config.height or 64,
    speed = config.speed or Player.BASE_SPEED,
    baseSpeed = config.speed or Player.BASE_SPEED,
    acceleration = config.acceleration or 16, -- Controls slippery drift (lower = more slide)
    frameSpeed = config.frameSpeed or 0.08,
    blinkDuration = config.blinkDuration or 0.12,
    blinkInterval = config.blinkInterval or 2.5,
    pickupItem = nil,       -- item definition held overhead during a pickup
    pickupTime = 0,
    pickupBounceDuration = config.pickupBounceDuration or 0.15, -- pickup_1, then hold pickup_2
    hasCyborg = false,
    hasColdSweat = false,
    hasMomsMug = false,
    hasVitaminGummies = false,

    facing = 'down',
    walkFacing = 'down',
    walkSideways = false, -- sticky: axis of the walk animation (see Player:update)
    headDirection = nil,  -- which way the head looks; nil = follow facing (old saves)
    shootHeadTimer = 0,   -- >0 while shooting, so aim overrides movement for the head
    shootBlinkTimer = 0,
    shootHeadHold = config.shootHeadHold or 0.3,
    moving = false,
    velocityX = 0,
    velocityY = 0,
    animationTime = 0,
    blinkTime = 0,
    nextBlink = config.blinkInterval or 2.5,
    blinking = false,
    damageInvulnerabilityTimer = 0,
    damageInvulnerabilityDuration = config.damageInvulnerabilityDuration or 1,
    isHurt = false,
    hurtDuration = Player.HURT_DURATION,
    hurtAnimationTime = 0,
    deathTime = 0,          -- seconds since death, advanced by main.lua
    sweatShotCooldown = 0,
    sweatShotDelay = config.sweatShotDelay or 1 / Player.BASE_SHOTS_PER_SECOND,
    onShootSweat = config.onShootSweat, 

    -- Stats modified by passive collectibles.
    stats = {
      damage = 3,
      maxHealth = 60, -- 3 full red hearts (20 HP = one heart, 10 HP = a half heart)
      health = 60,
      dollars = 0,
      flames = 1,       -- bombs: placed with E (flame_bombs.lua); every run starts with one
      screwdrivers = 0, -- keys; nothing is locked yet
      luck = 0,
      fireRate = 0,
      range = Player.BASE_RANGE, -- px; sweat shots' maxRange (main.lua)
      size = 1,
    },
    activeEffects = {},
    evolutions = {},
    cyborgRetaliationReady = false,
    currentFloorType = config.currentFloorType or 'basement',
    onDamaged = config.onDamaged,
  }

  return setmetatable(player, Player)
end

function Player:applyItem(item)
  if tonumber(item.id) == 41 then
    self.hasMomsMug = true
  elseif tonumber(item.id) == 42 then
    self.hasVitaminGummies = true
  end
  local effects = item.effects or {}

  for stat, amount in pairs(effects) do
    if stat == 'health' then
      if amount < 0 then
        self:reduceMaxHealth(-amount)
      else
        self:addMaxHealth(amount)
      end
    elseif stat == 'speed' then
      self.speed = math.min(self.speed + amount, getSpeedCap(self))
    elseif self.stats[stat] then
      self.stats[stat] = self.stats[stat] + amount
      if stat == 'flames' or stat == 'screwdrivers' then
        self.stats[stat] = math.max(0, self.stats[stat])
      end
    end
  end

  self:getMaxHealth()

  if item.effect or item.activeEffect then
    table.insert(self.activeEffects, {
      name = item.name,
      description = item.effect or item.activeEffect,
      cooldown = item.cooldown or item.timedCooldown,
    })
  end
end

local function ownsEvolutionItem(inventory, evolution)
  for _, item in ipairs(inventory or {}) do
    local name = type(item.name) == 'string' and item.name:lower() or nil
    if tonumber(item.id) == evolution.itemId or name == evolution.itemName:lower() then
      return true
    end
  end
  return false
end

-- Call every frame with items:getInventoryItems(); the inventory is the single
-- source of truth, so picking an item up by any route (room, shop, deal)
-- transforms Matthew and a new run (new Player) resets it.
function Player:syncEvolutions(inventory)
  for name, evolution in pairs(Player.EVOLUTIONS) do
    self.evolutions[name] = ownsEvolutionItem(inventory, evolution)
  end
  -- Set here so loaded saves, rerolls and lost items all stay correct.
  self.hasColdSweat = ownsEvolutionItem(inventory, COLD_SWEAT)
end

function Player:hasEvolution(name)
  return self.evolutions[name] == true
end

-- Final per-hit damage: (base + flat bonuses) * multipliers.
function Player:getDamage()
  -- bonusDamage / bonusSpeed: temporary boosts (Cultist Oath's Floor Rage, cultist.lua)
  local damage = self.stats.damage + (self.bonusDamage or 0)
  for name, evolution in pairs(Player.EVOLUTIONS) do
    if self.evolutions[name] then
      damage = damage + (evolution.damageBonus or 0)
    end
  end
  local chilliMultiplier = self.evolutions.burnt_chilli
    and (Player.EVOLUTIONS.burnt_chilli.damageMultiplier or 1) or 1
  local vitaminMultiplier = self.hasVitaminGummies and 1.35 or 1
  local damageMultiplier = math.max(chilliMultiplier, vitaminMultiplier)
  for name, evolution in pairs(Player.EVOLUTIONS) do
    if self.evolutions[name] and name ~= 'burnt_chilli' then
      damageMultiplier = damageMultiplier * (evolution.damageMultiplier or 1)
    end
  end
  damage = damage * damageMultiplier
  if self.hasMomsMug then
    damage = damage * 0.35
  end
  return damage
end

-- Damage as it would be without Mom's Mug's 0.35x penalty (used to pick the sweat size
-- tier, so the Mug lowers the tier once, via main.lua, instead of twice). Goes through
-- self:getDamage(), so wrappers such as the character damage bonus still count.
function Player:getDamageIgnoringMug()
  local hadMug = self.hasMomsMug
  self.hasMomsMug = false
  local damage = self:getDamage()
  self.hasMomsMug = hadMug
  return damage
end

function Player:getSpeed()
  local speedCap = getSpeedCap(self)
  self.speed = math.min(self.speed, speedCap)
  local speed = math.min(self.speed + (self.bonusSpeed or 0), speedCap)
  if (self.frostSlowTimer or 0) > 0 then
    speed = speed * 0.65
  end
  return speed
end

function Player:takeDamage(amount, damageClass, floorType)
  self:getMaxHealth()
  if self.damageInvulnerabilityTimer > 0 or self.stats.health <= 0 then
    return false
  end
  local platform = self.temporaryPlatform
  if platform and platform.timer > 0 then
    local offsetX, offsetY = self.x - platform.x, self.y - platform.y
    if offsetX * offsetX + offsetY * offsetY <= platform.radius * platform.radius then
      return false
    end
  end

  local targetFloorType = floorType or self.currentFloorType or 'basement'
  local hearts = damageClass == 'boss' and 1 or 0.5
  if amount ~= nil then
    local numericAmount = tonumber(amount)
    if numericAmount ~= nil then
      if numericAmount <= 1 then
        hearts = numericAmount
      else
        hearts = numericAmount / 20
      end
    end
  end

  if targetFloorType == 'roof' or targetFloorType == 'sky' then
    hearts = math.max(hearts, 1)
  elseif damageClass ~= 'boss' then
    hearts = math.max(hearts, 0.5)
  end

  local healthUnitsPerHeart = 20
  local invulnerabilityDuration = hearts >= 1 and 2 or 1
  if self.onDamaged then
    self.onDamaged(hearts * healthUnitsPerHeart)
  end
  self.stats.health = math.max(0, self.stats.health - hearts * healthUnitsPerHeart)
  self.damageInvulnerabilityDuration = invulnerabilityDuration
  self.damageInvulnerabilityTimer = invulnerabilityDuration
  self.isHurt = true
  self.hurtAnimationTime = 0
  return true
end

function Player:reduceMaxHealth(amount)
  self.stats.maxHealth = clamp(
    self.stats.maxHealth - amount, Player.MIN_MAX_HEALTH, Player.MAX_MAX_HEALTH)
  self.stats.health = math.max(0, math.min(self.stats.health, self.stats.maxHealth))
end

function Player:getMaxHealth()
  self.stats.maxHealth = clamp(
    tonumber(self.stats.maxHealth) or Player.MIN_MAX_HEALTH,
    Player.MIN_MAX_HEALTH,
    Player.MAX_MAX_HEALTH
  )
  self.stats.health = math.max(0,
    math.min(tonumber(self.stats.health) or 0, self.stats.maxHealth))
  return self.stats.maxHealth
end

function Player:addMaxHealth(amount)
  amount = tonumber(amount) or 0
  local currentMaxHealth = self:getMaxHealth()
  self.stats.maxHealth = clamp(
    currentMaxHealth + amount, Player.MIN_MAX_HEALTH, Player.MAX_MAX_HEALTH)
  self.stats.health = math.min(
    self.stats.maxHealth, self.stats.health + math.max(0, amount))
  return self.stats.maxHealth
end

local function blocksFloorHole(startX, startY, endX, endY, playerRadius, holes)
  for _, hole in ipairs(holes or {}) do
    if not hole.teleport then
      local radius = hole.radius + playerRadius
      local moveX, moveY = endX - startX, endY - startY
      local moveLengthSquared = moveX * moveX + moveY * moveY
      local progress = 0
      if moveLengthSquared > 0 then
        progress = clamp(
          ((hole.x - startX) * moveX + (hole.y - startY) * moveY) / moveLengthSquared,
          0,
          1
        )
      end
      local closestX, closestY = startX + moveX * progress, startY + moveY * progress
      local closestOffsetX, closestOffsetY = closestX - hole.x, closestY - hole.y
      local startOffsetX, startOffsetY = startX - hole.x, startY - hole.y
      local endOffsetX, endOffsetY = endX - hole.x, endY - hole.y
      local closestDistanceSquared = closestOffsetX * closestOffsetX
        + closestOffsetY * closestOffsetY
      local startDistanceSquared = startOffsetX * startOffsetX + startOffsetY * startOffsetY
      local endDistanceSquared = endOffsetX * endOffsetX + endOffsetY * endOffsetY
      if closestDistanceSquared < radius * radius
          and (startDistanceSquared >= radius * radius or endDistanceSquared < startDistanceSquared) then
        return true
      end
    end
  end
  return false
end

local function overlapsObstacle(x, y, playerRadius, obstacles)
  for _, obstacle in ipairs(obstacles or {}) do
    local closestX = clamp(x, obstacle.x, obstacle.x + obstacle.width)
    local closestY = clamp(y, obstacle.y, obstacle.y + obstacle.height)
    local offsetX, offsetY = x - closestX, y - closestY
    if offsetX * offsetX + offsetY * offsetY < playerRadius * playerRadius then
      return true
    end
  end
  return false
end

function Player:update(dt, input, world)
  self:getMaxHealth()
  local wasMoving = self.moving
  local previousWalkFacing = self.walkFacing
  local previousWalkSideways = self.walkSideways
  local startX, startY = self.x, self.y
  self.damageInvulnerabilityTimer = math.max(0, self.damageInvulnerabilityTimer - dt)
  self.frostSlowTimer = math.max(0, (self.frostSlowTimer or 0) - dt)
  self.shootHeadTimer = math.max(0, self.shootHeadTimer - dt)
  self.shootBlinkTimer = math.max(0, self.shootBlinkTimer - dt)
  if self.isHurt then
    self.hurtAnimationTime = self.hurtAnimationTime + dt
    if self.hurtAnimationTime >= self.hurtDuration then
      self.isHurt = false
      self.hurtAnimationTime = 0
    end
  end
  if self.temporaryPlatform then
    self.temporaryPlatform.timer = self.temporaryPlatform.timer - dt
    if self.temporaryPlatform.timer <= 0 then
      self.temporaryPlatform = nil
    end
  end
  local directionX = 0
  local directionY = 0

  if input.left then directionX = directionX - 1 end
  if input.right then directionX = directionX + 1 end
  if input.up then directionY = directionY - 1 end
  if input.down then directionY = directionY + 1 end

  local directionLength = math.sqrt(directionX * directionX + directionY * directionY)
  self.moving = directionLength > 0

  -- Calculate target velocity based on input
  local targetVx = 0
  local targetVy = 0
  if directionLength > 0 then
    directionX = directionX / directionLength
    directionY = directionY / directionLength
    local speed = self:getSpeed()
    targetVx = directionX * speed
    targetVy = directionY * speed
  end

  -- Smoothly slide (interpolate) velocity toward target velocity for the drift effect
  local accel = self.acceleration or 12
  self.velocityX = self.velocityX + (targetVx - self.velocityX) * math.min(1, accel * dt)
  self.velocityY = self.velocityY + (targetVy - self.velocityY) * math.min(1, accel * dt)

  local nextX = self.x + self.velocityX * dt
  local nextY = self.y + self.velocityY * dt
  local holePlayerRadius = math.min(self.width, self.height) / 2
  if blocksFloorHole(
      self.x, self.y, nextX, self.y, holePlayerRadius, world.floorHoles
    ) then
    nextX = self.x
  end
  if blocksFloorHole(
      nextX, self.y, nextX, nextY, holePlayerRadius, world.floorHoles
    ) then
    nextY = self.y
  end
  if overlapsObstacle(nextX, self.y, holePlayerRadius, world.solidObstacles) then
    nextX = self.x
  end
  if overlapsObstacle(nextX, nextY, holePlayerRadius, world.solidObstacles) then
    nextY = self.y
  end
  self.x = nextX
  self.y = nextY

  if self.moving then
    -- Rebirth / Repentance: diagonals use the vertical walk; only a mostly
    -- sideways direction uses walk_right_* (mirrored by walkFacing).
    local sideways = math.abs(directionX) > math.abs(directionY)

    local movementFacing
    if sideways then
      movementFacing = directionX < 0 and 'left' or 'right'
    else
      movementFacing = directionY < 0 and 'up' or 'down'
    end
    self.facing = movementFacing
    self.walkFacing = movementFacing
    self.walkSideways = sideways

    if not wasMoving or self.walkFacing ~= previousWalkFacing
        or self.walkSideways ~= previousWalkSideways then
      self.animationTime = 0
    end
  elseif wasMoving then
    self.animationTime = 0
  end

  -- The head faces forward (south) while moving or standing still; it only turns
  -- left / right / up while attacking (aimHead sets shootHeadTimer).
  if self.shootHeadTimer <= 0 then
    self.headDirection = 'down'
  end

  local halfWidth = self.width / 2
  local halfHeight = self.height / 2
  -- Stop at the inner face of the walls (world.wall px thick), not the room edge.
  local wall = world.wall or 0
  self.x = clamp(self.x, halfWidth + wall, world.width - halfWidth - wall)
  self.y = clamp(self.y, halfHeight + wall, world.height - halfHeight - wall)

  -- The walk cycle follows the distance really covered (measured after obstacles and
  -- walls), so pushing against something is a slow shuffle, not a run in place.
  local fullStep = self.moving and self:getSpeed() * dt or 0
  if fullStep > 0 then
    local movedX, movedY = self.x - startX, self.y - startY
    local actualMoved = math.sqrt(movedX * movedX + movedY * movedY)
    self.animationTime = self.animationTime
      + dt * math.max(0.25, math.min(1, actualMoved / fullStep))
  end

  if world.camera then
    local camera = world.camera
    camera.x = clamp(self.x - camera.width / 2, 0, math.max(0, world.width - camera.width))
    camera.y = clamp(self.y - camera.height / 2, 0, math.max(0, world.height - camera.height))
  end

  self:updateBlink(dt)

  self.sweatShotCooldown = math.max(0, self.sweatShotCooldown - dt)
end

-- The stat-based fire rate is capped before any temporary burst effects are applied.
function Player:getShotsPerSecond()
  local baseRate = (1 / self.sweatShotDelay) + (self.stats.fireRate or 0)
  local rate = clamp(baseRate, 0.5, Player.MAX_SHOTS_PER_SECOND)
  if self.hasMomsMug then
    return clamp(rate * 2.5, 0.5, 10.5)
  end
  return rate
end

function Player:getFireCooldown()
  return 1 / self:getShotsPerSecond()
end

-- Existing combat and UI call sites use these names.
function Player:getShotCooldown()
  return self:getFireCooldown()
end

function Player:getAttackSpeed()
  return self:getShotsPerSecond()
end

-- Shooting (sweat or Remote swing) turns `facing` (used for aiming, the held item
-- and the idle pose) and the head toward the aim, and keeps the head there while
-- attacks keep coming. It never touches `walkFacing`, which alone decides which way
-- the walking body is mirrored (renderer.lua), so walking one way while shooting
-- the other does not flip the body backward.
function Player:aimHead(directionX, directionY)
  if math.abs(directionX) > math.abs(directionY) then
    self.facing = directionX < 0 and 'left' or 'right'
  else
    self.facing = directionY < 0 and 'up' or 'down'
  end
  self.headDirection = self.facing
  self.shootHeadTimer = self.shootHeadHold
end

-- The head side view is mirrored only when looking left.
function Player:isHeadMirrored()
  return (self.headDirection or self.facing) == 'left'
end

function Player:shootSweat(directionX, directionY)
  if type(directionX) == 'string' then
    local directions = {
      up = { 0, -1 },
      down = { 0, 1 },
      left = { -1, 0 },
      right = { 1, 0 },
    }
    local direction = directions[directionX]
    if not direction then
      return false
    end
    directionX, directionY = direction[1], direction[2]
  end
  if type(directionX) ~= 'number' or type(directionY) ~= 'number'
      or directionX == 0 and directionY == 0 then
    return false
  end

  local directionLength = math.sqrt(directionX * directionX + directionY * directionY)
  directionX = directionX / directionLength
  directionY = directionY / directionLength
  self:aimHead(directionX, directionY)

  if self.sweatShotCooldown > 0 or self.stats.health <= 0 or not self.onShootSweat then
    return false
  end

  self.sweatShotCooldown = self:getShotCooldown()
  self.shootBlinkTimer = 0.14
  self.onShootSweat(directionX, directionY)
  return true
end

function Player:updateBlink(dt)
  if self.blinking then
    self.blinkTime = self.blinkTime + dt
    if self.blinkTime >= self.blinkDuration then
      self.blinking = false
      self.blinkTime = 0
      self.nextBlink = self.blinkInterval * (0.7 + math.random() * 0.6)
    end
  else
    self.nextBlink = self.nextBlink - dt
    if self.nextBlink <= 0 then
      self.blinking = true
      self.blinkTime = 0
    end
  end
end

-- Item pickup pose: pickup_1 (bounce) then pickup_2 (arms raised) while the
-- collected item floats over the head. main.lua starts/ends it with the pickup.
function Player:startPickup(item)
  self.pickupItem = item
  self.pickupTime = 0
end

function Player:updatePickup(dt)
  if self.pickupItem then
    self.pickupTime = self.pickupTime + dt
  end
end

function Player:endPickup()
  self.pickupItem = nil
  self.pickupTime = 0
end

function Player:isPickingUp()
  return self.pickupItem ~= nil
end

function Player:isDead()
  return self.stats.health <= 0
end

-- The full-body pose that replaces head + body right now: frame name, flash
-- colour ('red' / 'white' / 'yellow' / nil) and hurt shape (HURT_SHAPES entry or
-- nil). Returns nil when not hurt or dead.
-- Sheets without full-body art (see atlas.lua) only use the flash colour.
function Player:getPose()
  if self:isDead() then
    local flash = (self.deathTime or 0) < Player.DEATH_FLASH_SECONDS and 'red' or nil
    return 'death_full', flash
  end
  if not self.isHurt or self.pickupItem then
    return nil
  end

  local current = Player.HURT_STEPS[#Player.HURT_STEPS]
  local stepEnd = 0
  for _, step in ipairs(Player.HURT_STEPS) do
    stepEnd = stepEnd + step.duration
    if self.hurtAnimationTime < stepEnd then
      current = step
      break
    end
  end
  return 'hurt_full', current.flash, Player.HURT_SHAPES[current.shape]
end

local WALK_FORWARD_FRAMES = 8 -- walk_forward_0..7

-- Side walk: the loaded sheet says which frames loop (atlas.lua). On the 9-cell sheet
-- walk_right_0 is the idle pose only and the loop is walk_right_1..8; older sheets
-- loop 0..6. Falls back to 0..6 if the atlas has not loaded yet.
local function sideWalkRange()
  local first, last = Atlas.sideWalkFirst, Atlas.sideWalkLast
  if type(first) ~= 'number' or type(last) ~= 'number' or last < first then
    return 0, 6
  end
  return first, last
end

function Player:getBodyFrame()
  if self.pickupItem then
    return self.pickupTime < self.pickupBounceDuration and 'pickup_1' or 'pickup_2'
  end

  -- Standing still he always faces the camera, like Isaac.
  if not self.moving then
    return 'walk_forward_0'
  end

  local sideways = self.walkSideways == true
  local prefix = sideways and 'walk_right_' or 'walk_forward_'

  -- Strip sheets: hurt and dead bodies stand still and only the head changes.
  -- (The grid sheet draws a full-body pose instead, see getPose.)
  if self.isHurt or self:isDead() then
    return prefix .. '0'
  end

  local first, count = 0, WALK_FORWARD_FRAMES
  if sideways then
    local last
    first, last = sideWalkRange()
    count = last - first + 1
  end
  local cycleDuration = self.frameSpeed * count
  local cycleTime = self.animationTime % cycleDuration
  local frameIndex = first + math.min(count - 1, math.floor(cycleTime / self.frameSpeed))
  return prefix .. frameIndex
end

function Player:getHeadFrame()
  if self.pickupItem then
    return 'pickup_head'
  end
  if self:isDead() then
    return 'death_head'
  end
  if self.isHurt then
    return 'hurt_head'
  end

  local direction = self.headDirection or self.facing
  local frame = 'head_forward'
  if direction == 'up' then
    frame = 'head_back'
  elseif direction == 'left' or direction == 'right' then
    frame = 'head_right' -- the renderer mirrors it for 'left'
  end

  -- Periodic blink only; shooting never triggers it.
  if self.blinking then
    frame = frame .. '_blink'
  end

  return frame
end

return Player
local ElementalTwins = {}
ElementalTwins.__index = ElementalTwins

local ICE, FIRE = 'ice', 'fire'
local MAX_HEALTH = 200
local SWITCH_HEALTH = 40
local HIT_RADIUS = 54
local PROJECTILE_RADIUS = 10
local PROJECTILE_DAMAGE = 10
local FROST_RADIUS = 82
local FROST_DURATION = 4
local SWAP_DURATION = 0.25
local HIT_FLASH_DURATION = 0.11
local ICE_WINDUP, FIRE_WINDUP = 0.55, 0.55
local LAUNCH_STRETCH_DURATION = 0.34
local ICE_ATTACK_INTERVAL, FIRE_ATTACK_INTERVAL = 2.4, 2.8
local FIRE_DASH_DURATION = 0.5
local FLAME_BOMB_DAMAGE = 15
local swapSounds = {}

local function loadSound(path)
  local ok, source = pcall(love.audio.newSource, path, 'static')
  if ok then
    return source
  end
  print('Could not load Elemental Twins sound ' .. path .. ': ' .. tostring(source))
end

local function playSwapSound(twin)
  local path = twin == FIRE and 'resources/sfx/flame_explode.wav'
    or 'resources/sfx/ice_freezing.wav'
  local source = swapSounds[path]
  if source == nil then
    source = loadSound(path) or false
    swapSounds[path] = source
  end
  if source then
    source:stop()
    source:play()
  end
end

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
end

local function overlapsSolid(x, y, radius, solids)
  for _, rect in ipairs(solids or {}) do
    local nearestX = clamp(x, rect.x, rect.x + rect.width)
    local nearestY = clamp(y, rect.y, rect.y + rect.height)
    local dx, dy = x - nearestX, y - nearestY
    if dx * dx + dy * dy < radius * radius then
      return true
    end
  end
  return false
end

local function addEffectParticle(self, x, y, angle, speed, life)
  self.effectParticles[#self.effectParticles + 1] = {
    x = x,
    y = y,
    vx = math.cos(angle) * speed,
    vy = math.sin(angle) * speed,
    life = life,
    maxLife = life,
    twin = self.activeTwin,
  }
end

function ElementalTwins.new(world)
  local spawnX, spawnY = world.width / 2, world.height * 0.68
  return setmetatable({
    kind = 'elemental_twins',
    world = world,
    x = spawnX,
    y = spawnY,
    width = 160,
    height = 160,
    radius = HIT_RADIUS,
    health = MAX_HEALTH,
    maxHealth = MAX_HEALTH,
    alive = true,
    activeTwin = ICE,
    switchCount = 0,
    nextSwitchHealth = MAX_HEALTH - SWITCH_HEALTH,
    hitFlashTimer = 0,
    swapTimer = 0,
    swapFlashTimer = 0,
    attackTimer = 1.35,
    windupTimer = 0,
    launchStretchTimer = 0,
    dashTimer = 0,
    dashX = 0,
    dashY = 0,
    contactCooldown = 0,
    animationTime = 0,
    moving = false,
    scaleX = 1,
    scaleY = 1,
    projectiles = {},
    frostPatches = {},
    effectParticles = {},
  }, ElementalTwins)
end

function ElementalTwins:isInvulnerable()
  return not self.alive or self.swapTimer > 0
end

function ElementalTwins:getTargets()
  if self.alive then
    return { self }
  end
  return {}
end

function ElementalTwins:touchesPlayer(player)
  local dx, dy = player.x - self.x, player.y - self.y
  local reach = self.radius + math.min(player.width, player.height) * 0.38
  return dx * dx + dy * dy <= reach * reach
end

function ElementalTwins:beginSwap()
  self.swapTimer = SWAP_DURATION
  self.swapFlashTimer = SWAP_DURATION
  self.windupTimer = 0
  self.launchStretchTimer = 0
  self.dashTimer = 0
  self.moving = false
  self.scaleX, self.scaleY = 0.8, 1.28
  self.attackTimer = self.activeTwin == ICE and ICE_ATTACK_INTERVAL or FIRE_ATTACK_INTERVAL
  playSwapSound(self.activeTwin)
  for index = 1, 12 do
    addEffectParticle(self, self.x, self.y - 36,
      (index - 1) * math.pi * 2 / 12, 115 + math.random() * 70, 0.35)
  end
  if self.onScreenShake then
    self.onScreenShake(5)
  end
end

function ElementalTwins:takeDamage(amount)
  if self:isInvulnerable() then
    return false
  end
  self.health = math.max(0, self.health - math.max(0, tonumber(amount) or 0))
  self.hitFlashTimer = HIT_FLASH_DURATION
  if self.health <= 0 then
    self.alive = false
    self.projectiles = {}
    return true
  end
  local crossedThreshold = false
  while self.health <= self.nextSwitchHealth do
    self.activeTwin = self.activeTwin == ICE and FIRE or ICE
    self.switchCount = self.switchCount + 1
    self.nextSwitchHealth = self.nextSwitchHealth - SWITCH_HEALTH
    crossedThreshold = true
  end
  if crossedThreshold then
    self:beginSwap()
  end
  return false
end

function ElementalTwins:fireIceSpread(player)
  self.launchStretchTimer = LAUNCH_STRETCH_DURATION
  local aim = math.atan2(player.y - self.y, player.x - self.x)
  for index = -1, 1 do
    local angle = aim + math.rad(16) * index
    self.projectiles[#self.projectiles + 1] = {
      x = self.x,
      y = self.y - 36,
      vx = math.cos(angle) * 270,
      vy = math.sin(angle) * 270,
      radius = PROJECTILE_RADIUS,
      damage = PROJECTILE_DAMAGE,
      lifetime = 4,
      twin = ICE,
      alive = true,
    }
  end
  self.frostPatches[#self.frostPatches + 1] = {
    x = self.x,
    y = self.y,
    radius = FROST_RADIUS,
    timer = FROST_DURATION,
  }
  if #self.frostPatches > 5 then
    table.remove(self.frostPatches, 1)
  end
end

function ElementalTwins:dropFlameBomb(flames)
  if not flames or type(flames.list) ~= 'table' then
    return
  end
  flames.list[#flames.list + 1] = {
    x = self.x,
    y = self.y + 12,
    state = 'fuse',
    fuse = 1.35,
    age = 0,
    burstAge = 0,
    hostile = true,
    owner = self,
    damage = FLAME_BOMB_DAMAGE,
  }
end

function ElementalTwins:updateProjectiles(dt, player, world)
  for index = #self.projectiles, 1, -1 do
    local projectile = self.projectiles[index]
    projectile.x = projectile.x + projectile.vx * dt
    projectile.y = projectile.y + projectile.vy * dt
    projectile.lifetime = projectile.lifetime - dt
    local dx, dy = player.x - projectile.x, player.y - projectile.y
    local reach = projectile.radius + math.min(player.width, player.height) * 0.35
    if dx * dx + dy * dy <= reach * reach then
      player:takeDamage(projectile.damage, 'boss')
      if projectile.twin == ICE then
        player.frostSlowTimer = math.max(player.frostSlowTimer or 0, 1.2)
      end
      projectile.alive = false
    elseif projectile.lifetime <= 0 or projectile.x < 0 or projectile.x > world.width
        or projectile.y < 0 or projectile.y > world.height
        or overlapsSolid(projectile.x, projectile.y, projectile.radius, world.solidObstacles) then
      projectile.alive = false
    end
    if not projectile.alive then
      table.remove(self.projectiles, index)
    end
  end
end

function ElementalTwins:update(dt, player, world, flames)
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  self.swapTimer = math.max(0, self.swapTimer - dt)
  self.swapFlashTimer = math.max(0, self.swapFlashTimer - dt)
  self.launchStretchTimer = math.max(0, self.launchStretchTimer - dt)
  self.contactCooldown = math.max(0, self.contactCooldown - dt)
  self.animationTime = self.animationTime + dt
  if not self.alive then
    return
  end

  self:updateProjectiles(dt, player, world)
  for index = #self.frostPatches, 1, -1 do
    local patch = self.frostPatches[index]
    patch.timer = patch.timer - dt
    local dx, dy = player.x - patch.x, player.y - patch.y
    if dx * dx + dy * dy <= patch.radius * patch.radius then
      player.frostSlowTimer = math.max(player.frostSlowTimer or 0, 0.12)
    end
    if patch.timer <= 0 then
      table.remove(self.frostPatches, index)
    end
  end
  for index = #self.effectParticles, 1, -1 do
    local particle = self.effectParticles[index]
    particle.x = particle.x + particle.vx * dt
    particle.y = particle.y + particle.vy * dt
    particle.life = particle.life - dt
    if particle.life <= 0 then
      table.remove(self.effectParticles, index)
    end
  end

  if self.swapTimer > 0 then
    self.moving = false
    self.scaleX, self.scaleY = 0.8, 1.28
    return
  end

  local dx, dy = player.x - self.x, player.y - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  local moveX, moveY = 0, 0
  if self.dashTimer > 0 then
    self.dashTimer = math.max(0, self.dashTimer - dt)
    moveX, moveY = self.dashX * 320, self.dashY * 320
  elseif self.windupTimer > 0 then
    self.windupTimer = math.max(0, self.windupTimer - dt)
  elseif self.attackTimer > 0 then
    self.attackTimer = math.max(0, self.attackTimer - dt)
    if distance > 0 then
      local speed = self.activeTwin == ICE and 100 or 135
      moveX, moveY = dx / distance * speed, dy / distance * speed
    end
    if self.attackTimer <= 0 then
      self.windupTimer = self.activeTwin == ICE and ICE_WINDUP or FIRE_WINDUP
    end
  else
    if self.activeTwin == ICE then
      self:fireIceSpread(player)
      self.attackTimer = ICE_ATTACK_INTERVAL
    else
      if distance > 0 then
        self.dashX, self.dashY = dx / distance, dy / distance
      end
      self.launchStretchTimer = LAUNCH_STRETCH_DURATION
      self.dashTimer = FIRE_DASH_DURATION
      self:dropFlameBomb(flames)
      self.attackTimer = FIRE_ATTACK_INTERVAL - FIRE_DASH_DURATION - FIRE_WINDUP
    end
  end

  self.moving = moveX ~= 0 or moveY ~= 0
  if distance > 0 and self.moving then
    self.facingLeft = moveX < 0
  end
  local nextX = clamp(self.x + moveX * dt, self.radius + 16, world.width - self.radius - 16)
  local nextY = clamp(self.y + moveY * dt, self.radius + 16, world.height - self.radius - 16)
  if not overlapsSolid(nextX, self.y, self.radius, world.solidObstacles) then
    self.x = nextX
  end
  if not overlapsSolid(self.x, nextY, self.radius, world.solidObstacles) then
    self.y = nextY
  end

  if self:touchesPlayer(player) and self.contactCooldown <= 0 then
    player:takeDamage(10, 'boss')
    self.contactCooldown = 0.8
  end

  if self.windupTimer > 0 then
    local totalWindup = self.activeTwin == ICE and ICE_WINDUP or FIRE_WINDUP
    local progress = clamp(1 - self.windupTimer / totalWindup, 0, 1)
    local eased = progress < 0.5 and 4 * progress * progress * progress
      or 1 - ((-2 * progress + 2) ^ 3) / 2
    local targetScaleX = self.activeTwin == ICE and 1.24 or 1.32
    local targetScaleY = self.activeTwin == ICE and 0.78 or 0.72
    self.scaleX = 1 + (targetScaleX - 1) * eased
    self.scaleY = 1 + (targetScaleY - 1) * eased
  elseif self.launchStretchTimer > 0 then
    local progress = clamp(1 - self.launchStretchTimer / LAUNCH_STRETCH_DURATION, 0, 1)
    local decay = (1 - progress) * (1 - progress)
      * math.cos(progress * math.pi * 2.5)
    local startScaleX = self.activeTwin == ICE and 0.84 or 0.78
    local startScaleY = self.activeTwin == ICE and 1.20 or 1.28
    self.scaleX = 1 + (startScaleX - 1) * decay
    self.scaleY = 1 + (startScaleY - 1) * decay
  elseif self.dashTimer > 0 then
    self.scaleX, self.scaleY = 1, 1
  else
    local wave = math.sin(self.animationTime * 11)
    if self.activeTwin == FIRE then
      self.scaleX, self.scaleY = 1.015 + wave * 0.115, 1.005 - wave * 0.115
    else
      self.scaleX, self.scaleY = 1.01 + wave * 0.07, 1 - wave * 0.07
    end
  end
end

return ElementalTwins

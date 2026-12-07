local Crawler = {}
Crawler.__index = Crawler

local Wet = require('wet')
local AcidProjectile = require('acid_projectile')
local Spider = require('spider')

local HIT_RADIUS = 42
local WORLD_EDGE = 24
local SHOT_SPEED = 240
local BROOD_FAN_ANGLES = { -0.5, -0.25, 0, 0.25, 0.5 }
local PI2 = math.pi * 2

local function angleOf(y, x)
  if math.atan2 then
    return math.atan2(y, x)
  end
  if x > 0 then
    return math.atan(y / x)
  elseif x < 0 then
    return math.atan(y / x) + (y >= 0 and math.pi or -math.pi)
  end
  return y >= 0 and math.pi / 2 or -math.pi / 2
end

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
end

local function collidesWithWorld(x, y, radius, world)
  local edge = world.wall or WORLD_EDGE
  if x < edge + radius or x > world.width - edge - radius
      or y < edge + radius or y > world.height - edge - radius then
    return true
  end

  for _, obstacle in ipairs(world.solidObstacles or {}) do
    local closestX = clamp(x, obstacle.x, obstacle.x + obstacle.width)
    local closestY = clamp(y, obstacle.y, obstacle.y + obstacle.height)
    local offsetX, offsetY = x - closestX, y - closestY
    if offsetX * offsetX + offsetY * offsetY < radius * radius then
      return true
    end
  end

  for _, hole in ipairs(world.floorHoles or {}) do
    if hole.teleport ~= true and hole.solid ~= false then
      local holeRadius = radius + (hole.radius or 0)
      local offsetX, offsetY = x - hole.x, y - hole.y
      if offsetX * offsetX + offsetY * offsetY < holeRadius * holeRadius then
        return true
      end
    end
  end
  return false
end

local function moveSafely(self, dx, dy, distance, world)
  local moved, hitX, hitY = 0, false, false
  while moved < distance do
    local step = math.min(8, distance - moved)
    local nextX, nextY = self.x + dx * step, self.y + dy * step
    if not collidesWithWorld(nextX, nextY, HIT_RADIUS, world) then
      self.x, self.y = nextX, nextY
    else
      local canMoveX = not collidesWithWorld(nextX, self.y, HIT_RADIUS, world)
      local canMoveY = not collidesWithWorld(self.x, nextY, HIT_RADIUS, world)
      if canMoveX and not canMoveY then
        self.x, hitY = nextX, true
      elseif canMoveY and not canMoveX then
        self.y, hitX = nextY, true
      elseif canMoveX and canMoveY then
        self.x, self.y = nextX, nextY
      else
        hitX, hitY = true, true
        break
      end
      moved = moved + step
      if hitX or hitY then
        break
      end
    end
    moved = moved + step
  end
  return hitX, hitY
end

local function moveTowardPlayer(self, player, distance, world)
  local offsetX, offsetY = player.x - self.x, player.y - self.y
  local targetAngle = angleOf(offsetY, offsetX)
  local candidates = { 0, -0.52, 0.52, -1.05, 1.05, -1.57, 1.57, math.pi }
  local bestAngle, bestAlignment = targetAngle, -math.huge
  for _, offset in ipairs(candidates) do
    local angle = targetAngle + offset
    local testX = self.x + math.cos(angle) * math.min(distance, 8)
    local testY = self.y + math.sin(angle) * math.min(distance, 8)
    if not collidesWithWorld(testX, testY, HIT_RADIUS, world) then
      local alignment = math.cos(offset)
      if alignment > bestAlignment then
        bestAngle, bestAlignment = angle, alignment
      end
    end
  end
  self.facingX, self.facingY = math.cos(bestAngle), math.sin(bestAngle)
  moveSafely(self, self.facingX, self.facingY, distance, world)
end

local function moveBouncing(self, distance, world)
  local moved = 0
  while moved < distance do
    local step = math.min(8, distance - moved)
    local nextX = self.x + math.cos(self.rollAngle) * step
    local nextY = self.y + math.sin(self.rollAngle) * step
    if not collidesWithWorld(nextX, nextY, HIT_RADIUS, world) then
      self.x, self.y = nextX, nextY
    else
      local canMoveX = not collidesWithWorld(nextX, self.y, HIT_RADIUS, world)
      local canMoveY = not collidesWithWorld(self.x, nextY, HIT_RADIUS, world)
      if canMoveX and not canMoveY then
        self.x = nextX
        self.rollAngle = math.pi - self.rollAngle
      elseif canMoveY and not canMoveX then
        self.y = nextY
        self.rollAngle = -self.rollAngle
      else
        self.rollAngle = self.rollAngle + math.pi
      end
      self.bounceCount = self.bounceCount + 1
      if self.bounceCount % 2 == 0 then
        local targetAngle = angleOf(self.targetY - self.y, self.targetX - self.x)
        local difference = (targetAngle - self.rollAngle + math.pi) % PI2 - math.pi
        self.rollAngle = self.rollAngle + clamp(difference, -0.22, 0.22)
      end
    end
    moved = moved + step
  end
end

function Crawler.new(world)
  return setmetatable({
    kind = 'crawler',
    x = world.width / 2,
    y = world.height / 2,
    lastX = world.width / 2,
    lastY = world.height / 2,
    width = 96,
    height = 64,
    health = 140,
    maxHealth = 140,
    lastHealth = 140,
    hitFlashTimer = 0,
    alive = true,
    phase = 1,
    phaseState = 'scuttle',
    stateTimer = 1.35,
    nextAttack = 'dash',
    animationTime = 0,
    entryGraceTimer = 0.75,
    facingX = 1,
    facingY = 0,
    dashX = 1,
    dashY = 0,
    broodShotsRemaining = 0,
    broodShotTimer = 0,
    rollAngle = math.pi / 4,
    rotation = 0,
    bounceCount = 0,
    transitionTimer = 0,
    chitinParticles = {},
    onScreenShake = nil,
  }, Crawler)
end

function Crawler:placeFromEntry(entryX, entryY, world)
  local preferredAngle = angleOf(world.height / 2 - entryY, world.width / 2 - entryX)
  local bestX, bestY, bestDistance = self.x, self.y, -1
  local edge = world.wall or WORLD_EDGE
  for _, distance in ipairs({ 280, 320, 360 }) do
    for index = 0, 31 do
      local angle = preferredAngle + index * PI2 / 32
      local x = clamp(entryX + math.cos(angle) * distance, edge + HIT_RADIUS,
        world.width - edge - HIT_RADIUS)
      local y = clamp(entryY + math.sin(angle) * distance, edge + HIT_RADIUS,
        world.height - edge - HIT_RADIUS)
      local fromEntryX, fromEntryY = x - entryX, y - entryY
      local fromEntry = math.sqrt(fromEntryX * fromEntryX + fromEntryY * fromEntryY)
      if fromEntry >= 260 and fromEntry > bestDistance
          and not collidesWithWorld(x, y, HIT_RADIUS, world) then
        bestX, bestY, bestDistance = x, y, fromEntry
      end
    end
  end
  self.x, self.y = bestX, bestY
  self.lastX, self.lastY = bestX, bestY
  self.entryGraceTimer = 0.75
end

function Crawler:touchesPlayer(player)
  if self.entryGraceTimer > 0 then
    return false
  end
  local offsetX, offsetY = player.x - self.x, player.y - self.y
  local reach = HIT_RADIUS + math.max(player.width or 32, player.height or 32) * 0.3
  return offsetX * offsetX + offsetY * offsetY <= reach * reach
end

function Crawler:beginFinalPhase()
  if self.phase >= 2 then
    return
  end
  self.phase = 2
  self.phaseState = 'transition'
  self.transitionTimer = 0.45
  self.stateTimer = 0
  self.chitinParticles = {}
  for index = 1, 18 do
    local angle = (index - 1) * PI2 / 18 + math.random() * 0.15
    local speed = 80 + math.random() * 150
    self.chitinParticles[index] = {
      x = self.x,
      y = self.y,
      vx = math.cos(angle) * speed,
      vy = math.sin(angle) * speed,
      timer = 0.45,
    }
  end
  if self.onScreenShake then
    self.onScreenShake(12)
  end
end

local function beginAttack(self, player)
  if self.nextAttack == 'dash' then
    local distanceX, distanceY = player.x - self.x, player.y - self.y
    local distance = math.sqrt(distanceX * distanceX + distanceY * distanceY)
    if distance > 0 then
      self.dashX, self.dashY = distanceX / distance, distanceY / distance
    else
      self.dashX, self.dashY = 1, 0
    end
    self.dashTargetX, self.dashTargetY = player.x, player.y
    self.phaseState = 'dash_telegraph'
    self.stateTimer = 0.45
    self.nextAttack = 'brood'
  else
    self.phaseState = 'brood_telegraph'
    self.stateTimer = 0.65
    self.broodShotsRemaining = #BROOD_FAN_ANGLES
    self.broodShotTimer = 0.38
    self.nextAttack = 'dash'
  end
end

local function fireBroodVolley(self, player, projectiles)
  local targetAngle = angleOf(player.y - self.y, player.x - self.x)
  for _, spread in ipairs(BROOD_FAN_ANGLES) do
    local projectile = AcidProjectile.new(self.x, self.y,
      self.x + math.cos(targetAngle + spread) * SHOT_SPEED,
      self.y + math.sin(targetAngle + spread) * SHOT_SPEED)
    projectile.velocityX = math.cos(targetAngle + spread) * SHOT_SPEED
    projectile.velocityY = math.sin(targetAngle + spread) * SHOT_SPEED
    projectile.damage = 10
    projectile.radius = 10
    projectiles[#projectiles + 1] = projectile
  end
end

local function spawnBroodSpiders(self, enemies, world)
  local activeCount = 0
  for _, enemy in ipairs(enemies or {}) do
    if enemy.crawlerSpawned and enemy.alive then
      activeCount = activeCount + 1
    end
  end
  local count = math.random(1, 2)
  local spawned = {}
  for index = 1, math.min(count, 4 - activeCount) do
    for attempt = 1, 12 do
      local angle = math.random() * PI2
      local x = self.x + math.cos(angle) * 78
      local y = self.y + math.sin(angle) * 78
      if not collidesWithWorld(x, y, 32, world) then
        local spider = Spider.new({ x = x, y = y })
        spider.crawlerSpawned = true
        spawned[#spawned + 1] = spider
        break
      end
    end
  end
  return spawned
end

function Crawler:update(dt, player, world, enemies)
  local spawnedProjectiles, spawnedSpiders = {}, {}
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  if not self.alive then
    return spawnedProjectiles, spawnedSpiders
  end

  if self.phase >= 2 and self.phaseState ~= 'transition'
      and self.phaseState ~= 'rolling' then
    self.phaseState = 'rolling'
    self.rollAngle = angleOf(player.y - self.y, player.x - self.x)
  elseif self.phase == 1 and self.phaseState ~= 'scuttle'
      and self.phaseState ~= 'dash_telegraph' and self.phaseState ~= 'dashing'
      and self.phaseState ~= 'brood_telegraph' then
    self.phaseState = 'scuttle'
    self.stateTimer = 0.5
  end

  local speedScale = Wet.update(self, dt)
  self.lastX, self.lastY = self.x, self.y
  self.animationTime = self.animationTime + dt
  self.entryGraceTimer = math.max(0, self.entryGraceTimer - dt)
  if self.phase == 1 and self.health <= self.maxHealth * 0.25 then
    self:beginFinalPhase()
  end

  for index = #self.chitinParticles, 1, -1 do
    local particle = self.chitinParticles[index]
    particle.x = particle.x + particle.vx * dt
    particle.y = particle.y + particle.vy * dt
    particle.timer = particle.timer - dt
    if particle.timer <= 0 then
      table.remove(self.chitinParticles, index)
    end
  end

  if self.phase == 2 then
    if self.phaseState == 'transition' then
      self.transitionTimer = self.transitionTimer - dt
      if self.transitionTimer <= 0 then
        local angle = angleOf(player.y - self.y, player.x - self.x)
        self.rollAngle = angle + (math.random() < 0.5 and -0.45 or 0.45)
        self.targetX, self.targetY = player.x, player.y
        self.phaseState = 'rolling'
      end
    else
      self.targetX, self.targetY = player.x, player.y
      self.rotation = self.rotation + 9 * dt * speedScale
      moveBouncing(self, 410 * speedScale * dt, world)
    end
    return spawnedProjectiles, spawnedSpiders
  end

  if self.phaseState == 'scuttle' then
    moveTowardPlayer(self, player, 125 * speedScale * dt, world)
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 and self.entryGraceTimer <= 0 then
      beginAttack(self, player)
    end
  elseif self.phaseState == 'dash_telegraph' then
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 then
      self.phaseState = 'dashing'
      self.stateTimer = 0.65
    end
  elseif self.phaseState == 'dashing' then
    local hitX, hitY = moveSafely(self, self.dashX, self.dashY,
      350 * speedScale * dt, world)
    if hitX or hitY then
      if hitX then self.dashX = -self.dashX end
      if hitY then self.dashY = -self.dashY end
    end
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 then
      self.phaseState = 'scuttle'
      self.stateTimer = 0.7
    end
  elseif self.phaseState == 'brood_telegraph' then
    self.stateTimer = self.stateTimer - dt
    self.broodShotTimer = self.broodShotTimer - dt
    if self.broodShotTimer <= 0 and self.broodShotsRemaining > 0 then
      fireBroodVolley(self, player, spawnedProjectiles)
      self.broodShotsRemaining = 0
      spawnedSpiders = spawnBroodSpiders(self, enemies, world)
      self.broodShotTimer = math.huge
    end
    if self.stateTimer <= 0 then
      self.phaseState = 'scuttle'
      self.stateTimer = 0.7
    end
  end
  return spawnedProjectiles, spawnedSpiders
end

function Crawler:getFrame()
  if self.phase >= 2 then
    return 7
  end
  if self.phaseState == 'dash_telegraph' or self.phaseState == 'brood_telegraph' then
    return 6
  end
  return math.floor(self.animationTime / 0.08) % 6 + 1
end

return Crawler

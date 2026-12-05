local Wet = require('wet')

local FireFoam = {}
FireFoam.__index = FireFoam

local directions = {
  right = { x = 1, y = 0 },
  left = { x = -1, y = 0 },
  down = { x = 0, y = 1 },
  up = { x = 0, y = -1 },
}

-- Fire Extinguisher: Brimstone-style timed bursts instead of an endless stream. Each
-- burst lasts 0.63 s and deals 9 ticks of 1x player:getDamage() (one every 0.07 s,
-- the first right away), so 9x Matthew's damage per burst. Burnt Chilli, Cultist Oath's
-- Floor Rage and character bonuses all apply. After a burst the extinguisher recharges
-- for Matthew's shot cooldown (player:getShotCooldown(), so fire-rate items help).
FireFoam.BURST_TIME = 0.63
FireFoam.TICKS = 9
FireFoam.TICK_INTERVAL = 0.07
FireFoam.DAMAGE_PER_TICK = 1.0 -- multiple of player:getDamage()
-- Pressure taper: full width for the first 0.48 s, then down to nothing by 0.63 s.
FireFoam.TAPER_START = 0.48
local HIT_FEEDBACK_INTERVAL = 0.21 -- onDamaged (flash / sound) at most every 3 ticks

function FireFoam.new()
  return setmetatable({ beam = nil, animationTime = 0, burst = nil, recharge = 0 }, FireFoam)
end

-- 1 while the burst is at full pressure, easing to 0 over its last 0.15 s.
function FireFoam.widthScale(time)
  local taper = FireFoam.BURST_TIME - FireFoam.TAPER_START
  local progress = math.max(0, math.min(1, (time - FireFoam.TAPER_START) / taper))
  return 1 - progress * progress * (3 - 2 * progress)
end

local function wallDistance(x, y, direction, world, walls, maximumDistance)
  local distance = maximumDistance
  if direction.x > 0 then
    distance = math.min(distance, world.width - x)
  elseif direction.x < 0 then
    distance = math.min(distance, x)
  elseif direction.y > 0 then
    distance = math.min(distance, world.height - y)
  else
    distance = math.min(distance, y)
  end

  for _, wall in ipairs(walls or {}) do
    local intersects
    local wallDistanceAlongRay
    if direction.x ~= 0 then
      intersects = y >= wall.y and y <= wall.y + wall.height
      wallDistanceAlongRay = direction.x > 0 and wall.x - x or wall.x + wall.width - x
      wallDistanceAlongRay = wallDistanceAlongRay * direction.x
    else
      intersects = x >= wall.x and x <= wall.x + wall.width
      wallDistanceAlongRay = direction.y > 0 and wall.y - y or wall.y + wall.height - y
      wallDistanceAlongRay = wallDistanceAlongRay * direction.y
    end
    if intersects and wallDistanceAlongRay >= 0 and wallDistanceAlongRay < distance then
      distance = wallDistanceAlongRay
    end
  end
  return math.max(0, distance)
end

-- The nearest living, hittable target along the ray (or nil) and how far the foam reaches.
local function castBeam(player, direction, targets, world, walls)
  local maximumDistance = 760
  local distance = wallDistance(player.x, player.y, direction, world, walls, maximumDistance)
  local nearestTarget
  local nearestTargetDistance = distance
  local beamWidth = 24
  for _, target in ipairs(targets) do
    if target and target.alive then
      local offsetX, offsetY = target.x - player.x, target.y - player.y
      local along = offsetX * direction.x + offsetY * direction.y
      local across = math.abs(offsetX * direction.y - offsetY * direction.x)
      local radius = math.max(target.width or 32, target.height or 32) * 0.5
      local invulnerable = target.isInvulnerable and target:isInvulnerable()
      if not invulnerable and along >= 0 and along <= nearestTargetDistance
          and across <= beamWidth + radius then
        nearestTarget = target
        nearestTargetDistance = along
      end
    end
  end
  local contact = nearestTarget ~= nil or distance < maximumDistance
  return nearestTarget, nearestTarget and nearestTargetDistance or distance, contact
end

-- One damage tick (1x player:getDamage()). Returns true if it defeated the target.
local function damageTick(self, player, target)
  Wet.apply(target, 5)
  if self.burst.time - (self.burst.feedbackAt[target] or -1) >= HIT_FEEDBACK_INTERVAL then
    self.burst.feedbackAt[target] = self.burst.time
    if target.onDamaged then
      target:onDamaged()
    end
  end
  local baseDamage = player.getDamage and player:getDamage() or player.stats.damage
  local amount = math.max(0, baseDamage) * FireFoam.DAMAGE_PER_TICK
  if target.takeContinuousDamage then
    -- Targets with armor or hit stacking (the Stationary Angel) must not treat every
    -- tick of foam as a separate hit.
    return target:takeContinuousDamage(amount)
  elseif target.takeDamage then
    return target:takeDamage(amount)
  end
  target.health = target.health - amount
  if target.health <= 0 then
    target.alive = false
    return true
  end
  return false
end

local function stop(self, player)
  self.beam, self.burst = nil, nil
  if player then
    player.foamBurstDirection = nil -- renderer.lua: open-mouth head while foaming
  end
end

function FireFoam:update(dt, player, equipped, directionName, targets, world, walls)
  self.recharge = math.max(0, self.recharge - dt)
  if not equipped or not player then
    stop(self, player)
    return {}
  end
  if directionName and not directions[directionName] then
    directionName = nil
  end

  -- A held direction starts a burst once recharged; a burst always runs its full
  -- 0.63 s (re-aiming if another direction is held) even if the button is released.
  if not self.burst then
    if not directionName or self.recharge > 0 then
      stop(self, player)
      return {}
    end
    self.burst = { time = 0, ticks = 0, direction = directionName, feedbackAt = {} }
  elseif directionName then
    self.burst.direction = directionName
  end

  local burst = self.burst
  burst.time = burst.time + dt
  self.animationTime = self.animationTime + dt
  local direction = directions[burst.direction]
  local nearestTarget, beamDistance, contact = castBeam(player, direction, targets, world, walls)

  local killed = {}
  -- Tick k (0-based) lands at k * 0.07 s; several can land in one long frame.
  while burst.ticks < FireFoam.TICKS
      and burst.time > burst.ticks * FireFoam.TICK_INTERVAL - 1e-9 do
    burst.ticks = burst.ticks + 1
    if nearestTarget and nearestTarget.alive then
      if damageTick(self, player, nearestTarget) then
        killed[#killed + 1] = nearestTarget
        if nearestTarget.onDeath then
          nearestTarget:onDeath()
        end
        nearestTarget, beamDistance, contact = castBeam(player, direction, targets, world, walls)
      end
    end
  end

  if burst.time >= FireFoam.BURST_TIME then
    stop(self, player)
    self.recharge = player.getShotCooldown and player:getShotCooldown() or 0.35
    return killed
  end

  player.foamBurstDirection = burst.direction
  self.beam = {
    direction = burst.direction,
    distance = beamDistance,
    contact = contact,
    animationTime = self.animationTime,
    burstTime = burst.time,
    widthScale = FireFoam.widthScale(burst.time),
  }
  return killed
end

return FireFoam
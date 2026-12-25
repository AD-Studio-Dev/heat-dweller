local Wet = require('wet')

local FireFoam = {}
FireFoam.__index = FireFoam

local directions = {
  right = { x = 1, y = 0 },
  left = { x = -1, y = 0 },
  down = { x = 0, y = 1 },
  up = { x = 0, y = -1 },
}

-- Fire Extinguisher, Brimstone style: hold a direction to charge, release at full charge
-- to fire. Each burst lasts 0.63 s and deals 9 ticks of 1x player:getDamage() (one every
-- 0.07 s, the first right away), so 9x Matthew's damage per burst. Burnt Chilli, Cultist
-- Oath's Floor Rage and character bonuses all apply. Releasing early cancels the charge.
FireFoam.BURST_TIME = 0.63
FireFoam.TICKS = 9
FireFoam.TICK_INTERVAL = 0.07
FireFoam.DAMAGE_PER_TICK = 1.0 -- multiple of player:getDamage()
-- Pressure taper: full width for the first 0.48 s, then down to nothing by 0.63 s.
FireFoam.TAPER_START = 0.48
-- Charging takes CHARGE_SHOTS shot cooldowns, never less than MIN_CHARGE seconds.
FireFoam.MIN_CHARGE, FireFoam.CHARGE_SHOTS = 0.75, 3.0
FireFoam.RECOIL_FPS, FireFoam.RECOIL_STEPS = 14, 4
-- Strafing bends the stream: px of bend at the far end per px/s of sideways speed.
FireFoam.CURVE_PER_SPEED, FireFoam.CURVE_MAX, FireFoam.CURVE_SMOOTHING = 0.45, 170, 10
FireFoam.SPREAD = { -15, 0, 15 } -- Playdough Shotgun, degrees
FireFoam.SPREAD_DAMAGE = 0.5     -- each of the three beams
-- Spicy Chip / Burnt Chilli: burn ticks, seconds apart, share of Matthew's damage each.
FireFoam.BURN_TICKS, FireFoam.BURN_INTERVAL, FireFoam.BURN_DAMAGE = 3, 0.5, 0.2
local HIT_FEEDBACK_INTERVAL = 0.21 -- onDamaged (flash / sound) at most every 3 ticks
local MAX_DISTANCE, BEAM_HALF_WIDTH, MARCH_STEP = 760, 24, 8

function FireFoam.new()
  return setmetatable({
    beam = nil, animationTime = 0, burst = nil,
    chargeTimer = 0, chargeDuration = FireFoam.MIN_CHARGE, aim = nil, curve = 0,
  }, FireFoam)
end

-- 0..1, for the charge meter.
function FireFoam:chargeProgress()
  return math.min(1, self.chargeTimer / self.chargeDuration)
end

-- 1 while the burst is at full pressure, easing to 0 over its last 0.15 s.
function FireFoam.widthScale(time)
  local taper = FireFoam.BURST_TIME - FireFoam.TAPER_START
  local progress = math.max(0, math.min(1, (time - FireFoam.TAPER_START) / taper))
  return 1 - progress * progress * (3 - 2 * progress)
end

local function blocked(x, y, world, walls)
  if x < 0 or y < 0 or x > world.width or y > world.height then
    return true
  end
  for _, wall in ipairs(walls or {}) do
    if x >= wall.x and x <= wall.x + wall.width and y >= wall.y and y <= wall.y + wall.height then
      return true
    end
  end
  return false
end

-- Marches along the (possibly bent) stream: offset(s) = direction * s + side * curve * t^2,
-- where t = s / reference. Returns the first hittable target (or nil), how far along
-- the stream got, whether it hit something, and the curve's reference length.
local function castBeam(player, dirX, dirY, curve, targets, world, walls)
  local sideX, sideY = -dirY, dirX
  -- Straight distance to the first wall: the length over which the full bend develops.
  local reference = 0
  while reference < MAX_DISTANCE
      and not blocked(player.x + dirX * reference, player.y + dirY * reference, world, walls) do
    reference = reference + MARCH_STEP
  end
  reference = math.max(200, math.min(MAX_DISTANCE, reference))

  local s = 0
  while s <= MAX_DISTANCE do
    local t = s / reference
    local bend = curve * t * t
    local x, y = player.x + dirX * s + sideX * bend, player.y + dirY * s + sideY * bend
    if blocked(x, y, world, walls) then
      return nil, s, true, reference
    end
    for _, target in ipairs(targets) do
      if target and target.alive
          and (target.x - player.x) * dirX + (target.y - player.y) * dirY >= 0
          and not (target.isInvulnerable and target:isInvulnerable()) then
        local radius = math.max(target.width or 32, target.height or 32) * 0.5
        local reach = BEAM_HALF_WIDTH + radius
        local dx, dy = target.x - x, target.y - y
        -- "s" counts as touching once the stream reaches level with the target
        if dx * dx + dy * dy <= reach * reach and dx * dirX + dy * dirY <= MARCH_STEP / 2 then
          return target, s, true, reference
        end
      end
    end
    s = s + MARCH_STEP
  end
  return nil, MAX_DISTANCE, false, reference
end

-- One damage tick. Returns true if it defeated the target.
local function damageTick(self, player, target, scale, options)
  Wet.apply(target, 5)
  local fx = options.fx
  if fx then
    local damage = player.getDamage and player:getDamage() or player.stats.damage
    if options.fire then
      fx:applyBurn(target, FireFoam.BURN_TICKS, FireFoam.BURN_INTERVAL, damage * FireFoam.BURN_DAMAGE)
    end
    if options.bleed then fx:applyBleed(target) end
    if options.slow then fx:applySlow(target) end
  end
  if self.burst.time - (self.burst.feedbackAt[target] or -1) >= HIT_FEEDBACK_INTERVAL then
    self.burst.feedbackAt[target] = self.burst.time
    if target.onDamaged then
      target:onDamaged()
    end
  end
  local baseDamage = player.getDamage and player:getDamage() or player.stats.damage
  local amount = math.max(0, baseDamage) * FireFoam.DAMAGE_PER_TICK * scale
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

local function clearPose(player)
  if player then
    player.foamBurstDirection = nil -- renderer.lua: open-mouth head while foaming
    player.foamRecoilStep = nil     -- squash-and-stretch after firing
    player.foamCharge = nil         -- shaking while charging
  end
end

local function stop(self, player)
  self.beam, self.burst = nil, nil
  clearPose(player)
end

local function reset(self, player)
  stop(self, player)
  self.chargeTimer, self.aim, self.curve = 0, nil, 0
  self.lastX, self.lastY = nil, nil
end

-- Sideways speed bends the stream toward the way Matthew is moving.
local function updateCurve(self, dt, player, direction)
  local target = 0
  if self.lastX and dt > 0 then
    local sideways = ((player.x - self.lastX) * -direction.y
      + (player.y - self.lastY) * direction.x) / dt
    target = math.max(-FireFoam.CURVE_MAX,
      math.min(FireFoam.CURVE_MAX, sideways * FireFoam.CURVE_PER_SPEED))
  end
  self.curve = self.curve + (target - self.curve) * math.min(1, dt * FireFoam.CURVE_SMOOTHING)
end

-- directionName: the attack direction held right now (nil = released).
-- options: { shotgun, fire, bleed, slow, fx (item_effects), interrupted (drop the charge) }
function FireFoam:update(dt, player, equipped, directionName, targets, world, walls, options)
  options = options or {}
  if not equipped or not player then
    reset(self, player)
    return {}
  end
  if directionName and not directions[directionName] then
    directionName = nil
  end
  self.chargeDuration = math.max(FireFoam.MIN_CHARGE,
    (player.getShotCooldown and player:getShotCooldown() or 0.36) * FireFoam.CHARGE_SHOTS)

  if options.interrupted then
    self.chargeTimer, self.aim = 0, nil
  elseif not self.burst then
    if directionName then
      self.aim = directionName
      self.chargeTimer = math.min(self.chargeDuration, self.chargeTimer + dt)
    else
      if self.aim and self.chargeTimer >= self.chargeDuration - 1e-9 then
        self.burst = { time = 0, ticks = 0, direction = self.aim, feedbackAt = {} }
      end
      self.chargeTimer, self.aim = 0, nil
    end
  elseif directionName then
    self.burst.direction = directionName -- re-aim while firing
  end

  local burst = self.burst
  local aimed = burst and burst.direction or self.aim
  if aimed then
    updateCurve(self, dt, player, directions[aimed])
  else
    self.curve = 0
  end
  self.lastX, self.lastY = player.x, player.y

  if not burst then
    self.beam = nil
    clearPose(player)
    local progress = self:chargeProgress()
    player.foamCharge = progress > 0 and progress or nil
    return {}
  end

  burst.time = burst.time + dt
  self.animationTime = self.animationTime + dt
  local direction = directions[burst.direction]
  local aimAngle = math.atan2(direction.y, direction.x)
  local angles = options.shotgun and FireFoam.SPREAD or { 0 }
  local damageScale = options.shotgun and FireFoam.SPREAD_DAMAGE or 1
  local beams = {}
  for index, degrees in ipairs(angles) do
    local angle = aimAngle + math.rad(degrees)
    local beam = { dirX = math.cos(angle), dirY = math.sin(angle), curve = self.curve }
    beam.target, beam.distance, beam.contact, beam.reference =
      castBeam(player, beam.dirX, beam.dirY, beam.curve, targets, world, walls)
    beams[index] = beam
  end

  local killed = {}
  -- Tick k (0-based) lands at k * 0.07 s; several can land in one long frame.
  while burst.ticks < FireFoam.TICKS
      and burst.time > burst.ticks * FireFoam.TICK_INTERVAL - 1e-9 do
    burst.ticks = burst.ticks + 1
    for _, beam in ipairs(beams) do
      local target = beam.target
      if target and target.alive then
        if damageTick(self, player, target, damageScale, options) then
          killed[#killed + 1] = target
          if target.onDeath then
            target:onDeath()
          end
        end
      end
      if beam.target and not beam.target.alive then
        beam.target, beam.distance, beam.contact, beam.reference =
          castBeam(player, beam.dirX, beam.dirY, beam.curve, targets, world, walls)
      end
    end
  end

  if burst.time >= FireFoam.BURST_TIME then
    stop(self, player)
    return killed
  end

  player.foamCharge = nil
  player.foamBurstDirection = burst.direction
  local step = math.floor(burst.time * FireFoam.RECOIL_FPS) + 1
  player.foamRecoilStep = step <= FireFoam.RECOIL_STEPS and step or nil
  self.beam = {
    direction = burst.direction,
    beams = beams,
    fire = options.fire,
    animationTime = self.animationTime,
    burstTime = burst.time,
    widthScale = FireFoam.widthScale(burst.time),
  }
  return killed
end

return FireFoam
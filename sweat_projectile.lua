local SweatProjectile = {}
local Knockback = require('knockback')

local projectileSpeed = 400 -- Isaac's 1.00 shot speed in the 15 x 9 room
local projectileRadius = 7 -- Tier 3 (the default size)
local maxRange = 416 -- 6.50 tiles (Player.BASE_RANGE)
local momentumShare = 0.25 -- of the shooter's velocity, added to the shot
-- A drop flies this far above its shadow, and falls onto it over the last
-- DROP_SHARE of its range.
local floorOffset = 36
local dropShare = 0.25
-- 5 splash frames over 0.2 s = 25 FPS.
local splashDuration = 0.2
local DEFAULT_TIER, TIER_COUNT = 3, 5
-- Collision radius per size tier (sweat_atlas.png row 1). Tier 3 is the old radius.
local tierRadius = { 5, 6, projectileRadius, 8.5, 10 }

SweatProjectile.DEFAULT_TIER, SweatProjectile.TIER_COUNT = DEFAULT_TIER, TIER_COUNT
SweatProjectile.SPLASH_DURATION = splashDuration
SweatProjectile.FLOOR_OFFSET = floorOffset

local function clampTier(tier)
  tier = math.floor(tonumber(tier) or DEFAULT_TIER)
  return math.max(1, math.min(TIER_COUNT, tier))
end

-- Per-shot tuning (all optional): `damageMultiplier` scales the hit (Playdough Shotgun
-- pellets: 0.5) and `maxRange` replaces the default range.
-- A shot flagged `pierce` keeps flying through targets and hits each one once. Targets
-- are remembered by `pierceKey` when the caller rebuilds their tables every frame.
local function alreadyHit(hit, target)
  return hit ~= nil and hit[target.pierceKey or target] == true
end

-- Targets with getHitbox() (centre x, centre y, half width, half height) are hit where
-- their sprite is drawn. Everything else keeps the circle around x, y.
local function touchesTarget(x, y, target, radius)
  if type(target.getHitbox) == 'function' then
    local centerX, centerY, halfWidth, halfHeight = target:getHitbox()
    local dx = x - math.max(centerX - halfWidth, math.min(x, centerX + halfWidth))
    local dy = y - math.max(centerY - halfHeight, math.min(y, centerY + halfHeight))
    return dx * dx + dy * dy <= radius * radius
  end
  local dx = target.x - x
  local dy = target.y - y
  local targetRadius = math.max(target.width or 40, target.height or 40) / 2
  local hitRadius = targetRadius + radius
  return dx * dx + dy * dy <= hitRadius * hitRadius
end

-- playerVx / playerVy (optional): the shooter's velocity, carried into the shot.
function SweatProjectile.new(x, y, directionX, directionY, playerVx, playerVy)
  local length = math.sqrt(directionX * directionX + directionY * directionY)
  if length == 0 then
    return nil
  end

  directionX = directionX / length
  directionY = directionY / length
  local angle = math.atan2(directionY, directionX)

  return {
    x = x + directionX * 12,
    y = y - 22 + directionY * 10,
    vx = math.cos(angle) * projectileSpeed + (playerVx or 0) * momentumShare,
    vy = math.sin(angle) * projectileSpeed + (playerVy or 0) * momentumShare,
    z = floorOffset, -- visual height above the shadow; collision stays at x, y
    distance = 0,
    alive = true,
    tier = DEFAULT_TIER, -- 1..5, set by the caller from damage (main.lua)
  }
end

local function hitsWall(x, y, walls, world, radius)
  if x < radius or y < radius
      or x > world.width - radius or y > world.height - radius then
    return true
  end

  for _, wall in ipairs(walls) do
    if x + radius >= wall.x and x - radius <= wall.x + wall.width
        and y + radius >= wall.y and y - radius <= wall.y + wall.height then
      return true
    end
  end
  return false
end

local function collidingTarget(x, y, targets, hit, radius)
  for _, target in ipairs(targets) do
    if target.alive and not alreadyHit(hit, target) then
      local passThrough = target.projectilePassThroughWhenInvulnerable
        and target.isInvulnerable and target:isInvulnerable()
      if not passThrough and touchesTarget(x, y, target, radius) then
        return target
      end
    end
  end
end

local function spawnSplash(splashes, x, y, tier)
  splashes[#splashes + 1] = { x = x, y = y, elapsed = 0, tier = clampTier(tier) }
end

-- Height above the shadow: level flight, then a gravity arc down to the floor.
local function heightAt(distance, range)
  local dropStart = range * (1 - dropShare)
  if distance <= dropStart then
    return floorOffset
  end
  local t = math.min(1, (distance - dropStart) / math.max(1, range - dropStart))
  return floorOffset * (1 - t * t)
end

-- Where the drop is drawn (y), for splashes on impact.
local function visualY(projectile)
  return projectile.y + floorOffset - (projectile.z or floorOffset)
end

local function strike(projectile, target, damage, defeated)
  damage = damage * (projectile.damageMultiplier or 1)
  local defeatedTarget
  if target.takeDamage then
    defeatedTarget = target:takeDamage(damage)
  else
    target.health = math.max(0, target.health - damage)
    if target.onDamaged then
      target.onDamaged()
    end
    if target.health == 0 then
      target.alive = false
      defeatedTarget = true
    end
  end
  -- Per-shot hit effects (Caramel Apple slow, Kitchen Knife bleed), piercing or not.
  if projectile.onHit then
    projectile.onHit(target)
  end
  if defeatedTarget then
    defeated[#defeated + 1] = target
    if target.onDeath then
      target.onDeath()
    end
  else
    -- Shove the enemy along the shot's direction; smaller enemies fly farther.
    Knockback.apply(target, projectile.vx, projectile.vy)
  end
end

function SweatProjectile.updateAll(projectiles, splashes, dt, targets, walls, world, damage)
  local defeated = {}

  for index = #projectiles, 1, -1 do
    local projectile = projectiles[index]
    projectile.tier = clampTier(projectile.tier)
    local radius = tierRadius[projectile.tier] * (projectile.sizeMultiplier or 1)
    local speed = math.sqrt(projectile.vx * projectile.vx
      + projectile.vy * projectile.vy)
    local stepCount = math.max(1, math.ceil(speed * dt / 5))
    local step = dt / stepCount
    local impactTarget
    if projectile.spinRate then
      projectile.spin = (projectile.spin or 0) + projectile.spinRate * dt
    end

    for _ = 1, stepCount do
      local moveX = projectile.vx * step
      local moveY = projectile.vy * step
      projectile.x = projectile.x + moveX
      projectile.y = projectile.y + moveY
      projectile.distance = projectile.distance + math.sqrt(moveX * moveX + moveY * moveY)
      projectile.z = heightAt(projectile.distance, projectile.maxRange or maxRange)
      local hitWall = hitsWall(projectile.x, projectile.y, walls, world, radius)
      if projectile.pierce then
        -- Hit everything touched here for the first time and fly on; only walls stop it.
        local target = not hitWall
          and collidingTarget(projectile.x, projectile.y, targets, projectile.hitTargets, radius)
        while target do
          projectile.hitTargets = projectile.hitTargets or {}
          projectile.hitTargets[target.pierceKey or target] = true
          strike(projectile, target, damage, defeated)
          if projectile.onPierce then
            projectile.onPierce(target)
          end
          spawnSplash(splashes, projectile.x, visualY(projectile), projectile.tier)
          target = collidingTarget(projectile.x, projectile.y, targets, projectile.hitTargets, radius)
        end
      else
        impactTarget = collidingTarget(projectile.x, projectile.y, targets, nil, radius)
      end

      if hitWall or impactTarget then
        if impactTarget and not hitWall then
          strike(projectile, impactTarget, damage, defeated)
        end
        spawnSplash(splashes, projectile.x, visualY(projectile), projectile.tier)
        break
      end

      if projectile.distance >= (projectile.maxRange or maxRange) then
        -- Landed: splash on the floor, right where the shadow is.
        spawnSplash(splashes, projectile.x, projectile.y + floorOffset, projectile.tier)
        break
      end
    end

    if impactTarget or projectile.distance >= (projectile.maxRange or maxRange)
        or hitsWall(projectile.x, projectile.y, walls, world, radius) then
      table.remove(projectiles, index)
    end
  end

  for index = #splashes, 1, -1 do
    splashes[index].elapsed = splashes[index].elapsed + dt
    if splashes[index].elapsed >= splashDuration then
      table.remove(splashes, index)
    end
  end

  return defeated
end

function SweatProjectile.getSplashProgress(splash)
  return math.max(0, 1 - splash.elapsed / splashDuration)
end

-- Current frame (1..frameCount) of the splash animation, played once over splashDuration.
function SweatProjectile.getSplashFrame(splash, frameCount)
  frameCount = frameCount or 5
  local frame = math.floor(splash.elapsed / splashDuration * frameCount) + 1
  return math.max(1, math.min(frameCount, frame))
end

return SweatProjectile
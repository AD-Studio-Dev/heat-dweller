-- Mini Banana: Kitchen-only enemy (and the minis Peeler pops out when it stomps).
-- Rolls continuously toward Matthew, steering smoothly. Speed depends on the variant:
-- droopy (closed eyes) slow, smiling medium, angry fast. At half HP it swaps to its
-- bitten frame.
-- Sheet: resources/gfx/monsters/mini_bananas.png, 192x32 = six 32x32 frames:
--   smiling 1 (full) / 2 (bitten), droopy 3 / 4, angry 5 / 6.
-- getFrame() returns the sheet frame (1-6); the renderer rotates it by rollAngle.
local MiniBanana = {}
MiniBanana.__index = MiniBanana

MiniBanana.VARIANTS = { 'smiling', 'droopy', 'angry' }
MiniBanana.HEALTH = 9
MiniBanana.CONTACT_DAMAGE = 10 -- half a heart
MiniBanana.CONTACT_COOLDOWN = 0.75
MiniBanana.STEP_FPS = 22       -- stepped, TBOI-style animation
MiniBanana.ROLL_STEPS = 16     -- rotation is quantised to 16 angles
MiniBanana.ROLL_RADIUS = 16    -- px; roll angle = distance / radius
MiniBanana.STEER = 5           -- how quickly velocity follows the chase direction (1/s)
MiniBanana.SPEEDS = { droopy = 95, smiling = 145, angry = 205 }
MiniBanana.FIRST_FRAME = { smiling = 1, droopy = 3, angry = 5 }

local PI2 = math.pi * 2

local function blockedAt(x, y, enemy, world)
  local halfWidth, halfHeight = enemy.width / 2, enemy.height / 2
  local wall = world.wall or 0
  if x < halfWidth + wall or x > world.width - halfWidth - wall
      or y < halfHeight + wall or y > world.height - halfHeight - wall then
    return true
  end
  for _, obstacle in ipairs(world.solidObstacles or {}) do
    if x + halfWidth > obstacle.x and x - halfWidth < obstacle.x + obstacle.width
        and y + halfHeight > obstacle.y and y - halfHeight < obstacle.y + obstacle.height then
      return true
    end
  end
  return false
end

-- Moves in small steps, axis by axis, so a banana slides along walls and furniture
-- instead of sticking. Returns the distance actually travelled.
local function moveWithSlide(enemy, world, vx, vy, dt)
  if not world or not world.width or not world.height then
    enemy.x, enemy.y = enemy.x + vx * dt, enemy.y + vy * dt
    return math.sqrt(vx * vx + vy * vy) * dt
  end
  local steps = math.max(1, math.ceil(math.max(math.abs(vx * dt), math.abs(vy * dt)) / 4))
  local stepX, stepY = vx * dt / steps, vy * dt / steps
  local startX, startY = enemy.x, enemy.y
  for _ = 1, steps do
    if stepX ~= 0 and not blockedAt(enemy.x + stepX, enemy.y, enemy, world) then
      enemy.x = enemy.x + stepX
    end
    if stepY ~= 0 and not blockedAt(enemy.x, enemy.y + stepY, enemy, world) then
      enemy.y = enemy.y + stepY
    end
  end
  local dx, dy = enemy.x - startX, enemy.y - startY
  return math.sqrt(dx * dx + dy * dy)
end

function MiniBanana.new(config)
  config = config or {}
  local variant = config.variant
  if variant ~= 'smiling' and variant ~= 'droopy' and variant ~= 'angry' then
    variant = MiniBanana.VARIANTS[math.random(#MiniBanana.VARIANTS)]
  end
  local health = config.health or MiniBanana.HEALTH
  return setmetatable({
    kind = 'mini_banana',
    variant = variant,
    x = config.x or 1100,
    y = config.y or 400,
    width = 44,
    height = 40,
    health = health,
    maxHealth = config.maxHealth or MiniBanana.HEALTH,
    lastHealth = health,
    hitFlashTimer = 0,
    damage = config.damage or MiniBanana.CONTACT_DAMAGE,
    alive = true,
    speed = config.speed or MiniBanana.SPEEDS[variant],
    vx = config.vx or 0,
    vy = config.vy or 0,
    rollAngle = config.rollAngle or math.random() * PI2,
    facingLeft = false,
    animationTime = config.animationTime or 0,
    contactCooldown = config.contactCooldown or 0,
    attackInterval = MiniBanana.CONTACT_COOLDOWN,
    handlesKnockback = false, -- Knockback.update pushes it when Matthew's shots land
  }, MiniBanana)
end

function MiniBanana:update(dt, player, world)
  if not self.alive then
    return
  end
  dt = math.max(0, dt or 0)
  self.animationTime = self.animationTime + dt
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  if self.health < (self.lastHealth or self.health) then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health

  -- Steer smoothly toward Matthew.
  local dx, dy = player.x - self.x, player.y - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  local targetVX, targetVY = 0, 0
  if distance > 1 then
    targetVX, targetVY = dx / distance * self.speed, dy / distance * self.speed
    -- Blocked head-on by furniture: roll around it instead of sticking to it.
    if self.stuck then
      if (self.sidestepTimer or 0) <= 0 then
        self.sidestep = math.random() < 0.5 and 1 or -1
      end
      self.sidestepTimer = 0.9 -- keep going the same way until it is clear of the obstacle
    end
    if (self.sidestepTimer or 0) > 0 then
      targetVX = targetVX + (-dy / distance) * self.speed * 1.5 * self.sidestep
      targetVY = targetVY + (dx / distance) * self.speed * 1.5 * self.sidestep
      self.sidestepTimer = self.sidestepTimer - dt
    end
  end
  local follow = 1 - math.exp(-MiniBanana.STEER * dt)
  self.vx = (self.vx or 0) + (targetVX - (self.vx or 0)) * follow
  self.vy = (self.vy or 0) + (targetVY - (self.vy or 0)) * follow

  local travelled = moveWithSlide(self, world, self.vx, self.vy, dt)
  self.stuck = distance > 60 and travelled < self.speed * dt * 0.4
  -- Roll: spin with the distance covered, in the direction of travel.
  local direction = (self.vx or 0) < 0 and -1 or 1
  self.rollAngle = (self.rollAngle + direction * travelled / MiniBanana.ROLL_RADIUS) % PI2
  if math.abs(self.vx) > 1 then
    self.facingLeft = self.vx < 0
  end

  self.contactCooldown = math.max(0, (self.contactCooldown or 0) - dt)
  if player and player.takeDamage and self.contactCooldown <= 0 then
    local halfWidth = (self.width + (player.width or 64)) / 2
    local halfHeight = (self.height + (player.height or 64)) / 2
    if math.abs(self.x - player.x) <= halfWidth and math.abs(self.y - player.y) <= halfHeight then
      player:takeDamage(self.damage)
      self.contactCooldown = self.attackInterval
    end
  end
end

-- Sheet frame 1-6: the full frame while health > 50%, the half-bitten frame at <= 50%.
function MiniBanana:getFrame()
  local first = MiniBanana.FIRST_FRAME[self.variant] or 1
  local bitten = self.health <= (self.maxHealth or MiniBanana.HEALTH) * 0.5
  return first + (bitten and 1 or 0)
end

-- Roll angle quantised to ROLL_STEPS and to the animation step rate (stepped rotation).
function MiniBanana:getRotation()
  local steps = MiniBanana.ROLL_STEPS
  local stepped = math.floor((self.rollAngle or 0) / PI2 * steps + 0.5) % steps
  return stepped / steps * PI2
end

return MiniBanana
-- Big Boned: the Bedroom boss. A bloated, panting torso with a fleshy head.
--
-- Phase 1 (100% -> 50%): short heavy hops toward Matthew (squash and stretch, shake on
-- landing). Every 2-3 hops it stops, winds up (head frame 2), spits a 3- or 5-shot
-- aimed spread of sweat shots (frame 3) and recoils (frame 4). No bones in this phase.
-- Transition (at 50%): invulnerable, a dark hole opens under him and the whole body,
-- head attached, sinks into it. He stays hidden for 2 s (rumble + dust), then ONLY the
-- skull pops out.
-- Phase 2 (50% -> 0%): the skull rolls toward Matthew with real rolling traction
-- (rotation = distance travelled / radius), bounces off walls and furniture, and every
-- 2.2-2.8 s stops, stands upright and spits 1-3 spinning bones.
--
-- Standard boss interface: new, update, takeDamage, getTargets, touchesPlayer,
-- projectiles, onScreenShake, isInvulnerable. All state is plain data, so main.lua's
-- saveEntity / restoreEntity can snapshot it with a field list. Drawing is done by
-- Renderer:drawBigBoned (resources/gfx/bosses/big_boned.png, 256x224).
local BigBoned = {}
BigBoned.__index = BigBoned

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end -- LuaJIT / 5.3+
local PI2 = math.pi * 2

BigBoned.MAX_HEALTH = 320
BigBoned.BODY_RADIUS = 62
BigBoned.BODY_FEET_DY = 72      -- feet are this far below the hitbox centre (phase 1)
BigBoned.SKULL_RADIUS = 46
BigBoned.SKULL_FEET_DY = 44
BigBoned.CONTACT_DAMAGE = 10    -- half a heart
BigBoned.CONTACT_COOLDOWN = 1.0
BigBoned.SHOT_DAMAGE = 10
BigBoned.SHOT_SPEED = 280
BigBoned.BONE_SPEED = 300
BigBoned.BONE_SPIN = 9          -- rad/s, drawn in 14 fps steps
BigBoned.STEP_FPS = 14

-- Phase 1 timings
local IDLE_MIN, IDLE_MAX = 0.2, 0.45
local CROUCH_TIME, HOP_TIME, LAND_TIME = 0.16, 0.44, 0.2
local HOP_MIN, HOP_MAX = 120, 150
local HOP_ARC = 26
local WINDUP_TIME, SPIT_TIME, RECOIL_TIME = 0.22, 0.18, 0.45
-- Transition timings
local SINK_TIME, HIDDEN_TIME, POP_TIME = 1.1, 2.0, 0.4
-- Phase 2
local ROLL_ACCEL, ROLL_DRAG, ROLL_MAX = 300, 0.9, 330
local BOUNCE_KEEP = 0.7
local SPIT_MIN, SPIT_MAX = 2.2, 2.8
local DECEL_RATE = 6
local UPRIGHT_WINDUP, UPRIGHT_HOLD = 0.3, 0.45
BigBoned.UPRIGHT_HOLD = UPRIGHT_HOLD

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function rand(lo, hi) return lo + math.random() * (hi - lo) end

function BigBoned.new(world)
  local self = setmetatable({}, BigBoned)
  self.kind = 'big_boned'
  self.world = world
  self.maxHealth = BigBoned.MAX_HEALTH
  self.health = BigBoned.MAX_HEALTH
  self.alive = true
  self.phase = 1
  self.radius = BigBoned.BODY_RADIUS
  self.width, self.height = 124, 150
  self.x = world.width / 2
  self.y = world.height * 0.45
  self.state = 'idle'
  self.stateTimer = 0.9
  self.stateDuration = 0.9
  self.animationTime = 0
  self.hitFlashTimer = 0
  self.contactCooldown = 0
  self.invulnerable = false
  self.vx, self.vy = 0, 0
  self.hopFromX, self.hopFromY = self.x, self.y
  self.hopToX, self.hopToY = self.x, self.y
  self.hopsLeft = math.random(2, 3)
  self.fired = false
  self.holeX, self.holeY = self.x, self.y + BigBoned.BODY_FEET_DY
  self.holeAlpha = 0
  self.sinkFrac = 0
  self.rollAngle = 0
  self.nextSpitTimer = rand(SPIT_MIN, SPIT_MAX)
  self.rumbleTimer = 0
  self.popHeight = 0
  self.projectiles = {}
  self.dust = {}
  self.onScreenShake = nil
  return self
end

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

function BigBoned:shake(strength)
  if self.onScreenShake then
    self.onScreenShake(strength)
  end
end

function BigBoned:isInvulnerable()
  return self.invulnerable == true
end

function BigBoned:setState(name, duration)
  self.state = name
  self.stateTimer = duration
  self.stateDuration = duration
end

function BigBoned:bounds()
  local w = self.world
  local wall = w.wall or 64
  return wall, w.width - wall, wall, w.height - wall
end

function BigBoned:feetY()
  return self.y + (self.phase == 1 and BigBoned.BODY_FEET_DY or BigBoned.SKULL_FEET_DY)
end

function BigBoned:fireProjectile(kind, x, y, angle, speed)
  local shot = {
    kind = kind, x = x, y = y,
    vx = math.cos(angle) * speed, vy = math.sin(angle) * speed,
    radius = (kind == 'bone') and 16 or 10,
    damage = BigBoned.SHOT_DAMAGE,
    life = 4, age = 0, alive = true,
    spinSeed = rand(0, PI2),
  }
  self.projectiles[#self.projectiles + 1] = shot
  return shot
end

local function circleHitsRect(cx, cy, r, rect)
  local nx = clamp(cx, rect.x, rect.x + rect.width)
  local ny = clamp(cy, rect.y, rect.y + rect.height)
  local dx, dy = cx - nx, cy - ny
  return dx * dx + dy * dy < r * r, dx, dy, nx, ny
end

-- ---------------------------------------------------------------------------
-- Phase 1: hops and spit
-- ---------------------------------------------------------------------------

function BigBoned:startHop(player)
  local dx, dy = player.x - self.x, player.y - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  local hop = math.min(rand(HOP_MIN, HOP_MAX), math.max(distance - 40, 0))
  local nx, ny = 0, 1
  if distance > 1 then nx, ny = dx / distance, dy / distance end
  local minX, maxX, minY, maxY = self:bounds()
  local margin = BigBoned.BODY_RADIUS * 0.8
  self.hopFromX, self.hopFromY = self.x, self.y
  self.hopToX = clamp(self.x + nx * hop, minX + margin, maxX - margin)
  self.hopToY = clamp(self.y + ny * hop, minY + margin, maxY - margin)
  self:setState('air', HOP_TIME)
end

function BigBoned:startSpit(player)
  self.fired = false
  self:setState('windup', WINDUP_TIME)
end

function BigBoned:fireSpread(player)
  local mouthX, mouthY = self.x, self.y - 96
  local aim = atan2(player.y - mouthY, player.x - mouthX)
  local count = (math.random() < 0.5) and 3 or 5
  local spread = (count == 3) and 0.3 or 0.2
  for i = 1, count do
    local angle = aim + (i - (count + 1) / 2) * spread
    self:fireProjectile('sweat', mouthX, mouthY, angle, BigBoned.SHOT_SPEED)
  end
end

function BigBoned:updatePhaseOne(dt, player)
  self.stateTimer = self.stateTimer - dt
  local state = self.state
  if state == 'idle' then
    if self.stateTimer <= 0 then
      if self.hopsLeft <= 0 then
        self.hopsLeft = math.random(2, 3)
        self:startSpit(player)
      else
        self.hopsLeft = self.hopsLeft - 1
        self:setState('crouch', CROUCH_TIME)
      end
    end
  elseif state == 'crouch' then
    if self.stateTimer <= 0 then
      self:startHop(player)
    end
  elseif state == 'air' then
    local progress = 1 - math.max(0, self.stateTimer) / HOP_TIME
    local nx = self.hopFromX + (self.hopToX - self.hopFromX) * progress
    local ny = self.hopFromY + (self.hopToY - self.hopFromY) * progress
    local blocked = false
    for _, rect in ipairs(self.world.solidObstacles or {}) do
      if circleHitsRect(nx, ny + 30, 40, rect) then blocked = true break end
    end
    if not blocked then
      self.x, self.y = nx, ny
    else
      self.hopToX, self.hopToY = self.x, self.y -- stop where he is
      self.hopFromX, self.hopFromY = self.x, self.y
    end
    if self.stateTimer <= 0 then
      self:shake(6)
      self:setState('land', LAND_TIME)
    end
  elseif state == 'land' then
    if self.stateTimer <= 0 then
      self:setState('idle', rand(IDLE_MIN, IDLE_MAX))
    end
  elseif state == 'windup' then
    if self.stateTimer <= 0 then
      self:fireSpread(player)
      self:setState('spit', SPIT_TIME)
    end
  elseif state == 'spit' then
    if self.stateTimer <= 0 then
      self:setState('recoil', RECOIL_TIME)
    end
  elseif state == 'recoil' then
    if self.stateTimer <= 0 then
      self:setState('idle', rand(IDLE_MIN, IDLE_MAX))
    end
  end
end

-- ---------------------------------------------------------------------------
-- Transition: sink, hide, pop
-- ---------------------------------------------------------------------------

function BigBoned:startSink()
  self.invulnerable = true
  self.holeX, self.holeY = self.x, self.y + BigBoned.BODY_FEET_DY
  self.holeAlpha, self.sinkFrac = 0, 0
  self.health = math.max(self.health, 1)
  self:setState('sink', SINK_TIME)
end

function BigBoned:addDust(count)
  for _ = 1, count do
    local angle = rand(0, PI2)
    local radius = rand(10, 60)
    self.dust[#self.dust + 1] = {
      x = self.holeX + math.cos(angle) * radius,
      y = self.holeY + math.sin(angle) * radius * 0.35,
      vx = rand(-20, 20), vy = rand(-70, -30),
      life = rand(0.35, 0.7), maxLife = 0.7, size = math.random(3, 5),
    }
  end
end

function BigBoned:updateTransition(dt)
  self.stateTimer = self.stateTimer - dt
  local state = self.state
  if state == 'sink' then
    local p = 1 - math.max(0, self.stateTimer) / SINK_TIME
    local steps = BigBoned.STEP_FPS
    local stepped = math.floor(p * SINK_TIME * steps) / (SINK_TIME * steps)
    self.holeAlpha = math.min(1, stepped / 0.25)
    self.sinkFrac = math.max(0, (stepped - 0.25) / 0.75)
    if self.stateTimer <= 0 then
      self.sinkFrac = 1
      self.rumbleTimer = 0
      self:setState('hidden', HIDDEN_TIME)
    end
  elseif state == 'hidden' then
    self.holeAlpha = 1
    self.rumbleTimer = self.rumbleTimer - dt
    if self.rumbleTimer <= 0 then
      self.rumbleTimer = 0.5
      self:shake(1.5)
      self:addDust(4)
    end
    if self.stateTimer <= 0 then
      -- Only the skull comes out.
      self.phase = 2
      self.radius = BigBoned.SKULL_RADIUS
      self.width, self.height = 92, 92
      self.x, self.y = self.holeX, self.holeY - BigBoned.SKULL_FEET_DY
      self.vx, self.vy = 0, 0
      self.rollAngle = 0
      self:shake(10)
      self:addDust(10)
      self:setState('pop', POP_TIME)
    end
  elseif state == 'pop' then
    local p = 1 - math.max(0, self.stateTimer) / POP_TIME
    self.popHeight = math.sin(p * math.pi) * 54
    self.holeAlpha = 1 - p
    if p > 0.5 then
      self.invulnerable = false -- hittable once it has cleared the hole
    end
    if self.stateTimer <= 0 then
      self.popHeight, self.holeAlpha = 0, 0
      self.invulnerable = false
      self.nextSpitTimer = rand(SPIT_MIN, SPIT_MAX)
      self:setState('roll', 1)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Phase 2: the rolling skull
-- ---------------------------------------------------------------------------

function BigBoned:moveSkull(dt)
  local minX, maxX, minY, maxY = self:bounds()
  local r = BigBoned.SKULL_RADIUS * 0.85
  local steps = math.max(1, math.ceil(math.max(math.abs(self.vx * dt), math.abs(self.vy * dt)) / 6))
  local stepX, stepY = self.vx * dt / steps, self.vy * dt / steps
  for _ = 1, steps do
    self.x, self.y = self.x + stepX, self.y + stepY
    if self.x < minX + r then self.x = minX + r; self.vx = math.abs(self.vx) * BOUNCE_KEEP; stepX = self.vx * dt / steps end
    if self.x > maxX - r then self.x = maxX - r; self.vx = -math.abs(self.vx) * BOUNCE_KEEP; stepX = self.vx * dt / steps end
    if self.y < minY + r then self.y = minY + r; self.vy = math.abs(self.vy) * BOUNCE_KEEP; stepY = self.vy * dt / steps end
    if self.y > maxY - r then self.y = maxY - r; self.vy = -math.abs(self.vy) * BOUNCE_KEEP; stepY = self.vy * dt / steps end
    for _, rect in ipairs(self.world.solidObstacles or {}) do
      local hit, dx, dy, nx, ny = circleHitsRect(self.x, self.y, r, rect)
      if hit then
        local d = math.sqrt(dx * dx + dy * dy)
        local ux, uy
        if d > 0.001 then
          ux, uy = dx / d, dy / d
        else
          ux, uy = (self.vx >= 0) and -1 or 1, 0
        end
        self.x, self.y = nx + ux * r, ny + uy * r
        local dot = self.vx * ux + self.vy * uy
        if dot < 0 then -- reflect with some momentum kept
          self.vx = (self.vx - 2 * dot * ux) * BOUNCE_KEEP
          self.vy = (self.vy - 2 * dot * uy) * BOUNCE_KEEP
        end
        stepX, stepY = self.vx * dt / steps, self.vy * dt / steps
      end
    end
  end
end

-- Rolling without slipping: the rotation follows the ground distance covered.
function BigBoned:applyRolling(dt)
  local speed = math.sqrt(self.vx * self.vx + self.vy * self.vy)
  if speed < 0.5 then return end
  local direction
  if math.abs(self.vx) >= math.abs(self.vy) then
    direction = self.vx >= 0 and 1 or -1
  else
    direction = self.vy >= 0 and 1 or -1
  end
  self.rollAngle = (self.rollAngle + direction * speed / 42 * dt) % PI2 -- 42 px: roll radius
end

function BigBoned:updatePhaseTwo(dt, player)
  local state = self.state
  if state == 'roll' then
    local dx, dy = player.x - self.x, player.y - self.y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 1 then
      self.vx = self.vx + dx / distance * ROLL_ACCEL * dt
      self.vy = self.vy + dy / distance * ROLL_ACCEL * dt
    end
    local drag = math.exp(-ROLL_DRAG * dt)
    self.vx, self.vy = self.vx * drag, self.vy * drag
    local speed = math.sqrt(self.vx * self.vx + self.vy * self.vy)
    if speed > ROLL_MAX then
      self.vx, self.vy = self.vx / speed * ROLL_MAX, self.vy / speed * ROLL_MAX
    end
    self:moveSkull(dt)
    self:applyRolling(dt)
    self.nextSpitTimer = self.nextSpitTimer - dt
    if self.nextSpitTimer <= 0 then
      self:setState('decel', 0.8)
    end
  elseif state == 'decel' then
    local drag = math.exp(-DECEL_RATE * dt)
    self.vx, self.vy = self.vx * drag, self.vy * drag
    self:moveSkull(dt)
    self:applyRolling(dt)
    self.stateTimer = self.stateTimer - dt
    local speed = math.sqrt(self.vx * self.vx + self.vy * self.vy)
    if speed < 25 or self.stateTimer <= 0 then
      self.vx, self.vy = 0, 0
      self.rollAngle = 0 -- snaps upright
      self.fired = false
      self:setState('upright', UPRIGHT_WINDUP + UPRIGHT_HOLD)
    end
  elseif state == 'upright' then
    self.stateTimer = self.stateTimer - dt
    if not self.fired and self.stateTimer <= UPRIGHT_HOLD then
      self.fired = true
      local aim = atan2(player.y - self.y, player.x - self.x)
      local count = math.random(1, 3)
      for i = 1, count do
        local angle = aim + (i - (count + 1) / 2) * 0.32
        self:fireProjectile('bone', self.x, self.y, angle, BigBoned.BONE_SPEED)
      end
    end
    if self.stateTimer <= 0 then
      self.nextSpitTimer = rand(SPIT_MIN, SPIT_MAX)
      self:setState('roll', 1)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Update
-- ---------------------------------------------------------------------------

function BigBoned:updateProjectiles(dt, player)
  local minX, maxX, minY, maxY = self:bounds()
  local playerRadius = player.radius or 18
  for i = #self.projectiles, 1, -1 do
    local shot = self.projectiles[i]
    shot.age = (shot.age or 0) + dt
    shot.life = (shot.life or 4) - dt
    shot.x, shot.y = shot.x + shot.vx * dt, shot.y + shot.vy * dt
    local remove = shot.life <= 0 or shot.alive == false
      or shot.x < minX - 8 or shot.x > maxX + 8 or shot.y < minY - 8 or shot.y > maxY + 8
    if not remove then
      for _, rect in ipairs(self.world.solidObstacles or {}) do
        if shot.x > rect.x and shot.x < rect.x + rect.width
            and shot.y > rect.y and shot.y < rect.y + rect.height then
          remove = true
          break
        end
      end
    end
    if not remove and player.stats and player.stats.health > 0 then
      local dx, dy = player.x - shot.x, player.y - shot.y
      local reach = playerRadius + (shot.radius or 10)
      if dx * dx + dy * dy <= reach * reach then
        player:takeDamage(shot.damage or BigBoned.SHOT_DAMAGE)
        remove = true
      end
    end
    if remove then
      table.remove(self.projectiles, i)
    end
  end
end

function BigBoned:update(dt, player, world)
  if world then self.world = world end
  self.animationTime = self.animationTime + dt
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  self.contactCooldown = math.max(0, (self.contactCooldown or 0) - dt)
  for i = #self.dust, 1, -1 do
    local d = self.dust[i]
    d.life = d.life - dt
    d.x, d.y = d.x + d.vx * dt, d.y + d.vy * dt
    if d.life <= 0 then table.remove(self.dust, i) end
  end
  if not self.alive then
    self.projectiles = {}
    return
  end

  if self.phase == 1 then
    if self.state == 'sink' or self.state == 'hidden' or self.state == 'pop' then
      self:updateTransition(dt)
    else
      self:updatePhaseOne(dt, player)
    end
  elseif self.state == 'pop' then
    self:updateTransition(dt)
  else
    self:updatePhaseTwo(dt, player)
  end
  self:updateProjectiles(dt, player)

  if self.contactCooldown <= 0 and player.stats and player.stats.health > 0
      and self:touchesPlayer(player) then
    self.contactCooldown = BigBoned.CONTACT_COOLDOWN
    player:takeDamage(BigBoned.CONTACT_DAMAGE)
  end
end

-- ---------------------------------------------------------------------------
-- Combat interface
-- ---------------------------------------------------------------------------

function BigBoned:touchesPlayer(player)
  if not self.alive then return false end
  if self.state == 'sink' or self.state == 'hidden' then return false end
  if self.phase == 2 and self.state == 'pop' then return false end
  local playerRadius = player.radius or 18
  local reach = self.radius * 0.9 + playerRadius * 0.8
  local dx, dy = player.x - self.x, player.y - self.y
  return dx * dx + dy * dy <= reach * reach
end

function BigBoned:takeDamage(amount)
  if not self.alive or self.invulnerable or not amount or amount <= 0 then
    return false
  end
  self.health = math.max(0, self.health - amount)
  self.hitFlashTimer = 0.12
  if self.phase == 1 then
    if self.health <= self.maxHealth * 0.5 then
      self:startSink()
    end
    return false
  end
  if self.health <= 0 then
    self.alive = false
    self.projectiles = {}
    return true
  end
  return false
end

-- Brimstone-style squash and stretch the skull plays when it spits bones: a decaying sine
-- (like breathless.lua's head pop) with the progress held in STEP_FPS steps. Positive =
-- up and stretched, negative = down and squashed; 0 outside the post-spit hold.
function BigBoned:getSpitBounce()
  if self.state ~= 'upright' or not self.fired then
    return 0
  end
  local elapsed = UPRIGHT_HOLD - math.max(0, self.stateTimer)
  local p = math.min(1, elapsed / UPRIGHT_HOLD)
  local steps = UPRIGHT_HOLD * BigBoned.STEP_FPS
  local stepP = math.floor(p * steps) / steps
  return math.exp(-4.5 * stepP) * math.sin(stepP * math.pi * 5)
end

function BigBoned:getTargets()
  if not self.alive or self.invulnerable then
    return {}
  end
  return { self }
end

return BigBoned
-- Peeler: the Kitchen boss. A giant, slightly rotten banana.
--
-- Phase 1 (100% -> 50%): fights like Mom's Foot. It leaps off-screen, a shadow chases
-- Matthew, locks, and the banana slams down (ring of sweat shots), squishes (punish
-- window), then curls up and fires an aimed spread before leaping again.
-- Phase 2 (< 50%): it bursts into three peeled cores (Smiling, Droopy, Angry), 15 HP
-- each, that move like Dips from The Binding of Isaac: pause, quick dash, repeat.
--
-- Standard boss interface: new, update, takeDamage, getTargets, touchesPlayer,
-- projectiles, onScreenShake. Everything is plain data (except the proxy cache), so
-- main.lua's saveEntity / restoreEntity can snapshot it with a field list.

local Peeler = {}
Peeler.__index = Peeler

Peeler.MAX_HEALTH = 84            -- phase 1 body HP; the split happens at half of this
Peeler.CORE_HEALTH = 15
Peeler.BODY_RADIUS = 52
Peeler.CORE_RADIUS = 22
Peeler.SLAM_RADIUS = 84
Peeler.SLAM_DAMAGE = 20           -- one heart
Peeler.SHOT_DAMAGE = 10
Peeler.CONTACT_DAMAGE = 10        -- half a heart
Peeler.SHOT_RADIUS = 10
Peeler.SHOT_SPEED = 300

Peeler.TRACK_TIME = 0.95        -- shadow chase (fair telegraph, with the lock below)
Peeler.LOCK_TIME = 0.4         -- locked shadow warning
Peeler.SLAM_FALL_TIME = 0.09   -- super fast drop
Peeler.SQUISH_TIME = 0.85
Peeler.CURL_TIME = 1.0
Peeler.LEAP_TIME = 0.18        -- shoots up into the sky
Peeler.SPLIT_TIME = 0.5

local CORE_KINDS = { 'smiling', 'droopy', 'angry' }
local PI2 = math.pi * 2
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end -- LuaJIT / 5.3+

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function rand(lo, hi) return lo + math.random() * (hi - lo) end

function Peeler.new(world)
  local self = setmetatable({}, Peeler)
  self.kind = 'peeler'
  self.world = world
  self.maxHealth = Peeler.MAX_HEALTH
  self.health = Peeler.MAX_HEALTH
  self.alive = true
  self.phase = 1               -- 1 = banana, 2 = cores
  self.radius = Peeler.BODY_RADIUS
  self.width, self.height = 96, 96
  self.x = world.width / 2
  self.y = world.height * 0.38
  self.state = 'intro'         -- intro, leap, track, lock, slam, squish, curl, split
  self.stateTimer = 0.9
  self.stateDuration = 0.9
  self.animationTime = 0
  self.hitFlashTimer = 0
  self.contactCooldown = 0
  self.shadowX, self.shadowY = self.x, self.y
  self.shadowGrow = 0          -- 0..1 over the tracking time
  self.slamImpact = 0          -- brief timer for the landing squash
  self.projectiles = {}
  self.particles = {}
  self.cores = {}
  self.pendingMinis = false
  self.invulnerable = true
  self.onScreenShake = nil
  self.facingLeft = false
  self.splitDone = false
  return self
end

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

function Peeler:shake(strength)
  if self.onScreenShake then
    self.onScreenShake(strength)
  end
end

function Peeler:isInvulnerable()
  return self.invulnerable == true
end

function Peeler:bounds()
  local w = self.world
  local wall = w.wall or 64
  return wall, w.width - wall, wall, w.height - wall
end

function Peeler:fireShot(x, y, dirX, dirY, speed, damage, extra)
  local length = math.sqrt(dirX * dirX + dirY * dirY)
  if length < 0.0001 then
    dirX, dirY, length = 0, 1, 1
  end
  dirX, dirY = dirX / length, dirY / length
  local shot = {
    x = x, y = y,
    vx = dirX * speed, vy = dirY * speed,
    radius = Peeler.SHOT_RADIUS,
    damage = damage or Peeler.SHOT_DAMAGE,
    life = 4,
    age = 0,
    alive = true,
    scale = (extra and extra.scale) or 2,
  }
  self.projectiles[#self.projectiles + 1] = shot
  return shot
end

function Peeler:spawnParticles(x, y, count, spread)
  for _ = 1, count do
    local angle = rand(0, PI2)
    local speed = rand(40, spread or 220)
    self.particles[#self.particles + 1] = {
      x = x, y = y,
      vx = math.cos(angle) * speed, vy = math.sin(angle) * speed - 60,
      life = rand(0.4, 0.9), maxLife = 0.9,
      size = math.random(3, 6),
      color = (math.random() < 0.5) and 'yellow' or 'bruise',
    }
  end
end

function Peeler:aimAt(player, fromX, fromY)
  return player.x - fromX, player.y - fromY
end

-- ---------------------------------------------------------------------------
-- Phase 1 state machine
-- ---------------------------------------------------------------------------

function Peeler:setState(name, duration)
  self.state = name
  self.stateTimer = duration
  self.stateDuration = duration
end

function Peeler:startLeap()
  self.invulnerable = true
  self:setState('leap', Peeler.LEAP_TIME)
end

function Peeler:startTrack(player)
  self.invulnerable = true
  self.x, self.y = -400, -400 -- off-screen; the shadow is what the room sees
  self.shadowX = clamp(player.x, select(1, self:bounds()) + 40, select(2, self:bounds()) - 40)
  self.shadowY = clamp(player.y, select(3, self:bounds()) + 40, select(4, self:bounds()) - 40)
  self.shadowGrow = 0
  self:setState('track', Peeler.TRACK_TIME)
end

function Peeler:startSlam()
  self.x, self.y = self.shadowX, self.shadowY
  self:setState('slam', Peeler.SLAM_FALL_TIME)
end

function Peeler:land(player)
  self.invulnerable = true
  self.slamImpact = 0.2
  self:shake(10)
  self:spawnParticles(self.x, self.y, 10, 200)
  local dx, dy = player.x - self.x, player.y - self.y
  if dx * dx + dy * dy <= Peeler.SLAM_RADIUS * Peeler.SLAM_RADIUS then
    player:takeDamage(Peeler.SLAM_DAMAGE)
  end
  for i = 0, 5 do
    local angle = i / 6 * PI2 + rand(-0.05, 0.05)
    self:fireShot(self.x, self.y, math.cos(angle), math.sin(angle), Peeler.SHOT_SPEED)
  end
  if math.random() < 0.25 then
    self:popMinis(math.random(1, 2))
  end
  self.invulnerable = false -- squish punish window opens next
  self:setState('squish', Peeler.SQUISH_TIME)
end

function Peeler:updatePhaseOne(dt, player)
  self.stateTimer = self.stateTimer - dt
  local state = self.state
  if state == 'intro' then
    self.invulnerable = true
    if self.stateTimer <= 0 then
      self:startLeap()
    end
  elseif state == 'leap' then
    self.y = self.y - (dt / Peeler.LEAP_TIME) * 900
    if self.stateTimer <= 0 then
      self:startTrack(player)
    end
  elseif state == 'track' then
    local progress = 1 - math.max(0, self.stateTimer) / Peeler.TRACK_TIME
    self.shadowGrow = progress
    local minX, maxX, minY, maxY = self:bounds()
    local speed = 230
    local dx, dy = player.x - self.shadowX, player.y - self.shadowY
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist > 1 then
      local step = math.min(dist, speed * dt)
      self.shadowX = clamp(self.shadowX + dx / dist * step, minX + 40, maxX - 40)
      self.shadowY = clamp(self.shadowY + dy / dist * step, minY + 40, maxY - 40)
    end
    if self.stateTimer <= 0 then
      self:setState('lock', Peeler.LOCK_TIME)
    end
  elseif state == 'lock' then
    self.shadowGrow = 1
    if self.stateTimer <= 0 then
      self:startSlam()
    end
  elseif state == 'slam' then
    -- Drops in from above over SLAM_FALL_TIME.
    local progress = 1 - math.max(0, self.stateTimer) / Peeler.SLAM_FALL_TIME
    self.fallOffset = (1 - progress) * 420
    if self.stateTimer <= 0 then
      self.fallOffset = 0
      self:land(player)
    end
  elseif state == 'squish' then
    self.slamImpact = math.max(0, self.slamImpact - dt)
    if self.stateTimer <= 0 then
      self.invulnerable = false
      self:setState('curl', Peeler.CURL_TIME)
      self.curlShot = false
    end
  elseif state == 'curl' then
    -- Fires its aimed 3-shot spread midway through the curl, then launches.
    if not self.curlShot and self.stateTimer <= Peeler.CURL_TIME * 0.55 then
      self.curlShot = true
      local dx, dy = self:aimAt(player, self.x, self.y)
      local base = atan2(dy, dx)
      for i = -1, 1 do
        local a = base + i * 0.22
        self:fireShot(self.x, self.y, math.cos(a), math.sin(a), Peeler.SHOT_SPEED * 1.1)
      end
    end
    self.facingLeft = player.x < self.x
    if self.stateTimer <= 0 then
      self:startLeap()
    end
  end
end

-- ---------------------------------------------------------------------------
-- Cores
-- ---------------------------------------------------------------------------

Peeler.CORE_SPEEDS = { droopy = 95, smiling = 145, angry = 205 } -- px/s, same as Mini Banana
Peeler.CORE_STEER = 5
Peeler.CORE_ROLL_STEPS = 16
Peeler.CORE_FIRST_FRAME = { smiling = 1, droopy = 3, angry = 5 }

local function newCore(kind, x, y, index)
  return {
    kind = kind, index = index,
    x = x, y = y,
    health = Peeler.CORE_HEALTH, maxHealth = Peeler.CORE_HEALTH,
    alive = true,
    radius = Peeler.CORE_RADIUS,
    width = 44, height = 44, -- collision box while rolling
    speed = Peeler.CORE_SPEEDS[kind],
    vx = 0, vy = 0,
    rollAngle = rand(0, PI2),
    stuck = false, sidestep = 1, sidestepTimer = 0,
    flash = 0,
    shotTimer = rand(1.5, 3),
    animationTime = 0,
    spawnGrace = 0.35,
  }
end

-- Sheet frame 1-6 (peeler.png bottom row): full while health > 50%, half-bitten at <= 50%.
function Peeler.coreFrame(core)
  local first = Peeler.CORE_FIRST_FRAME[core.kind] or 1
  local bitten = core.health <= (core.maxHealth or Peeler.CORE_HEALTH) * 0.5
  return first + (bitten and 1 or 0)
end

function Peeler:split()
  self.splitDone = true
  self.phase = 2
  self.invulnerable = true
  self.projectiles = self.projectiles or {}
  self:setState('split', Peeler.SPLIT_TIME)
  self:shake(14)
  self:spawnParticles(self.x, self.y, 28, 280)
  local x, y = self.x, self.y
  if x < 0 or y < 0 then -- split while off-screen: burst where the shadow is
    x, y = self.shadowX, self.shadowY
  end
  self.x, self.y = x, y
  local offsets = { { -56, 10 }, { 56, 10 }, { 0, -48 } }
  -- keep any mini cores that already popped; fill up to 3 cores in total
  local alive = 0
  for _, core in ipairs(self.cores) do
    if core.alive then alive = alive + 1 end
  end
  for i, kind in ipairs(CORE_KINDS) do
    local has = false
    for _, core in ipairs(self.cores) do
      if core.kind == kind then has = true end
    end
    if not has then
      local o = offsets[i]
      self.cores[#self.cores + 1] = newCore(kind, x + o[1], y + o[2], i)
    end
  end
  self.health = self:coreHealth()
  self.maxHealth = math.max(self.maxHealth, self.health)
end

-- Landing from a stomp can pop MiniBanana enemies. peeler.lua has no access to the room's
-- enemy list, so it queues requests; main.lua turns them into MiniBanana.new(...) enemies.
function Peeler:popMinis(count)
  self.spawnRequests = self.spawnRequests or {}
  local variants = { 'smiling', 'droopy', 'angry' }
  for _ = 1, count do
    local angle = rand(0, PI2)
    local x = clamp(self.x + math.cos(angle) * 80, self:bounds() + 32, select(2, self:bounds()) - 32)
    local y = clamp(self.y + math.sin(angle) * 80, select(3, self:bounds()) + 32, select(4, self:bounds()) - 32)
    self.spawnRequests[#self.spawnRequests + 1] = {
      type = 'mini_banana', variant = variants[math.random(#variants)], x = x, y = y,
    }
  end
end

function Peeler:coreHealth()
  local total = 0
  for _, core in ipairs(self.cores) do
    if core.alive then total = total + core.health end
  end
  return total
end

local function coreBlockedAt(x, y, core, world)
  local halfWidth, halfHeight = core.width / 2, core.height / 2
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

-- Axis-by-axis movement in small steps so a core slides along walls and furniture.
local function coreMove(core, world, vx, vy, dt)
  local steps = math.max(1, math.ceil(math.max(math.abs(vx * dt), math.abs(vy * dt)) / 4))
  local stepX, stepY = vx * dt / steps, vy * dt / steps
  local startX, startY = core.x, core.y
  for _ = 1, steps do
    if stepX ~= 0 and not coreBlockedAt(core.x + stepX, core.y, core, world) then
      core.x = core.x + stepX
    end
    if stepY ~= 0 and not coreBlockedAt(core.x, core.y + stepY, core, world) then
      core.y = core.y + stepY
    end
  end
  local dx, dy = core.x - startX, core.y - startY
  return math.sqrt(dx * dx + dy * dy)
end

-- Chase roll (same behaviour as mini_banana.lua): steer smoothly toward Matthew, sidestep
-- furniture that blocks the way, and spin with the distance travelled.
function Peeler:updateCore(core, dt, player)
  core.animationTime = core.animationTime + dt
  core.flash = math.max(0, (core.flash or 0) - dt)
  core.spawnGrace = math.max(0, (core.spawnGrace or 0) - dt)
  core.speed = core.speed or Peeler.CORE_SPEEDS[core.kind]

  local dx, dy = player.x - core.x, player.y - core.y
  local distance = math.sqrt(dx * dx + dy * dy)
  local targetVX, targetVY = 0, 0
  if distance > 1 then
    targetVX, targetVY = dx / distance * core.speed, dy / distance * core.speed
    if core.stuck then
      if (core.sidestepTimer or 0) <= 0 then
        core.sidestep = math.random() < 0.5 and 1 or -1
      end
      core.sidestepTimer = 0.9
    end
    if (core.sidestepTimer or 0) > 0 then
      targetVX = targetVX + (-dy / distance) * core.speed * 1.5 * core.sidestep
      targetVY = targetVY + (dx / distance) * core.speed * 1.5 * core.sidestep
      core.sidestepTimer = core.sidestepTimer - dt
    end
  end
  local follow = 1 - math.exp(-Peeler.CORE_STEER * dt)
  core.vx = (core.vx or 0) + (targetVX - (core.vx or 0)) * follow
  core.vy = (core.vy or 0) + (targetVY - (core.vy or 0)) * follow

  local travelled = coreMove(core, self.world, core.vx, core.vy, dt)
  core.stuck = distance > 60 and travelled < core.speed * dt * 0.4
  local direction = core.vx < 0 and -1 or 1
  core.rollAngle = ((core.rollAngle or 0) + direction * travelled / 16) % PI2

  -- Flavor: Smiling spits an aimed shot now and then; Droopy a slower one.
  core.shotTimer = (core.shotTimer or 2) - dt
  if core.shotTimer <= 0 then
    if core.kind == 'smiling' then
      core.shotTimer = rand(2.2, 3.6)
      self:fireShot(core.x, core.y, player.x - core.x, player.y - core.y, 250)
    elseif core.kind == 'droopy' then
      core.shotTimer = rand(3, 4.5)
      self:fireShot(core.x, core.y, player.x - core.x, player.y - core.y, 150)
    else
      core.shotTimer = rand(3, 5)
    end
  end
end

function Peeler:updatePhaseTwo(dt, player)
  if self.state == 'split' then
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 then
      self.state = 'cores'
    end
  end
  self.health = self:coreHealth()
end

function Peeler:updateCores(dt, player)
  for _, core in ipairs(self.cores) do
    if core.alive then
      self:updateCore(core, dt, player)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Update
-- ---------------------------------------------------------------------------

function Peeler:updateProjectiles(dt, player)
  local minX, maxX, minY, maxY = self:bounds()
  local playerRadius = player.radius or 18
  for i = #self.projectiles, 1, -1 do
    local shot = self.projectiles[i]
    shot.age = (shot.age or 0) + dt
    shot.life = (shot.life or 4) - dt
    shot.x = shot.x + shot.vx * dt
    shot.y = shot.y + shot.vy * dt
    local remove = shot.life <= 0 or shot.alive == false
    if shot.x < minX - 8 or shot.x > maxX + 8 or shot.y < minY - 8 or shot.y > maxY + 8 then
      remove = true
    end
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
      local reach = playerRadius + (shot.radius or Peeler.SHOT_RADIUS)
      if dx * dx + dy * dy <= reach * reach then
        player:takeDamage(shot.damage or Peeler.SHOT_DAMAGE)
        remove = true
      end
    end
    if remove then
      table.remove(self.projectiles, i)
    end
  end
end

function Peeler:updateParticles(dt)
  for i = #self.particles, 1, -1 do
    local p = self.particles[i]
    p.life = p.life - dt
    p.x = p.x + p.vx * dt
    p.y = p.y + p.vy * dt
    p.vy = p.vy + 380 * dt
    if p.life <= 0 then
      table.remove(self.particles, i)
    end
  end
end

function Peeler:update(dt, player, world, flames)
  if world then self.world = world end
  self.animationTime = self.animationTime + dt
  self.hitFlashTimer = math.max(0, (self.hitFlashTimer or 0) - dt)
  self.contactCooldown = math.max(0, (self.contactCooldown or 0) - dt)
  self:updateParticles(dt)

  if not self.alive then
    self.projectiles = {}
    return
  end

  self:updateCores(dt, player)
  if self.phase == 1 then
    self:updatePhaseOne(dt, player)
    if self.health <= self.maxHealth * 0.5 and self.state ~= 'split' and not self.splitDone then
      self:split()
    end
  else
    self:updatePhaseTwo(dt, player)
    if self.health <= 0 or self:coreHealth() <= 0 then
      self.health = 0
      self.alive = false
      self.projectiles = {}
    end
  end

  self:updateProjectiles(dt, player)

  -- contact damage (half a heart, with a cooldown)
  if self.alive and self.contactCooldown <= 0 and player.stats and player.stats.health > 0 then
    if self:touchesPlayer(player) then
      self.contactCooldown = 0.8
      player:takeDamage(Peeler.CONTACT_DAMAGE)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Damage / targets
-- ---------------------------------------------------------------------------

function Peeler:touchesPlayer(player)
  if not self.alive then return false end
  local pr = player.radius or 18
  if self.phase == 1 and self.state ~= 'leap' and self.state ~= 'track'
      and self.state ~= 'lock' and self.state ~= 'intro' and self.x >= 0 then
    local dx, dy = player.x - self.x, player.y - self.y
    local reach = Peeler.BODY_RADIUS * 0.8 + pr
    if dx * dx + dy * dy <= reach * reach then
      return true
    end
  end
  for _, core in ipairs(self.cores) do
    if core.alive and (core.spawnGrace or 0) <= 0 then
      local dx, dy = player.x - core.x, player.y - core.y
      local reach = core.radius * 0.9 + pr
      if dx * dx + dy * dy <= reach * reach then
        return core
      end
    end
  end
  return false
end

function Peeler:takeDamage(amount)
  if not self.alive or self.invulnerable or amount <= 0 then
    return
  end
  if self.phase == 1 then
    self.health = math.max(0, self.health - amount)
    self.hitFlashTimer = 0.12
    if self.health <= self.maxHealth * 0.5 and not self.splitDone then
      self:split()
    end
  end
end

function Peeler:damageCore(core, amount)
  if not core.alive or amount <= 0 then
    return
  end
  core.health = math.max(0, core.health - amount)
  core.flash = 0.12
  if core.health <= 0 then
    core.alive = false
    self:spawnParticles(core.x, core.y, 10, 180)
    self:shake(4)
  end
  self.health = self:coreHealth()
  if self.health <= 0 and self.phase == 2 then
    self.alive = false
    self.x, self.y = core.x, core.y
    self.projectiles = {}
  end
end

-- Parts for View.addPartTargets (new proxy tables are fine; they're cached so main.lua
-- sees the same tables every call, which keeps piercing shots from re-hitting).
function Peeler:getTargets()
  local targets = {}
  if not self.alive then
    return targets
  end
  if self.phase == 1 and not self.invulnerable then
    targets[1] = self
  end
  self.proxies = self.proxies or setmetatable({}, { __mode = 'k' })
  for _, core in ipairs(self.cores) do
    if core.alive then
      local proxy = self.proxies[core]
      if not proxy then
        proxy = { isPeelerCore = true }
        local owner = self
        proxy.takeDamage = function(p, amount) owner:damageCore(core, amount) end
        self.proxies[core] = proxy
      end
      proxy.x, proxy.y = core.x, core.y
      proxy.radius = core.radius
      proxy.width, proxy.height = core.radius * 2, core.radius * 2
      proxy.health, proxy.maxHealth = core.health, core.maxHealth
      proxy.alive = core.alive
      proxy.kind = 'peeler_core'
      targets[#targets + 1] = proxy
    end
  end
  return targets
end

return Peeler
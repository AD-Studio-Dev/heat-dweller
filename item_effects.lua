-- Item effects that need their own state: Lollipop spin, Hand Mirror clone, Can of Beans
-- farts, Garlic breath, Playdough Shield reflection, Caramel Apple slow, Kitchen Knife bleed,
-- Spoiled Ice Cream flies, Mr. Buh, Unlit Candle homing, the Oven Mitts steam puff, the
-- poison / slow / bleed / launch statuses, and the Fire Extinguisher's wet slow.
-- main.lua owns one instance (View.fx). Nothing here knows about specific enemy types: a
-- target is any table with x, y, alive (and optionally width, health, maxHealth).
local Sfx = require('sfx')
local Wet = require('wet')

local ItemEffects = {}
ItemEffects.__index = ItemEffects

local GARLIC_PATH = 'resources/gfx/effects/garlic_circle.png'
local FART_PATH = 'resources/gfx/effects/fart_cloud.png' -- 128x32, four 32x32 frames
local FART_FRAMES, FART_CELL, FART_SCALE = 4, 32, 6
local FART_DURATION, FART_RADIUS, FART_KNOCK_SPEED, FART_KNOCK_TIME = 1.1, 120, 320, 0.2
local POISON_TIME, POISON_DPS, POISON_TICK = 4, 4, 0.25
-- Garlic: breath poisons nearby enemies for 3 seconds at 3 damage per second.
local GARLIC_RADIUS, GARLIC_TIME, GARLIC_DPS, GARLIC_REFRESH = 72, 3, 3, 0.3
-- Playdough Shield: reflects enemy shots that reach Matthew for 5 seconds after a hit.
local SHIELD_TIME, SHIELD_RADIUS = 5, 56
-- Kitchen Knife: bleeding deals 1 damage a second for 5 seconds.
local BLEED_TIME, BLEED_DPS, BLEED_TICK = 5, 1, 1

local LOLLIPOP_DURATION, LOLLIPOP_SPIN_SPEED = 0.9, 14 -- seconds, radians per second
local LOLLIPOP_DRIFT, LOLLIPOP_REACH, LOLLIPOP_HIT_RADIUS, LOLLIPOP_SCALE = 220, 73, 38, 3
local LOLLIPOP_LAUNCH_SPEED, LOLLIPOP_LAUNCH_TIME, LOLLIPOP_LAUNCH_DAMAGE = 1000, 0.35, 3
local BIG_TARGET_HEALTH = 120 -- bosses: never stuck or knocked about, they just take damage

local MIRROR_DURATION, MIRROR_OFFSET_X = 8, -96
local MIRROR_MUZZLE_FORWARD = 11 -- px the clone's shots start ahead of it, in the aim direction
local STICKY_SLOW_TIME, STICKY_SLOW_FACTOR = 3, 0.5

-- Spoiled Ice Cream: 3-4 friendly flies that orbit Matthew, then home in on enemies.
local FLY_PATH = 'resources/gfx/effects/friendly_fly.png' -- 64x16: two 32x16 wing frames
local FLY_CELL_WIDTH, FLY_CELL_HEIGHT, FLY_FRAMES, FLY_SCALE, FLY_FPS = 32, 16, 2, 2, 14
local FLY_MAX, FLY_LIFETIME, FLY_ORBIT_RADIUS, FLY_ORBIT_SPEED = 6, 14, 64, 3
local FLY_SIGHT, FLY_SPEED, FLY_TURN, FLY_DAMAGE_MULTIPLIER = 460, 420, 9, 1.25

-- Mr. Buh: a blocker familiar that trails Matthew.
local BUH_PATH = 'resources/gfx/effects/mr_buh.png' -- 512x32: frames 1-8 front, 9-16 back
local BUH_CELL, BUH_FRAMES, BUH_SCALE, BUH_FPS = 32, 16, 2, 10
local BUH_TRAIL, BUH_LIFT, BUH_FOLLOW = 54, 10, 6 -- px behind, px up, how quickly he catches up
local BUH_BOB_HEIGHT, BUH_BOB_SPEED = 4, 3.2
local BUH_BLOCK_RADIUS, BUH_SHOT_RADIUS = 24, 8 -- the second is for shots without a radius
local BUH_HITS, BUH_REGROW_TIME, BUH_SMALL_SCALE = 3, 6, 0.2
local BUH_BLAST_RADIUS, BUH_KNOCK_SPEED, BUH_KNOCK_TIME = 60, 600, 0.2
local BUH_RING_TIME = 0.3
local TEDDY_BEAR_ORBIT_RADIUS, TEDDY_BEAR_ORBIT_SPEED = 58, 2.6
local TEDDY_BEAR_CONTACT_INTERVAL, TEDDY_BEAR_CONTACT_DAMAGE = 0.35, 4

-- Unlit Candle: sweat gently curves toward the nearest enemy.
local HOMING_RANGE, HOMING_TURN = 235, 1.85 -- px, radians per second

local STEAM_TIME = 0.7

local FACING = { left = { -1, 0 }, right = { 1, 0 }, up = { 0, -1 }, down = { 0, 1 } }

local function isBig(target)
  return (target.maxHealth or target.health or 0) >= BIG_TARGET_HEALTH
end

local function halfSize(target)
  return (target.width or target.size or 40) / 2
end

function ItemEffects.new()
  return setmetatable({
    status = setmetatable({}, { __mode = 'k' }), -- target -> { slow, poison, tick, bleed, bleedTick, launch }
    clouds = {},
    lollipop = nil,
    mirror = nil,
    stickySnapshot = {},
    flies = {},
    bursts = {},
    buh = nil,
    rings = {},
    puffs = {},
    delayedSounds = {},
    homingSnapshot = {},
    shield = 0,
    garlicRefresh = 0,
    teddyBear = nil,
  }, ItemEffects)
end

-- Leaving a room clears transient effects; the Hand Mirror clone and Teddy Bear stay.
function ItemEffects:clearRoom()
  self.status = setmetatable({}, { __mode = 'k' })
  self.clouds = {}
  self.lollipop = nil
  self.stickySnapshot = {}
  self.homingSnapshot = {}
  self.rings = {}
  self.puffs = {}
  self.delayedSounds = {}
  if self.buh then
    self.buh.snap = true -- reappears beside Matthew; blocks taken and size carry over
  end
end -- (friendly flies and the Teddy Bear follow Matthew between rooms)

function ItemEffects:clear()
  self.status = setmetatable({}, { __mode = 'k' })
  self.clouds = {}
  self.lollipop = nil
  self.mirror = nil
  self.stickySnapshot = {}
  self.flies = {}
  self.bursts = {}
  self.buh = nil
  self.rings = {}
  self.puffs = {}
  self.delayedSounds = {}
  self.homingSnapshot = {}
  self.shield = 0
  self.garlicRefresh = 0
  self.teddyBear = nil
end

local function statusOf(self, target)
  local entry = self.status[target]
  if not entry then
    entry = {}
    self.status[target] = entry
  end
  return entry
end

----------------------------------------------------------------------
-- Statuses
----------------------------------------------------------------------

function ItemEffects:applySlow(target, seconds)
  statusOf(self, target).slow = math.max(statusOf(self, target).slow or 0, seconds or STICKY_SLOW_TIME)
end

function ItemEffects:applyPoison(target, seconds, dps)
  local entry = statusOf(self, target)
  if (entry.poison or 0) <= 0 then
    entry.poisonDps = nil
  end
  entry.poison = math.max(entry.poison or 0, seconds or POISON_TIME)
  entry.poisonDps = math.max(entry.poisonDps or 0, dps or POISON_DPS)
  entry.tick = entry.tick or POISON_TICK
end

function ItemEffects:applyBleed(target, seconds)
  local entry = statusOf(self, target)
  entry.bleed = math.max(entry.bleed or 0, seconds or BLEED_TIME)
  entry.bleedTick = entry.bleedTick or BLEED_TICK
end

function ItemEffects:applyBurn(target, ticks, interval, damage)
  local entry = statusOf(self, target)
  entry.burnTicksRemaining = math.max(entry.burnTicksRemaining or 0, ticks or 5)
  entry.burnInterval = interval or 0.75
  entry.burnDamage = math.max(entry.burnDamage or 0, damage or 0)
  entry.burnTimer = entry.burnTimer or entry.burnInterval
end

function ItemEffects:applyStun(target, seconds)
  target.stunTimer = math.max(target.stunTimer or 0, seconds or 0)
  statusOf(self, target).stun = target.stunTimer
end

-- Multiply the dt you give a slowed target's update by this.
-- Caramel slow and the Fire Extinguisher's wet status (wet.lua) don't stack.
function ItemEffects:timeScale(target)
  local entry = self.status[target]
  if entry and (entry.slow or 0) > 0 or (target.wetSlowRemaining or 0) > 0 then
    return STICKY_SLOW_FACTOR
  end
  return 1
end

-- Playdough Shield: called when a hit gets through.
function ItemEffects:startShield()
  self.shield = SHIELD_TIME
end

function ItemEffects:launch(target, dirX, dirY, speed, seconds)
  if isBig(target) then
    return
  end
  local entry = statusOf(self, target)
  entry.launch = { vx = dirX * speed, vy = dirY * speed, time = seconds, total = seconds }
end

-- Caramel shots (`sticky`) and Kitchen Knife shots (`knife`) are ordinary sweat
-- projectiles. Their hit handling lives in the projectile module, so we watch for one
-- disappearing next to a target: sticky shots slow it, knives make it bleed.
function ItemEffects:snapshotSticky(projectiles)
  local snapshot = {}
  for _, projectile in ipairs(projectiles) do
    -- piercing shots slow / bleed via onPierce / onHit instead
    if (projectile.sticky or projectile.knife) and not projectile.pierce
        and not projectile.onHit then -- shots with onHit handle it in sweat_projectile.lua
      snapshot[#snapshot + 1] = { projectile = projectile, x = projectile.x, y = projectile.y }
    end
  end
  self.stickySnapshot = snapshot
end

function ItemEffects:resolveSticky(projectiles, targets)
  if #self.stickySnapshot == 0 then
    return
  end
  local alive = {}
  for _, projectile in ipairs(projectiles) do
    alive[projectile] = true
  end
  for _, entry in ipairs(self.stickySnapshot) do
    if not alive[entry.projectile] then
      local px, py = entry.projectile.x or entry.x, entry.projectile.y or entry.y
      for _, target in ipairs(targets) do
        if target.alive then
          local reach = halfSize(target) + 34
          local nearOld = (target.x - entry.x) ^ 2 + (target.y - entry.y) ^ 2 <= reach * reach
          local nearNew = (target.x - px) ^ 2 + (target.y - py) ^ 2 <= reach * reach
          if nearOld or nearNew then
            if entry.projectile.sticky then
              self:applySlow(target, STICKY_SLOW_TIME)
            end
            if entry.projectile.knife then
              self:applyBleed(target, BLEED_TIME)
            end
            break
          end
        end
      end
    end
  end
  self.stickySnapshot = {}
end

----------------------------------------------------------------------
-- Can of Beans
----------------------------------------------------------------------

function ItemEffects:spawnFart(x, y, ctx)
  self.clouds[#self.clouds + 1] = { x = x, y = y, time = 0, refresh = 0 }
  Sfx.play('fart', 0.92, 1.10)
  for _, target in ipairs(ctx.targets()) do
    if target.alive then
      local dx, dy = target.x - x, target.y - y
      local reach = FART_RADIUS + halfSize(target)
      if dx * dx + dy * dy <= reach * reach then
        self:applyPoison(target, POISON_TIME)
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance < 1 then
          dx, dy, distance = 0, -1, 1
        end
        self:launch(target, dx / distance, dy / distance, FART_KNOCK_SPEED, FART_KNOCK_TIME)
      end
    end
  end
end

----------------------------------------------------------------------
-- Lollipop
----------------------------------------------------------------------

function ItemEffects:startLollipop(player)
  local direction = FACING[player.facing or 'down'] or FACING.down
  self.lollipop = {
    time = 0,
    angle = math.atan2(direction[2], direction[1]),
    stuck = {},
    hitCooldown = {},
  }
  return true
end

local function clampToBounds(entity, bounds)
  if bounds then
    entity.x = math.max(bounds.left, math.min(bounds.right, entity.x))
    entity.y = math.max(bounds.top, math.min(bounds.bottom, entity.y))
  end
end

function ItemEffects:lollipopTip(player)
  local lollipop = self.lollipop
  return player.x + math.cos(lollipop.angle) * LOLLIPOP_REACH,
    player.y - 10 + math.sin(lollipop.angle) * LOLLIPOP_REACH
end

local function updateLollipop(self, dt, ctx)
  local lollipop, player = self.lollipop, ctx.player
  lollipop.time = lollipop.time + dt
  lollipop.angle = lollipop.angle + LOLLIPOP_SPIN_SPEED * dt

  -- Drift toward the way Matthew is facing while he spins.
  local direction = FACING[player.facing or 'down'] or FACING.down
  player.x = player.x + direction[1] * LOLLIPOP_DRIFT * dt
  player.y = player.y + direction[2] * LOLLIPOP_DRIFT * dt
  clampToBounds(player, ctx.bounds)
  if ctx.pushOut then ctx.pushOut(player) end

  local tipX, tipY = self:lollipopTip(player)
  for _, target in ipairs(ctx.targets()) do
    if target.alive then
      if lollipop.stuck[target] then
        target.x, target.y = tipX, tipY
        target.zapTimer = 0.15 -- freezes its AI while it hangs on the lollipop
      else
        local reach = LOLLIPOP_HIT_RADIUS + halfSize(target) * 0.6
        if (target.x - tipX) ^ 2 + (target.y - tipY) ^ 2 <= reach * reach then
          if isBig(target) then
            if (lollipop.hitCooldown[target] or 0) <= 0 then
              ctx.damage(target, player:getDamage())
              lollipop.hitCooldown[target] = 0.4
            end
          else
            ctx.damage(target, player:getDamage())
            if target.alive then
              lollipop.stuck[target] = true
            end
          end
        end
      end
    end
  end
  for target, cooldown in pairs(lollipop.hitCooldown) do
    lollipop.hitCooldown[target] = cooldown - dt
  end

  if lollipop.time >= LOLLIPOP_DURATION then
    -- Spin over: everything stuck flies off the way Matthew faces.
    for target in pairs(lollipop.stuck) do
      if target.alive then
        target.zapTimer = 0
        self:launch(target, direction[1], direction[2], LOLLIPOP_LAUNCH_SPEED, LOLLIPOP_LAUNCH_TIME)
        ctx.damage(target, player:getDamage() * LOLLIPOP_LAUNCH_DAMAGE)
      end
    end
    self.lollipop = nil
  end
end

----------------------------------------------------------------------
-- Hand Mirror
----------------------------------------------------------------------

function ItemEffects:startMirror(player)
  self.mirror = {
    time = 0,
    x = player.x + MIRROR_OFFSET_X,
    y = player.y,
    proxy = setmetatable({ ghostAlpha = 0.5, ghostTint = { 0.7, 0.85, 1 },
      damageInvulnerabilityTimer = 0, foamBurstDirection = false, foamCharge = false,
      foamRecoilStep = false }, { __index = player }),
  }
  return true
end

-- One shot from the clone for every shot Matthew fires, straight along his aim.
-- `spawn(x, y, dirX, dirY)` makes one projectile.
function ItemEffects:onPlayerShot(dirX, dirY, spawn)
  local mirror = self.mirror
  if not mirror then
    return
  end
  local angle = math.atan2(dirY, dirX)
  spawn(mirror.x + math.cos(angle) * MIRROR_MUZZLE_FORWARD,
    mirror.y + math.sin(angle) * MIRROR_MUZZLE_FORWARD, math.cos(angle), math.sin(angle))
end

local function updateMirror(self, dt, ctx)
  local mirror, player = self.mirror, ctx.player
  mirror.time = mirror.time + dt
  if mirror.time >= MIRROR_DURATION then
    self.mirror = nil
    return
  end
  local targetX, targetY = player.x + MIRROR_OFFSET_X, player.y
  local far = (mirror.x - targetX) ^ 2 + (mirror.y - targetY) ^ 2 > 400 * 400
  local follow = far and 1 or math.min(1, dt * 12)
  mirror.x = mirror.x + (targetX - mirror.x) * follow
  mirror.y = mirror.y + (targetY - mirror.y) * follow
  clampToBounds(mirror, ctx.bounds)
  local proxy = mirror.proxy
  proxy.x, proxy.y = mirror.x, mirror.y
  proxy.facing = player.facing
  proxy.headDirection = player.headDirection
end

----------------------------------------------------------------------
-- Spoiled Ice Cream
----------------------------------------------------------------------

function ItemEffects:startIceCream(player)
  local count = math.random(3, 4)
  for index = 1, count do
    if #self.flies >= FLY_MAX then
      break
    end
    local angle = (index - 1) / count * math.pi * 2 + math.random() * 0.5
    self.flies[#self.flies + 1] = {
      x = player.x + math.cos(angle) * FLY_ORBIT_RADIUS,
      y = player.y + math.sin(angle) * FLY_ORBIT_RADIUS * 0.7,
      angle = angle, vx = 0, vy = 0, age = 0, facingLeft = false,
      frameTime = math.random() * 0.5,
    }
  end
  return true
end

local function nearestTarget(fly, targets)
  local best, bestDistance
  for _, target in ipairs(targets) do
    if target.alive then
      local distance = (target.x - fly.x) ^ 2 + (target.y - fly.y) ^ 2
      if distance <= FLY_SIGHT * FLY_SIGHT and (not bestDistance or distance < bestDistance) then
        best, bestDistance = target, distance
      end
    end
  end
  return best
end

local function updateFlies(self, dt, ctx)
  local player = ctx.player
  local targets = ctx.targets()
  for index = #self.flies, 1, -1 do
    local fly = self.flies[index]
    fly.age = fly.age + dt
    fly.frameTime = fly.frameTime + dt
    if not (fly.target and fly.target.alive) then
      fly.target = nearestTarget(fly, targets)
    end

    local wantX, wantY, speed
    if fly.target then
      wantX, wantY, speed = fly.target.x, fly.target.y, FLY_SPEED
    else
      fly.angle = fly.angle + FLY_ORBIT_SPEED * dt
      wantX = player.x + math.cos(fly.angle) * FLY_ORBIT_RADIUS
      wantY = player.y - 10 + math.sin(fly.angle) * FLY_ORBIT_RADIUS * 0.7
      speed = FLY_SPEED * 0.8
    end
    -- Steer: ease the velocity toward the wanted direction (homing, a little swoopy).
    local dx, dy = wantX - fly.x, wantY - fly.y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 1 then
      local blend = math.min(1, FLY_TURN * dt)
      local scale = math.min(speed, distance * 8) / distance
      fly.vx = fly.vx + (dx * scale - fly.vx) * blend
      fly.vy = fly.vy + (dy * scale - fly.vy) * blend
    end
    fly.x = fly.x + fly.vx * dt
    fly.y = fly.y + fly.vy * dt
    if math.abs(fly.vx) > 8 then
      fly.facingLeft = fly.vx < 0
    end

    local burst = false
    if fly.target and fly.target.alive then
      local reach = halfSize(fly.target) + 12
      if (fly.target.x - fly.x) ^ 2 + (fly.target.y - fly.y) ^ 2 <= reach * reach then
        ctx.damage(fly.target, player:getDamage() * FLY_DAMAGE_MULTIPLIER)
        burst = true
      end
    end
    if burst or fly.age >= FLY_LIFETIME then
      self.bursts[#self.bursts + 1] = { x = fly.x, y = fly.y, time = 0 }
      table.remove(self.flies, index)
    end
  end
  for index = #self.bursts, 1, -1 do
    local effect = self.bursts[index]
    effect.time = effect.time + dt
    if effect.time >= 0.28 then
      table.remove(self.bursts, index)
    end
  end
end

----------------------------------------------------------------------
-- Mr. Buh
----------------------------------------------------------------------

local function buhHome(player)
  local direction = FACING[player.facing or 'down'] or FACING.down
  return player.x - direction[1] * BUH_TRAIL, player.y - direction[2] * BUH_TRAIL - BUH_LIFT
end

function ItemEffects:buhScale()
  local buh = self.buh
  if not buh or not buh.regrow then
    return BUH_SCALE
  end
  return BUH_SMALL_SCALE + (BUH_SCALE - BUH_SMALL_SCALE) * math.min(1, buh.regrow / BUH_REGROW_TIME)
end

local function buhDrawY(buh)
  return buh.y + math.sin(buh.time * BUH_BOB_SPEED) * BUH_BOB_HEIGHT
end

-- Calls visit(list, index, shot) for every live enemy shot, last first (safe to remove).
local function eachEnemyShot(lists, visit)
  for _, list in ipairs(lists) do
    for index = #list, 1, -1 do
      local shot = list[index]
      if type(shot) == 'table' and type(shot.x) == 'number' and type(shot.y) == 'number'
          and shot.alive ~= false then
        visit(list, index, shot)
      end
    end
  end
end

local function destroyShot(list, index, shot)
  shot.alive = false
  table.remove(list, index)
end

local function updateTeddyBear(self, dt, ctx)
  if not ctx.hasTeddyBear or not ctx.player then
    self.teddyBear = nil
    return
  end
  local bear = self.teddyBear
  if not bear then
    bear = { angle = 0, time = 0, contactTimer = TEDDY_BEAR_CONTACT_INTERVAL, flash = 0 }
    self.teddyBear = bear
  end
  bear.angle = (bear.angle + dt * TEDDY_BEAR_ORBIT_SPEED) % (math.pi * 2)
  bear.time = bear.time + dt
  local orbitY = ctx.player.y + math.sin(bear.angle) * TEDDY_BEAR_ORBIT_RADIUS
  bear.x = ctx.player.x + math.cos(bear.angle) * TEDDY_BEAR_ORBIT_RADIUS
  bear.y = orbitY + math.sin(bear.time * 5) * 4
  bear.shadowY = orbitY + 21
  bear.flash = math.max(0, (bear.flash or 0) - dt)

  if ctx.enemyShots then
    eachEnemyShot(ctx.enemyShots(), function(list, index, shot)
      if (shot.x - bear.x) ^ 2 + (shot.y - bear.y) ^ 2 <= 20 * 20 then
        destroyShot(list, index, shot)
        bear.flash = 0.12
      end
    end)
  end

  bear.contactTimer = bear.contactTimer - dt
  if bear.contactTimer <= 0 then
    bear.contactTimer = TEDDY_BEAR_CONTACT_INTERVAL
    for _, target in ipairs(ctx.targets()) do
      if target.alive then
        local dx, dy = target.x - bear.x, target.y - bear.y
        local reach = 24 + halfSize(target)
        if dx * dx + dy * dy <= reach * reach then
          ctx.damage(target, TEDDY_BEAR_CONTACT_DAMAGE)
        end
      end
    end
  end
end

-- Third block: a bang that shoves nearby enemies away and wipes nearby shots.
function ItemEffects:popBuh(ctx, x, y)
  local buh = self.buh
  buh.hits = 0
  buh.regrow = 0
  self:addRing(x, y, 'buh', BUH_BLAST_RADIUS, BUH_RING_TIME)
  Sfx.play('mr_buh_pop', 0.95, 1.05)
  eachEnemyShot(ctx.enemyShots(), function(list, index, shot)
    if (shot.x - x) ^ 2 + (shot.y - y) ^ 2 <= BUH_BLAST_RADIUS * BUH_BLAST_RADIUS then
      destroyShot(list, index, shot)
    end
  end)
  for _, target in ipairs(ctx.targets()) do
    if target.alive then
      local dx, dy = target.x - x, target.y - y
      local reach = BUH_BLAST_RADIUS + halfSize(target)
      local distance = math.sqrt(dx * dx + dy * dy)
      if distance <= reach then
        if distance < 1 then
          dx, dy, distance = 0, -1, 1
        end
        self:launch(target, dx / distance, dy / distance, BUH_KNOCK_SPEED, BUH_KNOCK_TIME)
      end
    end
  end
end

function ItemEffects:clearShotsWithin(ctx, x, y, radius)
  local radiusSquared = radius * radius
  eachEnemyShot(ctx.enemyShots(), function(list, index, shot)
    if (shot.x - x) ^ 2 + (shot.y - y) ^ 2 <= radiusSquared then
      destroyShot(list, index, shot)
    end
  end)
end

local function updateBuh(self, dt, ctx)
  if not ctx.hasBuh then
    self.buh = nil
    return
  end
  local player = ctx.player
  local homeX, homeY = buhHome(player)
  if not self.buh then
    self.buh = { x = homeX, y = homeY, time = 0, hits = 0 }
  end
  local buh = self.buh
  buh.time = buh.time + dt
  if buh.snap then
    buh.snap = nil
    buh.x, buh.y = homeX, homeY
  else
    local blend = 1 - math.exp(-BUH_FOLLOW * dt)
    buh.x = buh.x + (homeX - buh.x) * blend
    buh.y = buh.y + (homeY - buh.y) * blend
  end
  clampToBounds(buh, ctx.bounds)
  buh.facingUp = player.facing == 'up'

  if buh.regrow then -- re-inflating: too floppy to block anything
    buh.regrow = buh.regrow + dt
    if buh.regrow >= BUH_REGROW_TIME then
      buh.regrow = nil
    end
    return
  end
  if not ctx.enemyShots then
    return
  end
  local x, y = buh.x, buhDrawY(buh)
  local popped = false
  eachEnemyShot(ctx.enemyShots(), function(list, index, shot)
    if popped then
      return
    end
    local reach = BUH_BLOCK_RADIUS + (tonumber(shot.radius) or BUH_SHOT_RADIUS)
    if (shot.x - x) ^ 2 + (shot.y - y) ^ 2 <= reach * reach then
      destroyShot(list, index, shot)
      buh.hits = buh.hits + 1
      buh.flash = 0.15
      popped = buh.hits >= BUH_HITS
    end
  end)
  if buh.flash then
    buh.flash = buh.flash - dt
    if buh.flash <= 0 then
      buh.flash = nil
    end
  end
  if popped then
    buh.flash = nil
    self:popBuh(ctx, x, y)
  end
end

----------------------------------------------------------------------
-- Room entry
----------------------------------------------------------------------

-- Puts every follower straight beside Matthew's new doorway position, so none of them
-- flies across the room from where he stood in the last one.
function ItemEffects:snapFamiliars(player, bounds)
  local buh = self.buh
  if buh then
    buh.x, buh.y = buhHome(player)
    clampToBounds(buh, bounds)
    buh.facingUp = player.facing == 'up'
    buh.snap = nil
  end
  local bear = self.teddyBear
  if bear then
    local orbitY = player.y + math.sin(bear.angle) * TEDDY_BEAR_ORBIT_RADIUS
    bear.x = player.x + math.cos(bear.angle) * TEDDY_BEAR_ORBIT_RADIUS
    bear.y = orbitY + math.sin(bear.time * 5) * 4
    bear.shadowY = orbitY + 21
  end
  local mirror = self.mirror
  if mirror then
    mirror.x, mirror.y = player.x + MIRROR_OFFSET_X, player.y
    clampToBounds(mirror, bounds)
    mirror.proxy.x, mirror.proxy.y = mirror.x, mirror.y
    mirror.proxy.facing = player.facing
    mirror.proxy.headDirection = player.headDirection
  end
  for _, fly in ipairs(self.flies) do
    fly.x = player.x + math.cos(fly.angle) * FLY_ORBIT_RADIUS
    fly.y = player.y - 10 + math.sin(fly.angle) * FLY_ORBIT_RADIUS * 0.7
    fly.vx, fly.vy, fly.target = 0, 0, nil
  end
  self.bursts = {} -- fly pops belong to the room left behind
end

----------------------------------------------------------------------
-- Unlit Candle homing
----------------------------------------------------------------------

-- Sweat movement lives in sweat_projectile.lua, so homing doesn't depend on how that
-- module stores velocity. Around its update, steerHoming() shifts each shot by the
-- difference between the curved step and the module's own straight step, so the module's
-- hit tests run on the curved position. finishHoming() measures the module's step again.
function ItemEffects:steerHoming(projectiles, targets, dt)
  local snapshot = {}
  for _, shot in ipairs(projectiles) do
    if shot.homing then
      local shiftX, shiftY = 0, 0
      local state = shot.homingState
      if state and state.stepX and dt > 0 then
        local best, bestDistance
        for _, target in ipairs(targets) do
          -- a piercing shot doesn't circle back to something it has already hit
          if target.alive
              and not (shot.hitTargets and shot.hitTargets[target.pierceKey or target]) then
            local distance = (target.x - shot.x) ^ 2 + (target.y - shot.y) ^ 2
            if distance <= HOMING_RANGE * HOMING_RANGE
                and (not bestDistance or distance < bestDistance) then
              best, bestDistance = target, distance
            end
          end
        end
        local straight = math.atan2(state.stepY, state.stepX)
        if best then
          local wanted = math.atan2(best.y - shot.y, best.x - shot.x)
          local difference = (wanted - (straight + state.turned) + math.pi) % (math.pi * 2) - math.pi
          local limit = HOMING_TURN * dt
          state.turned = state.turned + math.max(-limit, math.min(limit, difference))
        end
        local speed = math.sqrt(state.stepX ^ 2 + state.stepY ^ 2) -- px per second
        local heading = straight + state.turned
        shiftX = (math.cos(heading) * speed - state.stepX) * dt
        shiftY = (math.sin(heading) * speed - state.stepY) * dt
        shot.x, shot.y = shot.x + shiftX, shot.y + shiftY
        if shot.aimX then -- the direction secret_rooms.lua reads for fire shots
          shot.aimX, shot.aimY = math.cos(heading), math.sin(heading)
        end
      end
      snapshot[#snapshot + 1] = { shot = shot, x = shot.x, y = shot.y }
    end
  end
  self.homingSnapshot = snapshot
end

function ItemEffects:finishHoming(dt)
  if dt > 0 then
    for _, entry in ipairs(self.homingSnapshot) do
      local shot = entry.shot
      local stepX, stepY = (shot.x - entry.x) / dt, (shot.y - entry.y) / dt
      if stepX * stepX + stepY * stepY > 1 then
        local state = shot.homingState
        if not state then
          state = { turned = 0, baseAngle = shot.angle or 0 }
          shot.homingState = state
        end
        state.stepX, state.stepY = stepX, stepY
        shot.angle = state.baseAngle + state.turned -- point the sprite along the curve
      end
    end
  end
  self.homingSnapshot = {}
end

----------------------------------------------------------------------
-- Garlic and Playdough Shield
----------------------------------------------------------------------

local function updateGarlic(self, dt, ctx)
  self.garlicActive = ctx.hasGarlic or nil
  if not ctx.hasGarlic then
    return
  end
  self.garlicTime = (self.garlicTime or 0) + dt
  self.garlicRefresh = self.garlicRefresh - dt
  if self.garlicRefresh > 0 then
    return
  end
  self.garlicRefresh = GARLIC_REFRESH
  local player = ctx.player
  for _, target in ipairs(ctx.targets()) do
    if target.alive then
      local reach = GARLIC_RADIUS + halfSize(target)
      if (target.x - player.x) ^ 2 + (target.y - player.y) ^ 2 <= reach * reach then
        self:applyPoison(target, GARLIC_TIME, GARLIC_DPS)
      end
    end
  end
end

-- ctx.reflectShot(dirX, dirY) fires a sweat shot from Matthew back along that direction.
local function updateShield(self, dt, ctx)
  if self.shield <= 0 then
    return
  end
  self.shield = math.max(0, self.shield - dt)
  if not ctx.enemyShots or not ctx.reflectShot then
    return
  end
  local player = ctx.player
  eachEnemyShot(ctx.enemyShots(), function(list, index, shot)
    local reach = SHIELD_RADIUS + (tonumber(shot.radius) or BUH_SHOT_RADIUS)
    local dx, dy = shot.x - player.x, shot.y - (player.y - 10)
    if dx * dx + dy * dy <= reach * reach then
      destroyShot(list, index, shot)
      if dx == 0 and dy == 0 then
        dy = -1
      end
      ctx.reflectShot(dx, dy)
    end
  end)
end

----------------------------------------------------------------------
-- Mom's Oven Mitts
----------------------------------------------------------------------

function ItemEffects:steamPuff(x, y)
  self.puffs[#self.puffs + 1] = { x = x, y = y, time = 0 }
end

function ItemEffects:addRing(x, y, kind, maxRadius, duration)
  self.rings[#self.rings + 1] = {
    x = x, y = y, time = 0, kind = kind,
    maxRadius = maxRadius, duration = duration,
  }
end

function ItemEffects:queueSound(name, delay)
  self.delayedSounds[#self.delayedSounds + 1] = {
    name = name,
    timer = math.max(0, delay or 0),
  }
end

local function age(list, dt, lifetime)
  for index = #list, 1, -1 do
    list[index].time = list[index].time + dt
    if list[index].time >= lifetime then
      table.remove(list, index)
    end
  end
end

----------------------------------------------------------------------
-- Update
----------------------------------------------------------------------

-- ctx: player, targets() -> list, damage(target, n), bounds{left,right,top,bottom},
-- pushOut(entity) (optional), hasBuh, hasGarlic, hasTeddyBear, enemyShots() -> shot lists,
-- reflectShot(dirX, dirY) (optional, Playdough Shield).
function ItemEffects:update(dt, ctx)
  updateBuh(self, dt, ctx)
  updateGarlic(self, dt, ctx)
  updateTeddyBear(self, dt, ctx)
  updateShield(self, dt, ctx)
  for index = #self.delayedSounds, 1, -1 do
    local sound = self.delayedSounds[index]
    sound.timer = sound.timer - dt
    if sound.timer <= 0 then
      if ctx.playSound then ctx.playSound(sound.name) end
      table.remove(self.delayedSounds, index)
    end
  end
  for _, target in ipairs(ctx.targets()) do -- the Fire Extinguisher's wet status wears off
    if (target.wetSlowRemaining or 0) > 0 then
      Wet.update(target, dt)
    end
  end
  for index = #self.rings, 1, -1 do
    local ring = self.rings[index]
    ring.time = ring.time + dt
    if ring.time >= (ring.duration or BUH_RING_TIME) then
      table.remove(self.rings, index)
    end
  end
  age(self.puffs, dt, STEAM_TIME)
  if self.lollipop then updateLollipop(self, dt, ctx) end
  if self.mirror then updateMirror(self, dt, ctx) end
  if #self.flies > 0 or #self.bursts > 0 then updateFlies(self, dt, ctx) end

  for index = #self.clouds, 1, -1 do
    local cloud = self.clouds[index]
    cloud.time = cloud.time + dt
    cloud.refresh = cloud.refresh - dt
    if cloud.refresh <= 0 and cloud.time < FART_DURATION * 0.7 then
      cloud.refresh = 0.3
      for _, target in ipairs(ctx.targets()) do
        local dx, dy = target.x - cloud.x, target.y - cloud.y
        local reach = FART_RADIUS + halfSize(target)
        if target.alive and dx * dx + dy * dy <= reach * reach then
          self:applyPoison(target, POISON_TIME)
        end
      end
    end
    if cloud.time >= FART_DURATION then
      table.remove(self.clouds, index)
    end
  end

  for target, entry in pairs(self.status) do
    if not target.alive then
      self.status[target] = nil
    else
      if (entry.slow or 0) > 0 then
        entry.slow = entry.slow - dt
      end
      if (entry.poison or 0) > 0 then
        entry.poison = entry.poison - dt
        entry.tick = (entry.tick or POISON_TICK) - dt
        if entry.tick <= 0 then
          entry.tick = entry.tick + POISON_TICK
          ctx.damage(target, (entry.poisonDps or POISON_DPS) * POISON_TICK)
        end
      end
      if (entry.bleed or 0) > 0 and target.alive then
        entry.bleed = entry.bleed - dt
        entry.bleedTick = (entry.bleedTick or BLEED_TICK) - dt
        if entry.bleedTick <= 0 then
          entry.bleedTick = entry.bleedTick + BLEED_TICK
          ctx.damage(target, BLEED_DPS * BLEED_TICK)
        end
        if entry.bleed <= 0 then
          entry.bleedTick = nil
        end
      end
      if (entry.burnTicksRemaining or 0) > 0 and target.alive then
        entry.burnTimer = (entry.burnTimer or entry.burnInterval or 0.75) - dt
        while entry.burnTimer <= 0 and entry.burnTicksRemaining > 0 and target.alive do
          ctx.damage(target, entry.burnDamage or 0)
          entry.burnTicksRemaining = entry.burnTicksRemaining - 1
          entry.burnTimer = entry.burnTimer + (entry.burnInterval or 0.75)
        end
        if entry.burnTicksRemaining <= 0 then
          entry.burnTicksRemaining = nil
        end
      end
      if (target.stunTimer or 0) > 0 then
        target.stunTimer = math.max(0, target.stunTimer - dt)
        entry.stun = target.stunTimer
      else
        entry.stun = nil
      end
      local launch = entry.launch
      if launch then
        local step = math.min(dt, launch.time)
        local fade = launch.time / launch.total -- slows down as it flies
        target.x = target.x + launch.vx * fade * step
        target.y = target.y + launch.vy * fade * step
        clampToBounds(target, ctx.bounds)
        if ctx.pushOut then ctx.pushOut(target) end
        launch.time = launch.time - step
        if launch.time <= 0 then
          entry.launch = nil
        end
      end
    end
  end
end

----------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------

function ItemEffects:loadImages()
  if self.imagesLoaded then
    return
  end
  self.imagesLoaded = true
  if love.filesystem.getInfo(GARLIC_PATH) then
    self.garlicImage = love.graphics.newImage(GARLIC_PATH)
    self.garlicImage:setFilter('nearest', 'nearest')
  end
  if love.filesystem.getInfo(FART_PATH) then
    self.fartImage = love.graphics.newImage(FART_PATH)
    self.fartImage:setFilter('nearest', 'nearest')
    self.fartQuads = {}
    local width, height = self.fartImage:getDimensions()
    for frame = 1, FART_FRAMES do
      self.fartQuads[frame] = love.graphics.newQuad(
        (frame - 1) * FART_CELL, 0, FART_CELL, FART_CELL, width, height)
    end
  end
end

function ItemEffects:loadFlyImage()
  if self.flyLoaded then
    return
  end
  self.flyLoaded = true
  if love.filesystem.getInfo(FLY_PATH) then
    self.flyImage = love.graphics.newImage(FLY_PATH)
    self.flyImage:setFilter('nearest', 'nearest')
    self.flyQuads = {}
    local width, height = self.flyImage:getDimensions()
    for frame = 1, FLY_FRAMES do
      self.flyQuads[frame] = love.graphics.newQuad(
        (frame - 1) * FLY_CELL_WIDTH, 0, FLY_CELL_WIDTH, FLY_CELL_HEIGHT, width, height)
    end
  end
end

function ItemEffects:loadBuhImage()
  if self.buhLoaded then
    return
  end
  self.buhLoaded = true
  if love.filesystem.getInfo(BUH_PATH) then
    self.buhImage = love.graphics.newImage(BUH_PATH)
    self.buhImage:setFilter('nearest', 'nearest')
    self.buhQuads = {}
    local width, height = self.buhImage:getDimensions()
    for frame = 1, BUH_FRAMES do
      self.buhQuads[frame] = love.graphics.newQuad(
        (frame - 1) * BUH_CELL, 0, BUH_CELL, BUH_CELL, width, height)
    end
  end
end

-- Frames 1-8 face the camera (also used sideways), frames 9-16 face away.
function ItemEffects:buhFrame()
  local buh = self.buh
  local half = BUH_FRAMES / 2
  return (buh.facingUp and half or 0) + 1 + math.floor(buh.time * BUH_FPS) % half
end

-- He is drawn under Matthew while farther from the camera than him, over him otherwise.
function ItemEffects:drawBuh(camera, player, inFront)
  local buh = self.buh
  if not buh or (buh.y > player.y) ~= inFront then
    return
  end
  self:loadBuhImage()
  local x, y = math.floor(buh.x - camera.x), math.floor(buhDrawY(buh) - camera.y)
  local scale = self:buhScale() -- fractional only while he re-inflates
  love.graphics.setColor(0, 0, 0, 0.25)
  love.graphics.ellipse('fill', x, math.floor(buh.y - camera.y) + 30, 9 * scale, 3 * scale)
  love.graphics.setColor(1, buh.flash and 0.55 or 1, buh.flash and 0.55 or 1, 1)
  if self.buhImage then
    local image, quad = self.buhImage, self.buhQuads[self:buhFrame()]
    -- pixelgrid.lua rounds scales to whole numbers; the inflation needs the real value.
    local pixelGrid = package.loaded.pixelgrid
    local draw = buh.regrow and type(pixelGrid) == 'table' and pixelGrid.raw
      and pixelGrid.raw.draw or love.graphics.draw
    draw(image, quad, x, y, 0, scale, scale, BUH_CELL / 2, BUH_CELL / 2)
  else
    love.graphics.circle('fill', x, y, 12 * scale)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function ItemEffects:drawTeddyBear(camera, renderer, player, image, inFront)
  local bear = self.teddyBear
  if not bear or not player or not image or not renderer
      or (bear.y > player.y) ~= inFront then
    return
  end
  renderer:drawTeddyBear(image, bear, camera)
end

-- Under the player: Garlic breath, the mirror clone, fart clouds and familiars behind him.
function ItemEffects:drawUnder(camera, renderer, player, teddyBearImage)
  self:loadImages()
  if self.garlicActive and player and self.garlicImage then
    local pulse = math.sin((self.garlicTime or 0) * 2.5)
    local scale = 4.5 + 0.12 * pulse
    local alpha = 0.43 + 0.05 * pulse
    local pixelGrid = package.loaded.pixelgrid
    local draw = type(pixelGrid) == 'table' and pixelGrid.raw
      and pixelGrid.raw.draw or love.graphics.draw
    love.graphics.setColor(1, 1, 1, alpha)
    draw(self.garlicImage, player.x - camera.x, player.y - camera.y,
      0, scale, scale, 16, 16)
  elseif self.garlicActive and player then -- a faint, slowly pulsing green haze
    local pulse = 0.5 + 0.5 * math.sin((self.garlicTime or 0) * 2.5)
    love.graphics.setColor(0.62, 0.85, 0.35, 0.08 + 0.05 * pulse)
    love.graphics.circle('fill', math.floor(player.x - camera.x),
      math.floor(player.y - camera.y), GARLIC_RADIUS)
  end
  if self.fartImage then
    for _, cloud in ipairs(self.clouds) do
      local progress = cloud.time / FART_DURATION
      local frame = math.min(FART_FRAMES, 1 + math.floor(progress * FART_FRAMES))
      local alpha = math.min(1, (1 - progress) * 3)
      love.graphics.setColor(1, 1, 1, alpha)
      love.graphics.draw(self.fartImage, self.fartQuads[frame],
        math.floor(cloud.x - camera.x), math.floor(cloud.y - camera.y), 0,
        FART_SCALE, FART_SCALE, FART_CELL / 2, FART_CELL / 2)
    end
  end
  local mirror = self.mirror
  if mirror then
    local remaining = MIRROR_DURATION - mirror.time
    mirror.proxy.ghostAlpha = (remaining < 1 and math.floor(remaining * 10) % 2 == 0) and 0.2 or 0.5
    renderer:drawPlayer(mirror.proxy, camera)
  end
  if player then
    self:drawBuh(camera, player, false)
  end
  self:drawTeddyBear(camera, renderer, player, teddyBearImage, false)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Over Matthew: familiars in front of him, poison / slow marks and the spinning Lollipop.
function ItemEffects:drawOver(camera, player, lollipopImage, teddyBearImage, renderer)
  local time = love.timer.getTime()
  self:drawBuh(camera, player, true)
  self:drawTeddyBear(camera, renderer, player, teddyBearImage, true)
  if self.shield > 0 and player then -- Playdough Shield: blinks in its last second
    if self.shield > 1 or math.floor(self.shield * 10) % 2 == 0 then
      local x, y = math.floor(player.x - camera.x), math.floor(player.y - camera.y - 10)
      love.graphics.setColor(0.55, 0.8, 1, 0.18)
      love.graphics.circle('fill', x, y, SHIELD_RADIUS)
      love.graphics.setColor(0.7, 0.9, 1, 0.75)
      love.graphics.setLineWidth(3)
      love.graphics.circle('line', x, y, SHIELD_RADIUS)
      love.graphics.setLineWidth(1)
    end
  end
  for _, ring in ipairs(self.rings) do
    local progress = math.min(1, ring.time / (ring.duration or BUH_RING_TIME))
    local x, y = math.floor(ring.x - camera.x), math.floor(ring.y - camera.y)
    local red, green, blue = 1, 1, 1
    if ring.kind == 'microwave' then
      red, green, blue = 1, 0.44, 0.08
    elseif ring.kind == 'earthquake' then
      red, green, blue = 1, 0.68, 0.2
    end
    local radius = 10 + ((ring.maxRadius or BUH_BLAST_RADIUS) - 10) * progress
    love.graphics.setColor(red, green, blue, (1 - progress) * 0.9)
    love.graphics.setLineWidth(4)
    love.graphics.circle('line', x, y, radius)
    love.graphics.setLineWidth(1)
    love.graphics.setColor(red, green, blue, (1 - progress) * 0.25)
    love.graphics.circle('fill', x, y, radius)
  end
  for _, puff in ipairs(self.puffs) do -- steam: three rising, widening blobs
    local progress = puff.time / STEAM_TIME
    love.graphics.setColor(0.93, 0.94, 0.96, (1 - progress) * 0.75)
    for index = -1, 1 do
      love.graphics.circle('fill',
        math.floor(puff.x - camera.x + index * (10 + 16 * progress)),
        math.floor(puff.y - camera.y - 12 - 34 * progress - (index == 0 and 10 or 0)),
        6 + 7 * progress)
    end
  end
  for target, entry in pairs(self.status) do
    if target.alive then
      local x = math.floor(target.x - camera.x)
      local y = math.floor(target.y - camera.y - halfSize(target) - 8)
      if (entry.poison or 0) > 0 then
        love.graphics.setColor(0.45, 0.8, 0.25, 0.85)
        love.graphics.circle('fill', x - 6, y - math.floor((time * 18) % 8), 3)
        love.graphics.circle('fill', x + 6, y - math.floor((time * 18 + 4) % 8), 2)
      end
      if (entry.slow or 0) > 0 then
        love.graphics.setColor(0.85, 0.55, 0.2, 0.9)
        love.graphics.rectangle('fill', x - 8, y + 6, 16, 4)
      end
      if (entry.bleed or 0) > 0 then -- Kitchen Knife: falling blood drops
        love.graphics.setColor(0.75, 0.05, 0.08, 0.9)
        love.graphics.circle('fill', x, y + math.floor((time * 16) % 10), 2)
      end
      if (entry.burnTicksRemaining or 0) > 0 then
        local flicker = 0.7 + 0.3 * math.sin(time * 31 + x)
        love.graphics.setColor(1, 0.3, 0.04, flicker)
        love.graphics.circle('fill', x - 5, y - 3 - math.floor((time * 19) % 4), 3)
        love.graphics.circle('fill', x + 5, y - 5 - math.floor((time * 23 + 2) % 5), 2)
        love.graphics.setColor(1, 0.72, 0.15, flicker * 0.8)
        love.graphics.circle('fill', x, y - 9 - math.floor((time * 17 + 1) % 4), 2)
      end
      if (entry.stun or 0) > 0 then
        love.graphics.setColor(1, 0.86, 0.38, 0.85)
        for index = 1, 3 do
          local angle = time * 5 + index * math.pi * 2 / 3
          love.graphics.circle('fill',
            x + math.floor(math.cos(angle) * 11),
            y - 14 + math.floor(math.sin(angle) * 3), 2)
        end
      end
    end
  end
  self:loadFlyImage()
  for _, fly in ipairs(self.flies) do
    local x, y = math.floor(fly.x - camera.x), math.floor(fly.y - camera.y)
    love.graphics.setColor(0, 0, 0, 0.25)
    love.graphics.ellipse('fill', x, y + 20, 14, 5)
    love.graphics.setColor(1, 1, 1, (FLY_LIFETIME - fly.age) < 1.5 and 0.6 or 1)
    if self.flyImage then
      local frame = 1 + math.floor(fly.frameTime * FLY_FPS) % FLY_FRAMES
      love.graphics.draw(self.flyImage, self.flyQuads[frame], x, y, 0,
        fly.facingLeft and -FLY_SCALE or FLY_SCALE, FLY_SCALE,
        FLY_CELL_WIDTH / 2, FLY_CELL_HEIGHT / 2)
    else
      love.graphics.circle('fill', x, y, 8)
    end
  end
  for _, effect in ipairs(self.bursts) do
    local progress = effect.time / 0.28
    love.graphics.setColor(1, 0.9, 0.5, 1 - progress)
    love.graphics.circle('line', math.floor(effect.x - camera.x), math.floor(effect.y - camera.y),
      8 + progress * 30)
    love.graphics.setColor(0.7, 0.9, 0.35, (1 - progress) * 0.6)
    love.graphics.circle('fill', math.floor(effect.x - camera.x), math.floor(effect.y - camera.y),
      4 + progress * 14)
  end
  local lollipop = self.lollipop
  if lollipop and lollipopImage then
    local width, height = lollipopImage:getDimensions()
    love.graphics.setColor(1, 1, 1, 1)
    -- The sprite's stick is at the bottom; it is drawn from the stick end outward.
    love.graphics.draw(lollipopImage,
      math.floor(player.x - camera.x + math.cos(lollipop.angle) * 16),
      math.floor(player.y - 10 - camera.y + math.sin(lollipop.angle) * 16),
      lollipop.angle + math.pi / 2, LOLLIPOP_SCALE, LOLLIPOP_SCALE, width / 2, height - 3)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return ItemEffects
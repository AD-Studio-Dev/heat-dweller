-- Standalone Spider enemy used by rooms and the Crawler. It moves in Isaac-style bursts:
-- short darts with pauses between them, fast at Matthew when it can see him, slower and
-- in random open directions when it can't.
local Spider = {}
Spider.__index = Spider
local Wet = require('wet')

local HEALTH = 6 -- two base shots
local SIZE = 36
local RADIUS = SIZE / 2
local BASE_SPEED = 105 -- self.speed relative to this scales both dart speeds
local CHASE_DART_SPEED = 280
local WANDER_DART_SPEED = 155
local DART_MIN, DART_MAX = 0.26, 0.32
local CHASE_PAUSE_MIN, CHASE_PAUSE_MAX = 0.25, 0.38
local WANDER_PAUSE_MIN, WANDER_PAUSE_MAX = 0.45, 0.70
local JITTER = 0.35 -- radians either side of the line to Matthew
local SIGHT_PADDING = 10
local HOLE_CLEARANCE = RADIUS * 0.6
local FRAME_TIME = 0.06
local MOVE_STEP = 8 -- px; long frames move in pieces so nothing is skipped through

local function random(low, high)
  return low + love.math.random() * (high - low)
end

function Spider.new(config)
  config = config or {}

  return setmetatable({
    kind = 'spider',
    x = config.x or 800,
    y = config.y or 600,
    width = SIZE,
    height = SIZE,
    health = config.health or HEALTH,
    lastHealth = config.health or HEALTH,
    hitFlashTimer = 0,
    damage = config.damage or 0.5,
    speed = config.speed or BASE_SPEED,
    aggroRadius = 300,
    contactRadius = 26,
    attackCooldown = 0,
    attackInterval = 0.75,
    aggravated = false,
    animationTime = 0,
    moving = false, -- true while darting; the renderer idles on frame 1 otherwise
    walkTime = 0, -- advances only while moving, drives the 4-frame walk loop
    dartTimer = 0,
    restTimer = random(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX), -- no lunge on room entry
    dartX = 0,
    dartY = 0,
    chasingDart = false,
    alive = true,
  }, Spider)
end

-- True when no box or furniture crosses the line between the two points.
local function canSee(x1, y1, x2, y2, solids)
  local dx, dy = x2 - x1, y2 - y1
  for _, rect in ipairs(solids) do
    local tMin, tMax = 0, 1
    local hit = true
    local axes = {
      { x1, dx, rect.x - SIGHT_PADDING, rect.x + rect.width + SIGHT_PADDING },
      { y1, dy, rect.y - SIGHT_PADDING, rect.y + rect.height + SIGHT_PADDING },
    }
    for _, axis in ipairs(axes) do
      local origin, delta, low, high = axis[1], axis[2], axis[3], axis[4]
      if delta == 0 then
        if origin <= low or origin >= high then hit = false end
      else
        local a, b = (low - origin) / delta, (high - origin) / delta
        if a > b then a, b = b, a end
        tMin, tMax = math.max(tMin, a), math.min(tMax, b)
      end
    end
    if hit and tMin < tMax then
      return false
    end
  end
  return true
end

local function insideRoom(x, y, world)
  local margin = (world.wall or 64) + RADIUS
  return math.max(margin, math.min(world.width - margin, x)),
    math.max(margin, math.min(world.height - margin, y))
end

-- Clamp to the room walls and push out of boxes, furniture and floor holes.
local function collide(self, world)
  self.x, self.y = insideRoom(self.x, self.y, world)
  for _, rect in ipairs(world.solidObstacles or {}) do
    local closestX = math.max(rect.x, math.min(self.x, rect.x + rect.width))
    local closestY = math.max(rect.y, math.min(self.y, rect.y + rect.height))
    local dx, dy = self.x - closestX, self.y - closestY
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 0 and distance < RADIUS then
      self.x = closestX + dx / distance * RADIUS
      self.y = closestY + dy / distance * RADIUS
    elseif distance == 0 then -- centre inside: leave through the nearest side
      local left, right = self.x - rect.x, rect.x + rect.width - self.x
      local top, bottom = self.y - rect.y, rect.y + rect.height - self.y
      local least = math.min(left, right, top, bottom)
      if least == left then self.x = rect.x - RADIUS
      elseif least == right then self.x = rect.x + rect.width + RADIUS
      elseif least == top then self.y = rect.y - RADIUS
      else self.y = rect.y + rect.height + RADIUS end
    end
  end
  for _, hole in ipairs(world.floorHoles or {}) do
    local dx, dy = self.x - hole.x, self.y - hole.y
    local distance = math.sqrt(dx * dx + dy * dy)
    local reach = (hole.radius or 0) + HOLE_CLEARANCE
    if distance < reach then
      if distance == 0 then dx, dy, distance = 1, 0, 1 end
      self.x = hole.x + dx / distance * reach
      self.y = hole.y + dy / distance * reach
    end
  end
end

local function isOpen(x, y, world)
  local cx, cy = insideRoom(x, y, world)
  if cx ~= x or cy ~= y then return false end
  for _, rect in ipairs(world.solidObstacles or {}) do
    local dx = x - math.max(rect.x, math.min(x, rect.x + rect.width))
    local dy = y - math.max(rect.y, math.min(y, rect.y + rect.height))
    if dx * dx + dy * dy < RADIUS * RADIUS then return false end
  end
  for _, hole in ipairs(world.floorHoles or {}) do
    local dx, dy = x - hole.x, y - hole.y
    if dx * dx + dy * dy < ((hole.radius or 0) + HOLE_CLEARANCE) ^ 2 then return false end
  end
  return true
end

-- A random direction with room for a whole dart, if one turns up in a few tries.
local function openDirection(self, world, reach)
  local angle
  for _ = 1, 12 do
    angle = love.math.random() * math.pi * 2
    local dx, dy = math.cos(angle), math.sin(angle)
    if isOpen(self.x + dx * reach * 0.5, self.y + dy * reach * 0.5, world)
        and isOpen(self.x + dx * reach, self.y + dy * reach, world) then
      break
    end
  end
  return math.cos(angle), math.sin(angle)
end

local function startDart(self, player, world)
  self.dartTimer = random(DART_MIN, DART_MAX)
  self.chasingDart = self.aggravated
    and canSee(self.x, self.y, player.x, player.y, world.solidObstacles or {})
  if self.chasingDart then
    local angle = math.atan2(player.y - self.y, player.x - self.x) + random(-JITTER, JITTER)
    self.dartX, self.dartY = math.cos(angle), math.sin(angle)
  else
    self.dartX, self.dartY = openDirection(self, world, WANDER_DART_SPEED * self.dartTimer)
  end
end

function Spider:update(dt, player, world)
  if not self.alive then
    return
  end
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  local speedScale = Wet.update(self, dt)
  self.moving = false

  local distanceX = player.x - self.x
  local distanceY = player.y - self.y
  if not self.aggravated
      and distanceX * distanceX + distanceY * distanceY <= self.aggroRadius ^ 2 then
    self.aggravated = true
    self.animationTime = 0
  end
  if self.aggravated then
    self.animationTime = self.animationTime + dt
  end

  if self.dartTimer <= 0 then
    self.restTimer = self.restTimer - dt
    if self.restTimer <= 0 then
      startDart(self, player, world)
    end
  end

  if self.dartTimer > 0 then
    local step = math.min(dt, self.dartTimer)
    local dartSpeed = self.chasingDart and CHASE_DART_SPEED or WANDER_DART_SPEED
    local travel = dartSpeed * (self.speed / BASE_SPEED) * speedScale * step
    local pieces = math.max(1, math.ceil(travel / MOVE_STEP))
    for _ = 1, pieces do
      self.x = self.x + self.dartX * travel / pieces
      self.y = self.y + self.dartY * travel / pieces
      collide(self, world)
    end
    self.moving = true
    self.walkTime = self.walkTime + step
    self.dartTimer = self.dartTimer - dt
    if self.dartTimer <= 0 then
      self.restTimer = self.chasingDart and random(CHASE_PAUSE_MIN, CHASE_PAUSE_MAX)
        or random(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX)
    end
  else
    collide(self, world) -- knockback can leave it in a box or a hole
  end

  self.attackCooldown = math.max(0, self.attackCooldown - dt)
  local contactX, contactY = player.x - self.x, player.y - self.y
  if self.attackCooldown <= 0
      and contactX * contactX + contactY * contactY <= self.contactRadius ^ 2 then
    player:takeDamage(self.damage)
    self.attackCooldown = self.attackInterval
  end
end

function Spider:getFrame()
  if not self.moving then
    return 1 -- idle pose
  end
  return math.floor(self.walkTime / FRAME_TIME) % 4 + 1
end

return Spider
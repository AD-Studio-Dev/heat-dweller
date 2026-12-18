-- A small buzzing enemy: it flutters around the room, changing direction often, and
-- drifts slowly toward the player. No dashing.
local Fly = {}
Fly.__index = Fly
local Wet = require('wet')

Fly.imagePath = 'resources/gfx/monsters/fly.png'
-- fly.png is 64x32: a 2x2 grid of 32x16 frames. The top row is this fly's two wing
-- frames, the bottom row the Aggressive Fly's. Appearing reuses the wings while fading in.
Fly.FRAME_WIDTH, Fly.FRAME_HEIGHT, Fly.SCALE = 32, 16, 2
Fly.frames = {
  appear = {
    { x = 0, y = 0, w = 32, h = 16, duration = 0.1 },
    { x = 32, y = 0, w = 32, h = 16, duration = 0.1 },
    { x = 0, y = 0, w = 32, h = 16, duration = 0.1 },
    { x = 32, y = 0, w = 32, h = 16, duration = 0.1 },
  },
  idle = {
    { x = 0, y = 0, w = 32, h = 16, duration = 0.05 },
    { x = 32, y = 0, w = 32, h = 16, duration = 0.05 },
  },
}

function Fly.load()
  if Fly.image then
    return
  end

  Fly.image = love.graphics.newImage(Fly.imagePath)
  Fly.image:setFilter('nearest', 'nearest')
  local imageWidth, imageHeight = Fly.image:getDimensions()

  for _, animation in pairs(Fly.frames) do
    for _, frame in ipairs(animation) do
      frame.quad = love.graphics.newQuad(
        frame.x, frame.y, frame.w, frame.h, imageWidth, imageHeight
      )
    end
  end
end

function Fly:new(x, y)
  if not Fly.image then
    Fly.load()
  end

  return setmetatable({
    kind = 'fly',
    x = x or 0,
    y = y or 0,
    width = 40,
    height = 40,
    health = 5,
    lastHealth = 5,
    hitFlashTimer = 0,
    damage = 0.5,
    speed = 105,        -- very slow; the Aggressive Fly overrides this
    acceleration = 650, -- high enough that direction changes read as fluttering
    drag = 0.35,
    velocityX = 0,
    velocityY = 0,
    contactRadius = 20,
    attackCooldown = 0,
    attackInterval = 0.75,
    alive = true,
    state = 'appearing',
    animationName = 'appear',
    animationFrame = 1,
    animationTimer = 0,
    driftAngle = math.random() * math.pi * 2,
    driftTimer = 0,
  }, Fly)
end

function Fly:launch(directionX, directionY, speed)
  local length = math.sqrt(directionX * directionX + directionY * directionY)
  if length > 0 then
    self.velocityX = directionX / length * (speed or 260)
    self.velocityY = directionY / length * (speed or 260)
  end
  self.state = 'tracking'
  self.animationName = 'idle'
  self.animationFrame = 1
  self.animationTimer = 0
  self.spawnAlpha = 1
  self.fadeTimer = 0
end

function Fly:updateAnimation(dt)
  local frames = Fly.frames[self.animationName]
  self.animationTimer = self.animationTimer + dt

  while self.animationTimer >= frames[self.animationFrame].duration do
    self.animationTimer = self.animationTimer - frames[self.animationFrame].duration
    if self.animationName == 'appear' and self.animationFrame == #frames then
      self.animationName = 'idle'
      self.animationFrame = 1
      self.state = 'tracking'
      break
    end
    self.animationFrame = self.animationFrame % #frames + 1
  end
end

-- Tuning for the buzzing wander (the Aggressive Fly doesn't use it).
Fly.WANDER_TURN_MIN, Fly.WANDER_TURN_MAX = 0.2, 0.5 -- seconds between new headings
Fly.PLAYER_PULL = 0.2 -- 0..1: how much of the heading is the slow pull toward the player

-- Direction to push this frame: a random heading that is re-rolled every
-- WANDER_TURN_MIN..MAX seconds (the flutter), blended with a gentle pull toward
-- the player. Room bounds are clamped in applyMovementForces.
function Fly:updateDrift(dt, world, player)
  self.driftTimer = self.driftTimer - dt
  if self.driftTimer <= 0 then
    self.driftAngle = math.random() * math.pi * 2
    self.driftTimer = Fly.WANDER_TURN_MIN
      + math.random() * (Fly.WANDER_TURN_MAX - Fly.WANDER_TURN_MIN)
  end

  local wanderX, wanderY = math.cos(self.driftAngle), math.sin(self.driftAngle)
  local pullX, pullY = 0, 0
  if player then
    local dx, dy = player.x - self.x, player.y - self.y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 0 then
      pullX, pullY = dx / distance, dy / distance
    end
  end
  local pull = Fly.PLAYER_PULL
  local x = wanderX * (1 - pull) + pullX * pull
  local y = wanderY * (1 - pull) + pullY * pull
  local length = math.sqrt(x * x + y * y)
  if length > 0 then
    return x / length, y / length
  end
  return 0, 0
end

function Fly:applyMovementForces(dt, directionX, directionY, maximumSpeed, world)
  local dragFactor = math.exp(-self.drag * dt)
  self.velocityX = self.velocityX * dragFactor + directionX * self.acceleration * dt
  self.velocityY = self.velocityY * dragFactor + directionY * self.acceleration * dt

  local velocity = math.sqrt(self.velocityX * self.velocityX + self.velocityY * self.velocityY)
  if velocity > maximumSpeed then
    local scale = maximumSpeed / velocity
    self.velocityX = self.velocityX * scale
    self.velocityY = self.velocityY * scale
  end

  local halfWidth = self.width / 2
  local halfHeight = self.height / 2
  self.x = math.max(halfWidth, math.min(world.width - halfWidth, self.x + self.velocityX * dt))
  self.y = math.max(halfHeight, math.min(world.height - halfHeight, self.y + self.velocityY * dt))
  if self.x == halfWidth and self.velocityX < 0
      or self.x == world.width - halfWidth and self.velocityX > 0 then
    self.velocityX = 0
  end
  if self.y == halfHeight and self.velocityY < 0
      or self.y == world.height - halfHeight and self.velocityY > 0 then
    self.velocityY = 0
  end
end

function Fly:update(dt, player, world)
  if not self.alive then
    return
  end
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  local speedScale = Wet.update(self, dt)

  local wasAppearing = self.state == 'appearing'
  self:updateAnimation(dt)
  if wasAppearing then
    self.velocityX = 0
    self.velocityY = 0
    return
  end

  -- Only 'appearing' and 'tracking' exist now; this also moves an old save's
  -- 'dashing' / 'recovering' fly back to tracking.
  self.state = 'tracking'

  local directionX, directionY = self:updateDrift(dt, world, player)
  self:applyMovementForces(dt, directionX, directionY, self.speed * speedScale, world)

  local distanceX = player.x - self.x
  local distanceY = player.y - self.y
  local distance = math.sqrt(distanceX * distanceX + distanceY * distanceY)
  self.attackCooldown = math.max(0, self.attackCooldown - dt)
  if distance <= self.contactRadius and self.attackCooldown <= 0 then
    player:takeDamage(self.damage)
    self.attackCooldown = self.attackInterval
  end
end

-- Draws one fly frame (shared with the Aggressive Fly) and fades in while appearing.
function Fly:drawFrame(image, quad, camera)
  camera = camera or { x = 0, y = 0 }
  local screenX = math.floor(self.x - camera.x)
  local screenY = math.floor(self.y - camera.y)
  local alpha = 1
  if self.state == 'appearing' then
    alpha = math.min(1, 0.25 * (self.animationFrame or 1))
  end
  love.graphics.setColor(0, 0, 0, 0.25 * alpha)
  love.graphics.ellipse('fill', screenX, screenY + 20, 14, 5)
  love.graphics.setColor(1, 1, 1, alpha)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end
  love.graphics.draw(image, quad, screenX, screenY, 0,
    Fly.SCALE, Fly.SCALE,
    Fly.FRAME_WIDTH / 2, Fly.FRAME_HEIGHT / 2)
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Fly:draw(camera)
  if not self.alive then
    return
  end
  local frame = Fly.frames[self.animationName][self.animationFrame]
  self:drawFrame(Fly.image, frame.quad, camera)
end

return Fly
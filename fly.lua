-- A small homing enemy that periodically commits to a straight dash.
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
    speed = 285,
    acceleration = 900,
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
    dashCooldown = 5,
    dashDuration = 0.32,
    dashSpeed = 560,
    recoveryDuration = 0.55,
    stateTimer = 0,
    dashDirectionX = 0,
    dashDirectionY = 0,
    driftAngle = math.random() * math.pi * 2,
    driftTargetX = nil,
    driftTargetY = nil,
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

function Fly:updateDrift(dt, world)
  local margin = math.max(self.width, self.height) / 2
  local targetReached = self.driftTargetX
    and math.sqrt((self.driftTargetX - self.x) ^ 2 + (self.driftTargetY - self.y) ^ 2) <= 48

  if self.driftTimer <= 0 or targetReached then
    self.driftTargetX = math.random(margin, world.width - margin)
    self.driftTargetY = math.random(margin, world.height - margin)
    self.driftTimer = math.random(2, 4)
  end

  self.driftTimer = self.driftTimer - dt
  local targetX = self.driftTargetX - self.x
  local targetY = self.driftTargetY - self.y
  local targetDistance = math.sqrt(targetX * targetX + targetY * targetY)
  if targetDistance > 0 then
    self.driftAngle = math.atan2(targetY, targetX)
    return targetX / targetDistance, targetY / targetDistance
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

  local distanceX = player.x - self.x
  local distanceY = player.y - self.y
  local distance = math.sqrt(distanceX * distanceX + distanceY * distanceY)

  if self.state ~= 'appearing' then
    self.dashCooldown = self.dashCooldown - dt
  end

  local directionX, directionY = 0, 0
  local maximumSpeed = self.speed * speedScale
  if self.state == 'tracking' then
    if self.dashCooldown <= 0 then
      if distance > 0 then
        self.dashDirectionX = distanceX / distance
        self.dashDirectionY = distanceY / distance
      else
        self.dashDirectionX = 0
        self.dashDirectionY = 0
      end
      self.state = 'dashing'
      self.stateTimer = self.dashDuration
      self.dashCooldown = 5
    else
      directionX, directionY = self:updateDrift(dt, world)
    end
  end

  if self.state == 'dashing' then
    directionX = self.dashDirectionX
    directionY = self.dashDirectionY
    maximumSpeed = self.dashSpeed * speedScale
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 then
      self.state = 'recovering'
      self.stateTimer = self.recoveryDuration
    end
  elseif self.state == 'recovering' then
    self.stateTimer = self.stateTimer - dt
    if self.stateTimer <= 0 then
      self.state = 'tracking'
    end
  end

  self:applyMovementForces(dt, directionX, directionY, maximumSpeed, world)

  distanceX = player.x - self.x
  distanceY = player.y - self.y
  distance = math.sqrt(distanceX * distanceX + distanceY * distanceY)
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
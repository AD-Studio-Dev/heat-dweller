-- Standalone Spider enemy used by rooms and the Crawler.
local Spider = {}
Spider.__index = Spider
local Wet = require('wet')

function Spider.new(config)
  config = config or {}

  return setmetatable({
    kind = 'spider',
    x = config.x or 800,
    y = config.y or 600,
    width = 64,
    height = 64,
    health = config.health or 7,
    lastHealth = config.health or 7,
    hitFlashTimer = 0,
    damage = config.damage or 0.5,
    speed = config.speed or 105,
    aggroRadius = 300,
    contactRadius = 48,
    attackCooldown = 0,
    attackInterval = 0.75,
    aggravated = false,
    animationTime = 0,
    moving = false, -- true on frames where it walked; the renderer idles on frame 1 otherwise
    walkTime = 0, -- advances only while moving, drives the 4-frame walk loop
    alive = true,
  }, Spider)
end

function Spider:update(dt, player)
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
  local distance = math.sqrt(distanceX * distanceX + distanceY * distanceY)

  if not self.aggravated and distance <= self.aggroRadius then
    self.aggravated = true
    self.animationTime = 0
  end

  if self.aggravated then
    self.animationTime = self.animationTime + dt
    if distance > self.contactRadius and distance > 0 then
      self.x = self.x + distanceX / distance * self.speed * speedScale * dt
      self.y = self.y + distanceY / distance * self.speed * speedScale * dt
      self.moving = true
      self.walkTime = self.walkTime + dt
    end

    self.attackCooldown = math.max(0, self.attackCooldown - dt)
    if distance <= self.contactRadius and self.attackCooldown <= 0 then
      player:takeDamage(self.damage)
      self.attackCooldown = self.attackInterval
    end
  end
end

function Spider:getFrame()
  if not self.moving then
    return 1 -- idle pose
  end
  return math.floor(self.walkTime / 0.1) % 4 + 1
end

return Spider
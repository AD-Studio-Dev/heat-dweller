local Enemy = require('enemy')

local Gob = {}
Gob.__index = Gob

local Gunk = {}
Gunk.__index = Gunk

local function randomIdleDuration(minimum, maximum)
  return minimum + math.random() * (maximum - minimum)
end

local function newEnemy(config, kind, width, height, health, idleMinimum, idleMaximum)
  config = config or {}
  local enemy = Enemy.new({
    kind = kind,
    x = config.x,
    y = config.y,
    health = config.health or health,
    damage = config.damage or 0.5,
  })
  enemy.kind = kind
  enemy.width, enemy.height = width, height
  enemy.health = config.health or health
  enemy.lastHealth = enemy.health
  enemy.state = config.state or 'idle'
  enemy.stateTimer = config.stateTimer
    or randomIdleDuration(idleMinimum, idleMaximum)
  enemy.idleMinimum, enemy.idleMaximum = idleMinimum, idleMaximum
  enemy.animationTime = config.animationTime or 0
  enemy.slideTimer = config.slideTimer or 0
  enemy.slideVX = config.slideVX or 0
  enemy.slideVY = config.slideVY or 0
  enemy.slideTargetX = config.slideTargetX
  enemy.slideTargetY = config.slideTargetY
  enemy.attackCooldown = config.attackCooldown or 0
  enemy.contactCooldown = config.contactCooldown or 0
  enemy.windupDuration = config.windupDuration
  enemy.handlesKnockback = true
  return enemy
end

local function newGob(config)
  config = config or {}
  local savedKind = config.kind or config.type
  local kind = savedKind == 'scar' and 'scar' or 'gob'
  local enemy = newEnemy(config, kind, 44, 40, 18, 1.1, 1.5)
  enemy.windupDuration = enemy.windupDuration or 0.26
  enemy.slideDuration = config.slideDuration or 0.58
  enemy.slideSpeed = config.slideSpeed or 390
  enemy.friction = config.friction or enemy.slideSpeed / enemy.slideDuration
  if enemy.state == 'dashing' then
    enemy.state = 'slide'
    enemy.slideTimer = enemy.slideTimer > 0 and enemy.slideTimer
      or config.dashTimer or enemy.slideDuration
    enemy.slideVX = enemy.slideVX ~= 0 and enemy.slideVX
      or (config.dashDirectionX or 0) * enemy.slideSpeed
    enemy.slideVY = enemy.slideVY ~= 0 and enemy.slideVY
      or (config.dashDirectionY or 0) * enemy.slideSpeed
  elseif enemy.state == 'recovering' then
    enemy.state = 'idle'
  end
  setmetatable(enemy, Gob)
  return enemy
end

local function newGunk(config)
  config = config or {}
  local enemy = newEnemy(config, 'gunk', 26, 24, 4, 0.65, 0.95)
  enemy.windupDuration = enemy.windupDuration or 0.16
  enemy.slideDuration = config.slideDuration or 0.38
  enemy.slideSpeed = config.slideSpeed or 320
  enemy.friction = config.friction or enemy.slideSpeed / enemy.slideDuration
  enemy.hopTimer = config.hopTimer or 0
  enemy.hopDuration = config.hopDuration or 0.32
  enemy.hopVX = config.hopVX or 0
  enemy.hopVY = config.hopVY or 0
  if enemy.state == 'dashing' then
    enemy.state = 'slide'
    enemy.slideTimer = enemy.slideTimer > 0 and enemy.slideTimer
      or config.dashTimer or enemy.slideDuration
    enemy.slideVX = enemy.slideVX ~= 0 and enemy.slideVX
      or (config.dashDirectionX or 0) * enemy.slideSpeed
    enemy.slideVY = enemy.slideVY ~= 0 and enemy.slideVY
      or (config.dashDirectionY or 0) * enemy.slideSpeed
  elseif enemy.state == 'recovering' then
    enemy.state = 'idle'
  end
  setmetatable(enemy, Gunk)
  return enemy
end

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

  for _, hole in ipairs(world.floorHoles or {}) do
    if hole.teleport ~= true and hole.solid ~= false then
      local closestX = math.max(x - halfWidth, math.min(hole.x, x + halfWidth))
      local closestY = math.max(y - halfHeight, math.min(hole.y, y + halfHeight))
      local dx, dy = closestX - hole.x, closestY - hole.y
      local radius = hole.radius or 0
      if dx * dx + dy * dy < radius * radius then
        return true
      end
    end
  end
  return false
end

local function moveWithCollision(enemy, world, velocityX, velocityY, dt)
  if not world or not world.width or not world.height then
    enemy.x = enemy.x + velocityX * dt
    enemy.y = enemy.y + velocityY * dt
    return velocityX, velocityY
  end

  local distance = math.max(math.abs(velocityX * dt), math.abs(velocityY * dt))
  local steps = math.max(1, math.ceil(distance / 4))
  local stepX, stepY = velocityX * dt / steps, velocityY * dt / steps
  for _ = 1, steps do
    if stepX ~= 0 and blockedAt(enemy.x + stepX, enemy.y, enemy, world) then
      velocityX = -velocityX * 0.45
      stepX = 0
    end
    if stepY ~= 0 and blockedAt(enemy.x, enemy.y + stepY, enemy, world) then
      velocityY = -velocityY * 0.45
      stepY = 0
    end
    enemy.x = enemy.x + stepX
    enemy.y = enemy.y + stepY
    stepX, stepY = velocityX * dt / steps, velocityY * dt / steps
  end
  return velocityX, velocityY
end

local function beginWindup(enemy, player)
  enemy.state = 'windup'
  enemy.stateTimer = enemy.windupDuration
  enemy.slideTargetX, enemy.slideTargetY = player.x, player.y
end

local function beginSlide(enemy)
  local dx = (enemy.slideTargetX or enemy.x) - enemy.x
  local dy = (enemy.slideTargetY or enemy.y) - enemy.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance > 0 then
    enemy.slideVX = dx / distance * enemy.slideSpeed
    enemy.slideVY = dy / distance * enemy.slideSpeed
  else
    enemy.slideVX, enemy.slideVY = 0, 0
  end
  enemy.state = 'slide'
  enemy.slideTimer = enemy.slideDuration
end

local function updateContactDamage(enemy, dt, player)
  enemy.contactCooldown = math.max(0, enemy.contactCooldown - dt)
  if not player or not player.takeDamage then
    return
  end
  local halfWidth = (enemy.width + (player.width or 64)) / 2
  local halfHeight = (enemy.height + (player.height or 64)) / 2
  if math.abs(enemy.x - player.x) <= halfWidth
      and math.abs(enemy.y - player.y) <= halfHeight
      and enemy.contactCooldown <= 0 then
    player:takeDamage(enemy.damage)
    enemy.contactCooldown = enemy.attackInterval or 0.75
  end
end

local function update(enemy, dt, player, world)
  if not enemy.alive then
    return
  end
  dt = math.max(0, dt or 0)
  enemy.animationTime = enemy.animationTime + dt
  enemy.hitFlashTimer = math.max(0, (enemy.hitFlashTimer or 0) - dt)
  if enemy.health < (enemy.lastHealth or enemy.health) then
    enemy.hitFlashTimer = 0.11
  end
  enemy.lastHealth = enemy.health

  if enemy.state == 'dashing' then
    enemy.state = 'slide'
    enemy.slideTimer = enemy.slideTimer > 0 and enemy.slideTimer
      or enemy.dashTimer or enemy.slideDuration
    enemy.slideVX = enemy.slideVX ~= 0 and enemy.slideVX
      or (enemy.dashDirectionX or 0) * enemy.slideSpeed
    enemy.slideVY = enemy.slideVY ~= 0 and enemy.slideVY
      or (enemy.dashDirectionY or 0) * enemy.slideSpeed
  elseif enemy.state == 'recovering' then
    enemy.state = 'idle'
    enemy.stateTimer = randomIdleDuration(enemy.idleMinimum, enemy.idleMaximum)
  end

  if enemy.state == 'idle' then
    enemy.stateTimer = enemy.stateTimer - dt
    if enemy.stateTimer <= 0 then
      beginWindup(enemy, player)
    end
  elseif enemy.state == 'windup' then
    enemy.stateTimer = enemy.stateTimer - dt
    if enemy.stateTimer <= 0 then
      beginSlide(enemy)
    end
  elseif enemy.state == 'slide' then
    enemy.slideVX, enemy.slideVY = moveWithCollision(
      enemy, world, enemy.slideVX, enemy.slideVY, dt)
    local speed = math.sqrt(enemy.slideVX * enemy.slideVX + enemy.slideVY * enemy.slideVY)
    local friction = speed > 0
      and math.max(0, speed - enemy.friction * dt) / speed or 0
    enemy.slideVX, enemy.slideVY = enemy.slideVX * friction, enemy.slideVY * friction
    enemy.slideTimer = enemy.slideTimer - dt
    if enemy.slideTimer <= 0 or enemy.slideVX * enemy.slideVX
        + enemy.slideVY * enemy.slideVY < 12 * 12 then
      enemy.state = 'idle'
      enemy.stateTimer = randomIdleDuration(enemy.idleMinimum, enemy.idleMaximum)
      enemy.slideVX, enemy.slideVY = 0, 0
    end
  end

  if enemy.hopTimer and enemy.hopTimer > 0 then
    enemy.hopVX, enemy.hopVY = moveWithCollision(
      enemy, world, enemy.hopVX, enemy.hopVY, dt)
    local friction = math.exp(-8 * dt)
    enemy.hopVX, enemy.hopVY = enemy.hopVX * friction, enemy.hopVY * friction
    enemy.hopTimer = math.max(0, enemy.hopTimer - dt)
  end
  if enemy.knockbackVX or enemy.knockbackVY then
    enemy.knockbackVX, enemy.knockbackVY = moveWithCollision(
      enemy, world, enemy.knockbackVX or 0, enemy.knockbackVY or 0, dt)
    local damping = math.exp(-12 * dt)
    enemy.knockbackVX, enemy.knockbackVY =
      enemy.knockbackVX * damping, enemy.knockbackVY * damping
    if enemy.knockbackVX * enemy.knockbackVX + enemy.knockbackVY * enemy.knockbackVY < 25 then
      enemy.knockbackVX, enemy.knockbackVY = nil, nil
    end
  end

  updateContactDamage(enemy, dt, player)
end

function Gob.new(config)
  return newGob(config)
end

function Gob:update(dt, player, world)
  return update(self, dt, player, world)
end

function Gob:getFrame()
  if self.state == 'windup' then
    return 2
  elseif self.state == 'slide' then
    return 3
  end
  return 1
end

function Gunk.new(config)
  return newGunk(config)
end

function Gunk:update(dt, player, world)
  return update(self, dt, player, world)
end

function Gunk:getFrame()
  if self.state == 'windup' then
    return 2
  elseif self.state == 'slide' then
    return 3
  end
  return 1
end

function Gob.split(enemy)
  local children = {}
  for side = -1, 1, 2 do
    local definition = {
      type = 'gunk',
      x = enemy.x + side * 28,
      y = enemy.y,
      hopVX = side * 140,
      hopVY = -20,
      hopTimer = 0.32,
      hopDuration = 0.32,
    }
    local child = newGunk(definition)
    child.roomDefinition = definition
    children[#children + 1] = child
  end
  return children
end

Gob.Gunk = Gunk
Gob.newGunk = Gunk.new

return Gob

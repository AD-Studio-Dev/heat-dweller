-- Breathless: walks at the player like a Gaper, pathing around boxes and pits on the
-- 64 px tile grid. Every few seconds
-- it stops dead, its head bounces Brimstone-style, and it either coughs up a
-- plain fly or spits an aimed sweat tear. One phase: it stays intact until it dies.
--
-- Sweat tears are drawn with resources/gfx/effects/sweat_attack_enemy.png (white,
-- untinted), falling back to blue circles if the file is missing.
---@diagnostic disable: undefined-global
local Breathless = {}
Breathless.__index = Breathless

local SHEET_PATH = 'resources/gfx/monsters/breathless.png'
local SHEET_W, SHEET_H = 256, 96
local CELL = 32
local SPRITE_SCALE = 2
-- Height of the head cell's center above the body's center, in screen pixels.
-- Lower = head sits lower (2 = one sprite pixel). The neck pivot is drawn
-- (NECK_Y - CELL / 2) * SPRITE_SCALE = 28 pixels below this point.
local HEAD_OFFSET_Y = 34
-- The bouncing head pivots on its neck, this many texels down the 32x32 cell.
local NECK_Y = CELL - 2
local WALL_MARGIN = 64 + 24
-- True: side frames draw as-is moving right and are mirrored moving left.
local SIDE_ART_FACES_RIGHT = true

local FORWARD_FPS = 12
local SIDE_FPS = 12

local HEALTH = 9
local CONTACT_DAMAGE = 0.5
local CONTACT_RADIUS = 40
local CONTACT_COOLDOWN = 0.75

local CHASE_SPEED = 210    -- pixels/s; 0.60 of Matthew's 1.00 (350 px/s)
local ANIMATE_SPEED = 12   -- slower than this shows the standing frame

local ATTACK_INTERVAL = 4.2
local FLY_CHANCE = 0.35    -- otherwise it spits sweat
local FLY_LAUNCH_SPEED = 260
local SPAWN_PAUSE = 0.4

local TILE = 64
local BODY_RADIUS = 32
local SIGHT_RADIUS = BODY_RADIUS - 6 -- clearance a straight walk needs
local TILE_CLEARANCE = BODY_RADIUS - 2 -- so a one-tile gap still counts as open
local HOLE_CLEARANCE = BODY_RADIUS * 0.6
local SEPARATION_DISTANCE = 60
local SEPARATION_SPEED = 90

-- Head bounce: a decaying sine wave (up, down, up, down...), ending at neutral.
local HEAD_POP_DURATION = 0.45
local BOUNCE_DAMPING = 4.5
local BOUNCE_OSCILLATIONS = 5 -- half-waves; a whole number so it ends on zero
local BOUNCE_LIFT = 8         -- pixels; peaks near 5, inside the 8 px shoulder overlap
local BOUNCE_STRETCH_Y = 0.40
local BOUNCE_STRETCH_X = 0.28

local TEAR_RADIUS = 7
local TEAR_DAMAGE = 0.5
local TEAR_SPEED = 215
local TEAR_LIFETIME = 3

local ROAR_MIN, ROAR_MAX = 3.5, 6.0
local PITCH_VARIATION = 0.04
local SFX_PATHS = {
  cough = 'resources/sfx/breathless_cough.wav',
  shoot = 'resources/sfx/breathless_shoot.wav',
  roar = 'resources/sfx/breathless_roar.wav',
}
local sounds = {}
local soundsLoaded = false
local registerSfxSource

function Breathless.setSfxRegistrar(registrar)
  registerSfxSource = registrar
end

-- Loaded on the first spawn, so the registrar has been set by then.
local function loadSounds()
  if soundsLoaded or not (love and love.audio and love.filesystem) then
    return
  end
  soundsLoaded = true
  for name, path in pairs(SFX_PATHS) do
    if love.filesystem.getInfo(path) then
      local ok, source = pcall(love.audio.newSource, path, 'static')
      if ok and source then
        sounds[name] = (registerSfxSource and registerSfxSource(source)) or source
      else
        print('Could not load ' .. path .. ': ' .. tostring(source))
      end
    else
      print('Breathless sound missing: ' .. path)
    end
  end
end

local function playSound(name)
  -- One roar at a time, however many Breathless are in the room (the source is shared).
  if name == 'roar' and sounds.roar and sounds.roar:isPlaying() then
    return
  end
  local source = sounds[name]
  if source then
    source:stop()
    source:setPitch(1 + (love.math.random() * 2 - 1) * PITCH_VARIATION)
    source:play()
  end
end

local function nextRoarDelay()
  return ROAR_MIN + love.math.random() * (ROAR_MAX - ROAR_MIN)
end

-- Enemy sweat sprite for the head's tears; false once a load has failed.
local TEAR_SPRITE_PATH = 'resources/gfx/effects/sweat_attack_enemy.png'
local tearSprite

local function getTearSprite()
  if tearSprite == nil then
    tearSprite = false
    if love.filesystem.getInfo(TEAR_SPRITE_PATH) then
      local ok, image = pcall(love.graphics.newImage, TEAR_SPRITE_PATH)
      if ok and image then
        image:setFilter('nearest', 'nearest')
        tearSprite = image
      end
    else
      print('Enemy sweat sprite missing: ' .. TEAR_SPRITE_PATH)
    end
  end
  return tearSprite or nil
end

local sheet -- loaded on first use
local headQuad
local forwardQuads = {}
local sideQuads = {}
local quadsBuilt = false

local function quad(x, y)
  return love.graphics.newQuad(x, y, CELL, CELL, SHEET_W, SHEET_H)
end

local function buildQuads()
  if quadsBuilt then
    return
  end
  quadsBuilt = true

  -- Single head frame.
  headQuad = quad(0, 0)
  -- Forward walk, 8 frames on row Y=32.
  for index = 0, 7 do
    forwardQuads[index + 1] = quad(index * CELL, 32)
  end
  -- Side walk, 7 frames on row Y=64.
  for index = 0, 6 do
    sideQuads[index + 1] = quad(index * CELL, 64)
  end
end

local function getImage()
  if not sheet then
    sheet = love.graphics.newImage(SHEET_PATH)
    sheet:setFilter('nearest', 'nearest')
  end
  return sheet
end

-- PixelGrid's unwrapped draw, so the head's fractional squash isn't rounded away.
local pixelGridModule
local function rawDraw(...)
  if pixelGridModule == nil then
    pixelGridModule = false
    for _, name in ipairs({ 'pixelgrid', 'pixel_grid' }) do
      local ok, module = pcall(require, name)
      if ok and type(module) == 'table' then
        pixelGridModule = module
        break
      end
    end
  end
  local draw = pixelGridModule and pixelGridModule.raw and pixelGridModule.raw.draw
  return (draw or love.graphics.draw)(...)
end

-- Call once from love.load / initializeMenu so the sheet is ready.
function Breathless.load()
  buildQuads()
  getImage()
  getTearSprite()
end

-- `health` is the value the hit left it at: a hit that takes it to -15 or lower is an
-- overkill, which leaves nothing behind. Otherwise 50% to leave an Aimless (main.lua
-- spawns it from View.onEnemyKilled when `splitIntoAimless` is set).
local OVERKILL_HEALTH = -15
local AIMLESS_CHANCE = 0.5

local function playDeath(self, health)
  if not self.deathPlayed then
    self.deathPlayed = true
    self.splitIntoAimless = (health or 0) > OVERKILL_HEALTH
      and love.math.random() < AIMLESS_CHANCE
  end
end

-- `health` is stored as `_health` and routed through here, so the Aimless split is
-- rolled the moment anything drops it to 0, even if the room removes the enemy
-- before its next update.
local instanceMeta = {
  __index = function(self, key)
    if key == 'health' then
      return rawget(self, '_health')
    end
    return Breathless[key]
  end,
  __newindex = function(self, key, value)
    if key ~= 'health' then
      rawset(self, key, value)
      return
    end
    rawset(self, '_health', value)
    if value <= 0 then
      playDeath(self, value)
    end
  end,
}

function Breathless.new(config)
  config = config or {}
  buildQuads()
  loadSounds()
  local health = config.health or HEALTH
  return setmetatable({
    kind = 'breathless',
    selfDrawn = true, -- main.lua calls enemy:draw(camera) instead of renderer:drawEnemy
    x = config.x or 1100,
    y = config.y or 600,
    width = 64,
    height = 64,
    _health = health,
    lastHealth = health,
    hitFlashTimer = 0,
    maxHealth = config.maxHealth or health,
    alive = true,
    state = 'chasing', -- chasing | spawning
    vx = 0,
    vy = 0,
    sideways = false,
    animationTime = 0,
    headPopTimer = 0,
    spawnTimer = ATTACK_INTERVAL,
    pauseTimer = 0,
    roarTimer = nextRoarDelay(),
    deathPlayed = false,
    tears = {},
    attackCooldown = 0,
    damage = config.damage or CONTACT_DAMAGE,
    contactRadius = config.contactRadius or CONTACT_RADIUS,
  }, instanceMeta)
end

-- Old room spawners may still call these; both now make a normal Breathless.
Breathless.newPanicker = Breathless.new
Breathless.newPuffer = Breathless.new

-- Navigation -----------------------------------------------------------------

local function segmentHitsRect(x1, y1, x2, y2, left, top, right, bottom)
  local tMin, tMax = 0, 1
  local dx, dy = x2 - x1, y2 - y1
  if dx == 0 then
    if x1 <= left or x1 >= right then return false end
  else
    local a, b = (left - x1) / dx, (right - x1) / dx
    if a > b then a, b = b, a end
    tMin, tMax = math.max(tMin, a), math.min(tMax, b)
  end
  if dy == 0 then
    if y1 <= top or y1 >= bottom then return false end
  else
    local a, b = (top - y1) / dy, (bottom - y1) / dy
    if a > b then a, b = b, a end
    tMin, tMax = math.max(tMin, a), math.min(tMax, b)
  end
  return tMin < tMax
end

local function segmentHitsCircle(x1, y1, x2, y2, cx, cy, radius)
  local dx, dy = x2 - x1, y2 - y1
  local lengthSquared = dx * dx + dy * dy
  local t = 0
  if lengthSquared > 0 then
    t = math.max(0, math.min(1, ((cx - x1) * dx + (cy - y1) * dy) / lengthSquared))
  end
  local ox, oy = x1 + dx * t - cx, y1 + dy * t - cy
  return ox * ox + oy * oy < radius * radius
end

local function clearLine(x1, y1, x2, y2, world)
  for _, rect in ipairs(world.solidObstacles or {}) do
    if segmentHitsRect(x1, y1, x2, y2, rect.x - SIGHT_RADIUS, rect.y - SIGHT_RADIUS,
        rect.x + rect.width + SIGHT_RADIUS, rect.y + rect.height + SIGHT_RADIUS) then
      return false
    end
  end
  for _, hole in ipairs(world.floorHoles or {}) do
    if segmentHitsCircle(x1, y1, x2, y2, hole.x, hole.y,
        (hole.radius or 0) + HOLE_CLEARANCE) then
      return false
    end
  end
  return true
end

-- Tiles inside the wall frame are numbered row * columns + column.
local function tileCenter(index, columns)
  return (index % columns + 0.5) * TILE, (math.floor(index / columns) + 0.5) * TILE
end

local function buildGrid(world)
  local columns, rows = math.floor(world.width / TILE), math.floor(world.height / TILE)
  local open = {}
  for row = 1, rows - 2 do
    for column = 1, columns - 2 do
      local x, y = (column + 0.5) * TILE, (row + 0.5) * TILE
      local free = true
      for _, rect in ipairs(world.solidObstacles or {}) do
        local dx = x - math.max(rect.x, math.min(x, rect.x + rect.width))
        local dy = y - math.max(rect.y, math.min(y, rect.y + rect.height))
        if dx * dx + dy * dy < TILE_CLEARANCE ^ 2 then free = false break end
      end
      for _, hole in ipairs(world.floorHoles or {}) do
        if not free then break end
        local dx, dy = x - hole.x, y - hole.y
        if dx * dx + dy * dy < ((hole.radius or 0) + HOLE_CLEARANCE) ^ 2 then free = false end
      end
      if free then open[row * columns + column] = true end
    end
  end
  return open, columns
end

local function nearestOpenTile(open, columns, x, y)
  local best, bestDistance
  for index in pairs(open) do
    local cx, cy = tileCenter(index, columns)
    local distance = (cx - x) ^ 2 + (cy - y) ^ 2
    if not best or distance < bestDistance or (distance == bestDistance and index < best) then
      best, bestDistance = index, distance
    end
  end
  return best
end

local STEPS = {
  { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
  { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
}

-- Breadth-first search over open tiles. Returns the tile list from start to goal.
local function findPath(open, columns, start, goal)
  local cameFrom = { [start] = start }
  local queue, head = { start }, 1
  while queue[head] and not cameFrom[goal] do
    local current = queue[head]
    head = head + 1
    for _, step in ipairs(STEPS) do
      local nextTile = current + step[1] + step[2] * columns
      -- Diagonals only when both sides are open, so corners are never clipped.
      if open[nextTile] and not cameFrom[nextTile]
          and (step[1] == 0 or step[2] == 0
            or (open[current + step[1]] and open[current + step[2] * columns])) then
        cameFrom[nextTile] = current
        queue[#queue + 1] = nextTile
      end
    end
  end
  if not cameFrom[goal] then
    return nil
  end
  local path = { goal }
  while path[1] ~= start do
    table.insert(path, 1, cameFrom[path[1]])
  end
  return path
end

-- The point to walk toward: Matthew when the way is clear, else the furthest tile on
-- the path that can be reached in a straight line.
local function steerTarget(self, player, world)
  if clearLine(self.x, self.y, player.x, player.y, world) then
    return player.x, player.y
  end
  local open, columns = buildGrid(world)
  local start = nearestOpenTile(open, columns, self.x, self.y)
  local goal = nearestOpenTile(open, columns, player.x, player.y)
  local path = start and goal and findPath(open, columns, start, goal)
  if not path then
    return player.x, player.y
  end
  for index = #path, 1, -1 do
    local x, y = tileCenter(path[index], columns)
    if clearLine(self.x, self.y, x, y, world) then
      if (x - self.x) ^ 2 + (y - self.y) ^ 2 > 36 then
        return x, y
      end
      break
    end
  end
  -- Hugging a corner: head for the first tile we aren't already standing on.
  for _, tile in ipairs(path) do
    local x, y = tileCenter(tile, columns)
    if (x - self.x) ^ 2 + (y - self.y) ^ 2 > 36 then
      return x, y
    end
  end
  return player.x, player.y
end

-- Push away from enemies that are crowding this one (world.roomEnemies, set by main.lua).
local function separation(self, world, headingX, headingY)
  local pushX, pushY = 0, 0
  local passedSelf = false
  for _, other in ipairs(world.roomEnemies or {}) do
    if other == self then
      passedSelf = true
    elseif other.alive ~= false and other.x and other.y then
      local dx, dy = self.x - other.x, self.y - other.y
      local distance = math.sqrt(dx * dx + dy * dy)
      if distance < SEPARATION_DISTANCE then
        local strength = 1 - distance / SEPARATION_DISTANCE
        if distance < 6 then -- nearly stacked: split sideways, across the way we're going
          local side = passedSelf and -1 or 1
          dx, dy = -headingY * side, headingX * side
          if dx == 0 and dy == 0 then dx = side end
        end
        local length = math.sqrt(dx * dx + dy * dy)
        pushX = pushX + dx / length * strength
        pushY = pushY + dy / length * strength
      end
    end
  end
  return pushX, pushY
end

local function chase(self, player, world)
  local dx, dy = player.x - self.x, player.y - self.y
  if dx * dx + dy * dy < 16 then -- on top of the player: hold still instead of jittering
    self.vx, self.vy = 0, 0
    return
  end
  local targetX, targetY = steerTarget(self, player, world)
  dx, dy = targetX - self.x, targetY - self.y
  local distance = math.sqrt(dx * dx + dy * dy)
  local vx, vy = 0, 0
  if distance > 0 then
    vx, vy = dx / distance * CHASE_SPEED, dy / distance * CHASE_SPEED
  end
  local pushX, pushY = separation(self, world, vx, vy)
  vx, vy = vx + pushX * SEPARATION_SPEED, vy + pushY * SEPARATION_SPEED
  local speed = math.sqrt(vx * vx + vy * vy)
  if speed > CHASE_SPEED then
    vx, vy = vx / speed * CHASE_SPEED, vy / speed * CHASE_SPEED
  end
  self.vx, self.vy = vx, vy
end

local function pushOutOfTerrain(self, world)
  for _ = 1, 2 do
    for _, rect in ipairs(world.solidObstacles or {}) do
      local closestX = math.max(rect.x, math.min(self.x, rect.x + rect.width))
      local closestY = math.max(rect.y, math.min(self.y, rect.y + rect.height))
      local dx, dy = self.x - closestX, self.y - closestY
      local distance = math.sqrt(dx * dx + dy * dy)
      if distance > 0 and distance < BODY_RADIUS then
        self.x = closestX + dx / distance * BODY_RADIUS
        self.y = closestY + dy / distance * BODY_RADIUS
      elseif distance == 0 then -- centre inside: leave through the nearest side
        local left, right = self.x - rect.x, rect.x + rect.width - self.x
        local top, bottom = self.y - rect.y, rect.y + rect.height - self.y
        local least = math.min(left, right, top, bottom)
        if least == left then self.x = rect.x - BODY_RADIUS
        elseif least == right then self.x = rect.x + rect.width + BODY_RADIUS
        elseif least == top then self.y = rect.y - BODY_RADIUS
        else self.y = rect.y + rect.height + BODY_RADIUS end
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
end

local function move(self, dt, world)
  local x, y = self.x + self.vx * dt, self.y + self.vy * dt
  self.x = math.max(WALL_MARGIN, math.min(world.width - WALL_MARGIN, x))
  self.y = math.max(WALL_MARGIN, math.min(world.height - WALL_MARGIN, y))
  -- No walk animation into a wall.
  if self.x ~= x then self.vx = 0 end
  if self.y ~= y then self.vy = 0 end
  pushOutOfTerrain(self, world)
end

local function spitSweat(self, player)
  local x, y = self.x, math.max(64, self.y - HEAD_OFFSET_Y + 8)
  local angle = math.atan2(player.y - y, player.x - x)
  self.tears[#self.tears + 1] = {
    x = x,
    y = y,
    vx = math.cos(angle) * TEAR_SPEED,
    vy = math.sin(angle) * TEAR_SPEED,
    life = TEAR_LIFETIME,
  }
  playSound('shoot')
end

local function coughFly(self, player)
  local FlyClass = require('fly')
  local fly = FlyClass:new(self.x, self.y - HEAD_OFFSET_Y)
  local launchX, launchY = player.x - fly.x, player.y - fly.y
  local length = math.sqrt(launchX * launchX + launchY * launchY)
  if length > 0 then
    fly:launch(launchX / length, launchY / length, FLY_LAUNCH_SPEED)
  end
  playSound('cough')
  return fly
end

local function updateTears(self, dt, player, world)
  for index = #self.tears, 1, -1 do
    local tear = self.tears[index]
    tear.x = tear.x + tear.vx * dt
    tear.y = tear.y + tear.vy * dt
    tear.life = tear.life - dt

    local remove = tear.life <= 0
      or tear.x < 64 or tear.x > world.width - 64
      or tear.y < 64 or tear.y > world.height - 64
    if not remove then
      local dx, dy = player.x - tear.x, player.y - tear.y
      if dx * dx + dy * dy <= (TEAR_RADIUS + 20) ^ 2 then
        player:takeDamage(TEAR_DAMAGE)
        remove = true
      end
    end
    if remove then
      table.remove(self.tears, index)
    end
  end
end

-- Returns a list of spawned enemies (main.lua appends them to the room).
function Breathless:update(dt, player, world)
  if not self.alive then
    return nil
  end
  if self.health <= 0 then
    playDeath(self, self.health)
    return nil
  end

  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  if self.health < self.lastHealth then
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  self.animationTime = self.animationTime + dt
  self.headPopTimer = math.max(0, self.headPopTimer - dt)
  self.attackCooldown = math.max(0, self.attackCooldown - dt)

  local spawned
  if self.state == 'chasing' then
    chase(self, player, world)

    self.roarTimer = self.roarTimer - dt
    if self.roarTimer <= 0 then
      self.roarTimer = nextRoarDelay()
      playSound('roar')
    end

    self.spawnTimer = self.spawnTimer - dt
    if self.spawnTimer <= 0 then
      self.state = 'spawning'
      self.pauseTimer = SPAWN_PAUSE
      self.vx, self.vy = 0, 0
      self.headPopTimer = HEAD_POP_DURATION
      if love.math.random() < FLY_CHANCE then
        spawned = { coughFly(self, player) }
      else
        spitSweat(self, player)
      end
    end
  else -- spawning: stand still
    self.pauseTimer = self.pauseTimer - dt
    if self.pauseTimer <= 0 then
      self.state = 'chasing'
      self.spawnTimer = ATTACK_INTERVAL
    end
  end
  move(self, dt, world)

  -- Pick side or forward walk, with a margin so diagonals don't flicker.
  local ax, ay = math.abs(self.vx), math.abs(self.vy)
  if ax > ay * 1.15 then
    self.sideways = true
  elseif ay > ax * 1.15 then
    self.sideways = false
  end

  local dx, dy = player.x - self.x, player.y - self.y
  if self.attackCooldown <= 0 and dx * dx + dy * dy <= self.contactRadius ^ 2 then
    player:takeDamage(self.damage)
    self.attackCooldown = CONTACT_COOLDOWN
  end

  updateTears(self, dt, player, world)

  return spawned
end

local function isMoving(self)
  return self.vx * self.vx + self.vy * self.vy > ANIMATE_SPEED * ANIMATE_SPEED
end

function Breathless:getBodyQuad()
  if not isMoving(self) then
    return forwardQuads[1], SPRITE_SCALE
  end
  if self.sideways then
    local index = math.floor(self.animationTime * SIDE_FPS) % #sideQuads + 1
    local mirrored = (self.vx > 0) ~= SIDE_ART_FACES_RIGHT
    return sideQuads[index], mirrored and -SPRITE_SCALE or SPRITE_SCALE
  end
  local index = math.floor(self.animationTime * FORWARD_FPS) % #forwardQuads + 1
  return forwardQuads[index], SPRITE_SCALE
end

-- Current bounce: positive = up and stretched, negative = down and squashed.
function Breathless:getHeadBounce()
  if self.headPopTimer <= 0 then
    return 0
  end
  local p = 1 - self.headPopTimer / HEAD_POP_DURATION
  return math.exp(-BOUNCE_DAMPING * p) * math.sin(p * math.pi * BOUNCE_OSCILLATIONS)
end

function Breathless:draw(camera)
  if not self.alive then
    return
  end
  camera = camera or { x = 0, y = 0 }
  local image = getImage()

  love.graphics.setColor(1, 1, 1, 1)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end
  local bodyQuad, scaleX = self:getBodyQuad()
  local bodyX = math.floor(self.x - camera.x)
  local bodyY = math.floor(self.y - camera.y)
  love.graphics.draw(image, bodyQuad, bodyX, bodyY, 0, scaleX, SPRITE_SCALE, CELL / 2, CELL / 2)

  -- Positioned from the body's snapped position, so it never jitters against it.
  local bounce = self:getHeadBounce()
  local neckY = bodyY - HEAD_OFFSET_Y + (NECK_Y - CELL / 2) * SPRITE_SCALE
  rawDraw(
    image, headQuad, bodyX, math.floor(neckY - BOUNCE_LIFT * bounce + 0.5), 0,
    scaleX * (1 - BOUNCE_STRETCH_X * bounce),
    SPRITE_SCALE * (1 + BOUNCE_STRETCH_Y * bounce),
    CELL / 2, NECK_Y
  )
  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end

  local sprite = getTearSprite()
  for _, tear in ipairs(self.tears) do
    local tearX, tearY = math.floor(tear.x - camera.x), math.floor(tear.y - camera.y)
    if sprite then
      -- Whole-number scale that best fits the tear's diameter (keeps the pixel grid).
      local width, height = sprite:getDimensions()
      local scale = math.max(1, math.floor(TEAR_RADIUS * 2 / math.max(width, height) + 0.5))
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.draw(sprite, tearX, tearY, 0, scale, scale, math.floor(width / 2), math.floor(height / 2))
    else
      love.graphics.setColor(0.45, 0.75, 1, 0.95)
      love.graphics.circle('fill', tearX, tearY, TEAR_RADIUS)
      love.graphics.setColor(0.85, 0.95, 1, 0.9)
      love.graphics.circle('fill', tearX - 2, tearY - 2, 2)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Breathless
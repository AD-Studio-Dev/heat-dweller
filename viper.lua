-- Viper follows Matthew while a sampled trail keeps its body segmented.
local Viper = {}
Viper.__index = Viper
local Wet = require('wet')
local PixelGrid = require('pixelgrid')
local TRAIL_COIL_RADIUS = 210
local HEAD_RADIUS = 32
local PATH_TILE_SIZE = 64
local PATH_BODY_RADIUS = 64
local PATH_BODY_COST = 18
local CARDINAL_DIRECTIONS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

Viper.frameData = {
  headRight = { x = 0, y = 0, w = 48, h = 48, duration = 0.1 },
  headUp = { x = 48, y = 0, w = 48, h = 48, duration = 0.1 },
  body = { x = 96, y = 0, w = 48, h = 48, duration = 0.1 },
}

-- Sound effects (resources/sfx/), static sources loaded once when this module is
-- first required. A missing file only means no sound.
local function loadSfx(path)
  if not (love and love.audio and love.filesystem) then
    return nil
  end
  if not love.filesystem.getInfo(path) then
    print('Viper sound effect missing: ' .. path)
    return nil
  end
  local ok, source = pcall(love.audio.newSource, path, 'static')
  if not ok or not source then
    print('Viper sound effect could not be loaded: ' .. path .. ': ' .. tostring(source))
    return nil
  end
  return source
end

local function loadSfxGroup(paths)
  local group = {}
  for _, path in ipairs(paths) do
    group[#group + 1] = loadSfx(path)
  end
  return group
end

Viper.sfx = {
  hurt = loadSfxGroup({
    'resources/sfx/lil_snake_hurt.wav',
    'resources/sfx/lil_snake_hurt_2.wav',
  }),
  death = loadSfxGroup({
    'resources/sfx/lil_snake_death.wav',
    'resources/sfx/lil_snake_death_2.wav',
  }),
}

-- Rapid sweat shots would play the hurt clip constantly, so it is rationed: at least
-- 0.9 s between clips, and even then only about 30% of hits make a sound.
local HURT_SOUND_COOLDOWN = 0.9
local HURT_SOUND_CHANCE = 0.3

-- Every loaded source, so main.lua can register them with the SFX volume setting.
function Viper.getSfxSources()
  local sources = {}
  for _, group in pairs(Viper.sfx) do
    for _, source in ipairs(group) do
      sources[#sources + 1] = source
    end
  end
  return sources
end

-- Plays a random clip from the group. stop() rewinds it, so a repeat starts over.
-- Hurt clips get a slight pitch variation (0.95 - 1.05); death clips play as authored.
local function playRandomSfx(group, varyPitch)
  if #group == 0 then
    return
  end
  local source = group[math.random(1, #group)]
  source:stop()
  source:setPitch(varyPitch and (0.95 + math.random() * 0.1) or 1)
  source:play()
end

function Viper:playHurtSound()
  local now = love.timer.getTime()
  if self.lastHurtSoundTime and now - self.lastHurtSoundTime < HURT_SOUND_COOLDOWN then
    return
  end
  if math.random() >= HURT_SOUND_CHANCE then
    return -- skipped hit: the cooldown clock only restarts when a clip actually plays
  end
  self.lastHurtSoundTime = now
  playRandomSfx(Viper.sfx.hurt, true)
end

function Viper:playDeathSound()
  if self.deathSoundPlayed then
    return
  end
  self.deathSoundPlayed = true
  playRandomSfx(Viper.sfx.death, false)
end

function Viper.load()
  if Viper.image then
    return
  end

  local imagePath = 'resources/gfx/bosses/viper.png'
  local image
  if love.filesystem.getInfo(imagePath) then
    local ok, loadedImage = pcall(love.graphics.newImage, imagePath)
    if ok then
      image = loadedImage
    else
      print('Could not load ' .. imagePath .. ': ' .. tostring(loadedImage))
    end
  end
  Viper.image = image or love.graphics.newImage('resources/gfx/bosses/lil_snake.png')
  Viper.image:setFilter('nearest', 'nearest')
  local imageWidth, imageHeight = Viper.image:getDimensions()
  Viper.frames = {}

  for name, frame in pairs(Viper.frameData) do
    frame.quad = love.graphics.newQuad(
      frame.x, frame.y, frame.w, frame.h, imageWidth, imageHeight
    )
    Viper.frames[name] = frame
  end

  local shadowPath = 'resources/gfx/effects/shadow.png'
  if love.filesystem.getInfo(shadowPath) then
    local ok, image = pcall(love.graphics.newImage, shadowPath)
    if ok and image then
      image:setFilter('nearest', 'nearest')
      Viper.shadowImage = image
    else
      print('Could not load ' .. shadowPath .. ': ' .. tostring(image))
    end
  else
    print('Missing image: ' .. shadowPath)
  end
end

local function createCoiledTrail(x, y, world, sampleSpacing, segmentSpacing, segments)
  local boundary = 48
  local radialStep = segmentSpacing / (2 * math.pi)
  local angle = 0
  local radius = TRAIL_COIL_RADIUS
  local trail = { { x = x, y = y, lengthToNext = 0 } }
  local sampleCount = (segments + 1) * math.ceil(segmentSpacing / sampleSpacing) + 2
  for index = 1, sampleCount do
    angle = angle + sampleSpacing / math.sqrt(radius * radius + radialStep * radialStep)
    radius = math.max(segmentSpacing, TRAIL_COIL_RADIUS - radialStep * angle)
    local nextX = math.max(boundary, math.min(world.width - boundary,
      x + radius * math.cos(angle) - TRAIL_COIL_RADIUS))
    local nextY = math.max(boundary, math.min(world.height - boundary,
      y + radius * math.sin(angle)))
    local previous = trail[#trail]
    previous.lengthToNext = math.sqrt((nextX - previous.x) ^ 2 + (nextY - previous.y) ^ 2)
    trail[#trail + 1] = { x = nextX, y = nextY, lengthToNext = 0 }
  end
  return trail
end

function Viper.new(world)
  Viper.load()

  local x = world.width / 2
  local y = world.height / 2
  local segmentSpacing = 52
  local trailSampleSpacing = 8
  local segments = 12
  local trail = createCoiledTrail(x, y, world, trailSampleSpacing, segmentSpacing, segments)

  return setmetatable({
    kind = 'lilsnake',
    x = x,
    y = y,
    width = 96,
    height = 96,
    health = 180,
    maxHealth = 180,
    hitFlashTimer = 0,
    maxSegments = segments,
    activeSegments = segments,
    speed = 180,
    alive = true,
    animationTime = 0,
    facing = 'left',
    trail = trail,
    trailSampleSpacing = trailSampleSpacing,
    trailDistance = 0,
    segmentSpacing = segmentSpacing,
    segmentCount = segments,
    world = world,
    locomotionDirectionX = -1,
    locomotionDirectionY = 0,
    locomotionTurnTimer = 0,
    holeSpawnTimer = 0,
    holes = {},
    entryGraceTimer = 0.85,
    spawnPositioned = false,
    projectiles = {},
    popEffects = {},
    teleportLock = nil,
  }, Viper)
end

function Viper:getTrailPosition(distanceBehind)
  local remaining = distanceBehind
  for index = 1, #self.trail - 1 do
    local first = self.trail[index]
    local second = self.trail[index + 1]
    local segmentLength = first.lengthToNext
    if not segmentLength then
      segmentLength = math.sqrt((second.x - first.x) ^ 2 + (second.y - first.y) ^ 2)
      first.lengthToNext = segmentLength
    end
    if remaining <= segmentLength then
      local progress = segmentLength > 0 and remaining / segmentLength or 0
      return {
        x = first.x + (second.x - first.x) * progress,
        y = first.y + (second.y - first.y) * progress,
      }
    end
    remaining = remaining - segmentLength
  end
  local last = self.trail[#self.trail]
  return { x = last.x, y = last.y }
end

function Viper:normalizeTrail()
  for index = 1, #self.trail - 1 do
    local first = self.trail[index]
    local second = self.trail[index + 1]
    if not first.lengthToNext then
      first.lengthToNext = math.sqrt((second.x - first.x) ^ 2 + (second.y - first.y) ^ 2)
    end
  end
end

function Viper:getSegmentPosition(index)
  return self:getTrailPosition(self.segmentSpacing * index)
end

function Viper:getTargets()
  local targets = { self }
  if not self.alive then
    return targets
  end
  for index = 1, self.activeSegments do
    local segment = self:getSegmentPosition(index)
    targets[#targets + 1] = {
      x = segment.x,
      y = segment.y,
      width = 56,
      height = 56,
      radius = 28,
      alive = self.alive,
      pierceKey = self,
      takeDamage = function(_, amount)
        return self:takeDamage(amount)
      end,
    }
  end
  return targets
end

function Viper:recordHeadMovement(distance)
  if distance <= 0 then
    return
  end

  table.insert(self.trail, 1, {
    x = self.x,
    y = self.y,
    lengthToNext = distance,
  })
  local maximumHistoryLength = self.segmentCount * self.segmentSpacing + self.segmentSpacing
  local historyLength = 0
  for index = 1, #self.trail - 1 do
    historyLength = historyLength + self.trail[index].lengthToNext
  end
  while historyLength > maximumHistoryLength and #self.trail > 2 do
    historyLength = historyLength - self.trail[#self.trail - 1].lengthToNext
    table.remove(self.trail)
  end
  self.trailDistance = 0
end

local function collidesWithWorld(x, y, radius, world, viperHoles)
  for _, obstacle in ipairs(world.solidObstacles or {}) do
    local closestX = math.max(obstacle.x, math.min(x, obstacle.x + obstacle.width))
    local closestY = math.max(obstacle.y, math.min(y, obstacle.y + obstacle.height))
    local offsetX, offsetY = x - closestX, y - closestY
    if offsetX * offsetX + offsetY * offsetY <= radius * radius then
      return true
    end
  end

  local function overlapsHole(hole)
    if hole.teleport == true or hole.solid == false then
      return false
    end
    local minimumDistance = radius + (hole.radius or 0)
    local offsetX, offsetY = x - hole.x, y - hole.y
    return offsetX * offsetX + offsetY * offsetY <= minimumDistance * minimumDistance
  end

  for _, hole in ipairs(world.floorHoles or {}) do
    if overlapsHole(hole) then
      return true
    end
  end
  if viperHoles ~= world.floorHoles then
    for _, hole in ipairs(viperHoles or {}) do
      if overlapsHole(hole) then
        return true
      end
    end
  end
  return false
end

local function findPathDirection(self, player, blockedDirectionX, blockedDirectionY, allowReverse)
  local world = self.world
  local columns = math.floor(world.width / PATH_TILE_SIZE)
  local rows = math.floor(world.height / PATH_TILE_SIZE)
  if columns < 1 or rows < 1 then
    return nil, nil
  end

  local function keyFor(column, row)
    return (row - 1) * columns + column
  end
  local function coordinatesFor(key)
    local row = math.floor((key - 1) / columns) + 1
    return (key - 1) % columns + 1, row
  end
  local function toCell(value, count)
    return math.max(1, math.min(count, math.floor(value / PATH_TILE_SIZE) + 1))
  end

  local blocked, bodyCosts = {}, {}
  local boundary = math.max(self.width, self.height) / 2
  for row = 1, rows do
    for column = 1, columns do
      local x = (column - 0.5) * PATH_TILE_SIZE
      local y = (row - 0.5) * PATH_TILE_SIZE
      local key = keyFor(column, row)
      if x < boundary or x > world.width - boundary
          or y < boundary or y > world.height - boundary
          or collidesWithWorld(x, y, HEAD_RADIUS, world, self.holes) then
        blocked[key] = true
      end
    end
  end

  for segmentIndex = 2, self.activeSegments do
    local segment = self:getSegmentPosition(segmentIndex)
    for row = 1, rows do
      for column = 1, columns do
        local x = (column - 0.5) * PATH_TILE_SIZE
        local y = (row - 0.5) * PATH_TILE_SIZE
        local offsetX, offsetY = x - segment.x, y - segment.y
        if offsetX * offsetX + offsetY * offsetY <= PATH_BODY_RADIUS * PATH_BODY_RADIUS then
          local key = keyFor(column, row)
          bodyCosts[key] = (bodyCosts[key] or 0) + PATH_BODY_COST
        end
      end
    end
  end

  local playerX, playerY = player and player.x or self.x, player and player.y or self.y
  local startColumn, startRow = toCell(self.x, columns), toCell(self.y, rows)
  local goalColumn, goalRow = toCell(playerX, columns), toCell(playerY, rows)
  local startKey = keyFor(startColumn, startRow)
  local goalKey = keyFor(goalColumn, goalRow)
  blocked[startKey] = nil

  if blocked[goalKey] then
    local nearestKey, nearestDistance
    for row = 1, rows do
      for column = 1, columns do
        local key = keyFor(column, row)
        if not blocked[key] then
          local distance = math.abs(column - goalColumn) + math.abs(row - goalRow)
          if not nearestDistance or distance < nearestDistance then
            nearestKey, nearestDistance = key, distance
          end
        end
      end
    end
    goalKey = nearestKey
    if not goalKey then
      return nil, nil
    end
    goalColumn, goalRow = coordinatesFor(goalKey)
  end
  if startKey == goalKey then
    return nil, nil
  end

  local previousX = self.locomotionDirectionX or 0
  local previousY = self.locomotionDirectionY or 0
  local open = { startKey }
  local openSet = { [startKey] = true }
  local closed, cameFrom = {}, {}
  local gScore = { [startKey] = 0 }

  while #open > 0 do
    local bestIndex, bestCost = 1, math.huge
    for index, key in ipairs(open) do
      local column, row = coordinatesFor(key)
      local heuristic = math.abs(column - goalColumn) + math.abs(row - goalRow)
      local cost = gScore[key] + heuristic
      if cost < bestCost then
        bestIndex, bestCost = index, cost
      end
    end

    local currentKey = table.remove(open, bestIndex)
    openSet[currentKey] = nil
    if currentKey == goalKey then
      local firstStep = currentKey
      while cameFrom[firstStep] and cameFrom[firstStep] ~= startKey do
        firstStep = cameFrom[firstStep]
      end
      local column, row = coordinatesFor(firstStep)
      return column - startColumn, row - startRow
    end
    closed[currentKey] = true

    local currentColumn, currentRow = coordinatesFor(currentKey)
    for _, direction in ipairs(CARDINAL_DIRECTIONS) do
      local directionX, directionY = direction[1], direction[2]
      local nextColumn, nextRow = currentColumn + directionX, currentRow + directionY
      local nextKey = keyFor(nextColumn, nextRow)
      local isFirstStep = currentKey == startKey
      local blockedFirstStep = isFirstStep and directionX == blockedDirectionX
        and directionY == blockedDirectionY
      local isReverse = isFirstStep and directionX == -previousX and directionY == -previousY
      if nextColumn >= 1 and nextColumn <= columns and nextRow >= 1 and nextRow <= rows
          and not blocked[nextKey] and not closed[nextKey]
          and not blockedFirstStep and (allowReverse or not isReverse) then
        local tentativeScore = gScore[currentKey] + 1 + (bodyCosts[nextKey] or 0)
        if tentativeScore < (gScore[nextKey] or math.huge) then
          cameFrom[nextKey] = currentKey
          gScore[nextKey] = tentativeScore
          if not openSet[nextKey] then
            open[#open + 1] = nextKey
            openSet[nextKey] = true
          end
        end
      end
    end
  end
  return nil, nil
end

function Viper:chooseLocomotionDirection(player, blockedDirectionX, blockedDirectionY)
  local directionX, directionY = findPathDirection(
    self, player, blockedDirectionX, blockedDirectionY, false)
  if not directionX then
    directionX, directionY = findPathDirection(
      self, player, blockedDirectionX, blockedDirectionY, true)
  end

  local function fallback(allowReverse)
    local previousX = self.locomotionDirectionX or 0
    local previousY = self.locomotionDirectionY or 0
    local targetX, targetY = player and player.x or self.x, player and player.y or self.y
    local lookaheadDistance = 96
    local boundary = math.max(self.width, self.height) / 2
    local bestX, bestY, bestScore = nil, nil, math.huge

    for _, direction in ipairs(CARDINAL_DIRECTIONS) do
      local candidateX, candidateY = direction[1], direction[2]
      local isReverse = candidateX == -previousX and candidateY == -previousY
      if not (candidateX == blockedDirectionX and candidateY == blockedDirectionY)
          and (allowReverse or not isReverse) then
        local lookaheadX = self.x + candidateX * lookaheadDistance
        local lookaheadY = self.y + candidateY * lookaheadDistance
        local hitsWall = lookaheadX < boundary or lookaheadX > self.world.width - boundary
          or lookaheadY < boundary or lookaheadY > self.world.height - boundary
        local hitsObstacle = false
        for distance = 8, lookaheadDistance, 8 do
          if collidesWithWorld(self.x + candidateX * distance,
              self.y + candidateY * distance, HEAD_RADIUS, self.world, self.holes) then
            hitsObstacle = true
            break
          end
        end

        local closestBodyDistance = math.huge
        for index = 2, self.activeSegments do
          local segment = self:getSegmentPosition(index)
          local along = math.max(0, math.min(lookaheadDistance,
            (segment.x - self.x) * candidateX + (segment.y - self.y) * candidateY))
          local offsetX = segment.x - (self.x + candidateX * along)
          local offsetY = segment.y - (self.y + candidateY * along)
          closestBodyDistance = math.min(closestBodyDistance,
            math.sqrt(offsetX * offsetX + offsetY * offsetY))
        end

        local bodyPenalty = closestBodyDistance < PATH_BODY_RADIUS
          and (10000 + (PATH_BODY_RADIUS - closestBodyDistance) * 100) or 0
        local obstaclePenalty = (hitsWall or hitsObstacle) and 1000000 or 0
        local distanceToPlayer = math.abs(targetX - lookaheadX) + math.abs(targetY - lookaheadY)
        local directionBonus = not hitsWall and not hitsObstacle
          and closestBodyDistance >= PATH_BODY_RADIUS
          and candidateX == previousX and candidateY == previousY and -8 or 0
        local score = obstaclePenalty + bodyPenalty + distanceToPlayer + directionBonus
          + math.random() * 0.01
        if score < bestScore then
          bestX, bestY, bestScore = candidateX, candidateY, score
        end
      end
    end
    return bestX, bestY
  end

  if not directionX then
    directionX, directionY = fallback(false)
  end
  if not directionX then
    directionX, directionY = fallback(true)
  end
  directionX = directionX or self.locomotionDirectionX or 1
  directionY = directionY or self.locomotionDirectionY or 0
  self.locomotionDirectionX, self.locomotionDirectionY = directionX, directionY
  self.locomotionTurnTimer = 0.45 + math.random() * 0.65
  return directionX, directionY
end

function Viper:spawnFloorHole(player)
  local radius = 30
  local safeDistance = radius + math.max(player.width, player.height) / 2 + 12
  local playerOffsetX, playerOffsetY = player.x - self.x, player.y - self.y
  if playerOffsetX * playerOffsetX + playerOffsetY * playerOffsetY < safeDistance * safeDistance then
    return
  end

  for _, hole in ipairs(self.holes) do
    local offsetX, offsetY = hole.x - self.x, hole.y - self.y
    local minimumDistance = radius * 2 + 12
    if offsetX * offsetX + offsetY * offsetY < minimumDistance * minimumDistance then
      return
    end
  end

  self.holes[#self.holes + 1] = {
    x = self.x,
    y = self.y,
    radius = radius,
    lifetime = 20,
    teleport = true,
  }
end

function Viper:updateActiveSegments()
  local targetSegments = math.max(0,
    math.ceil((self.health / self.maxHealth) * self.maxSegments))
  targetSegments = math.min(self.activeSegments, targetSegments)
  for index = self.activeSegments, targetSegments + 1, -1 do
    local segment = self:getSegmentPosition(index)
    self.popEffects[#self.popEffects + 1] = {
      x = segment.x,
      y = segment.y,
      life = 0.32,
      maxLife = 0.32,
    }
    for direction = 1, 4 do
      local angle = math.rad(45 + (direction - 1) * 90)
      self.projectiles[#self.projectiles + 1] = {
        x = segment.x,
        y = segment.y,
        vx = math.cos(angle) * 245,
        vy = math.sin(angle) * 245,
        radius = 8,
        damage = 10,
        lifetime = 4,
        alive = true,
        direction = direction,
      }
    end
  end
  self.activeSegments = targetSegments
  self.speed = 180 + (self.maxSegments - self.activeSegments) * (55 / self.maxSegments)
end

-- Returns true when this hit kills it (same shape as the other bosses). Every damage
-- route goes through here: damageTarget() in main.lua calls it when it exists.
function Viper:takeDamage(amount)
  if not self.alive then
    return false
  end
  self.hitFlashTimer = 0.11
  self.health = math.max(0, self.health - (amount or 0))
  self:updateActiveSegments()
  if self.health <= 0 then
    self.alive = false
    self:playDeathSound()
  else
    self:playHurtSound()
  end
  self.lastHealth = self.health
  return self.health <= 0
end

function Viper:updateFloorHoles(dt)
  for index = #self.holes, 1, -1 do
    local hole = self.holes[index]
    hole.lifetime = (hole.lifetime or 20) - dt
    hole.cooldown = math.max(0, (hole.cooldown or 0) - dt)
    if hole.lifetime <= 0 then
      table.remove(self.holes, index)
    end
  end
  if self.teleportLock then
    local lockStillActive = false
    for _, hole in ipairs(self.holes) do
      if hole == self.teleportLock then
        lockStillActive = true
        break
      end
    end
    if not lockStillActive then
      self.teleportLock = nil
    end
  end
end

local function overlapsSolid(x, y, radius, solids)
  for _, rect in ipairs(solids or {}) do
    local closestX = math.max(rect.x, math.min(x, rect.x + rect.width))
    local closestY = math.max(rect.y, math.min(y, rect.y + rect.height))
    local offsetX, offsetY = x - closestX, y - closestY
    if offsetX * offsetX + offsetY * offsetY <= radius * radius then
      return true
    end
  end
  return false
end

local function moveHeadSafely(self, directionX, directionY, distance, world)
  local moved = 0
  local stepSize = 8
  while moved < distance do
    local step = math.min(stepSize, distance - moved)
    local nextX = self.x + directionX * step
    local nextY = self.y + directionY * step
    if collidesWithWorld(nextX, nextY, HEAD_RADIUS, world, self.holes) then
      return moved, true
    end
    self.x, self.y = nextX, nextY
    moved = moved + step
  end
  return moved, false
end

local function isSafeTeleportPosition(x, y, player, world, holes)
  local edge = world.wall or 0
  local playerRadius = math.max(player.width or 32, player.height or 32) / 2
  if x < edge + playerRadius or x > world.width - edge - playerRadius
      or y < edge + playerRadius or y > world.height - edge - playerRadius
      or overlapsSolid(x, y, playerRadius, world.solidObstacles) then
    return false
  end
  for _, hole in ipairs(holes) do
    local minDistance = (hole.radius or 0) + playerRadius
    local offsetX, offsetY = x - hole.x, y - hole.y
    if offsetX * offsetX + offsetY * offsetY < minDistance * minDistance then
      return false
    end
  end
  return true
end

local function findSafeTeleportPosition(source, player, world, holes)
  for direction = 0, 15 do
    local angle = direction * math.pi / 8
    local x = source.x + math.cos(angle) * 192
    local y = source.y + math.sin(angle) * 192
    if isSafeTeleportPosition(x, y, player, world, holes) then
      return x, y
    end
  end

  local edge = world.wall or 0
  local playerRadius = math.max(player.width or 32, player.height or 32) / 2
  local minX, maxX = edge + playerRadius, world.width - edge - playerRadius
  local minY, maxY = edge + playerRadius, world.height - edge - playerRadius
  for y = minY, maxY, 32 do
    for x = minX, maxX, 32 do
      local offsetX, offsetY = x - source.x, y - source.y
      if offsetX * offsetX + offsetY * offsetY >= 160 * 160
          and isSafeTeleportPosition(x, y, player, world, holes) then
        return x, y
      end
    end
  end
  return nil, nil
end

local function addTeleportPuff(self, x, y)
  self.popEffects[#self.popEffects + 1] = {
    x = x,
    y = y,
    life = 0.24,
    maxLife = 0.24,
    kind = 'teleport',
  }
end

function Viper:teleportFromHole(player, source, world)
  local destination
  for _, hole in ipairs(self.holes) do
    if hole ~= source and hole.teleport and (hole.lifetime or 0) > 0 then
      destination = hole
      break
    end
  end

  local destinationX, destinationY
  if destination then
    destinationX, destinationY = destination.x, destination.y
  else
    destinationX, destinationY = findSafeTeleportPosition(source, player, world, self.holes)
    if not destinationX then
      source.cooldown = 0.8
      return false
    end
  end

  addTeleportPuff(self, source.x, source.y)
  source.cooldown = 0.8
  if destination then
    destination.cooldown = 0.8
    self.teleportLock = destination
  end
  player.x, player.y = destinationX, destinationY
  player.velocityX, player.velocityY = 0, 0
  addTeleportPuff(self, destinationX, destinationY)
  return true
end

function Viper:updateTeleportPitfalls(player, world)
  if not player then
    return
  end

  if self.teleportLock then
    local lock = self.teleportLock
    local offsetX, offsetY = player.x - lock.x, player.y - lock.y
    local lockRadius = (lock.radius or 30) * 0.75
    if offsetX * offsetX + offsetY * offsetY > lockRadius * lockRadius then
      self.teleportLock = nil
    end
  end

  for _, hole in ipairs(self.holes) do
    if hole.teleport and hole ~= self.teleportLock and (hole.cooldown or 0) <= 0 then
      local offsetX, offsetY = player.x - hole.x, player.y - hole.y
      local triggerRadius = (hole.radius or 30) * 0.75
      if offsetX * offsetX + offsetY * offsetY <= triggerRadius * triggerRadius then
        if (player.damageInvulnerabilityTimer or 0) <= 0 then
          player:takeDamage(10)
        end
        self:teleportFromHole(player, hole, world)
        return
      end
    end
  end
end

function Viper:updateProjectiles(dt, player, world)
  local edge = world.wall or 0
  local playerRadius = player and math.max(player.width or 32, player.height or 32) * 0.35 or 0
  for index = #self.projectiles, 1, -1 do
    local projectile = self.projectiles[index]
    projectile.x = projectile.x + projectile.vx * dt
    projectile.y = projectile.y + projectile.vy * dt
    projectile.lifetime = projectile.lifetime - dt
    local hitPlayer = false
    if player then
      local offsetX, offsetY = player.x - projectile.x, player.y - projectile.y
      local hitRange = playerRadius + projectile.radius
      hitPlayer = offsetX * offsetX + offsetY * offsetY <= hitRange * hitRange
    end
    if hitPlayer then
      player:takeDamage(projectile.damage, 'boss')
      projectile.alive = false
    elseif projectile.lifetime <= 0
        or projectile.x < edge + projectile.radius
        or projectile.x > world.width - edge - projectile.radius
        or projectile.y < edge + projectile.radius
        or projectile.y > world.height - edge - projectile.radius
        or overlapsSolid(projectile.x, projectile.y, projectile.radius, world.solidObstacles) then
      projectile.alive = false
    end
    if not projectile.alive then
      table.remove(self.projectiles, index)
    end
  end
end

function Viper:updatePopEffects(dt)
  for index = #self.popEffects, 1, -1 do
    local effect = self.popEffects[index]
    effect.life = effect.life - dt
    if effect.life <= 0 then
      table.remove(self.popEffects, index)
    end
  end
end

function Viper:positionAwayFromPlayer(player)
  local boundary = math.max(self.width, self.height) / 2
  local targetX = player.x <= self.world.width / 2 and self.world.width - boundary
    or boundary + TRAIL_COIL_RADIUS * 2
  local targetY = player.y <= self.world.height / 2 and self.world.height - boundary - TRAIL_COIL_RADIUS
    or boundary + TRAIL_COIL_RADIUS
  self.x = math.max(boundary, math.min(self.world.width - boundary, targetX))
  self.y = math.max(boundary, math.min(self.world.height - boundary, targetY))
  self.trail = createCoiledTrail(self.x, self.y, self.world, self.trailSampleSpacing,
    self.segmentSpacing, self.segmentCount)
  self.trailDistance = 0
end

function Viper:update(dt, player, world)
  world = world or self.world
  self.world = world
  if not self.spawnPositioned then
    local offsetX, offsetY = player.x - self.x, player.y - self.y
    if offsetX * offsetX + offsetY * offsetY < 280 * 280 then
      self:positionAwayFromPlayer(player)
    end
    self.spawnPositioned = true
  end

  self:updateFloorHoles(dt)
  self:updateActiveSegments()
  self:updateProjectiles(dt, player, world)
  self:updatePopEffects(dt)
  if not self.alive then
    self:playDeathSound() -- killed by code that wrote health / alive directly
    return
  end
  self.hitFlashTimer = math.max(0, self.hitFlashTimer - dt)
  -- Safety net for damage that bypasses takeDamage(). lastHealth starts unset so a
  -- health value restored from a save is not mistaken for a hit.
  if self.lastHealth and self.health < self.lastHealth then
    self:playHurtSound()
    self.hitFlashTimer = 0.11
  end
  self.lastHealth = self.health
  self.animationTime = self.animationTime + dt
  if self.entryGraceTimer > 0 then
    self.entryGraceTimer = math.max(0, self.entryGraceTimer - dt)
    return
  end
  local speedScale = Wet.update(self, dt)

  self:normalizeTrail()
  self.locomotionTurnTimer = self.locomotionTurnTimer - dt

  if self.locomotionTurnTimer <= 0 then
    self:chooseLocomotionDirection(player)
  end
  local directionX, directionY = self.locomotionDirectionX, self.locomotionDirectionY
  if directionX ~= 0 then
    self.facing = directionX < 0 and 'left' or 'right'
  else
    self.facing = directionY < 0 and 'up' or 'down'
  end

  local movement = self.speed * speedScale * dt
  local boundary = math.max(self.width, self.height) / 2
  local targetX = self.x + directionX * movement
  local targetY = self.y + directionY * movement
  local hitBoundary = directionX < 0 and targetX <= boundary
    or directionX > 0 and targetX >= world.width - boundary
    or directionY < 0 and targetY <= boundary
    or directionY > 0 and targetY >= world.height - boundary
  targetX = math.max(boundary, math.min(world.width - boundary, targetX))
  targetY = math.max(boundary, math.min(world.height - boundary, targetY))
  local requestedDistance = math.abs(targetX - self.x) + math.abs(targetY - self.y)
  local distanceMoved, hitObstacle = moveHeadSafely(
    self, directionX, directionY, requestedDistance, world)
  self:recordHeadMovement(distanceMoved)
  if hitObstacle then
    self:chooseLocomotionDirection(player, directionX, directionY)
    directionX, directionY = self.locomotionDirectionX, self.locomotionDirectionY
    if directionX ~= 0 then
      self.facing = directionX < 0 and 'left' or 'right'
    else
      self.facing = directionY < 0 and 'up' or 'down'
    end
  elseif hitBoundary then
    self:chooseLocomotionDirection(player)
    directionX, directionY = self.locomotionDirectionX, self.locomotionDirectionY
    if directionX ~= 0 then
      self.facing = directionX < 0 and 'left' or 'right'
    else
      self.facing = directionY < 0 and 'up' or 'down'
    end
  end

  if distanceMoved > 0 then
    self.holeSpawnTimer = self.holeSpawnTimer + dt
  else
    self.holeSpawnTimer = 0
  end
  if self.holeSpawnTimer >= 2 - 1e-9 then
    self.holeSpawnTimer = self.holeSpawnTimer - 2
    self:spawnFloorHole(player)
  end
  self:updateTeleportPitfalls(player, world)
end

-- Returns 'head', 'body' or nil depending on what part of the snake overlaps
-- the player.
function Viper:touchesPlayer(player)
  if self.entryGraceTimer and self.entryGraceTimer > 0 then
    return nil
  end
  local playerRadius = player.width * 0.3
  local headReach = self.width * 0.38 + playerRadius
  local offsetX, offsetY = player.x - self.x, player.y - self.y
  if offsetX * offsetX + offsetY * offsetY <= headReach * headReach then
    return 'head'
  end

  local bodyReach = 28 + playerRadius
  for index = 1, self.activeSegments do
    local segment = self:getSegmentPosition(index)
    local segmentX, segmentY = player.x - segment.x, player.y - segment.y
    if segmentX * segmentX + segmentY * segmentY <= bodyReach * bodyReach then
      return 'body'
    end
  end
  return nil
end

function Viper:draw(camera)
  if not self.alive then
    return
  end
  local shakeX, shakeY = 0, 0
  if self.deathSequence then
    shakeX = math.random(-4, 4)
    shakeY = math.random(-4, 4)
  end
  local frameName = 'headRight'
  if self.facing == 'up' or self.facing == 'down' then
    frameName = 'headUp'
  else
    frameName = 'headRight'
  end
  local breath = math.sin(self.animationTime * 3.8)
  local headScaleX = (self.facing == 'left' and -1 or 1) * (2 - 0.05 * breath)
  local headScaleY = (self.facing == 'down' and -1 or 1) * (2 + 0.08 * breath)
  love.graphics.setColor(1, 1, 1, 1)
  local Renderer = require('renderer')
  local previousShader
  if self.hitFlashTimer > 0 then
    previousShader = Renderer.beginRedFlash(math.min(1, self.hitFlashTimer / 0.11))
  end

  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  if Viper.shadowImage then
    love.graphics.setColor(1, 1, 1, 0.32)
    local shadowWidth, shadowHeight = Viper.shadowImage:getDimensions()
    draw(Viper.shadowImage, math.floor(self.x - camera.x),
      math.floor(self.y - camera.y + 28), 0, 1.5, 0.8,
      shadowWidth / 2, shadowHeight / 2)
    for index = self.activeSegments, 1, -1 do
      local segment = self:getSegmentPosition(index)
      draw(Viper.shadowImage, math.floor(segment.x - camera.x),
        math.floor(segment.y - camera.y + 28), 0, 1.25, 0.7,
        shadowWidth / 2, shadowHeight / 2)
    end
  end

  for index = self.activeSegments, 1, -1 do
    local segment = self:getSegmentPosition(index)
    local previous = self:getSegmentPosition(math.max(1, index - 1))
    local directionX = previous.x - segment.x
    local pulse = 1 + math.sin(self.animationTime * 7 - index * 0.55) * 0.055
    local bodyScaleX = directionX < 0 and -1.5 * pulse or 1.5 * pulse
    love.graphics.setColor(1, 1, 1, 1)
    draw(
      Viper.image,
      Viper.frames.body.quad,
      math.floor(segment.x - camera.x + shakeX),
      math.floor(segment.y - camera.y + shakeY),
      0,
      bodyScaleX,
      1.5 * pulse,
      24,
      24
    )
  end

  draw(
    Viper.image,
    Viper.frames[frameName].quad,
    math.floor(self.x - camera.x + shakeX),
    math.floor(self.y - camera.y + shakeY),
    0,
    headScaleX,
    headScaleY,
    24,
    24
  )

  for _, effect in ipairs(self.popEffects) do
    if effect.kind == 'teleport' then
      local progress = 1 - effect.life / effect.maxLife
      love.graphics.setColor(0.94, 0.88, 1, 1 - progress)
      love.graphics.setLineWidth(3)
      love.graphics.circle('line', effect.x - camera.x, effect.y - camera.y,
        8 + progress * 24)
      love.graphics.setLineWidth(1)
    end
  end

  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Viper
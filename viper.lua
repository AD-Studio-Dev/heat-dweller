-- Viper follows Matthew while a sampled trail keeps its body segmented.
local Viper = {}
Viper.__index = Viper
local Wet = require('wet')
local PixelGrid = require('pixelgrid')
local TRAIL_COIL_RADIUS = 160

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
  local radius = TRAIL_COIL_RADIUS
  local trail = { { x = x, y = y, lengthToNext = 0 } }
  local sampleCount = (segments + 1) * math.ceil(segmentSpacing / sampleSpacing) + 2
  for index = 1, sampleCount do
    local angle = index * sampleSpacing / radius
    local nextX = math.max(boundary, math.min(world.width - boundary,
      x + radius * (math.cos(angle) - 1)))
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
  local segmentSpacing = 64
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

local function getCardinalDirection(offsetX, offsetY)
  if math.abs(offsetX) >= math.abs(offsetY) then
    return offsetX < 0 and -1 or 1, 0
  end
  return 0, offsetY < 0 and -1 or 1
end

function Viper:chooseLocomotionDirection(player)
  local offsetX, offsetY = player.x - self.x, player.y - self.y
  local directionX, directionY = self.locomotionDirectionX, self.locomotionDirectionY
  if offsetX ~= 0 or offsetY ~= 0 then
    local targetX, targetY = getCardinalDirection(offsetX, offsetY)
    if math.random() < 0.65 then
      directionX, directionY = targetX, targetY
    else
      local alternatives
      if directionX ~= 0 then
        alternatives = { { directionX, 0 }, { 0, -1 }, { 0, 1 } }
      else
        alternatives = { { 0, directionY }, { -1, 0 }, { 1, 0 } }
      end
      local choice = alternatives[math.random(1, #alternatives)]
      directionX, directionY = choice[1], choice[2]
    end
  end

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
    if hole.lifetime <= 0 then
      table.remove(self.holes, index)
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

  local oldX, oldY = self.x, self.y
  local movement = self.speed * speedScale * dt
  local boundary = math.max(self.width, self.height) / 2
  self.x = math.max(boundary, math.min(world.width - boundary, self.x + directionX * movement))
  self.y = math.max(boundary, math.min(world.height - boundary, self.y + directionY * movement))
  local distanceMoved = math.abs(self.x - oldX) + math.abs(self.y - oldY)
  self:recordHeadMovement(distanceMoved)

  if distanceMoved > 0 then
    self.holeSpawnTimer = self.holeSpawnTimer + dt
  else
    self.holeSpawnTimer = 0
  end
  if self.holeSpawnTimer >= 2 - 1e-9 then
    self.holeSpawnTimer = self.holeSpawnTimer - 2
    self:spawnFloorHole(player)
  end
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
  local headScaleX = self.facing == 'left' and -2 or 2
  local headScaleY = self.facing == 'down' and -2 or 2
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

  love.graphics.draw(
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

  if self.hitFlashTimer > 0 then
    Renderer.endRedFlash(previousShader)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Viper
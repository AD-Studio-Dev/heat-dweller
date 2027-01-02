local Bacteria = {}
Bacteria.__index = Bacteria

local SHEET_PATH = 'resources/gfx/bosses/the_bacterias.png'
local LARGE_HEALTH = 120
local MEDIUM_HEALTH = 60
local SMALL_HEALTH = 30
local SPLIT_DURATION = 0.3
local CONTACT_DAMAGE = 10
local CONTACT_COOLDOWN = 0.9
local PI2 = math.pi * 2
local atan2 = math.atan2 or function(y, x)
  if x > 0 then return math.atan(y / x) end
  if x < 0 then return math.atan(y / x) + (y >= 0 and math.pi or -math.pi) end
  return y >= 0 and math.pi / 2 or -math.pi / 2
end

local Piece = {}
Piece.__index = Piece
local pieceOwners = setmetatable({}, { __mode = 'k' })

local function loadAssets()
  if Bacteria.image then
    return
  end

  Bacteria.image = love.graphics.newImage(SHEET_PATH)
  Bacteria.image:setFilter('nearest', 'nearest')
  local width, height = Bacteria.image:getDimensions()
  assert(width >= 320 and height >= 144, 'Bacteria sprite sheet is smaller than expected')
  Bacteria.quads = {
    large = love.graphics.newQuad(0, 0, 64, 64, width, height),
    largeSplitLeft = love.graphics.newQuad(64, 0, 128, 64, width, height),
    largeSplitRight = love.graphics.newQuad(192, 0, 128, 64, width, height),
    medium = love.graphics.newQuad(0, 64, 48, 48, width, height),
    mediumSplitLeft = love.graphics.newQuad(48, 64, 96, 48, width, height),
    mediumSplitRight = love.graphics.newQuad(144, 64, 96, 48, width, height),
    small = love.graphics.newQuad(0, 112, 32, 32, width, height),
  }
end

function Bacteria.getPortrait()
  loadAssets()
  return Bacteria.image, Bacteria.quads.large
end

local function pieceSize(stage)
  if stage == 'large' then return 64 end
  if stage == 'medium' then return 48 end
  return 32
end

local function newPiece(stage, x, y, angle, speed, health, rotation)
  return setmetatable({
    kind = 'bacteria_part',
    stage = stage,
    x = x,
    y = y,
    width = pieceSize(stage),
    height = pieceSize(stage),
    radius = pieceSize(stage) / 2,
    vx = math.cos(angle) * speed,
    vy = math.sin(angle) * speed,
    rotation = rotation or 0,
    rotationSpeed = stage == 'large' and 1.3 or stage == 'medium' and 2.2 or 4.5,
    health = health,
    maxHealth = health,
    hitFlashTimer = 0,
    alive = true,
  }, Piece)
end

function Bacteria.new(world)
  loadAssets()
  local boss = setmetatable({
    kind = 'bacteria',
    world = world,
    pieces = {
      newPiece('large', world.width / 2, world.height / 2, math.pi / 4, 115,
        LARGE_HEALTH),
    },
    splitEffects = {},
    x = world.width / 2,
    y = world.height / 2,
    health = LARGE_HEALTH,
    maxHealth = LARGE_HEALTH,
    contactCooldown = 0,
    alive = true,
  }, Bacteria)
  pieceOwners[boss.pieces[1]] = boss
  return boss
end

function Bacteria:restoreRuntimeState()
  self.pieces = self.pieces or {}
  self.splitEffects = self.splitEffects or {}
  for _, piece in ipairs(self.pieces) do
    piece.width = piece.width or pieceSize(piece.stage)
    piece.height = piece.height or pieceSize(piece.stage)
    piece.radius = piece.radius or piece.width / 2
    pieceOwners[piece] = self
    setmetatable(piece, Piece)
  end
  self:updateHealth()
end

function Bacteria:updateHealth()
  local total, count, sumX, sumY = 0, 0, 0, 0
  for _, piece in ipairs(self.pieces) do
    if piece.alive then
      total = total + piece.health
      count = count + 1
      sumX, sumY = sumX + piece.x, sumY + piece.y
    end
  end
  self.health = total
  self.alive = count > 0
  if count > 0 then
    self.x, self.y = sumX / count, sumY / count
  end
end

function Bacteria:getTargets()
  local targets = {}
  for _, piece in ipairs(self.pieces) do
    if piece.alive then
      targets[#targets + 1] = piece
    end
  end
  return targets
end

local function splitPieces(self, piece)
  local childStage = piece.stage == 'large' and 'medium' or 'small'
  local childHealth = piece.stage == 'large' and MEDIUM_HEALTH or SMALL_HEALTH
  local splitFrames = piece.stage == 'large'
      and { 'largeSplitLeft', 'largeSplitRight' }
    or { 'mediumSplitLeft', 'mediumSplitRight' }
  self.splitEffects[#self.splitEffects + 1] = {
    x = piece.x,
    y = piece.y,
    rotation = piece.rotation,
    timer = SPLIT_DURATION,
    frames = splitFrames,
    width = piece.stage == 'large' and 128 or 96,
    height = piece.stage == 'large' and 64 or 48,
  }
  local baseAngle = atan2(piece.vy, piece.vx)
  for index = 1, 2 do
    local offset = index == 1 and -0.55 or 0.55
    local angle = baseAngle + offset
    local speed = childStage == 'medium' and 145 or 235
    local childX = piece.x + math.cos(angle) * 14
    local childY = piece.y + math.sin(angle) * 14
    local child = newPiece(childStage, childX, childY, angle, speed, childHealth,
      piece.rotation)
    child.emergeTimer = SPLIT_DURATION
    pieceOwners[child] = self
    self.pieces[#self.pieces + 1] = child
  end
end

function Bacteria:damagePiece(piece, amount)
  if not self.alive or not piece.alive then
    return false
  end
  piece.hitFlashTimer = 0.11
  piece.health = math.max(0, piece.health - (amount or 0))
  if piece.health <= 0 then
    piece.alive = false
    if piece.stage ~= 'small' then
      splitPieces(self, piece)
    end
  end
  self:updateHealth()
  return not self.alive
end

function Piece:takeDamage(amount)
  return pieceOwners[self]:damagePiece(self, amount)
end

local function updatePiece(piece, dt, world)
  piece.hitFlashTimer = math.max(0, piece.hitFlashTimer - dt)
  piece.emergeTimer = math.max(0, (piece.emergeTimer or 0) - dt)
  piece.rotation = (piece.rotation + piece.rotationSpeed * dt) % PI2

  local wall = world.wall or 64
  local minX, maxX = wall + piece.radius, world.width - wall - piece.radius
  local minY, maxY = wall + piece.radius, world.height - wall - piece.radius
  piece.x = piece.x + piece.vx * dt
  piece.y = piece.y + piece.vy * dt
  if piece.x < minX then
    piece.x, piece.vx = minX, math.abs(piece.vx)
  elseif piece.x > maxX then
    piece.x, piece.vx = maxX, -math.abs(piece.vx)
  end
  if piece.y < minY then
    piece.y, piece.vy = minY, math.abs(piece.vy)
  elseif piece.y > maxY then
    piece.y, piece.vy = maxY, -math.abs(piece.vy)
  end
end

function Bacteria:update(dt, player)
  if not self.alive then
    return
  end
  self.contactCooldown = math.max(0, self.contactCooldown - dt)
  for _, piece in ipairs(self.pieces) do
    if piece.alive then
      updatePiece(piece, dt, self.world)
      if player and self.contactCooldown <= 0 then
        local dx, dy = player.x - piece.x, player.y - piece.y
        local reach = piece.radius + math.max(player.width or 32, player.height or 32) * 0.3
        if dx * dx + dy * dy <= reach * reach then
          player:takeDamage(CONTACT_DAMAGE)
          self.contactCooldown = CONTACT_COOLDOWN
        end
      end
    end
  end
  for index = #self.splitEffects, 1, -1 do
    local effect = self.splitEffects[index]
    effect.timer = effect.timer - dt
    if effect.timer <= 0 then
      table.remove(self.splitEffects, index)
    end
  end
  self:updateHealth()
end

local function rawDraw(...)
  local PixelGrid = require('pixelgrid')
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  return draw(...)
end

function Bacteria:draw(camera)
  if not self.alive then
    return
  end
  camera = camera or { x = 0, y = 0 }
  local Renderer = require('renderer')
  for _, piece in ipairs(self.pieces) do
    if piece.alive and (piece.emergeTimer or 0) <= 0 then
      local quad = Bacteria.quads[piece.stage]
      local previousShader
      if piece.hitFlashTimer > 0 then
        previousShader = Renderer.beginRedFlash(math.min(1, piece.hitFlashTimer / 0.11))
      end
      love.graphics.setColor(1, 1, 1, 1)
      rawDraw(Bacteria.image, quad, math.floor(piece.x - camera.x),
        math.floor(piece.y - camera.y), piece.rotation, 1, 1,
        piece.width / 2, piece.height / 2)
      if piece.hitFlashTimer > 0 then
        Renderer.endRedFlash(previousShader)
      end
    end
  end

  for _, effect in ipairs(self.splitEffects) do
    love.graphics.setColor(1, 1, 1, math.min(1, effect.timer / 0.08))
    local frameIndex = math.floor((SPLIT_DURATION - effect.timer) * 12) % 2 + 1
    rawDraw(Bacteria.image, Bacteria.quads[effect.frames[frameIndex]],
      math.floor(effect.x - camera.x), math.floor(effect.y - camera.y),
      effect.rotation, 1, 1, effect.width / 2, effect.height / 2)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Bacteria

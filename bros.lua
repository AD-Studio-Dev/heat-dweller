-- Beggar NPCs, TBOI style: Cash Bro (takes Dollars) and Flame Bro (takes Flames).
-- Every Bro is a plain table in room.bros, so main.lua's room snapshot saves and
-- restores him with no extra code:
--   { kind = 'cash'|'flame', homeX, homeY, x, y, donations, health,
--     state = 'idle'|'sad'|'surprised'|'happy', ticks, cooldown, pending }
-- The module object only holds temporary things (images, animation clock, nudge).
-- love.* is only touched when drawing, so rooms.lua can require this file safely.
local Bros = {}
Bros.__index = Bros

Bros.RADIUS = 24
Bros.LEASH = 5          -- how far Matthew can push a Bro from home
Bros.HEALTH = 25
Bros.NUDGE_SPEED = 125  -- px/s knockback given to Matthew after paying
Bros.FPS = 14
local NUDGE_DECAY = 6   -- higher stops the knockback sooner
local SETTLE_RATE = 10  -- how quickly a pushed Bro slides home
local SHOT_RADIUS = 28
local FRAME = { idle = 1, sad = 2, surprised = 3, happy = 4 }
-- Reaction lengths, in ticks of the 14 fps clock.
local SURPRISED_TICKS, HAPPY_TICKS, SAD_TICKS = 4, 10, 8

-- A Bro never leaves or pays an item before he has received `minDonations`.
Bros.DEFAULT_MIN_DONATIONS = 6 -- for any Bro that doesn't set its own

-- To add a pickup later (cards, blue hearts), teach main.lua the pickup, then list it here.
Bros.KINDS = {
  cash = {
    stat = 'dollars', cooldown = 0.35,
    itemChance = 0.12, pickupChance = 0.35, minDonations = 6, guarantee = 19,
    pickups = { 'heart', 'flame', 'screwdriver' },
    itemPools = { 'treasure', 'floor_reward' }, -- Item Room or Boss
    image = 'resources/gfx/grid/bros_cash_bro.png',
    propOffset = -42, -- bowl of cash, screen-left
  },
  flame = {
    stat = 'flames', cooldown = 0.40,
    itemChance = 0.18, pickupChance = 0.40, minDonations = 5, guarantee = 7,
    pickups = { 'heart', 'screwdriver', 'dollar' },
    itemPools = { 'shop', 'floor_reward' }, -- Shop or Boss
    image = 'resources/gfx/grid/bros_flame_bro.png',
    propOffset = 42, -- flame sign, screen-right
  },
}

-- Saved data -----------------------------------------------------------------

function Bros.newBro(kind, x, y)
  assert(Bros.KINDS[kind], 'Unknown Bro kind: ' .. tostring(kind))
  return {
    kind = kind, homeX = x, homeY = y, x = x, y = y,
    donations = 0, health = Bros.HEALTH, state = 'idle', ticks = 0, cooldown = 0,
  }
end

function Bros.add(room, kind, x, y)
  room.bros = room.bros or {}
  local bro = Bros.newBro(kind, x, y)
  room.bros[#room.bros + 1] = bro
  return bro
end

-- Decides one donation: 'item', 'pickup' or 'nothing'. `donations` includes this one.
function Bros.rollOutcome(kind, donations, roll)
  local info = Bros.KINDS[kind]
  local ready = donations >= (info.minDonations or Bros.DEFAULT_MIN_DONATIONS)
  if ready and (donations >= info.guarantee or roll < info.itemChance) then
    return 'item'
  elseif roll >= info.itemChance and roll < info.itemChance + info.pickupChance then
    return 'pickup'
  end
  return 'nothing'
end

-- Runtime ----------------------------------------------------------------------

-- `random` defaults to math.random (tests pass their own).
function Bros.new(random)
  return setmetatable({
    random = random or math.random,
    clock = 0, nudgeX = 0, nudgeY = 0, images = {},
  }, Bros)
end

function Bros:clearEffects()
  self.clock, self.nudgeX, self.nudgeY = 0, 0, 0
end

local function setState(bro, state, ticks)
  bro.state, bro.ticks = state, ticks
end

-- ctx callbacks used here: addPickup(kind, x, y), findSpot(x, y), spawnItem(pool, x, y),
-- puff(x, y), blood(x, y).
local function drop(ctx, kind, x, y)
  if ctx.findSpot then
    x, y = ctx.findSpot(x, y)
  end
  ctx.addPickup(kind, x, y)
end

function Bros:spawnPrize(bro, ctx)
  local pools = Bros.KINDS[bro.kind].itemPools
  ctx.spawnItem(pools[self.random(1, #pools)], bro.homeX, bro.homeY)
end

-- One step of the 14 fps clock. Returns true when the Bro has left the room.
function Bros:tick(bro, ctx)
  if bro.state == 'idle' then
    return false
  end
  bro.ticks = (bro.ticks or 0) - 1
  if bro.ticks > 0 then
    return false
  end
  local info = Bros.KINDS[bro.kind]
  if bro.state == 'surprised' then
    if bro.pending == 'pickup' then
      bro.pending = nil
      drop(ctx, info.pickups[self.random(1, #info.pickups)],
        bro.x + self.random(-40, 40), bro.y + 56)
      setState(bro, 'happy', HAPPY_TICKS)
    elseif bro.pending == 'item' then
      setState(bro, 'happy', HAPPY_TICKS) -- stays pending until he leaves
    else
      bro.pending = nil
      setState(bro, 'sad', SAD_TICKS)
    end
  elseif bro.state == 'happy' and bro.pending == 'item' then
    bro.pending = nil
    ctx.puff(bro.x, bro.y)
    self:spawnPrize(bro, ctx)
    return true
  else
    setState(bro, 'idle', 0)
  end
  return false
end

-- Takes one Dollar / Flame and rolls the result. False if he can't be paid right now.
function Bros:donate(bro, ctx)
  local info = Bros.KINDS[bro.kind]
  local stats = ctx.player.stats
  if bro.cooldown > 0 or bro.pending or (stats[info.stat] or 0) < 1 then
    return false
  end
  stats[info.stat] = stats[info.stat] - 1
  bro.cooldown = info.cooldown
  bro.donations = bro.donations + 1
  bro.pending = Bros.rollOutcome(bro.kind, bro.donations, self.random())
  setState(bro, 'surprised', SURPRISED_TICKS)
  if ctx.onPaid then
    ctx.onPaid(info.stat)
  end
  return true
end

-- Solid circle with a short leash. Returns true if Matthew is touching him, plus the
-- direction from the Bro to Matthew.
local function collide(bro, player, radius)
  local reach = Bros.RADIUS + radius
  local dx, dy = player.x - bro.x, player.y - bro.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance > reach + 0.5 then
    return false
  end
  local nx, ny = 0, 1
  if distance > 0 then
    nx, ny = dx / distance, dy / distance
  end
  local overlap = math.max(0, reach - distance)
  local x, y = bro.x - nx * overlap, bro.y - ny * overlap
  local fromX, fromY = x - bro.homeX, y - bro.homeY
  local from = math.sqrt(fromX * fromX + fromY * fromY)
  if from > Bros.LEASH then
    x = bro.homeX + fromX / from * Bros.LEASH
    y = bro.homeY + fromY / from * Bros.LEASH
  end
  bro.x, bro.y = x, y
  -- Whatever the leash didn't absorb moves Matthew back out.
  dx, dy = player.x - x, player.y - y
  distance = math.sqrt(dx * dx + dy * dy)
  if distance > 0 then
    nx, ny = dx / distance, dy / distance
  end
  if distance < reach then
    player.x, player.y = x + nx * reach, y + ny * reach
  end
  return true, nx, ny
end

-- Call after player:update. ctx also needs player, pushOut(entity) and canDonate.
function Bros:update(dt, room, ctx)
  local player = ctx.player
  if self.nudgeX ~= 0 or self.nudgeY ~= 0 then
    player.x = player.x + self.nudgeX * dt
    player.y = player.y + self.nudgeY * dt
    local decay = math.exp(-NUDGE_DECAY * dt)
    self.nudgeX, self.nudgeY = self.nudgeX * decay, self.nudgeY * decay
    if self.nudgeX * self.nudgeX + self.nudgeY * self.nudgeY < 64 then
      self.nudgeX, self.nudgeY = 0, 0
    end
    if ctx.pushOut then ctx.pushOut(player) end
  end

  self.clock = self.clock + dt
  local ticks = math.floor(self.clock * Bros.FPS)
  self.clock = self.clock - ticks / Bros.FPS

  local list = room and room.bros
  if not list then
    return
  end
  local radius = (player.width and player.height)
    and math.min(player.width, player.height) / 2 or player.radius or 20
  for index = #list, 1, -1 do
    local bro = list[index]
    bro.cooldown = math.max(0, (bro.cooldown or 0) - dt)
    local gone = false
    for _ = 1, ticks do
      if self:tick(bro, ctx) then
        gone = true
        break
      end
    end
    if gone then
      table.remove(list, index)
    else
      local touching, nx, ny = collide(bro, player, radius)
      if touching then
        if ctx.pushOut then ctx.pushOut(player) end
        if ctx.canDonate ~= false and self:donate(bro, ctx) then
          self.nudgeX, self.nudgeY = nx * Bros.NUDGE_SPEED, ny * Bros.NUDGE_SPEED
        end
      else
        local keep = math.exp(-SETTLE_RATE * dt)
        bro.x = bro.homeX + (bro.x - bro.homeX) * keep
        bro.y = bro.homeY + (bro.y - bro.homeY) * keep
      end
    end
  end
end

-- Damage -------------------------------------------------------------------------

function Bros:kill(room, index, ctx)
  local bro = table.remove(room.bros, index)
  ctx.blood(bro.x, bro.y)
  if bro.pending == 'item' then -- already won: don't swallow the prize
    self:spawnPrize(bro, ctx)
  end
  local roll = self.random()
  if roll < 0.5 then
    local count = self.random(1, 3)
    for n = 1, count do
      drop(ctx, 'dollar', bro.x + (n - (count + 1) / 2) * 40, bro.y + 24)
    end
  else
    drop(ctx, roll < 0.75 and 'heart' or 'flame', bro.x, bro.y + 24)
  end
end

function Bros:damage(room, index, amount, ctx)
  local bro = room.bros[index]
  bro.health = bro.health - amount
  if bro.health <= 0 then
    self:kill(room, index, ctx)
    return true
  end
  return false
end

-- A Flame bomb blast always kills a Bro it reaches.
function Bros:explode(room, x, y, radius, ctx)
  local list = room and room.bros
  if not list then return end
  for index = #list, 1, -1 do
    local dx, dy = list[index].x - x, list[index].y - y
    local reach = radius + Bros.RADIUS
    if dx * dx + dy * dy <= reach * reach then
      self:damage(room, index, Bros.HEALTH, ctx)
    end
  end
end

-- Matthew's shots stop on a Bro and hurt him.
function Bros:hitByShots(room, shots, amount, ctx)
  local list = room and room.bros
  if not list then return end
  for shotIndex = #shots, 1, -1 do
    local shot = shots[shotIndex]
    for index = #list, 1, -1 do
      local dx, dy = shot.x - list[index].x, shot.y - list[index].y
      if dx * dx + dy * dy <= SHOT_RADIUS * SHOT_RADIUS then
        table.remove(shots, shotIndex)
        self:damage(room, index, amount, ctx)
        break
      end
    end
  end
end

-- Drawing --------------------------------------------------------------------------

-- 128 x 64 sheet of 32 px cells: row 1 = idle, sad, surprised, happy; row 2 col 1 = prop.
function Bros:sheet(kind)
  local sheet = self.images[kind]
  if sheet == nil then
    sheet = false
    local path = Bros.KINDS[kind].image
    if love.filesystem.getInfo(path) then
      local image = love.graphics.newImage(path)
      image:setFilter('nearest', 'nearest')
      local width, height = image:getDimensions()
      sheet = { image = image, prop = love.graphics.newQuad(0, 32, 32, 32, width, height) }
      for frame = 1, 4 do
        sheet[frame] = love.graphics.newQuad((frame - 1) * 32, 0, 32, 32, width, height)
      end
    else
      print('Missing Bro sprite: ' .. path)
    end
    self.images[kind] = sheet
  end
  return sheet
end

function Bros:draw(room, camera)
  local list = room and room.bros
  if not list or #list == 0 then return end
  local raw = require('pixelgrid').raw
  for _, bro in ipairs(list) do
    local info, sheet = Bros.KINDS[bro.kind], self:sheet(bro.kind)
    local x = math.floor(bro.x - camera.x + 0.5)
    local y = math.floor(bro.y - camera.y + 0.5)
    local propX = math.floor(bro.homeX + info.propOffset - camera.x + 0.5)
    local propY = math.floor(bro.homeY + 6 - camera.y + 0.5)
    love.graphics.setColor(0, 0, 0, 0.3)
    love.graphics.ellipse('fill', x, y + 26, 22, 6)
    love.graphics.setColor(1, 1, 1, 1)
    if sheet then
      raw.draw(sheet.image, sheet.prop, propX, propY, 0, 2, 2, 16, 16)
      raw.draw(sheet.image, sheet[FRAME[bro.state] or 1], x, y, 0, 2, 2, 16, 16)
    else -- missing art: a block, so the solid spot is still visible
      love.graphics.rectangle('fill', x - 20, y - 24, 40, 48)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Bros
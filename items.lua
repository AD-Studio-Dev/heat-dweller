-- Collectible item data, sprites, animation, and pickup handling.
---@diagnostic disable: undefined-global
local Items = {}
Items.__index = Items
local Player = require('player') -- Player.formatDamage for the damage pop-up
local Renderer = require('renderer')

local itemDataPath = 'resources/items.xml'
local activeActions = {
  molotov = true,
  microwave = true,
  duality = true,
  snowman = true,
  bread = true,
  mallet = true,
  lollipop = true,
  hand_mirror = true,
  ice_cream = true,
  oven_mitts = true,
}
-- A dropped active item can't be picked up again for this long, and not until
-- the player has stepped off it (so standing still never swaps back and forth).
Items.SWAP_GRACE_TIME = 0.6
-- When every item in a pool has already shown up this run, this one is offered instead.
Items.FALLBACK_ITEM_ID = 33 -- Mom's Jam
-- Speed items are written on the Binding-of-Isaac-style 1.00 scale (Matthew = 1.00 =
-- 350 px/s). Items.SPEED_SCALE turns an XML speed bonus into real px/s.
Items.SPEED_SCALE = Player.SPEED_SCALE

-- Item stand: the first 32 x 32 cell of item_stand.png, drawn at 2x under every collectible
-- (its pixel drop shadow is part of the art). Collectibles themselves are drawn at 1x.
local STAND_PATH = 'resources/gfx/grid/item_stand.png'
local STAND_CELL, STAND_SCALE = 32, 2
Items.STAND_TOP_OFFSET = 14 -- px below the item's centre where the stand art's top row sits
-- Hop cycle shared by every collectible (seconds): up, hang, drop, rest.
Items.HOP_RISE, Items.HOP_HANG, Items.HOP_FALL, Items.HOP_REST = 0.34, 0.14, 0.28, 0.34
Items.HOP_HEIGHT = 12 -- px
-- Item Room / shop pools are picked by quality, so Quality 4 is rare.
Items.QUALITY_WEIGHTS = { [0] = 1.0, [1] = 1.0, [2] = 0.85, [3] = 0.55, [4] = 0.20 }
Items.LUCK_WEIGHT_BONUS = 0.10 -- per point of luck (up to 5), Quality 3 and 4 only
-- Old pool names still resolve, in case other code asks for them.
local POOL_ALIASES = { treasure = 'itemroom', floor_reward = 'boss' }
local statDisplay = {
  damage = { label = 'Damage', exact = true }, -- never rounded to tenths
  speed = { label = 'Speed', precision = 2 },
  health = { label = 'Max Hearts', precision = 1, scale = 1 / 20 }, -- 20 HP = one heart
  luck = { label = 'Luck', precision = 1 },
  screwdrivers = { label = 'Screwdrivers', precision = 0 },
  flames = { label = 'Flames', precision = 0 },
  fireRate = { label = 'Sweat Rate', precision = 2 },
  size = { label = 'Size', precision = 1 },
}

local function decodeXml(value)
  local entities = {
    amp = '&',
    quot = '"',
    apos = "'",
    lt = '<',
    gt = '>',
  }
  return (value:gsub('&([%a]+);', function(entity)
    return entities[entity] or error('Unknown XML entity &' .. entity .. '; in ' .. itemDataPath)
  end))
end

local function parseItemDefinitions(xml)
  local definitions = {}
  local pools = {}
  local numericAttributes = {
    id = true,
    quality = true,
    shop_price = true,
    maxhealth = true,
    damage = true,
    health = true,
    speed = true,
    luck = true,
    keys = true,
    screwdrivers = true,
    flames = true,
    firerate = true,
    sizeup = true,
    cooldown = true,
    timedcooldown = true,
    heal = true, -- extra HP healed on pickup (20 HP = one heart)
    healfull = true, -- 1 = heal to full on pickup
  }
  local attributeNames = {
    shop_price = 'shopPrice',
    active_effect = 'activeEffect',
    active_action = 'activeAction',
    timedcooldown = 'timedCooldown',
  }
  local effectNames = {
    damage = 'damage',
    health = 'health',
    maxhealth = 'health',
    speed = 'speed',
    luck = 'luck',
    keys = 'screwdrivers', -- Screwdrivers are the key resource; old XML still works
    screwdrivers = 'screwdrivers',
    flames = 'flames',
    firerate = 'fireRate',
    sizeup = 'size',
  }

  for attributes in xml:gmatch('<item%s+(.-)/%s*>') do
    local item = { effects = {}, pools = {} }
    local foundAttributes = {}
    for key, value in attributes:gmatch('([%w_]+)%s*=%s*"([^"]*)"') do
      foundAttributes[key] = true
      value = decodeXml(value)
      if effectNames[key] then
        local amount = tonumber(value)
        if not amount then
          error('Invalid numeric item effect ' .. key .. ' for item ' .. tostring(item.id))
        end
        if key == 'speed' then
          amount = amount * Items.SPEED_SCALE
        end
        item.effects[effectNames[key]] = amount
      elseif key == 'itempool' then
        for pool in value:gmatch('[^,]+') do
          pool = pool:match('^%s*(.-)%s*$')
          if pool ~= '' then
            item.pools[pool] = true
            pools[pool] = pools[pool] or {}
          end
        end
      else
        local field = attributeNames[key] or key
        if numericAttributes[key] then
          item[field] = tonumber(value) or value
        else
          item[field] = value
        end
      end
    end

    if not foundAttributes.id or not foundAttributes.name or not foundAttributes.description
        or not foundAttributes.image or not foundAttributes.itempool then
      error('Item definition in ' .. itemDataPath
        .. ' must include id, name, description, image, and itempool attributes.')
    end
    if type(item.id) ~= 'number' or item.id % 1 ~= 0 then
      error('Item definition has an invalid numeric id in ' .. itemDataPath)
    end
    item.imagePath = item.image
    item.image = nil
    item.sprite = nil
    item.type = item.type and item.type:lower()
    item.quality = tonumber(item.quality) or item.quality
    if item.type == 'active' then
      if not item.activeAction or not item.activeEffect then
        error('Active item ' .. item.id .. ' must define active_action and active_effect.')
      end
      if not activeActions[item.activeAction] then
        error('Active item ' .. item.id .. ' has unknown action ' .. item.activeAction .. '.')
      end
      item.cooldown = item.cooldown or item.timedCooldown
      if type(item.cooldown) ~= 'number' or item.cooldown < 0 then
        error('Active item ' .. item.id .. ' must define a non-negative cooldown.')
      end
      if not item.timedCooldown then
        item.cooldown = math.ceil(item.cooldown) -- rooms are counted in whole numbers
      end
    end
    if next(item.effects) == nil then
      item.effects = nil
    end
    if definitions[item.id] then
      error('Duplicate item id ' .. item.id .. ' in ' .. itemDataPath)
    end
    definitions[item.id] = item
    for pool in pairs(item.pools) do
      pools[pool][#pools[pool] + 1] = item.id
    end
  end

  if not next(definitions) then
    error('No <item> definitions found in ' .. itemDataPath)
  end
  return definitions, pools
end

function Items.new()
  local self = setmetatable({
    active = {},
    inventory = {},
    definitions = {},
    pools = {},
    heldActive = nil,
    cooldownRemaining = 0,
    statNotifications = {},
    stands = {}, -- { x, y } of every item stand in the current room, empty ones included
    seen = {}, -- item ids that have spawned or been picked up this run: one appearance each
    -- ids kept out of every pool until unlocked (set by main.lua), even as a last resort
    hardLocked = {},
  }, Items)
  self.notificationFont = love.graphics.newFont('resources/font/smallfont.ttf', 18)
  self.pickupSound = love.audio.newSource('resources/sfx/find_item.wav', 'static')

  local xml, readError = love.filesystem.read(itemDataPath)
  if not xml then
    error('Unable to read ' .. itemDataPath .. ': ' .. tostring(readError))
  end
  self.definitions, self.pools = parseItemDefinitions(xml)

  for _, definition in pairs(self.definitions) do
    if love.filesystem.getInfo(definition.imagePath) then
      definition.image = love.graphics.newImage(definition.imagePath)
      definition.image:setFilter('nearest', 'nearest')
      definition.sprite = definition.image
    else
      print('Item ' .. definition.id .. ' (' .. definition.name
        .. ') references missing sprite ' .. definition.imagePath)
    end
  end

  self:loadStandArt()
  return self
end

-- Missing art only hides the stands. The art's opaque bounds are measured so the stand
-- sits correctly under the item wherever it is drawn inside its cell.
function Items:loadStandArt()
  if not love.filesystem.getInfo(STAND_PATH) then
    print('Missing item stand sprite: ' .. STAND_PATH)
    return
  end
  local image = love.graphics.newImage(STAND_PATH)
  image:setFilter('nearest', 'nearest')
  local width, height = image:getDimensions()
  local art = {
    image = image,
    stand = love.graphics.newQuad(0, 0, STAND_CELL, STAND_CELL, width, height),
    top = 16, bottom = STAND_CELL,
  }
  local measured, data = pcall(love.image.newImageData, STAND_PATH)
  if measured and data then
    local function bounds(offsetX)
      local left, top, right, bottom
      for y = 0, STAND_CELL - 1 do
        for x = 0, STAND_CELL - 1 do
          local _, _, _, alpha = data:getPixel(offsetX + x, y)
          if alpha > 0 then
            left, right = math.min(left or x, x), math.max(right or x, x)
            top, bottom = top or y, y
          end
        end
      end
      return left, top, right, bottom
    end
    local _, top, _, bottom = bounds(0)
    if top then
      art.top, art.bottom = top, bottom + 1
    end
  end
  self.standArt = art
end

-- Screen px from an item's centre down to the bottom of its stand.
function Items:standDepth()
  local art = self.standArt
  if not art then
    return 32
  end
  return Items.STAND_TOP_OFFSET + (art.bottom - art.top) * STAND_SCALE
end

function Items:addStand(x, y)
  for _, stand in ipairs(self.stands) do
    if math.abs(stand.x - x) < 8 and math.abs(stand.y - y) < 8 then
      return
    end
  end
  self.stands[#self.stands + 1] = { x = x, y = y }
end

function Items:spawn(itemId, x, y)
  local definition = self.definitions[itemId]
  if not definition then
    return false
  end
  if not definition.image then
    error('Cannot spawn item ' .. itemId .. ': missing sprite ' .. definition.imagePath)
  end

  self.seen[itemId] = true
  self:addStand(x, y)
  table.insert(self.active, {
    definition = definition,
    x = x,
    baseY = y,
    timer = math.random() * 10,
  })
  return true
end

-- self.lockedNames (set by main.lua) holds the lower-case names of items that
-- haven't been unlocked yet.
function Items:isLocked(definition)
  return self.lockedNames ~= nil and self.lockedNames[definition.name:lower()] == true
end

function Items:getPoolItemIds(pool)
  return self.pools[POOL_ALIASES[pool] or pool] or {}
end

function Items:qualityWeight(definition, luck)
  local quality = definition.quality
  local weight = Items.QUALITY_WEIGHTS[quality] or 1
  if (quality == 3 or quality == 4) and luck > 0 then
    weight = weight * (1 + Items.LUCK_WEIGHT_BONUS * math.min(5, luck))
  end
  return weight
end

-- One of `ids`, weighted by quality. self.luckSource (set by main.lua) reads Matthew's luck.
function Items:pickWeighted(ids)
  local luck = self.luckSource and self.luckSource() or 0
  local total = 0
  for _, itemId in ipairs(ids) do
    total = total + self:qualityWeight(self.definitions[itemId], luck)
  end
  local roll = math.random() * total
  for _, itemId in ipairs(ids) do
    roll = roll - self:qualityWeight(self.definitions[itemId], luck)
    if roll < 0 then
      return itemId
    end
  end
  return ids[#ids]
end

-- Every collectible appears once per run: ids in self.seen are skipped. Locked items are
-- skipped too, unless that would leave nothing. Once the whole pool has been seen, the
-- fallback (Mom's Jam) is handed out instead, as many times as needed.
function Items:getPoolItem(pool)
  local poolItems = self:getPoolItemIds(pool)
  local available, lockedAvailable = {}, {}
  for _, itemId in ipairs(poolItems) do
    local definition = self.definitions[itemId]
    if definition.image and not self.seen[itemId] and not self.hardLocked[itemId] then
      if self:isLocked(definition) then
        lockedAvailable[#lockedAvailable + 1] = itemId
      else
        available[#available + 1] = itemId
      end
    end
  end
  if #available == 0 then
    available = lockedAvailable
  end
  if #available == 0 then
    local fallback = self.definitions[Items.FALLBACK_ITEM_ID]
    if fallback and fallback.image then
      return fallback -- not marked as seen: it may be handed out again
    end
    error('No unseen item definitions with loaded sprites are available in the "'
      .. tostring(pool) .. '" pool, and the fallback item is missing.')
  end
  local itemId = self:pickWeighted(available)
  self.seen[itemId] = true
  return self.definitions[itemId]
end

function Items:makeOffer(pool, x, y)
  local definition = self:getPoolItem(pool)
  return {
    definition = definition,
    x = x,
    baseY = y,
    timer = math.random() * 10,
    purchased = false,
  }
end

-- `spot` (optional) says where the item was picked up: { x, y }, plus `charge` (the
-- saved cooldown of a previously dropped active) and `returning` (it was dropped by
-- a swap, so it isn't counted as a newly collected item again). Without a spot, a
-- swapped-out active lands at the player's feet.
function Items:acquire(definition, player, spot)
  assert(definition, 'Cannot acquire an undefined item.')
  local before = {}
  if player then
    for stat, display in pairs(statDisplay) do
      before[stat] = stat == 'speed' and player.speed
        or stat == 'health' and player.stats.maxHealth
        or player.stats[stat]
    end
  end
  self.inventory[definition.id] = (self.inventory[definition.id] or 0) + 1
  self.seen[definition.id] = true

  if definition.type == 'active' then
    assert(definition.image, 'Cannot equip active item without a loaded sprite: ' .. definition.name)
    assert(definition.activeAction, 'Active item is missing its behavior: ' .. definition.name)
    local previous = self.heldActive
    if previous then
      local dropX = spot and spot.x or player and player.x
      local dropY = spot and spot.y or player and player.y
      assert(dropX and dropY, 'Cannot swap active items without a place to drop ' .. previous.name)
      self:dropActive(previous, self.cooldownRemaining, dropX, dropY)
      self:applyHeldStats(player, previous, -1)
    end
    self.heldActive = definition
    self:applyHeldStats(player, definition, 1)
    -- A new active starts fully charged; a swapped one keeps the charge it was left with.
    self.cooldownRemaining = Items.normalizeCharge(definition, spot and spot.charge or 0)
  elseif player then
    player:applyItem(definition)
    if definition.healfull == 1 then
      player.stats.health = player.stats.maxHealth
    end
    if definition.heal then
      player.stats.health = math.min(player.stats.maxHealth, player.stats.health + definition.heal)
    end
  end

  if player and (definition.type == 'passive' or definition.type == 'active') then
    local changes = {}
    for stat, display in pairs(statDisplay) do
      local after = stat == 'speed' and player.speed
        or stat == 'health' and player.stats.maxHealth
        or player.stats[stat]
      local delta = after and before[stat] and after - before[stat] or 0
      if stat == 'speed' then
        delta = delta / Items.SPEED_SCALE -- shown on the 1.00 scale
      end
      delta = delta * (display.scale or 1)
      if delta ~= 0 then
        changes[#changes + 1] = {
          label = display.label,
          text = display.exact and (Player.formatDamage(delta, true) .. ' ' .. display.label)
            or string.format('%+.' .. display.precision .. 'f %s', delta, display.label),
          positive = delta > 0,
        }
      end
    end
    table.sort(changes, function(first, second)
      return first.label < second.label
    end)
    for index, change in ipairs(changes) do
      self.statNotifications[#self.statNotifications + 1] = {
        x = player.x,
        y = player.y - 32,
        text = change.text,
        positive = change.positive,
        timer = 1.1,
        delay = (index - 1) * 0.12,
      }
    end
  end

  if self.onAcquired and not (spot and spot.returning) then
    self.onAcquired(definition)
  end
end

-- An active item's passive bonus (Mom's Oven Mitts: luck) lasts while it is held.
function Items:applyHeldStats(player, definition, sign)
  local luck = definition.effects and definition.effects.luck
  if player and luck then
    player.stats.luck = (player.stats.luck or 0) + sign * luck
  end
end

-- `remaining` is what is left before the item is ready: seconds for timedcooldown items,
-- whole rooms for cooldown items (older saves may hold fractions of a second).
function Items.normalizeCharge(definition, remaining)
  remaining = math.max(0, tonumber(remaining) or 0)
  if definition.timedCooldown then
    return remaining
  end
  return math.min(definition.cooldown or 0, math.ceil(remaining - 1e-6))
end

-- A combat room was cleared: the held room-charged active gains one charge.
function Items:chargeRoom()
  local held = self.heldActive
  if held and not held.timedCooldown and self.cooldownRemaining > 0 then
    self.cooldownRemaining = math.max(0, Items.normalizeCharge(held, self.cooldownRemaining) - 1)
  end
end

-- Leaves a swapped-out active item on the floor with its cooldown frozen as it was.
function Items:dropActive(definition, charge, x, y)
  local count = (self.inventory[definition.id] or 0) - 1
  self.inventory[definition.id] = count > 0 and count or nil
  self:addStand(x, y)
  self.active[#self.active + 1] = {
    definition = definition,
    x = x,
    baseY = y,
    timer = math.random() * 10,
    charge = charge,
    dropped = true,
    grace = Items.SWAP_GRACE_TIME,
    needsExit = true,
  }
end

-- Floor items as plain data, for room changes and the run save.
function Items.packFloorItem(item)
  return {
    id = item.definition.id, x = item.x, baseY = item.baseY, timer = item.timer,
    charge = item.charge, dropped = item.dropped, grace = item.grace, needsExit = item.needsExit,
  }
end

function Items:unpackFloorItem(entry)
  local definition = self.definitions[entry.id]
  if not definition then
    return nil
  end
  return {
    definition = definition, x = entry.x, baseY = entry.baseY, timer = entry.timer,
    charge = entry.charge, dropped = entry.dropped, grace = entry.grace, needsExit = entry.needsExit,
  }
end

function Items:rerollPassiveInventory(player, x, y)
  local passiveCounts = {}
  local passiveTotal = 0
  local candidates = {}
  for id, count in pairs(self.inventory) do
    local definition = self.definitions[id]
    if definition and definition.type == 'passive' and count > 0 then
      passiveCounts[id] = count
      passiveTotal = passiveTotal + count
    end
  end
  if passiveTotal == 0 then
    return self:spawnFloorReward(x, y)
  end

  for _, definition in pairs(self.definitions) do
    if definition.type == 'passive' and definition.image and not self:isLocked(definition) then
      candidates[#candidates + 1] = definition
    end
  end
  if #candidates == 0 then
    error('Duality cannot reroll passive items: no passive item sprites are available.')
  end

  local rerolledCounts = {}
  for oldId, count in pairs(passiveCounts) do
    local oldDefinition = self.definitions[oldId]
    local poolCandidates = {}
    for _, candidate in ipairs(candidates) do
      for pool in pairs(oldDefinition.pools) do
        if candidate.pools[pool] then
          poolCandidates[#poolCandidates + 1] = candidate
          break
        end
      end
    end
    if #poolCandidates == 0 then
      poolCandidates = candidates
    end
    for _ = 1, count do
      local definition = poolCandidates[math.random(#poolCandidates)]
      rerolledCounts[definition.id] = (rerolledCounts[definition.id] or 0) + 1
    end
  end
  for id in pairs(passiveCounts) do
    self.inventory[id] = nil
  end
  for id, count in pairs(rerolledCounts) do
    self.inventory[id] = (self.inventory[id] or 0) + count
    self.seen[id] = true
  end

  self:rebuildPassiveStats(player)
  return true
end

function Items:canSacrificeItem(excludedItemId)
  for id, count in pairs(self.inventory) do
    local definition = self.definitions[id]
    if id ~= excludedItemId and count > 0 and definition
        and (definition.type == 'passive' or definition.type == 'active') then
      return true
    end
  end
  return false
end

function Items:removeRandomOwnedItem(player, excludedItemId)
  local candidates = {}
  for id, count in pairs(self.inventory) do
    local definition = self.definitions[id]
    if id ~= excludedItemId and count > 0 and definition
        and (definition.type == 'passive' or definition.type == 'active') then
      candidates[#candidates + 1] = definition
    end
  end
  if #candidates == 0 then
    return nil
  end

  local definition = candidates[math.random(#candidates)]
  local remaining = (self.inventory[definition.id] or 0) - 1
  self.inventory[definition.id] = remaining > 0 and remaining or nil
  if self.heldActive and self.heldActive.id == definition.id and remaining == 0 then
    self.heldActive = nil
    self.cooldownRemaining = 0
    self:applyHeldStats(player, definition, -1)
  end
  if definition.type == 'passive' then
    self:rebuildPassiveStats(player, definition.effects)
  end
  return definition
end

function Items:rebuildPassiveStats(player, removedEffects)
  local stats = player.stats
  -- Consumables are not part of the reroll: keep exactly what Matthew is carrying.
  local dollars = stats.dollars
  local flames = stats.flames
  local screwdrivers = stats.screwdrivers
  local health = stats.health
  local missingHealth = math.max(0, stats.maxHealth - health)
  stats.damage = 3 -- Matthew's starting base damage (Player.new)
  stats.maxHealth = 60
  stats.health = math.min(health, stats.maxHealth)
  stats.luck = 0
  stats.flames = 0
  stats.screwdrivers = 0
  stats.fireRate = 0 -- a bonus on top of Player.BASE_SHOTS_PER_SECOND (2.75)
  stats.size = 1
  stats.dollars = dollars
  player.speed = player.baseSpeed
  player.activeEffects = {}
  player.hasMomsMug = false
  player.hasVitaminGummies = false
  for id, count in pairs(self.inventory) do
    local definition = self.definitions[id]
    if definition and definition.type == 'passive' then
      for _ = 1, count do
        player:applyItem(definition)
      end
    end
  end
  if self.heldActive then
    self:applyHeldStats(player, self.heldActive, 1)
  end
  stats.dollars = math.max(0, dollars - (removedEffects and removedEffects.dollars or 0))
  stats.flames = math.max(0, flames - (removedEffects and removedEffects.flames or 0))
  stats.screwdrivers = math.max(0,
    screwdrivers - (removedEffects and removedEffects.screwdrivers or 0))
  if removedEffects then
    stats.health = math.max(0, math.min(stats.maxHealth, stats.maxHealth - missingHealth))
  end
  player:syncEvolutions(self:getInventoryItems())
end

function Items:consumeHeldActive(itemId)
  if self.heldActive and (itemId == nil or self.heldActive.id == itemId) then
    self.heldActive = nil
  end
  self.cooldownRemaining = 0
  if itemId ~= nil then
    self.inventory[itemId] = nil
  end
end

-- Collectibles lying on the floor belong to the room they are in. Call when Matthew
-- goes through a door: the old room keeps its items (as plain data, so they save
-- with the run) and the new room's items come back.
function Items:moveFloorItems(fromRoom, toRoom)
  local stored = {}
  for _, item in ipairs(self.active) do
    stored[#stored + 1] = Items.packFloorItem(item)
  end
  fromRoom.floorItems = #stored > 0 and stored or nil
  fromRoom.itemStands = #self.stands > 0 and self.stands or nil
  self.stands = toRoom.itemStands or {}
  toRoom.itemStands = nil
  self.active = {}
  for _, entry in ipairs(toRoom.floorItems or {}) do
    local item = self:unpackFloorItem(entry)
    if item then
      self.active[#self.active + 1] = item
      self:addStand(item.x, item.baseY)
    end
  end
  toRoom.floorItems = nil
end

function Items:spawnItemRoom(x, y)
  local definition = self:getPoolItem('itemroom')
  return self:spawn(definition.id, x, y)
end

function Items:spawnFloorReward(x, y)
  local definition = self:getPoolItem('boss')
  return self:spawn(definition.id, x, y)
end

function Items:update(dt, player, onPickup)
  if self.heldActive and self.heldActive.timedCooldown then -- seconds; others charge by rooms
    self.cooldownRemaining = math.max(0, self.cooldownRemaining - dt)
  end
  for index = #self.statNotifications, 1, -1 do
    local notification = self.statNotifications[index]
    notification.delay = math.max(0, notification.delay - dt)
    if notification.delay == 0 then
      notification.timer = notification.timer - dt
      if notification.timer <= 0 then
        table.remove(self.statNotifications, index)
      end
    end
  end
  for index = #self.active, 1, -1 do
    local item = self.active[index]
    item.timer = item.timer + dt

    local distanceX = player.x - item.x
    local distanceY = player.y - item.baseY
    local pickupDistance = math.max(player.width, player.height) / 2 + 20

    if item.grace then
      item.grace = item.grace - dt
      if item.grace <= 0 then
        item.grace = nil
      end
    end

    if distanceX * distanceX + distanceY * distanceY > pickupDistance * pickupDistance then
      item.needsExit = nil
    elseif not item.grace and not item.needsExit then
      -- Removed first: acquiring an active may add the old one to this list.
      table.remove(self.active, index)
      self:acquire(item.definition, player,
        { x = item.x, y = item.baseY, charge = item.charge, returning = item.dropped })
      if onPickup then
        onPickup(item.definition)
      end
      self.pickupSound:stop()
      self.pickupSound:play()
      if item.definition.type == 'active' then
        break -- one swap per frame
      end
    end
  end
end

function Items:drawStatNotifications(camera)
  local visibleIndex = 0
  for _, notification in ipairs(self.statNotifications) do
    if notification.delay == 0 then
      visibleIndex = visibleIndex + 1
      local progress = 1 - notification.timer / 1.1
      local alpha = math.min(1, progress / 0.18, notification.timer / 0.3)
      alpha = alpha * alpha * (3 - 2 * alpha)
      progress = progress * progress * (3 - 2 * progress)
      local x = notification.x - camera.x
      local y = notification.y - camera.y - progress * 58 - (visibleIndex - 1) * 26
      love.graphics.setFont(self.notificationFont)
      if notification.positive then
        love.graphics.setColor(0.38, 1, 0.42, alpha)
      else
        love.graphics.setColor(1, 0.3, 0.27, alpha)
      end
      love.graphics.printf(notification.text, x - 130, y, 260, 'center')
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Items:isPickupSoundPlaying()
  return self.pickupSound:isPlaying()
end

-- How far through its hop every collectible is: 0 on the stand, 1 at the top.
function Items.hopHeight(time)
  local rise, hang, fall = Items.HOP_RISE, Items.HOP_HANG, Items.HOP_FALL
  local t = time % (rise + hang + fall + Items.HOP_REST)
  if t < rise then
    local left = 1 - t / rise
    return 1 - left * left -- ease out
  elseif t < rise + hang then
    return 1
  elseif t < rise + hang + fall then
    local progress = (t - rise - hang) / fall
    return 1 - progress * progress -- ease in
  end
  return 0
end

function Items:drawStand(x, y)
  local art = self.standArt
  if art then
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(art.image, art.stand, x - STAND_CELL,
      y + Items.STAND_TOP_OFFSET - art.top * STAND_SCALE, 0, STAND_SCALE, STAND_SCALE)
  end
end

-- Rows from the top of the sprite down to its lowest opaque pixel, so transparent padding
-- in a cell never leaves an item floating above its stand. Measured once per item.
local function opaqueBottom(definition, image)
  if definition.opaqueBottom then
    return definition.opaqueBottom
  end
  local bottom = image:getHeight()
  local measured, data = pcall(love.image.newImageData, definition.imagePath)
  if measured and data then
    local width, height = data:getDimensions()
    for y = height - 1, 0, -1 do
      local opaque = false
      for x = 0, width - 1 do
        local _, _, _, alpha = data:getPixel(x, y)
        if alpha > 0 then
          opaque = true
          break
        end
      end
      if opaque then
        bottom = y + 1
        break
      end
    end
  end
  definition.opaqueBottom = bottom
  return bottom
end

local function drawHovering(self, definition, x, y, hop)
  local image = definition and definition.image
  if not image then
    error('Cannot draw item: missing sprite for '
      .. tostring(definition and definition.name or 'unknown item'))
  end
  love.graphics.setColor(1, 1, 1, 1)
  -- At the bottom of the hop the lowest opaque pixel rests on the stand's top row.
  local restY = y + Items.STAND_TOP_OFFSET - opaqueBottom(definition, image)
    + image:getHeight() / 2
  local lift = math.floor(hop * Items.HOP_HEIGHT + 0.5) -- whole art pixels
  Renderer.drawCollectible(image, x, math.floor(restY) - lift, 1)
end

-- `offers` (optional) are the room's Shop / Cultist Deal offers. They stand on the same
-- stands as floor items; a bought offer leaves its stand behind empty.
function Items:draw(camera, offers)
  local function screen(x, y)
    return math.floor(x - camera.x), math.floor(y - camera.y)
  end
  local drawn = {}
  local function stand(x, y)
    local key = math.floor(x / 8 + 0.5) .. ':' .. math.floor(y / 8 + 0.5)
    if not drawn[key] then
      drawn[key] = true
      self:drawStand(screen(x, y))
    end
  end
  for _, spot in ipairs(self.stands) do
    stand(spot.x, spot.y)
  end
  for _, offer in ipairs(offers or {}) do
    stand(offer.x, offer.baseY)
  end

  local hop = Items.hopHeight(love.timer.getTime())
  for _, offer in ipairs(offers or {}) do
    if not offer.purchased then
      local x, y = screen(offer.x, offer.baseY)
      drawHovering(self, offer.definition, x, y, hop)
    end
  end
  for _, item in ipairs(self.active) do
    local x, y = screen(item.x, item.baseY)
    drawHovering(self, item.definition, x, y, hop)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Items:getInventoryItems()
  local inventoryItems = {}
  for id in pairs(self.inventory) do
    local definition = self.definitions[id]
    if definition then
      inventoryItems[#inventoryItems + 1] = definition
    end
  end
  table.sort(inventoryItems, function(first, second)
    return first.id < second.id
  end)
  return inventoryItems
end

return Items
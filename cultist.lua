-- Cultist Deal chance/pricing and Cultist Oath's Floor Rage rules. One tracker per run;
-- main.lua attaches it to each new Player.
---@diagnostic disable: undefined-global
local Cultist = {}
Cultist.__index = Cultist
local Player = require('player')

Cultist.ITEM_OATH, Cultist.ITEM_CANDLE = 19, 40
Cultist.COST_LABELS = {
  heart = '1 HEART + 0.5 DMG',
  speed = '-0.12 SPEED',
  item = '1 RANDOM ITEM',
}

Cultist.NO_DAMAGE_CHANCE = 1.0
Cultist.BASE_CHANCE = 0.30
Cultist.ITEM_BOOST = 0.20 -- Unlit Candle or Cultist Oath (once, not once each)

Cultist.RAGE_HEALTH = 40     -- 2 full hearts (20 HP = one heart)
Cultist.RAGE_LOW_HEALTH = 10 -- half a heart, when the hit left less than 2 hearts
Cultist.RAGE_DAMAGE = 2.0
Cultist.RAGE_SPEED = 0.20 * 350 -- +0.20 on the 1.00 speed scale

local function hasSacrificeItem(items, excludedItemId)
  return items:canSacrificeItem(excludedItemId)
end

function Cultist.isDealCostValid(costType, player, items, excludedItemId)
  if costType == 'heart' then
    return player.stats.maxHealth > Player.MIN_MAX_HEALTH
  elseif costType == 'speed' then
    return player.speed > Player.MIN_SPEED * Player.SPEED_SCALE
  elseif costType == 'item' then
    return hasSacrificeItem(items, excludedItemId)
  end
  return false
end

function Cultist.rollDealCost(player, items, excludedItemId)
  local eligible = {}
  for costType in pairs(Cultist.COST_LABELS) do
    if Cultist.isDealCostValid(costType, player, items, excludedItemId) then
      eligible[#eligible + 1] = costType
    end
  end
  if #eligible == 0 then
    return nil
  end
  return eligible[math.random(#eligible)]
end

function Cultist.payDealCost(costType, player, items, excludedItemId)
  if not Cultist.isDealCostValid(costType, player, items, excludedItemId) then
    return false
  end
  if costType == 'heart' then
    player:reduceMaxHealth(20)
    player.stats.health = math.max(0, player.stats.health - 10)
  elseif costType == 'speed' then
    player.speed = math.max(
      Player.MIN_SPEED * Player.SPEED_SCALE,
      player.speed - 0.12 * Player.SPEED_SCALE
    )
  elseif costType == 'item' then
    local sacrificed = items:removeRandomOwnedItem(player, excludedItemId)
    if not sacrificed then
      return false
    end
    return true, sacrificed.name
  end
  return true
end

function Cultist.new()
  return setmetatable({
    redDamage = false,  -- a hit has cost Red Hearts on this floor
    triggered = false,  -- Floor Rage has been used on this floor
    rage = false,
    savedHealth = nil,  -- during rage: the HP the player gets back on the next floor
    lastHealth = nil,
  }, Cultist)
end

local function applyBonuses(player, active)
  player.bonusDamage = active and Cultist.RAGE_DAMAGE or nil
  player.bonusSpeed = active and Cultist.RAGE_SPEED or nil
end

-- While raging, every HP change (hearts picked up, further hits, items that spend or
-- restore health, a lower maximum) is applied to the saved HP too. Call at least once a
-- frame, and before reading savedHealth.
function Cultist:sync(player)
  if not self.rage then
    return
  end
  local stats = player.stats
  local health = stats.health
  local saved = self.savedHealth + (health - self.lastHealth)
  -- never below what the player has right now, never above the maximum
  self.savedHealth = math.min(math.max(saved, health), stats.maxHealth)
  self.lastHealth = health
end

function Cultist:startRage(player)
  local stats = player.stats
  self.triggered, self.rage = true, true
  self.savedHealth = stats.health -- what this hit really left
  stats.health = stats.health >= Cultist.RAGE_HEALTH and Cultist.RAGE_HEALTH
    or Cultist.RAGE_LOW_HEALTH
  stats.health = math.min(stats.health, stats.maxHealth)
  self.savedHealth = math.max(self.savedHealth, stats.health)
  self.lastHealth = stats.health
  applyBonuses(player, true)
end

-- Wraps this player's takeDamage. `owns(itemId)` says whether the item is held.
function Cultist:attach(player, owns)
  local tracker, takeDamage = self, player.takeDamage
  player.takeDamage = function(target, ...)
    tracker:sync(target) -- anything that changed HP before this hit
    local result = takeDamage(target, ...)
    if result then
      tracker.redDamage = true
      if tracker.rage then
        tracker:sync(target)
      elseif not tracker.triggered and target.stats.health > 0 and owns(Cultist.ITEM_OATH) then
        tracker:startRage(target)
      end
    end
    return result
  end
end

-- Leaving the floor: Floor Rage ends, HP returns, and the Oath re-arms.
function Cultist:endFloor(player)
  if self.rage and player then
    self:sync(player)
    if player.stats.health > 0 then
      player.stats.health = math.min(self.savedHealth, player.stats.maxHealth)
    end
  end
  if player then
    applyBonuses(player, false)
  end
  self.redDamage, self.triggered, self.rage = false, false, false
  self.savedHealth, self.lastHealth = nil, nil
end

-- Chance (0-1) that beating this floor's boss opens a Cultist Deal.
function Cultist:chance(owns)
  if not self.redDamage then
    return Cultist.NO_DAMAGE_CHANCE
  end
  local chance = Cultist.BASE_CHANCE
  if owns(Cultist.ITEM_CANDLE) or owns(Cultist.ITEM_OATH) then
    chance = chance + Cultist.ITEM_BOOST
  end
  return math.min(1, chance)
end

function Cultist:pack()
  return {
    redDamage = self.redDamage, triggered = self.triggered, rage = self.rage,
    savedHealth = self.savedHealth,
  }
end

-- Call after the player's stats have been restored from the save.
function Cultist:restore(data, player)
  data = type(data) == 'table' and data or {}
  self.redDamage = data.redDamage == true
  self.triggered = data.triggered == true
  self.rage = data.rage == true and tonumber(data.savedHealth) ~= nil
  self.savedHealth = self.rage and tonumber(data.savedHealth) or nil
  self.lastHealth = self.rage and player.stats.health or nil
  applyBonuses(player, self.rage)
end

return Cultist
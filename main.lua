---@diagnostic disable: undefined-global
local Atlas = require('atlas')
local Input = require('input')
local MainMenu = require('mainmenu')
local Items = require('items')
local Player = require('player')
local Renderer = require('renderer')
local MiniBanana = require('mini_banana')
local Spider = require('spider')
local Fly = require('fly')
local AggressiveFly = require('aggressive_fly')
local Breathless = require('breathless') -- also builds Panickers and Puffers
local Aimless = require('aimless')
local Linked = require('linked')
local Centipede = require('centipede')
local StationaryAngel = require('stationary_angel')
local Clump = require('clump')
local Viper = require('viper')
local Bacteria = require('bacteria')
local TheGeometric = require('the_geometric')
local TheStuffing = require('the_stuffing')
local Peeler = require('peeler')
local AcidProjectile = require('acid_projectile')
local SweatProjectile = require('sweat_projectile')
local Rooms = require('rooms')
local Json = require('json')
local FireFoam = require('firefoam')

local SAVE_FILE = 'heat_dweller_run.json'
local PROFILE_FILE = 'heat_dweller_profile.json'
-- Developer shortcuts (F7 item spawner / boss teleport, F8 floor skip) are off
-- for players. Turn them on by setting the environment variable
-- HEAT_DWELLER_DEBUG=1, or by putting an empty file named debug.flag next to
-- main.lua (or in the game's save folder). Don't ship debug.flag.
local DEBUG_KEYS = os.getenv('HEAT_DWELLER_DEBUG') == '1'
  or love.filesystem.getInfo('debug.flag') ~= nil
local FLOOR_TYPES = Rooms.floorTypes
local FLOOR_NAME_LABELS = {
  basement = 'BASEMENT',
  living_room = 'LIVING ROOM',
  kitchen = 'KITCHEN',
  bedroom = 'BEDROOM',
  attic = 'ATTIC',
  roof = 'ROOF',
  sky = 'THE SKY',
}
local currentFloorDisplayName = 'BASEMENT'
local currentFloorBannerTimer = 0
local FLOOR_PALETTES = Rooms.floorPalettes -- floor colours live in rooms.lua
local saveRun
local continueRun
local loadFloor
local input
local player
local renderer
local mainMenu
local menuSwitchSound
local menuSelectSound
local menuCancelSound
local items
local fireFoam = FireFoam.new()
local enemies
local world
local menuMusic
local audioMusicVolume = 0.5
local audioSfxVolume = 1
local audioSfxSources = setmetatable({}, { __mode = 'k' })
local menuMusicFade
local menuMusicActive
local updateMainMenuMusic
local backgroundMusic
local basementOscMusic
local basementMusicFade
local kitchenMusic
local kitchenMusicFade
local skyMusic
local skyMusicFade
local floorTransitionSound
local bossIntroMusic
local bossFightMusic
local waitingForPickupSound
local roomRewardSpawned
local roomIndex
local currentRoom
local rooms
local runSeed
local autosaveTimer
local exploredRooms
local seenRooms
local ladder
local ladderImage
local deathScreenImage
local bossDeathParticles = {}
local doorsLocked
local gameState
local clump
local lilSnake
local bacteria
local geometric
local stuffing
local peeler
local acidProjectiles
local sweatProjectiles = {}
local sweatSplashes = {}
local activeFireZones = {}
local snowmanArmedTimer = 0
local snowmanFamiliarTimer = 0
local snowmanShotTimer = 0
local floorTransitionTimer
local floorTransitionDuration = 2.4
local floorTransitionTargetIndex
local floorTransitionFloorName
local floorTransitionLoaded
local floorTransitionSoundDuration
local screenShakeTime
local screenShakeDuration = 0.2
local screenShakeStrength
local screenShakeEnabled = true
local openingCutscene
local cutsceneFallbackTimer = 0
local cutsceneFallbackDuration = 3
local profile = { runsStarted = 0, bossesDefeated = 0, itemCounts = {},
  unlocked_oven_mitts = false }
local bossIntroTimer
local bossIntroType
local bossDefeated
local isAudioLocked = false
local isPickingUpItem
local pickupTimer
local pickupNotification
local pickupNotificationElapsed
local pickupNotificationDuration = 3.2
local matthewHurtSounds
local extraSfx = {} -- deathSound, matthewDeathSound
local bossDefeatSound
local shopOffers
local cultistOffer
local cultistChoiceActive
local cultistCardImages
local selectedCharacter
local characterIndex
local characterCarouselPosition = 1
local characterCarouselTarget = 1
local bossDebugMenuOpen = false
local bossDebugSelection = 1
local debugBosses = {
  { name = 'CLUMP', type = 'clump', floorIndex = 1 },
  { name = 'VIPER', type = 'lilsnake', floorIndex = 2 },
  { name = 'BACTERIA', type = 'bacteria', floorIndex = 2 },
  { name = 'Peeler', type = 'peeler', floorIndex = 3 },
  { name = 'The Stuffing', type = 'stuffing', floorIndex = 4 },
  { name = 'Sogface', type = 'sogface', floorIndex = 1 },
  { name = 'Big Boned', type = 'big_boned', floorIndex = 4 },
  { name = 'Dummy', type = 'dummy', floorIndex = 5 },
}
local characters = {
  {
    name = 'Matthew',
    title = 'Son of Mark',
    subtitle = 'Son of Mark',
    quote = "I'm going, one step at a time.",
    isUnlocked = true,
    imagePath = 'resources/gfx/ui/mainmenu/characterselect_matthew.png',
    spriteSheetPath = 'resources/gfx/characters/characters_001_matthew.png',
    -- Shown on Character Select (hearts, not HP). Gameplay values live on the player.
    tallies = { hearts = 3, speed = 2, damage = 2 },
  },
}

local function getFloorDisplayName(floorType)
  if not floorType then
    return currentFloorDisplayName or 'BASEMENT'
  end
  return FLOOR_NAME_LABELS[floorType] or string.upper((tostring(floorType):gsub('_', ' ')))
end

local function floorTypeForIndex(index)
  return FLOOR_TYPES[index]
end

-- Room geometry and screen fitting. The whole game renders to ONE fixed 16:9
-- canvas (1120 x 630) that is scaled to fill the window (see View.fit), centered,
-- with dark "outer space" around any leftover. The room (960 x 576, a 15 x 9 grid
-- of 64 px tiles) sits 80 px in from the sides and 27 px from the top and bottom;
-- that margin belongs to the stone wall frame (91 px of wall above and below, which
-- is room for the tall doors). Kept in ONE table because a Lua chunk can hold at
-- most 200 top-level locals.
local View = {
  TILE_SIZE = 64,
  WALL_THICKNESS = 64, -- the outer tile ring is wall: drawn as the angled stone frame, and solid
  DOOR_LENGTH = 64,    -- door opening = one tile (the door sprite is 32 px at 2x), centered on its wall
  DOOR_TRIGGER_LENGTH = 112, -- how far off-center the player may be and still use the door
  DOOR_EDGE = 104,     -- how close to a wall the player must be to use its door
  ENTRY_OFFSET = 120,  -- where the player appears after coming through a door
}
View.ROOM_WIDTH, View.ROOM_HEIGHT = 15 * View.TILE_SIZE, 9 * View.TILE_SIZE
View.CANVAS_WIDTH, View.CANVAS_HEIGHT = 1120, 630 -- exactly 16:9
-- Where the room's (0, 0) lands inside the canvas.
View.ROOM_OFFSET_X = (View.CANVAS_WIDTH - View.ROOM_WIDTH) / 2
View.ROOM_OFFSET_Y = (View.CANVAS_HEIGHT - View.ROOM_HEIGHT) / 2
-- Door transitions: eased camera slide, then a 0.4 s frozen grace period.
-- See roomtransition.lua. The scene canvases are created in love.load().
View.transition = require('roomtransition').new()
-- The Remote's state lives on View (not a new top-level local) to stay clear of Lua's 200-local limit.
View.remote = require('remote').new()

View.Pickups = require('pickups') -- Dollars / Flames / Screwdrivers and Flame bombs
View.flames = require('flame_bombs').new() -- E key; replaces the bomb manager from pickups.lua
View.fx = require('item_effects').new() -- Lollipop, Hand Mirror, Can of Beans, Caramel Apple
View.Music = require('music')
View.Sfx = require('sfx') -- optional sound effects (missing files are skipped)
View.TrashBag = {}
View.TrashBag.__index = View.TrashBag
function View.TrashBag:breakOpen(source)
  self.health, self.alive, self.solid, self.frame = 0, false, false, 4
  self.wobbleAge = nil
  View.Sfx.play('pop', 0.98, 1.02, 0.95, 1.05)
  if source == 'bomb' then
    return
  end
  local luck = player and math.max(0, player.stats.luck or 0) or 0
  if math.random() < math.min(0.5, 0.12 + luck * 0.02) then
    local kind = math.random() < 0.5 and 'dollar' or 'heart'
    View.addFloorPickup(kind, self.x, self.y)
    if kind == 'heart' then
      currentRoom.bonusPickups[#currentRoom.bonusPickups].heal = 10
    end
  end
end
function View.TrashBag:takeDamage(amount, source)
  if not self.alive then
    return false
  end
  self.health = math.max(0, self.health - (amount or 0))
  self.wobbleAge = 0
  if self.health <= 0 then
    self:breakOpen(source)
    return true
  end
  return false
end
function View.bindTrashBags(room)
  for _, bag in ipairs(room and room.layout and room.layout.trashBags or {}) do
    setmetatable(bag, View.TrashBag)
    bag.width, bag.height = bag.width or 32, bag.height or 32
    if bag.solid == false then
      bag.frame, bag.alive = 4, false
    else
      bag.frame, bag.alive = bag.frame or 1, bag.alive ~= false
    end
  end
end
function View.updateTrashBags(dt)
  for _, bag in ipairs(currentRoom and currentRoom.layout.trashBags or {}) do
    if bag.alive and bag.wobbleAge then
      bag.wobbleAge = bag.wobbleAge + dt
      if bag.wobbleAge >= 0.2 then
        bag.wobbleAge, bag.frame = nil, 1
      else
        bag.frame = math.min(3, math.floor(bag.wobbleAge * 15) + 1)
      end
    end
  end
end
function View.drawTrashBags(room)
  local bags = room and room.layout.trashBags
  if not bags or #bags == 0 then
    return
  end
  if not View.trashBagImage then
    local path = 'resources/gfx/grid/trash_bag.png'
    View.trashBagImage = love.graphics.newImage(path)
    View.trashBagImage:setFilter('nearest', 'nearest')
    local width, height = View.trashBagImage:getDimensions()
    assert(width >= 128 and height >= 32, 'Trash bag sprite sheet is smaller than expected')
    View.trashBagQuads = {}
    for frame = 1, 4 do
      View.trashBagQuads[frame] = love.graphics.newQuad(
        (frame - 1) * 32, 0, 32, 32, width, height)
    end
  end
  for _, bag in ipairs(bags) do
    local frame = bag.solid and bag.frame or 4
    local wobble = frame == 2 and 1 or frame == 3 and 0.5 or 0
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(View.trashBagImage, View.trashBagQuads[frame],
      bag.x, bag.y, 0, 1 + wobble * 0.11, 1 - wobble * 0.10, 16, 16)
  end
  love.graphics.setColor(1, 1, 1, 1)
end
View.Outdoors = require('outdoors') -- Roof / Sky: brick floor, wind, open-air walls
View.Cultist = require('cultist') -- Cultist Deal chance and Cultist Oath
View.cult = View.Cultist.new()
View.Attic = require('attic_enemies') -- the Attic boss, Dummy
View.SecretRooms = require('secret_rooms') -- burnable wall paintings and Secret Rooms
View.secrets = View.SecretRooms.new()
View.Bros = require('bros').new() -- Cash Bro / Flame Bro beggars (state is room.bros)
View.shopBuys = 0 -- items bought in the current floor's Shop while holding the Credit Card
View.roomsClearedForCream = 0 -- Face Cream: heals half a heart every 4 rooms cleared

-- A View field, not a local: main.lua is at Lua's 200-locals limit. Item ids used below.
View.ITEM = { BURNT_COMPASS = 10, LOLLIPOP = 26, CREDIT_CARD = 27, CAN_OF_BEANS = 28, CARAMEL_APPLE = 30,
  SPICY_CHIP = 32, FACE_CREAM = 34, OVEN_MITTS = 38, MR_BUH = 39, UNLIT_CANDLE = 40,
  MOMS_MUG = 41, VITAMIN_GUMMIES = 42,
  SCYTHE = 20, KITCHEN_KNIFE = 18, FIRE_EXTINGUISHER = 23, PLAYDOUGH_SHIELD = 9, GARLIC = 15,
  UTENSILS = 17, MONOCLE = 25, CYBORG = 8, TEDDY_BEAR = 6 }
-- Bread / Mallet can leave Matthew with no hearts: a sliver of HP, so the next hit kills.
-- It lasts until he heals or the next floor starts (then he has half a heart again).
View.FRAGILE_HP = 1
View.KNIFE_CHANCE = 0.20 -- Kitchen Knife: share of sweat shots thrown as a bleeding knife

-- Rebuilds which items pools may not offer. Mom's Oven Mitts is held back completely
-- until profile.unlocked_oven_mitts is set (debug giving/spawning by id still works).
function View.refreshItemLocks()
  items.lockedNames = View.Progression.lockedItemNames(profile, View.achievements)
  items.hardLocked = { [View.ITEM.OVEN_MITTS] = not profile.unlocked_oven_mitts or nil }
end

function View.owns(itemId)
  return items ~= nil and (items.inventory[itemId] or 0) > 0
end

-- Playdough Shotgun: one shot is a 5-pellet cone. Each pellet deals 0.5x damage, with a
-- little spread jitter and speed / range variance so the blast feels loose.
-- Sweat size tier (1..5, sweat_atlas.png row 1) for one shot. 3 is the default at 3.0 damage;
-- each threshold above/below moves one tier.
function View.sweatTierForDamage(damage)
  local tier = 3
  if damage >= 5.0 then
    tier = 5
  elseif damage >= 3.75 then
    tier = 4
  elseif damage < 2.0 then
    tier = 1
  elseif damage < 2.75 then
    tier = 2
  end
  return tier
end

-- Also sets sizeMultiplier, which scales the drawn drop and its hit radius with every
-- damage up or down.
function View.assignSweatTier(shot)
  local damage = player:getDamage() * (shot.damageMultiplier or 1)
  local tier = View.sweatTierForDamage(damage)
  shot.tier = tier
  local size = math.max(0.55, math.min(2.2, math.sqrt(math.max(0, damage) / 3.0)))
  shot.sizeMultiplier = size
  return tier
end

View.SHOTGUN_SPREAD = { -16, -8, 0, 8, 16 } -- degrees around the aim
function View.fireShotgun(spawn, dirX, dirY, sticky)
  local aim = math.atan2(dirY, dirX)
  local pelletDamage = Player.EVOLUTIONS.playdough_shotgun.pelletDamageMultiplier
  for _, degrees in ipairs(View.SHOTGUN_SPREAD) do
    local angle = aim + math.rad(degrees + (math.random() - 0.5) * 3)
    local shot = spawn(player.x, player.y, math.cos(angle), math.sin(angle), sticky)
    if shot then
      local speed = 0.9 + math.random() * 0.2
      shot.vx, shot.vy = shot.vx * speed, shot.vy * speed
      shot.maxRange = player:getRange() * (0.75 + math.random() * 0.15)
      shot.damageMultiplier = (shot.damageMultiplier or 1) * pelletDamage
      View.assignSweatTier(shot) -- after the pellet multiplier, so pellets read smaller
    end
  end
end

-- Fire Extinguisher bubbling (resources/sfx/foam_bubbling.wav, optional). Loops
-- while a burst fires and follows its pressure taper (beam.widthScale), so it fades out
-- over the burst's last 0.15 s. If the burst stops updating (room change, pause, death,
-- pickup) it fades out in 0.08 s instead of cutting off with a click.
-- The direction the extinguisher is being aimed: the attack keys only (no mouse aim).
function View.foamAim()
  return input:getHeldAttackDirection()
end

-- Item synergies shared by the extinguisher and the Remote.
function View.weaponSynergies()
  return {
    shotgun = player:hasEvolution('playdough_shotgun'),
    fire = player:hasEvolution('burnt_chilli') or View.owns(View.ITEM.SPICY_CHIP),
    knife = View.owns(View.ITEM.KITCHEN_KNIFE),
    scythe = View.owns(View.ITEM.SCYTHE),
    candle = View.owns(View.ITEM.UNLIT_CANDLE),
    caramel = View.owns(View.ITEM.CARAMEL_APPLE),
  }
end

function View.foamOptions()
  local synergy = View.weaponSynergies()
  return {
    shotgun = synergy.shotgun, fire = synergy.fire, bleed = synergy.knife,
    slow = synergy.caramel, fx = View.fx, interrupted = isPickingUpItem,
  }
end

View.FOAM_BUBBLING_PATH = 'resources/sfx/foam_bubbling.wav'
function View.updateFoamAudio(dt, beam)
  if View.foamBubbling == nil then
    View.foamBubbling = false
    if love.filesystem.getInfo(View.FOAM_BUBBLING_PATH) then
      local loaded, source = pcall(love.audio.newSource, View.FOAM_BUBBLING_PATH, 'static')
      if loaded and source then
        source:setLooping(true)
        View.foamBubbling = source
      end
    end
  end
  local source = View.foamBubbling
  if not source then
    return
  end
  -- A burst counts only while firefoam.lua is still advancing it.
  local live = beam and beam.burstTime ~= View.foamBubblingSeen
  View.foamBubblingSeen = beam and beam.burstTime or nil
  local target = live and math.max(0, math.min(1, beam.widthScale or 1)) or 0
  local level = View.foamBubblingLevel or 0
  if target > level then
    level = math.min(target, level + dt / 0.03) -- 30 ms fade-in
  else
    level = math.max(target, level - dt / 0.08) -- fast enough to follow the taper
  end
  View.foamBubblingLevel = level
  if level > 0 then
    if not source:isPlaying() then
      source:seek(0)
      source:play()
    end
    source:setVolume(level * audioSfxVolume)
  elseif source:isPlaying() then
    source:stop()
  end
end

-- Monocle (10% + 2% per Luck, at most 50%) blocks a hit and reflects it; Playdough Shield
-- blocks 20%. Returns blocked, reflect.
function View.rollBlock()
  if View.owns(View.ITEM.MONOCLE)
      and math.random() < math.min(0.5, 0.10 + math.max(0, player.stats.luck) * 0.02) then
    return true, true
  end
  if View.owns(View.ITEM.PLAYDOUGH_SHIELD) and math.random() < 0.2 then
    return true, false
  end
  return false, false
end

-- Monocle: the blocked hit's damage (in HP, as Player:takeDamage counts it) goes to the
-- nearest enemy.
function View.reflectHit(amount, damageClass)
  local hp = damageClass == 'boss' and 20 or 10
  local numeric = tonumber(amount)
  if numeric then
    hp = numeric <= 1 and numeric * 20 or numeric
  end
  local nearest, nearestDistance
  for _, target in ipairs(View.livingTargets()) do
    local distance = (target.x - player.x) ^ 2 + (target.y - player.y) ^ 2
    if distance <= 480 * 480 and (not nearestDistance or distance < nearestDistance) then
      nearest, nearestDistance = target, distance
    end
  end
  if nearest then
    View.damage(nearest, math.max(10, hp))
  end
end

-- Blood burst (blood_burst.png, 5 frames) played where an enemy dies. The persistent floor
-- pool appears when the burst reaches its last frame (the splat). Bursts live on View so
-- main.lua gains no new top-level locals; they are cleared on room transitions.
View.bloodBursts = {}
View.BLOOD_BURST_DURATION = 0.25

function View.addBloodBurst(x, y)
  if type(x) ~= 'number' or type(y) ~= 'number' then
    return
  end
  View.bloodBursts[#View.bloodBursts + 1] = {
    x = x, y = y, elapsed = 0, duration = View.BLOOD_BURST_DURATION,
    flipX = math.random() < 0.5, poolSpawned = false,
  }
end

function View.updateBloodBursts(dt)
  for index = #View.bloodBursts, 1, -1 do
    local burst = View.bloodBursts[index]
    burst.elapsed = burst.elapsed + dt
    if burst.elapsed >= burst.duration * 0.8 and not burst.poolSpawned then
      burst.poolSpawned = true -- frame 5: the droplets hit the floor
      -- The droplets land at the bottom of frame 5, so the puddle sits 20 px below the
      -- enemy's centre (kept inside the playable floor).
      local wall = world.wall or 64
      local poolX = math.max(wall, math.min(world.width - wall, burst.x))
      local poolY = math.max(wall, math.min(world.height - wall - 8, burst.y + 20))
      View.addBloodPool(poolX, poolY, 2, 0.5)
    end
    if burst.elapsed >= burst.duration then
      table.remove(View.bloodBursts, index)
    end
  end
end

function View.addBloodPool(x, y, scale, alpha)
  if not currentRoom or type(x) ~= 'number' or type(y) ~= 'number' then
    return false
  end
  currentRoom.bloodPools = currentRoom.bloodPools or {}
  local pools = currentRoom.bloodPools
  pools[#pools + 1] = {
    variant = math.random(1, 3),
    x = x,
    y = y,
    flipX = math.random(0, 1) == 1,
    flipY = math.random(0, 1) == 1,
    scale = scale or 2,
    alpha = alpha or 0.5,
  }
  if #pools > 35 then
    table.remove(pools, 1)
  end
  return true
end

-- Utensils: a heart can drop where an enemy dies (20%, or 50% at full health). Hearts
-- wait on the floor until Matthew needs them. Monsters never drop Dollars, Flames or
-- Screwdrivers.
function View.onEnemyKilled(enemy)
  if enemy and not enemy.deathSoundPlayed and not enemy.deathSound
      and type(enemy.playDeathSound) ~= 'function' then
    local sound = math.random() < 0.5 and 'enemy_death_1' or 'enemy_death_2'
    View.Sfx.play(sound, 0.92, 1.08)
  end
  if enemy and enemy.kind ~= 'stationaryangel'
      and type(enemy.x) == 'number' and type(enemy.y) == 'number' then
    View.addBloodBurst(enemy.x, enemy.y)
  end
  if enemy and currentRoom and enemy.roomDefinition then
    for index, definition in ipairs(currentRoom.enemies or {}) do
      if definition == enemy.roomDefinition then
        table.remove(currentRoom.enemies, index)
        break
      end
    end
  end
  -- A Breathless that died with `splitIntoAimless` set (50%, not overkilled; see
  -- breathless.lua) leaves an Aimless behind. A Linked has the same 50% chance (unless
  -- overkilled past -15 HP) to leave 1-2, one per half. They join the room's enemies, so
  -- they count toward room clear and are saved with the room definitions.
  local children
  local spawnPoints
  if enemy and type(enemy.x) == 'number' and type(enemy.y) == 'number' then
    if enemy.kind == 'breathless' and enemy.splitIntoAimless then
      spawnPoints = { { enemy.x, enemy.y } }
    elseif enemy.kind == 'linked' and (enemy.health or 0) > -15 and math.random() < 0.5 then
      local first, second = enemy.bodyA, enemy.bodyB
      spawnPoints = {
        { first and first.x or enemy.x - 36, first and first.y or enemy.y },
        { second and second.x or enemy.x + 36, second and second.y or enemy.y },
      }
      if math.random() < 0.5 then
        spawnPoints[2] = nil -- 1 or 2 Aimless
      end
    end
  end
  for _, point in ipairs(spawnPoints or {}) do
    local definition = { type = 'aimless', x = point[1], y = point[2] }
    local child = Aimless.new(definition)
    child.roomDefinition = definition
    if currentRoom then
      currentRoom.enemies = currentRoom.enemies or {}
      currentRoom.enemies[#currentRoom.enemies + 1] = definition
    end
    children = children or {}
    children[#children + 1] = child
    for _ = 1, 12 do -- burst of blood particles
      bossDeathParticles[#bossDeathParticles + 1] = {
        x = point[1] + math.random(-10, 10),
        y = point[2] + math.random(-10, 10),
        vx = math.random(-145, 145),
        vy = math.random(-180, 30),
        radius = math.random(2, 5),
        life = 0.45 + math.random() * 0.35,
        maxLife = 0.8,
        color = { 0.62, 0.05, 0.07 },
      }
    end
  end
  if not View.owns(View.ITEM.UTENSILS) or not currentRoom or not player or not enemy
      or type(enemy.x) ~= 'number' or type(enemy.y) ~= 'number' then
    return children
  end
  local chance = player.stats.health >= player.stats.maxHealth and 0.5 or 0.2
  if math.random() < chance then
    local margin = (world.wall or 0) + 32
    View.addFloorPickup('heart',
      math.max(margin, math.min(world.width - margin, enemy.x)),
      math.max(margin, math.min(world.height - margin, enemy.y)))
  end
  return children
end

-- Shop price after the Credit Card's 50% cut (never below $1).
function View.shopPrice(basePrice)
  if View.owns(View.ITEM.CREDIT_CARD) then
    return math.max(1, math.ceil(basePrice * 0.5))
  end
  return basePrice
end

-- Credit Card bill, paid when the next floor starts: $4 for the first purchase made in the
-- last floor's Shop plus $1 for each extra one. Never takes Matthew below $0.
function View.settleCreditCard()
  local bought = View.shopBuys or 0
  View.shopBuys = 0
  if bought > 0 and player and View.owns(View.ITEM.CREDIT_CARD) then
    local bill = 4 + (bought - 1)
    player.stats.dollars = math.max(0, player.stats.dollars - bill)
    if items and items.statNotifications then
      items.statNotifications[#items.statNotifications + 1] = {
        x = player.x, y = player.y - 32, text = string.format('-$%d Credit Card', bill),
        positive = false, timer = 1.4, delay = 0.6,
      }
    end
  end
end

-- Called whenever a (non-boss or boss) room is cleared: charges a room-charged active
-- item, and Face Cream heals half a heart per 4 rooms.
function View.onRoomCleared()
  if items then
    items:chargeRoom()
  end
  if View.owns(View.ITEM.FACE_CREAM) and player then
    View.roomsClearedForCream = (View.roomsClearedForCream or 0) + 1
    if View.roomsClearedForCream >= 4 then
      View.roomsClearedForCream = 0
      player.stats.health = math.min(player.stats.maxHealth, player.stats.health + 10)
    end
  end
end
View.Progression = require('progression') -- win counters, floor unlocks, achievements
-- First candidate path that exists and loads becomes a silent, looping stream; nil if none.
function View.loadMusicStream(paths)
  for _, path in ipairs(paths) do
    if love.filesystem.getInfo(path) then
      local loaded, source = pcall(love.audio.newSource, path, 'stream')
      if loaded and source then
        source:setLooping(true)
        source:setVolume(0)
        source:stop()
        return source
      end
      print('Music failed to load (' .. path .. '): ' .. tostring(source))
    end
  end
  return nil
end
-- While Matthew holds a picked-up item overhead (0.8 s) he can walk. true: enemies,
-- bosses and projectiles keep going, like Isaac; false: they freeze until the pose ends.
View.PICKUP_ENEMIES_ACTIVE = true
-- Enemies and bosses hold still this long after Matthew enters a room.
View.ENTRY_FREEZE_SECONDS = 0.5
View.entryFreeze = 0
View.BOSS_INTRO_DURATION = 4.0 -- seconds on the "versus" splash; Enter skips it
View.Victory = require('victory')         -- Victory Chest and "You escaped!" screen
View.achievements = {}

-- x, y, width, height of a door, always centered on its wall.
function View.doorRect(direction)
  local w, h, t, l = world.width, world.height, View.WALL_THICKNESS, View.DOOR_LENGTH
  if direction == 'right' then return w - t, (h - l) / 2, t, l end
  if direction == 'left' then return 0, (h - l) / 2, t, l end
  if direction == 'up' then return (w - l) / 2, 0, l, t end
  return (w - l) / 2, h - t, l, t
end

-- True when the player is in the doorway of `direction` (not just near that wall).
function View.atDoor(direction)
  local dx = math.abs(player.x - world.width / 2)
  local dy = math.abs(player.y - world.height / 2)
  local half = View.DOOR_TRIGGER_LENGTH / 2
  if direction == 'right' then return player.x >= world.width - View.DOOR_EDGE and dy <= half end
  if direction == 'left' then return player.x <= View.DOOR_EDGE and dy <= half end
  if direction == 'up' then return player.y <= View.DOOR_EDGE and dx <= half end
  if direction == 'down' then return player.y >= world.height - View.DOOR_EDGE and dx <= half end
  return false
end

-- Shops after Floor 1 stay locked until Matthew walks up to the door holding a
-- Screwdriver (tryRoomTransition spends it and sets room.shopUnlocked, which is saved).
function View.shopDoorLocked(room)
  return not not (room and room.shop and (world.floorIndex or 1) >= 2 and not room.shopUnlocked)
end

-- Item Rooms lock the same way from Floor 2 on: one Screwdriver opens the door for good
-- (tryRoomTransition sets room.itemRoomUnlocked, which is saved with the room).
function View.itemDoorLocked(room)
  return not not (room and room.itemRoom and (world.floorIndex or 1) >= 2
    and not room.itemRoomUnlocked)
end

-- The Shopkeeper stands at the top of the Shop. In a Shop whose only door is
-- the top one he stands lower, so Matthew doesn't arrive inside him and can walk
-- around him to that door. `room.shopkeeperReact` (saved with the room, and there
-- is one Shop per floor) is nil until the first purchase.
View.SHOPKEEPER_FRAME_TIME = 0.08
View.SHOPKEEPER_REACT_TIME = 4 * View.SHOPKEEPER_FRAME_TIME -- frames 2, 3, 4, 5

function View.shopkeeperSpot(room)
  return world.width / 2, room.connections.up and 196 or 156
end

function View.shopkeeperRect(room)
  local x, y = View.shopkeeperSpot(room)
  return { x = x - 28, y = y - 20, width = 56, height = 48, solid = true }
end

function View.shopkeeperFrame(room)
  local elapsed = room.shopkeeperReact
  if not elapsed then
    return 1
  end
  if elapsed >= View.SHOPKEEPER_REACT_TIME then
    return 6
  end
  return 2 + math.floor(elapsed / View.SHOPKEEPER_FRAME_TIME)
end

-- Tile floor ("Base + Decal"): each floor type can have a base tile at
-- resources/gfx/tiles/<floorType>_tile.png. Floors without one yet fall back
-- to the old procedural grid. Overlay decals are shared and stamped per room.
local TILE_DIRECTORY = 'resources/gfx/tiles/'
local TILE_OVERLAY_DIRECTORY = TILE_DIRECTORY .. 'overlays/'
local TILE_DECAL_CHANCE = 0.10
-- Per-floor decal settings. `only` lists filename keywords of the overlays that
-- floor may use (nil = every overlay); `chance` overrides TILE_DECAL_CHANCE.
-- Entries match the overlay id in `tileoverlay_NNN_<id>.png` exactly (a trailing
-- 's' is ignored, so 'eye' matches eyes and 'crack' matches cracks but never
-- flowercracks). An empty list means no decals at all on that floor.
local TILE_FLOOR_DECALS = {
  basement    = { only = { 'cracks', 'flowercracks', 'mold', 'vomit', 'eye', 'flower' } },
  kitchen     = { only = { 'cracks', 'vomit', 'eye' }, chance = 0.05 },
  living_room = { only = { 'mold', 'vomit', 'eye' } },
  bedroom     = { only = { 'mold', 'vomit', 'eye' } },
  attic       = { only = { 'cracks', 'eye', 'spiderweb' } },
  roof        = { only = { 'cracks', 'vomit', 'eye' } },
  sky         = { only = {}, chance = 0 },
}
local CLOUD_IMAGE_PATH = 'resources/gfx/effects/sky_cloud.png'
local cloudImage = nil

local function normalizeOverlayId(id)
  return (tostring(id):lower():gsub('s$', ''))
end
-- Rarer decals by filename keyword; anything unmatched has weight 1.
local TILE_OVERLAY_WEIGHTS = { eye = 0.4, vomit = 0.6, flower = 0.7 }
local floorTileImages = {}
local tileOverlays = {}
local roomDecalCache = setmetatable({}, { __mode = 'k' })

local function loadTileAssets()
  floorTileImages = {}
  for _, floorType in ipairs(FLOOR_TYPES) do
    local path = TILE_DIRECTORY .. floorType .. '_tile.png'
    if not love.filesystem.getInfo(path) and floorType == 'living_room' then
      path = TILE_DIRECTORY .. 'livingroom_tile.png'
    end
    if love.filesystem.getInfo(path) then
      local image = love.graphics.newImage(path)
      image:setFilter('nearest', 'nearest')
      floorTileImages[floorType] = image
    end
  end

  floorTileImages.roof = View.Outdoors.makeBrickImage() or floorTileImages.roof -- #7a4942 bricks

  cloudImage = nil
  if love.filesystem.getInfo(CLOUD_IMAGE_PATH) then
    cloudImage = love.graphics.newImage(CLOUD_IMAGE_PATH)
    cloudImage:setFilter('nearest', 'nearest')
  end

  -- Obstacle art. Missing files fall back to the old placeholders instead of crashing.
  View.obstacleImages = {}
  for name, path in pairs({
    box = 'resources/gfx/grid/obstacles_001_box.png',
    bed = 'resources/gfx/grid/obstacles_002_bed.png',
    counter = 'resources/gfx/grid/kitchen_counter.png',
  }) do
    if love.filesystem.getInfo(path) then
      local image = love.graphics.newImage(path)
      image:setFilter('nearest', 'nearest')
      View.obstacleImages[name] = image
    else
      print('Obstacle art not found, using the placeholder: ' .. path)
    end
  end
  local floorHolePath = 'resources/gfx/grid/floor_hole.png'
  if love.filesystem.getInfo(floorHolePath) then
    local ok, image = pcall(love.graphics.newImage, floorHolePath)
    if ok and image then
      image:setFilter('nearest', 'nearest')
      View.obstacleImages.floorHole = image
    else
      print('Could not load ' .. floorHolePath .. ': ' .. tostring(image))
    end
  else
    print('Obstacle art not found, using the placeholder: ' .. floorHolePath)
  end

  tileOverlays = {}
  local files = love.filesystem.getDirectoryItems(TILE_OVERLAY_DIRECTORY)
  table.sort(files)
  for _, file in ipairs(files) do
    if file:lower():match('%.png$') then
      local image = love.graphics.newImage(TILE_OVERLAY_DIRECTORY .. file)
      image:setFilter('nearest', 'nearest')
      local weight = 1
      for keyword, keywordWeight in pairs(TILE_OVERLAY_WEIGHTS) do
        if file:lower():find(keyword, 1, true) then
          weight = keywordWeight
        end
      end
      local id = file:lower():match('^tileoverlay_%d+_(.+)%.png$') or file:lower():gsub('%.png$', '')
      tileOverlays[#tileOverlays + 1] = {
        image = image, weight = weight, name = file, id = normalizeOverlayId(id),
      }
    end
  end
end

-- Pseudo-random decals for one room, seeded by run seed + floor + room id so a
-- room looks the same every visit and after Continue (nothing goes in the save).
local function generateRoomDecals(room)
  local decals = {}
  if not room or room.shop or room.cultistDeal then
    return decals
  end
  local isStartRoom = room.roomType == 'start' or room.kind == 'start' or room.start
    or (room.gridX == 0 and room.gridY == 0)
  local isBossRoom = room.roomType == 'boss' or room.kind == 'boss' or room.boss
  if isStartRoom or isBossRoom or #tileOverlays == 0 then
    return decals
  end

  local seed = ((runSeed or 0) * 31 + (world.floorIndex or 1) * 7919
    + (room.id or 0) * 104729) % 2147483646 + 1
  local rng = love.math.newRandomGenerator(seed)
  local floorSettings = TILE_FLOOR_DECALS[world.floorType] or {}
  local decalChance = floorSettings.chance or TILE_DECAL_CHANCE
  local overlays = {}
  for _, overlay in ipairs(tileOverlays) do
    local allowed = floorSettings.only == nil
    for _, keyword in ipairs(floorSettings.only or {}) do
      if overlay.id == normalizeOverlayId(keyword) then
        allowed = true
        break
      end
    end
    if allowed then
      overlays[#overlays + 1] = overlay
    end
  end
  if #overlays == 0 then
    return decals
  end
  local totalWeight = 0
  for _, overlay in ipairs(overlays) do
    totalWeight = totalWeight + overlay.weight
  end

  local tileSize = world.tileSize
  for row = 0, math.ceil(world.height / tileSize) - 1 do
    for column = 0, math.ceil(world.width / tileSize) - 1 do
      if rng:random() < decalChance then
        local pick = rng:random() * totalWeight
        local chosen = overlays[#overlays]
        for _, overlay in ipairs(overlays) do
          pick = pick - overlay.weight
          if pick <= 0 then
            chosen = overlay
            break
          end
        end
        decals[#decals + 1] = {
          image = chosen.image,
          x = column * tileSize,
          y = row * tileSize,
          flip = rng:random() < 0.5,
          alpha = 0.75 + rng:random() * 0.25,
        }
      end
    end
  end
  return decals
end

local function getRoomDecals(room)
  local decals = roomDecalCache[room]
  if not decals then
    decals = generateRoomDecals(room)
    roomDecalCache[room] = decals
  end
  return decals
end

local function generateCurrentFloorRooms(seed)
  local floorType = floorTypeForIndex(world.floorIndex)
  assert(floorType and floorType == world.floorType,
    'Current floor index does not match its floor type.')
  return Rooms.generate(nil, floorType, seed, world.floorIndex)
end

local function setFloorMusicVolume()
  if backgroundMusic then
    local intensity = 0.75 + math.max(0, (world and world.floorIndex or 1) - 1) * 0.04
    backgroundMusic:setVolume(audioMusicVolume * math.min(1, intensity))
  end
end

local function registerSfxSource(source)
  audioSfxSources[source] = true
  source:setVolume(audioSfxVolume)
  return source
end

-- Holding Tab expands the minimap (while playing, including door transitions).
function View.tabHeld()
  return love.keyboard.isDown('tab') == true
    and (gameState == 'playing' or gameState == 'room_transition')
end

-- One shared buzz while any enemy fly is alive in the room being played.
View.FLY_KINDS = { fly = true, aggressivefly = true, aggressive_fly = true }

function View.updateFlyBuzz()
  local buzzing = false
  if gameState == 'playing' then
    for _, enemy in ipairs(enemies or {}) do
      if enemy.alive and View.FLY_KINDS[enemy.kind] then
        buzzing = true
        break
      end
    end
  end
  View.Sfx.setLoop('fly_buzz', buzzing, audioSfxVolume)
end

function View.updateFrameExtras(dt)
  if View.screenFlash then
    View.screenFlash.timer = View.screenFlash.timer + (dt or 0)
    if View.screenFlash.timer >= View.screenFlash.duration then
      View.screenFlash = nil
    end
  end
  if player then
    View.cult:sync(player)
    player.hasCyborg = View.owns(View.ITEM.CYBORG)
    player.hasCultistOath = View.owns(View.Cultist.ITEM_OATH)
    player.cultistRage = View.cult.rage or false
  end
  View.updateFlyBuzz()
end

local function hardStopMusicSources()
  local sources = {
    menuMusic,
    backgroundMusic,
    basementOscMusic,
    kitchenMusic,
    skyMusic,
    bossIntroMusic,
    bossFightMusic,
    View.bossDefeatLoop,
  }

  for index = 1, 8 do -- explicit count: a missing source can make #sources unreliable
    local source = sources[index]
    if source then
      source:stop()
      source:setVolume(0)
    end
  end
  -- Bedroom / Attic floor tracks (View.floorTrackMusic)
  for _, track in pairs(View.floorTrackMusic or {}) do
    track:stop()
    track:setVolume(0)
  end
  View.floorTrackFade = nil
  View.bossDefeatMusicActive = false
  View.stopCultistMusic()
  if View.deathMusic then
    View.deathMusic:stop()
  end
end

-- Boss music sources get muted by hardStopMusicSources() (boss death, floor
-- change, restart) and by pauseGameAudio() (item pickups), and nothing else
-- ever turned them back up, so the next boss intro played silently. Call this
-- right before any boss track is started.
local function restoreBossMusicVolumes()
  if bossIntroMusic then bossIntroMusic:setVolume(audioMusicVolume) end
  if bossFightMusic then bossFightMusic:setVolume(audioMusicVolume) end
end

-- This floor's Cultist Deal chance (0-1): live until the boss room's roll, then fixed.
function View.dealChance()
  for _, room in ipairs(rooms or {}) do
    if room.boss and room.dealChance then
      return room.dealChance
    end
  end
  return View.cult:chance(View.owns)
end

function View.rollCultistDeal(bossRoom)
  if not bossRoom.boss then
    return false
  end
  if bossRoom.dealChance == nil then
    if player then View.cult:sync(player) end
    bossRoom.dealChance = View.cult:chance(View.owns)
    bossRoom.dealGranted = love.math.random() < bossRoom.dealChance
  end
  return bossRoom.dealGranted
end

local function unlockBossRoom()
  if not currentRoom then
    return
  end

  currentRoom.cleared = true
  View.onRoomCleared()
  doorsLocked = false

  -- The Cultist Deal can only appear now that the boss is beaten. Rolled once per floor.
  local dealRoom, dealDirection
  if View.rollCultistDeal(currentRoom) then
    dealRoom, dealDirection = Rooms.spawnCultistDeal(rooms, currentRoom)
  end
  if dealRoom and not currentRoom.dealUnlocked then
    seenRooms[dealRoom.id] = true -- puts its cross on the minimap
    renderer:playDoorAppear(currentRoom.id, dealDirection)
  end
  currentRoom.dealUnlocked = true

  if currentRoom.doors then
    for _, door in pairs(currentRoom.doors) do
      door.locked = false
    end
  end

  if currentRoom.boss then
    View.placeBossExit() -- stairs, or the Victory Chest on the final floor
  end

  if currentRoom.boss and not roomRewardSpawned then
    items:spawnFloorReward(world.width / 2, View.bossRewardY())
    roomRewardSpawned = true
  end

  if currentRoom.boss and not currentRoom.debugBoss and not View.onFinalFloor() then
    View.creditFloorWin()
  end
end

local function saveProfile()
  local encodedSuccessfully, encoded = pcall(Json.encode, profile)
  if not encodedSuccessfully then
    print('Profile save failed: ' .. tostring(encoded))
    return false
  end
  local success, writeError = love.filesystem.write(PROFILE_FILE, encoded)
  if not success then
    print('Profile save failed: ' .. tostring(writeError))
    return false
  end
  return true
end

local function loadProfile()
  local contents, readError = love.filesystem.read(PROFILE_FILE)
  if not contents then
    if love.filesystem.getInfo(PROFILE_FILE) then
      print('Profile load failed: ' .. tostring(readError))
    end
    return
  end

  local decoded, savedProfile = pcall(Json.decode, contents)
  if not decoded or type(savedProfile) ~= 'table' then
    print('Profile load failed: ' .. tostring(savedProfile))
    return
  end
  profile.runsStarted = math.max(0, tonumber(savedProfile.runsStarted) or 0)
  profile.bossesDefeated = math.max(0, tonumber(savedProfile.bossesDefeated) or 0)
  profile.itemCounts = {}
  for _, entry in ipairs(type(savedProfile.itemCounts) == 'table' and savedProfile.itemCounts or {}) do
    if type(entry) == 'table' and tonumber(entry.id) and tonumber(entry.count) then
      profile.itemCounts[#profile.itemCounts + 1] = {
        id = tonumber(entry.id),
        count = math.max(0, tonumber(entry.count)),
      }
    end
  end
  View.Progression.restore(profile, savedProfile)
  profile.unlocked_oven_mitts = savedProfile.unlocked_oven_mitts == true
  audioMusicVolume = math.max(0, math.min(1, tonumber(savedProfile.musicVolume) or audioMusicVolume))
  audioSfxVolume = math.max(0, math.min(1, tonumber(savedProfile.sfxVolume) or audioSfxVolume))
  screenShakeEnabled = savedProfile.screenShakeEnabled ~= false
end

-- The Sky floor's angel costumes: same frame layout as each character's own sheet.
-- Matthew falls back to his old angel sprite if the new file is missing.
View.ANGEL_SHEETS = { -- a View field: main.lua is at Lua's local-variable limit
  Matthew = { 'resources/gfx/characters/costumes/matthew_angel.png',
    'resources/gfx/characters/character_001_matthew-angel.png' },
  Stella = { 'resources/gfx/characters/costumes/stella_angel.png' },
}

local function updatePlayerSpriteForFloor()
  local angelPaths = selectedCharacter and View.ANGEL_SHEETS[selectedCharacter.name]
  if not renderer or not angelPaths then
    return
  end

  local standardPath = selectedCharacter.spriteSheetPath or 'resources/gfx/characters/characters_001_matthew.png'
  local activePath = standardPath
  if world and world.floorType == 'sky' then
    for _, path in ipairs(angelPaths) do
      if love.filesystem.getInfo(path) then
        activePath = path
        break
      end
    end
  end

  if love.filesystem.getInfo(activePath) then
    renderer:setCharacter(activePath)
  elseif love.filesystem.getInfo(standardPath) then
    renderer:setCharacter(standardPath)
  end
end

local function setAudioSettings(musicVolume, sfxVolume, shakeEnabled)
  audioMusicVolume = musicVolume
  audioSfxVolume = sfxVolume
  screenShakeEnabled = shakeEnabled
  for source in pairs(audioSfxSources) do
    source:setVolume(audioSfxVolume)
  end
  View.Sfx.setVolume(audioSfxVolume)
  if menuMusic then
    menuMusic:setVolume(audioMusicVolume)
    if menuMusicFade and gameState == 'title' then
      menuMusicFade = nil
    end
  end
  setFloorMusicVolume()
  if bossIntroMusic then bossIntroMusic:setVolume(audioMusicVolume) end
  if bossFightMusic then bossFightMusic:setVolume(audioMusicVolume) end
  if View.bossDefeatLoop then View.bossDefeatLoop:setVolume(audioMusicVolume) end
  for _, track in pairs(View.cultistTracks or {}) do
    if track:isPlaying() then track:setVolume(audioMusicVolume) end
  end
  if basementOscMusic then basementOscMusic:setVolume(audioMusicVolume) end
  if kitchenMusic then kitchenMusic:setVolume(audioMusicVolume) end
  if skyMusic then skyMusic:setVolume(audioMusicVolume) end
  for _, track in pairs(View.floorTrackMusic or {}) do
    if track:isPlaying() then track:setVolume(audioMusicVolume) end
  end
  profile.musicVolume = audioMusicVolume
  profile.sfxVolume = audioSfxVolume
  profile.screenShakeEnabled = screenShakeEnabled
  saveProfile()
end

local function refreshMenuExtras()
  if not mainMenu then
    return
  end
  local discoveredItems = {}
  local favoriteName
  local favoriteCount = 0
  for _, entry in ipairs(profile.itemCounts) do
    local definition = items and items.definitions[entry.id]
    if definition then
      discoveredItems[#discoveredItems + 1] = definition.name
      if entry.count > favoriteCount then
        favoriteName = definition.name
        favoriteCount = entry.count
      end
    end
  end
  table.sort(discoveredItems)
  mainMenu:setExtrasData({
    runsStarted = profile.runsStarted,
    bossesDefeated = profile.bossesDefeated,
    favoriteItem = favoriteName or 'NONE YET',
    discoveredItems = discoveredItems,
  })
end

local function initializeItems()
  items = Items.new()
  View.refreshItemLocks()
  items.luckSource = function() return player and player.stats.luck or 0 end
  items.pickupSound = registerSfxSource(items.pickupSound)
  items.onAcquired = function(definition)
    local entry
    for _, itemCount in ipairs(profile.itemCounts) do
      if itemCount.id == definition.id then
        entry = itemCount
        break
      end
    end
    if entry then
      entry.count = entry.count + 1
    else
      profile.itemCounts[#profile.itemCounts + 1] = { id = definition.id, count = 1 }
    end
    saveProfile()
    refreshMenuExtras()
  end
  refreshMenuExtras()
end

local function finishOpeningCutscene()
  if openingCutscene then
    openingCutscene:pause()
    openingCutscene = nil
  end
  cutsceneFallbackTimer = 0
  gameState = 'title'
end

local function loadOpeningCutscene()
  local path = 'resources/gfx/cutscenes/mainmenucutscene.ogv'
  if love.filesystem.getInfo(path) then
    local loaded, video = pcall(function()
      local cutscene = love.graphics.newVideo(path, { audio = true })
      cutscene:play()
      return cutscene
    end)
    if loaded then
      openingCutscene = video
      gameState = 'opening_cutscene'
      return
    end
    print('Unable to load or play main menu cutscene: ' .. tostring(video))
  end
  openingCutscene = nil
  cutsceneFallbackTimer = 0
  gameState = 'cutscene_fallback'
end

local function createMenuTone(startFrequency, endFrequency, duration)
  local sampleRate = 22050
  local sampleCount = math.floor(sampleRate * duration)
  local soundData = love.sound.newSoundData(sampleCount, sampleRate, 16, 1)

  for sample = 0, sampleCount - 1 do
    local progress = sample / sampleCount
    local frequency = startFrequency + (endFrequency - startFrequency) * progress
    local envelope = (1 - progress) ^ 2
    local value = math.sin(2 * math.pi * frequency * sample / sampleRate) * envelope * 0.28
    soundData:setSample(sample, 1, value)
  end

  return registerSfxSource(love.audio.newSource(soundData, 'static'))
end

local function createBossDefeatTone()
  local sampleRate = 22050
  -- Four rising notes (C5 E5 G5 C6). The old 180 Hz sweep was nearly inaudible on
  -- laptop speakers.
  local notes = { 523.25, 659.25, 783.99, 1046.5 }
  local samplesPerNote = math.floor(sampleRate * 0.2)
  local sampleCount = samplesPerNote * #notes
  local soundData = love.sound.newSoundData(sampleCount, sampleRate, 16, 1)

  for sample = 0, sampleCount - 1 do
    local noteIndex = math.floor(sample / samplesPerNote) + 1
    local progress = (sample % samplesPerNote) / samplesPerNote
    local envelope = (1 - progress) ^ 1.5
    local value = math.sin(2 * math.pi * notes[noteIndex] * sample / sampleRate) * envelope * 0.4
    soundData:setSample(sample, 1, value)
  end

  return registerSfxSource(love.audio.newSource(soundData, 'static'))
end

-- Canvas -> window fit, in PHYSICAL PIXELS.
--
-- The 1120x630 canvas is scaled by the largest factor that fits (16:9 kept, fractions
-- allowed: 1.714x at 1920 x 1080) and centred with floored whole-pixel margins; outer
-- space fills only what is left over when the window is not 16:9.

-- Real drawable size in physical pixels (love.graphics.getDimensions would be
-- logical points on a high-DPI display) and the points-to-pixels factor.
function View.pixelSize()
  return View.realGetPixelDimensions()
end

function View.dpiScale()
  return love.window.getDPIScale and love.window.getDPIScale() or 1
end

-- Returns scale, offsetX, offsetY in physical pixels.
function View.fit()
  local width, height = View.pixelSize()
  local scale = math.min(width / View.CANVAS_WIDTH, height / View.CANVAS_HEIGHT)
  -- Fill as much of the window as 16:9 allows, fractional scales included
  -- (about 1.714x at 1920 x 1080). The canvas keeps 'nearest' filtering.
  local offsetX = math.floor((width - View.CANVAS_WIDTH * scale) / 2)
  local offsetY = math.floor((height - View.CANVAS_HEIGHT * scale) / 2)
  return scale, offsetX, offsetY
end

-- Draws the starfield and the finished canvas straight onto the physical pixel
-- grid: the transform undoes the DPI scale, so 1 drawing unit == 1 screen pixel.
function View.present()
  local raw = require('pixelgrid').raw
  local pixelWidth, pixelHeight = View.pixelSize()
  local scale, offsetX, offsetY = View.fit()
  local dpi = View.dpiScale()

  love.graphics.push()
  love.graphics.origin()
  if dpi ~= 1 then
    raw.scale(1 / dpi, 1 / dpi)
  end
  if gameState == 'run_start' then
    love.graphics.clear(0, 0, 0, 1) -- solid black, no starfield either
  else
    View.drawOuterSpace(pixelWidth, pixelHeight)
  end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.setBlendMode('alpha', 'premultiplied')
  View.canvas:setFilter('nearest', 'nearest')
  raw.draw(View.canvas, offsetX, offsetY, 0, scale, scale)
  love.graphics.setBlendMode('alpha', 'alphamultiply')
  -- Run-start fade: a black cover over the whole window (canvas and outer space).
  local coverAlpha = View.runFadeAlpha()
  if coverAlpha > 0 then
    love.graphics.setColor(0, 0, 0, coverAlpha)
    love.graphics.rectangle('fill', 0, 0, pixelWidth, pixelHeight)

    -- The splash sits on top of the black cover, centred on the canvas, and fades out
    -- with it (same alpha), so both dissolve together into the room and the music.
    -- Drawn here, not in the canvas, so the cover can't hide it during the fade-out.
    local image = View.runStartImage
    if image then
      local imageWidth, imageHeight = image:getDimensions()
      -- Native size, shrunk by a whole-number divisor only if it would not fit.
      local imageScale = require('pixelgrid').snapScale(math.min(
        1, View.CANVAS_WIDTH / imageWidth, View.CANVAS_HEIGHT / imageHeight
      ))
      local centerX = math.floor(offsetX + View.CANVAS_WIDTH * scale / 2)
      local centerY = math.floor(offsetY + View.CANVAS_HEIGHT * scale / 2)
      love.graphics.setColor(1, 1, 1, coverAlpha)
      raw.draw(
        image, centerX, centerY, 0,
        imageScale * scale, imageScale * scale,
        math.floor(imageWidth / 2), math.floor(imageHeight / 2)
      )
    end
    love.graphics.setColor(1, 1, 1, 1)
  end
  -- Hold-R quick restart: the whole window darkens as the key is held.
  if gameState == 'playing' and (View.restartHold or 0) > 0 then
    love.graphics.setColor(0, 0, 0, math.min(1, View.restartHold / View.RESTART_HOLD_SECONDS))
    love.graphics.rectangle('fill', 0, 0, pixelWidth, pixelHeight)
    love.graphics.setColor(1, 1, 1, 1)
  end
  love.graphics.pop()
end

-- Faint, fixed stars for the dark outer-space frame (positions are 0..1 of the
-- window so they stay put when the window changes size).
function View.makeStars()
  local generator = love.math.newRandomGenerator(20261105)
  View.stars = {}
  for index = 1, 160 do
    View.stars[index] = {
      x = generator:random(),
      y = generator:random(),
      size = generator:random() < 0.12 and 2 or 1,
      alpha = 0.15 + generator:random() * 0.45,
    }
  end
end

function View.drawOuterSpace(windowWidth, windowHeight)
  love.graphics.clear(0.012, 0.014, 0.024, 1)
  for _, star in ipairs(View.stars or {}) do
    love.graphics.setColor(0.75, 0.82, 1, star.alpha)
    love.graphics.rectangle(
      'fill', math.floor(star.x * windowWidth), math.floor(star.y * windowHeight), star.size, star.size
    )
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Borderless window covering the whole desktop (NOT exclusive fullscreen).
function View.setBorderlessWindowed()
  local desktopWidth, desktopHeight = love.window.getDesktopDimensions(1)
  local success, message = love.window.setMode(desktopWidth, desktopHeight, {
    fullscreen = false,
    borderless = true,
    resizable = false,
    display = 1,
    vsync = 1,
    highdpi = true,
  })
  if not success then
    print('Unable to enter borderless window: ' .. tostring(message))
    return
  end
  View.isBorderless = true
end

function View.setNormalWindow()
  local width, height = View.initialWindowSize()
  local success, message = love.window.setMode(width, height, {
    fullscreen = false,
    borderless = false,
    resizable = true,
    display = 1,
    vsync = 1,
    minwidth = 672,
    minheight = 378,
    highdpi = true,
  })
  if not success then
    print('Unable to enter windowed mode: ' .. tostring(message))
    return
  end
  View.isBorderless = false
  -- Fill the screen but keep the frame, title bar and window buttons. (Needs a
  -- resizable window, which the flags above guarantee.)
  if love.window.maximize then
    love.window.maximize()
  end
end

-- F / F11: borderless desktop window <-> normal window.
function View.toggleFullscreen()
  if View.isBorderless then
    View.setNormalWindow()
  else
    View.setBorderlessWindowed()
  end
end

-- Window position (points, as LÖVE reports the mouse) -> canvas pixels.
function View.toCanvas(x, y)
  local scale, offsetX, offsetY = View.fit()
  local dpi = View.dpiScale()
  return (x * dpi - offsetX) / scale, (y * dpi - offsetY) / scale
end

-- A 16:9 window about as big as fits the desktop, returned in window units (points).
function View.initialWindowSize()
  local desktopWidth, desktopHeight = love.window.getDesktopDimensions()
  local dpi = View.dpiScale()
  local scale = math.min(
    (desktopWidth * dpi - 80) / View.CANVAS_WIDTH,
    (desktopHeight * dpi - 120) / View.CANVAS_HEIGHT
  )
  return math.floor(View.CANVAS_WIDTH * scale / dpi), math.floor(View.CANVAS_HEIGHT * scale / dpi)
end

-- Game code only ever sees canvas coordinates: size and mouse queries are
-- redirected so the HUD, menus and aiming never care about the real window size.
function View.install()
  local graphics, mouse = love.graphics, love.mouse
  View.realGetDimensions, View.realGetPosition = graphics.getDimensions, mouse.getPosition
  View.realGetPixelDimensions = graphics.getPixelDimensions
  graphics.getWidth = function() return View.CANVAS_WIDTH end
  graphics.getHeight = function() return View.CANVAS_HEIGHT end
  graphics.getDimensions = function() return View.CANVAS_WIDTH, View.CANVAS_HEIGHT end
  mouse.getPosition = function() return View.toCanvas(View.realGetPosition()) end
end

-- Frozen single-screen camera: the room always fits the canvas, so it never moves.
local function updateCameraSize()
  local camera = world.camera
  camera.x, camera.y = 0, 0
  camera.width, camera.height = View.CANVAS_WIDTH, View.CANVAS_HEIGHT
end

local function resetPlayer()
  player = Player.new({
    startX = world.width / 2,
    startY = world.height / 2,
    width = 64,
    height = 64,
    speed = Player.BASE_SPEED,
    currentFloorType = world.floorType,
    onShootSweat = function(directionX, directionY)
      -- Fire Extinguisher: the foam stream (firefoam.lua) replaces sweat completely.
      if View.owns(View.ITEM.FIRE_EXTINGUISHER) then
        return
      end
      if selectedCharacter and (selectedCharacter.name == 'Matthew' or selectedCharacter.name == 'Stella') then
        local fireShots = player:hasEvolution('burnt_chilli') or View.owns(View.ITEM.SPICY_CHIP)
        local function spawnSweat(x, y, dirX, dirY, sticky)
          local shot = SweatProjectile.new(x, y, dirX, dirY, player.velocityX, player.velocityY)
          if shot then
            shot.maxRange = player:getRange()
            shot.fire = fireShots -- fire-themed art, see renderer.lua
            shot.homing = View.owns(View.ITEM.UNLIT_CANDLE) or nil -- purple, curves
            shot.sticky = sticky or nil -- Caramel Apple art, slows on hit
            shot.blood = View.cult.rage or nil -- Cultist Oath's Floor Rage
            local hasCyborg = View.owns(View.ITEM.CYBORG)
            local retaliation = hasCyborg and player.cyborgRetaliationReady
            if hasCyborg and (retaliation or math.random() < 0.06) then
              shot.metal, shot.pierce = true, true
              shot.damageMultiplier = (shot.damageMultiplier or 1) * 2.5
              if retaliation then
                player.cyborgRetaliationReady = false
              end
              local metalSound = extraSfx.metalSweat
              if metalSound then
                metalSound:stop()
                metalSound:setPitch(love.math.random(95, 105) / 100)
                metalSound:play()
              end
            end
            -- Kitchen Knife: thrown as the knife sprite, normal hit damage plus bleed
            shot.knife = (View.owns(View.ITEM.KITCHEN_KNIFE)
              and math.random() < View.KNIFE_CHANCE) or nil
            if View.owns(View.ITEM.SCYTHE) then -- spinning, piercing (sweat_projectile.lua)
              shot.scythe, shot.pierce = true, true
              shot.spin, shot.spinRate = 0, 14
            end
            View.assignSweatTier(shot)
            if shot.sticky or shot.knife or shot.metal then -- called on every hit, piercing or not
              local onHit = shot.onHit
              shot.onHit = function(target)
                if onHit then onHit(target) end
                if shot.sticky then View.fx:applySlow(target) end
                if shot.knife then View.fx:applyBleed(target) end
                if shot.metal then
                  local speed = math.sqrt(shot.vx * shot.vx + shot.vy * shot.vy)
                  if speed > 0 then
                    View.fx:launch(target, shot.vx / speed, shot.vy / speed, 680, 0.25)
                  end
                end
              end
            end
            shot.aimX, shot.aimY = dirX, dirY -- fire shots burn paintings they head into
            sweatProjectiles[#sweatProjectiles + 1] = shot
          end
          return shot
        end
        local sticky = View.owns(View.ITEM.CARAMEL_APPLE) and math.random() < 0.25
        if player:hasEvolution('playdough_shotgun') then
          View.fireShotgun(spawnSweat, directionX, directionY, sticky)
        else
          spawnSweat(player.x, player.y, directionX, directionY, sticky)
        end
        View.fx:onPlayerShot(directionX, directionY, spawnSweat)
        if View.owns(View.ITEM.CAN_OF_BEANS)
            and math.random() < 0.08 + 0.02 * math.max(0, (world.floorIndex or 1) - 1) then
          View.fx:spawnFart(player.x, player.y, View.fxContext())
        end
        local roll = math.random()
        local sound = roll < 0.6 and 'sweat_shoot_2'
          or roll < 0.8 and 'sweat_shoot'
          or 'sweat_shoot_3'
        View.Sfx.play(sound, 0.94, 1.06)
      end
    end,
  })
  -- Character damage bonus (Stella +1.5). Read lazily, so it also holds after Continue.
  local baseGetDamage = player.getDamage
  player.getDamage = function(self, ...)
    local characterDamageBonus = selectedCharacter and selectedCharacter.damageBonus or 0
    if self.hasVitaminGummies then
      characterDamageBonus = characterDamageBonus * 1.35
    end
    return baseGetDamage(self, ...) + characterDamageBonus
  end
  View.cult:attach(player, View.owns)
  -- Monocle / Playdough Shield blocks, and the Shield's reflect window after a real hit.
  -- Wrapped after the Cultist Oath, so a blocked hit never starts a Floor Rage.
  local guardedTakeDamage = player.takeDamage
  player.takeDamage = function(self, amount, damageClass, ...)
    if self.damageInvulnerabilityTimer <= 0 and self.stats.health > 0 then
      local blocked, reflect = View.rollBlock()
      if blocked then
        self.damageInvulnerabilityDuration = 1
        self.damageInvulnerabilityTimer = 1
        if reflect then
          View.reflectHit(amount, damageClass)
        end
        View.bonusPopups[#View.bonusPopups + 1] = {
          text = reflect and 'REFLECTED' or 'BLOCKED', x = self.x, y = self.y - 40, life = 0.9,
        }
        return false
      end
    end
    local hurt = guardedTakeDamage(self, amount, damageClass, ...)
    -- Played here, after the hit (and any Cultist Oath clamp) is applied, so a
    -- lethal hit makes no hurt sound: death has its own.
    if hurt and self.stats.health > 0 and matthewHurtSounds and #matthewHurtSounds > 0 then
      local hurtSound = matthewHurtSounds[math.random(#matthewHurtSounds)]
      hurtSound:stop()
      hurtSound:setPitch(love.math.random(90, 110) / 100)
      hurtSound:setVolume(audioSfxVolume * (0.90 + math.random() * 0.20))
      hurtSound:play()
    end
    if hurt and View.owns(View.ITEM.PLAYDOUGH_SHIELD) then
      View.fx:startShield()
    end
    return hurt
  end
  player.onDamaged = function()
    if View.owns(View.ITEM.CYBORG) then
      player.cyborgRetaliationReady = true
    end
    triggerScreenShake(math.random(4, 6))
    if snowmanArmedTimer and snowmanArmedTimer > 0 then
      snowmanArmedTimer = 0
      snowmanFamiliarTimer = 5
      snowmanShotTimer = 0
    end
  end
end

local function resetPlayerRunState()
  world.floorIndex = 1
  world.floorType = floorTypeForIndex(world.floorIndex)
  world.roomType = world.floorType
  world.camera.x = 0
  world.camera.y = 0
  runSeed = nil
  autosaveTimer = 0

  View.cult = View.Cultist.new()
  resetPlayer()
  View.fx:clear()
  View.secrets:clearEffects()
  View.shopBuys, View.roomsClearedForCream = 0, 0
  sweatProjectiles = {}
  sweatSplashes = {}
  initializeItems()
  View.remote:reset()
  View.runStart = nil
  fireFoam = FireFoam.new()
  rooms = {}
  roomIndex = 1
  currentRoom = nil
  enemies = {}
  clump = nil
  lilSnake = nil
  bacteria = nil
  geometric = nil
  stuffing = nil
  peeler = nil
  View.sogface = nil
  View.big_boned = nil
  View.dummy = nil
  View.runBosses = nil
  acidProjectiles = {}
  activeFireZones = {}
  snowmanArmedTimer = 0
  snowmanFamiliarTimer = 0
  snowmanShotTimer = 0
  exploredRooms = {}
  seenRooms = {}
  ladder = nil
  View.victoryExit = nil
  View.victoryScreen = nil
  View.runStats = { time = 0, bosses = 0 }
  View.runUnlocks = View.Progression.newUnlocks()
  bossDeathParticles = {}
  doorsLocked = true
  roomRewardSpawned = false
  bossDefeated = false
  View.bossDefeatMusicActive = false
  if View.bossDefeatLoop then
    View.bossDefeatLoop:stop()
    View.bossDefeatLoop:setVolume(0)
  end
  bossIntroTimer = 0
  bossIntroType = nil
  floorTransitionTimer = nil
  floorTransitionTargetIndex = nil
  floorTransitionFloorName = nil
  floorTransitionLoaded = nil
  screenShakeTime = 0
  screenShakeStrength = 0
  isPickingUpItem = false
  pickupTimer = 0
  pickupNotification = nil
  if player then player:endPickup() end
  pickupNotificationElapsed = 0
  waitingForPickupSound = false
  shopOffers = nil
  cultistOffer = nil
  cultistChoiceActive = false
end

local function clearSavedRun()
  if not love.filesystem.getInfo(SAVE_FILE) then
    mainMenu.hasSave = false
    return true
  end

  local removed, removeError = love.filesystem.remove(SAVE_FILE)
  if not removed then
    return false, 'Unable to clear the previous run save: ' .. tostring(removeError)
  end
  mainMenu.hasSave = false
  return true
end

-- True when this floor's boss ends the run: the Attic, then the Roof once it is
-- unlocked, then the Sky.
function View.onFinalFloor()
  return world.floorIndex >= View.Progression.finalFloor(profile)
end

function View.clearBossObstacleZones(room)
  if not room or not room.boss or not room.layout then
    return
  end
  local ladderX, ladderY = Rooms.bossLadderPosition(
    room, world.width, world.height, world.wall)
  Rooms.clearBossObstacleZones(
    room.layout, ladderX, ladderY, world.width / 2, View.bossRewardY())
  if room == currentRoom then
    world.solidObstacles = Rooms.solidRects(room.layout)
    world.floorHoles = room.layout.floorHoles or {}
  end
end

-- The way out of a beaten boss room: stairs up, or the Victory Chest on the final floor.
function View.placeBossExit()
  View.clearBossObstacleZones(currentRoom)
  local exitX, exitY = Rooms.bossLadderPosition(
    currentRoom, world.width, world.height, world.wall)
  if View.onFinalFloor() then
    ladder = nil
    View.victoryExit = View.victoryExit
      or View.Victory.newExit(exitX, exitY)
    View.victoryExit.x, View.victoryExit.y = exitX, exitY
  else
    ladder = { x = exitX, y = exitY }
  end
end

function View.bossRewardY()
  return world.height / 2 + 55
end

local function itemTotal()
  local total = 0
  for _, count in pairs(items.inventory) do
    total = total + count
  end
  return total
end

View.UNLOCK_BANNER_TIME = 5

-- Beating the Attic as Matthew unlocks Mom's Oven Mitts, permanently. Saves at once and
-- shows the banner the first time only. Returns true when it has just been unlocked.
function View.unlockOvenMitts()
  if profile.unlocked_oven_mitts or not selectedCharacter or selectedCharacter.name ~= 'Matthew' then
    return false
  end
  profile.unlocked_oven_mitts = true
  View.refreshItemLocks()
  saveProfile()
  local definition = items.definitions[View.ITEM.OVEN_MITTS]
  View.unlockBanner = {
    time = 0, duration = View.UNLOCK_BANNER_TIME, heading = 'NEW ITEM UNLOCKED',
    name = definition and definition.name or "Mom's Oven Mitts",
    note = 'It can now appear in your runs.',
    image = definition and definition.image,
  }
  return true
end

function View.updateUnlockBanner(dt)
  local banner = View.unlockBanner
  if banner and (gameState == 'playing' or gameState == 'victory') then
    banner.time = banner.time + dt
    if banner.time >= banner.duration then
      View.unlockBanner = nil
    end
  end
end

-- Counts an Attic / Roof / Sky win and applies everything it unlocks.
local function recordWin(finished)
  local awarded = View.Progression.recordWin(profile, {
    floorIndex = world.floorIndex,
    characterName = selectedCharacter and selectedCharacter.name,
    itemCount = itemTotal(),
    finished = finished,
  }, View.runUnlocks)
  View.Progression.applyCharacters(profile, View.achievements, characters)
  if world.floorIndex == View.Progression.ATTIC then
    View.unlockOvenMitts() -- normally already done when Dummy died
  end
  View.refreshItemLocks()
  return awarded, saveProfile()
end

-- A boss that has stairs above it (the Attic once the Roof is open, the Roof once
-- the Sky is) still counts as a win, once, so the later Attic goals stay reachable.
function View.creditFloorWin()
  if currentRoom.winCredited or (world.floorIndex ~= View.Progression.ATTIC
      and world.floorIndex ~= View.Progression.ROOF) then
    return
  end
  currentRoom.winCredited = true
  local awarded = recordWin(false)
  saveRun() -- so reloading can't count the same boss twice
  for _, id in ipairs(awarded) do
    local entry = View.achievements[id]
    if entry then
      items.statNotifications[#items.statNotifications + 1] = {
        x = player.x, y = player.y - 64, text = entry.text,
        positive = true, timer = 1.1, delay = 0,
      }
    end
  end
end

local function victorySummary()
  local seconds = math.floor(View.runStats.time)
  local collected = {}
  for _, definition in ipairs(items:getInventoryItems()) do
    collected[#collected + 1] = { image = definition.image }
  end
  return {
    character = selectedCharacter and selectedCharacter.name or 'Matthew',
    time = string.format('%d:%02d', math.floor(seconds / 60), seconds % 60),
    winStreak = profile.winStreak or 0,
    items = collected,
  }
end

-- Matthew touched the Victory Chest.
function View.completeRun()
  if not (View.debugRun or currentRoom and currentRoom.debugBoss) then
    View.Progression.recordRunWin(profile) -- saved by recordWin() below
  end
  local summary = victorySummary() -- taken before anything is cleared
  local _, profileSaved = recordWin(true)
  summary.unlocks = View.Progression.describe(
    View.runUnlocks, View.achievements, items.definitions, characters)

  hardStopMusicSources()
  bossIntroMusic:stop()
  bossFightMusic:stop()
  stopBasementMusic(false)
  stopKitchenMusic(false)
  stopSkyMusic(false)
  View.stopFloorTrackMusic(false)
  if backgroundMusic then
    backgroundMusic:stop()
  end

  local cleared, clearError = clearSavedRun()
  if not cleared then
    summary.warning = clearError
  elseif not profileSaved then
    summary.warning = 'Your progress could not be saved.'
  end
  -- No run is left: with no current room, nothing can write a run save again.
  currentRoom = nil
  rooms = {}
  View.victoryExit = nil
  View.flames:clear()
  View.fx:clear()
  View.playPickupSound()
  View.victoryScreen = View.Victory.new(summary)
  gameState = 'victory'
end

-- Opening Character Select leaves the saved run alone, so Esc keeps CONTINUE RUN.
-- startGame() is what clears it, once a new run really launches.
local function beginNewRunSelection()
  mainMenu.message = nil
  mainMenu:setScreen('character_select')
  gameState = 'character_select'
  return true
end

function View.leaveVictory(action)
  if action ~= 'new_run' and action ~= 'main_menu' then
    return
  end
  View.victoryScreen = nil
  mainMenu:resetNavigation('main')
  mainMenu.selection = 1
  mainMenu.cursorY = 0
  mainMenu.message = nil
  gameState = 'title'
  if action == 'new_run' then
    beginNewRunSelection()
  end
end

local function restartRunAfterDeath()
  runSeed = love.math.random(1, 9999999)
  if not runSeed or type(runSeed) ~= 'number' then
    runSeed = math.floor((love.timer.getTime() or 0) * 10000)
  end

  local cleared, clearError = clearSavedRun() -- the dead run's save goes now
  if not cleared then
    print(clearError)
    return false
  end

  hardStopMusicSources()
  bossIntroMusic:stop()
  bossFightMusic:stop()
  stopBasementMusic(false)
  stopKitchenMusic(false)
  stopSkyMusic(false)
  View.stopFloorTrackMusic(false)
  if backgroundMusic then
    backgroundMusic:stop()
    backgroundMusic:setVolume(0)
  end
  resetPlayerRunState()
  if selectedCharacter and selectedCharacter.spriteSheetPath then
    renderer:setCharacter(selectedCharacter.spriteSheetPath)
  end
  updatePlayerSpriteForFloor()
  local loaded, loadError = loadFloor(1)
  if not loaded then
    print('Unable to restart run after death: ' .. tostring(loadError))
    return false
  end
  gameState = 'playing'
  return true
end

-- ---------------------------------------------------------------------------
-- Death: every death path ends in gameState 'game_over'. death_loop.ogg starts at
-- once and loops until R restarts the run; meanwhile the room darkens, death_paper
-- slides in from the top and the prompt from the bottom. View.death = { elapsed }
-- while dead, nil otherwise.
View.DEATH_FADE_SECONDS = 0.8    -- room darkens to DEATH_DARKNESS over this long
View.DEATH_DARKNESS = 0.78
View.DEATH_PAPER_SLIDE = { delay = 0.15, duration = 0.65 }
View.DEATH_TEXT_SLIDE = { delay = 0.6, duration = 0.55 }
View.DEATH_PROMPT = 'Press R to restart your run'

function View.beginDeath()
  -- The run is over: count the loss and drop its save, so it can't be continued.
  if not (View.debugRun or currentRoom and currentRoom.debugBoss) then
    View.Progression.recordDeath(profile)
    saveProfile()
    local cleared, clearError = clearSavedRun()
    if not cleared then
      print(clearError)
    end
  end
  View.death = { elapsed = 0 }
  player.deathTime = 0
  hardStopMusicSources() -- stops everything, death music included
  for _, hurtSound in ipairs(matthewHurtSounds or {}) do
    hurtSound:stop() -- one may still be playing from an earlier hit
  end

  local sound = extraSfx.deathSound
  if selectedCharacter and selectedCharacter.name == 'Matthew' then
    sound = extraSfx.matthewDeathSound or sound
  end
  if sound then
    sound:stop()
    sound:play()
  end
  if View.deathMusic then
    View.deathMusic:setLooping(true)
    View.deathMusic:setVolume(audioMusicVolume)
    View.deathMusic:play()
  end
end

function View.updateDeath(dt)
  if gameState ~= 'game_over' then
    View.death = nil
    return
  end
  if not View.death then
    View.beginDeath()
    return
  end
  View.death.elapsed = View.death.elapsed + dt
  player.deathTime = View.death.elapsed
end

-- R on the death screen. restartRunAfterDeath() stops the death music.
function View.restartFromDeath()
  if gameState ~= 'game_over' or not View.death then
    return false
  end
  if restartRunAfterDeath() then
    View.death = nil
    View.restartNeedsRelease = true
    return true
  end
  return false
end

function View.easeOutCubic(t)
  t = math.max(0, math.min(1, t))
  return 1 - (1 - t) ^ 3
end

-- Draws on the game canvas, over the room and HUD. 0..1 progress of a slide.
function View.slideProgress(slide, elapsed)
  return View.easeOutCubic((elapsed - slide.delay) / slide.duration)
end

function View.drawDeathOverlay()
  local death = View.death
  if gameState ~= 'game_over' or not death then
    return
  end
  if View.deathAssets == nil then
    View.deathAssets = { paper = false, font = false }
    local paperPath = 'resources/gfx/ui/death_paper.png'
    if love.filesystem.getInfo(paperPath) then
      View.deathAssets.paper = love.graphics.newImage(paperPath)
      View.deathAssets.paper:setFilter('nearest', 'nearest')
    else
      print('Missing image: ' .. paperPath)
    end
    local fontPath = 'resources/font/smallfont.ttf'
    if love.filesystem.getInfo(fontPath) then
      local ok, font = pcall(love.graphics.newFont, fontPath, 16)
      if ok then
        font:setFilter('nearest', 'nearest')
        View.deathAssets.font = font
      end
    else
      print('Missing font: ' .. fontPath)
    end
  end
  local assets = View.deathAssets
  local width, height = View.CANVAS_WIDTH, View.CANVAS_HEIGHT
  local elapsed = death.elapsed

  local darkness = View.DEATH_DARKNESS * math.min(1, elapsed / View.DEATH_FADE_SECONDS)
  love.graphics.setColor(0.04, 0.01, 0.02, darkness)
  love.graphics.rectangle('fill', 0, 0, width, height)

  love.graphics.setColor(1, 1, 1, 1)
  local paperBottom = height * 0.5
  if assets.paper then
    local imageWidth, imageHeight = assets.paper:getDimensions() -- 96 x 128
    local scale = math.max(1, math.floor(height * 0.6 / imageHeight)) -- whole numbers only
    local restY = math.floor((height - imageHeight * scale) / 2 - height * 0.05)
    local startY = -imageHeight * scale
    local y = math.floor(startY + (restY - startY) * View.slideProgress(View.DEATH_PAPER_SLIDE, elapsed))
    love.graphics.draw(assets.paper, math.floor((width - imageWidth * scale) / 2), y,
      0, scale, scale)
    paperBottom = restY + imageHeight * scale
  end

  local font = assets.font or (renderer and renderer.smallFont)
  if font then
    love.graphics.setFont(font)
    local restY = math.min(height - font:getHeight() - 24, paperBottom + 24)
    local startY = height + font:getHeight()
    local y = math.floor(startY + (restY - startY) * View.slideProgress(View.DEATH_TEXT_SLIDE, elapsed))
    love.graphics.setColor(0.96, 0.89, 0.82, 1)
    love.graphics.printf(View.DEATH_PROMPT, 0, y, width, 'center')
  end
  love.graphics.setColor(1, 1, 1, 1)
end

local function initializeProfileAndItems()
  loadProfile()
  View.achievements = View.Progression.load(love.filesystem)
  View.Progression.applyCharacters(profile, View.achievements, characters)
  initializeItems()
end

local function initializeAudio()
  matthewHurtSounds = {
    registerSfxSource(love.audio.newSource('resources/sfx/matthew_hurt_1.wav', 'static')),
    registerSfxSource(love.audio.newSource('resources/sfx/matthew_hurt_2.wav', 'static')),
    registerSfxSource(love.audio.newSource('resources/sfx/matthew_hurt_3.wav', 'static')),
  }
  -- Optional sfx: a missing file just means no sound instead of a crash.
  local function loadOptionalSfx(path)
    if not love.filesystem.getInfo(path) then
      print('Missing sound effect: ' .. path)
      return nil
    end
    local ok, source = pcall(love.audio.newSource, path, 'static')
    if not ok then
      print('Could not load ' .. path .. ': ' .. tostring(source))
      return nil
    end
    return registerSfxSource(source)
  end
  Breathless.setSfxRegistrar(registerSfxSource)
  extraSfx.deathSound = loadOptionalSfx('resources/sfx/death_sound.wav')
  extraSfx.matthewDeathSound = loadOptionalSfx('resources/sfx/matthew_death.wav')
  View.deathMusic = View.loadMusicStream({ 'resources/music/death_loop.ogg' }) -- loops (setLooping)
  if not View.deathMusic then
    print('Missing death music: resources/music/death_loop.ogg')
  end
  extraSfx.startRun = loadOptionalSfx('resources/sfx/run_start.wav')
  extraSfx.metalSweat = loadOptionalSfx('resources/sfx/metal_sweat.wav')
  extraSfx.doorOpen = loadOptionalSfx('resources/sfx/door_open.wav') -- screwdriver doors
  extraSfx.cultistOpen = loadOptionalSfx('resources/sfx/cultist_open.wav') -- first Deal entry per floor
  -- Living Room track (renamed from background_music.ogg). It is also the fallback
  -- for any floor whose own track is missing, so the old names stay as last resorts.
  backgroundMusic = View.loadMusicStream({
    'resources/music/living_room.ogg',
    'resources/music/background_music.ogg',
    'resources/music/backgroundmusic.ogg',
  })
  assert(backgroundMusic, 'No Living Room / fallback music found in resources/music/')
  backgroundMusic:setLooping(true)
  setFloorMusicVolume()
  backgroundMusic:play()
  backgroundMusic:pause()
  menuMusic = love.audio.newSource('resources/music/main_menu.ogg', 'stream')
  menuMusic:setLooping(true)
  menuMusic:setVolume(0)
  menuMusic:stop()
  menuMusicActive = false
  -- Floors with their own looping track. A missing file leaves the source nil and the
  -- floor plays the Living Room track instead (the start/stop code checks for nil).
  basementOscMusic = View.loadMusicStream({ 'resources/music/basement.ogg' })
  kitchenMusic = View.loadMusicStream({ 'resources/music/kitchen.ogg' })
  skyMusic = View.loadMusicStream({ 'resources/music/the_sky.ogg' })
  bossIntroMusic = love.audio.newSource('resources/sfx/meet_boss.wav', 'stream')
  bossIntroMusic:setLooping(false)
  bossIntroMusic:setVolume(audioMusicVolume)
  bossFightMusic = love.audio.newSource('resources/music/basic_boss_fight.ogg', 'stream')
  bossFightMusic:setLooping(true)
  bossFightMusic:setVolume(audioMusicVolume)
  View.bossDefeatLoop = View.Music.loadOptionalLoop(
    'resources/music/boss_defeat_loop.ogg')
  -- Cultist Deal room music: not looping, so updateCultistMusic can chain them and
  -- occasionally swap in the alt version. Missing files just mean no music.
  View.cultistTracks = {}
  for key, path in pairs({
    main = 'resources/music/cultist_deal.ogg',
    alt = 'resources/music/cultist_deal_alt.ogg',
  }) do
    if love.filesystem.getInfo(path) then
      local ok, source = pcall(love.audio.newSource, path, 'stream')
      if ok then
        source:setLooping(false)
        source:setVolume(audioMusicVolume)
        View.cultistTracks[key] = source
      else
        print('Could not load ' .. path .. ': ' .. tostring(source))
      end
    else
      print('Missing music: ' .. path)
    end
  end
  bossDefeatSound = nil
  local bossDefeatPaths = {
    'resources/sfx/boss_defeat.wav',
  }
  for _, bossDefeatPath in ipairs(bossDefeatPaths) do
    if love.filesystem.getInfo(bossDefeatPath) then
      local loaded, source = pcall(love.audio.newSource, bossDefeatPath, 'static')
      if loaded then
        bossDefeatSound = registerSfxSource(source)
        print('Boss defeat sound loaded: ' .. bossDefeatPath)
        break
      end
      print('Boss defeat sound failed to load (' .. bossDefeatPath .. '): ' .. tostring(source))
    end
  end
  if not bossDefeatSound then
    print('boss defeat sound not found or unreadable; using the built-in chime instead.')
    bossDefeatSound = createBossDefeatTone()
  end
  -- Boss sound effects are loaded by their own modules at require time; register them
  -- so the SFX volume setting reaches them.
  for _, bossSource in ipairs(require('sogface').getSfxSources()) do
    registerSfxSource(bossSource)
  end
  for _, bossSource in ipairs(Viper.getSfxSources()) do
    registerSfxSource(bossSource)
  end
  extraSfx.bonusPickup = createMenuTone(660, 990, 0.14)
  View.Sfx.load(registerSfxSource)
  View.Sfx.setVolume(audioSfxVolume)

  -- Looping 'stream' tracks for floors with their own song. A missing file falls back
  -- to the shared background track.
  View.floorTrackMusic = {}
  local floorTrackPaths = {
    bedroom = { 'resources/music/bedroom.ogg', 'resources/music/bedroom/bedroom.ogg' },
    attic = { 'resources/music/attic.ogg', 'resources/music/theattic/attic.ogg' },
    roof = { 'resources/music/the_roof.ogg' },
  }
  for floorType, candidates in pairs(floorTrackPaths) do
    local track = View.loadMusicStream(candidates)
    if track then
      View.floorTrackMusic[floorType] = track
    else
      print('Floor music missing for ' .. floorType .. ': ' .. candidates[1])
    end
  end
  local floorTransitionPaths = {
    'resources/sfx/floor_transition.wav',
    'resources/sfx/floor_transition.wav',
  }
  for _, floorTransitionPath in ipairs(floorTransitionPaths) do
    if love.filesystem.getInfo(floorTransitionPath) then
      floorTransitionSound = love.audio.newSource(floorTransitionPath, 'static')
      registerSfxSource(floorTransitionSound)
      break
    end
  end
end

local function initializeMenu()
  cultistCardImages = {
    health = love.graphics.newImage('resources/gfx/ui/cultistcard/cultistcard_001_health.png'),
    speed = love.graphics.newImage('resources/gfx/ui/cultistcard/cultistcard_002_speed.png'),
  }
  if love.filesystem.getInfo('resources/gfx/ui/cultistcard/cultistcard_003_randomitem.png') then
    cultistCardImages.item = love.graphics.newImage(
      'resources/gfx/ui/cultistcard/cultistcard_003_randomitem.png')
  end
  for _, image in pairs(cultistCardImages) do
    image:setFilter('nearest', 'nearest')
  end
  Atlas:load()
  Fly.load()
  AggressiveFly.load()
  View.Attic.load()
  Breathless.load()
  Aimless.load()
  Linked.load()
  ladderImage = love.graphics.newImage('resources/gfx/grid/boss_ladder.png')
  ladderImage:setFilter('nearest', 'nearest')
  renderer = Renderer.new(Atlas)
  renderer.cultistDealChance = View.dealChance -- HUD stat
  renderer.debugKeysEnabled = DEBUG_KEYS
  menuSwitchSound = createMenuTone(1050, 760, 0.065)
  menuSelectSound = createMenuTone(620, 980, 0.11)
  menuCancelSound = createMenuTone(440, 190, 0.14)
  mainMenu = MainMenu.new(renderer, menuSwitchSound, menuSelectSound, menuCancelSound)
  mainMenu.musicVolume = audioMusicVolume
  mainMenu.sfxVolume = audioSfxVolume
  mainMenu.screenShakeEnabled = screenShakeEnabled
  mainMenu.onSettingsChanged = setAudioSettings
  mainMenu.hasSave = love.filesystem.getInfo(SAVE_FILE) ~= nil
  refreshMenuExtras()
end

function love.load()
  -- Dynamic seeding: LuaJIT's math.random is NOT auto-seeded by LOVE, so without this every
  -- launch replays the same sequence (and therefore the same floors). Mix time + clock.
  local launchSeed = os.time() + math.floor((love.timer.getTime() % 1) * 1000000)
  math.randomseed(launchSeed)
  love.math.setRandomSeed(launchSeed)
  for _ = 1, 8 do math.random() end -- discard the weakly mixed first values
  -- Pixel art stays razor sharp: this must run before ANY image/canvas/font is
  -- created. The window starts borderless (conf.lua) and is sized to the desktop
  -- here, before any resource exists, since setMode can recreate the GL context.
  love.graphics.setDefaultFilter('nearest', 'nearest')
  View.setNormalWindow() -- bordered, resizable, maximized (see conf.lua)
  require('pixelgrid').install() -- whole-pixel positions + whole-number scales for all drawing
  View.install()
  View.makeStars()
  -- dpiscale = 1: exactly 1120x630 pixels whatever the monitor's DPI scale.
  View.canvas = love.graphics.newCanvas(View.CANVAS_WIDTH, View.CANVAS_HEIGHT, { dpiscale = 1 })
  View.canvas:setFilter('nearest', 'nearest')
  -- Pictures of the room being left and the room being entered, for the slide.
  View.sceneOld = love.graphics.newCanvas(View.CANVAS_WIDTH, View.CANVAS_HEIGHT, { dpiscale = 1 })
  View.sceneNew = love.graphics.newCanvas(View.CANVAS_WIDTH, View.CANVAS_HEIGHT, { dpiscale = 1 })
  View.sceneOld:setFilter('nearest', 'nearest')
  View.sceneNew:setFilter('nearest', 'nearest')
  love.window.setTitle('Heat Dweller')
  loadTileAssets()
  -- Splash shown over the black screen while startrun.wav plays (optional art).
  local runStartImagePath = 'resources/gfx/ui/mainmenu/run_load_image.png'
  View.runStartImage = nil
  if love.filesystem.getInfo(runStartImagePath) then
    View.runStartImage = love.graphics.newImage(runStartImagePath)
    View.runStartImage:setFilter('nearest', 'nearest')
  else
    print('Missing run start image: ' .. runStartImagePath)
  end
  initializeProfileAndItems()

  world = {
    width = View.ROOM_WIDTH,
    height = View.ROOM_HEIGHT,
    tileSize = View.TILE_SIZE,
    wall = View.WALL_THICKNESS,
    roomType = 'basement',
    floorType = 'basement',
    floorIndex = 1,
    camera = { x = 0, y = 0, width = View.CANVAS_WIDTH, height = View.CANVAS_HEIGHT },
  }
  deathScreenImage = nil
  local deathScreenCandidates = {
    'resources/gfx/ui/death_screen.png',
    'resources/gfx/ui/death_screen.png',
  }
  for _, deathScreenPath in ipairs(deathScreenCandidates) do
    if love.filesystem.getInfo(deathScreenPath) then
      deathScreenImage = love.graphics.newImage(deathScreenPath)
      deathScreenImage:setFilter('nearest', 'nearest')
      break
    end
  end
  input = Input.new()
  initializeAudio()
  resetPlayer()
  enemies = {}
  gameState = 'cutscene_fallback'
  characterIndex = 1
  selectedCharacter = characters[characterIndex]
  for _, character in ipairs(characters) do
    character.image = love.graphics.newImage(character.imagePath)
    character.image:setFilter('nearest', 'nearest')
  end
  waitingForPickupSound = false
  roomRewardSpawned = false
  roomIndex = 1
  currentRoom = nil
  rooms = {}
  exploredRooms = {}
  seenRooms = {}
  ladder = nil
  bossDeathParticles = {}
  doorsLocked = true
  clump = nil
  lilSnake = nil
  bacteria = nil
  geometric = nil
  stuffing = nil
  peeler = nil
  View.sogface = nil
  View.big_boned = nil
  View.dummy = nil
  acidProjectiles = {}
  screenShakeTime = 0
  screenShakeStrength = 0
  bossIntroTimer = 0
  bossIntroType = nil
  bossDefeated = false
  isPickingUpItem = false
  pickupTimer = 0
  pickupNotification = nil
  if player then player:endPickup() end
  pickupNotificationElapsed = 0

  initializeMenu()
  updateCameraSize()
  player:update(0, input, world)
  loadOpeningCutscene()
end

local function copySaveData(value, omitRuntimeReferences)
  if type(value) ~= 'table' then
    return value
  end

  local copy = {}
  for key, entry in pairs(value) do
    local skip = omitRuntimeReferences and
      (key == 'image' or key == 'definition' or key == 'shopOffers' or key == 'cultistOffer')
    if not skip and type(entry) ~= 'function' and type(entry) ~= 'userdata' then
      copy[key] = copySaveData(entry, omitRuntimeReferences)
    end
  end
  return copy
end

local function saveEntity(entity, fields)
  if not entity then
    return nil
  end
  local snapshot = {}
  for _, field in ipairs(fields) do
    local value = entity[field]
    if type(value) == 'number' or type(value) == 'string' or type(value) == 'boolean' then
      snapshot[field] = value
    elseif type(value) == 'table' then
      snapshot[field] = copySaveData(value, true)
    end
  end
  return snapshot
end

local function restoreEntity(entity, snapshot)
  if not entity or not snapshot then
    return
  end
  for field, value in pairs(snapshot) do
    entity[field] = value
  end
end

local function saveRoomFlags(flags)
  local saved = {}
  for roomId, value in pairs(flags or {}) do
    saved[tostring(roomId)] = value
  end
  return saved
end

local function restoreRoomFlags(flags)
  local restored = {}
  for roomId, value in pairs(flags or {}) do
    restored[tonumber(roomId)] = value
  end
  return restored
end

local function saveOffer(offer)
  if not offer then
    return nil
  end
  return {
    itemId = offer.definition.id,
    x = offer.x,
    baseY = offer.baseY,
    timer = offer.timer,
    purchased = offer.purchased,
    costType = offer.costType,
  }
end

local function restoreOffer(snapshot)
  if not snapshot then
    return nil
  end
  local definition = items.definitions[snapshot.itemId]
  assert(definition, 'Save refers to unknown item id ' .. tostring(snapshot.itemId))
  return {
    definition = definition,
    x = snapshot.x,
    baseY = snapshot.baseY,
    timer = snapshot.timer,
    purchased = snapshot.purchased or false,
    costType = snapshot.costType,
  }
end

function View.packCultist()
  View.cult:sync(player)
  return View.cult:pack()
end

saveRun = function()
  if not currentRoom or not rooms or #rooms == 0 then
    return false, 'There is no active run to save.'
  end
  if player.stats.health <= 0 then
    return true -- a dead run is never written back
  end

  local inventory = {}
  for id, count in pairs(items.inventory) do
    inventory[#inventory + 1] = { id = id, count = count }
  end
  local activeItems = {}
  for _, item in ipairs(items.active) do
    activeItems[#activeItems + 1] = Items.packFloorItem(item)
  end

  local bossFields = {
    'kind', 'x', 'y', 'health', 'alive', 'phase', 'phaseState', 'stateTimer',
    'nextAttack', 'animationTime', 'entryGraceTimer',
    'facingX', 'facingY', 'dashX', 'dashY', 'dashTargetX', 'dashTargetY',
    'broodShotsRemaining', 'broodShotTimer', 'rollAngle', 'rotation',
    'bounceCount', 'transitionTimer', 'chitinParticles',
  }
  local snakeFields = {
    'x', 'y', 'health', 'alive', 'facing', 'animationTime', 'activeSegments',
    'entryGraceTimer', 'spawnPositioned', 'projectiles', 'popEffects', 'trailDistance', 'trail',
    'locomotionDirectionX', 'locomotionDirectionY',
    'locomotionTurnTimer', 'holeSpawnTimer', 'holes',
  }
  local geometricFields = {
    'x', 'y', 'health', 'maxHealth', 'alive', 'bodyHealth', 'bodyAlive', 'phase',
    'animationTime', 'facing', 'moving', 'contactCooldown', 'heads',
    'headOrbitAngle', 'bodyInvulnerabilityTimer', 'shieldActive',
    'finalVx', 'finalVy', 'finalHeadHealth', 'headShatters',
    'finalShakeTimer',
  }
  local stuffingFields = {
    'x', 'y', 'health', 'maxHealth', 'alive', 'phase', 'animationTime',
    'suctioning', 'pullStrength', 'projectileTimer', 'charred', 'stateTimer',
  }
  local peelerFields = {
    'x', 'y', 'health', 'maxHealth', 'alive', 'phase', 'state', 'stateTimer',
    'stateDuration', 'animationTime', 'hitFlashTimer', 'contactCooldown',
    'shadowX', 'shadowY', 'shadowGrow', 'slamImpact', 'fallOffset', 'invulnerable',
    'facingLeft', 'splitDone', 'curlShot', 'cores', 'projectiles',
  }
  local enemyFields = {
    'kind', 'x', 'y', 'health', 'alive', 'speed', 'aggravated',
    'animationTime', 'attackCooldown', 'state',
    'animationName', 'animationFrame', 'animationTimer', 'dashCooldown',
    'stateTimer', 'dashDirectionX', 'dashDirectionY',
    'driftAngle', 'driftTargetX', 'driftTargetY', 'driftTimer',
    'velocityX', 'velocityY',
    -- Breathless / Panicker / Puffer
    'vx', 'vy', 'headTime', 'spawnTimer', 'pauseTimer', 'wanderTimer',
    'decapitated', 'head', 'tears', 'dirX', 'dirY', 'turnTimer',
    -- Stationary Angel (Sky floor only)
    'maxHealth', 'lastHealth', 'roomTimer', 'attackState', 'attackTimer',
    'beamX', 'beamIndex', 'telegraphDuration', 'hitStack', 'hitStackTimer',
    -- Remote zap (frozen enemy)
    'zapTimer',
    'crawlerSpawned',
    'slideTimer', 'slideVX', 'slideVY', 'slideTargetX', 'slideTargetY',
    'slideDuration', 'slideSpeed', 'friction', 'windupDuration',
    'contactCooldown', 'hopTimer', 'hopDuration', 'hopVX', 'hopVY',
    'knockbackVX', 'knockbackVY',
    -- Mini Banana (Kitchen)
    'variant', 'rollAngle', 'facingLeft', 'horizontal',
    -- Linked: its two Aimless halves
    'bodyA', 'bodyB',
  }
  local savedEnemies = {}
  for index, enemy in ipairs(enemies) do
    savedEnemies[index] = saveEntity(enemy, enemyFields)
  end

  local snapshot = {
    version = 1,
    seed = runSeed,
    roomWidth = world.width, -- saves from other room sizes can't be resumed
    world = {
      floorIndex = world.floorIndex,
      floorType = world.floorType,
      roomType = world.roomType,
    },
    rooms = copySaveData(rooms, true),
    roomIndex = roomIndex,
    roomGridX = currentRoom.gridX,
    roomGridY = currentRoom.gridY,
    exploredRooms = saveRoomFlags(exploredRooms),
    seenRooms = saveRoomFlags(seenRooms),
    doorsLocked = doorsLocked,
    roomRewardSpawned = roomRewardSpawned,
    bossDefeated = bossDefeated,
    bossDefeatMusicActive = View.bossDefeatMusicActive or false,
    ladder = copySaveData(ladder),
    runStats = copySaveData(View.runStats),
    runUnlocks = copySaveData(View.runUnlocks),
    player = {
      x = player.x,
      y = player.y,
      facing = player.facing,
      speed = player.speed,
      baseSpeed = player.baseSpeed,
      stats = copySaveData(player.stats),
      activeEffects = copySaveData(player.activeEffects),
      damageInvulnerabilityTimer = player.damageInvulnerabilityTimer,
      temporaryPlatform = copySaveData(player.temporaryPlatform),
    },
    inventory = inventory,
    seenItems = (function()
      local ids = {}
      for id in pairs(items.seen) do ids[#ids + 1] = id end
      return ids
    end)(),
    activeItems = activeItems,
    itemStands = copySaveData(items.stands),
    heldActiveItem = items.heldActive and items.heldActive.id or nil,
    cultist = View.packCultist(),
    activeItemCooldown = items.cooldownRemaining,
    activeFireZones = copySaveData(activeFireZones),
    snowmanArmedTimer = snowmanArmedTimer,
    snowmanFamiliarTimer = snowmanFamiliarTimer,
    snowmanShotTimer = snowmanShotTimer,
    enemies = savedEnemies,
    clump = saveEntity(clump, bossFields),
    lilSnake = saveEntity(lilSnake, snakeFields),
    bacteria = saveEntity(bacteria, {
      'x', 'y', 'health', 'maxHealth', 'alive', 'contactCooldown', 'pieces', 'splitEffects',
    }),
    geometric = saveEntity(geometric, geometricFields),
    stuffing = saveEntity(stuffing, stuffingFields),
    peeler = saveEntity(peeler, peelerFields),
    sogface = saveEntity(View.sogface, {
      'x', 'y', 'health', 'maxHealth', 'alive', 'vx', 'vy', 'state', 'stateTimer',
      'stateDuration', 'animationTime', 'attackCount', 'contactCooldown',
      'variant', 'sewerChampion', 'bonusPickup',
    }),
    big_boned = saveEntity(View.big_boned, {
      'x', 'y', 'health', 'maxHealth', 'alive', 'phase', 'state', 'stateTimer',
      'stateDuration', 'animationTime', 'hitFlashTimer', 'contactCooldown', 'invulnerable',
      'vx', 'vy', 'hopFromX', 'hopFromY', 'hopToX', 'hopToY', 'hopsLeft', 'fired',
      'holeX', 'holeY', 'holeAlpha', 'sinkFrac', 'rollAngle', 'nextSpitTimer',
      'rumbleTimer', 'popHeight', 'radius', 'width', 'height', 'projectiles',
    }),
    dummy = saveEntity(View.dummy, {
      'x', 'y', 'health', 'maxHealth', 'alive', 'state', 'stateTimer', 'animationTime',
      'age', 'started', 'targetX', 'targetY', 'facingLeft', 'axis', 'direction',
      'lineCross', 'curve', 'startAlong', 'travelled', 'pass', 'shotTimer',
      'driftX', 'driftY', 'projectiles',
    }),
    lilSnakeTrail = lilSnake and copySaveData(lilSnake.trail) or nil,
    acidProjectiles = {},
    shopOffers = {},
    roomOffers = {},
    cultistOffer = saveOffer(cultistOffer),
    inputBindings = copySaveData(input.bindings),
    characterIndex = characterIndex,
    remoteHits = View.remote.hits,
  }
  for _, projectile in ipairs(acidProjectiles) do
    snapshot.acidProjectiles[#snapshot.acidProjectiles + 1] = saveEntity(projectile, {
      'x', 'y', 'velocityX', 'velocityY', 'alive', 'damage', 'radius',
      'lifetime',
    })
  end
  for _, offer in ipairs(shopOffers or {}) do
    snapshot.shopOffers[#snapshot.shopOffers + 1] = saveOffer(offer)
  end
  for index, room in ipairs(rooms) do
    if room.shopOffers or room.cultistOffer then
      local roomOfferSnapshot = {}
      for _, offer in ipairs(room.shopOffers or {}) do
        roomOfferSnapshot.shop = roomOfferSnapshot.shop or {}
        roomOfferSnapshot.shop[#roomOfferSnapshot.shop + 1] = saveOffer(offer)
      end
      roomOfferSnapshot.cultist = saveOffer(room.cultistOffer)
      snapshot.roomOffers[tostring(index)] = roomOfferSnapshot
    end
  end

  local encodedSuccessfully, encoded = pcall(Json.encode, snapshot)
  if not encodedSuccessfully then
    return false, 'Unable to serialize the active run: ' .. tostring(encoded)
  end
  local success, message = love.filesystem.write(SAVE_FILE, encoded)
  if not success then
    return false, message or 'Unable to write the run save.'
  end
  mainMenu.hasSave = true
  mainMenu.message = nil
  return true
end

continueRun = function()
  local contents, readError = love.filesystem.read(SAVE_FILE)
  if not contents then
    return false, readError or 'No saved run was found.'
  end

  local decoded, snapshot = pcall(Json.decode, contents)
  if not decoded then
    return false, 'The saved run could not be read: ' .. tostring(snapshot)
  end
  if type(snapshot) ~= 'table' or snapshot.version ~= 1
      or type(snapshot.rooms) ~= 'table' or type(snapshot.player) ~= 'table'
      or type(snapshot.world) ~= 'table' or type(snapshot.roomIndex) ~= 'number'
      or snapshot.roomIndex % 1 ~= 0 or not snapshot.rooms[snapshot.roomIndex]
      or type(snapshot.player.x) ~= 'number' or type(snapshot.player.y) ~= 'number'
      or type(snapshot.seed) ~= 'number' then
    return false, 'The saved run is invalid or uses an unsupported version.'
  end

  if snapshot.roomWidth ~= View.ROOM_WIDTH then
    return false, 'This run was saved with the old, larger rooms. Please start a new run.'
  end

  runSeed = snapshot.seed
  View.runBosses = nil -- re-learned from the floor we leave (see loadFloor)
  local savedFloorIndex = snapshot.world.floorIndex or 1
  if type(savedFloorIndex) ~= 'number' or savedFloorIndex % 1 ~= 0
      or not floorTypeForIndex(savedFloorIndex) then
    return false, 'The saved run refers to an unsupported or inconsistent floor.'
  end
  local savedFloorType = snapshot.world.floorType or floorTypeForIndex(savedFloorIndex)
  if floorTypeForIndex(savedFloorIndex) ~= savedFloorType then
    return false, 'The saved run refers to an unsupported or inconsistent floor.'
  end

  world.floorIndex = savedFloorIndex
  world.floorType = savedFloorType
  updatePlayerSpriteForFloor()
  currentFloorDisplayName = getFloorDisplayName(savedFloorType)
  currentFloorBannerTimer = 3
  world.roomType = snapshot.world.roomType or world.floorType
  setFloorMusicVolume()
  View.Attic.migrateSave(snapshot) -- older Attic saves: Malice -> Dummy, no Dread
  rooms = snapshot.rooms
  roomIndex = snapshot.roomIndex
  exploredRooms = restoreRoomFlags(snapshot.exploredRooms)
  seenRooms = restoreRoomFlags(snapshot.seenRooms)
  -- A save made as a character no longer in the roster loads as Matthew.
  characterIndex = characters[snapshot.characterIndex] and snapshot.characterIndex or 1
  selectedCharacter = characters[characterIndex]
  if selectedCharacter.spriteSheetPath then
    renderer:setCharacter(selectedCharacter.spriteSheetPath)
  end
  updatePlayerSpriteForFloor() -- the Sky's angel costume, now the character is known
  autosaveTimer = 0

  initializeItems()
  View.remote:reset()
  View.remote.hits = math.max(0, tonumber(snapshot.remoteHits) or 0)
  View.remote:refreshEmpowered()
  View.runStart = nil
  View.cult = View.Cultist.new()
  resetPlayer()
  for stat, value in pairs(snapshot.player.stats or {}) do
    player.stats[stat] = value
  end
  View.Pickups.migrateStats(player.stats)
  View.cult:restore(snapshot.cultist, player)
  for field, value in pairs(snapshot.player) do
    if field == 'speed' or field == 'facing'
        or field == 'damageInvulnerabilityTimer' then
      player[field] = value
    end
  end
  -- Keep only the items' speed bonus when the base speed has changed since the save
  -- (saves without baseSpeed were made on the old 350 base).
  if snapshot.player.speed then
    player.speed = snapshot.player.speed
      + (player.baseSpeed - (snapshot.player.baseSpeed or 350))
  end
  player.activeEffects = snapshot.player.activeEffects or {}
  for _, entry in ipairs(snapshot.inventory or {}) do
    items.inventory[entry.id] = entry.count
    items.seen[entry.id] = true
  end
  player.hasMomsMug = View.owns(View.ITEM.MOMS_MUG)
  player.hasVitaminGummies = View.owns(View.ITEM.VITAMIN_GUMMIES)
  for _, id in ipairs(snapshot.seenItems or {}) do
    items.seen[id] = true
  end
  local heldDefinition = items.definitions[snapshot.heldActiveItem or false]
  -- Cultist Oath used to be an active: older saves held it in the active slot. It stays
  -- in the inventory, which is all a passive needs.
  if snapshot.heldActiveItem
      and not (heldDefinition and heldDefinition.id == View.Cultist.ITEM_OATH) then
    items.heldActive = items.definitions[snapshot.heldActiveItem]
    assert(items.heldActive and items.heldActive.type == 'active',
      'Save refers to unknown active item id ' .. tostring(snapshot.heldActiveItem))
    items.cooldownRemaining = items.normalizeCharge(items.heldActive, snapshot.activeItemCooldown)
  end
  player.temporaryPlatform = snapshot.player.temporaryPlatform
  items.stands = {}
  for _, stand in ipairs(snapshot.itemStands or {}) do
    items:addStand(stand.x, stand.y)
  end
  for _, entry in ipairs(snapshot.activeItems or {}) do
    local floorItem = items:unpackFloorItem(entry)
    assert(floorItem, 'Save refers to unknown item id ' .. tostring(entry.id))
    items.active[#items.active + 1] = floorItem
    items:addStand(floorItem.x, floorItem.baseY)
  end
  for key, value in pairs(snapshot.inputBindings or {}) do
    input.bindings[key] = value
  end
  for roomId, offerSnapshot in pairs(snapshot.roomOffers or {}) do
    local room = rooms[tonumber(roomId)]
    if room then
      if offerSnapshot.shop then
        room.shopOffers = {}
        for index, offer in ipairs(offerSnapshot.shop) do
          room.shopOffers[index] = restoreOffer(offer)
        end
      end
      room.cultistOffer = restoreOffer(offerSnapshot.cultist)
    end
  end

  View.bossDefeatMusicActive = snapshot.bossDefeatMusicActive == true
  enterRoom(roomIndex, nil, true, true)
  restoreEntity(clump, snapshot.clump or snapshot.crawler)
  restoreEntity(lilSnake, snapshot.lilSnake)
  restoreEntity(bacteria, snapshot.bacteria)
  if bacteria then
    bacteria:restoreRuntimeState()
  end
  if lilSnake and snapshot.lilSnake and snapshot.lilSnake.activeSegments == nil then
    lilSnake.activeSegments = math.max(0,
      math.ceil((lilSnake.health / lilSnake.maxHealth) * lilSnake.maxSegments))
    lilSnake.speed = 180 + (lilSnake.maxSegments - lilSnake.activeSegments)
      * (55 / lilSnake.maxSegments)
  end
  restoreEntity(geometric, snapshot.geometric)
  restoreEntity(stuffing, snapshot.stuffing)
  restoreEntity(peeler, snapshot.peeler)
  restoreEntity(View.sogface, snapshot.sogface)
  restoreEntity(View.big_boned, snapshot.big_boned)
  restoreEntity(View.dummy, snapshot.dummy)
  if geometric then
    geometric:restoreRuntimeState()
    geometric.onScreenShake = function(strength)
      triggerScreenShake(strength)
    end
  end
  if lilSnake and snapshot.lilSnakeTrail then
    lilSnake.trail = snapshot.lilSnakeTrail
  end
  local restoredMinis = {}
  for index, enemySnapshot in ipairs(snapshot.enemies or {}) do
    local enemy = enemies[index]
    -- Skip a mismatch (the list shifts as enemies die), so one kind never takes
    -- another's state.
    if enemySnapshot.kind == 'mini_banana' and (not enemy or enemy.kind ~= 'mini_banana') then
      for _, candidate in ipairs(enemies) do
        if candidate.kind == 'mini_banana' and not restoredMinis[candidate] then
          enemy = candidate
          break
        end
      end
    end
    if enemy and (not enemy.kind or not enemySnapshot.kind or enemy.kind == enemySnapshot.kind) then
      restoreEntity(enemy, enemySnapshot)
      if enemy.kind == 'mini_banana' then
        restoredMinis[enemy] = true
      end
    end
  end
  acidProjectiles = {}
  activeFireZones = snapshot.activeFireZones or {}
  snowmanArmedTimer = snapshot.snowmanArmedTimer or 0
  snowmanFamiliarTimer = snapshot.snowmanFamiliarTimer or 0
  snowmanShotTimer = snapshot.snowmanShotTimer or 0
  for _, projectile in ipairs(snapshot.acidProjectiles or {}) do
    acidProjectiles[#acidProjectiles + 1] = AcidProjectile.new(
      projectile.x, projectile.y, projectile.x + projectile.velocityX, projectile.y + projectile.velocityY
    )
    restoreEntity(acidProjectiles[#acidProjectiles], projectile)
  end
  player.x = snapshot.player.x
  player.y = snapshot.player.y
  doorsLocked = snapshot.doorsLocked
  roomRewardSpawned = snapshot.roomRewardSpawned
  bossDefeated = snapshot.bossDefeated
  ladder = snapshot.ladder
  View.victoryExit = nil
  if currentRoom.boss and currentRoom.cleared then
    View.placeBossExit() -- a saved ladder gives way to the chest on the final floor
  end
  local savedStats = type(snapshot.runStats) == 'table' and snapshot.runStats or {}
  View.runStats = { time = tonumber(savedStats.time) or 0, bosses = tonumber(savedStats.bosses) or 0 }
  local savedUnlocks = type(snapshot.runUnlocks) == 'table' and snapshot.runUnlocks or {}
  View.runUnlocks = {
    floors = savedUnlocks.floors or {}, achievements = savedUnlocks.achievements or {},
  }
  if currentRoom.shop then
    shopOffers = {}
    for index, offer in ipairs(snapshot.shopOffers or {}) do
      shopOffers[index] = restoreOffer(offer)
    end
    currentRoom.shopOffers = shopOffers
  end
  if currentRoom.cultistDeal and snapshot.cultistOffer then
    cultistOffer = restoreOffer(snapshot.cultistOffer)
    if not cultistOffer.costType then
      cultistOffer.costType = View.Cultist.rollDealCost(player, items, cultistOffer.definition.id)
    end
    currentRoom.cultistOffer = cultistOffer
  end
  for _, door in pairs(currentRoom.doors or {}) do
    door.locked = doorsLocked
  end
  gameState = 'playing'
  if (currentRoom.boss and not bossDefeated)
      or (currentRoom.debugBoss and not currentRoom.cleared) then
    stopBasementMusic(false)
    stopKitchenMusic(false)
    stopSkyMusic(false)
    View.stopFloorTrackMusic(false)
    if backgroundMusic then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
    end
    bossIntroMusic:stop()
    restoreBossMusicVolumes()
    bossFightMusic:play()
  elseif world.floorType == 'kitchen' then
    stopBasementMusic(false)
    stopSkyMusic(false)
    View.stopFloorTrackMusic(false)
    if backgroundMusic then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
    end
    startKitchenMusic()
  elseif world.floorType == 'sky' then
    stopBasementMusic(false)
    stopKitchenMusic(false)
    if backgroundMusic then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
    end
    if skyMusic and skyMusic:isPlaying() then
      skyMusic:setVolume(audioMusicVolume)
    else
      startSkyMusic()
    end
  elseif View.floorTrackMusic and View.floorTrackMusic[world.floorType] then
    View.startFloorTrackMusic()
  elseif world.floorType ~= 'basement' then
    stopBasementMusic(false)
    stopKitchenMusic(false)
    stopSkyMusic(false)
    View.stopFloorTrackMusic(false)
    backgroundMusic:play()
  else
    stopKitchenMusic(false)
    stopSkyMusic(false)
    View.stopFloorTrackMusic(false)
    if backgroundMusic then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
    end
    startBasementMusic()
  end
  renderer:updateBossHealth(clump or lilSnake or bacteria or geometric or stuffing or peeler
    or View.sogface or View.big_boned or View.dummy, 0)
  mainMenu.hasSave = true
  mainMenu.message = nil
  return true
end

local function updateSweatCombat(dt, targets)
  local walls = currentRoom and currentRoom.layout.walls or {}
  View.fx:snapshotSticky(sweatProjectiles)
  View.fx:steerHoming(sweatProjectiles, targets, dt)
  View.secrets:snapshotShots(sweatProjectiles)
  SweatProjectile.updateAll(
    sweatProjectiles,
    sweatSplashes,
    dt,
    targets,
    walls,
    world,
    player:getDamage()
  )
  View.fx:finishHoming(dt)
  View.fx:resolveSticky(sweatProjectiles, targets)
  View.secrets:resolveShots(currentRoom, world)
  if currentRoom and currentRoom.bros and #currentRoom.bros > 0 then
    View.Bros:hitByShots(currentRoom, sweatProjectiles, player:getDamage(), View.broContext())
  end
end

-- Clump and Viper only move; unlike the other enemies they never touched
-- the player. Damage the player when they overlap: a Clump hit or a Viper
-- head hit costs a full heart (boss damage), a Viper body hit costs half.
-- Keeps a moving enemy out of every solid rectangle (box blocks and furniture) so it
-- cannot walk through them. Circle against rectangle, like the player, so enemies slide
-- along faces and round corners instead of sticking. `solids` is world.solidObstacles.
-- Set entity.ignoresObstacles = true on anything that should fly over them.
function View.pushOutOfSolids(entity, solids)
  if not entity or entity.ignoresObstacles or not entity.x or not entity.y then
    return
  end
  local radius
  if entity.width and entity.height then
    radius = math.min(entity.width, entity.height) / 2
  else
    radius = entity.radius
  end
  if not radius or radius <= 0 then
    return
  end

  for _ = 1, 2 do -- a second pass settles corners where two solids meet
    for _, rect in ipairs(solids) do
      local closestX = math.max(rect.x, math.min(entity.x, rect.x + rect.width))
      local closestY = math.max(rect.y, math.min(entity.y, rect.y + rect.height))
      local offsetX, offsetY = entity.x - closestX, entity.y - closestY
      local distanceSquared = offsetX * offsetX + offsetY * offsetY
      if distanceSquared < radius * radius then
        if distanceSquared > 0 then
          local distance = math.sqrt(distanceSquared)
          local push = radius - distance
          entity.x = entity.x + offsetX / distance * push
          entity.y = entity.y + offsetY / distance * push
        else
          -- Centre is inside the rectangle: leave through the nearest side.
          local left = entity.x - rect.x
          local right = rect.x + rect.width - entity.x
          local top = entity.y - rect.y
          local bottom = rect.y + rect.height - entity.y
          local nearest = math.min(left, right, top, bottom)
          if nearest == left then
            entity.x = rect.x - radius
          elseif nearest == right then
            entity.x = rect.x + rect.width + radius
          elseif nearest == top then
            entity.y = rect.y - radius
          else
            entity.y = rect.y + rect.height + radius
          end
        end
      end
    end
  end
end

local function applyBossContactDamage()
  if not player or player.stats.health <= 0 then
    return
  end
  if clump and clump.alive and (clump.stunTimer or 0) <= 0
      and not clump.deathSequence
      and clump:touchesPlayer(player) then
    player:takeDamage(nil, 'boss')
  end
  if lilSnake and lilSnake.alive and (lilSnake.stunTimer or 0) <= 0
      and not lilSnake.deathSequence then
    local part = lilSnake:touchesPlayer(player)
    if part == 'head' then
      player:takeDamage(nil, 'boss')
    elseif part == 'body' then
      player:takeDamage(10)
    end
  end
end

-- ---------------------------------------------------------------------------
-- The Remote (held melee weapon, item id 29). Rules live in remote.lua.
-- ---------------------------------------------------------------------------

-- True while Matthew owns the Remote (it then replaces his sweat shots).
function View.hasRemote()
  return items ~= nil and (items.inventory[View.remote.ITEM_ID] or 0) > 0
end

-- True if the Remote is owned or already lying on the floor (only one per run).
function View.remoteExists()
  if View.hasRemote() then
    return true
  end
  for _, item in ipairs(items.active) do
    if item.definition.id == View.remote.ITEM_ID then
      return true
    end
  end
  for _, room in ipairs(rooms or {}) do -- or left behind in another room
    for _, entry in ipairs(room.floorItems or {}) do
      if entry.id == View.remote.ITEM_ID then
        return true
      end
    end
  end
  return false
end

-- Floor pickups: the cleared-room reward (Dollar, Flame or Screwdriver) and the Sewer
-- Champion Sogface's heart. Monsters never drop Dollars, Flames or Screwdrivers.
-- Pickups live on currentRoom.bonusPickups, so they are saved with the room.
View.BONUS_PICKUP_RADIUS = 40
View.BONUS_HEART_HEAL = 20 -- one heart (20 HP)
View.bonusPopups = {}

function View.addFloorPickup(kind, x, y)
  kind = View.Pickups.rollDollarVariant(kind)
  if currentRoom and currentRoom.boss and bossDefeated
      and (kind == 'heart' or kind == 'coin' or kind == 'dollar'
        or kind == 'dollar_5' or kind == 'dollar_10') then
    local centerX = world.width / 2
    if math.abs(x - centerX) < 80 then
      x = centerX + 112
    end
    y = View.bossRewardY()
  end
  currentRoom.bonusPickups = currentRoom.bonusPickups or {}
  currentRoom.bonusPickups[#currentRoom.bonusPickups + 1] = {
    kind = kind, x = x, y = y, age = 0,
    -- where the hop starts, sideways from where it lands
    drift = (math.random() * 2 - 1) * View.Pickups.DRIFT,
  }
end

-- Called once, at the moment a combat room is cleared.
function View.rollRoomReward()
  local kind, count = View.Pickups.planRoomReward(
    View.SecretRooms.ordinaryRooms(rooms), currentRoom, nil, world.floorIndex, player.stats.luck)
  if not kind then
    return
  end
  local solids = Rooms.solidRects(currentRoom.layout) -- a fresh list, safe to add to
  for index = 1, count do
    local offsetX = (index - (count + 1) / 2) * 48 -- a cluster sits side by side
    local x, y = View.Pickups.findOpenSpot(
      world.width / 2 + offsetX, world.height / 2, solids)
    View.addFloorPickup(kind, x, y)
    solids[#solids + 1] = { x = x - 8, y = y - 8, width = 16, height = 16 }
  end
end

-- Sewer Champion Sogface (sogface.lua sets `bonusPickup`) leaves a heart, which waits
-- on the floor until Matthew is hurt.
function View.spawnBonusPickup(boss)
  if not currentRoom then
    return
  end
  local centerX = world.width / 2
  local x = centerX + 112
  if x > world.width - 128 then
    x = centerX - 112
  end
  local y = View.bossRewardY()
  View.addFloorPickup('heart', x, y)
end

-- Spending a Screwdriver on a locked Shop / Item Room: door_open.wav, or the pickup
-- chime if that file is missing.
function View.playDoorOpenSound()
  local source = extraSfx.doorOpen
  if source then
    source:stop()
    source:play()
  else
    View.playPickupSound()
  end
end

function View.playPickupSound()
  if extraSfx.bonusPickup then
    extraSfx.bonusPickup:stop()
    extraSfx.bonusPickup:play()
  end
end

-- Dollar pickups and Shop purchases. Returns false if dollar_pickup isn't installed.
function View.playDollarSound()
  return View.Sfx.play('dollar_pickup', 0.95, 1.05)
end

-- 'coin' and 'key' only come from runs saved before the new pickups.
View.LEGACY_PICKUP_KINDS = { coin = 'dollar', key = 'screwdriver' }

-- Returns true if the pickup was taken (a heart stays put at full health).
function View.collectBonusPickup(pickup)
  local stats = player.stats
  local kind = View.LEGACY_PICKUP_KINDS[pickup.kind] or pickup.kind
  local text
  if kind == 'heart' then
    if stats.health >= stats.maxHealth then
      return false
    end
    local heal = pickup.heal or View.BONUS_HEART_HEAL
    stats.health = math.min(stats.maxHealth, stats.health + heal)
    text = heal <= 10 and '+1/2 HEART' or '+1 HEART'
  else
    View.Pickups.give(stats, kind)
    text = kind == 'dollar_5' and '+$5'
      or kind == 'dollar_10' and '+$10'
      or '+1 ' .. View.Pickups.label(kind)
  end
  local isDollar = kind == 'dollar' or kind == 'dollar_5' or kind == 'dollar_10'
  if not isDollar or not View.playDollarSound() then
    View.playPickupSound()
  end
  local statKey = isDollar and 'dollars'
    or kind == 'flame' and 'flames'
    or kind == 'screwdriver' and 'screwdrivers'
  if statKey and items and items.statNotifications then
    items.statNotifications[#items.statNotifications + 1] = {
      x = player.x, y = player.y - 32, text = text, statKey = statKey,
      positive = true, timer = 1.35, delay = 0,
    }
  else
    View.bonusPopups[#View.bonusPopups + 1] = {
      text = text, x = pickup.x, y = pickup.y - 30, life = 1.2,
    }
  end
  return true
end

-- Short-lived squish of pickups that were just collected (the reward is already given).
View.collecting = {}

function View.updateBonusPickups(dt)
  for index = #View.collecting, 1, -1 do
    local effect = View.collecting[index]
    effect.age = effect.age + dt
    if effect.age >= View.Pickups.COLLECT_TIME then
      table.remove(View.collecting, index)
    end
  end
  for index = #View.bonusPopups, 1, -1 do
    local popup = View.bonusPopups[index]
    popup.life = popup.life - dt
    popup.y = popup.y - 24 * dt
    if popup.life <= 0 then
      table.remove(View.bonusPopups, index)
    end
  end

  local list = currentRoom and currentRoom.bonusPickups
  if not list or not player or player.stats.health <= 0 then
    return
  end
  local radius = View.BONUS_PICKUP_RADIUS
  for index = #list, 1, -1 do
    local pickup = list[index]
    pickup.age = pickup.age + dt
    if pickup.age >= 0.5 then
      local offsetX, offsetY = player.x - pickup.x, player.y - pickup.y
      if offsetX * offsetX + offsetY * offsetY <= radius * radius
          and View.collectBonusPickup(pickup) then
        table.remove(list, index)
        View.collecting[#View.collecting + 1] = {
          kind = View.LEGACY_PICKUP_KINDS[pickup.kind] or pickup.kind,
          x = pickup.x, y = pickup.y, age = 0, room = currentRoom, heal = pickup.heal,
        }
      end
    end
  end
end

function View.drawBonusPickups(camera)
  local function drawPickup(kind, centerX, bottomY, scaleX, scaleY, alpha, white, pickup)
    if kind == 'dollar_5' or kind == 'dollar_10' then
      local image = renderer.coinsIcon
      local width, height = image:getDimensions()
      local scale = 32 / math.max(width, height)
      local tint = white and { 1, 1, 1 }
        or kind == 'dollar_5' and { 1, 0.58, 0.78 }
        or { 1, 0.84, 0.35 }
      love.graphics.setColor(tint[1], tint[2], tint[3], alpha or 1)
      love.graphics.draw(image, math.floor(centerX), math.floor(bottomY), 0,
        scale * scaleX, scale * scaleY,
        width / 2, height)
      love.graphics.setColor(1, 1, 1, 1)
    elseif kind == 'heart' and pickup and pickup.heal and pickup.heal <= 10 then
      local image, quad = renderer.heartsImage, renderer.heartQuads.red.half
      local _, _, width, height = quad:getViewport()
      love.graphics.setColor(1, 1, 1, alpha or 1)
      love.graphics.draw(image, quad, math.floor(centerX), math.floor(bottomY), 0,
        2 * scaleX, 2 * scaleY,
        width / 2, height)
      love.graphics.setColor(1, 1, 1, 1)
    else
      renderer:drawPickupSquash(kind, centerX, bottomY, scaleX, scaleY, alpha, white)
    end
  end
  local list = currentRoom and currentRoom.bonusPickups
  if list then
    for _, pickup in ipairs(list) do
      local height, drift, scaleX, scaleY = View.Pickups.spawnPose(pickup.age)
      local screenX = math.floor(pickup.x - camera.x)
      local screenY = math.floor(pickup.y - camera.y)
      local iconX = screenX - math.floor((pickup.drift or 0) * drift)
      local shadow = 1 - height / 110 -- smaller while airborne
      love.graphics.setColor(0, 0, 0, 0.25 * shadow)
      love.graphics.ellipse('fill', iconX, screenY + 16, 13 * shadow, 4 * shadow)
      local kind = View.LEGACY_PICKUP_KINDS[pickup.kind] or pickup.kind
      drawPickup(kind, iconX, screenY + 16 - math.floor(height), scaleX, scaleY, 1,
        false, pickup)
    end
  end
  for _, effect in ipairs(View.collecting) do
    if effect.room == currentRoom then
      local scaleX, scaleY, alpha = View.Pickups.collectPose(effect.age)
      drawPickup(effect.kind, effect.x - camera.x, effect.y - camera.y + 16,
        scaleX, scaleY, alpha, true, effect)
    end
  end
  if #View.bonusPopups > 0 and renderer.smallFont then
    love.graphics.setFont(renderer.smallFont)
    for _, popup in ipairs(View.bonusPopups) do
      local alpha = math.min(1, popup.life / 0.4)
      local textX, textY = math.floor(popup.x - camera.x - 60), math.floor(popup.y - camera.y)
      love.graphics.setColor(0, 0, 0, 0.6 * alpha)
      love.graphics.printf(popup.text, textX + 1, textY + 1, 120, 'center')
      love.graphics.setColor(1, 0.95, 0.7, alpha)
      love.graphics.printf(popup.text, textX, textY, 120, 'center')
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

View.remoteDirections = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }

-- Starts a Remote swing. This bypasses Player:shootSweat on purpose: that function
-- enforces the sweat fire-rate cooldown, and the Remote has none. Accepts numbers or
-- a direction name. Facing is updated here, the same way shootSweat does it.
function View.remoteSwing(directionX, directionY)
  if gameState ~= 'playing' or isPickingUpItem or player.stats.health <= 0 then
    return false
  end
  if type(directionX) == 'string' then
    local named = View.remoteDirections[directionX]
    if not named then
      return false
    end
    directionX, directionY = named[1], named[2]
  end
  if type(directionX) ~= 'number' or type(directionY) ~= 'number'
      or (directionX == 0 and directionY == 0) then
    return false
  end

  player:aimHead(directionX, directionY)
  View.applyRemoteSynergies()
  if not View.remote:swing(player, directionX, directionY) then
    return false
  end
  View.fireRemoteShots(directionX, directionY)
  return true
end

-- Playdough Shotgun: wider, longer swing. Kitchen Knife / Scythe: +35% and bleed.
-- Spicy Chip / Burnt Chilli: burn. nil fields fall back to the Remote's own values.
function View.applyRemoteSynergies()
  local synergy, remote = View.weaponSynergies(), View.remote
  local blade = synergy.knife or synergy.scythe
  remote.ARC_HALF = synergy.shotgun and math.rad(85) or nil
  remote.REACH = synergy.shotgun and 135 or nil
  remote.DAMAGE_MULTIPLIER = blade and 1.35 or nil
  remote.onHit = (blade or synergy.fire) and function(target, damage)
    if blade then
      View.fx:applyBleed(target)
    end
    if synergy.fire then
      View.fx:applyBurn(target, 3, 0.5, 0.2 * damage)
    end
  end or nil
end

-- Shots thrown along with a swing: a 3-pellet burst with the Playdough Shotgun and a
-- purple homing bolt with the Unlit Candle.
function View.fireRemoteShots(directionX, directionY)
  local synergy = View.weaponSynergies()
  local aim = math.atan2(directionY, directionX)
  local function shoot(degrees, damageMultiplier, maxRange, homing)
    local angle = aim + math.rad(degrees)
    local dirX, dirY = math.cos(angle), math.sin(angle)
    local shot = SweatProjectile.new(player.x, player.y, dirX, dirY,
      player.velocityX, player.velocityY)
    if not shot then
      return
    end
    shot.fire = synergy.fire or nil
    shot.homing = homing or nil
    shot.blood = View.cult.rage or nil
    shot.damageMultiplier = (shot.damageMultiplier or 1) * damageMultiplier
    shot.maxRange = maxRange or player:getRange()
    shot.aimX, shot.aimY = dirX, dirY
    View.assignSweatTier(shot)
    sweatProjectiles[#sweatProjectiles + 1] = shot
  end
  if synergy.shotgun then
    local pellet = Player.EVOLUTIONS.playdough_shotgun.pelletDamageMultiplier
    for _, degrees in ipairs({ -15, 0, 15 }) do
      shoot(degrees, pellet, 320)
    end
  end
  if synergy.candle then
    shoot(0, 1, nil, true)
  end
end

-- Keyboard attack keys: one swing per key press (or per change of direction while
-- another is held). Holding a key does not auto-repeat.
function View.pollRemoteAttack()
  local direction = input:getHeldAttackDirection()
  if direction and direction ~= View.remoteLastAttack then
    View.remoteSwing(direction)
  end
  View.remoteLastAttack = direction
end

-- The Living Room couch in the current room, if any.
function View.findCouch()
  if not currentRoom or world.floorType ~= 'living_room' then
    return nil
  end
  for _, obstacle in ipairs(currentRoom.layout.obstacles or {}) do
    if obstacle.style == 'couch' then
      return obstacle
    end
  end
  return nil
end

function View.nearCouch(couch)
  local closestX = math.max(couch.x, math.min(player.x, couch.x + couch.width))
  local closestY = math.max(couch.y, math.min(player.y, couch.y + couch.height))
  local dx, dy = player.x - closestX, player.y - closestY
  local range = View.remote.SEARCH_DISTANCE
  return dx * dx + dy * dy <= range * range
end

-- Interact (E / Enter) next to an unsearched couch in a cleared room. Each couch can
-- be searched once; it holds the Remote 50% of the time (never a second copy).
-- The `searched` flag lives on the layout, so it is saved with the run.
function View.trySearchCouch()
  if doorsLocked then
    return false
  end
  local couch = View.findCouch()
  if not couch or couch.searched or not View.nearCouch(couch) then
    return false
  end

  couch.searched = true
  local found = false
  local definition = items.definitions[View.remote.ITEM_ID]
  if definition and definition.image and not View.remoteExists()
      and math.random() < View.remote.COUCH_CHANCE then
    -- Drops just in front of the couch.
    found = items:spawn(View.remote.ITEM_ID, couch.x + couch.width / 2, couch.y + couch.height + 48)
  end
  items.statNotifications[#items.statNotifications + 1] = {
    x = couch.x + couch.width / 2,
    y = couch.y - 8,
    text = found and 'Found a Remote!' or 'Nothing in here...',
    positive = found,
    timer = 1.1,
    delay = 0,
  }
  return true
end

function View.drawCouchPrompt()
  if doorsLocked then
    return
  end
  local couch = View.findCouch()
  if not couch or couch.searched or not View.nearCouch(couch) then
    return
  end
  love.graphics.setFont(renderer.smallFont)
  love.graphics.setColor(0.98, 0.88, 0.45, 1)
  love.graphics.printf(
    'E: SEARCH COUCH',
    math.floor(couch.x + couch.width / 2 - 100 - world.camera.x),
    math.floor(couch.y - 22 - world.camera.y),
    200,
    'center'
  )
  love.graphics.setColor(1, 1, 1, 1)
end

-- Zap crackle over frozen enemies, then the held Remote on top of Matthew.
function View.drawRemoteLayer(camera)
  View.remote.drawZaps(enemies, camera)
  if View.hasRemote() and not player:isDead() and not renderer:showsFullBody(player) then
    local definition = items.definitions[View.remote.ITEM_ID]
    if definition and definition.image then
      renderer:drawRemote(player, camera, View.remote, definition.image)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Run-start transition (character select -> first room)
--
--   1. 'run_start' game state, "black" phase: everything is frozen and the screen
--      is solid black while resources/sfx/startrun.wav plays. No gameplay,
--      entity updates or room drawing, and all floor music is silent.
--   2. When the sound ends, the state becomes 'playing' and the "fade" phase runs
--      for RUN_FADE_DURATION seconds: the black overlay fades out over the room
--      while the floor music fades in.
-- View.runStart holds { phase, elapsed, duration, bgMusic } and is nil otherwise.
-- ---------------------------------------------------------------------------
View.RUN_FADE_DURATION = 0.75 -- same length as the basement / kitchen / sky music fade-ins

-- Called at the end of startGame(), once the run is built and the first room entered.
function View.beginRunStart()
  -- startGame()/enterRoom() already started the floor music; silence it all. It is
  -- started again, fading in, when the sound finishes.
  stopBasementMusic(false)
  stopKitchenMusic(false)
  stopSkyMusic(false)
  View.stopFloorTrackMusic(false)
  if backgroundMusic then
    backgroundMusic:stop()
    backgroundMusic:setVolume(0)
  end

  local sound = extraSfx.startRun
  local duration = 0
  if sound then
    sound:stop()
    sound:play()
    duration = sound:getDuration()
  end
  View.runStart = { phase = 'black', elapsed = 0, duration = duration }
  gameState = 'run_start'
end

-- Starts the first room's music at volume 0 so it can fade in with the picture.
function View.startRunMusic()
  local floorType = world.floorType
  if floorType == 'kitchen' then
    startKitchenMusic() -- these three fade 0 -> 1 over 0.75 s by themselves
  elseif floorType == 'basement' then
    startBasementMusic()
  elseif floorType == 'sky' then
    startSkyMusic()
  elseif View.floorTrackMusic and View.floorTrackMusic[floorType] then
    View.startFloorTrackMusic() -- fades in by itself, like the others
  else
    View.runStart.bgMusic = true -- the shared track is ramped in View.updateRunStart
    backgroundMusic:stop()
    backgroundMusic:setVolume(0)
    backgroundMusic:play()
  end
end

-- 0 while black, easing up to 1 as the fade-in completes (smoothstep).
function View.runFadeProgress()
  local run = View.runStart
  if not run then
    return 1
  end
  if run.phase ~= 'fade' then
    return 0
  end
  local progress = math.min(1, run.elapsed / View.RUN_FADE_DURATION)
  return progress * progress * (3 - 2 * progress)
end

-- Opacity of the black cover drawn over the whole window (View.present).
function View.runFadeAlpha()
  if gameState == 'run_start' then
    return 1
  end
  return 1 - View.runFadeProgress()
end

-- Runs every frame from love.update, before any state is skipped.
function View.updateRunStart(dt)
  local run = View.runStart
  if not run then
    return
  end
  run.elapsed = run.elapsed + dt

  if run.phase == 'black' then
    local sound = extraSfx.startRun
    -- Done when the sound stopped playing (after a short start-up grace), or, as a
    -- failsafe, shortly after its known length. Also done at once if it never loaded.
    local finished = not sound
      or (run.elapsed >= 0.1 and not sound:isPlaying())
      or run.elapsed >= run.duration + 0.25
    if finished then
      run.phase = 'fade'
      run.elapsed = 0
      gameState = 'playing' -- gameplay resumes as the picture fades in
      View.startRunMusic()
    end
    return
  end

  if run.bgMusic then
    local intensity = math.min(1, 0.75 + math.max(0, (world.floorIndex or 1) - 1) * 0.04)
    backgroundMusic:setVolume(audioMusicVolume * intensity * View.runFadeProgress())
  end
  if run.elapsed >= View.RUN_FADE_DURATION then
    View.runStart = nil
    if run.bgMusic then
      setFloorMusicVolume()
    end
  end
end

-- Hold R to restart. R has to be released between restarts (including the death
-- screen's R), so a key that stays down can't restart again.
View.RESTART_HOLD_SECONDS = 0.85
View.restartHold = 0

function View.updateRestartHold(dt)
  if not love.keyboard.isDown('r') then
    View.restartHold, View.restartNeedsRelease = 0, false
    return
  end
  if gameState ~= 'playing' or View.restartNeedsRelease then
    View.restartHold = 0
    return
  end
  View.restartHold = View.restartHold + dt
  if View.restartHold < View.RESTART_HOLD_SECONDS then
    return
  end
  View.restartHold, View.restartNeedsRelease = 0, true
  -- startGame() doesn't silence boss / deal music or reset these leftovers itself.
  hardStopMusicSources()
  currentFloorDisplayName, currentFloorBannerTimer = 'BASEMENT', 0
  View.collecting, View.bonusPopups, View.doorHint = {}, {}, nil
  startGame()
end

function View.updatePickupBanner(dt)
  if pickupNotification then
    pickupNotificationElapsed = pickupNotificationElapsed + dt
    if pickupNotificationElapsed >= pickupNotificationDuration then
      pickupNotification = nil
      pickupNotificationElapsed = 0
    end
  end
end

function love.update(dt)
  View.updateFrameExtras(dt)
  View.updateMusicDuck(dt)
  View.updateCultistMusic()
  View.updateCultistCross()
  View.updateFoamAudio(dt, fireFoam and fireFoam.beam) -- every state, so it always fades
  View.updateDeath(dt)
  updateMainMenuMusic(dt)
  if mainMenu and gameState ~= 'title' then
    if gameState ~= 'character_select' then
      mainMenu:updateTransition(dt)
    end
  end
  View.updateUnlockBanner(dt)
  if gameState == 'victory' then
    View.victoryScreen:update(dt)
    return
  end
  View.updateRestartHold(dt)
  View.updateRunStart(dt)
  if gameState == 'run_start' then
    return -- black screen while startrun.wav plays: no gameplay, entities or timers
  end
  if gameState == 'opening_cutscene' then
    if openingCutscene then
      if not openingCutscene:isPlaying() then
        finishOpeningCutscene()
      end
    else
      finishOpeningCutscene()
    end
    return
  elseif gameState == 'cutscene_fallback' then
    cutsceneFallbackTimer = cutsceneFallbackTimer + dt
    if cutsceneFallbackTimer >= cutsceneFallbackDuration then
      finishOpeningCutscene()
    end
    return
  end
  if gameState == 'paused' then
    mainMenu:updatePause(dt)
    return
  end
  if gameState == 'item_selector' or gameState == 'debug_spawner' then
    return
  end
  updateBasementMusicFade(dt)
  updateKitchenMusicFade(dt)
  updateSkyMusicFade(dt)
  View.updateFloorTrackMusicFade(dt)
  if gameState == 'title' then
    mainMenu:update(dt)
    return
  elseif gameState == 'character_select' then
    mainMenu:update(dt)
    characterCarouselPosition = characterCarouselPosition
      + (characterCarouselTarget - characterCarouselPosition) * math.min(1, dt * 10)
    return
  end
  if gameState == 'playing' and View.runStats then
    View.runStats.time = View.runStats.time + dt
  end
  if screenShakeTime and screenShakeTime > 0 then
    screenShakeTime = math.max(0, screenShakeTime - dt)
  end

  if currentFloorBannerTimer > 0 then
    currentFloorBannerTimer = math.max(0, currentFloorBannerTimer - dt)
  end

  if gameState == 'floor_transition' then
    floorTransitionTimer = (floorTransitionTimer or 0) + dt
    finishFloorTransition()
    return
  end

  -- Room transition: slide, then the 0.4 s grace period. Returning here is what locks
  -- everything: no input, no player/enemy/boss updates, no projectiles, no pickups.
  if gameState == 'room_transition' then
    View.updatePickupBanner(dt)
    updateRoomTransition(dt)
    return
  end

  if gameState == 'boss_intro' then
    bossIntroTimer = bossIntroTimer + dt
    if bossIntroTimer >= View.BOSS_INTRO_DURATION then
      View.endBossIntro()
    end
    return
  end

  if gameState ~= 'playing' then
    return
  end

  View.updatePickupBanner(dt)

  -- Holding the item overhead no longer freezes the game: Matthew keeps walking
  -- (in the pickup pose) while attacks, item pickups / swaps, purchases, doors and
  -- the ladder wait for the timer. See View.PICKUP_ENEMIES_ACTIVE.
  if isPickingUpItem then
    pickupTimer = pickupTimer - dt
    player:updatePickup(dt)
    if pickupTimer <= 0 then
      isPickingUpItem = false
      pickupTimer = 0
      player:endPickup()
    end
  end

  input:update()
  world.floorHoles = currentRoom and currentRoom.layout.floorHoles or {}
  -- Boxes AND furniture block movement. (Before, only furniture did, so the player
  -- walked straight through the box blocks.) Sweat shots and fire foam are unchanged:
  -- they still get layout.walls only.
  world.solidObstacles = currentRoom and Rooms.solidRects(currentRoom.layout) or {}
  if not lilSnake and currentRoom then
    for index = #world.floorHoles, 1, -1 do
      local hole = world.floorHoles[index]
      hole.lifetime = (hole.lifetime or 20) - dt
      if hole.lifetime <= 0 then
        table.remove(world.floorHoles, index)
      end
    end
  end
  player:update(dt, input, world)
  View.flames:collide(player, world, world.solidObstacles) -- lit bombs are solid
  if isPickingUpItem and not View.PICKUP_ENEMIES_ACTIVE then
    -- picking something up drops a Fire Extinguisher charge instead of firing it later
    fireFoam.chargeTimer, fireFoam.aim, player.foamCharge = 0, nil, nil
    return -- enemies, shots and timers wait; only Matthew moved
  end
  View.Bros:update(dt, currentRoom, View.broContext())
  player.foamEquipped = View.owns(View.ITEM.FIRE_EXTINGUISHER) and not View.hasRemote()
  if isPickingUpItem then
    -- no attacks while the item is held up
  elseif View.hasRemote() then
    -- Remote: no cooldown, one swing per key press (see View.pollRemoteAttack).
    View.pollRemoteAttack()
  else
    local attackDirection = input:getHeldAttackDirection()
    if attackDirection then
      player:shootSweat(attackDirection)
    end
  end
  local foamTargets = {}
  if clump then
    foamTargets[#foamTargets + 1] = clump
  end
  if lilSnake and lilSnake.alive then
    for _, target in ipairs(lilSnake:getTargets()) do
      foamTargets[#foamTargets + 1] = target
    end
  end
  if bacteria and bacteria.alive then
    for _, target in ipairs(bacteria:getTargets()) do
      foamTargets[#foamTargets + 1] = target
    end
  end
  for _, bag in ipairs(currentRoom and currentRoom.layout.trashBags or {}) do
    if bag.alive then
      foamTargets[#foamTargets + 1] = bag
    end
  end
  if geometric then
    for _, target in ipairs(geometric:getTargets()) do
      foamTargets[#foamTargets + 1] = target
    end
  end
  if stuffing then
    foamTargets[#foamTargets + 1] = stuffing
  end
  if peeler then
    for _, target in ipairs(peeler:getTargets()) do
      foamTargets[#foamTargets + 1] = target
    end
  end
  if View.sogface then
    foamTargets[#foamTargets + 1] = View.sogface
    for _, soggy in ipairs(View.sogface:getSoggyTargets()) do
      foamTargets[#foamTargets + 1] = soggy
    end
  end
  if View.dummy and View.dummy.alive then
    foamTargets[#foamTargets + 1] = View.dummy
  end
  if View.big_boned then
    for _, target in ipairs(View.big_boned:getTargets()) do
      foamTargets[#foamTargets + 1] = target
    end
  end
  for _, enemy in ipairs(enemies) do
    foamTargets[#foamTargets + 1] = enemy
  end
  local foamAim = player.foamEquipped and not isPickingUpItem and View.foamAim() or nil
  fireFoam:update(
    dt,
    player,
    player.foamEquipped,
    foamAim,
    foamTargets,
    world,
    currentRoom and currentRoom.layout.walls or {},
    View.foamOptions()
  )
  if player.foamEquipped then
    -- The head follows the aim; no shoot blink, since nothing fires until release.
    local head = View.remoteDirections[player.foamBurstDirection or foamAim or '']
    if head then
      player:aimHead(head[1], head[2])
    end
    player.shootBlinkTimer = 0
  end
  local frozen = View.entryFreeze > 0 -- room entry: Matthew acts, enemies wait
  if frozen then
    View.entryFreeze = View.entryFreeze - dt
  end
  if not frozen and clump and (clump.stunTimer or 0) <= 0 then
    local spawnedProjectiles, spawnedSpiders =
      clump:update(dt * View.fx:timeScale(clump), player, world, enemies)
    for _, projectile in ipairs(spawnedProjectiles) do
      acidProjectiles[#acidProjectiles + 1] = projectile
    end
    for _, spider in ipairs(spawnedSpiders) do
      enemies[#enemies + 1] = spider
    end
  end
  if not frozen and lilSnake and (lilSnake.stunTimer or 0) <= 0 then
    lilSnake:update(dt * View.fx:timeScale(lilSnake), player, world)
  end
  if not frozen and bacteria and (bacteria.stunTimer or 0) <= 0 then
    bacteria:update(dt * View.fx:timeScale(bacteria), player)
  end
  if not frozen and geometric and (geometric.stunTimer or 0) <= 0 then
    geometric:update(dt * View.fx:timeScale(geometric), player, world.solidObstacles)
  end
  if not frozen and stuffing and (stuffing.stunTimer or 0) <= 0 then
    stuffing:update(dt * View.fx:timeScale(stuffing), player, world.solidObstacles)
  end
  if not frozen and peeler and (peeler.stunTimer or 0) <= 0 then
    peeler:update(dt * View.fx:timeScale(peeler), player, world, View.flames)
    -- Stomps can pop MiniBananas; they join the room like any other enemy (and its saved
    -- definition list, so save/load brings them back).
    for _, request in ipairs(peeler.spawnRequests or {}) do
      if #enemies < 14 then
        local mini = MiniBanana.new(request)
        mini.roomDefinition = request
        if currentRoom then
          currentRoom.enemies = currentRoom.enemies or {}
          currentRoom.enemies[#currentRoom.enemies + 1] = request
        end
        enemies[#enemies + 1] = mini
      end
    end
    peeler.spawnRequests = nil
  end
  if not frozen and View.sogface and (View.sogface.stunTimer or 0) <= 0 then
    View.sogface:update(dt * View.fx:timeScale(View.sogface), player, world.solidObstacles)
  end
  if not frozen and View.big_boned and (View.big_boned.stunTimer or 0) <= 0 then
    View.big_boned:update(dt * View.fx:timeScale(View.big_boned), player, world)
  end
  if not frozen and View.dummy and (View.dummy.stunTimer or 0) <= 0 then
    View.dummy:update(dt * View.fx:timeScale(View.dummy), player, world)
  end
  if not frozen then
    applyBossContactDamage()
  end
  if player.stats.health <= 0 then
    gameState = 'game_over'
    isPickingUpItem, pickupTimer = false, 0 -- died holding an item: drop the pose
    player:endPickup()
    hardStopMusicSources()
    return
  end
  for _, projectile in ipairs(acidProjectiles) do
    projectile:update(dt, player)
  end
  for index = #acidProjectiles, 1, -1 do
    if not acidProjectiles[index].alive then
      table.remove(acidProjectiles, index)
    end
  end
  world.roomEnemies = enemies -- Breathless keeps its distance from its neighbours
  for _, enemy in ipairs(enemies) do
    if enemy and (enemy.zapTimer or 0) > 0 and enemy.alive then
      -- Zapped by the Remote: frozen in place (no AI, no attacks, no knockback drift).
      enemy.zapTimer = math.max(0, enemy.zapTimer - dt)
    elseif enemy and (enemy.stunTimer or 0) > 0 and enemy.alive then
      -- Earthquake Slam freezes AI; ItemEffects.update advances stunTimer.
    elseif frozen and enemy and enemy.alive then
      -- Room-entry freeze: no AI, but a hit still shoves them.
      if not enemy.handlesKnockback then
        require('knockback').update(enemy, dt, world)
        View.pushOutOfSolids(enemy, world.solidObstacles)
      end
    elseif enemy and type(enemy.update) == 'function' and enemy.alive then
      local spawned = enemy:update(dt * View.fx:timeScale(enemy), player, world)
      if not enemy.handlesKnockback then
        require('knockback').update(enemy, dt, world)
      end
      View.pushOutOfSolids(enemy, world.solidObstacles)
      if spawned and type(spawned) == 'table' then
        for _, child in ipairs(spawned) do
          if child and type(child.update) == 'function' then
            table.insert(enemies, child)
          end
        end
      end
    end
  end

  for index = #enemies, 1, -1 do
    local enemy = enemies[index]
    if not enemy or not enemy.alive or type(enemy.update) ~= 'function' then
      local spawned
      if enemy and enemy.alive == false then
        spawned = View.onEnemyKilled(enemy)
      end
      table.remove(enemies, index)
      for _, child in ipairs(spawned or {}) do
        table.insert(enemies, child)
      end
    end
  end
  updateSweatCombat(dt, foamTargets)

  -- Remote swings: hit tracking, empowering at 30 hits, and the zap roll.
  local zappable = {}
  for _, enemy in ipairs(enemies) do
    zappable[enemy] = true -- regular enemies only; bosses are never frozen
  end
  View.applyRemoteSynergies()
  View.remote:update(dt, player, foamTargets, zappable, player:getDamage())

  local activeBoss = clump or lilSnake or bacteria or geometric or stuffing or peeler
    or View.sogface or View.big_boned or View.dummy
  if currentRoom and (currentRoom.boss or currentRoom.debugBoss) then
    renderer:updateBossHealth(activeBoss, dt)
  else
    renderer:updateBossHealth(nil, dt)
  end

  if activeBoss and not activeBoss.alive then
    if startBossDeathSequence and not activeBoss.deathSequence then
      startBossDeathSequence(activeBoss)
    elseif activeBoss.deathSequence then
      updateBossDeathSequence(dt, activeBoss)
    end
  end

  if updateBossDeathParticles then
    updateBossDeathParticles(dt)
  end
  View.updateBonusPickups(dt)
  View.updateBloodBursts(dt)

  openRoomDoorsIfClear()

  if currentRoom and currentRoom.boss and currentRoom.dealUnlocked and not roomRewardSpawned then
    items:spawnFloorReward(world.width / 2, View.bossRewardY())
    roomRewardSpawned = true
  end

  autosaveTimer = autosaveTimer + dt
  if autosaveTimer >= 10 then
    autosaveTimer = 0
    local saved, saveError = saveRun()
    if not saved and currentRoom then
      mainMenu.message = 'Save failed: ' .. tostring(saveError)
      print(mainMenu.message)
    end
  end

  if not isPickingUpItem and not doorsLocked and tryRoomTransition() then
    return
  end

  if ladder and not isPickingUpItem and playerTouchesLadder() then
    transitionToNextFloor()
    return
  end
  if View.victoryExit and player.stats.health > 0 and not isPickingUpItem
      and View.Victory.updateExit(View.victoryExit, dt, player) then
    View.completeRun()
    return
  end

  player:syncEvolutions(items:getInventoryItems())
  local previousStatNotifications = {}
  for _, notification in ipairs(items.statNotifications) do
    previousStatNotifications[notification] = true
  end
  -- Not run during the pose: this is where pedestals are picked up and active items
  -- swapped, so skipping it blocks a second pickup. (Before, the whole update was
  -- skipped, so nothing else in it was ticking during the pose either.)
  if not isPickingUpItem then
    items:update(dt, player, function(definition)
      isPickingUpItem = true
      pickupTimer = 0.8
      player:startPickup(definition)
      pickupNotification = definition
      pickupNotificationElapsed = 0
      pauseGameAudio()
      waitingForPickupSound = true
    end)
  end
  for _, notification in ipairs(items.statNotifications) do
    if not previousStatNotifications[notification]
        and renderer:isHudStatNotification(notification) then
      notification.timer = 1.35
    end
  end
  updateActiveEffects(dt)

  if waitingForPickupSound and not items:isPickupSoundPlaying() then
    waitingForPickupSound = false -- the duck eases back up once the pickup animation is over
  end
end

-- Boss parts may be new tables on every call (`again` is a second call to compare).
-- Those get a pierceKey, so a piercing shot can't hit the same part every frame.
function View.addPartTargets(targets, name, parts, again)
  for index, part in ipairs(parts) do
    if part.alive ~= false then
      if again[index] ~= part then
        part.pierceKey = name .. index
      end
      targets[#targets + 1] = part
    end
  end
end

local function getLivingRoomTargets()
  local targets = {}
  for _, enemy in ipairs(enemies) do
    if enemy.alive then targets[#targets + 1] = enemy end
  end
  for _, bag in ipairs(currentRoom and currentRoom.layout.trashBags or {}) do
    if bag.alive then targets[#targets + 1] = bag end
  end
  if clump and clump.alive then targets[#targets + 1] = clump end
  if lilSnake and lilSnake.alive then
    for _, target in ipairs(lilSnake:getTargets()) do
      targets[#targets + 1] = target
    end
  end
  if bacteria and bacteria.alive then
    for _, target in ipairs(bacteria:getTargets()) do
      targets[#targets + 1] = target
    end
  end
  if geometric then
    View.addPartTargets(targets, 'geometric', geometric:getTargets(), geometric:getTargets())
  end
  if stuffing and stuffing.alive then targets[#targets + 1] = stuffing end
  if peeler and peeler.alive then
    View.addPartTargets(targets, 'peeler', peeler:getTargets(), peeler:getTargets())
  end
  if View.sogface and View.sogface.alive then targets[#targets + 1] = View.sogface end
  if View.sogface then -- its Soggy minions can be shot too (same tables every call)
    View.addPartTargets(targets, 'soggy', View.sogface:getSoggyTargets(), View.sogface:getSoggyTargets())
  end
  if View.dummy and View.dummy.alive then targets[#targets + 1] = View.dummy end
  if View.big_boned and View.big_boned.alive then
    View.addPartTargets(targets, 'bigBoned', View.big_boned:getTargets(),
      View.big_boned:getTargets())
  end
  return targets
end

local function damageTarget(target, amount, source)
  if not target.alive then
    return
  end
  if target.takeDamage then
    target:takeDamage(amount, source)
    return
  end
  target.health = math.max(0, target.health - amount)
  if target.health == 0 then
    target.alive = false
  end
end

View.livingTargets, View.damage = getLivingRoomTargets, damageTarget -- for View.reflectHit

local function damageRoom(amount, centerX, centerY, radius, fractionOfHealth)
  for _, target in ipairs(getLivingRoomTargets()) do
    local dx, dy = target.x - centerX, target.y - centerY
    if not radius or dx * dx + dy * dy <= radius * radius then
      local damage = amount
      if fractionOfHealth then
        damage = (target.maxHealth or target.health) * fractionOfHealth
      end
      damageTarget(target, damage)
    end
  end
end

-- What bros.lua needs from the game.
function View.broContext()
  return {
    player = player,
    canDonate = not isPickingUpItem and player.stats.health > 0,
    addPickup = View.addFloorPickup,
    findSpot = function(x, y)
      local wall = (world.wall or 0) + 24
      x = math.max(wall, math.min(world.width - wall, x))
      y = math.max(wall, math.min(world.height - wall, y))
      return View.Pickups.findOpenSpot(x, y, Rooms.solidRects(currentRoom.layout))
    end,
    spawnItem = function(pool, x, y)
      if items:spawn(items:getPoolItem(pool).id, x, y) then
        items.active[#items.active].needsExit = true -- step away, then walk into it
      end
    end,
    puff = function(x, y) View.fx:steamPuff(x, y) end,
    blood = View.addBloodBurst,
    pushOut = function(entity) View.pushOutOfSolids(entity, world.solidObstacles) end,
    onPaid = function(stat)
      if stat ~= 'dollars' or not View.playDollarSound() then
        View.playPickupSound()
      end
      items.statNotifications[#items.statNotifications + 1] = {
        x = player.x, y = player.y - 32, statKey = stat,
        text = stat == 'dollars' and '-$1' or '-1 FLAME',
        positive = false, timer = 1.35, delay = 0,
      }
    end,
  }
end

-- Every list of enemy shots in the room. Acid and Stuffing shots are managed here; other
-- enemy and boss modules are checked for a shot list under one of these field names.
View.SHOT_LIST_FIELDS = { 'projectiles', 'tears', 'shots', 'bullets' }

function View.enemyShotLists()
  local lists, listed = { acidProjectiles }, { [acidProjectiles] = true }
  local function addFrom(owner)
    if not owner then
      return
    end
    for _, field in ipairs(View.SHOT_LIST_FIELDS) do
      local list = owner[field]
      if type(list) == 'table' and not listed[list] then
        listed[list] = true
        lists[#lists + 1] = list
      end
    end
  end
  addFrom(stuffing)
  addFrom(peeler)
  addFrom(clump)
  addFrom(lilSnake)
  addFrom(geometric)
  addFrom(View.sogface)
  addFrom(View.big_boned)
  addFrom(View.dummy)
  for _, enemy in ipairs(enemies) do
    addFrom(enemy)
  end
  return lists
end

function View.getOptionalItemSfx(name)
  local cacheKey, path
  if name == 'microwave_ding' then
    cacheKey, path = 'microwaveDing', 'resources/sfx/microwave_ding.wav'
  elseif name == 'microwave_wave' then
    cacheKey, path = 'microwaveWave', 'resources/sfx/microwave_wave.wav'
  else
    return nil
  end
  local source = extraSfx[cacheKey]
  if source == false then
    return nil
  end
  if source then
    return source
  end
  if not love.filesystem.getInfo(path) then
    return nil
  end
  local loaded, result = pcall(love.audio.newSource, path, 'static')
  if not loaded then
    print('Could not load ' .. path .. ': ' .. tostring(result))
    extraSfx[cacheKey] = false
    return nil
  end
  extraSfx[cacheKey] = registerSfxSource(result)
  return extraSfx[cacheKey]
end

function View.playItemSound(name)
  local source = View.getOptionalItemSfx(name)
  if not source then
    return false
  end
  source:stop()
  source:play()
  return true
end

function View.fxContext()
  return {
    player = player,
    playSound = View.playItemSound,
    hasBuh = View.owns(View.ITEM.MR_BUH),
    hasGarlic = View.owns(View.ITEM.GARLIC),
    hasTeddyBear = View.owns(View.ITEM.TEDDY_BEAR),
    reflectShot = function(dirX, dirY) -- Playdough Shield
      local shot = SweatProjectile.new(player.x, player.y, dirX, dirY,
        player.velocityX, player.velocityY)
      if shot then
        shot.maxRange = player:getRange()
        View.assignSweatTier(shot)
        local length = math.max(1e-6, math.sqrt(dirX * dirX + dirY * dirY))
        shot.aimX, shot.aimY = dirX / length, dirY / length -- the aim, without momentum
        sweatProjectiles[#sweatProjectiles + 1] = shot
      end
    end,
    enemyShots = View.enemyShotLists,
    targets = getLivingRoomTargets,
    damage = damageTarget,
    bounds = {
      left = (world.wall or 0) + 16, right = world.width - (world.wall or 0) - 16,
      top = (world.wall or 0) + 16, bottom = world.height - (world.wall or 0) - 16,
    },
    pushOut = function(entity) View.pushOutOfSolids(entity, world.solidObstacles) end,
  }
end

-- The pool the current room's pedestals come from.
function View.roomItemPool()
  if currentRoom.shop then
    return 'shop'
  elseif currentRoom.cultistDeal then
    return 'cultistdeal'
  elseif currentRoom.secret then
    return 'secret'
  elseif currentRoom.itemRoom then
    return 'itemroom'
  end
  return 'boss' -- boss rewards and anything lying in an ordinary room
end

-- The current room's pedestal offers (bought ones included, so their stands stay).
function View.roomOffers()
  if currentRoom and currentRoom.shop then
    return shopOffers
  elseif currentRoom and currentRoom.cultistDeal then
    return { cultistOffer }
  end
  return nil
end

-- Mom's Oven Mitts: every collectible pedestal in the room (floor items, including a
-- swapped-out active, plus unbought shop and Cultist Deal offers) becomes a new item
-- from the room's pool. Returns false if there was nothing to reroll.
function View.rerollPedestals()
  if not currentRoom then
    return false
  end
  local pool = View.roomItemPool()
  local count = 0
  local function reroll(pedestal)
    pedestal.definition = items:getPoolItem(pool)
    View.fx:steamPuff(pedestal.x, pedestal.baseY)
    count = count + 1
  end
  for _, pedestal in ipairs(items.active) do
    reroll(pedestal)
    -- A brand-new item: full charge, and it can't be grabbed from underfoot.
    pedestal.charge, pedestal.dropped, pedestal.grace = nil, nil, nil
    pedestal.needsExit = true
  end
  for _, offer in ipairs(shopOffers or {}) do
    if not offer.purchased then
      reroll(offer)
    end
  end
  if cultistOffer and not cultistOffer.purchased then
    reroll(cultistOffer)
  end
  return count > 0
end

function activateHeldItem()
  local definition = items and items.heldActive
  if not definition or items.cooldownRemaining > 0 or gameState ~= 'playing'
      or isPickingUpItem then
    return false
  end

  local successful = false
  if definition.activeAction == 'molotov' then
    local directions = {
      left = { -1, 0 },
      right = { 1, 0 },
      up = { 0, -1 },
      down = { 0, 1 },
    }
    local direction = directions[player.facing]
    activeFireZones[#activeFireZones + 1] = {
      x = player.x + direction[1] * 140,
      y = player.y + direction[2] * 140,
      radius = 92,
      timer = 6,
      tickTimer = 0,
    }
    successful = true
  elseif definition.activeAction == 'microwave' then
    local ding = View.getOptionalItemSfx('microwave_ding')
    local delay = ding and ding:getDuration() or 0.28
    if type(delay) ~= 'number' or delay <= 0 then delay = 0.28 end
    if ding then
      ding:stop()
      ding:play()
    end
    View.fx:queueSound('microwave_wave', delay)
    View.fx:addRing(player.x, player.y, 'microwave',
      math.max(world.width, world.height) * 0.55, 0.65)
    local damage = player:getDamage()
    damageRoom(3 * damage, 0, 0)
    for _, target in ipairs(getLivingRoomTargets()) do
      if target.alive then
        View.fx:applyBurn(target, 5, 0.75, 0.20 * damage)
      end
    end
    successful = true
  elseif definition.activeAction == 'oven_mitts' then
    successful = View.rerollPedestals()
    if not successful then -- nothing to reroll: the charge is kept
      View.Sfx.play('oven_mitts_hiss')
      View.fx:steamPuff(player.x, player.y - 20)
    end
  elseif definition.activeAction == 'duality' then
    if love.filesystem.getInfo('resources/sfx/glass_shatter.wav') then
      local loaded, source = pcall(love.audio.newSource,
        'resources/sfx/glass_shatter.wav', 'static')
      if loaded and source then
        source = registerSfxSource(source)
        source:stop()
        source:play()
      else
        print('Could not load resources/sfx/glass_shatter.wav: ' .. tostring(source))
      end
    else
      print('Missing sound effect: resources/sfx/glass_shatter.wav')
    end
    items:consumeHeldActive(14)
    successful = items:rerollPassiveInventory(player, player.x, player.y)
  elseif definition.activeAction == 'snowman' then
    snowmanArmedTimer = 8
    successful = true
  elseif definition.activeAction == 'bread' then
    if math.random() < 0.5 then
      player.stats.health = player.stats.maxHealth
      player.damageInvulnerabilityTimer = math.max(player.damageInvulnerabilityTimer, 5)
    else
      -- Losing the last heart leaves no hearts (die in one hit) for the rest of the floor.
      player.stats.health = player.stats.health - 20
      if player.stats.health <= 0 then
        player.stats.health = View.FRAGILE_HP
      end
    end
    successful = true
  elseif definition.activeAction == 'lollipop' then
    successful = View.fx:startLollipop(player)
  elseif definition.activeAction == 'ice_cream' then
    successful = View.fx:startIceCream(player)
  elseif definition.activeAction == 'hand_mirror' then
    successful = View.fx:startMirror(player)
  elseif definition.activeAction == 'mallet' then
    local radius = 190
    local radiusSquared = radius * radius
    triggerScreenShake(12, 0.25)
    View.Sfx.play('flame_explode')
    View.fx:addRing(player.x, player.y, 'earthquake', radius, 0.36)
    View.fx:clearShotsWithin(View.fxContext(), player.x, player.y, radius)
    for _, target in ipairs(enemies) do
      if target.alive then
        local dx, dy = target.x - player.x, target.y - player.y
        local distanceSquared = dx * dx + dy * dy
        if distanceSquared <= radiusSquared then
          local distance = math.sqrt(distanceSquared)
          if distance < 1 then
            dx, dy, distance = 0, -1, 1
          end
          View.fx:launch(target, dx / distance, dy / distance, 560, 0.24)
        end
      end
    end
    for _, target in ipairs(getLivingRoomTargets()) do
      if target.alive then
        View.fx:applyStun(target, 2.5)
      end
    end
    successful = true
  end

  if successful then
    items.cooldownRemaining = definition.cooldown or 0
  end
  return successful
end

function updateActiveEffects(dt)
  View.updateTrashBags(dt)
  View.fx:update(dt, View.fxContext())
  if currentRoom and currentRoom.shop then
    for _, entry in ipairs(currentRoom.pickupStock or {}) do -- Credit Card: halve stock prices
      entry.basePrice = entry.basePrice or entry.price
      entry.price = View.shopPrice(entry.basePrice)
    end
  end
  if currentRoom and currentRoom.shop and currentRoom.shopkeeperReact
      and currentRoom.shopkeeperReact < View.SHOPKEEPER_REACT_TIME then
    currentRoom.shopkeeperReact = currentRoom.shopkeeperReact + dt
  end
  View.flames:update(dt, {
    player = player,
    walls = currentRoom and currentRoom.layout.walls,
    targets = getLivingRoomTargets,
    damage = damageTarget,
    bounds = {
      left = (world.wall or 0) + 16, right = world.width - (world.wall or 0) - 16,
      top = (world.wall or 0) + 16, bottom = world.height - (world.wall or 0) - 16,
    },
    onExplode = function(x, y)
      triggerScreenShake(10)
      View.secrets:burnAt(currentRoom, x, y, View.flames.BLAST_RADIUS * 0.8, world)
      View.Bros:explode(currentRoom, x, y, View.flames.BLAST_RADIUS * 0.8, View.broContext())
    end,
  })
  View.secrets:update(dt, rooms, currentRoom, doorsLocked, world, function(secretId)
    seenRooms[secretId] = true
    local secretRoom = rooms[secretId]
    if secretRoom and not secretRoom.secretJinglePlayed then
      secretRoom.secretJinglePlayed = true
      if View.Sfx.play('enter_secret_room') then
        View.updateMusicDuck(0)
      end
    end
  end)

  snowmanArmedTimer = math.max(0, snowmanArmedTimer - dt)
  for index = #activeFireZones, 1, -1 do
    local fire = activeFireZones[index]
    fire.timer = fire.timer - dt
    fire.tickTimer = fire.tickTimer - dt
    while fire.tickTimer <= 0 and fire.timer > 0 do
      damageRoom(player:getDamage() * 0.25, fire.x, fire.y, fire.radius)
      fire.tickTimer = fire.tickTimer + 0.6
    end
    if fire.timer <= 0 then
      table.remove(activeFireZones, index)
    end
  end

  if snowmanFamiliarTimer > 0 then
    snowmanFamiliarTimer = math.max(0, snowmanFamiliarTimer - dt)
    snowmanShotTimer = snowmanShotTimer - dt
    if snowmanShotTimer <= 0 then
      local target, nearestDistance
      for _, candidate in ipairs(getLivingRoomTargets()) do
        local dx, dy = candidate.x - player.x, candidate.y - player.y
        local distance = dx * dx + dy * dy
        if distance <= 420 * 420 and (not nearestDistance or distance < nearestDistance) then
          target, nearestDistance = candidate, distance
        end
      end
      if target then damageTarget(target, 5) end
      snowmanShotTimer = 0.7
    end
  end
end

function drawActiveEffects(camera)
  View.flames:draw(camera, renderer)
  love.graphics.setColor(0.98, 0.35, 0.08, 0.42)
  for _, fire in ipairs(activeFireZones) do
    local pulse = 0.85 + math.sin(love.timer.getTime() * 12) * 0.15
    love.graphics.circle(
      'fill',
      math.floor(fire.x - camera.x),
      math.floor(fire.y - camera.y),
      fire.radius * pulse
    )
    love.graphics.setColor(1, 0.75, 0.18, 0.75)
    love.graphics.circle('line', math.floor(fire.x - camera.x), math.floor(fire.y - camera.y), fire.radius * pulse)
    love.graphics.setColor(0.98, 0.35, 0.08, 0.42)
  end
  if player.temporaryPlatform and player.temporaryPlatform.timer > 0 then
    local platform = player.temporaryPlatform
    love.graphics.setColor(0.55, 0.72, 0.76, 0.72)
    love.graphics.ellipse(
      'fill',
      math.floor(platform.x - camera.x),
      math.floor(platform.y - camera.y + 15),
      platform.radius,
      platform.radius * 0.38
    )
    love.graphics.setColor(0.85, 0.94, 0.95, 0.9)
    love.graphics.ellipse(
      'line',
      math.floor(platform.x - camera.x),
      math.floor(platform.y - camera.y + 15),
      platform.radius,
      platform.radius * 0.38
    )
  end
  if snowmanFamiliarTimer > 0 then
    love.graphics.setColor(0.82, 0.94, 1, 0.9)
    love.graphics.circle('fill', math.floor(player.x - camera.x + 44), math.floor(player.y - camera.y - 38), 12)
    love.graphics.circle('fill', math.floor(player.x - camera.x + 44), math.floor(player.y - camera.y - 18), 16)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function love.quit()
  if currentRoom and (gameState == 'playing' or gameState == 'paused' or gameState == 'boss_intro'
      or gameState == 'room_transition' or gameState == 'debug_spawner') then
    local saved, saveError = saveRun()
    if not saved then
      print('Save failed: ' .. tostring(saveError))
    end
  end
end

local function captureGameplayPauseFrame()
  if not mainMenu or not world then
    return
  end

  local width, height = love.graphics.getDimensions()
  if not mainMenu.pauseFrameCanvas or mainMenu.pauseFrameCanvas:getWidth() ~= width
      or mainMenu.pauseFrameCanvas:getHeight() ~= height then
    mainMenu.pauseFrameCanvas = love.graphics.newCanvas(width, height, { dpiscale = 1 })
  end

  local previousCanvas = love.graphics.getCanvas()
  love.graphics.setCanvas(mainMenu.pauseFrameCanvas)
  love.graphics.clear(0.055, 0.07, 0.08)

  local shakeX, shakeY = getScreenShakeOffset()
  local cameraX, cameraY = world.camera.x, world.camera.y
  local screenWidth, screenHeight = love.graphics.getDimensions()
  local letterboxX = View.ROOM_OFFSET_X
  local letterboxY = View.ROOM_OFFSET_Y
  world.camera.x = cameraX - shakeX - letterboxX
  world.camera.y = cameraY - shakeY - letterboxY
  drawWorld()
  items:draw(world.camera, View.roomOffers())
  drawActiveEffects(world.camera)
  drawSpecialRoomContents()
  for _, enemy in ipairs(enemies) do
    if enemy.kind == 'fly' or enemy.selfDrawn then
      enemy:draw(world.camera)
    else
      renderer:drawEnemy(enemy, world.camera)
    end
  end
  for _, projectile in ipairs(acidProjectiles) do
    renderer:drawAcidProjectile(projectile, world.camera)
  end
  for _, projectile in ipairs(sweatProjectiles) do
    renderer:drawSweatProjectile(projectile, world.camera)
  end
  for _, splash in ipairs(sweatSplashes) do
    renderer:drawSweatSplash(splash, world.camera)
  end
  renderer:drawClump(clump, world.camera)
  renderer:drawGeometric(geometric, world.camera)
  renderer:drawStuffing(stuffing, world.camera)
  renderer:drawPeeler(peeler, world.camera)
  if stuffing and stuffing.projectiles then
    for _, projectile in ipairs(stuffing.projectiles) do
      renderer:drawStuffingProjectile(projectile, world.camera)
    end
  end
  View.drawBonusPickups(world.camera)
  if lilSnake then
    lilSnake:draw(world.camera)
    renderer:drawViperProjectiles(lilSnake, world.camera)
  end
  if bacteria then
    bacteria:draw(world.camera)
  end
  if View.sogface then
    View.sogface:draw(world.camera)
  end
  if View.big_boned then
    renderer:drawBigBoned(View.big_boned, world.camera)
  end
  if View.dummy then
    View.dummy:draw(world.camera)
  end
  View.fx:drawUnder(world.camera, renderer, player,
    items.definitions[View.ITEM.TEDDY_BEAR] and items.definitions[View.ITEM.TEDDY_BEAR].image)
  if not View.hasRemote() then renderer:drawHeldShotgun(player, world.camera, true) end
  renderer:drawPlayer(player, world.camera)
  if not View.hasRemote() then renderer:drawHeldShotgun(player, world.camera, false) end
  View.fx:drawOver(world.camera, player,
    items.definitions[View.ITEM.LOLLIPOP] and items.definitions[View.ITEM.LOLLIPOP].image,
    items.definitions[View.ITEM.TEDDY_BEAR] and items.definitions[View.ITEM.TEDDY_BEAR].image,
    renderer)
  View.drawRemoteLayer(world.camera)
  renderer:drawFireFoam(player, world.camera, fireFoam.beam)
  if player.foamEquipped then
    renderer:drawFoamCharge(player, world.camera, fireFoam:chargeProgress())
  end
  renderer:drawStatNotifications(items, world.camera)
  world.camera.x, world.camera.y = cameraX, cameraY
  renderer:drawHud(player, items, rooms)
  renderer:drawActiveItem(items.heldActive, items.cooldownRemaining)
  renderer:drawMinimap(rooms, roomIndex, seenRooms, exploredRooms,
    View.owns(View.ITEM.BURNT_COMPASS), View.tabHeld())
  drawCultistChoiceOverlay()
  if currentRoom and (currentRoom.boss or currentRoom.debugBoss) then
    renderer:drawBossHealthBar(clump or lilSnake or bacteria or geometric or stuffing or peeler
      or View.sogface or View.big_boned or View.dummy)
  end
  if pickupNotification then
    renderer:drawPickupNotification(pickupNotification, pickupNotificationElapsed, pickupNotificationDuration)
  end
  love.graphics.setCanvas(previousCanvas)
  mainMenu.pauseCaptureDirty = false
end

function love.draw()
  -- Draw the game at its fixed canvas size, then fit that canvas to the window.
  love.graphics.setCanvas(View.canvas)
  View.drawFrame()
  if renderer then
    renderer:drawScreenFlash(View.screenFlash, View.CANVAS_WIDTH, View.CANVAS_HEIGHT)
  end
  love.graphics.setCanvas()
  View.present()
end

-- Everything inside the room (floor, walls, doors, items, enemies, projectiles, player),
-- without the HUD. Used for the live frame and for the transition snapshots.
function drawGameplayScene(shakeX, shakeY)
  local cameraX, cameraY = world.camera.x, world.camera.y
  world.camera.x = cameraX - shakeX - View.ROOM_OFFSET_X
  world.camera.y = cameraY - shakeY - View.ROOM_OFFSET_Y
  drawWorld()
  items:draw(world.camera, View.roomOffers())
  drawActiveEffects(world.camera)
  drawSpecialRoomContents()
  for _, enemy in ipairs(enemies) do
    if enemy.kind == 'fly' or enemy.selfDrawn then
      enemy:draw(world.camera)
    else
      renderer:drawEnemy(enemy, world.camera)
    end
  end
  for _, projectile in ipairs(acidProjectiles) do
    renderer:drawAcidProjectile(projectile, world.camera)
  end
  for _, projectile in ipairs(sweatProjectiles) do
    renderer:drawSweatProjectile(projectile, world.camera)
  end
  for _, splash in ipairs(sweatSplashes) do
    renderer:drawSweatSplash(splash, world.camera)
  end
  renderer:drawClump(clump, world.camera)
  renderer:drawGeometric(geometric, world.camera)
  renderer:drawStuffing(stuffing, world.camera)
  renderer:drawPeeler(peeler, world.camera)
  if stuffing and stuffing.projectiles then
    for _, projectile in ipairs(stuffing.projectiles) do
      renderer:drawStuffingProjectile(projectile, world.camera)
    end
  end
  View.drawBonusPickups(world.camera)
  if lilSnake then
    lilSnake:draw(world.camera)
    renderer:drawViperProjectiles(lilSnake, world.camera)
  end
  if bacteria then
    bacteria:draw(world.camera)
  end
  if View.sogface then
    View.sogface:draw(world.camera)
  end
  if View.big_boned then
    renderer:drawBigBoned(View.big_boned, world.camera)
  end
  if View.dummy then
    View.dummy:draw(world.camera)
  end
  View.fx:drawUnder(world.camera, renderer, player,
    items.definitions[View.ITEM.TEDDY_BEAR] and items.definitions[View.ITEM.TEDDY_BEAR].image)
  if not View.hasRemote() then renderer:drawHeldShotgun(player, world.camera, true) end
  renderer:drawPlayer(player, world.camera)
  if not View.hasRemote() then renderer:drawHeldShotgun(player, world.camera, false) end
  View.fx:drawOver(world.camera, player,
    items.definitions[View.ITEM.LOLLIPOP] and items.definitions[View.ITEM.LOLLIPOP].image,
    items.definitions[View.ITEM.TEDDY_BEAR] and items.definitions[View.ITEM.TEDDY_BEAR].image,
    renderer)
  View.drawRemoteLayer(world.camera)
  renderer:drawFireFoam(player, world.camera, fireFoam.beam)
  if player.foamEquipped then
    renderer:drawFoamCharge(player, world.camera, fireFoam:chargeProgress())
  end
  renderer:drawStatNotifications(items, world.camera)
  world.camera.x, world.camera.y = cameraX, cameraY
end

-- Renders the current room (no HUD, no shake) into `canvas`.
function View.captureScene(canvas)
  local previous = love.graphics.getCanvas()
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0.055, 0.07, 0.08, 1)
  drawGameplayScene(0, 0)
  if previous then
    love.graphics.setCanvas(previous)
  else
    love.graphics.setCanvas()
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- The slide: old room and new room side by side, panned by the eased offsets. The HUD
-- stays where it is, like the real game.
function View.drawRoomSlide()
  local raw = require('pixelgrid').raw
  local oldX, oldY, newX, newY = View.transition:getOffsets(View.CANVAS_WIDTH, View.CANVAS_HEIGHT)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.setBlendMode('alpha', 'premultiplied')
  raw.draw(View.sceneOld, oldX, oldY, 0, 1, 1)
  raw.draw(View.sceneNew, newX, newY, 0, 1, 1)
  love.graphics.setBlendMode('alpha', 'alphamultiply')
  renderer:drawHud(player, items, rooms)
  renderer:drawActiveItem(items.heldActive, items.cooldownRemaining)
  renderer:drawMinimap(rooms, roomIndex, seenRooms, exploredRooms,
    View.owns(View.ITEM.BURNT_COMPASS), View.tabHeld())
  if pickupNotification then
    renderer:drawPickupNotification(
      pickupNotification, pickupNotificationElapsed, pickupNotificationDuration)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

View.drawFrame = function()
  love.graphics.clear(0.055, 0.07, 0.08)

  -- Run-start black phase: nothing is drawn, not even the room.
  if gameState == 'run_start' then
    love.graphics.clear(0, 0, 0, 1)
    return
  end

  if gameState == 'opening_cutscene' and openingCutscene then
    local screenWidth, screenHeight = love.graphics.getDimensions()
    local videoWidth, videoHeight = openingCutscene:getDimensions()
    local scale = math.min(screenWidth / videoWidth, screenHeight / videoHeight)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(
      openingCutscene,
      (screenWidth - videoWidth * scale) / 2,
      (screenHeight - videoHeight * scale) / 2,
      0,
      scale,
      scale
    )
    love.graphics.setColor(0, 0, 0, 0.52)
    love.graphics.rectangle('fill', 0, screenHeight - 44, screenWidth, 44)
    love.graphics.setColor(1, 0.9, 0.78, 1)
    love.graphics.setFont(renderer.smallFont)
    love.graphics.printf('PRESS ANY KEY OR CLICK TO SKIP', 0, screenHeight - 32, screenWidth, 'center')
    return
  elseif gameState == 'cutscene_fallback' then
    local width, height = love.graphics.getDimensions()
    love.graphics.setColor(0.035, 0.022, 0.018, 1)
    love.graphics.rectangle('fill', 0, 0, width, height)
    love.graphics.setColor(1, 0.68, 0.28, 1)
    love.graphics.setFont(renderer.bigFont)
    love.graphics.printf('CUTSCENE TEMPLATE', 0, height * 0.44, width, 'center')
    love.graphics.setColor(0.82, 0.75, 0.62, 1)
    love.graphics.setFont(renderer.smallFont)
    love.graphics.printf('PRESS ANY KEY OR CLICK TO CONTINUE', 0, height * 0.56, width, 'center')
    return
  end

  if gameState == 'victory' then
    View.victoryScreen:draw(
      { title = mainMenu.titleFont, big = renderer.bigFont, small = renderer.smallFont },
      mainMenu.stageBackground, renderer.characterSelectArt)
    renderer:drawUnlockBanner(View.unlockBanner)
    return
  end

  if gameState == 'title' then
    mainMenu:draw(input)
    return
  end

  if gameState == 'character_select' then
    if bossDebugMenuOpen then
      renderer:drawBossDebugMenu(debugBosses, bossDebugSelection)
      return
    end
    local offsetX, offsetY = mainMenu:getTransitionOffset()
    love.graphics.push()
    love.graphics.translate(offsetX, offsetY)
    drawMenu()
    love.graphics.pop()
    mainMenu:drawTransitionOverlay(love.graphics.getWidth(), love.graphics.getHeight())
    return
  end

  if gameState == 'boss_intro' then
    renderer:drawBossIntro(bossIntroType, bossIntroTimer,
      View.sogface and View.sogface.variant or nil, View.BOSS_INTRO_DURATION, selectedCharacter)
    return
  end

  if gameState == 'floor_complete' then
    drawWorldFramed()
    love.graphics.setColor(0.95, 0.92, 0.82, 1)
    love.graphics.setFont(renderer.bigFont)
    love.graphics.printf('BASEMENT CLEARED', 0, love.graphics.getHeight() / 2 - 20, love.graphics.getWidth(), 'center')
    return
  end

  if gameState == 'floor_transition' then
    drawWorldFramed()
    renderer:drawFloorTransition(floorTransitionTimer,
      floorTransitionSoundDuration or floorTransitionDuration,
      floorTransitionFloorName, floorTransitionTargetIndex)
    return
  end

  if gameState == 'paused' then
    if mainMenu and mainMenu.pauseCaptureDirty then
      captureGameplayPauseFrame()
    end
    mainMenu:drawPause(input, items)
    return
  end

  -- Door slide: two room pictures panning across the screen. During the grace period
  -- that follows, the normal frame below is drawn (the room is simply frozen).
  if gameState == 'room_transition' and View.transition:isSliding() then
    View.drawRoomSlide()
    return
  end

  local shakeX, shakeY = getScreenShakeOffset()
  drawGameplayScene(shakeX, shakeY)

  renderer:drawHud(player, items, rooms)
  renderer:drawActiveItem(items.heldActive, items.cooldownRemaining)
  renderer:drawMinimap(rooms, roomIndex, seenRooms, exploredRooms,
    View.owns(View.ITEM.BURNT_COMPASS), View.tabHeld())
  drawCultistChoiceOverlay()
  if currentRoom and (currentRoom.boss or currentRoom.debugBoss) then
    renderer:drawBossHealthBar(clump or lilSnake or bacteria or geometric or stuffing or peeler
      or View.sogface or View.big_boned or View.dummy)
  end
  if pickupNotification then
    renderer:drawPickupNotification(
      pickupNotification,
      pickupNotificationElapsed,
      pickupNotificationDuration
    )
  end
  View.drawDeathOverlay()
  renderer:drawUnlockBanner(View.unlockBanner)
  if gameState == 'paused' then
    mainMenu:drawPause(input, items)
  elseif gameState == 'item_selector' then
    mainMenu:drawItemSelector(items)
  elseif gameState == 'debug_spawner' then
    renderer:drawDebugSpawner(View.debugSpawner)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

local function logFullscreenColorState(label)
  local width, height, flags = love.window.getMode()
  local fullscreen, fullscreenType = love.window.getFullscreen()
  local activeCanvas = love.graphics.getCanvas()
  local canvasDescription = 'default framebuffer'

  local function describeCanvas(canvas)
    local canvasWidth, canvasHeight = canvas:getDimensions()
    return string.format(
      '%dx%d (%s)',
      canvasWidth,
      canvasHeight,
      tostring(canvas:getFormat())
    )
  end

  if type(activeCanvas) == 'table' then
    local descriptions = {}
    for index, canvas in ipairs(activeCanvas) do
      descriptions[index] = describeCanvas(canvas)
    end
    canvasDescription = 'canvases: ' .. table.concat(descriptions, ', ')
  elseif activeCanvas then
    canvasDescription = describeCanvas(activeCanvas)
  end

  local dpiScale = love.window.getDPIScale and love.window.getDPIScale() or 'unavailable'
  local graphicsWidth, graphicsHeight = love.graphics.getDimensions()
  local red, green, blue, alpha = love.graphics.getColor()
  local clearRed, clearGreen, clearBlue, clearAlpha = love.graphics.getBackgroundColor()
  local blendMode, alphaMode = love.graphics.getBlendMode()
  print(string.format(
    '[display color audit: %s] mode=%dx%d graphics=%dx%d dpiScale=%s fullscreen=%s type=%s fullscreenFlag=%s borderless=%s canvas=%s drawColor=%.3f,%.3f,%.3f,%.3f clearColor=%.3f,%.3f,%.3f,%.3f blend=%s alphaMode=%s',
    label,
    width,
    height,
    graphicsWidth,
    graphicsHeight,
    tostring(dpiScale),
    tostring(fullscreen),
    tostring(fullscreenType),
    tostring(flags and flags.fullscreen),
    tostring(flags and flags.borderless),
    canvasDescription,
    red,
    green,
    blue,
    alpha,
    clearRed,
    clearGreen,
    clearBlue,
    clearAlpha,
    tostring(blendMode),
    tostring(alphaMode)
  ))
end

-- Debug spawner (F6, DEBUG_KEYS only): puts the chosen thing in the current room.
View.debugSpawner = require('debug_spawner').new(debugBosses)

function View.closeDebugSpawner()
  resumePausedAudio()
  gameState = 'playing'
end

function View.openDebugSpawner()
  View.debugSpawner:open(items.definitions)
  pauseGameAudio()
  gameState = 'debug_spawner'
end

function View.debugBros(kinds)
  local ctx = View.broContext()
  local solids = Rooms.solidRects(currentRoom.layout)
  if currentRoom.shop and not currentRoom.shopkeeperGone then
    solids[#solids + 1] = View.shopkeeperRect(currentRoom)
  end
  local function clear(x, y)
    -- Far enough from Matthew that he isn't charged the moment the menu closes.
    if (x - player.x) ^ 2 + (y - player.y) ^ 2 < 90 ^ 2 then return false end
    for _, bro in ipairs(currentRoom.bros or {}) do
      if (x - bro.homeX) ^ 2 + (y - bro.homeY) ^ 2 < 100 ^ 2 then return false end
    end
    local margin = world.wall + 60
    return x >= margin and x <= world.width - margin
      and y >= margin and y <= world.height - margin
  end
  for _, kind in ipairs(kinds) do
    local spotX, spotY
    for radius = 130, 520, 65 do
      for step = 0, 11 do
        local angle = step / 12 * math.pi * 2
        local x, y = View.Pickups.findOpenSpot(
          player.x + math.cos(angle) * radius, player.y + math.sin(angle) * radius, solids)
        if clear(x, y) then
          spotX, spotY = x, y
          break
        end
      end
      if spotX then break end
    end
    if not spotX then
      spotX, spotY = ctx.findSpot(world.width / 2, world.height / 2)
    end
    View.Bros.add(currentRoom, kind, math.floor(spotX + 0.5), math.floor(spotY + 0.5))
  end
end

function View.debugDrop(kind, count)
  local ctx = View.broContext()
  local solids = Rooms.solidRects(currentRoom.layout)
  -- A row under Matthew (above him near the bottom wall), so nothing is grabbed at once.
  local rowY = player.y + 90
  if rowY > world.height - world.wall - 40 then rowY = player.y - 90 end
  for index = 1, count do
    local offsetX = ((index - 1) % 5 - 2) * 48
    local offsetY = math.floor((index - 1) / 5) * 40
    local x, y = ctx.findSpot(player.x + offsetX, rowY + offsetY)
    x, y = View.Pickups.findOpenSpot(x, y, solids)
    View.addFloorPickup(kind, x, y)
    solids[#solids + 1] = { x = x - 8, y = y - 8, width = 16, height = 16 }
  end
end

function View.debugItem(id)
  local x, y = View.broContext().findSpot(player.x, player.y - 100)
  if items:spawn(id, x, y) then
    items.active[#items.active].needsExit = true -- walk into it to collect
  end
end

-- Replaces whatever is fighting in this room with one boss, skipping the intro splash.
-- room.debugBoss keeps the fight out of floor wins, stats and unlocks.
function View.debugBoss(boss)
  currentRoom.debugBoss = true
  currentRoom.cleared = false
  currentRoom.bossType = boss.type
  currentRoom.enemies = { { type = boss.type } }
  doorsLocked = true
  for _, door in pairs(currentRoom.doors or {}) do
    door.locked = true
  end
  bossDefeated = false
  roomRewardSpawned = true -- no free boss item from a debug fight
  ladder = nil
  View.victoryExit = nil
  bossDeathParticles = {}
  acidProjectiles = {}
  sweatProjectiles = {}
  sweatSplashes = {}
  activeFireZones = {}
  spawnRoomEnemies(currentRoom)
  -- Start Matthew near the bottom wall so he isn't standing inside the boss.
  player.x, player.y = world.width / 2, world.height - View.ENTRY_OFFSET
  player.velocityX, player.velocityY = 0, 0
  world.solidObstacles = Rooms.solidRects(currentRoom.layout)
  world.floorHoles = currentRoom.layout.floorHoles or {}
  View.pushOutOfSolids(player, world.solidObstacles)
  if clump then
    clump:placeFromEntry(player.x, player.y, world)
  end
  renderer:updateBossHealth(clump or lilSnake or bacteria or geometric or stuffing or peeler
    or View.sogface or View.big_boned or View.dummy, 0)
  hardStopMusicSources()
  restoreBossMusicVolumes()
  bossFightMusic:play()
end

function View.debugSpawn(entry)
  if not (DEBUG_KEYS and currentRoom) then return end
  View.closeDebugSpawner()
  if entry.action == 'bro' then
    View.debugBros(entry.kinds)
  elseif entry.action == 'drop' then
    View.debugDrop(entry.kind, entry.count)
  elseif entry.action == 'grant' then
    for _ = 1, entry.count do
      View.Pickups.give(player.stats, entry.kind)
    end
  elseif entry.action == 'item' then
    View.debugItem(entry.id)
  elseif entry.action == 'boss' then
    View.debugBoss(entry.boss)
  end
end

function View.debugSpawnerAction(action, entry)
  if action == 'close' then
    View.closeDebugSpawner()
  elseif action == 'spawn' then
    View.debugSpawn(entry)
  end
end

function love.resize(width, height)
  updateCameraSize()
  if gameState == 'playing' then
    player:update(0, input, world)
  end
  logFullscreenColorState(string.format(
    'resize callback %dx%d',
    width or love.graphics.getWidth(),
    height or love.graphics.getHeight()
  ))
end

function love.keypressed(key)
  -- Before the fullscreen key: "f" is a letter in the spawner's item search.
  if gameState == 'debug_spawner' and key ~= 'f11' then
    View.debugSpawnerAction(View.debugSpawner:keypressed(key))
    return
  end

  if key == 'f' or key == 'f11' then
    logFullscreenColorState('before fullscreen toggle')
    View.toggleFullscreen()
    logFullscreenColorState('after fullscreen toggle')
    return
  end

  if gameState == 'opening_cutscene' or gameState == 'cutscene_fallback' then
    finishOpeningCutscene()
    return
  end

  if gameState == 'item_selector' then
    local action = mainMenu:itemSelectorKeypressed(key, items, player)
    if action == 'close' then
      resumePausedAudio()
      gameState = 'playing'
    end
    return
  end

  if gameState == 'paused' then
    if mainMenu.pendingBinding then
      mainMenu:pauseKeypressed(key, input)
    elseif key == 'p' then
      resumePausedAudio()
      gameState = 'playing'
    elseif key == 'escape' and mainMenu.pauseScreen == 'main'
        and mainMenu.backInputCooldown <= 0 then
      mainMenu.backInputCooldown = 0.28
      menuCancelSound:stop()
      menuCancelSound:play()
      resumePausedAudio()
      gameState = 'playing'
    else
      local action = mainMenu:pauseKeypressed(key, input)
      if action == 'resume' then
        resumePausedAudio()
        gameState = 'playing'
      elseif action == 'quit_to_title' then
        local saved, saveError = saveRun()
        if not saved then
          mainMenu.message = 'Save failed: ' .. tostring(saveError)
          print(mainMenu.message)
        end
        bossIntroMusic:stop()
        bossFightMusic:stop()
        View.stopBossDefeatMusic()
        stopBasementMusic(false)
        View.stopFloorTrackMusic(false)
        backgroundMusic:stop()
        gameState = 'title'
        mainMenu:resetNavigation('main')
        mainMenu.selection = 1
        mainMenu.cursorY = 0
      end
    end
    return
  end

  if gameState == 'victory' then
    View.leaveVictory(View.victoryScreen:keypressed(key))
    return
  end

  if gameState == 'game_over' then
    if key == 'r' then
      View.restartFromDeath()
    end
    return
  end

  if gameState == 'playing' and (key == 'p' or key == 'escape') then
    mainMenu:openPause()
    pauseGameAudio()
    gameState = 'paused'
    return
  end

  if DEBUG_KEYS and gameState == 'playing' and key == 'f6' then
    View.openDebugSpawner()
    return
  end

  if DEBUG_KEYS and gameState == 'playing' and key == 'f7' then
    mainMenu:openItemSelector(items)
    pauseGameAudio()
    gameState = 'item_selector'
    return
  end

  if DEBUG_KEYS and gameState == 'playing' and key == 'f8' then
    local nextFloorIndex = world.floorIndex % #FLOOR_TYPES + 1
    local loaded, loadError = loadFloor(nextFloorIndex)
    if not loaded then
      print('Unable to load debug floor: ' .. tostring(loadError))
    end
    return
  end

  if gameState == 'cultist_choice' then
    if key == '1' then
      chooseCultistPrice()
    elseif key == 'escape' then
      cultistChoiceActive = false
      gameState = 'playing'
    end
    return
  end

  if gameState == 'title' then
    local action = mainMenu:keypressed(key)
    if action == 'new_game' then
      beginNewRunSelection()
    elseif action == 'continue_run' then
      local loaded, loadError = continueRun()
      if not loaded then
        mainMenu.message = tostring(loadError)
        print(mainMenu.message)
      end
    elseif action == 'quit' then
      love.event.quit()
    end
    return
  end

  if gameState == 'character_select' then
    if bossDebugMenuOpen then
      if key == 'f7' or key == 'escape' or key == 'backspace' then
        bossDebugMenuOpen = false
      elseif key == 'up' or key == 'w' then
        bossDebugSelection = (bossDebugSelection - 2) % #debugBosses + 1
        menuSwitchSound:stop()
        menuSwitchSound:play()
      elseif key == 'down' or key == 's' then
        bossDebugSelection = bossDebugSelection % #debugBosses + 1
        menuSwitchSound:stop()
        menuSwitchSound:play()
      elseif key == 'return' or key == 'space' then
        startBossDebug(debugBosses[bossDebugSelection].type)
      end
    elseif DEBUG_KEYS and key == 'f7' then
      bossDebugMenuOpen = true
      bossDebugSelection = 1
    elseif key == 'escape' or key == 'backspace' then
      if mainMenu:back() then
        gameState = 'title'
      end
    elseif key == 'left' or key == 'a' then
      changeCharacter(-1)
    elseif key == 'right' or key == 'd' then
      changeCharacter(1)
    elseif key == 'return' or key == 'space' then
      startGame()
    end
    return
  end

  if gameState == 'boss_intro' then
    if key == 'return' or key == 'kpenter' then
      View.endBossIntro() -- skip the splash
    end
    return
  end

  -- Interactions are locked during door transitions (and every other non-play state).
  if gameState ~= 'playing' then
    return
  end

  if key == input.bindings.interact or key == 'return' then
    if tryShopPurchase() or tryCultistOffer() or View.trySearchCouch() then
      return
    end
  end

  if key == 'q' then
    activateHeldItem()
    return
  end

  if key == 'e' then -- only E: Shift is left free (e.g. Win+Shift+S screenshots)
    if not isPickingUpItem then
      View.flames:place(player)
    end
    return
  end

end

-- drawWorld() for screens that don't go through the gameplay camera: puts the
-- room at its place inside the canvas so the wall frame fills the 16:9 box.
function drawWorldFramed()
  local camera = world.camera
  local savedX, savedY = camera.x, camera.y
  camera.x, camera.y = -View.ROOM_OFFSET_X, -View.ROOM_OFFSET_Y
  drawWorld()
  camera.x, camera.y = savedX, savedY
end

-- Draws the box sprite over a wall rectangle: one box per tile cell, scaled to the cell.
-- The wall rectangles are whole tiles, so a 64 px tile is a clean 2x of the 32 px art.
-- The cell size is rect / count, so an odd-sized block still gets evenly sized boxes
-- (the scale then follows the cell). Only drawing: collision uses the rectangle itself.
function View.drawBoxBlock(image, rect, tileSize)
  local columns = math.max(1, math.floor(rect.width / tileSize + 0.5))
  local rows = math.max(1, math.floor(rect.height / tileSize + 0.5))
  local cellWidth, cellHeight = rect.width / columns, rect.height / rows
  local scaleX, scaleY = cellWidth / image:getWidth(), cellHeight / image:getHeight()
  love.graphics.setColor(1, 1, 1, 1)
  for column = 0, columns - 1 do
    for row = 0, rows - 1 do
      love.graphics.draw(image, rect.x + column * cellWidth, rect.y + row * cellHeight,
        0, scaleX, scaleY)
    end
  end
end

function drawWorld()
  local camera = world.camera
  local tileSize = world.tileSize

  love.graphics.push()
  love.graphics.translate(-camera.x, -camera.y)

  local isShop = currentRoom and currentRoom.shop
  local isCultistDeal = currentRoom and currentRoom.cultistDeal
  local palette = FLOOR_PALETTES[world.floorType] or FLOOR_PALETTES.basement
  local baseRed = isShop and 0.16 or isCultistDeal and 0.13 or palette.base[1]
  local baseGreen = isShop and 0.22 or isCultistDeal and 0.08 or palette.base[2]
  local baseBlue = isShop and 0.12 or isCultistDeal and 0.16 or palette.base[3]
  local floorType = world.floorType
  local openAir = View.Outdoors.isOpenAir(floorType) -- no perimeter walls: floor shows to the edge
  love.graphics.setColor(baseRed, baseGreen, baseBlue)
  if openAir then
    love.graphics.rectangle('fill', -View.ROOM_OFFSET_X - 64, -View.ROOM_OFFSET_Y - 64,
      View.CANVAS_WIDTH + 128, View.CANVAS_HEIGHT + 128)
  else
    love.graphics.rectangle('fill', 0, 0, world.width, world.height)
  end

  local animationTime = love.timer.getTime()
  if floorType == 'sky' then
    View.Outdoors.drawSkyGlow(world, animationTime)
    for index = 1, 8 do
      local cloudX = (index * 183 + animationTime * 12 - camera.x * 0.3) % (world.width + 240) - 120
      local cloudY = 100 + (index * 137) % (world.height - 200)
      if cloudImage then
        local cloudWidth, cloudHeight = cloudImage:getDimensions()
        local targetWidth = 150 + (index * 37) % 90
        local cloudScale = targetWidth / cloudWidth
        love.graphics.setColor(1, 1, 1, 0.6)
        love.graphics.draw(cloudImage, cloudX, cloudY, 0,
          (index % 2 == 0 and -1 or 1) * cloudScale, cloudScale,
          cloudWidth / 2, cloudHeight / 2)
      else
        love.graphics.setColor(0.8, 0.91, 1, 0.28)
        love.graphics.ellipse('fill', cloudX, cloudY, 96, 24)
        love.graphics.circle('fill', cloudX - 42, cloudY - 10, 25)
        love.graphics.circle('fill', cloudX + 32, cloudY - 14, 32)
      end
    end
  end

  local floorTileImage = floorTileImages[floorType]
  if floorTileImage then
    -- Base tile first, tinted for special rooms, then the room's decals on top.
    local tint = { 1, 1, 1 }
    if isShop then
      tint = { 1, 0.82, 0.55 }
    elseif isCultistDeal then
      tint = { 0.85, 0.5, 0.8 }
    end
    local imageWidth, imageHeight = floorTileImage:getDimensions()
    local scaleX, scaleY = tileSize / imageWidth, tileSize / imageHeight
    love.graphics.setColor(tint[1], tint[2], tint[3], 1)
    local reach = openAir and tileSize or 0 -- open air: tiles run on past the room's edge
    for y = -reach, world.height - 1 + reach, tileSize do
      for x = -reach, world.width - 1 + reach, tileSize do
        love.graphics.draw(floorTileImage, x, y, 0, scaleX, scaleY)
      end
    end
    for _, decal in ipairs(getRoomDecals(currentRoom)) do
      local decalWidth, decalHeight = decal.image:getDimensions()
      love.graphics.setColor(1, 1, 1, decal.alpha)
      love.graphics.draw(
        decal.image,
        decal.x + tileSize / 2,
        decal.y + tileSize / 2,
        0,
        (decal.flip and -1 or 1) * tileSize / decalWidth,
        tileSize / decalHeight,
        decalWidth / 2,
        decalHeight / 2
      )
    end
    love.graphics.setColor(1, 1, 1, 1)
    if floorType == 'roof' then
      View.Outdoors.drawWind(world, animationTime)
    end
  else
    for x = 0, world.width, tileSize do
      for y = 0, world.height, tileSize do
        local alternating = (x / tileSize + y / tileSize) % 2 == 0
        if isShop then
          love.graphics.setColor(0.25 + (alternating and 0.03 or 0), 0.18, 0.08, 1)
        elseif isCultistDeal then
          love.graphics.setColor(0.18, 0.07 + (alternating and 0.025 or 0), 0.16, 1)
        elseif floorType == 'kitchen' then
          local shade = alternating and 0.035 or -0.015
          love.graphics.setColor(
            palette.tile[1] + shade, palette.tile[2] + shade, palette.tile[3] + shade, 1
          )
        elseif floorType == 'sky' then
          love.graphics.setColor(palette.tile[1], palette.tile[2], palette.tile[3], 0.18)
        else
          local stripe = (y / tileSize) % 2 == 0 and 0.025 or 0
          if floorType == 'bedroom' then
            stripe = alternating and 0.025 or -0.012
          end
          love.graphics.setColor(
            palette.tile[1] + stripe,
            palette.tile[2] + stripe,
            palette.tile[3] + stripe,
            1
          )
        end
        if floorType == 'sky' then
          love.graphics.rectangle('line', x + 1, y + 1, tileSize - 2, tileSize - 2)
        else
          love.graphics.rectangle('fill', x + 2, y + 2, tileSize - 4, tileSize - 4)
          love.graphics.setColor(0.055, 0.06, 0.065, 0.52)
          love.graphics.rectangle('line', x + 1, y + 1, tileSize - 2, tileSize - 2)
        end

        if floorType == 'living_room' or floorType == 'attic' then
          love.graphics.setColor(0.08, 0.045, 0.025, floorType == 'attic' and 0.45 or 0.32)
          love.graphics.line(x + 4, y + tileSize / 2, x + tileSize - 4, y + tileSize / 2)
          if (x / tileSize + y / tileSize) % 2 == 0 then
            love.graphics.line(x + tileSize / 2, y + 4, x + tileSize / 2, y + tileSize / 2)
          else
            love.graphics.line(x + tileSize / 2, y + tileSize / 2, x + tileSize / 2, y + tileSize - 4)
          end
        elseif floorType == 'roof' then
          love.graphics.setColor(0.035, 0.045, 0.06, 0.55)
          love.graphics.line(x + 5, y + tileSize / 2, x + tileSize - 5, y + tileSize / 2)
          love.graphics.line(x + tileSize / 2, y + tileSize / 2, x + tileSize / 2, y + tileSize - 4)
        elseif floorType == 'bedroom' then
          love.graphics.setColor(0.8, 0.72, 0.78, 0.17)
          for dotX = x + 12, x + tileSize - 12, 20 do
            love.graphics.circle('fill', dotX, y + tileSize / 2, 1.5)
          end
        end
      end
    end
  end

  local isStartRoom = currentRoom and (currentRoom.kind == 'start'
    or currentRoom.roomType == 'start' or currentRoom.start
    or (currentRoom.gridX == 0 and currentRoom.gridY == 0) or roomIndex == 1)
  if world.floorIndex == 1 and floorType == 'basement' and isStartRoom then
    if not View.controls2ImageAttempted then
      View.controls2ImageAttempted = true
      local imagePath = 'resources/gfx/grid/controls2.png'
      if love.filesystem.getInfo(imagePath) then
        local ok, image = pcall(love.graphics.newImage, imagePath)
        if ok and image then
          image:setFilter('nearest', 'nearest')
          View.controls2Image = image
        else
          print('Could not load ' .. imagePath .. ': ' .. tostring(image))
        end
      end
    end
    local image = View.controls2Image
    if image then
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.draw(image, world.width / 2, world.height / 2,
        0, 1, 1, image:getWidth() / 2, image:getHeight() / 2)
    end
  end

  if currentRoom then
    renderer:drawBloodPools(currentRoom.bloodPools, { x = 0, y = 0 })
    for _, burst in ipairs(View.bloodBursts) do
      renderer:drawBloodBurst(burst, { x = 0, y = 0 })
    end
  end

  if currentRoom then
    for _, decoration in ipairs(currentRoom.layout.decorations or {}) do
      local style = decoration.style or decoration.type
      local isKitchenCounter = type(style) == 'string'
        and (style:find('counter', 1, true) or style:find('cabinet', 1, true))
      if decoration.width then
        if style == 'couch' then
          love.graphics.setColor(0.35, 0.13, 0.09, 1)
          love.graphics.rectangle('fill', decoration.x, decoration.y, decoration.width, decoration.height, 12, 12)
          love.graphics.setColor(0.55, 0.25, 0.16, 1)
          love.graphics.rectangle('fill', decoration.x + 12, decoration.y + 12, decoration.width - 24, decoration.height * 0.55, 8, 8)
        elseif style == 'table' or style == 'dresser' then
          love.graphics.setColor(style == 'table' and 0.36 or 0.28, 0.16, 0.08, 1)
          love.graphics.rectangle('fill', decoration.x, decoration.y, decoration.width, decoration.height, 5, 5)
          love.graphics.setColor(0.58, 0.38, 0.22, 1)
          love.graphics.rectangle('line', decoration.x + 5, decoration.y + 5, decoration.width - 10, decoration.height - 10, 3, 3)
        elseif isKitchenCounter and View.obstacleImages and View.obstacleImages.counter then
          local counterImage = View.obstacleImages.counter
          love.graphics.setColor(1, 1, 1, 1)
          love.graphics.draw(counterImage, decoration.x, decoration.y, 0,
            decoration.width / counterImage:getWidth(),
            decoration.height / counterImage:getHeight())
        elseif isKitchenCounter then
          love.graphics.setColor(0.36, 0.38, 0.34, 1)
          love.graphics.rectangle('fill', decoration.x, decoration.y, decoration.width, decoration.height)
          love.graphics.setColor(0.68, 0.69, 0.62, 1)
          love.graphics.rectangle('fill', decoration.x, decoration.y, decoration.width, 14)
          love.graphics.rectangle('line', decoration.x + 8, decoration.y + 20, decoration.width - 16, decoration.height - 28)
        elseif style == 'bed' then
          local bedImage = View.obstacleImages and View.obstacleImages.bed
          if bedImage then
            -- Scaled to the obstacle's rectangle (the collision box), so art and
            -- collision always line up.
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.draw(bedImage, decoration.x, decoration.y, 0,
              decoration.width / bedImage:getWidth(), decoration.height / bedImage:getHeight())
          else
            love.graphics.setColor(0.28, 0.18, 0.14, 1)
            love.graphics.rectangle('fill', decoration.x, decoration.y, decoration.width, decoration.height, 8, 8)
            love.graphics.setColor(0.67, 0.61, 0.67, 1)
            love.graphics.rectangle('fill', decoration.x + 14, decoration.y + 28, decoration.width - 28, decoration.height - 42, 8, 8)
            love.graphics.setColor(0.86, 0.82, 0.76, 1)
            love.graphics.rectangle('fill', decoration.x + 22, decoration.y + 34, 72, 36, 6, 6)
          end
        elseif style == 'cloud_platform' then
          love.graphics.setColor(0.9, 0.97, 1, 0.9)
          love.graphics.ellipse('fill', decoration.x + decoration.width / 2, decoration.y + 12, decoration.width / 2, 22)
          love.graphics.circle('fill', decoration.x + 38, decoration.y + 5, 20)
          love.graphics.circle('fill', decoration.x + decoration.width - 32, decoration.y + 3, 24)
        else
          love.graphics.setColor(0.32, 0.25, 0.17, 1)
          love.graphics.rectangle('fill', decoration.x, decoration.y, decoration.width, decoration.height)
          love.graphics.setColor(0.7, 0.54, 0.32, 1)
          love.graphics.rectangle('line', decoration.x, decoration.y, decoration.width, decoration.height)
        end
      elseif style == 'cobweb' then
        love.graphics.setColor(0.82, 0.8, 0.72, 0.55)
        for segment = 0, 4 do
          love.graphics.line(decoration.x, decoration.y, decoration.x + (segment - 2) * 22, decoration.y + 56)
          love.graphics.line(decoration.x, decoration.y, decoration.x + 56, decoration.y + (segment - 2) * 22)
        end
      elseif style == 'rafter' then
        love.graphics.setColor(0.28, 0.19, 0.11, 1)
        love.graphics.rectangle('fill', 0, decoration.y, world.width, 20)
        love.graphics.setColor(0.52, 0.36, 0.22, 1)
        for rafterX = 80, world.width, 240 do
          love.graphics.rectangle('fill', rafterX, decoration.y, 22, 78)
        end
      elseif style == 'roof_edge' then
        -- The Roof is open air now: no dark edge strips (the old ones sat on the walls).
      elseif style == 'roof_edge_old' then
        love.graphics.setColor(0.12, 0.16, 0.21, 0.75)
        love.graphics.rectangle('fill', 0, 0, 26, world.height)
        love.graphics.rectangle('fill', world.width - 26, 0, 26, world.height)
        love.graphics.setColor(0.75, 0.35, 0.28, 0.8)
        love.graphics.line(34, 48, 34, world.height - 48)
        love.graphics.line(world.width - 34, 48, world.width - 34, world.height - 48)
      elseif style == 'cloud' then
        local cloudX = (decoration.x + animationTime * 9 - camera.x * 0.35) % (world.width + 240) - 120
        if cloudImage then
          local cloudWidth, cloudHeight = cloudImage:getDimensions()
          local cloudScale = 180 * decoration.scale / cloudWidth
          love.graphics.setColor(1, 1, 1, 0.85)
          love.graphics.draw(cloudImage, cloudX, decoration.y, 0, cloudScale, cloudScale,
            cloudWidth / 2, cloudHeight / 2)
        else
          love.graphics.setColor(0.86, 0.95, 1, 0.7)
          love.graphics.ellipse('fill', cloudX, decoration.y, 90 * decoration.scale, 28 * decoration.scale)
          love.graphics.circle('fill', cloudX - 35, decoration.y - 8, 24 * decoration.scale)
          love.graphics.circle('fill', cloudX + 32, decoration.y - 12, 30 * decoration.scale)
        end
      end
    end

    if floorType == 'bedroom' then
      for radius = 220, 40, -30 do
        love.graphics.setColor(0.78, 0.7, 0.9, 0.012)
        love.graphics.circle('fill', world.width / 2, world.height / 2, radius)
      end
    end

    for _, hole in ipairs(currentRoom.layout.floorHoles or {}) do
      local floorHoleImage = View.obstacleImages and View.obstacleImages.floorHole
      if floorHoleImage then
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.draw(floorHoleImage, hole.x, hole.y, 0, 2, 2, 16, 8)
      else
        love.graphics.setColor(0.035, 0.025, 0.02, 1)
        love.graphics.ellipse('fill', hole.x, hole.y + 5, hole.radius + 5, hole.radius * 0.72)
        love.graphics.setColor(0.25, 0.2, 0.16, 1)
        love.graphics.ellipse('line', hole.x, hole.y + 5, hole.radius + 5, hole.radius * 0.72)
        love.graphics.setColor(0.08, 0.06, 0.045, 1)
        love.graphics.ellipse('fill', hole.x, hole.y, hole.radius, hole.radius * 0.68)
      end
      if hole.teleport then
        local pulse = (math.sin(animationTime * 3.8 + hole.x * 0.02) + 1) * 0.5
        love.graphics.setColor(0.7 + pulse * 0.25, 0.08,
          0.55 + (1 - pulse) * 0.4, 0.55 + pulse * 0.2)
        love.graphics.setLineWidth(3)
        love.graphics.ellipse('line', hole.x, hole.y,
          hole.radius + 3, hole.radius * 0.68 + 3)
        love.graphics.setLineWidth(1)
      end
    end
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setColor(isShop and 0.32 or isCultistDeal and 0.25 or 0.18, isShop and 0.2 or isCultistDeal and 0.08 or 0.17, isShop and 0.08 or isCultistDeal and 0.24 or 0.17, 1)
    local boxImage = View.obstacleImages and View.obstacleImages.box
    for _, wall in ipairs(currentRoom.layout.walls) do
      if boxImage then
        View.drawBoxBlock(boxImage, wall, tileSize)
      else
        love.graphics.rectangle('fill', wall.x, wall.y, wall.width, wall.height)
        love.graphics.setColor(0.28, 0.25, 0.22, 1)
        love.graphics.rectangle('line', wall.x, wall.y, wall.width, wall.height)
        love.graphics.setColor(0.18, 0.17, 0.17, 1)
      end
    end
    View.drawTrashBags(currentRoom)
    love.graphics.setColor(1, 1, 1, 1)
  end

  -- Angled stone wall frame (Isaac-style 2.5D perspective). It spans the whole
  -- canvas (the room plus the 26 px strips above and below it) and surrounds the
  -- floor rectangle; doors are cut into it. Colours come from the floor's theme.
  if currentRoom then
    local wall = View.WALL_THICKNESS
    local frame = {
      outerX = -View.ROOM_OFFSET_X,
      outerY = -View.ROOM_OFFSET_Y,
      outerWidth = View.CANVAS_WIDTH,
      outerHeight = View.CANVAS_HEIGHT,
      innerX = wall,
      innerY = wall,
      innerWidth = world.width - wall * 2,
      innerHeight = world.height - wall * 2,
      doorLength = View.DOOR_LENGTH,
      roomId = currentRoom.id,
      floorType = world.floorType, -- Roof and Sky have their own door sheets
      openAir = View.Outdoors.isOpenAir(world.floorType),
    }

    local doors = {}
    for _, direction in ipairs({ 'right', 'left', 'up', 'down' }) do
      local secretDoor = currentRoom.doors and currentRoom.doors[direction]
        and currentRoom.doors[direction].kind == 'secret' -- the open painting is the doorway
      if currentRoom.connections[direction] and not secretDoor
          and not (currentRoom.boss and currentRoom.dealDirection == direction and not currentRoom.dealUnlocked) then
        local destination = rooms[currentRoom.connections[direction]]
        local locked = doorsLocked or (currentRoom.doors and currentRoom.doors[direction]
          and currentRoom.doors[direction].locked)
        -- Needs a Screwdriver (Shop / Item Room on Floor 2+): shown shut and bolted.
        local bolted = View.shopDoorLocked(destination) or View.itemDoorLocked(destination)
        if bolted then
          locked = true -- drawn with the dark locked shop / item door colours
        end
        local color, kind
        -- Per-doorway type assigned in rooms.lua (nil = ordinary door).
        local doorKind = currentRoom.doors and currentRoom.doors[direction]
          and currentRoom.doors[direction].kind
        -- A doorway looks the same from both sides: it takes the type of whichever
        -- special room it joins (the one being left or the one being entered).
        local toDeal = currentRoom.cultistDeal or (destination and destination.cultistDeal)
          or (currentRoom.boss and currentRoom.dealDirection == direction)
        local toShop = doorKind == 'shop' or currentRoom.shop or (destination and destination.shop)
        local toItem = doorKind == 'item' or currentRoom.itemRoom
          or (destination and destination.itemRoom)
        local toBros = doorKind == 'bro_town' or currentRoom.broTown
          or (destination and destination.broTown)
        local toBoss = currentRoom.roomType == 'boss' or currentRoom.boss
          or (destination and destination.roomType == 'boss')
        if toDeal then
          color, kind = { 0.72, 0.18, 0.7, 1 }, 'deal'
        elseif toShop then
          color, kind = locked and { 0.4, 0.13, 0.17, 1 } or { 0.66, 0.27, 0.31, 1 }, 'shop'
        elseif toItem then
          color, kind = locked and { 0.68, 0.45, 0.08, 1 } or { 1, 0.8, 0.2, 1 }, 'item'
        elseif toBros then
          color, kind = { 0.55, 0.36, 0.18, 1 }, 'bro_town'
        elseif toBoss then
          color, kind = locked and { 0.45, 0.12, 0.08, 1 } or { 0.2, 0.75, 0.35, 1 }, 'boss'
        else
          color, kind = locked and { 0.45, 0.12, 0.08, 1 } or { 0.2, 0.75, 0.35, 1 }, 'normal'
        end
        doors[#doors + 1] = {
          side = direction, color = color, locked = locked, kind = kind, bolted = bolted or nil,
        }
      end
    end

    renderer:drawRoomFrame(Rooms.getWallTheme(world.floorType, currentRoom.roomType), frame, doors)

    local compass = View.owns(View.ITEM.BURNT_COMPASS)
    for _, painting in ipairs(currentRoom.paintings or {}) do
      local paintingX, paintingY = View.SecretRooms.center(painting.wall, world.width, world.height)
      renderer:drawWallPainting(painting, paintingX, paintingY, compass)
    end
    renderer:drawAsh(View.secrets.ash)
  end
  if ladder then
    drawLadder()
  end
  if View.victoryExit then -- room coordinates, like the ladder
    if not renderer:drawVictoryChest(View.victoryExit, { x = 0, y = 0 }) then
      View.Victory.drawChest(View.victoryExit, { x = 0, y = 0 }, renderer.smallFont)
    end
  end
  drawFloorBanner()
  if View.doorHint and love.timer.getTime() < View.doorHint.untilTime then
    love.graphics.setFont(renderer.smallFont)
    local hintWidth = renderer.smallFont:getWidth(View.doorHint.text) + 28
    love.graphics.setColor(0.06, 0.04, 0.03, 0.85)
    love.graphics.rectangle('fill', math.floor(world.width / 2 - hintWidth / 2), world.height - 120, hintWidth, 32, 6, 6)
    love.graphics.setColor(0.95, 0.72, 0.2, 1)
    love.graphics.printf(View.doorHint.text, 0, world.height - 111, world.width, 'center')
  end
  love.graphics.pop()
  love.graphics.setLineWidth(1)
  love.graphics.setColor(1, 1, 1, 1)
end

function drawLadder()
  if not ladder then
    return
  end

  local x = ladder.x
  local y = ladder.y
  if ladderImage then
    local imageScale = 2
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(
      ladderImage,
      math.floor(x),
      math.floor(y),
      0,
      imageScale,
      imageScale,
      ladderImage:getWidth() / 2,
      ladderImage:getHeight() / 2
    )
    local ladderWidth = ladderImage:getWidth() * imageScale
    local fadeHeight = math.min(24, ladderImage:getHeight() * imageScale / 5)
    local bandHeight = fadeHeight / 8
    local top = y - ladderImage:getHeight() * imageScale / 2
    for band = 0, 7 do
      local alpha = 0.28 * (1 - (band + 0.5) / 8)
      love.graphics.setColor(0.025, 0.02, 0.018, alpha)
      love.graphics.rectangle('fill', x - ladderWidth / 2,
        top + band * bandHeight, ladderWidth, bandHeight)
    end
    love.graphics.setColor(1, 1, 1, 1)
    return
  end

  love.graphics.setColor(0.08, 0.055, 0.04, 0.45)
  love.graphics.ellipse('fill', x, y + 26, 34, 10)
  love.graphics.setColor(0.58, 0.39, 0.2, 1)
  love.graphics.setLineWidth(8)
  love.graphics.line(x - 22, y - 30, x - 22, y + 28)
  love.graphics.line(x + 22, y - 30, x + 22, y + 28)
  love.graphics.setLineWidth(5)
  for rung = -20, 20, 10 do
    love.graphics.line(x - 22, y + rung, x + 22, y + rung)
  end
  love.graphics.setLineWidth(1)
end

local function spawnBossDeathParticles(boss)
  local particleCount = 32
  for _ = 1, particleCount do
    local radius = 12
    bossDeathParticles[#bossDeathParticles + 1] = {
      x = boss.x + math.random(-radius, radius),
      y = boss.y + math.random(-radius, radius),
      vx = math.random(-160, 160),
      vy = math.random(-190, 40),
      radius = math.random(2, 6),
      life = 0.9 + math.random() * 0.8,
      maxLife = 1.7,
      color = {
        1,
        0.46 + math.random() * 0.35,
        0.1 + math.random() * 0.18,
      },
    }
  end
end

function startFloorMusic()
  if world.floorType == 'kitchen' then
    startKitchenMusic()
  elseif world.floorType == 'basement' then
    startBasementMusic()
  elseif world.floorType == 'sky' then
    startSkyMusic()
  elseif View.floorTrackMusic and View.floorTrackMusic[world.floorType] then
    View.startFloorTrackMusic()
  else
    stopKitchenMusic(false)
    stopBasementMusic(false)
    stopSkyMusic(false)
    View.stopFloorTrackMusic(false)
    setFloorMusicVolume()
    backgroundMusic:play()
  end
end

function View.isBossDefeatMusicRoom(room)
  if not room or not View.bossDefeatMusicActive or room.bossDefeatMusicDone then
    return false
  end
  local roomType = room.roomType or room.type
  local bossRoom = room.boss or room.kind == 'boss' or roomType == 'boss'
  return bossRoom or room.cultistDeal or roomType == 'deal' or roomType == 'cultist'
end

function View.startBossDefeatMusic(restart)
  View.bossDefeatMusicActive = true
  local source = View.bossDefeatLoop
  if not source then
    startFloorMusic()
    return false
  end

  source:setVolume(audioMusicVolume)
  if restart or not source:isPlaying() then
    View.Music:playTrack(source, restart == true)
  end
  return true
end

function View.stopBossDefeatMusic()
  View.bossDefeatMusicActive = false
  View.Music:stopTrack(View.bossDefeatLoop)
end

function View.restartFloorMusic()
  local track
  if world.floorType == 'basement' then
    track = basementOscMusic or backgroundMusic
  elseif world.floorType == 'kitchen' then
    track = kitchenMusic or backgroundMusic
  elseif world.floorType == 'sky' then
    track = skyMusic or backgroundMusic
  else
    track = View.floorTrackMusic and View.floorTrackMusic[world.floorType]
      or backgroundMusic
  end
  if track then
    track:stop()
    track:seek(0) -- the floor song starts over after a boss, never mid-song
  end
  startFloorMusic()
  setFloorMusicVolume()
end

function startBossDeathSequence(boss)
  if not boss or boss.deathSequence then
    return
  end
  if type(boss.x) == 'number' and type(boss.y) == 'number' then
    for _ = 1, math.random(4, 6) do
      View.addBloodPool(
        boss.x + math.random(-48, 48),
        boss.y + 12 + math.random(-48, 48),
        math.random(2, 3),
        0.5
      )
    end
  end
  local debugFight = currentRoom and currentRoom.debugBoss
  if View.runStats and not debugFight then
    View.runStats.bosses = View.runStats.bosses + 1
  end

  -- Win sound first, before anything below can get in its way.
  if not View.Sfx.play('boss_death') then
    if bossDefeatSound then
      bossDefeatSound:stop()
      bossDefeatSound:setVolume(audioSfxVolume)
      bossDefeatSound:play()
    else
      print('Boss defeat sound is missing, nothing to play.')
    end
  end

  boss.isDying = true
  boss.deathSequence = {
    duration = 1.8,
    timer = 1.8,
    particles = {},
    explosion = 0,
  }
  bossDeathParticles = {}
  spawnBossDeathParticles(boss)
  if boss.bonusPickup then
    View.spawnBonusPickup(boss)
  end
  bossDefeated = true
  isAudioLocked = false
  if boss.kind == 'dummy' and not debugFight then
    profile.dummyKills = (profile.dummyKills or 0) + 1
    View.unlockOvenMitts() -- saved now, even before the stairs or Victory Chest
  end
  if not debugFight then
    profile.bossesDefeated = profile.bossesDefeated + 1
    saveProfile()
    refreshMenuExtras()
  end

  -- Doors, ladder, reward and the deal room open later, from openRoomDoorsIfClear(),
  -- once the death sequence is over AND every other enemy in the room is dead.
  hardStopMusicSources()
  if currentRoom and (currentRoom.boss or currentRoom.roomType == 'boss'
      or currentRoom.type == 'boss') then
    View.startBossDefeatMusic(true)
  end
  triggerScreenShake(14)
end

-- The single place a room's doors open. Nothing opens until every enemy is dead
-- (and, in a boss room, the boss's death sequence has finished).
function openRoomDoorsIfClear()
  if not doorsLocked or not currentRoom or not areAllRoomEnemiesDefeated() then
    return false
  end
  if currentRoom.boss then
    unlockBossRoom() -- unlocks doors, opens the deal door, ladder and floor reward
  else
    doorsLocked = false
    currentRoom.cleared = true
    View.onRoomCleared()
    for _, door in pairs(currentRoom.doors or {}) do
      door.locked = false
    end
    View.rollRoomReward()
  end
  if currentRoom.debugBoss then
    currentRoom.debugBoss = nil
    if not currentRoom.boss then
      View.restartFloorMusic() -- a real boss room keeps its victory music
    end
  end
  return true
end

function updateBossDeathParticles(dt)
  if not bossDeathParticles then
    bossDeathParticles = {}
    return
  end

  for index = #bossDeathParticles, 1, -1 do
    local particle = bossDeathParticles[index]
    if particle then
      particle.x = particle.x + (particle.vx or 0) * dt
      particle.y = particle.y + (particle.vy or 0) * dt
      particle.vy = (particle.vy or 0) + 120 * dt
      particle.life = (particle.life or 0) - dt
      if particle.life <= 0 then
        table.remove(bossDeathParticles, index)
      end
    else
      table.remove(bossDeathParticles, index)
    end
  end

  if screenShakeTime and screenShakeTime > 0 then
    screenShakeTime = math.max(0, screenShakeTime - dt)
  end
end

function updateBossDeathSequence(dt, boss)
  if not boss or not boss.deathSequence then
    return
  end

  local sequence = boss.deathSequence
  sequence.timer = math.max(0, sequence.timer - dt)
  sequence.explosion = math.min(1, (1.8 - sequence.timer) / 1.8)

  if sequence.timer <= 0 then
    if not sequence.finished then
      sequence.finished = true
      if clump == boss then
        clump = nil
      elseif lilSnake == boss then
        lilSnake = nil
      elseif bacteria == boss then
        bacteria = nil
      elseif geometric == boss then
        geometric = nil
      elseif stuffing == boss then
        stuffing = nil
      elseif peeler == boss then
        peeler = nil
      elseif View.sogface == boss then
        View.sogface = nil
      elseif View.big_boned == boss then
        View.big_boned = nil
      elseif View.dummy == boss then
        View.dummy = nil
      end
    end
    return
  end

  bossDeathParticles = bossDeathParticles or {}
  for _, particle in ipairs(bossDeathParticles) do
    particle.x = particle.x + (math.random() - 0.5) * 18 * dt
    particle.y = particle.y + (math.random() - 0.5) * 18 * dt
  end
end

function areAllRoomEnemiesDefeated()
  for _, enemy in ipairs(enemies) do
    if enemy and enemy.alive and (enemy.health == nil or enemy.health > 0) then
      return false
    end
  end
  for _, definition in ipairs(currentRoom and currentRoom.enemies or {}) do
    if definition.type == 'mini_banana' then
      return false
    end
  end

  -- A boss variable stays set while it is alive and during its death sequence.
  if clump or lilSnake or bacteria or geometric or stuffing or peeler
      or View.sogface or View.big_boned or View.dummy then
    return false
  end
  return true
end

-- True while a boss is alive or still playing its death sequence.
function bossBattleOngoing()
  return (clump or lilSnake or bacteria or geometric or stuffing or peeler
    or View.sogface or View.big_boned or View.dummy) ~= nil
end

local function attachGeometricFeedback(boss)
  boss.onScreenShake = function(strength)
    triggerScreenShake(strength)
  end
end

function spawnRoomEnemies(room)
  enemies = {}
  clump = nil
  lilSnake = nil
  bacteria = nil
  geometric = nil
  stuffing = nil
  peeler = nil
  View.sogface = nil
  View.big_boned = nil
  View.dummy = nil

  if room.cleared then
    return
  end

  local angelCount = 0
  for _, definition in ipairs(room.enemies) do
    local enemy
    if definition.type == 'mini_banana' then
      enemy = MiniBanana.new(definition)
    elseif definition.type == 'spider' then
      enemy = Spider.new(definition)
    elseif definition.type == 'aggressivefly' then
      enemy = AggressiveFly:new(definition.x, definition.y)
    elseif definition.type == 'fly' then
      enemy = Fly:new(definition.x, definition.y)
    elseif definition.type == 'centipede' then
      enemy = Centipede.new(definition)
    elseif definition.type == 'stationaryangel' then
      -- Strictly a Sky-floor enemy, never more than MAX_PER_ROOM (4) at once.
      if StationaryAngel.isAllowedOn(world.floorType)
          and angelCount < StationaryAngel.MAX_PER_ROOM then
        angelCount = angelCount + 1
        enemy = StationaryAngel.new(definition)
      end
    elseif definition.type == 'clump' or definition.type == 'crawler' then
      clump = Clump.new(world)
      definition.type = 'clump'
      room.bossType = room.bossType == 'crawler' and 'clump' or room.bossType
      clump.onScreenShake = function(strength)
        triggerScreenShake(strength)
      end
    elseif definition.type == 'lilsnake' then
      lilSnake = Viper.new(world)
      room.layout.floorHoles = room.layout.floorHoles or {}
      lilSnake.holes = room.layout.floorHoles
    elseif definition.type == 'bacteria' then
      bacteria = Bacteria.new(world)
    elseif definition.type == 'geometric' then
      geometric = TheGeometric.new(world)
      attachGeometricFeedback(geometric)
    elseif definition.type == 'stuffing' then
      stuffing = TheStuffing.new(world)
    elseif definition.type == 'peeler' then
      peeler = Peeler.new(world)
      peeler.onScreenShake = function(strength)
        triggerScreenShake(strength)
      end
    elseif definition.type == 'sogface' then
      View.sogface = require('sogface').new(world)
      View.sogface.onScreenShake = function(strength)
        triggerScreenShake(strength)
      end
    elseif definition.type == 'big_boned' then
      View.big_boned = require('big_boned').new(world)
      View.big_boned.onScreenShake = function(strength)
        triggerScreenShake(strength)
      end
    elseif definition.type == 'dummy' or definition.type == 'malice' then
      View.dummy = View.Attic.Dummy.new(world)
      definition.type = 'dummy'
    elseif definition.type == 'breathless' then
      enemy = Breathless.new(definition)
    elseif definition.type == 'panicker' then
      enemy = Breathless.newPanicker(definition)
    elseif definition.type == 'puffer' then
      enemy = Breathless.newPuffer(definition)
    elseif definition.type == 'aimless' then
      enemy = Aimless.new(definition)
    elseif definition.type == 'linked' then
      enemy = Linked.new(definition)
    else
      print('Unknown enemy type in room definition: ' .. tostring(definition.type))
    end
    if enemy then
      enemy.roomDefinition = definition
      table.insert(enemies, enemy)
    end
  end
end

function enterRoom(index, entryDirection, skipBossIntro, suppressRoomReward)
  View.bloodBursts = {}
  sweatProjectiles = {}
  sweatSplashes = {}
  View.remote:clearSwings()
  View.flames:clear()
  View.fx:clearRoom()
  View.secrets:clearEffects()
  View.Bros:clearEffects()
  View.Sfx.setLoop('fly_buzz', false) -- restarts next frame if the new room has flies
  roomIndex = index
  currentRoom = rooms[roomIndex]
  View.bindTrashBags(currentRoom)
  currentRoom.explored = true
  if currentRoom.shop then -- Shop floors are bare, including rooms built before this rule
    local layout = currentRoom.layout
    layout.walls, layout.obstacles, layout.decorations, layout.floorHoles = {}, {}, {}, {}
  end
  exploredRooms[roomIndex] = true
  seenRooms[roomIndex] = true
  for _, connectedId in pairs(currentRoom.connections) do
    seenRooms[connectedId] = true
  end
  if View.Outdoors.isOpenAir(world.floorType) and currentRoom.layout then
    currentRoom.layout.walls = {} -- boxes made before the floor went open-air (old saves)
  end
  if currentRoom.boss then
    View.clearBossObstacleZones(currentRoom)
  end
  roomRewardSpawned = currentRoom.cleared
  doorsLocked = not currentRoom.cleared
  for _, door in pairs(currentRoom.doors or {}) do
    door.locked = doorsLocked
  end
  shopOffers = nil
  cultistOffer = nil
  cultistChoiceActive = false
  if currentRoom.shop then
    if not currentRoom.shopOffers then
      currentRoom.shopOffers = {
        items:makeOffer('shop', world.width / 2 - 180, world.height / 2),
        items:makeOffer('shop', world.width / 2 + 180, world.height / 2),
      }
    end
    shopOffers = currentRoom.shopOffers
    currentRoom.pickupStock = currentRoom.pickupStock
      or View.Pickups.makeShopStock(world.width / 2, world.height / 2 + 115)
  elseif currentRoom.cultistDeal then
    if not currentRoom.cultistOpenPlayed then -- saved with the room: once per floor
      currentRoom.cultistOpenPlayed = true
      View.stopBossDefeatMusic()
      local openSound = extraSfx.cultistOpen
      View.cultistFirstOpen = nil
      if openSound then
        View.cancelCultistCross() -- also resets the sound's volume
        openSound:setVolume(audioSfxVolume)
        openSound:play()
        View.cultistFirstOpen = openSound -- the music crossfades in from its tail
      end
    end
    if not currentRoom.cultistOffer then
      currentRoom.cultistOffer = items:makeOffer('cultistdeal', world.width / 2, world.height / 2)
    end
    cultistOffer = currentRoom.cultistOffer
    if not cultistOffer.costType then
      cultistOffer.costType = View.Cultist.rollDealCost(player, items, cultistOffer.definition.id)
    end
  end
  if currentRoom.secret and not suppressRoomReward then -- stocked on the first visit only
    View.SecretRooms.stock(currentRoom, world, function(x, y)
      -- The run-unique pool: seen items don't repeat.
      items:spawn(items:getPoolItem('secret').id, x, y)
    end, View.addFloorPickup)
  end
  if currentRoom.itemRoom and not currentRoom.itemRoomEntered then
    currentRoom.itemRoomEntered = true
    if View.Sfx.play('enter_item_room') then
      View.updateMusicDuck(0)
    end
  end
  if currentRoom.secret and not currentRoom.secretJinglePlayed then
    currentRoom.secretJinglePlayed = true
    if View.Sfx.play('enter_secret_room') then
      View.updateMusicDuck(0)
    end
  end
  if currentRoom.itemRoom and not currentRoom.rewardSpawned and not suppressRoomReward then
    currentRoom.rewardSpawned = items:spawnItemRoom(world.width / 2, world.height / 2)
  end
  bossDefeated = currentRoom.cleared and currentRoom.boss or false
  if currentRoom.bossType == 'crawler' then
    currentRoom.bossType = 'clump'
  end
  bossIntroType = currentRoom.bossType or 'clump'
  acidProjectiles = {}
  ladder = nil
  View.victoryExit = nil
  spawnRoomEnemies(currentRoom)
  local startX, startY = world.width / 2, world.height / 2
  if entryDirection == 'left' then
    startX = world.width - View.ENTRY_OFFSET
  elseif entryDirection == 'right' then
    startX = View.ENTRY_OFFSET
  elseif entryDirection == 'up' then
    startY = world.height - View.ENTRY_OFFSET
  elseif entryDirection == 'down' then
    startY = View.ENTRY_OFFSET
  end
  player.x, player.y = startX, startY
  View.fx:snapFamiliars(player, {
    left = (world.wall or 0) + 16, right = world.width - (world.wall or 0) - 16,
    top = (world.wall or 0) + 16, bottom = world.height - (world.wall or 0) - 16,
  })
  View.entryFreeze = View.ENTRY_FREEZE_SECONDS
  if clump then
    world.solidObstacles = Rooms.solidRects(currentRoom.layout)
    world.floorHoles = currentRoom.layout.floorHoles or {}
    clump:placeFromEntry(startX, startY, world)
  end

  if currentRoom.boss and not currentRoom.cleared and not skipBossIntro then
    stopBasementMusic(true)
    stopKitchenMusic(true)
    stopSkyMusic(false)
    View.stopFloorTrackMusic(true)
    backgroundMusic:stop()
    bossIntroMusic:stop()
    bossFightMusic:stop()
    restoreBossMusicVolumes()
    bossIntroMusic:play()
    bossIntroTimer = 0
    gameState = 'boss_intro'
  else
    if currentRoom.boss and currentRoom.cleared then
      View.placeBossExit()
    end
    if not currentRoom.cultistDeal then
      View.stopCultistMusic() -- leaving the Deal room: floor music resumes below
    end
    if currentRoom.cultistDeal and View.cultistTracks and View.cultistTracks.main then
      View.startCultistMusic(View.cultistFirstOpen)
      View.cultistFirstOpen = nil
    elseif View.isBossDefeatMusicRoom(currentRoom) then
      View.startBossDefeatMusic(not View.bossDefeatMusicActive)
    elseif View.bossDefeatMusicActive then
      for _, room in ipairs(rooms or {}) do
        if room.boss and room.cleared then
          room.bossDefeatMusicDone = true
        end
      end
      View.stopBossDefeatMusic()
      View.restartFloorMusic()
    else
      if world.floorType == 'kitchen' then
        startKitchenMusic()
      elseif world.floorType == 'basement' then
        startBasementMusic()
      elseif world.floorType == 'sky' then
        stopKitchenMusic(false)
        stopBasementMusic(false)
        if skyMusic and skyMusic:isPlaying() then
          skyMusic:setVolume(audioMusicVolume)
        else
          startSkyMusic()
        end
      elseif View.floorTrackMusic and View.floorTrackMusic[world.floorType] then
        View.startFloorTrackMusic()
      else
        stopKitchenMusic(false)
        stopBasementMusic(false)
        stopSkyMusic(false)
        View.stopFloorTrackMusic(false)
        backgroundMusic:play()
      end
    end
    gameState = 'playing'
  end
  if not suppressRoomReward and saveRun then
    local saved, saveError = saveRun()
    if not saved then
      mainMenu.message = 'Save failed: ' .. tostring(saveError)
      print(mainMenu.message)
    end
  end
end

-- Door transition: the camera slides from the room we are leaving to the new one,
-- then the new room is held frozen for a 0.4 s grace period (roomtransition.lua).
-- Entering an undefeated boss room skips both: it goes straight to the boss intro.
-- Every other door, including walking back out of or into a beaten boss room,
-- uses the slide as normal.
function beginRoomTransition(targetIndex, direction)
  -- 1. Nothing that moves or hurts may be on screen: clear every projectile and hazard
  --    first, so the picture of the old room has none either.
  sweatProjectiles = {}
  sweatSplashes = {}
  acidProjectiles = {}
  activeFireZones = {}
  View.flames:clear()
  View.fx:clearRoom()
  -- A firing burst stops at the door, but a held Fire Extinguisher charge comes along.
  local foamCharge, foamAim = fireFoam.chargeTimer, fireFoam.aim
  fireFoam = FireFoam.new()
  fireFoam.chargeTimer, fireFoam.aim = foamCharge, foamAim
  player.velocityX, player.velocityY = 0, 0 -- no drift carried into the new room

  -- Undefeated boss: no slide, no grace period. enterRoom() starts the intro itself.
  local target = rooms[targetIndex]
  if target and target.boss and not target.cleared then
    items:moveFloorItems(currentRoom, target)
    enterRoom(targetIndex, direction)
    return
  end

  -- 2. Picture of the room we are leaving.
  View.captureScene(View.sceneOld)

  -- 3. Build the new room exactly as before: enemies, doors, music, autosave.
  items:moveFloorItems(currentRoom, target)
  enterRoom(targetIndex, direction)
  local nextState = gameState -- 'playing', or 'boss_intro' for an uncleared boss room

  -- 4. Picture of the new room as it will be when play resumes.
  View.captureScene(View.sceneNew)

  -- 5. Freeze. While gameState is 'room_transition', love.update skips everything.
  if nextState == 'boss_intro' then
    bossIntroMusic:pause() -- the intro jingle waits until the boss intro screen shows
  end
  View.transition:start(direction, nextState)
  gameState = 'room_transition'
end

-- Ends the boss splash (timer ran out, or Enter skipped it) and starts the fight.
function View.endBossIntro()
  if gameState ~= 'boss_intro' then
    return
  end
  bossIntroMusic:stop()
  restoreBossMusicVolumes()
  bossFightMusic:play()
  gameState = 'playing'
end

-- Called from love.update while a transition runs. This is the only thing that runs.
function updateRoomTransition(dt)
  if View.transition:update(dt) then
    gameState = View.transition.nextState
    if gameState == 'boss_intro' then
      bossIntroMusic:play() -- resumes the paused intro music
    end
  end
end

function tryRoomTransition()
  if not currentRoom or doorsLocked then
    return false
  end

  for _, candidate in ipairs({ 'right', 'left', 'up', 'down' }) do
    local connectedId = currentRoom.connections[candidate]
    local door = currentRoom.doors and currentRoom.doors[candidate]
    -- The deal door stays hidden (and unusable) until the boss room is unlocked.
    local hiddenDealDoor = currentRoom.boss and currentRoom.dealDirection == candidate
      and not currentRoom.dealUnlocked
    if connectedId and not hiddenDealDoor and not (door and door.locked)
        and View.atDoor(candidate) then
      local blocked = false
      local destination = rooms[connectedId]
      if View.shopDoorLocked(destination) then
        local stats = player.stats
        if (stats.screwdrivers or 0) >= 1 then
          stats.screwdrivers = stats.screwdrivers - 1
          destination.shopUnlocked = true
          View.doorHint = nil
          View.playDoorOpenSound()
        else
          blocked = true
          View.doorHint = { text = 'LOCKED - NEEDS 1 SCREWDRIVER', untilTime = love.timer.getTime() + 1.5 }
        end
      elseif View.itemDoorLocked(destination) then
        local stats = player.stats
        if (stats.screwdrivers or 0) >= 1 then
          stats.screwdrivers = stats.screwdrivers - 1
          destination.itemRoomUnlocked = true
          View.doorHint = nil
          View.playDoorOpenSound()
        else
          blocked = true
          View.doorHint = { text = 'LOCKED - NEEDS 1 SCREWDRIVER', untilTime = love.timer.getTime() + 1.5 }
        end
      end
      if not blocked then
        beginRoomTransition(connectedId, candidate)
        return true
      end
    end
  end
  return false
end

function love.mousemoved(x, y)
  x, y = View.toCanvas(x, y)
  if gameState == 'title' then
    mainMenu:mousemoved(x, y)
  elseif gameState == 'victory' then
    View.victoryScreen:mousemoved(x, y)
  elseif gameState == 'paused' then
    mainMenu:pauseMousemoved(x, y)
  end
end

function love.mousepressed(x, y, button)
  x, y = View.toCanvas(x, y)
  if gameState == 'opening_cutscene' or gameState == 'cutscene_fallback' then
    finishOpeningCutscene()
    return
  end

  if gameState == 'item_selector' and button == 1 then
    mainMenu:itemSelectorClick(x, y, items, player)
    return
  end

  if button ~= 1 then
    return
  end

  if gameState == 'debug_spawner' then
    View.debugSpawnerAction(View.debugSpawner:click(x, y))
    return
  end

  if gameState == 'victory' then
    View.leaveVictory(View.victoryScreen:mousepressed(x, y))
    return
  end

  if gameState == 'title' then
    local action = mainMenu:mousepressed(x, y)
    if action == 'new_game' then
      beginNewRunSelection()
    elseif action == 'continue_run' then
      local loaded, loadError = continueRun()
      if not loaded then
        mainMenu.message = tostring(loadError)
        print(mainMenu.message)
      end
    elseif action == 'quit' then
      love.event.quit()
    end
  elseif gameState == 'character_select' then
    if not bossDebugMenuOpen then
      startGame()
    end
  end
end

function love.wheelmoved(_, y)
  if gameState == 'debug_spawner' then
    View.debugSpawner:wheel(y)
  end
  if gameState == 'item_selector' then
    mainMenu:moveItemSelector(-y * 3)
  end
end

function love.textinput(text)
  if gameState == 'debug_spawner' then
    View.debugSpawner:textinput(text)
  end
  if gameState == 'item_selector' then
    mainMenu:itemSelectorTextinput(text, items)
  end
end

function changeCharacter(direction)
  characterIndex = (characterIndex - 1 + direction) % #characters + 1
  selectedCharacter = characters[characterIndex]
  characterCarouselTarget = characterIndex
end

-- New-run stats for the chosen character (health, speed, luck). Damage is the wrapper
-- in resetPlayer(). Continue restores these from the save instead.
function View.applyCharacterStats()
  local character = selectedCharacter
  if not (character and player) then
    return
  end
  if character.speed then
    player.speed = character.speed
  end
  local stats = player.stats
  if character.startMaxHealth then
    stats.maxHealth = character.startMaxHealth
    stats.health = character.startMaxHealth
  end
  if character.luckBonus then
    stats.luck = (stats.luck or 0) + character.luckBonus
  end
end

function startGame(debugBossType)
  if selectedCharacter and selectedCharacter.isUnlocked == false then
    if menuSelectSound then
      menuSelectSound:stop()
      menuSelectSound:play()
    end
    return false
  end

  local abandoned = not debugBossType and love.filesystem.getInfo(SAVE_FILE) ~= nil
  local saveCleared, clearError = clearSavedRun()
  if not saveCleared then
    mainMenu.message = clearError
    print(clearError)
    return false
  end

  if abandoned then
    View.Progression.abandonRun(profile) -- saved with runsStarted below
  end
  View.debugRun = debugBossType ~= nil
  resetPlayerRunState()
  View.applyCharacterStats()
  local debugBoss
  if debugBossType then
    for _, boss in ipairs(debugBosses) do
      if boss.type == debugBossType then
        debugBoss = boss
        break
      end
    end
    assert(debugBoss, 'Unknown debug boss: ' .. tostring(debugBossType))
    world.floorIndex = debugBoss.floorIndex
    world.floorType = floorTypeForIndex(world.floorIndex)
    world.roomType = world.floorType
  end
  runSeed = love.math.random(1, 2147483646) -- fresh seed every run (never a constant)
  View.runBosses = nil
  math.randomseed(runSeed)
  -- A character without a sprite sheet yet uses Matthew's.
  renderer:setCharacter(selectedCharacter.spriteSheetPath or characters[1].spriteSheetPath)
  rooms = generateCurrentFloorRooms(runSeed)
  local bossRoomIndex
  if debugBoss then
    for index, room in ipairs(rooms) do
      if room.boss then
        bossRoomIndex = index
        room.bossType = debugBoss.type
        room.name = debugBoss.name
        room.enemies = { { type = debugBoss.type } }
        break
      end
    end
    assert(bossRoomIndex, 'Generated floor has no boss room for debug run.')
  end
  if world.floorType == 'kitchen' then
    startKitchenMusic()
  elseif world.floorType == 'basement' then
    startBasementMusic()
  elseif View.floorTrackMusic and View.floorTrackMusic[world.floorType] then
    View.startFloorTrackMusic()
  else
    stopKitchenMusic(false)
    stopBasementMusic(false)
    setFloorMusicVolume()
    backgroundMusic:play()
  end
  exploredRooms = {}
  seenRooms = {}
  isPickingUpItem = false
  pickupTimer = 0
  pickupNotification = nil
  if player then player:endPickup() end
  pickupNotificationElapsed = 0
  waitingForPickupSound = false
  bossDebugMenuOpen = false
  enterRoom(debugBoss and bossRoomIndex or 1, nil, debugBoss ~= nil)
  profile.runsStarted = profile.runsStarted + 1
  saveProfile()
  refreshMenuExtras()
  -- The run is fully built; now hand over with the black-screen + startrun.wav
  -- sequence (debug boss teleports skip it).
  if not debugBossType then
    View.beginRunStart()
  end
  return true
end

function startBossDebug(bossType)
  return startGame(bossType)
end

function drawMenu()
  local width = love.graphics.getWidth()
  local height = love.graphics.getHeight()
  mainMenu:drawCharacterSelectBackground(width, height)
  renderer:drawCharacterCarousel(characters, characterCarouselPosition,
    mainMenu.characterSelectBounds, profile) -- profile: win streak and completion mark
end

function playFloorTransitionSound()
  if floorTransitionSound then
    floorTransitionSound:stop()
    floorTransitionSound:play()
    floorTransitionSoundDuration = floorTransitionSound:getDuration()
  else
    floorTransitionSoundDuration = floorTransitionDuration
  end
end

function drawFloorBanner()
  if not renderer or not world then
    return
  end

  local floorName = currentFloorDisplayName or getFloorDisplayName(world.floorType)
  if not floorName or floorName == '' or currentFloorBannerTimer <= 0 then
    return
  end

  local width = love.graphics.getWidth()
  local screenHeight = love.graphics.getHeight()
  local y = screenHeight * 0.18
  local alpha = math.max(0, 1 - (3 - currentFloorBannerTimer) / 3)
  local font = renderer.floorIntroFont or renderer.bigFont
  love.graphics.setFont(font)
  love.graphics.setColor(0, 0, 0, 0.48 * alpha)
  love.graphics.printf(floorName, 0, y + 6, width, 'center')
  love.graphics.setColor(0.96, 0.94, 0.89, alpha)
  love.graphics.printf(floorName, 0, y, width, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

function updateBasementMusicFade(dt)
  if not basementMusicFade then
    return
  end

  basementMusicFade.elapsed = math.min(basementMusicFade.elapsed + dt, basementMusicFade.duration)
  local progress = basementMusicFade.elapsed / basementMusicFade.duration
  local volume = (basementMusicFade.from
    + (basementMusicFade.to - basementMusicFade.from) * progress) * audioMusicVolume
  basementOscMusic:setVolume(volume)

  if progress >= 1 then
    local stopping = basementMusicFade.to == 0
    basementMusicFade = nil
    if stopping then
      basementOscMusic:stop()
      basementOscMusic:setVolume(0)
    end
  end
end

function updateKitchenMusicFade(dt)
  if not kitchenMusicFade then
    return
  end

  kitchenMusicFade.elapsed = math.min(kitchenMusicFade.elapsed + dt, kitchenMusicFade.duration)
  local progress = kitchenMusicFade.elapsed / kitchenMusicFade.duration
  local volume = (kitchenMusicFade.from + (kitchenMusicFade.to - kitchenMusicFade.from) * progress) * audioMusicVolume
  if kitchenMusic then
    kitchenMusic:setVolume(volume)
  end

  if progress >= 1 then
    local stopping = kitchenMusicFade.to == 0
    kitchenMusicFade = nil
    if stopping and kitchenMusic then
      kitchenMusic:stop()
      kitchenMusic:setVolume(0)
    end
  end
end

updateMainMenuMusic = function(dt)
  local shouldPlay = gameState == 'title' or gameState == 'character_select'
    or gameState == 'victory'
  if shouldPlay ~= menuMusicActive then
    menuMusicActive = shouldPlay
    local currentVolume = menuMusic:getVolume()
    if shouldPlay then
      if not menuMusic:isPlaying() then
        menuMusic:play()
      end
      menuMusicFade = { elapsed = 0, duration = 0.75, from = currentVolume, to = audioMusicVolume }
    elseif menuMusic:isPlaying() then
      menuMusicFade = { elapsed = 0, duration = 0.75, from = currentVolume, to = 0 }
    end
  end

  if not menuMusicFade then
    return
  end

  menuMusicFade.elapsed = math.min(menuMusicFade.elapsed + dt, menuMusicFade.duration)
  local progress = menuMusicFade.elapsed / menuMusicFade.duration
  local volume = menuMusicFade.from + (menuMusicFade.to - menuMusicFade.from) * progress
  menuMusic:setVolume(volume)

  if progress >= 1 then
    local stopping = menuMusicFade.to == 0
    menuMusicFade = nil
    if stopping then
      menuMusic:stop()
    end
  end
end

function startBasementMusic()
  if isAudioLocked then
    return
  end
  if not basementOscMusic then
    -- No track of its own yet: play the shared Living Room track instead.
    if backgroundMusic and not backgroundMusic:isPlaying() then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
      backgroundMusic:play()
    end
    return
  end

  if basementOscMusic:isPlaying() then
    basementMusicFade = nil
    basementOscMusic:setVolume(audioMusicVolume)
    return
  end

  basementOscMusic:stop()
  basementOscMusic:setVolume(0)
  basementOscMusic:play()
  basementMusicFade = { elapsed = 0, duration = 0.75, from = 0, to = 1 }
end

function stopBasementMusic(fade)
  if not basementOscMusic then
    return
  end

  if not fade then
    basementOscMusic:stop()
    basementOscMusic:setVolume(0)
    basementMusicFade = nil
    return
  end

  local currentVolume = basementOscMusic:getVolume()
  if audioMusicVolume > 0 then
    currentVolume = currentVolume / audioMusicVolume
  end
  basementMusicFade = { elapsed = 0, duration = 0.75, from = currentVolume, to = 0 }
end

function startKitchenMusic()
  if isAudioLocked then
    return
  end
  if not kitchenMusic then
    -- No track of its own yet: play the shared Living Room track instead.
    if backgroundMusic and not backgroundMusic:isPlaying() then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
      backgroundMusic:play()
    end
    return
  end

  if kitchenMusic:isPlaying() then
    kitchenMusicFade = nil
    kitchenMusic:setVolume(audioMusicVolume)
    return
  end

  stopBasementMusic(false)
  backgroundMusic:stop()
  kitchenMusic:stop()
  kitchenMusic:setVolume(0)
  kitchenMusic:play()
  kitchenMusicFade = { elapsed = 0, duration = 0.75, from = 0, to = 1 }
end

function stopKitchenMusic(fade)
  if not kitchenMusic then
    return
  end

  if not fade then
    kitchenMusic:stop()
    kitchenMusic:setVolume(0)
    kitchenMusicFade = nil
    return
  end

  local currentVolume = kitchenMusic:getVolume()
  if audioMusicVolume > 0 then
    currentVolume = currentVolume / audioMusicVolume
  end
  kitchenMusicFade = { elapsed = 0, duration = 0.75, from = currentVolume, to = 0 }
end

function startSkyMusic()
  if isAudioLocked then
    return
  end
  if not skyMusic then
    -- No track of its own yet: play the shared Living Room track instead.
    if backgroundMusic and not backgroundMusic:isPlaying() then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
      backgroundMusic:play()
    end
    return
  end

  if skyMusic:isPlaying() then
    skyMusicFade = nil
    skyMusic:setVolume(audioMusicVolume)
    return
  end

  stopBasementMusic(false)
  stopKitchenMusic(false)
  if backgroundMusic then
    backgroundMusic:stop()
    backgroundMusic:setVolume(0)
  end
  if not skyMusic:isPlaying() then
    skyMusic:stop()
    skyMusic:setVolume(0)
    skyMusic:play()
  end
  skyMusicFade = { elapsed = 0, duration = 0.75, from = 0, to = 1 }
end

function stopSkyMusic(fade)
  if not skyMusic then
    return
  end

  if not fade then
    skyMusic:stop()
    skyMusic:setVolume(0)
    skyMusicFade = nil
    return
  end

  local currentVolume = skyMusic:getVolume()
  if audioMusicVolume > 0 then
    currentVolume = currentVolume / audioMusicVolume
  end
  skyMusicFade = { elapsed = 0, duration = 0.75, from = currentVolume, to = 0 }
end

function updateSkyMusicFade(dt)
  if not skyMusicFade then
    return
  end

  skyMusicFade.elapsed = math.min(skyMusicFade.elapsed + dt, skyMusicFade.duration)
  local progress = skyMusicFade.elapsed / skyMusicFade.duration
  local volume = (skyMusicFade.from + (skyMusicFade.to - skyMusicFade.from) * progress) * audioMusicVolume
  if skyMusic then
    skyMusic:setVolume(volume)
  end

  if progress >= 1 then
    local stopping = skyMusicFade.to == 0
    skyMusicFade = nil
    if stopping and skyMusic then
      skyMusic:stop()
      skyMusic:setVolume(0)
    end
  end
end

-- Bedroom / Attic: looping stream tracks kept in View.floorTrackMusic[floorType].
-- Returns without doing anything when the current floor has no track.
function View.startFloorTrackMusic()
  local track = View.floorTrackMusic and View.floorTrackMusic[world.floorType]
  if not track or isAudioLocked then
    return
  end

  stopBasementMusic(false)
  stopKitchenMusic(false)
  stopSkyMusic(false)
  if backgroundMusic then
    backgroundMusic:stop()
    backgroundMusic:setVolume(0)
  end
  for _, other in pairs(View.floorTrackMusic) do
    if other ~= track then
      other:stop()
      other:setVolume(0)
    end
  end

  if track:isPlaying() then
    View.floorTrackFade = nil
    track:setVolume(audioMusicVolume)
    return
  end
  track:stop()
  track:setVolume(0)
  track:play()
  View.floorTrackFade = { source = track, elapsed = 0, duration = 0.75, from = 0, to = 1 }
end

function View.stopFloorTrackMusic(fade)
  if not View.floorTrackMusic then
    return
  end
  if not fade then
    for _, track in pairs(View.floorTrackMusic) do
      track:stop()
      track:setVolume(0)
    end
    View.floorTrackFade = nil
    return
  end
  for _, track in pairs(View.floorTrackMusic) do
    if track:isPlaying() then
      local currentVolume = track:getVolume()
      if audioMusicVolume > 0 then
        currentVolume = currentVolume / audioMusicVolume
      end
      View.floorTrackFade = { source = track, elapsed = 0, duration = 0.75, from = currentVolume, to = 0 }
    end
  end
end

function View.updateFloorTrackMusicFade(dt)
  local fade = View.floorTrackFade
  if not fade then
    return
  end
  fade.elapsed = math.min(fade.elapsed + dt, fade.duration)
  local progress = fade.elapsed / fade.duration
  fade.source:setVolume((fade.from + (fade.to - fade.from) * progress) * audioMusicVolume)
  if progress >= 1 then
    View.floorTrackFade = nil
    if fade.to == 0 then
      fade.source:stop()
      fade.source:setVolume(0)
    end
  end
end

-- Music ducking. Pausing the game or picking up an item must never stop, pause or seek the
-- floor music (it would restart before the drop). Instead every music source is turned
-- down to DUCK_VOLUME of its normal level and eased back up afterwards.
-- All the existing setVolume calls keep working: for registered music sources the Source
-- setVolume is wrapped so the volume the game asked for is remembered (View.duck.base) and
-- the ducked value is what actually reaches the speakers; getVolume reports the remembered
-- value, so the fade code never compounds the duck.
View.duck = {
  factor = 1, installed = false, active = false, volume = 0.275, -- 27.5% while ducked
  jingleActive = false, jingleFadeElapsed = nil,
  base = setmetatable({}, { __mode = 'k' }),
  set = setmetatable({}, { __mode = 'k' }),
}

function View.installMusicDucking()
  local duck = View.duck
  if duck.installed or not backgroundMusic then
    return
  end
  duck.installed = true
  local ok, methods = pcall(function() return getmetatable(backgroundMusic).__index end)
  if not (ok and type(methods) == 'table' and type(methods.setVolume) == 'function') then
    print('Music ducking unavailable: could not wrap Source:setVolume')
    return
  end
  local originalSet, originalGet = methods.setVolume, methods.getVolume
  duck.rawSet = originalSet
  methods.setVolume = function(source, volume, ...)
    duck.base[source] = volume
    if duck.set[source] then
      volume = volume * duck.factor
    end
    return originalSet(source, volume, ...)
  end
  methods.getVolume = function(source, ...)
    if duck.set[source] and duck.base[source] then
      return duck.base[source]
    end
    return originalGet(source, ...)
  end
  duck.rawGet = originalGet
  duck.active = true
end

-- Cultist Deal room music --------------------------------------------------------
-- First entry only: cultist_open.wav fades out over its last stretch while the music
-- fades in underneath. State lives in View.cultistCross = { sfx, duration }.
function View.cancelCultistCross()
  local cross = View.cultistCross
  if cross then
    cross.sfx:stop()
    cross.sfx:setVolume(audioSfxVolume) -- ready for the next floor
    View.cultistCross = nil
  end
end

function View.updateCultistCross()
  local cross = View.cultistCross
  if not cross then
    return
  end
  local music = View.cultistActive
  if not (music and currentRoom and currentRoom.cultistDeal) then
    View.cancelCultistCross()
    return
  end
  local progress = 1
  if cross.sfx:isPlaying() then
    local duration = cross.duration
    local fadeLength = math.min(1.0, duration * 0.5)
    progress = math.max(0, math.min(1,
      (cross.sfx:tell('seconds') - (duration - fadeLength)) / fadeLength))
  end
  music:setVolume(audioMusicVolume * progress) -- ducking is applied on top of this
  if progress >= 1 then
    View.cancelCultistCross() -- sound finished: back to full volumes
  else
    cross.sfx:setVolume(audioSfxVolume * (1 - progress))
  end
end

function View.stopCultistMusic()
  View.cancelCultistCross()
  for _, track in pairs(View.cultistTracks or {}) do
    track:stop()
  end
  View.cultistActive = nil
end

function View.playCultistTrack(key, startVolume)
  local track = View.cultistTracks and View.cultistTracks[key]
  if not track then
    return false
  end
  for _, other in pairs(View.cultistTracks) do
    if other ~= track then other:stop() end
  end
  track:setVolume(startVolume or audioMusicVolume)
  track:stop()
  track:play()
  View.cultistActive = track
  return true
end

function View.startCultistMusic(crossfadeSfx)
  if not (View.cultistTracks and View.cultistTracks.main) then
    return false
  end
  if View.cultistActive then
    return true
  end
  -- Floor and boss tracks out first.
  View.stopBossDefeatMusic()
  stopBasementMusic(true)
  stopKitchenMusic(true)
  stopSkyMusic(false)
  View.stopFloorTrackMusic(true)
  if backgroundMusic then backgroundMusic:stop() end
  local duration = crossfadeSfx and crossfadeSfx:getDuration('seconds') or 0
  if duration > 0 then
    View.cultistCross = { sfx = crossfadeSfx, duration = duration }
    return View.playCultistTrack('main', 0)
  end
  return View.playCultistTrack('main')
end

-- Called every frame: chains the next loop when the current one ends.
function View.updateCultistMusic()
  if gameState ~= 'playing' or isAudioLocked or not currentRoom or not currentRoom.cultistDeal
      or not (View.cultistTracks and View.cultistTracks.main) then
    return
  end
  local active = View.cultistActive
  if not active then
    View.startCultistMusic() -- e.g. after Continue
  elseif not active:isPlaying() then
    local key = (View.cultistTracks.alt and math.random() < 0.28) and 'alt' or 'main'
    View.cancelCultistCross()
    View.playCultistTrack(key) -- chained loops start at full volume
  end
end

function View.updateMusicDuck(dt)
  View.installMusicDucking()
  local duck = View.duck
  if not duck.active then
    return
  end
  local function register(source)
    if source and not duck.set[source] then
      if duck.base[source] == nil then
        duck.base[source] = duck.rawGet(source) / math.max(duck.factor, 0.001)
      end
      duck.set[source] = true
    end
  end
  register(backgroundMusic)
  register(bossIntroMusic)
  register(bossFightMusic)
  register(View.bossDefeatLoop)
  for _, track in pairs(View.cultistTracks or {}) do
    register(track)
  end
  register(basementOscMusic)
  register(kitchenMusic)
  register(skyMusic)
  for _, track in pairs(View.floorTrackMusic or {}) do
    register(track)
  end

  local quiet = gameState == 'paused' or gameState == 'item_selector'
    or gameState == 'debug_spawner'
    or isPickingUpItem or waitingForPickupSound
  local jinglePlaying = View.Sfx.isPlaying('enter_item_room')
    or View.Sfx.isPlaying('enter_secret_room')
  local target = quiet and duck.volume or 1
  local previous = duck.factor
  if jinglePlaying then
    duck.jingleActive = true
    duck.jingleFadeElapsed = nil
    duck.factor = 0
  else
    if duck.jingleActive then
      duck.jingleActive = false
      duck.jingleFadeElapsed = 0
    end
    if duck.jingleFadeElapsed ~= nil then
      duck.jingleFadeElapsed = math.min(0.45, duck.jingleFadeElapsed + math.max(0, dt))
      duck.factor = target * (duck.jingleFadeElapsed / 0.45)
      if duck.jingleFadeElapsed >= 0.45 then
        duck.jingleFadeElapsed = nil
      end
    elseif target < duck.factor then
      duck.factor = math.max(target, duck.factor - dt * 6) -- drops quickly
    else
      duck.factor = math.min(target, duck.factor + dt * 1.5) -- eases back up
    end
  end
  if duck.factor ~= previous then
    for source in pairs(duck.set) do
      local base = duck.base[source]
      if base then
        duck.rawSet(source, base * duck.factor)
      end
    end
  end
end

-- Only the floor-transition jingle still silences and pauses the music outright.
function pauseGameAudio(hard)
  if not hard then
    return -- pause menu and item pickups duck the music (View.updateMusicDuck) instead
  end
  local function duck(source)
    if source then
      source:setVolume(0)
      if source:isPlaying() then
        source:pause()
      end
    end
  end

  duck(backgroundMusic)
  duck(bossIntroMusic)
  duck(bossFightMusic)
  View.cancelCultistCross()
  duck(View.bossDefeatLoop)
  for _, track in pairs(View.cultistTracks or {}) do
    duck(track)
  end
  duck(basementOscMusic)
  duck(kitchenMusic)
  duck(skyMusic)
  for _, track in pairs(View.floorTrackMusic or {}) do
    duck(track)
  end
end

function resumeGameAudio()
  if isAudioLocked then
    return
  end

  local function restore(source, targetVolume)
    if source and targetVolume ~= nil then
      source:setVolume(targetVolume)
      if not source:isPlaying() then
        source:play()
      end
    end
  end

  if View.cultistActive and currentRoom and currentRoom.cultistDeal then
    restore(View.cultistActive, audioMusicVolume)
    return
  end

  if View.bossDefeatMusicActive then
    if View.bossDefeatLoop then
      restore(View.bossDefeatLoop, audioMusicVolume)
    else
      startFloorMusic()
    end
    return
  end

  if world.floorType == 'basement' then
    if not bossBattleOngoing() then
      restore(basementOscMusic, audioMusicVolume)
    end
  elseif world.floorType == 'kitchen' then
    if kitchenMusic and not bossBattleOngoing() then
      restore(kitchenMusic, audioMusicVolume)
    end
  elseif world.floorType == 'sky' then
    if backgroundMusic then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
    end

    local bossEncounterActive = currentRoom and currentRoom.boss and not currentRoom.cleared
    local bossBattleActive = bossEncounterActive or (currentRoom and currentRoom.boss
      and (clump or lilSnake or bacteria or geometric or stuffing or peeler
        or View.sogface or View.big_boned or View.dummy))
    if bossBattleActive or gameState == 'boss_intro' then
      if skyMusic then
        skyMusic:stop()
        skyMusic:setVolume(0)
      end
      return
    end

    if skyMusic and not bossBattleOngoing() then
      restore(skyMusic, audioMusicVolume)
    end
  elseif View.floorTrackMusic and View.floorTrackMusic[world.floorType] then
    if not bossBattleOngoing() then
      restore(View.floorTrackMusic[world.floorType], audioMusicVolume)
    end
  else
    restore(backgroundMusic, audioMusicVolume * math.min(1, 0.75 + math.max(0, (world and world.floorIndex or 1) - 1) * 0.04))
  end
end

function resumePausedAudio()
  do return end -- the music was only ducked, never stopped: View.updateMusicDuck eases it back
end

function View.resumePausedAudioLegacy() -- unused; kept for reference
  if isAudioLocked then
    return
  end

  local activeBoss = clump or lilSnake or bacteria or geometric or stuffing or peeler
    or View.sogface or View.big_boned or View.dummy
  if currentRoom and currentRoom.boss and activeBoss and activeBoss.alive then
    restoreBossMusicVolumes()
    bossFightMusic:play()
  else
    resumeGameAudio()
  end
end

function playerTouchesLadder()
  if not ladder then
    return false
  end

  local distanceX = player.x - ladder.x
  local distanceY = player.y - ladder.y
  return distanceX * distanceX + distanceY * distanceY <= 72 * 72
end

function transitionToNextFloor()
  if world.floorIndex >= #FLOOR_TYPES then
    return false
  end

  isAudioLocked = true
  stopBasementMusic(false)
  stopKitchenMusic(false)
  stopSkyMusic(false)
  View.stopFloorTrackMusic(false)
  hardStopMusicSources()
  bossIntroMusic:stop()
  bossFightMusic:stop()
  playFloorTransitionSound()
  floorTransitionTimer = 0
  floorTransitionTargetIndex = world.floorIndex + 1
  local nextFloorType = floorTypeForIndex(floorTransitionTargetIndex)
  floorTransitionFloorName = getFloorDisplayName(nextFloorType)
  floorTransitionLoaded = false
  floorTransitionSoundDuration = floorTransitionSound and floorTransitionSound:getDuration() or floorTransitionDuration
  pauseGameAudio(true)
  playFloorTransitionSound()
  gameState = 'floor_transition'
  return true
end

loadFloor = function(floorIndex)
  runSeed = runSeed or love.math.random(1, 9999999)
  if not runSeed or type(runSeed) ~= 'number' then
    runSeed = love.math.random(1, 9999999)
  end

  local nextFloorType = floorTypeForIndex(floorIndex)
  if not nextFloorType then
    return false, 'Unsupported floor index: ' .. tostring(floorIndex)
  end

  isAudioLocked = false
  View.stopBossDefeatMusic()
  stopBasementMusic(false)
  stopKitchenMusic(false)
  stopSkyMusic(false)
  View.stopFloorTrackMusic(false)
  bossIntroMusic:stop()
  bossFightMusic:stop()
  backgroundMusic:stop()

  View.cult:endFloor(player) -- Floor Rage ends and its HP comes back
  world.floorIndex = floorIndex
  world.floorType = nextFloorType
  world.roomType = nextFloorType
  if player then
    player.currentFloorType = world.floorType
  end
  updatePlayerSpriteForFloor()
  currentFloorDisplayName = getFloorDisplayName(nextFloorType)
  currentFloorBannerTimer = 3
  bossDefeated = false
  -- A boss fought on an earlier floor never comes back this run. The floor being left
  -- is still in `rooms`, so this also works after Continue (nothing else is saved).
  View.runBosses = View.runBosses or {}
  for _, previousRoom in ipairs(rooms or {}) do
    if previousRoom.boss and previousRoom.bossType then
      View.runBosses[previousRoom.bossType == 'crawler' and 'clump'
        or previousRoom.bossType] = true
    end
  end
  View.settleCreditCard()
  if player and player.stats.health > 0 and player.stats.health < 10 then
    player.stats.health = 10 -- Bread / Mallet's no-hearts state ends with the floor
  end
  rooms = Rooms.generate(nil, nextFloorType, runSeed + floorIndex, floorIndex, View.runBosses)
  items.active = {} -- nothing on the old floor's ground comes along
  items.stands = {}
  roomIndex = 1
  currentRoom = nil
  exploredRooms = {}
  seenRooms = {}
  enemies = {}
  clump = nil
  lilSnake = nil
  bacteria = nil
  geometric = nil
  View.sogface = nil
  View.big_boned = nil
  View.dummy = nil
  acidProjectiles = {}
  ladder = nil
  View.victoryExit = nil
  bossDeathParticles = {}
  roomRewardSpawned = false
  doorsLocked = true
  if world.floorType == 'basement' then
    startBasementMusic()
  elseif world.floorType == 'kitchen' then
    startKitchenMusic()
  elseif world.floorType == 'sky' then
    if backgroundMusic then
      backgroundMusic:stop()
      backgroundMusic:setVolume(0)
    end
    startSkyMusic()
  elseif View.floorTrackMusic and View.floorTrackMusic[world.floorType] then
    View.startFloorTrackMusic()
  else
    setFloorMusicVolume()
    backgroundMusic:play()
  end
  enterRoom(1)
  return true
end

function finishFloorTransition()
  local transitionDuration = (floorTransitionSound and floorTransitionSound:getDuration()) or floorTransitionDuration
  if not floorTransitionLoaded and floorTransitionTimer >= transitionDuration then
    local loaded, loadError = loadFloor(floorTransitionTargetIndex)
    if not loaded then
      print('Floor transition failed: ' .. tostring(loadError))
      isAudioLocked = false
      gameState = 'playing'
      floorTransitionTimer = nil
      floorTransitionTargetIndex = nil
      floorTransitionFloorName = nil
      floorTransitionLoaded = nil
      return false
    end
    floorTransitionLoaded = true
  end

  if floorTransitionTimer >= transitionDuration + 0.08 then
    isAudioLocked = false
    gameState = 'playing'
    floorTransitionTimer = nil
    floorTransitionTargetIndex = nil
    floorTransitionFloorName = nil
    floorTransitionLoaded = nil
  end
  return true
end

function triggerScreenShake(strength, duration)
  if not screenShakeEnabled then
    return
  end
  screenShakeDuration = duration or 0.2
  screenShakeTime = screenShakeDuration
  screenShakeStrength = math.max(screenShakeStrength or 0, strength)
end

function getScreenShakeOffset()
  if not screenShakeTime or screenShakeTime <= 0 then
    return 0, 0
  end

  local progress = screenShakeTime / screenShakeDuration
  local strength = screenShakeStrength * progress * progress
  return (math.random() * 2 - 1) * strength, (math.random() * 2 - 1) * strength
end

function getOfferDistance(offer)
  local distanceX = player.x - offer.x
  local distanceY = player.y - offer.baseY
  return math.sqrt(distanceX * distanceX + distanceY * distanceY)
end

function tryShopPurchase()
  if not shopOffers or isPickingUpItem then
    return false
  end
  for _, offer in ipairs(shopOffers) do
    if not offer.purchased and getOfferDistance(offer) <= 100 then
      local price = View.shopPrice(offer.definition.shopPrice)
      if player.stats.dollars >= price then
        player.stats.dollars = player.stats.dollars - price
        if View.owns(View.ITEM.CREDIT_CARD) then
          View.shopBuys = View.shopBuys + 1 -- billed when the next floor starts
        end
        items:acquire(offer.definition, player, { x = offer.x, y = offer.baseY })
        offer.purchased = true
        View.playDollarSound()
        currentRoom.shopkeeperReact = currentRoom.shopkeeperReact or 0
        pickupNotification = offer.definition
        pickupNotificationElapsed = 0
      end
      return true
    end
  end
  local entry = View.Pickups.stockInRange(currentRoom.pickupStock, player.x, player.y)
  if entry then
    if player.stats.dollars >= entry.price then
      player.stats.dollars = player.stats.dollars - entry.price
      if View.owns(View.ITEM.CREDIT_CARD) then
        View.shopBuys = View.shopBuys + 1
      end
      View.Pickups.give(player.stats, entry.kind)
      entry.purchased = true
      if not View.playDollarSound() then
        View.playPickupSound()
      end
      currentRoom.shopkeeperReact = currentRoom.shopkeeperReact or 0
    end
    return true
  end
  return false
end

function tryCultistOffer()
  if isPickingUpItem or not cultistOffer or cultistOffer.purchased or getOfferDistance(cultistOffer) > 110 then
    return false
  end
  if not View.Cultist.isDealCostValid(
      cultistOffer.costType, player, items, cultistOffer.definition.id) then
    cultistOffer.costType = View.Cultist.rollDealCost(player, items, cultistOffer.definition.id)
  end
  if not cultistOffer.costType then
    return false
  end
  cultistChoiceActive = true
  gameState = 'cultist_choice'
  return true
end

function chooseCultistPrice()
  if not cultistOffer or cultistOffer.purchased then
    return false
  end
  local paid, sacrificedName = View.Cultist.payDealCost(
    cultistOffer.costType, player, items, cultistOffer.definition.id)
  if not paid then
    print('Cultist Deal price became unavailable; rolling a valid price.')
    cultistOffer.costType = View.Cultist.rollDealCost(player, items, cultistOffer.definition.id)
    cultistChoiceActive = false
    gameState = 'playing'
    return false
  end
  local diedToCost = player.stats.health <= 0
  items:acquire(cultistOffer.definition, player, { x = cultistOffer.x, y = cultistOffer.baseY })
  if diedToCost then
    player.stats.health = 0
  end
  View.updateFrameExtras(0)
  cultistOffer.purchased = true
  pickupNotification = cultistOffer.definition
  pickupNotificationElapsed = 0
  View.screenFlash = {
    color = { 1.0, 0.48, 0.08 },
    alpha = 0.85,
    timer = 0,
    duration = 0.55,
  }
  if sacrificedName then
    items.statNotifications[#items.statNotifications + 1] = {
      x = player.x,
      y = player.y - 32,
      text = 'SACRIFICED: ' .. sacrificedName,
      positive = false,
      timer = 1.1,
      delay = 0,
    }
  end
  cultistChoiceActive = false
  gameState = player.stats.health <= 0 and 'game_over' or 'playing'
  return true
end

function drawSpecialRoomContents()
  -- The stand and item sprite are drawn by items:draw; this adds the price underneath
  -- (Shop) or the deal's cost and prompt (Cultist Deal). No name labels, like Isaac.
  local function drawOffer(offer)
    if not offer or offer.purchased then
      return
    end
    local definition = offer.definition
    local screenX = math.floor(offer.x - world.camera.x)
    local standBottom = math.floor(offer.baseY - world.camera.y) + items:standDepth()
    if currentRoom.shop then
      local price = View.shopPrice(definition.shopPrice)
      renderer:drawShopPrice(price, screenX, standBottom + 2, price < definition.shopPrice)
    else
      love.graphics.setColor(0.98, 0.88, 0.45, 1)
      love.graphics.setFont(renderer.smallFont)
      love.graphics.printf(
        View.Cultist.COST_LABELS[offer.costType] or 'UNAVAILABLE',
        screenX - 110, standBottom + 2, 220, 'center')
      love.graphics.printf('E: View deal', screenX - 100, standBottom + 20, 200, 'center')
      love.graphics.setColor(1, 1, 1, 1)
    end
  end

  local activeBoss = clump or lilSnake or bacteria or geometric or stuffing or peeler
    or View.sogface or View.big_boned or View.dummy
  if activeBoss and activeBoss.deathSequence then
    local progress = 1 - activeBoss.deathSequence.timer / activeBoss.deathSequence.duration
    local radius = 18 + progress * 110
    love.graphics.setColor(1, 0.52 + progress * 0.46, 0.1, 0.8 - progress * 0.7)
    love.graphics.circle('line', math.floor(activeBoss.x - world.camera.x), math.floor(activeBoss.y - world.camera.y), radius)
    love.graphics.setColor(1, 1, 1, 1)
  end

  if #bossDeathParticles > 0 then
    for _, particle in ipairs(bossDeathParticles) do
      love.graphics.setColor(particle.color[1], particle.color[2], particle.color[3], math.max(0, particle.life / particle.maxLife))
      love.graphics.circle('fill', math.floor(particle.x - world.camera.x), math.floor(particle.y - world.camera.y), particle.radius)
    end
    love.graphics.setColor(1, 1, 1, 1)
  end

  View.Bros:draw(currentRoom, world.camera)

  if currentRoom and currentRoom.shop then
    if not currentRoom.shopkeeperGone then
      local keeperX, keeperY = View.shopkeeperSpot(currentRoom)
      renderer:drawShopkeeper(keeperX - world.camera.x, keeperY - world.camera.y,
        View.shopkeeperFrame(currentRoom))
    end
    for _, offer in ipairs(shopOffers or {}) do
      drawOffer(offer)
    end
    for _, entry in ipairs(currentRoom.pickupStock or {}) do
      if not entry.purchased then
        local screenX = math.floor(entry.x - world.camera.x)
        local screenY = math.floor(entry.y - world.camera.y)
        renderer:drawPickupIcon(entry.kind, screenX, screenY, 1)
        renderer:drawShopPrice(entry.price, screenX, screenY + 14,
          entry.price < (entry.basePrice or entry.price))
      end
    end
    love.graphics.setColor(1, 1, 1, 1)
  elseif currentRoom and currentRoom.cultistDeal then
    drawOffer(cultistOffer)
  end

  View.drawCouchPrompt()
end

function drawCultistChoiceOverlay()
  if not cultistChoiceActive then
    return
  end
  local width = love.graphics.getWidth()
  local height = love.graphics.getHeight()
  love.graphics.setColor(0.03, 0.015, 0.04, 0.94)
  love.graphics.rectangle('fill', 0, 0, width, height)
  love.graphics.setColor(0.95, 0.82, 0.55, 1)
  love.graphics.setFont(renderer.bigFont)
  love.graphics.printf('CULTIST DEAL', 0, 34, width, 'center')
  love.graphics.setColor(1, 1, 1, 1)
  local cardKey = cultistOffer and cultistOffer.costType == 'heart' and 'health'
    or cultistOffer and cultistOffer.costType
  local cardImage = cardKey and cultistCardImages[cardKey]
  if cardImage then
    love.graphics.draw(cardImage, width / 2, height / 2 - 100, 0, 4, 4,
      cardImage:getWidth() / 2, cardImage:getHeight() / 2)
  end
  love.graphics.setFont(renderer.hudFont)
  love.graphics.printf('PRICE: ' .. (cultistOffer
    and View.Cultist.COST_LABELS[cultistOffer.costType] or 'UNAVAILABLE'),
    0, height / 2 - 30, width, 'center')
  love.graphics.setFont(renderer.smallFont)
  love.graphics.printf('1: Pay price and take the item', 0, height / 2 + 24, width, 'center')
  love.graphics.printf('Esc: Leave the deal', 0, height - 44, width, 'center')
end
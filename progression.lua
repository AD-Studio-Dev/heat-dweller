-- Floor unlocks, win counters and the achievements in achivements.xml.
-- Kept out of main.lua, which is near the 200 top-level local limit.
local Progression = {}

Progression.ATTIC, Progression.ROOF, Progression.SKY = 5, 6, 7
Progression.ROOF_UNLOCK_WINS = 5 -- Attic wins
Progression.SKY_UNLOCK_WINS = 3  -- Roof wins

-- The file has been spelled both ways; the first one found is used.
Progression.XML_PATHS = {
  'resources/achivements.xml', 'resources/achievements.xml',
  'achivements.xml', 'achievements.xml',
}

-- Only these achievements have triggers so far. Their items stay out of the item
-- pools until earned; every other achievement's items are left available, since
-- nothing could unlock them yet.
Progression.AWARDABLE = { 4, 6, 13, 14 }

local WIN_COUNTERS = { [5] = 'atticWins', [6] = 'roofWins', [7] = 'skyWins' }

local ENTITIES = { amp = '&', quot = '"', apos = "'", lt = '<', gt = '>' }

local function splitList(value)
  local list = {}
  for entry in (value or ''):gmatch('[^,]+') do
    entry = entry:match('^%s*(.-)%s*$')
    if entry ~= '' then
      list[#list + 1] = entry
    end
  end
  return list
end

-- Returns { [id] = { id, text, gfx, items = {names}, characters = {names} } }.
function Progression.parse(xml)
  local catalog = {}
  xml = (xml or ''):gsub('<!%-%-.-%-%->', '')
  for attributes in xml:gmatch('<achievement%s+(.-)/>') do
    local values = {}
    for key, value in attributes:gmatch('([%w_]+)%s*=%s*"([^"]*)"') do
      values[key] = value:gsub('&(%a+);', ENTITIES)
    end
    local id = tonumber(values.id)
    if id then
      catalog[id] = {
        id = id,
        text = values.text or ('Achievement ' .. id),
        gfx = values.gfx,
        items = splitList(values.itemunlocks),
        characters = splitList(values.characterunlocks),
      }
    end
  end
  return catalog
end

function Progression.load(filesystem)
  for _, path in ipairs(Progression.XML_PATHS) do
    if filesystem.getInfo(path) then
      local xml = filesystem.read(path)
      if xml then
        return Progression.parse(xml)
      end
    end
  end
  print('achivements.xml not found: put it at ' .. Progression.XML_PATHS[1])
  return {}
end

local function count(value)
  return math.max(0, math.floor(tonumber(value) or 0))
end

-- Copies the progression fields of a decoded profile save onto `profile`.
function Progression.restore(profile, saved)
  profile.atticWins = count(saved.atticWins)
  profile.roofWins = count(saved.roofWins)
  profile.skyWins = count(saved.skyWins)
  profile.roofUnlocked = saved.roofUnlocked == true
    or profile.atticWins >= Progression.ROOF_UNLOCK_WINS
  profile.skyUnlocked = saved.skyUnlocked == true
    or profile.roofWins >= Progression.SKY_UNLOCK_WINS
  -- Positive: wins in a row. Negative: losses in a row.
  local streak = tonumber(saved.winStreak) or 0
  profile.winStreak = streak >= 0 and math.floor(streak) or math.ceil(streak)
  -- Times Dummy has been beaten. Older profiles start from their Attic wins.
  profile.dummyKills = saved.dummyKills ~= nil and count(saved.dummyKills)
    or math.min(2, profile.atticWins)
  local earned = {}
  for _, id in ipairs(type(saved.achievements) == 'table' and saved.achievements or {}) do
    if tonumber(id) then
      earned[#earned + 1] = tonumber(id)
    end
  end
  profile.achievements = earned
end

function Progression.has(profile, id)
  for _, earned in ipairs(profile.achievements or {}) do
    if earned == id then
      return true
    end
  end
  return false
end

-- The floor whose boss ends a run. The Roof and the Sky are dormant, so this is always
-- the Attic, whatever an older profile has unlocked.
function Progression.finalFloor()
  return Progression.ATTIC
end

-- The win streak, as in The Binding of Isaac.
function Progression.recordRunWin(profile)
  profile.winStreak = math.max(1, (profile.winStreak or 0) + 1)
end

function Progression.recordDeath(profile)
  profile.winStreak = math.min(-1, (profile.winStreak or 0) - 1)
end

-- A new run started over an unfinished one: a winning streak is lost.
function Progression.abandonRun(profile)
  if (profile.winStreak or 0) > 0 then
    profile.winStreak = -1
  end
end

function Progression.newUnlocks()
  return { floors = {}, achievements = {} }
end

-- Records a win on the Attic, Roof or Sky and awards what it earns.
-- run = { floorIndex, characterName, itemCount, finished }; `finished` is true when
-- this boss ended the run. Anything new is appended to `unlocks`; the achievement
-- ids earned by this call are also returned.
function Progression.recordWin(profile, run, unlocks)
  local counter = WIN_COUNTERS[run.floorIndex]
  if counter then
    profile[counter] = (profile[counter] or 0) + 1
  end
  profile.achievements = profile.achievements or {}
  local awarded = {}
  local function award(id, earned)
    if earned and not Progression.has(profile, id) then
      profile.achievements[#profile.achievements + 1] = id
      unlocks.achievements[#unlocks.achievements + 1] = id
      awarded[#awarded + 1] = id
    end
  end
  local attic = profile.atticWins or 0
  award(4, attic >= 1)
  award(6, attic >= 2)
  award(14, attic >= 10)
  award(13, run.finished and (run.itemCount or 0) >= 10)
  return awarded
end

-- Lower-case names of items that must not appear in pools yet.
function Progression.lockedItemNames(profile, catalog)
  local locked = {}
  for _, id in ipairs(Progression.AWARDABLE) do
    if catalog[id] and not Progression.has(profile, id) then
      for _, name in ipairs(catalog[id].items) do
        locked[name:lower()] = true
      end
    end
  end
  return locked
end

-- Marks every character an earned achievement unlocks.
function Progression.applyCharacters(profile, catalog, characters)
  for _, id in ipairs(profile.achievements or {}) do
    for _, name in ipairs(catalog[id] and catalog[id].characters or {}) do
      for _, character in ipairs(characters) do
        if character.name == name then
          character.isUnlocked = true
        end
      end
    end
  end
end

-- Turns `unlocks` into lines for the victory screen. Items that aren't in items.xml
-- (or have no sprite) and unknown characters are left out until they exist.
function Progression.describe(unlocks, catalog, definitions, characters)
  local lines = {}
  local function add(kind, text)
    lines[#lines + 1] = { kind = kind, text = text }
  end
  for _, floor in ipairs(unlocks.floors or {}) do
    add('floor', 'New floor: ' .. floor)
  end
  for _, id in ipairs(unlocks.achievements or {}) do
    local entry = catalog[id]
    if entry then
      for _, name in ipairs(entry.characters) do
        for _, character in ipairs(characters) do
          if character.name == name then
            add('character', 'New character: ' .. name)
          end
        end
      end
      for _, name in ipairs(entry.items) do
        for _, definition in pairs(definitions) do
          if definition.image and definition.name:lower() == name:lower() then
            add('item', 'New item: ' .. definition.name)
          end
        end
      end
    end
  end
  for _, id in ipairs(unlocks.achievements or {}) do
    add('achievement', 'Achievement: ' .. (catalog[id] and catalog[id].text or ('#' .. id)))
  end
  return lines
end

return Progression
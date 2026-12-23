-- Menu model for the F6 debug spawner (only reachable with DEBUG_KEYS).
-- This file holds the list, search and navigation. main.lua does the spawning
-- (View.debugSpawn) and renderer.lua draws it (Renderer:drawDebugSpawner).
local DebugSpawner = {}
DebugSpawner.__index = DebugSpawner

DebugSpawner.CATEGORIES = { 'Beggars', 'Dollars', 'Flames', 'Items', 'Bosses' }
DebugSpawner.VISIBLE_ROWS = 10

local function pickupEntries(kind, label)
  return {
    { label = 'Drop 1 ' .. label .. ' on the floor', action = 'drop', kind = kind, count = 1 },
    { label = 'Drop 5 on the floor', action = 'drop', kind = kind, count = 5 },
    { label = 'Drop 10 on the floor', action = 'drop', kind = kind, count = 10 },
    { label = 'Add 10 straight to Matthew', action = 'grant', kind = kind, count = 10 },
  }
end

function DebugSpawner.new(bosses)
  local self = setmetatable({ category = 1, selection = 1, scroll = 0, search = '' },
    DebugSpawner)
  local bossEntries = {}
  for _, boss in ipairs(bosses) do
    bossEntries[#bossEntries + 1] = { label = boss.name, action = 'boss', boss = boss }
  end
  self.lists = {
    {
      { label = 'Cash Bro', action = 'bro', kinds = { 'cash' } },
      { label = 'Flame Bro', action = 'bro', kinds = { 'flame' } },
      { label = 'Both Bros', action = 'bro', kinds = { 'cash', 'flame' } },
    },
    pickupEntries('dollar', 'Dollar'),
    pickupEntries('flame', 'Flame'),
    {}, -- items, filled by open()
    bossEntries,
  }
  return self
end

-- `definitions` is items.definitions. Items without a sprite can't be spawned.
function DebugSpawner:open(definitions)
  local list = {}
  for id, definition in pairs(definitions) do
    if definition.image then
      list[#list + 1] = {
        label = definition.name, detail = '#' .. tostring(id), action = 'item', id = id,
      }
    end
  end
  table.sort(list, function(a, b)
    if a.label:lower() ~= b.label:lower() then return a.label:lower() < b.label:lower() end
    return tostring(a.id) < tostring(b.id)
  end)
  self.lists[4] = list
  self.search, self.hit = '', nil
  self:setCategory(self.category) -- reopens on the last category used
end

function DebugSpawner:isSearchable()
  return DebugSpawner.CATEGORIES[self.category] == 'Items'
end

function DebugSpawner:entries()
  local list = self.lists[self.category]
  if not self:isSearchable() or self.search == '' then
    return list
  end
  local needle, found = self.search:lower(), {}
  for _, entry in ipairs(list) do
    if (entry.label:lower() .. ' ' .. entry.detail):find(needle, 1, true) then
      found[#found + 1] = entry
    end
  end
  return found
end

function DebugSpawner:setCategory(index)
  self.category = (index - 1) % #DebugSpawner.CATEGORIES + 1
  self.selection, self.scroll = 1, 0
end

-- Moves the highlight, wrapping at both ends, and keeps it on screen.
function DebugSpawner:move(step)
  local count = #self:entries()
  if count == 0 then return end
  self.selection = (self.selection - 1 + step) % count + 1
  if self.selection <= self.scroll then
    self.scroll = self.selection - 1
  elseif self.selection > self.scroll + DebugSpawner.VISIBLE_ROWS then
    self.scroll = self.selection - DebugSpawner.VISIBLE_ROWS
  end
end

-- Returns 'close', or 'spawn' plus the chosen entry, or nil.
function DebugSpawner:keypressed(key)
  if key == 'escape' or key == 'f6' then
    return 'close'
  elseif key == 'up' then
    self:move(-1)
  elseif key == 'down' then
    self:move(1)
  elseif key == 'left' then
    self:setCategory(self.category - 1)
  elseif key == 'right' or key == 'tab' then
    self:setCategory(self.category + 1)
  elseif key == 'backspace' then
    if self:isSearchable() and self.search ~= '' then
      -- Drop one whole UTF-8 character.
      self.search = self.search:gsub('[%z\1-\127\194-\244][\128-\191]*$', '')
      self.selection, self.scroll = 1, 0
    end
  elseif key == 'return' or key == 'kpenter' then
    local entry = self:entries()[self.selection]
    if entry then return 'spawn', entry end
  end
end

function DebugSpawner:textinput(text)
  if self:isSearchable() then
    self.search = self.search .. text
    self.selection, self.scroll = 1, 0
  end
end

function DebugSpawner:wheel(y)
  if y ~= 0 then
    self:move(y > 0 and -1 or 1)
  end
end

local function inside(rect, x, y)
  return x >= rect.x and x <= rect.x + rect.width and y >= rect.y and y <= rect.y + rect.height
end

-- `self.hit` holds the tab and row rectangles from the last draw (canvas pixels).
function DebugSpawner:click(x, y)
  local hit = self.hit
  if not hit then return end
  for index, rect in ipairs(hit.tabs) do
    if inside(rect, x, y) then
      self:setCategory(index)
      return
    end
  end
  for _, rect in ipairs(hit.rows) do
    if inside(rect, x, y) then
      self.selection = rect.index
      local entry = self:entries()[rect.index]
      if entry then return 'spawn', entry end
    end
  end
end

return DebugSpawner
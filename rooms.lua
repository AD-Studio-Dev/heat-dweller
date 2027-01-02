-- Procedural room graphs for the supported run floors.
local Bros = require('bros')
local Rooms = {}

Rooms.floorTypes = {
  'basement',
  'living_room',
  'kitchen',
  'bedroom',
  'attic',
} -- the Attic is the final floor; Roof / Sky code below is dormant

local floorNames = {
  basement = 'Basement',
  living_room = 'Living Room',
  kitchen = 'Kitchen',
  bedroom = 'Bedroom',
  attic = 'Attic',
  roof = 'Roof',
  sky = 'The Sky',
}

-- Floor colours, read by main.lua's drawWorld (FLOOR_PALETTES points here).
-- `base` fills the room, `tile` is each floor tile (used when a floor has no tile
-- image in resources/gfx/tiles/). Wall colours below are derived from `tile`.
local function hex(value)
  return {
    tonumber(value:sub(2, 3), 16) / 255,
    tonumber(value:sub(4, 5), 16) / 255,
    tonumber(value:sub(6, 7), 16) / 255,
  }
end

Rooms.floorPalettes = {
  basement = { base = hex('#2F2825'), tile = hex('#2F2825') },
  living_room = { base = hex('#3B2326'), tile = hex('#3B2326') },
  kitchen = { base = hex('#473827'), tile = hex('#473827') },
  bedroom = { base = hex('#4A3957'), tile = hex('#4A3957') },
  attic = { base = { 0.2, 0.16, 0.11 }, tile = { 0.29, 0.23, 0.15 } },
  roof = { base = { 0.13, 0.19, 0.25 }, tile = { 0.18, 0.27, 0.35 } },
  sky = { base = { 0.784, 0.886, 0.980 }, tile = { 0.863, 0.933, 1.0 } }, -- #c8e2fa / #dceeff
}

-- Wall looks for the frame drawn around every room (renderer.lua,
-- Renderer:drawRoomFrame / drawWallBand). Each wall is built from its floor:
--   material  'stone' (subtle masonry lines), 'panel' (wood wainscot), 'plank'
--             (wooden boards), 'plaster' (smooth wall over a baseboard) or 'smooth'
--   shade     wall face = floor colour * shade, so walls sit darker than the floor
--   floor     colour to derive from when it isn't the floor palette's `tile`
--             (the Roof's real floor is its #7a4942 brick image)
--   face / mortar  explicit colours, for floors with no palette yet
--   glow      optional pulsing overlay {r, g, b, a}
-- `cap` (the cut-away rim along the outer edge) is always a near-black charcoal.
-- Add an entry here when a new floor type is added; unknown floors fall back to
-- the basement look. `cellar` (sewer-style stone) and `burning_basement` are
-- ready for when those floors exist.
Rooms.wallThemes = {
  basement = { material = 'stone', shade = 0.62 },
  cellar = { material = 'stone', face = { 0.16, 0.19, 0.23 }, mortar = { 0.06, 0.07, 0.09 } },
  burning_basement = {
    material = 'stone', face = { 0.3, 0.12, 0.075 }, mortar = { 0.11, 0.035, 0.025 },
    glow = { 1, 0.4, 0.08, 0.16 },
  },
  living_room = { material = 'panel', shade = 0.66 },
  kitchen = { material = 'plaster', shade = 0.64 },
  bedroom = { material = 'plaster', shade = 0.62 },
  attic = { material = 'plank', shade = 0.64 },
  roof = { material = 'stone', shade = 0.58, floor = hex('#7A4942') },
  sky = { material = 'smooth', shade = 0.8, glow = { 1, 1, 1, 0.06 } },
}

-- Special rooms recolour their floor's walls (multiplied per channel).
local roomWallTints = {
  shop = { 1.25, 0.95, 0.55 },
  deal = { 0.95, 0.5, 1.0 },
  secret = { 0.7, 0.68, 0.76 },
}

local WALL_MORTAR_SHADE = 0.45 -- joints / seams relative to the wall face
local wallThemeCache = {}

local function scaled(color, factor)
  return { color[1] * factor, color[2] * factor, color[3] * factor }
end

-- Returns { face, mortar, cap, glow, material } for a floor type, optionally tinted
-- for a special room type ('shop', 'deal', 'secret'). Results are cached; don't
-- modify them.
function Rooms.getWallTheme(floorType, roomType)
  local key = tostring(floorType) .. '|' .. tostring(roomType)
  local cached = wallThemeCache[key]
  if cached then
    return cached
  end

  local known = Rooms.wallThemes[floorType] ~= nil
  local base = Rooms.wallThemes[floorType] or Rooms.wallThemes.basement
  local palette = Rooms.floorPalettes[known and floorType or 'basement'] or Rooms.floorPalettes.basement
  local floorColor = base.floor or palette.tile
  local baseFace = base.face or scaled(floorColor, base.shade or 0.62)
  local baseMortar = base.mortar or scaled(baseFace, WALL_MORTAR_SHADE)
  -- Near-black charcoal rim, carrying just a hint of the wall's hue.
  local baseCap = base.cap or {
    0.035 + baseFace[1] * 0.08, 0.035 + baseFace[2] * 0.08, 0.038 + baseFace[3] * 0.08,
  }

  local tint = roomWallTints[roomType] or { 1, 1, 1 }
  local function tinted(color)
    return {
      math.min(1, color[1] * tint[1]),
      math.min(1, color[2] * tint[2]),
      math.min(1, color[3] * tint[3]),
    }
  end
  local theme = {
    face = tinted(baseFace),
    mortar = tinted(baseMortar),
    cap = tinted(baseCap),
    glow = base.glow,
    material = base.material or 'stone',
  }
  wallThemeCache[key] = theme
  return theme
end

local directions = {
  { name = 'up', dx = 0, dy = -1, opposite = 'down' },
  { name = 'down', dx = 0, dy = 1, opposite = 'up' },
  { name = 'left', dx = -1, dy = 0, opposite = 'right' },
  { name = 'right', dx = 1, dy = 0, opposite = 'left' },
}

local function roomKey(x, y)
  return string.format('%d:%d', x, y)
end

local function makeRandom(seed)
  local state = math.floor(seed) % 2147483647
  if state <= 0 then
    state = state + 2147483646
  end
  return function(minimum, maximum)
    state = state * 48271 % 2147483647
    if minimum then
      return minimum + state % (maximum - minimum + 1)
    end
    return state / 2147483647
  end
end

-- Every room is a 15 x 9 tile grid (960 x 576 px, 64 px tiles).
-- The outer ring of tiles is the stone wall frame (see renderer.lua).
-- Walls/obstacles stay inside the playable interior (tile columns 1-13, rows 1-7),
-- off the center tile the player spawns on, and clear of all four doorways.
local TILE = 64
Rooms.TILE, Rooms.WIDTH, Rooms.HEIGHT = TILE, 15 * TILE, 9 * TILE

-- Box blocks are whole-tile rectangles: the collision box is exactly the area the
-- boxes are drawn over (main.lua draws one box per tile cell of this rectangle).
local function tileRect(col, row, cols, rows)
  return { x = col * TILE, y = row * TILE, width = cols * TILE, height = rows * TILE, solid = true }
end

local function overlaps(a, b, pad)
  return a.x < b.x + b.width + pad and b.x < a.x + a.width + pad
    and a.y < b.y + b.height + pad and b.y < a.y + a.height + pad
end

-- Density limits. None of this draws a random number, so seeded floors keep the same
-- room graph, enemy placement and layout rolls; only over-full layouts get trimmed.
local MAX_BEDS_PER_ROOM = 1
-- Most box tiles (1 tile = 64 x 64 px) one room may contain, by floor. A room is 13 x 7
-- walkable tiles, so boxes alone take at most about 5% of it.
local MAX_BOX_TILES = { default = 5, living_room = 4, kitchen = 4, bedroom = 3 }
local BOSS_ROOM_MAX_BOX_TILES = 2 -- boss rooms: room to dodge and fight

local function boxTiles(rect)
  return (rect.width / TILE) * (rect.height / TILE)
end

-- Shrinks (then, only if a block is a single tile, drops) the biggest box blocks until
-- the room is within its tile budget. Shrinking cuts the longer side by one tile from
-- the far end, so blocks stay on the tile grid and inside the room.
local function limitBoxDensity(layout, floorType, maxTiles)
  maxTiles = maxTiles or MAX_BOX_TILES[floorType] or MAX_BOX_TILES.default
  local walls = layout.walls
  while true do
    local total, biggest, biggestIndex = 0, nil, nil
    for index, wall in ipairs(walls) do
      total = total + boxTiles(wall)
      if not biggest or boxTiles(wall) >= boxTiles(biggest) then
        biggest, biggestIndex = wall, index
      end
    end
    if total <= maxTiles or not biggest then
      return
    end
    if biggest.width > TILE and biggest.width > biggest.height then
      biggest.width = biggest.width - TILE
    elseif biggest.height > TILE then
      biggest.height = biggest.height - TILE
    elseif biggest.width > TILE then
      biggest.width = biggest.width - TILE
    else
      table.remove(walls, biggestIndex)
    end
  end
end

local function makeLayout(random, floorType)
  local pattern = random(1, 4)
  local walls
  if pattern == 1 then -- two 1x3 pillars
    walls = { tileRect(random(3, 5), random(1, 2), 1, 3), tileRect(random(9, 11), random(4, 5), 1, 3) }
  elseif pattern == 2 then -- two 3x1 bars, top left and bottom right of the center
    walls = { tileRect(random(2, 4), 2, 3, 1), tileRect(random(8, 10), 6, 3, 1) }
  elseif pattern == 3 then -- one 2x3 block on the right
    walls = { tileRect(random(9, 10), random(2, 3), 2, 3) }
  else -- two 2x2 blocks
    walls = { tileRect(random(3, 4), random(2, 3), 2, 2), tileRect(random(9, 10), random(4, 5), 2, 2) }
  end

  local layout = {
    floor = floorType,
    pattern = pattern,
    walls = walls,
    obstacles = {},
    decorations = {},
  }

  local bedCount = 0
  local function obstacle(x, y, width, height, style)
    if style == 'bed' then -- never more than MAX_BEDS_PER_ROOM beds in one room
      if bedCount >= MAX_BEDS_PER_ROOM then
        return
      end
      bedCount = bedCount + 1
    end
    -- Furniture (bed, couch, ...) is solid over its whole drawn rectangle: the bed's
    -- 256 x 128 px (4 x 2 tiles) frame and mattress included.
    local item = { x = x, y = y, width = width, height = height, style = style, solid = true }
    layout.obstacles[#layout.obstacles + 1] = item
    layout.decorations[#layout.decorations + 1] = item
  end

  if floorType == 'living_room' then
    obstacle(128, 128, 240, 96, 'couch')
    obstacle(704, 352, 128, 96, 'table')
  elseif floorType == 'kitchen' then
    obstacle(128, 128, 256, 80, 'counter')
    obstacle(576, 368, 256, 80, 'cabinet')
  elseif floorType == 'bedroom' then
    obstacle(128, 128, 256, 128, 'bed')
    obstacle(704, 368, 128, 80, 'dresser')
  elseif floorType == 'attic' then
    obstacle(128, 128, 96, 128, 'crate')
    obstacle(704, 320, 96, 160, 'crate')
    layout.decorations[#layout.decorations + 1] = { type = 'cobweb', x = 70, y = 70 }
    layout.decorations[#layout.decorations + 1] = { type = 'cobweb', x = Rooms.WIDTH - 70, y = 70 }
    layout.decorations[#layout.decorations + 1] = { type = 'rafter', y = 110 }
    layout.decorations[#layout.decorations + 1] = { type = 'rafter', y = Rooms.HEIGHT - 110 }
  elseif floorType == 'roof' then
    layout.decorations[#layout.decorations + 1] = { type = 'roof_edge' }
  elseif floorType == 'sky' then
    obstacle(96, 100, 160, 34, 'cloud_platform')
    obstacle(656, 420, 180, 34, 'cloud_platform')
    layout.decorations[#layout.decorations + 1] = { type = 'cloud', x = 150, y = 420, scale = 1.4 }
    layout.decorations[#layout.decorations + 1] = { type = 'cloud', x = 760, y = 200, scale = 1.8 }
  end

  if floorType == 'attic' then -- smaller blocks, still snapped to whole tiles
    for _, wall in ipairs(layout.walls) do
      wall.width = math.max(TILE, math.floor(wall.width * 0.72 / TILE + 0.5) * TILE)
      wall.height = math.max(TILE, math.floor(wall.height * 0.78 / TILE + 0.5) * TILE)
    end
  end

  -- Drop any wall that would sit on top of (or flush against) a furniture obstacle.
  for index = #layout.walls, 1, -1 do
    for _, item in ipairs(layout.obstacles) do
      if overlaps(layout.walls[index], item, 32) then
        table.remove(layout.walls, index)
        break
      end
    end
  end

  limitBoxDensity(layout, floorType)

  -- Open air: no cardboard boxes on the Roof or in the Sky. The random draws above still
  -- happen, so every other roll of a seeded floor is unchanged.
  if floorType == 'roof' or floorType == 'sky' then
    layout.walls = {}
  end

  return layout
end

local MAX_ANGELS_PER_ROOM = 4 -- keep in sync with StationaryAngel.MAX_PER_ROOM

-- True when a circle of `clearance` px around (x, y) touches any rectangle.
local function touchesRect(x, y, clearance, rects)
  for _, rect in ipairs(rects or {}) do
    local closestX = math.max(rect.x, math.min(x, rect.x + rect.width))
    local closestY = math.max(rect.y, math.min(y, rect.y + rect.height))
    local offsetX, offsetY = x - closestX, y - closestY
    if offsetX * offsetX + offsetY * offsetY < clearance * clearance then
      return true
    end
  end
  return false
end

-- Stationary Angels never move, so they must not sit inside a wall or obstacle
-- (shots couldn't reach them and the room would never clear).
local function makeSkyEnemies(random, layout)
  local slots = {
    { 288, 192 }, { 480, 192 }, { 672, 192 },
    { 288, 384 }, { 480, 384 }, { 672, 384 },
    { 384, 288 }, { 576, 288 },
  }
  local free = {}
  for _, slot in ipairs(slots) do
    if not touchesRect(slot[1], slot[2], 90, layout and layout.walls)
        and not touchesRect(slot[1], slot[2], 90, layout and layout.obstacles) then
      free[#free + 1] = slot
    end
  end
  if #free == 0 then
    free[1] = { Rooms.WIDTH / 2, Rooms.HEIGHT / 2 }
  end

  local enemies = {}
  -- Weighted toward fewer angels: 1 (33%), 2 (33%), 3 (17%), 4 (17%).
  local countChoices = { 1, 1, 2, 2, 3, 4 }
  local count = math.min(
    countChoices[random(1, #countChoices)], MAX_ANGELS_PER_ROOM, #free
  )
  for index = 1, count do
    local slot = table.remove(free, random(1, #free))
    enemies[#enemies + 1] = {
      type = 'stationaryangel',
      x = slot[1],
      y = slot[2],
      startDelay = (index - 1) * 1.0, -- staggers the angels' first bursts
    }
  end
  return enemies
end

-- Ground enemies spawn on tile centers in the middle of the room (tile columns
-- 3-11, rows 3-5 = x 224-736, y 224-352): inside the 960x576 room, away from the
-- doorways the player arrives through, and not on any wall or obstacle.
local function randomSpawn(random, layout)
  local function touchesBag(x, y, clearance)
    for _, bag in ipairs(layout.trashBags or {}) do
      local left, top = bag.x - bag.width / 2, bag.y - bag.height / 2
      local closestX = math.max(left, math.min(x, left + bag.width))
      local closestY = math.max(top, math.min(y, top + bag.height))
      local dx, dy = x - closestX, y - closestY
      if dx * dx + dy * dy < clearance * clearance then
        return true
      end
    end
    return false
  end
  local x, y
  for _ = 1, 40 do
    x = random(3, 11) * TILE + TILE / 2
    y = random(3, 5) * TILE + TILE / 2
    if not touchesRect(x, y, 48, layout.walls)
        and not touchesRect(x, y, 48, layout.obstacles)
        and not touchesBag(x, y, 48) then
      break
    end
  end
  return x, y
end

local TRASH_BAG_SETTINGS = {
  basement = { chance = 0.95, minimum = 3, maximum = 6 },
  kitchen = { chance = 0.95, minimum = 3, maximum = 6 },
  living_room = { chance = 0.8, minimum = 2, maximum = 4 },
  bedroom = { chance = 0.5, minimum = 1, maximum = 3 },
  attic = { chance = 0.3, minimum = 1, maximum = 2 },
}

local function makeTrashBags(random, floorType, layout)
  local settings = TRASH_BAG_SETTINGS[floorType]
  local bags = {}
  if not settings or random() >= settings.chance then
    return bags
  end

  local all, edges, corners = {}, {}, {}
  for y = TILE * 1.5, Rooms.HEIGHT - TILE * 1.5, TILE do
    for x = TILE * 1.5, Rooms.WIDTH - TILE * 1.5, TILE do
      local blocksDoor = ((x < 160 or x > Rooms.WIDTH - 160)
          and math.abs(y - Rooms.HEIGHT / 2) < 96)
        or ((y < 160 or y > Rooms.HEIGHT - 160)
          and math.abs(x - Rooms.WIDTH / 2) < 96)
      local blocksCenter = math.abs(x - Rooms.WIDTH / 2) < 128
        and math.abs(y - Rooms.HEIGHT / 2) < 96
      if not blocksDoor and not blocksCenter
          and not touchesRect(x, y, 22, layout.walls)
          and not touchesRect(x, y, 22, layout.obstacles) then
        local spot = { x = x, y = y }
        all[#all + 1] = spot
        local nearLeft = x <= TILE * 3
        local nearRight = x >= Rooms.WIDTH - TILE * 3
        local nearTop = y <= TILE * 2
        local nearBottom = y >= Rooms.HEIGHT - TILE * 2
        if nearLeft or nearRight or nearTop or nearBottom then
          edges[#edges + 1] = spot
        end
        if (nearLeft or nearRight) and (nearTop or nearBottom) then
          corners[#corners + 1] = spot
        end
      end
    end
  end

  local count = random(settings.minimum, settings.maximum)
  for _ = 1, math.min(count, #all) do
    local pool = all
    local roll = random()
    if roll < 0.4 and #corners > 0 then
      pool = corners
    elseif roll < 0.85 and #edges > 0 then
      pool = edges
    end
    local spot = table.remove(pool, random(1, #pool))
    for _, candidates in ipairs({ all, edges, corners }) do
      for index = #candidates, 1, -1 do
        if candidates[index] == spot then
          table.remove(candidates, index)
        end
      end
    end
    bags[#bags + 1] = {
      kind = 'trash_bag',
      x = spot.x,
      y = spot.y,
      width = 32,
      height = 32,
      health = 9,
      maxHealth = 9,
      frame = 1,
      solid = true,
      alive = true,
    }
  end
  return bags
end

local function makeEnemies(random, floorType, layout)
  local enemyTypesByFloor = {
    basement = { 'spider', 'fly', 'centipede', 'breathless', 'panicker', 'puffer', 'aimless', 'linked' },
    living_room = { 'spider', 'centipede', 'breathless', 'panicker', 'puffer', 'aimless', 'linked' },
    kitchen = { 'mini_banana', 'fly', 'centipede', 'breathless', 'panicker', 'puffer', 'aimless', 'linked' },
    bedroom = { 'spider', 'centipede', 'breathless', 'panicker', 'puffer', 'aimless', 'linked' },
    attic = { 'spider', 'fly', 'centipede', 'breathless', 'panicker', 'puffer', 'aimless', 'linked' },
    roof = { 'fly', 'centipede', 'breathless', 'panicker', 'puffer', 'aimless', 'linked' },
    sky = { 'stationaryangel' },
  }
  local enemyTypes = enemyTypesByFloor[floorType] or enemyTypesByFloor.basement

  if floorType == 'sky' then
    return makeSkyEnemies(random, layout)
  end
  local minimumCount = (floorType == 'sky' or floorType == 'roof') and 3 or 2
  local special = floorType == 'living_room' and random() < 0.2
  local fixedTypes = special and { 'spider', 'spider' } or nil
  local count = fixedTypes and #fixedTypes or random(minimumCount, 4)
  local enemies = {}
  for index = 1, count do
    local x, y = randomSpawn(random, layout)
    enemies[index] = {
      type = fixedTypes and fixedTypes[index] or enemyTypes[random(1, #enemyTypes)],
      x = x,
      y = y,
    }
  end

  return enemies
end

-- Every rectangle in a layout that blocks movement: box blocks (layout.walls) plus
-- furniture (layout.obstacles). Collision is rectangle based, not a cell grid, because
-- furniture sits on pixel positions (the bed at x = 160 is not tile aligned); a cell flag
-- grid would mark partial tiles and over- or under-block it. This list is what the player
-- and enemies collide with. Projectiles keep their own rule and still use layout.walls.
function Rooms.solidRects(layout)
  local solids = {}
  for _, wall in ipairs(layout.walls or {}) do
    if wall.solid ~= false then
      solids[#solids + 1] = wall
    end
  end
  for _, item in ipairs(layout.obstacles or {}) do
    if item.solid ~= false then
      solids[#solids + 1] = item
    end
  end
  for _, bag in ipairs(layout.trashBags or {}) do
    if bag.solid then
      solids[#solids + 1] = {
        x = bag.x - bag.width / 2,
        y = bag.y - bag.height / 2,
        width = bag.width,
        height = bag.height,
      }
    end
  end
  return solids
end

function Rooms.bossLadderPosition(room, width, height, wall)
  width = width or Rooms.WIDTH
  height = height or Rooms.HEIGHT
  wall = wall or TILE
  local x = width / 2
  if (room and room.doors and room.doors.up)
      or (room and room.connections and room.connections.up) then
    x = x + 112
  end
  return x, math.min(height - wall - 80, wall + 44)
end

function Rooms.clearBossObstacleZones(layout, ladderX, ladderY, rewardX, rewardY)
  if type(layout) ~= 'table' then
    return
  end

  rewardX = rewardX or Rooms.WIDTH / 2
  rewardY = rewardY or Rooms.HEIGHT / 2 + 55
  local zones = {
    { x = ladderX - 60, y = ladderY - 80, width = 120, height = 160 },
    { x = rewardX - 70, y = rewardY - 70, width = 140, height = 140 },
  }
  local function overlapsZone(rect, zone)
    return rect.x < zone.x + zone.width and zone.x < rect.x + rect.width
      and rect.y < zone.y + zone.height and zone.y < rect.y + rect.height
  end
  local function hitsClearance(rect)
    for _, zone in ipairs(zones) do
      if overlapsZone(rect, zone) then
        return true
      end
    end
    return false
  end

  local removedObstacles = {}
  for _, list in ipairs({ layout.walls or {}, layout.obstacles or {} }) do
    for index = #list, 1, -1 do
      if hitsClearance(list[index]) then
        removedObstacles[list[index]] = true
        table.remove(list, index)
      end
    end
  end
  for index = #(layout.floorHoles or {}), 1, -1 do
    local hole = layout.floorHoles[index]
    for _, zone in ipairs(zones) do
      local closestX = math.max(zone.x, math.min(hole.x, zone.x + zone.width))
      local closestY = math.max(zone.y, math.min(hole.y, zone.y + zone.height))
      local dx, dy = closestX - hole.x, closestY - hole.y
      local radius = hole.radius or 0
      if dx * dx + dy * dy < radius * radius then
        table.remove(layout.floorHoles, index)
        break
      end
    end
  end
  for index = #(layout.decorations or {}), 1, -1 do
    if removedObstacles[layout.decorations[index]] then
      table.remove(layout.decorations, index)
    end
  end
end

-- Floor layout, after The Binding of Isaac: Rebirth: rooms grow outward from the
-- centre of a 13x13 grid. gridX / gridY are offsets from that centre (the start).
local GRID_SIZE = 13
local GRID_HALF = (GRID_SIZE - 1) / 2
Rooms.GRID_SIZE = GRID_SIZE

-- floorDepth 1 = 8-9 rooms, 2 = 11-12, 3 = 15-16, 4 = 18-19, 5+ = 20.
function Rooms.roomCount(floorDepth, random)
  return math.min(20, random(0, 1) + 5 + math.floor(floorDepth * 10 / 3))
end

function Rooms.minDeadEnds(floorDepth)
  return floorDepth >= 2 and 6 or 5
end

local function inGrid(x, y)
  return math.abs(x) <= GRID_HALF and math.abs(y) <= GRID_HALF
end

local function neighbourCount(occupied, x, y)
  local count = 0
  for _, direction in ipairs(directions) do
    if occupied[roomKey(x + direction.dx, y + direction.dy)] then
      count = count + 1
    end
  end
  return count
end

-- One expansion attempt. Returns the cells and the occupancy map; the result may be
-- short of `target` rooms if the branches boxed themselves in.
local function growCells(random, target)
  local cells = { { x = 0, y = 0 } }
  local occupied = { [roomKey(0, 0)] = 1 }
  local queue, head, restarts = { 1 }, 1, 0
  while #cells < target do
    if head > #queue then -- ran dry: branch from the start again, a few times
      restarts = restarts + 1
      if restarts > 4 then break end
      queue[#queue + 1] = 1
    end
    local parent = cells[queue[head]]
    head = head + 1
    for _, direction in ipairs(directions) do
      if #cells >= target then break end
      local x, y = parent.x + direction.dx, parent.y + direction.dy
      -- A free cell touching only its parent (2+ neighbours would make a blob or
      -- a loop), then a coin flip so the paths wander and fork.
      if inGrid(x, y) and not occupied[roomKey(x, y)]
          and neighbourCount(occupied, x, y) < 2 and random() < 0.5 then
        cells[#cells + 1] = { x = x, y = y }
        occupied[roomKey(x, y)] = #cells
        queue[#queue + 1] = #cells
      end
    end
  end
  return cells, occupied
end

-- Where a Cultist Deal can attach to the boss room: a free cell whose only
-- neighbour is the boss room, so it never needs a door to anything else.
local function findDealSlot(occupied, bossX, bossY)
  for _, name in ipairs({ 'up', 'right', 'down', 'left' }) do
    for _, direction in ipairs(directions) do
      if direction.name == name then
        local x, y = bossX + direction.dx, bossY + direction.dy
        if inGrid(x, y) and not occupied[roomKey(x, y)]
            and neighbourCount(occupied, x, y) == 1 then
          return direction, x, y
        end
      end
    end
  end
  return nil
end

-- Dead ends (one neighbour, start excluded), farthest from the start first. The
-- distance is the number of doors walked; ties go to the room generated later.
local function sortedDeadEnds(cells, occupied)
  local distance, queue, head = { [1] = 0 }, { 1 }, 1
  while head <= #queue do
    local id = queue[head]
    head = head + 1
    for _, direction in ipairs(directions) do
      local nextId = occupied[roomKey(cells[id].x + direction.dx, cells[id].y + direction.dy)]
      if nextId and not distance[nextId] then
        distance[nextId] = distance[id] + 1
        queue[#queue + 1] = nextId
      end
    end
  end
  local deadEnds = {}
  for id = 2, #cells do
    if neighbourCount(occupied, cells[id].x, cells[id].y) == 1 then
      deadEnds[#deadEnds + 1] = id
    end
  end
  table.sort(deadEnds, function(a, b)
    if distance[a] ~= distance[b] then return distance[a] > distance[b] end
    return a > b
  end)
  return deadEnds, distance
end

-- Retries until the layout has the exact room count, enough dead ends and space
-- beside the boss room for a Cultist Deal.
local function generateTopology(random, target, minimumDeadEnds, requireAdjacentItem)
  for attempt = 1, 20000 do
    local cells, occupied = growCells(random, target)
    if #cells == target then
      local deadEnds, distance = sortedDeadEnds(cells, occupied)
      local hasAdjacentItemDeadEnd = not requireAdjacentItem
      if requireAdjacentItem then
        for index = 3, #deadEnds do
          if distance[deadEnds[index]] == 1 then
            hasAdjacentItemDeadEnd = true
            break
          end
        end
      end
      if #deadEnds >= minimumDeadEnds and hasAdjacentItemDeadEnd then
        local boss = cells[deadEnds[1]]
        if findDealSlot(occupied, boss.x, boss.y) then
          return cells, occupied, deadEnds, distance, attempt
        end
      end
    end
  end
  error('Could not generate a floor with ' .. target .. ' rooms')
end

local function makeDoors(room)
  room.doors = {}
  for direction, connectedId in pairs(room.connections) do
    room.doors[direction] = { roomId = connectedId, locked = false }
  end
end

-- Adds the Cultist Deal beside a defeated boss's room (it is never part of the
-- generated floor). Safe to call again: returns the existing deal room. Returns
-- dealRoom, directionFromBossRoom.
function Rooms.spawnCultistDeal(rooms, bossRoom)
  if bossRoom.dealRoomId and rooms[bossRoom.dealRoomId] then
    return rooms[bossRoom.dealRoomId], bossRoom.dealDirection
  end
  local occupied = {}
  for _, room in ipairs(rooms) do
    occupied[roomKey(room.gridX, room.gridY)] = room.id
  end
  local direction, gridX, gridY = findDealSlot(occupied, bossRoom.gridX, bossRoom.gridY)
  if not direction then
    return nil
  end
  local random = makeRandom(bossRoom.dealSeed or (bossRoom.id * 7919 + 13))
  for _ = 1, 4 do random() end
  local dealRoom = {
    id = #rooms + 1,
    name = 'Cultist Deal',
    roomType = 'deal',
    gridX = gridX,
    gridY = gridY,
    connections = { [direction.opposite] = bossRoom.id },
    layout = makeLayout(random, bossRoom.layout.floor),
    enemies = {},
    explored = false,
    cleared = true,
    cultistDeal = true,
  }
  makeDoors(dealRoom)
  rooms[dealRoom.id] = dealRoom
  bossRoom.connections[direction.name] = dealRoom.id
  bossRoom.doors = bossRoom.doors or {}
  bossRoom.doors[direction.name] = { roomId = dealRoom.id, locked = false }
  bossRoom.dealDirection = direction.name
  bossRoom.dealRoomId = dealRoom.id
  return dealRoom, direction.name
end

-- Secret Rooms and wall paintings. Runtime behaviour lives in secret_rooms.lua.
Rooms.SECRET_ITEM_CHANCE = 0.10
local MIN_DECOY_PAINTINGS, MAX_DECOY_PAINTINGS = 2, 3
local NORMAL_ROOM_TYPES = { start = true, combat = true }

-- What a Secret Room holds, decided at generation so it follows the run seed.
local function planSecretLoot(random)
  local hasItem = random() < Rooms.SECRET_ITEM_CHANCE
  local pickups = {}
  if hasItem then -- the pedestal, plus a couple of pickups beside it
    local choices = { 'dollar', 'dollar', 'flame', 'heart', 'screwdriver' }
    for index = 1, random(2, 3) do
      pickups[index] = choices[random(1, #choices)]
    end
  else -- the stash: at least one of everything, then extras weighted toward coins
    pickups = { 'dollar', 'dollar', 'flame', 'heart', 'screwdriver' }
    local extras = { 'dollar', 'dollar', 'dollar', 'flame', 'heart', 'screwdriver' }
    for _ = 1, random(1, 3) do
      pickups[#pickups + 1] = extras[random(1, #extras)]
    end
  end
  return { item = hasItem, pickups = pickups }
end

-- Free cells beside a normal room that can hold the Secret Room. A cell may not
-- border the boss room, and may not be or border the cell the Cultist Deal will
-- use later (a second neighbour would stop the deal from appearing).
local function secretCandidates(rooms, occupied, bossRoom)
  local _, dealX, dealY = findDealSlot(occupied, bossRoom.gridX, bossRoom.gridY)
  local candidates = {}
  for _, room in ipairs(rooms) do
    if NORMAL_ROOM_TYPES[room.roomType] then
      for _, direction in ipairs(directions) do
        local x, y = room.gridX + direction.dx, room.gridY + direction.dy
        local allowed = inGrid(x, y) and not occupied[roomKey(x, y)]
          and not room.connections[direction.name]
          and math.abs(x - bossRoom.gridX) + math.abs(y - bossRoom.gridY) > 1
          and not (dealX and math.abs(x - dealX) + math.abs(y - dealY) <= 1)
        if allowed then
          candidates[#candidates + 1] = { host = room, direction = direction, x = x, y = y }
        end
      end
    end
  end
  return candidates
end

local function addPainting(room, wall, kind, state)
  room.paintings = room.paintings or {}
  room.paintings[#room.paintings + 1] = { wall = wall, kind = kind, state = state or 'normal' }
end

-- Adds the hidden Secret Room. It is NOT in its host's connections or doors until
-- the suspicious painting is burned (secret_rooms.lua), so no door is drawn, it
-- can't be walked into, and the minimap doesn't learn about it. The Secret Room
-- already knows its own way back.
local function addSecretRoom(random, rooms, occupied, bossRoom, floorType)
  local candidates = secretCandidates(rooms, occupied, bossRoom)
  if #candidates == 0 then
    return nil
  end
  local choice = candidates[random(1, #candidates)]
  local host, direction = choice.host, choice.direction
  local secret = {
    id = #rooms + 1,
    name = 'Secret Room',
    roomType = 'secret',
    secret = true,
    gridX = choice.x,
    gridY = choice.y,
    connections = { [direction.opposite] = host.id },
    -- Bare floor: nothing for the loot to end up inside.
    layout = { floor = floorType, pattern = 0, walls = {}, obstacles = {}, decorations = {} },
    enemies = {},
    explored = false,
    cleared = true,
    discovered = false,
    secretLoot = planSecretLoot(random),
  }
  makeDoors(secret)
  secret.doors[direction.opposite].kind = 'secret'
  addPainting(secret, direction.opposite, 'exit', 'open') -- the hole seen from inside
  rooms[secret.id] = secret
  host.secretEntrance = { wall = direction.name, roomId = secret.id }
  addPainting(host, direction.name, 'secret')
  return secret
end

-- 2-3 ordinary paintings on empty walls of normal rooms, in different rooms
-- where possible.
local function addDecoyPaintings(random, rooms)
  local walls = {}
  for _, room in ipairs(rooms) do
    if NORMAL_ROOM_TYPES[room.roomType] then
      for _, direction in ipairs(directions) do
        local secretWall = room.secretEntrance and room.secretEntrance.wall == direction.name
        if not room.connections[direction.name] and not secretWall then
          walls[#walls + 1] = { room = room, wall = direction.name }
        end
      end
    end
  end
  local wanted = random(MIN_DECOY_PAINTINGS, MAX_DECOY_PAINTINGS)
  local placed, usedRooms = 0, {}
  for pass = 1, 2 do
    local index = 1
    while placed < wanted and #walls > 0 and index <= #walls do
      local pick = random(index, #walls) -- shuffle as we go
      walls[index], walls[pick] = walls[pick], walls[index]
      local entry = walls[index]
      if pass == 2 or not usedRooms[entry.room.id] then
        addPainting(entry.room, entry.wall, 'decoy')
        usedRooms[entry.room.id] = true
        table.remove(walls, index)
        placed = placed + 1
      else
        index = index + 1
      end
    end
  end
end

-- Bros (beggars, see bros.lua). Bro Town is a small safe room holding both of them.
Rooms.BRO_TOWN_CHANCE = 1
Rooms.BRO_TOWN_FLOORS = { living_room = true, kitchen = true, bedroom = true }
Rooms.SHOP_KEEPER_BRO_CHANCE = 0.05
Rooms.SHOP_CORNER_BRO_CHANCE = 0.05

local function randomBroKind(random)
  return random() < 0.5 and 'cash' or 'flame'
end

local function addShopBros(random, shopRoom)
  if random() < Rooms.SHOP_KEEPER_BRO_CHANCE then
    shopRoom.shopkeeperGone = true
    -- The Shopkeeper's spot (View.shopkeeperSpot in main.lua).
    Bros.add(shopRoom, randomBroKind(random), Rooms.WIDTH / 2,
      shopRoom.connections.up and 196 or 156)
  end
  if random() < Rooms.SHOP_CORNER_BRO_CHANCE then
    local kind = randomBroKind(random)
    local corners = {}
    for _, spot in ipairs({ { 176, 152 }, { Rooms.WIDTH - 176, 152 },
        { 176, Rooms.HEIGHT - 152 }, { Rooms.WIDTH - 176, Rooms.HEIGHT - 152 } }) do
      -- Skip any corner something is standing in.
      if not touchesRect(spot[1], spot[2], 64, shopRoom.layout.obstacles) then
        corners[#corners + 1] = spot
      end
    end
    if #corners > 0 then
      local spot = corners[random(1, #corners)]
      Bros.add(shopRoom, kind, spot[1], spot[2])
    end
  end
end

-- Turns a spare dead end (not boss, shop or item) into Bro Town.
local function addBroTown(random, rooms, room)
  room.broTown = true
  room.roomType = 'bro_town'
  room.name = 'Bro Town'
  room.cleared = true
  room.enemies = {}
  room.layout.walls = {}
  room.layout.obstacles = {}
  room.layout.floorHoles = {}
  room.layout.decorations = {}
  Bros.add(room, 'cash', Rooms.WIDTH / 2 - 130, 300)
  Bros.add(room, 'flame', Rooms.WIDTH / 2 + 130, 300)
  for direction, connectedId in pairs(room.connections) do
    local neighbour = rooms[connectedId]
    if not neighbour.secret then
      room.doors[direction].kind = 'bro_town'
      for back, backId in pairs(neighbour.connections) do
        if backId == room.id then neighbour.doors[back].kind = 'bro_town' end
      end
    end
  end
end

-- `excludedBosses` (optional set, e.g. { clump = true }) lists bosses already used earlier
-- in this run; the boss pool skips them so a boss never repeats within one run.
function Rooms.generate(_, floorType, seed, floorIndex, excludedBosses)
  -- The first argument (an old room limit) is ignored: Rooms.roomCount decides.
  floorType = floorType or 'basement'
  assert(floorNames[floorType], 'Unsupported floor type: ' .. tostring(floorType))
  if floorIndex ~= nil then
    assert(Rooms.floorTypes[floorIndex] == floorType,
      'Floor index does not match floor type: ' .. tostring(floorIndex))
  else
    for index, name in ipairs(Rooms.floorTypes) do
      if name == floorType then floorIndex = index end
    end
  end
  seed = seed or os.time()
  local random = makeRandom(seed)
  for _ = 1, 4 do random() end -- warm up the LCG so nearby seeds don't give similar floors

  local cells, occupied, deadEnds, distances = generateTopology(
    random, Rooms.roomCount(floorIndex, random), Rooms.minDeadEnds(floorIndex),
    floorIndex == 1)
  -- The boss and Shop keep the farthest dead ends; Floor 1 puts its Item Room
  -- in an adjacent dead end instead of the usual third-farthest one.
  local bossId, shopId, itemId = deadEnds[1], deadEnds[2], deadEnds[3]
  if floorIndex == 1 then
    for index = 3, #deadEnds do
      if distances[deadEnds[index]] == 1 then
        itemId = deadEnds[index]
        break
      end
    end
  end

  local rooms = {}
  for id, cell in ipairs(cells) do
    local isStart = id == 1 or (cell.x == 0 and cell.y == 0)
    -- Built first so enemy placement can avoid this room's walls and obstacles.
    local layout = makeLayout(random, floorType)
    if isStart then
      layout.walls = {}
      layout.obstacles = {}
      layout.floorHoles = {}
      layout.decorations = {}
    end
    local fights = not isStart and id ~= shopId and id ~= itemId and id ~= bossId
    local room = {
      id = id,
      name = floorNames[floorType] .. (isStart and ' Entrance' or ' Room ' .. id),
      roomType = isStart and 'start' or 'combat',
      gridX = cell.x,
      gridY = cell.y,
      connections = {},
      layout = layout,
      enemies = {},
      explored = false,
      cleared = isStart,
    }
    if fights then
      layout.trashBags = makeTrashBags(random, floorType, layout)
      room.enemies = makeEnemies(random, floorType, layout)
    end
    rooms[id] = room
  end
  -- Every pair of rooms that touch on the grid shares a door.
  for _, room in ipairs(rooms) do
    for _, direction in ipairs(directions) do
      room.connections[direction.name] =
        occupied[roomKey(room.gridX + direction.dx, room.gridY + direction.dy)]
    end
  end

  local bossRoom = rooms[bossId]
  local bossTypes
  if floorType == 'basement' then
    bossTypes = { 'clump', 'sogface' }
  elseif floorType == 'living_room' then
    bossTypes = { 'lilsnake', 'bacteria' }
  elseif floorType == 'kitchen' then
    bossTypes = { 'peeler' }
  elseif floorType == 'bedroom' then
    bossTypes = { 'stuffing', 'big_boned' }
  elseif floorType == 'attic' then
    bossTypes = { 'dummy' }
  else
    bossTypes = { 'geometric' }
  end
  local bossPool = {}
  for _, candidate in ipairs(bossTypes) do
    if not (excludedBosses and (excludedBosses[candidate]
        or (candidate == 'clump' and excludedBosses.crawler))) then
      bossPool[#bossPool + 1] = candidate
    end
  end
  if #bossPool == 0 then -- everything already used (small pool): allow a repeat
    bossPool = bossTypes
  end
  bossRoom.bossType = bossPool[random(1, #bossPool)]
  limitBoxDensity(bossRoom.layout, floorType, BOSS_ROOM_MAX_BOX_TILES)
  bossRoom.roomType = 'boss'
  bossRoom.layout.floorHoles = {}
  local ladderX, ladderY = Rooms.bossLadderPosition(
    bossRoom, Rooms.WIDTH, Rooms.HEIGHT, TILE)
  Rooms.clearBossObstacleZones(
    bossRoom.layout, ladderX, ladderY, Rooms.WIDTH / 2, Rooms.HEIGHT / 2 + 55)
  local bossObstacleDecorations = {}
  for _, obstacle in ipairs(bossRoom.layout.obstacles or {}) do
    bossObstacleDecorations[obstacle] = true
  end
  for index = #(bossRoom.layout.decorations or {}), 1, -1 do
    if not bossObstacleDecorations[bossRoom.layout.decorations[index]] then
      table.remove(bossRoom.layout.decorations, index)
    end
  end
  local bossNames = {
    clump = 'Clump Nest',
    crawler = 'Clump Nest',
    lilsnake = "Lil' Snake Den",
    bacteria = 'Bacteria Colony',
    geometric = 'Geometric Core',
    peeler = 'Peeler',
    stuffing = 'The Stuffing',
    sogface = 'Sogface Lair',
    big_boned = 'Big Boned',
    dummy = "Dummy's Rafters",
  }
  bossRoom.bossType = bossRoom.bossType == 'crawler' and 'clump' or bossRoom.bossType
  bossRoom.name = bossNames[bossRoom.bossType]
  bossRoom.boss = true
  bossRoom.enemies = { { type = bossRoom.bossType } }

  bossRoom.dealSeed = random(1, 2147483000)

  local shopRoom = rooms[shopId]
  shopRoom.shop = true
  shopRoom.roomType = 'shop'
  shopRoom.name = 'Shop'
  shopRoom.cleared = true
  -- A bare floor in Shops: no box blocks, furniture or decorations.
  shopRoom.layout.walls = {}
  shopRoom.layout.obstacles = {}
  shopRoom.layout.floorHoles = {}
  shopRoom.layout.decorations = {}

  local itemRoom = rooms[itemId]
  itemRoom.itemRoom = true
  itemRoom.roomType = 'item'
  itemRoom.name = 'Forgotten Cache'
  itemRoom.cleared = true

  for _, room in ipairs(rooms) do
    makeDoors(room)
  end

  -- Each Shop / Item room gets exactly ONE special doorway: the one toward its
  -- lowest-numbered neighbour (closest to the start, i.e. the main path). Both
  -- sides of that doorway are tagged, so it looks special from outside and inside;
  -- every other doorway stays a normal door.
  for _, room in ipairs(rooms) do
    local kind = (room.roomType == 'shop' or room.roomType == 'item') and room.roomType or nil
    if kind then
      local bestDirection, bestId
      for direction, connectedId in pairs(room.connections) do
        if not bestId or connectedId < bestId then
          bestDirection, bestId = direction, connectedId
        end
      end
      if bestDirection then
        room.doors[bestDirection].kind = kind
        local neighbour = rooms[bestId]
        for direction, connectedId in pairs(neighbour.connections) do
          if connectedId == room.id then
            neighbour.doors[direction].kind = kind
          end
        end
      end
    end
  end

  -- Last, so the rest of the floor rolls exactly as it did before for a given seed.
  addSecretRoom(random, rooms, occupied, bossRoom, floorType)
  addDecoyPaintings(random, rooms)
  -- Bro rolls come after everything else for the same reason.
  addShopBros(random, shopRoom)
  if Rooms.BRO_TOWN_FLOORS[floorType] and deadEnds[4]
      and random() < Rooms.BRO_TOWN_CHANCE then
    addBroTown(random, rooms, rooms[deadEnds[4]])
  end

  return rooms
end

return Rooms
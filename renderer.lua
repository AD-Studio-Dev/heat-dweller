-- Player rendering. Atlas loading belongs in atlas.lua.
---@diagnostic disable: undefined-global
local Viper = require('viper')
local Json = require('json')
local PixelGrid = require('pixelgrid')
local Player = require('player') -- Player.formatDamage: exact damage, never rounded
local snap, snapScale = PixelGrid.snap, PixelGrid.snapScale
-- love.graphics.scale / translate are wrapped by PixelGrid.install() and rounded to whole
-- numbers (1.5 -> 2), which would flatten the boss-splash zoom. The raw ones keep the
-- fractional factor; they only exist after install, hence the fallbacks.
local function rawScale(sx, sy)
  return (PixelGrid.raw.scale or love.graphics.scale)(sx, sy)
end
local function rawTranslate(dx, dy)
  return (PixelGrid.raw.translate or love.graphics.translate)(dx, dy)
end
local Renderer = {}
Renderer.__index = Renderer
local RED_FLASH_SHADER_SOURCE = [[
extern number intensity;
vec4 effect(vec4 color, Image texture, vec2 texture_coords, vec2 screen_coords)
{
  vec4 pixel = Texel(texture, texture_coords) * color;
  pixel.r = min(1.0, pixel.r + (150.0 / 255.0) * intensity);
  return pixel;
}
]]
local redFlashShader

function Renderer.beginRedFlash(intensity)
  if not redFlashShader then
    return nil
  end
  local previousShader = love.graphics.getShader()
  redFlashShader:send('intensity', math.max(0, math.min(1, intensity or 1)))
  love.graphics.setShader(redFlashShader)
  return previousShader
end

function Renderer.endRedFlash(previousShader)
  if redFlashShader then
    love.graphics.setShader(previousShader)
  end
end

local function beginEntityRedFlash(entity)
  local timer = entity.hitFlashTimer or 0
  if timer <= 0 then
    return nil, false
  end
  return Renderer.beginRedFlash(math.min(1, timer / 0.11)), true
end

local function endEntityRedFlash(previousShader, active)
  if active then
    Renderer.endRedFlash(previousShader)
  end
end

local geometricFrameIndices = {
  headForward = 0,
  headForwardBlink = 1,
  headRight = 2,
  headRightBlink = 3,
  bodyWalk = 4,
  bodyWalkAlt = 5,
}

local function getBossDrawOffset(boss)
  if not boss or not boss.deathSequence then
    return 0, 0
  end

  return math.random(-4, 4), math.random(-4, 4)
end

-- Speed is shown on the 1.00 scale: Matthew's base 350 px/s is 1.00.
local SPEED_SCALE = Player.SPEED_SCALE

-- The HUD floats directly on the angled stone wall frame (no sidebars), so it
-- hugs the canvas edge. HUD_ALPHA lets the brick texture show through it.
local HUD_MARGIN = 16

-- heartshud.png: 4 columns of 16 x 16 cells, read left to right, then row by row.
-- The order is fixed:
--   1 red full   2 red half   3 empty container      (top row: x = 0, 16, 32)
--   4 toxic full 5 toxic half 6 ice full 7 ice half 8 gold full 9 gold half
-- A cell index maps to column = index % columns, row = floor(index / columns), where
-- columns = floor(sheet width / 16). Quads use the image's real size, so empty rows
-- at the bottom of the sheet don't matter.
local HEART_CELL = 16
local HEART_SEQUENCE = {
  { 'red', 'full' }, { 'red', 'half' }, { 'empty' },
  { 'toxic', 'full' }, { 'toxic', 'half' },
  { 'ice', 'full' }, { 'ice', 'half' },
  { 'gold', 'full' }, { 'gold', 'half' },
}
-- Extra (non-red) hearts, in the order they are drawn after the red containers. Each
-- reads its health from player.stats[statKey] in HP (20 HP = one heart); absent = none.
local EXTRA_HEARTS = {
  { kind = 'toxic', statKey = 'toxicHealth' },
  { kind = 'ice', statKey = 'iceHealth' },
  { kind = 'gold', statKey = 'goldHealth' },
}
local HP_PER_HEART = 20
local HEARTS_PER_ROW, MAX_VISIBLE_HEARTS = 5, 10

-- Slices the sheet into { red = {full, half}, empty = quad, toxic = {...}, ice = {...},
-- gold = {...} }. Cells that fall outside the image are left nil and simply not drawn.
local function buildHeartQuads(image)
  local imageWidth, imageHeight = image:getDimensions()
  local columns = math.max(1, math.floor(imageWidth / HEART_CELL))
  local quads = { red = {}, toxic = {}, ice = {}, gold = {} }
  for index, entry in ipairs(HEART_SEQUENCE) do
    local cell = index - 1
    local x = (cell % columns) * HEART_CELL
    local y = math.floor(cell / columns) * HEART_CELL
    if x + HEART_CELL <= imageWidth and y + HEART_CELL <= imageHeight then
      local quad = love.graphics.newQuad(x, y, HEART_CELL, HEART_CELL, imageWidth, imageHeight)
      if entry[2] then
        quads[entry[1]][entry[2]] = quad
      else
        quads[entry[1]] = quad
      end
    else
      print(string.format('heartshud.png is missing heart #%d (%s%s); it will not be drawn.',
        index, entry[1], entry[2] and (' ' .. entry[2]) or ''))
    end
  end
  -- Older code (character carousel) reads heartQuads.full / .half for the red heart.
  quads.full, quads.half = quads.red.full, quads.red.half
  return quads
end
local HUD_ALPHA = 0.88
-- Left-side stat column: see-through and dropped below the counters. Damage, Speed and
-- Sweat Rate (and the rest) show exact decimals (Player.formatDamage, e.g. 2.75);
-- roundStat is only used for the Cultist Deal %.
local STAT_ALPHA = 0.7
local STAT_COLUMN_DROP = 52 -- the stat column starts this far below mid-screen, under the left door

local function roundStat(value)
  return math.floor((tonumber(value) or 0) + 0.5)
end

-- pickuphud.png: 32 x 16, two 16 x 16 frames.
local PICKUP_HUD_PATH = 'resources/gfx/ui/hud/pickuphud.png'
local PICKUP_CELL = 16
local PICKUP_FRAME_X = { screwdriver = 0, flame = 16 }
local PICKUP_ICON_SIZE = 32 -- every pickup icon is drawn in a 32 x 32 box
-- Left-hand counters, top to bottom. y = 184 sits between the hearts and mid-screen.
local COUNTER_TOP, COUNTER_ROW_HEIGHT = 92, 32 -- ends above the left door
local COUNTERS = {
  { kind = 'dollar', statKey = 'dollars' },
  { kind = 'flame', statKey = 'flames' },
  { kind = 'screwdriver', statKey = 'screwdrivers' },
}

-- Stat icons are 32 x 32 pixel art. They are always drawn at a whole-number scale
-- (1 = native size) and never shrunk: a fractional or 0.5 scale makes nearest-neighbour
-- sampling drop and double pixels unevenly, which is what makes them glitch.
-- Use 2 for a bigger icon; do not use anything fractional.
local STAT_ICON_SOURCE = 32
local STAT_ICON_SCALE = 1
local STAT_ICON_SIZE = STAT_ICON_SOURCE * STAT_ICON_SCALE

-- Door sprites. The art is drawn for the TOP wall (wide edge outward) and rotated
-- for the other three walls. Missing sheets are skipped (the procedural door is
-- used then).
--
-- Modular sheets: 48 x 48 cells, drawn at 2x (96 x 96). Two layouts:
--   'standard' (doors_basement / doors_item_room / doors_shop, 288 x 96, 6 columns):
--     row 1: closed, bolted, open, empty frame
--     row 2: full planks, left-half planks, full bolted planks, left-half bolted
--            planks, full open void, left-half open void
--   'glow' (doors_boss / doors_cultist_deal, 4 columns):
--     row 1: closed, open (glowing), empty frame, 48x16 floor light spill at (144, 32)
--     row 2: full slabs, left-half slabs, full open glow, left-half open glow
-- 'legacy' sheets (roof / sky, 128 x 64, 32 x 32 frames) keep the old layout:
-- closed (0,0), three opening frames (32..96, 0), open (0,32). A "new" sheet that
-- turns out to be 128 px wide is treated as legacy too.
local DOOR_SHEET_PATHS = {
  normal = 'resources/gfx/grid/doors_basement.png',
  boss = 'resources/gfx/grid/doors_boss.png',
  cultist = 'resources/gfx/grid/doors_cultist_deal.png',
  item = 'resources/gfx/grid/doors_item_room.png',
  shop = 'resources/gfx/grid/doors_shop.png',
  bro_town = 'resources/gfx/grid/doors_bro_town.png',
  roof = 'resources/gfx/grid/doors_008_the_roof.png',
  sky = 'resources/gfx/grid/doors_007_the_sky_door.png',
}
local DOOR_SHEET_LAYOUT = {
  normal = 'standard', item = 'standard', shop = 'standard', bro_town = 'standard',
  boss = 'glow', cultist = 'glow',
  roof = 'legacy', sky = 'legacy',
}
-- Regular doors on these floors use their own sheet (boss, shop, item and deal doors don't).
local DOOR_SHEET_FOR_FLOOR = { roof = 'roof', sky = 'sky' }
-- Which sheet each kind of door uses (kind comes from main.lua's door list).
local DOOR_SHEET_FOR_KIND = {
  normal = 'normal', boss = 'boss', deal = 'cultist', shop = 'shop', item = 'item',
  bro_town = 'bro_town',
}
local DOOR_FRAME_SIZE, DOOR_SCALE, DOOR_FRAME_SECONDS = 32, 2, 0.1 -- legacy 32 px frames
local DOOR_APPEAR_FRAME_SECONDS = 0.14 -- a legacy door that appears plays all five frames
local DOOR_ROTATION = { up = 0, right = math.pi / 2, down = math.pi, left = -math.pi / 2 }
-- Modular sheet geometry, in source pixels of one 48 x 48 cell. The frame art ends on
-- row 42, which is the doorway threshold: it sits flush on the floor edge while the
-- lintel, crest, sign or horns reach out over the wall. The doorway opening is the
-- 32 px between columns 8 and 40; each half panel is 16 px wide.
local DOOR_CELL = 48
local DOOR_THRESHOLD_ROW = 42
local DOOR_OPENING_LEFT, DOOR_HALF_WIDTH = 8, 16
-- Opening animation runs on a fixed low frame rate (TBOI-style choppy pixel art):
-- 4 steps at 15 fps = ~0.27s. The halves slide whole source pixels per step, and the
-- door squashes down first, then stretches up, then settles at 1.0.
local DOOR_STEP_FPS = 15 -- divides 60 FPS evenly: 4 frames per step
local DOOR_SLIDE_STEPS = 4
local DOOR_SLIDE_SECONDS = DOOR_SLIDE_STEPS / DOOR_STEP_FPS
local DOOR_SQUASH_STEPS = { -- { scaleX, scaleY } per step
  { 1.16, 0.80 }, -- squash down into the threshold
  { 0.90, 1.14 }, -- stretch up
  { 1.03, 0.96 }, -- small rebound
  { 0.99, 1.02 },
}
local DOOR_SQUASH_SECONDS = #DOOR_SQUASH_STEPS / DOOR_STEP_FPS
-- Shared so Dummy (attic_enemies.lua) steps and squashes in time with the doors.
Renderer.DOOR_STEP_FPS, Renderer.DOOR_SQUASH_STEPS = DOOR_STEP_FPS, DOOR_SQUASH_STEPS
-- 'glow' sheets only. The 48 x 16 slice at y = 32 has 2 empty rows above and below the
-- trapezoid, so the quad starts at y = 34 (12 rows): the glow's top row sits right on
-- the doorway threshold. Drawn see-through so the floor still shows.
local DOOR_SPILL = { x = 144, y = 34, width = 48, height = 12 }
local DOOR_SPILL_ALPHA = 0.55
-- The tall accessories (star, SHOP sign, horns) reach up to 82 px past the threshold.
-- The stone wall is 91 px tall above and below the floor and 144 px at the sides, so
-- every door keeps its threshold exactly on the floor edge without being clipped.

-- Optional art: a missing file just means the normal look, never a crash.
-- Minimap sheet: 64x32, 16x16 cells, drawn edge to edge at 2x.
local MINIMAP_PATH = 'resources/gfx/ui/hud/minimaphud.png'
local MINIMAP_CELL, MINIMAP_SCALE = 16, 2
-- The window shows this many rooms, centred on Matthew's room (odd numbers).
local MINIMAP_COLUMNS, MINIMAP_ROWS = 7, 5
local MINIMAP_PADDING = 8
local MINIMAP_SPRITES = { -- { x, y } on the sheet
  current = { 0, 0 }, room = { 16, 0 },
  deal = { 32, 0 }, item = { 48, 0 }, boss = { 0, 16 }, shop = { 16, 16 },
  secret = { 32, 16 }, -- the "?" icon: row 2, column 3
}
local MINIMAP_ICON_TYPES = { deal = true, item = true, boss = true, shop = true, secret = true }

-- Shopkeeper: 192 x 32 strip, six 32 x 32 frames, drawn at 2x.
local SHOPKEEPER_PATH = 'resources/gfx/grid/shopkeeper.png'
local SHOPKEEPER_CELL, SHOPKEEPER_FRAMES, SHOPKEEPER_SCALE = 32, 6, 2

-- Wall paintings: 48 x 32 art with its origin at (24, 16), drawn at 2x and turned
-- to face into the room from whichever wall it hangs on.
local PAINTING_PATHS = {
  normal = 'resources/gfx/grid/wall_painting.png',
  suspicious = 'resources/gfx/grid/wall_painting_suspicious.png',
  burned = 'resources/gfx/grid/wall_painting_burned.png',
  blank = 'resources/gfx/grid/wall_painting_blank.png',
  open = 'resources/gfx/grid/wall_painting_open.png',
}
local PAINTING_ROTATION = { up = 0, down = math.pi, right = math.pi / 2, left = -math.pi / 2 }
local PAINTING_FALLBACK_COLORS = { -- plain stand-ins if a file is missing
  normal = { 0.45, 0.3, 0.16 }, suspicious = { 0.55, 0.36, 0.14 }, burned = { 0.12, 0.09, 0.07 },
  blank = { 0.3, 0.27, 0.22 }, open = { 0.02, 0.015, 0.02 },
}
local GLOW_PERIOD = 2.4 -- seconds per Burnt Compass pulse

-- Fire Extinguisher foam: fire_foam.png is 160x64. Columns 1-4 are 32x64 stream frames
-- (the stream runs top to bottom); column 5 holds the 32x32 contact splash above the
-- 32x16 start cap (rounded top, flat bottom). Drawn at 2x like sweat.
local FOAM_PATH = 'resources/gfx/effects/fire_foam.png'
-- Shop price font: 80 x 48, 16 px cells. Row 1 = 0-4, row 2 = 5-9, row 3 col 1 = $.
local SHOP_FONT_PATH = 'resources/font/shop_font.png'
local SHOP_GLYPH, SHOP_FONT_SCALE = 16, 2
local FOAM_CELL, FOAM_BODY_HEIGHT, FOAM_CAP_HEIGHT = 32, 64, 16
local FOAM_BODY_FRAMES, FOAM_FRAME_TIME, FOAM_SCALE = 4, 0.06, 2
-- { scaleX, scaleY } of Matthew for each 15 fps step after firing: squashed wide,
-- stretched tall, rebound, settle.
local FOAM_RECOIL = { { 1.22, 0.78 }, { 0.84, 1.2 }, { 1.08, 0.93 }, { 0.97, 1.03 } }
-- rotate() turns the sheet's "down" (+y) to face each way.
local FOAM_DIRECTIONS = {
  right = { x = 1, y = 0, angle = -math.pi / 2 },
  left = { x = -1, y = 0, angle = math.pi / 2 },
  down = { x = 0, y = 1, angle = 0 },
  up = { x = 0, y = -1, angle = math.pi },
}
-- Mouth position inside the 32x32 head cell (matthew_mouth_open.png; 'up' is the top
-- of the regular back head, since the mouth is hidden).
local FOAM_MOUTH = { down = { 16, 17 }, right = { 26, 16.5 }, left = { 6, 16.5 }, up = { 16, 6 } }
local MOUTH_OPEN_PATH = 'resources/gfx/characters/costumes/matthew_mouth_open.png'
-- Playdough Shotgun held at Matthew's hip (the sprite's barrel points left), 1x.
local SHOTGUN_PATH = 'resources/gfx/items/collectibles/collectibles_007_playdoughshotgun.png'
local SHOTGUN_HOLD = { -- offset from Matthew's centre, per aim direction
  right = { x = 16, y = 8 }, left = { x = -16, y = 8 }, down = { x = 14, y = 14 }, up = { x = -14, y = 2 },
}

local function loadOptionalImage(path)
  if not love.filesystem.getInfo(path) then
    print('Missing image: ' .. path)
    return nil
  end
  local ok, image = pcall(love.graphics.newImage, path)
  if not ok then
    print('Could not load ' .. path .. ': ' .. tostring(image))
    return nil
  end
  image:setFilter('nearest', 'nearest')
  return image
end

-- Costume sheets drawn over Matthew's sprite sheet (same frame layout), per
-- evolution (see Player.EVOLUTIONS). Drawn in this order.
local COSTUMES = {
  { evolution = 'burnt_chilli', path = 'resources/gfx/characters/costumes/costume_003_matthew-blushred.png' },
}
local FIRE_SWEAT_PATH = 'resources/gfx/effects/sweat_attack_fire.png'

-- The Remote held in Matthew's hand (see remote.lua). The collectible sprite is
-- drawn as-is, gripped at its bottom-centre, with its top pointing along the swing.
-- REMOTE_SPRITE_ANGLE rotates it if the art's "tip" isn't at the top of the image.
local REMOTE_HELD_SCALE = 2
local REMOTE_SPRITE_ANGLE = 0
local REMOTE_SWING_SWEEP = math.rad(65) -- the blade sweeps +/- this around the aim
local REMOTE_REST = { -- hand offset from Matthew's centre and resting tilt, per facing
  right = { x = 22, y = 8, angle = 0.5 },
  left = { x = -22, y = 8, angle = -0.5 },
  down = { x = 20, y = 14, angle = 0.3 },
  up = { x = -20, y = 6, angle = -0.3 },
}

-- Stella's hair is a separate sheet laid over her head: six 48x48 frames in a row, drawn
-- at 2x around the centre of the head cell. Frame order: down, down blink, right, right
-- blink, up, up blink (left is the right frame mirrored, like the head itself).
local STELLA_HAIR_PATH = 'resources/gfx/characters/costumes/stella_hair.png'
local STELLA_HAIR_CELL, STELLA_HAIR_FRAMES, STELLA_HAIR_SCALE = 48, 6, 2
local BLOOD_HORNS_CELL, BLOOD_HORNS_FRAMES, BLOOD_HORNS_SCALE = 48, 6, 2
-- Matthew's hurt / death colour flashes. A shader, because a setColor tint only
-- multiplies and so can never turn a sprite white.
-- Invulnerability blink after the hurt pose: visibility changes this many times a
-- second (higher = faster).
local PLAYER_BLINK_RATE = 8
local PLAYER_FLASH_COLORS = {
  red = { 1, 0.12, 0.1 },
  white = { 1, 1, 1 },
  yellow = { 1, 0.86, 0.12 },
}
local PLAYER_FLASH_SHADER_SOURCE = [[
  extern vec3 flashColor;
  extern number flashAmount;
  vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
    vec4 pixel = Texel(tex, uv);
    return vec4(mix(pixel.rgb, flashColor, flashAmount), pixel.a) * color;
  }
]]
-- Cold Sweat (item 31): 192x32, six 32x32 heads in the STELLA_HAIR_BY_HEAD order.
-- (On Renderer: this file is at Lua's limit of 200 top-level locals.)
Renderer.COLD_SWEAT_PATH = 'resources/gfx/characters/costumes/costume_031_coldsweat.png'
local STELLA_HAIR_BY_HEAD = {
  head_forward = 1, head_forward_blink = 2,
  head_right = 3, head_right_blink = 4,
  head_back = 5, head_back_blink = 6,
  -- Front-facing poses with no hair frame of their own.
  pickup_head = 1, hurt_head = 1, death_head = 1,
}

-- Character Select, laid out like Rebirth's sheet. Everything comes from
-- character_select_hud.png (600 x 464): the paper with "WHO'S INSIDE?" baked in (drawn
-- by mainmenu.lua), and the arrows, name, tally streaks and portrait drawn here.
local CHARACTER_SHEET_PATH = 'resources/gfx/ui/mainmenu/character_select_hud.png'
local CHARACTER_ART_SCALE = 2 -- portrait, name and arrows
-- Offsets from the paper's top edge, in canvas px.
local CHARACTER_PORTRAIT_TOP, CHARACTER_NAME_TOP, CHARACTER_STATS_TOP = 110, 204, 282
local CHARACTER_TALLY_WIDTH, CHARACTER_TALLY_HEIGHT = 16, 32

-- Win streak glyphs: { x, y, width, inkLeft, inkWidth, inkMiddle }. The glyphs sit at
-- different heights in their 32 px cells, so each is placed by its measured ink.
-- The minus and faces use boxes measured on the sheet, around each whole drawing.
local STREAK = { -- one table: this file is at Lua's 200-local limit
  glyphs = {

    ['1'] = { 464, 376, 16, 6, 3, 22 }, ['2'] = { 480, 376, 16, 3, 11, 22 },
    ['3'] = { 496, 376, 16, 3, 10, 22 }, ['4'] = { 512, 376, 16, 1, 14, 22 },
    ['5'] = { 528, 376, 16, 3, 9, 22 }, ['6'] = { 544, 376, 16, 2, 12, 22 },
    ['7'] = { 560, 376, 16, 3, 10, 22 }, ['8'] = { 576, 376, 16, 3, 12, 22 },
    ['9'] = { 464, 416, 16, 3, 9, 15 }, ['0'] = { 480, 416, 16, 2, 11, 15 },
    ['-'] = { 501, 416, 20, 0, 20, 15 },
    happy = { 537, 416, 15, 0, 15, 17 }, angry = { 564, 416, 20, 0, 20, 14 },
  },
  width = 286, height = 80, -- the banner
  gap = -4, -- the banner tucks up under the paper
  textMiddle = 52, -- in the banner's open lower half
  winTint = { 0.22, 0.50, 0.24 }, lossTint = { 0.68, 0.20, 0.18 },
  paper = { 0.871, 0.847, 0.839 }, -- post-it #ded8d6
  shadow = { 0.722, 0.690, 0.682 }, -- #b8b0ae
  ink = { 0.216, 0.169, 0.176 }, -- #372b2d
  -- A crumpled square: slightly uneven corners and edges, 64 px across.
  shape = { 3, 4, 22, 1, 44, 3, 62, 0, 64, 24, 61, 44, 63, 61,
    40, 64, 20, 61, 1, 63, 0, 40, 2, 20 },
}
local function loadCharacterSheet(renderer)
  if not love.filesystem.getInfo(CHARACTER_SHEET_PATH) then
    print('Missing character select sheet: ' .. CHARACTER_SHEET_PATH)
    return
  end
  local image = love.graphics.newImage(CHARACTER_SHEET_PATH)
  image:setFilter('nearest', 'nearest')
  local width, height = image:getDimensions()
  local function quad(x, y, w, h)
    return love.graphics.newQuad(x, y, w, h, width, height)
  end
  local art = {
    image = image,
    leftArrow = quad(0, 368, 32, 16),
    rightArrow = quad(32, 368, 32, 16),
    name = quad(0, 384, 96, 32),
    portrait = quad(0, 416, 48, 48),
    banner = quad(176, 384, STREAK.width, STREAK.height),
    dummyMarks = { quad(464, 448, 16, 16), quad(480, 448, 16, 16) },
    glyphs = {},
    tallies = {},
  }
  for name, glyph in pairs(STREAK.glyphs) do
    art.glyphs[name] = quad(glyph[1], glyph[2], glyph[3], 32)
  end
  for index = 1, 5 do
    art.tallies[index] = quad(96 + (index - 1) * CHARACTER_TALLY_WIDTH, 384,
      CHARACTER_TALLY_WIDTH, CHARACTER_TALLY_HEIGHT)
  end
  renderer.characterSelectArt = art
end

function Renderer.new(atlas)
  Viper.load()
  if not redFlashShader and love.graphics.newShader then
    local ok, shader = pcall(love.graphics.newShader, RED_FLASH_SHADER_SOURCE)
    if ok then
      redFlashShader = shader
    else
      print('Red flash shader unavailable; hit flashes are disabled: ' .. tostring(shader))
    end
  end
  local renderer = setmetatable({ atlas = atlas }, Renderer)
  if love.graphics.newShader then
    local ok, shader = pcall(love.graphics.newShader, PLAYER_FLASH_SHADER_SOURCE)
    if ok then
      renderer.playerFlashShader = shader
    else
      print('Player flash shader unavailable: ' .. tostring(shader))
    end
  end
  renderer.miniBananaImage = love.graphics.newImage('resources/gfx/monsters/mini_bananas.png')
  renderer.spiderImage = love.graphics.newImage('resources/gfx/monsters/spider.png')
  renderer.centipedeImage = love.graphics.newImage('resources/gfx/monsters/centipede.png')
  renderer.stationaryAngelImage = love.graphics.newImage('resources/gfx/monsters/stationaryangel.png')
  renderer.stationaryAngelImage:setFilter('nearest', 'nearest')
  renderer.divineBeamImage = love.graphics.newImage('resources/gfx/effects/divinebeam_attack.png')
  renderer.divineBeamImage:setFilter('nearest', 'nearest')
  renderer.clumpImage = love.graphics.newImage('resources/gfx/bosses/clump.png')
  renderer.clumpImage:setFilter('nearest', 'nearest')
  renderer.clumpShadowImage = loadOptionalImage('resources/gfx/effects/shadow_mediun.png')
  if renderer.clumpShadowImage then renderer.clumpShadowImage:setFilter('nearest', 'nearest') end
  renderer.sweatShadowImage = loadOptionalImage('resources/gfx/effects/shadow.png')
  if renderer.sweatShadowImage then renderer.sweatShadowImage:setFilter('nearest', 'nearest') end
  renderer.geometricImage = love.graphics.newImage('resources/gfx/bosses/the_geometric.png')
  renderer.stuffingImage = love.graphics.newImage('resources/gfx/bosses/the_stuffing.png')
  renderer.stuffingCharredImage = love.graphics.newImage('resources/gfx/bosses/the_stuffing_charred.png')
  renderer.peelerImage = love.graphics.newImage('resources/gfx/bosses/peeler.png')
  renderer.bigBonedImage = loadOptionalImage('resources/gfx/bosses/big_boned.png')
  renderer.geometricPortrait = love.graphics.newImage('resources/gfx/ui/boss/portrait_the_geometric.png')
  renderer.stuffingPortrait = love.graphics.newImage('resources/gfx/ui/boss/portrait_the_stuffing.png')
  renderer.acidImage = love.graphics.newImage('resources/gfx/effects/acid_attack.png')
  renderer.stuffingProjectileImage = love.graphics.newImage('resources/gfx/effects/the_stuffing_attack.png')
  renderer.geometricProjectileImage = loadOptionalImage(
    'resources/gfx/effects/sweat_attack_enemy.png')
  renderer.sweatImage = love.graphics.newImage('resources/gfx/effects/sweat_attack.png')
  renderer.sweatSplashImage = love.graphics.newImage('resources/gfx/effects/sweat_splash.png')
  renderer.metalSweatImage = loadOptionalImage('resources/gfx/effects/sweat_attack_metal.png')
  renderer.missingUnknownImage = love.graphics.newImage('resources/gfx/ui/mainmenu/characterselect_missing.png')
  renderer.missingUnknownImage:setFilter('nearest', 'nearest')
  renderer.sweatImage:setFilter('nearest', 'nearest')
  renderer.fireSweatImage = loadOptionalImage(FIRE_SWEAT_PATH)
  renderer.stickySweatImage = loadOptionalImage('resources/gfx/effects/sweat_attack_sticky.png')
  renderer.homingSweatImage = loadOptionalImage('resources/gfx/effects/sweat_attack_homing.png')
  renderer.bloodSweatImage = loadOptionalImage('resources/gfx/effects/sweat_attack_blood_red.png')
  local bloodPool3Path = 'resources/gfx/effects/blood_pool3.png'
  if not love.filesystem.getInfo(bloodPool3Path) then
    bloodPool3Path = 'resources/gfx/effects/blood_pool_3.png'
  end
  renderer.bloodPoolImages = {
    [1] = loadOptionalImage('resources/gfx/effects/blood_pool.png'),
    [2] = loadOptionalImage('resources/gfx/effects/blood_pool_2.png'),
    [3] = loadOptionalImage(bloodPool3Path),
  }
  -- blood_burst.png: horizontal strip of 32x32 frames (5), played when an enemy dies.
  renderer.bloodBurstImage = loadOptionalImage('resources/gfx/effects/blood_burst.png')
  renderer.bloodBurstQuads = {}
  if renderer.bloodBurstImage then
    renderer.bloodBurstImage:setFilter('nearest', 'nearest')
    local burstWidth, burstHeight = renderer.bloodBurstImage:getDimensions()
    for frame = 1, math.floor(burstWidth / 32) do
      renderer.bloodBurstQuads[frame] = love.graphics.newQuad(
        (frame - 1) * 32, 0, 32, 32, burstWidth, burstHeight)
    end
  end
  renderer.scytheImage = loadOptionalImage('resources/gfx/items/collectibles/collectibles_020_scythe.png')
  renderer.knifeImage = loadOptionalImage('resources/gfx/items/collectibles/collectibles_018_kitchenknife.png')
  renderer.stellaHairImage = loadOptionalImage(STELLA_HAIR_PATH)
  renderer.stellaHairQuads = {}
  if renderer.stellaHairImage then
    for frame = 1, STELLA_HAIR_FRAMES do
      renderer.stellaHairQuads[frame] = love.graphics.newQuad(
        (frame - 1) * STELLA_HAIR_CELL, 0, STELLA_HAIR_CELL, STELLA_HAIR_CELL,
        renderer.stellaHairImage:getDimensions())
    end
  end
  renderer.coldSweatImage = loadOptionalImage(Renderer.COLD_SWEAT_PATH)
  renderer.coldSweatQuads = {}
  if renderer.coldSweatImage then
    for frame = 1, 6 do
      renderer.coldSweatQuads[frame] = love.graphics.newQuad(
        (frame - 1) * 32, 0, 32, 32, renderer.coldSweatImage:getDimensions())
    end
  end
  renderer.bloodHornsImage = loadOptionalImage(
    'resources/gfx/characters/costumes/blood_horns.png')
  renderer.bloodHornsActivatedImage = loadOptionalImage(
    'resources/gfx/characters/costumes/blood_horns_activated.png')
  renderer.bloodHornsQuads = {}
  renderer.bloodHornsActivatedQuads = {}
  if renderer.bloodHornsImage then
    for frame = 1, BLOOD_HORNS_FRAMES do
      renderer.bloodHornsQuads[frame] = love.graphics.newQuad(
        (frame - 1) * BLOOD_HORNS_CELL, 0, BLOOD_HORNS_CELL, BLOOD_HORNS_CELL,
        renderer.bloodHornsImage:getDimensions())
    end
  end
  if renderer.bloodHornsActivatedImage then
    for frame = 1, BLOOD_HORNS_FRAMES do
      renderer.bloodHornsActivatedQuads[frame] = love.graphics.newQuad(
        (frame - 1) * BLOOD_HORNS_CELL, 0, BLOOD_HORNS_CELL, BLOOD_HORNS_CELL,
        renderer.bloodHornsActivatedImage:getDimensions())
    end
  end
  renderer.minimapImage = loadOptionalImage(MINIMAP_PATH)
  renderer.minimapQuads = {}
  if renderer.minimapImage then
    for name, position in pairs(MINIMAP_SPRITES) do
      renderer.minimapQuads[name] = love.graphics.newQuad(
        position[1], position[2], MINIMAP_CELL, MINIMAP_CELL, 64, 32)
    end
  end
  renderer.shopkeeperImage = loadOptionalImage(SHOPKEEPER_PATH)
  renderer.shopkeeperQuads = {}
  if renderer.shopkeeperImage then
    for frame = 1, SHOPKEEPER_FRAMES do
      renderer.shopkeeperQuads[frame] = love.graphics.newQuad(
        (frame - 1) * SHOPKEEPER_CELL, 0, SHOPKEEPER_CELL, SHOPKEEPER_CELL,
        renderer.shopkeeperImage:getDimensions())
    end
  end
  renderer.paintingImages = {}
  for name, path in pairs(PAINTING_PATHS) do
    renderer.paintingImages[name] = loadOptionalImage(path) -- sets 'nearest' filtering
  end
  renderer.costumeImages = {}
  for _, costume in ipairs(COSTUMES) do
    renderer.costumeImages[costume.evolution] = loadOptionalImage(costume.path)
  end
  renderer.sweatSplashImage:setFilter('nearest', 'nearest')
  -- Sweat atlas: 5 columns x 2 rows of equal cells, sliced from the image size.
  -- Row 1 = drop size tiers 1..5 (3 is the default), row 2 = 5 splash frames.
  -- Without the file the old single-frame sweat / splash art is used.
  renderer.sweatAtlasImage = loadOptionalImage('resources/gfx/effects/sweat_atlas.png')
  renderer.sweatTierQuads, renderer.sweatSplashQuads = {}, {}
  if renderer.sweatAtlasImage then
    local atlasWidth, atlasHeight = renderer.sweatAtlasImage:getDimensions()
    local cellWidth, cellHeight = atlasWidth / 5, atlasHeight / 2
    renderer.sweatCellWidth, renderer.sweatCellHeight = cellWidth, cellHeight
    for column = 1, 5 do
      renderer.sweatTierQuads[column] = love.graphics.newQuad(
        (column - 1) * cellWidth, 0, cellWidth, cellHeight, atlasWidth, atlasHeight)
      renderer.sweatSplashQuads[column] = love.graphics.newQuad(
        (column - 1) * cellWidth, cellHeight, cellWidth, cellHeight, atlasWidth, atlasHeight)
    end
  end
  renderer.shopFont = Renderer.loadShopFont()

  -- Fire Extinguisher foam sheet (loadOptionalImage sets 'nearest' filtering).
  renderer.foamImage = loadOptionalImage(FOAM_PATH)
  if renderer.foamImage then
    local sheetWidth, sheetHeight = renderer.foamImage:getDimensions()
    renderer.foamBodyQuads = {}
    for frame = 1, FOAM_BODY_FRAMES do
      renderer.foamBodyQuads[frame] = love.graphics.newQuad(
        (frame - 1) * FOAM_CELL, 0, FOAM_CELL, FOAM_BODY_HEIGHT, sheetWidth, sheetHeight)
    end
    renderer.foamCropQuad = love.graphics.newQuad(0, 0, FOAM_CELL, FOAM_BODY_HEIGHT,
      sheetWidth, sheetHeight)
    -- Right column, bottom up: the 32x16 start cap, then the 32x32 splash above it.
    local sideX = FOAM_BODY_FRAMES * FOAM_CELL
    renderer.foamCapQuad = love.graphics.newQuad(sideX, sheetHeight - FOAM_CAP_HEIGHT,
      FOAM_CELL, FOAM_CAP_HEIGHT, sheetWidth, sheetHeight)
    renderer.foamContactQuad = love.graphics.newQuad(sideX,
      sheetHeight - FOAM_CAP_HEIGHT - FOAM_CELL, FOAM_CELL, FOAM_CELL, sheetWidth, sheetHeight)
  end
  renderer.shotgunImage = loadOptionalImage(SHOTGUN_PATH) -- nearest filtering
  renderer.cyborgHeadImage = loadOptionalImage(
    'resources/gfx/characters/costumes/matthew_cyborg.png')
  renderer.cyborgHeadQuads = {}
  if renderer.cyborgHeadImage then
    local imageWidth, imageHeight = renderer.cyborgHeadImage:getDimensions()
    local frameW, frameH = imageWidth / 4, imageHeight
    for frame = 1, 4 do
      renderer.cyborgHeadQuads[frame] = love.graphics.newQuad(
        (frame - 1) * frameW, 0, frameW, frameH, imageWidth, imageHeight)
    end
  end
  -- Matthew's open-mouth heads while foaming: front (frame 1) and side (frame 2).
  renderer.mouthOpenImage = loadOptionalImage(MOUTH_OPEN_PATH)
  if renderer.mouthOpenImage then
    local mouthWidth, mouthHeight = renderer.mouthOpenImage:getDimensions()
    renderer.mouthOpenQuads = {
      front = love.graphics.newQuad(0, 0, 32, 32, mouthWidth, mouthHeight),
      side = love.graphics.newQuad(32, 0, 32, 32, mouthWidth, mouthHeight),
    }
  end
  renderer.matthewPortrait = love.graphics.newImage('resources/gfx/ui/boss/playericon_001_matthew.png')
  renderer.clumpNameImage = loadOptionalImage('resources/gfx/ui/boss/bossname_clump.png')
  renderer.viperPortrait = loadOptionalImage('resources/gfx/ui/boss/portrait_viper.png')
    or Viper.image
  renderer.viperPortraitQuad = Viper.frames.headRight.quad
  renderer.playerNameImage = love.graphics.newImage('resources/gfx/ui/boss/playername_001_matthew.png')
  renderer.playerIconImage = love.graphics.newImage('resources/gfx/ui/boss/playericon_001_matthew.png')
  renderer.vsImage = love.graphics.newImage('resources/gfx/ui/boss/vs.png')
  renderer.viperNameImage = loadOptionalImage('resources/gfx/ui/boss/bossname_viper.png')
  renderer.viperImage = Viper.image
  renderer.viperProjectileImage = renderer.geometricProjectileImage
  -- Boss intro name banners. Optional files: a missing one just falls back to text.
  local function loadBossName(...)
    for _, path in ipairs({ ... }) do
      if love.filesystem.getInfo(path) then
        local image = love.graphics.newImage(path)
        image:setFilter('nearest', 'nearest')
        return image
      end
    end
  end
  renderer.sogfaceNameImage = loadBossName('resources/gfx/ui/boss/bossname_sogface.png')
  renderer.geometricNameImage = loadBossName(
    'resources/gfx/ui/boss/bossname_the_geomertric.png',
    'resources/gfx/ui/boss/bossname_the_geometric.png')
  renderer.stuffingNameImage = loadBossName('resources/gfx/ui/boss/bossname_the_stuffing.png')
  renderer.miniBananaImage:setFilter('nearest', 'nearest')
  renderer.spiderImage:setFilter('nearest', 'nearest')
  renderer.centipedeImage:setFilter('nearest', 'nearest')
  renderer.geometricImage:setFilter('nearest', 'nearest')
  renderer.stuffingImage:setFilter('nearest', 'nearest')
  renderer.stuffingCharredImage:setFilter('nearest', 'nearest')
  renderer.peelerImage:setFilter('nearest', 'nearest')
  if renderer.bigBonedImage then
    renderer.bigBonedImage:setFilter('nearest', 'nearest')
  end
  if renderer.geometricProjectileImage then
    renderer.geometricProjectileImage:setFilter('nearest', 'nearest') -- Peeler's shots
  end
  renderer.geometricPortrait:setFilter('nearest', 'nearest')
  renderer.stuffingPortrait:setFilter('nearest', 'nearest')
  renderer.acidImage:setFilter('nearest', 'nearest')
  renderer.stuffingProjectileImage:setFilter('nearest', 'nearest')
  renderer.matthewPortrait:setFilter('nearest', 'nearest')
  renderer.playerNameImage:setFilter('nearest', 'nearest')
  renderer.playerIconImage:setFilter('nearest', 'nearest')
  renderer.vsImage:setFilter('nearest', 'nearest')
  -- mini_bananas.png: six 32x32 frames (smiling 1-2, droopy 3-4, angry 5-6).
  renderer.miniBananaQuads = {}
  for frame = 1, 6 do
    renderer.miniBananaQuads[frame] = love.graphics.newQuad(
      (frame - 1) * 32, 0, 32, 32, renderer.miniBananaImage:getDimensions())
  end
  -- spider.png: 4 frames of 16 x 16 in a row. Frame 1 is the idle pose; 1 -> 4 loops to walk.
  renderer.spiderQuads = {}
  for frame = 1, 4 do
    renderer.spiderQuads[frame] = love.graphics.newQuad(
      (frame - 1) * 16, 0, 16, 16, renderer.spiderImage:getDimensions())
  end
  -- Flame bomb blast: flame_burst.png is 192 x 32, six 32 x 32 frames played once.
  if love.filesystem.getInfo('resources/gfx/effects/flame_burst.png') then
    renderer.flameBurstImage = love.graphics.newImage('resources/gfx/effects/flame_burst.png')
    renderer.flameBurstImage:setFilter('nearest', 'nearest')
    renderer.flameBurstQuads = {}
    for frame = 1, 6 do
      renderer.flameBurstQuads[frame] = love.graphics.newQuad(
        (frame - 1) * 32, 0, 32, 32, renderer.flameBurstImage:getDimensions())
    end
  end
  -- Active item charge bars: chargebarhud.png is 256 x 128, 32 x 32 cells.
  renderer:loadChargeBars()
  -- Victory Chest (40 x 32), optional: a missing file falls back to victory.lua's drawing.
  if love.filesystem.getInfo('resources/gfx/grid/victory_chest.png') then
    renderer.victoryChestImage = love.graphics.newImage('resources/gfx/grid/victory_chest.png')
    renderer.victoryChestImage:setFilter('nearest', 'nearest')
  end
  -- Optional name banner for non-Matthew characters on the boss splash (text if absent).
  if love.filesystem.getInfo('resources/gfx/ui/boss/playername_002_stella.png') then
    renderer.stellaNameImage = love.graphics.newImage('resources/gfx/ui/boss/playername_002_stella.png')
    renderer.stellaNameImage:setFilter('nearest', 'nearest')
  end
  renderer.clumpQuads = {}
  for frame = 1, 6 do
    renderer.clumpQuads[frame] = love.graphics.newQuad(
      (frame - 1) * 96, 0, 96, 64, 576, 128)
  end
  renderer.clumpQuads[7] = love.graphics.newQuad(0, 64, 96, 64, 576, 128)
  renderer.geometricQuads = {}
  for frame = 0, 5 do
    renderer.geometricQuads[frame] = love.graphics.newQuad(
      frame * 64, 0, 64, 64, renderer.geometricImage:getDimensions()
    )
  end
  renderer.stuffingQuads = {}
  for frame = 0, 4 do
    renderer.stuffingQuads[frame] = love.graphics.newQuad(
      frame * 64, 0, 64, 64, renderer.stuffingImage:getDimensions()
    )
  end
  renderer.stuffingCharredQuads = {}
  for frame = 0, 4 do
    renderer.stuffingCharredQuads[frame] = love.graphics.newQuad(
      frame * 64, 0, 64, 64, renderer.stuffingCharredImage:getDimensions()
    )
  end
  -- big_boned.png (256x224): row 1 = four 64x64 heads, row 2 = skull, cracked skull and a
  -- 32x64 bone, row 3 = 96x96 torso.
  renderer.bigBonedQuads = { head = {}, skull = {}, body = {} }
  if renderer.bigBonedImage then
    local bonedWidth, bonedHeight = renderer.bigBonedImage:getDimensions()
    local function bonedQuad(x, y, w, h)
      return love.graphics.newQuad(x, y, w, h, bonedWidth, bonedHeight)
    end
    for frame = 1, 4 do
      renderer.bigBonedQuads.head[frame] = bonedQuad((frame - 1) * 64, 0, 64, 64)
    end
    renderer.bigBonedQuads.skull[1] = bonedQuad(0, 64, 64, 64)
    renderer.bigBonedQuads.skull[2] = bonedQuad(64, 64, 64, 64)
    renderer.bigBonedQuads.bone = bonedQuad(128, 64, 32, 64)
    renderer.bigBonedQuads.body[1] = bonedQuad(0, 128, 96, 96)
  end
  -- peeler.png (192x96): top row = four 48x64 boss frames, bottom row = six 32x32 cores.
  -- Cell sizes come from the loaded image so a resized sheet still lines up.
  local peelerWidth, peelerHeight = renderer.peelerImage:getDimensions()
  local peelerBossWidth, peelerBossHeight = peelerWidth / 4, peelerHeight * 2 / 3
  local peelerCoreWidth, peelerCoreHeight = peelerWidth / 6, peelerHeight / 3
  renderer.peelerQuads, renderer.peelerCoreQuads = {}, {}
  for frame = 1, 4 do
    renderer.peelerQuads[frame] = love.graphics.newQuad(
      (frame - 1) * peelerBossWidth, 0, peelerBossWidth, peelerBossHeight,
      peelerWidth, peelerHeight)
  end
  for frame = 1, 6 do
    renderer.peelerCoreQuads[frame] = love.graphics.newQuad(
      (frame - 1) * peelerCoreWidth, peelerBossHeight, peelerCoreWidth, peelerCoreHeight,
      peelerWidth, peelerHeight)
  end
  renderer.matthewPortraitQuad = love.graphics.newQuad(0, 0, 64, 64, renderer.matthewPortrait:getDimensions())
  renderer.heartsImage = love.graphics.newImage('resources/gfx/ui/hud/heartshud.png')
  renderer.heartsImage:setFilter('nearest', 'nearest')
  renderer.coinsIcon = love.graphics.newImage('resources/gfx/ui/hud/coins_icon.png')
  renderer.coinsIcon:setFilter('nearest', 'nearest')
  renderer.heartQuads = buildHeartQuads(renderer.heartsImage)
  loadCharacterSheet(renderer)
  renderer.pickupImage = love.graphics.newImage(PICKUP_HUD_PATH)
  renderer.pickupImage:setFilter('nearest', 'nearest')
  renderer.pickupQuads = {}
  for kind, frameX in pairs(PICKUP_FRAME_X) do
    renderer.pickupQuads[kind] = love.graphics.newQuad(
      frameX, 0, PICKUP_CELL, PICKUP_CELL, renderer.pickupImage:getDimensions()
    )
  end
  renderer.statImages = {
    speed = love.graphics.newImage('resources/gfx/ui/hud/speed_stat.png'),
    attackSpeed = love.graphics.newImage('resources/gfx/ui/hud/sweat_rate_stat.png'),
    damage = love.graphics.newImage('resources/gfx/ui/hud/damage_stat.png'),
    range = love.graphics.newImage('resources/gfx/ui/hud/range_stat.png'),
    luck = loadOptionalImage('resources/gfx/ui/hud/luck_stat.png'),
    cultistDeal = loadOptionalImage('resources/gfx/ui/hud/cultist_deal_stat.png'),
  }
  for _, image in pairs(renderer.statImages) do
    image:setFilter('nearest', 'nearest')
  end
  renderer.bigFont = love.graphics.newFont('resources/font/bigfont.ttf', 24)
  renderer.floorIntroFont = love.graphics.newFont('resources/font/bigfont.ttf', 48)
  renderer.smallFont = love.graphics.newFont('resources/font/smallfont.ttf', 14)
  renderer.itemBannerImage = loadOptionalImage('resources/gfx/ui/item_banner.png')
  renderer.hudFont = love.graphics.newFont('resources/font/smallfont.ttf', 20)
  renderer.coinsFont = love.graphics.newFont('resources/font/smallfont.ttf', 28)
  renderer.statFont = love.graphics.newFont('resources/font/smallfont.ttf', 16)
  renderer.bossHealthTail = 1
  renderer.bossHealthIdentity = nil
  -- boss_healthbar_hud.png (150x32): top half = empty capsule, bottom half = crimson fill.
  renderer.bossBarImage = loadOptionalImage('resources/gfx/ui/boss/boss_healthbar_hud.png')
  if renderer.bossBarImage then
    local barWidth, barHeight = renderer.bossBarImage:getDimensions()
    renderer.bossBarQuads = {
      empty = love.graphics.newQuad(0, 0, barWidth, barHeight / 2, barWidth, barHeight),
      fill = love.graphics.newQuad(0, barHeight / 2, barWidth, barHeight / 2, barWidth, barHeight),
    }
  end


  renderer.doorSheets = {}
  for sheetName, path in pairs(DOOR_SHEET_PATHS) do
    if love.filesystem.getInfo(path) then
      local image = love.graphics.newImage(path)
      image:setFilter('nearest', 'nearest')
      local imageWidth, imageHeight = image:getDimensions()
      local layout = DOOR_SHEET_LAYOUT[sheetName] or 'standard'
      if imageWidth <= 128 then
        layout = 'legacy' -- old 128 x 64 art
      end
      local function cellQuad(x, y, width, height)
        return love.graphics.newQuad(x, y, width or DOOR_CELL, height or DOOR_CELL,
          imageWidth, imageHeight)
      end
      if layout == 'legacy' then
        local function frameQuad(x, y)
          return love.graphics.newQuad(x, y, DOOR_FRAME_SIZE, DOOR_FRAME_SIZE, imageWidth, imageHeight)
        end
        renderer.doorSheets[sheetName] = {
          layout = 'legacy',
          image = image,
          closed = frameQuad(0, 0),
          opening = { frameQuad(32, 0), frameQuad(64, 0), frameQuad(96, 0) },
          open = frameQuad(0, 32),
        }
      else
        local sheet = {
          layout = layout,
          image = image,
          -- Scratch quads for the sliding half panels (their width changes every frame).
          cropLeft = cellQuad(0, DOOR_CELL),
          cropRight = cellQuad(0, DOOR_CELL),
        }
        if layout == 'standard' then
          sheet.closed = cellQuad(0, 0)
          sheet.bolted = cellQuad(DOOR_CELL, 0)
          sheet.open = cellQuad(DOOR_CELL * 2, 0)
          sheet.frame = cellQuad(DOOR_CELL * 3, 0)
          sheet.under = cellQuad(DOOR_CELL * 4, DOOR_CELL) -- open void, full width
          sheet.halfX = DOOR_CELL -- left half of the unlocked planks
          sheet.halfBoltedX = DOOR_CELL * 3 -- left half of the bolted planks
        else -- 'glow': boss and cultist doors
          sheet.closed = cellQuad(0, 0)
          sheet.open = cellQuad(DOOR_CELL, 0)
          sheet.frame = cellQuad(DOOR_CELL * 2, 0)
          sheet.spill = cellQuad(DOOR_SPILL.x, DOOR_SPILL.y, DOOR_SPILL.width, DOOR_SPILL.height)
          sheet.under = cellQuad(DOOR_CELL * 2, DOOR_CELL) -- open doorway glow, full width
          sheet.halfX = DOOR_CELL -- left half of the closed slabs
        end
        renderer.doorSheets[sheetName] = sheet
      end
    end
  end
  renderer.doorStates = {}
  renderer.doorStateRoom = nil

  return renderer
end

-- Each glyph is cropped to its opaque columns, so prices are spaced by the art.
function Renderer.loadShopFont()
  local image = loadOptionalImage(SHOP_FONT_PATH)
  if not image then
    return nil
  end
  local measured, data = pcall(love.image.newImageData, SHOP_FONT_PATH)
  local width, height = image:getDimensions()
  local font = { image = image, glyphs = {} }
  for index, character in ipairs({ '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '$' }) do
    local cellX = ((index - 1) % 5) * SHOP_GLYPH
    local cellY = math.floor((index - 1) / 5) * SHOP_GLYPH
    local left, right = 0, SHOP_GLYPH - 1
    if measured and data then
      local first, last
      for x = 0, SHOP_GLYPH - 1 do
        for y = 0, SHOP_GLYPH - 1 do
          local _, _, _, alpha = data:getPixel(cellX + x, cellY + y)
          if alpha > 0 then
            first, last = first or x, x
            break
          end
        end
      end
      left, right = first or left, last or right
    end
    font.glyphs[character] = {
      quad = love.graphics.newQuad(cellX + left, cellY, right - left + 1, SHOP_GLYPH, width, height),
      width = right - left + 1,
    }
  end
  return font
end

-- "$15" centred on centerX with its cell's top at `top`, with a 1 px drop shadow.
-- `discounted` (Credit Card) tints it green.
function Renderer:drawShopPrice(price, centerX, top, discounted)
  local text = '$' .. tostring(price)
  local red, green, blue = 1, 1, 1
  if discounted then
    red, green, blue = 0.45, 1, 0.45
  end
  local font = self.shopFont
  if not font then
    love.graphics.setFont(self.smallFont)
    love.graphics.setColor(red, green, blue, 1)
    love.graphics.printf(text, centerX - 60, top + 8, 120, 'center')
    love.graphics.setColor(1, 1, 1, 1)
    return
  end
  local total = -SHOP_FONT_SCALE
  for character in text:gmatch('.') do
    total = total + (font.glyphs[character].width + 1) * SHOP_FONT_SCALE
  end
  local x = math.floor(centerX - total / 2)
  for character in text:gmatch('.') do
    local glyph = font.glyphs[character]
    love.graphics.setColor(0, 0, 0, 0.75)
    love.graphics.draw(font.image, glyph.quad, x + 1, top + 1, 0, SHOP_FONT_SCALE, SHOP_FONT_SCALE)
    love.graphics.setColor(red, green, blue, 1)
    love.graphics.draw(font.image, glyph.quad, x, top, 0, SHOP_FONT_SCALE, SHOP_FONT_SCALE)
    x = x + (glyph.width + 1) * SHOP_FONT_SCALE
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:updateBossHealth(boss, dt)
  if not boss or not boss.alive then
    self.bossHealthIdentity = nil
    self.bossHealthTail = 1
    return
  end

  if self.bossHealthIdentity ~= boss then
    self.bossHealthIdentity = boss
    self.bossHealthTail = 1
  end

  local maximumHealth = boss.maxHealth or boss.health
  local healthRatio = math.max(0, math.min(1, boss.health / maximumHealth))
  self.bossHealthTail = math.max(healthRatio, self.bossHealthTail - dt * 0.42)
end

-- The capsule sprite at 2x, centred near the bottom. The crimson half is clipped from the
-- right as the boss loses health (a paler "recent damage" layer drains behind it).
function Renderer:drawBossHealthBarSprite(boss)
  local image, quads = self.bossBarImage, self.bossBarQuads
  local imageWidth, imageHeight = image:getDimensions()
  local halfHeight = imageHeight / 2
  local scale = 2
  local maximumHealth = boss.maxHealth or boss.health
  local ratio = math.max(0, math.min(1, boss.health / maximumHealth))
  local tail = math.max(ratio, math.min(1, self.bossHealthTail or ratio))
  local drawWidth, drawHeight = imageWidth * scale, halfHeight * scale
  local x = math.floor((love.graphics.getWidth() - drawWidth) / 2)
  local y = math.floor(love.graphics.getHeight() - drawHeight - 28)

  local label = boss.kind == 'dummy' and 'DUMMY'
    or boss.kind == 'big_boned' and 'BIG BONED'
    or boss.kind == 'sogface' and (boss.sewerChampion and 'SEWER SOGFACE' or 'SOGFACE')
    or boss.kind == 'lilsnake' and 'VIPER'
    or boss.kind == 'geometric' and 'THE GEOMETRIC'
    or boss.kind == 'peeler' and 'PEELER'
    or boss.kind == 'stuffing' and 'THE STUFFING' or 'CLUMP'
  love.graphics.setFont(self.smallFont)
  local labelX = math.floor((love.graphics.getWidth() - self.smallFont:getWidth(label)) / 2)
  local labelY = y - self.smallFont:getHeight() - 2
  if (boss.kind == 'clump' or boss.kind == 'crawler') and self.clumpNameImage then
    local nameWidth, nameHeight = self.clumpNameImage:getDimensions()
    local scale = math.max(1, math.floor(math.min(2, 200 / nameWidth, 28 / nameHeight)))
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(self.clumpNameImage,
      math.floor((love.graphics.getWidth() - nameWidth * scale) / 2),
      math.floor(labelY - (nameHeight * scale - self.smallFont:getHeight()) / 2),
      0, scale, scale)
  elseif boss.kind == 'lilsnake' and self.viperNameImage then
    local nameWidth, nameHeight = self.viperNameImage:getDimensions()
    local scale = math.max(1, math.floor(math.min(2, 200 / nameWidth, 28 / nameHeight)))
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(self.viperNameImage,
      math.floor((love.graphics.getWidth() - nameWidth * scale) / 2),
      math.floor(labelY - (nameHeight * scale - self.smallFont:getHeight()) / 2),
      0, scale, scale)
  else
    love.graphics.setColor(0, 0, 0, 0.65)
    love.graphics.print(label, labelX + 1, labelY + 1)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(label, labelX, labelY)
  end

  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(image, quads.empty, x, y, 0, scale, scale)
  if boss.kind == 'lilsnake' then
    local portrait = self.viperPortrait
    local portraitSize = 48 -- the Viper art's own cell, so it draws at 1x
    local portraitX = x - portraitSize - 8
    local portraitY = y - 4
    love.graphics.setColor(1, 1, 1, 1)
    if portrait == Viper.image then
      love.graphics.draw(portrait, self.viperPortraitQuad,
        portraitX, portraitY, 0, portraitSize / 48, portraitSize / 48)
    else
      love.graphics.draw(portrait, portraitX, portraitY, 0,
        portraitSize / portrait:getWidth(), portraitSize / portrait:getHeight())
    end
  end
  local function drawFill(fraction, r, g, b, a)
    local width = math.floor(imageWidth * fraction + 0.5)
    if width > 0 then
      love.graphics.setColor(r, g, b, a)
      quads.fill:setViewport(0, halfHeight, width, halfHeight, imageWidth, imageHeight)
      love.graphics.draw(image, quads.fill, x, y, 0, scale, scale)
    end
  end
  drawFill(tail, 1, 0.75, 0.7, 0.55)
  drawFill(ratio, 1, 1, 1, 1)
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawBossHealthBar(boss)
  if not boss or not boss.alive then
    return
  end
  if self.bossBarImage then
    self:drawBossHealthBarSprite(boss)
    return
  end

  local maximumHealth = boss.maxHealth or boss.health
  local healthRatio = math.max(0, math.min(1, boss.health / maximumHealth))
  local screenWidth = love.graphics.getWidth()
  local width = math.min(760, math.max(0, screenWidth - 32))
  local nameWidth = math.min(148, width * 0.3)
  local iconSize = math.min(40, width * 0.1)
  local barWidth = math.max(24, width - nameWidth - iconSize - 16)
  local panelX = (screenWidth - width) / 2
  local x = panelX + nameWidth + 8
  local height = 18
  local y = love.graphics.getHeight() - 56
  local label = boss.kind == 'dummy' and 'DUMMY'
    or boss.kind == 'big_boned' and 'BIG BONED'
    or boss.kind == 'sogface' and (boss.sewerChampion and 'SEWER SOGFACE' or 'SOGFACE')
    or boss.kind == 'lilsnake' and 'VIPER'
    or boss.kind == 'geometric' and 'THE GEOMETRIC'
    or boss.kind == 'peeler' and 'PEELER'
    or boss.kind == 'stuffing' and 'THE STUFFING' or 'CLUMP'

  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0.98, 0.82, 0.56, 1)
  if (boss.kind == 'clump' or boss.kind == 'crawler') and self.clumpNameImage then
    local nameImageWidth, nameImageHeight = self.clumpNameImage:getDimensions()
    local nameScale = math.min(1, nameWidth / nameImageWidth, 18 / nameImageHeight)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(self.clumpNameImage, panelX, y + 1, 0, nameScale, nameScale)
  elseif boss.kind == 'lilsnake' and self.viperNameImage then
    local nameImageWidth, nameImageHeight = self.viperNameImage:getDimensions()
    local nameScale = math.min(1, nameWidth / nameImageWidth, 18 / nameImageHeight)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(self.viperNameImage, panelX, y + 1, 0, nameScale, nameScale)
  else
    love.graphics.printf(label, panelX, y + 2, nameWidth, 'left')
  end
  love.graphics.setColor(0.12, 0.065, 0.025, 0.95)
  love.graphics.rectangle('fill', x - 4, y - 4, barWidth + 8, height + 8, 4, 4)
  love.graphics.setColor(0.58, 0.31, 0.1, 1)
  love.graphics.rectangle('line', x - 4, y - 4, barWidth + 8, height + 8, 4, 4)
  love.graphics.setColor(0.28, 0.14, 0.055, 1)
  love.graphics.rectangle('fill', x, y, barWidth, height, 2, 2)
  love.graphics.setColor(0.86, 0.38, 0.08, 1)
  love.graphics.rectangle('fill', x, y, barWidth * self.bossHealthTail, height, 2, 2)
  love.graphics.setColor(1, 0.69, 0.18, 1)
  love.graphics.rectangle('fill', x, y, barWidth * healthRatio, height, 2, 2)
  local portrait, portraitQuad
  if boss.kind == 'clump' or boss.kind == 'crawler' then
    portrait, portraitQuad = self.clumpImage, self.clumpQuads[1]
  else
    portrait = boss.kind == 'geometric' and self.geometricPortrait
    or boss.kind == 'lilsnake' and self.viperPortrait
    or boss.kind == 'peeler' and self.peelerImage
    or boss.kind == 'stuffing' and self.stuffingPortrait
    or boss.kind == 'sogface' and require('sogface').getPortrait(boss.variant)
    or boss.kind == 'big_boned' and self.bigBonedImage
  end
  if boss.kind == 'big_boned' and self.bigBonedQuads then
    portraitQuad = self.bigBonedQuads.head[1] -- Head Frame 1
  end
  local portraitX = panelX + width - iconSize
  local portraitY = y + (height - iconSize) / 2
  love.graphics.setColor(1, 1, 1, 1)
  if boss.kind == 'dummy' then -- his head and hat, aspect preserved
    local image, quad = require('attic_enemies').dummyPortrait()
    if image then
      local _, _, frameWidth, frameHeight = quad:getViewport()
      love.graphics.draw(image, quad, math.floor(portraitX), math.floor(portraitY), 0,
        iconSize / frameHeight, iconSize / frameHeight, (frameHeight - frameWidth) / -2, 0)
    end
    return
  end
  if boss.kind == 'peeler' then -- Frame 1 (curved idle banana), aspect preserved
    local scale = iconSize / 64
    love.graphics.draw(self.peelerImage, self.peelerQuads[1],
      math.floor(portraitX + (iconSize - 48 * scale) / 2), math.floor(portraitY), 0, scale, scale)
    love.graphics.setColor(1, 1, 1, 1)
    return
  end
  if portraitQuad then
    local _, _, portraitWidth, portraitHeight = portraitQuad:getViewport()
    love.graphics.draw(portrait, portraitQuad,
      math.floor(portraitX), math.floor(portraitY), 0,
      iconSize / portraitWidth, iconSize / portraitHeight)
  elseif boss.kind == 'lilsnake' and portrait == Viper.image then
    love.graphics.draw(portrait, self.viperPortraitQuad,
      math.floor(portraitX), math.floor(portraitY), 0, iconSize / 48, iconSize / 48)
  else
    love.graphics.draw(
      portrait,
      math.floor(portraitX),
      math.floor(portraitY),
      0,
      iconSize / portrait:getWidth(),
      iconSize / portrait:getHeight()
    )
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:setCharacter(imagePath)
  self.atlas.imagePath = imagePath
  self.atlas:load()
end

-- One glyph with its ink's left edge at `x` and its ink centred on `middle`.
function STREAK.draw(art, name, x, middle)
  local glyph = STREAK.glyphs[name]
  love.graphics.draw(art.image, art.glyphs[name], x - glyph[4], middle - glyph[6])
end

-- The torn WIN STREAK banner under the paper: the number centred, green or red, with a
-- happy or angry face beside it (no face at 0).
function Renderer:drawWinStreak(centerX, top, streak)
  local art = self.characterSelectArt
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(art.image, art.banner, centerX - math.floor(STREAK.width / 2), top)
  local text = tostring(streak)
  local spacing = 3
  local width = -spacing
  for character in text:gmatch('.') do
    width = width + STREAK.glyphs[character][5] + spacing
  end
  local x, middle = centerX - math.floor(width / 2), top + STREAK.textMiddle
  local tint = streak > 0 and STREAK.winTint or streak < 0 and STREAK.lossTint or nil
  local previousShader = love.graphics.getShader()
  if tint and self.playerFlashShader then
    -- The ink is nearly black, so it is recoloured: a colour multiply would not show.
    self.playerFlashShader:send('flashColor', tint)
    self.playerFlashShader:send('flashAmount', 1)
    love.graphics.setShader(self.playerFlashShader)
  end
  for character in text:gmatch('.') do
    STREAK.draw(art, character, x, middle)
    x = x + STREAK.glyphs[character][5] + spacing
  end
  love.graphics.setShader(previousShader)
  if streak ~= 0 then
    STREAK.draw(art, streak > 0 and 'happy' or 'angry', x + 7, middle)
  end
end

-- The completion mark: a pinned post-it showing what has been beaten. `kills` is the
-- number of times Dummy has been defeated.
function Renderer:drawCompletionNote(x, y, kills)
  local art = self.characterSelectArt
  local function shape(offsetX, offsetY)
    local points = {}
    for index = 1, #STREAK.shape, 2 do
      points[index] = x + offsetX + STREAK.shape[index]
      points[index + 1] = y + offsetY + STREAK.shape[index + 1]
    end
    return points
  end
  love.graphics.setColor(STREAK.shadow)
  love.graphics.polygon('fill', shape(4, 5))
  love.graphics.setColor(STREAK.paper)
  love.graphics.polygon('fill', shape(0, 0))
  love.graphics.setColor(STREAK.ink)
  love.graphics.setLineWidth(2)
  love.graphics.polygon('line', shape(0, 0))
  love.graphics.setLineWidth(1)
  love.graphics.rectangle('fill', x + 28, y + 4, 8, 8) -- the pin
  if kills >= 1 then
    love.graphics.setColor(1, 1, 1, 1)
  else
    love.graphics.setColor(0.2, 0.17, 0.18, 0.18) -- a faint silhouette
  end
  love.graphics.draw(art.image, art.dummyMarks[kills >= 2 and 2 or 1], x + 16, y + 20, 0, 2, 2)
  love.graphics.setColor(1, 1, 1, 1)
end

-- `bounds` is the paper's rectangle from mainmenu.lua. The name and portrait art are
-- Matthew's, the only character in v1.0. `record` = { winStreak, dummyKills }.
function Renderer:drawCharacterCarousel(characters, carouselPosition, bounds, record)
  local art = self.characterSelectArt
  local character = characters[math.max(1, math.min(#characters,
    math.floor((carouselPosition or 1) + 0.5)))]
  if not art or not bounds or not character then
    return
  end
  local scale = CHARACTER_ART_SCALE
  local centerX = math.floor(bounds.x + bounds.w / 2)
  love.graphics.setColor(1, 1, 1, 1)

  love.graphics.draw(art.image, art.portrait, centerX - 24 * scale,
    bounds.y + CHARACTER_PORTRAIT_TOP, 0, scale, scale)

  local nameX, nameY = centerX - 48 * scale, bounds.y + CHARACTER_NAME_TOP
  love.graphics.draw(art.image, art.name, nameX, nameY, 0, scale, scale)
  local arrowY = nameY + 8 * scale -- centred on the 32 px tall name
  love.graphics.draw(art.image, art.leftArrow, nameX - 32 * scale, arrowY, 0, scale, scale)
  love.graphics.draw(art.image, art.rightArrow, nameX + 96 * scale, arrowY, 0, scale, scale)

  -- One row: icon then tally streaks, for Hearts, Speed and Damage. No text.
  local tallies = character.tallies or {}
  local stats = {
    { image = self.heartsImage, quad = self.heartQuads.full, scale = 2,
      count = tallies.hearts or 0 },
    { image = self.statImages.speed, scale = 1, count = tallies.speed or 0 },
    { image = self.statImages.damage, scale = 1, count = tallies.damage or 0 },
  }
  local iconWidth, iconGap, groupGap = 32, 6, 32
  local rowWidth = groupGap * (#stats - 1)
  for _, stat in ipairs(stats) do
    rowWidth = rowWidth + iconWidth + iconGap + stat.count * CHARACTER_TALLY_WIDTH
  end
  local x, y = centerX - math.floor(rowWidth / 2), bounds.y + CHARACTER_STATS_TOP
  local tick = 0 -- the five streak drawings take turns across the whole row
  for _, stat in ipairs(stats) do
    if stat.quad then
      love.graphics.draw(stat.image, stat.quad, x, y, 0, stat.scale, stat.scale)
    elseif stat.image then
      love.graphics.draw(stat.image, x, y, 0, stat.scale, stat.scale)
    end
    x = x + iconWidth + iconGap
    for _ = 1, stat.count do
      love.graphics.draw(art.image, art.tallies[tick % #art.tallies + 1], x, y)
      tick = tick + 1
      x = x + CHARACTER_TALLY_WIDTH
    end
    x = x + groupGap
  end

  self:drawWinStreak(centerX, bounds.y + bounds.h + STREAK.gap,
    record and record.winStreak or 0)
  self:drawCompletionNote(bounds.x - 76, bounds.y + 30, record and record.dummyKills or 0)
end

-- Victory Chest sprite, centred on the exit's position (room coordinates minus camera).
-- Returns false when the sprite file is missing so the caller can use the old drawing.
function Renderer:drawVictoryChest(exit, camera)
  local image = self.victoryChestImage
  if not (image and exit and exit.x and exit.y) then
    return false
  end
  local width, height = image:getDimensions()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(image, math.floor(exit.x - camera.x), math.floor(exit.y - camera.y), 0, 2, 2,
    width / 2, height / 2)
  return true
end

-- A lit Flame bomb: the Flame pickup sprite, jittered by (jitterX, jitterY), tinted hot on
-- flash frames. `progress` (0 -> 1 over the fuse) bumps it up a size just before the blast.
function Renderer:drawFlameBomb(x, y, jitterX, jitterY, flash, progress)
  local quad = self.pickupQuads and self.pickupQuads.flame
  if not quad then
    return
  end
  love.graphics.setColor(0, 0, 0, 0.3)
  love.graphics.ellipse('fill', snap(x), snap(y + 18), 22, 7)
  local scale = (flash and progress > 0.75) and 4 or 3
  if flash then
    love.graphics.setColor(1, 0.45, 0.25, 1)
  else
    love.graphics.setColor(1, 1, 1, 1)
  end
  love.graphics.draw(self.pickupImage, quad, snap(x + jitterX), snap(y + jitterY), 0, scale, scale,
    PICKUP_CELL / 2, PICKUP_CELL / 2)
  love.graphics.setColor(1, 1, 1, 1)
end

-- One frame (1 - 6) of the blast, 32 px art at 8x = 256 px, centred on the bomb.
function Renderer:drawFlameBurst(x, y, frame)
  if not self.flameBurstQuads then
    return
  end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(self.flameBurstImage, self.flameBurstQuads[frame], snap(x), snap(y), 0, 8, 8, 16, 16)
end

function Renderer:drawBossDebugMenu(bosses, selection)
  local width, height = love.graphics.getDimensions()
  love.graphics.setColor(0.01, 0.008, 0.01, 0.78)
  love.graphics.rectangle('fill', 0, 0, width, height)

  local panelWidth = math.min(560, width - 48)
  local panelHeight = math.min(390, height - 48)
  local panelX = (width - panelWidth) / 2
  local panelY = (height - panelHeight) / 2
  love.graphics.setColor(0.035, 0.022, 0.018, 0.98)
  love.graphics.rectangle('fill', panelX, panelY, panelWidth, panelHeight, 6, 6)
  love.graphics.setColor(0.95, 0.31, 0.08, 0.95)
  love.graphics.setLineWidth(3)
  love.graphics.rectangle('line', panelX, panelY, panelWidth, panelHeight, 6, 6)
  love.graphics.setLineWidth(1)

  love.graphics.setFont(self.bigFont)
  love.graphics.setColor(1, 0.68, 0.28, 1)
  love.graphics.printf('BOSS TELEPORT', panelX + 16, panelY + 28, panelWidth - 32, 'center')
  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0.72, 0.62, 0.5, 1)
  love.graphics.printf('CHOOSE A BOSS TO START A DEBUG RUN', panelX + 16, panelY + 72, panelWidth - 32, 'center')

  for index, boss in ipairs(bosses) do
    local rowY = panelY + 118 + (index - 1) * 60
    if index == selection then
      love.graphics.setColor(0.75, 0.2, 0.045, 0.3)
      love.graphics.rectangle('fill', panelX + 42, rowY - 8, panelWidth - 84, 44, 4, 4)
    end
    love.graphics.setColor(index == selection and 1 or 0.7,
      index == selection and 0.72 or 0.62, index == selection and 0.38 or 0.52, 1)
    love.graphics.setFont(self.bigFont)
    love.graphics.printf(boss.name, panelX + 52, rowY, panelWidth - 104, 'center')
  end

  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0.68, 0.55, 0.39, 0.9)
  love.graphics.printf('UP / DOWN - CHOOSE     ENTER / SPACE - TELEPORT     ESC - CLOSE',
    panelX + 16, panelY + panelHeight - 42, panelWidth - 32, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

-- The F6 debug spawner (menu state lives in debug_spawner.lua). Also records where the
-- tabs and rows were drawn, for mouse clicks.
function Renderer:drawDebugSpawner(menu)
  local width, height = love.graphics.getDimensions()
  love.graphics.setColor(0.01, 0.008, 0.01, 0.6)
  love.graphics.rectangle('fill', 0, 0, width, height)

  local panelWidth, panelHeight = 720, 560
  local panelX = math.floor((width - panelWidth) / 2)
  local panelY = math.floor((height - panelHeight) / 2)
  love.graphics.setColor(0.035, 0.022, 0.018, 0.98)
  love.graphics.rectangle('fill', panelX, panelY, panelWidth, panelHeight, 6, 6)
  love.graphics.setColor(0.95, 0.31, 0.08, 0.95)
  love.graphics.setLineWidth(3)
  love.graphics.rectangle('line', panelX, panelY, panelWidth, panelHeight, 6, 6)
  love.graphics.setLineWidth(1)

  love.graphics.setFont(self.bigFont)
  love.graphics.setColor(1, 0.68, 0.28, 1)
  love.graphics.printf('DEBUG SPAWNER', panelX, panelY + 18, panelWidth, 'center')

  local hit = { tabs = {}, rows = {} }
  menu.hit = hit
  love.graphics.setFont(self.smallFont)
  local tabWidth = math.floor((panelWidth - 40) / #menu.CATEGORIES)
  for index, name in ipairs(menu.CATEGORIES) do
    local rect = { x = panelX + 20 + (index - 1) * tabWidth, y = panelY + 66,
      width = tabWidth - 6, height = 32 }
    hit.tabs[index] = rect
    local active = index == menu.category
    love.graphics.setColor(0.75, 0.2, 0.045, active and 0.55 or 0.15)
    love.graphics.rectangle('fill', rect.x, rect.y, rect.width, rect.height, 4, 4)
    love.graphics.setColor(1, active and 0.82 or 0.62, active and 0.45 or 0.45, 1)
    love.graphics.printf(name, rect.x, rect.y + 8, rect.width, 'center')
  end

  if menu:isSearchable() then
    love.graphics.setColor(0.72, 0.62, 0.5, 1)
    love.graphics.printf('SEARCH: ' .. menu.search .. '_', panelX + 24, panelY + 110,
      panelWidth - 48, 'left')
  end

  local entries = menu:entries()
  if #entries == 0 then
    love.graphics.setColor(0.72, 0.62, 0.5, 1)
    love.graphics.printf('NOTHING MATCHES', panelX, panelY + 180, panelWidth, 'center')
  end
  for row = 1, menu.VISIBLE_ROWS do
    local index = menu.scroll + row
    local entry = entries[index]
    if not entry then break end
    local rect = { index = index, x = panelX + 20, y = panelY + 136 + (row - 1) * 36,
      width = panelWidth - 40, height = 32 }
    hit.rows[#hit.rows + 1] = rect
    local selected = index == menu.selection
    if selected then
      love.graphics.setColor(0.75, 0.2, 0.045, 0.3)
      love.graphics.rectangle('fill', rect.x, rect.y, rect.width, rect.height, 4, 4)
    end
    love.graphics.setColor(1, selected and 0.82 or 0.66, selected and 0.45 or 0.56, 1)
    love.graphics.printf(entry.label, rect.x + 12, rect.y + 8, rect.width - 24, 'left')
    if entry.detail then
      love.graphics.printf(entry.detail, rect.x + 12, rect.y + 8, rect.width - 24, 'right')
    end
  end

  love.graphics.setColor(0.68, 0.55, 0.39, 0.9)
  love.graphics.printf('LEFT / RIGHT - CATEGORY    UP / DOWN - CHOOSE    ENTER - SPAWN    ESC - CLOSE',
    panelX + 16, panelY + panelHeight - 34, panelWidth - 32, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawBloodPools(pools, camera)
  camera = camera or { x = 0, y = 0 }
  for _, pool in ipairs(pools or {}) do
    local image = self.bloodPoolImages[pool.variant]
    if image then
      local imageWidth, imageHeight = image:getDimensions()
      local scale = pool.scale or 2
      love.graphics.setColor(1, 1, 1, pool.alpha or 0.5)
      love.graphics.draw(
        image,
        math.floor(pool.x - camera.x),
        math.floor(pool.y - camera.y),
        0,
        pool.flipX and -scale or scale,
        pool.flipY and -scale or scale,
        imageWidth / 2,
        imageHeight / 2
      )
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawBloodBurst(burst, camera)
  local frameCount = #(self.bloodBurstQuads or {})
  if frameCount == 0 then
    return
  end
  camera = camera or { x = 0, y = 0 }
  local frame = math.min(frameCount,
    math.floor(burst.elapsed / burst.duration * frameCount) + 1)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  love.graphics.setColor(1, 1, 1, 1)
  draw(self.bloodBurstImage, self.bloodBurstQuads[frame],
    math.floor(burst.x - camera.x), math.floor(burst.y - camera.y), 0,
    burst.flipX and -2 or 2, 2, 16, 16)
end

function Renderer:drawEnemy(enemy, camera)
  if not enemy.alive then
    return
  end

  if enemy.kind == 'mini_banana' then
    self:drawMiniBanana(enemy, camera)
    return
  end

  if enemy.kind == 'stationaryangel' then
    self:drawStationaryAngel(enemy, camera)
    return
  end

  if enemy.kind == 'spider' then
    -- Frame 1 when stationary; 1 -> 2 -> 3 -> 4 every 0.1 s while walking (spider.lua).
    local spiderFrame = enemy.moving and (math.floor((enemy.walkTime or 0) / 0.06) % 4 + 1) or 1
    love.graphics.setColor(1, 1, 1, 1)
    local previousShader, flashing = beginEntityRedFlash(enemy)
    -- 16 px art at 2x = 32 px, just inside the spider's 36 px hitbox.
    love.graphics.draw(self.spiderImage, self.spiderQuads[spiderFrame], math.floor(enemy.x - camera.x), math.floor(enemy.y - camera.y), 0, 2, 2, 8, 8)
    endEntityRedFlash(previousShader, flashing)
    return
  end

  if enemy.kind == 'centipede' then
    local scale = snapScale((enemy.scale or 1) * 2)
    local dx = enemy.vx or 0
    local dy = enemy.vy or 0
    if dx == 0 and dy == 0 then
      dx, dy = 0, 1
    end
    local angle = math.atan2(dy, dx) - math.pi / 2
    local sourceWidth = self.centipedeImage:getWidth() or 32
    local sourceHeight = self.centipedeImage:getHeight() or 32

    love.graphics.setColor(1, 1, 1, 1)
    local previousShader, flashing = beginEntityRedFlash(enemy)
    love.graphics.draw(
      self.centipedeImage,
      math.floor(enemy.x - camera.x),
      math.floor(enemy.y - camera.y),
      angle,
      scale,
      scale,
      sourceWidth / 2,
      sourceHeight / 2
    )
    endEntityRedFlash(previousShader, flashing)
    return
  end
end

-- Stationary Angel: ground telegraph, divine beam, then the (shaking, shrinking)
-- sprite on top. Everything is driven by the enemy's own state, so a dead angel
-- (drawEnemy returns early when not alive) draws no beam at all.
function Renderer:drawStationaryAngel(angel, camera)
  local screenX = angel.beamX - camera.x
  local beamWidth = angel.beamWidth
  local floorY = (angel.beamBottom or 576) - camera.y -- 576 = room height
  local topY = -256 -- origin sits well above the top edge of the screen

  if angel:isTelegraphing() then
    local progress = angel:getTelegraphProgress()
    local blink = 0.6 + 0.4 * math.sin(progress * math.pi * 10)
    local screenHeight = love.graphics.getHeight()
    love.graphics.setColor(1, 0.9, 0.45, (0.1 + 0.2 * progress) * blink)
    love.graphics.rectangle('fill', screenX - beamWidth / 2, 0, beamWidth, screenHeight)
    love.graphics.setColor(1, 0.95, 0.6, 0.35 + 0.5 * progress)
    love.graphics.setLineWidth(2)
    love.graphics.line(screenX - beamWidth / 2, 0, screenX - beamWidth / 2, screenHeight)
    love.graphics.line(screenX + beamWidth / 2, 0, screenX + beamWidth / 2, screenHeight)
    -- Ground highlight where the beam will land.
    love.graphics.setColor(1, 0.95, 0.6, 0.45 + 0.4 * progress)
    love.graphics.ellipse('fill', screenX, floorY - 20, beamWidth / 2 * (0.5 + 0.5 * progress), 14)
    love.graphics.setLineWidth(1)
  elseif angel:isBeamActive() then
    local progress = angel:getBeamProgress()
    local fade = math.min(1, progress / 0.15, (1 - progress) / 0.3)
    local pulse = 0.92 + 0.08 * math.sin(angel.animationTime * 40)
    local image = self.divineBeamImage
    local imageWidth, imageHeight = image:getDimensions()
    local length = floorY - topY
    if length > 0 then
      love.graphics.setColor(1, 1, 1, math.max(0, fade))
      love.graphics.draw(
        image,
        math.floor(screenX),
        math.floor(topY),
        0,
        beamWidth * pulse / imageWidth,
        length / imageHeight,
        imageWidth / 2,
        0
      )
    end
  end

  local image = self.stationaryAngelImage
  local imageWidth, imageHeight = image:getDimensions()
  local displaySize = 128 * (angel.sizeFactor or 1)
  local scale = snapScale(displaySize / math.max(imageWidth, imageHeight))
  local intensity = angel.shakeIntensity or 0
  local shakeX = (math.random() * 2 - 1) * intensity
  local shakeY = (math.random() * 2 - 1) * intensity
  local bob = math.sin(angel.animationTime * 2) * 3
  love.graphics.setColor(1, 1, 1, 1)
  local previousShader, flashing = beginEntityRedFlash(angel)
  love.graphics.draw(
    image,
    snap(angel.x - camera.x + shakeX),
    snap(angel.y - camera.y + bob + shakeY),
    0,
    scale,
    scale,
    imageWidth / 2,
    imageHeight / 2
  )
  endEntityRedFlash(previousShader, flashing)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Clump's telegraphs: { scaleX, scaleY } per DOOR_STEP_FPS step, looping, about 4%.
Renderer.CLUMP_SQUASH_STEPS = {
  { 1.02, 0.98 }, { 1.04, 0.96 }, { 1.04, 0.96 }, { 1.02, 0.98 },
  { 1.00, 1.00 }, { 0.98, 1.02 }, { 0.96, 1.04 }, { 0.98, 1.02 },
}
Renderer.CLUMP_FEET_OFFSET = 34 -- screen px below centre, where his shadow sits

function Renderer:drawClump(clump, camera)
  if not clump or not clump.alive then
    return
  end

  local shakeX, shakeY = getBossDrawOffset(clump)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  if self.clumpShadowImage then
    local shadowWidth, shadowHeight = self.clumpShadowImage:getDimensions()
    local shadowScale = snapScale(4) -- 48x16 -> 192x64, matches Clump's width
    love.graphics.setColor(1, 1, 1, 0.28)
    draw(self.clumpShadowImage,
      math.floor(clump.x - camera.x),
      math.floor(clump.y - camera.y + 34),
      0, shadowScale, shadowScale,
      shadowWidth / 2, shadowHeight / 2)
  end
  local previousShader, flashing = beginEntityRedFlash(clump)
  local frame = clump:getFrame()
  local scaleX, scaleY = 2, 2
  local x, y = clump.x - camera.x + shakeX, clump.y - camera.y + shakeY
  local rotation = 0
  if clump.phase >= 2 then
    rotation = clump.rotation or 0
  else
    if (clump.facingX or 1) < 0 then
      scaleX = -scaleX
    end
    if clump.phaseState == 'dash_telegraph' or clump.phaseState == 'brood_telegraph' then
      local steps = Renderer.CLUMP_SQUASH_STEPS
      local step = math.floor((clump.animationTime or 0) * DOOR_STEP_FPS + 1e-6)
      local pose = steps[step % #steps + 1]
      scaleX = scaleX * pose[1]
      scaleY = scaleY * pose[2]
      y = y + Renderer.CLUMP_FEET_OFFSET * (1 - pose[2]) -- feet stay planted
    end
  end
  local flash = clump.phaseState == 'transition'
    and (math.sin((clump.transitionTimer or 0) * 48) + 1) * 0.35 or 0
  love.graphics.setColor(1, 1 - flash, 1 - flash, 1)
  draw(self.clumpImage, self.clumpQuads[frame],
    math.floor(x), math.floor(y), rotation, scaleX, scaleY, 48, 32)
  for _, particle in ipairs(clump.chitinParticles or {}) do
    love.graphics.setColor(0.12, 0.08, 0.1,
      math.min(1, particle.timer / 0.2))
    love.graphics.circle('fill',
      math.floor(particle.x - camera.x), math.floor(particle.y - camera.y), 4)
  end
  endEntityRedFlash(previousShader, flashing)
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawAcidProjectile(projectile, camera)
  if not projectile.alive then
    return
  end

  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(self.acidImage, math.floor(projectile.x - camera.x), math.floor(projectile.y - camera.y), 0, 2, 2, self.acidImage:getWidth() / 2, self.acidImage:getHeight() / 2)
end

function Renderer:drawStuffingProjectile(projectile, camera)
  if not projectile or not projectile.alive then
    return
  end

  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(
    self.stuffingProjectileImage,
    math.floor(projectile.x - camera.x),
    math.floor(projectile.y - camera.y),
    math.atan2(projectile.vy, projectile.vx),
    1.8,
    1.8,
    self.stuffingProjectileImage:getWidth() / 2,
    self.stuffingProjectileImage:getHeight() / 2
  )
end

function Renderer:drawViperProjectiles(boss, camera)
  if not boss then
    return
  end
  for _, effect in ipairs(boss.popEffects or {}) do
    local progress = 1 - effect.life / effect.maxLife
    local alpha = math.max(0, 1 - progress)
    local x, y = math.floor(effect.x - camera.x), math.floor(effect.y - camera.y)
    love.graphics.setColor(0.82, 0.96, 0.42, alpha * 0.35)
    love.graphics.circle('fill', x, y, 14 * (1 - progress * 0.45))
    love.graphics.setColor(0.88, 0.23, 0.16, alpha)
    love.graphics.setLineWidth(2)
    love.graphics.circle('line', x, y, 8 + progress * 25)
  end
  for _, projectile in ipairs(boss.projectiles or {}) do
    local x, y = math.floor(projectile.x - camera.x), math.floor(projectile.y - camera.y)
    local crimson = projectile.direction and projectile.direction % 2 == 0
    local red, green, blue = crimson and 0.9 or 0.72, crimson and 0.2 or 0.82,
      crimson and 0.14 or 0.28
    if self.viperProjectileImage then
      love.graphics.setColor(red, green, blue, 1)
      love.graphics.draw(self.viperProjectileImage, x, y,
        math.atan2(projectile.vy, projectile.vx), 1.2, 1.2,
        self.viperProjectileImage:getWidth() / 2,
        self.viperProjectileImage:getHeight() / 2)
    else
      love.graphics.setColor(red, green, blue, 1)
      love.graphics.circle('fill', x, y, projectile.radius or 8)
    end
  end
  love.graphics.setLineWidth(1)
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawStuffing(boss, camera)
  if not boss or not boss.alive then
    return
  end

  local shakeX, shakeY = getBossDrawOffset(boss)
  local image = boss.charred and self.stuffingCharredImage or self.stuffingImage
  local quads = boss.charred and self.stuffingCharredQuads or self.stuffingQuads
  local frameIndex = 0
  if boss.suctioning then
    local cycle = math.floor((boss.animationTime * 9) % 3)
    frameIndex = 2 + cycle
  elseif math.floor(boss.animationTime * 2) % 6 == 0 then
    frameIndex = 1
  end

  local scale = 4
  love.graphics.setColor(1, 1, 1, 1)
  local previousShader, flashing = beginEntityRedFlash(boss)
  love.graphics.draw(
    image,
    quads[frameIndex],
    math.floor(boss.x - camera.x + shakeX),
    math.floor(boss.y - camera.y + shakeY),
    0,
    scale,
    scale,
    32,
    32
  )
  endEntityRedFlash(previousShader, flashing)
  love.graphics.setColor(1, 1, 1, 1)
end


-- Big Boned (Bedroom boss). Sheet resources/gfx/bosses/big_boned.png (256x224), drawn with
-- PixelGrid.raw.draw at 2x, nearest filtering. Every visual timer is quantised to 15 steps
-- per second (the doors' DOOR_STEP_FPS), so breathing, hops, the sink and the skull's roll
-- all animate in choppy TBOI steps.
local BB_STEP_FPS = 15
local BB_BODY_FEET = 94       -- body cell row of the feet (cell is 96x96)
local BB_NECK_X, BB_NECK_Y = 45, 14 -- the neck stump's hole inside the body cell

local function bbStepTime(time)
  -- The epsilon stops summed 1/60 s frames landing just short of a step.
  return math.floor(time * BB_STEP_FPS + 1e-6) / BB_STEP_FPS
end

-- Progress (0-1) of a timed state, held in 15 fps steps.
local function bbStepProgress(timer, duration)
  if not duration or duration <= 0 then
    return 1
  end
  local progress = 1 - math.max(0, timer or 0) / duration
  local steps = math.max(1, math.floor(duration * BB_STEP_FPS + 0.5))
  return math.min(1, math.floor(progress * steps) / steps)
end

local function bbLerp(a, b, t) return a + (b - a) * t end

-- Draws a sprite cell, optionally cut off at a screen-space floor line (everything below
-- `lineY` is hidden) so the sinking body disappears into the hole.
local function bbDraw(self, draw, quad, x, y, scaleX, scaleY, originX, originY, lineY)
  if not lineY then
    draw(self.bigBonedImage, quad, x, y, 0, scaleX, scaleY, originX, originY)
    return
  end
  local qx, qy, qw, qh = quad:getViewport()
  local top = y - originY * scaleY
  local visibleHeight = math.floor((lineY - top) / scaleY)
  if visibleHeight <= 0 then
    return
  end
  local imageWidth, imageHeight = self.bigBonedImage:getDimensions()
  self.bigBonedScratch = self.bigBonedScratch
    or love.graphics.newQuad(0, 0, 1, 1, imageWidth, imageHeight)
  self.bigBonedScratch:setViewport(qx, qy, qw, math.min(qh, visibleHeight), imageWidth, imageHeight)
  draw(self.bigBonedImage, self.bigBonedScratch, x, y, 0, scaleX, scaleY, originX, originY)
end

function Renderer:drawBigBoned(boss, camera)
  if not boss or not self.bigBonedImage then
    return
  end
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  local quads = self.bigBonedQuads
  local camX, camY = camera.x, camera.y
  local alpha = 1
  if boss.deathSequence then
    alpha = 1 - (1 - math.max(0, boss.deathSequence.timer) / boss.deathSequence.duration)
  end
  local state = boss.state

  -- Floor hole (sink / hidden / pop) and the dust it kicks up.
  if (boss.holeAlpha or 0) > 0 then
    local hx, hy = math.floor(boss.holeX - camX), math.floor(boss.holeY - camY)
    love.graphics.setColor(0.04, 0.02, 0.03, 0.95 * boss.holeAlpha)
    love.graphics.ellipse('fill', hx, hy, 70 * (0.5 + 0.5 * boss.holeAlpha), 20 * (0.5 + 0.5 * boss.holeAlpha))
    love.graphics.setColor(0.2, 0.1, 0.1, 0.8 * boss.holeAlpha)
    love.graphics.ellipse('line', hx, hy, 70 * (0.5 + 0.5 * boss.holeAlpha), 20 * (0.5 + 0.5 * boss.holeAlpha))
  end
  for _, dust in ipairs(boss.dust or {}) do
    love.graphics.setColor(0.55, 0.45, 0.38, math.max(0, dust.life / dust.maxLife))
    love.graphics.rectangle('fill', math.floor(dust.x - camX), math.floor(dust.y - camY), dust.size, dust.size)
  end
  love.graphics.setColor(1, 1, 1, 1)

  local step = bbStepTime(boss.animationTime or 0)
  if boss.alive or boss.deathSequence then
    if boss.phase == 1 and state ~= 'hidden' then
      -- Torso + head. Fast heavy panting: ~3 breaths per second, in 15 fps steps.
      local breath = math.sin(step * math.pi * 2 * 3.0)
      local scaleX, scaleY = 2 * (1 + 0.045 * breath), 2 * (1 - 0.04 * breath)
      local lift = 0
      if state == 'crouch' then
        local p = bbStepProgress(boss.stateTimer, boss.stateDuration)
        scaleX, scaleY = bbLerp(2.1, 2.35, p), bbLerp(1.9, 1.65, p) -- wide and low
      elseif state == 'air' then
        local p = bbStepProgress(boss.stateTimer, boss.stateDuration)
        lift = math.sin(p * math.pi) * 26
        if p < 0.7 then scaleX, scaleY = 1.8, 2.3 else scaleX, scaleY = 2, 2.15 end -- stretched
      elseif state == 'land' then
        local p = bbStepProgress(boss.stateTimer, boss.stateDuration)
        scaleX, scaleY = bbLerp(2.4, 2, p), bbLerp(1.6, 2, p)
      end
      local feetX = math.floor(boss.x - camX)
      local feetY = math.floor(boss.y + 72 - camY)
      local sinkOffset = 0
      local lineY
      if state == 'sink' then
        sinkOffset = math.floor((boss.sinkFrac or 0) * 290)
        lineY = math.floor(boss.holeY - camY)
      end

      -- shadow
      if not lineY then
        love.graphics.setColor(0, 0, 0, 0.3 * alpha * (1 - math.min(0.5, lift / 60)))
        love.graphics.ellipse('fill', feetX, feetY - 6, 70 - lift * 0.5, 16)
      end

      love.graphics.setColor(1, 1, 1, alpha)
      local previousShader, flashing = beginEntityRedFlash(boss)
      local bodyY = feetY - math.floor(lift) + sinkOffset
      bbDraw(self, draw, quads.body[1], feetX, bodyY, scaleX, scaleY, 48, BB_BODY_FEET, lineY)

      local headFrame = (state == 'windup' and 2) or (state == 'spit' and 3)
        or (state == 'recoil' and 4) or 1
      local neckX = feetX + (BB_NECK_X - 48) * scaleX
      local neckY = bodyY + (BB_NECK_Y - BB_BODY_FEET) * scaleY
      local bob = math.floor(-breath * 3 + 0.5) -- head heaves with the shoulders
      bbDraw(self, draw, quads.head[headFrame], math.floor(neckX), math.floor(neckY) + bob,
        2 * (1 + 0.03 * breath), 2 * (1 - 0.03 * breath), 32, 48, lineY)
      endEntityRedFlash(previousShader, flashing)
    elseif boss.phase == 2 then
      -- The skull alone: rolls with its ground travel, snaps upright to spit bones.
      local stepIndex = math.floor((boss.animationTime or 0) * BB_STEP_FPS + 1e-6)
      if boss.visStep ~= stepIndex then
        boss.visStep, boss.visAngle = stepIndex, boss.rollAngle or 0
      end
      local angle = (state == 'upright' or state == 'pop') and 0 or (boss.visAngle or 0)
      local lift = boss.popHeight or 0
      local x, y = math.floor(boss.x - camX), math.floor(boss.y - camY)
      love.graphics.setColor(0, 0, 0, 0.32 * alpha * (1 - math.min(0.6, lift / 90)))
      love.graphics.ellipse('fill', x, y + 38, 46 - lift * 0.3, 12) -- contact shadow
      love.graphics.setColor(1, 1, 1, alpha)
      local previousShader, flashing = beginEntityRedFlash(boss)
      local quad = (state == 'upright') and quads.skull[2] or quads.skull[1]
      -- Bone spit: subtle damped squash and stretch around the skull's centre (15 fps).
      local bounce = boss:getSpitBounce()
      local bounceLift = -math.floor(4 * bounce + 0.5)
      draw(self.bigBonedImage, quad, x, y - math.floor(lift) + bounceLift, angle,
        2 * (1 - 0.14 * bounce), 2 * (1 + 0.20 * bounce), 32, 32)
      endEntityRedFlash(previousShader, flashing)
    end
  end

  -- Projectiles: sweat shots (sweat_attack_enemy.png, 2x) and spinning bones (stepped).
  local shotImage = self.geometricProjectileImage
  love.graphics.setColor(1, 1, 1, 1)
  for _, shot in ipairs(boss.projectiles or {}) do
    local px, py = math.floor(shot.x - camX), math.floor(shot.y - camY)
    if shot.kind == 'bone' then
      local angle = bbStepTime(shot.age or 0) * 9 + (shot.spinSeed or 0)
      draw(self.bigBonedImage, quads.bone, px, py, angle, 2, 2, 16, 32)
    elseif shotImage then
      draw(shotImage, px, py, 0, 2, 2, shotImage:getWidth() / 2, shotImage:getHeight() / 2)
    else
      love.graphics.circle('fill', px, py, shot.radius or 10)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Peeler (Kitchen boss). Drawn with PixelGrid.raw.draw at integer 2x, nearest filtering,
-- with every animation value stepped at PEELER_STEP_FPS (TBOI style, a little smoother
-- than the doors' 15 fps). Sheet: top row = four 48x64 frames (1 curved idle, 2 squished,
-- 3 vertical, 4 floor shadow), bottom row = six 32x32 core frames (Smiling, Droopy,
-- Angry, two dash frames each).
local PEELER_STEP_FPS = 22
local PEELER_PARTICLE_COLORS = {
  yellow = { 1, 0.86, 0.25 },
  bruise = { 0.45, 0.28, 0.12 },
}

local function peelerStep(time)
  return math.floor(time * PEELER_STEP_FPS)
end

local function drawPeelerShadow(self, draw, x, y, scale, alpha)
  love.graphics.setColor(1, 1, 1, alpha)
  draw(self.peelerImage, self.peelerQuads[4], x, y, 0, scale, scale, 24, 56)
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawPeelerCore(core, camera, draw)
  -- Rolls toward Matthew: frame 1-6 from the bottom row (full / half-bitten), rotated around
  -- its centre in 16 stepped angles.
  local quad = self.peelerCoreQuads[require('peeler').coreFrame(core)]
  local steps = 16
  local angle = math.floor((core.rollAngle or 0) / (math.pi * 2) * steps + 0.5) % steps
  local x, y = math.floor(core.x - camera.x), math.floor(core.y - camera.y)
  love.graphics.setColor(0, 0, 0, 0.3)
  love.graphics.ellipse('fill', x, y + 20, 22, 6)
  love.graphics.setColor(1, 1, 1, 1)
  local previousShader, flashing = beginEntityRedFlash({ hitFlashTimer = core.flash })
  draw(self.peelerImage, quad, x, y, angle / steps * math.pi * 2, 2, 2, 16, 16)
  endEntityRedFlash(previousShader, flashing)
end

function Renderer:drawPeeler(boss, camera)
  if not boss or not self.peelerImage then
    return
  end
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  local state, step = boss.state, peelerStep(boss.animationTime or 0)

  -- Peel / bruise particles.
  for _, particle in ipairs(boss.particles or {}) do
    local color = PEELER_PARTICLE_COLORS[particle.color] or PEELER_PARTICLE_COLORS.yellow
    love.graphics.setColor(color[1], color[2], color[3], math.max(0, particle.life / particle.maxLife))
    love.graphics.rectangle('fill', math.floor(particle.x - camera.x),
      math.floor(particle.y - camera.y), particle.size, particle.size)
  end
  love.graphics.setColor(1, 1, 1, 1)

  if boss.alive and boss.phase == 1 then
    -- Floor shadow (Frame 4): chases Matthew, grows in steps, then blinks while locked.
    if state == 'track' or state == 'lock' or state == 'slam' then
      local sx, sy = math.floor(boss.shadowX - camera.x), math.floor(boss.shadowY - camera.y)
      local grow = boss.shadowGrow or 0
      local scale = 2 -- same pixel size as the body
      local alpha = 0.35 + 0.5 * math.floor(grow * 5) / 5
      if state == 'lock' and step % 2 == 0 then
        alpha = 1
      elseif state == 'lock' then
        alpha = 0.6
      end
      drawPeelerShadow(self, draw, sx, sy, scale, alpha)
    end

    -- Banana body.
    local visible = state ~= 'track' and state ~= 'lock' and (boss.x or 0) > -200
    if visible then
      local frame, scaleX, scaleY, lift = 1, 2, 2, 0
      if state == 'slam' then
        frame = 3
        lift = boss.fallOffset or 0
      elseif state == 'leap' then
        frame, scaleY = 3, 2
      elseif state == 'squish' then
        frame = 2
        -- landing squash: a few stepped frames of extra flattening
        if (boss.slamImpact or 0) > 0 then
          scaleX = 2
        end
      elseif state == 'curl' or state == 'intro' then
        frame = 1
        if boss.facingLeft then scaleX = -2 end
      end
      local x, y = math.floor(boss.x - camera.x), math.floor(boss.y - camera.y)
      local feetY = y + 52
      if state ~= 'leap' and state ~= 'slam' then
        drawPeelerShadow(self, draw, x, feetY - 4, 2, 0.5)
      end
      -- idle bob in whole pixels, stepped
      local bob = (state == 'curl' or state == 'intro') and (step % 6 < 3 and 0 or 2) or 0
      love.graphics.setColor(1, 1, 1, 1)
      local previousShader, flashing = beginEntityRedFlash(boss)
      draw(self.peelerImage, self.peelerQuads[frame], x, feetY - lift - bob, 0,
        scaleX, scaleY, 24, 60)
      endEntityRedFlash(previousShader, flashing)
    end
  end

  -- The three peeled cores.
  for _, core in ipairs(boss.cores or {}) do
    if core.alive then
      self:drawPeelerCore(core, camera, draw)
    end
  end

  -- Sweat shots: sweat_attack_enemy.png at an integer scale, nearest filtering.
  local shotImage = self.geometricProjectileImage
  for _, projectile in ipairs(boss.projectiles or {}) do
    local px, py = math.floor(projectile.x - camera.x), math.floor(projectile.y - camera.y)
    love.graphics.setColor(1, 1, 1, 1)
    if shotImage then
      draw(shotImage, px, py, 0, 2, 2, shotImage:getWidth() / 2, shotImage:getHeight() / 2)
    else
      love.graphics.circle('fill', px, py, projectile.radius or 10)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Mini Banana (Kitchen enemy): rolls toward Matthew. The sprite (32x32, frame 1-6 from
-- enemy:getFrame(), bitten at half HP) spins around its centre in stepped angles.
function Renderer:drawMiniBanana(enemy, camera)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  local x, y = math.floor(enemy.x - camera.x), math.floor(enemy.y - camera.y)
  love.graphics.setColor(0, 0, 0, 0.3)
  love.graphics.ellipse('fill', x, y + 20, 22, 6)
  love.graphics.setColor(1, 1, 1, 1)
  local previousShader, flashing = beginEntityRedFlash(enemy)
  draw(self.miniBananaImage, self.miniBananaQuads[enemy:getFrame()], x, y,
    enemy:getRotation(), 2, 2, 16, 16)
  endEntityRedFlash(previousShader, flashing)
end

local function drawGeometricProjectiles(self, boss, camera, shakeX, shakeY)
  for _, projectile in ipairs(boss.projectiles or {}) do
    local x = math.floor(projectile.x - camera.x + shakeX)
    local y = math.floor(projectile.y - camera.y + shakeY)
    if self.geometricProjectileImage then
      local image = self.geometricProjectileImage
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.draw(
        image,
        x,
        y,
        math.atan2(projectile.vy, projectile.vx),
        1,
        1,
        image:getWidth() / 2,
        image:getHeight() / 2
      )
    else
      love.graphics.setColor(0.76, 0.18, 0.9, 1)
      love.graphics.circle('fill', x, y, projectile.radius or 9)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawGeometric(boss, camera)
  if not boss or not boss.alive then
    return
  end

  local shakeX, shakeY = getBossDrawOffset(boss)
  local frame = geometricFrameIndices[boss:getFrame()]
  if boss.phase == 'final' then
    local scaleX = boss.finalVx < 0 and -4 or 4
    love.graphics.setColor(1, 1, 1, 1)
    local previousShader, flashing = beginEntityRedFlash(boss)
    love.graphics.draw(
      self.geometricImage,
      self.geometricQuads[frame],
      math.floor(boss.x - camera.x + shakeX),
      math.floor(boss.y - camera.y + shakeY),
      0,
      scaleX,
      4,
      32,
      32
    )
    endEntityRedFlash(previousShader, flashing)
    drawGeometricProjectiles(self, boss, camera, shakeX, shakeY)
    love.graphics.setColor(1, 1, 1, 1)
    return
  end

  if boss.bodyAlive then
    local scaleX = boss.facing == 'left' and -3.5 or 3.5
    if boss.phase == 'body_recovery'
        and math.floor(boss.bodyInvulnerabilityTimer * 12) % 2 == 0 then
      love.graphics.setColor(0.45, 0.8, 1, 0.72)
    else
      love.graphics.setColor(1, 1, 1, 1)
    end
    local previousShader, flashing = beginEntityRedFlash(boss)
    love.graphics.draw(
      self.geometricImage,
      self.geometricQuads[frame],
      math.floor(boss.x - camera.x + shakeX),
      math.floor(boss.y - camera.y + shakeY),
      0,
      scaleX,
      3.5,
      32,
      32
    )
    endEntityRedFlash(previousShader, flashing)
  end

  if boss.attackWindup > 0 and not boss.shieldActive and boss.phase ~= 'body_recovery' then
    local targetX = boss.attackTargetX - camera.x + shakeX
    local targetY = boss.attackTargetY - camera.y + shakeY
    local pulse = 0.65 + math.sin(boss.animationTime * 28) * 0.25
    love.graphics.setColor(1, 0.2, 0.82, pulse)
    love.graphics.setLineWidth(3)
    love.graphics.line(
      math.floor(boss.x - camera.x + shakeX),
      math.floor(boss.y - camera.y + shakeY),
      math.floor(targetX),
      math.floor(targetY)
    )
    love.graphics.circle('fill', math.floor(targetX), math.floor(targetY), 7)
    love.graphics.setLineWidth(1)
  end

  if boss.shieldActive then
    local pulse = 0.88 + math.sin(boss.animationTime * 8) * 0.08
    love.graphics.setColor(0.32, 0.82, 1, 0.78)
    love.graphics.setLineWidth(5)
    love.graphics.circle(
      'line',
      math.floor(boss.x - camera.x),
      math.floor(boss.y - camera.y),
      boss.radius * pulse + 13
    )
    love.graphics.setLineWidth(1)
  end

  for _, head in ipairs(boss.heads) do
    if head.alive then
      local blinking = boss.animationTime % 3 < 0.12
      local headFrame = head.facing == 'left' and (blinking and 3 or 2)
        or (blinking and 1 or 0)
      love.graphics.setColor(1, 0.72, 0.24, 1)
      local previousShader, flashing = beginEntityRedFlash(head)
      love.graphics.draw(
        self.geometricImage,
        self.geometricQuads[headFrame],
        math.floor(head.x - camera.x + shakeX),
        math.floor(head.y - camera.y + shakeY),
        0,
        head.facing == 'left' and -2 or 2,
        2,
        32,
        32
      )
      endEntityRedFlash(previousShader, flashing)
    end
  end

  for _, shatter in ipairs(boss.headShatters) do
    local progress = 1 - shatter.timer / 0.45
    local alpha = math.max(0, 1 - progress)
    local radius = 12 + progress * 42
    love.graphics.setColor(0.7, 0.94, 1, alpha)
    love.graphics.setLineWidth(3)
    love.graphics.circle(
      'line',
      math.floor(shatter.x - camera.x + shakeX),
      math.floor(shatter.y - camera.y + shakeY),
      radius
    )
    for shard = 1, 4 do
      local angle = shard * math.pi / 2 + progress * 2
      local x = shatter.x - camera.x + shakeX + math.cos(angle) * radius
      local y = shatter.y - camera.y + shakeY + math.sin(angle) * radius
      love.graphics.line(
        x,
        y,
        x + math.cos(angle) * 15,
        y + math.sin(angle) * 15
      )
    end
    love.graphics.setLineWidth(1)
  end

  drawGeometricProjectiles(self, boss, camera, shakeX, shakeY)

  love.graphics.setColor(1, 1, 1, 1)
end

-- Boss intro splash, laid out like Isaac's "versus" screen:
--   top row     player name | VS | boss name
--   bottom row  player portrait on a small ground shadow | boss portrait on a larger one
-- Timeline (seconds, `duration` total, 4.0 from main.lua):
--   0 - 0.7          each side slides in from its own screen edge (player left, boss right)
--   0.7 - D-0.6      hold
--   D-0.6 - D        the view zooms in on the boss side; the last 0.3 s also fades to black
-- Sprites keep whole-number scales; the zoom is a transform on the whole scene.
local INTRO_SLIDE_TIME, INTRO_ZOOM_TIME, INTRO_FADE_TIME = 0.7, 0.7, 0.3
local INTRO_ZOOM_MAX = 1.5
-- Ground lines as a fraction of screen height: the boss stands higher than the player.
local INTRO_BOSS_GROUND, INTRO_PLAYER_GROUND = 0.74, 0.88
local INTRO_NAME_SCALE = 2
local INTRO_PLAYER_HEIGHT, INTRO_BOSS_HEIGHT = 192, 256 -- target on-screen portrait heights

local function easeOutCubic(t)
  local u = 1 - t
  return 1 - u * u * u
end

local function clamp01(value)
  return math.max(0, math.min(1, value))
end

-- Whole-number scale that brings an image closest to the target height.
local function introScale(image, quad, targetHeight)
  local height = quad and select(4, quad:getViewport()) or image:getHeight()
  local scale = targetHeight / height
  if scale >= 1 then
    return math.max(1, math.floor(scale + 0.5))
  end
  return 1 / math.ceil(1 / scale) -- PixelGrid's rule for scales below 1
end

function Renderer:getBossIntroVignette(width, height)
  local cache = self.bossIntroVignette
  if cache and cache.width == width and cache.height == height then
    return cache.mesh
  end
  -- Triangle fan: transparent centre, dark rim.
  local centerX, centerY = width / 2, height / 2
  local vertices = { { centerX, centerY, 0, 0, 0.0, 0.0, 0.0, 0.0 } }
  local segments = 48
  for step = 0, segments do
    local angle = step / segments * math.pi * 2
    local x = centerX + math.cos(angle) * width * 0.78
    local y = centerY + math.sin(angle) * height * 0.95
    vertices[#vertices + 1] = { x, y, 0, 0, 0, 0, 0, 1 }
  end
  local mesh = love.graphics.newMesh(vertices, 'fan', 'static')
  self.bossIntroVignette = { width = width, height = height, mesh = mesh }
  return mesh
end

-- elapsed / duration are in seconds. character is the selected character (nil = Matthew).
function Renderer:drawBossIntro(bossType, elapsed, bossVariant, duration, character)
  local width = love.graphics.getWidth()
  local height = love.graphics.getHeight()
  duration = duration or 4
  elapsed = math.max(0, math.min(duration, elapsed or duration))
  local slide = easeOutCubic(clamp01(elapsed / INTRO_SLIDE_TIME))
  local zoomProgress = clamp01((elapsed - (duration - INTRO_ZOOM_TIME)) / INTRO_ZOOM_TIME)
  local zoom = 1 + (INTRO_ZOOM_MAX - 1) * zoomProgress * zoomProgress * (3 - 2 * zoomProgress)
  local fade = clamp01((elapsed - (duration - INTRO_FADE_TIME)) / INTRO_FADE_TIME)
  local vsAlpha = clamp01(elapsed / (INTRO_SLIDE_TIME * 0.6))

  -- Resolve the boss art. Name images exist for every boss except Big Boned.
  local portrait, portraitQuad, nameImage, nameText, subtitle
  if bossType == 'dummy' then
    portrait, portraitQuad = require('attic_enemies').dummyPortrait()
    nameText = 'DUMMY'
  elseif bossType == 'geometric' then
    portrait, nameImage, nameText = self.geometricPortrait, self.geometricNameImage, 'THE GEOMETRIC'
  elseif bossType == 'big_boned' then
    portrait, portraitQuad, nameText = self.bigBonedImage, self.bigBonedQuads.head[1], 'BIG BONED'
  elseif bossType == 'sogface' then
    portrait, nameImage, nameText = require('sogface').getPortrait(bossVariant), self.sogfaceNameImage, 'SOGFACE'
    subtitle = bossVariant == 'sewer' and 'SEWER CHAMPION' or nil
  elseif bossType == 'stuffing' then
    portrait, nameImage, nameText = self.stuffingPortrait, self.stuffingNameImage, 'THE STUFFING'
  elseif bossType == 'peeler' then
    portrait, portraitQuad, nameText = self.peelerImage, self.peelerQuads[1], 'PEELER'
  elseif bossType == 'lilsnake' then
    portrait = self.viperPortrait
    portraitQuad = portrait == Viper.image and self.viperPortraitQuad or nil
    nameImage, nameText = self.viperNameImage, 'VIPER'
  elseif bossType == 'clump' or bossType == 'crawler' then
    portrait, portraitQuad = self.clumpImage, self.clumpQuads[1]
    nameImage, nameText = self.clumpNameImage, 'CLUMP'
  else
    portrait, portraitQuad, nameImage, nameText =
      self.clumpImage, self.clumpQuads[1], self.clumpNameImage, 'CLUMP'
  end

  -- Resolve the player side: Matthew uses the intro icon and name banner; anyone else
  -- (Stella) uses the Character Select portrait and her own banner, or her name as text.
  local playerImage, playerScale = self.playerIconImage, nil
  local playerNameImage, playerNameText = self.playerNameImage, nil
  if character and character.name ~= 'Matthew' then
    playerImage = character.image or self.playerIconImage
    playerNameImage = self.stellaNameImage
    playerNameText = string.upper(character.name or '')
    if not playerNameImage and playerNameText == '' then
      playerNameImage = self.playerNameImage
    end
  end
  playerScale = introScale(playerImage, nil, INTRO_PLAYER_HEIGHT)
  local bossScale = portrait and introScale(portrait, portraitQuad, INTRO_BOSS_HEIGHT) or 1

  local playerCenterX, bossCenterX = width * 0.22, width * 0.78
  local nameTop = math.floor(height * 0.08)
  local bossGroundY = math.floor(height * INTRO_BOSS_GROUND)
  local playerGroundY = math.floor(height * INTRO_PLAYER_GROUND)
  local textScale = 3
  local function textWidth(text)
    return self.bigFont:getWidth(text) * textScale
  end

  -- How far each side must travel to start fully off its own screen edge.
  local function portraitWidth(image, quad, scale)
    if not image then return 0 end
    if quad then return select(3, quad:getViewport()) * scale end
    return image:getWidth() * scale
  end
  local playerHalf = math.max(112, portraitWidth(playerImage, nil, playerScale) / 2,
    (playerNameImage and playerNameImage:getWidth() * INTRO_NAME_SCALE or textWidth(playerNameText or '')) / 2)
  local bossArtHalf = portraitWidth(portrait, portraitQuad, bossScale) / 2
  local bossHalf = math.max(200, bossArtHalf,
    (nameImage and nameImage:getWidth() * INTRO_NAME_SCALE or textWidth(nameText)) / 2)
  local playerX = playerCenterX - (playerCenterX + playerHalf) * (1 - slide)
  local bossX = bossCenterX + (width - bossCenterX + bossHalf) * (1 - slide)

  -- The zoom pushes in on the boss's side of the screen.
  love.graphics.push()
  if zoom > 1 then
    local focusX, focusY = bossCenterX, bossGroundY - INTRO_BOSS_HEIGHT * 0.45
    rawTranslate(focusX, focusY)
    rawScale(zoom, zoom)
    rawTranslate(-focusX, -focusY)
  end

  -- Backdrop: dark warm floor with a heavy vignette.
  love.graphics.setColor(0.17, 0.09, 0.09, 1)
  love.graphics.rectangle('fill', 0, 0, width, height)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(self:getBossIntroVignette(width, height), 0, 0)

  -- Ground shadows: flat two-tone ellipses (small for the player, larger for the boss).
  local function shadow(centerX, groundY, radiusX, radiusY)
    love.graphics.setColor(0, 0, 0, 0.28)
    love.graphics.ellipse('fill', math.floor(centerX), groundY, radiusX, radiusY, 64)
    love.graphics.setColor(0, 0, 0, 0.32)
    love.graphics.ellipse('fill', math.floor(centerX), groundY, radiusX * 0.72, radiusY * 0.72, 64)
  end
  shadow(playerX, playerGroundY, 112, 26)
  shadow(bossX, bossGroundY, 200, 44)

  -- Draws an image (or quad) centered on centerX with its bottom edge at bottomY.
  local function drawPortrait(image, quad, centerX, bottomY, scale)
    local w, h
    if quad then
      local _, _, qw, qh = quad:getViewport()
      w, h = qw, qh
    else
      w, h = image:getWidth(), image:getHeight()
    end
    local x = math.floor(centerX - w * scale / 2)
    local y = math.floor(bottomY - h * scale)
    love.graphics.setColor(1, 1, 1, 1)
    if quad then
      love.graphics.draw(image, quad, x, y, 0, scale, scale)
    else
      love.graphics.draw(image, x, y, 0, scale, scale)
    end
  end

  -- Portraits, standing slightly above the shadow centre.
  drawPortrait(playerImage, nil, playerX, playerGroundY + 14, playerScale)
  if portrait then
    drawPortrait(portrait, portraitQuad, bossX, bossGroundY + 20, bossScale)
  end

  -- Top row: player name | VS | boss name. Names ride in with their own side.
  local function drawBanner(image, centerX, top, scale, alpha)
    love.graphics.setColor(1, 1, 1, alpha or 1)
    love.graphics.draw(image, math.floor(centerX - image:getWidth() * scale / 2), math.floor(top), 0, scale, scale)
  end
  local function drawNameText(text, centerX, color)
    local font = self.bigFont
    local textX = math.floor(centerX - textWidth(text) / 2)
    local textY = math.floor(nameTop + (64 * INTRO_NAME_SCALE - font:getHeight() * textScale) / 2)
    love.graphics.setFont(font)
    love.graphics.setColor(0, 0, 0, 0.7)
    love.graphics.print(text, textX + textScale, textY + textScale, 0, textScale, textScale)
    love.graphics.setColor(color[1], color[2], color[3], 1)
    love.graphics.print(text, textX, textY, 0, textScale, textScale)
  end
  if playerNameImage then
    drawBanner(playerNameImage, playerX, nameTop, INTRO_NAME_SCALE)
  else
    drawNameText(playerNameText, playerX, { 0.95, 0.78, 0.6 })
  end
  drawBanner(self.vsImage, width / 2, nameTop - 40 * (1 - slide), INTRO_NAME_SCALE, vsAlpha)
  if nameImage then
    drawBanner(nameImage, bossX, nameTop, INTRO_NAME_SCALE)
  else
    -- No name banner exists for this boss yet: same slot, same colours as the art.
    drawNameText(nameText, bossX, { 0.52, 0.58, 0.28 })
  end
  if subtitle then
    love.graphics.setFont(self.smallFont)
    love.graphics.setColor(0.62, 0.7, 0.5, 1)
    love.graphics.printf(subtitle, math.floor(bossX - 160), nameTop + 64 * INTRO_NAME_SCALE + 4, 320, 'center')
  end
  love.graphics.pop()

  -- Fade out into the fight (outside the zoom, so it always covers the whole screen).
  if fade > 0 then
    love.graphics.setColor(0, 0, 0, fade)
    love.graphics.rectangle('fill', 0, 0, width, height)
  end
  love.graphics.setLineWidth(1)
  love.graphics.setColor(1, 1, 1, 1)
end

-- ---------------------------------------------------------------------------
-- Angled wall frame (Isaac-style 2.5D perspective)
--
-- The frame is four trapezoids joined by 45 degree mitres, like a picture
-- frame: the OUTER edge is the canvas border, the INNER edge is the floor. A
-- point on a band is addressed by (u, v): u runs along the wall (0..1), v runs
-- from the outer edge (0) to the floor edge (1). Because the outer edge is
-- longer than the inner edge, joints at constant u lean toward the room centre
-- and lines at constant v get shorter toward the floor, which is what gives the
-- walls their slanted, thick look.
--
-- The outer WALL_CAP_DEPTH of each band is the cut-away top of the wall: a very
-- dark charcoal rim (theme.cap). The rest is the wall face, darker than the
-- floor so it frames the arena without competing with it, and textured by
-- theme.material (rooms.lua, Rooms.getWallTheme):
--   'stone'   subtle masonry courses and joints (basement / cellar style floors)
--   'panel'   wood wainscot: vertical panel seams and a rail (Living Room)
--   'plank'   horizontal wooden boards with staggered butt joints (Attic)
--   'plaster' smooth painted wall over a baseboard (Kitchen, Bedroom)
--   'smooth'  plain surface, no lines (The Sky, organic floors)
-- ---------------------------------------------------------------------------
local WALL_SIDES = { 'up', 'left', 'right', 'down' }
local WALL_LIGHT = { up = 1.0, left = 0.86, right = 0.8, down = 0.68 } -- face lighting per wall
local WALL_CAP_DEPTH = 0.2 -- outer share of each band that is the dark cut-away rim
local WALL_ROWS = 3
local WALL_COLUMNS = { up = 24, down = 24, left = 12, right = 12 }
local WALL_PANELS = { up = 10, down = 10, left = 5, right = 5 }
local quadBuffer = {}

-- Outer edge (start, end) then floor edge (start, end) of one wall band.
local function bandGeometry(frame, side)
  local ox, oy, ow, oh = frame.outerX, frame.outerY, frame.outerWidth, frame.outerHeight
  local ix, iy, iw, ih = frame.innerX, frame.innerY, frame.innerWidth, frame.innerHeight
  if side == 'up' then
    return { ox, oy, ox + ow, oy, ix, iy, ix + iw, iy }
  elseif side == 'down' then
    return { ox, oy + oh, ox + ow, oy + oh, ix, iy + ih, ix + iw, iy + ih }
  elseif side == 'left' then
    return { ox, oy, ox, oy + oh, ix, iy, ix, iy + ih }
  end
  return { ox + ow, oy, ox + ow, oy + oh, ix + iw, iy, ix + iw, iy + ih }
end

local function bandPoint(geometry, u, v)
  local outerX = geometry[1] + (geometry[3] - geometry[1]) * u
  local outerY = geometry[2] + (geometry[4] - geometry[2]) * u
  local innerX = geometry[5] + (geometry[7] - geometry[5]) * u
  local innerY = geometry[6] + (geometry[8] - geometry[6]) * u
  return outerX + (innerX - outerX) * v, outerY + (innerY - outerY) * v
end

-- Fills `quadBuffer` with the 4 corners of the (u0..u1, v0..v1) patch.
local function bandQuad(geometry, u0, u1, v0, v1)
  quadBuffer[1], quadBuffer[2] = bandPoint(geometry, u0, v0)
  quadBuffer[3], quadBuffer[4] = bandPoint(geometry, u1, v0)
  quadBuffer[5], quadBuffer[6] = bandPoint(geometry, u1, v1)
  quadBuffer[7], quadBuffer[8] = bandPoint(geometry, u0, v1)
  return quadBuffer
end

local function fillBand(geometry, u0, u1, v0, v1)
  love.graphics.polygon('fill', bandQuad(geometry, u0, u1, v0, v1))
end

-- Line along the wall (constant v) or across it (constant u).
local function bandLineAlong(geometry, v, u0, u1)
  local x0, y0 = bandPoint(geometry, u0 or 0, v)
  local x1, y1 = bandPoint(geometry, u1 or 1, v)
  love.graphics.line(x0, y0, x1, y1)
end

local function bandLineAcross(geometry, u, v0, v1)
  local x0, y0 = bandPoint(geometry, u, v0)
  local x1, y1 = bandPoint(geometry, u, v1)
  love.graphics.line(x0, y0, x1, y1)
end

local function setShaded(color, factor, alpha)
  love.graphics.setColor(
    math.min(1, color[1] * factor), math.min(1, color[2] * factor), math.min(1, color[3] * factor), alpha or 1
  )
end

-- Deterministic 0..1 noise so each block / board keeps its own shade every frame.
local function brickNoise(a, b, c)
  local value = math.sin(a * 12.9898 + b * 78.233 + c * 37.719) * 43758.5453
  return value - math.floor(value)
end

-- Wall face between the cap and the floor, in `rows` horizontal steps that get a
-- touch lighter toward the floor, like light falling down the face.
local function fillWallFace(theme, geometry, light)
  local steps = 4
  for step = 0, steps - 1 do
    local v0 = WALL_CAP_DEPTH + (1 - WALL_CAP_DEPTH) * step / steps
    local v1 = WALL_CAP_DEPTH + (1 - WALL_CAP_DEPTH) * (step + 1) / steps
    setShaded(theme.face, light * (0.9 + 0.1 * step / (steps - 1)))
    fillBand(geometry, 0, 1, v0, v1)
  end
end

local function faceV(fraction) -- 0 = top of the face (under the cap), 1 = the floor
  return WALL_CAP_DEPTH + (1 - WALL_CAP_DEPTH) * fraction
end

-- Subtle masonry: faint per-block shading plus thin mortar joints in running bond.
local function drawStoneFace(theme, geometry, side, sideIndex, light)
  local columns = WALL_COLUMNS[side]
  for row = 0, WALL_ROWS - 1 do
    local v0, v1 = faceV(row / WALL_ROWS), faceV((row + 1) / WALL_ROWS)
    local offset = row % 2 == 1 and 0.5 or 0
    for column = 0, columns do
      local from = math.max(0, (column - offset) / columns)
      local to = math.min(1, (column - offset + 1) / columns)
      if to > from then
        local shade = 0.94 + 0.12 * brickNoise(sideIndex, row, column)
        setShaded(theme.face, light * shade, 0.55)
        fillBand(geometry, from, to, v0, v1)
      end
    end
  end
  love.graphics.setLineWidth(1)
  setShaded(theme.mortar, light, 0.55)
  for row = 1, WALL_ROWS - 1 do
    bandLineAlong(geometry, faceV(row / WALL_ROWS))
  end
  for row = 0, WALL_ROWS - 1 do
    local v0, v1 = faceV(row / WALL_ROWS), faceV((row + 1) / WALL_ROWS)
    local offset = row % 2 == 1 and 0.5 or 0
    for column = 1, columns do
      local u = (column - offset) / columns
      if u > 0 and u < 1 then
        bandLineAcross(geometry, u, v0, v1)
      end
    end
  end
end

-- Wood wainscot: tall panels with recessed seams, a rail across the middle.
local function drawPanelFace(theme, geometry, side, light)
  local panels = WALL_PANELS[side]
  local railV = faceV(0.42)
  love.graphics.setLineWidth(1)
  -- Upper wall a shade darker than the wainscot below the rail.
  setShaded(theme.mortar, 1, 0.22)
  fillBand(geometry, 0, 1, WALL_CAP_DEPTH, railV)
  setShaded(theme.mortar, light, 0.6)
  for panel = 1, panels - 1 do
    bandLineAcross(geometry, panel / panels, railV, 1)
  end
  love.graphics.setLineWidth(2)
  setShaded(theme.face, light * 1.25, 0.7)
  bandLineAlong(geometry, railV)
  setShaded(theme.mortar, light, 0.7)
  bandLineAlong(geometry, railV + 0.03)
end

-- Horizontal boards with staggered butt joints and a little grain variation.
local function drawPlankFace(theme, geometry, side, sideIndex, light)
  local boards = 4
  local columns = WALL_PANELS[side]
  for board = 0, boards - 1 do
    local v0, v1 = faceV(board / boards), faceV((board + 1) / boards)
    local shade = 0.93 + 0.12 * brickNoise(sideIndex, board, 7)
    setShaded(theme.face, light * shade, 0.6)
    fillBand(geometry, 0, 1, v0, v1)
  end
  love.graphics.setLineWidth(1)
  setShaded(theme.mortar, light, 0.65)
  for board = 1, boards - 1 do
    bandLineAlong(geometry, faceV(board / boards))
  end
  for board = 0, boards - 1 do
    local v0, v1 = faceV(board / boards), faceV((board + 1) / boards)
    local stagger = brickNoise(sideIndex, board, 3) * 0.6
    for column = 1, columns do
      local u = (column - stagger) / columns
      if u > 0 and u < 1 then
        bandLineAcross(geometry, u, v0, v1)
      end
    end
  end
end

-- Smooth painted wall over a darker baseboard.
local function drawPlasterFace(theme, geometry, light)
  local baseV = faceV(0.8)
  setShaded(theme.mortar, light * 1.15)
  fillBand(geometry, 0, 1, baseV, 1)
  love.graphics.setLineWidth(1)
  setShaded(theme.face, light * 1.3, 0.55)
  bandLineAlong(geometry, baseV)
end

local function drawWallBand(theme, geometry, side, sideIndex)
  local light = WALL_LIGHT[side]
  local material = theme.material or 'stone'

  -- Wall face, then its material on top.
  fillWallFace(theme, geometry, light)
  if material == 'stone' then
    drawStoneFace(theme, geometry, side, sideIndex, light)
  elseif material == 'panel' then
    drawPanelFace(theme, geometry, side, light)
  elseif material == 'plank' then
    drawPlankFace(theme, geometry, side, sideIndex, light)
  elseif material == 'plaster' then
    drawPlasterFace(theme, geometry, light)
  end -- 'smooth': the plain face is the look

  -- Dark charcoal cut-away rim along the outer edge (no per-wall lighting: it reads
  -- as the black ceiling cut of an Isaac room), with a faint lit lip where it meets
  -- the face.
  love.graphics.setColor(theme.cap[1], theme.cap[2], theme.cap[3], 1)
  fillBand(geometry, 0, 1, 0, WALL_CAP_DEPTH)
  love.graphics.setLineWidth(1)
  setShaded(theme.face, light * 1.35, 0.45)
  bandLineAlong(geometry, WALL_CAP_DEPTH)

  -- Thin shadowed seam where the wall meets the floor.
  love.graphics.setLineWidth(2)
  setShaded(theme.mortar, 0.7, 0.85)
  bandLineAlong(geometry, 1)
end

-- A doorway cut through the band: stone jamb, dark passage, then the door
-- (solid when locked, an open threshold strip when unlocked).
-- Picks the sheet for a door: the floor's own sheet for ordinary doors on the Roof /
-- Sky, otherwise the sheet for the door's kind, falling back to the basement door.
local function resolveDoorSheet(self, door, frame)
  local kindSheet = DOOR_SHEET_FOR_KIND[door.kind or 'normal']
  local floorSheet = kindSheet == 'normal' and DOOR_SHEET_FOR_FLOOR[frame.floorType] or nil
  return (floorSheet and self.doorSheets[floorSheet])
    or self.doorSheets[kindSheet]
    or (door.kind == 'deal' and self.doorSheets.boss) -- until the cultist art is in place
    or self.doorSheets.normal
end

-- Where a door's threshold sits: the middle of its wall, on the floor edge. The
-- modular art is anchored here, so the doorway stays put whatever the sprite height.
local function doorThreshold(door, frame)
  local middleX = frame.innerX + frame.innerWidth / 2
  local middleY = frame.innerY + frame.innerHeight / 2
  if door.side == 'up' then
    return middleX, frame.innerY
  elseif door.side == 'down' then
    return middleX, frame.innerY + frame.innerHeight
  elseif door.side == 'left' then
    return frame.innerX, middleY
  end
  return frame.innerX + frame.innerWidth, middleY
end

-- Old 128 x 64 sheets (Roof / Sky): closed, three opening frames, open.
local function drawLegacyDoor(self, sheet, door, frame, state, locked, now)
  local quad = sheet.closed
  if not locked then
    local openFor = state.openedAt and (now - state.openedAt) or math.huge
    local index = math.floor(openFor / DOOR_FRAME_SECONDS) + 1
    quad = sheet.opening[index] or sheet.open
    if state.appearAt then -- all five frames: closed, three opening, open
      local step = math.floor((now - state.appearAt) / DOOR_APPEAR_FRAME_SECONDS) + 1
      local frames = { sheet.closed, sheet.opening[1], sheet.opening[2], sheet.opening[3] }
      quad = frames[step] or sheet.open
    end
  end
  state.openProgress = locked and 0 or 1

  local half = DOOR_FRAME_SIZE * DOOR_SCALE / 2
  local middleX = frame.innerX + frame.innerWidth / 2
  local middleY = frame.innerY + frame.innerHeight / 2
  local x, y
  if door.side == 'up' then
    x, y = middleX, frame.innerY - half
  elseif door.side == 'down' then
    x, y = middleX, frame.innerY + frame.innerHeight + half
  elseif door.side == 'left' then
    x, y = frame.innerX - half, middleY
  else
    x, y = frame.innerX + frame.innerWidth + half, middleY
  end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(
    sheet.image, quad, math.floor(x), math.floor(y), DOOR_ROTATION[door.side],
    DOOR_SCALE, DOOR_SCALE, DOOR_FRAME_SIZE / 2, DOOR_FRAME_SIZE / 2
  )
end

-- Draws one door from its sprite sheet in the 64 px wall ring. Closed doors show the
-- bolted sprite when `door.bolted` / `door.keyLocked` is set (a Shop or Item Room
-- that needs a Screwdriver) and the plain closed sprite for a combat lock. When a
-- door goes from locked to open its two half panels slide apart over the open
-- doorway, clipped to the opening, with the empty frame drawn on top. Returns false
-- when no sheet is loaded so the caller can fall back to the procedural door.
local function drawDoorSprite(self, door, frame)
  local sheet = resolveDoorSheet(self, door, frame)
  if not sheet then
    return false
  end

  local now = love.timer.getTime()
  local bolted = (door.bolted or door.keyLocked) and true or false
  local locked = (door.locked or bolted) and true or false
  local state = self.doorStates[door.side]
  if not state then
    state = { locked = locked, bolted = bolted }
    self.doorStates[door.side] = state
  end
  if locked then
    state.openedAt, state.slideBolted = nil, nil
  elseif state.locked then
    state.openedAt = now -- just unlocked: start the opening animation
    state.slideBolted = state.bolted
  end
  state.locked, state.bolted = locked, bolted

  if sheet.layout == 'legacy' then
    drawLegacyDoor(self, sheet, door, frame, state, locked, now)
    return true
  end

  -- 0 = shut, 1 = fully open; in between the halves are sliding apart.
  local slideStart = state.appearAt or state.openedAt
  local progress = 0
  if not locked then
    if slideStart then
      local step = math.floor(math.max(0, now - slideStart) * DOOR_STEP_FPS)
      progress = math.min(1, (step + 1) / DOOR_SLIDE_STEPS) -- first frame already moves
      if step >= DOOR_SLIDE_STEPS then progress = 1 end
    else
      progress = 1
    end
  end
  state.openProgress = progress

  local thresholdX, thresholdY = doorThreshold(door, frame)
  local image = sheet.image
  local scale = DOOR_SCALE
  -- Opening pop: the door stretches away from the floor, then springs back. The base
  -- stays planted on the threshold; the squash is in the door's own (rotated) frame,
  -- so it follows the wall it is on.
  local scaleX, scaleY = scale, scale
  local sinceOpen = slideStart and (now - slideStart) or math.huge
  if not locked and sinceOpen < DOOR_SQUASH_SECONDS then
    local key = DOOR_SQUASH_STEPS[math.floor(sinceOpen * DOOR_STEP_FPS) + 1]
    if key then
      scaleX, scaleY = scale * key[1], scale * key[2]
    end
  end
  -- Origin of a whole cell: bottom-centre of the art, the doorway threshold.
  local cellOriginX, cellOriginY = DOOR_CELL / 2, DOOR_THRESHOLD_ROW

  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw -- keeps -2 (mirror) exact
  love.graphics.push()
  love.graphics.translate(math.floor(thresholdX), math.floor(thresholdY))
  love.graphics.rotate(DOOR_ROTATION[door.side])
  love.graphics.setColor(1, 1, 1, 1)
  if locked then
    local quad = bolted and sheet.bolted or sheet.closed
    draw(image, quad, 0, 0, 0, scale, scale, cellOriginX, cellOriginY)
  elseif progress >= 1 then
    draw(image, sheet.open, 0, 0, 0, scaleX, scaleY, cellOriginX, cellOriginY)
  else
    local offset = math.floor(progress * DOOR_HALF_WIDTH + 0.5) -- whole source pixels, stepped
    local visible = DOOR_HALF_WIDTH - offset
    -- 1. the open doorway underneath
    draw(image, sheet.under, 0, 0, 0, scaleX, scaleY, cellOriginX, cellOriginY)
    -- 2. the two half panels part from the centre seam and recede behind the frame
    -- posts: their art never moves, only the inner edges are cropped away (the left
    -- half keeps its outer 16 - offset px, the right half is the same art mirrored).
    -- Nothing is ever drawn outside the 32 px opening.
    if visible > 0 then
      local halfX = (state.slideBolted and sheet.halfBoltedX or sheet.halfX) or sheet.halfX
      local halfY = DOOR_CELL
      local panelX = halfX + DOOR_OPENING_LEFT
      sheet.cropLeft:setViewport(panelX, halfY, visible, DOOR_CELL, image:getDimensions())
      draw(image, sheet.cropLeft, 0, 0, 0, scaleX, scaleY,
        cellOriginX - DOOR_OPENING_LEFT, cellOriginY)
      sheet.cropRight:setViewport(panelX, halfY, visible, DOOR_CELL, image:getDimensions())
      draw(image, sheet.cropRight, 0, 0, 0, -scaleX, scaleY,
        cellOriginX - DOOR_OPENING_LEFT, cellOriginY)
    end
    -- 3. the empty outer frame on top
    draw(image, sheet.frame, 0, 0, 0, scaleX, scaleY, cellOriginX, cellOriginY)
  end
  love.graphics.pop()
  love.graphics.setColor(1, 1, 1, 1)
  return true
end

-- Boss and Cultist Deal doors spill a trapezoid of light onto the floor in front of
-- the open doorway (48 x 16 art at 2x = 96 x 32 on screen). Drawn after the wall
-- shadows so they don't darken it; it fades in as the door slides open.
local function drawDoorSpill(self, door, frame)
  local sheet = resolveDoorSheet(self, door, frame)
  local state = self.doorStates[door.side]
  if not (sheet and sheet.spill and state) then
    return
  end
  local progress = state.openProgress or 0
  if progress <= 0 then
    return
  end
  local thresholdX, thresholdY = doorThreshold(door, frame)
  love.graphics.push()
  love.graphics.translate(math.floor(thresholdX), math.floor(thresholdY))
  love.graphics.rotate(DOOR_ROTATION[door.side])
  love.graphics.setColor(1, 1, 1, progress * DOOR_SPILL_ALPHA)
  -- Local +y points into the room on every wall once rotated; the top edge of the
  -- quad sits on the threshold.
  love.graphics.draw(sheet.image, sheet.spill, 0, 0, 0, DOOR_SCALE, DOOR_SCALE,
    DOOR_SPILL.width / 2, 0)
  love.graphics.pop()
  love.graphics.setColor(1, 1, 1, 1)
end

local function drawWallDoor(self, theme, geometry, door, frame)
  if drawDoorSprite(self, door, frame) then
    return
  end

  local innerStart, innerLength, doorCenter
  if door.side == 'up' or door.side == 'down' then
    innerStart, innerLength = frame.innerX, frame.innerWidth
    doorCenter = frame.innerX + frame.innerWidth / 2
  else
    innerStart, innerLength = frame.innerY, frame.innerHeight
    doorCenter = frame.innerY + frame.innerHeight / 2
  end
  local half = frame.doorLength / 2
  local u0 = (doorCenter - half - innerStart) / innerLength
  local u1 = (doorCenter + half - innerStart) / innerLength
  local jamb = 0.012
  local color = door.color

  setShaded(theme.mortar, 0.45)
  fillBand(geometry, u0 - jamb, u1 + jamb, 0, 1)
  love.graphics.setColor(0.015, 0.012, 0.018, 1)
  fillBand(geometry, u0, u1, 0, 1)

  if door.locked then
    love.graphics.setColor(color[1], color[2], color[3], 1)
    fillBand(geometry, u0 + 0.006, u1 - 0.006, 0.12, 1)
    love.graphics.setColor(color[1] * 1.35, color[2] * 1.35, color[3] * 1.35, 0.9)
    love.graphics.setLineWidth(2)
    local seamX0, seamY0 = bandPoint(geometry, (u0 + u1) / 2, 0.12)
    local seamX1, seamY1 = bandPoint(geometry, (u0 + u1) / 2, 1)
    love.graphics.line(seamX0, seamY0, seamX1, seamY1)
    local barX0, barY0 = bandPoint(geometry, u0 + 0.006, 0.55)
    local barX1, barY1 = bandPoint(geometry, u1 - 0.006, 0.55)
    love.graphics.line(barX0, barY0, barX1, barY1)
  else
    love.graphics.setColor(color[1], color[2], color[3], 0.9)
    fillBand(geometry, u0, u1, 0.82, 1)
    love.graphics.setColor(color[1] * 1.3, color[2] * 1.3, color[3] * 1.3, 0.95)
    love.graphics.setLineWidth(3)
    local postX0, postY0 = bandPoint(geometry, u0, 0)
    local postX1, postY1 = bandPoint(geometry, u0, 1)
    local postX2, postY2 = bandPoint(geometry, u1, 0)
    local postX3, postY3 = bandPoint(geometry, u1, 1)
    love.graphics.line(postX0, postY0, postX1, postY1)
    love.graphics.line(postX2, postY2, postX3, postY3)
  end
end

-- Plays the full opening animation on a door that has just appeared in the wall.
function Renderer:playDoorAppear(roomId, side)
  if roomId ~= self.doorStateRoom then
    self.doorStates = {}
    self.doorStateRoom = roomId
  end
  self.doorStates[side] = { locked = false, appearAt = love.timer.getTime() }
end

-- Draws the whole frame in room coordinates (the caller has already applied the
-- camera/room offset). `frame` gives the outer rectangle (the canvas edge), the
-- inner rectangle (the floor) and the door opening length; `doors` is a list of
-- { side, color, locked }.
function Renderer:drawRoomFrame(theme, frame, doors)
  if frame.roomId ~= self.doorStateRoom then
    self.doorStates = {} -- new room: doors start in their current state, no animation
    self.doorStateRoom = frame.roomId
  end
  local previousLineWidth = love.graphics.getLineWidth()
  local geometries = {}
  for index, side in ipairs(WALL_SIDES) do
    geometries[side] = bandGeometry(frame, side)
    if not frame.openAir then -- the Roof and the Sky have no perimeter walls
      drawWallBand(theme, geometries[side], side, index)
    end
  end

  -- Mitred corner seams.
  setShaded(theme.mortar, 0.5)
  love.graphics.setLineWidth(3)
  local corners = {
    { frame.outerX, frame.outerY, frame.innerX, frame.innerY },
    { frame.outerX + frame.outerWidth, frame.outerY, frame.innerX + frame.innerWidth, frame.innerY },
    { frame.outerX, frame.outerY + frame.outerHeight, frame.innerX, frame.innerY + frame.innerHeight },
    {
      frame.outerX + frame.outerWidth, frame.outerY + frame.outerHeight,
      frame.innerX + frame.innerWidth, frame.innerY + frame.innerHeight,
    },
  }
  if not frame.openAir then
    for _, corner in ipairs(corners) do
      love.graphics.line(corner[1], corner[2], corner[3], corner[4])
    end
  end

  for _, door in ipairs(doors or {}) do
    drawWallDoor(self, theme, geometries[door.side], door, frame)
  end

  -- Optional themed glow (embers, sky light) that gently pulses over the walls.
  if theme.glow and not frame.openAir then
    local pulse = 0.75 + 0.25 * math.sin(love.timer.getTime() * 3)
    love.graphics.setColor(theme.glow[1], theme.glow[2], theme.glow[3], theme.glow[4] * pulse)
    for _, side in ipairs(WALL_SIDES) do
      fillBand(geometries[side], 0, 1, 0, 1)
    end
  end

  -- Soft contact shadow the walls throw onto the floor (no walls, no shadow): 2 px
  -- strips fading out over ~20 px, a little deeper under the top wall.
  local ix, iy, iw, ih = frame.innerX, frame.innerY, frame.innerWidth, frame.innerHeight
  local shadowSteps = 10
  for step = 0, frame.openAir and -1 or shadowSteps - 1 do
    local fade = 1 - step / shadowSteps
    local alpha = 0.3 * fade * fade
    local offset = step * 2
    love.graphics.setColor(0, 0, 0, alpha * 1.25)
    love.graphics.rectangle('fill', ix, iy + offset, iw, 2)
    love.graphics.setColor(0, 0, 0, alpha)
    love.graphics.rectangle('fill', ix + offset, iy, 2, ih)
    love.graphics.rectangle('fill', ix + iw - offset - 2, iy, 2, ih)
    love.graphics.setColor(0, 0, 0, alpha * 0.7)
    love.graphics.rectangle('fill', ix, iy + ih - offset - 2, iw, 2)
  end

  -- Boss / Cultist Deal doors: light spilling onto the floor (above the wall shadows).
  for _, door in ipairs(doors or {}) do
    drawDoorSpill(self, door, frame)
  end

  love.graphics.setLineWidth(previousLineWidth)
  love.graphics.setColor(1, 1, 1, 1)
end


-- Draws text with a 1 px drop shadow so it stays readable over brick.
local function printShadowed(text, x, y, alpha)
  love.graphics.setColor(0, 0, 0, 0.65 * alpha)
  love.graphics.print(text, x + 1, y + 1)
  love.graphics.setColor(1, 1, 1, alpha)
  love.graphics.print(text, x, y)
end

-- Draws a pickup icon centred on (centerX, centerY) in a 32 x 32 box. `kind` is
-- 'dollar', 'flame', 'screwdriver' or 'heart'. Used by the HUD, floor and shop.
-- A pickup squashed or stretched about its bottom edge (bottomY), for the drop and
-- collect animations. `white` paints it solid white.
function Renderer:drawPickupSquash(kind, centerX, bottomY, scaleX, scaleY, alpha, white)
  local image, quad, scale = self.pickupImage, self.pickupQuads[kind], 2
  if kind == 'dollar' then
    image, quad = self.coinsIcon, nil
    scale = snapScale(PICKUP_ICON_SIZE / math.max(image:getDimensions()))
  elseif kind == 'heart' then
    image, quad = self.heartsImage, self.heartQuads.red.full
  elseif not quad then
    return
  end
  local width, height
  if quad then
    local _, _, quadWidth, quadHeight = quad:getViewport()
    width, height = quadWidth, quadHeight
  else
    width, height = image:getDimensions()
  end
  local previousShader = love.graphics.getShader()
  if white and self.playerFlashShader then
    self.playerFlashShader:send('flashColor', { 1, 1, 1 })
    self.playerFlashShader:send('flashAmount', 1)
    love.graphics.setShader(self.playerFlashShader)
  end
  love.graphics.setColor(1, 1, 1, alpha or 1)
  -- raw draw: the fractional squash must not be rounded to a whole scale
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  if quad then
    draw(image, quad, snap(centerX), snap(bottomY), 0, scale * scaleX, scale * scaleY,
      width / 2, height)
  else
    draw(image, snap(centerX), snap(bottomY), 0, scale * scaleX, scale * scaleY, width / 2, height)
  end
  love.graphics.setShader(previousShader)
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawPickupIcon(kind, centerX, centerY, alpha, tint)
  local r, g, b = 1, 1, 1
  if tint then
    r, g, b = tint[1], tint[2], tint[3]
  end
  love.graphics.setColor(r, g, b, alpha or 1)
  local x = snap(centerX - PICKUP_ICON_SIZE / 2)
  local y = snap(centerY - PICKUP_ICON_SIZE / 2)
  if kind == 'dollar' then
    local width, height = self.coinsIcon:getDimensions()
    local scale = snapScale(PICKUP_ICON_SIZE / math.max(width, height))
    love.graphics.draw(self.coinsIcon,
      snap(centerX - width * scale / 2), snap(centerY - height * scale / 2), 0, scale, scale)
  elseif kind == 'heart' then
    love.graphics.draw(self.heartsImage, self.heartQuads.red.full, x, y, 0, 2, 2)
  elseif self.pickupQuads[kind] then
    love.graphics.draw(self.pickupImage, self.pickupQuads[kind], x, y, 0, 2, 2)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Everything here floats on the stone walls: hearts top-left with the Dollar, Flame
-- and Screwdriver counters below them, stats hugging the left wall (the minimap,
-- top-right, is drawMinimap; collected items are listed in the pause menu). Each element is slightly
-- transparent so the bricks stay faintly visible beneath it.
local function hudStatKey(notification)
  local statKey = notification and notification.statKey
  if statKey == 'coins' or statKey == 'dollar' then
    return 'dollars'
  elseif statKey == 'shotSpeed' then
    return 'range'
  elseif statKey == 'firerate' then
    return 'fireRate'
  elseif statKey == 'dollars' or statKey == 'flames' or statKey == 'screwdrivers'
      or statKey == 'damage' or statKey == 'speed' or statKey == 'fireRate'
      or statKey == 'luck' then
    return statKey
  end
  local text = notification and notification.text
  if type(text) ~= 'string' or not text:match('^[%+%-]') then
    return nil
  end
  local lower = text:lower():gsub('%s+$', '')
  if lower:match('shot%s*speed$') then
    return 'range'
  elseif lower:match('sweat%s*rate$') or lower:match('sweatrate$')
      or lower:match('fire%s*rate$') or lower:match('firerate$') then
    return 'fireRate'
  elseif lower:match('damage$') then
    return 'damage'
  elseif lower:match('speed$') then
    return 'speed'
  elseif lower:match('luck$') then
    return 'luck'
  elseif lower:match('flames?$') then
    return 'flames'
  elseif lower:match('screwdrivers?$') or lower:match('keys$') then
    return 'screwdrivers'
  elseif lower:find('credit card', 1, true) or lower:match('coins?$')
      or lower:match('dollars?$') or text:match('^[%+%-]%$') then
    return 'dollars'
  end
  return nil
end

function Renderer:drawHud(player, items)
  local _, screenHeight = love.graphics.getDimensions()
  local popupRows = {}

  -- Hearts use two rows of five in the top-left corner.
  local hudScale = 2 -- each 16x16 heart is drawn at an exact 2x (32x32 on screen)
  local heartSize = HEART_CELL * hudScale
  local heartSpacing = heartSize + 2
  local health = math.max(0, player.stats.health)
  local heartCount = math.min(MAX_VISIBLE_HEARTS,
    math.ceil(math.max(0, player.stats.maxHealth) / HP_PER_HEART))
  local quads = self.heartQuads

  -- One slot per heart, in display order: every red container (full, half or empty),
  -- then any toxic, ice or gold hearts the player picks up (none at the start).
  local slots = {}
  for index = 1, heartCount do
    local heartValue = health - (index - 1) * HP_PER_HEART
    slots[#slots + 1] = heartValue >= HP_PER_HEART and quads.red.full
      or heartValue >= HP_PER_HEART / 2 and quads.red.half -- below that: no hearts (Bread / Mallet)
      or quads.empty
  end
  for _, extra in ipairs(EXTRA_HEARTS) do
    local points = math.max(0, tonumber(player.stats[extra.statKey]) or 0)
    local extraHeartCount = math.min(math.ceil(points / HP_PER_HEART),
      MAX_VISIBLE_HEARTS - #slots)
    for index = 1, extraHeartCount do
      slots[#slots + 1] = points - (index - 1) * HP_PER_HEART >= HP_PER_HEART
        and quads[extra.kind].full or quads[extra.kind].half
    end
  end

  local heartsLeft = HUD_MARGIN
  local heartsTop = HUD_MARGIN
  love.graphics.setColor(1, 1, 1, HUD_ALPHA)
  for index, quad in ipairs(slots) do
    local column = (index - 1) % HEARTS_PER_ROW
    local row = math.floor((index - 1) / HEARTS_PER_ROW)
    love.graphics.draw(
      self.heartsImage,
      quad,
      math.floor(heartsLeft + column * heartSpacing),
      math.floor(heartsTop + row * (heartSize + 4)),
      0,
      hudScale,
      hudScale
    )
  end

  -- Counters: Dollars, then Flames, then Screwdrivers, flush with the hearts.
  love.graphics.setFont(self.coinsFont)
  for index, counter in ipairs(COUNTERS) do
    local rowY = COUNTER_TOP + (index - 1) * COUNTER_ROW_HEIGHT
    self:drawPickupIcon(counter.kind,
      HUD_MARGIN + PICKUP_ICON_SIZE / 2, rowY + PICKUP_ICON_SIZE / 2, HUD_ALPHA)
    local value = tostring(player.stats[counter.statKey] or 0)
    local valueX = HUD_MARGIN + PICKUP_ICON_SIZE + 8
    local valueY = snap(rowY + (PICKUP_ICON_SIZE - self.coinsFont:getHeight()) / 2)
    printShadowed(
      value,
      valueX,
      valueY,
      HUD_ALPHA
    )
    popupRows[counter.statKey] = {
      x = valueX + self.coinsFont:getWidth(value) + 6,
      y = valueY + (self.coinsFont:getHeight() - self.statFont:getHeight()) / 2,
    }
  end

  -- Stats: a column hugging the left wall, below the left door. Icon against the
  -- wall edge, value right of it, so the block stays inside the 64 px wall band.
  local stats = {
    { key = 'damage', value = function() return Player.formatDamage(player:getDamage()) end, image = self.statImages.damage },
    { key = 'speed', value = function() return Player.formatDamage(player:getSpeed() / SPEED_SCALE) end, image = self.statImages.speed },
    { key = 'fireRate', value = function() return Player.formatDamage(player:getAttackSpeed()) end, image = self.statImages.attackSpeed },
    { key = 'range', value = function() return Player.formatDamage((player.stats.range or Player.BASE_RANGE) / Player.RANGE_TILE) end, image = self.statImages.range },
    { key = 'luck', value = function() return Player.formatDamage(player.stats.luck or 0) end, image = self.statImages.luck },
    { key = 'defense', value = function() return Player.formatDamage(player.stats.defense or 0) end, image = self.statImages.defense },
  }
  if self.cultistDealChance then -- set by main.lua: this floor's chance, 0-1
    stats[#stats + 1] = {
      key = 'cultistDeal',
      value = function() return roundStat(self.cultistDealChance() * 100) .. '%' end,
      image = self.statImages.cultistDeal,
    }
  end
  -- Icons are drawn at their native 32 x 32 (STAT_ICON_SCALE), never shrunk. Rows
  -- without art (e.g. defense) are left out so the column stays vertically centred.
  local visibleStats = {}
  for _, stat in ipairs(stats) do
    if stat.image then
      visibleStats[#visibleStats + 1] = stat
    end
  end
  local statRowHeight = STAT_ICON_SIZE
  local statX = 4
  local statY = snap(screenHeight / 2) + STAT_COLUMN_DROP
  love.graphics.setFont(self.statFont)
  for _, stat in ipairs(visibleStats) do
    love.graphics.setColor(1, 1, 1, STAT_ALPHA)
    love.graphics.draw(stat.image, statX, statY, 0, STAT_ICON_SCALE, STAT_ICON_SCALE)
    local value = stat.value()
    local valueX = snap(statX + STAT_ICON_SIZE + 2)
    local valueY = snap(statY + (STAT_ICON_SIZE - self.statFont:getHeight()) / 2)
    printShadowed(
      value,
      valueX,
      valueY,
      STAT_ALPHA
    )
    popupRows[stat.key] = {
      x = valueX + self.statFont:getWidth(value) + 6,
      y = valueY,
    }
    statY = statY + statRowHeight
  end
  self:drawHudStatPopups(items, popupRows)

  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:isHudStatNotification(notification)
  return hudStatKey(notification) ~= nil
end

function Renderer:drawHudStatPopups(items, rows)
  local rowCounts = {}
  love.graphics.setFont(self.statFont)
  for _, notification in ipairs(items.statNotifications or {}) do
    local key = hudStatKey(notification)
    local row = key and rows[key]
    if row and (notification.delay or 0) <= 0 and notification.timer > 0 then
      rowCounts[key] = (rowCounts[key] or 0) + 1
      local duration = 1.35
      local progress = math.max(0, math.min(1, 1 - notification.timer / duration))
      local alpha = math.max(0, math.min(1, notification.timer / duration))
      local text = notification.text:match('^[%+%-]%$?%d+%.?%d*') or notification.text
      local sign, amount = text:match('^([%+%-])(%d+%.?%d*)$')
      if sign then
        if key == 'dollars' or key == 'flames' or key == 'screwdrivers' then
          text = sign .. amount:gsub('%.0*$', '') -- counters stay whole numbers
        elseif key ~= 'range' then
          text = sign .. Player.formatDamage(tonumber(amount))
        end
      end
      local width = self.statFont:getWidth(text) + 3
      local x = row.x
      local y = row.y - progress * 12 - (rowCounts[key] - 1) * 18
      local positive = notification.positive
      if positive == nil then
        positive = not notification.text:match('^%-')
      end
      love.graphics.setColor(0, 0, 0, alpha * 0.85)
      love.graphics.printf(text, x + 1, y + 1, width, 'left')
      if positive then
        love.graphics.setColor(92 / 255, 230 / 255, 108 / 255, alpha)
      else
        love.graphics.setColor(242 / 255, 85 / 255, 85 / 255, alpha)
      end
      love.graphics.printf(text, x, y, width, 'left')
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawStatNotifications(items, camera)
  local visibleIndex = 0
  for _, notification in ipairs(items.statNotifications or {}) do
    if (notification.delay or 0) <= 0 then
      visibleIndex = visibleIndex + 1
      if not hudStatKey(notification) then
        local progress = 1 - notification.timer / 1.1
        local alpha = math.min(1, progress / 0.18, notification.timer / 0.3)
        alpha = alpha * alpha * (3 - 2 * alpha)
        progress = progress * progress * (3 - 2 * progress)
        local x = notification.x - camera.x
        local y = notification.y - camera.y - progress * 58 - (visibleIndex - 1) * 26
        love.graphics.setFont(items.notificationFont)
        if notification.positive then
          love.graphics.setColor(0.38, 1, 0.42, alpha)
        else
          love.graphics.setColor(1, 0.3, 0.27, alpha)
        end
        love.graphics.printf(notification.text, x - 130, y, 260, 'center')
      end
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- chargebarhud.png cells, row-major from 0: 1 segment 0-1, 2 segments 2-4, 3 segments 5-8,
-- 4 segments 9-13, 5 segments 14-18 (1/5 to 5/5). The sheet has no empty 5-segment bar,
-- so 0/5 is built at load from the 1/5 cell with its green turned dark.
local CHARGE_CELL = 32
local CHARGE_SCALE = 2
local CHARGE_BASE = { [1] = 0, [2] = 2, [3] = 5, [4] = 9 }

function Renderer:loadChargeBars()
  local path = 'resources/gfx/ui/hud/chargebarhud.png'
  if not love.filesystem.getInfo(path) then
    return
  end
  self.chargeImage = love.graphics.newImage(path)
  self.chargeImage:setFilter('nearest', 'nearest')
  self.chargeQuads = {}
  local imageWidth, imageHeight = self.chargeImage:getDimensions()
  for index = 0, 18 do
    self.chargeQuads[index] = love.graphics.newQuad(
      (index % 8) * CHARGE_CELL, math.floor(index / 8) * CHARGE_CELL,
      CHARGE_CELL, CHARGE_CELL, imageWidth, imageHeight)
  end
  self.chargeClipQuad = love.graphics.newQuad(0, 0, CHARGE_CELL, CHARGE_CELL, imageWidth, imageHeight)

  local ok, emptyFive = pcall(function()
    local sheet = love.image.newImageData(path)
    local cell = love.image.newImageData(CHARGE_CELL, CHARGE_CELL)
    cell:paste(sheet, 0, 0, (14 % 8) * CHARGE_CELL, math.floor(14 / 8) * CHARGE_CELL, CHARGE_CELL, CHARGE_CELL)
    cell:mapPixel(function(_, _, r, g, b, a)
      if a > 0 and g > r + 0.15 and g > 0.3 then
        if g > 0.7 then
          return 0.21, 0.19, 0.2, a
        end
        return 0.12, 0.11, 0.12, a
      end
      return r, g, b, a
    end)
    local image = love.graphics.newImage(cell)
    image:setFilter('nearest', 'nearest')
    return image
  end)
  if ok then
    self.chargeEmptyFive = emptyFive
  end

  -- Where the bar art sits inside its cell, so the drawn 6+ pip bar lines up with it.
  local measured, box = pcall(function()
    local sheet = love.image.newImageData(path)
    local cellX, cellY = (18 % 8) * CHARGE_CELL, math.floor(18 / 8) * CHARGE_CELL
    local left, top, right, bottom = CHARGE_CELL, CHARGE_CELL, -1, -1
    for row = 0, CHARGE_CELL - 1 do
      for column = 0, CHARGE_CELL - 1 do
        local _, _, _, a = sheet:getPixel(cellX + column, cellY + row)
        if a > 0 then
          left, top = math.min(left, column), math.min(top, row)
          right, bottom = math.max(right, column), math.max(bottom, row)
        end
      end
    end
    if right < left then
      return nil
    end
    return { x = left, y = top, width = right - left + 1, height = bottom - top + 1 }
  end)
  if measured and type(box) == 'table' then
    self.chargeBox = box
  end
end

-- chargebarhud.png stops at 5 segments, so longer room bars are drawn in whole art pixels:
-- `segments` stacked pips, filled from the bottom.
function Renderer:drawPipBar(segments, charge, x, y)
  local box = self.chargeBox or { x = 11, y = 7, width = 10, height = 18 }
  -- outline (2) + one divider between pips
  local pip = math.max(2, math.floor((box.height - 2 - (segments - 1)) / segments))
  local height = segments * pip + (segments - 1) + 2
  local width = math.max(4, math.min(box.width, 12))
  local left = box.x + math.floor((box.width - width) / 2)
  local top = box.y + math.floor((box.height - height) / 2)
  local function block(column, row, blockWidth, blockHeight)
    love.graphics.rectangle('fill', x + column * CHARGE_SCALE, y + row * CHARGE_SCALE,
      blockWidth * CHARGE_SCALE, blockHeight * CHARGE_SCALE)
  end
  love.graphics.setColor(0.05, 0.035, 0.03, HUD_ALPHA)
  block(left, top, width, height)
  for index = 1, segments do
    local row = top + height - 1 - index * pip - (index - 1)
    if index <= charge then
      love.graphics.setColor(0.36, 0.82, 0.3, HUD_ALPHA)
    else
      love.graphics.setColor(0.21, 0.19, 0.2, HUD_ALPHA)
    end
    block(left + 1, row, width - 2, pip)
  end
  love.graphics.setColor(1, 1, 1, HUD_ALPHA)
end

-- Draws the bar for `item` with its cell's top-left at (x, y), at 2x (64 px tall).
--  * Room cooldowns: the pre-segmented bar for (max, charge); 6 and up are drawn as pips.
--  * Timed cooldowns: empty bar (0/1) with the full bar (1/1) clipped in from the bottom.
function Renderer:drawChargeBar(item, remaining, x, y)
  local cooldown = item.cooldown or 0
  if cooldown <= 0 then
    return
  end
  love.graphics.setColor(1, 1, 1, HUD_ALPHA)
  local isTimed = item.timedCooldown ~= nil
  local segments = math.max(1, math.floor(cooldown + 0.5))
  local charge = math.max(0, math.min(segments, segments - math.ceil(remaining - 1e-6)))
  if not isTimed and segments > 5 then
    self:drawPipBar(segments, charge, x, y)
    return
  end
  if not self.chargeImage then
    return
  end
  if isTimed then
    love.graphics.draw(self.chargeImage, self.chargeQuads[0], x, y, 0, CHARGE_SCALE, CHARGE_SCALE)
    local progress = math.max(0, math.min(1, (cooldown - remaining) / cooldown))
    local rows = math.floor(CHARGE_CELL * progress + 0.5)
    if rows > 0 then
      local fullX, fullY = (1 % 8) * CHARGE_CELL, math.floor(1 / 8) * CHARGE_CELL
      self.chargeClipQuad:setViewport(fullX, fullY + CHARGE_CELL - rows, CHARGE_CELL, rows)
      love.graphics.draw(self.chargeImage, self.chargeClipQuad,
        x, y + (CHARGE_CELL - rows) * CHARGE_SCALE, 0, CHARGE_SCALE, CHARGE_SCALE)
    end
    return
  end

  if segments == 5 then
    if charge == 0 then
      if self.chargeEmptyFive then
        love.graphics.draw(self.chargeEmptyFive, x, y, 0, CHARGE_SCALE, CHARGE_SCALE)
      else
        love.graphics.draw(self.chargeImage, self.chargeQuads[14], x, y, 0, CHARGE_SCALE, CHARGE_SCALE)
      end
    else
      love.graphics.draw(self.chargeImage, self.chargeQuads[13 + charge], x, y, 0, CHARGE_SCALE, CHARGE_SCALE)
    end
  else
    love.graphics.draw(self.chargeImage, self.chargeQuads[CHARGE_BASE[segments] + charge],
      x, y, 0, CHARGE_SCALE, CHARGE_SCALE)
  end
end

function Renderer.drawCollectible(image, centerX, centerY, scale)
  scale = scale or 2
  love.graphics.draw(image, centerX, centerY, 0, scale, scale,
    image:getWidth() / 2, image:getHeight() / 2)
end

-- Active item: bottom-right corner, over the bottom wall.
function Renderer:drawActiveItem(item, cooldownRemaining)
  if not item or not item.image then
    return
  end

  local screenWidth, screenHeight = love.graphics.getDimensions()
  local iconSize = 64
  local x = screenWidth - HUD_MARGIN - 5 - iconSize
  local y = screenHeight - HUD_MARGIN - 29 - iconSize
  local remaining = math.max(0, cooldownRemaining or 0)
  local cooldown = item.cooldown or 0

  love.graphics.setColor(0.08, 0.045, 0.025, 0.6)
  love.graphics.rectangle('fill', x - 5, y - 5, iconSize + 10, iconSize + 34, 6, 6)
  -- Charge bar beside the slot (its cell is 64 px tall at 2x, the bar art sits 14 - 50 px in).
  self:drawChargeBar(item, remaining, x - 60, y)
  love.graphics.setColor(1, 1, 1, (remaining > 0 and 0.55 or 1) * HUD_ALPHA)
  local scale = snapScale(iconSize / math.max(item.image:getWidth(), item.image:getHeight()))
  love.graphics.draw(item.image, x, y, 0, scale, scale)
  if remaining > 0 and cooldown > 0 then
    local overlayHeight = iconSize * math.min(1, remaining / cooldown)
    love.graphics.setColor(0.04, 0.035, 0.03, 0.68)
    love.graphics.rectangle('fill', x, y, iconSize, overlayHeight)
  end

  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0.98, 0.82, 0.56, HUD_ALPHA)
  local status = 'READY'
  if remaining > 0 then
    if item.timedCooldown then
      status = string.format('%.1fs', remaining)
    else -- rooms charged so far
      status = string.format('%d/%d', math.max(0, cooldown - math.ceil(remaining - 1e-6)), cooldown)
    end
  end
  love.graphics.printf(
    status,
    x - 5,
    y + iconSize + 5,
    iconSize + 10,
    'center'
  )
  love.graphics.setColor(0.9, 0.82, 0.68, HUD_ALPHA)
  love.graphics.printf('Q: USE', x - 5, y + iconSize + 21, iconSize + 10, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

-- A one-off "unlocked" card that drops in from the top and fades out.
-- banner: { time, duration, heading, name, note, image }
function Renderer:drawUnlockBanner(banner)
  if not banner then
    return
  end
  local remaining = banner.duration - banner.time
  local alpha = math.max(0, math.min(1, banner.time / 0.25, remaining / 0.5))
  local drop = 1 - math.min(1, banner.time / 0.35)
  local width, height = 520, 104
  local x = math.floor((love.graphics.getWidth() - width) / 2)
  local y = math.floor(150 - 60 * drop * drop)

  love.graphics.setColor(0.07, 0.035, 0.03, 0.95 * alpha)
  love.graphics.rectangle('fill', x, y, width, height, 6, 6)
  love.graphics.setColor(0.93, 0.74, 0.33, alpha)
  love.graphics.setLineWidth(3)
  love.graphics.rectangle('line', x, y, width, height, 6, 6)
  love.graphics.setLineWidth(1)

  local textX = x + 20
  if banner.image then
    love.graphics.setColor(1, 1, 1, alpha)
    love.graphics.draw(banner.image, x + 20, y + 20, 0, 2, 2) -- 32 px art at 2x
    textX = x + 100
  end
  local textWidth = x + width - textX - 16
  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0.93, 0.74, 0.33, alpha)
  love.graphics.printf(banner.heading, textX, y + 12, textWidth, 'center')
  love.graphics.setFont(self.bigFont)
  love.graphics.setColor(1, 0.96, 0.88, alpha)
  love.graphics.printf(banner.name, textX, y + 36, textWidth, 'center')
  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0.82, 0.75, 0.62, alpha)
  love.graphics.printf(banner.note, textX, y + 76, textWidth, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawPickupNotification(item, elapsed, duration)
  if not item then
    return
  end

  local screenWidth = love.graphics.getWidth()
  local bannerImage = self.itemBannerImage
  local baseScaleX = 2
  local baseScaleY = baseScaleX * 0.75
  local baseBannerWidth, bannerHeight, imageWidth, imageHeight
  if bannerImage then
    imageWidth, imageHeight = bannerImage:getDimensions()
    baseBannerWidth, bannerHeight = imageWidth * baseScaleX, imageHeight * baseScaleY
  else
    baseBannerWidth = math.min(880, screenWidth - 32)
    bannerHeight = 96
  end
  local bannerWidth = baseBannerWidth * 1.12

  local centerX
  local stretch
  if elapsed < 0.35 then
    local progress = math.max(0, math.min(1, elapsed / 0.35))
    local eased = 1 - (1 - progress) ^ 3
    centerX = screenWidth + bannerWidth * 0.5
      + (screenWidth * 0.5 - (screenWidth + bannerWidth * 0.5)) * eased
    stretch = 0.12 * (1 - eased)
  elseif elapsed < 2.85 then
    centerX = screenWidth * 0.5
    local springTime = elapsed - 0.35
    stretch = math.exp(-springTime * 9) * math.sin(springTime * 22) * 0.14
  else
    local progress = math.max(0, math.min(1, (elapsed - 2.85) / 0.35))
    local eased = progress ^ 3
    centerX = screenWidth * 0.5
      + (-bannerWidth * 0.5 - screenWidth * 0.5) * eased
    stretch = 0.12 * eased
  end
  local scaleX = baseScaleX * (1 + stretch)
  local scaleY = baseScaleY * (1 - stretch)
  local drawWidth = baseBannerWidth * (scaleX / baseScaleX)
  local drawHeight = bannerHeight * (scaleY / baseScaleY)
  local bannerCenterY = 16 + bannerHeight * 0.5

  if bannerImage then
    love.graphics.setColor(1, 1, 1, 1)
    local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
    draw(bannerImage, centerX, bannerCenterY, 0, scaleX, scaleY,
      imageWidth * 0.5, imageHeight * 0.5)
  else
    local bannerX = centerX - drawWidth * 0.5
    local bannerY = bannerCenterY - drawHeight * 0.5
    love.graphics.setColor(0.035, 0.025, 0.02, 1)
    love.graphics.rectangle('fill', bannerX, bannerY, drawWidth, drawHeight, 8, 8)
    love.graphics.setColor(0.83, 0.52, 0.2, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', bannerX, bannerY, drawWidth, drawHeight, 8, 8)
    love.graphics.setLineWidth(1)
  end

  local name = item.name or 'Item'
  love.graphics.setFont(self.bigFont)
  local nameWidth = drawWidth
  local nameX = centerX - nameWidth * 0.5
  local nameY = bannerCenterY - self.bigFont:getHeight() * 0.5
  love.graphics.setColor(0, 0, 0, 0.7)
  love.graphics.printf(name, nameX + 1, nameY + 1, nameWidth, 'center')
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.printf(name, nameX, nameY, nameWidth, 'center')

  local description = item.description or ''
  local descriptionWidth = math.min(baseBannerWidth, screenWidth - 32)
  local descriptionX = centerX - descriptionWidth * 0.5
  local descriptionY = bannerCenterY + drawHeight * 0.5 + 7
  love.graphics.setFont(self.smallFont)
  love.graphics.setColor(0, 0, 0, 0.85)
  love.graphics.printf(description, descriptionX + 1, descriptionY + 1,
    descriptionWidth, 'center')
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.printf(description, descriptionX, descriptionY, descriptionWidth, 'center')
  love.graphics.setLineWidth(1)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Minimap panel geometry: a fixed window in the top-right corner.
function Renderer:getMinimapLayout()
  local cellSize = MINIMAP_CELL * MINIMAP_SCALE
  local panelWidth = MINIMAP_COLUMNS * cellSize + MINIMAP_PADDING * 2
  local panelHeight = MINIMAP_ROWS * cellSize + MINIMAP_PADDING * 2
  local screenWidth = love.graphics.getDimensions()
  return screenWidth - HUD_MARGIN - panelWidth, HUD_MARGIN, panelWidth, panelHeight, cellSize
end

local MINIMAP_FALLBACK_COLORS = {
  current = { 0.9, 0.9, 0.9 }, room = { 0.5, 0.5, 0.5 }, deal = { 0.66, 0.3, 0.85 },
  item = { 1, 0.82, 0.2 }, boss = { 0.85, 0.2, 0.18 }, shop = { 0.3, 0.75, 0.35 },
  secret = { 0.8, 0.8, 0.86 },
}

local function drawMinimapSprite(self, name, x, y, size)
  if self.minimapImage then
    local scale = size / MINIMAP_CELL -- always a whole number: 2 normally, 3 expanded
    love.graphics.draw(self.minimapImage, self.minimapQuads[name], x, y, 0, scale, scale)
    return
  end
  -- Missing sheet: plain squares (a smaller one for a room's icon).
  local color = MINIMAP_FALLBACK_COLORS[name]
  local inset = MINIMAP_ICON_TYPES[name] and 10 or 1
  local r, g, b, a = love.graphics.getColor()
  love.graphics.setColor(color[1] * (r or 1), color[2] * (g or 1), color[3] * (b or 1), a or 1)
  love.graphics.rectangle('fill', x + inset, y + inset, size - inset * 2, size - inset * 2)
  love.graphics.setColor(r or 1, g or 1, b or 1, a or 1)
end

function Renderer:drawShopkeeper(x, y, frame)
  love.graphics.setColor(0, 0, 0, 0.3)
  love.graphics.ellipse('fill', snap(x), snap(y + 28), 26, 7)
  love.graphics.setColor(1, 1, 1, 1)
  if self.shopkeeperImage then
    love.graphics.draw(self.shopkeeperImage, self.shopkeeperQuads[frame], snap(x), snap(y), 0,
      SHOPKEEPER_SCALE, SHOPKEEPER_SCALE, SHOPKEEPER_CELL / 2, SHOPKEEPER_CELL / 2)
  else -- missing art: a block, so the solid spot is still visible
    love.graphics.setColor(0.5, 0.35, 0.2, 1)
    love.graphics.rectangle('fill', snap(x - 28), snap(y - 20), 56, 48)
    love.graphics.setColor(1, 1, 1, 1)
  end
end

local function drawPaintingArt(self, name, x, y, rotation)
  local image = self.paintingImages[name]
  if image then
    love.graphics.draw(image, x, y, rotation, 2, 2, 24, 16)
    return
  end
  local r, g, b, a = love.graphics.getColor()
  local color = PAINTING_FALLBACK_COLORS[name]
  love.graphics.push()
  love.graphics.translate(x, y)
  love.graphics.rotate(rotation)
  love.graphics.setColor(color[1] * r, color[2] * g, color[3] * b, a)
  love.graphics.rectangle('fill', -40, -24, 80, 48)
  love.graphics.pop()
  love.graphics.setColor(r, g, b, a)
end

-- One wall painting centred at (x, y) in room coordinates. With `glow` (Burnt
-- Compass), the suspicious one pulses slowly with a golden-yellow light.
function Renderer:drawWallPainting(painting, x, y, glow)
  local name = painting.state
  if name == 'normal' then
    name = painting.kind == 'secret' and 'suspicious' or 'normal'
  end
  local rotation = PAINTING_ROTATION[painting.wall]
  x, y = snap(x), snap(y)
  love.graphics.setColor(1, 1, 1, 1)
  if glow and name == 'suspicious' then
    local pulse = 0.5 + 0.5 * math.sin(love.timer.getTime() * math.pi * 2 / GLOW_PERIOD)
    love.graphics.setColor(1, 1 - 0.1 * pulse, 1 - 0.5 * pulse, 1)
    drawPaintingArt(self, name, x, y, rotation)
    -- A second, additive pass brightens only the painting's own pixels.
    local blendMode, alphaMode = love.graphics.getBlendMode()
    love.graphics.setBlendMode('add', 'alphamultiply')
    love.graphics.setColor(1, 0.78, 0.2, 0.06 + 0.3 * pulse)
    drawPaintingArt(self, name, x, y, rotation)
    love.graphics.setBlendMode(blendMode, alphaMode)
  else
    drawPaintingArt(self, name, x, y, rotation)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawAsh(flakes)
  for _, flake in ipairs(flakes) do
    love.graphics.setColor(flake.color[1], flake.color[2], flake.color[3],
      math.min(1, flake.life / flake.maxLife * 1.6))
    love.graphics.rectangle('fill', snap(flake.x), snap(flake.y), flake.size, flake.size)
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Holding Tab: every room found so far, larger, on the right of the screen, see-through
-- and with no box or border behind it, so the room stays visible underneath.
local EXPANDED_ALPHA, EXPANDED_CURRENT_ALPHA = 0.5, 0.6
local EXPANDED_MAX_WIDTH, EXPANDED_MARGIN = 640, 24

function Renderer:drawExpandedMinimap(rooms, currentRoomId, seenRooms, exploredRooms, showSecret)
  local hidden = {}
  for _, room in ipairs(rooms) do
    if room.boss and room.dealRoomId and not room.dealUnlocked then
      hidden[room.dealRoomId] = true
    end
  end
  local shown, minX, maxX, minY, maxY = {}, math.huge, -math.huge, math.huge, -math.huge
  for _, room in ipairs(rooms) do
    local explored = exploredRooms[room.id] or room.id == currentRoomId
    local known = explored or seenRooms[room.id]
    if room.secret then
      known = explored or room.discovered or showSecret
    end
    if known and not hidden[room.id] then
      shown[#shown + 1] = { room = room, explored = explored }
      minX, maxX = math.min(minX, room.gridX), math.max(maxX, room.gridX)
      minY, maxY = math.min(minY, room.gridY), math.max(maxY, room.gridY)
    end
  end
  if #shown == 0 then
    return
  end

  local screenWidth, screenHeight = love.graphics.getDimensions()
  local columns, rows = maxX - minX + 1, maxY - minY + 1
  local scale = MINIMAP_SCALE + 1 -- bigger than the corner map, whole numbers only
  while scale > 1 and (columns * MINIMAP_CELL * scale > EXPANDED_MAX_WIDTH
      or rows * MINIMAP_CELL * scale > screenHeight - EXPANDED_MARGIN * 2) do
    scale = scale - 1
  end
  local cell = MINIMAP_CELL * scale
  local left = screenWidth - EXPANDED_MARGIN - columns * cell
  local top = math.floor((screenHeight - rows * cell) / 2)

  for _, entry in ipairs(shown) do
    local room = entry.room
    local x = math.floor(left + (room.gridX - minX) * cell)
    local y = math.floor(top + (room.gridY - minY) * cell)
    local isCurrent = room.id == currentRoomId
    local alpha = isCurrent and EXPANDED_CURRENT_ALPHA or EXPANDED_ALPHA
    if entry.explored then
      love.graphics.setColor(1, 1, 1, alpha)
    else
      love.graphics.setColor(0.6, 0.6, 0.6, alpha) -- seen from next door, not visited
    end
    drawMinimapSprite(self, isCurrent and 'current' or 'room', x, y, cell)
    if MINIMAP_ICON_TYPES[room.roomType] then
      love.graphics.setColor(1, 1, 1, alpha)
      drawMinimapSprite(self, room.roomType, x, y, cell)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- `showSecret` (Burnt Compass) puts an undiscovered Secret Room on the map.
-- `expanded` (Tab held) draws the whole discovered floor instead of the corner window.
function Renderer:drawMinimap(rooms, currentRoomId, seenRooms, exploredRooms, showSecret, expanded)
  local current = rooms and rooms[currentRoomId]
  if not current then
    return
  end
  if expanded then
    return self:drawExpandedMinimap(rooms, currentRoomId, seenRooms, exploredRooms, showSecret)
  end

  local panelX, panelY, panelWidth, panelHeight, cellSize = self:getMinimapLayout()
  love.graphics.setColor(0.03, 0.04, 0.05, 0.5)
  love.graphics.rectangle('fill', panelX, panelY, panelWidth, panelHeight)

  local halfColumns, halfRows = (MINIMAP_COLUMNS - 1) / 2, (MINIMAP_ROWS - 1) / 2
  -- A Cultist Deal (saves made before this change) stays off the map until its
  -- boss is beaten.
  local hidden = {}
  for _, room in ipairs(rooms) do
    if room.boss and room.dealRoomId and not room.dealUnlocked then
      hidden[room.dealRoomId] = true
    end
  end

  for _, room in ipairs(rooms) do
    local explored = exploredRooms[room.id] or room.id == currentRoomId
    local column = room.gridX - current.gridX + halfColumns
    local row = room.gridY - current.gridY + halfRows
    local known = explored or seenRooms[room.id]
    if room.secret then -- stays off the map until opened, unless the Compass shows it
      known = explored or room.discovered or showSecret
    end
    if known and not hidden[room.id]
        and column >= 0 and column < MINIMAP_COLUMNS and row >= 0 and row < MINIMAP_ROWS then
      local x = math.floor(panelX + MINIMAP_PADDING + column * cellSize)
      local y = math.floor(panelY + MINIMAP_PADDING + row * cellSize)
      if explored then
        love.graphics.setColor(1, 1, 1, 1)
      else
        love.graphics.setColor(0.55, 0.55, 0.55, 0.9) -- peeked: next to a visited room
      end
      drawMinimapSprite(self, room.id == currentRoomId and 'current' or 'room', x, y, cellSize)
      if MINIMAP_ICON_TYPES[room.roomType] then
        love.graphics.setColor(1, 1, 1, 1)
        drawMinimapSprite(self, room.roomType, x, y, cellSize)
      end
    end
  end

  love.graphics.setColor(1, 1, 1, 1)
end

-- Matthew's strip frames are 32x32 and drawn at an exact 2x so pixels stay crisp.
-- The sprite is anchored by its feet: cell column 16 sits on the hitbox center
-- and the body's bottom row (27) sits PLAYER_FEET_OFFSET below it.
local PLAYER_SPRITE_SCALE = 2
local PLAYER_FEET_ROW = 27
local PLAYER_FEET_OFFSET = 22
local SHOOT_BLINK_FRAME = {
  head_forward = 'head_forward_blink',
  head_forward_blink = 'head_forward_blink',
  head_right = 'head_right_blink',
  head_right_blink = 'head_right_blink',
  head_back = 'head_back_blink',
  head_back_blink = 'head_back_blink',
}

-- Walking sideways (the walk_right_* frames, mirrored for left) the head stays at
-- one fixed height while the body walks underneath it, like The Binding of Isaac:
-- every side frame uses walk_right_0's seat instead of its own bobbing offset.
-- Matthew's own sheet seats his head 1 sprite pixel lower than the shared collar
-- rows say (not Stella's strip, not the angel forms).
local function isMatthewSheet(atlas)
  local path = atlas and atlas.imagePath
  return path ~= nil and string.find(path, 'matthew', 1, true) ~= nil
    and string.find(path, 'angel', 1, true) == nil
end

-- Item pickup squash and stretch, { x, y } per step at PICKUP_STEP_FPS: the grab,
-- the overhead lift, then a short rebound. Steps past the end are unscaled.
-- (Kept on Renderer: this file is at Lua's limit of 200 top-level locals.)
Renderer.PICKUP_STEP_FPS = 15
Renderer.PICKUP_SQUASH_STEPS = {
  { 1.14, 0.86 }, { 1.14, 0.86 },
  { 0.90, 1.12 }, { 0.90, 1.12 }, { 0.94, 1.07 },
  { 1.06, 0.95 }, { 0.98, 1.02 },
}

-- Faint warm aura around Matthew: a radial fan, built once, drawn additively.
Renderer.PLAYER_GLOW = { radius = 150, alpha = 0.025, segments = 48 }

function Renderer.drawPlayerGlow(x, y)
  local glow = Renderer.PLAYER_GLOW
  if not glow.mesh then
    local vertices = { { 0, 0, 0, 0, 1, 0.94, 0.84, glow.alpha } }
    for step = 0, glow.segments do
      local angle = step / glow.segments * math.pi * 2
      vertices[#vertices + 1] = { math.cos(angle) * glow.radius,
        math.sin(angle) * glow.radius, 0, 0, 1, 0.94, 0.84, 0 }
    end
    glow.mesh = love.graphics.newMesh(vertices, 'fan', 'static')
  end
  local blendMode, alphaMode = love.graphics.getBlendMode()
  love.graphics.setBlendMode('add', 'alphamultiply')
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(glow.mesh, snap(x), snap(y))
  love.graphics.setBlendMode(blendMode, alphaMode)
end

local function steadyHeadOffset(atlas, bodyFrame)
  local extra = isMatthewSheet(atlas) and 1 or 0
  -- Walking never bobs the head: every walk frame uses its set's frame-0 collar seat.
  if type(bodyFrame) == 'string' then
    if bodyFrame:find('^walk_right') then
      return atlas:getHeadOffset('walk_right_0') + extra
    elseif bodyFrame:find('^walk_forward') then
      return atlas:getHeadOffset('walk_forward_0') + extra
    end
  end
  return atlas:getHeadOffset(bodyFrame) + extra
end

function Renderer:drawPlayer(player, camera)
  local width = player.width
  local height = player.height
  local centerX = player.x - camera.x
  local centerY = player.y - camera.y
  local legacy = self.atlas.layout == 'legacy'
  local sizeMultiplier = player.hasVitaminGummies and 1.25 or 1
  local scale = (legacy and 2 or PLAYER_SPRITE_SCALE) * sizeMultiplier
  local spriteSize = legacy and width * sizeMultiplier or self.atlas.frameSize * scale
  local drawX, drawY
  if legacy then
    drawX = math.floor(centerX - spriteSize / 2)
    drawY = math.floor(centerY + height / 2 - height * sizeMultiplier)
  else
    drawX = math.floor(centerX - spriteSize / 2)
    drawY = math.floor(centerY + PLAYER_FEET_OFFSET - PLAYER_FEET_ROW * scale)
  end
  local facingLeft = player.facing == 'left'
  -- The Sky's angel costumes (matthew_angel.png, stella_angel.png; the old
  -- character_001_matthew-angel.png too) float and bob.
  local skyForm = self.atlas and self.atlas.imagePath
    and string.find(self.atlas.imagePath, 'angel', 1, true)

  if skyForm then
    local bobAmplitude = 2.4
    local bobSpeed = 4.2
    drawY = snap(drawY + math.sin(love.timer.getTime() * bobSpeed) * bobAmplitude)
  end

  local groundY = centerY + (legacy and height / 2 or PLAYER_FEET_OFFSET)
  if not player.ghostAlpha then -- not for the Hand Mirror clone
    Renderer.drawPlayerGlow(centerX, centerY)
  end
  love.graphics.setColor(0, 0, 0, 0.22)
  -- Matthew's shadow sits 1 sprite pixel higher than the feet line.
  local shadowY = isMatthewSheet(self.atlas) and (groundY - scale / sizeMultiplier) or groundY
  love.graphics.ellipse('fill', snap(centerX), snap(shadowY), 20 * sizeMultiplier, 5)

  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  -- A negative scale mirrors around the draw point, so shift mirrored sprites
  -- one sprite width to keep their center in the same place.
  local function mirrorX(mirrored)
    return mirrored and -scale or scale, mirrored and drawX + spriteSize or drawX
  end

  local alpha = player.ghostAlpha or 1 -- the Hand Mirror clone is a see-through proxy
  local tint = player.ghostTint or { 1, 1, 1 }
  local pose, flash, shape
  if player.getPose then
    pose, flash, shape = player:getPose()
  end
  -- The invulnerability blink waits until the hurt / death pose is over, so it
  -- can't hide the flashes.
  if not pose and player.damageInvulnerabilityTimer > 0
      and math.floor(player.damageInvulnerabilityTimer * PLAYER_BLINK_RATE) % 2 == 0 then
    alpha = 0.35
  end
  love.graphics.setColor(tint[1], tint[2], tint[3], alpha)

  local previousShader = love.graphics.getShader()
  local flashColor = flash and PLAYER_FLASH_COLORS[flash]
  if flashColor then
    if self.playerFlashShader then
      self.playerFlashShader:send('flashColor', flashColor)
      self.playerFlashShader:send('flashAmount', 0.75)
      love.graphics.setShader(self.playerFlashShader)
    else
      love.graphics.setColor(flashColor[1], flashColor[2], flashColor[3], alpha)
    end
  end

  -- Full-body hurt / death art replaces head, body and every overlay. It is
  -- anchored at its feet on the walking feet line, so a hurt stretch / squish
  -- grows from the floor. `draw` is PixelGrid.raw.draw: the fractional factors
  -- are not rounded to whole scales.
  local full = self.atlas:getFullBodyFrame(pose)
  if full then
    draw(self.atlas.image, full.quad, snap(centerX), snap(groundY), 0,
      scale * (shape and shape.x or 1), scale * (shape and shape.y or 1),
      full.w / 2, full.feetRow)
    love.graphics.setShader(previousShader)
    love.graphics.setColor(1, 1, 1, 1)
    return
  end

  -- Costume overlays only fit Matthew's own sheet, not Stella's or the angel form.
  local costumable = not skyForm and self.atlas.imagePath
    and string.find(self.atlas.imagePath, 'matthew', 1, true) ~= nil
  local bodyFrame, headFrame = player:getBodyFrame(), player:getHeadFrame()
  if player.shootBlinkTimer > 0 then
    headFrame = SHOOT_BLINK_FRAME[headFrame] or headFrame
  end
  -- The 30x28 head is seated on the 17px body so they overlap ~3px at the
  -- collar; the offset (in sprite pixels) scales with the draw scale and
  -- follows the body pose so the head bobs with the walk (front/back only:
  -- walking sideways the head holds still, see steadyHeadOffset).
  local headY = drawY + snap(steadyHeadOffset(self.atlas, bodyFrame) * scale)

  -- Charging the Fire Extinguisher: the body trembles (1 px at most), the head harder.
  local shakeHeadX, shakeHeadY = 0, 0
  local charge = player.foamCharge
  if charge then
    local tick = math.floor(love.timer.getTime() * 30)
    local function jitter(seed, reach)
      return math.floor(math.sin(tick * seed) * reach + 0.5)
    end
    local bodyShake = jitter(12.9, charge)
    drawX = drawX + bodyShake
    shakeHeadX = jitter(78.2, 4 * charge)
    shakeHeadY = jitter(39.4, 3 * charge)
    headY = headY + shakeHeadY
  end
  -- Firing it: stepped squash-and-stretch recoil, anchored at his feet.
  local recoil = player.foamRecoilStep and FOAM_RECOIL[player.foamRecoilStep]
  if recoil then
    love.graphics.push()
    rawTranslate(snap(centerX), snap(groundY))
    rawScale(recoil[1], recoil[2])
    rawTranslate(-snap(centerX), -snap(groundY))
  end

  -- Picking up an item: stepped squash and stretch, also anchored at his feet.
  local pickupShape
  if player.isPickingUp and player:isPickingUp() then
    pickupShape = Renderer.PICKUP_SQUASH_STEPS[
      math.floor(player.pickupTime * Renderer.PICKUP_STEP_FPS) + 1]
  end
  if pickupShape then
    love.graphics.push()
    rawTranslate(snap(centerX), snap(groundY))
    rawScale(pickupShape[1], pickupShape[2])
    rawTranslate(-snap(centerX), -snap(groundY))
  end

  -- Only the side-view body mirrors; front/back bodies are drawn as-is.
  -- The sideways body is mirrored by the way he WALKS (walkFacing), not by the aim, so
  -- walking right while shooting left keeps the body walking forward. (Legacy sheets
  -- keep the old facing-based mirror.)
  local bodyMirrored
  if legacy then
    bodyMirrored = facingLeft
  else
    bodyMirrored = bodyFrame:find('^walk_right') ~= nil and player.walkFacing == 'left'
  end
  local bodyScaleX, bodyX = mirrorX(bodyMirrored)
  self:drawFrame(bodyFrame, bodyX, drawY, bodyScaleX, scale)
  if costumable then
    self:drawCostumeOverlays(player, bodyFrame, bodyX, drawY, bodyScaleX, scale)
  end
  -- Fire Extinguisher burst (firefoam.lua sets foamBurstDirection): Matthew's mouth is
  -- open, front frame for down, side frame for left/right. Up keeps the back head.
  local foaming = player.foamBurstDirection
  local headScaleX, headX = mirrorX(legacy and facingLeft or player:isHeadMirrored())
  headX = headX + shakeHeadX
  local mouthOpen = costumable and not legacy and self.mouthOpenImage and foaming
    and foaming ~= 'up' and not player:isDead() and not player.pickupItem
  if mouthOpen then
    local side = foaming == 'left' or foaming == 'right'
    local mouthScaleX, mouthX = mirrorX(foaming == 'left')
    draw(self.mouthOpenImage,
      side and self.mouthOpenQuads.side or self.mouthOpenQuads.front,
      snap(mouthX), snap(headY), 0, mouthScaleX, scale)
  else
    local cyborgFrame
    if costumable and player.hasCyborg
        and headFrame ~= 'pickup_head' and headFrame ~= 'hurt_head' and headFrame ~= 'death_head' then
      if headFrame == 'head_forward' then
        cyborgFrame = 1
      elseif headFrame == 'head_forward_blink' then
        cyborgFrame = 2
      elseif headFrame == 'head_right' and not player:isHeadMirrored() then
        cyborgFrame = 3
      elseif headFrame == 'head_right_blink' and not player:isHeadMirrored() then
        cyborgFrame = 4
      end
    end
    if cyborgFrame and self.cyborgHeadImage then
      draw(self.cyborgHeadImage, self.cyborgHeadQuads[cyborgFrame],
        snap(headX), snap(headY), 0, headScaleX, scale)
    else
      self:drawFrame(headFrame, headX, headY, headScaleX, scale)
    end
    if costumable then
      self:drawCostumeOverlays(player, headFrame, headX, headY, headScaleX, scale)
    end
  end
  if costumable and player.hasColdSweat then -- over the head, under the horns
    local head = self.atlas:getFrame(headFrame)
    if head then
      local _, _, _, cellHeight = head.quad:getViewport()
      self:drawColdSweat(headFrame, drawX + spriteSize / 2 + shakeHeadX,
        headY + cellHeight * scale / 2, headScaleX < 0, sizeMultiplier)
    end
  end
  if self.atlas.imagePath
      and string.find(self.atlas.imagePath, 'stella', 1, true) then -- hair stays on her angel form
    local head = self.atlas:getFrame(headFrame)
    if head then
      local _, _, cellWidth, cellHeight = head.quad:getViewport()
      self:drawStellaHair(headFrame, drawX + spriteSize / 2 + shakeHeadX,
        headY + cellHeight * scale / 2, headScaleX < 0, sizeMultiplier)
    end
  end
  if costumable and player.hasCultistOath then
    local head = self.atlas:getFrame(headFrame)
    if head then
      local _, _, cellWidth, cellHeight = head.quad:getViewport()
      self:drawBloodHorns(
        player.cultistRage,
        headFrame,
        drawX + spriteSize / 2 + shakeHeadX,
        headY + cellHeight * scale / 2,
        headScaleX < 0,
        sizeMultiplier
      )
    end
  end

  if pickupShape then
    love.graphics.pop()
  end
  if recoil then
    love.graphics.pop()
  end
  love.graphics.setShader(previousShader) -- the flash never tints the held item

  local pickupItem = player.pickupItem
  if pickupItem and pickupItem.image and not legacy then
    -- Collected item floats centered above the (scaled) head and bobs gently.
    local image = pickupItem.image
    local itemScale = snapScale(math.min(scale, 16 * scale / math.max(image:getWidth(), image:getHeight())))
    local bob = math.sin(love.timer.getTime() * 5) * (scale)
    -- head art starts on row 4 of its cell (grid sheet) or row 2 (strip)
    local headTop = headY + (self.atlas.layout == 'grid' and 4 or 2) * scale
    if pickupShape then -- the item rides the squashed / stretched head
      headTop = groundY + (headTop - groundY) * pickupShape[2]
    end
    local itemX = centerX - image:getWidth() * itemScale / 2
    local itemY = headTop - image:getHeight() * itemScale - 3 * scale + bob
    love.graphics.draw(image, snap(itemX), snap(itemY), 0, itemScale, itemScale)
  end

  love.graphics.setColor(1, 1, 1, 1)
end

-- True while a full-body hurt / death pose is on screen, so held items hide.
function Renderer:showsFullBody(player)
  local pose = player.getPose and player:getPose()
  return self.atlas:getFullBodyFrame(pose) ~= nil
end

-- Draws the held Remote with the exact collectible sprite. Resting in the hand
-- between swings, sweeping an arc while a swing is active. Once empowered (30 hits)
-- it gets a slightly yellow tint plus a pulsing additive glow.
function Renderer:drawRemote(player, camera, remote, image)
  if not image then
    return
  end

  local time = love.timer.getTime()
  local playerX = player.x - camera.x
  local playerY = player.y - camera.y
  local swing = remote:getActiveSwing()
  local angle, handX, handY

  if swing then
    local progress = math.min(1, swing.elapsed / swing.duration)
    local eased = 1 - (1 - progress) * (1 - progress)
    local aim = math.atan2(swing.dirY, swing.dirX)
    angle = aim + math.pi / 2 + (-1 + 2 * eased) * REMOTE_SWING_SWEEP
    handX = playerX + swing.dirX * 16
    handY = playerY + 6 + swing.dirY * 12

    -- Faint slash arc that follows the blade.
    love.graphics.setLineWidth(3)
    if remote.empowered then
      love.graphics.setColor(1, 0.92, 0.4, 0.5 * (1 - progress))
    else
      love.graphics.setColor(1, 1, 1, 0.4 * (1 - progress))
    end
    love.graphics.arc(
      'line', 'open', playerX, playerY - 8, remote.REACH * 0.8,
      aim - remote.ARC_HALF, aim - remote.ARC_HALF + 2 * remote.ARC_HALF * eased
    )
    love.graphics.setLineWidth(1)
  else
    local rest = REMOTE_REST[player.facing] or REMOTE_REST.down
    angle = rest.angle
    handX = playerX + rest.x
    handY = playerY + rest.y
  end

  angle = angle + REMOTE_SPRITE_ANGLE
  local originX, originY = image:getWidth() / 2, image:getHeight()
  local drawX, drawY = snap(handX), snap(handY)

  if remote.empowered then
    love.graphics.setColor(1, 0.93, 0.5, 1) -- slightly yellow tint
  else
    love.graphics.setColor(1, 1, 1, 1)
  end
  love.graphics.draw(image, drawX, drawY, angle, REMOTE_HELD_SCALE, REMOTE_HELD_SCALE, originX, originY)

  if remote.empowered then
    local pulse = 0.5 + 0.5 * math.sin(time * 6)
    love.graphics.setBlendMode('add')
    love.graphics.setColor(1, 0.9, 0.3, 0.18 + 0.14 * pulse)
    love.graphics.draw(image, drawX, drawY, angle, REMOTE_HELD_SCALE, REMOTE_HELD_SCALE, originX, originY)
    love.graphics.setBlendMode('alpha')
  end
  love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawTeddyBear(image, bear, camera)
  local x, y = snap(bear.x - camera.x), snap(bear.y - camera.y)
  love.graphics.setColor(0, 0, 0, 0.25)
  love.graphics.ellipse('fill', x, snap(bear.shadowY - camera.y), 12, 4)
  if bear.flash > 0 then
    love.graphics.setColor(1, 1, 1, 0.8 * math.min(1, bear.flash / 0.12))
    love.graphics.circle('fill', x, y, 22)
  end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(image, x, y, 0, 1.3, 1.3, 16, 16)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Playdough Shotgun at Matthew's hip, pointing the way he aims. main.lua calls this
-- before drawPlayer (behind = true: only while aiming up) and after it (the rest).
function Renderer:drawHeldShotgun(player, camera, behind)
  local image = self.shotgunImage
  if not image or not player:hasEvolution('playdough_shotgun') or player.pickupItem
      or player:isDead() or player.foamEquipped or self:showsFullBody(player) then
    return
  end
  -- The head now rests facing front, so the gun follows the aim only while attacking
  -- and otherwise the way Matthew last moved or aimed.
  local aim = ((player.shootHeadTimer or 0) > 0 and player.headDirection)
    or player.facing or 'down'
  local direction = FOAM_DIRECTIONS[aim] or FOAM_DIRECTIONS.down
  if (aim == 'up') ~= behind then
    return
  end
  local hold = SHOTGUN_HOLD[aim] or SHOTGUN_HOLD.down
  -- Mirrored, the barrel points right (angle 0); then it is turned toward the aim.
  local mirrored = direction.x >= 0
  local angle = math.atan2(direction.y, direction.x) + (mirrored and 0 or -math.pi)
  local alpha = player.ghostAlpha or 1
  if player.damageInvulnerabilityTimer > 0
      and math.floor(player.damageInvulnerabilityTimer * PLAYER_BLINK_RATE) % 2 == 0 then
    alpha = 0.35 -- blinks with Matthew
  end
  local width, height = image:getDimensions()
  love.graphics.setColor(1, 1, 1, alpha)
  love.graphics.draw(image, snap(player.x - camera.x + hold.x), snap(player.y - camera.y + hold.y),
    angle, mirrored and -1 or 1, 1, width / 2, height / 2)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Fire Extinguisher foam (fire_foam.png, vertical sheet; see FOAM_* above). The sheet's
-- "down" is the beam's forward. The stream is a textured strip that follows the beam's
-- bend; the 32x16 start cap sits in Matthew's mouth (rounded end back into the mouth) and
-- the 32x32 splash marks contact. beam.widthScale (1 -> 0 over the burst's last 0.15 s)
-- thins the cap and the stream. beam.beams holds one entry, or three with the shotgun.
function Renderer:drawFireFoam(player, camera, beam)
  if not player or not camera or not player.foamEquipped or not beam
      or not beam.beams or not self.foamImage then
    return
  end
  local widthScale = math.max(0, math.min(1, beam.widthScale or 1))
  if widthScale <= 0 then
    return
  end
  local mouthX, mouthY = self:foamMouthPosition(player, camera, beam.direction)
  local sheetWidth, sheetHeight = self.foamImage:getDimensions()
  local scale = FOAM_SCALE
  local frame = 1 + math.floor((beam.animationTime or 0) / FOAM_FRAME_TIME) % FOAM_BODY_FRAMES
  local u0, u1 = (frame - 1) * FOAM_CELL / sheetWidth, frame * FOAM_CELL / sheetWidth
  local halfWidth = FOAM_CELL * scale * widthScale / 2
  local capLength = FOAM_CAP_HEIGHT * scale
  local segment = FOAM_BODY_HEIGHT / 4 -- source px; four segments per animation tile
  local red, green, blue = 1, 1, 1
  if beam.fire then
    red, green, blue = 1, 0.48, 0.2
  end
  -- pixelgrid.lua rounds scales to whole numbers; the taper needs the real value.
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw

  for _, ray in ipairs(beam.beams) do
    local dirX, dirY = ray.dirX, ray.dirY
    local sideX, sideY = -dirY, dirX
    -- The ray is measured from Matthew's centre, the drawing starts at his mouth.
    local lead = (mouthX - (player.x - camera.x)) * dirX + (mouthY - (player.y - camera.y)) * dirY
    local length = math.max(capLength, ray.distance - lead)
    local reference = ray.reference
    local function point(s)
      local t, start = math.max(0, s + lead) / reference, math.max(0, lead) / reference
      local bend = ray.curve * (t * t - start * start)
      return mouthX + dirX * s + sideX * bend, mouthY + dirY * s + sideY * bend
    end
    -- Unit vector across the stream at distance s.
    local function across(s)
      local ax, ay = point(s - 4)
      local bx, by = point(s + 4)
      local tx, ty = bx - ax, by - ay
      local size = math.sqrt(tx * tx + ty * ty)
      return -ty / size, tx / size
    end

    local vertices = {}
    local position, index = capLength, 0
    while position < length do
      local height = math.min(segment * scale, length - position)
      local v0 = (index % 4) * segment / sheetHeight
      local v1 = v0 + height / scale / sheetHeight
      local ax, ay = point(position)
      local bx, by = point(position + height)
      local anx, any = across(position)
      local bnx, bny = across(position + height)
      local corners = {
        { ax + anx * halfWidth, ay + any * halfWidth, u0, v0 },
        { ax - anx * halfWidth, ay - any * halfWidth, u1, v0 },
        { bx - bnx * halfWidth, by - bny * halfWidth, u1, v1 },
        { bx + bnx * halfWidth, by + bny * halfWidth, u0, v1 },
      }
      for _, corner in ipairs({ 1, 2, 3, 1, 3, 4 }) do
        vertices[#vertices + 1] = corners[corner]
      end
      position, index = position + height, index + 1
    end

    love.graphics.setColor(red, green, blue, 1)
    if #vertices > 0 then
      local mesh = love.graphics.newMesh(vertices, 'triangles', 'stream')
      mesh:setTexture(self.foamImage)
      love.graphics.draw(mesh)
      mesh:release()
    end
    -- Start cap, drawn over the stream's first pixels: its flat bottom edge leads forward.
    local angle = math.atan2(dirY, dirX) - math.pi / 2
    draw(self.foamImage, self.foamCapQuad, mouthX, mouthY, angle,
      scale * widthScale, scale, FOAM_CELL / 2, 0)
    if ray.contact then
      local endX, endY = point(length)
      love.graphics.draw(self.foamImage, self.foamContactQuad, endX, endY, angle,
        scale, scale, FOAM_CELL / 2, FOAM_CELL / 2)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

-- Compact curved charge meter at Matthew's upper right. Flashes when full.
function Renderer:drawFoamCharge(player, camera, progress)
  if not progress or progress <= 0 or player:isDead() then
    return
  end
  local x, y = snap(player.x - camera.x + 26), snap(player.y - camera.y - 30)
  local radius, bottom, top = 16, math.rad(62), math.rad(-62)
  local previousWidth = love.graphics.getLineWidth()
  love.graphics.setLineWidth(8)
  love.graphics.setColor(0.05, 0.04, 0.06, 0.85)
  love.graphics.arc('line', 'open', x, y, radius, top - 0.08, bottom + 0.08, 16)
  local full = progress >= 1
  if full and math.floor(love.timer.getTime() * 14) % 2 == 0 then
    love.graphics.setColor(1, 1, 1, 1)
  elseif full then
    love.graphics.setColor(1, 0.82, 0.2, 1)
  else
    love.graphics.setColor(0.86, 0.9, 0.95, 1)
  end
  love.graphics.setLineWidth(4)
  love.graphics.arc('line', 'open', x, y, radius, bottom, bottom + (top - bottom) * progress, 16)
  love.graphics.setLineWidth(previousWidth)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Where the foam leaves Matthew's mouth, in screen pixels. Same head placement as
-- drawPlayer; FOAM_MOUTH is in head-cell pixels (32x32 cells).
function Renderer:foamMouthPosition(player, camera, directionName)
  local point = FOAM_MOUTH[directionName] or FOAM_MOUTH.down
  if self.atlas.layout == 'legacy' then
    return player.x - camera.x + (point[1] - 16) * 2, player.y - camera.y - 24
  end
  local scale = PLAYER_SPRITE_SCALE
  local spriteSize = self.atlas.frameSize * scale
  local drawX = math.floor(player.x - camera.x - spriteSize / 2)
  local drawY = math.floor(player.y - camera.y + PLAYER_FEET_OFFSET - PLAYER_FEET_ROW * scale)
  if self.atlas.imagePath and string.find(self.atlas.imagePath, 'angel', 1, true) then
    drawY = snap(drawY + math.sin(love.timer.getTime() * 4.2) * 2.4) -- the Sky form bobs
  end
  local headY = drawY + snap(steadyHeadOffset(self.atlas, player:getBodyFrame()) * scale)
  local cellScale = spriteSize / FOAM_CELL
  return drawX + point[1] * cellScale, headY + point[2] * cellScale
end

local KNIFE_SPRITE_TILT = math.rad(25) -- kitchen_knife.png leans ~-25 degrees (up-left)

-- Draws the size-tier drop from the sweat atlas (row 1) at 2x, centred. Returns false when
-- the atlas is missing so the caller can use the old single-frame sweat art.
function Renderer:drawSweatTier(projectile, camera)
  if not self.sweatAtlasImage then
    return false
  end
  local tier = math.max(1, math.min(5, math.floor(tonumber(projectile.tier) or 3)))
  local scale = 2 * (projectile.sizeMultiplier or 1)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  draw(self.sweatAtlasImage, self.sweatTierQuads[tier],
    snap(projectile.x - camera.x), snap(projectile.y - camera.y),
    0, scale, scale, self.sweatCellWidth / 2, self.sweatCellHeight / 2)
  return true
end

function Renderer:drawSweatProjectile(projectile, camera)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  local size = projectile.sizeMultiplier or 1
  local floorOffset = require('sweat_projectile').FLOOR_OFFSET
  -- Ground shadow: shots spawn ~22px above the feet, so drop it below the drop.
  if self.sweatShadowImage then
    local tier = math.max(1, math.min(5, math.floor(tonumber(projectile.tier) or 3)))
    local shadowScale = (tier >= 4 and 2 or 1) * size
    local shadowWidth, shadowHeight = self.sweatShadowImage:getDimensions()
    love.graphics.setColor(1, 1, 1, 0.28)
    draw(self.sweatShadowImage,
      snap(projectile.x - camera.x), snap(projectile.y - camera.y + floorOffset),
      0, shadowScale, shadowScale, shadowWidth / 2, shadowHeight / 2)
    love.graphics.setColor(1, 1, 1, 1)
  end
  -- The end-of-range drop: everything below is drawn lower, onto the shadow.
  local fall = floorOffset - (projectile.z or floorOffset)
  if fall > 0 then
    camera = { x = camera.x, y = camera.y - fall }
  end
  if projectile.metal then
    if self.metalSweatImage then
      love.graphics.setColor(1, 1, 1, 1)
      local image = self.metalSweatImage
      draw(image, snap(projectile.x - camera.x), snap(projectile.y - camera.y),
        0, 2 * size, 2 * size, image:getWidth() / 2, image:getHeight() / 2)
    else
      love.graphics.setColor(0.68, 0.74, 0.8, 1)
      if not self:drawSweatTier(projectile, camera) then
        local image = self.sweatImage
        draw(image, snap(projectile.x - camera.x), snap(projectile.y - camera.y),
          0, 2 * size, 2 * size, image:getWidth() / 2, image:getHeight() / 2)
      end
    end
    love.graphics.setColor(1, 1, 1, 1)
    return
  end
  if projectile.knife and self.knifeImage then -- Kitchen Knife: blade along the flight, 1x
    -- The sprite's blade points up, tilted ~25 degrees up-left (-0.44 rad), so add
    -- KNIFE_SPRITE_TILT back; aimX/aimY follow homing curves too.
    local angle = projectile.angle or 0
    if projectile.aimX and projectile.aimY then
      angle = math.atan2(projectile.aimY, projectile.aimX)
    end
    love.graphics.setColor(1, 1, 1, 1)
    if projectile.homing then
      love.graphics.setColor(0.72, 0.38, 1, 1)
    end
    love.graphics.draw(self.knifeImage, snap(projectile.x - camera.x),
      snap(projectile.y - camera.y), angle + math.pi / 2 + KNIFE_SPRITE_TILT, 1, 1,
      self.knifeImage:getWidth() / 2, self.knifeImage:getHeight() / 2)
    love.graphics.setColor(1, 1, 1, 1)
    return
  end
  if projectile.scythe and self.scytheImage then -- Scythe: spins in flight, 1x
    if projectile.homing then
      love.graphics.setColor(0.72, 0.38, 1, 1)
    elseif projectile.sticky then
      love.graphics.setColor(0.9, 0.6, 0.25, 1)
    else
      love.graphics.setColor(1, 1, 1, 1)
    end
    love.graphics.draw(self.scytheImage, snap(projectile.x - camera.x),
      snap(projectile.y - camera.y), projectile.spin or 0, 1, 1, 16, 16)
    love.graphics.setColor(1, 1, 1, 1)
    return
  end
  -- `image` is a variant's own dedicated art; nil means the plain drop, which is drawn
  -- from the size-tier row of the sweat atlas (or the old sweat_attack.png).
  local image = projectile.fire and self.fireSweatImage or nil
  love.graphics.setColor(1, 1, 1, 1)
  if projectile.blood then -- Cultist Oath's Floor Rage, over the normal and fire art
    image = self.bloodSweatImage
    if projectile.homing then
      love.graphics.setColor(0.72, 0.38, 1, 1)
    elseif not self.bloodSweatImage then
      love.graphics.setColor(0.8, 0.08, 0.08, 1)
    end
  elseif projectile.homing then -- Unlit Candle: purple, over the normal and fire art
    if self.homingSweatImage then
      image = self.homingSweatImage
    else
      love.graphics.setColor(0.72, 0.38, 1, 1)
    end
  end
  if projectile.sticky then
    if self.stickySweatImage then
      image = self.stickySweatImage
    else
      love.graphics.setColor(0.9, 0.6, 0.25, 1) -- no caramel art found: tint the sweat
    end
  end
  if not image then
    if self:drawSweatTier(projectile, camera) then
      love.graphics.setColor(1, 1, 1, 1)
      return
    end
    image = self.sweatImage
  end
  draw(
    image,
    snap(projectile.x - camera.x),
    snap(projectile.y - camera.y),
    0,
    2 * size,
    2 * size,
    image:getWidth() / 2,
    image:getHeight() / 2
  )
end

function Renderer:drawSweatSplash(splash, camera)
  if self.sweatAtlasImage then
    -- Row 2 of the atlas: one frame per fifth of the splash, whole 2x scale, no fade.
    local frame = require('sweat_projectile').getSplashFrame(splash, #self.sweatSplashQuads)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(self.sweatAtlasImage, self.sweatSplashQuads[frame],
      snap(splash.x - camera.x), snap(splash.y - camera.y),
      0, 2, 2, self.sweatCellWidth / 2, self.sweatCellHeight / 2)
    return
  end
  local progress = math.max(0, 1 - splash.elapsed / 0.13)
  local scale = snapScale(2 + progress)
  love.graphics.setColor(1, 1, 1, progress)
  love.graphics.draw(
    self.sweatSplashImage,
    math.floor(splash.x - camera.x),
    math.floor(splash.y - camera.y),
    0,
    scale,
    scale,
    self.sweatSplashImage:getWidth() / 2,
    self.sweatSplashImage:getHeight() / 2
  )
  love.graphics.setColor(1, 1, 1, 1)
end

-- (centerX, centerY) is the middle of the head cell on screen.
function Renderer:drawStellaHair(headFrame, centerX, centerY, mirrored, sizeMultiplier)
  local frame = STELLA_HAIR_BY_HEAD[headFrame]
  if not frame or not self.stellaHairImage then
    return
  end
  local scale = STELLA_HAIR_SCALE * (sizeMultiplier or 1)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  draw(self.stellaHairImage, self.stellaHairQuads[frame],
    snap(centerX), snap(centerY), 0,
    mirrored and -scale or scale, scale,
    STELLA_HAIR_CELL / 2, STELLA_HAIR_CELL / 2)
end

-- Same frame mapping and centre as Stella's hair; 32 px cells at 2x.
function Renderer:drawColdSweat(headFrame, centerX, centerY, mirrored, sizeMultiplier)
  local frame = STELLA_HAIR_BY_HEAD[headFrame]
  if not frame or not self.coldSweatImage then
    return
  end
  local scale = PLAYER_SPRITE_SCALE * (sizeMultiplier or 1)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  draw(self.coldSweatImage, self.coldSweatQuads[frame],
    snap(centerX), snap(centerY), 0, mirrored and -scale or scale, scale, 16, 16)
end

function Renderer:drawBloodHorns(activated, headFrame, centerX, centerY, mirrored, sizeMultiplier)
  local frame = STELLA_HAIR_BY_HEAD[headFrame]
  local image = activated and self.bloodHornsActivatedImage or self.bloodHornsImage
  local quads = activated and self.bloodHornsActivatedQuads or self.bloodHornsQuads
  if not frame or not image then
    return
  end
  local scale = BLOOD_HORNS_SCALE * (sizeMultiplier or 1)
  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  draw(image, quads[frame],
    snap(centerX), snap(centerY), 0,
    mirrored and -scale or scale, scale,
    BLOOD_HORNS_CELL / 2, BLOOD_HORNS_CELL / 2)
end

-- Draws every active costume sheet with the SAME frame (and therefore the same
-- animation frame and facing) as the base sprite, on top of it.
function Renderer:drawCostumeOverlays(player, frameName, x, y, scaleX, scaleY)
  for _, costume in ipairs(COSTUMES) do
    local image = self.costumeImages[costume.evolution]
    -- getOverlayFrame accepts same-layout sheets and the older 832x32 strip
    -- costumes; 40x40 costume sheets are skipped until they are redrawn.
    if image and player:hasEvolution(costume.evolution) then
      local frame = self.atlas:getOverlayFrame(image, frameName)
      if frame then
        local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
        draw(image, frame.quad, snap(x), snap(y), 0, scaleX, scaleY)
      end
    end
  end
end

function Renderer:drawFrame(frameName, x, y, scaleX, scaleY)
  local frame = self.atlas:getFrame(frameName)
  if not frame then
    return
  end

  local draw = PixelGrid.raw and PixelGrid.raw.draw or love.graphics.draw
  draw(self.atlas.image, frame.quad, snap(x), snap(y), 0, scaleX, scaleY)
end

function Renderer:drawScreenFlash(flash, width, height)
  if not flash then
    return
  end
  if not width or not height then
    width, height = love.graphics.getDimensions()
  end
  local elapsed = math.max(0, math.min(flash.timer, flash.duration))
  local fadeInDuration = 0.08
  local alpha
  if elapsed < fadeInDuration then
    alpha = flash.alpha * elapsed / fadeInDuration
  else
    alpha = flash.alpha * (1 - (elapsed - fadeInDuration)
      / math.max(0.001, flash.duration - fadeInDuration))
  end
  local color = flash.color
  love.graphics.setColor(color[1], color[2], color[3], math.max(0, alpha))
  love.graphics.rectangle('fill', 0, 0, width, height)
  love.graphics.setColor(1, 1, 1, 1)
end

-- Floor transition, like Isaac's: black, a warm spotlight where Matthew walks in place,
-- and a five-floor strip where his head hops on to the next floor.
local TRANSITION_FLOORS = 5
local TRANSITION_NODE_SPACING, TRANSITION_STRIP_Y = 120, 130
local TRANSITION_WALK_FPS = 8
local TRANSITION_WALKER_SCALE = 4

function Renderer:drawTransitionWalker(centerX, feetY, time, alpha)
  local atlas = self.atlas
  local frames = {}
  for index = 1, 8 do
    local name = 'walk_right_' .. index
    if atlas:getFrame(name) then
      frames[#frames + 1] = name
    end
  end
  local bodyFrame = frames[math.floor(time * TRANSITION_WALK_FPS) % math.max(1, #frames) + 1]
    or 'walk_right_0'
  local scale = TRANSITION_WALKER_SCALE
  local size = atlas.frameSize * scale
  local x = math.floor(centerX - size / 2)
  local y = math.floor(feetY - PLAYER_FEET_ROW * scale)
  love.graphics.setColor(0, 0, 0, 0.55 * alpha)
  love.graphics.ellipse('fill', centerX, feetY, 44, 10)
  love.graphics.setColor(1, 1, 1, alpha)
  self:drawFrame(bodyFrame, x, y, scale, scale)
  self:drawFrame('head_right', x, y + snap(steadyHeadOffset(atlas, bodyFrame) * scale),
    scale, scale)
end

-- The head_forward cell at 2x, its bottom edge resting at `bottomY`.
function Renderer:drawTransitionHead(centerX, bottomY, alpha)
  local frame = self.atlas:getFrame('head_forward')
  if not frame then
    return
  end
  local _, _, cellWidth, cellHeight = frame.quad:getViewport()
  love.graphics.setColor(1, 1, 1, alpha)
  self:drawFrame('head_forward', centerX - cellWidth, bottomY - cellHeight * 2, 2, 2)
end

function Renderer:drawFloorTransition(timer, duration, floorName, targetIndex)
  local width, height = love.graphics.getDimensions()
  timer = timer or 0
  duration = math.max(0.5, duration or 2.4)
  local fade = math.min(0.45, duration * 0.25)
  local cover = math.min(1, timer / fade)
  love.graphics.setColor(0, 0, 0, cover)
  love.graphics.rectangle('fill', 0, 0, width, height)
  -- The scene appears once the room is gone, and leaves before the new floor cuts in.
  local alpha = math.max(0, math.min(1, (timer - fade) / 0.2, (duration - timer) / 0.25))
  if alpha <= 0 then
    love.graphics.setColor(1, 1, 1, 1)
    return
  end

  -- Spotlight: stacked faint circles, brightest in the middle.
  local centerX = math.floor(width / 2)
  local feetY = math.floor(height * 0.76)
  local lightY = feetY - 56
  for ring = 12, 1, -1 do
    love.graphics.setColor(1, 0.72, 0.38, 0.028 * alpha)
    love.graphics.circle('fill', centerX, lightY, 20 + ring * 13)
  end
  self:drawTransitionWalker(centerX, feetY, timer, alpha)

  -- Floor strip.
  local target = math.max(1, math.min(TRANSITION_FLOORS, targetIndex or 1))
  local previous = math.max(1, target - 1)
  local function nodeX(index)
    return centerX + (index - (TRANSITION_FLOORS + 1) / 2) * TRANSITION_NODE_SPACING
  end
  local stripY = TRANSITION_STRIP_Y
  love.graphics.setColor(0.42, 0.34, 0.26, alpha)
  love.graphics.rectangle('fill', nodeX(1), stripY - 2,
    nodeX(TRANSITION_FLOORS) - nodeX(1), 4)
  for index = 1, TRANSITION_FLOORS do
    if index <= target then
      love.graphics.setColor(0.95, 0.82, 0.55, alpha)
    else
      love.graphics.setColor(0.42, 0.34, 0.26, alpha)
    end
    love.graphics.rectangle('fill', nodeX(index) - 8, stripY - 8, 16, 16)
  end

  local hopStart = fade + 0.25
  local hopTime = math.max(0.3, math.min(0.8, duration - hopStart - 0.5))
  local progress = math.max(0, math.min(1, (timer - hopStart) / hopTime))
  local headX = nodeX(previous) + (nodeX(target) - nodeX(previous)) * progress
  local arc = 4 * progress * (1 - progress) * 48
  self:drawTransitionHead(math.floor(headX + 0.5), math.floor(stripY - 10 - arc + 0.5), alpha)

  love.graphics.setColor(0.95, 0.92, 0.82, alpha)
  love.graphics.setFont(self.floorIntroFont or self.bigFont)
  love.graphics.printf(floorName or 'ASCENDING', 0, stripY + 30, width, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

return Renderer
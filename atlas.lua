-- Character atlas data and LÖVE Quad creation.
--
-- Three sheet layouts are told apart by their pixel size:
--   grid   288 x 176  Matthew (characters_001_matthew.png): 32 x 32 cells in
--                     rows of heads / front walk / side walk / arms-up pickup,
--                     then the full-body hurt (32 x 48) and death (32 x 32) art.
--                     The side-walk row has 9 cells: walk_right_0 is the idle
--                     pose ONLY, walk_right_1..8 are the walk loop.
--          256 x 176  the previous Matthew sheet, still accepted (also used by
--                     costume / angel sheets not redrawn yet): 7 side cells,
--                     walk_right_0..6, where frame 0 is both idle and part of
--                     the loop.
--   strip  832 x 32   sheets not redrawn yet (Stella, the Sky's angel forms),
--                     described by characters_001_matthew.json.
--   legacy 40 x 40    anything else (the old angel grid).
---@diagnostic disable: undefined-global
local Json = require('json')

local STRIP_WIDTH, STRIP_HEIGHT = 832, 32
local FRAME_SIZE = 32
local DEFAULT_FRAME_SECONDS = 0.1
local GRID_HEIGHT = 176
local OLD_GRID_WIDTH, OLD_GRID_SIDE_FRAMES = 256, 7
local NEW_GRID_SIDE_FRAMES = 9 -- 288 px wide: idle + 8 walk frames

-- Number of side-walk cells for a grid-sized image, or nil if it is not a grid sheet.
local function gridSideFrameCount(width, height)
  if height ~= GRID_HEIGHT or width % FRAME_SIZE ~= 0 then
    return nil
  end
  if width == OLD_GRID_WIDTH then
    return OLD_GRID_SIDE_FRAMES
  end
  if width >= NEW_GRID_SIDE_FRAMES * FRAME_SIZE and width <= 16 * FRAME_SIZE then
    return width / FRAME_SIZE
  end
  return nil
end

-- Maps a new-sheet side frame name onto the old 7-frame side row (used when an
-- overlay sheet has not been redrawn yet). Old frame 0 was the idle pose.
local function oldSideName(name)
  local index = name:match('^walk_right_(%d+)$')
  index = index and tonumber(index)
  if index and index >= 1 then
    return 'walk_right_' .. ((index - 1) % OLD_GRID_SIDE_FRAMES)
  end
  return name
end

local function gridFrames(sideFrames)
  sideFrames = sideFrames or OLD_GRID_SIDE_FRAMES
  local frames = {}
  local function add(name, x, y, height, feetRow)
    frames[name] = {
      x = x, y = y, w = FRAME_SIZE, h = height or FRAME_SIZE,
      feetRow = feetRow, duration = DEFAULT_FRAME_SECONDS,
    }
  end
  local function row(rowIndex, names)
    for column, name in ipairs(names) do
      add(name, (column - 1) * FRAME_SIZE, rowIndex * FRAME_SIZE)
    end
  end
  -- The 7th head is the item-pickup face only.
  row(0, {
    'head_forward', 'head_forward_blink',
    'head_right', 'head_right_blink',
    'head_back', 'head_back_blink',
    'pickup_head',
  })
  for index = 0, 7 do add('walk_forward_' .. index, index * FRAME_SIZE, FRAME_SIZE) end
  for index = 0, sideFrames - 1 do
    add('walk_right_' .. index, index * FRAME_SIZE, 2 * FRAME_SIZE)
  end
  row(3, { 'pickup_1', 'pickup_2' })
  -- Full-body poses. feetRow = the row, inside the frame, just under the art's
  -- lowest pixel; the renderer stands that row where the walking feet are.
  add('hurt_full', 0, 128, 48, 44)
  add('death_full', 32, 144, 32, 31)
  -- The grid has no separate hurt / death heads (the full-body poses replace
  -- them); these keep a head on anything that draws head and body separately.
  frames.hurt_head = frames.head_forward
  frames.death_head = frames.head_forward
  return frames
end

-- Left-to-right order of the old strip; only used if the JSON cannot be read.
local function stripOrder()
  local order = {
    'head_forward', 'head_forward_blink',
    'head_right', 'head_right_blink',
    'head_back', 'head_back_blink',
    'pickup_head', 'hurt_head', 'death_head',
  }
  for index = 0, 7 do order[#order + 1] = 'walk_forward_' .. index end
  for index = 0, 6 do order[#order + 1] = 'walk_right_' .. index end
  order[#order + 1] = 'pickup_1'
  order[#order + 1] = 'pickup_2'
  return order
end

-- Old 40 x 40 grid (sky/angel form).
local function legacyFrames()
  local frames = {}
  local function add(name, x, y)
    frames[name] = { x = x, y = y, w = 40, h = 40, duration = DEFAULT_FRAME_SECONDS }
  end
  add('head_forward_1', 0, 0);   add('head_forward_blink', 40, 0)
  add('head_right_1', 80, 0);    add('head_right_blink', 120, 0)
  add('head_back_1', 160, 0);    add('head_back_blink', 200, 0)
  add('body_idle', 0, 40)
  for index = 0, 4 do add('walk_down_' .. index, 40 + index * 40, 40) end
  add('walk_right_0', 120, 80); add('walk_right_1', 160, 80); add('walk_right_2', 200, 80)
  add('walk_right_3', 0, 120);  add('walk_right_4', 40, 120)
  add('walk_right_5', 80, 120); add('walk_right_6', 120, 120)
  return frames
end

-- Strip frame name -> legacy frame name (poses the old sheet lacks fall back to
-- the closest plain frame).
local function legacyName(name)
  local walkIndex = name:match('^walk_forward_(%d+)$')
  if walkIndex then
    return 'walk_down_' .. (tonumber(walkIndex) % 5)
  end
  if name == 'head_forward' or name == 'head_right' or name == 'head_back'
      or name == 'hurt_head' or name == 'death_head' or name == 'pickup_head' then
    return (name == 'head_right' or name == 'head_back') and (name .. '_1') or 'head_forward_1'
  end
  if name == 'pickup_1' or name == 'pickup_2' then
    return 'body_idle'
  end
  return name
end

-- Row (in the 32 px cell) where each body pose's collar starts. The head is
-- pinned so its bottom edge overlaps the collar by HEAD_COLLAR_OVERLAP pixels.
local BODY_COLLAR_ROW = {
  walk_forward_3 = 12, walk_forward_7 = 12,
  walk_right_1 = 12, walk_right_4 = 12,
  pickup_1 = 11,
}
local DEFAULT_COLLAR_ROW = 10
local HEAD_BOTTOM_ROW = 30      -- strip heads end on row 30 (30x28, rows 2..29)
-- Grid heads are smaller (28x25, rows 4..28; blinking squashes them to 6..29).
local GRID_HEAD_BOTTOM_ROW = 29
local HEAD_COLLAR_OVERLAP = 3

local Atlas = {
  imagePath = 'resources/gfx/characters/characters_001_matthew.png',
  jsonPath = 'resources/gfx/characters_001_matthew.json',
  layout = 'grid',
  frameSize = FRAME_SIZE,
  stripFrames = nil,
  frames = nil,
  tags = {},
  -- Side-walk loop of the loaded sheet (inclusive frame indices). New 9-cell sheet:
  -- idle is walk_right_0 and the loop is 1..8. Every other sheet: 0..6.
  sideIdleFrame = 0,
  sideWalkFirst = 0,
  sideWalkLast = 6,
  oldGridFrames = nil,
}

function Atlas:loadStripData()
  if self.stripFrames then
    return
  end

  local frames, tags
  if love.filesystem.getInfo(self.jsonPath) then
    local contents = love.filesystem.read(self.jsonPath)
    local decoded, data = pcall(Json.decode, contents or '')
    if decoded and type(data) == 'table' and type(data.frames) == 'table' then
      frames = {}
      for name, entry in pairs(data.frames) do
        local rect = type(entry) == 'table' and entry.frame
        if type(rect) == 'table' then
          frames[name] = {
            x = rect.x, y = rect.y, w = rect.w, h = rect.h,
            duration = (tonumber(entry.duration) or DEFAULT_FRAME_SECONDS * 1000) / 1000,
          }
        end
      end
      tags = data.meta and data.meta.frameTags or {}
    else
      print('Character JSON could not be read: ' .. tostring(data))
    end
  else
    print('Missing character JSON, using built-in layout: ' .. self.jsonPath)
  end

  if not frames or next(frames) == nil then
    frames = {}
    for index, name in ipairs(stripOrder()) do
      frames[name] = {
        x = (index - 1) * FRAME_SIZE, y = 0, w = FRAME_SIZE, h = FRAME_SIZE,
        duration = DEFAULT_FRAME_SECONDS,
      }
    end
    tags = {}
  end

  self.stripFrames = frames
  self.tags = tags
end

local function buildQuads(frames, imageWidth, imageHeight)
  for _, frame in pairs(frames) do
    frame.quad = love.graphics.newQuad(
      frame.x, frame.y, frame.w, frame.h, imageWidth, imageHeight
    )
  end
end

function Atlas:load()
  self:loadStripData()
  self.image = love.graphics.newImage(self.imagePath)
  self.image:setFilter('nearest', 'nearest')
  local imageWidth, imageHeight = self.image:getDimensions()

  self.sideIdleFrame, self.sideWalkFirst, self.sideWalkLast = 0, 0, 6
  local sideFrames = gridSideFrameCount(imageWidth, imageHeight)
  if sideFrames then
    self.layout = 'grid'
    self.frames = gridFrames(sideFrames)
    self.frameSize = FRAME_SIZE
    if sideFrames >= NEW_GRID_SIDE_FRAMES then
      -- Frame 0 is the idle pose only; the walk loop never includes it.
      self.sideIdleFrame, self.sideWalkFirst, self.sideWalkLast = 0, 1, sideFrames - 1
    else
      self.sideIdleFrame, self.sideWalkFirst, self.sideWalkLast = 0, 0, sideFrames - 1
    end
  elseif imageWidth == STRIP_WIDTH and imageHeight == STRIP_HEIGHT then
    self.layout = 'strip'
    self.frames = self.stripFrames
    self.frameSize = FRAME_SIZE
  else
    self.layout = 'legacy'
    self.frames = legacyFrames()
    self.frameSize = 40
  end
  buildQuads(self.frames, imageWidth, imageHeight)

  -- Strip-sized costume sheets are still cut with strip quads over a grid sheet.
  buildQuads(self.stripFrames, STRIP_WIDTH, STRIP_HEIGHT)

  return self
end

-- Returns the frame for a grid / strip name, whatever sheet is loaded.
function Atlas:getFrame(name)
  if not self.frames then
    return nil
  end
  if self.layout == 'legacy' then
    return self.frames[legacyName(name)]
  end
  return self.frames[name]
end

-- The full-body frame ('hurt_full' / 'death_full'), or nil on sheets without one.
function Atlas:getFullBodyFrame(name)
  if self.layout ~= 'grid' or not name then
    return nil
  end
  return self.frames[name]
end

-- The quad to cut `name` out of an overlay (costume) sheet: either a sheet with
-- the loaded sheet's layout, or an 832 x 32 strip costume that has not been
-- redrawn for the grid. nil when the overlay fits neither.
function Atlas:getOverlayFrame(image, name)
  if self:matchesLayout(image) then
    return self:getFrame(name)
  end
  if self.layout == 'grid' and image then
    local width, height = image:getDimensions()
    if width == STRIP_WIDTH and height == STRIP_HEIGHT then
      return self.stripFrames[name] or self.stripFrames[oldSideName(name)]
    end
    -- Costume sheets still in the old 256 x 176 layout: same cells for heads, front
    -- walk and pickup; the side row is remapped onto its 7 old frames.
    if width == OLD_GRID_WIDTH and height == GRID_HEIGHT then
      if not self.oldGridFrames then
        self.oldGridFrames = gridFrames(OLD_GRID_SIDE_FRAMES)
        buildQuads(self.oldGridFrames, OLD_GRID_WIDTH, GRID_HEIGHT)
      end
      return self.oldGridFrames[oldSideName(name)]
    end
  end
  return nil
end

-- Vertical offset (in sprite pixels) that seats the head on a given body pose.
-- Legacy heads were drawn pre-aligned, so they need none.
function Atlas:getHeadOffset(bodyFrameName)
  if self.layout == 'legacy' then
    return 0
  end
  local collarRow = BODY_COLLAR_ROW[bodyFrameName] or DEFAULT_COLLAR_ROW
  local headBottom = self.layout == 'grid' and GRID_HEAD_BOTTOM_ROW or HEAD_BOTTOM_ROW
  return collarRow + HEAD_COLLAR_OVERLAP - headBottom
end

-- True when another sheet (a costume) shares this atlas's frame layout.
function Atlas:matchesLayout(image)
  if not image or not self.image then
    return false
  end
  local width, height = image:getDimensions()
  local atlasWidth, atlasHeight = self.image:getDimensions()
  return width == atlasWidth and height == atlasHeight
end

return Atlas
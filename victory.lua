-- The Victory Chest in the final boss room, and the "You escaped!" screen.
local Victory = {}
Victory.__index = Victory

local INPUT_DELAY = 0.8    -- ignores keys still held from the fight
local APPEAR_SECONDS = 0.8 -- the chest can't be used while it is appearing
local TOUCH_RADIUS, ARM_RADIUS = 56, 88

local function rgb(r, g, b, a)
  return { r / 255, g / 255, b / 255, a or 1 }
end
local CRIMSON = rgb(209, 36, 31)
local PAGE, CARD = rgb(209, 198, 194), rgb(237, 229, 211)

----------------------------------------------------------------------
-- Chest
----------------------------------------------------------------------

function Victory.newExit(x, y)
  return { x = x, y = y, age = 0, armed = false }
end

-- True when Matthew touches the chest. He has to have been clear of it first, so
-- standing in the middle of the room as the boss dies doesn't end the run.
function Victory.updateExit(exit, dt, player)
  exit.age = exit.age + dt
  local dx, dy = player.x - exit.x, player.y - exit.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance >= ARM_RADIUS then
    exit.armed = true
  end
  return exit.armed and exit.age >= APPEAR_SECONDS and distance <= TOUCH_RADIUS
end

function Victory.drawChest(exit, camera, font)
  local x = math.floor(exit.x - camera.x)
  local y = math.floor(exit.y - camera.y)
  local function box(color, left, top, width, height)
    love.graphics.setColor(color)
    love.graphics.rectangle('fill', x + left, y + top, width, height)
  end
  local outline, wood, lid = rgb(30, 16, 10), rgb(126, 72, 34), rgb(158, 94, 44)
  local gold, shine = rgb(236, 184, 52), rgb(255, 232, 140)
  box(rgb(0, 0, 0, 0.25), -44, 28, 88, 8)
  box(outline, -44, -32, 88, 64)
  box(lid, -40, -28, 80, 20)
  box(wood, -40, -4, 80, 32)
  box(gold, -40, -8, 80, 4)
  box(gold, -28, -28, 8, 56)
  box(gold, 20, -28, 8, 56)
  box(outline, -10, -14, 20, 24)
  box(gold, -6, -10, 12, 16)
  box(shine, -2, -6, 4, 8)
  local twinkle = math.floor(love.timer.getTime() * 3) % 2 == 0
  box(shine, twinkle and -52 or 48, -40, 4, 4)
  box(shine, twinkle and 40 or -44, -48, 4, 4)
  love.graphics.setFont(font)
  love.graphics.setColor(shine)
  love.graphics.printf('ESCAPE', x - 80, y - 74, 160, 'center')
  love.graphics.setColor(1, 1, 1, 1)
end

----------------------------------------------------------------------
-- Screen
----------------------------------------------------------------------

local BUTTONS = {
  { label = 'NEW RUN', action = 'new_run' },
  { label = 'MAIN MENU', action = 'main_menu' },
}

-- summary = { character, time, winStreak, items = { {image} },
-- unlocks = { {kind, text} }, warning }
function Victory.new(summary)
  return setmetatable({ summary = summary, selection = 1, age = 0, stick = 0 }, Victory)
end

function Victory:update(dt)
  self.age = self.age + dt
end

-- One notebook card in the middle of the canvas.
local CARD_WIDTH, CARD_HEIGHT = 460, 440
local PAPER = rgb(222, 216, 214) -- #ded8d6
local PAPER_SHADOW = rgb(184, 176, 174) -- #b8b0ae
local OUTLINE = rgb(55, 43, 45) -- #372b2d
local ITEMS_PER_ROW, ITEM_ROWS, ITEM_CELL = 11, 2, 36

local function cardOrigin()
  local width, height = love.graphics.getDimensions()
  return math.floor((width - CARD_WIDTH) / 2), math.floor((height - CARD_HEIGHT) / 2)
end

local function buttonRect(index)
  local left, top = cardOrigin()
  return left + (index == 1 and 38 or 242), top + 384, 180, 40
end

local function buttonAt(x, y)
  for index = 1, #BUTTONS do
    local left, top, width, height = buttonRect(index)
    if x >= left and x <= left + width and y >= top and y <= top + height then
      return index
    end
  end
end

function Victory:choose()
  if self.age >= INPUT_DELAY then
    return BUTTONS[self.selection].action
  end
end

function Victory:keypressed(key)
  if key == 'left' or key == 'a' or key == 'up' or key == 'w' then
    self.selection = 1
  elseif key == 'right' or key == 'd' or key == 'down' or key == 's' then
    self.selection = 2
  elseif key == 'return' or key == 'kpenter' or key == 'space' then
    return self:choose()
  elseif key == 'escape' then
    self.selection = 2
    return self:choose()
  end
end

function Victory:gamepadpressed(button)
  if button == 'dpleft' or button == 'dpup' then
    return self:keypressed('left')
  elseif button == 'dpright' or button == 'dpdown' then
    return self:keypressed('right')
  elseif button == 'a' or button == 'start' then
    return self:choose()
  end
end

function Victory:gamepadaxis(axis, value)
  if axis ~= 'leftx' then
    return
  end
  local direction = value < -0.6 and -1 or value > 0.6 and 1 or 0
  if direction ~= 0 and direction ~= self.stick then
    self.selection = direction < 0 and 1 or 2
  end
  self.stick = direction
end

function Victory:mousemoved(x, y)
  self.selection = buttonAt(x, y) or self.selection
end

function Victory:mousepressed(x, y)
  local index = buttonAt(x, y)
  if index then
    self.selection = index
    return self:choose()
  end
end

-- The new unlocks as short text: items and characters if there are any, else achievements.
local function unlockText(unlocks)
  local found = {}
  for _, unlock in ipairs(unlocks or {}) do
    if unlock.kind ~= 'achievement' then
      found[#found + 1] = unlock.text
    end
  end
  if #found == 0 then
    for _, unlock in ipairs(unlocks or {}) do
      found[#found + 1] = unlock.text
    end
  end
  if #found == 0 then
    return nil
  end
  local text = found[1]
  if #found > 1 then
    text = text .. '  (+' .. (#found - 1) .. ' more)'
  end
  return text
end

-- `fonts` = { title, big, small }; `background` is the menu's paper image (optional);
-- `art` is the renderer's Character Select sheet, for Matthew's portrait (optional).
function Victory:draw(fonts, background, art)
  local width, height = love.graphics.getDimensions()
  local summary = self.summary
  love.graphics.setColor(PAGE)
  love.graphics.rectangle('fill', 0, 0, width, height)
  if background then
    local imageWidth, imageHeight = background:getDimensions()
    local scale = math.max(width / imageWidth, height / imageHeight)
    scale = scale >= 1 and math.ceil(scale - 1e-9) or 1 / math.floor(1 / scale + 1e-9)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(background, math.floor((width - imageWidth * scale) / 2),
      math.floor((height - imageHeight * scale) / 2), 0, scale, scale)
  end

  local left, top = cardOrigin()
  love.graphics.setColor(PAPER_SHADOW)
  love.graphics.rectangle('fill', left, top + 8, CARD_WIDTH, CARD_HEIGHT, 8, 8)
  love.graphics.setColor(PAPER)
  love.graphics.rectangle('fill', left, top, CARD_WIDTH, CARD_HEIGHT, 8, 8)
  love.graphics.setColor(OUTLINE)
  love.graphics.setLineWidth(4)
  love.graphics.rectangle('line', left, top, CARD_WIDTH, CARD_HEIGHT, 8, 8)
  love.graphics.setLineWidth(1)

  local titleFont = fonts.title
  love.graphics.setFont(titleFont)
  love.graphics.setColor(CRIMSON)
  love.graphics.printf('YOU ESCAPED!', left, top + 16, CARD_WIDTH, 'center')

  local centerX = left + math.floor(CARD_WIDTH / 2)
  if art then
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(art.image, art.portrait, centerX - 48, top + 80, 0, 2, 2)
  end

  love.graphics.setFont(fonts.big)
  love.graphics.setColor(OUTLINE)
  local streak = summary.winStreak or 0
  local lines = {
    'Character: ' .. (summary.character or 'Matthew'),
    'Time: ' .. (summary.time or '0:00'),
    'Win Streak: ' .. streak,
  }
  for index, text in ipairs(lines) do
    love.graphics.printf(text, left, top + 180 + (index - 1) * 26, CARD_WIDTH, 'center')
  end

  local small = fonts.small
  local unlocked = unlockText(summary.unlocks)
  if unlocked then -- hidden when nothing new was unlocked
    love.graphics.setColor(PAPER_SHADOW)
    love.graphics.rectangle('fill', left + 30, top + 262, CARD_WIDTH - 60, 30, 6, 6)
    love.graphics.setFont(small)
    love.graphics.setColor(OUTLINE)
    love.graphics.printf(unlocked, left + 36, top + 262 + math.floor((30 - small:getHeight()) / 2),
      CARD_WIDTH - 72, 'center')
  end

  -- Collected items: icons only, up to two rows.
  local items = summary.items or {}
  local capacity = ITEMS_PER_ROW * ITEM_ROWS
  local shown = #items > capacity and capacity - 1 or #items
  local cells = shown + (shown < #items and 1 or 0)
  for index = 1, cells do
    local row = math.floor((index - 1) / ITEMS_PER_ROW)
    local inRow = math.min(ITEMS_PER_ROW, cells - row * ITEMS_PER_ROW)
    local x = centerX - math.floor(inRow * ITEM_CELL / 2) + ((index - 1) % ITEMS_PER_ROW) * ITEM_CELL + 2
    local y = top + 304 + row * ITEM_CELL
    local entry = index <= shown and items[index]
    if entry and entry.image then
      local imageWidth, imageHeight = entry.image:getDimensions()
      local scale = 32 / math.max(imageWidth, imageHeight)
      scale = scale >= 1 and math.floor(scale) or 1 / math.ceil(1 / scale - 1e-9)
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.draw(entry.image, x, y, 0, scale, scale)
    elseif not entry then
      love.graphics.setFont(small)
      love.graphics.setColor(OUTLINE)
      love.graphics.printf('+' .. (#items - shown), x, y + 8, 32, 'center')
    end
  end

  for index, button in ipairs(BUTTONS) do
    local x, buttonY, buttonWidth, buttonHeight = buttonRect(index)
    local selected = index == self.selection
    love.graphics.setColor(selected and CARD or PAPER_SHADOW)
    love.graphics.rectangle('fill', x, buttonY, buttonWidth, buttonHeight, 8, 8)
    love.graphics.setColor(OUTLINE)
    love.graphics.setLineWidth(selected and 4 or 2)
    love.graphics.rectangle('line', x, buttonY, buttonWidth, buttonHeight, 8, 8)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.big)
    love.graphics.setColor(selected and CRIMSON or OUTLINE)
    love.graphics.printf(button.label, x, buttonY + math.floor((buttonHeight - fonts.big:getHeight()) / 2),
      buttonWidth, 'center')
    if selected then
      love.graphics.setColor(OUTLINE)
      love.graphics.polygon('fill', x - 6, buttonY + 20, x - 22, buttonY + 11, x - 22, buttonY + 29)
    end
  end

  if summary.warning then
    love.graphics.setFont(small)
    love.graphics.setColor(CRIMSON)
    love.graphics.printf(summary.warning, 24, top + CARD_HEIGHT + 18, width - 48, 'center')
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Victory
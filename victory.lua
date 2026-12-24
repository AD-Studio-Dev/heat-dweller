-- The Victory Chest in the final boss room, and the "You escaped!" screen.
local Victory = {}
Victory.__index = Victory

local INPUT_DELAY = 0.8    -- ignores keys still held from the fight
local APPEAR_SECONDS = 0.8 -- the chest can't be used while it is appearing
local TOUCH_RADIUS, ARM_RADIUS = 56, 88

local function rgb(r, g, b, a)
  return { r / 255, g / 255, b / 255, a or 1 }
end
local INK, SOFT_INK, CRIMSON = rgb(8, 0, 0), rgb(59, 50, 44), rgb(209, 36, 31)
local PAGE, CARD, CARD_SHADE = rgb(209, 198, 194), rgb(237, 229, 211), rgb(207, 194, 173)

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

-- summary = { floorName, character, stats = { {label, value} }, items = { {name,
-- count, image} }, unlocks = { {kind, text} }, warning }
function Victory.new(summary)
  return setmetatable({ summary = summary, selection = 1, age = 0, stick = 0 }, Victory)
end

function Victory:update(dt)
  self.age = self.age + dt
end

local function buttonRect(index)
  local width = love.graphics.getWidth()
  return math.floor(width / 2) + (index == 1 and -300 or 40), 508, 260, 52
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

local function panel(x, y, width, height, title, font)
  love.graphics.setColor(0, 0, 0, 0.18)
  love.graphics.rectangle('fill', x + 6, y + 6, width, height, 8, 8)
  love.graphics.setColor(CARD)
  love.graphics.rectangle('fill', x, y, width, height, 8, 8)
  love.graphics.setColor(SOFT_INK)
  love.graphics.setLineWidth(4)
  love.graphics.rectangle('line', x, y, width, height, 8, 8)
  love.graphics.setLineWidth(1)
  love.graphics.setFont(font)
  love.graphics.setColor(CRIMSON)
  love.graphics.printf(title, x, y + 10, width, 'center')
end

-- `fonts` = { title, big, small }; `background` is the menu's paper image (optional).
function Victory:draw(fonts, background)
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

  love.graphics.setFont(fonts.title)
  love.graphics.setColor(CRIMSON)
  love.graphics.printf('YOU ESCAPED!', 0, 12, width, 'center')
  love.graphics.setFont(fonts.big)
  love.graphics.setColor(INK)
  love.graphics.printf('RUN COMPLETE - ' .. summary.floorName, 0, 84, width, 'center')

  local small = fonts.small
  local line = small:getHeight()
  local top, panelHeight = 120, 368
  local left = math.floor((width - 1008) / 2) -- panels 264 + 440 + 272, 16 px gaps

  -- Final stats
  panel(left, top, 264, panelHeight, 'FINAL STATS', fonts.big)
  love.graphics.setFont(small)
  for index, stat in ipairs(summary.stats) do
    local y = top + 52 + (index - 1) * 30
    love.graphics.setColor(SOFT_INK)
    love.graphics.print(stat[1], left + 16, y)
    love.graphics.setColor(INK)
    love.graphics.printf(stat[2], left + 16, y, 232, 'right')
  end

  -- Collected items, two columns
  local itemsX = left + 280
  panel(itemsX, top, 440, panelHeight, 'ITEMS COLLECTED', fonts.big)
  love.graphics.setFont(small)
  local rows, rowHeight = 8, 38
  local shown = #summary.items > rows * 2 and rows * 2 - 1 or #summary.items
  for index = 1, shown do
    local entry = summary.items[index]
    local x = itemsX + 12 + ((index - 1) % 2) * 214
    local y = top + 52 + math.floor((index - 1) / 2) * rowHeight
    love.graphics.setColor(CARD_SHADE)
    love.graphics.rectangle('fill', x, y, 36, 36, 4, 4)
    if entry.image then
      local imageWidth, imageHeight = entry.image:getDimensions()
      local scale = math.min(32 / imageWidth, 32 / imageHeight)
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.draw(entry.image, x + 2, y + 2, 0, scale, scale)
    end
    love.graphics.setColor(INK)
    local label = entry.name .. (entry.count > 1 and ' x' .. entry.count or '')
    local _, wrapped = small:getWrap(label, 160)
    local lines = math.min(2, math.max(1, #wrapped))
    love.graphics.printf(label, x + 44, y + math.floor((36 - lines * line) / 2), 160, 'left')
  end
  if shown < #summary.items then
    love.graphics.setColor(SOFT_INK)
    love.graphics.print('+' .. (#summary.items - shown) .. ' more',
      itemsX + 12 + 214, top + 52 + (rows - 1) * rowHeight + 8)
  elseif #summary.items == 0 then
    love.graphics.setColor(SOFT_INK)
    love.graphics.printf('No items this run.', itemsX, top + 80, 440, 'center')
  end

  -- New unlocks
  local unlockX = itemsX + 456
  panel(unlockX, top, 272, panelHeight, 'NEW UNLOCKS', fonts.big)
  love.graphics.setFont(small)
  local y, limit = top + 52, top + panelHeight - 32
  for index, unlock in ipairs(summary.unlocks) do
    local _, wrapped = small:getWrap(unlock.text, 240)
    local blockHeight = math.max(1, #wrapped) * line + 10
    if y + blockHeight > limit then
      love.graphics.setColor(SOFT_INK)
      love.graphics.print('+' .. (#summary.unlocks - index + 1) .. ' more', unlockX + 16, y)
      break
    end
    love.graphics.setColor(unlock.kind == 'achievement' and SOFT_INK or CRIMSON)
    love.graphics.printf(unlock.text, unlockX + 16, y, 240, 'left')
    y = y + blockHeight
  end
  if #summary.unlocks == 0 then
    love.graphics.setColor(SOFT_INK)
    love.graphics.printf('Nothing new this time.', unlockX, top + 80, 272, 'center')
  end

  if summary.warning then
    love.graphics.setColor(CRIMSON)
    love.graphics.printf(summary.warning, 24, 490, width - 48, 'center')
  end

  for index, button in ipairs(BUTTONS) do
    local x, buttonY, buttonWidth, buttonHeight = buttonRect(index)
    local selected = index == self.selection
    love.graphics.setColor(selected and CARD or CARD_SHADE)
    love.graphics.rectangle('fill', x, buttonY, buttonWidth, buttonHeight, 8, 8)
    love.graphics.setColor(SOFT_INK)
    love.graphics.setLineWidth(selected and 4 or 2)
    love.graphics.rectangle('line', x, buttonY, buttonWidth, buttonHeight, 8, 8)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.big)
    love.graphics.setColor(selected and CRIMSON or SOFT_INK)
    love.graphics.printf(button.label, x, buttonY + math.floor((buttonHeight - fonts.big:getHeight()) / 2),
      buttonWidth, 'center')
    if selected then
      love.graphics.setColor(INK)
      love.graphics.polygon('fill', x - 12, buttonY + 26, x - 30, buttonY + 16, x - 30, buttonY + 36)
    end
  end
  love.graphics.setColor(1, 1, 1, 1)
end

return Victory
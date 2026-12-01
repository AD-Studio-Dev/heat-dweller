-- Optional sound effects from resources/sfx/. Each name may be a .wav or an .ogg; a missing
-- or unreadable file is skipped and Sfx.play() just returns false.
---@diagnostic disable: undefined-global
local Sfx = {}

local FOLDER = 'resources/sfx/'
local EXTENSIONS = { '.wav', '.ogg' }
local COPIES = 3 -- taken in turn, so quick repeats overlap instead of cutting off

-- sound name -> file names (without extension) that are variants of it
local FILES = {
  dollar_pickup = { 'dollar_pickup' },
  flame_place = { 'flame_place' },
  flame_explode = { 'flame_explode' },
  oven_mitts_hiss = { 'moms_oven_mitts_hiss' },
  mr_buh_pop = { 'mr_buh_pop' },
  fart = { 'fart', 'fart_2', 'fart_3', 'fart_4', 'fart_5' },
}

local sounds = {} -- name -> list of loaded variants { copies = {...}, index = 0 }

local function loadVariant(file, register)
  for _, extension in ipairs(EXTENSIONS) do
    local path = FOLDER .. file .. extension
    if love.filesystem.getInfo(path) then
      local ok, source = pcall(love.audio.newSource, path, 'static')
      if ok and source then
        local copies = { register(source) }
        for index = 2, COPIES do
          copies[index] = register(source:clone())
        end
        return { copies = copies, index = 0 }
      end
      print('Could not load ' .. path .. ': ' .. tostring(source))
    end
  end
  return nil
end

-- `register(source)` applies the SFX volume setting and returns the source
-- (main.lua's registerSfxSource, so the volume slider reaches every copy).
function Sfx.load(register)
  sounds = {}
  for name, files in pairs(FILES) do
    local variants = {}
    for _, file in ipairs(files) do
      local variant = loadVariant(file, register)
      if variant then
        variants[#variants + 1] = variant
      end
    end
    if #variants > 0 then
      sounds[name] = variants
    else
      print('Optional sound effect not found: ' .. FOLDER .. name)
    end
  end
end

-- Plays a random variant of `name`. With lowPitch/highPitch the pitch is randomized.
function Sfx.play(name, lowPitch, highPitch)
  local variants = sounds[name]
  if not variants then
    return false
  end
  local variant = variants[math.random(#variants)]
  variant.index = variant.index % #variant.copies + 1
  local source = variant.copies[variant.index]
  source:stop()
  if lowPitch then
    source:setPitch(lowPitch + math.random() * ((highPitch or lowPitch) - lowPitch))
  end
  source:play()
  return true
end

return Sfx
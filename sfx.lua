-- Optional sound effects from resources/sfx/. Each name may be a .wav or an .ogg; a missing
-- or unreadable file is skipped and Sfx.play() just returns false.
---@diagnostic disable: undefined-global
local Sfx = {}

local FOLDER = 'resources/sfx/'
local EXTENSIONS = { '.wav', '.ogg' }
local COPIES = 3 -- taken in turn, so quick repeats overlap instead of cutting off
local sfxVolume = 1

-- sound name -> file names (without extension) that are variants of it
local FILES = {
  dollar_pickup = { 'dollar_pickup' },
  flame_place = { 'flame_place' },
  flame_explode = { 'flame_explode' },
  pop = { 'pop' },
  sweat_shoot = { 'sweat_shoot' },
  sweat_shoot_2 = { 'sweat_shoot_2' },
  sweat_shoot_3 = { 'sweat_shoot_3' },
  enemy_death_1 = { 'enemy_death_1' },
  enemy_death_2 = { 'enemy_death_2' },
  boss_death = { 'boss_death' },
  enter_item_room = { 'enter_item_room' },
  enter_secret_room = { 'enter_secret_room' },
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
  Sfx.setVolume(sfxVolume)
end

-- Plays a random variant of `name`. With lowPitch/highPitch the pitch is randomized.
function Sfx.play(name, lowPitch, highPitch, lowVolume, highVolume)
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
  local volume = lowVolume and lowVolume + math.random()
      * ((highVolume or lowVolume) - lowVolume) or 1
  source:setVolume(sfxVolume * volume)
  source:play()
  return true
end

function Sfx.setVolume(volume)
  sfxVolume = math.max(0, math.min(1, tonumber(volume) or 1))
  for _, variants in pairs(sounds) do
    for _, variant in ipairs(variants) do
      for _, source in ipairs(variant.copies) do
        source:setVolume(sfxVolume)
      end
    end
  end
end

function Sfx.isPlaying(name)
  for _, variant in ipairs(sounds[name] or {}) do
    for _, source in ipairs(variant.copies) do
      if source:isPlaying() then
        return true
      end
    end
  end
  return false
end

-- Ambient loops: one shared source each, so they never stack. They aren't registered
-- with the volume slider (that would override their own level); setLoop() applies it.
local LOOPS = {
  fly_buzz = { path = FOLDER .. 'fly_buzz.wav', volume = 0.14 },
}
local loops = {}

local function loopSource(name)
  local loop = loops[name]
  if loop == nil then
    loop = false -- missing or unreadable: tried once only
    local spec = LOOPS[name]
    if spec and love.filesystem.getInfo(spec.path) then
      local ok, source = pcall(love.audio.newSource, spec.path, 'static')
      if ok and source then
        source:setLooping(true)
        loop = { source = source, volume = spec.volume, playing = false }
      else
        print('Could not load ' .. spec.path .. ': ' .. tostring(source))
      end
    end
    loops[name] = loop
  end
  return loop or nil
end

-- Call every frame: plays the loop while `active`, stops it otherwise.
-- `sfxVolume` is the player's SFX volume setting (0-1).
function Sfx.setLoop(name, active, sfxVolume)
  local loop = loopSource(name)
  if not loop then
    return false
  end
  if active then
    loop.source:setVolume(loop.volume * (sfxVolume or 1))
    -- isPlaying() restarts it if something else paused or stopped all audio
    if not loop.playing or not loop.source:isPlaying() then
      loop.source:play()
      loop.playing = true
    end
  elseif loop.playing then
    loop.source:stop()
    loop.playing = false
  end
  return true
end

return Sfx
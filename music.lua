local Music = {}

function Music.loadOptionalLoop(path)
  if not love.filesystem.getInfo(path) then
    print('Optional music track not found: ' .. path)
    return nil
  end

  local loaded, source = pcall(love.audio.newSource, path, 'stream')
  if not loaded or not source then
    print('Optional music track failed to load (' .. path .. '): ' .. tostring(source))
    return nil
  end
  source:setLooping(true)
  source:setVolume(0)
  source:stop()
  return source
end

function Music:playTrack(source, restart)
  if not source then
    return false
  end
  if restart then
    source:seek(0)
  end
  source:play()
  return true
end

function Music:stopTrack(source)
  if not source then
    return false
  end
  source:stop()
  source:setVolume(0)
  return true
end

function Music:restartCurrentTrack(source, startPlayback)
  if not source then
    return false
  end
  source:stop()
  source:seek(0)
  if startPlayback then
    source:play()
  end
  return true
end

return Music

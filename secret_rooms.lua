-- Secret Rooms at runtime: burning wall paintings, the ash-fall reveal and the loot.
-- Floor placement is in rooms.lua; painting art is drawn by renderer.lua.
-- All state that must survive a save lives on the room tables:
--   room.paintings = { { wall, kind = 'decoy'|'secret'|'exit',
--                        state = 'normal'|'burned'|'blank'|'open', timer } }
--   host.secretEntrance = { wall, roomId }
--   secret.discovered, secret.secretLoot, secret.looted
-- Only the falling ash is temporary.
local Bros = require('bros')

local SecretRooms = {}
SecretRooms.__index = SecretRooms

SecretRooms.BRO_CHANCE = 0.20 -- a Cash Bro or Flame Bro waits inside

SecretRooms.BLANK_TIME = 0.6 -- the suspicious painting sheds ash this long before opening

-- A painting is 48 x 32 art at 2x: 96 px along its wall, 64 px deep.
SecretRooms.LENGTH, SecretRooms.DEPTH = 96, 64
local SHOT_REACH = 36    -- a fire shot burns it this close to the painting's wall face
local SHOT_MIN_AIM = 0.35 -- and only when heading into that wall, not sliding along it
local ASH_PER_SECOND = 70

-- Into-the-wall direction for each wall.
local NORMALS = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }

function SecretRooms.new()
  return setmetatable({ ash = {}, snapshot = {} }, SecretRooms)
end

function SecretRooms:clearEffects()
  self.ash = {}
  self.snapshot = {}
end

-- Centre of a painting in room coordinates: the middle of its wall, in the wall ring.
function SecretRooms.center(wall, width, height)
  local half = SecretRooms.DEPTH / 2
  if wall == 'up' then return width / 2, half end
  if wall == 'down' then return width / 2, height - half end
  if wall == 'left' then return half, height / 2 end
  return width - half, height / 2
end

function SecretRooms.rect(wall, width, height)
  local x, y = SecretRooms.center(wall, width, height)
  local w, h = SecretRooms.LENGTH, SecretRooms.DEPTH
  if wall == 'left' or wall == 'right' then
    w, h = h, w
  end
  return x - w / 2, y - h / 2, w, h
end

local function distanceToRect(px, py, x, y, w, h)
  local dx = px - math.max(x, math.min(px, x + w))
  local dy = py - math.max(y, math.min(py, y + h))
  return math.sqrt(dx * dx + dy * dy)
end

function SecretRooms:spawnAsh(painting, world, count)
  local x, y, w, h = SecretRooms.rect(painting.wall, world.width, world.height)
  for _ = 1, count do
    local orange = math.random() < 0.4
    local life = 0.5 + math.random() * 0.6
    self.ash[#self.ash + 1] = {
      x = x + math.random() * w,
      y = y + math.random() * h,
      vx = (math.random() - 0.5) * 24,
      vy = 18 + math.random() * 46, -- ash only ever falls
      size = math.random() < 0.3 and 4 or 2,
      life = life,
      maxLife = life,
      color = orange and { 1, 0.45 + math.random() * 0.2, 0.1 }
        or { 0.5 + math.random() * 0.2, 0.5, 0.48 },
    }
  end
end

-- Sets one painting alight. Returns true if it changed.
function SecretRooms:burn(painting, world)
  if painting.state ~= 'normal' then
    return false
  end
  if painting.kind == 'secret' then
    painting.state = 'blank'
    painting.timer = SecretRooms.BLANK_TIME
    painting.ashDebt = 0
    self:spawnAsh(painting, world, 16)
  elseif painting.kind == 'decoy' then
    painting.state = 'burned'
    self:spawnAsh(painting, world, 8)
  else
    return false
  end
  return true
end

-- A Flame bomb blast at (x, y): burns every painting within `radius`.
function SecretRooms:burnAt(room, x, y, radius, world)
  local burned = 0
  for _, painting in ipairs(room and room.paintings or {}) do
    local rx, ry, rw, rh = SecretRooms.rect(painting.wall, world.width, world.height)
    if distanceToRect(x, y, rx, ry, rw, rh) <= radius and self:burn(painting, world) then
      burned = burned + 1
    end
  end
  return burned
end

-- Fire shots: call snapshotShots before the projectiles update and resolveShots after,
-- so a shot that dies against the wall during that update is still seen. Shots carry
-- aimX / aimY from the moment they were fired (main.lua).
function SecretRooms:snapshotShots(projectiles)
  local snapshot = {}
  for _, shot in ipairs(projectiles) do
    if shot.fire and shot.aimX then
      snapshot[#snapshot + 1] = { shot = shot, x = shot.x, y = shot.y }
    end
  end
  self.snapshot = snapshot
end

function SecretRooms:resolveShots(room, world)
  local paintings = room and room.paintings
  if paintings then
    for _, painting in ipairs(paintings) do
      if painting.state == 'normal' then
        local x, y, w, h = SecretRooms.rect(painting.wall, world.width, world.height)
        local normal = NORMALS[painting.wall]
        for _, entry in ipairs(self.snapshot) do
          local shot = entry.shot
          if shot.aimX * normal[1] + shot.aimY * normal[2] >= SHOT_MIN_AIM
              and (distanceToRect(entry.x, entry.y, x, y, w, h) <= SHOT_REACH
                or distanceToRect(shot.x, shot.y, x, y, w, h) <= SHOT_REACH) then
            self:burn(painting, world)
            break
          end
        end
      end
    end
  end
  self.snapshot = {}
end

-- Opens the way into the Secret Room. `locked` follows the room's other doors, so a
-- doorway burned open mid-fight can't be used to run away.
function SecretRooms.reveal(rooms, host, locked)
  local entrance = host.secretEntrance
  local secret = entrance and rooms[entrance.roomId]
  if not secret then
    return false
  end
  secret.discovered = true
  host.connections[entrance.wall] = secret.id
  host.doors = host.doors or {}
  host.doors[entrance.wall] = { roomId = secret.id, locked = locked and true or false, kind = 'secret' }
  return true
end

-- Runs the blank -> open timers and the ash. Every room is checked, so a reveal
-- still finishes if Matthew leaves during the 0.6 s. onReveal(secretRoomId) is
-- called once per opened Secret Room.
function SecretRooms:update(dt, rooms, currentRoom, doorsLocked, world, onReveal)
  for _, room in ipairs(rooms or {}) do
    for _, painting in ipairs(room.paintings or {}) do
      if painting.state == 'blank' then
        painting.timer = (painting.timer or 0) - dt
        if room == currentRoom then
          painting.ashDebt = (painting.ashDebt or 0) + dt * ASH_PER_SECOND
          local count = math.floor(painting.ashDebt)
          painting.ashDebt = painting.ashDebt - count
          self:spawnAsh(painting, world, count)
        end
        if painting.timer <= 0 then
          painting.state = 'open'
          painting.timer, painting.ashDebt = nil, nil
          local locked = room == currentRoom and doorsLocked or not room.cleared
          if SecretRooms.reveal(rooms, room, locked) and onReveal then
            onReveal(room.secretEntrance.roomId)
          end
        end
      end
    end
  end
  for index = #self.ash, 1, -1 do
    local flake = self.ash[index]
    flake.life = flake.life - dt
    flake.x = flake.x + flake.vx * dt
    flake.y = flake.y + flake.vy * dt
    if flake.life <= 0 then
      table.remove(self.ash, index)
    end
  end
end

-- Every room but the Secret Room, for systems that plan around ordinary rooms.
function SecretRooms.ordinaryRooms(rooms)
  local list = {}
  for _, room in ipairs(rooms or {}) do
    if not room.secret then
      list[#list + 1] = room
    end
  end
  return list
end

-- Fills a Secret Room the first time it is entered. spawnItem(x, y) places a free
-- collectible; addPickup(kind, x, y) places a floor pickup. A Bro may move in too.
function SecretRooms.stock(room, world, spawnItem, addPickup, random)
  local loot = room and room.secret and room.secretLoot
  if not loot or room.looted then
    return false
  end
  room.looted = true
  local centerX, centerY = world.width / 2, world.height / 2
  if loot.item then
    spawnItem(centerX, centerY)
  end
  local count = #loot.pickups
  for index, kind in ipairs(loot.pickups) do
    local angle = (index - 1) / count * math.pi * 2 - math.pi / 2
    local radius = loot.item and 132 or 108
    addPickup(kind,
      math.floor(centerX + math.cos(angle) * radius * 1.35 + 0.5),
      math.floor(centerY + math.sin(angle) * radius + 0.5))
  end
  random = random or math.random
  if random() < SecretRooms.BRO_CHANCE then
    local kind = random() < 0.5 and 'cash' or 'flame'
    local side = random() < 0.5 and -1 or 1
    Bros.add(room, kind, centerX + side * 340, centerY) -- outside the ring of loot
  end
  return true
end

return SecretRooms
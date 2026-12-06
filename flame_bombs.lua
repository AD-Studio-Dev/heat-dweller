-- Flame bombs: press E with at least 1 Flame to drop a lit Flame at your feet. It sits on a
-- short fuse, shaking harder and flashing faster until it goes off, then damages and
-- shoves nearby enemies and bosses while resources/gfx/effects/flame_burst.png plays once.
--
-- Same interface the old manager from pickups.lua had, so main.lua only swaps the constructor:
--   bombs:place(player)  bombs:update(dt, ctx)  bombs:draw(camera, renderer)  bombs:clear()
-- ctx (built in main.lua): player, walls (box blocks), bounds, targets(), damage(target, n), onExplode().
local Sfx = require('sfx')

local FlameBombs = {}
FlameBombs.__index = FlameBombs

FlameBombs.FUSE_TIME = 1.35 -- seconds from placing to the blast (1.2 - 1.5)
FlameBombs.BLAST_RADIUS = 130 -- px; matches the 256 px burst art (scale 8)
FlameBombs.BLAST_DAMAGE = 50
FlameBombs.PUSH_DISTANCE = 56 -- px at point-blank range, falling off with distance
FlameBombs.BIG_TARGET_HEALTH = 120 -- bosses at or above this much max health are not shoved
FlameBombs.BURST_FRAMES = 6
FlameBombs.BURST_FRAME_TIME = 0.07

function FlameBombs.new()
  return setmetatable({ list = {} }, FlameBombs)
end

function FlameBombs:clear()
  self.list = {}
end

-- Spends one Flame and lights a bomb under the player. Returns true when it was placed.
function FlameBombs:place(player)
  local stats = player and player.stats
  if not stats or (stats.health or 0) <= 0 or (stats.flames or 0) < 1 then
    return false
  end
  stats.flames = stats.flames - 1
  self.list[#self.list + 1] = {
    x = player.x,
    y = player.y + 16,
    state = 'fuse',
    fuse = FlameBombs.FUSE_TIME,
    age = 0,
    burstAge = 0,
  }
  Sfx.play('flame_place')
  return true
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

function FlameBombs:explode(bomb, ctx)
  Sfx.play('flame_explode')
  local radius = FlameBombs.BLAST_RADIUS
  local bounds = ctx.bounds
  for _, target in ipairs(ctx.targets and ctx.targets() or {}) do
    if target ~= bomb.owner then
      local dx, dy = target.x - bomb.x, target.y - bomb.y
      local distance = math.sqrt(dx * dx + dy * dy)
      local reach = radius + (target.width or 0) * 0.25
      if distance <= reach then
        if ctx.damage then
          ctx.damage(target, FlameBombs.BLAST_DAMAGE)
        end
        local size = target.maxHealth or target.health or 0
        if target.alive ~= false and size < FlameBombs.BIG_TARGET_HEALTH then
          if distance < 1 then
            local angle = math.random() * math.pi * 2
            dx, dy, distance = math.cos(angle), math.sin(angle), 1
          end
          local push = FlameBombs.PUSH_DISTANCE * (1 - math.min(1, distance / reach)) + 12
          target.x = target.x + dx / distance * push
          target.y = target.y + dy / distance * push
          if bounds then
            target.x = clamp(target.x, bounds.left, bounds.right)
            target.y = clamp(target.y, bounds.top, bounds.bottom)
          end
        end
      end
    end
  end
  if bomb.hostile and ctx.player then
    local dx, dy = ctx.player.x - bomb.x, ctx.player.y - bomb.y
    if dx * dx + dy * dy <= radius * radius then
      ctx.player:takeDamage(bomb.damage or FlameBombs.BLAST_DAMAGE, 'boss')
    end
  end

  -- Box blocks inside the blast break, like Isaac's rocks.
  local walls = ctx.walls
  if walls then
    local breakRadius = radius * 0.8
    for index = #walls, 1, -1 do
      local wall = walls[index]
      local nearestX = clamp(bomb.x, wall.x, wall.x + wall.width)
      local nearestY = clamp(bomb.y, wall.y, wall.y + wall.height)
      local wx, wy = bomb.x - nearestX, bomb.y - nearestY
      if wx * wx + wy * wy <= breakRadius * breakRadius then
        table.remove(walls, index)
      end
    end
  end

  if ctx.onExplode then
    ctx.onExplode(bomb.x, bomb.y)
  end
end

function FlameBombs:update(dt, ctx)
  for index = #self.list, 1, -1 do
    local bomb = self.list[index]
    bomb.age = bomb.age + dt
    if bomb.state == 'fuse' then
      bomb.fuse = bomb.fuse - dt
      if bomb.fuse <= 0 then
        bomb.state = 'burst'
        bomb.burstAge = 0
        self:explode(bomb, ctx)
      end
    else
      bomb.burstAge = bomb.burstAge + dt
      if bomb.burstAge >= FlameBombs.BURST_FRAMES * FlameBombs.BURST_FRAME_TIME then
        table.remove(self.list, index)
      end
    end
  end
end

function FlameBombs:draw(camera, renderer)
  for _, bomb in ipairs(self.list) do
    local screenX, screenY = bomb.x - camera.x, bomb.y - camera.y
    if bomb.state == 'fuse' then
      -- 0 right after placing, 1 at detonation. The shake and flashing both ramp up with it.
      local progress = 1 - math.max(0, bomb.fuse) / FlameBombs.FUSE_TIME
      local shake = 1 + math.floor(5 * progress * progress + 0.5)
      local jitterX = math.random(-shake, shake)
      local jitterY = math.random(-shake, shake)
      local flashRate = 6 + 24 * progress * progress -- flashes per second
      local flash = math.sin(bomb.age * flashRate * math.pi * 2) > 0
      renderer:drawFlameBomb(screenX, screenY, jitterX, jitterY, flash, progress)
    else
      local frame = math.min(FlameBombs.BURST_FRAMES,
        math.floor(bomb.burstAge / FlameBombs.BURST_FRAME_TIME) + 1)
      renderer:drawFlameBurst(screenX, screenY, frame)
    end
  end
end

return FlameBombs
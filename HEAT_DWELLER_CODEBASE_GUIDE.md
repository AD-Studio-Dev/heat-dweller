# Heat Dweller: Lore, Systems, and Codebase Guide

Handoff document for future developers and AI assistants. It has two halves:

1. **Part 1 - Canonical Lore** (top of the guide): the official story, the
   7-Arsonist / 7-child / 7-fire-color structure, and how that story maps onto the
   floors, bosses, items, Cultist Deals and playable characters.
2. **Part 2 onward - Implementation**: what the code does today, file by file.

**Rule for future sessions:** keep three things separate - *official lore*
(Part 1), *implemented code* (Parts 2-8), and *planned-but-not-built* content
(Part 9). Never claim a scene, boss, floor or character exists in code only
because it appears in the lore.

**Verification note.** Everything from the recent feature batches (shop/secret
rooms/active swap, room-clear cooldowns, Items 38-42, Attic boss Malice, Clump,
Gob/Gunk, Scythe / Cultist Oath / Cultist Deal chance, native fly sheets, Roof/Sky visuals, angel
costumes, Tab minimap, HUD stats) was written and tested in earlier sessions
(332 gameplay checks and 10,500 floor-generation checks, run with LÖVE stand-ins
under `texlua`; **not run inside real LÖVE**). The working copies were not
available when this guide was assembled, so it was written from the change
records, not by re-reading source. Items marked *(not re-verified)* come from the
previous guide or were never opened; check them against the source before relying
on exact numbers. Art, sweat hit feel and visual contrast have never been seen
running and need a play-through.

---

# PART 1 - CANONICAL LORE

## 1.1 The family before the tragedy

Matthew (**10 years old**), his mother **Michelle** and his father **Mark** lived
happily together as a family.

## 1.2 Divorce and Mark's resentment

Mark gradually became drunk more and more often and abusive. This ended in a
divorce, and Matthew stayed with his mom, Michelle.

Mark grew deeply jealous that Matthew got to live with Michelle and he did not.
Mark does **not** outright hate Matthew; he merely dislikes him. His obsession and
anger are fixed on his ex-wife, **Michelle**.

## 1.3 The 7 Arsonists, 7 children, 7 colors of fire

To get rid of Michelle, Mark founded the **Arsonists Cult**. The cult has **7
Arsonists** in total. Each Arsonist is represented by **one of 7 distinct fire
colors**. The game's playable roster is meant to be **7 characters, each the child
of one of the 7 Arsonists**.

Matthew is the child of Mark (the founder). Stella ("The Unstable Spark") is the
only other character that exists in code and is presumed to be another Arsonist's
child. **Which fire color belongs to which Arsonist/character is not specified in
the lore brief and is not encoded anywhere; do not invent it.**

## 1.4 The house fire and the illusory ascent ("He Never Left the Basement")

On the day of the attack Matthew was in the **Basement**, playing and drawing
(his childlike goal: find candy). As fire engulfed the house he tried to climb up
to find where it was coming from, but he **never actually left the Basement**.
Every "floor" he climbs and every monster he meets gets crazier and wackier
because it is Matthew's **dying mind hallucinating** as smoke and heat overtake
him. The monsters are nightmare logic, not literal creatures. Live examples include
Gob/Gunk, spiders and flies.

## 1.5 The Sky, Heaven's Gate, and the Fall to Fireland

In **the Sky**, Matthew realizes he is already dead, but he keeps pushing forward
to confront whoever did this to him and his mom. At **Heaven** he tries to go
past; an **angel guard throws him out of the Heaven gate** so violently that he
plummets past Earth into **Fireland**, where he fights **Kagutsuchi**.

## 1.6 Kagutsuchi (preserved existing lore)

**Kagutsuchi ("Kagu")** is the entity the Arsonists worship and the source of
their destructive influence. He is the ultimate confrontation of the game. The
upward journey has a tragic double reading: in gameplay the player advances
through floors and bosses; in the story it is Matthew's passage out of the burning
house, which is intentionally surreal rather than physical geography.

(Earlier briefs described the Arsonists as a secret group of divorced fathers who
burn houses to orphan children, with Mark failing to tell the others to spare his
own house. The canonical backstory above - Mark founded the cult to get rid of
Michelle - is the current version; the "divorced fathers" framing is the group's
nature, not a contradiction.)

## 1.7 Lore-to-game map

| Lore element | Where it lives in the game | Status |
| --- | --- | --- |
| Basement (where Matthew actually is) | Floor 1 `basement` | Implemented |
| Escalating hallucination | Floors 2-5: `living_room`, `kitchen`, `bedroom`, `attic` get stranger; Attic is the last "house" floor | Implemented as floors |
| Smoke/heat/fire pressure | Burning-themed art, fire items, Flames/flame bombs, floor wall themes (`burning_basement`, `cellar` themes exist, floors do not) | Partly |
| "I'm already dead" | `roof` then `sky`: open air, no walls, Matthew wears **angel costume** on the Sky (`matthew_angel.png`; Stella: `stella_angel.png`) | Implemented visually |
| Angel guards of Heaven | **Stationary Angel** is the Sky's only enemy (telegraphed divine beam) | Implemented |
| Heaven's Gate / being thrown out | Not implemented (no Heaven floor, no cutscene) | Planned |
| Fireland + Kagutsuchi boss | Not implemented | Planned |
| Cultist Deals | Purple-walled deal room attached to every boss room; the Arsonist cult offering power for a price (see 1.8) | Implemented |
| Michelle / Mark / the Arsonist backstory | Not in gameplay dialogue or scenes | Not implemented |
| 7 playable children / 7 fire colors | Roster: Matthew (unlocked), Stella (locked "???"); the other five do not exist | Planned |

## 1.8 Lore connected to bosses, Cultist Deals, items, characters

*Note: the thematic readings in this section (what Malice "is", why Oven Mitts
echo Michelle, Mr. Buh as a comfort object, the Candle/Oath as cult relics) are
interpretive links drawn by this guide, not statements from the lore brief. The
code facts (ids, pools, stats, unlocks) are exact.*

**Bosses (one per floor, Matthew's hallucinations):**
- Basement / Living Room: **Clump** or Viper (Clump replaced Crawler/Baby Widow).
  Bedroom: The Stuffing.
  Kitchen: The Geometric (also reused on roof, sky - *placement is a formula,
  not authored*). Sogface (+ Sewer Champion) and Big Broach exist as boss modules
  (see the boss list in 5.2).
- **Attic: Malice** (new). Malice is the dread the house fills with; his minions
  (three sizes) and the roaming **Dread** enemy are the Attic's looming terror.
  It is the "last house floor" boss; beating Malice unlocks **Mom's Oven Mitts**
  (a mother's item - an echo of Michelle).
- **Kagutsuchi:** final boss, Fireland. Not implemented.

**Cultist Deals** are the cult's temptation: a purple-walled room reached only
through the boss room, where a heart or speed is traded for power or an item.
They are *always* available as a *chance*: the more cleanly Matthew climbs the
floor (no Red Heart damage), the likelier the cult offers a deal (100% with no red
heart damage, else 30%; +20% with the Unlit Candle or Cultist Oath - see 5.4).
Deal-pool items (`cultistdeal`) are cult relics: **Cultist Oath, Scythe, Unlit
Candle**.

**Items with story weight:**
- **Mom's Oven Mitts (id 38):** mother's kitchen tool; unlocked by beating Malice;
  rerolls every pedestal in the room (D6-style). Michelle-themed.
- **Mr. Buh (id 39):** a balloon-like familiar that takes hits for Matthew (a
  child's comfort object).
- **Unlit Candle (id 40):** cultist-deal item; purple homing "sweat"; +1 Flame,
  +0.7 damage. The cult's candle, not yet lit.
- **Scythe (id 20):** cultist-deal item; piercing spinning shots, +1 damage.
- **Cultist Oath (id 19):** cultist-deal passive "Floor Rage": the first hit on a
  floor drops Matthew to a sliver of health and gives +2 damage, +0.20 speed and
  blood-red shots until the floor ends. The Arsonists' vow of blood.

**Playable characters:** Matthew (unlocked) and Stella "The Unstable Spark"
(locked; she has a hair overlay `stella_hair.png`, 6 frames 48x48 at 2x, and an
angel costume). Stella has **no unlock code** in `main.lua`. The planned 7-child
roster is not built.

---

# PART 2 - ARCHITECTURE

## 2.1 Framework and entry point

LÖVE 2D 11.x (Lua). Run from the project root with `love .`. `main.lua` owns the
LÖVE callbacks, `gameState` flow, persistence, audio, combat orchestration,
transitions and room entry. Art/audio/fonts/JSON/XML live under `resources/`.

**Critical constraint:** `main.lua` is at Lua's limit of **200 top-level locals**.
New state goes into the `View` table or an existing/new module; many helpers
(`drawWorld`, `enterRoom`, `startGame`, music start/stop) are intentionally
**globals**. Hit this limit twice; the fix both times was moving the value into a
`View` field (e.g. `View.ANGEL_SHEETS`). New logic belongs in separate modules
hooked into `main.lua` / `renderer.lua` / `rooms.lua`.

Lifecycle: `love.load` (nearest filter first -> `View` canvas shim -> canvas ->
tiles/profile/items -> world/player/input/renderer -> audio -> opening cutscene),
`love.update(dt)` (dispatch by `gameState`), `love.draw` (draw into fixed canvas
via `View.drawFrame()` then integer-scale to window), `love.resize`.

## 2.2 Display (unchanged, still accurate)

One fixed canvas **1344 x 756** (16:9); `love.graphics.getWidth/Height/Dimensions`
and `love.mouse.getPosition` are redirected to canvas coords by `View.install()`.
`conf.lua`: desktop fullscreen, windowed 1344x756 (min 672x378), vsync on.
**F / F11** toggles fullscreen. `View.fit()` uses `floor(min(w/1344, h/756))`
(fractional only when smaller than the canvas) over a dark starfield. The playable
room is **1344 x 704** (21x11 tiles of 64px) at `View.ROOM_OFFSET_X/Y = (0, 26)`.
Everything uses **nearest filtering**; `pixelgrid.lua` enforces whole-number scales
and snapped draw positions. No shaders or color grading.

## 2.3 Module table

Legend: **V** = written/edited and checked in this work; **N** = *not re-verified*.

| File | Status | Responsibility |
| --- | --- | --- |
| `main.lua` | V | Callbacks, `View` table (display pipeline + new feature state), game states, run/floor progression, saves/profile, audio, combat orchestration, active items, shop/cultist interaction, drawing of floors/decals. |
| `renderer.lua` | V | Sprites/atlas, wall frame + doors, HUD, minimap and Tab expanded minimap, boss bar/portraits, projectile art, shopkeeper, wall paintings, ash, unlock banner, pip bar, Stella hair, openAir frame. |
| `rooms.lua` | V | Seeded room graph/layouts, enemies, boss/shop/item/deal/secret rooms, paintings, Dread placement, wall themes, roof/sky box removal. |
| `items.lua` | V | XML item definitions, inventory, pools, locks, seen-set, active charge/cooldowns, swap/drop helpers. |
| `items.xml` | V | The 42-item roster (see Part 6). |
| `item_effects.lua` | V | Active/passive effect logic: Oven Mitts, Mr. Buh, homing sweat, friendly flies, fart sfx, mirror, pierce hooks. |
| `player.lua` | V | Stats, movement, `bonusDamage`/`bonusSpeed`/`getSpeed()`, starts with 1 Flame. |
| `sweat_projectile.lua` | V | Player shots incl. piercing, spin, measured per-frame `getHitbox()`, strike helper. |
| `flame_bombs.lua` | V | Flame placement/explosion (E key). |
| `sfx.lua` | V | Optional-file SFX helper + looping fly buzz. |
| `secret_rooms.lua` | V | Burnable-painting secret rooms. |
| `attic_enemies.lua` | V | Malice, minions, Dread. |
| `cultist.lua` | V | Cultist Oath Floor Rage tracker + Cultist Deal chance. |
| `outdoors.lua` | V | Roof/Sky open-air visuals. |
| `fly.lua`, `aggressive_fly.lua` | V | Fly enemies, native slicing of `fly.png`. |
| `stationary_angel.lua` | N | Sky enemy (telegraphed beam). Earlier notes called it `stationaryangel.lua`; the repo file is `stationary_angel.lua`. |
| `input.lua`, `mainmenu.lua`, `atlas.lua` | N | Input/bindings, menus, character atlas loading. |
| `enemy.lua`, `scar.lua`, `spider.lua`, `centipede.lua` | N | Regular enemies. `scar.lua` now defines Gob (18 HP) and Gunk (4 HP); old `Scar` is retained only as a compatibility kind/save migration. |
| Boss modules (`clump`, `viper.lua`, `the_stuffing`, `the_geometric`, `sogface`, `big_broach`) | N | Live bosses and parts. `clump.lua` supplies Clump (140 HP); Crawler/Baby Widow are no longer the live boss replacements. |
| `acid_projectile.lua`, `firefoam.lua`, `wet.lua`, `knockback.lua`, `pickups.lua` | N | Enemy shots, fire foam, wet/fire, knockback, pickups. |
| `progression.lua`, `victory.lua`, `remote.lua`, `roomtransition.lua`, `pixelgrid.lua`, `json.lua`, `conf.lua` | N | Progression helpers, victory chest/exit, remote support, room transition, pixel snapping, JSON, config. |

(`fly_art.lua` existed briefly and was **deleted**; do not recreate it.)

## 2.4 Key `View` fields added (in `main.lua`)

`Sfx`, `Cultist`/`cult`, `Attic`, `Outdoors`, `SecretRooms`/`secrets`, `ITEM` id
table, `ANGEL_SHEETS`, `dealChance()` / `rollCultistDeal`, `enemyShotLists`,
`addPartTargets`, `unlockOvenMitts` + banner, `refreshItemLocks`, `FLY_KINDS` /
`updateFlyBuzz` / `updateFrameExtras`, `tabHeld()`, `shopkeeperSpot/Rect/Frame`,
`malice`, `onRoomCleared`.

---

# PART 3 - FLOORS, ROOMS, PROGRESSION

Seven floors in order: **basement, living_room, kitchen, bedroom, attic, roof,
sky**. Floors regenerate from `runSeed + floorIndex`.

`rooms.lua` builds up to 15 rooms from a seeded frontier growth on a grid, then
assigns layouts (four wall patterns + floor furniture), enemies, and special
rooms.

- **Enemy pools:** basement (Gob, spider, fly, centipede); living room (Gob,
  spider, centipede; 20% fixed Gob + 2 spiders); kitchen (Gob, fly, centipede);
  bedroom (Gob, spider, centipede); attic (Gob, spider, fly, centipede + **Dread**);
  roof (Gob, fly, centipede, 3-4 per room); **sky: Stationary Angels only**, 1-4
  per room. Gunk is the Gob split-child (4 HP), while Gob has 18 HP.
- **Dread** (`addDread` in rooms.lua): 25% chance per combat room on attic floors,
  and at least one per attic floor.
- **Bosses:** the room farthest from the start (Manhattan distance). Basement and
  living room: Clump or Viper. Bedroom: Stuffing. Kitchen/roof/sky:
  Geometric. **Attic: Malice** (boss pool `malice`; debug entry type `malice`,
  floorIndex 5). Sogface (+ Sewer Champion) and Big Broach exist in the boss
  modules/debug lists. Placement is formula-based (TODO: authored placement).
- **Special rooms:** one shop (two offers + **shopkeeper NPC**), one item room
  (draws `floor_reward` + `treasure` pools), a **Cultist Deal room** attached to
  the boss room, and a **secret room** (generated last, hidden).
- **Progression:** clearing a room's enemies unlocks doors; boss room's only exit
  is the Cultist Deal door (opens when boss dies). Boss death: 1.8s sequence,
  profile bosses-defeated count, floor reward, top-center ladder (at the top wall,
  off-centred slightly toward an upper door) -> 2.4s floor transition.
  The defeat sequence loops `resources/music/boss_defeat_loop.ogg` after the boss
  dies, including while the player remains in the attached Cultist Deal room.
  Leaving into any regular room stops it permanently and restarts the floor's
  music from `0.0s`; it is never retriggered when the player later re-enters the
  cleared boss room. Touching the top-center ladder
  transitions to the next floor; on the final floor the same exit position is a
  Victory Chest. The Sky is the last floor: **no ladder, no ending, nothing after**.
- **Room clear hook:** `View.onRoomCleared` -> `Items:chargeRoom()` (active
  charges, see 6.3).

## 3.1 Indoor frame, walls, doors

`Renderer:drawRoomFrame(theme, frame, doors)` draws an Isaac-style angled stone
frame (64px solid ring; floor 1216x576). Wall colors from
`Rooms.getWallTheme(floorType, roomType)` (`Rooms.wallThemes`; shop = gold-ish,
deal = purple; unknown falls back to basement; add an entry for every new floor).

**Doors:** 32x32 frames from a 128x64 sheet (closed, 3 opening frames, open),
drawn 2x, rotated per wall, 0.1s per opening frame. Sheets:

| Sheet | Used for |
| --- | --- |
| `doors_001_basementdoor` | regular doors on indoor floors |
| `doors_002_bossdoor` | boss doors |
| `doors_003_shopdoor`, `doors_005_shoproomdoor` | shop doors |
| `doors_004_itemroomdoor` | item room doors |
| `doors_006_cultistdealdoor` | Cultist Deal doors |
| `doors_007_the_sky_door` | regular doors on **Sky** |
| `doors_008_the_roof` | regular doors on **Roof** |

`DOOR_SHEET_FOR_FLOOR` maps floor -> regular sheet; boss/shop/item/deal doors keep
their own sheets on every floor. Missing sheet -> procedural stone door.
`View.DOOR_LENGTH` 64, `View.DOOR_TRIGGER_LENGTH` 112.

## 3.2 Roof and Sky (`outdoors.lua`)

`Outdoors.isOpenAir(floor)` is true for roof/sky.
- **No perimeter walls drawn** (`frame.openAir` skips bands, seams, glow, contact
  shadow); floor tiles extend past the room. **No crate/box obstacles**
  (`rooms.lua` clears `layout.walls` for roof/sky; old saves are cleared on
  `enterRoom`). The collision ring still exists.
- **Roof:** code-built brick tile (#7a4942, #633a34, mortar #3d211d; 32x32 at 2x),
  `drawWind` (12 wisps alpha 0.12-0.16, 16 ash specks).
- **Sky:** brighter colors #c8e2fa / #dceeff plus `drawSkyGlow`.
- **Angel costumes:** `View.ANGEL_SHEETS` - Matthew: `costumes/matthew_angel.png`
  (fallback `character_001_matthew-angel.png`), Stella: `costumes/stella_angel.png`.
  `updatePlayerSpriteForFloor` (also called after Continue) swaps sheets; any atlas
  path containing "angel" bobs; skyForm = path contains `angel`. Stella's hair
  overlay stays on the angel form. *(atlas.lua angel loading never run in LÖVE.)*

## 3.3 Floor floor tiles and music

Per-floor `resources/gfx/tiles/<floor>_tile.png` + decal overlays
(`TILE_FLOOR_DECALS`; 10% default, 5% kitchen, none in sky), seeded from
run seed + floor + room id. Basement, kitchen and sky have own music; other floors
share the background track scaled per floor.

---

# PART 4 - NEW SYSTEMS

## 4.1 Shopkeeper NPC
`shopkeeper.png`: 6 frames of 32px at 2x. Stands at `(width/2, 196 if up-door else
156)` as a solid rect. Reacts frames 2-5 (0.08s each) after a purchase, then holds
frame 6 (`room.shopkeeperReact`). Saved with the room.

## 4.2 Secret rooms (`secret_rooms.lua`)
Generated last (`addSecretRoom`, `addDecoyPaintings`), hidden until the suspicious
painting is burned: flame-bomb blast (radius x0.8) or a fire shot heading into the
wall within 36px. 0.6s blank -> open reveal. Loot: 10% item (+2-3 pickups) else a
stash of >=1 each dollar/flame/heart/screwdriver plus extras. Minimap shows `?`;
**Burnt Compass (id 10)** reveals `?` and glows the painting. Saved via room
flags/paintings.

## 4.3 Active-item swapping
`Items:acquire(def, player, spot)` drops the previous active as a floor item with
its charge (`dropActive`; `Items.packFloorItem/unpackFloorItem`). `SWAP_GRACE_TIME`
0.6s + `needsExit` stop instant re-pickup.

## 4.4 SFX (`sfx.lua`)
All files optional (missing = silent): `dollar_pickup`, `flame_place`,
`flame_explode`, `oven_mitts_hiss` (file `moms_oven_mitts_hiss`), `mr_buh_pop`,
`fart` + `fart_2..5`. `Sfx.play(name, lowPitch, highPitch)`;
`Sfx.setLoop('fly_buzz', active, volume)` (0.14, one shared looping source).

## 4.5 Flies and buzz loop
`fly.lua` / `aggressive_fly.lua` slice `resources/gfx/monsters/fly.png` (64x32,
2x2 grid of 32x16, origin 16,8, drawn 2x; top row Fly, bottom row Aggressive;
`Fly:drawFrame` shared, mirrored when facing left, fades in while appearing).
`friendly_fly.png`: 2 frames of 32x16. The buzz loop plays while any enemy of kind
`fly` / `aggressivefly` / `aggressive_fly` is alive in the playing state; it stops
on room change/pause.

## 4.6 Attic (`attic_enemies.lua`, `View.malice`)
- **Malice** (boss, 1900 HP): `malice.png` 288x128 = 3 frames of 96x128 at 2x.
  Drift (frame 1) -> 0.65s telegraph (frame 2, crimson/dark particles) -> attack
  (frame 3): blood spread/burst **or** summon 2-3 minions (max 5 alive). Shots do
  10 (half heart); contact a full heart. Projectiles live in
  `malice.projectiles` (blockable by Mr. Buh). Portrait/label in renderer
  (`malicePortrait`).
- **Minions** (2x, 0.6s emerge): small `malice_minion_small` (320x24, 10 frames of
  32x24, wanders, 18 HP); medium (192x32, 6 frames, wanders, 35 HP); tall (384x48,
  12 frames of 32x48, **chases**, 55 HP). Saved as `shadowMinions`.
- **Dread** (`dread.png` 576x64, 12 frames of 48x64, 60 HP): chase 5s -> faint
  (alpha 0.15) with a 10s red countdown -> berserk sprint (>=900 px/s or 2.4x
  player speed) with a guaranteed 20-dmg hit -> 1.2s recovery.
- **Hitboxes:** per-frame pixel-measured `getHitbox()` used by
  `sweat_projectile.lua` so shots hit what is drawn.
- **Unlock:** Malice's death calls `View.unlockOvenMitts()`: sets
  `profile.unlocked_oven_mitts`, saves immediately, shows "NEW ITEM UNLOCKED".

## 4.7 Cultist module (`cultist.lua`, `View.cult`)
**Cultist Oath - Floor Rage:** first hit per floor starts it. HP is clamped to 40
(2 hearts) or 10 (half heart) if post-hit HP is already lower. `savedHealth`
tracks heals/hits/max-HP changes (never below current, never above max). Effects:
+2.0 damage (`player.bonusDamage`), +0.20 on the 1.00 speed scale (`player.bonusSpeed`, read through
`Player:getSpeed()`), blood-red sweat (`sweat_attack_blood_red.png`, `shot.blood`).
Ends on `loadFloor` (`View.cult:endFloor`), restoring post-hit HP and re-arming.
Saved in the run snapshot (`cultist = pack()`); old saves with the Oath in the
active slot load as passive.

**Cultist Deal chance** `Cultist:chance(owns)`: 100% if no Red Heart damage on the
floor (`redDamage` flag), else 30% (+20% with Candle **or** Oath, not stacking),
capped at 100%. Rolled **once per floor** in the boss room via
`View.rollCultistDeal` (`room.dealChance`, `room.dealGranted`) before
`Rooms.spawnCultistDeal`. HUD row with `cultist_deal_stat.png` shows
`View.dealChance()` as a whole percent.

**Deal costs:** accepting a Cultist Deal pays one of the currently affordable
offers shown in the deal menu: reduce max health by 1 heart (20 HP) **and** current
health by 0.5 heart (10 HP), reduce speed by `0.12` on the 1.00 scale, or sacrifice
one random eligible owned item. Heart cost requires a max-health value above the
minimum, speed requires a value above minimum speed, and item cost requires an
eligible owned item. On confirmation, the game overlays a 0.55-second orange
screen flash (`{1.0, 0.48, 0.08}`, alpha `0.85`) over the room.

---

# PART 5 - COMBAT AND BOSSES

## 5.1 Combat
Primary shot: sweat drop (`SweatProjectile.updateAll` vs enemies, bosses, parts,
minions, walls). Kill rewards: +1 dollar regular, +8 boss.
*(not re-verified)* straight-line shots, default damage 20, recoil on shooting.

Shot variants: **Scythe** (spinning 14 rad/s, `collectibles_020_scythe.png`,
piercing: `projectile.pierce`, `hitTargets`, `pierceKey` via `View.addPartTargets`,
`onPierce` for caramel slow); **Unlit Candle** purple homing (range 340, turn 5
rad/s, `ItemEffects:steerHoming/finishHoming`); **Oath** blood-red. Scythe+Candle
= piercing + homing.

Fire foam (item 23), flame bombs (**E** places a Flame; start with 1), active
items on **Q**. Contact damage: Clump/Viper head = full heart, Viper body
= half. Hurt: random hurt sound, 4-6px shake 0.2s (setting), 0.4s hurt anim and
1.0s i-frames *(not re-verified)*.

## 5.2 Bosses
**Clump** (140 HP, `clump.lua`; replacing Crawler/Baby Widow), **Viper** (`viper.lua`; trail + digs holes),
The Stuffing (normal/charred sheets, suction, projectiles), The Geometric (orbiting
armor, shield phases, bouncing head), Sogface (+ Sewer Champion), Big Broach,
**Malice** (Attic). Details of the non-Malice bosses are *not re-verified*.

## 5.3 Mr. Buh
Familiar block: absorbs enemy shots from acid / stuffing / listed projectile names
(tears, shots, bullets, malice projectiles) via `View.enemyShotLists`. After 3
blocks it pops (blast radius 60 + knockback), deflates to 0.2x and re-inflates over
6s. `mr_buh.png` 512x32 = 16 frames; pop sound.

## 5.4 Mom's Oven Mitts
Active, 6 room-clear charges, quality 4, pools treasure/shop/secret, $12. D6-style
reroll of every pedestal in the room from that room's pool; steam puff + hiss when
nothing to reroll. Hard-locked until `profile.unlocked_oven_mitts`.

---

# PART 6 - ITEMS (42)

`items.xml` attributes: `type` (passive/active), `quality`, `itempool`,
`shop_price`, `cooldown` (N **cleared combat rooms**) or `timedcooldown` (N
**seconds**), `active_action`, damage/firerate/flames effects.

**Pools:** `treasure` (item room draws `floor_reward` + `treasure`), `shop`,
`secret`, `event`, `cultistdeal`, `floor_reward`. `Items.hardLocked` /
`lockedNames` gate unlocks. A per-run **seen-set** gives each item once per run;
fallback when exhausted is Mom's Jam (id 33).

**Complete live roster (`resources/items.xml`, ids 1-42):**

| ID | Name | Type / key effect |
| --- | --- | --- |
| 1 | Burnt Chilli | Passive: damage and max-health up |
| 2 | Light Bulb | Passive: speed, damage, health, luck and size up |
| 3 | Wet Sock | Passive: +0.25 speed, -0.5 damage |
| 4 | Dead Spider | Passive: +0.25 speed, -0.5 damage |
| 5 | Mysterious Key | Passive: +2 luck |
| 6 | Mr. Patches | Passive, `cultistdeal`: orbiting shot blocker; +1 luck |
| 7 | Playdough Shotgun | Passive: +1 damage, x1.9 damage, slower sweat; 5-pellet cone |
| 8 | Cyborg | Passive: +0.1 damage; rare piercing 2.5x metal shots |
| 9 | Playdough Shield | Passive: 5-second projectile reflection after damage; 20% natural block |
| 10 | Burnt Compass | Passive: marks the Secret Room and reveals/glows its painting |
| 11 | Charred Key | Passive: +2 screwdrivers |
| 12 | Molotov | Active: molotov fire zone |
| 13 | Microwave | Active: 3x damage to all room enemies plus 5 burn ticks at 0.20x damage |
| 14 | Duality | Active: reroll stats/passive items; one-time use |
| 15 | Garlic | Passive: 3-second poison aura, 3 damage/second |
| 16 | Snowman | Active: next hit within 8 seconds creates a 5-second snowman familiar |
| 17 | Utensils | Passive: enemy kills can drop hearts |
| 18 | Kitchen Knife | Passive: 20% chance to fire bleeding knives |
| 19 | Cultist Oath | Passive, `cultistdeal`: first hit/floor starts Floor Rage |
| 20 | Scythe | Passive, `cultistdeal`: spinning, piercing sweat; +1 damage |
| 21 | Bread | Active: heal/invincibility or a health loss/no-hearts floor state |
| 22 | Chicken Leg | Passive: full-heart container, heal one heart, +0.30 speed |
| 23 | Fire Extinguisher | Passive: foam replaces sweat; 9x damage over 9 hits, wet 5-second slow |
| 24 | Mallet | Active: Earthquake Slam; stun 2.5 seconds and launch nearby enemies/shots |
| 25 | Monocle | Passive: luck-scaled 10%-plus damage reflection/block |
| 26 | Lollipop | Active: spinning launch attack |
| 27 | Credit Card | Passive: 50% shop discount, later $4 + $1 per extra shop purchase debt |
| 28 | Can of Beans | Passive: sweat can trigger knockback/poison farts |
| 29 | Remote | Passive: replaces sweat with close-range remote melee; 104 px reach |
| 30 | Caramel Apple | Passive: 25% chance for sticky slowing shots |
| 31 | Cold Sweat | Passive: +0.5 sweat rate |
| 32 | Spicy Chip | Passive: +0.9 damage; fire sweat |
| 33 | Mom's Jam | Passive: full heart container and full heal |
| 34 | Face Cream | Passive: heals half a heart every 4 cleared rooms |
| 35 | Hand Mirror | Active: 8-second clone copies shots |
| 36 | Sushi | Passive: heart container, full heal, +0.3 damage, +0.10 speed |
| 37 | Spoiled Ice Cream | Active: spawns 3-4 friendly-fly familiars |
| 38 | Mom's Oven Mitts | Active: rerolls every room pedestal; 6 room-clear charges |
| 39 | Mr. Buh | Passive: shot-blocking familiar, pops after 3 blocks then re-inflates |
| 40 | Unlit Candle | Passive, `cultistdeal`: +1 flame, purple homing sweat |
| 41 | Mom's Mug | Passive: faster sweat past the normal rate cap, 0.35x damage, smaller shots |
| 42 | Vitamin Gummies | Passive: +1 heart/full heal, +0.3 damage, 1.35x damage, +0.20 speed, +0.25 sweat rate, +1 luck, 1.25x size |

## 6.1 Cooldown/charge system
`Items:chargeRoom()` is called from `View.onRoomCleared`; `Items.normalizeCharge`
clamps charge. HUD bar: `chargebarhud.png` for up to 5 segments, code-drawn pip bar
(`Renderer:drawPipBar`) for 6+; text `4/6` or `12.5s`.

---

# PART 7 - HUD AND INPUT

- **Hearts:** top-left (3 hearts, 2x); counters (dollar/flame/screwdriver) below.
- **Minimap:** top-right, 7x5 window at 2x. **Hold Tab:** `Renderer:drawExpandedMinimap`
  shows the whole discovered floor at 3x on the right, 50%/60% alpha, no box or
  border; `View.tabHeld()` works only while playing.
- **Stat column (left side):** damage, speed, sweat rate, range, luck,
  Cultist Deal %. Whole numbers, alpha 0.7 (`STAT_ALPHA`), dropped 32px
  (`STAT_COLUMN_DROP`), speed from `Player:getSpeed()`. Icons use
  `damage_stat.png`, `speed_stat.png`, `sweat_rate_stat.png`, `range_stat.png`,
  `luck_stat.png`, and `cultist_deal_stat.png`. Passive item stat changes appear
  as green/red deltas beside the matching left-side stat row.
- Inventory bottom-left; active item bottom-right with charge UI; boss bar bottom
  center; pickup banner top center; floor name banner; "NEW ITEM UNLOCKED" banner.
  Pickup/item acquisition uses `resources/gfx/ui/item_banner.png`.

**Controls (PC keyboard/mouse only):** WASD move; arrow keys fire; left mouse aims/fires; **E** place a
Flame / interact (Enter also confirms offers); **Q** active item; **Tab** hold for
expanded minimap; **P/Esc** pause; **F/F11** fullscreen; **R/Space** restart after
death. Gamepad/controller support is removed; no joystick/gamepad input is required.
(Shift no longer places Flames.) Debug (`HEAT_DWELLER_DEBUG=1` or
`debug.flag`): F7 item selector / boss teleport, F8 next floor. Do not ship
`debug.flag`.

Menus/characters: Matthew unlocked; Stella locked as `???` with no unlock code.

---

# PART 8 - SAVE / LOAD

Stored in LÖVE's save directory.

- **`heat_dweller_run.json`** (snapshot version 1): seed, floor, room graph +
  flags, current room, explored/seen, door locks, player state, inventory/active
  items + charge, fire zones/timers, enemies and boss states, acid projectiles,
  shop/cultist offers, bindings, character. **Added:** `cultist`, `shadowMinions`,
  `malice`, floor items (charge/dropped/grace), room `shopkeeperReact`, paintings
  and secret flags, `dealChance`/`dealGranted`. Not saved: sweat shots/splashes,
  Stuffing projectiles, fire-foam beam. Autosave every 10s, on room entry, on quit
  to title, on exit. Continue skips enemy-state restore on kind mismatch and
  validates version/fields. New run deletes the save. Decals/themes derive from
  seed, not saved.
- **`heat_dweller_profile.json`:** runs, bosses defeated, per-item pickup counts,
  volumes, screen shake, and **`unlocked_oven_mitts`**.

When adding save fields, update both snapshot creation and restore, keep defaults
for old saves.

---

# PART 9 - NOT IMPLEMENTED / PLANNED

- **Heaven** floor + angel guard throwing Matthew out of the gate; **Fireland**
  floor; **Kagutsuchi** boss.
- **7-character roster** (children of the 7 Arsonists, 7 fire colors); only
  Matthew and locked Stella exist; no Stella unlock code.
- Any ending/victory/run-summary after the Sky; story dialogue/cutscenes for
  Michelle, Mark, the Arsonists.
- Achievement tracking (`achivements.xml` planned, no loader); extra heart types.
- Authored boss/special-room placement; `cellar` / `burning_basement` floors
  (themes only).

# PART 10 - CHECKLIST FOR FUTURE SESSIONS

- Preserve nearest filtering and whole-number scaling.
- Mind the 200-local cap in `main.lua`; use `View` fields.
- Keep new feature logic in its own module; hook minimally.
- Edit files with their line endings preserved (the project uses CRLF).
- Validate with `luac -p`/`texlua` compile and the stand-in test suites; real LÖVE
  testing of art, hit feel, Sky contrast, HUD % overlap, `atlas.lua` angel loading
  and stat rounding is still outstanding.
- Keep lore, implemented code and planned content separate in any doc updates.

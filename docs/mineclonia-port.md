# Mineclonia port

**Status: in progress.** Started 2026-11-30. This records what a first look found, the
direction agreed and the progress so far, so the work can pick up from here.

The mod has only been played on VoxeLibre. Mineclonia is installed next to it
(`~/.minetest/games/mineclonia`, game release 39595, min Luanti 5.10; tested on Luanti 5.17).

## Direction

- **Reuse Mineclonia's villager AI.** Rewrite as little of it as possible and integrate with
  what it already does, even if the result behaves slightly differently from VoxeLibre.
- **Bend the VoxeLibre side, not Mineclonia's.** VoxeLibre's villager is the simpler of the two,
  so where behaviour differs, tweak our VoxeLibre implementation to match Mineclonia's.
- **`mcl_decor` is not a problem.** It is a separate mod that supports both games.

## What a first look found

### Loading

Every module in `mod.conf`'s `depends` and `optional_depends` exists in Mineclonia, except
`mcl_decor`, which comes from the separate mod.

`mcl_decor` itself depends on `mcl_cozy`. VoxeLibre ships `mcl_cozy`; Mineclonia doesn't, so a
Mineclonia install needs `mcl_cozy` as a separate mod too. With VoxeLibre's `mcl_cozy` borrowed,
a headless Mineclonia server loaded `living_villages` with no errors. The only warnings were
`mcl_decor`'s fence aliases and `No craft recipe known for output 'mcl_core:emerald'`.

That run had no villagers loaded, so none of our villager code ran. `tools/lv_mineclonia/run.sh`
now runs four villagers under the mod in a small hand-built village (see below).

### Item names

About 49 of the 537 item names the mod uses don't appear in Mineclonia's source. Most are tree
and wood nodes (`mcl_core:birchtree`, `mcl_core:sprucesapling`, `mcl_mangrove:mangrove_door`,
cherry and bamboo doors, fences and stripped bark), which Mineclonia moved into `mcl_trees` and
may still provide as aliases.

Checked on the real engine (`core.registered_items` after `core.registered_aliases`,
`tools/lv_mineclonia`): 30 of the 537 are missing, and 26 of those are only prefixes the code
builds names from (`mcl_beds:bed_`, `mcl_stairs:slab_`) or map metadata keys (`mcl_maps:cx`). The
tree and wood names all resolve through Mineclonia's aliases. Four real items are missing:
`mcl_mobitems:aery_charge`, `mcl_mobitems:earthen_ash`, `mcl_mobitems:leather_piece` and
`mcl_bamboo:pressure_plate_bamboo_wood_off`. The names the code builds from prefixes are not
checked yet.

### The villager

This is the biggest difference.

| | VoxeLibre | Mineclonia |
|---|---|---|
| `mobs_mc/villager.lua` | ~2,300 lines | ~6,800 lines |
| Daily life | `get_activity` schedule | schedules (`_schedule_name` WORK, IDLE, PLAY; `_special_schedule` PANIC, BELL_RANG, RAID) and activities (`replace_activity`, `_gossiping`, `_playing_tag`, `_lovemaking`) |
| Pathfinding | `gopath`, `gowp`, `check_gowp`, `do_pathfind_action` | its own `mob_class:gopath(target, speed_bonus, animation, tolerance, penalties)` in `mcl_mobs/pathfinding.lua`; no `gowp`, `check_gowp`, `do_pathfind_action`, `do_jump`, `turn_in_direction` |

The mod wraps `mobs_mc:villager`'s `do_custom`, `on_activate`, `get_staticdata`, `gopath`,
`on_rightclick` and others (`init.lua:370`), assuming VoxeLibre's villager underneath.

Mineclonia already has much of what the mod added to VoxeLibre: sleep, work, gossip, panic, bell
response, breeding and golem summoning. PR #199 brought Java-style panic and golems to VoxeLibre;
Mineclonia has them natively, so on Mineclonia we keep its versions. What it lacks is the
economy, trades, tavern dinners, the builder, the keeper, the added professions and so on, which
should plug into its schedule and activity system rather than replace `do_custom`. Mineclonia
also has `mobs_mc.register_villager_profession(title, def)` for the professions we add (builder,
woodcutter, alchemist, keeper).

### Villagers under the mod (first run, 2026-11-30)

With the mod loaded, Mineclonia's villagers claim beds and job blocks, take professions,
gossip, pace the village and work at their job blocks, as vanilla's do. No errors in 150 s of
day. The mod logs that VoxeLibre's `get_activity` is gone and keeps the vanilla schedule.

One conflict found and fixed: Mineclonia's AI calls `gopath(target, speed_bonus, animation,
tolerance, penalties)` for some walks (about 30 in 150 s for four villagers; most of its
walking calls `gopath_internal` directly). Our `gopath` re-planned every one of them through
our planner, whose routes only VoxeLibre's `check_gowp` walks, so none of them reached
Mineclonia's pathfinder. `game.lua` now tells its calls from ours (ours always pass a callback
or `prioritised = true`), and on Mineclonia `init.lua` sends them straight to its pathfinder.

Our own trips (farmer, tavern, keeper and the rest call `gopath` with a callback) are walked
since PR 2 (below). Not yet seen: night (sleep), a generated village, and saving and
reloading.

### Our own trips (PR 2)

Before: a trip of ours planned its route and wrote VoxeLibre-shaped waypoints into
`self.waypoints`, which is Mineclonia's own field; its `navigation_step` walked them and the
server crashed (`pathfinding.lua:3234`, `attempt to perform arithmetic on field 'x'`).

Now (`follower.lua`): our planner still lays the route, and Mineclonia's navigation walks it,
six planner waypoints a leg (`session_navigate`, then `poll_navigation_state` each step from
`init.lua`'s outermost `do_custom`). Mineclonia's pathfinder works doors and jumps itself; given
the whole trip at once it gave up on a 40-node way round a wall and stopped beside it. While a
trip of ours runs, `do_custom` returns false, which skips Mineclonia's AI (`run_ai`), so its
activities don't cancel the walk; the activity it was in is dropped and it picks a new one
after. Mineclonia calls `callback_arrived` itself at the end of every partial path, so on
Mineclonia our callback lives in `_villages_follow.callback` instead. A walk ended elsewhere
(navigation's `stop`, a seat, the church) also ends Mineclonia's navigation
(`follower.end_native`). Vanilla's door action doesn't exist on Mineclonia; ours does nothing
there.

Our trips mostly start from our own claims, which Mineclonia keeps elsewhere: it has `_home` and
`_job_site` where VoxeLibre has `_bed` and `_jobsite` (and keeps them as POIs, not bed or block
metadata). PR 3 (below) maps them.

### Claims and `_id` (PR 3)

Mineclonia villagers have no `_id`, which the mod keys on in about 56 files (claims,
possessions, logs, the duplicate check), and keep their claims in `_home` and `_job_site`, as
points of interest, where the mod reads `_bed`, `_jobsite` and the node's `villager` meta in
about 60. Rather than touch every module, `mineclonia_claims.lua` makes a Mineclonia villager
look like a VoxeLibre one, with Mineclonia owning every claim:

- `activate` gives it an `_id` (32 hex digits from a `PcgRandom` seeded by the clock, as
  VoxeLibre's `mcl_util.gen_uuid`; `math.random` is not seeded, and the first version handed
  out the same ids on every start, which the duplicate check would have culled). Mineclonia
  saves it with every other field.
- `sync`, at the top of each step, copies `_home` to `_bed` and `_job_site` to `_jobsite` and
  keeps the `villager` mark on both nodes (written again every 5 s in case a module cleared it).
  A job block of one of our roles (jukebox, pulpit, bench, stand) stays while Mineclonia gives
  none.
- `release` lets a claim go through Mineclonia (`relinquish_home`, `relinquish_job_site`): the
  unreachable-claim release and the player's-bed release in `navigation.lua`.
- The copies are never saved. Mineclonia's `post_load_staticdata` takes a villager saved with
  `_bed`, `_jobsite`, or `state` with `_bell` for an old VoxeLibre villager and "upgrades" it.
  Seen with the strip turned off: a reloaded villager came back with a new `_id` and its 3 trades
  gone.
- Off on Mineclonia, since they would fight its claims: `job_seek.lua` (its own
  `acquire_job_site` employs), `bed_swap.lua`, `nitwit.lua` (VoxeLibre's demotion only).

Still to look at: `births.lua` (Mineclonia breeds villagers itself), `child_jobs.lua`, and the
roles that claim their own blocks (keeper, Builder, cleric's pulpit, alchemist, woodcutter).

Doors: the planner goes by the `door` and `door_iron` groups, which Mineclonia's doors
(`mcl_doors:door_<wood>_b_1` and the like) have too, and their leaf box and the way a toggle
turns it are VoxeLibre's. Only the open state differed: VoxeLibre names it (`_1` closed, `_2`
open, `_3`/`_4` mirrored), Mineclonia names only `_1`/`_2`, swaps them on every toggle, and
keeps `is_open`/`is_mirrored` in the door's meta. On Mineclonia `cells.door_state` reads the
meta and `doors.variant` takes it, so an iron door counts as open only when it is (a mirrored
one shut at `_2` read as open). For wooden doors it changed nothing the planner decides. The keeper's and the Builder's `gopath` wrappers
refuse walks to a job block, so vanilla never hands them a profession; Mineclonia's calls now
pass them by, and its job search mostly calls its pathfinder directly anyway. When those roles
come to Mineclonia, they need another way to keep its job search off them.

### Jumping (2026-11-30, thinkpad world)

In a real Mineclonia village (seed 2001, savanna), villagers on a grass path hopped in place
below the next block of ground and their walks ended "stopped short". `init.lua` set
`jump_height` to 5, VoxeLibre's tuning. Mineclonia's physics is Minecraft's: `jump_height` is
a launch speed of 8.4 (0.42 blocks a tick) against far stronger gravity, so 5 lifted a villager
about 0.4 nodes, and only its 0.6 step height got it onto anything. A grass path is 15/16 high,
so the full block beside it is a 1 1/16 step. Every villager had this, Mineclonia's own walks
too. On Mineclonia `jump_height`, `walk_velocity` and `run_velocity` now stay Mineclonia's (it
walks by `movement_speed`). The headless check's trip now ends with this step.

Mineclonia keeps bed and job claims (POIs) in mod storage, outside the map. A test world
reused with only `map.sqlite` deleted keeps the old claims, and its villagers find every bed
and job block taken.

### Animals

The leatherworker's herd (`herd.lua`) walks a cow that strays too far back with
`cow:gopath(home, nil, true)`, VoxeLibre's (target, callback, prioritised). A cow's gopath on
Mineclonia is Mineclonia's (target, speed_bonus, animation): `true` became the cow's walk
animation and its next waypoint crashed the server (`effects.lua:234`, thinkpad world
2026-11-30). On Mineclonia it is `cow:gopath(home)`.

### Village generation

The mod's village planner replaces VoxeLibre's `settlements.create_site_plan`,
`place_schematics`, `terraform` and `schematic_table`, across about 20 files (`site_planner.lua`,
`village_*.lua`, the `*_schematic.lua` buildings, `church_site.lua`, `keeper_supply.lua`,
`builder.lua`).

On Luanti 5.14 and later, Mineclonia generates villages procedurally in emerge threads through
`mcl_levelgen`, Minecraft-style. `mcl_villages.register_building` and
`register_on_village_placed` are documented there as obsolete, and none of the `settlements.*`
calls above exist. Our planner can't run on Mineclonia.

Options:

1. **Recommended: keep Mineclonia's generated villages as they are.** Our extra buildings (tavern,
   church, market, library and so on) arrive afterwards: the Builder builds them over time, or
   they are placed the first time a village is loaded. Fits the direction above and is the least
   work.
2. **Register our buildings with Mineclonia's generator** (`mcl_levelgen.register_building_v2`,
   see `mcl_villages/schemgen.lua`), so they appear at generation time. Villages come out more
   complete, but this ties us to an API Mineclonia is still changing.

Decided (2026-11-30): option 1, the buildings placed the first time a village is loaded. See
"Our buildings in a Mineclonia village" below.

### Food on Mineclonia (2026-11-30, thinkpad world)

Two game days after the restart, 12 of 15 villagers were starving. Our food comes through the
tavern, its keeper and the market, which a Mineclonia village does not have; every villager's
pouch was empty. Mineclonia has a food chain of its own: its farmers harvest, bake bread and
keep it, with carrots and potatoes, in their `_inventory` (food points as ours: bread 4, a crop
1), but its villagers never eat; food only makes them willing to breed, and farmers share it
only above 24 points. Hunger does not kill: a starving villager produces at a quarter of the
rate and cannot become a parent. Decided: bring our buildings first, so our food chain runs as
on VoxeLibre, rather than bridging to Mineclonia's food or turning hunger off.

### Tools

`tools/lv_climb`, `tools/lv_probe` and `tools/lv_town` hard-code `gameid = mineclone2`.
`lv_town` also builds its village through VoxeLibre's planner (`settlements.create_site_plan`), so
it needs its own Mineclonia path.

## Our buildings in a Mineclonia village (design)

Mineclonia's village stays as it generated. The first time one is loaded, the mod places its
own buildings beside it, from the schematics it already ships, and staffs them as on
VoxeLibre.

**What is placed.** The buildings our economy needs that a Mineclonia village lacks, in this
order: the tavern (keeper, jukebox, pantry, plates; where villagers eat) and the butcher (who
cooks for it), then the church (pulpit, cleric, the parish register). The market needs no
building: its stalls stand on the plaza by the bell (`market_site.lua`) on holidays. A
Mineclonia village has its own smiths, library, farms and houses, so ours stay out. The
tavern, butcher and the rest are in `schematics/` already; every node name in them exists in
Mineclonia, directly or through its aliases for VoxeLibre names (checked headless,
2026-11-30). The church is VoxeLibre's stock church furnished in memory
(`church_schematic.lua`), not a file of ours: it is exported furnished into `schematics/`,
CC-BY-SA 4.0 with its credit in `LICENSE-media.md`, as the tavern was.

**A village and its first load.** A Mineclonia villager keeps its village's bell in `_bell`
(a POI, as its bed and job block), so a village is its bell. When a villager is active with a
`_bell` that has no record of ours, the village is new to the mod: its record
(`village_index.lua`, keyed by the bell's position) is made at once, marked "placing", so it
is placed once, and the area round the bell is generated (`core.emerge_area`) before planning.
A record that says "placed" is never planned again, so a player's changes stand. Villages the
mod's VoxeLibre code recorded never meet this path: it runs only on Mineclonia.

**Where.** The tavern and the church belong in the middle of the village, but placed after
Mineclonia's village they would find free ground only at its edge: round the bell its houses,
streets and fields have taken it. So they may replace part of the village near the bell
(decided 2026-11-30). Candidate sites are tried outward from the bell, level within the
planner's tolerance once cleared, and each is scored by its distance from the bell plus what it
replaces:

- free ground: nothing added;
- a field, a garden or decoration (crops and farmland, flowers, lamp posts, fences, hay):
  a little (0.02 a column: a tavern footprint all field adds 3.2);
- a Mineclonia house: 5 each, so a house goes for a site 5 nodes nearer, and only if the village can spare its beds (beds left, not
  counting the house's, at least its villagers plus two for births; the thinkpad village has
  29 beds for 15). A house the footprint touches goes whole: its extent is the connected
  non-natural nodes from where the footprint meets it, and what lies outside the footprint is
  cleared down to the ground round it.

Never replaced: the bell, a job block a villager has claimed, and street cells (grass path),
so every house stays reachable. The site with the lowest score wins; the tavern is placed
first, then the church, kept apart as the planner keeps any two buildings. The butcher can be
anywhere, so it takes the nearest free site and replaces nothing. A villager whose bed went
with a house has its claim released (`mineclonia_claims.release`), and Mineclonia's job and
bed search finds it another. What was replaced is logged and listed in the village's record.

Finding sites reuses `site_planner.plan`'s footprint checks (level, dry, apart) with a stand-in
for the four `settlements` calls it uses (`schematic_table`, `find_surface`,
`check_distance`, `surface_mat`); the scoring above is new, a function of a scan of the
area round the bell, so it is tested without the engine.

**Placing.** `core.place_schematic` with the shipped file, then what VoxeLibre's
`place_schematics` and our wrappers do after it: the ground under the footprint filled, the
nodes a schematic does not construct constructed (`village_buildings.CONSTRUCT`, the tavern's
plates), chests left empty, and a path laid from the door to the nearest of the village's
paths. The record lists each building, as on VoxeLibre, so the Builder and the census see it.

**Staffing.** On VoxeLibre `village_staffing.lua` pairs job blocks with the villagers the
generator spawns as it places the buildings. On Mineclonia the villagers already live there,
so the new buildings are staffed from them: the butcher's smoker is left to Mineclonia's job
search (a smoker is its butchers' job block), and the tavern's jukebox, a role of ours
(`keeper.lua`: a keeper is a butcher underneath), goes to a villager Mineclonia left without
work (5 of 15 on the thinkpad world), claimed the way `job_blocks.lua` claims it. Whether
that claim holds under Mineclonia's job search is checked here, the open item from the claims
work.

**Steps,** a PR each:
1. Bells and records: a village found by a villager's `_bell`, its record made and marked
   once. Headless: a bell and a villager on the platform make one record, a reload none.
   Done (`mineclonia_village.lua`): the first villager seen with a bell no record lies within
   48 of starts one, centred on the bell, `game = "mineclonia"`, `placement = "pending"`;
   step 2 places from that mark. The emerge round the bell moves to step 2, where the
   planning needs it.
2. Planning and placing the tavern and the butcher, in two PRs: (a) the site scoring as plain functions
   (tests: free ground beats a field beats a house at the same distance; a house goes only
   with beds to spare; never a claimed job block or a street), done in `mineclonia_sites.lua`;
   (b) placing. Headless: on a
   platform with houses round a bell, the tavern lands next to the bell, the houses it
   replaced are gone whole, their villagers rehoused, every door reachable. Done
   (`mineclonia_layout.lua`, `mineclonia_buildings.lua`): a site is taken only if a path
   leads from its entrance to a street (the entrance faces the bell when that side has one,
   else the other way); the schematic goes one node above the site's floor, its containers,
   smoker, jukebox and plates constructed, and a grass path is laid to the street. The
   rotation is Luanti's `blitToVManip` (at 90 a cell's x becomes its z), confirmed headless by
   the doors landing where predicted.
3. Staffing them: a keeper on duty, the butcher cooking, a dinner served. On the thinkpad
   world: diners at the tavern, hunger falling back. First part done:
   - Mineclonia's villagers find job blocks through a search cache (`mcl_util`
     `spatialindex.lua`) that reads each 16-node section once and hears of later nodes only
     through `on_placenode`, which `place_schematic` does not fire. So nobody took the smoker
     we placed until a restart. `mineclonia_buildings.lua` now calls those caches' own
     `on_placenode` handlers (found by their source file; the other handlers want a player)
     for the job blocks and beds it places.
   - `keeper.lua` counts a nil profession as unemployed (Mineclonia's), so an unemployed
     villager takes the jukebox by day instead of only in the evening's take-over.
   - The take-over lets the old job go through Mineclonia (`mineclonia_claims.release`).
     Before, its `_job_site` was copied back over the jukebox claim and left the jukebox to
     the next villager: on the thinkpad world a cleric and another villager both became its
     keeper in one second, and the cleric lost its job.
   - A villager on one of our roles skips Mineclonia's `acquire_job_site`
     (`mineclonia_claims.holds_own_job`): a keeper is a butcher underneath and would walk off
     to claim a free smoker.

   Headless (`--scenario place`): one villager takes the smoker and another the jukebox
   (without the cache fix, nobody takes the smoker). Still open: the food reaching the tavern.
   Mineclonia's farmers harvest into their own `_inventory`, which our market does not see,
   so the farmers have nothing to sell.
4. The church exported and placed; the pulpit and cleric staffed. Done:
   - `schematics/church.mts` is VoxeLibre's stock church as `church_schematic.lua` furnishes it,
     written by `tools/church_mts.py`, without the dirt foundation layer VoxeLibre sinks into
     the ground, so the steps at its west doorway start at the ground. Every node name in it
     exists in Mineclonia through its aliases (thinkpad world, 2026-12-01).
   - It is placed after the tavern and before the butcher, scored like the tavern.
   - Each building is planned once, in the record's `planned`. A village placed before the
     church (the thinkpad world) is handed over again on its next load for the church alone.
     Its tavern and butcher are kept clear: their footprints count as taken, and a site whose
     "house" reaches into one of them is refused. Records from before `planned` count the
     tavern and butcher as planned.
   - `cleric.lua` counts a nil profession as unemployed on Mineclonia, as `keeper.lua` does,
     so a villager Mineclonia left without work takes the pulpit.

   Headless (`--scenario place`): the tavern, then the church facing the bell with its doorway
   open and the pulpit at its place, then the butcher, each with a path to a street.

## Plan

1. **Compat layer.** One module that detects the game and covers item names and mob movement
   (`gopath`, jump, turn). The tests and the probe and town tools take the game as a parameter.
   Started: `game.lua` detects the game and keeps Mineclonia's own `gopath` calls on its
   pathfinder (PR 1); our own trips walk on Mineclonia's navigation (PR 2); claims and `_id`
   (PR 3). Next: watch the thinkpad world for what our jobs do now they start; door names in
   the planner; births and the roles that claim their own blocks.
2. **Villager behaviour on Mineclonia's schedules.** Our systems become activities or hooks in its
   schedule; keep its sleep, gossip, panic, bell and golems. Check with villagers in a real
   Mineclonia village.
3. **Village buildings,** placed beside Mineclonia's on a village's first load (see the design above).
4. **Align VoxeLibre.** Where Mineclonia's behaviour differs and is reasonable, change the
   VoxeLibre side to match.

## Headless check

```sh
LUANTI=/usr/bin/luanti LUANTI_USER=~/.minetest tools/lv_mineclonia/run.sh [--seconds 150] [--mod-dir PATH]
```

Builds a flat Mineclonia world in scratch with a stone platform, 4 beds, 4 job blocks and a
bell, adds 4 villagers and logs each one's place, profession, schedule, bed, job block and
Mineclonia activity every 15 s. It passes when each claims a bed and a job block and walks at
least 24 nodes, none of Mineclonia's `gopath` calls is kept from its pathfinder, and a trip of
ours (villager 1 sent round a wall, through a gap at its far end, from 40 s) arrives at its
target within 60 s, up the full-block step from a grass path past the gap. Each villager must
have an `_id`, `_bed` and `_jobsite` matching `_home` and `_job_site` and the claim marks, and
villager 2, saved and made again at 120 s, must keep its `_id`, profession, trades and home, and
the mod must find the village by its bell exactly once, at the platform's bell. The
platform is fenced so no villager wanders out of the loaded area. It also
lists the item names Mineclonia lacks. It needs `mcl_cozy`; by default it borrows VoxeLibre's
(`LV_MCL_COZY` to change).

The `place` scenario (`run.sh --scenario place`) builds a village on the flat world instead: a
cross of grass-path streets through a bell, four 7x7 houses with a bed each in every quarter
near it, two larger ones further out with six beds each, four villagers. It passes when the
tavern stands within 20 of the bell having replaced a house, both buildings' doors are where
`mineclonia_layout.rotate` puts them, every house is standing whole or gone whole, the butcher
replaced nothing, both have a path to a street, and every villager has a bed.

The `stall` scenario (`run.sh --scenario stall`) finds a spot for a market stall, puts it up with
Mineclonia's tables and item frames and packs it away. It passes when both frames show their
item and packing leaves air, no dropped items and no display entities.

## Quick load check

```sh
S=<scratch>/mcla
mkdir -p $S/user/mods $S/user/games $S/world
ln -s ~/.minetest/mods/mcl_decor $S/user/mods/mcl_decor
ln -s ~/.minetest/games/mineclone2/mods/PLAYER/mcl_cozy $S/user/mods/mcl_cozy  # or a separate install
ln -s <repo> $S/user/mods/living_villages
ln -s ~/.minetest/games/mineclonia $S/user/games/mineclonia
printf 'gameid = mineclonia\nbackend = sqlite3\nload_mod_mcl_decor = true\nload_mod_mcl_cozy = true\nload_mod_living_villages = true\n' > $S/world/world.mt
LUANTI_USER_PATH=$S/user timeout 60 luanti --server --world $S/world --gameid mineclonia \
	--port 30777 --logfile $S/server.log
grep ERROR $S/server.log
```

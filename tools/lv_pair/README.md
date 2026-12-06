# A/B pairs on the standard test village

ColonyFood ran for more than 1,000 game days across about 40 versions of the code. By then it
showed problems a new village never would, and it could only test one version at a time. These
tools test a branch the way a new village meets it. Two copies of one freshly built village run
side by side on the thinkpad, each on its own code, and their numbers are compared day by day.

Three parts:

- **`tools/lv_town/`** builds the standard village once, headless on this machine, as a
  template world.
- **`tools/lv_world/`** runs persistent worlds on the thinkpad. It used to live in
  `~/.cache/lv_probe_keep/lv_world`. It holds `lvw.sh`, `push-mod.sh` and the `lv_keep`
  world mod, which keeps a village running with no player on and logs a daily line per
  villager.
- **`tools/lv_pair/`** starts a pair, stops it, and compares the two runs.

## The standard village

`tools/lv_town/build.sh` makes a flat world (`mg_name = flat`, no caves, dungeons, lakes,
hills or decorations) and runs the `lv_town` world mod's setup. The setup:

1. digs a pond near spawn;
2. builds a village at spawn with `living_villages`' own planner, buildings, stash chests and
   staffing, as a generated village is built;
3. gives every trade that has nobody a job block on open ground: farmer, fisherman, fletcher,
   shepherd, librarian, cartographer, armorer, butcher, weapon smith, tool smith, cleric, mason,
   leatherworker, keeper, Builder, woodcutter and alchemist. It adds tower houses if too few
   villagers are out of work, and leaves 2 out of work as labourers (`--labour N` for more);
4. adds four chickens by the butcher's smoker, four cows by the leatherworker's cauldron, an
   oak grove, sugar cane along a channel, poppies and the quarry (a cobblestone generator), and puts a chest by any bed that has no
   stash;
5. writes `census.json`, plus `lvw.conf` with `lv_keep`'s centre and the spawn point;
6. saves the village in `twin/` for its Mineclonia twin (below), then shuts down.

The build fails, and says why, if the tavern or the church is planned more than 32 blocks
from the bell, if any door has water within 2 blocks or water 2 deep within 5 (the farms'
1-deep irrigation a few blocks off is allowed), if any trade is missing, if a villager has no stash, if
there are fewer than two chickens or two cows, or if there isn't exactly one bell (one village). The
`lv_town` mod stays in the template, and it declines every village VoxeLibre would
generate, so the test village is the only one however far the world grows, and `lvw.conf`
turns pillager outposts off (`mcl_disabled_structures`); the flat world's `nodecorations`
already keeps mapgen structures out. The cows and
sheep come from the leatherworker's herd and the shepherd's flock, which seed themselves.

```sh
tools/lv_town/build.sh --seed 1 --push   # about 10 minutes; prints the census
```

`--ref` picks the `living_villages` code the village is built with (default `origin/main`).
The template keeps that version in `built_with`, and the code under test replaces it when a
run starts. Rebuild the template only when the village itself should change: every pair run
on the same template starts from the same world.

### The Mineclonia twin

To compare the two games on one village, the build saves the village as it stands, so a
Mineclonia world can rebuild it block for block (`tools/lv_town/mod/lv_town/twin.lua`). The
template's `twin/` folder holds:

| File | What it holds |
|------|---------------|
| `village.mts` | Every node in the forceloaded area, from 16 below the ground to 40 above, air included |
| `meta.lua` | Each node's metadata there: chests and their contents, stash and claim marks |
| `mobs.lua` | Every mob there. Villagers keep their `_id`, profession, trade tier, bed, job block and every `_villages_*` field; other mobs keep their name and place |
| `twin.json` | The box, the ground's height, and how much was saved |

`tools/lv_twin/build.sh` rebuilds that village in a flat Mineclonia world, headless, and
packs it as a template (`LVTwin-<seed>.tar`). It places every block, puts back each chest's
contents and marks, and adds the same villagers and animals in the same places. Each
villager claims its saved bed, workplace and the bell through Mineclonia's own claim
functions, so Mineclonia records them. Our own roles (keeper, builder, alchemist,
woodcutter) keep their flags and their block.

```sh
tools/lv_town/build.sh --seed 1          # the VoxeLibre village, with twin/
tools/lv_twin/build.sh                   # about 3 minutes; LV_TOWN_WORK must match
```

It prints, and writes to `twin_report.json` in the template:

- block names Mineclonia has no block for, even through its aliases;
- chests holding items Mineclonia lacks;
- each villager whose job, bed, workplace, stash or role differs from VoxeLibre's, and what
  stands at both workplaces. Mineclonia's `weaponsmith` and `toolsmith` count as VoxeLibre's
  `weapon_smith` and `tool_smith`.

Seed 1 on 2026-12-04: all 144 kinds of block, all 131 chests and job blocks, and all 23
villagers kept everything.

The twin's `lvw.conf` turns off `living_villages_mineclonia_buildings`. The village already
has our tavern, butcher and church; with it on, our code built a second church over the
first and took the cleric's pulpit.

The census also logs how far the beds are from the keeper's jukebox and the cleric's block.
Seed 1 on 2026-12-06 (77b4a96): tavern and church 16 from the bell, beds a mean 32 from the
tavern and 37 from the church, 36 doors and none wet. Seeds 3-6 failed (mushroom island, no
plan, trades whose job blocks nobody took).

The twin carries its own `mcl_cozy` in `worldmods`, since Mineclonia has none.

To run the two games side by side, on the same code:

```sh
scp LVTown-1.tar LVTwin-1.tar rodri@thinkpad-win11:
tools/lv_world/push-mod.sh origin/main vm
# on the thinkpad
~/lvw.sh new vm-vl ~/LVTown-1.tar && ~/lvw.sh new vm-mc ~/LVTwin-1.tar
~/lvw.sh start vm-vl 30124 vm mcl_doWeatherCycle=false
~/lvw.sh start vm-mc 30125 vm mcl_doWeatherCycle=false
```

`compare.sh --logs` compares their logs as it does a pair.

## Running a pair

```sh
tools/lv_pair/run.sh food main feature/my-branch   # worlds food-a (main) and food-b (branch)
tools/lv_pair/compare.sh food                     # one row per game day, then the means
tools/lv_pair/stop.sh food
```

- `run.sh` pushes each ref as its own tarball (`push-mod.sh <ref> <tag>`). Nothing is
  checked out, so a branch only needs to be committed.
- Both worlds start with the weather cycle off (`mcl_doWeatherCycle = false`), so they stay
  clear. A thunderstorm sends every villager to bed at any hour, and two copies draw their
  weather apart: in pair e3 one copy slept through a storm of 1.3 game days and served no
  dinner, while the other had rain.
- It makes both worlds fresh from `~/LVTown-1.tar` (`--template`) and starts them on ports
  30124 and 30125 (`--ports`). Port 30123 stays ColonyFood's.
- Both worlds run until stopped. `lv_keep` skips nights, so a game day takes about 11.5
  minutes.
- Players can join either world on its port.

`compare.sh <name>` fetches both current logs. `--logs A B` compares two logs you already
have, and `--from DAY` drops the days before DAY. For each side the columns are:

| Column | Meaning |
|--------|---------|
| din/dem | Diners at the tavern that evening, out of the keeper's demand |
| $ | The posted dinner price |
| hun | Hungry plus starving adults at the work bell, out of all adults |
| money, top | All villagers' emeralds, and the share held by the richest three |
| trd, em | Trades (face to face and from stashes), and the emeralds they moved |
| dsh | Dishes the butcher cooked |
| kb | Lots the keeper bought |
| fai | Trade trips given up |
| x | Deaths |

The means are taken over the days both sides finished.

### A pair on this machine

`local.sh` runs a pair here instead, for a second pair alongside the thinkpad's. Run one
pair per host at a time: two servers are what each machine runs side by side.

```sh
scp rodri@thinkpad-win11:LVTown-1.tar ~/.cache/lv_pair/   # the same village as the thinkpad
tools/lv_pair/local.sh run fuel experiment/a experiment/b
tools/lv_pair/local.sh compare fuel
tools/lv_pair/local.sh stop fuel
```

It needs `luanti` with the mineclone2 game and mcl_decor among the user mods. Worlds and
their `server.log` are kept in `~/.cache/lv_pair/<name>/{a,b}` (`LV_PAIR_LOCAL`).

## How much is noise

Two copies of the same world on the same code still drift apart, because timing differs from
run to run. Before trusting an A/B difference, run an A/A pair (`run.sh aa main main`) for
about 15 game days and compare it. Any gap between its two columns is noise, and an A/B
difference no bigger than that shows nothing.

A/A noise floor, measured on pair `aa` (main 5c7f5c5 on both copies of LVTown-1, 24 game
days, 2026-11-22). Means per day:

| | diners | demand | price | hungry | trades | emeralds | dishes | keeper buys | fails | dead |
|---|---|---|---|---|---|---|---|---|---|---|
| A | 7.2 | 11.4 | 31.67 | 6.4 | 7.3 | 268.7 | 2.7 | 0.3 | 8.7 | 1 |
| B | 8.5 | 11.3 | 22.79 | 4.8 | 6.8 | 258.8 | 3.3 | 0.2 | 4.9 | 2 |

Read an A/B difference against these gaps:
- Diners, demand, trades, emeralds and dishes held within about 20% over 24 days.
- The dinner price drifted by a third, and failed trips nearly doubled, so neither shows
  much over a short run.
- Hungry adults differed by 1.6.
- The deaths were the same labourer smothered in its own grove tree, in both copies.

Over the first 5 days the two copies differ more: one day's diners differed by 7.

## lvw.sh

Each world records the pid of its own server, so several can run at once:

```sh
~/lvw.sh new <name> ~/LVTown-1.tar      # a fresh world from a template
~/lvw.sh start <name> [port] [tag]      # ~/lvmod-<tag>.tar, or ~/lvmod.tar for tag main
~/lvw.sh stop <name>
~/lvw.sh status                         # every world, and which are running
~/lvw.sh path <name>                    # the current log, for scp
```

`push-mod.sh [ref] [tag]` packs any ref, with this checkout's `lv_keep`. With no arguments it
packs `HEAD` as `main`, which is what `lvw.sh start ColonyFood` has always used.

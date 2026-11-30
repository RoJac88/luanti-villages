# Mineclonia port

**Status: TO DO.** Not started. This records what a first look found (2026-11-30) and the
direction agreed, so the work can pick up from here.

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

That run had no villagers loaded, so none of our villager code ran. Running villagers in a real
Mineclonia village is the next check.

### Item names

About 49 of the 537 item names the mod uses don't appear in Mineclonia's source. Most are tree
and wood nodes (`mcl_core:birchtree`, `mcl_core:sprucesapling`, `mcl_mangrove:mangrove_door`,
cherry and bamboo doors, fences and stripped bark), which Mineclonia moved into `mcl_trees` and
may still provide as aliases. A few exist only in VoxeLibre, such as `mcl_mobitems:aery_charge`
and `mcl_mobitems:earthen_ash`. Each one needs checking on the real engine
(`core.registered_items` after aliases), not by text search.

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

Not decided yet.

### Tools

`tools/lv_climb`, `tools/lv_probe` and `tools/lv_town` hard-code `gameid = mineclone2`.
`lv_town` also builds its village through VoxeLibre's planner (`settlements.create_site_plan`), so
it needs its own Mineclonia path.

## Plan

1. **Compat layer.** One module that detects the game and covers item names and mob movement
   (`gopath`, jump, turn). The tests and the probe and town tools take the game as a parameter.
2. **Villager behaviour on Mineclonia's schedules.** Our systems become activities or hooks in its
   schedule; keep its sleep, gossip, panic, bell and golems. Check with villagers in a real
   Mineclonia village.
3. **Village buildings,** per the option chosen above.
4. **Align VoxeLibre.** Where Mineclonia's behaviour differs and is reasonable, change the
   VoxeLibre side to match.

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

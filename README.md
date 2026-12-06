# Living Villages

Living Villages gives VoxeLibre villagers daily lives. Villagers sleep in their beds, have children
when there's room, fish, keep taverns, and meet for dinner in the evening. The mod keeps
VoxeLibre's own trading, professions, and bed-ownership format, so removing it returns the
game's default villager behavior. Child villagers, bed claims, and placed furniture stay in the
world.

## Features

### Village buildings

New villages are larger and hold more villagers. They use the mod's own versions of several
buildings (`schematics/`), each with a bed:

- **Blacksmith, library and tavern:** the stock layouts with a small bedroom added. The library
  also has a room for the leatherworker's cauldron. The tavern's pantry has a chest the keeper
  can reach, and the tavern has no fisherman's barrel.
- **Butcher:** a kitchen with a smoker and a bedroom upstairs.
- **Greenhouse:** takes the place of the farm. It is a walled field around two composters, with
  a seeded chest beside each and two beds.
- **Duplex:** a new two-storey house with four beds.
- **Fisherman's hut:** a small hut with a barrel, a chest and a bed. It is built only where its
  fisherman has water to fish in reach, and is preferred on such sites.
- **Woodcutter's shed:** a shed with a chopping block, a chest and a bed.
- **Tower house:** a stone house with a bed and two chests.

Every village reserves a site for a greenhouse and a tavern, and no two buildings are placed
within two blocks of each other. `living_villages_village_buildings` turns the mod's buildings
off and brings back VoxeLibre's. Existing villages are unchanged.

### Sleep and births

- Villagers lie visibly in their claimed beds at night.
- A village can have a child when a valid bed is unclaimed, as long as two nearby adults own
  beds and no nearby adult is without one. Automatic births are limited to about one every two
  game days in a local area.
- Both parents must also own food: two loaves' worth (8 points) each, as a sign the village
  eats well. A birth doesn't use it up. **A village short of food stops growing by itself.**
  `living_villages_births_need_food` turns this off.
- Breeding with food also needs a free bed, but doesn't wait for the birth timer.
- Beds owned by players don't count. Spawn eggs and curing zombie villagers work as before.

### Farmers

A villager with a composter works its farm through the work stage:

- **Harvests and sows.** Mature wheat, potatoes, carrots and beetroot yield their real drops, which it carries. It sows from what it carries, so a farmer with no seeds plants nothing until it harvests or finds some. It avoids sowing the same crop as the plot's neighbours where it can, because that crop grows slower.
- **Tills.** With seeds and nothing left to sow, it tills beside its field, onto dirt or grass that water will keep wet, up to `living_villages_farm_max_plots` plots. A composter beside water with no field starts one. It never tills a path. The stock farm's kerb keeps its field to its bed.
- **Tends.** With nothing else to do, it tends its growing crops, which ripen faster; a hoe makes tending work better. A better hoe also yields more at each harvest: wood ×1.25, stone ×1.5, iron ×2, gold and diamond ×2.5. Hoes wear out; a farmer buys a new one, and takes up the best it has.
- **Sows what the village wants.** It plants the crop the village pays most for: wheat when bread is wanted, potatoes when baked potatoes are. Two farmers sharing a field each till their own side, so a second farmer adds land.
- **Composts and bakes.** It adds surplus crops and seeds to its composter, takes the bone meal and spends it on the crops furthest from ripe. It bakes wheat into bread.
- **Stores.** It takes large surpluses to its farm's job stash: the chest nearest its composter of those nearer the composter than any bed, within `living_villages_chest_reach` nodes (8), generated or yours, and to no other, so placing a chest nearer moves its storage there. Pointing at a chest says whether it is a job stash or a personal one, and whose. When that chest is full it waits. It takes back seeds and food from any chest in range when short. It never places a chest. With none in range it only composts and hands food out, and a full farmer leaves crops standing. `living_villages_farmer_chest_withdraw` makes chests deposit-only. Trapped, ender and protected chests are left alone.
- **Feeds the village.** It hands food directly to children near its farm, and with the economy off to every villager. With the economy on, adults buy their food: the farmer keeps a few loaves to sell and stocks its chest with the rest for the tavern keeper. Bread is worth 4 points and a crop 1, and a villager wants 12. Food heals, and a fed child grows faster.

A farmer that dies drops what it carries.

### Who takes which job

An unemployed villager takes a free composter it can reach ahead of any other job, including a
tavern or a pulpit, and looks for one up to 96 nodes away (`living_villages_farm_job_radius`), where
other jobs are looked for within 48. If it can't reach any free composter it can take another job,
and tries the composters again five minutes later if it's still unemployed.

### Fishermen

- A villager becomes a fisherman by claiming a barrel, like any other workstation. Breaking the
  barrel of a fisherman nobody has traded with makes it unemployed again. One that has traded keeps
  its profession and looks for another barrel, and only fishes once it has one.
- During work hours it walks to a spot at the water's edge within 32 nodes of its barrel and casts,
  waits, and reels in. Fishing produces no items. Instead it restocks the fisherman's locked trades
  within its current tier. With no water in range it works at the barrel, like any other villager.

### Reputation and gossip

Villagers remember how you treat them and tell each other, as in Java Minecraft. There is no
village score: each villager has its own opinion of each player, and what happened only reaches
others when villagers finish a conversation, a little weaker each time it is retold.

- Trading with a villager or curing a zombie villager lowers that villager's prices for you.
  Hitting one raises its prices, and killing one raises them with every villager who saw it.
- Prices change on a trade's first ingredient, and only for you.
- Iron golems attack a player a villager near them thinks very badly of. Golems you built do not.
- Grudges and favours fade with time, apart from the gratitude for a cure.

`living_villages_gossip` turns it off. The Lookup Tool shows what a villager remembers.

### Getting around

For trips to a bed, workstation, farm plot, or fishing spot, villagers first use VoxeLibre's
normal pathfinding. If that fails, they fall back to a limited route planner that can use
ordinary stairs and wooden doors. Iron doors still block them.

### Churches

- **Pulpit:** `living_villages:pulpit` is a lectern with a purple texture that no profession
  claims as a jobsite. Craft one from a lectern and a purple carpet. A pulpit marks a church, so
  a player-built church works too. It is the mod's only node: if you remove the mod, placed
  pulpits become unknown nodes.
- **Furniture:** newly generated churches lose the brewing stand, get a pulpit beside the altar on the
  congregation's left, and get chairs in place of the stair pews, all facing the altar. Churches that already exist aren't
  refurnished.

### Taverns and dinner

- **Furniture:** newly generated taverns have tables with plates and chairs, a pantry chest
  and a bedroom (see Village buildings). With `living_villages_village_buildings` off, the
  furniture is added to VoxeLibre's own tavern layout instead. Taverns that already exist
  aren't refurnished.
- **Builders:** an unemployed adult that claims a free Builder's bench adds buildings to its
  village. New villages have a Builder's house with a bench and a
  double chest, and the bench can be crafted for an older village. Right-click a Builder to see what
  it is doing and exactly which materials it lacks. Put them in a chest within 32 nodes of the bench,
  or buy the awkward ones (buckets of water or lava, flowers, sea lanterns, a bell) from the window for
  emeralds. It looks for a site close to the village that fits as it stands, or with at most 12 dirt blocks
  broken and 12 placed, and waits if there is none until you clear one. Blocks more than 5 above the floor
  (`living_villages_builder_scaffold_height`) it lays from scaffolding: its own, free, put up next to the
  work and taken down after.
  - By itself it builds what the village needs: houses when every bed is taken, a greenhouse when the
    village goes hungry, a tavern, bell or church near houses too far from one, a workplace for the
    unemployed, and otherwise the mix the village generated with. Right-click its bench to see what is
    next and why.
  - Or order a building on the bench's **Select schematic** tab, from the schematics you exported with
    [schemedit](https://codeberg.org/Wuzzy/minetest_schemedit) (`<world>/schems`, made for you if it is
    missing; the tab says when it is empty or none of its files can be built). An order costs emeralds,
    more for a bigger building, less if the Builder likes you (and more if it doesn't). The Builder takes it
    up in place of anything it has not started yet. If it finds no site, it goes back to what it was doing
    and you can take your emeralds back from the same tab. The materials still have to be supplied as usual.
    Kelp and seagrass cost the block they grow from plus the plant, and go in after the water.
    A schematic's node and slice probabilities and voids are honoured, and job blocks in it are built, unlike
    in stock buildings. Put `<name>.png` or `.jpg` next to `<name>.mts` for a picture in the window, up to
    2 MiB; without one it lists the main materials.
    The window says why a schematic cannot be used, such as blocks this world lacks. A schematic can be up to 32
    layers high, ground layer included. Its width is what limits it: the Builder works from the outside, so the
    middle of each layer must be within its reach (`living_villages_builder_reach`, 15: about 25 across).
  - It keeps going while you are away, more slowly. Villagers stop when no player is near, so when you come
    back, the work hours you were away for are turned into blocks at half the pace this Builder kept on this
    building while you were there (`living_villages_builder_away_factor`), from what is in the chests. Only a
    building it was already putting up when you left gets any: it never starts one, or gets past something in
    the way, while you are gone. Staying near is always quicker.
  - VoxeLibre can't register new professions, so a Builder is a mason underneath, with no trades.
- **Keepers:** an unemployed adult that claims a free jukebox becomes a tavern keeper. The
  jukebox can be a tavern's or one a player placed. A keeper wears a brown apron and sells
  bread, baked potatoes, cooked fish, mushroom stew, and pumpkin pie through the ordinary
  trade window. More of its menu unlocks as players trade with it. A keeper opens the tavern at
  14:00, stays until 18:30, and is the last villager in the village to go to sleep.
  - VoxeLibre can't register new professions, so a keeper is a butcher underneath.
  - A keeper that loses its jukebox after trading keeps its menu and looks for another
    jukebox, not a smoker.
- **Evening visit:** from 15:30, every adult walks to the nearest tavern within 48 nodes of its
  bed and stays until 17:30. An adult that hasn't arrived by 17:00 goes home instead.
  - If a tavern has no keeper, the first villager to reach it takes the job and leaves its old
    one, unless a player has traded with it or it's a farmer.
- **Seating:** guests each take a free chair that faces a table. This works in any tavern,
  including ones players built. Guests never take a chair a player is sitting in, and they get
  up if a player takes their chair. When no seat is free, a guest stands inside.
- **Dinner:** while the keeper is at its jukebox, it serves each seated guest one meal from its
  menu each evening. The meal appears on the plate at the guest's table, and the plate empties
  as the guest eats. The meal is only for show and can't be taken. A keeper never serves on a
  plate that holds a player's item, and a tavern with no keeper on duty serves no meals.
- **Eating:** with the economy on, a villager eats once a day, at dinner: at the tavern if it can
  pay, or else its own cooked food or bread at home. Only a starving villager eats at other hours
  or eats raw crops, and a starving villager walks slower and stops work early.

## Requirements

- [VoxeLibre](https://content.luanti.org/packages/wuzzy/mineclone2/) 0.92.3. Other versions
  may work but haven't been tested.
- These VoxeLibre mods: `mobs_mc`, `mcl_beds`, `mcl_villages`, `mcl_itemframes`, `mcl_lectern`,
  `mcl_wool`, `mcl_farming`, `mcl_composters`, `mcl_bone_meal`, and `mcl_chests`.
- [`mcl_decor`](https://content.luanti.org/packages/EmoryNB/mcl_decor/), which is a separate mod,
  not part of VoxeLibre. Install it from ContentDB.
- Optional: `doc_identifier` (the Lookup Tool) and `mcl_fishing`.
- Optional: [`lv_maps`](https://github.com/RoJac88/luanti_maps) (Explorer Maps). With it, a
  village's cartographer charts every structure `lv_maps` can find in the world (ocean
  temples and ruins, mineshafts, woodland cabins, desert and jungle temples, swamp huts, trial
  chambers) and sells their explorer maps, more of them as it levels up. Without it, the cartographer sells no explorer maps.

## Installation

Put this repository in a directory named `living_villages` inside Luanti's `mods` directory, or
inside a world's `worldmods` directory. Then enable it for your world.

## Admin and testing tools

- **Inspecting villagers:** players with the `server` or `debug` privilege can use VoxeLibre's
  Lookup Tool on a villager to see its AI, bed, workstation, path, fishing, tavern, meal, and
  birth-timing state. Using the tool on a bed or workstation shows which villager owns it. The
  tool works normally on everything else.
- **`/living_villages_goto`** (requires `teleport`): teleports you above the nearest tavern
  that has generated in this world. If no tavern is known yet, it goes to the nearest untried
  spot where VoxeLibre will try to generate a village, predicted from the world seed. Once the
  village has generated, run the command again to reach its tavern, or to move on to the next
  site.
  - `/living_villages_goto any` goes to the nearest known village.
  - `/living_villages_goto new` skips known taverns and tries another site.
  - Each village is logged to `debug.txt` as it generates.
- [`docs/navigation-scenarios.md`](docs/navigation-scenarios.md) has repeatable in-game test
  scenarios for pathfinding and fishing.

## Development

The tests are plain Lua 5.1 scripts that stub the engine, and CI runs them on every push:

```sh
for t in tests/*.lua; do lua5.1 "$t"; done
```

[`AGENTS.md`](AGENTS.md) has a map of the code and the project's conventions.

## License

The code and bundled media are distributed under GPL-3.0; see [`LICENSE`](LICENSE).
Upstream media notices and credits are retained in [`LICENSE-media.md`](LICENSE-media.md).
The sleeping position, bed
occupancy, pose, and wake-up behavior are adapted from Mineclonia's `mobs_mc/villager.lua`.
The villager model and textures come from Mineclonia, and the pulpit texture is a recolored
VoxeLibre texture.
# Market days

On holidays, adult villagers gather around the village bell after church. Eligible
traders open a small stall with two representative profession goods; players can
trade with them as usual. Other villagers wander and converse around the market.
Sellers pack their displays before the evening tavern visit. Stalls use ordinary
tables and invisible item frames, so normal protection, digging, and theft behavior
still applies.

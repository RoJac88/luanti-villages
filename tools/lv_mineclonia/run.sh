#!/bin/sh
# Headless Mineclonia check (docs/mineclonia-port.md): on a throwaway flat Mineclonia world,
# four villagers under the mod must claim a bed and a job block each and walk about. Lists
# the item names the mod uses that Mineclonia lacks after its aliases. Prints the run's log
# and exits 0 on PASS.
#
#   tools/lv_mineclonia/run.sh [--seconds N] [--mod-dir PATH] [--scenario place|stall]
#
# --scenario place builds a village round a bell instead and checks that our tavern and butcher
# are placed in it (mod/lv_mineclonia/place.lua). --scenario stall puts up a market stall and
# packs it away (mod/lv_mineclonia/stall.lua).
#
# Environment: LUANTI (server binary), LUANTI_USER (user directory holding mods/mcl_decor and
# games/mineclonia; found through git by default), LV_MCL_COZY (mcl_cozy, which mcl_decor
# needs and Mineclonia lacks; default VoxeLibre's copy in that user directory),
# LV_MINECLONIA_WORK (scratch directory, default $TMPDIR/lv_mineclonia/<checkout>),
# LV_MINECLONIA_PORT (first port to try).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$here/../.." && pwd)
. "$here/../probe_common.sh"
user=$(lv_user_dir)
luanti=${LUANTI:-/Applications/luanti.app/Contents/MacOS/luanti}
cozy=${LV_MCL_COZY:-$user/games/mineclone2/mods/PLAYER/mcl_cozy}

seconds=150
mod_dir=$repo_root
scenario=default
while [ $# -gt 0 ]; do
	case $1 in
		--seconds) seconds=$2; shift 2 ;;
		--mod-dir) mod_dir=$2; shift 2 ;;
		--scenario) scenario=$2; shift 2 ;;
		*) echo "unknown option $1" >&2; exit 2 ;;
	esac
done
for need in "$user/mods/mcl_decor" "$user/games/mineclonia" "$cozy"; do
	[ -d "$need" ] || { echo "missing $need" >&2; exit 1; }
done

work=${LV_MINECLONIA_WORK:-${TMPDIR:-/tmp}/lv_mineclonia/$(basename "$repo_root")}
world=$work/world
rm -rf "$world" "$work/user"
mkdir -p "$world/worldmods" "$work/user/mods" "$work/user/games"
ln -s "$user/mods/mcl_decor" "$work/user/mods/mcl_decor"
ln -s "$cozy" "$work/user/mods/mcl_cozy"
ln -s "$user/games/mineclonia" "$work/user/games/mineclonia"
lv_stage_mod "$mod_dir" "$world/worldmods/living_villages"
cp -R "$here/mod/lv_mineclonia" "$world/worldmods/lv_mineclonia"
# Every quoted item name in the mod's own code.
(cd "$mod_dir" && grep -ohE '"mc[a-z_0-9]*:[a-z_0-9]+"|"mobs_mc:[a-z_0-9]+"' *.lua) | tr -d '"' | sort -u > "$world/names.txt"
cat > "$world/world.mt" << WORLD
gameid = mineclonia
backend = sqlite3
player_backend = files
auth_backend = files
load_mod_mcl_decor = true
load_mod_mcl_cozy = true
WORLD
cat > "$work/conf" << CONF
mg_name = flat
fixed_map_seed = 7
only_peaceful_mobs = true
server_announce = false
time_speed = 72
max_forceloaded_blocks = 64
lv_mineclonia_seconds = $seconds
lv_mineclonia_scenario = $scenario
living_villages_mineclonia_buildings = $( [ "$scenario" = place ] && echo true || echo false )
CONF

port=$(lv_claim_port "${LV_MINECLONIA_PORT:-30970}" "$work/../ports")
trap 'lv_release_port "$port" "$work/../ports"' EXIT
LUANTI_USER_PATH=$work/user timeout $((seconds + 120)) "$luanti" --server --world "$world" --gameid mineclonia \
	--config "$work/conf" --port "$port" > "$work/server.log" 2>&1 || true
grep "ERROR" "$work/server.log" || true
cat "$world/mineclonia.log" 2> /dev/null || { echo "no result; see $work/server.log" >&2; exit 1; }
grep -q '^PASS' "$world/mineclonia.log"

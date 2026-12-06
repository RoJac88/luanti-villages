#!/bin/sh
# Builds the Mineclonia twin of a standard test village (tools/lv_pair/README.md, "The
# Mineclonia twin"): a flat Mineclonia world rebuilt, headless, from the twin/ folder of a
# VoxeLibre template (tools/lv_town/build.sh), and packed as a template for
# tools/lv_world/lvw.sh new. Prints what Mineclonia lacks and how many villagers kept
# their profession, bed, job block, stash and role.
#
#   tools/lv_twin/build.sh [--template PATH] [--ref REF] [--settle SECONDS] [--push]
#
# --template the VoxeLibre template (default $LV_TOWN_WORK/LVTown-1.tar)
# --ref      the living_villages code that builds it (default origin/main)
# --settle   how long the villagers run before the census (default 60)
# --push     copy the template to the thinkpad (~/LVTwin-<seed>.tar)
#
# Environment: LUANTI (server binary, default /usr/bin/luanti), LUANTI_USER (user
# directory holding mods/mcl_decor and games/mineclonia; found through git by default),
# LV_MCL_COZY (mcl_cozy, which mcl_decor needs and Mineclonia lacks; default VoxeLibre's
# copy in that user directory), LV_TOWN_WORK (where the VoxeLibre template is, default
# $TMPDIR/lv_town), LV_TWIN_WORK (scratch directory), LV_TWIN_PORT (first port to try).
# Leaves the template in $LV_TWIN_WORK/LVTwin-<seed>.tar.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$here/../.." && pwd)
. "$here/../probe_common.sh"
user=$(lv_user_dir)
luanti=${LUANTI:-/usr/bin/luanti}
cozy=${LV_MCL_COZY:-$user/games/mineclone2/mods/PLAYER/mcl_cozy}
town_work=${LV_TOWN_WORK:-${TMPDIR:-/tmp}/lv_town}

template=$town_work/LVTown-1.tar
ref=origin/main
settle=60
push=false
while [ $# -gt 0 ]; do
	case $1 in
		--template) template=$2; shift 2 ;;
		--ref) ref=$2; shift 2 ;;
		--settle) settle=$2; shift 2 ;;
		--push) push=true; shift ;;
		*) echo "unknown option $1" >&2; exit 2 ;;
	esac
done
for need in "$template" "$user/mods/mcl_decor" "$user/games/mineclonia" "$cozy"; do
	[ -e "$need" ] || { echo "missing $need" >&2; exit 1; }
done

work=${LV_TWIN_WORK:-${TMPDIR:-/tmp}/lv_twin}
seed=$(basename "$template" .tar | sed 's/^LVTown-//')
name=LVTwin-$seed
world=$work/$name
rm -rf "$world" "$work/source" "$work/user"
mkdir -p "$work/source" "$world/worldmods/living_villages" "$work/user/mods" "$work/user/games"
tar -xf "$template" -C "$work/source"
source=$(ls -d "$work/source"/*/ | head -1)
[ -f "$source/twin/twin.json" ] || { echo "$template has no twin/ folder; rebuild it with tools/lv_town/build.sh" >&2; exit 1; }
cp -R "$source/twin" "$world/twin"
cp "$source/census.json" "$world/voxelibre_census.json"
cp "$source/lvw.conf" "$world/lvw.conf"
# The village already has our tavern, butcher and church: none placed beside it again, in
# the build or in a run (mineclonia_place.lua). With it on, a second church went over the
# first and took the cleric's pulpit.
echo "living_villages_mineclonia_buildings = false" >> "$world/lvw.conf"
ln -s "$user/mods/mcl_decor" "$work/user/mods/mcl_decor"
ln -s "$cozy" "$work/user/mods/mcl_cozy"
ln -s "$user/games/mineclonia" "$work/user/games/mineclonia"
git -C "$repo_root" archive "$ref" | tar -x -C "$world/worldmods/living_villages"
git -C "$repo_root" log --oneline -1 "$ref" > "$world/built_with"
cp -R "$here/mod/lv_twin" "$world/worldmods/lv_twin"
cat > "$world/world.mt" << WORLD
gameid = mineclonia
backend = sqlite3
player_backend = sqlite3
auth_backend = sqlite3
load_mod_mcl_decor = true
load_mod_mcl_cozy = true
WORLD
cat > "$work/conf" << CONF
mg_name = flat
fixed_map_seed = $seed
mg_flags = nocaves,nodungeons,nodecorations
mgflat_spflags = nolakes,nohills,nocaverns
enable_damage = false
only_peaceful_mobs = true
server_announce = false
max_forceloaded_blocks = 4000
living_villages_mineclonia_buildings = false
lv_twin_setup = true
lv_twin_settle = $settle
CONF

port=$(lv_claim_port "${LV_TWIN_PORT:-30980}" "$work/ports")
trap 'lv_release_port "$port" "$work/ports"' EXIT
echo "building $name from $(basename "$template") with $(cat "$world/built_with") on port $port"
LUANTI_USER_PATH=$work/user timeout $((settle + 900)) "$luanti" --server --world "$world" --gameid mineclonia \
	--config "$work/conf" --port "$port" > "$work/server.log" 2>&1 || true
grep '\[lv_twin\]' "$work/server.log" | sed 's/^.*\[lv_twin\] //'
grep -E 'ERROR|stack traceback' "$work/server.log" | head -5 || true
[ -f "$world/setup.done" ] || { echo "setup did not finish; see $work/server.log" >&2; exit 1; }
# The template: the world without the code under test, which lvw.sh start puts in.
rm -rf "$world/worldmods/living_villages" "$world/force_loaded.txt"
# Mineclonia has no mcl_cozy, which mcl_decor needs: the world carries its own copy, in
# worldmods, so a host's VoxeLibre worlds never see a second one.
cp -RL "$cozy" "$world/worldmods/mcl_cozy"
(cd "$work" && tar -cf "$name.tar" "$name")
echo "template $work/$name.tar"
if $push; then
	scp -q "$work/$name.tar" "${LV_HOST:-rodri@thinkpad-win11}:" && echo "pushed ~/$name.tar"
fi

#!/bin/sh
# Packs a git ref of living_villages, plus this checkout's lv_keep, and copies it to the
# thinkpad as ~/lvmod-<tag>.tar for `lvw.sh start <world> <port> <tag>`. Also copies lvw.sh.
# With an lv_maps checkout beside this one (../luanti_maps, or $LV_MAPS), its HEAD goes in
# too, so cartographers sell explorer maps.
#
#   tools/lv_world/push-mod.sh [ref] [tag]   ref defaults to HEAD, tag to main
#
# Any branch, tag or commit can be pushed without checking it out. The tarball named
# lvmod.tar (tag main) is what lvw.sh starts by default, as ColonyFood always has.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
# The repository's root: git archive run from a subdirectory packs only that subdirectory.
root=$(git -C "$here" rev-parse --show-toplevel)
ref=${1:-HEAD}
tag=${2:-main}
host=${LV_HOST:-rodri@thinkpad-win11}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
git -C "$root" archive --prefix=living_villages/ "$ref" | tar -x -C "$t"
git -C "$root" log --oneline -1 "$ref" > "$t/living_villages/.lvw_version"
cp -R "$here/lv_keep" "$t/"
mods="living_villages lv_keep"
maps=${LV_MAPS:-$root/../luanti_maps}
if git -C "$maps" rev-parse --verify -q HEAD >/dev/null 2>&1; then
	git -C "$maps" archive --prefix=lv_maps/ HEAD | tar -x -C "$t"
	git -C "$maps" log --oneline -1 HEAD > "$t/lv_maps/.lvw_version"
	mods="$mods lv_maps"
fi
name=lvmod-$tag.tar
[ "$tag" = main ] && name=lvmod.tar
(cd "$t" && tar -cf "$name" $mods)
scp -q "$t/$name" "$here/lvw.sh" "$host:"
echo "pushed $tag: $(cat "$t/living_villages/.lvw_version")"
if [ -f "$t/lv_maps/.lvw_version" ]; then echo "with lv_maps: $(cat "$t/lv_maps/.lvw_version")"; fi

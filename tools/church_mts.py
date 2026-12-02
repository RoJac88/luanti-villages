#!/usr/bin/env python3
"""Writes schematics/church.mts for Mineclonia villages (docs/mineclonia-port.md, step 4).

VoxeLibre villages furnish its stock church in memory (church_schematic.lua). Mineclonia has
no such church, so the furnished one is exported here, the same changes made:

    tools/church_mts.py <VoxeLibre>/mods/MAPGEN/mcl_villages/schematics/church.mts

and the bottom layer, a dirt foundation VoxeLibre sinks into the ground, is left out so the
steps at the door start at the ground, as the tavern's and the butcher's do.
"""
import struct
import sys
import zlib

CHAIR_PLUS_X = 3
PULPIT_PARAM2 = 3


def read(path):
    b = open(path, "rb").read()
    assert b[:4] == b"MTSM", "not a schematic"
    ver, sx, sy, sz = struct.unpack(">HHHH", b[4:12])
    o = 12
    probs = list(b[o:o + sy])
    o += sy
    (n,) = struct.unpack(">H", b[o:o + 2])
    o += 2
    names = []
    for _ in range(n):
        (length,) = struct.unpack(">H", b[o:o + 2])
        o += 2
        names.append(b[o:o + length].decode())
        o += length
    d = zlib.decompress(b[o:])
    count = sx * sy * sz
    ids = list(struct.unpack(">%dH" % count, d[:2 * count]))
    return {"ver": ver, "size": [sx, sy, sz], "probs": probs, "names": names, "ids": ids,
            "p1": list(d[2 * count:3 * count]), "p2": list(d[3 * count:4 * count])}


def write(s, path):
    sx, sy, sz = s["size"]
    out = b"MTSM" + struct.pack(">HHHH", s["ver"], sx, sy, sz) + bytes(s["probs"])
    out += struct.pack(">H", len(s["names"]))
    for name in s["names"]:
        e = name.encode()
        out += struct.pack(">H", len(e)) + e
    d = struct.pack(">%dH" % len(s["ids"]), *s["ids"]) + bytes(s["p1"]) + bytes(s["p2"])
    open(path, "wb").write(out + zlib.compress(d, 9))


def index(s, x, y, z):
    sx, sy, _ = s["size"]
    return z * sy * sx + y * sx + x


def furnish(s):
    assert s["size"] == [13, 15, 14], "the stock church changed: %r" % (s["size"],)
    changes = [(10, 3, 6, "mcl_brewing:stand_000", "mcl_wool:purple_carpet", 0),
               (8, 3, 8, "mcl_wool:purple_carpet", "living_villages:pulpit", PULPIT_PARAM2)]
    for x in (3, 5):
        for z in (3, 4, 5, 8, 9, 10):
            changes.append((x, 2, z, "mcl_stairs:stair_wood", "mcl_decor:chair_wooden", CHAIR_PLUS_X))
    for x, y, z, old, _, _ in changes:
        assert s["names"][s["ids"][index(s, x, y, z)]] == old, "the stock church changed at %d,%d,%d" % (x, y, z)
    for x, y, z, _, new, param2 in changes:
        if new not in s["names"]:
            s["names"].append(new)
        i = index(s, x, y, z)
        s["ids"][i] = s["names"].index(new)
        s["p2"][i] = param2


def drop_bottom(s):
    sx, sy, sz = s["size"]
    keep = [i for i in range(sx * sy * sz) if (i // sx) % sy != 0]
    for field in ("ids", "p1", "p2"):
        s[field] = [s[field][i] for i in keep]
    s["probs"] = s["probs"][1:]
    s["size"] = [sx, sy - 1, sz]
    used = sorted(set(s["ids"]))
    remap = {old: new for new, old in enumerate(used)}
    s["names"] = [s["names"][old] for old in used]
    s["ids"] = [remap[i] for i in s["ids"]]


if __name__ == "__main__":
    church = read(sys.argv[1])
    furnish(church)
    drop_bottom(church)
    write(church, sys.argv[2] if len(sys.argv) > 2 else "schematics/church.mts")

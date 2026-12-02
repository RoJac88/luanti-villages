-- Run with: lua tests/game.lua
-- game.lua: which game, and which gopath calls are Mineclonia's own (docs/mineclonia-port.md).
minetest = {}
local game = dofile("game.lua")

assert(game.id == "voxelibre" and not game.mineclonia, "no mobs_mc: VoxeLibre")
assert(game.detect({}) == "voxelibre", "VoxeLibre's mobs_mc has no villager base")
assert(game.detect({villager_base = {}}) == "mineclonia", "Mineclonia's has")

mobs_mc = {villager_base = {}}
package.loaded["game"] = nil
assert(dofile("game.lua").mineclonia, "detected at load from the global")
mobs_mc = nil

local native = game.native_gopath
-- Mineclonia's calls (mcl_mobs, mobs_mc/villager.lua).
assert(native(nil, nil), "gopath(pos)")
assert(native(0.5, nil), "gopath(pos, bonus)")
assert(native(0.6, nil), "gopath(target, 0.6, nil, 0.5)")
assert(native(nil, nil), "gopath(owner_pos, nil, nil, nil, penalties)")
assert(native(1, "run"), "gopath(pos, bonus, animation)")
-- This mod's.
assert(not native(function() end, nil), "gopath(target, callback)")
assert(not native(function() end, true), "gopath(target, callback, true)")
assert(not native({arrived = function() end}, nil), "gopath(target, {arrived, lost})")
assert(not native(nil, true), "gopath(bed, nil, true)")
-- Out of work, and labouring: on Mineclonia no profession is out of work.
local mcla = dofile("game.lua")
assert(game.unemployed({_profession = "unemployed"}) and not game.unemployed({}))
assert(game.labours({_profession = "nitwit", _jobsite = {}}) and not game.labours({_profession = "unemployed", _jobsite = {}}))
mobs_mc = {villager_base = {}}
mcla = dofile("game.lua")
mobs_mc = nil
assert(mcla.unemployed({}) and mcla.labours({}) and not mcla.labours({_jobsite = {}}))
assert(not mcla.unemployed({_profession = "farmer"}))
-- Names as the game has them.
minetest.registered_aliases = {["mcl_core:tree"] = "mcl_trees:tree_oak"}
assert(game.resolve("mcl_core:tree") == "mcl_trees:tree_oak" and game.resolve("mcl_core:cobble") == "mcl_core:cobble")
assert(game.resolve(nil) == nil)
minetest.registered_aliases = nil
print("game: ok")

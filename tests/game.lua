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
-- Turning: VoxeLibre's turn_in_direction when the mob has it, else Mineclonia's set_yaw
-- with the yaw it faces (none crashed on Mineclonia: fisherman.lua, 2026-12-06).
local turned
game.turn_toward({turn_in_direction = function(_, dx, dz, delay) turned = {dx, dz, delay} end}, 1, 2, 3)
assert(turned[1] == 1 and turned[2] == 2 and turned[3] == 3)
local yaw
game.turn_toward({set_yaw = function(_, y) yaw = y end}, 0, 1)
assert(yaw == 0, "facing +z is yaw 0")
game.turn_toward({set_yaw = function(_, y) yaw = y end}, 1, 0)
assert(math.abs(yaw + math.pi / 2) < 1e-9, "facing +x is yaw -pi/2")
yaw = nil
game.turn_toward({set_yaw = function(_, y) yaw = y end}, 0, 0)
assert(yaw == nil, "no direction, no turn")
-- Spawning: mcl_mobs.spawn on VoxeLibre; core.add_entity on Mineclonia, where that call
-- logs a deprecation ERROR.
local spawned
mcl_mobs = {spawn = function(_, name) spawned = "mcl " .. name return true end}
minetest.add_entity = function(_, name) spawned = "core " .. name return true end
assert(game.spawn({}, "mobs_mc:sheep") and spawned == "mcl mobs_mc:sheep")
mobs_mc = {villager_base = {}}
mcla = dofile("game.lua")
mobs_mc = nil
assert(mcla.spawn({}, "mobs_mc:sheep") and spawned == "core mobs_mc:sheep")
mcl_mobs, minetest.add_entity = nil, nil
-- Speeds: VoxeLibre's own; Mineclonia's movement_speed, a run 1.25 of it.
assert(game.walk_speed({walk_velocity = 1, run_velocity = 2}) == 1 and game.walk_speed({walk_velocity = 1, run_velocity = 2}, true) == 2)
assert(game.walk_speed({walk_velocity = 1}, true) == 1)
assert(game.walk_speed({movement_speed = 4}) == 4 and game.walk_speed({movement_speed = 4}, true) == 5)
assert(game.walk_speed({}) == 1)
-- Standing: VoxeLibre's stand(); Mineclonia halts in its tracks.
local stood
game.stand({stand = function() stood = "vl" end})
assert(stood == "vl")
local halted = {halt_in_tracks = function() stood = "mcla" end, set_animation = function(m, a) m.anim = a end}
game.stand(halted)
assert(stood == "mcla" and halted.state == "stand" and halted.anim == "stand")
print("game: ok")

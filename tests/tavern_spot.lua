-- Run with: lua tests/tavern_spot.lua
-- A guest with no chair takes the nearest spot clear of the furniture, walks there and
-- stands still; never on or beside a chair or table while a clear one is free.
local nodes, now = {}, 0
local function key(p) return p.x .. "," .. p.y .. "," .. p.z end
vector = {round = function(a) return {x = math.floor(a.x + 0.5), y = math.floor(a.y + 0.5), z = math.floor(a.z + 0.5)} end}
minetest = {
	get_modpath = function() return "." end,
	get_gametime = function() return now end,
	get_node_or_nil = function(p) return {name = nodes[key(p)] or (p.y == 0 and "floor" or "air")} end,
	get_item_group = function(name, group) return name == group and 1 or 0 end,
}
-- A cell is standing space when it and the one above are air over the floor or a node.
local real_dofile = dofile
dofile = function(path)
	if path:find("common.lua$") then
		return {is_standing_space = function(c)
			local function open(p) local n = nodes[key(p)] return n == nil and p.y ~= 0 end
			local below = {x = c.x, y = c.y - 1, z = c.z}
			return open(c) and open({x = c.x, y = c.y + 1, z = c.z}) and (below.y == 0 or nodes[key(below)] ~= nil)
		end}
	end
	return real_dofile(path)
end
local spot = dofile("tavern_spot.lua")
dofile = real_dofile

local jukebox = {x = 0, y = 1, z = 0}
nodes[key(jukebox)] = "jukebox"
-- A table at (2,1,0) with chairs at (3,1,0) and (2,1,1).
nodes[key({x = 2, y = 1, z = 0})] = "table"
nodes[key({x = 3, y = 1, z = 0})] = "chair"
nodes[key({x = 2, y = 1, z = 1})] = "chair"

assert(spot.kind({x = 2, y = 1, z = 0}) == nil, "not the table's own cell")
assert(spot.kind({x = 2, y = 2, z = 0}) == nil, "not on the table")
assert(spot.kind({x = 1, y = 1, z = 0}) == 1, "beside the table: a last resort")
assert(spot.kind({x = 0, y = 1, z = 3}) == 2, "clear")

-- From beside the table, the nearest clear cell, not the one beside it.
local picked = spot.pick(jukebox, "a", {x = 2, y = 1, z = -1})
assert(picked and spot.kind(picked) == 2, "a clear cell: " .. key(picked))
assert(math.abs(picked.x - 2) + math.abs(picked.z + 1) == 1, "a step away: " .. key(picked))

-- A guest walks to its spot, then stands still there.
local pos = {x = 2, y = 1, z = -1}
local walked
local guest = {_id = "a", state = "stand", object = {get_pos = function() return pos end},
	gopath = function(_, target) walked = target return true end,
	cancel_navigation = function(self) self.cancelled = true end, halt_in_tracks = function() end,
	_villages_tavern_target = jukebox}
assert(spot.stand(guest, jukebox) == true and walked, "walks")
assert(spot.kind(guest._villages_tavern_spot) == 2 and not spot.still(guest))
local mine = guest._villages_tavern_spot
pos = {x = mine.x + 0.2, y = mine.y + 0.01, z = mine.z}
assert(spot.stand(guest, jukebox) == false and spot.still(guest) and guest.cancelled, "there: still")

-- Another guest never takes it.
local other = {_id = "b", state = "stand", object = {get_pos = function() return {x = mine.x, y = 1, z = mine.z} end},
	gopath = function() return true end}
spot.stand(other, jukebox)
assert(key(other._villages_tavern_spot) ~= key(mine), "its own spot")

-- Released when it leaves; after HOLD_SECONDS an abandoned spot frees itself too.
spot.release(guest)
assert(not guest._villages_tavern_spot and not spot.still(guest))
assert(spot.pick(jukebox, "c", mine) and key(spot.pick(jukebox, "c", mine)) == key(mine), "free again")
now = now + spot.HOLD_SECONDS + 1
assert(key(spot.pick(jukebox, "c", other._villages_tavern_spot)) == key(other._villages_tavern_spot), "lapsed")

-- A spot it cannot walk to is passed over.
local stuck = {_id = "d", state = "stand", object = {get_pos = function() return {x = 1, y = 1, z = 0} end},
	gopath = function() return false end}
assert(spot.stand(stuck, jukebox) == false and not stuck._villages_tavern_spot)
local skipped = next(stuck._villages_tavern_spot_skipped)
assert(skipped, "noted")
stuck.gopath = function(_, target) stuck.went = target return true end
spot.stand(stuck, jukebox)
assert(stuck.went and key(stuck.went) ~= skipped, "another spot")

-- Only furniture all round: a cell beside it rather than none.
nodes = {[key(jukebox)] = "jukebox"}
for x = -6, 6 do for z = -6, 6 do
	if (x + z) % 2 == 0 and not (x == 0 and z == 0) then nodes[key({x = x, y = 1, z = z})] = "chair" end
end end
local crowded = spot.pick(jukebox, "e", {x = 1, y = 1, z = 0})
assert(crowded and spot.kind(crowded) == 1, "a last resort")

print("tavern_spot: ok")

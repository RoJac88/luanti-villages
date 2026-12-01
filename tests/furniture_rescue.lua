-- Run with: lua tests/furniture_rescue.lua
-- A villager left standing on a table or chair steps down off it after a rest; a seated
-- guest, one passing over or one on the floor stays where it is.
local world, logs = {}, {}
local function key(x, y, z) return x .. ":" .. y .. ":" .. z end
local function put(x, y, z, name) world[key(x, y, z)] = name end
local TABLE, CHAIR, STONE = "mcl_decor:table_oak", "mcl_decor:chair_oak", "mcl_core:stone"
minetest = {
	registered_nodes = {
		air = {walkable = false}, [STONE] = {walkable = true},
		[TABLE] = {walkable = true, drawtype = "nodebox"}, [CHAIR] = {walkable = true, drawtype = "nodebox"},
	},
	get_modpath = function() return "." end,
	get_node_or_nil = function(pos) return {name = world[key(pos.x, pos.y, pos.z)] or "air"} end,
	get_item_group = function(name, group)
		if name == TABLE and group == "table" then return 1 end
		if name == CHAIR and group == "chair" then return 1 end
		return 0
	end,
	log = function(_, text) logs[#logs + 1] = text end,
}
local rescue = dofile("furniture_rescue.lua")

-- A stone floor at y = 8; a table at (0, 9, 0).
local function reset()
	world = {}
	for x = -4, 4 do for z = -4, 4 do put(x, 8, z, STONE) end end
	put(0, 9, 0, TABLE)
end

local function villager(pos)
	local self = {_id = "a2307f"}
	self.object = {
		get_pos = function() return {x = pos.x, y = pos.y, z = pos.z} end,
		set_pos = function(_, to) pos = to; self.moved = to end,
		set_velocity = function() end,
		get_attach = function() return self.attached end,
	}
	return self
end

local function wait(self, seconds)
	local moved = false
	for _ = 1, seconds * 10 do moved = rescue.check(self, 0.1) or moved end
	return moved
end

-- On the table top (an entity sits 0.01 over its floor): stays a while, then steps down
-- to the floor beside it, not onto the next table.
reset()
put(1, 9, 0, TABLE)
local up = villager({x = 0.1, y = 9.51, z = 0})
assert(rescue.on_furniture(up.object:get_pos()) == TABLE)
assert(not wait(up, rescue.REST - 1), "rests first")
assert(wait(up, 2), "then steps down")
assert(up.moved.y < 9 and math.abs(up.moved.y - 8.51) < 1e-9, "onto the floor")
assert(not (up.moved.x == 1 and up.moved.z == 0), "not onto the other table")
assert(rescue.on_furniture(up.moved) == nil)
assert(logs[#logs]:find("villager a2307f stood on mcl_decor:table_oak"))

-- Among tables and chairs all round: the floor beyond them.
reset()
for dx = -1, 1 do for dz = -1, 1 do
	if dx ~= 0 or dz ~= 0 then put(dx, 9, dz, (dx + dz) % 2 == 0 and TABLE or CHAIR) end
end end
local ringed = villager({x = 0, y = 9.51, z = 0})
assert(wait(ringed, rescue.REST + 1), "steps down")
assert(math.max(math.abs(ringed.moved.x), math.abs(ringed.moved.z)) == 2, "the second ring")
assert(math.abs(ringed.moved.y - 8.51) < 1e-9)

-- Crossing a table: off it again before the rest is up, so never moved.
reset()
local crossing = villager({x = 0, y = 9.51, z = 0})
assert(not wait(crossing, rescue.REST - 2))
crossing.object.set_pos(nil, {x = 1, y = 8.51, z = 0})
crossing.moved = nil
assert(not wait(crossing, 1))
crossing.object.set_pos(nil, {x = 0, y = 9.51, z = 0})
crossing.moved = nil
assert(not wait(crossing, rescue.REST - 1), "the rest starts again")

-- Standing on a chair top.
reset()
put(2, 9, 2, CHAIR)
local chair = villager({x = 2, y = 9.51, z = 2})
assert(rescue.on_furniture(chair.object:get_pos()) == CHAIR)
assert(wait(chair, rescue.REST + 1))

-- A seated guest (pinned with its feet in the chair's cell, seat.lua), or one flagged seated,
-- or attached, is never moved.
reset()
put(2, 9, 2, CHAIR)
local guest = villager({x = 2, y = 9 - 0.477, z = 2})
assert(rescue.on_furniture(guest.object:get_pos()) == nil, "a pinned guest is not on the chair")
local flagged = villager({x = 0, y = 9.51, z = 0})
flagged._villages_seated = true
assert(not wait(flagged, rescue.REST * 2))
local riding = villager({x = 0, y = 9.51, z = 0})
riding.attached = {}
assert(not wait(riding, rescue.REST * 2))

-- On the floor: nothing.
reset()
local floor = villager({x = 2, y = 8.51, z = 0})
assert(not wait(floor, rescue.REST * 2))

-- Walled in with no room: left where it is.
reset()
for x = -4, 4 do for z = -4, 4 do
	if x ~= 0 or z ~= 0 then put(x, 9, z, STONE) put(x, 10, z, STONE) put(x, 11, z, STONE) end
end end
local walled = villager({x = 0, y = 9.51, z = 0})
assert(not wait(walled, rescue.REST * 2))

-- install runs the check before the inner do_custom and returns what it returns.
reset()
local inner_calls = 0
local def = {do_custom = function() inner_calls = inner_calls + 1 return false end}
rescue.install(def)
local hooked = villager({x = 0, y = 9.51, z = 0})
local result
for _ = 1, (rescue.REST + 1) * 10 do result = def.do_custom(hooked, 0.1) end
assert(result == false and inner_calls == (rescue.REST + 1) * 10 and hooked.moved, "wrapped")

print("furniture_rescue: ok")

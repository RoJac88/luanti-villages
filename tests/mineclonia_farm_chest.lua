-- Run with: lua tests/mineclonia_farm_chest.lua
-- mineclonia_farm_chest.lua: a chest on free ground beside a farmer's composter.
local nodes, placed, protected = {}, {}, {}
local function key(p) return p.x .. "," .. p.y .. "," .. p.z end
local CONTAINERS = {["mcl_chests:chest_small"] = true, ["mcl_barrels:barrel_closed"] = true,
	["mcl_composters:composter"] = true}
minetest = {
	registered_nodes = {
		["mcl_core:dirt"] = {}, ["mcl_core:dirt_with_grass"] = {}, ["mcl_core:grass_path"] = {},
		["mcl_farming:soil_wet"] = {}, ["mcl_stairs:stair_oak"] = {drawtype = "nodebox"},
		["mcl_chests:chest_small"] = {drawtype = "mesh"}, ["mcl_barrels:barrel_closed"] = {},
		["mcl_composters:composter"] = {drawtype = "nodebox"}, ["mcl_fences:fence"] = {drawtype = "nodebox"},
	},
	get_node_or_nil = function(p) return {name = nodes[key(p)] or "air"} end,
	get_item_group = function(name, group)
		if group == "container" then return CONTAINERS[name] and 1 or 0 end
		if group == "stair" then return name:find("stair") and 1 or 0 end
		if group == "fence" then return name:find("fence") and 1 or 0 end
		return 0
	end,
	find_nodes_in_area = function(lo, hi, names)
		local wanted = {}
		for _, name in ipairs(names) do wanted[name] = true end
		local found = {}
		for x = lo.x, hi.x do for y = lo.y, hi.y do for z = lo.z, hi.z do
			if wanted[nodes[key({x = x, y = y, z = z})] or ""] then found[#found + 1] = {x = x, y = y, z = z} end
		end end end
		return found
	end,
	is_protected = function(p) return protected[key(p)] == true end,
	set_node = function(p, node) nodes[key(p)] = node.name placed[#placed + 1] = {pos = p, node = node} end,
	dir_to_facedir = function(d) return d.x > 0 and 1 or d.x < 0 and 3 or d.z < 0 and 2 or 0 end,
	pos_to_string = function(p) return "(" .. key(p) .. ")" end,
	log = function() end,
}
local farm_chest = dofile("mineclonia_farm_chest.lua")

local job = {x = 0, y = 5, z = 0}
local function floor(x, z, name, y) nodes[key({x = x, y = (y or 5) - 1, z = z})] = name end
local function reset()
	nodes, placed, protected = {}, {}, {}
	nodes[key(job)] = "mcl_composters:composter"
	for x = -3, 3 do for z = -3, 3 do floor(x, z, "mcl_farming:soil_wet") end end
end

-- Farmland all round: no spot.
reset()
assert(farm_chest.spot(job) == nil, "never on farmland")
assert(farm_chest.place(job) == nil and #placed == 0)

-- One grass cell beside it, on the west: the chest goes there, facing away.
reset()
floor(-1, 0, "mcl_core:dirt_with_grass")
local pos = farm_chest.place(job, "abcdef0123")
assert(pos and pos.x == -1 and pos.y == 5 and pos.z == 0, "beside the composter")
assert(placed[1].node.name == "mcl_chests:chest_small" and placed[1].node.param2 == 3, "facing west")

-- A street, a stair or a protected cell is no spot; the next ring is.
reset()
floor(1, 0, "mcl_core:grass_path")
floor(-1, 0, "mcl_stairs:stair_oak")
floor(0, 1, "mcl_core:dirt")
protected[key({x = 0, y = 5, z = 1})] = true
floor(2, 0, "mcl_core:dirt")
pos = farm_chest.spot(job)
assert(pos and pos.x == 2 and pos.z == 0, "the second ring: " .. tostring(pos and key(pos)))

-- A side cell before a corner; a cell taken (not air) is skipped.
reset()
floor(1, 1, "mcl_core:dirt")
floor(0, -1, "mcl_core:dirt")
nodes[key({x = 0, y = 5, z = -1})] = "mcl_flowers:poppy"
floor(1, 0, "mcl_core:dirt")
pos = farm_chest.spot(job)
assert(pos and pos.x == 1 and pos.z == 0, "a free side cell: " .. tostring(pos and key(pos)))

-- Never beside another chest, which it would join.
reset()
floor(1, 0, "mcl_core:dirt")
nodes[key({x = 2, y = 5, z = 1})] = "mcl_chests:chest_small"
floor(-2, 0, "mcl_core:dirt")
pos = farm_chest.spot(job)
assert(pos and pos.x == -2, "away from the chest: " .. tostring(pos and key(pos)))

-- A stair, the edge of a raised farm, only when no full block is free; never a fence.
reset()
floor(1, 0, "mcl_fences:fence")
floor(0, -1, "mcl_stairs:stair_oak")
pos = farm_chest.spot(job)
assert(pos and pos.x == 0 and pos.z == -1, "on the stair: " .. tostring(pos and key(pos)))
floor(2, 2, "mcl_core:dirt")
pos = farm_chest.spot(job)
assert(pos and pos.x == 2 and pos.z == 2, "a full block first: " .. tostring(pos and key(pos)))

-- A step up when its own level has no room.
reset()
floor(0, 1, "mcl_core:dirt", 6)
pos = farm_chest.spot(job)
assert(pos and pos.y == 6 and pos.z == 1, "a step up: " .. tostring(pos and key(pos)))

print("mineclonia_farm_chest: ok")

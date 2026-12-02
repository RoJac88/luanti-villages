minetest = {}
-- Luanti's builtin deep copy.
function table.copy(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for k, v in pairs(value) do copy[table.copy(k)] = table.copy(v) end
	return copy
end
local nodes, crafts = {}, {}
minetest.registered_nodes = {["mcl_lectern:lectern"] = {
	name = "mcl_lectern:lectern", mod_origin = "mcl_lectern", type = "node",
	description = "Lectern", mesh = "mcl_lectern_lectern.obj", drawtype = "mesh",
	tiles = {"mcl_lectern_lectern.png"}, drops = "mcl_lectern:lectern",
	groups = {handy = 1, axey = 1, lectern = 1},
	collision_box = {type = "fixed", fixed = {{-0.32, 0.46, -0.32, 0.32, 0.175, 0.32}}},
	on_place = function() end,
}}
minetest.log = function() end
minetest.register_node = function(name, def) nodes[name] = def end
minetest.register_craft = function(def) crafts[#crafts + 1] = def end
local lbms = {}
minetest.register_lbm = function(def) lbms[#lbms + 1] = def end
minetest.pos_to_string = function(p) return p.x .. "," .. p.y .. "," .. p.z end
minetest.get_node = function() return {name = "living_villages:pulpit"} end
dofile("pulpit.lua")

local lectern, pulpit = minetest.registered_nodes["mcl_lectern:lectern"], nodes["living_villages:pulpit"]
assert(pulpit, "pulpit not registered")
assert(pulpit.mesh == lectern.mesh and pulpit.drawtype == "mesh")
assert(pulpit.collision_box.fixed[1][2] == lectern.collision_box.fixed[1][2], "collision box differs")
assert(pulpit.on_place == lectern.on_place)
assert(pulpit.tiles[1] == "living_villages_pulpit.png" and pulpit.tiles[1] ~= lectern.tiles[1])
assert(pulpit.drops == "living_villages:pulpit")
assert(pulpit.name == nil and pulpit.mod_origin == nil and pulpit.type == nil)
assert(lectern.name == "mcl_lectern:lectern" and lectern.drops == "mcl_lectern:lectern", "lectern must be untouched")
assert(pulpit.groups.lectern == nil and pulpit.groups.axey == 1, "no librarian's jobsite on Mineclonia")
assert(lectern.groups.lectern == 1)
pulpit.groups.handy = nil
assert(lectern.groups.handy == 1, "groups table must not be shared with the lectern")
local craft = crafts[1]
assert(craft.output == "living_villages:pulpit" and craft.type == "shapeless")
assert(craft.recipe[1] == "mcl_lectern:lectern" and craft.recipe[2] == "mcl_wool:purple_carpet")

-- A librarian's POI already on a pulpit is dropped as it loads; none is fine, and so is VoxeLibre.
local lbm = lbms[1]
assert(lbm and lbm.run_at_every_load and lbm.nodenames[1] == "living_villages:pulpit"
	and lbm.nodenames[2] == "living_villages:alchemy_stand")
lbm.action({x = 1, y = 2, z = 3})
local removed
mcl_villages = {
	get_poi = function(pos) return pos.x == 1 and {id = 7, data = "mcl_villages:librarian"} or nil end,
	remove_poi = function(id) removed = id end,
}
lbm.action({x = 0, y = 0, z = 0})
assert(removed == nil, "no POI there")
lbm.action({x = 1, y = 2, z = 3})
assert(removed == 7, "the librarian's POI is gone")
mcl_villages = nil

-- Without a lectern the mod still loads.
nodes = {}
minetest.registered_nodes = {}
dofile("pulpit.lua")
assert(next(nodes) == nil)
print("pulpit tests passed")

-- Run with: lua tests/lv_town_twin.lua
local twin = dofile("tools/lv_town/mod/lv_town/twin.lua")

-- A villager keeps its own fields and every _villages_* field, nothing that cannot be saved.
local loop = {}
loop.self = loop
local villager = {
	name = "mobs_mc:villager", object = {}, _id = "abc123", _profession = "butcher", _max_trade_tier = 2,
	_bed = {x = 1, y = 2, z = 3}, _jobsite = {x = 4, y = 2, z = 6},
	_villages_keeper = true, _villages_belongings = {["mcl_core:emerald"] = 12},
	_villages_loop = loop, _villages_fn = function() end,
	_trades = {"vanilla's own, not ours"}, health = 20, do_custom = function() end,
}
local record = twin.mob_record(villager, {x = 1.234567, y = 2.5, z = -3.333})
assert(record.name == "mobs_mc:villager" and record.pos.x == 1.23 and record.pos.z == -3.33, "name and place")
local f = record.fields
assert(f._id == "abc123" and f._profession == "butcher" and f._max_trade_tier == 2, "own fields")
assert(f._bed.z == 3 and f._jobsite.x == 4, "bed and job block")
assert(f._villages_keeper == true and f._villages_belongings["mcl_core:emerald"] == 12, "_villages_ fields")
assert(f._villages_fn == nil and f._trades == nil and f.health == nil and f.do_custom == nil, "nothing else")
assert(f._villages_loop and f._villages_loop.self == nil, "a loop is cut")
assert(f._bed ~= villager._bed, "a copy")

-- Another mob: its name, place, and whether it is young.
local calf = twin.mob_record({name = "mobs_mc:cow", child = true, health = 10}, {x = 0, y = 0, z = 0})
assert(calf.name == "mobs_mc:cow" and calf.child == true and calf.fields == nil)

-- Metadata: fields as they are, item stacks as item strings.
local stack = {to_string = function() return "mcl_core:emerald 5" end}
setmetatable(stack, {__index = function() return nil end})
local meta = twin.meta_record({x = 7, y = 8, z = 9}, {fields = {villages_owner = "abc123"},
	inventory = {main = {"mcl_farming:bread 3", ""}}})
assert(meta.pos.y == 8 and meta.fields.villages_owner == "abc123")
assert(meta.inventory.main[1] == "mcl_farming:bread 3" and meta.inventory.main[2] == "")

-- Saving: the schematic, the metadata and the mobs in the box, and the summary.
local written = {}
local real_open = io.open
io.open = function(path, mode)
	if mode ~= "w" then return real_open(path, mode) end
	return {write = function(_, text) written[path:match("[^/]+$")] = text end, close = function() end}
end
local made
local core = {
	mkdir = function(dir) made = dir end,
	create_schematic = function(minp, maxp, _, path) written.schematic = {minp, maxp, path} return true end,
	find_nodes_with_meta = function() return {{x = 2, y = 0, z = 0}, {x = 1, y = 0, z = 0}} end,
	get_meta = function(pos) return {to_table = function() return {fields = {x = pos.x}} end} end,
	luaentities = {
		{name = "mobs_mc:villager", _id = "b", object = {get_pos = function() return {x = 1, y = 0, z = 1} end}},
		{name = "mobs_mc:villager", _id = "a", object = {get_pos = function() return {x = 2, y = 0, z = 2} end}},
		{name = "mobs_mc:chicken", object = {get_pos = function() return {x = 0, y = 0, z = 0} end}},
		{name = "mobs_mc:cow", object = {get_pos = function() return {x = 99, y = 0, z = 0} end}},
		{name = "__builtin:item", object = {get_pos = function() return {x = 0, y = 0, z = 0} end}},
	},
	serialize = function(t) return t end,
	write_json = function(t) return t end,
}
local summary = twin.save(core, "/w", {x = -5, y = -5, z = -5}, {x = 5, y = 5, z = 5}, 3)
io.open = real_open
assert(made == "/w/twin" and written.schematic[3] == "/w/twin/village.mts", "schematic in the world's twin folder")
assert(written["meta.lua"][1].pos.x == 1 and written["meta.lua"][2].pos.x == 2, "metadata sorted by place")
local mobs = written["mobs.lua"]
assert(#mobs == 3, "the cow outside the box and the dropped item are left out")
assert(mobs[1].name == "mobs_mc:chicken" and mobs[2].fields._id == "a" and mobs[3].fields._id == "b", "sorted")
assert(summary.meta == 2 and summary.mobs["mobs_mc:villager"] == 2 and summary.ground == 3)
assert(written["twin.json"] == summary)

print("lv_town_twin.lua: ok")

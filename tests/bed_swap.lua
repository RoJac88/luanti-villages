-- Run with: lua tests/bed_swap.lua
-- Villagers trade beds to shorten their walks to work (ticket 50b), and their goods follow.
local nodes, metas, lists, logs = {}, {}, {}, {}
local time, now = 0.4, 100
local function key(p) return p.x .. "," .. p.y .. "," .. p.z end
local function parse(k)
	local x, y, z = k:match("(-?%d+),(-?%d+),(-?%d+)")
	return {x = tonumber(x), y = tonumber(y), z = tonumber(z)}
end

local function stack(item, fields, wear)
	if type(item) == "table" then return item end
	local name, count = (item or ""):match("^(%S*)%s*(%d*)")
	local s = {name = name or "", count = name ~= "" and (tonumber(count) or 1) or 0, fields = fields or {}, wear = wear or 0}
	function s:is_empty() return self.count == 0 end
	function s:get_name() return self.name end
	function s:get_count() return self.count end
	function s:get_wear() return self.wear end
	function s:get_meta() local f = self.fields return {to_table = function() return {fields = f} end} end
	return s
end

vector = {
	new = function(a) return {x = a.x, y = a.y, z = a.z} end,
	equals = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
}

local settings = {}
minetest = {
	get_modpath = function() return "." end,
	get_gametime = function() return now end,
	get_timeofday = function() return time end,
	get_day_count = function() return 1 end,
	settings = {
		get = function(_, name) return settings[name] end,
		get_bool = function(_, name, default)
			if settings[name] == nil then return default end
			return settings[name]
		end,
	},
	log = function(_, message) logs[#logs + 1] = message end,
	is_protected = function() return false end,
	pos_to_string = function(p) return "(" .. key(p) .. ")" end,
	string_to_pos = function(s) if s == "" then return nil end return parse(s) end,
	get_node_or_nil = function(pos) return {name = nodes[key(pos)] or "air"} end,
	get_meta = function(pos)
		local k = key(pos)
		metas[k] = metas[k] or {}
		return {
			get_string = function(_, field) return metas[k][field] or "" end,
			set_string = function(_, field, value) metas[k][field] = value end,
			get_inventory = function()
				local list = lists[k]
				return {
					get_size = function() return list and #list or 0 end,
					get_list = function()
						local out = {}
						for i, s in ipairs(list or {}) do out[i] = s end
						return out
					end,
					set_list = function(_, _, items)
						for i = 1, #list do list[i] = stack(items[i] or "") end
					end,
				}
			end,
		}
	end,
	find_nodes_in_area = function(minp, maxp, names)
		local wanted = {}
		for _, name in ipairs(names) do wanted[name] = true end
		local found = {}
		for k, name in pairs(nodes) do
			local p = parse(k)
			if wanted[name] and p.x >= minp.x and p.x <= maxp.x and p.y >= minp.y and p.y <= maxp.y
				and p.z >= minp.z and p.z <= maxp.z then
				found[#found + 1] = p
			end
		end
		table.sort(found, function(a, b) return key(a) < key(b) end)
		return found
	end,
}

local possessions = dofile("possessions.lua")
local swap = dofile("bed_swap.lua")

local function bed(pos, owner)
	nodes[key(pos)] = "mcl_beds:bed_red_bottom"
	metas[key(pos)] = {villager = owner}
end
local function chest(pos, items)
	nodes[key(pos)] = "mcl_chests:chest_small"
	lists[key(pos)] = {}
	for i = 1, 27 do lists[key(pos)][i] = stack((items or {})[i] or "") end
end
local function contents(pos)
	local out = {}
	for _, s in ipairs(lists[key(pos)]) do
		if not s:is_empty() then out[s.name] = (out[s.name] or 0) + s.count end
	end
	return out
end

-- The Builder sleeps by the tavern, the keeper by the bench: 40 apart.
local bench, jukebox = {x = 0, y = 0, z = 0}, {x = 40, y = 0, z = 0}
local bed_by_bench, bed_by_tavern = {x = 2, y = 0, z = 0}, {x = 38, y = 0, z = 0}
bed(bed_by_bench, "kee")
bed(bed_by_tavern, "bui")
local keeper = {_id = "kee", _profession = "butcher", _villages_keeper = true, _bed = bed_by_bench, _jobsite = jukebox}
local builder = {_id = "bui", _profession = "mason", _villages_builder = true, _bed = bed_by_tavern, _jobsite = bench}

-- What trading saves: 38 + 38 walked now, 2 + 2 after.
assert(swap.gain(keeper, builder) == 72)
assert(swap.best(keeper, {keeper, builder}) == builder)
-- Asleep, a child, or with no bed: no trade.
assert(not swap.eligible({_id = "x", _bed = bed_by_bench, order = "sleep"}))
assert(not swap.eligible({_id = "x", _bed = bed_by_bench, child = true}))
-- One with no job gains nothing but lets the other gain.
local idle = {_id = "idl", _bed = bed_by_bench}
assert(swap.gain(builder, idle) == 36)
-- A small gain is not worth it.
local near = {_id = "nea", _bed = {x = 3, y = 0, z = 0}, _jobsite = jukebox}
assert(swap.best(keeper, {near}) == nil)

-- Their stashes: the keeper's holds bread and an enchanted pick, the Builder's stone.
local keeper_stash, builder_stash = {x = 2, y = 0, z = -2}, {x = 38, y = 0, z = -2}
chest(keeper_stash, {"mcl_farming:bread 5"})
chest(builder_stash, {"mcl_core:stone 30"})
lists[key(keeper_stash)][2] = stack("mcl_tools:pick_iron 1", {enchantments = "efficiency 3"}, 100)
assert(vector.equals(possessions.claim_stash(keeper), keeper_stash))
assert(vector.equals(possessions.claim_stash(builder), builder_stash))

assert(swap.trade(keeper, builder))
assert(vector.equals(keeper._bed, bed_by_tavern) and vector.equals(builder._bed, bed_by_bench))
assert(metas[key(bed_by_tavern)].villager == "kee" and metas[key(bed_by_bench)].villager == "bui")
-- The goods crossed over with the beds; the pick kept its enchantment and wear.
local by_tavern = contents(builder_stash)
assert(by_tavern["mcl_farming:bread"] == 5 and by_tavern["mcl_tools:pick_iron"] == 1 and not by_tavern["mcl_core:stone"])
assert(contents(keeper_stash)["mcl_core:stone"] == 30)
for _, s in ipairs(lists[key(builder_stash)]) do
	if s.name == "mcl_tools:pick_iron" then assert(s.fields.enchantments == "efficiency 3" and s.wear == 100) end
end
assert(metas[key(builder_stash)].villages_owner == "kee" and metas[key(builder_stash)].villages_owner_bed == "(38,0,0)")
assert(metas[key(keeper_stash)].villages_owner == "bui")
assert(metas[key(builder_stash)].infotext == "Personal stash of the keeper kee")
assert(vector.equals(keeper._villages_stash, builder_stash) and vector.equals(possessions.claim_stash(keeper), builder_stash))
-- Nothing is gained by trading back.
assert(swap.best(keeper, {builder}) == nil)

-- A new bed with no chest: plain goods go into belongings; the old chest is left empty
-- for whoever takes that bed.
local a_bed, b_bed = {x = 100, y = 0, z = 0}, {x = 140, y = 0, z = 0}
bed(a_bed, "aaa")
bed(b_bed, "bbb")
local a = {_id = "aaa", _profession = "farmer", _bed = a_bed, _jobsite = {x = 140, y = 0, z = 2}}
local b = {_id = "bbb", _profession = "cleric", _bed = b_bed, _jobsite = {x = 100, y = 0, z = 2}}
local a_stash = {x = 100, y = 0, z = -2}
chest(a_stash, {"mcl_core:apple 4", "mcl_core:emerald 9"})
possessions.claim_stash(a)
assert(swap.trade(a, b))
assert(possessions.count(a, "mcl_core:apple") == 4 and possessions.count(a, "mcl_core:emerald") >= 9)
assert(next(contents(a_stash)) == nil and metas[key(a_stash)].villages_owner == "bbb")

-- Something that would lose its metadata in belongings keeps the beds as they are.
local c_bed, d_bed = {x = 200, y = 0, z = 0}, {x = 240, y = 0, z = 0}
bed(c_bed, "ccc")
bed(d_bed, "ddd")
local c = {_id = "ccc", _bed = c_bed, _jobsite = {x = 240, y = 0, z = 2}}
local d = {_id = "ddd", _bed = d_bed, _jobsite = {x = 200, y = 0, z = 2}}
local c_stash = {x = 200, y = 0, z = -2}
chest(c_stash)
lists[key(c_stash)][1] = stack("mcl_books:written_book 1", {text = "a letter"})
possessions.claim_stash(c)
assert(not swap.trade(c, d) and vector.equals(c._bed, c_bed))
assert(contents(c_stash)["mcl_books:written_book"] == 1)

-- step: by day only, and not before its time.
local e_bed, f_bed = {x = 300, y = 0, z = 0}, {x = 340, y = 0, z = 0}
bed(e_bed, "eee")
bed(f_bed, "fff")
local e = {_id = "eee", _bed = e_bed, _jobsite = {x = 340, y = 0, z = 2}}
local f = {_id = "fff", _bed = f_bed, _jobsite = {x = 300, y = 0, z = 2}}
minetest.get_objects_inside_radius = function()
	local out = {}
	for _, v in ipairs({e, f}) do
		v.name = "mobs_mc:villager"
		out[#out + 1] = {get_luaentity = function() return v end}
	end
	return out
end
time = 0.9
swap.step(e)
assert(vector.equals(e._bed, e_bed), "night")
time = 0.4
settings.living_villages_bed_swap = false
swap.step(e)
assert(vector.equals(e._bed, e_bed), "turned off")
settings.living_villages_bed_swap = nil
swap.step(e)
assert(vector.equals(e._bed, f_bed) and vector.equals(f._bed, e_bed))
assert(logs[#logs]:find("trade beds", 1, true) and logs[#logs]:find("walks to work 80 %-> 4"), logs[#logs])

print("bed_swap: ok")

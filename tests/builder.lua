-- Run with: lua tests/builder.lua
-- The Builder's role: who takes the bench, the project's states up to having all its
-- materials, and what the status window shows and sells.
local support = dofile("tests/support/farm_world.lua")
local world = support.new()
local core = minetest

local BENCH = "living_villages:builder_block"
local WOOD, COBBLE = "mcl_core:wood", "mcl_core:cobble"
local WATER = "mcl_core:water_source"
local BUCKET = "mcl_buckets:bucket_water"
local CHEST = "mcl_chests:chest_small"

world.defs[BENCH] = {groups = {}, is_ground_content = false}
world.defs[WOOD] = {groups = {}, is_ground_content = false}
world.defs[COBBLE] = {groups = {}}
world.defs[CHEST].is_ground_content = false
world.defs[WATER].liquidtype = "source"
world.defs["air"].buildable_to = true
world.defs["air"].walkable = false
world.defs["mcl_buckets:bucket_empty"] = {groups = {}}

local ground = "mcl_core:dirt_with_grass"
local tallest = 3
local function name_of(x, y, z)
	if y > tallest then return "air" end
	local node = world.nodes[x .. "," .. y .. "," .. z]
	if node then return node.name end
	return y <= 0 and ground or "air"
end

core.get_node_or_nil = function(pos)
	return {name = name_of(pos.x, pos.y, pos.z)}
end

-- A VoxelManip that reads the world on demand, as a whole search area would be slow to copy.
local ids, id_names = {}, {}
local function id_of(name)
	if not ids[name] then
		id_names[#id_names + 1] = name
		ids[name] = #id_names
	end
	return ids[name]
end
core.CONTENT_IGNORE = id_of("ignore")
core.get_name_from_content_id = function(id) return id_names[id] end
core.get_voxel_manip = function()
	local vm = {}
	function vm:read_from_map(minp, maxp)
		self.minp, self.maxp = minp, maxp
		local nx, ny = maxp.x - minp.x + 1, maxp.y - minp.y + 1
		self.data = setmetatable({}, {__index = function(_, i)
			i = i - 1
			local z, rest = math.floor(i / (nx * ny)), i % (nx * ny)
			local y, x = math.floor(rest / nx), rest % nx
			return id_of(name_of(minp.x + x, minp.y + y, minp.z + z))
		end})
		-- A building's own box is small enough to copy, and a blank needs its length.
		local volume = nx * ny * (maxp.z - minp.z + 1)
		if volume <= 4096 then
			for i = 1, volume do rawset(self.data, i, self.data[i]) end
		end
		return minp, maxp
	end
	function vm:get_data() return self.data end
	function vm:set_data(data) self.data = data end
	function vm:get_param2_data() return setmetatable({}, {__index = function() return 0 end}) end
	return vm
end
-- Square schematics only, so a rotation changes nothing a test looks at.
core.place_schematic_on_vmanip = function(vm, pos, schematic)
	local size, minp, maxp = schematic.size, vm.minp, vm.maxp
	local nx, ny = maxp.x - minp.x + 1, maxp.y - minp.y + 1
	for i, cell in ipairs(schematic.data) do
		local index = i - 1
		local x, y, z = index % size.x, math.floor(index / size.x) % size.y, math.floor(index / (size.x * size.y))
		local at = (pos.z + z - minp.z) * ny * nx + (pos.y + y - minp.y) * nx + (pos.x + x - minp.x) + 1
		if cell.prob ~= 0 then rawset(vm.data, at, id_of(cell.name)) end
	end
	return true
end

-- A 5 by 5 hut: a ground layer, cobble walls with air inside, and one pool of water.
local function hut()
	local data = {}
	for z = 0, 4 do
		for y = 0, 2 do
			for x = 0, 4 do
				local name = "air"
				if y == 0 then name = "mcl_core:dirt"
				elseif x == 0 or x == 4 or z == 0 or z == 4 then name = COBBLE
				elseif y == 1 and x == 2 and z == 2 then name = WATER end
				data[#data + 1] = {name = name, prob = 255, param2 = 0}
			end
		end
	end
	return {size = {x = 5, y = 3, z = 5}, data = data}
end
TEST_HUT = hut
-- A 5 by 5 tower of cobble, 9 high on its ground layer: high enough for scaffolding.
function TEST_TOWER()
	local data = {}
	for z = 0, 4 do
		for y = 0, 9 do
			for x = 0, 4 do
				local name = "air"
				if y == 0 then name = "mcl_core:dirt"
				elseif x == 0 or x == 4 or z == 0 or z == 4 then name = COBBLE end
				data[#data + 1] = {name = name, prob = 255, param2 = 0}
			end
		end
	end
	return {size = {x = 5, y = 10, z = 5}, data = data}
end
-- A 9 by 9 tower 20 high, cobble below and wood above: tall and wide enough to want several
-- columns and more than one pouch.
function TEST_TALL()
	local data = {}
	for z = 0, 8 do
		for y = 0, 20 do
			for x = 0, 8 do
				local name = "air"
				if y == 0 then name = "mcl_core:dirt"
				elseif x == 0 or x == 8 or z == 0 or z == 8 then name = y <= 10 and COBBLE or WOOD end
				data[#data + 1] = {name = name, prob = 255, param2 = 0}
			end
		end
	end
	return {size = {x = 9, y = 21, z = 9}, data = data}
end
core.serialize_schematic = function(mts)
	if mts == "tall.mts" then return "schematic = TEST_TALL()" end
	return mts == "tower.mts" and "schematic = TEST_TOWER()" or "schematic = TEST_HUT()"
end

local stored = {}
core.serialize = function(value)
	stored[#stored + 1] = value
	return "stored " .. #stored
end
local function deep(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for field, inner in pairs(value) do copy[field] = deep(inner) end
	return copy
end
core.deserialize = function(text) return deep(stored[tonumber(text:match("%d+"))]) end
core.pos_to_string = function(pos) return "(" .. pos.x .. "," .. pos.y .. "," .. pos.z .. ")" end
core.formspec_escape = function(text) return text end
core.colorize = function(_, text) return text end
core.get_translator = function()
	return function(message, ...)
		local args = {...}
		return (message:gsub("@(%d)", function(i) return args[tonumber(i)] end))
	end
end
local shown, closed, receive = {}, 0, nil
core.show_formspec = function(name, form, text) shown[#shown + 1] = {name = name, form = form, text = text} end
core.close_formspec = function() closed = closed + 1 end
core.register_on_player_receive_fields = function(fn) receive = fn end
core.register_on_leaveplayer = function() end

settlements = {
	schematic_table = {
		{name = "hut", mts = "hut.mts", max_num = 1}, {name = "builder_house", mts = "hut.mts", max_num = 0},
		{name = "tower", mts = "tower.mts", max_num = 0}, {name = "tall", mts = "tall.mts", max_num = 0},
	},
	surface_mat = {["mcl_core:dirt_with_grass"] = true, ["mcl_core:sand"] = true},
}

local builder = dofile("builder.lua")
local stock = dofile("farm_stock.lua")
local market = dofile("market.lua")

local records = {}
local index = {
	read_village = function() return records[1] end,
	update_village = function(pos, _, change)
		records[1] = records[1] or {center = pos}
		change(records[1])
		return records[1]
	end,
}

local climb = dofile("builder_climb.lua")
local SCAFFOLD = climb.SCAFFOLD
world.defs[SCAFFOLD] = {groups = {}, walkable = false, climbable = true}

local vanilla = {clicks = 0, walks = {}}
local def = {
	on_activate = function() end,
	-- As init.lua's: a villager up a column is held there, and vanilla's AI left out.
	do_custom = function(self, dtime)
		if climb.step(self, dtime) then return false end
		return true
	end,
	on_rightclick = function() vanilla.clicks = vanilla.clicks + 1 end,
	gopath = function(self, target, arrived)
		vanilla.walks[#vanilla.walks + 1] = target
		if self.fail_walks then return false end
		self.object:set_pos({x = target.x + 1, y = target.y, z = target.z})
		if arrived then arrived(self, target) end
		return true
	end,
}
builder.install(def, nil, index)

local serial = 0
local function villager(pos, fields)
	serial = serial + 1
	local entity = support.farmer(world, pos, {_id = "v" .. serial, _profession = "unemployed"})
	entity.gopath = def.gopath
	entity.object.set_acceleration = function() end
	for field, value in pairs(fields or {}) do entity[field] = value end
	return entity
end
local function advance(entity, seconds)
	world.now = world.now + (seconds or 5)
	def.do_custom(entity, 1)
end
local function clear_map()
	world.nodes, world.metas, records[1] = {}, {}, nil
	ground = "mcl_core:dirt_with_grass"
end
local function place_bench(pos)
	world.set(pos, BENCH)
	return pos
end
local BENCH_POS = {x = 0, y = 1, z = 0}

-- A villager of the house takes the bench at once; a bed further away does not.
do
	clear_map()
	place_bench(BENCH_POS)
	local far = villager({x = 30, y = 1, z = 30}, {_bed = {x = 30, y = 1, z = 30}})
	far.fail_walks = true
	world.now = 1000
	def.do_custom(far, 1)
	assert(far._jobsite == nil and not far._villages_builder, "its bed is not by the bench")
	local owner = villager({x = 40, y = 1, z = 40}, {_bed = {x = 3, y = 1, z = 3}, _villages_farm_seek = {x = 9, y = 1, z = 9}})
	def.do_custom(owner, 1)
	assert(owner._villages_builder and owner._profession == "mason" and owner._villages_farm_seek == nil)
	assert(owner._trades == nil, "it has no trades, so losing the bench unemploys it")
	assert(vector.distance(owner._jobsite, BENCH_POS) == 0)
	assert(world.meta(BENCH_POS).fields.villager == owner._id)
	assert(builder.claimed_bench(owner))

	-- It is taken now.
	local late = villager({x = 2, y = 1, z = 2}, {_bed = {x = 3, y = 1, z = 3}})
	world.now = world.now + 100
	def.do_custom(late, 1)
	assert(late._jobsite == nil)
	assert(not builder.employ(late, BENCH_POS))
end

-- Not everyone can be a Builder.
do
	clear_map()
	place_bench(BENCH_POS)
	local bed = {x = 3, y = 1, z = 3}
	for _, fields in ipairs({{child = true}, {_profession = "farmer"}, {_jobsite = {x = 9, y = 9, z = 9}}, {_id = false}}) do
		fields._bed = bed
		local entity = villager({x = 2, y = 1, z = 2}, fields)
		if entity._id == false then entity._id = nil end
		world.now = world.now + 100
		def.do_custom(entity, 1)
		assert(not entity._villages_builder)
	end
	assert(world.meta(BENCH_POS).fields.villager == nil)
end

-- Anyone else out of work may walk over, at work or free hours, unless a composter comes first.
do
	clear_map()
	place_bench(BENCH_POS)
	vanilla.walks = {}
	local seeker = villager({x = 20, y = 1, z = 0}, {_villages_farm_seek = {x = 25, y = 1, z = 0}})
	world.now = world.now + 100
	def.do_custom(seeker, 1)
	assert(#vanilla.walks == 0, "the farm comes first")
	seeker._villages_farm_seek = nil
	world.now = world.now + 100
	def.do_custom(seeker, 1)
	assert(#vanilla.walks == 1 and seeker._villages_builder, "it walked there and took it")

	-- A bench it cannot reach is left alone for a while, and tried again after that.
	clear_map()
	place_bench(BENCH_POS)
	vanilla.walks = {}
	local stuck = villager({x = 20, y = 1, z = 0})
	stuck.fail_walks = true
	world.now = world.now + 100
	def.do_custom(stuck, 1)
	assert(#vanilla.walks == 1)
	world.now = world.now + 20
	def.do_custom(stuck, 1)
	assert(#vanilla.walks == 1, "not yet")
	world.now = world.now + 300
	def.do_custom(stuck, 1)
	assert(#vanilla.walks == 2)
end

-- What a project goes through, and what is kept.
local function hired()
	clear_map()
	place_bench(BENCH_POS)
	world.set({x = 2, y = 1, z = 0}, WOOD)
	local entity = villager({x = 1, y = 1, z = 1}, {_bed = {x = 2, y = 1, z = 2}})
	world.now = world.now + 100
	def.do_custom(entity, 1)
	assert(entity._villages_builder)
	return entity
end

do
	local entity = hired()
	-- Its first look round, the moment it is hired, picks a building: never its own house.
	local project = builder.load_project(BENCH_POS)
	assert(project.state == "finding_site" and project.building == "hut")
	assert(builder.status(entity):find("finding_site", 1, true))

	-- With no chests there is a bill to pay, and the site is held for it.
	advance(entity)
	project = builder.load_project(BENCH_POS)
	assert(project.state == "requires_materials", project.state)
	assert(project.pos and project.pos.y == 0 and project.rotat and project.surface_mat == "mcl_core:dirt_with_grass")
	assert(records[1].reserved["0,1,0"].x0 == project.pos.x and records[1].reserved["0,1,0"].x1 == project.pos.x + 4)
	advance(entity, 10)

	local report = builder.report(entity)
	assert(report.state == "requires_materials" and report.building == "hut" and report.earthwork == 0)
	local rows = {}
	for _, row in ipairs(report.rows) do rows[row.item] = row end
	assert(rows[COBBLE].need == 32 and rows[COBBLE].missing == 32 and rows[COBBLE].price == nil)
	assert(rows[BUCKET].need == 1 and rows[BUCKET].price == 64, "water can be bought, at 64 with the economy on")
	assert(report.left == 33 and report.total > report.left, "the air it wants inside is already there")
	-- Short, it wants the priced materials it lacks (builder_market.lua), and nothing once not.
	assert(entity._villages_builder_wants and entity._villages_builder_wants[COBBLE] == 32, "posts its shortage")

	-- Chests near the bench count; so does what it carries; and not one chest further.
	world.set({x = 40, y = 1, z = 0}, CHEST)
	support.chest(world, {x = 40, y = 1, z = 0}, CHEST, {COBBLE .. " 64"})
	support.chest(world, {x = -5, y = 1, z = 0}, CHEST, {COBBLE .. " 20"})
	stock.add(entity, COBBLE, 2)
	report = builder.report(entity)
	for _, row in ipairs(report.rows) do rows[row.item] = row end
	assert(rows[COBBLE].in_chests == 20 and rows[COBBLE].carried == 2 and rows[COBBLE].missing == 10)
	advance(entity, 10)
	assert(builder.load_project(BENCH_POS).state == "requires_materials")

	-- Off work nothing moves.
	support.chest(world, {x = -5, y = 1, z = 1}, CHEST, {COBBLE .. " 10", BUCKET})
	world.time = 0.9
	advance(entity, 20)
	assert(builder.load_project(BENCH_POS).state == "requires_materials")
	assert(builder.report(entity).at_work == false)
	world.time = 0.4

	-- Everything there: the work begins, and nothing has been touched before that.
	assert(not builder.load_project(BENCH_POS).started)
	advance(entity, 10)
	local started = builder.load_project(BENCH_POS)
	assert(entity._villages_builder_wants == nil, "nothing wanted once all is there")
	assert(started.state == "collecting" and started.started)
end

-- No site: it stays on the same building, and looks again in a while.
do
	local entity = hired()
	ground = WATER
	advance(entity)
	advance(entity)
	local project = builder.load_project(BENCH_POS)
	assert(project.state == "no_site" and project.building == "hut")
	local report = builder.report(entity)
	assert(report.size.x == 5 and report.size.y == 3 and report.size.z == 5 and report.range == 80)

	ground = "mcl_core:dirt_with_grass"
	advance(entity, 30)
	assert(builder.load_project(BENCH_POS).state == "no_site", "not looked again yet")
	advance(entity, 31)
	assert(builder.load_project(BENCH_POS).state == "requires_materials", "the player cleared a spot")
end

-- A site spoiled before anything was built: it looks for another.
do
	local entity = hired()
	advance(entity)
	advance(entity)
	local first = builder.load_project(BENCH_POS)
	assert(first.state == "requires_materials")
	world.set({x = first.pos.x + 2, y = 1, z = first.pos.z + 2}, WOOD)
	advance(entity, 61)
	local project = builder.load_project(BENCH_POS)
	assert(project.state == "finding_site" and project.pos == nil and project.building == "hut")
	advance(entity, 61)
	project = builder.load_project(BENCH_POS)
	assert(project.state == "requires_materials")
	assert(project.pos.x ~= first.pos.x or project.pos.z ~= first.pos.z)
end

-- What it no longer needs most, with nothing built of it, it drops for what it does
-- (LongTown, 2026-11-29: a greenhouse for hunger 80 days after the hunger ended); what it
-- still needs takes today's reason. Never before RECONSIDER_SECONDS, never a started one.
do
	local entity = hired()
	world.meta(BENCH_POS).fields.villages_project = core.serialize({state = "finding_site", building = "hut",
		need = "food", reason = "3 of 5 villagers are hungry"})
	advance(entity, 6)
	assert(builder.load_project(BENCH_POS).reason == "3 of 5 villagers are hungry", "not yet")
	world.now = world.now + builder.RECONSIDER_SECONDS
	advance(entity, 6)
	local kept = builder.load_project(BENCH_POS)
	assert(kept.building == "hut" and kept.reason ~= "3 of 5 villagers are hungry", kept.reason)

	world.meta(BENCH_POS).fields.villages_project = core.serialize({state = "requires_materials", building = "tower",
		need = "food", reason = "3 of 5 villagers are hungry", pos = {x = 20, y = 0, z = 20}, rotat = "0"})
	world.now = world.now + builder.RECONSIDER_SECONDS
	local logs, real_log = {}, minetest.log
	minetest.log = function(_, line) logs[#logs + 1] = line end
	advance(entity, 6)
	minetest.log = real_log
	local now_project = builder.load_project(BENCH_POS)
	assert(not now_project or now_project.building == "hut", now_project and now_project.building)
	local dropped = false
	for _, line in ipairs(logs) do
		if line:find("drops its tower", 1, true) then dropped = true end
	end
	assert(dropped, "logged")

	-- A started project stays.
	world.meta(BENCH_POS).fields.villages_project = core.serialize({state = "requires_materials", building = "tower",
		need = "food", reason = "old", started = true, pos = {x = 20, y = 0, z = 20}, rotat = "0"})
	world.now = world.now + builder.RECONSIDER_SECONDS
	advance(entity, 6)
	assert(builder.load_project(BENCH_POS).building == "tower")

	-- One whose own need still holds stays when nothing that comes before it leads (LongTown,
	-- 2026-11-29: a small house dropped for a tavern with no site after one death freed a bed).
	world.meta(BENCH_POS).fields.villages_project = core.serialize({state = "requires_materials", building = "tower",
		need = "jobs", reason = "3 villagers have no job", pos = {x = 20, y = 0, z = 20}, rotat = "0"})
	world.now = world.now + builder.RECONSIDER_SECONDS
	advance(entity, 6)
	assert(builder.load_project(BENCH_POS).building == "tower", "kept while its need holds")
	-- Not once a site search for that need has failed lately.
	world.meta(BENCH_POS).fields.villages_site_failed = core.serialize({jobs = world.now})
	world.now = world.now + builder.RECONSIDER_SECONDS
	advance(entity, 6)
	local after = builder.load_project(BENCH_POS)
	assert(not after or after.building == "hut", after and after.building)
end

-- A second bench does not take the first one's site, unless that bench has gone.
do
	local entity = hired()
	advance(entity)
	advance(entity)
	local first = builder.load_project(BENCH_POS)
	local other_pos = {x = 1, y = 1, z = -8}
	place_bench(other_pos)
	local other = villager({x = 1, y = 1, z = -7}, {_bed = {x = 1, y = 1, z = -6}})
	-- This one is not in range of the first bench's bed test.
	world.now = world.now + 100
	def.do_custom(other, 1)
	assert(other._villages_builder and vector.distance(other._jobsite, other_pos) == 0)
	advance(other)
	advance(other)
	local second = builder.load_project(other_pos)
	assert(second.state == "requires_materials")
	assert(math.abs(second.pos.x - first.pos.x) >= 8 or math.abs(second.pos.z - first.pos.z) >= 8, "they keep apart")
end

-- Buying: only what the project still lacks, on sale, with the money, from close by.
local shoppers = 0
local function shopper(pos, emeralds)
	shoppers = shoppers + 1
	local inv = support.chest(world, {x = 99, y = 99, z = shoppers})
	-- Counted in vanilla emeralds: 64 each at the economy's scale (ticket 11h).
	if emeralds > 0 then inv:add_item("main", "mcl_core:emerald " .. emeralds * 64) end
	local player = {
		inv = inv,
		is_player = function() return true end,
		get_player_name = function() return "singleplayer" end,
		get_pos = function() return pos end,
		get_inventory = function() return inv end,
	}
	return player
end

do
	local entity = hired()
	advance(entity)
	advance(entity)
	local near = {x = 2, y = 1, z = 2}
	local ok, why = builder.buy(entity, shopper(near, 5), COBBLE)
	assert(not ok and why == "not_for_sale", "cobble is not hard to come by")
	ok, why = builder.buy(entity, shopper(near, 0), BUCKET)
	assert(not ok and why == "no_emeralds")
	ok, why = builder.buy(entity, shopper({x = 50, y = 1, z = 50}, 5), BUCKET)
	assert(not ok and why == "too_far")
	ok, why = builder.buy(entity, shopper(near, 5), "mcl_core:emerald")
	assert(not ok and why == "not_for_sale")
	ok, why = builder.buy(entity, shopper(near, 5), "mcl_buckets:bucket_lava")
	assert(not ok and why == "not_needed", "the project wants no lava")

	-- No chest: the player keeps it.
	local player = shopper(near, 5)
	ok, why = builder.buy(entity, player, BUCKET)
	assert(ok and why == "in_inventory")
	assert(player.inv:contains_item("main", "mcl_core:emerald 256") and not player.inv:contains_item("main", "mcl_core:emerald 257"))
	assert(player.inv:contains_item("main", BUCKET))

	-- A chest: it goes there, and then it is no longer lacking, so it cannot be bought again.
	support.chest(world, {x = -5, y = 1, z = 0}, CHEST)
	player = shopper(near, 5)
	ok, why = builder.buy(entity, player, BUCKET)
	assert(ok and why == "in_chest")
	assert(stock.chest_count({x = -5, y = 1, z = 0}, BUCKET) == 1)
	ok, why = builder.buy(entity, player, BUCKET)
	assert(not ok and why == "not_needed")
	assert(player.inv:contains_item("main", "mcl_core:emerald 256"), "and is not charged for it")

	-- A full chest and a full player: it lands at the player's feet, not nowhere.
	world.meta({x = -5, y = 1, z = 0}).inv:remove_item("main", BUCKET)
	for slot = 1, 27 do world.meta({x = -5, y = 1, z = 0}).inv:set_stack("main", slot, COBBLE .. " 64") end
	player = shopper(near, 1)
	local real_add = player.inv.add_item
	player.inv.add_item = function(self, list, item)
		if item == BUCKET then return support.stack(item) end
		return real_add(self, list, item)
	end
	world.dropped = {}
	ok, why = builder.buy(entity, player, BUCKET)
	assert(ok and why == "in_inventory" and #world.dropped == 1)
end

-- The window: a right-click on a Builder, and only on a Builder.
do
	local entity = hired()
	advance(entity)
	advance(entity)
	vanilla.clicks = 0
	shown = {}
	local player = shopper({x = 2, y = 1, z = 2}, 5)
	def.on_rightclick(entity, player)
	assert(vanilla.clicks == 0 and #shown == 1)
	local text = shown[1].text
	assert(shown[1].form == "living_villages:builder_status")
	assert(text:find("Hut", 1, true) and text:find("Waiting for materials", 1, true))
	assert(text:find("item_image", 1, true) and text:find(COBBLE, 1, true) and text:find(BUCKET, 1, true))
	assert(text:find("buy_", 1, true) and text:find("refresh", 1, true))
	assert(text:find("^formspec_version%[4%]"))

	-- A Buy button works by the row's item, and the window comes back with the news.
	local field = text:match("(buy_%d+)")
	shown = {}
	assert(receive(player, "living_villages:builder_status", {[field] = "Buy"}) == true)
	assert(#shown == 1 and shown[1].text:find("in your inventory", 1, true))

	-- A field the window never sent buys nothing.
	shown = {}
	assert(receive(player, "living_villages:builder_status", {buy_99 = "Buy"}) == true)
	assert(#shown == 0)

	-- Refresh; someone else's form; and a villager gone with the window open.
	assert(receive(player, "other:form", {refresh = "x"}) == false)
	assert(receive(player, "living_villages:builder_status", {refresh = "Refresh"}) == true and #shown == 1)
	assert(shown[1].text:find("It is off work", 1, true) == nil)
	local object = entity.object
	entity.object = {get_pos = function() return nil end}
	shown, closed = {}, 0
	assert(receive(player, "living_villages:builder_status", {refresh = "Refresh"}) == true)
	assert(#shown == 0 and closed == 1)
	entity.object = object
	assert(receive(player, "living_villages:builder_status", {quit = "true"}) == true)

	-- Everyone else still gets vanilla's window.
	local other = villager({x = 2, y = 1, z = 2}, {_profession = "farmer"})
	def.on_rightclick(other, player)
	assert(vanilla.clicks == 1)
end

-- The window's words for each state, and a table only while it waits for materials.
do
	local status = dofile("builder_status.lua")
	local form = status.formspec({state = "no_site", building = "small_house", size = {x = 7, y = 5, z = 9}, range = 80})
	assert(form:find("Small house", 1, true) and form:find("7 by 9", 1, true) and form:find("within 80 nodes", 1, true))
	assert(not form:find("item_image", 1, true))
	form = status.formspec({state = "no_bench"})
	assert(form:find("no bench", 1, true))
	form = status.formspec({state = "building", left = 10, total = 40, rows = {{item = COBBLE, need = 1, in_chests = 1, carried = 0, missing = 0}}})
	assert(form:find("Done: 30 of 40", 1, true) and not form:find("item_image", 1, true))
	form = status.formspec({state = "blocked", blocked = {x = 1, y = 2, z = 3}})
	assert(form:find("(1,2,3)", 1, true))
	-- Enough rows to scroll.
	local rows = {}
	for i = 1, 20 do rows[i] = {item = "x:" .. i, need = 1, in_chests = 0, carried = 0, missing = 1} end
	form = status.formspec({state = "requires_materials", rows = rows})
	assert(form:find("scrollbar[", 1, true) and form:find("scroll_container_end[]", 1, true))
	assert(not form:find("Price each", 1, true), "no price column when nothing is on sale")
	-- What is on sale says what one costs, in emeralds, and the button how many it buys.
	rows = {
		{item = "x:lantern", need = 3, in_chests = 0, carried = 0, missing = 3, price = 4},
		{item = "x:bucket", need = 1, in_chests = 0, carried = 0, missing = 1, price = 1},
	}
	form = status.formspec({state = "requires_materials", rows = rows, currency = "mcl_core:emerald"})
	assert(form:find("Price each", 1, true) and form:find("Buy 1", 1, true) and not form:find("Buy:", 1, true))
	assert(form:find(";mcl_core:emerald]", 1, true))
	assert(form:find("tooltip[buy_1;One costs 4 emeralds", 1, true))
	assert(form:find("tooltip[buy_2;One costs 1 emerald.", 1, true))
	rows = {rows[1]}
	form = status.formspec({state = "requires_materials", rows = rows})
	assert(not form:find("scrollbar[", 1, true))
end

-- Losing the bench: vanilla takes the job, and this drops what it carried.
do
	local entity = hired()
	stock.add(entity, COBBLE, 3)
	world.dropped = {}
	-- As vanilla's remove_job leaves it.
	entity._jobsite, entity._profession = nil, "unemployed"
	world.nodes["0,1,0"] = nil
	advance(entity)
	assert(not entity._villages_builder and #world.dropped == 1 and stock.total(entity) == 0)
end

-- A Builder keeps out of other trades' ways, and they out of its.
do
	local entity = hired()
	local stone = {x = 5, y = 1, z = 5}
	world.set(stone, "mcl_stonecutter:stonecutter")
	vanilla.walks = {}
	assert(def.gopath(entity, stone) == false and #vanilla.walks == 0)
	assert(def.gopath(entity, BENCH_POS) == true)
	local ok, why = market.eligible(entity)
	assert(ok == false and why == "builder")
end

-- The flag comes back with the villager, and only for one with its bench.
do
	local entity = hired()
	entity._villages_builder = nil
	def.on_activate(entity, "", 0)
	assert(entity._villages_builder)
	local mason = villager({x = 1, y = 1, z = 1}, {_profession = "mason"})
	def.on_activate(mason, "", 0)
	assert(not mason._villages_builder)
end

-- Runs it until the test's condition, a second at a time.
local function run_until(entity, done, limit)
	for _ = 1, limit or 600 do
		if done() then return true end
		advance(entity, 1)
	end
	return done()
end

local function project_gone_or(state)
	return function()
		local project = builder.load_project(BENCH_POS)
		return not project or project.state == state
	end
end

-- A project with a site of the test's choosing, with some earthwork to do.
local SITE = {x = 10, y = 0, z = 10}
local function prepared(earthwork)
	local entity = hired()
	world.set({x = 2, y = 1, z = 0}, WOOD)
	local project = {
		state = "requires_materials", building = "hut", pos = SITE, rotat = "0",
		surface_mat = "mcl_core:dirt_with_grass", earthwork = earthwork or {cuts = {}, fills = {}},
	}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	records[1] = {center = BENCH_POS, buildings = {{name = "hut", pos = BENCH_POS}}, reserved = {["0,1,0"] = {bench = BENCH_POS}}}
	return entity
end
local function built_right()
	for z = 0, 4 do
		for y = 1, 2 do
			for x = 0, 4 do
				local name = world.name({x = SITE.x + x, y = y, z = SITE.z + z})
				local wall = x == 0 or x == 4 or z == 0 or z == 4
				local want = wall and COBBLE or (y == 1 and x == 2 and z == 2 and WATER) or "air"
				if name ~= want then return false, name .. " wanted " .. want end
			end
		end
	end
	return true
end

-- The whole job, from a stocked chest: earthwork, then solids, then water last, all from the
-- ring and in reach, four blocks a second, with the leftovers and the empty bucket put back.
do
	local bump, hole = {x = 11, y = 1, z = 11}, {x = 12, y = 0, z = 12}
	local entity = prepared({cuts = {bump}, fills = {hole}})
	world.set(bump, "mcl_core:dirt")
	world.nodes["12,0,12"] = {name = "air"}
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST)

	-- Waiting for materials leaves the site as it was.
	advance(entity, 11)
	assert(builder.load_project(BENCH_POS).state == "requires_materials")
	assert(world.name(bump) == "mcl_core:dirt" and world.name(hole) == "air")
	assert(not builder.activity_override(entity, "work"), "it waits at its bench")

	world.meta(chest).inv:add_item("main", COBBLE .. " 40")
	world.meta(chest).inv:add_item("main", BUCKET)

	local order = {}
	local real_set, real_remove = core.set_node, core.remove_node
	local furthest, per_second = 0, {}
	local function note(pos, kind)
		order[#order + 1] = kind
		furthest = math.max(furthest, vector.distance(entity.object:get_pos(), pos))
		per_second[world.now] = (per_second[world.now] or 0) + 1
	end
	core.set_node = function(pos, node)
		note(pos, node.name)
		return real_set(pos, node)
	end
	core.remove_node = function(pos)
		note(pos, "removed")
		return real_remove(pos)
	end
	assert(run_until(entity, project_gone_or("returning")))
	assert(builder.activity_override(entity, "work") == "build", "not called back while it works")
	assert(run_until(entity, function() return stock.total(entity) == 0 and not builder.load_project(BENCH_POS) end))
	core.set_node, core.remove_node = real_set, real_remove

	assert(built_right())
	assert(order[1] == "removed" and order[2] == "mcl_core:dirt", "earthwork first")
	assert(world.name(bump) == "air" and world.name(hole) == "mcl_core:dirt")
	assert(order[#order] == WATER, "water last")
	-- Its pace: never more than 4 in a second, and it does reach 4.
	local doubles = 0
	for second, count in pairs(per_second) do
		assert(count <= 4, "too fast at " .. second)
		if count == 4 then doubles = doubles + 1 end
	end
	assert(furthest <= 14 and doubles > 0, "in reach, and at its pace: " .. furthest .. " " .. doubles)
	assert(stock.chest_count(chest, COBBLE) == 8, "what it did not use stays in the chest")
	assert(stock.chest_count(chest, "mcl_buckets:bucket_empty") == 1, "and the bucket comes back")

	-- It counts in the census, gives up its reservation, and moves on.
	assert(records[1].built.hut == 1 and records[1].reserved["0,1,0"] == nil)
	advance(entity, 6)
	local following = builder.load_project(BENCH_POS)
	assert(following.building == "hut" and following.state ~= "returning" and not following.started)
	assert(not builder.activity_override(entity, "work"), "back to its bench while it thinks")
end

-- A small capacity means more trips, never too much carried at once, and the same result.
do
	world.settings.living_villages_builder_capacity = "10"
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	local heaviest = 0
	assert(run_until(entity, function()
		heaviest = math.max(heaviest, stock.total(entity))
		return project_gone_or("returning")()
	end, 900))
	assert(heaviest == 10 and built_right())
	world.settings.living_villages_builder_capacity = nil
end

-- Deepslate cobble for cobble (builder_families.lua): counted, carried and placed as itself,
-- cobble first, and what stands counts as built.
local DEEPSLATE = "mcl_deepslate:deepslate_cobbled"
world.defs[DEEPSLATE] = {groups = {}}
local function walls_of(name)
	local count = 0
	for z = 0, 4 do
		for y = 1, 2 do
			for x = 0, 4 do
				if world.name({x = SITE.x + x, y = y, z = SITE.z + z}) == name then count = count + 1 end
			end
		end
	end
	return count
end
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 20", DEEPSLATE .. " 20", BUCKET})
	advance(entity, 11)
	local report = builder.report(entity)
	local rows = {}
	for _, row in ipairs(report.rows or {}) do rows[row.item] = row end
	assert(rows[COBBLE] == nil or rows[COBBLE].missing == 0, "deepslate makes up the cobble")
	assert(run_until(entity, project_gone_or("returning"), 900))
	assert(walls_of(COBBLE) == 20 and walls_of(DEEPSLATE) == 12, walls_of(COBBLE) .. " " .. walls_of(DEEPSLATE))
	assert(stock.chest_count(chest, DEEPSLATE) + stock.count(entity, DEEPSLATE) == 8, "the rest is left")
end

-- With a short reach it does what it can from where it stands before walking on, and every
-- layer still finishes before the one above it starts.
do
	world.settings.living_villages_builder_reach = "6"
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	local real_set = core.set_node
	local top_layer_began, order_kept = false, true
	core.set_node = function(pos, node)
		if pos.y == 2 and node.name == COBBLE then top_layer_began = true end
		if pos.y == 1 and node.name == COBBLE and top_layer_began then order_kept = false end
		return real_set(pos, node)
	end
	local walks_before = #vanilla.walks
	assert(run_until(entity, project_gone_or("returning")))
	core.set_node = real_set
	assert(built_right() and order_kept)
	assert(#vanilla.walks - walks_before <= 10, "walks: " .. (#vanilla.walks - walks_before))
	world.settings.living_villages_builder_reach = nil
end

-- Something foreign in a cell, once started: it stops and says where, and carries on when it goes.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state == "building" end))
	local cell = {x = SITE.x + 2, y = 2, z = SITE.z}
	world.set(cell, "mcl_core:stone")
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state == "blocked" end, 30))
	local report = builder.report(entity)
	assert(report.blocked and report.blocked.x == cell.x and report.blocked.y == cell.y and report.blocked.z == cell.z)
	assert(builder.load_project(BENCH_POS).pos.x == SITE.x, "a started site is not given up")
	world.nodes[cell.x .. ",2," .. cell.z] = nil
	assert(run_until(entity, project_gone_or("returning")))
	assert(built_right())
end

-- Griefing and a new Builder: nothing is remembered, so both just work from what is there.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 20", BUCKET})
	-- Not enough: it will not start.
	advance(entity, 11)
	assert(builder.load_project(BENCH_POS).state == "requires_materials")
	world.meta(chest).inv:add_item("main", COBBLE .. " 13")
	assert(run_until(entity, function()
		return world.name({x = SITE.x + 4, y = 1, z = SITE.z}) == COBBLE
	end))
	-- Its successor, with its pouch dropped where the first died, finds the rest in the chest.
	for item, count in pairs(entity._villages_farm_pouch) do
		world.meta(chest).inv:add_item("main", item .. " " .. count)
	end
	entity._villages_farm_pouch = nil
	world.meta(BENCH_POS).fields.villager = nil
	local next_one = villager({x = 1, y = 1, z = 1}, {_bed = {x = 2, y = 1, z = 2}})
	world.now = world.now + 100
	def.do_custom(next_one, 1)
	assert(next_one._villages_builder)
	-- Someone takes a block away: it goes back.
	world.nodes[(SITE.x + 4) .. ",1," .. SITE.z] = nil
	assert(run_until(next_one, project_gone_or("returning")))
	assert(built_right(), "rebuilt and finished by the next one")
end

-- A chest emptied mid-job sends it back to waiting; a mob in a cell only makes it wait.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	local first = {x = SITE.x, y = 1, z = SITE.z}
	local mob = {get_pos = function() return {x = first.x, y = 1, z = first.z} end, get_luaentity = function() return {name = "mobs_mc:cow", is_mob = true} end}
	table.insert(world.objects, mob)
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state == "building" end))
	for _ = 1, 8 do advance(entity, 1) end
	assert(world.name(first) == "air", "not on top of a cow")
	assert(world.name({x = SITE.x + 1, y = 1, z = SITE.z}) == COBBLE, "it goes on with the next")
	mob.get_pos = function() return nil end

	entity._villages_farm_pouch = nil
	world.meta(chest).inv:remove_item("main", COBBLE .. " 64")
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state == "requires_materials" end, 40))
	assert(builder.load_project(BENCH_POS).started)
	local report = builder.report(entity)
	assert(report.state == "requires_materials" and report.rows[1].missing > 0)
	for i = #world.objects, 1, -1 do
		if world.objects[i] == mob then table.remove(world.objects, i) end
	end
end

-- A chest's display entity is always there, and is no one to wait for (seen on a blacksmith,
-- whose window sits over its chest). Someone who stays in the way is, and it says so.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	local below = {x = SITE.x, y = 1, z = SITE.z}
	local display = {get_pos = function() return below end, get_luaentity = function() return {name = "mcl_chests:chest"} end}
	table.insert(world.objects, display)
	assert(run_until(entity, project_gone_or("returning")))
	assert(built_right())
	display.get_pos = function() return nil end

	entity = prepared()
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	local water_cell = {x = SITE.x + 2, y = 1, z = SITE.z + 2}
	local player = {get_pos = function() return below end, is_player = function() return true end}
	table.insert(world.objects, player)
	assert(run_until(entity, function() return builder.report(entity).stuck == "occupied" end))
	assert(world.name(below) == "air", "not on top of a player")
	assert(world.name(water_cell) == "air", "and the water waits for the walls")
	assert(dofile("builder_status.lua").formspec(builder.report(entity)):find("standing where", 1, true))
	player.get_pos = function() return nil end
	assert(run_until(entity, project_gone_or("returning")))
	assert(built_right())
end

-- A site it has never got to, however near its bench, is untouched, and it finds another.
-- It keeps away from that one for a while, not for good.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state == "building" end))
	-- The chest is in reach of its first walk, so the failure is only to the site.
	entity.fail_walks = true
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state == "finding_site" end, 30))
	local project = builder.load_project(BENCH_POS)
	assert(project.pos == nil and not project.started and #project.avoid == 1)
	assert(project.avoid[1].x0 == SITE.x and project.avoid[1].expires > world.now)
	for z = 0, 4 do
		for x = 0, 4 do assert(world.name({x = SITE.x + x, y = 1, z = SITE.z + z}) == "air", "not a block placed") end
	end
	entity.fail_walks = nil
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).pos ~= nil end, 90))
	local next_site = builder.load_project(BENCH_POS).pos
	assert(next_site.x + 4 < SITE.x - 3 or next_site.x > SITE.x + 7 or next_site.z + 4 < SITE.z - 3 or next_site.z > SITE.z + 7)
end

-- Nowhere to stand: it says so rather than wandering.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	assert(run_until(entity, function() return world.name({x = SITE.x, y = 1, z = SITE.z}) == COBBLE end))
	-- From the ring it can reach all of this hut, so take it away first.
	entity.object:set_pos({x = -30, y = 1, z = -30})
	entity.fail_walks = true
	assert(run_until(entity, function() return builder.report(entity).stuck == "site" end, 60))
	assert(builder.load_project(BENCH_POS).pos.x == SITE.x, "what it has begun, it keeps")
	local form = dofile("builder_status.lua").formspec(builder.report(entity))
	assert(form:find("cannot get to the site", 1, true))
	entity.fail_walks = nil
end

-- Scaffolding: a tower's blocks above 5 go in from columns on the ring's inner row, at the
-- height of the layer, and the columns are taken down after, cost nothing and drop nothing.
local TOWER = {x = 10, y = 0, z = 10}
local function prepared_tower(cobble)
	local entity = hired()
	tallest = 12
	local project = {
		state = "requires_materials", building = "tower", pos = TOWER, rotat = "0",
		surface_mat = "mcl_core:dirt_with_grass", earthwork = {cuts = {}, fills = {}},
	}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	records[1] = {center = BENCH_POS, buildings = {{name = "hut", pos = BENCH_POS}}, reserved = {["0,1,0"] = {bench = BENCH_POS}}}
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " " .. (cobble or 150)})
	return entity, chest
end
local function tower_right()
	for z = 0, 4 do
		for y = 1, 9 do
			for x = 0, 4 do
				local name = world.name({x = TOWER.x + x, y = y, z = TOWER.z + z})
				local want = (x == 0 or x == 4 or z == 0 or z == 4) and COBBLE or "air"
				if name ~= want then return false, name .. " wanted " .. want end
			end
		end
	end
	return true
end
local function scaffolding_left()
	local left = 0
	for key, node in pairs(world.nodes) do
		if node.name == SCAFFOLD then left = left + 1 end
	end
	return left
end

do
	local entity, chest = prepared_tower()
	local dropped = #world.dropped
	local real_set = core.set_node
	local columns, high, low, wrong = {}, 0, 0, {}
	local climbs, status_seen = 0, false
	core.set_node = function(pos, node)
		local state = climb.of(entity)
		if node.name == SCAFFOLD then
			local ring = pos.x == 9 or pos.x == 15 or pos.z == 9 or pos.z == 15
			local inner = pos.x >= 9 and pos.x <= 15 and pos.z >= 9 and pos.z <= 15
			if not (ring and inner) then wrong[#wrong + 1] = "column at " .. core.pos_to_string(pos) end
			columns[pos.x .. "," .. pos.z] = true
			if pos.y == 1 then climbs = climbs + 1 end
		elseif node.name == COBBLE then
			if pos.y > 5 then
				high = high + 1
				local at = entity.object:get_pos()
				if not state then
					wrong[#wrong + 1] = "from the ground at " .. core.pos_to_string(pos)
				elseif at.y ~= pos.y - 0.5 then
					wrong[#wrong + 1] = "feet at " .. at.y .. " for " .. pos.y
				elseif state.yaw ~= math.atan2(state.x - pos.x, pos.z - state.z) then
					wrong[#wrong + 1] = "not facing " .. core.pos_to_string(pos)
				end
				if builder.report(entity).scaffold then status_seen = true end
			else
				low = low + 1
				if state then wrong[#wrong + 1] = "from scaffolding at " .. core.pos_to_string(pos) end
			end
		end
		return real_set(pos, node)
	end
	assert(run_until(entity, project_gone_or("returning"), 1500))
	assert(run_until(entity, function() return not builder.load_project(BENCH_POS) end, 300))
	core.set_node = real_set
	assert(tower_right())
	assert(#wrong == 0, wrong[1])
	assert(high == 64 and low == 80, high .. " " .. low)
	local count = 0
	for _ in pairs(columns) do count = count + 1 end
	-- Two columns, on opposite sides, reach every wall of a 5 by 5 tower.
	assert(count == 2, "it moves round the tower: " .. count .. " columns")
	-- Up a column it does the stretch of wall it serves on every layer, not one layer a climb.
	assert(climbs == count, climbs .. " climbs of " .. count .. " columns")
	assert(status_seen, "the window says so")
	assert(scaffolding_left() == 0, "the columns come down")
	assert(not climb.of(entity), "and so does it")
	assert(stock.chest_count(chest, COBBLE) == 6, "the scaffolding is not on the bill")
	assert(stock.chest_count(chest, SCAFFOLD) == 0 and stock.total(entity) == 0)
	assert(#world.dropped == dropped, "nothing dropped")
	local form = dofile("builder_status.lua").formspec({state = "building", scaffold = true})
	assert(form:find("Working from the scaffolding.", 1, true))
	tallest = 3
end

-- Off work up a column: it comes down, taking the column, and climbs again in the morning.
do
	local entity = prepared_tower()
	assert(run_until(entity, function()
		local state = climb.of(entity)
		return state and state.level >= 4 and climb.arrived(entity)
	end, 1500))
	assert(builder.load_project(BENCH_POS).scaffold, "the column is kept in the project")
	world.time = 0.9
	assert(run_until(entity, function() return not climb.of(entity) end, 30))
	assert(scaffolding_left() == 0 and not builder.load_project(BENCH_POS).scaffold)
	assert(entity.object:get_pos().y == 0.5, "on the ground")
	world.time = 0.4
	assert(run_until(entity, project_gone_or("returning"), 1500))
	assert(tower_right())
	tallest = 3
end

-- A column left by a Builder that went, with no one on it: whoever carries on takes it down
-- first, from the ground, and it drops nothing.
do
	local entity = prepared_tower()
	local dropped = #world.dropped
	for y = 1, 6 do world.set({x = 9, y = y, z = 12}, SCAFFOLD) end
	local project = builder.load_project(BENCH_POS)
	project.scaffold = {x = 9, z = 12, ground = 0}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	-- As it is ready to work, not waiting on materials.
	assert(run_until(entity, function() return scaffolding_left() == 0 end, 120))
	assert(not builder.load_project(BENCH_POS).scaffold and #world.dropped == dropped)
	-- A record of a column that has gone already costs no walk.
	project = builder.load_project(BENCH_POS)
	project.scaffold = {x = 9, z = 12, ground = 0}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	local walks = #vanilla.walks
	advance(entity, 1)
	assert(not builder.load_project(BENCH_POS).scaffold)
	for i = walks + 1, #vanilla.walks do
		local to = vanilla.walks[i]
		assert(not (to.x == 9 and to.z == 12), "no walk to a column that has gone")
	end
	tallest = 3
end

-- A tall tower in two materials: it climbs each column once, carrying what that column needs,
-- rather than coming down for the wood halfway up.
do
	local entity = hired()
	tallest = 22
	local project = {
		state = "requires_materials", building = "tall", pos = TOWER, rotat = "0",
		surface_mat = "mcl_core:dirt_with_grass", earthwork = {cuts = {}, fills = {}},
	}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	records[1] = {center = BENCH_POS, buildings = {{name = "hut", pos = BENCH_POS}}, reserved = {["0,1,0"] = {bench = BENCH_POS}}}
	support.chest(world, {x = 0, y = 1, z = 6}, CHEST, {COBBLE .. " 64", COBBLE .. " 64", COBBLE .. " 64",
		COBBLE .. " 64", COBBLE .. " 64", WOOD .. " 64", WOOD .. " 64", WOOD .. " 64", WOOD .. " 64", WOOD .. " 64"})
	local real_set = core.set_node
	local columns, climbs, levels = {}, 0, 0
	core.set_node = function(pos, node)
		if node.name == SCAFFOLD then
			columns[pos.x .. "," .. pos.z] = true
			if pos.y == 1 then climbs = climbs + 1 end
			levels = levels + 1
		end
		return real_set(pos, node)
	end
	local started = world.now
	assert(run_until(entity, project_gone_or("returning"), 6000))
	local built = world.now - started
	assert(run_until(entity, function() return not builder.load_project(BENCH_POS) end, 300))
	core.set_node = real_set
	local count = 0
	for _ in pairs(columns) do count = count + 1 end
	-- Four columns reach every wall, each climbed once to the top: 8 rather than 4 columns and
	-- 10 climbs, 175 blocks of scaffolding and 503 s before the route.
	assert(count == 4 and climbs == 4, climbs .. " climbs of " .. count .. " columns")
	assert(levels <= 80, levels .. " blocks of scaffolding")
	assert(built <= 340, built .. " s")
	for z = 0, 8 do
		for y = 1, 20 do
			for x = 0, 8 do
				local want = "air"
				if x == 0 or x == 8 or z == 0 or z == 8 then want = y <= 10 and COBBLE or WOOD end
				local name = world.name({x = TOWER.x + x, y = y, z = TOWER.z + z})
				assert(name == want, name .. " wanted " .. want)
			end
		end
	end
	assert(scaffolding_left() == 0, "the columns come down")
	tallest = 3
end

-- Time away (builder_away.lua). A villager is unloaded while no player is near; when one comes
-- back it is a new entity with the same saved fields, and so a new session. At the test's
-- 0.4 of a day and time_speed 72 (20 ticks a second), a 600 s gap holds 130 s of work: 9600
-- ticks back to 7000 today, and none in yesterday's evening. A watched pace of half a block a
-- second, kept at half while away, is 4 s a block: 32 blocks, the hut's walls, with 2 s over.
local WATCHED = {ground = {seconds = 300, placed = 150}, high = {seconds = 0, placed = 0}, pending = 0}
local function away_scene(fields)
	fields = fields or {}
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, fields.stock or {COBBLE .. " 32", BUCKET})
	local project = builder.load_project(BENCH_POS)
	project.state = fields.state or "building"
	project.started, project.reached = true, true
	project.live = fields.live or deep(WATCHED)
	project.away = {at = world.now, id = fields.id or entity._id, ok = fields.ok ~= false}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	world.now = world.now + (fields.gap or 600)
	world.time = fields.time or 0.4
	local back = villager(entity.object:get_pos(), {
		_id = entity._id, _jobsite = entity._jobsite, _profession = "mason", _villages_builder = true, _bed = entity._bed,
	})
	return back, chest
end
local function walls_built()
	local count = 0
	for z = 0, 4 do
		for y = 1, 2 do
			for x = 0, 4 do
				if world.name({x = SITE.x + x, y = y, z = SITE.z + z}) == COBBLE then count = count + 1 end
			end
		end
	end
	return count
end
local function water_in()
	return world.name({x = SITE.x + 2, y = 1, z = SITE.z + 2}) == WATER
end

-- What it did while away goes in the moment it is back, paid from the chest, at the fraction of
-- its watched pace; what is left of the time is kept for next time.
do
	local back, chest = away_scene()
	def.do_custom(back, 1)
	local project = builder.load_project(BENCH_POS)
	assert(walls_built() == 32 and not water_in(), "walls: " .. walls_built())
	assert(stock.chest_count(chest, COBBLE) == 0, "paid from the chest")
	assert(project.state == "building" and project.away_built == 32)
	assert(math.abs(project.away_credit - 2) < 1e-6, tostring(project.away_credit))
	assert(builder.report(back).away_built == 32, "the window says so")
	assert(project.away.at == world.now and project.away.id == back._id, "and it notes the time again")
	-- It carries on live from there.
	assert(run_until(back, project_gone_or("returning")))
	assert(built_right())
end

-- Long enough away, it finishes, and counts in the census as if watched; no more than that, as
-- the next building waits for the player's materials.
do
	local back = away_scene({gap = 1200})
	def.do_custom(back, 1)
	local project = builder.load_project(BENCH_POS)
	assert(built_right() and project.state == "returning")
	assert(records[1].built.hut == 1 and records[1].reserved["0,1,0"] == nil)
end

-- The chests run short: it stops there, and the time left is lost, not saved up for when the
-- player fills them.
do
	local back = away_scene({stock = {COBBLE .. " 10", BUCKET}, gap = 1200})
	def.do_custom(back, 1)
	local project = builder.load_project(BENCH_POS)
	assert(walls_built() == 10 and project.away_built == 10)
	assert(project.away_credit == nil and project.state == "building")
end

-- Away, deepslate pays for the cobble the chest runs out of.
do
	local back = away_scene({stock = {COBBLE .. " 10", DEEPSLATE .. " 30", BUCKET}, gap = 1200})
	def.do_custom(back, 1)
	assert(walls_built() == 10 and walls_of(DEEPSLATE) == 22 and water_in())
	assert(builder.load_project(BENCH_POS).swaps.cobble == DEEPSLATE, "the project keeps its choice")
end

-- A foreign node anywhere in it: as watched, it does nothing, and says where.
do
	local back = away_scene({gap = 1200})
	local cell = {x = SITE.x + 2, y = 2, z = SITE.z}
	world.set(cell, "mcl_core:stone")
	def.do_custom(back, 1)
	local project = builder.load_project(BENCH_POS)
	assert(project.state == "blocked" and vector.distance(project.blocked_at, cell) == 0)
	assert(walls_built() == 0 and not project.away_built)
end

-- Someone standing in a cell: it goes on past it, as watched, but leaves the water, which
-- would run out of the gap.
do
	local back = away_scene({gap = 1200})
	local cell = {x = SITE.x, y = 1, z = SITE.z + 2}
	local mob = {get_pos = function() return vector.new(cell) end, get_luaentity = function() return {name = "mobs_mc:cow", is_mob = true} end}
	table.insert(world.objects, mob)
	def.do_custom(back, 1)
	table.remove(world.objects)
	local project = builder.load_project(BENCH_POS)
	-- It stands two cells high.
	local above = {x = cell.x, y = 2, z = cell.z}
	assert(walls_built() == 30 and not water_in(), "walls: " .. walls_built())
	assert(world.name(cell) == "air" and world.name(above) == "air")
	assert(project.state == "building" and project.away_credit == nil)
end

-- Nothing for a project not under way when the player left: not started, though everything is
-- in the chests; noted as not getting on (stuck, or blocked); someone else's; no pace yet; too
-- short a gap; or a gap with no work hours in it.
do
	for _, case in ipairs({
		{state = "requires_materials"}, {ok = false}, {state = "blocked"}, {id = "someone else"},
		{live = {ground = {seconds = 200, placed = 100}, high = {seconds = 0, placed = 0}, pending = 0}},
		{gap = 100}, {gap = 300, time = 0.9},
	}) do
		local back = away_scene(case)
		def.do_custom(back, 1)
		local project = builder.load_project(BENCH_POS)
		assert(walls_built() == 0 and not project.away_built, "nothing")
	end
	world.time = 0.4
end

-- Its watched pace: every second of work on the project and every block placed, noted with
-- the time, and whether it was getting on.
do
	local entity = prepared()
	local chest = {x = 0, y = 1, z = 6}
	support.chest(world, chest, CHEST, {COBBLE .. " 32", BUCKET})
	assert(run_until(entity, function() return walls_built() >= 8 end))
	advance(entity, 10)
	local project = builder.load_project(BENCH_POS)
	local live = project.live
	assert(live.ground.placed + live.high.placed >= 8 and live.ground.seconds > 0, "counted")
	assert(project.away.id == entity._id and project.away.at == world.now)
	assert(project.away.ok == (project.state == "building" or project.state == "collecting"))
	-- A walk is work too, though vanilla's walk returns before the Builder's turn.
	local function total()
		local kept = builder.load_project(BENCH_POS).live
		return kept.ground.seconds + kept.high.seconds + kept.pending
	end
	local before = total()
	entity.state = "gowp"
	for _ = 1, 4 do advance(entity, 5) end
	entity.state = "stand"
	assert(total() >= before + 15, "walking counted: " .. before .. " " .. total())
	-- Off work it is not counting.
	world.time = 0.9
	advance(entity, 10)
	live = builder.load_project(BENCH_POS).live
	local seconds = live.ground.seconds + live.pending
	advance(entity, 30)
	advance(entity, 10)
	live = builder.load_project(BENCH_POS).live
	assert(live.ground.seconds + live.pending == seconds, "nothing off work")
	world.time = 0.4
end

-- /giveme build_project_materials: what the nearest waiting Builder lacks, and nothing else.
do
	local command = {params = "<ItemString>", func = function(_, param) return true, "engine: " .. param end}
	core.registered_chatcommands = {giveme = command}
	core.override_chatcommand = function(name, redefinition)
		assert(name == "giveme")
		for field, value in pairs(redefinition) do command[field] = value end
	end
	local giveme = dofile("builder_giveme.lua")
	giveme.install(builder)
	local near = {x = 2, y = 1, z = 2}
	local player = shopper(near, 0)
	core.get_player_by_name = function() return player end
	local function run(param) return command.func("singleplayer", param) end

	-- Anything else is the engine's.
	local ok, message = run("mcl_core:dirt 5")
	assert(ok and message == "engine: mcl_core:dirt 5")

	-- Nobody near.
	local before = #world.objects
	for i = before, 1, -1 do world.objects[i] = nil end
	ok, message = run("build_project_materials")
	assert(not ok and message:find("No Builder", 1, true))

	-- A Builder that is not waiting for materials: a warning, and nothing given.
	local entity = hired()
	assert(builder.report(entity).state ~= "requires_materials")
	ok, message = run(" build_project_materials ")
	assert(not ok and message:find("not waiting", 1, true) and message:find(builder.report(entity).state, 1, true))
	assert(not player.inv:contains_item("main", COBBLE))

	-- Waiting: only what the chests and the pouch do not cover.
	advance(entity)
	advance(entity)
	assert(builder.report(entity).state == "requires_materials")
	support.chest(world, {x = -5, y = 1, z = 0}, CHEST, {COBBLE .. " 20"})
	stock.add(entity, COBBLE, 2)
	ok, message = run("build_project_materials")
	assert(ok and message:find("Added 11 items to your inventory", 1, true) and message:find("hut", 1, true), message)
	assert(player.inv:contains_item("main", COBBLE .. " 10") and not player.inv:contains_item("main", COBBLE .. " 11"))
	assert(player.inv:contains_item("main", BUCKET))

	-- A second run gives no more, and nothing went to the chests or the state.
	ok, message = run("build_project_materials")
	assert(ok and message:find("already hold", 1, true) and not player.inv:contains_item("main", COBBLE .. " 11"))
	assert(stock.chest_count({x = -5, y = 1, z = 0}, COBBLE) == 20 and stock.count(entity, COBBLE) == 2)
	assert(builder.report(entity).state == "requires_materials")

	-- What the player already holds is not given again: part of it, then more than enough.
	player = shopper(near, 0)
	player.inv:add_item("main", COBBLE .. " 4")
	ok, message = run("build_project_materials")
	assert(ok and message:find("Added 7 items", 1, true), message)
	assert(player.inv:contains_item("main", COBBLE .. " 10") and not player.inv:contains_item("main", COBBLE .. " 11"))
	player = shopper(near, 0)
	player.inv:add_item("main", COBBLE .. " 15")
	ok, message = run("build_project_materials")
	assert(ok and message:find("Added 1 item to", 1, true), message)
	assert(player.inv:contains_item("main", COBBLE .. " 15") and not player.inv:contains_item("main", COBBLE .. " 16"))
	assert(player.inv:contains_item("main", BUCKET))

	-- The nearest that is waiting, past one that is not: the state of the first does not stop it.
	local idle = villager({x = 2, y = 1, z = 3})
	idle._villages_builder = true
	local report = builder.report
	builder.report = function(self)
		if self == idle then return {state = "building"} end
		return report(self)
	end
	player = shopper(near, 0)
	ok = run("build_project_materials")
	assert(ok and player.inv:contains_item("main", BUCKET))
	builder.report = report

	-- An inventory with no room says what it left.
	player = shopper(near, 0)
	player.inv.lists.main = {}
	ok, message = run("build_project_materials")
	assert(ok and message:find("Added 0 items", 1, true) and message:find(COBBLE .. " 10", 1, true), message)
end

-- Orders: a player pays the bench for one of <world>/schems.
do
	local WORLD = "/world"
	local DIR = WORLD .. "/schems"
	local files, schematics = {}, {}
	local LOOM, FLOWING = "mcl_loom:loom", "mcl_core:water_flowing"
	world.defs[LOOM] = {groups = {}}
	world.defs[FLOWING] = {groups = {not_in_creative_inventory = 1}, liquidtype = "flowing"}

	local real_open = io.open
	io.open = function(path, mode)
		local content = files[path]
		if not path:find("^" .. WORLD) then return real_open(path, mode) end
		if content == nil then return nil end
		return {
			seek = function(_, whence) return whence == "end" and #content or 0 end,
			read = function() return content end,
			close = function() end,
		}
	end
	core.get_worldpath = function() return WORLD end
	core.mkdir = function() return true end
	core.sha1 = function(content) return "h" .. content:gsub("%W", "_") end
	core.safe_file_write = function(path, content)
		files[path] = content
		return true
	end
	core.parse_json = function() return nil end
	core.get_dir_list = function(directory)
		local found = {}
		for path in pairs(files) do
			local dir, file = path:match("^(.*)/([^/]+)$")
			if dir == directory then found[#found + 1] = file end
		end
		return found
	end
	core.read_schematic = function(path)
		local make = schematics[files[path]]
		return make and make()
	end
	-- A ground layer, a floor of one row, a loom, a void over a node of the world's, a stair
	-- a stock swap would turn to a slab, and flowing water.
	local PRESERVED = "mcl_core:wood"
	local function cabin()
		local data = {}
		for z = 0, 2 do
			for y = 0, 1 do
				for x = 0, 2 do
					local name, prob = "air", 254
					if y == 0 then name = "mcl_core:dirt"
					elseif x == 0 and z == 0 then name = LOOM
					elseif x == 1 and z == 0 then name, prob = "air", 0
					elseif x == 2 and z == 0 then name = FLOWING
					elseif x == 0 and z == 1 then name = COBBLE end
					data[#data + 1] = {name = name, prob = prob, param2 = 0}
				end
			end
		end
		return {size = {x = 3, y = 2, z = 3}, data = data}
	end
	local function add(name, make)
		files[DIR .. "/" .. name .. ".mts"] = name
		schematics[name] = make
	end
	add("cabin", cabin)
	local CATALOG = dofile("builder_catalog.lua")

	local function held(player)
		local count = 0
		for _, stack in ipairs(player.inv:get_list("main")) do
			if stack:get_name() == "mcl_core:emerald" then count = count + stack:get_count() end
		end
		return count
	end

	-- The price: a base and the blocks, at the economy's scale, less for a player the Builder
	-- likes and more for one it does not.
	assert(builder.order_price(0, 0, 1) == builder.ORDER_BASE)
	assert(builder.order_price(64, 0, 64) == (builder.ORDER_BASE + 2) * 64)
	assert(builder.order_price(64, 150, 1) == math.ceil((builder.ORDER_BASE + 2) * 0.5))
	assert(builder.order_price(64, 1000, 1) == math.ceil((builder.ORDER_BASE + 2) * builder.ORDER_FACTOR_MIN))
	assert(builder.order_price(64, -150, 1) == math.ceil((builder.ORDER_BASE + 2) * 1.5))
	assert(builder.order_price(64, -5000, 1) == (builder.ORDER_BASE + 2) * builder.ORDER_FACTOR_MAX)

	-- What the Select schematic tab reads: each schematic, priced, and why one cannot be built.
	local entity = hired()
	local before = builder.load_project(BENCH_POS)
	assert(before.building == "hut" and before.state == "finding_site")
	add("alien", function()
		return {size = {x = 1, y = 1, z = 1}, data = {{name = "nope:gone", prob = 254, param2 = 0}}}
	end)
	local listed = builder.catalog_options(BENCH_POS, "singleplayer")
	assert(listed.directory == DIR)
	local by_name = {}
	for _, row in ipairs(listed.rows) do by_name[row.name] = row end
	local price = builder.order_price(by_name.cabin.blocks, 0, 64)
	assert(by_name.cabin.price == price and by_name.cabin.size.x == 3 and by_name.cabin.materials[1].item)
	assert(by_name.alien.problem.code == "unknown_nodes" and by_name.alien.price == nil)

	-- Ordering: with the emeralds, of what can be built, one at a time.
	local poor = shopper({x = 2, y = 1, z = 2}, 0)
	local ok, why = builder.place_order(BENCH_POS, poor, "cabin")
	assert(not ok and why == "no_emeralds" and builder.order_of(BENCH_POS) == nil)
	local buyer = shopper({x = 2, y = 1, z = 2}, 20)
	assert(select(2, builder.place_order(BENCH_POS, buyer, "alien")) == "cannot_build")
	assert(select(2, builder.place_order(BENCH_POS, buyer, "../../secrets")) == "no_file")
	local paid
	ok, paid = builder.place_order(BENCH_POS, buyer, "cabin")
	assert(ok and paid == price and held(buyer) == 20 * 64 - price)
	local order = builder.order_of(BENCH_POS)
	assert(order.state == "waiting" and order.player == "singleplayer" and order.schem == "hcabin")
	assert(files[CATALOG.snapshot_path("hcabin")] == "cabin", "copied")
	assert(select(2, builder.place_order(BENCH_POS, buyer, "cabin")) == "busy")

	-- The Builder takes it up in place of the project it had not started, from its own copy.
	advance(entity, 6)
	local project = builder.load_project(BENCH_POS)
	assert(project.building == "cabin" and project.source == builder.ORDER_SOURCE and project.order == "singleplayer")
	assert(project.schem == "hcabin" and project.seed == order.seed)
	-- The search runs at once here (no route queue), so a site is found in the same step.
	order = builder.order_of(BENCH_POS)
	assert(order.state == "accepted" and order.previous == nil)

	-- Deleting the original changes nothing for a project that has its copy. Once it has a
	-- site the order is accepted: no refund from here on.
	files[DIR .. "/cabin.mts"] = nil
	assert(run_until(entity, project_gone_or("requires_materials")))
	project = builder.load_project(BENCH_POS)
	assert(project.state == "requires_materials" and project.pos, project.state)
	order = builder.order_of(BENCH_POS)
	assert(order.state == "accepted" and order.previous == nil)
	assert(not builder.refund(BENCH_POS, buyer))

	-- The bill has the job block, and neither the void nor the flow.
	local report = builder.report(entity)
	assert(report.reason == "ordered by singleplayer")
	local needs = {}
	for _, row in ipairs(report.rows) do needs[row.item] = row.need end
	assert(needs[LOOM] == 1 and needs[COBBLE] == 1, "job block and wall")
	assert(not needs[FLOWING] and not needs["mcl_buckets:bucket_water"])

	-- By the bench (its job stash, chest_roles.lua) on the side away from the site, which a
	-- chest in the footprint would spoil.
	local chest = {x = project.pos.x > BENCH_POS.x and BENCH_POS.x - 4 or BENCH_POS.x + 4, y = 1, z = BENCH_POS.z}
	support.chest(world, chest, CHEST)
	world.meta(chest).inv:add_item("main", COBBLE .. " 1")
	world.meta(chest).inv:add_item("main", LOOM .. " 1")
	assert(run_until(entity, function() return builder.load_project(BENCH_POS).state ~= "requires_materials" end))
	local kept = builder.load_project(BENCH_POS).pos
	assert(kept and kept.x == project.pos.x and kept.z == project.pos.z, "the same site")

	-- A node put in the void cell once work is under way is left standing, and in the way of
	-- nothing. The stub places a schematic unrotated, so the cell is known.
	local origin = project.pos
	local void_at = {x = origin.x + 1, y = origin.y + 1, z = origin.z}
	world.set(void_at, PRESERVED)
	assert(run_until(entity, function()
		local now = builder.load_project(BENCH_POS)
		return not now or now.building ~= "cabin"
	end, 900), "it finishes")
	assert(world.name(void_at) == PRESERVED, "a void leaves what is there")
	assert(world.name({x = origin.x, y = origin.y + 1, z = origin.z}) == LOOM, "the job block is built")
	assert(world.name({x = origin.x, y = origin.y + 1, z = origin.z + 1}) == COBBLE)
	assert(world.name({x = origin.x + 2, y = origin.y + 1, z = origin.z}) == "air", "no flow is placed")
	assert(stock.chest_count(chest, LOOM) == 0, "and paid for")

	-- Finished, the order is done with, and it counts apart from the stock mix.
	assert(builder.order_of(BENCH_POS) == nil)
	assert(records[1].built_custom.order.cabin == 1)
	assert(not (records[1].built and records[1].built.cabin))
	assert(builder.catalog_options(BENCH_POS, "singleplayer").rows[1].name == "alien")

	-- A project under way is finished first: only one not started gives way.
	add("cabin", cabin)
	entity = hired()
	advance(entity)
	advance(entity)
	project = builder.load_project(BENCH_POS)
	assert(project.state == "requires_materials" and project.pos)
	project.state = "blocked"
	world.meta(BENCH_POS).fields.villages_project = core.serialize(project)
	buyer = shopper({x = 2, y = 1, z = 2}, 20)
	assert(builder.place_order(BENCH_POS, buyer, "cabin"))
	advance(entity, 1)
	local now = builder.load_project(BENCH_POS)
	assert(now and now.building == "hut" and builder.order_of(BENCH_POS).state == "waiting")
	world.meta(BENCH_POS).fields.villages_project = ""
	world.meta(BENCH_POS).fields.villages_order = ""

	-- No site for an order: back to the project it took the place of, and the player who paid
	-- may take the emeralds back; nobody else may.
	entity = hired()
	ground = WATER
	advance(entity)
	advance(entity)
	assert(builder.load_project(BENCH_POS).state == "no_site")
	buyer = shopper({x = 2, y = 1, z = 2}, 20)
	ok, paid = builder.place_order(BENCH_POS, buyer, "cabin")
	assert(ok and held(buyer) == 20 * 64 - paid)
	world.now = world.now + 100
	advance(entity, 6)
	assert(run_until(entity, function() return builder.order_of(BENCH_POS).state == "failed" end, 120))
	project = builder.load_project(BENCH_POS)
	assert(project and project.building == "hut" and project.state == "finding_site" and not project.order, "back as it was")
	local stranger = shopper({x = 2, y = 1, z = 2}, 0)
	stranger.get_player_name = function() return "someone" end
	assert(not builder.refund(BENCH_POS, stranger) and builder.order_of(BENCH_POS))
	local amount
	ok, amount = builder.refund(BENCH_POS, buyer)
	assert(ok and amount == paid and held(buyer) == 20 * 64)
	assert(builder.order_of(BENCH_POS) == nil)
	assert(not builder.refund(BENCH_POS, buyer), "only once")
	ground = "mcl_core:dirt_with_grass"

	-- An order whose project went unfinished another way (its copy lost) can be refunded too.
	entity = hired()
	buyer = shopper({x = 2, y = 1, z = 2}, 20)
	assert(builder.place_order(BENCH_POS, buyer, "cabin"))
	advance(entity, 6)
	assert(builder.load_project(BENCH_POS).order)
	world.meta(BENCH_POS).fields.villages_project = ""
	advance(entity, 6)
	assert(builder.order_of(BENCH_POS).state == "failed")
	assert(builder.refund(BENCH_POS, buyer))

	-- What the Default tab reads: the stock mix and what is next, and why.
	do
		local stock_options = builder.options(BENCH_POS)
		assert(#stock_options.rows >= 1 and stock_options.directory == nil and stock_options.reason)
		local hut_row = stock_options.rows[1]
		assert(hut_row.name == "hut" and hut_row.share == 1 and hut_row.is_next)
		assert(hut_row.size.x == 5 and hut_row.blocks > 0)
		assert(hut_row.materials[1].item == COBBLE and hut_row.materials[1].count > 1, "what it is mostly made of")
	end

	-- A copy whose nodes have gone is dropped rather than built with holes.
	files[CATALOG.snapshot_path("halien")] = "alien"
	local stranded = {state = "finding_site", building = "alien", source = "schemedit", schem = "halien", seed = 1}
	world.meta(BENCH_POS).fields.villages_project = core.serialize(stranded)
	world.now = world.now + 100
	advance(entity, 6)
	local after = builder.load_project(BENCH_POS)
	assert(not after or after.building ~= "alien", "dropped")

	io.open = real_open
end

print("builder: ok")

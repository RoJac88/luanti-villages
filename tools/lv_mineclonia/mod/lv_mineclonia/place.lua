-- The `place` scenario of the headless Mineclonia check (run.sh --scenario place;
-- docs/mineclonia-port.md, "Our buildings in a Mineclonia village"). Builds a village on the
-- flat world round a bell: a cross of grass-path streets through it, four small houses in each
-- quarter near the bell (a bed each), two larger ones further out with the spare beds, and four
-- villagers. When they take the bell, the mod places its tavern, church and butcher. Then PASS,
-- or FAIL and why: the tavern stands within NEAR of the bell having replaced a house, its doors
-- where mineclonia_layout says; the church's doorway open and its pulpit where they should be;
-- every house is either standing whole or gone whole; the butcher replaced nothing; all got a
-- path to a street; and every villager has a bed again.
local core = minetest

local RUN = tonumber(core.settings:get("lv_mineclonia_seconds")) or 150
local G = 9 -- the flat world's ground is at 8
local BELL = vector.new(0, G, 0)
local NEAR = 20
local layout = dofile(core.get_modpath("living_villages") .. "/mineclonia_layout.lua")

local out = io.open(core.get_worldpath() .. "/mineclonia.log", "w")
local function log(...)
	out:write(string.format(...), "\n")
	out:flush()
end

local placed, errors = {}, {}
local reloaded -- the keeper saved and made again before the end: {i, id}
core.register_on_mods_loaded(function()
	local core_log = core.log
	core.log = function(level, message, ...)
		if type(message) == "string" then
			local name, x, y, z, rot = message:match("placed the (%a+) at %((%-?%d+),(%-?%d+),(%-?%d+)%) %(turned (%d+)")
			if name then
				placed[name] = {pos = vector.new(tonumber(x), tonumber(y), tonumber(z)), rotation = tonumber(rot),
					replaced = tonumber(message:match("replaced (%d+) houses")), path = not message:find("to no street")}
				log("%s", message)
			end
			if message:find("no site for the") or message:find("placing our buildings") then log("%s", message) end
			if level == "error" and message:find("living_villages") then errors[#errors + 1] = message end
		end
		return core_log(level, message, ...)
	end
end)

local houses, villagers = {}, {}

local function set(x, y, z, name) core.set_node(vector.new(x, y, z), {name = name}) end

-- A house: cobble walls and roof round x0..x1, z0..z1, a doorway on its side toward the
-- street, `beds` beds inside.
local function house(x0, z0, x1, z1, beds, door)
	for x = x0, x1 do
		for z = z0, z1 do
			local wall = x == x0 or x == x1 or z == z0 or z == z1
			for y = G, G + 3 do
				if wall or y == G + 3 then set(x, y, z, "mcl_core:cobble") end
			end
		end
	end
	set(door.x, G, door.z, "air"); set(door.x, G + 1, door.z, "air")
	for i = 1, beds do
		local bx, bz = x0 + 1 + (i - 1) % (x1 - x0 - 1), z0 + 1 + math.floor((i - 1) / (x1 - x0 - 1)) * 2
		set(bx, G, bz, "mcl_beds:bed_red_bottom"); set(bx, G, bz + 1, "mcl_beds:bed_red_top")
	end
	houses[#houses + 1] = {minp = vector.new(x0, G, z0), maxp = vector.new(x1, G + 3, z1), beds = beds}
end

local function build()
	-- The ground and the streets through a VoxelManip: set_node over this much floods
	-- mcl_redstone's event queue (an ERROR in the log).
	local vm = core.get_voxel_manip()
	local e1, e2 = vm:read_from_map(vector.new(-60, G - 1, -60), vector.new(60, G + 12, 60))
	local va = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
	local data = vm:get_data()
	local air, grass, path = core.get_content_id("air"), core.get_content_id("mcl_core:dirt_with_grass"),
		core.get_content_id("mcl_core:grass_path")
	for x = -60, 60 do
		for z = -60, 60 do
			local street = (math.abs(x) <= 1 or math.abs(z) <= 1) and math.abs(x) <= 50 and math.abs(z) <= 50
			data[va:index(x, G - 1, z)] = street and path or grass
			for y = G, G + 12 do data[va:index(x, y, z)] = air end
		end
	end
	vm:set_data(data)
	vm:write_to_map(true)
	for _, sx in ipairs({1, -1}) do
		for _, sz in ipairs({1, -1}) do
			for _, a in ipairs({3, 12}) do
				for _, b in ipairs({3, 12}) do
					local x0, x1 = sx > 0 and a or -a - 6, sx > 0 and a + 6 or -a
					local z0, z1 = sz > 0 and b or -b - 6, sz > 0 and b + 6 or -b
					local door = b == 3 and {x = x0 + 3, z = sz > 0 and z0 or z1} or {x = sx > 0 and x0 or x1, z = z0 + 3}
					house(x0, z0, x1, z1, 1, door)
				end
			end
		end
	end
	house(30, 30, 38, 38, 6, {x = 30, z = 34})
	house(-38, -38, -30, -30, 6, {x = -30, z = -34})
	set(BELL.x, BELL.y, BELL.z, "mcl_bells:bell")
	for i = 1, 4 do
		villagers[i] = core.add_entity(vector.new(2 + i, G + 0.5, 1), "mobs_mc:villager")
	end
	log("built %d houses round the bell at %s", #houses, core.pos_to_string(BELL))
end

local function in_ours(x, z)
	for name, at in pairs(placed) do
		local fx, fz = layout.footprint(layout.BUILDINGS[name].size, at.rotation)
		if x >= at.pos.x and x < at.pos.x + fx and z >= at.pos.z and z < at.pos.z + fz then return true end
	end
	return false
end

-- Whether a house still stands whole (every wall node), is gone whole, or neither; the
-- part of it under one of our buildings is not looked at (our walls are cobble too), and
-- `under` says whether any is.
local function house_state(h)
	local cobble, total, under = 0, 0, false
	for x = h.minp.x, h.maxp.x do
		for z = h.minp.z, h.maxp.z do
			if in_ours(x, z) then under = true end
			local wall = x == h.minp.x or x == h.maxp.x or z == h.minp.z or z == h.maxp.z
			for y = h.minp.y, h.maxp.y do
				if (wall and y ~= h.minp.y and y ~= h.minp.y + 1 or y == h.maxp.y) and not in_ours(x, z) then
					total = total + 1
					if core.get_node(vector.new(x, y, z)).name == "mcl_core:cobble" then cobble = cobble + 1 end
				end
			end
		end
	end
	if cobble == 0 then return "gone", under end
	if not under and cobble >= total - 2 then return "standing", under end
	return string.format("partly (%d of %d outside our buildings)", cobble, total), under
end

local function doors_where_expected(name, at)
	local building = layout.BUILDINGS[name]
	-- The doors in schematics/<name>.mts, at floor level (schematic y 1).
	local want = name == "tavern" and {{x = 3, z = 5}, {x = 14, z = 3}} or {{x = 1, z = 3}}
	for _, d in ipairs(want) do
		local x, z = layout.rotate(d.x, d.z, building.size, at.rotation)
		local pos = vector.new(at.pos.x + x, at.pos.y + 1, at.pos.z + z)
		local node = core.get_node(pos).name
		if core.get_item_group(node, "door") == 0 then return false, core.pos_to_string(pos) .. " is " .. node end
	end
	return true
end

-- The church has a doorway, no door: open at schematic (2, 1..2, 6..7), its pulpit at (8, 2, 8).
local function church_where_expected(at)
	local size = layout.BUILDINGS.church.size
	local function node(sx, sy, sz)
		local x, z = layout.rotate(sx, sz, size, at.rotation)
		local pos = vector.new(at.pos.x + x, at.pos.y + sy, at.pos.z + z)
		return core.get_node(pos).name, pos
	end
	for _, c in ipairs({{2, 1, 6}, {2, 2, 6}, {2, 1, 7}, {2, 2, 7}}) do
		local name, pos = node(c[1], c[2], c[3])
		if name ~= "air" then return false, "doorway " .. core.pos_to_string(pos) .. " is " .. name end
	end
	local name, pos = node(8, 2, 8)
	if name ~= "living_villages:pulpit" then return false, "pulpit " .. core.pos_to_string(pos) .. " is " .. name end
	return true
end

local function finish()
	local failures = {}
	local tavern, butcher, church = placed.tavern, placed.butcher, placed.church
	if not tavern then
		failures[#failures + 1] = "no tavern placed"
	else
		local size = layout.BUILDINGS.tavern.size
		local fx, fz = layout.footprint(size, tavern.rotation)
		local cx, cz = tavern.pos.x + (fx - 1) / 2, tavern.pos.z + (fz - 1) / 2
		local d = math.sqrt(cx * cx + cz * cz)
		log("tavern centre %.1f from the bell, %d houses replaced", d, tavern.replaced or -1)
		if d > NEAR then failures[#failures + 1] = string.format("tavern %.0f from the bell", d) end
		if (tavern.replaced or 0) < 1 then failures[#failures + 1] = "tavern replaced no house" end
		local ok, why = doors_where_expected("tavern", tavern)
		if not ok then failures[#failures + 1] = "tavern door: " .. why end
		if not tavern.path then failures[#failures + 1] = "tavern has no path to a street" end
	end
	if not church then
		failures[#failures + 1] = "no church placed"
	else
		local ok, why = church_where_expected(church)
		if not ok then failures[#failures + 1] = "church " .. why end
		if not church.path then failures[#failures + 1] = "church has no path to a street" end
	end
	if not butcher then
		failures[#failures + 1] = "no butcher placed"
	else
		if butcher.replaced ~= 0 then failures[#failures + 1] = "butcher replaced " .. tostring(butcher.replaced) end
		local ok, why = doors_where_expected("butcher", butcher)
		if not ok then failures[#failures + 1] = "butcher door: " .. why end
		if not butcher.path then failures[#failures + 1] = "butcher has no path to a street" end
	end
	local gone = 0
	for i, h in ipairs(houses) do
		local state, under = house_state(h)
		if state == "gone" then gone = gone + 1 end
		if under and state ~= "gone" then state = state .. " under one of ours" end
		if state ~= "gone" and state ~= "standing" then
			-- What was round it, in case a mob (a creeper on the flat world) did it.
			local near = {}
			for _, o in ipairs(core.get_objects_inside_radius(vector.add(h.minp, 4), 16)) do
				local e = o:get_luaentity()
				if e and e.name then near[#near + 1] = e.name end
			end
			log("house %d: near it %s", i, table.concat(near, ", "))
			failures[#failures + 1] = "house " .. i .. " at " .. core.pos_to_string(h.minp) .. " " .. state
		end
	end
	log("houses gone %d of %d", gone, #houses)
	local replaced = (tavern and tavern.replaced or 0) + (church and church.replaced or 0)
	if gone ~= replaced then
		failures[#failures + 1] = gone .. " houses gone, our buildings replaced " .. replaced
	end
	for i, object in ipairs(villagers) do
		local e = object:get_luaentity()
		if not e then
			failures[#failures + 1] = "v" .. i .. " unloaded"
		elseif not e._home then
			failures[#failures + 1] = "v" .. i .. " has no bed"
		elseif core.get_item_group(core.get_node(e._home).name, "bed") == 0 then
			failures[#failures + 1] = "v" .. i .. "'s bed at " .. core.pos_to_string(e._home) .. " is gone"
		end
	end
	-- Staffed: Mineclonia's job search finds the smoker we placed (its search cache told,
	-- mineclonia_buildings.lua), and keeper.lua gives the jukebox to an unemployed villager.
	local function find(name, at)
		if not at then return nil end
		local fx, fz = layout.footprint(layout.BUILDINGS[name].size, at.rotation)
		return core.find_nodes_in_area(at.pos, vector.new(at.pos.x + fx - 1, at.pos.y + 6, at.pos.z + fz - 1),
			{name == "tavern" and "mcl_jukebox:jukebox" or "mcl_smoker:smoker"})[1]
	end
	local smoker, jukebox = find("butcher", butcher), find("tavern", tavern)
	local butcher_at, keeper_at
	for i, object in ipairs(villagers) do
		local e = object:get_luaentity()
		if e and smoker and e._job_site and vector.equals(e._job_site, smoker) then butcher_at = i end
		if e and jukebox and e._villages_keeper and e._jobsite and vector.equals(e._jobsite, jukebox) then keeper_at = i end
	end
	log("smoker %s taken by %s; jukebox %s kept by %s", smoker and core.pos_to_string(smoker) or "-",
		butcher_at and ("v" .. butcher_at) or "nobody", jukebox and core.pos_to_string(jukebox) or "-",
		keeper_at and ("v" .. keeper_at) or "nobody")
	if butcher and not butcher_at then failures[#failures + 1] = "nobody took the butcher's smoker" end
	if tavern and not keeper_at then failures[#failures + 1] = "nobody keeps the tavern's jukebox" end
	if not reloaded then
		failures[#failures + 1] = "no keeper to reload"
	else
		local e = villagers[reloaded.i]:get_luaentity()
		if not e or e._id ~= reloaded.id then failures[#failures + 1] = "the reloaded keeper lost its _id" end
		if keeper_at ~= reloaded.i then failures[#failures + 1] = "the reloaded keeper lost its jukebox" end
	end
	for _, message in ipairs(errors) do failures[#failures + 1] = "error: " .. message:sub(1, 120) end
	log(#failures == 0 and "PASS" or "FAIL " .. table.concat(failures, "; "))
	out:close()
	core.request_shutdown()
end

local clock, phase, next_report = 0, "load", 0
core.register_globalstep(function(dtime)
	clock = clock + dtime
	if phase == "load" then
		-- Every block generated before building: one generated later overwrites what was set
		-- in it (a far house came out partly built, 2 runs of 6).
		for x = -64, 48, 16 do for z = -64, 48, 16 do
			core.forceload_block(vector.new(x, G, z), true)
		end end
		phase = "emerging"
		core.emerge_area(vector.new(-64, G - 16, -64), vector.new(63, G + 31, 63), function(_, _, remaining)
			if remaining == 0 then phase = "emerged" end
		end)
		return
	end
	if phase == "emerged" and clock >= 5 then
		build()
		phase = "run"
		return
	end
	if phase ~= "run" then return end
	if clock >= next_report then
		next_report = clock + 15
		for i, object in ipairs(villagers) do
			local e = object:get_luaentity()
			if e then
				log("%4.0f v%d %s bell %s home %s", clock, i, core.pos_to_string(vector.round(object:get_pos())),
					e._bell and core.pos_to_string(e._bell) or "-", e._home and core.pos_to_string(e._home) or "-")
			end
		end
	end
	-- The keeper saved and made again, as a restart does: it must come back with its _id and
	-- its jukebox (mineclonia_claims.lua), not as a butcher Mineclonia sends to the smoker.
	if not reloaded and clock >= RUN - 40 then
		for i, object in ipairs(villagers) do
			local e = object:get_luaentity()
			if e and e._villages_keeper and e._jobsite then
				reloaded = {i = i, id = e._id}
				local pos, data = object:get_pos(), e:get_staticdata()
				e.relinquish_pois = function() end
				object:remove()
				villagers[i] = core.add_entity(pos, "mobs_mc:villager", data)
				log("%4.0f reloaded the keeper v%d", clock, i)
				break
			end
		end
	end
	if clock >= RUN then
		phase = "done"
		finish()
	end
end)

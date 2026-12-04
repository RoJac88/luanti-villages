-- Villagers under the mod in Mineclonia (tools/lv_mineclonia/run.sh, docs/mineclonia-port.md).
-- Lists the item names the mod uses that Mineclonia lacks after its aliases, builds a small
-- village on a fenced stone platform (4 beds, 4 job blocks, a bell), adds 4 villagers and writes
-- what each is doing every 15 s to <world>/mineclonia.log. Then PASS, or FAIL and why:
-- each must claim a bed and a job block, and walk at least WALK nodes in all, and every
-- gopath call Mineclonia's own AI makes must reach Mineclonia's pathfinder, not this mod's
-- planner (game.native_gopath). And a trip of this mod's own (gopath with a callback, as
-- the farmer's or the tavern's) must arrive: from TRIP_AT, villager 1 is sent round a wall,
-- through a gap at its end, to TRIP_TARGET, and must get there within TRIP_SECONDS; told
-- it arrived anywhere else, it fails. Past the gap the ground rises a full block from a
-- grass path (15/16 high), a 1 1/16 step only a jump clears: Mineclonia's jump, not
-- VoxeLibre's (init.lua keeps Mineclonia's jump_height). And each must have the mod's view
-- of its claims (mineclonia_claims.lua): an `_id`, `_bed` and `_jobsite` matching
-- Mineclonia's `_home` and `_job_site`, and the claim mark on both nodes; and villager 2,
-- saved and made again at RELOAD_AT as an unloaded block would, keeps its `_id`,
-- profession, trades and home. And the mod finds the village by its bell once
-- (mineclonia_village.lua): one "found by its bell" line, at BELL, reload or not.
local core = minetest
-- run.sh --scenario place: our buildings placed in a village instead (place.lua).
if core.settings:get("lv_mineclonia_scenario") == "place" then
	dofile(core.get_modpath("lv_mineclonia") .. "/place.lua")
	return
end

-- run.sh --scenario stall: a market stall put up and packed away (stall.lua).
if core.settings:get("lv_mineclonia_scenario") == "stall" then
	dofile(core.get_modpath("lv_mineclonia") .. "/stall.lua")
	return
end

local RUN = tonumber(core.settings:get("lv_mineclonia_seconds")) or 150
local WALK = 24
local G = 9
local TRIP_AT, TRIP_SECONDS = 40, 60
local RELOAD_AT = 120
local WALL_X = -9
local TRIP_TARGET = vector.new(-11, G + 1, -8)
local BELL = vector.new(0, G, 10)

local out = io.open(core.get_worldpath() .. "/mineclonia.log", "w")
local function log(...)
	out:write(string.format(...), "\n")
	out:flush()
end

local native_calls, diverted = 0, 0
local pathfinder_calls = 0
-- Villages the mod found by their bell (mineclonia_village.lua), from its log line.
local found = {}

-- After living_villages' own, so outermost.
core.register_on_mods_loaded(function()
	local def = core.registered_entities["mobs_mc:villager"]
	local internal = mcl_mobs.mob_class.gopath_internal
	mcl_mobs.mob_class.gopath_internal = function(self, ...)
		if self.name == "mobs_mc:villager" then pathfinder_calls = pathfinder_calls + 1 end
		return internal(self, ...)
	end
	local gopath = def.gopath
	def.gopath = function(self, target, arg2, arg3, ...)
		local t = type(arg2)
		if t == "function" or t == "table" or arg3 == true then return gopath(self, target, arg2, arg3, ...) end
		native_calls = native_calls + 1
		local before = pathfinder_calls
		local result = gopath(self, target, arg2, arg3, ...)
		if pathfinder_calls == before then diverted = diverted + 1 end
		return result
	end
	local core_log = core.log
	core.log = function(level, message, ...)
		local bell = type(message) == "string" and message:match("Mineclonia village found by its bell at (%(.-%))")
		if bell then found[#found + 1] = bell end
		return core_log(level, message, ...)
	end
end)

core.register_on_mods_loaded(function()
	local missing = {}
	local list = io.open(core.get_worldpath() .. "/names.txt")
	if list then
		for name in list:lines() do
			local real = core.registered_aliases[name] or name
			if not core.registered_items[real] and not core.registered_entities[name] then
				missing[#missing + 1] = name
			end
		end
		list:close()
	end
	-- Names built from a prefix ("mcl_beds:bed_" .. colour) show up here too.
	log("item names Mineclonia lacks (%d): %s", #missing, table.concat(missing, " "))
	core.after(0, function() core.set_timeofday(0.3) end)
end)

local villagers, walked, last = {}, {}, {}
local trip = {}
local reload = {}
local clock, phase, next_report = 0, "load", 0
local function build()
	for x = -12, 12 do
		for z = -12, 12 do
			core.set_node(vector.new(x, G - 1, z), {name = "mcl_core:stone"})
			for y = G, G + 4 do core.set_node(vector.new(x, y, z), {name = "air"}) end
		end
	end
	-- A fence of stone round the edge, 3 high, keeps them on the platform and loaded.
	for i = -13, 13 do
		for y = G, G + 2 do
			for _, p in ipairs({{i, -13}, {i, 13}, {-13, i}, {13, i}}) do
				core.set_node(vector.new(p[1], y, p[2]), {name = "mcl_core:stone"})
			end
		end
	end
	for i = 0, 3 do
		local z = -6 + i * 4
		core.set_node(vector.new(-6, G, z), {name = "mcl_beds:bed_red_bottom", param2 = 1})
		core.set_node(vector.new(-5, G, z), {name = "mcl_beds:bed_red_top", param2 = 1})
	end
	local jobs = {"mcl_composters:composter", "mcl_lectern:lectern", "mcl_fletching_table:fletching_table", "mcl_smoker:smoker"}
	for i, name in ipairs(jobs) do core.set_node(vector.new(6, G, -6 + (i - 1) * 4), {name = name}) end
	core.set_node(BELL, {name = "mcl_bells:bell"})
	-- The trip's wall: from one edge to a two-node gap at the other.
	for z = -12, 9 do
		for y = G, G + 2 do core.set_node(vector.new(WALL_X, y, z), {name = "mcl_core:stone"}) end
	end
	-- Past the gap: grass path in it, then ground one full block up.
	for z = 10, 12 do
		for x = WALL_X, WALL_X + 1 do core.set_node(vector.new(x, G - 1, z), {name = "mcl_core:grass_path"}) end
	end
	for x = -12, WALL_X - 1 do
		for z = -12, 12 do core.set_node(vector.new(x, G, z), {name = "mcl_core:stone"}) end
	end
	for i = 1, 4 do
		villagers[i] = core.add_entity(vector.new(-2 + i, G + 0.5, 0), "mobs_mc:villager")
		walked[i] = 0
	end
end

local function where(pos) return pos and core.pos_to_string(vector.round(pos)) or "-" end

local function report(clock)
	for i, object in ipairs(villagers) do
		local e = object:get_luaentity()
		if e then
			local route, failure = e._villages_goto_route, e._villages_last_walk_failure
			log("%4.0f v%d %s %s %s %s home %s job %s bell %s activity %s%s%s", clock, i, tostring(e._id and e._id:sub(1, 8)), where(object:get_pos()),
				tostring(e._profession), tostring(e._schedule_name), where(e._home), where(e._job_site), where(e._bell),
				tostring(e._active_activity), route and " route " .. tostring(route.status) or "",
				failure and " last walk failure: " .. tostring(failure.reason) or "")
		else
			log("%4.0f v%d unloaded", clock, i)
		end
	end
end

local function same(a, b) return a and b and a.x == b.x and a.y == b.y and a.z == b.z end

-- What is wrong with a villager's claims as the mod reads them, or nil.
local function claims_problem(e)
	if not e._id then return "no _id" end
	if not same(e._bed, e._home) then return "_bed " .. where(e._bed) .. " is not _home " .. where(e._home) end
	if not same(e._jobsite, e._job_site) then return "_jobsite " .. where(e._jobsite) .. " is not _job_site " .. where(e._job_site) end
	for _, pos in ipairs({e._bed, e._jobsite}) do
		if core.get_meta(pos):get_string("villager") ~= e._id then return "no claim mark at " .. where(pos) end
	end
end

-- Villager 2 saved and made again, as an unloaded block would.
local function reload_step()
	if reload.done or clock < RELOAD_AT then return end
	reload.done = true
	local object = villagers[2]
	local e = object and object:get_luaentity()
	if not e then reload.failed = "v2 not loaded" return end
	local before = {id = e._id, profession = e._profession, home = e._home, trades = type(e._trades) == "table" and #e._trades or -1}
	local pos, data = object:get_pos(), e:get_staticdata()
	-- An unload deactivates without removal, which keeps Mineclonia's claims; remove() is a
	-- removal, after which it lets them go (villager:on_deactivate).
	e.relinquish_pois = function() end
	object:remove()
	local again = core.add_entity(pos, "mobs_mc:villager", data)
	local a = again and again:get_luaentity()
	if not a then reload.failed = "not made again" return end
	villagers[2], last[2] = again, again:get_pos()
	local trades = type(a._trades) == "table" and #a._trades or -1
	local problems = {}
	if a._id ~= before.id then problems[#problems + 1] = "_id " .. tostring(before.id) .. " became " .. tostring(a._id) end
	if a._profession ~= before.profession then problems[#problems + 1] = "profession " .. tostring(a._profession) end
	if not same(a._home, before.home) then problems[#problems + 1] = "home " .. where(a._home) end
	if trades ~= before.trades then problems[#problems + 1] = "trades " .. before.trades .. " became " .. trades end
	-- v3 with what this mod keeps the VoxeLibre way (keeper.lua's trades, production.lua's
	-- tier), which Mineclonia's load once took for an old villager and wiped the _id of.
	local third = villagers[3] and villagers[3]:get_luaentity()
	if third then
		third._trades, third._max_trade_tier = core.serialize({{tier = 1}}), 2
		local id3, pos3, data3 = third._id, villagers[3]:get_pos(), third:get_staticdata()
		third.relinquish_pois = function() end
		villagers[3]:remove()
		local again3 = core.add_entity(pos3, "mobs_mc:villager", data3)
		local b = again3 and again3:get_luaentity()
		if not b then
			problems[#problems + 1] = "v3 not made again"
		else
			villagers[3], last[3] = again3, again3:get_pos()
			if b._id ~= id3 then problems[#problems + 1] = "v3 (VoxeLibre trades) _id " .. tostring(id3) .. " became " .. tostring(b._id) end
			-- The tier comes back; the VoxeLibre trades do not (Mineclonia's own empty list).
			if type(b._trades) ~= "table" or b._max_trade_tier ~= 2 then
				problems[#problems + 1] = "v3 trades " .. type(b._trades) .. " tier " .. tostring(b._max_trade_tier)
			end
		end
	end
	reload.failed = #problems > 0 and table.concat(problems, ", ") or nil
	log("%4.0f reload: v2 %s %s", clock, tostring(a._id), reload.failed or "kept its _id, profession, trades and home; v3 its _id and tier")
end

-- Professions Mineclonia lacks (mineclonia_professions.lua): with bread at their feet its
-- item pickup asserted on them and stopped the server; a builder saved and loaded again
-- went through its post_load_staticdata.
local STRANGERS_AT = 20
local strangers = {}
local function strangers_step()
	if strangers.done or clock < STRANGERS_AT then return end
	strangers.done = true
	for i, profession in ipairs({"unemployed", "builder"}) do
		local pos = vector.new(-8 + 2 * i, G + 0.5, 6)
		local object = core.add_entity(pos, "mobs_mc:villager")
		local e = object and object:get_luaentity()
		if e then
			e._profession = profession
			if profession == "builder" then
				local data = e:get_staticdata()
				object:remove()
				object = core.add_entity(pos, "mobs_mc:villager", data)
			end
			strangers[i] = {object = object, profession = profession}
			core.add_item(vector.offset(pos, 1, 0, 0), "mcl_farming:bread 2")
			core.add_item(vector.offset(pos, 0, 0, 1), "mcl_core:emerald")
		end
	end
	log("%4.0f strangers: an unemployed villager and a builder, bread at their feet", clock)
end

local function verdict()
	local failures, distances = {}, {}
	for i in ipairs(villagers) do distances[i] = string.format("%.0f", walked[i]) end
	log("walked %s", table.concat(distances, " "))
	log("Mineclonia's gopath calls %d, kept from its pathfinder %d", native_calls, diverted)
	if not trip.arrived then failures[#failures + 1] = "trip: " .. (trip.failed or "never arrived") end
	if not reload.done or reload.failed then failures[#failures + 1] = "reload: " .. (reload.failed or "not run") end
	for i, stranger in ipairs(strangers) do
		local e = stranger.object and stranger.object:get_luaentity()
		local profession = e and e._profession
		if profession ~= stranger.profession then
			failures[#failures + 1] = "stranger " .. i .. " " .. stranger.profession .. " became " .. tostring(profession)
		end
	end
	if not strangers.done or #strangers < 2 then failures[#failures + 1] = "strangers not made" end
	if diverted > 0 then failures[#failures + 1] = diverted .. " gopath calls diverted" end
	log("villages found: %d %s", #found, table.concat(found, " "))
	if #found ~= 1 or found[1] ~= core.pos_to_string(BELL) then
		failures[#failures + 1] = "villages found " .. #found .. " (want one, at the bell " .. core.pos_to_string(BELL) .. ")"
	end
	for i, object in ipairs(villagers) do
		local e = object:get_luaentity()
		if not e then
			failures[#failures + 1] = "v" .. i .. " unloaded"
		else
			if not e._home then failures[#failures + 1] = "v" .. i .. " no bed" end
			-- A nitwit (Mineclonia makes some at random) never takes a job.
			if not e._job_site and e._profession ~= "nitwit" then failures[#failures + 1] = "v" .. i .. " no job block" end
			if walked[i] < WALK then failures[#failures + 1] = string.format("v%d walked %.0f", i, walked[i]) end
			local problem = e._home and e._job_site and claims_problem(e)
			if problem then failures[#failures + 1] = "v" .. i .. " " .. problem end
		end
	end
	log(#failures == 0 and "PASS" or "FAIL " .. table.concat(failures, "; "))
	out:close()
	core.request_shutdown()
end

-- This mod's own trip for villager 1, asked again every 5 s until a walk starts.
local function trip_step()
	if clock < TRIP_AT or trip.arrived or trip.failed then return end
	local e = villagers[1] and villagers[1]:get_luaentity()
	if not e then return end
	if trip.started and clock - trip.started > TRIP_SECONDS then
		trip.failed = "did not arrive in " .. TRIP_SECONDS .. " s"
		log("%4.0f trip: %s", clock, trip.failed)
		return
	end
	if trip.walking or (trip.asked and clock - trip.asked < 5) then return end
	trip.asked = clock
	local started = e:gopath(TRIP_TARGET, function()
		local pos = villagers[1]:get_pos()
		if pos and pos.y > G and vector.distance(vector.new(pos.x, TRIP_TARGET.y, pos.z), TRIP_TARGET) <= 1.5 then
			trip.arrived = clock
		else
			trip.failed = "told it arrived at " .. where(pos)
		end
		log("%4.0f trip: arrived at %s", clock, where(pos))
	end, true)
	if started then
		trip.walking = true
		trip.started = trip.started or clock
		log("%4.0f trip: started from %s", clock, where(villagers[1]:get_pos()))
	end
end

core.register_globalstep(function(dtime)
	clock = clock + dtime
	if phase == "load" then
		for x = -16, 16, 16 do for y = -16, 16, 16 do for z = -16, 16, 16 do
			core.forceload_block(vector.new(x, y, z), true)
		end end end
		if clock < 5 or not core.get_node_or_nil(vector.new(0, G, 0)) then return end
		build()
		phase, next_report = "run", clock + 10
		return
	end
	if phase ~= "run" then return end
	for i, object in ipairs(villagers) do
		local pos = object:get_pos()
		if pos then
			if last[i] then walked[i] = walked[i] + vector.distance(last[i], pos) end
			last[i] = pos
		end
	end
	trip_step()
	reload_step()
	strangers_step()
	-- A walk given up is planned again by navigation.lua; one dropped altogether is asked again.
	local e = villagers[1] and villagers[1]:get_luaentity()
	if trip.walking and not trip.arrived and e and not e._villages_goto_route then trip.walking = nil end
	if clock >= next_report then
		report(clock)
		next_report = clock + 15
	end
	if clock > RUN then
		phase = "done"
		verdict()
	end
end)

-- Villagers under the mod in Mineclonia (tools/lv_mineclonia/run.sh, docs/mineclonia-port.md).
-- Lists the item names the mod uses that Mineclonia lacks after its aliases, builds a small
-- village on a stone platform (4 beds, 4 job blocks, a bell), adds 4 villagers and writes
-- what each is doing every 15 s to <world>/mineclonia.log. Then PASS, or FAIL and why:
-- each must claim a bed and a job block, and walk at least WALK nodes in all, and every
-- gopath call Mineclonia's own AI makes must reach Mineclonia's pathfinder, not this mod's
-- planner (game.native_gopath).
local core = minetest

local RUN = tonumber(core.settings:get("lv_mineclonia_seconds")) or 150
local WALK = 24
local G = 9

local out = io.open(core.get_worldpath() .. "/mineclonia.log", "w")
local function log(...)
	out:write(string.format(...), "\n")
	out:flush()
end

local native_calls, diverted = 0, 0
local pathfinder_calls = 0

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
local function build()
	for x = -12, 12 do
		for z = -12, 12 do
			core.set_node(vector.new(x, G - 1, z), {name = "mcl_core:stone"})
			for y = G, G + 4 do core.set_node(vector.new(x, y, z), {name = "air"}) end
		end
	end
	for i = 0, 3 do
		local z = -6 + i * 4
		core.set_node(vector.new(-6, G, z), {name = "mcl_beds:bed_red_bottom", param2 = 1})
		core.set_node(vector.new(-5, G, z), {name = "mcl_beds:bed_red_top", param2 = 1})
	end
	local jobs = {"mcl_composters:composter", "mcl_lectern:lectern", "mcl_fletching_table:fletching_table", "mcl_smoker:smoker"}
	for i, name in ipairs(jobs) do core.set_node(vector.new(6, G, -6 + (i - 1) * 4), {name = name}) end
	core.set_node(vector.new(0, G, 10), {name = "mcl_bells:bell"})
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
			log("%4.0f v%d %s %s %s home %s job %s activity %s", clock, i, where(object:get_pos()),
				tostring(e._profession), tostring(e._schedule_name), where(e._home), where(e._job_site),
				tostring(e._active_activity))
		else
			log("%4.0f v%d unloaded", clock, i)
		end
	end
end

local function verdict()
	local failures, distances = {}, {}
	for i in ipairs(villagers) do distances[i] = string.format("%.0f", walked[i]) end
	log("walked %s", table.concat(distances, " "))
	log("Mineclonia's gopath calls %d, kept from its pathfinder %d", native_calls, diverted)
	if diverted > 0 then failures[#failures + 1] = diverted .. " gopath calls diverted" end
	for i, object in ipairs(villagers) do
		local e = object:get_luaentity()
		if not e then
			failures[#failures + 1] = "v" .. i .. " unloaded"
		else
			if not e._home then failures[#failures + 1] = "v" .. i .. " no bed" end
			if not e._job_site then failures[#failures + 1] = "v" .. i .. " no job block" end
			if walked[i] < WALK then failures[#failures + 1] = string.format("v%d walked %.0f", i, walked[i]) end
		end
	end
	log(#failures == 0 and "PASS" or "FAIL " .. table.concat(failures, "; "))
	out:close()
	core.request_shutdown()
end

local clock, phase, next_report = 0, "load", 0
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
	if clock >= next_report then
		report(clock)
		next_report = clock + 15
	end
	if clock > RUN then
		phase = "done"
		verdict()
	end
end)

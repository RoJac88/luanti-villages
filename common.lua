-- Shared, side-effect-free helpers used by villager behavior and diagnostics.
local core = minetest
local workstation_nodes = {
	["mcl_composters:composter"] = true,
	["mcl_barrels:barrel_closed"] = true,
	["mcl_fletching_table:fletching_table"] = true,
	["mcl_loom:loom"] = true,
	["mcl_lectern:lectern"] = true,
	["mcl_cartography_table:cartography_table"] = true,
	["mcl_blast_furnace:blast_furnace"] = true,
	["mcl_smoker:smoker"] = true,
	["mcl_grindstone:grindstone"] = true,
	["mcl_smithing_table:table"] = true,
	["mcl_brewing:stand_000"] = true,
	["mcl_stonecutter:stonecutter"] = true,
}
local FARM_JOB_MIN_RADIUS = 48
local FARM_JOB_MAX_RADIUS = 120
local FARM_JOB_HEIGHT = 24
local FISHING_POND_BATCH_CAP = 64
local FISHING_POND_TOTAL_CAP = 128
local FISHING_POND_SEARCH_CAP = 512

-- Used when a villager who has already traded loses a jobsite: it may seek
-- only a replacement for its existing profession.
local workstation_professions = {
	["mcl_composters:composter"] = "farmer",
	["mcl_barrels:barrel_closed"] = "fisherman",
	["mcl_fletching_table:fletching_table"] = "fletcher",
	["mcl_loom:loom"] = "shepherd",
	["mcl_lectern:lectern"] = "librarian",
	["mcl_cartography_table:cartography_table"] = "cartographer",
	["mcl_blast_furnace:blast_furnace"] = "armorer",
	["mcl_smoker:smoker"] = "butcher",
	["mcl_grindstone:grindstone"] = "weapon_smith",
	["mcl_smithing_table:table"] = "tool_smith",
	["mcl_brewing:stand_000"] = "cleric",
	["mcl_stonecutter:stonecutter"] = "mason",
}
local workstation_search_node_names = {"group:cauldron"}
for name in pairs(workstation_nodes) do table.insert(workstation_search_node_names, name) end

-- A composter's fill levels are separate nodes, swapped in with its metadata, so
-- the villager's claim stays on them and they are still its jobsite. They come
-- after the search list on purpose: vanilla's employ takes only the empty node,
-- so a villager sent to a filled, free composter could never claim it.
local composter_fill_nodes = {["mcl_composters:composter_ready"] = true}
for level = 1, 7 do composter_fill_nodes["mcl_composters:composter_" .. level] = true end
for name in pairs(composter_fill_nodes) do
	workstation_nodes[name] = true
	workstation_professions[name] = "farmer"
end

local cells = dofile(core.get_modpath("living_villages") .. "/cells.lua")
-- mcl_mobs/physics.lua: feet_pos = pos + (-collisionbox[2]) + 0.25.
local FEET_OFFSET = 0.01 + 0.25
local HEIGHT_NODES = cells.HEIGHT_NODES

local function round(value)
	return math.floor(value + 0.5)
end

-- The villager day (#22), in game ticks (1000 ticks = 1 game hour). Every
-- stage runs from its start until the next stage's start, wrapping at
-- midnight. These tables drive both this mod's own time checks and the
-- get_activity wrapper handed to VoxeLibre below. Tavern keepers (#15) open
-- before dinner and close up after the last guest, so they sleep last.
local SCHEDULE = {
	{start = 5500, stage = "putter"},
	{start = 7000, stage = "work"},
	{start = 15500, stage = "tavern"},
	{start = 17500, stage = "home"},
	{start = 18500, stage = "sleep"},
}
-- The keeper's staff stage starts half an hour before its guests (ticket 51): from 14000
-- it stood an hour and a half at an empty bar that it could have spent buying.
local KEEPER_SCHEDULE = {
	{start = 7000, stage = "putter"},
	{start = 8000, stage = "free"},
	{start = 15000, stage = "staff"},
	{start = 18500, stage = "home"},
	{start = 19000, stage = "sleep"},
}

-- Holidays (#124) fall on every full moon and new moon, every 4 days. The
-- holiday tables apply instead of the two above and share their wrap at
-- midnight. "church" is the villagers' service and "pulpit" and "service" the
-- cleric's; "social" (#327) is the quarter hour after the service, when they
-- stay about the church; "bell" runs from then until tavern time, for the
-- holiday gathering (and market days, #281).
local HOLIDAY_SCHEDULE = {
	{start = 5500, stage = "putter"},
	{start = 7000, stage = "church"},
	{start = 10250, stage = "social"},
	{start = 10500, stage = "bell"},
	{start = 15000, stage = "tavern"},
	{start = 17500, stage = "home"},
	{start = 18500, stage = "sleep"},
}
local HOLIDAY_CLERIC_SCHEDULE = {
	{start = 5500, stage = "pulpit"},
	{start = 7000, stage = "service"},
	{start = 10250, stage = "social"},
	{start = 10500, stage = "bell"},
	{start = 15000, stage = "tavern"},
	{start = 17500, stage = "home"},
	{start = 18500, stage = "sleep"},
}
-- The alchemist (alchemist.lua, ticket 20) goes to neither the tavern nor the church: it
-- works through those hours, and meets the village at the morning bell and the holiday bell.
local ALCHEMIST_SCHEDULE = {
	{start = 5500, stage = "putter"},
	{start = 7000, stage = "work"},
	{start = 17500, stage = "home"},
	{start = 18500, stage = "sleep"},
}
local HOLIDAY_ALCHEMIST_SCHEDULE = {
	{start = 5500, stage = "putter"},
	{start = 7000, stage = "work"},
	{start = 10500, stage = "bell"},
	{start = 15000, stage = "work"},
	{start = 17500, stage = "home"},
	{start = 18500, stage = "sleep"},
}
local HOLIDAY_KEEPER_SCHEDULE = {
	{start = 7000, stage = "putter"},
	{start = 8000, stage = "free"},
	{start = 14500, stage = "staff"},
	{start = 18500, stage = "home"},
	{start = 19000, stage = "sleep"},
}

-- A test can make one day a holiday or a working day (`/living_villages_market`,
-- market_test.lua): the setting living_villages_holiday_override is "<day>:holiday" or
-- "<day>:work", set at run time only, and every module's copy of this file reads it.
local function overridden(day)
	local value = core.settings and core.settings:get("living_villages_holiday_override")
	if not value or value == "" or not day then return nil end
	local at, kind = value:match("^(%d+):(%a+)$")
	if tonumber(at) ~= day then return nil end
	return kind == "holiday"
end

-- mcl_moon advances the phase at midday, so a day's morning reads one phase
-- behind its evening. The evening's phase stands for the whole day, which keeps
-- the church morning and the bell afternoon on the same holiday.
local function is_holiday(days_ahead)
	days_ahead = days_ahead or 0
	local forced = overridden(core.get_day_count and core.get_day_count() + days_ahead)
	if forced ~= nil then return forced end
	if mcl_moon and mcl_moon.get_moon_phase then
		local phase = mcl_moon.get_moon_phase()
		if core.get_timeofday() <= 0.5 then phase = phase + 1 end
		return (phase + days_ahead) % 4 == 0
	end
	return core.get_day_count and (core.get_day_count() + days_ahead) % 4 == 0 or false
end

-- The day of the week (ticket 48): a holiday is Sunday, so a week runs from one to the
-- next, four days, read from the moon as is_holiday reads it. 1 is Sunday, then
-- WEEKDAYS' order. A forced holiday is Sunday and a forced working day never is.
local WEEKDAYS = {"Sunday", "Plowday", "Forgeday", "Hearthday"}
local function day_of_week(days_ahead)
	days_ahead = days_ahead or 0
	local index
	if mcl_moon and mcl_moon.get_moon_phase then
		local phase = mcl_moon.get_moon_phase()
		if core.get_timeofday() <= 0.5 then phase = phase + 1 end
		index = (phase + days_ahead) % 4
	else
		index = core.get_day_count and (core.get_day_count() + days_ahead) % 4 or 1
	end
	local forced = overridden(core.get_day_count and core.get_day_count() + days_ahead)
	if forced == true then index = 0 elseif forced == false and index == 0 then index = 1 end
	return index + 1, WEEKDAYS[index + 1]
end

local function is_thunder()
	return mcl_weather and mcl_weather.get_weather
		and mcl_weather.get_weather() == "thunder" or false
end

-- tod is core.get_timeofday()'s 0..1 fraction; omit it for the current time.
-- villager picks that villager's own timetable; omit it for the common one.
-- A thunderstorm sends everyone to bed at any hour.
local function schedule_of(villager, holiday)
	if villager and villager._villages_alchemist then
		return holiday and HOLIDAY_ALCHEMIST_SCHEDULE or ALCHEMIST_SCHEDULE
	end
	if holiday then
		if villager and villager._villages_keeper then return HOLIDAY_KEEPER_SCHEDULE end
		if villager and villager._profession == "cleric" then return HOLIDAY_CLERIC_SCHEDULE end
		return HOLIDAY_SCHEDULE
	end
	if villager and villager._villages_keeper then return KEEPER_SCHEDULE end
	return SCHEDULE
end

-- A starving villager (possessions.lua's `_villages_starving`) stops work here, about a
-- third of its working day early, and putters about until tavern time.
local STARVING_WORK_END = 12500

-- Thunder and a holiday are the same for every villager at one moment, and reading them
-- (the override setting, the moon, the weather) is most of a stage's cost; every villager
-- asks for its stage many times a step (profile.lua, 2026-11-19). Kept for one server
-- step: the uptime moves on every step, frozen time of day or not. Without it (tests) they
-- are read each time.
local world_now = {}

local function world_state()
	local uptime = core.get_server_uptime and core.get_server_uptime()
	if uptime == nil or world_now.uptime ~= uptime then
		world_now.uptime = uptime
		world_now.tod = core.get_timeofday()
		world_now.thunder = is_thunder()
		world_now.holiday = is_holiday()
	end
	return world_now
end

local function stage_at(tod, villager)
	local world = world_state()
	if world.thunder then return "sleep" end
	local schedule = schedule_of(villager, world.holiday)
	local ticks = ((tod or world.tod) * 24000) % 24000
	local stage = schedule[#schedule].stage
	for _, entry in ipairs(schedule) do
		if ticks < entry.start then break end
		stage = entry.stage
	end
	if stage == "work" and villager and villager._villages_starving and ticks >= STARVING_WORK_END then
		return "putter"
	end
	-- A villager with no tavern tonight, or too late to reach it, goes
	-- straight Home instead (#22); tavern.lua marks the day.
	if stage == "tavern" and villager and core.get_day_count
		and villager._villages_skip_tavern == core.get_day_count() then
		return "home"
	end
	return stage
end

local WORK_STAGES = {work = true, staff = true}
local MAX_DAYS_BACK = 1000

-- How many of the last `seconds` of game time fell in the villager's work stages, from the
-- clock alone: each day's own timetable, holiday or not, counted back from the time of day
-- now. Thunder is left out, and so is a night skipped in bed, which game time never saw.
-- Ticks of work in an ordinary (not holiday) day of the villager's timetable.
local function work_day_ticks(villager)
	local schedule, total = schedule_of(villager, false), 0
	for i, entry in ipairs(schedule) do
		if WORK_STAGES[entry.stage] then
			local stops = schedule[i + 1] and schedule[i + 1].start or 24000 + schedule[1].start
			total = total + stops - entry.start
		end
	end
	return total
end

local function work_seconds(seconds, villager)
	local speed = tonumber(core.settings and core.settings:get("time_speed")) or 72
	if not seconds or seconds <= 0 or speed <= 0 then return 0 end
	local per_second = 24000 * speed / 86400
	local span = seconds * per_second
	local finish = ((core.get_timeofday() * 24000) % 24000)
	local total, day = 0, 0
	while span > 0 and day > -MAX_DAYS_BACK do
		local start = math.max(0, finish - span)
		local schedule = schedule_of(villager, is_holiday(day))
		-- Each stage runs to the next one's start; the last wraps round to the first's.
		for i, entry in ipairs(schedule) do
			if WORK_STAGES[entry.stage] then
				local stops = schedule[i + 1] and schedule[i + 1].start or 24000
				total = total + math.max(0, math.min(finish, stops) - math.max(start, entry.start))
				if not schedule[i + 1] then
					total = total + math.max(0, math.min(finish, schedule[1].start) - start)
				end
			end
		end
		span = span - (finish - start)
		finish, day = 24000, day - 1
	end
	return total / per_second
end

-- What VoxeLibre's do_activity (mobs_mc/villager.lua) should do in each
-- stage. It understands only "work", "sleep" and "gathering"; anything else
-- makes it clear self.order and leave the villager to this mod. "sleep"
-- during Home walks the villager to its bed, where is_sleep_time keeps it
-- standing until the Sleep stage lets it lie down. A keeper's "free" hours
-- are vanilla's own aimless wander, and staffing is its work at the jukebox.
local vanilla_activity = {
	putter = "putter",
	work = "work",
	tavern = "tavern",
	home = "sleep",
	sleep = "sleep",
	free = "free",
	staff = "work",
	church = "church",
	pulpit = "pulpit",
	service = "service",
	-- Vanilla's own idle hours: no order, so it leaves the villager to aimless wander
	-- (wander.lua), kept about the church by church.lua. Not "gathering", which walks to the town bell.
	social = "chill",
	bell = "bell",
}

local PULPIT = "living_villages:pulpit"
local BENCH = "living_villages:builder_block"
local ALCHEMY_STAND = "living_villages:alchemy_stand"

local function is_workstation_node(name)
	return workstation_nodes[name] or core.get_item_group(name, "cauldron") > 0
end

-- Vanilla calls get_activity() with no villager at all, so init.lua names
-- the villager whose do_activity is running around that call.
local current_villager

-- Another mover is taking a villager off a walk the follower is driving (#230): stop it
-- the way navigation.lua cancels a trip, and drop the follower's flag too. The flag outlives
-- the state, so a walk ended without it reads as a lost one later.
local function stop_walk(self)
	if self.state ~= "gowp" then return false end
	self.state = "stand"
	self._target, self.current_target, self.waypoints, self.callback_arrived = nil, nil, nil, nil
	self._villages_follow, self._villages_follow_failed = nil, nil
	self.object:set_velocity(vector.zero())
	return true
end

-- A guest sits down within reach of its chair, which ends the walk to it (#230). Clears the
-- follower's flag and ends the routes that were bound for the seat: a tavern route, and the
-- goto route if it is to the seat's approach square (church pews walk on that one). A route
-- still being planned is dropped, so its late result cannot start a walk under a seated guest.
-- The bed, job and other routes are not the seat's and are left alone.
local function end_seat_walk(self, approach)
	self._villages_follow, self._villages_follow_failed = nil, nil
	local function bound(route)
		return route and approach and route.goal and route.goal.x == math.floor(approach.x + 0.5)
			and route.goal.y == math.floor(approach.y + 0.5) and route.goal.z == math.floor(approach.z + 0.5)
	end
	local tavern = self._villages_tavern_route
	if tavern and tavern.status == "travelling" then
		self._villages_tavern_route = {status = "arrived", id = tavern.id, target = tavern.target}
	elseif tavern and tavern.status == "planning" then
		self._villages_tavern_route = nil
	end
	local walk = self._villages_goto_route
	if bound(walk) then
		if walk.status == "travelling" then
			self._villages_goto_route = {status = "arrived", id = walk.id, target = walk.target or walk.goal}
		elseif walk.status == "planning" then
			self._villages_goto_route = nil
		end
	end
end

-- Where the nodes `names` (names, not groups) are within radius (and height) of origin, as
-- find_nodes_in_area's box would say. Every villager of a gathering searches as its stage
-- begins, all in one step, and each search spans the village (profile.lua, 2026-11-19).
-- So villagers asking from the same SITE_CELL-node cell within SITE_SECONDS share one
-- search over a box wide enough for any origin in the cell; each keeps the part inside its
-- own box whose node is still there. With none left it searches again, so a site taken
-- down is replaced at once; one newly put up may wait out SITE_SECONDS. Without a game
-- clock (tests) every call searches.
local SITE_CELL, SITE_SECONDS = 16, 10
local site_searches = {}

local function find_sites(names, origin, radius, height)
	local now = core.get_gametime and core.get_gametime()
	if not now then
		return core.find_nodes_in_area(
			{x = origin.x - radius, y = origin.y - height, z = origin.z - radius},
			{x = origin.x + radius, y = origin.y + height, z = origin.z + radius}, names) or {}
	end
	local wanted = {}
	for _, name in ipairs(names) do wanted[name] = true end
	local cx, cy, cz = math.floor(origin.x / SITE_CELL), math.floor(origin.y / SITE_CELL),
		math.floor(origin.z / SITE_CELL)
	local key = table.concat(names, ",") .. "|" .. radius .. "|" .. height .. "|" .. cx .. "," .. cy .. "," .. cz
	local function search()
		for other, old in pairs(site_searches) do
			if now >= old.until_time then site_searches[other] = nil end
		end
		local fresh = {until_time = now + SITE_SECONDS, sites = core.find_nodes_in_area(
			{x = cx * SITE_CELL - radius, y = cy * SITE_CELL - height, z = cz * SITE_CELL - radius},
			{x = (cx + 1) * SITE_CELL - 1 + radius, y = (cy + 1) * SITE_CELL - 1 + height,
				z = (cz + 1) * SITE_CELL - 1 + radius}, names) or {}}
		site_searches[key] = fresh
		return fresh
	end
	local function within(sites)
		local found = {}
		for _, site in ipairs(sites) do
			if math.abs(site.x - origin.x) <= radius and math.abs(site.y - origin.y) <= height
				and math.abs(site.z - origin.z) <= radius then
				local node = core.get_node_or_nil(site)
				if node and wanted[node.name] then found[#found + 1] = {x = site.x, y = site.y, z = site.z} end
			end
		end
		return found
	end
	local cached = site_searches[key]
	if cached and now < cached.until_time then
		local found = within(cached.sites)
		if #found > 0 then return found end
	end
	return within(search().sites)
end

-- A village bell: VoxeLibre's stands on the ground; Mineclonia's also hangs from a ceiling
-- or a wall (its villages' are mostly bell_ceiling), and drops as mcl_bells:bell.
local BELLS = {"mcl_bells:bell", "mcl_bells:bell_ceiling", "mcl_bells:bell_wall"}
local BELL_NAMES = {}
for _, name in ipairs(BELLS) do BELL_NAMES[name] = true end

local M
M = {
	BELLS = BELLS,
	is_bell = function(name) return BELL_NAMES[name] == true end,
	find_sites = find_sites,
	fishing_pond_search_cap = FISHING_POND_SEARCH_CAP,
	stop_walk = stop_walk,
	end_seat_walk = end_seat_walk,
	schedule_stage = stage_at,
	is_holiday = is_holiday,
	day_of_week = day_of_week,
	WEEKDAYS = WEEKDAYS,
	work_seconds = work_seconds,
	work_day_ticks = work_day_ticks,
	-- Replacement for VoxeLibre's get_activity(tod), which villager.lua
	-- declares without `local` and looks up as a global on every call.
	-- activity_override(villager, stage), when set, may answer instead (flock.lua keeps
	-- a shepherd out among its sheep from being sent to the loom, #215).
	get_activity = function(tod)
		local stage = stage_at(tod, current_villager)
		local override = M.activity_override
		return override and current_villager and override(current_villager, stage) or vanilla_activity[stage]
	end,
	-- Runs fn(...) with get_activity answering for villager.
	as_villager = function(villager, fn, ...)
		local previous = current_villager
		current_villager = villager
		local result = fn(...)
		current_villager = previous
		return result
	end,
	-- Lying down in bed.
	is_sleep_time = function(villager) return stage_at(nil, villager) == "sleep" end,
	-- Heading to, or staying at, the claimed bed.
	is_home_time = function(villager)
		local stage = stage_at(nil, villager)
		return stage == "home" or stage == "sleep"
	end,
	-- At the jobsite: ordinary work, or a keeper staffing the tavern.
	is_work_time = function(villager)
		local stage = stage_at(nil, villager)
		return stage == "work" or stage == "staff"
	end,
	is_workstation_node = is_workstation_node,
	-- Whether the villager's _jobsite is a workstation (or a pulpit, cleric.lua, a
	-- builder's bench or an alchemist's stand) that carries its id.
	has_claimed_jobsite = function(self)
		if not self._jobsite or not self._id then return false end
		local node = core.get_node_or_nil(self._jobsite)
		if not node or not (is_workstation_node(node.name) or node.name == PULPIT or node.name == BENCH
			or node.name == ALCHEMY_STAND) then
			return false
		end
		return core.get_meta(self._jobsite):get_string("villager") == self._id
	end,
	is_composter_node = function(name)
		return name == "mcl_composters:composter" or composter_fill_nodes[name] == true
	end,
	-- Whether a farmer's current target is still somewhere to walk to. A farm trip
	-- can head for a plot, the composter, a chest or a villager, and farmer.lua looks
	-- again on arrival, so all that matters on the way is that the place is loaded.
	has_farm_target = function(self)
		return self._villages_farm_target ~= nil and core.get_node_or_nil(self._villages_farm_target) ~= nil
	end,
	-- Whether a villager's full standing box fits at pos, clear of obstructions
	-- and hazards, over a solid floor. Checked before returning a villager to a
	-- position recorded earlier, since the world can change in between and a
	-- villager left inside an opaque node suffocates to death within seconds
	-- (mcl_mobs/physics.lua's do_env_damage).
	--
	-- Every node the box touches is tested, not just the column pos falls in.
	-- A recorded exit is a continuous position rather than a node center, and
	-- the box is 0.6 nodes across (mobs_mc/villager.lua's collisionbox), so a
	-- villager standing at x = 0.4 reaches to x = 0.7 -- into a wall whose node
	-- begins at x = 0.5, while the column at x = 0 still reads as open. The
	-- floor is only required under the center column, since standing with part
	-- of the box over an edge is ordinary.
	-- With thin_ok, carpet in the villager's own cell does not count against it.
	-- Only there: carpet at head height still blocks.
	is_standing_space = function(pos, thin_ok)
		return cells.has_standing_space(pos, thin_ok)
	end,
	-- The two halves of is_standing_space, for a villager partway over a step
	-- or a kerb: its box already reaches over the next floor while its center
	-- is still over the last one.
	is_body_clear = function(pos)
		local feet = round(pos.y)
		return cells.box_is_open(pos, feet, feet + HEIGHT_NODES - 1)
	end,
	has_floor = function(pos)
		return cells.has_floor({x = round(pos.x), y = round(pos.y), z = round(pos.z)})
	end,
	-- Whether the single node at pos is one a villager's body may pass through.
	is_clear_node = function(pos)
		return cells.is_open({x = round(pos.x), y = round(pos.y), z = round(pos.z)})
	end,
	-- Whether the node layer just above a villager standing at pos is clear
	-- across its whole box. A step up is a jump that lifts the head into that
	-- layer before the villager has moved over the higher floor (#56).
	has_headroom = function(pos)
		local above = round(pos.y) + HEIGHT_NODES
		return cells.box_is_open(pos, above, above)
	end,
	-- The node a villager's feet are in. The entity position sits a hair
	-- above the floor, and below a node boundary on a lowered floor such as
	-- a grass path, so sample where mcl_mobs/physics.lua samples the feet.
	feet_node = function(pos) return round(pos.y + FEET_OFFSET) end,
	-- Whether a villager standing here is being suffocated by the node its feet
	-- are in. Mirrors the condition in mcl_mobs/physics.lua's do_env_damage,
	-- which is what actually deals the damage, so that a report from here means
	-- the villager really is dying rather than merely standing somewhere odd:
	-- a bed, a carpet or tall grass all fail this, a wall does not.
	is_suffocating = function(pos)
		-- Sample the node mcl_mobs itself samples: physics.lua takes the feet at
		-- the collision box's own base plus a quarter node, not the entity
		-- position, so rounding pos directly disagrees with it over part of
		-- every node and would report the wrong node near a boundary.
		local node = core.get_node_or_nil({
			x = round(pos.x), y = round(pos.y + FEET_OFFSET), z = round(pos.z),
		})
		local def = node and core.registered_nodes[node.name]
		if not def then return false end
		if def.walkable == false then return false end
		if def.collision_box and def.collision_box.type ~= "regular" then return false end
		if def.node_box and def.node_box.type ~= "regular" then return false end
		if core.get_item_group(node.name, "disable_suffocation") == 1 then return false end
		return core.get_item_group(node.name, "opaque") == 1, node.name
	end,
	is_surface_water = function(pos)
		local node = core.get_node_or_nil(pos)
		local def = node and core.registered_nodes[node.name]
		if not def or def.liquidtype ~= "source" then return false end
		local above = core.get_node_or_nil({x = pos.x, y = pos.y + 1, z = pos.z})
		return above ~= nil and above.name == "air"
	end,
	-- Pond connectivity includes water beneath lily pads, ice, and overhangs;
	-- those tiles count toward the pond but are not valid places to cast.
	is_pond_water = function(pos)
		local node = core.get_node_or_nil(pos)
		local def = node and core.registered_nodes[node.name]
		if not def or def.liquidtype ~= "source" then return false end
		local above = core.get_node_or_nil({x = pos.x, y = pos.y + 1, z = pos.z})
		local above_def = above and core.registered_nodes[above.name]
		return above_def ~= nil and (not above_def.liquidtype or above_def.liquidtype == "none")
	end,
	-- Daily fishing needs one contiguous 2x3 (or 3x2) rectangle. Return the
	-- reached tiles as well as the verdict so the caller can cache a complete
	-- pond. A capped search without a rectangle is unknown, not a rejection:
	-- the rectangle may be just beyond the frontier.
	measure_fishing_pond = function(start, minp, maxp, state, budget)
		local function key(p) return p.x .. ":" .. p.y .. ":" .. p.z end
		local fresh = state == nil
		state = state or {
			tiles = {[key(start)] = start}, seen = {[key(start)] = true},
			queue = {start}, head = 1, count = 1,
		}
		local tiles, seen = state.tiles, state.seen
		state.added = fresh and {start} or {}
		if state.exhausted then return tiles, nil, false, state end
		local complete = true
		local function has_block_through(tile)
			local function rectangle(x, z, width, depth)
				for dx = 0, width - 1 do
					for dz = 0, depth - 1 do
						if not tiles[(x + dx) .. ":" .. tile.y .. ":" .. (z + dz)] then return false end
					end
				end
				return true
			end
			for dx = -1, 0 do
				for dz = -2, 0 do
					if rectangle(tile.x + dx, tile.z + dz, 2, 3) then return true end
				end
			end
			for dx = -2, 0 do
				for dz = -1, 0 do
					if rectangle(tile.x + dx, tile.z + dz, 3, 2) then return true end
				end
			end
			return false
		end
		local steps = 0
		while state.queue[state.head] do
			if steps >= FISHING_POND_BATCH_CAP or steps >= (budget or math.huge)
				or state.count >= FISHING_POND_TOTAL_CAP then
				complete = false
				if state.count >= FISHING_POND_TOTAL_CAP then state.exhausted = true end
				break
			end
			local pos = state.queue[state.head]
			state.head = state.head + 1
			steps = steps + 1
			for _, offset in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
				local neighbor = {x = pos.x + offset[1], y = pos.y, z = pos.z + offset[2]}
				local nkey = key(neighbor)
				if not seen[nkey] and neighbor.x >= minp.x and neighbor.x <= maxp.x
					and neighbor.z >= minp.z and neighbor.z <= maxp.z then
					seen[nkey] = true
					if M.is_pond_water(neighbor) then
						tiles[nkey] = neighbor
						state.count = state.count + 1
						state.queue[#state.queue + 1] = neighbor
						state.added[#state.added + 1] = neighbor
						if has_block_through(neighbor) then return tiles, true, true, state end
					end
				end
			end
		end
		if complete then return tiles, false, true, state end
		return tiles, nil, false, state
	end,
	workstation_profession = function(name)
		return workstation_professions[name]
			or (core.get_item_group(name, "cauldron") > 0 and "leatherworker")
	end,
	workstation_search_nodes = function() return workstation_search_node_names end,
	-- The box an unemployed villager searches for a free job block (job_seek.lua),
	-- wider than the search for any other job. The engine refuses a box over
	-- 4096000 nodes, which the setting's limit and the shallow height keep it under.
	farm_job_box = function(pos)
		local setting = tonumber(core.settings and core.settings:get("living_villages_farm_job_radius")) or 96
		local radius = math.max(FARM_JOB_MIN_RADIUS, math.min(FARM_JOB_MAX_RADIUS, setting))
		return {x = pos.x - radius, y = pos.y - FARM_JOB_HEIGHT, z = pos.z - radius},
			{x = pos.x + radius, y = pos.y + FARM_JOB_HEIGHT, z = pos.z + radius}
	end,
	-- The morning visit to the well (well.lua) or the bell (bell_hangout.lua), #329:
	-- one of the two a day. The claim is saved with the villager, so a reload does
	-- not let it go to the other.
	morning_claimed_by_other = function(self, place)
		local claim = self._villages_morning
		local day = core.get_day_count and core.get_day_count() or 0
		return claim ~= nil and claim.day == day and claim.place ~= place
	end,
	claim_morning = function(self, place)
		self._villages_morning = {day = core.get_day_count and core.get_day_count() or 0, place = place}
	end,
}
return M

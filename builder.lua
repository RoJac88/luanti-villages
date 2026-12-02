-- The Builder: a villager who claims a bench (builder_block.lua) and adds buildings to its
-- village, from materials the player leaves in chests near the bench. VoxeLibre cannot be
-- given a new profession (see keeper.lua), so this is a role on a vanilla mason, for the
-- outfit. It has no trades: `_trades` stays nil, and a right-click opens its status window
-- (builder_status.lua) in place of vanilla's handler. So it counts as untraded, and
-- vanilla's validate_jobsite makes it unemployed the moment its bench goes.
--
-- What it builds next is what the village needs most (builder_needs.lua): houses when no bed
-- is free, a greenhouse when it goes hungry, a tavern, bell or church near beds out of reach
-- of one, the building of the worst economic gap, a workplace for the unemployed, and with
-- nothing pressing the stock mix (village_census.lua). The gap is read from this Builder's
-- market news and the villagers loaded near the bench (economy_report.lua, M.economy).
--
-- Waiting for materials, it posts what it lacks and buys it from villagers on trade trips
-- (builder_market.lua, trade_trips.lua), with its own emeralds and any left in its chests.
--
-- The project is kept in the bench's meta, not on the villager, so that whoever claims the
-- bench next carries on. What is built so far is not kept at all: building_template.lua
-- reads it from the world.
--
--   choosing -> finding_site <-> no_site
--                    |
--                    v
--            requires_materials <-> collecting <-> building
--                                        |             |
--                                     blocked <--------+
--                                                      v
--                                     returning -> choosing
--
-- It looks again at what the village needs (`reconsider`) every RECONSIDER_SECONDS while
-- nothing of its project is built: one the village no longer needs most is dropped and the
-- next chosen, and one it still needs takes the current reason. In LongTown (2026-11-29) a
-- greenhouse chosen while villagers went hungry was still its project, and "hungry" its
-- reason, 80 days later with no one hungry: each time its site went bad (11 times) it found
-- another for the same greenhouse. A player's order is never dropped this way.
-- A project whose own need still holds (builder_needs.holds) stays unless a need that comes
-- before it now leads, and a need whose site search failed in the last SITE_FAILED_SECONDS
-- is passed over. There, after one death freed a bed, a small house was dropped for a tavern
-- no site could be found for, then a church, then a greenhouse, and taken up again 35 minutes
-- later when the bed was filled.
--
-- Like a farmer, it works out of range of vanilla's commute: while it has work to do
-- activity_override answers for it, and its trips use the farm trip's fields, which
-- navigation.lua and the modules that leave a working villager alone already know.
local core = minetest
local common = dofile(core.get_modpath("living_villages") .. "/common.lua")
local game = dofile(core.get_modpath("living_villages") .. "/game.lua")
local census = dofile(core.get_modpath("living_villages") .. "/village_census.lua")
local economy_clock = dofile(core.get_modpath("living_villages") .. "/economy_clock.lua")
local economy_report = dofile(core.get_modpath("living_villages") .. "/economy_report.lua")
local needs = dofile(core.get_modpath("living_villages") .. "/builder_needs.lua")
local food = dofile(core.get_modpath("living_villages") .. "/food.lua")
local market = dofile(core.get_modpath("living_villages") .. "/builder_market.lua")
local roles = dofile(core.get_modpath("living_villages") .. "/chest_roles.lua")
local rent = dofile(core.get_modpath("living_villages") .. "/rent.lua")
local materials = dofile(core.get_modpath("living_villages") .. "/builder_materials.lua")
local families = dofile(core.get_modpath("living_villages") .. "/builder_families.lua")
local site_finder = dofile(core.get_modpath("living_villages") .. "/builder_site.lua")
local stock = dofile(core.get_modpath("living_villages") .. "/farm_stock.lua")
local template = dofile(core.get_modpath("living_villages") .. "/building_template.lua")
local catalog = dofile(core.get_modpath("living_villages") .. "/builder_catalog.lua")
local climb = dofile(core.get_modpath("living_villages") .. "/builder_climb.lua")
local away = dofile(core.get_modpath("living_villages") .. "/builder_away.lua")

local M = {}

local BENCH = "living_villages:builder_block"
M.BENCH = BENCH
local PROFESSION = "mason"
local PROJECT = "villages_project"
-- Needs (builder_needs.lua) given up on for a while, need or building -> game time: a tavern,
-- bell or church with no site near the beds it should serve, a lamp with none away from lamps.
local SKIP_NEEDS = "villages_skip_needs"
-- Needs whose site search failed, and when: {need or building = gametime} (see reconsider).
local SITE_FAILED = "villages_site_failed"

-- A villager whose bed is this near a free bench takes it at once, ahead of any other
-- job, since job_seek.lua might otherwise send it to another block nearer its bed.
local OWNER_RADIUS = 12
local OWNER_HEIGHT = 4
local CLAIM_RADIUS = 48
local CLAIM_SECONDS = 10
local UNREACHABLE_SECONDS = 300
local TICK_SECONDS = 5
local WORK_TICK_SECONDS = 1
local MATERIALS_SECONDS = 10
local COMPARE_SECONDS = 10
local HOLD_SECONDS = 2
local CHEST_REACH = 3
local SKIP_SECONDS = 60
local DEFER_SECONDS = 10
-- Walks to a site before giving up on one it has never reached, and how long it then keeps away.
local SITE_ATTEMPTS = 5
local AVOID_SECONDS = 1800
-- How long reconsider keeps passing over a need whose site search failed.
local SITE_FAILED_SECONDS = 4 * AVOID_SECONDS
local DEFAULT_CAPACITY = 256
-- Four blocks a second. Game time is whole seconds and it works once a second, so a block due
-- before the next second goes in on the same turn (MAX_PER_TURN).
local DEFAULT_BLOCK_SECONDS = 0.25
local MAX_PER_TURN = 4
local SITE_RETRY_SECONDS = 60
-- How often a project nothing has been built of is checked against what the village needs.
local RECONSIDER_SECONDS = 600
M.RECONSIDER_SECONDS, M.SITE_FAILED_SECONDS = RECONSIDER_SECONDS, SITE_FAILED_SECONDS
local VILLAGE_RADIUS = 128
local BUY_DISTANCE = 10
local DEFAULT_SURFACE = "mcl_core:dirt_with_grass"
-- How much further across than the nearest column a column may be from a block and still be
-- worked from: enough to do a stretch of wall from each, not so much that it never moves on.
local SCAFFOLD_SLACK = 3
-- Time away (builder_away.lua): how often a loaded Builder notes the time in its project, the
-- least gap that counts as having been away, how many blocks of what it did meanwhile go in
-- each server step, and the longest a moment of work may count for, so an unload never does.
local STAMP_SECONDS = 10
local AWAY_GAP = 120
local AWAY_PER_STEP = 100
local TALLY_MAX_SECONDS = 5

local navigation_api, village_index

-- Per villager, kept out of the save.
local sessions = setmetatable({}, {__mode = "k"})

local function session_of(self)
	local session = sessions[self]
	if not session then
		session = {next_at = 0, next_claim = 0, skip = {}, hold_until = 0, live = away.new_tally()}
		sessions[self] = session
	end
	return session
end

-- A family's first substitute is kept with the project (`swaps`, family -> item), for the
-- rest of it and a successor; this says whether a step changed them, so they are saved.
local function swaps_key(project)
	project.swaps = project.swaps or {}
	local parts = {}
	for family, item in pairs(project.swaps) do parts[#parts + 1] = family .. "=" .. item end
	table.sort(parts)
	return table.concat(parts, ",")
end

local function pos_key(pos)
	return pos.x .. "," .. pos.y .. "," .. pos.z
end

local function setting_number(name, default)
	return tonumber(core.settings and core.settings:get(name)) or default
end

-- Its chests are its bench's job stashes (chest_roles.lua), within this reach.
local function chest_radius()
	return roles.reach()
end

local function is_bench(pos)
	local node = pos and core.get_node_or_nil(pos)
	return node ~= nil and node.name == BENCH
end

local function is_free(pos)
	return is_bench(pos) and core.get_meta(pos):get_string("villager") == ""
end

function M.claimed_bench(self)
	local pos = self._jobsite
	return is_bench(pos) and core.get_meta(pos):get_string("villager") == self._id and pos or nil
end

-- A villager a new village left out of work (village_staffing.lua) stays out of it.
local function eligible(self)
	return not self.child and self._id ~= nil and not self._jobsite and self._profession == "unemployed"
		and not self._villages_left_unemployed
end

function M.employ(self, pos)
	if not is_free(pos) or not eligible(self) then return false end
	core.get_meta(pos):set_string("villager", self._id)
	self._jobsite = {x = pos.x, y = pos.y, z = pos.z}
	self._profession = PROFESSION
	self._villages_builder = true
	self._villages_farm_seek = nil
	core.log("action", string.format("[living_villages] villager %s became builder of the bench at %s",
		tostring(self._id), core.pos_to_string(pos)))
	return true
end

-- The free bench nearest pos in the box, or nil.
local function nearest_free(pos, radius, height, skip, now)
	local minp = {x = pos.x - radius, y = pos.y - height, z = pos.z - radius}
	local maxp = {x = pos.x + radius, y = pos.y + height, z = pos.z + radius}
	local best, best_distance
	for _, bench in ipairs(core.find_nodes_in_area(minp, maxp, {BENCH})) do
		if is_free(bench) and (not skip or (skip[pos_key(bench)] or 0) <= now) then
			local distance = vector.distance(pos, bench)
			if not best or distance < best_distance then best, best_distance = bench, distance end
		end
	end
	return best
end

-- The villager of the house takes its bench without walking there: it lives beside it, and
-- this has to come before any other job.
local function claim_as_owner(self)
	if not self._bed then return false end
	local bench = nearest_free(self._bed, OWNER_RADIUS, OWNER_HEIGHT)
	return bench ~= nil and M.employ(self, bench)
end

-- Anyone else out of work may walk over for a bench no one has taken.
local function seek_bench(self, session, now)
	local pos = self.object:get_pos()
	if not pos then return end
	local bench = nearest_free(pos, CLAIM_RADIUS, CLAIM_RADIUS, session.skip, now)
	if not bench then return end
	if vector.distance(pos, bench) < 2 then
		M.employ(self, bench)
		return
	end
	local started = self:gopath(bench, function(entity)
		local here = entity.object:get_pos()
		if here and vector.distance(here, bench) < 2.5 then M.employ(entity, bench) end
	end, true)
	if started == false then session.skip[pos_key(bench)] = now + UNREACHABLE_SECONDS end
end

function M.load_project(bench)
	local text = core.get_meta(bench):get_string(PROJECT)
	return text ~= "" and core.deserialize(text) or nil
end

local function save_project(bench, project)
	core.get_meta(bench):set_string(PROJECT, project and core.serialize(project) or "")
end

local function set_state(bench, project, state)
	project.state = state
	save_project(bench, project)
end

-- Tells a project in hand from one that is waiting, and the turn that works on it.
local WORKING = {collecting = true, building = true, blocked = true, returning = true}
local work

local function is_solid_node(name)
	local def = core.registered_nodes[name]
	return def ~= nil and def.walkable ~= false and (def.liquidtype or "none") == "none"
end

local function schematic_entry(name)
	local settlements = rawget(_G, "settlements")
	for _, entry in ipairs(settlements and settlements.schematic_table or {}) do
		if entry.name == name then return entry end
	end
end

-- A building's size and how many blocks it takes, the latter for the census to break ties
-- with. Fixed once read, and reading one means serializing its schematic. `project` needs only
-- its building, or its copy of a schematic (schem): that holds its own measure, keyed by content.
-- A copy whose nodes have since gone, with their mod, measures as nothing, so it is dropped
-- rather than built with holes.
local measures = {}
local function measure(project)
	local id = project.schem or project.building
	if measures[id] ~= nil then return measures[id] or nil end
	measures[id] = false
	if project.schem then
		local schematic = core.read_schematic(catalog.snapshot_path(project.schem), {})
		local measured = schematic and catalog.measure(schematic)
		if measured and #measured.unknown == 0 and #measured.no_item == 0 then measures[id] = measured end
		return measures[id] or nil
	end
	local entry = schematic_entry(project.building)
	local schematic = entry and template.prepare_schematic(entry, DEFAULT_SURFACE)
	if not schematic then return nil end
	local blocks, bill = 0, {}
	for _, cell in ipairs(schematic.data) do
		if cell.name ~= "air" then blocks = blocks + 1 end
		for item, count in pairs(materials.cost(cell.name) or {}) do bill[item] = (bill[item] or 0) + count end
	end
	measures[id] = {size = schematic.size, blocks = blocks, materials = catalog.sorted_materials(bill)}
	return measures[id]
end

local function totals_of_buildings()
	local totals = {}
	local settlements = rawget(_G, "settlements")
	for _, entry in ipairs(settlements and settlements.schematic_table or {}) do
		local measured = measure({building = entry.name})
		totals[entry.name] = measured and measured.blocks
	end
	return totals
end

-- Other Builders' sites: a bench that has gone holds nothing.
local function live_reservations(record, own_key)
	local rects = {}
	for key, rect in pairs(record and record.reserved or {}) do
		if key ~= own_key then
			local node = core.get_node_or_nil(rect.bench)
			if not node or node.name == BENCH then rects[#rects + 1] = rect end
		end
	end
	return rects
end

local function reserve(bench, rect)
	if not village_index then return end
	village_index.update_village(bench, VILLAGE_RADIUS, function(record)
		record.reserved = record.reserved or {}
		-- A bench that has gone holds nothing any more.
		for key, held in pairs(record.reserved) do
			local node = core.get_node_or_nil(held.bench)
			if node and node.name ~= BENCH then record.reserved[key] = nil end
		end
		record.reserved[pos_key(bench)] = rect
	end)
end

-- Adds the sites this bench has found it cannot walk to, while it keeps away from them.
local function with_avoided(rects, bench)
	local now = core.get_gametime()
	for _, rect in ipairs((M.load_project(bench) or {}).avoid or {}) do
		if rect.expires > now then rects[#rects + 1] = rect end
	end
	return rects
end

local function site_request(bench, project)
	local measured = measure(project)
	if not measured then return nil end
	local config = site_finder.config
	local record = village_index and village_index.read_village(bench, VILLAGE_RADIUS)
	local center = record and record.center or bench
	return {
		size = {x = measured.size.x, z = measured.size.z},
		height = measured.size.y - 1,
		limit = setting_number("living_villages_builder_earthwork_limit", config.limit),
		gap = setting_number("living_villages_builder_site_gap", config.gap),
		margin = config.margin,
		ring = config.ring,
		ring_step = config.ring_step,
		range = config.range,
		bench = bench,
		center = project.near or center,
		within = project.within,
		keep_away = project.keep_away,
		reserved = with_avoided(live_reservations(record, pos_key(bench)), bench),
	}
end

-- The ground's own surface if a village can have it, else what the village stands on.
local function surface_for(site, record)
	local settlements = rawget(_G, "settlements")
	if settlements and settlements.surface_mat and settlements.surface_mat[site.ground] then return site.ground end
	local first = record and record.buildings and record.buildings[1]
	return first and first.surface_mat or DEFAULT_SURFACE
end

-- A site's plan, built once per project: reading it through a VoxelManip is not free.
local plans = {}
local function plan_of(bench, project)
	if not project.pos then return nil end
	local earthwork = project.earthwork or {}
	local id = table.concat({project.building, tostring(project.schem), tostring(project.seed), pos_key(project.pos),
		project.rotat, tostring(project.surface_mat), #(earthwork.cuts or {}), #(earthwork.fills or {})}, "|")
	local cached = plans[pos_key(bench)]
	if cached and cached.id == id then return cached.plan end
	local custom = project.schem ~= nil
	local schematic
	if not custom then
		local entry = schematic_entry(project.building)
		schematic = entry and template.prepare_schematic(entry, project.surface_mat)
	elseif measure(project) then
		schematic = template.prepare_custom(catalog.snapshot_path(project.schem), project.seed)
	end
	local cells = schematic and template.world_cells(schematic, project.pos, project.rotat, nil, custom)
	if not cells then return nil end
	local plan = template.plan(cells, {
		floor_y = project.pos.y, surface_mat = project.surface_mat, earthwork = project.earthwork, custom = custom,
	})
	plans[pos_key(bench)] = {id = id, plan = plan}
	return plan
end

local function name_at(pos)
	local node = core.get_node_or_nil(pos)
	return node and node.name or nil
end

-- What the project still needs, against what the chests and the pouch hold. `rows` is one
-- per item, sorted: {item, need, in_chests, carried, missing, swaps}. An item another of its
-- family may stand in for (`swaps`, builder_families.lua) counts those too: the pouch first,
-- then the chests, each item its own before its family's, so two items of one family never
-- count the same block.
function M.materials_report(self, bench, project)
	local plan = plan_of(bench, project)
	if not plan then return nil end
	local missing_steps, blocked = template.compare(plan, name_at)
	local chests = stock.find_chests(bench)
	local bill, swappable = template.bill(missing_steps), template.swappable(missing_steps)
	local carried_have, chest_have = {}, {}
	for item in pairs(families.related(bill, swappable)) do
		carried_have[item] = stock.count(self, item)
		local held = 0
		for _, chest in ipairs(chests) do held = held + stock.chest_count(chest, item) end
		chest_have[item] = held
	end
	local carried = families.cover(bill, swappable, carried_have, project.swaps)
	local rest = {}
	for item, need in pairs(bill) do rest[item] = need - carried[item] end
	local in_chests = families.cover(rest, swappable, chest_have, project.swaps)
	local rows, short = {}, false
	for item, need in pairs(bill) do
		local missing = math.max(0, need - in_chests[item] - carried[item])
		short = short or missing > 0
		rows[#rows + 1] = {item = item, need = need, in_chests = in_chests[item], carried = carried[item],
			missing = missing, swaps = swappable[item]}
	end
	table.sort(rows, function(a, b) return a.item < b.item end)
	return {
		rows = rows, short = short, steps = missing_steps, blocked = blocked,
		total = #plan.steps, left = #missing_steps, chests = chests,
	}
end

-- A project nothing has been done for yet, which an order may take the place of.
local NOT_STARTED = {finding_site = true, no_site = true, requires_materials = true}

-- What the Builder knows of the market: its own news and what it has heard (market_news.lua).
local function builder_news(self)
	local news = dofile(core.get_modpath("living_villages") .. "/market_news.lua")
	local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")
	local now = core.get_gametime()
	local known = news.own(self, possessions.assess(self), now)
	for _, entry in ipairs(news.heard(self, now)) do known[#known + 1] = entry end
	return known
end

-- The bench's economy report (economy_report.lua), for the census, or
-- nil with the economy off. What was heard comes from the bench's Builder, if it is loaded.
function M.economy(bench)
	if not economy_clock.enabled() then return nil end
	local villagers = economy_report.around(bench, VILLAGE_RADIUS)
	local id = core.get_meta(bench):get_string("villager")
	local heard
	for _, villager in ipairs(villagers) do
		if villager._villages_builder and villager._id == id then heard = builder_news(villager) end
	end
	return economy_report.build(heard, villagers, core.get_day_count())
end

-- The worst gap a stock building answers: {profession, items, buildings = set}, or nil.
local function worst_gap(report)
	for _, gap in ipairs(report and report.gaps or {}) do
		local buildings = economy_report.buildings_for(gap.profession)
		if buildings then return {profession = gap.profession, items = gap.items, buildings = buildings} end
	end
	return nil
end

local function skipped_needs(bench, now)
	local skip = {}
	for need, until_time in pairs(core.deserialize(core.get_meta(bench):get_string(SKIP_NEEDS)) or {}) do
		if until_time > now then skip[need] = true end
	end
	return skip
end

local function skip_need(bench, need, now)
	local meta = core.get_meta(bench)
	local skip = core.deserialize(meta:get_string(SKIP_NEEDS)) or {}
	for name, until_time in pairs(skip) do
		if until_time <= now then skip[name] = nil end
	end
	skip[need] = now + AVOID_SECONDS
	meta:set_string(SKIP_NEEDS, core.serialize(skip))
	local failed = core.deserialize(meta:get_string(SITE_FAILED)) or {}
	for name, at in pairs(failed) do
		if at + SITE_FAILED_SECONDS <= now then failed[name] = nil end
	end
	failed[need] = now
	meta:set_string(SITE_FAILED, core.serialize(failed))
end

-- Needs whose site search failed within SITE_FAILED_SECONDS: {need or building = true}.
local function failed_needs(bench, now)
	local failed = {}
	for need, at in pairs(core.deserialize(core.get_meta(bench):get_string(SITE_FAILED)) or {}) do
		if at + SITE_FAILED_SECONDS > now then failed[need] = true end
	end
	return failed
end

-- Whether the village is short of what a quarry makes: in the news its Builder heard, or
-- in the Builder's own wants.
local function stone_short(report, villagers)
	for _, row in ipairs(report and report.shortages or {}) do
		if needs.STONE[row.item] then return true end
	end
	for _, villager in ipairs(villagers) do
		for item in pairs(villager._villages_builder_wants or {}) do
			if needs.STONE[item] then return true end
		end
	end
	return false
end

-- What the village around a bench needs built next (builder_needs.lua), or nil. The survey
-- reads a wide box of nodes, so one is kept a while per bench: a Builder with nothing to
-- build asks every tick.
local SURVEY_SECONDS = 60
local SURVEY_HEIGHT = 32
local surveys = {}
local function next_need(bench, also_skip)
	local now = core.get_gametime()
	local key = pos_key(bench)
	local cached = surveys[key]
	local survey
	if cached and now < cached.at + SURVEY_SECONDS then
		survey = cached.survey
	else
		local report = M.economy(bench)
		local villagers = economy_report.around(bench, VILLAGE_RADIUS)
		survey = needs.survey(core, bench, {
			radius = VILLAGE_RADIUS, height = SURVEY_HEIGHT, range = site_finder.config.range,
			villagers = villagers, common = common, unemployed = game.unemployed,
			food = economy_clock.enabled() and food or nil, gap = worst_gap(report),
			stone_short = economy_clock.enabled() and stone_short(report, villagers),
		})
		surveys[key] = {at = now, survey = survey}
	end
	survey.skip = skipped_needs(bench, now)
	for need in pairs(also_skip or {}) do survey.skip[need] = true end
	local record = village_index and village_index.read_village(bench, VILLAGE_RADIUS)
	local settlements = rawget(_G, "settlements")
	return needs.decide(survey, record, settlements and settlements.schematic_table, totals_of_buildings(), census), survey
end

-- What the default mode could build, for the bench's Default tab: {rows, reason}. A row is
-- {name, share, built, is_next, size, blocks, materials}; shares are the village's mix.
function M.options(bench)
	local record = village_index and village_index.read_village(bench, VILLAGE_RADIUS)
	local rows = {}
	local settlements = rawget(_G, "settlements")
	local schematic_table = settlements and settlements.schematic_table
	local shares = census.shares(record, schematic_table) or {}
	local counts = census.current(record, schematic_table)
	local need = next_need(bench)
	local next_name = need and need.building
	-- What a need picks may be no part of the village's mix (a duplex in an old village).
	if next_name and not shares[next_name] then shares[next_name] = 0 end
	for name, share in pairs(shares) do
		local measured = measure({building = name}) or {}
		rows[#rows + 1] = {
			name = name, share = share, built = counts[name] or 0, is_next = name == next_name,
			size = measured.size, blocks = measured.blocks, materials = measured.materials,
		}
	end
	table.sort(rows, function(a, b) return a.name < b.name end)
	return {rows = rows, reason = need and need.reason}
end

-- Orders: a player pays the bench to have one of <world>/schems built (builder_catalog.lua).
-- The order is kept in the bench's meta, {name, schem, seed, player, price, state}:
--   waiting   paid for; taken up as soon as the project in hand has not been started
--   started   the project, finding a site; what it took the place of is kept in `previous`
--   accepted  a site was found: no refund from here on, and cleared when it is finished
--   failed    no site: the previous project is back, and the player may take the refund
-- One order at a time per bench.
local ORDER = "villages_order"
M.ORDER_SOURCE = "order"
-- The price, in vanilla emeralds before the economy's scale: a base and so many blocks to an
-- emerald, times a factor from the Builder's reputation for the player (gossip.lua), from
-- half at REPUTATION_BEST or more to twice at -REPUTATION_WORST or less.
M.ORDER_BASE = 4
M.ORDER_BLOCKS_PER_EMERALD = 32
M.REPUTATION_SPAN = 300
M.ORDER_FACTOR_MIN, M.ORDER_FACTOR_MAX = 0.5, 2

function M.order_of(bench)
	return core.deserialize(core.get_meta(bench):get_string(ORDER)) or nil
end

local function save_order(bench, order)
	core.get_meta(bench):set_string(ORDER, order and core.serialize(order) or "")
end

-- What an order of `blocks` blocks costs a player the Builder rates at `reputation`. Pure.
function M.order_price(blocks, reputation, scale)
	local factor = 1 - (reputation or 0) / M.REPUTATION_SPAN
	factor = math.max(M.ORDER_FACTOR_MIN, math.min(M.ORDER_FACTOR_MAX, factor))
	local base = M.ORDER_BASE + math.ceil((blocks or 0) / M.ORDER_BLOCKS_PER_EMERALD)
	return math.max(1, math.ceil(base * factor)) * (scale or 1)
end

local gossip
-- The bench's Builder's opinion of a player, or 0 when it is not loaded or gossip is off.
local function reputation_at(bench, player_name)
	local id = core.get_meta(bench):get_string("villager")
	if id == "" then return 0 end
	for _, villager in ipairs(economy_report.around(bench, VILLAGE_RADIUS)) do
		if villager._villages_builder and villager._id == id then
			gossip = gossip or dofile(core.get_modpath("living_villages") .. "/gossip.lua")
			return gossip.reputation(villager, player_name)
		end
	end
	return 0
end

local function price_for(bench, player_name, blocks)
	local scale = 1
	if economy_clock.enabled() then scale = dofile(core.get_modpath("living_villages") .. "/ledger.lua").SCALE end
	return M.order_price(blocks, reputation_at(bench, player_name), scale)
end

-- What a player could order at a bench, for the Select schematic tab: {rows, directory}. A row
-- is {name, built, size, blocks, materials, problem, image, price}.
function M.catalog_options(bench, player_name)
	local record = village_index and village_index.read_village(bench, VILLAGE_RADIUS)
	local built = census.custom_counts(record)
	local scan = catalog.scan()
	local rows = {}
	for _, entry in ipairs(scan.entries) do
		local measured = entry.measured or {}
		rows[#rows + 1] = {
			name = entry.name, built = built[entry.name] or 0, problem = entry.problem, image = entry.image,
			size = measured.size, blocks = measured.blocks, materials = measured.materials,
			price = not entry.problem and price_for(bench, player_name, measured.blocks) or nil,
		}
	end
	return {rows = rows, directory = scan.directory, status = scan.status}
end

local function give_emeralds(player, count)
	local stack = ItemStack(materials.EMERALD .. " " .. count)
	local left = player:get_inventory():add_item("main", stack)
	if not left:is_empty() then core.add_item(player:get_pos(), left) end
end

-- A player orders a schematic of <world>/schems by name. Returns true and the price, or false
-- and why: "busy" (an order already), "no_file", "cannot_build", "no_emeralds", "copy_failed".
function M.place_order(bench, player, name)
	if M.order_of(bench) then return false, "busy" end
	local scan = catalog.scan()
	local entry
	for _, candidate in ipairs(scan.entries) do
		if candidate.name == name then entry = candidate end
	end
	if not entry then return false, "no_file" end
	if entry.problem then return false, "cannot_build" end
	local player_name = player:get_player_name()
	local price = price_for(bench, player_name, entry.measured.blocks)
	local inv = player:get_inventory()
	local payment = materials.EMERALD .. " " .. price
	if not inv:contains_item("main", payment) then return false, "no_emeralds" end
	local hash = catalog.take_snapshot(scan.directory, name)
	if not hash then return false, "copy_failed" end
	inv:remove_item("main", payment)
	save_order(bench, {
		name = name, schem = hash, seed = math.random(0, 2147483647), player = player_name, price = price,
		state = "waiting",
	})
	core.log("action", string.format("[living_villages] %s ordered %s at the bench at %s for %d emeralds",
		player_name, name, core.pos_to_string(bench), price))
	return true, price
end

-- The player who paid for a failed order takes back what they paid. Returns true and the
-- amount, or false and "no_refund".
function M.refund(bench, player)
	local order = M.order_of(bench)
	local player_name = player:get_player_name()
	if not (order and order.state == "failed" and order.player == player_name) then return false, "no_refund" end
	save_order(bench, nil)
	give_emeralds(player, order.price)
	core.log("action", string.format("[living_villages] %s took back %d emeralds for %s at the bench at %s",
		player_name, order.price, order.name, core.pos_to_string(bench)))
	return true, order.price
end

-- A project as it was before a site was found, to be taken up again later.
local function unstarted(project)
	return {
		state = "finding_site", building = project.building, need = project.need, reason = project.reason,
		near = project.near, within = project.within, keep_away = project.keep_away,
		source = project.source, schem = project.schem, seed = project.seed, avoid = project.avoid,
	}
end

-- A waiting order takes the place of a project nothing has been done for yet. Returns the
-- project now in hand.
local function take_order(self, bench, project)
	local order = M.order_of(bench)
	if order and (order.state == "started" or order.state == "accepted") and not (project and project.order) then
		-- Its project went without being finished (its copy of the schematic was lost, say).
		order.state, order.previous = "failed", nil
		save_order(bench, order)
		core.log("action", string.format("[living_villages] %s's order for %s at %s was dropped; it can be refunded",
			order.player, order.name, core.pos_to_string(bench)))
		return project
	end
	if not (order and order.state == "waiting") then return project end
	if project and not NOT_STARTED[project.state] then return project end
	if project and project.order then return project end
	order.previous = project and unstarted(project) or nil
	order.state = "started"
	save_order(bench, order)
	if project and project.pos and village_index then
		village_index.update_village(bench, VILLAGE_RADIUS, function(record)
			if record.reserved then record.reserved[pos_key(bench)] = nil end
		end)
	end
	local taken = {
		state = "finding_site", building = order.name, source = M.ORDER_SOURCE, schem = order.schem, seed = order.seed,
		order = order.player, reason = "ordered by " .. order.player,
	}
	save_project(bench, taken)
	core.log("action", string.format("[living_villages] builder %s takes up %s's order for %s%s", tostring(self._id),
		order.player, order.name, project and (" in place of a " .. project.building) or ""))
	return taken
end

-- No site for an order: the project it took the place of comes back, and the player may have
-- the emeralds back.
local function order_failed(bench, project)
	local order = M.order_of(bench)
	local previous = order and order.previous
	if order then
		order.previous, order.state = nil, "failed"
		save_order(bench, order)
	end
	save_project(bench, previous)
	core.log("action", string.format("[living_villages] no site for %s's order for %s; back to %s",
		tostring(project.order), project.building, previous and ("a " .. previous.building) or "choosing"))
end

local function choose(self, session, bench)
	local need = next_need(bench)
	if not need then return end
	save_project(bench, {
		state = "finding_site", building = need.building, need = need.need, reason = need.reason,
		near = need.near, within = need.within, keep_away = need.keep_away,
	})
	core.log("action", string.format("[living_villages] builder %s will put up a %s (%s: %s)", tostring(self._id),
		need.building, need.need, need.reason))
end

-- Checks a default project nothing has been built of against what the village needs now
-- (see the header). Returns the project still in hand, or nil when it was dropped.
local function reconsider(self, session, bench, project, now)
	if project.order or project.source or project.started then return project end
	session.reconsider_at = session.reconsider_at or now + RECONSIDER_SECONDS
	if now < session.reconsider_at then return project end
	session.reconsider_at = now + RECONSIDER_SECONDS
	local need, survey = next_need(bench, failed_needs(bench, core.get_gametime()))
	if need and need.building == project.building then
		if need.reason ~= project.reason or need.need ~= project.need then
			project.reason, project.need = need.reason, need.need
			project.near, project.within, project.keep_away = need.near, need.within, need.keep_away
			save_project(bench, project)
		end
		return project
	end
	-- Still wanted, and nothing that comes before it: it stays.
	local settlements = rawget(_G, "settlements")
	if project.need and survey and needs.holds(survey, project.need, settlements and settlements.schematic_table)
		and not (need and needs.outranks(need.need, project.need)) then
		return project
	end
	core.log("action", string.format("[living_villages] builder %s drops its %s (%s): the village now needs %s",
		tostring(self._id), project.building, tostring(project.reason),
		need and string.format("a %s (%s: %s)", need.building, need.need, need.reason) or "nothing"))
	market.clear(self)
	save_project(bench, nil)
	return nil
end
M._reconsider = reconsider

local function start_search(self, session, bench, project)
	local request = site_request(bench, project)
	if not request then
		save_project(bench, nil)
		return
	end
	session.searching = true
	local config = site_finder.config
	local function finish(found, report)
		session.searching = false
		session.retry_at = core.get_gametime() + SITE_RETRY_SECONDS
		session.site_report = report
		local current = M.load_project(bench)
		if not current or current.building ~= project.building or current.schem ~= project.schem then return end
		if not found then
			-- Why, for whoever looks into a Builder that will not start.
			local reasons = {}
			for reason, count in pairs(report or {}) do reasons[#reasons + 1] = reason .. " " .. count end
			table.sort(reasons)
			core.log("action", string.format("[living_villages] builder %s found no site for a %s: %s",
				tostring(self._id), project.building, table.concat(reasons, ", ")))
			if current.order then return order_failed(bench, current) end
			-- One that must stand near some beds, or away from others of its kind, is let go,
			-- and that need or building left a while, so the Builder gets on with the next.
			if current.within or current.keep_away then
				local skip = current.keep_away and current.building or current.need
				if skip then skip_need(bench, skip, core.get_gametime()) end
				save_project(bench, nil)
				return
			end
			current.state = "no_site"
			save_project(bench, current)
			return
		end
		local record = village_index and village_index.read_village(bench, VILLAGE_RADIUS)
		if current.order then
			local order = M.order_of(bench)
			if order and order.state == "started" then
				order.state, order.previous = "accepted", nil
				save_order(bench, order)
			end
		end
		current.state = "requires_materials"
		current.pos = {x = found.x, y = found.floor, z = found.z}
		current.rotat = found.rotat
		current.surface_mat = surface_for(found, record)
		current.earthwork = found.earthwork
		save_project(bench, current)
		local turned = found.rotat == "90" or found.rotat == "270"
		local w = turned and request.size.z or request.size.x
		local d = turned and request.size.x or request.size.z
		reserve(bench, {bench = bench, x0 = found.x, z0 = found.z, x1 = found.x + w - 1, z1 = found.z + d - 1})
		core.log("action", string.format("[living_villages] builder %s chose %s for a %s (%d blocks of earthwork)",
			tostring(self._id), core.pos_to_string(current.pos), current.building, found.blocks))
	end
	local queue = navigation_api and navigation_api.route_queue
	local checkpoint = queue and queue.checkpoint
	local function search()
		local snapshot = site_finder.snapshot(site_finder.area(bench, config))
		if checkpoint then checkpoint() end
		return site_finder.search(site_finder.survey(snapshot, site_finder.live_env(core), checkpoint), request, checkpoint)
	end
	if not queue then return finish(search()) end
	queue.submit(search, finish, {on_error = function(message)
		core.log("error", "[living_villages] builder's site search failed: " .. tostring(message))
		session.searching = false
		session.retry_at = core.get_gametime() + SITE_RETRY_SECONDS
	end})
end

-- A site nothing has been done to yet is free to go bad: a player may have built there in
-- the meantime. Then it finds another.
local function site_still_good(bench, project)
	local request = site_request(bench, project)
	if not request then return false end
	local turned = project.rotat == "90" or project.rotat == "270"
	local w = turned and request.size.z or request.size.x
	local d = turned and request.size.x or request.size.z
	local area = site_finder.area_of_site(bench, project.pos.x, project.pos.z, w, d, site_finder.config)
	local survey = site_finder.survey(site_finder.snapshot(area), site_finder.live_env(core))
	local site = site_finder.evaluate(survey, project.pos.x, project.pos.z, w, d, request)
	return site ~= nil and site.floor == project.pos.y
end

local function check_materials(self, session, bench, project, now)
	if now < (session.materials_at or 0) then return end
	session.materials_at = now + MATERIALS_SECONDS
	local report = M.materials_report(self, bench, project)
	-- Short, it posts and buys what it lacks (builder_market.lua, trade_trips.lua).
	if report and report.short then
		market.update(self, report)
		report = M.materials_report(self, bench, project)
	else
		market.clear(self)
	end
	if project.started then
		if report and #report.blocked == 0 and not report.short then
			set_state(bench, project, "collecting")
			session.queue = nil
		elseif report and #report.blocked > 0 then
			project.blocked_at = report.blocked[1]
			set_state(bench, project, "blocked")
		end
		return
	end
	if not report or #report.blocked > 0 or (now >= (session.site_at or 0) and not site_still_good(bench, project)) then
		session.retry_at = nil
		project.state = "finding_site"
		project.pos, project.rotat, project.surface_mat, project.earthwork = nil, nil, nil, nil
		save_project(bench, project)
		return
	end
	if now >= (session.site_at or 0) then session.site_at = now + SITE_RETRY_SECONDS end
	if report.short then return end
	-- Nothing has been touched until now, so a project waiting for materials leaves no scar.
	project.started = true
	set_state(bench, project, "collecting")
	session.queue = nil
end

local function reach_of()
	return setting_number("living_villages_builder_reach", site_finder.config.reach)
end

local function hold_still(self)
	self.state = "stand"
	self.order = "stand"
	self.object:set_velocity(vector.zero())
end

local function release(self, session)
	session.away = false
	session.hold_until = 0
	if self.order == "stand" then self.order = nil end
end

-- A trip by the farm trip's fields. Returns whether it set off; a place it cannot walk to
-- is left alone for a while.
local function walk_to(self, session, target, now)
	self._villages_farm_target = vector.new(target)
	self._villages_farm_route = nil
	local started = self:gopath(target, function(entity)
		entity._villages_farm_target = nil
		entity._villages_farm_route = nil
	end, true)
	if started then return true end
	session.skip[pos_key(target)] = now + SKIP_SECONDS
	self._villages_farm_target = nil
	self._villages_farm_route = nil
	return false
end

local function footprint_of(project)
	local measured = measure(project)
	if not measured then return nil end
	local size = template.rotated_size(measured.size, project.rotat)
	return {
		x0 = project.pos.x, z0 = project.pos.z,
		x1 = project.pos.x + size.x - 1, z1 = project.pos.z + size.z - 1,
	}
end

local function is_solid_at(pos)
	local name = name_at(pos)
	local def = name and core.registered_nodes[name]
	return def ~= nil and def.walkable ~= false
end

local function is_clear_at(pos)
	local name = name_at(pos)
	if name == "air" then return true end
	local def = name and core.registered_nodes[name]
	return def ~= nil and def.walkable == false and (def.liquidtype or "none") == "none"
end

-- Where to stand in a column of the ring: a clear cell and the one above it, over ground.
local function stand_in_column(x, z, floor_y)
	for y = floor_y + 2, floor_y, -1 do
		local cell = {x = x, y = y, z = z}
		if is_clear_at(cell) and is_clear_at({x = x, y = y + 1, z = z})
			and is_solid_at({x = x, y = y - 1, z = z}) then
			return cell
		end
	end
end

-- The cell on the ring's outer row nearest `pos` it can reach it from. The outer row, so
-- that a route ending a cell short of it still ends outside the footprint.
local function ring_spot(session, box, floor_y, pos, now)
	local ring = site_finder.config.ring
	local spots = {}
	for z = box.z0 - ring, box.z1 + ring do
		for x = box.x0 - ring, box.x1 + ring do
			if x == box.x0 - ring or x == box.x1 + ring or z == box.z0 - ring or z == box.z1 + ring then
				spots[#spots + 1] = {x = x, z = z, d = (x - pos.x) ^ 2 + (z - pos.z) ^ 2}
			end
		end
	end
	table.sort(spots, function(a, b) return a.d < b.d end)
	local reach = reach_of()
	for _, spot in ipairs(spots) do
		local cell = stand_in_column(spot.x, spot.z, floor_y)
		if cell and vector.distance(cell, pos) <= reach and (session.skip[pos_key(cell)] or 0) <= now then
			return cell
		end
	end
end

local function inside(box, pos)
	return pos.x >= box.x0 - 0.5 and pos.x <= box.x1 + 0.5 and pos.z >= box.z0 - 0.5 and pos.z <= box.z1 + 0.5
end

-- Scaffolding. A block high up goes in from a column the Builder puts up on the ring's inner
-- row, next to the work, and climbs (builder_climb.lua): it stands level with the layer it
-- lays, faces each block, works its way up the stretch the column serves, and then comes down,
-- taking the column with it, walks along and puts up another. The scaffolding is its own and
-- costs the player nothing. The column standing is kept in the project, so that one left by a
-- Builder that went (died, unloaded, lost the bench) is taken down by whoever carries on.
local function scaffold_height()
	-- A block more than this above the floor goes in from scaffolding.
	return setting_number("living_villages_builder_scaffold_height", site_finder.config.scaffold_height)
end

local function is_high(project, step)
	return step.pos.y - project.pos.y > scaffold_height()
end

local function across(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

-- How far across a block is from the nearest cell of the ring's inner row.
local function depth_of(box, pos)
	return math.max(1, math.min(pos.x - box.x0 + 1, box.x1 + 1 - pos.x, pos.z - box.z0 + 1, box.z1 + 1 - pos.z))
end

local function column_serves(box, column, pos)
	return across(column, pos) <= depth_of(box, pos) + SCAFFOLD_SLACK
end

-- The cells of the ring's inner row, in order round the building.
local function inner_ring(box)
	local x0, z0, x1, z1 = box.x0 - 1, box.z0 - 1, box.x1 + 1, box.z1 + 1
	local cells = {}
	for x = x0, x1 do cells[#cells + 1] = {x = x, z = z0} end
	for z = z0 + 1, z1 do cells[#cells + 1] = {x = x1, z = z} end
	for x = x1 - 1, x0, -1 do cells[#cells + 1] = {x = x, z = z1} end
	for z = z1 - 1, z0 + 1, -1 do cells[#cells + 1] = {x = x0, z = z} end
	return cells
end

-- The order it builds in. Climbing is what takes time, so each column should go up once and
-- as few as will do: the fewest columns on the inner row that reach every high block, chosen
-- greedily, each block given to one (`step.column`). Within a pass it lays what it can from the
-- ground first, then goes column by column round the building, each from the bottom up. The
-- columns that serve a block depend only on where it stands across, so a block that falls has
-- the one under it in the same column, laid before it.
local function plan_route(plan, project)
	local box = footprint_of(project)
	if not box then return end
	local reach = reach_of()
	local weight, cells = {}, {}
	for _, step in ipairs(plan.steps) do
		if is_high(project, step) then
			local k = step.pos.x .. "," .. step.pos.z
			if not weight[k] then
				weight[k] = 0
				cells[#cells + 1] = {x = step.pos.x, z = step.pos.z, key = k}
			end
			weight[k] = weight[k] + 1
		end
	end
	local ring = inner_ring(box)
	for i, spot in ipairs(ring) do
		spot.rank, spot.serves = i, {}
		for _, cell in ipairs(cells) do
			if column_serves(box, spot, cell) and across(spot, cell) <= reach then
				spot.serves[#spot.serves + 1] = cell.key
			end
		end
	end
	local given = {}
	while true do
		local best, best_weight = nil, 0
		for _, spot in ipairs(ring) do
			local total = 0
			for _, k in ipairs(spot.serves) do
				if not given[k] then total = total + weight[k] end
			end
			if total > best_weight then best, best_weight = spot, total end
		end
		if not best then break end
		local column = {x = best.x, z = best.z, rank = best.rank}
		for _, k in ipairs(best.serves) do given[k] = given[k] or column end
	end
	-- Passes and kinds stay in the plan's order: each run of them is a group.
	local group, last, keys = 0, nil, {}
	for i, step in ipairs(plan.steps) do
		local run = step.pass .. "/" .. step.kind
		if run ~= last then group, last = group + 1, run end
		local column = given[step.pos.x .. "," .. step.pos.z]
		step.column = column
		local high = is_high(project, step)
		keys[step] = {group, high and 1 or 0, high and (column and column.rank or math.huge) or 0,
			high and step.pos.y or 0, i}
	end
	table.sort(plan.steps, function(a, b)
		local ka, kb = keys[a], keys[b]
		for i = 1, 5 do
			if ka[i] ~= kb[i] then return ka[i] < kb[i] end
		end
		return false
	end)
	plan.routed = true
end

-- The column the route gives this step, as a cell to stand in, if it can be put up now.
local function assigned_spot(session, floor_y, step, now)
	local column = step.column
	if not column then return nil end
	local cell = stand_in_column(column.x, column.z, floor_y)
	if cell and (session.skip[pos_key(cell)] or 0) <= now then return cell end
end

local function same_column(column, state)
	return column.x == state.x and column.z == state.z
end

-- The cell on the ring's inner row nearest `pos` to put a column up in, in reach of it.
local function column_spot(session, box, floor_y, pos, now)
	local reach = reach_of()
	local spots = {}
	for z = box.z0 - 1, box.z1 + 1 do
		for x = box.x0 - 1, box.x1 + 1 do
			if x == box.x0 - 1 or x == box.x1 + 1 or z == box.z0 - 1 or z == box.z1 + 1 then
				spots[#spots + 1] = {x = x, z = z, d = across({x = x, z = z}, pos)}
			end
		end
	end
	table.sort(spots, function(a, b) return a.d < b.d end)
	for _, spot in ipairs(spots) do
		if not column_serves(box, spot, pos) or spot.d > reach then return nil end
		local cell = stand_in_column(spot.x, spot.z, floor_y)
		if cell and (session.skip[pos_key(cell)] or 0) <= now then return cell end
	end
end

-- Sends a climbing Builder down, taking its column. Returns whether it is back on the ground
-- and let go; then the column is struck off the project.
local function come_down(self, bench)
	local state = climb.of(self)
	if not state then return true end
	state.dismantle, state.leaving = true, true
	if state.target ~= 0 then climb.go_to(self, 0) end
	if not (climb.arrived(self) and climb.release(self)) then return false end
	local project = bench and M.load_project(bench)
	if project and project.scaffold then
		project.scaffold = nil
		save_project(bench, project)
	end
	return true
end

-- A column from before, with no one on it: taken down before anything else. Returns whether
-- that took the turn.
local function clear_old_scaffold(self, session, bench, project, now)
	local column = project.scaffold
	local base = {x = column.x, y = column.ground + 1, z = column.z}
	local name = name_at(base)
	if name and name ~= climb.SCAFFOLD then
		project.scaffold = nil
		save_project(bench, project)
		return false
	end
	if name and across(self.object:get_pos(), base) <= CHEST_REACH then
		climb.take_down(base)
		core.sound_play("default_dig_choppy", {pos = base, gain = 0.5, max_hear_distance = 16}, true)
		project.scaffold = nil
		save_project(bench, project)
		session.hold_until = now + HOLD_SECONDS
		return true
	end
	if not walk_to(self, session, base, now) then
		-- Better left standing than the building left waiting on it.
		project.scaffold = nil
		save_project(bench, project)
		return false
	end
	return true
end

-- Whether a player or mob stands in the cell. Only those: a dropped item or a chest's own
-- display entity, which never goes away, is nothing to wait for.
local function occupied(pos)
	for _, object in ipairs(core.get_objects_inside_radius(pos, 2.5)) do
		local entity = object.get_luaentity and object:get_luaentity()
		if not entity or entity.is_mob then
			local at = object:get_pos()
			if at and math.abs(at.x - pos.x) < 0.8 and math.abs(at.z - pos.z) < 0.8
				and at.y > pos.y - 2 and at.y < pos.y + 0.5 then
				return true
			end
		end
	end
	return false
end

-- What the next steps call for that the pouch does not hold, what of the pouch the batch
-- will use (its family standing in where it may), and which items may be swapped.
local function wanted_for(self, missing, prefer)
	local batch = template.next_batch(missing, setting_number("living_villages_builder_capacity", DEFAULT_CAPACITY))
	local swappable = template.swappable(missing)
	local have = {}
	for item in pairs(families.related(batch, swappable)) do have[item] = stock.count(self, item) end
	local covered, used = families.cover(batch, swappable, have, prefer)
	local wanted, any = {}, false
	for item, count in pairs(batch) do
		local short = count - covered[item]
		if short > 0 then
			wanted[item] = short
			any = true
		end
	end
	return wanted, any, used, swappable
end

-- What a chest may give for a wanted item: the item, or any of its family where it may be swapped.
local function candidates(item, swappable)
	return swappable[item] and families.members(item) or {item}
end

local function chest_sound(pos)
	core.sound_play("default_chest_close", {pos = pos, gain = 0.3, max_hear_distance = 16}, true)
end

-- Puts back what the batch has no use for, such as an empty bucket.
local function deposit(self, chest, keep)
	for item, count in pairs(self._villages_farm_pouch or {}) do
		local spare = count - (keep and keep[item] or 0)
		if spare > 0 then stock.put_in_chest(self, chest, item, spare) end
	end
end

local function collect(self, session, bench, project, now)
	local wanted, any, used, swappable = wanted_for(self, session.queue, project.swaps)
	if not any then
		session.stuck = nil
		set_state(bench, project, "building")
		return
	end
	local here = self.object:get_pos()
	local best, best_distance, out_of_reach
	for _, chest in ipairs(stock.find_chests(bench)) do
		local holds = false
		for item in pairs(wanted) do
			for _, other in ipairs(candidates(item, swappable)) do
				if stock.chest_count(chest, other) > 0 then holds = true end
			end
		end
		if holds and (session.skip[pos_key(chest)] or 0) > now then
			out_of_reach = true
		elseif holds then
			local distance = vector.distance(here, chest)
			if not best or distance < best_distance then best, best_distance = chest, distance end
		end
	end
	if not best then
		-- Taken away since, or out of its reach for now.
		session.stuck = out_of_reach and "chest" or nil
		session.materials_at = 0
		set_state(bench, project, "requires_materials")
		return
	end
	if best_distance <= CHEST_REACH then
		deposit(self, best, used)
		for item, count in pairs(wanted) do
			local order = swappable[item] and families.order(item, project.swaps,
				function(other) return stock.chest_count(best, other) end) or {item}
			for _, other in ipairs(order) do
				if count <= 0 then break end
				count = count - stock.take_from_chest(self, best, other, count)
			end
		end
		chest_sound(best)
		session.hold_until = now + HOLD_SECONDS
		return
	end
	if walk_to(self, session, best, now) then session.stuck = nil else session.stuck = "chest" end
end

-- The search only reads the ground, so it can choose a site across a river or up a cliff.
-- Nothing has been done to it yet, so it looks for another. The site is not ruled out for
-- good, as the player may make a way there.
local function give_up_site(self, session, bench, project, box)
	core.log("action", string.format("[living_villages] builder %s cannot get to %s for a %s",
		tostring(self._id), core.pos_to_string(project.pos), project.building))
	box.expires = core.get_gametime() + AVOID_SECONDS
	project.avoid = project.avoid or {}
	table.insert(project.avoid, box)
	project.pos, project.rotat, project.surface_mat, project.earthwork = nil, nil, nil, nil
	project.started, project.reached = nil, nil
	session.queue, session.spot, session.site_attempts, session.retry_at = nil, nil, 0, nil
	session.stuck = nil
	set_state(bench, project, "finding_site")
end

local function finish_building(self, session, bench, project)
	local key = pos_key(bench)
	surveys[key] = nil
	if project.order then
		local order = M.order_of(bench)
		if order and order.state == "accepted" then save_order(bench, nil) end
	end
	if village_index then
		village_index.update_village(bench, VILLAGE_RADIUS, function(record)
			if project.schem then
				census.add_built_custom(record, project.source, project.building)
			else
				census.add_built(record, project.building)
			end
			if record.reserved then record.reserved[key] = nil end
		end)
	end
	-- Whoever sleeps in it owes the bench rent (rent.lua).
	local measured, beds = measure(project), 0
	if measured and project.pos then
		local size = template.rotated_size(measured.size, project.rotat)
		local p = project.pos
		beds = rent.mark_beds(bench, {x = p.x, y = p.y - 1, z = p.z},
			{x = p.x + size.x - 1, y = p.y + size.y, z = p.z + size.z - 1})
	end
	core.log("action", string.format("[living_villages] builder %s finished a %s at %s (%d bed nodes owe rent)",
		tostring(self._id), project.building, core.pos_to_string(project.pos), beds))
	session.queue = nil
	session.live = away.new_tally()
	set_state(bench, project, "returning")
end

local function return_leftovers(self, session, bench, now)
	if stock.total(self) == 0 then
		save_project(bench, nil)
		return
	end
	local here = self.object:get_pos()
	local chest = stock.find_chests(bench)[1]
	if chest and (session.skip[pos_key(chest)] or 0) <= now then
		if vector.distance(here, chest) > CHEST_REACH then
			if walk_to(self, session, chest, now) then return end
		else
			deposit(self, chest)
			chest_sound(chest)
			session.hold_until = now + HOLD_SECONDS
		end
	end
	-- No chest it can reach, or none with room: not worth keeping a whole village waiting for.
	if stock.total(self) > 0 and (not chest or vector.distance(here, chest) <= CHEST_REACH
		or (session.skip[pos_key(chest)] or 0) > now) then
		stock.drop_all(self, here)
	end
end

-- What a step takes from the pouch, as item -> count, and the node and top half to set: of
-- the item wanted, or, for the item another of its family may stand in for (step.swap), of
-- the first of the family it takes. Nil when the pouch is short.
local function supply(self, step, prefer)
	local take, node, top = {}, step.node, step.top and step.top.node
	for item, count in pairs(step.cost or {}) do
		if step.swap == item then
			local order = families.order(item, prefer, function(other) return stock.count(self, other) end)
			local named = false
			for _, other in ipairs(order) do
				if count <= 0 then break end
				local n = math.min(count, stock.count(self, other))
				if n > 0 and not named and other ~= item then
					local name = materials.variant(step.node.name, other, core)
					if name then
						node = {name = name, param2 = step.node.param2}
						if top then top = {name = materials.variant(top.name, other, core) or top.name, param2 = top.param2} end
						take.chosen = other
					else
						n = 0
					end
				end
				if n > 0 then
					named = true
					take[other] = (take[other] or 0) + n
					count = count - n
				end
			end
			if count > 0 then return nil end
		else
			if stock.count(self, item) < count then return nil end
			take[item] = (take[item] or 0) + count
		end
	end
	return take, node, top
end

-- `quiet` for the blocks of its time away, which go in many at once. `prefer` is the
-- project's swaps (family -> item), which the first substitute of a family is noted in.
local function make_step(self, step, plan, quiet, prefer)
	if step.kind == "cut" or step.kind == "clear" then
		core.remove_node(step.pos)
		if not quiet then
			core.sound_play("default_dig_crumbly", {pos = step.pos, gain = 0.5, max_hear_distance = 16}, true)
		end
		return true
	end
	local take, node, top = supply(self, step, prefer)
	if not take then return false end
	local chosen = take.chosen
	take.chosen = nil
	for item, count in pairs(take) do stock.take(self, item, count) end
	if chosen and prefer then
		local family = families.member(chosen).family
		prefer[family] = prefer[family] or chosen
	end
	core.set_node(step.pos, node)
	if step.top then
		local top_missing = template.compare({
			steps = {{kind = "place", pos = step.top.pos, node = top, custom = step.custom}},
			surface_mat = plan.surface_mat, cut_at = plan.cut_at,
		}, name_at)
		if #top_missing > 0 then core.set_node(step.top.pos, top) end
	end
	for item, count in pairs(step.returns or {}) do stock.add(self, item, count) end
	local def = core.registered_nodes[node.name]
	local sound = not quiet and def and def.sounds and def.sounds.place
	if sound then core.sound_play(sound, {pos = step.pos, max_hear_distance = 16}, true) end
	return true
end

-- The first step it can do now: past a cell someone stands in for a moment, though not
-- to a liquid while anything else is left, or the water would run out of unfinished walls.
local function next_step(session, now)
	local passed = false
	for _, step in ipairs(session.queue) do
		if (session.deferred[pos_key(step.pos)] or 0) > now then
			passed = true
		elseif step.pass == template.PASS_LIQUID and passed then
			return nil
		else
			return step
		end
	end
end

-- A step like this one, as good to do next, that it can reach from where it stands. Any
-- order within a layer is safe, and walking round a building for each row is what takes time.
local function reachable_alike(session, step, standing, reach, now)
	for _, other in ipairs(session.queue) do
		if other.pass == step.pass and other.kind == step.kind and other.pos.y == step.pos.y
			and (session.deferred[pos_key(other.pos)] or 0) <= now
			and vector.distance(standing, other.pos) <= reach then
			return other
		end
	end
end

local function drop_from_queue(session, step)
	for i, queued in ipairs(session.queue) do
		if queued == step then
			table.remove(session.queue, i)
			return
		end
	end
end

-- Places a step from where it stands, once it has looked that nothing has changed there.
-- Returns true if it placed it.
local function place_step(self, session, bench, project, plan, step, now)
	-- It may have changed since the last look.
	local missing, blocked = template.compare({
		steps = {step}, surface_mat = plan.surface_mat, cut_at = plan.cut_at,
	}, name_at)
	if #blocked > 0 or core.is_protected(step.pos, "") then
		project.blocked_at = step.pos
		set_state(bench, project, "blocked")
		return
	end
	if #missing == 0 then
		drop_from_queue(session, step)
		return
	end
	local placing_solid = step.node and is_solid_node(step.node.name)
	if placing_solid and occupied(step.pos) then
		session.deferred[pos_key(step.pos)] = now + DEFER_SECONDS
		return
	end
	local known = swaps_key(project)
	if not make_step(self, step, plan, false, project.swaps) then
		set_state(bench, project, "collecting")
		return
	end
	if swaps_key(project) ~= known then save_project(bench, project) end
	drop_from_queue(session, step)
	session.stuck = nil
	away.add_placed(session.live, is_high(project, step))
	-- Counted on from when the last block was due, not from now, so that a fraction of a second
	-- carries over; but never from more than a second back, so idling saves nothing up.
	local due = math.max(session.next_place or now, now - 1)
	session.next_place = due + setting_number("living_villages_builder_block_seconds", DEFAULT_BLOCK_SECONDS)
	session.hold_until = now + HOLD_SECONDS
	return true
end

-- Whether a block can go in above the layer still being laid: a block that falls only over one
-- already there.
local function supported(step)
	if core.get_item_group(step.node.name, "falling_node") == 0 then return true end
	return is_solid_at({x = step.pos.x, y = step.pos.y - 1, z = step.pos.z})
end

-- The high step to do next from this column: one like `step`, on its layer, or else the lowest
-- above it the column serves. Climbing is what takes time, so up a column it lays the stretch
-- of wall the column serves on every layer, not one layer a climb. Only solid blocks go in
-- ahead of the layer: what hangs on a wall, sits on soil or pours waits for its layer.
local function served_alike(session, project, box, step, column, now)
	local best
	for _, other in ipairs(session.queue) do
		local y = other.pos.y
		if other.pass == step.pass and other.kind == step.kind and y >= step.pos.y
			and (not best or y < best.pos.y)
			and (y == step.pos.y or (other.pass == template.PASS_SOLID and other.kind == "place" and supported(other)))
			and (session.deferred[pos_key(other.pos)] or 0) <= now
			and (not other.column or same_column(other.column, column))
			and is_high(project, other) and column_serves(box, column, other.pos) then
			if y == step.pos.y then return other end
			best = other
		end
	end
	return best
end

-- A turn up a column: up or down to the step's layer, or down and off if the work has moved on.
local function build_climbing(self, session, bench, project, plan, step, box, now)
	local state = climb.of(self)
	session.stuck = nil
	session.hold_until = now + HOLD_SECONDS
	if state.blocked then
		-- Something over the column: try another.
		session.skip[pos_key({x = state.x, y = state.ground + 1, z = state.z})] = now + SKIP_SECONDS
		come_down(self, bench)
		return
	end
	if state.leaving then
		come_down(self, bench)
		return
	end
	if not climb.arrived(self) then return end
	step = served_alike(session, project, box, step, state, now) or step
	-- The route has the next block from another column: on to it, rather than down this one to
	-- a layer it has done and up again.
	if step.column and not same_column(step.column, state) and assigned_spot(session, project.pos.y, step, now) then
		come_down(self, bench)
		return
	end
	local level = math.max(0, step.pos.y - state.ground - 1)
	local standing = {x = state.x, y = state.ground + level + 1, z = state.z}
	if not is_high(project, step) or not column_serves(box, state, step.pos)
		or vector.distance(standing, step.pos) > reach_of() then
		come_down(self, bench)
		return
	end
	if level ~= state.level then
		climb.go_to(self, level)
		return
	end
	climb.face(self, step.pos)
	return place_step(self, session, bench, project, plan, step, now)
end

-- A high step from the ground: to a column's cell, and up.
local function build_high(self, session, bench, project, step, box, now)
	-- Up there, running short means coming down for more, so it sets off with a full pouch; the
	-- route puts what this column lays first in it.
	local _, short = wanted_for(self, session.queue, project.swaps)
	if short then
		set_state(bench, project, "collecting")
		return
	end
	local column = assigned_spot(session, project.pos.y, step, now)
		or column_spot(session, box, project.pos.y, step.pos, now)
	if not column then
		session.stuck = "site"
		return
	end
	local here = self.object:get_pos()
	if across(here, column) <= 1.2 and math.abs(here.y - (column.y - 0.5)) < 1 then
		self.object:set_pos({x = column.x, y = column.y - 0.5, z = column.z})
		local state = climb.start(self, math.max(0, step.pos.y - column.y), {dismantle = true})
		project.scaffold = {x = state.x, z = state.z, ground = state.ground}
		project.reached = true
		save_project(bench, project)
		session.site_attempts, session.stuck = 0, nil
		session.hold_until = now + HOLD_SECONDS
		return
	end
	session.site_attempts = (session.site_attempts or 0) + 1
	if not project.reached and session.site_attempts > SITE_ATTEMPTS then
		return give_up_site(self, session, bench, project, box)
	end
	session.spot = column
	if walk_to(self, session, column, now) then session.stuck = nil else session.stuck = "site" end
end

local function build(self, session, bench, project, plan, now)
	if now < (session.next_place or 0) then
		session.hold_until = now + HOLD_SECONDS
		return
	end
	local step = next_step(session, now)
	if not step then
		session.stuck = "occupied"
		return
	end
	local box = footprint_of(project)
	if climb.of(self) then return build_climbing(self, session, bench, project, plan, step, box, now) end
	local here = self.object:get_pos()
	local at_spot = session.spot and vector.distance(here, session.spot) <= CHEST_REACH
	if at_spot and not project.reached then
		project.reached = true
		save_project(bench, project)
	end
	local standing = at_spot and session.spot or here
	if project.reached and not inside(box, here) then
		step = reachable_alike(session, step, standing, reach_of(), now) or step
	end
	if is_high(project, step) then return build_high(self, session, bench, project, step, box, now) end
	if not project.reached or inside(box, here) or vector.distance(standing, step.pos) > reach_of() then
		session.site_attempts = (session.site_attempts or 0) + 1
		if not project.reached and session.site_attempts > SITE_ATTEMPTS then
			return give_up_site(self, session, bench, project, box)
		end
		local spot = ring_spot(session, box, project.pos.y, step.pos, now)
		if not spot then
			session.stuck = "site"
			return
		end
		session.spot = spot
		if walk_to(self, session, spot, now) then session.stuck = nil else session.stuck = "site" end
		return
	end
	session.site_attempts = 0
	return place_step(self, session, bench, project, plan, step, now)
end

-- A started project's turn: what is left is read from the world, not remembered.
function work(self, session, bench, project, now)
	session.deferred = session.deferred or {}
	-- Anything but building is done on the ground.
	if climb.of(self) and project.state ~= "building" then
		session.hold_until = now + HOLD_SECONDS
		come_down(self, bench)
		return
	end
	if project.scaffold and not climb.of(self) and clear_old_scaffold(self, session, bench, project, now) then return end
	if project.state == "returning" then
		return return_leftovers(self, session, bench, now)
	end
	local plan = plan_of(bench, project)
	if not plan then
		save_project(bench, nil)
		return
	end
	if not plan.routed then plan_route(plan, project) end
	local looked = false
	if not session.queue or now >= (session.queue_at or 0) or #session.queue == 0 then
		looked = true
		local missing, blocked = template.compare(plan, name_at)
		session.queue, session.queue_at = missing, now + COMPARE_SECONDS
		if #blocked > 0 then
			project.blocked_at = blocked[1]
			set_state(bench, project, "blocked")
			return
		end
		if #missing == 0 then return finish_building(self, session, bench, project) end
	end
	if project.state == "blocked" then
		if looked then
			project.blocked_at = nil
			set_state(bench, project, "collecting")
		end
		return
	end
	if project.state == "collecting" then
		collect(self, session, bench, project, now)
	elseif project.state == "building" then
		for _ = 1, MAX_PER_TURN do
			if not build(self, session, bench, project, plan, now) or project.state ~= "building"
				or now < session.next_place or #session.queue == 0 then
				break
			end
		end
	end
end

-- Time away (builder_away.lua). A loaded Builder notes the time in its project every few
-- seconds, with whether it was getting on: collecting or building, at a site it has reached,
-- and not stuck. Its villager is unloaded while no player is near, so the first note after a
-- gap is the player coming back, and the gap's work hours are turned into blocks at a
-- fraction of the pace it kept on this project while watched. A project it had not started,
-- or was blocked or stuck on, gets nothing: the player must be there to see it under way.
local GETTING_ON = {collecting = true, building = true}

-- Takes from the chests what the step costs beyond what it carries, its family standing in
-- where it may. Returns whether it has it all.
local function pay(self, job, step, prefer)
	for item, count in pairs(step.cost or {}) do
		local order = step.swap == item and families.order(item, prefer, function(other)
			local held = stock.count(self, other)
			for _, chest in ipairs(job.chests) do held = held + stock.chest_count(chest, other) end
			return held
		end) or {item}
		local short = count
		for _, other in ipairs(order) do short = short - stock.count(self, other) end
		for _, other in ipairs(order) do
			for _, chest in ipairs(job.chests) do
				if short <= 0 then break end
				local held = stock.chest_count(chest, other)
				if held > 0 then short = short - stock.take_from_chest(self, chest, other, math.min(held, short)) end
			end
		end
		if short > 0 then return false end
	end
	return true
end

local function load_site(bench, project)
	if not core.load_area then return end
	local box = footprint_of(project)
	local measured = measure(project)
	if box and measured then
		core.load_area({x = box.x0 - 3, y = project.pos.y - 1, z = box.z0 - 3},
			{x = box.x1 + 3, y = project.pos.y + measured.size.y + 1, z = box.z1 + 3})
	end
	local radius = chest_radius()
	core.load_area(vector.subtract(bench, radius), vector.add(bench, radius))
end

local function start_catch_up(self, session, bench, project, gap)
	if not GETTING_ON[project.state] then return end
	local rates = away.rates(project.live)
	if not rates then return end
	local budget = common.work_seconds(gap, self) + (project.away_credit or 0)
	if budget <= 0 then return end
	local plan = plan_of(bench, project)
	if not plan then return end
	load_site(bench, project)
	local missing, blocked = template.compare(plan, name_at)
	-- Blocked or done already: the live turn says so.
	if #blocked > 0 or #missing == 0 then return end
	session.catch_up = {
		steps = missing, at = 1, budget = budget, rates = rates, built = 0, passed = false,
		factor = away.factor(core.settings and core.settings:get("living_villages_builder_away_factor")),
		chests = stock.find_chests(bench),
	}
	core.log("action", string.format("[living_villages] builder %s was away %d s, %d of them at work",
		tostring(self._id), gap, math.floor(budget)))
end

-- `credit` is what is left of its time when that ran out before the next block, kept for the
-- next time; when anything else stopped it, the rest is lost.
local function end_catch_up(self, session, bench, project, credit)
	local job = session.catch_up
	session.catch_up = nil
	session.queue = nil
	project.away_credit = credit
	if job.built > 0 then
		project.away_built = job.built
		core.log("action", string.format("[living_villages] builder %s placed %d blocks of a %s while away",
			tostring(self._id), job.built, project.building))
	end
	if project.state ~= "blocked" and not job.passed then
		local plan = plan_of(bench, project)
		local missing = plan and template.compare(plan, name_at)
		if missing and #missing == 0 then return finish_building(self, session, bench, project) end
	end
	save_project(bench, project)
end

-- Places the next of what it did while away, a server step's worth at a time, by the live
-- rules: in order, stopping at a foreign node, past a cell someone stands in, liquids last,
-- and paid for from what it carries and the chests by its bench.
local function catch_up(self, session, bench)
	local job = session.catch_up
	local project = M.load_project(bench)
	local plan = project and GETTING_ON[project.state] and plan_of(bench, project)
	if not plan then
		session.catch_up = nil
		return
	end
	local placed = 0
	local known = swaps_key(project)
	while job.at <= #job.steps and placed < AWAY_PER_STEP do
		local step = job.steps[job.at]
		if step.pass == template.PASS_LIQUID and job.passed then
			return end_catch_up(self, session, bench, project, nil)
		end
		local cost = away.cost(job.rates, job.factor, is_high(project, step))
		if job.budget < cost then return end_catch_up(self, session, bench, project, job.budget) end
		local missing, blocked = template.compare({
			steps = {step}, surface_mat = plan.surface_mat, cut_at = plan.cut_at,
		}, name_at)
		if #blocked > 0 or core.is_protected(step.pos, "") then
			project.blocked_at = step.pos
			project.state = "blocked"
			return end_catch_up(self, session, bench, project, nil)
		end
		if #missing > 0 then
			if step.node and is_solid_node(step.node.name) and occupied(step.pos) then
				job.passed = true
			elseif not pay(self, job, step, project.swaps) or not make_step(self, step, plan, true, project.swaps) then
				-- The chests ran out: what it would have done next waits for the player.
				return end_catch_up(self, session, bench, project, nil)
			else
				job.budget = job.budget - cost
				job.built = job.built + 1
				placed = placed + 1
			end
		end
		job.at = job.at + 1
	end
	if job.at > #job.steps then return end_catch_up(self, session, bench, project, nil) end
	if swaps_key(project) ~= known then save_project(bench, project) end
end

local function stamp(self, session, bench, now)
	if now < (session.stamp_at or 0) then return end
	session.stamp_at = now + STAMP_SECONDS
	local project = M.load_project(bench)
	if not project then return end
	local noted = project.away
	if not session.stamped and noted and now - noted.at >= AWAY_GAP then
		-- The window tells of the last time away only.
		project.away_built = nil
		if noted.ok and noted.id == self._id then start_catch_up(self, session, bench, project, now - noted.at) end
	end
	session.stamped = true
	project.live = project.live or away.new_tally()
	away.merge(project.live, session.live)
	session.live = away.new_tally()
	project.away = {
		at = now, id = self._id,
		ok = GETTING_ON[project.state] == true and project.reached == true and session.stuck == nil,
	}
	save_project(bench, project)
end

local function tick(self, session, bench, now)
	local project = take_order(self, bench, M.load_project(bench))
	if not project then
		choose(self, session, bench)
		session.next_at = now + TICK_SECONDS
		release(self, session)
		return
	end
	if (project.state == "finding_site" or project.state == "no_site" or project.state == "requires_materials")
		and not session.searching then
		project = reconsider(self, session, bench, project, now)
		if not project then
			session.next_at = now + TICK_SECONDS
			release(self, session)
			return
		end
	end
	if project.state == "finding_site" or project.state == "no_site" then
		if not session.searching and now >= (session.retry_at or 0) then
			start_search(self, session, bench, project)
		end
	elseif project.state == "requires_materials" then
		check_materials(self, session, bench, project, now)
	else
		if market.wanting(self) then market.clear(self) end
		work(self, session, bench, project, now)
	end
	session.away = WORKING[(M.load_project(bench) or {}).state] == true
	if not session.away then release(self, session) end
	session.next_at = now + (session.away and WORK_TICK_SECONDS or TICK_SECONDS)
end

-- Everything the status window shows.
function M.report(self)
	local bench = M.claimed_bench(self)
	if not bench then return {state = "no_bench"} end
	local project = M.load_project(bench)
	if not project then
		return {
			state = "choosing", bench = bench, at_work = common.is_work_time(self),
		}
	end
	local report = {
		state = project.state, building = project.building, reason = project.reason, site = project.pos, bench = bench,
		at_work = common.is_work_time(self), currency = materials.EMERALD,
	}
	if project.blocked_at and project.state == "blocked" then report.blocked = project.blocked_at end
	report.stuck = session_of(self).stuck
	report.away_built = project.away_built
	report.scaffold = climb.of(self) ~= nil
	local request = site_request(bench, project)
	if request then
		report.size = {x = request.size.x, y = request.height + 1, z = request.size.z}
		report.range = request.range
	end
	if project.pos then
		local found = M.materials_report(self, bench, project)
		if found then
			report.rows, report.left, report.total = found.rows, found.left, found.total
			report.blocked = report.blocked or found.blocked[1]
			for _, row in ipairs(found.rows) do
				row.price = row.missing > 0 and materials.sale_price(row.item) or nil
			end
		end
		report.earthwork = project.earthwork and (#project.earthwork.cuts + #project.earthwork.fills) or 0
	end
	return report
end

-- Sells a player one of what the project lacks and cannot easily be had. It goes in the
-- nearest chest with room, where the Builder will find it, or else to the player.
-- Returns true, or false and a reason (a message id for builder_status.lua).
function M.buy(self, player, item)
	local price = materials.sale_price(item)
	if not price then return false, "not_for_sale" end
	local bench = M.claimed_bench(self)
	local project = bench and M.load_project(bench)
	local found = project and project.pos and M.materials_report(self, bench, project)
	if not found then return false, "not_needed" end
	local needed = false
	for _, row in ipairs(found.rows) do
		if row.item == item and row.missing > 0 then needed = true end
	end
	if not needed then return false, "not_needed" end
	local here, there = self.object:get_pos(), player:get_pos()
	if not here or vector.distance(here, there) > BUY_DISTANCE then return false, "too_far" end
	local inv = player:get_inventory()
	local payment = materials.EMERALD .. " " .. price
	if not inv:contains_item("main", payment) then return false, "no_emeralds" end
	inv:remove_item("main", payment)
	local placed = false
	for _, chest in ipairs(found.chests) do
		if stock.add_to_chest(chest, item) then
			placed = true
			break
		end
	end
	if not placed then
		local left = inv:add_item("main", item)
		if not left:is_empty() then core.add_item(there, left) end
	end
	core.log("action", string.format("[living_villages] %s bought %s from builder %s for %d emeralds",
		player:get_player_name(), item, tostring(self._id), price))
	return true, placed and "in_chest" or "in_inventory"
end

-- common.activity_override: a Builder with a project in hand is not called back to its bench.
function M.activity_override(villager, stage)
	if stage ~= "work" then return nil end
	-- Off to buy materials (trade_trips.lua): not called back to the bench either.
	if villager._villages_builder and villager._villages_trade_trip then return "build" end
	local session = sessions[villager]
	if session and session.away then return "build" end
	return nil
end

function M.install(def, navigation, index)
	navigation_api, village_index = navigation, index
	local status = dofile(core.get_modpath("living_villages") .. "/builder_status.lua")
	dofile(core.get_modpath("living_villages") .. "/builder_giveme.lua").install(M)
	if core.override_item then dofile(core.get_modpath("living_villages") .. "/builder_bench_menu.lua").install(M) end
	local original_activate = def.on_activate
	local original_custom = def.do_custom
	local original_gopath = def.gopath
	local original_rightclick = def.on_rightclick

	-- The flag is saved like any other field; recover it for a Builder that lost it.
	def.on_activate = function(self, staticdata, dtime)
		local result = original_activate(self, staticdata, dtime)
		if not self.child and self._profession == PROFESSION and self._id and M.claimed_bench(self) then
			self._villages_builder = true
		end
		return result
	end

	def.do_custom = function(self, dtime)
		local now = core.get_gametime()
		-- Before the jobs inside: a house's own villager is never offered another one.
		if self._bed and eligible(self) then
			local session = session_of(self)
			if now >= session.next_claim then
				session.next_claim = now + CLAIM_SECONDS
				claim_as_owner(self)
			end
		end
		local result = original_custom(self, dtime)
		if self._villages_builder and self._profession ~= PROFESSION then
			-- Vanilla took the job away with the bench. What it carried is not lost.
			self._villages_builder = nil
			stock.drop_all(self, self.object:get_pos())
			core.log("action", string.format("[living_villages] villager %s is no longer a builder", tostring(self._id)))
		end
		-- Up a column, init.lua holds it there and returns false. Off work, or out of a job, it
		-- comes down; otherwise it works on from up there.
		local climbing = climb.of(self) ~= nil
		if climbing and (not self._villages_builder or not M.claimed_bench(self) or not common.is_work_time(self)) then
			come_down(self, M.claimed_bench(self))
			return false
		end
		-- Ahead of the returns for a walk or a rest: the time is noted asleep too, and a walk is
		-- work as much as placing a block is.
		local bench = self._villages_builder and not self.child and M.claimed_bench(self)
		if bench then
			local session = session_of(self)
			stamp(self, session, bench, now)
			if session.catch_up then
				catch_up(self, session, bench)
				if climbing then return false end
				return result
			end
			local working = session.away and common.is_work_time(self)
			if working and session.tallied_at then
				away.add_seconds(session.live, math.min(now - session.tallied_at, TALLY_MAX_SECONDS))
			end
			session.tallied_at = working and now or nil
		end
		if (result == false and not climbing) or self.following or self.state == "gowp" then return result end
		if eligible(self) then
			if not self._villages_farm_seek and (common.is_work_time(self) or common.schedule_stage(nil, self) == "free") then
				local session = session_of(self)
				if now >= (session.next_seek or 0) then
					session.next_seek = now + CLAIM_SECONDS
					seek_bench(self, session, now)
				end
			end
			return result
		end
		if not self._villages_builder then return result end
		local session = session_of(self)
		if not bench or not common.is_work_time(self) then
			if session.away then release(self, session) end
			return result
		end
		-- The way the farmer does it: a trip that ended is looked at, and one still being
		-- planned is waited for.
		if self._villages_farm_target then
			local route = self._villages_farm_route
			if route and route.status == "planning" then return result end
			if route and route.status == "retry" then
				session.skip[pos_key(self._villages_farm_target)] = now + SKIP_SECONDS
			end
			self._villages_farm_target = nil
			self._villages_farm_route = nil
		end
		if now >= session.next_at then tick(self, session, bench, now) end
		if climb.of(self) then return false end
		if self.state ~= "gowp" and session.hold_until >= now then
			hold_still(self)
			-- As for a fishing session: do_states would turn a standing villager away.
			return false
		end
		return result
	end

	-- A Builder works only at a bench; refuse vanilla's trips to any other workstation
	-- rather than walk there and release it on arrival (as keeper.lua).
	def.gopath = function(self, target, callback_arrived, prioritised, market_token)
		if self._villages_builder and target then
			local node = core.get_node_or_nil(target)
			if node and common.is_workstation_node(node.name) then return false end
		end
		return original_gopath(self, target, callback_arrived, prioritised, market_token)
	end

	def.on_rightclick = function(self, clicker)
		if self._villages_builder and not self.child and clicker and clicker.is_player and clicker:is_player() then
			status.show(clicker:get_player_name(), self, M)
			return
		end
		return original_rightclick(self, clicker)
	end
end

-- One line for the Lookup Tool inspector (diagnostic.lua).
function M.status(self)
	if not self._villages_builder then return "not a builder" end
	local bench = M.claimed_bench(self)
	if not bench then return "no claimed bench" end
	local project = M.load_project(bench)
	if not project then return "choosing what to build" end
	return project.state .. " (" .. project.building
		.. (project.pos and (" at " .. core.pos_to_string(project.pos)) or "") .. ")"
end

return M

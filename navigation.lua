-- Bed-directed navigation on top of VoxeLibre's gopath API.  Keep the game's
-- bed claims, but direct trips to an open square beside a bed and retain
-- enough state for useful diagnostics. The planner chooses every route (#163)
-- and the follower walks it (#164).
local core = minetest
local common = dofile(core.get_modpath("living_villages") .. "/common.lua")
local is_work_time = common.is_work_time
local is_home_time = common.is_home_time
local is_workstation_node = common.is_workstation_node
-- A cleric's jobsite (cleric.lua), claimed by this mod rather than vanilla.
local PULPIT = "living_villages:pulpit"
local cells = dofile(core.get_modpath("living_villages") .. "/cells.lua")
local planner = dofile(core.get_modpath("living_villages") .. "/planner.lua")
local doors = dofile(core.get_modpath("living_villages") .. "/doors.lua")
local route_queue = dofile(core.get_modpath("living_villages") .. "/route_queue.lua")
local follower = dofile(core.get_modpath("living_villages") .. "/follower.lua")
local game = dofile(core.get_modpath("living_villages") .. "/game.lua")
local trade_names = dofile(core.get_modpath("living_villages") .. "/trade_names.lua")
local mineclonia_claims = dofile(core.get_modpath("living_villages") .. "/mineclonia_claims.lua")
local RETRY_SECONDS = 30
local FAILURE_WAIT = 30
-- A walk the follower gave up on (no progress, a villager in the way, off the
-- route) is planned again from where the villager stands, this many times.
local MAX_REPLANS = 2
-- The planner's reach: one setting for the search box and one for the number of
-- nodes it may expand (#162).
local function planner_range()
	return tonumber(core.settings and core.settings:get("living_villages_route_range")) or 48
end
-- The search box is centred on the villager, but a target found by a wider
-- rule (the church is searched 48 from the bed, the villager may be elsewhere)
-- can lie outside it (#182). The box grows to cover the farthest target plus a
-- margin for detours, up to a hard cap that keeps searches cheap.
local RANGE_MARGIN = 16
local RANGE_CAP = 128
local function planner_max_nodes()
	return tonumber(core.settings and core.settings:get("living_villages_route_max_nodes")) or 4096
end
-- A far trip needs more nodes than a near one. Over hill ground a route is
-- several times longer than the straight line (a 70 node trip took 250 to 310
-- steps and 4500 to 8600 expanded nodes, #252), and route length follows the
-- Manhattan distance. The budget is the setting up to 48 nodes (|dx| + |dz|) to
-- the nearest target, then grows with the square of the distance, to five times
-- the setting. Searches are time-sliced (route_queue.lua), so a larger one
-- waits longer; it does not stall the server.
local BUDGET_FULL_REACH = 48
local BUDGET_MAX_FACTOR = 5
local function nodes_for_reach(reach)
	local base = planner_max_nodes()
	local scaled = base * (reach / BUDGET_FULL_REACH) ^ 2
	return math.floor(math.min(base * BUDGET_MAX_FACTOR, math.max(base, scaled)))
end
-- A far search that found no route is not repeated every 30 s: the wait doubles
-- with each consecutive failure, to FAR_BACKOFF_MAX, and starts over once the
-- villager has moved FAR_BACKOFF_RESET nodes from where it last failed, or
-- found a route.
local FAR_BACKOFF_MAX = 240
local FAR_BACKOFF_RESET = 20
local function backoff_seconds(failures)
	return math.min(FAR_BACKOFF_MAX, FAILURE_WAIT * 2 ^ (failures - 1))
end
local PATHFINDING = "gowp"
local DOOR_USE_RADIUS = 2.5
-- Door closes must outlive the villager that scheduled them: an entity can be
-- unloaded or despawned while another villager is still passing through.
local deferred_door_closes = {}
-- Shoreline stand routing (#72): how close another villager must be to a
-- candidate stand to count as already occupying it. Matches the bed
-- occupancy radius in init.lua's occupied_by_other.
local STAND_OCCUPANCY_RADIUS = 0.6

-- Villagers whose next job search is job_seek.lua's, for the one gopath call
-- that starts it: the block it chose.
local job_trips = setmetatable({}, {__mode = "k"})

local function same_pos(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

local function node_def(pos)
	local node = core.get_node_or_nil(pos)
	return node and core.registered_nodes[node.name]
end

local function wooden_door_at(pos)
	local node = core.get_node_or_nil(pos)
	if node and core.get_item_group(node.name, "door") > 0
		and core.get_item_group(node.name, "door_iron") == 0 then
		return pos
	end
end

local function iron_door_at(pos)
	local node = core.get_node_or_nil(pos)
	return node and core.get_item_group(node.name, "door") > 0
		and core.get_item_group(node.name, "door_iron") > 0 and pos
end

-- Any door: wooden ones the villager works, iron ones it walks through only
-- while a player has them open.
local function door_at(pos)
	return wooden_door_at(pos) or iron_door_at(pos)
end

-- What crossing a door's cell by `entry` and out by `exit` takes (see
-- doors.crossing), where `pos` is either half of the door. nil when there is
-- no judgeable door there. An iron door is never toggled: it is crossed as
-- it stands, or not at all.
local function door_crossing(pos, entry, exit)
	local node = door_at(pos) and core.get_node_or_nil(pos)
	if not node then return nil end
	local verdict = doors.crossing(node, core.registered_nodes[node.name],
		doors.sides_toward(pos, entry), doors.sides_toward(pos, exit), cells.door_state(pos))
	if verdict == "toggle" and iron_door_at(pos) then return false end
	return verdict
end

local function door_is_in_use(door, ignored_object)
	for _, object in ipairs(core.get_objects_inside_radius(door, DOOR_USE_RADIUS)) do
		if object ~= ignored_object then
			local entity = object:get_luaentity()
			if entity and entity.name == "mobs_mc:villager" and entity.state == PATHFINDING then
				return true
			end
		end
	end
	return false
end

local function flush_deferred_door_closes()
	for key, deferred in pairs(deferred_door_closes) do
		if not wooden_door_at(deferred.action.target) then
			deferred_door_closes[key] = nil
		elseif not door_is_in_use(deferred.action.target, deferred.object) then
			deferred_door_closes[key] = nil
			deferred.close()
		end
	end
end

if core.register_globalstep then
	core.register_globalstep(flush_deferred_door_closes)
end

-- raised_ok additionally checks node_pos.y + 1 at each offset: a fishing
-- spot's water tile itself is at the water's surface height, but a natural
-- shore commonly sits a block above that (sand or dirt right up to and
-- including the water's own y level, so the walkable ground -- and the
-- stand on it -- is the block above, not beside). Bed/jobsite/farm-plot
-- anchors are player-placed at their surrounding floor's own height, so
-- they have no use for this and leave it off.
local function approaches(node_pos, cardinal_only, raised_ok)
	local result = {}
	local offsets = {
		{x = 1, z = 0}, {x = -1, z = 0}, {x = 0, z = 1}, {x = 0, z = -1},
		{x = 1, z = 1}, {x = 1, z = -1}, {x = -1, z = 1}, {x = -1, z = -1},
	}
	local heights = raised_ok and {0, 1} or {0}
	for index, offset in ipairs(offsets) do
		if cardinal_only and index > 4 then break end
		for _, dy in ipairs(heights) do
			local pos = {x = node_pos.x + offset.x, y = node_pos.y + dy, z = node_pos.z + offset.z}
			if cells.is_open(pos, {thin = true}) and cells.is_open({x = pos.x, y = pos.y + 1, z = pos.z})
				and cells.has_floor(pos) then
				table.insert(result, pos)
			end
		end
	end
	return result
end

-- Water cannot hold node meta reliably (#72), so stand spacing is checked
-- live against other loaded villagers instead of through a claim registry.
-- That makes stale claims impossible; the cost is that two fishermen can
-- briefly race for the same stand.
local function stand_occupied(self, pos)
	for _, object in ipairs(core.get_objects_inside_radius(pos, STAND_OCCUPANCY_RADIUS)) do
		if object ~= self.object then
			local entity = object:get_luaentity()
			if entity and entity.name == "mobs_mc:villager" then return true end
		end
	end
	return false
end

local function unoccupied_candidates(self, candidates)
	local result = {}
	for _, candidate in ipairs(candidates) do
		if not stand_occupied(self, candidate) then table.insert(result, candidate) end
	end
	return result
end

local function has_claimed_bed(self)
	if not self._bed or not self._id then return false end
	local node = core.get_node_or_nil(self._bed)
	if not node or core.get_item_group(node.name, "bed") ~= 1 then return false end
	local meta = core.get_meta(self._bed)
	if meta:get_string("villager") ~= self._id or meta:get_string("player") ~= "" then
		return false
	end
	local top = mcl_beds.get_bed_top(self._bed)
	return core.get_meta(top):get_string("player") == ""
end

local has_claimed_jobsite = common.has_claimed_jobsite

-- A player's respawn bed: mcl_spawn writes the player's name into the meta of
-- the half the player clicked, but vanilla's bed search (find_closest_bed)
-- reads only the top, so a bed set from its foot looked free to a villager.
local function is_bed_bottom(pos)
	local node = pos and core.get_node_or_nil(pos)
	return node ~= nil and core.get_item_group(node.name, "bed") > 0 and node.name:find("_bottom", 1, true) ~= nil
end

local function player_bed(bottom)
	if core.get_meta(bottom):get_string("player") ~= "" then return true end
	local top = mcl_beds.get_bed_top(bottom)
	return top ~= nil and core.get_meta(top):get_string("player") ~= ""
end

-- The nearest bed within vanilla's 48 that neither a villager nor a player holds.
local BED_SEARCH = 48
local function free_bed_near(pos)
	local best, best_distance
	local found = core.find_nodes_in_area(vector.subtract(pos, BED_SEARCH), vector.add(pos, BED_SEARCH), {"group:bed"})
	for _, bed in ipairs(found or {}) do
		if is_bed_bottom(bed) and core.get_meta(bed):get_string("villager") == "" and not player_bed(bed) then
			local distance = vector.distance(pos, bed)
			if not best_distance or distance < best_distance then best, best_distance = bed, distance end
		end
	end
	return best
end

local has_farm_target = common.has_farm_target

local function has_fish_target(self)
	return self._villages_fish_target ~= nil and common.is_surface_water(self._villages_fish_target)
end

-- The evening trip (#16) heads for a jukebox, a tavern's one fixed landmark.
local function has_tavern_target(self)
	local pos = self._villages_tavern_target
	local node = pos and core.get_node_or_nil(pos)
	return node ~= nil and node.name == "mcl_jukebox:jukebox"
end

local function is_tavern_time(self)
	return common.schedule_stage(nil, self) == "tavern"
end

local function stop(self)
	self.state = "stand"
	self._target = nil
	self.current_target = nil
	self.waypoints = nil
	self.callback_arrived = nil
	self._villages_blocked_door = nil
	self._villages_follow = nil
	self.object:set_velocity(vector.zero())
end

local function set_route(self, route_field, route)
	local previous = self[route_field]
	if route_field == "_villages_job_search_route" and previous and previous.id then
		local search = self._villages_job_search_diagnostics
		if search and search.route_id == previous.id
			and (search.state == "waiting" or search.state == "yielded" or search.state == "running") then
			route_queue.cancel(search.job_id)
			search.state = "superseded"
		end
	end
	self._villages_route_id = (self._villages_route_id or 0) + 1
	route.id = self._villages_route_id
	local pos = self.object:get_pos()
	route.last_progress_at = core.get_gametime()
	route.last_progress_pos = pos and vector.new(pos) or nil
	self._villages_follow_failed = nil
	self[route_field] = route
	return route
end

-- A walk that ends any way but arriving tells its caller, once, if the caller asked
-- (gopath's callback given as {arrived = fn, lost = fn}): lost(entity, reason). Only a
-- trip still on its way (planning or travelling) is lost; its handler must not start a
-- walk of its own, since the route it belonged to is still being taken down.
local function report_lost(self, route, reason)
	local lost = route and (route.status == "planning" or route.status == "travelling") and route.lost
	if not lost then return end
	route.lost = nil
	lost(self, reason)
end

local function cancel_route(self, route_field)
	local route = self[route_field]
	report_lost(self, route, "canceled")
	if route_field == "_villages_job_search_route" and route then
		local search = self._villages_job_search_diagnostics
		if search and search.route_id == route.id
			and (search.state == "waiting" or search.state == "yielded" or search.state == "running") then
			route_queue.cancel(search.job_id)
			search.state = "canceled"
		end
	end
	self[route_field] = nil
	local follow = self._villages_follow
	local owns_follow = route and follow and follow.route_field == route_field and follow.route_id == route.id
	local another_route = false
	if not follow then
		for _, field in ipairs({"_villages_bed_route", "_villages_job_route", "_villages_farm_route",
			"_villages_fish_route", "_villages_job_search_route", "_villages_tavern_route", "_villages_goto_route"}) do
			local other = self[field]
			if other and other.status == "travelling" then another_route = true; break end
		end
	end
	if route and route.status == "travelling" and self.state == PATHFINDING
		and (owns_follow or (not follow and not another_route)) then
		stop(self)
	end
end

local function fail(self, route_field, reason, target, retry_seconds, planner_report)
	local now = core.get_gametime()
	local previous = self[route_field]
	report_lost(self, previous, reason)
	set_route(self, route_field, {
		status = "retry", reason = reason, retry_at = now + (retry_seconds or RETRY_SECONDS),
		target = target and vector.new(target) or nil,
		planner = planner_report,
		market_token = previous and previous.market_token,
		-- Kept so only the same walk waits out the retry (gopath).
		goal = previous and previous.goal and vector.new(previous.goal) or nil,
	})
	local follow = self._villages_follow
	if previous and follow and follow.route_field == route_field and follow.route_id == previous.id then
		stop(self)
	end
end

-- Native path callbacks can fire after a route was canceled or replaced. Only
-- the route that created a callback may act on its behalf.
local function owns_route(entity, route_field, route_id)
	local route = entity[route_field]
	return route and route.status == "travelling" and route.id == route_id
end

local function complete_route(entity, route_field, route_id, target, callback_arrived, sleep)
	local route = entity[route_field]
	entity[route_field] = {
		status = "arrived", id = route_id, target = vector.new(target),
		market_token = route.market_token,
	}
	if sleep then entity.order = "sleep" end
	if callback_arrived then return callback_arrived(entity, target) end
end

local function arrival_callback(route_field, route_id, target, callback_arrived, sleep)
	return function(entity)
		if not owns_route(entity, route_field, route_id) then return end
		return complete_route(entity, route_field, route_id, target, callback_arrived, sleep)
	end
end

-- Whether the villager stands on a route's last cell: within a node of it across and
-- not a storey off.
local function at_route_end(self, target)
	local pos = self.object:get_pos()
	if not pos then return false end
	local dx, dz = pos.x - target.x, pos.z - target.z
	return dx * dx + dz * dz <= 1 and math.abs(pos.y - target.y) < 1
end

local function path_cost(path)
	local cost = 0
	for index = 2, #path do
		cost = cost + 1 + math.abs(path[index].y - path[index - 1].y) * 0.25
	end
	return cost
end

-- The edge of the villager's own cell that a door's leaf lies on, when it
-- stands in a door's cell (beside its leaf), or nil.
local function own_door_leaf(origin)
	for y = origin.y - 1, origin.y + 1 do
		local at = {x = origin.x, y = y, z = origin.z}
		local node = core.get_node_or_nil(at)
		if node and core.get_item_group(node.name, "door") > 0 then
			return (doors.leaf_sides(node, core.registered_nodes[node.name], cells.door_state(at)))
		end
	end
end

local function nearest_walk_position(pos)
	local origin = vector.round(pos)
	-- A villager pressed against an iron door stands in the door's cell, which
	-- is no walk position. The nearest one may be across the leaf, inside: the
	-- planner then started there, found the way in free, and the villager
	-- pushed at the door for ever (the Mod world, 2026-11-30). Never start
	-- across the leaf of the door it stands beside.
	local leaf = own_door_leaf(origin)
	local best, best_distance
	for x = origin.x - 1, origin.x + 1 do
		for y = origin.y - 2, origin.y + 2 do
			for z = origin.z - 1, origin.z + 1 do
				local candidate = {x = x, y = y, z = z}
				local across = false
				if leaf then
					for _, side in ipairs(doors.sides_toward(origin, candidate)) do
						if side == leaf then across = true end
					end
				end
				if not across and cells.can_stand(candidate) then
					local dx, dy, dz = x - pos.x, y - pos.y, z - pos.z
					local distance = dx * dx + dy * dy + dz * dz
					if not best_distance or distance < best_distance then
						best, best_distance = candidate, distance
					end
				end
			end
		end
	end
	return best
end

local function sapling_at(pos)
	local node = core.get_node_or_nil(pos)
	return node ~= nil and core.get_item_group(node.name, "sapling") > 0
end

-- `avoid` lists positions (a villager that was in the way) whose cells the
-- route may not use, and no cell holding a sapling is used but a target.
local function plan_stair_route(self, candidates, avoid, on_progress)
	local start = self.object:get_pos()
	start = start and nearest_walk_position(start)
	if not start then return nil, nil, "stair planner found no nearby walk position" end
	-- Fail fast: an approach nobody can stand in is not worth a search.
	local standable = {}
	for _, candidate in ipairs(candidates) do
		if cells.can_stand(candidate) then table.insert(standable, candidate) end
	end
	candidates = standable
	if #candidates == 0 then
		return nil, nil, "stair planner found no route after 0 nodes", nil, {
			start = vector.new(start), candidates = {}, status = "unreachable", searched = 0, trail = {},
		}
	end
	local targets = {}
	for _, target in ipairs(candidates) do targets[target.x .. ":" .. target.y .. ":" .. target.z] = target end
	-- Bed approaches share nearly all of their map search. Search them as one
	-- multi-goal route so two open sides do not each consume the full budget.
	local function distance_to_target(pos)
		local best
		for _, target in pairs(targets) do
			local distance = math.abs(pos.x - target.x) + math.abs(pos.z - target.z) + math.abs(pos.y - target.y)
			if not best or distance < best then best = distance end
		end
		return best
	end
	local function can_stand(pos)
		-- A sapling is stepped around, unless it is where the walk ends: a tree that grows
		-- with a villager standing in it suffocates it, as one may have killed a forager
		-- tending its grove (ColonyFood, 2026-11-13).
		if not targets[pos.x .. ":" .. pos.y .. ":" .. pos.z] and sapling_at(pos) then return false end
		for _, spot in ipairs(avoid or {}) do
			if math.floor(spot.x + 0.5) == pos.x and math.floor(spot.z + 0.5) == pos.z
				and math.abs(math.floor(spot.y + 0.5) - pos.y) <= 1 then
				return false
			end
		end
		return cells.can_stand(pos)
	end
	local range = planner_range()
	local nearest_reach
	for _, target in pairs(targets) do
		local reach = math.max(math.abs(target.x - start.x), math.abs(target.y - start.y),
			math.abs(target.z - start.z))
		range = math.max(range, math.min(RANGE_CAP, reach + RANGE_MARGIN))
		local manhattan = math.abs(target.x - start.x) + math.abs(target.z - start.z)
		nearest_reach = math.min(nearest_reach or manhattan, manhattan)
	end
	local path, visited, status, details = planner.find_path(start, can_stand, function(pos)
		return targets[pos.x .. ":" .. pos.y .. ":" .. pos.z] ~= nil
	end, {
		range = range,
		max_nodes = nodes_for_reach(nearest_reach),
		checkpoint = route_queue.checkpoint,
		progress = on_progress,
		heuristic = distance_to_target,
		distance = distance_to_target,
		clear = cells.can_move,
		-- A door's leaf can block a turn inside its cell even when it clears a
		-- straight crossing, or the reverse (#121).
		gate = door_at,
		crossing = function(from_pos, door, to_pos)
			return door_crossing(door, from_pos, to_pos) ~= false
		end,
	})
	if on_progress then on_progress(visited) end
	local report = {
		start = vector.new(start), candidates = {}, status = status, searched = visited, reach = nearest_reach,
		closest = details and details.closest and vector.new(details.closest) or nil,
		closest_distance = details and details.closest_distance or nil,
		closest_cost = details and details.closest_cost or nil,
		trail = {},
	}
	for _, target in pairs(targets) do table.insert(report.candidates, vector.new(target)) end
	for _, pos in ipairs(details and details.closest_path or {}) do table.insert(report.trail, vector.new(pos)) end
	if path then
		local target = path[#path]
		return target, path, nil, path_cost(path), report
	end
	local outcome = status == "search_limit" and "reached its search limit" or "found no route"
	return nil, nil, string.format("stair planner %s after %d nodes", outcome, visited), nil, report
end

local function has_traded(self)
	if not self._trades or not core.deserialize then return false end
	local trades = core.deserialize(self._trades)
	if type(trades) ~= "table" then return false end
	for _, trade in pairs(trades) do
		if type(trade) == "table" and trade.traded_once then return true end
	end
	return false
end

local function better_jobsite(pos, site, cost, best)
	if not best or cost < best.cost then return true end
	if cost ~= best.cost then return false end
	local distance, best_distance = vector.distance(pos, site), vector.distance(pos, best.site)
	if distance ~= best_distance then return distance < best_distance end
	if site.x ~= best.site.x then return site.x < best.site.x end
	if site.y ~= best.site.y then return site.y < best.site.y end
	return site.z < best.site.z
end

-- Do not claim here: native get_a_job still finds this station within one
-- block and invokes its own employ function after the villager arrives.
-- With a chosen site (job_seek.lua), only that block is planned to.
local function job_search_target(self, progress, chosen)
	if self._jobsite or not self._id then return end
	local pos = self.object:get_pos()
	if not pos then return end
	local sites
	if chosen then
		sites = {vector.new(chosen)}
	else
		local range = planner_range()
		local minp = {x = pos.x - range, y = pos.y - range, z = pos.z - range}
		local maxp = {x = pos.x + range, y = pos.y + range, z = pos.z + range}
		sites = core.find_nodes_in_area(minp, maxp, common.workstation_search_nodes())
	end
	if progress then progress.total = #sites end
	local profession = has_traded(self) and self._profession and trade_names.ours(self._profession) or nil
	local best
	for index, site in ipairs(sites) do
		route_queue.checkpoint()
		if progress then progress.current_candidate = vector.new(site) end
		if progress then progress.pending = route_queue.pending() end
		local node = core.get_node_or_nil(site)
		if node and core.get_meta(site):get_string("villager") == ""
			and (not profession or common.workstation_profession(node.name) == profession) then
			-- Native employ uses find_node_near(..., 1, ...); a diagonal
			-- destination is not close enough to complete the native claim.
			local candidates = approaches(site, true)
			local node_base = progress and progress.nodes_searched or 0
			local stair_target, stair_path, _, stair_cost = plan_stair_route(self, candidates, nil, function(nodes)
				if progress then
					progress.nodes_searched = node_base + nodes
					progress.last_progress_at = core.get_gametime()
					progress.pending = route_queue.pending()
				end
			end)
			if stair_target and stair_path and better_jobsite(pos, site, stair_cost, best) then
				best = {site = site, candidates = candidates, target = stair_target,
					planner_path = stair_path, cost = stair_cost}
			end
		end
		if progress then
			progress.examined = index
			progress.current_candidate = nil
			progress.last_progress_at = core.get_gametime()
			progress.pending = route_queue.pending()
		end
	end
	return best
end

-- Whether `pos` is on a bed whose headroom is too low to walk from.
local function on_cramped_bed(pos)
	local node = core.get_node_or_nil({x = math.floor(pos.x + 0.5), y = common.feet_node(pos), z = math.floor(pos.z + 0.5)})
	return node ~= nil and core.get_item_group(node.name, "bed") > 0 and not cells.has_head_room(pos)
end

-- Whether a villager on the bed at `pos` may be set down on the walk cell
-- `cell`: next to it, at most a step away, and not through a wall corner.
local function can_set_down(pos, cell)
	local bed = {x = math.floor(pos.x + 0.5), y = common.feet_node(pos), z = math.floor(pos.z + 0.5)}
	local dx, dz = cell.x - bed.x, cell.z - bed.z
	if math.abs(dx) > 1 or math.abs(dz) > 1 or math.abs(cell.y - bed.y) > 1 then return false end
	if not cells.can_move(bed, cell) then return false end
	if dx ~= 0 and dz ~= 0 then
		return cells.can_stand({x = bed.x + dx, y = cell.y, z = bed.z}) and cells.can_stand({x = bed.x, y = cell.y, z = bed.z + dz})
	end
	return true
end

-- Sets the villager walking the planner's `path`: waypoints, door actions, and
-- the follower (follower.lua) in state gowp.
-- A claimed bed or jobsite no route reaches is let go (a player's house shut
-- with an iron door, the Mod world 2026-11-30), after this many searches in a
-- row found none, so the villager stops trying and another place can be had.
-- Only searches within BUDGET_FULL_REACH count: a villager far from home has
-- not shown its claim to be shut off.
local CLAIM_ROUTES = {_villages_bed_route = "bed", _villages_job_route = "jobsite"}
local function unreachable_tries()
	return tonumber(core.settings and core.settings:get("living_villages_unreachable_claim_tries")) or 5
end
local claim_released = {}

local function release_claim(self, kind)
	local pos = kind == "bed" and self._bed or self._jobsite
	if not pos then return end
	-- Mineclonia owns its claims: let it go there.
	if game.mineclonia and mineclonia_claims.release(self, kind, "unreachable") then
		core.log("action", string.format("[living_villages] villager %s lets go of its %s at %s: no way there",
			tostring(self._id), kind, core.pos_to_string(pos)))
		for _, callback in ipairs(claim_released) do callback(self, kind, pos) end
		return
	end
	local node = core.get_node_or_nil(pos)
	if node and self._id and core.get_meta(pos):get_string("villager") == self._id then
		core.get_meta(pos):set_string("villager", "")
	end
	if kind == "bed" then
		self._bed = nil
		self._villages_bed_exit, self._villages_bed_exit_bed = nil, nil
		if self.order == "sleep" then self.order = nil end
	else
		self._jobsite = nil
	end
	core.log("action", string.format("[living_villages] villager %s lets go of its %s at %s: no way there",
		tostring(self._id), kind, core.pos_to_string(pos)))
	for _, callback in ipairs(claim_released) do callback(self, kind, pos) end
end

-- Counts a search for the route to a claim: `found`, or the planner's report.
local function note_claim_route(self, route_field, found, report)
	local kind = CLAIM_ROUTES[route_field]
	local claim = kind == "bed" and self._bed or kind == "jobsite" and self._jobsite or nil
	if not claim then return end
	local record = self._villages_unreachable or {}
	if found then
		record[kind] = nil
		self._villages_unreachable = next(record) and record or nil
		return
	end
	if not report or (report.status ~= "unreachable" and report.status ~= "search_limit")
		or not report.reach or report.reach > BUDGET_FULL_REACH then
		return
	end
	local at = core.pos_to_string(claim)
	local entry = record[kind]
	if not entry or entry.at ~= at then entry = {at = at, count = 0} end
	entry.count = entry.count + 1
	record[kind] = entry
	self._villages_unreachable = record
	if entry.count >= unreachable_tries() then
		record[kind] = nil
		self._villages_unreachable = next(record) and record or nil
		release_claim(self, kind)
	end
end

local function start_route(self, target, path, arrived, route_field, route_id)
	if not path or #path == 0 then return false end
	local waypoints = {}
	for _, pos in ipairs(path) do
		table.insert(waypoints, {pos = vector.new(pos), failed_attempts = 0})
	end
	-- A waypoint's action fires when the mover leaves it for the next one. The
	-- final waypoint is never left, so a close action attached there (the
	-- destination sits just past the door) would never run; close on arrival
	-- instead (#60).
	local trailing_door
	-- A villager standing in the door's own cell (i == 1) opens it from there.
	for i = 1, #waypoints do
		local door = (i > 1 or waypoints[2]) and door_at(waypoints[i].pos)
		if door then
			waypoints[math.max(i - 1, 1)].action = {type = "door", action = "open", target = vector.new(door)}
			if waypoints[i + 1] then
				if i + 1 == #waypoints then
					trailing_door = vector.new(door)
				else
					waypoints[i + 1].action = {type = "door", action = "close", target = vector.new(door)}
				end
			end
		end
	end
	local pos = self.object:get_pos()
	-- A villager on a bed top under a low ceiling (a woken sleeper left where it
	-- lay) cannot walk: its head is in the ceiling. Set it down on the cell the
	-- planner started from, as waking does (#191).
	if pos and self.object.set_pos and on_cramped_bed(pos) then
		if can_set_down(pos, path[1]) then
			pos = cells.standing_position(path[1])
			core.log("action", string.format("[living_villages] villager %s stood on a bed it cannot walk from; set down at %s",
				tostring(self._id), core.pos_to_string(pos, 1)))
			self.object:set_pos(pos)
		else
			core.log("action", string.format("[living_villages] villager %s stands on a bed it cannot walk from and has no safe cell beside it",
				tostring(self._id)))
		end
	end
	local current = table.remove(waypoints, 1)
	-- A start waypoint that opens a door stays: dropped as "already there", it
	-- took the open action with it and the villager walked into the shut door (#202).
	while current and pos and not current.action and vector.distance(pos, current.pos) < 0.5 do
		current = table.remove(waypoints, 1)
	end
	if not current then return false end
	self._target = vector.new(target)
	if trailing_door then
		local door, on_arrive = trailing_door, arrived
		arrived = function(entity, arrived_target)
			-- A stale or superseded route must not act on this door either, just
			-- as it must not complete the wrapped arrival callback below.
			if (not route_field or owns_route(entity, route_field, route_id)) and entity.do_pathfind_action then
				entity.do_pathfind_action(entity, {type = "door", action = "close", target = door})
			end
			if on_arrive then return on_arrive(entity, arrived_target) end
		end
	end
	self.callback_arrived = arrived
	self.current_target = current
	self.waypoints = waypoints
	self.state = PATHFINDING
	follower.begin(self)
	if route_field and self._villages_follow then
		self._villages_follow.route_field = route_field
		self._villages_follow.route_id = route_id
	end
	return true
end

-- Plans a route to one of `candidates` from the route queue (#162) while the
-- villager stands still. The route in `route_field` (`route_id`) must be in
-- the "planning" status; when the search ends the route either travels the
-- planned path or fails with `opts.reason`. `opts.callback` is the trip's own
-- arrival callback, `opts.sleep` and `opts.fail_target` as in `fail`.
local function plan_route_later(self, route_field, route_id, candidates, opts)
	local function current()
		local route = self[route_field]
		return route and route.status == "planning" and route.id == route_id and route
	end
	stop(self)
	route_queue.submit(function() return plan_stair_route(self, candidates, opts.avoid) end,
		function(target, path, failure, _, report)
			local route = current()
			if not route then return end
			-- A seller can be traded with while its queued market path is being
			-- planned. Bell visitors can also be traded with while their bell path
			-- is queued. Do not start either follower under trade; their owners
			-- cancel the deferred route and resume it after the trade.
			local market_session = self._villages_market_session
			local bell_session = self._villages_bell
			local owned_gathering_route = (market_session and route.market_token == market_session.id)
				or (bell_session and route.market_token == bell_session.walk_token)
			if owned_gathering_route
				and self._trading_players and next(self._trading_players) then
				route.status = "trade_paused"
				return
			end
			if target and path then
				route.status, route.planner = "travelling", report
				self._villages_far_failed = nil
				route.replans = opts.replans
				route.target = vector.new(target)
				note_claim_route(self, route_field, true)
				if start_route(self, target, path,
					arrival_callback(route_field, route_id, target, opts.callback, opts.sleep),
					route_field, route_id) then
					if self._villages_follow then self._villages_follow.avoid = opts.avoid end
					return
				end
			end
			-- Like vanilla's gopath, hold off asking again for a while; longer for a far
			-- trip that keeps failing.
			local wait
			local pos = self.object:get_pos()
			if report and report.reach and report.reach > BUDGET_FULL_REACH
				and (report.status == "unreachable" or report.status == "search_limit") then
				local last = self._villages_far_failed
				local count = last and pos and vector.distance(last.pos, pos) < FAR_BACKOFF_RESET and last.count or 0
				count = count + 1
				self._villages_far_failed = {count = count, pos = pos and vector.new(pos)}
				wait = backoff_seconds(count)
			else
				self._villages_far_failed = nil
			end
			self._pf_last_failed = os.time() + ((wait or FAILURE_WAIT) - FAILURE_WAIT)
			fail(self, route_field, failure or opts.reason, opts.fail_target, wait, report)
			note_claim_route(self, route_field, false, report)
		end, {
			valid = function() return current() and self.object:get_pos() ~= nil end,
			on_error = function(message)
				if current() then fail(self, route_field, "route planning failed: " .. tostring(message), opts.fail_target) end
			end,
		})
end

local ROUTE_FIELDS = {
	"_villages_bed_route", "_villages_job_route", "_villages_farm_route", "_villages_fish_route",
	"_villages_job_search_route", "_villages_tavern_route", "_villages_goto_route",
}

-- A search still queued for another trip must not install its route over the
-- one starting now.
local function supersede_planning(self, route_field)
	for _, field in ipairs(ROUTE_FIELDS) do
		local route = self[field]
		if field ~= route_field and route and route.status == "planning" then
			if field == "_villages_job_search_route" then
				local search = self._villages_job_search_diagnostics
				if search and search.route_id == route.id then
					route_queue.cancel(search.job_id)
					search.state = "superseded"
				end
			end
			report_lost(self, route, "superseded by another trip")
			self[field] = nil
		end
	end
end

-- Starts the trip to `destination` (see gopath), planning its route from the
-- route queue (#162) while the villager stands still, unless the workstation
-- search already planned one. Returns what gopath returns.
local function plan_trip(self, destination, candidates, callback)
	local callback_arrived, lost = callback, nil
	if type(callback) == "table" then callback_arrived, lost = callback.arrived, callback.lost end
	local field = destination.route_field
	local first = destination.target or candidates[1]
	if not first then
		self._pf_last_failed = os.time()
		fail(self, field, "no safe standing space beside " .. destination.kind)
		if destination.goal then self[field].goal = vector.new(destination.goal) end
		return false
	end
	local reason = "pathfinder could not start a route to " .. destination.kind
	self.order = nil
	supersede_planning(self, field)
	local route = set_route(self, field, {
		status = destination.planner_path and "travelling" or "planning",
		target = vector.new(first), goal = destination.goal and vector.new(destination.goal) or nil,
		started_at = core.get_gametime(), wall_started_at = os.time(), callback = callback_arrived, lost = lost,
		site = destination.site and vector.new(destination.site) or nil,
		market_token = destination.market_token,
	})
	if destination.planner_path then
		if start_route(self, first, destination.planner_path,
			arrival_callback(field, route.id, first, callback_arrived, destination.sleep), field, route.id) then
			return true
		end
		self._pf_last_failed = os.time()
		fail(self, field, reason, first)
		return false
	end
	plan_route_later(self, field, route.id, candidates, {
		callback = callback_arrived, sleep = destination.sleep, fail_target = first, reason = reason,
	})
	return true
end

local function recover_route(self, destination)
	local route = self[destination.route_field]
	if not route or route.status ~= "travelling" or self.state == PATHFINDING then return false end
	-- The follower gave up on a walk it could not finish (#164); plan again
	-- from where the villager stands, around whatever was in the way.
	local gave_up = self._villages_follow_failed
	self._villages_follow_failed = nil
	local replans = (route.replans or 0) + (gave_up and 1 or 0)
	local replan = gave_up and replans <= MAX_REPLANS
	local reason = gave_up and ("walk ended: " .. gave_up.reason)
		or destination.kind .. " route was canceled before arrival"
	if destination.claimed(self) and replan then
		local candidates = destination.candidates
			or approaches(destination.pos, destination.cardinal_only, destination.raised_ok)
		if destination.candidate_filter then candidates = destination.candidate_filter(self, candidates) end
		local planning = set_route(self, destination.route_field, {
			status = "planning", target = route.target and vector.new(route.target) or nil,
			goal = route.goal and vector.new(route.goal) or nil,
			started_at = core.get_gametime(), wall_started_at = os.time(), callback = route.callback,
			lost = route.lost,
			site = route.site and vector.new(route.site) or nil,
			market_token = route.market_token,
		})
		plan_route_later(self, destination.route_field, planning.id, candidates, {
			callback = route.callback, sleep = destination.sleep, reason = reason, fail_target = route.target,
			avoid = gave_up and gave_up.blocker and {gave_up.blocker} or nil, replans = replans,
		})
		return true
	end
	fail(self, destination.route_field, reason, route.target)
	return false
end

-- Every field this module keeps on the villager describes a trip in progress.
-- None of it survives a mapblock unload (on_activate below discards all of it),
-- and a route additionally holds its arrival callback -- a live Lua function.
-- A finished workstation search, handed back to the gopath call that asked for it.
local job_selections = setmetatable({}, {__mode = "k"})

local TRIP_FIELDS = {
	"_villages_bed_route", "_villages_job_route", "_villages_farm_route",
	"_villages_fish_route", "_villages_job_search_route", "_villages_goto_route",
	"_villages_farm_target", "_villages_fish_target", "_villages_door_entry",
	"_villages_follow", "_villages_follow_failed",
	"_villages_job_search_diagnostics",
}

-- What the walk in progress needs of the door its action names (see
-- door_crossing): nil when there is no route to judge it by.
local function door_verdict(self, action)
	-- The mover leaves its entry waypoint with the door cell and the
	-- waypoint beyond it next. Vanilla would open a closed door and leave
	-- an open one, whichever way its leaf lies (#121).
	local entry = self.current_target and self.current_target.pos
	-- The mover may fire a second open action from the door cell itself,
	-- where the way the villager came in is no longer visible. Judge it
	-- by the entry the first action saw, so the two never disagree.
	if entry and entry.x == action.target.x and entry.z == action.target.z then
		local seen = self._villages_door_entry
		entry = seen and same_pos(seen.door, action.target) and seen.entry or nil
		self._villages_door_entry = nil
	elseif entry then
		self._villages_door_entry = {door = vector.new(action.target), entry = vector.new(entry)}
	end
	local exit
	for _, waypoint in ipairs(self.waypoints or {}) do
		if waypoint.pos and (waypoint.pos.x ~= action.target.x or waypoint.pos.z ~= action.target.z) then
			exit = waypoint.pos
			break
		end
	end
	if not (entry and exit) then return nil end
	return door_crossing(action.target, entry, exit)
end

local function install(def)
	local original_custom = def.do_custom
	local original_activate = def.on_activate
	local original_staticdata = def.get_staticdata or mcl_mobs.mob_class.get_staticdata
	local vanilla_door_action = def.do_pathfind_action or mcl_mobs.mob_class.do_pathfind_action
	-- Mineclonia has none: its own navigation works the doors (follower.lua).
	local function original_door_action(self, action)
		if vanilla_door_action then return vanilla_door_action(self, action) end
	end
	follower.install(def)

	-- mcl_mobs serializes every field of self, so saving a route writes its
	-- callback into the villager's staticdata as a dumped Lua function. The
	-- engine warns that dumping functions is deprecated and will stop
	-- supporting it; once it does, core.deserialize returns nil for the whole
	-- string and the villager loses every saved field it has -- its _id, bed,
	-- jobsite, profession and trades -- silently orphaning its claims. Since
	-- on_activate throws these fields away regardless, leave them out of the
	-- save entirely.
	if original_staticdata then
		def.get_staticdata = function(self)
			local saved = {}
			for _, field in ipairs(TRIP_FIELDS) do
				saved[field], self[field] = self[field], nil
			end
			-- mcl_mobs' get_staticdata sets the live mob's state to "stand", though only
			-- the saved copy needs it. The engine calls it whenever it writes the
			-- villager's block, even mid-walk, which cancelled the route and left the
			-- villager short of its bed (#195). Put a walk's state back.
			local state = self.state
			local data = original_staticdata(self)
			if state == PATHFINDING then self.state = state end
			for _, field in ipairs(TRIP_FIELDS) do self[field] = saved[field] end
			return data
		end
	end

	def.on_activate = function(self, staticdata, dtime)
		local result = original_activate(self, staticdata, dtime)
		-- An in-progress route cannot survive a mapblock unload safely.
		local had_managed_route = (self._villages_bed_route and self._villages_bed_route.status == "travelling")
			or (self._villages_job_route and self._villages_job_route.status == "travelling")
			or (self._villages_farm_route and self._villages_farm_route.status == "travelling")
			or (self._villages_fish_route and self._villages_fish_route.status == "travelling")
			or (self._villages_job_search_route and self._villages_job_search_route.status == "travelling")
			or (self._villages_goto_route and self._villages_goto_route.status == "travelling")
		self._villages_bed_route = nil
		self._villages_job_route = nil
		self._villages_farm_route = nil
		self._villages_farm_target = nil
		self._villages_fish_route = nil
		self._villages_fish_target = nil
		self._villages_job_search_route = nil
		self._villages_goto_route = nil
		self._villages_job_search_diagnostics = nil
		if had_managed_route then stop(self) end
		return result
	end

	def.do_pathfind_action = function(self, action)
		if action and action.type == "door" and action.target and iron_door_at(action.target) then
			-- A villager never works an iron door. It walks through one a player
			-- left open, and gives the walk up when it finds it shut.
			if action.action ~= "open" then return end
			local verdict = door_verdict(self, action)
			if verdict == "keep" then return end
			if verdict == nil and doors.variant(core.get_node_or_nil(action.target).name) then return end
			self._villages_blocked_door = vector.new(action.target)
			return
		end
		if action and action.type == "door" and action.action == "open"
			and action.target and wooden_door_at(action.target) then
			local verdict = door_verdict(self, action)
			if verdict == "keep" then return end
			if verdict == "toggle" then
				local open = doors.variant(core.get_node_or_nil(action.target).name)
				return original_door_action(self, {
					type = "door", action = open and "close" or "open", target = action.target,
				})
			end
			if verdict == false then
				-- Neither state of the door lets this route through.
				self._villages_blocked_door = vector.new(action.target)
				return
			end
		end
		if action and action.type == "door" and action.action == "close"
			and action.target and wooden_door_at(action.target) and door_is_in_use(action.target, self.object) then
			local key = core.hash_node_position(action.target)
			deferred_door_closes[key] = {
				action = action,
				-- This is compared by identity only during later checks, so it is
				-- safe if the originating villager has since been removed.
				object = self.object,
				close = function() return original_door_action(self, action) end,
			}
			return
		end
		return original_door_action(self, action)
	end

	def.gopath = function(self, target, callback_arrived, prioritised, market_token)
		-- Like vanilla's, a request does not interrupt a walk in progress.
		if self.state == PATHFINDING then return end
		-- A villager with no bed is sent to the nearest bed vanilla takes for
		-- free. A player's respawn bed is not: walk to the nearest truly free
		-- one instead, where vanilla's next search finds it beside it.
		if not self._bed and is_bed_bottom(target) and player_bed(target) then
			local pos = self.object:get_pos()
			target = pos and free_bed_near(pos)
			if not target then return false end
		end
		local destination
		local selected = job_selections[self]
		job_selections[self] = nil
		local no_jobsite_candidate = false
		local now = core.get_gametime()
		if self._bed and same_pos(target, self._bed) and is_home_time(self) then
			destination = {
				pos = self._bed, route_field = "_villages_bed_route", kind = "bed", sleep = true,
			}
		elseif self._jobsite and same_pos(target, self._jobsite) and is_work_time(self)
			and has_claimed_jobsite(self) then
			destination = {
				pos = self._jobsite, route_field = "_villages_job_route", kind = "jobsite",
			}
		elseif self._villages_farm_target and same_pos(target, self._villages_farm_target)
			and is_work_time(self) and has_farm_target(self) then
			destination = {
				pos = self._villages_farm_target, route_field = "_villages_farm_route", kind = "farm plot",
			}
		elseif self._villages_fish_target and same_pos(target, self._villages_fish_target)
			and is_work_time(self) and has_fish_target(self) then
			destination = {
				pos = self._villages_fish_target, route_field = "_villages_fish_route", kind = "fishing spot",
				cardinal_only = true, raised_ok = true, candidate_filter = unoccupied_candidates,
			}
		elseif self._villages_tavern_target and same_pos(target, self._villages_tavern_target)
			and is_tavern_time(self) and has_tavern_target(self) then
			destination = {
				pos = self._villages_tavern_target, route_field = "_villages_tavern_route", kind = "tavern",
			}
		elseif not self._jobsite and not is_home_time(self) then
			local node = core.get_node_or_nil(target)
			if node and node.name == PULPIT and core.get_meta(target):get_string("villager") == "" then
				-- cleric.lua picks the pulpit. Arrive beside it, not at vanilla's
				-- open node above it, so the claim on arrival finds it adjacent.
				destination = {
					pos = target, site = target, route_field = "_villages_job_search_route",
					kind = "pulpit", cardinal_only = true,
				}
			elseif node and is_workstation_node(node.name) and core.get_meta(target):get_string("villager") == "" then
				local route = self._villages_job_search_route
				if route and route.status == "retry" and now < route.retry_at then
					stop(self)
					return false
				end
				if route and route.status == "planning" then
					stop(self)
					return true
				end
				if not selected then
					-- The search runs from the route queue (#162); this call
					-- resumes with its result.
					local searching = set_route(self, "_villages_job_search_route", {
						status = "planning", target = vector.new(target),
					})
					local search = {
						route_id = searching.id, state = "waiting", submitted_at = core.get_gametime(),
						examined = 0, total = 0, nodes_searched = 0,
					}
					self._villages_job_search_diagnostics = search
					local chosen = job_trips[self]
					local function current()
						local active = self._villages_job_search_route
						return active and active.status == "planning" and active.id == searching.id
					end
					stop(self)
					route_queue.submit(function() return job_search_target(self, search, chosen) or false end, function(found)
						search.state, search.finished_at = "completed", core.get_gametime()
						if not current() then return end
						self._villages_job_search_route = nil
						job_selections[self] = {found = found or nil}
						def.gopath(self, target, callback_arrived, prioritised)
					end, {
						valid = function() return current() and self.object:get_pos() ~= nil end,
						on_error = function(message)
							search.state, search.finished_at, search.error = "failed", core.get_gametime(), tostring(message)
							if current() then
								fail(self, "_villages_job_search_route", "workstation search failed: " .. tostring(message), target)
							end
						end,
						on_state = function(state, job)
							search.job_id = job.id
							search.state, search.resumes = state, job.resumes
							search.last_resume_at = job.last_resume_at
							search.finished_at, search.error = job.finished_at, job.error
							search.pending = route_queue.pending()
						end,
					})
					return true
				end
				local selection = selected.found
				if selection then
					destination = {
						pos = selection.site, site = selection.site, candidates = selection.candidates,
						target = selection.target, planner_path = selection.planner_path,
						route_field = "_villages_job_search_route", kind = "jobsite search",
						cardinal_only = true,
					}
				else
					destination = {
						pos = target, route_field = "_villages_job_search_route", kind = "jobsite search",
					}
					no_jobsite_candidate = true
				end
			end
		end
		if not destination then
			-- Every trip this module does not otherwise manage -- a keeper walking
			-- to its jukebox, a guest to its seat, vanilla's own -- is planned the
			-- same way, to the target itself when a villager can stand there, or
			-- else to a spot beside it (#163).
			local goal = vector.round(target)
			local walk = self._villages_goto_route
			if walk and walk.status == "planning" then
				if same_pos(walk.goal, goal) then
					stop(self)
					return true
				end
				-- A newer request for somewhere else supersedes the search.
				report_lost(self, walk, "superseded by another trip")
				self._villages_goto_route = nil
			end
			if self.ready_to_path and not self:ready_to_path(prioritised) then return end
			destination = {
				pos = goal, goal = goal, route_field = "_villages_goto_route", kind = "destination",
				candidates = cells.can_stand(goal) and {goal} or approaches(goal),
				market_token = market_token,
			}
		end
		local route = self[destination.route_field]
		-- A search for this trip is already queued; polling must not replace it.
		if route and route.status == "planning" then
			stop(self)
			return true
		end
		-- A refused walk waits out its retry before it is asked again. A trip somewhere
		-- else is another walk: a failed stall walk left its retry on the shared goto
		-- route, and the bell walk asked 30 s later was refused twice and the bell
		-- given up (the Markets world, every market day).
		local other_goal = destination.goal and route and route.status == "retry"
			and route.goal and not same_pos(route.goal, destination.goal)
		if route and route.status == "retry" and now < route.retry_at and not other_goal then
			-- Another trip's own walk is none of a refused request's business.
			if not destination.goal then stop(self) end
			return false
		end
		if no_jobsite_candidate then
			fail(self, destination.route_field, "no reachable unclaimed workstation", target)
			return false
		end
		-- gopath enforces its own failure cooldown. Check it before selecting an
		-- approach so that a restart or a quick retry is reported accurately.
		if not destination.goal and self.ready_to_path and not self:ready_to_path(true) then
			local elapsed = self._pf_last_failed and os.time() - self._pf_last_failed or 0
			local retry = math.max(1, FAILURE_WAIT - elapsed)
			fail(self, destination.route_field, "pathfinder cooldown", nil, retry)
			return false
		end

		local candidates = destination.candidates or approaches(destination.pos, destination.cardinal_only, destination.raised_ok)
		if destination.candidate_filter then candidates = destination.candidate_filter(self, candidates) end
		return plan_trip(self, destination, candidates, callback_arrived)
	end

	-- A villager waiting for a route stays where its search started: vanilla's
	-- do_states would otherwise walk it off on its own order.
	local function planning_hold(self)
		for _, field in ipairs(ROUTE_FIELDS) do
			local route = self[field]
			if route and route.status == "planning" then return true end
		end
		return false
	end

	local custom
	def.do_custom = function(self, dtime)
		local result = custom(self, dtime)
		if result ~= false and planning_hold(self) then
			stop(self)
			return false
		end
		return result
	end

	custom = function(self, dtime)
		local result = original_custom(self, dtime)
		-- Vanilla claims the bed it stands beside when its search found it free,
		-- a player's respawn bed set from its foot too. Let that go at once.
		if self._bed and is_bed_bottom(self._bed) and player_bed(self._bed) then
			local bed = self._bed
			if game.mineclonia then mineclonia_claims.release(self, "bed", "player's bed") end
			if self._id and core.get_meta(bed):get_string("villager") == self._id then
				core.get_meta(bed):set_string("villager", "")
			end
			core.log("action", string.format("[living_villages] villager %s leaves the player's bed at %s",
				tostring(self._id), core.pos_to_string(bed)))
			self._bed = nil
			self._villages_bed_exit, self._villages_bed_exit_bed = nil, nil
			if self.order == "sleep" then self.order = nil end
			for _, callback in ipairs(claim_released) do callback(self, "bed", bed) end
		end
		-- The global step is the authoritative cleanup path. This also keeps
		-- standalone callers responsive in environments without global steps.
		if not core.register_globalstep then flush_deferred_door_closes() end
		if result == false then return false end
		if self.following then
			cancel_route(self, "_villages_bed_route")
			cancel_route(self, "_villages_job_route")
			cancel_route(self, "_villages_farm_route")
			cancel_route(self, "_villages_fish_route")
			cancel_route(self, "_villages_job_search_route")
			cancel_route(self, "_villages_tavern_route")
			cancel_route(self, "_villages_goto_route")
			self._villages_farm_target = nil
			self._villages_fish_target = nil
			return result
		end
		-- Another module's own mover may take over a trip it asked for; only a
		-- walk that stalls on this one's route is this module's to give up on.
		local walk = self._villages_goto_route
		if walk and walk.status == "travelling" and self.state ~= PATHFINDING then
			-- A walk the follower gave up on is planned again; any other
			-- walk that left gowp was taken over by another module.
			if self._villages_follow_failed then
				local goal = walk.goal
				if recover_route(self, {
					pos = goal, route_field = "_villages_goto_route", kind = "destination",
					candidates = goal and (cells.can_stand(goal) and {goal} or approaches(goal)) or nil,
					claimed = function() return goal ~= nil end,
				}) then
					return result
				end
			end
			-- Standing where it was going, it arrived whoever ended the walk; anywhere
			-- else, its caller hears the walk was lost.
			if walk.target and at_route_end(self, walk.target) then
				complete_route(self, "_villages_goto_route", walk.id, walk.target, walk.callback)
			else
				self._villages_goto_route = nil
				report_lost(self, walk, "taken over by another mover")
			end
		end
		if not is_home_time(self) then
			cancel_route(self, "_villages_bed_route")
		else
			-- VoxeLibre only schedules activity every five seconds. Start a bed trip
			-- promptly at the Home stage so a wandering villager does not wait for that timer.
			if not self._villages_bed_route and not self.following and self.state ~= PATHFINDING
			and has_claimed_bed(self) and self.object:get_pos() then
				if vector.distance(self.object:get_pos(), self._bed) >= 2 then
					self:gopath(self._bed, nil, true)
				elseif self.order ~= "sleep" then
					-- Already close enough that no trip is needed. Without this,
					-- a villager standing near its bed at nightfall would still
					-- wait out VoxeLibre's five-second activity poll before its
					-- order flips to "sleep" and it can lie down.
					self.order = "sleep"
				end
			end
			-- Each destination only for a route there is: built every step, they were waste.
			if self._villages_bed_route and recover_route(self, {
				pos = self._bed, route_field = "_villages_bed_route", kind = "bed", sleep = true,
				claimed = has_claimed_bed,
			}) then return result end
		end

		if not is_tavern_time(self) then
			cancel_route(self, "_villages_tavern_route")
		else
			if self._villages_tavern_route and recover_route(self, {
				pos = self._villages_tavern_target, route_field = "_villages_tavern_route", kind = "tavern",
				claimed = has_tavern_target,
			}) then
				return result
			end
		end

		local working = is_work_time(self)
		if not working then
			cancel_route(self, "_villages_job_route")
			cancel_route(self, "_villages_farm_route")
			cancel_route(self, "_villages_fish_route")
			self._villages_farm_target = nil
			self._villages_fish_target = nil
		else
			if self._villages_job_route and recover_route(self, {
				pos = self._jobsite, route_field = "_villages_job_route", kind = "jobsite",
				claimed = has_claimed_jobsite,
			}) then return result end
		end
		if working and self._villages_farm_route and recover_route(self, {
			pos = self._villages_farm_target, route_field = "_villages_farm_route", kind = "farm plot",
			claimed = has_farm_target,
		}) then return result end
		if working and self._villages_fish_route and recover_route(self, {
			pos = self._villages_fish_target, route_field = "_villages_fish_route", kind = "fishing spot",
			cardinal_only = true, raised_ok = true, candidate_filter = unoccupied_candidates,
			claimed = has_fish_target,
		}) then return result end
		if self._jobsite or is_home_time(self) then
			cancel_route(self, "_villages_job_search_route")
		else
			local search_route = self._villages_job_search_route
			if search_route and search_route.site then
				local search_destination = {
					pos = search_route.site, route_field = "_villages_job_search_route", kind = "jobsite search",
					cardinal_only = true,
					claimed = function(entity)
						local route = entity._villages_job_search_route
						return route and route.site and not entity._jobsite
							and core.get_meta(route.site):get_string("villager") == ""
					end,
				}
				if recover_route(self, search_destination) then
					return result
				end
			end
		end
		return result
	end
end

-- The second value is for the tests.
local function cancel_goto(self, market_token)
	local route = self._villages_goto_route
	if not route or not market_token or route.market_token ~= market_token then return false end
	cancel_route(self, "_villages_goto_route")
	return true
end

return install, {
	-- The one queue, for other long searches to share its time budget (builder.lua).
	route_queue = route_queue,
	nodes_for_reach = nodes_for_reach,
	backoff_seconds = backoff_seconds,
	cancel_goto = cancel_goto,
	-- fn(villager, kind, pos) after a villager let go of a bed or jobsite
	-- (kind "bed" or "jobsite") no route reached.
	on_claim_released = function(fn) table.insert(claim_released, fn) end,
	-- Where a route from a villager at a position starts.
	walk_start = nearest_walk_position,
	-- A trip to the job block job_seek.lua chose, or a failed route when it
	-- cannot be reached.
	seek_job = function(self, site, on_arrival)
		job_trips[self] = site
		local started = self:gopath(site, on_arrival, true)
		job_trips[self] = nil
		return started
	end,
	job_search_diagnostics = function(entity, route)
		if not route or not route.id then return nil end
		local record = entity._villages_job_search_diagnostics
		local queue_stats = route_queue.diagnostics()
		if not record or record.route_id ~= route.id then
			return {route_id = route.id, state = "no matching telemetry", job_state = "no matching queue job", live = false,
				pending = queue_stats.pending, completed_last_minute = queue_stats.completed_last_minute}
		end
		local job = route_queue.inspect_id(record.job_id)
		return {
			route_id = record.route_id, job_id = record.job_id or (job and job.id),
			state = record.state,
			job_state = (record.state == "superseded" or record.state == "canceled") and record.state
				or job and job.state or record.state or "no matching queue job",
			live = job and job.live or false,
			submitted_at = record.submitted_at, last_progress_at = record.last_progress_at,
			last_resume_at = (job and job.last_resume_at) or record.last_resume_at,
			resumes = (job and job.resumes) or record.resumes or 0,
			examined = record.examined, total = record.total, current_candidate = record.current_candidate,
			nodes_searched = record.nodes_searched,
				finished_at = record.finished_at, error = record.error, pending = queue_stats.pending,
				completed_last_minute = queue_stats.completed_last_minute,
		}
	end,
}

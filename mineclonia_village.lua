-- A Mineclonia village as this mod knows it (docs/mineclonia-port.md, "Our buildings in a
-- Mineclonia village"). Mineclonia generates its villages itself and tells this mod nothing,
-- but a villager keeps its village's bell in `_bell` (a POI, like its bed and job block), so a
-- village is found by its bell: the first villager seen with a bell no record of ours is near
-- starts the village's record (village_index.lua), centred on the bell and marked
-- `placement = "pending"`. The mod's buildings are placed from that mark once, and a record
-- is never started twice, so a village a player has changed keeps its changes.
--
-- Each building is planned once (`entry.planned`): a building this mod comes to place later
-- (the church, after the tavern and the butcher) is planned for a village already placed, on
-- its next load, and the rest are left as they stand.
--
-- `notice` runs at the top of each Mineclonia villager's step (init.lua). It reads the
-- records only when a villager's bell is new to it, so a step costs a table lookup.
local core = minetest
local M = {}

-- A record this close to a bell is that bell's village: a Mineclonia village has one
-- meeting place, and two villages lie much further apart.
M.RADIUS = 48

local seen = setmetatable({}, {__mode = "k"})
-- Villages handed to `on_pending` this session, by their bell.
local handed = {}

-- Called with a village's record the first time this session it is seen still "pending", or
-- with a building of WANTED not yet planned (init.lua: mineclonia_buildings.start); nil places
-- nothing.
M.on_pending = nil
-- The buildings placed in a Mineclonia village (mineclonia_buildings.ORDER sets it).
M.WANTED = {}
-- What records placed before `planned` was kept had planned: those placed then.
local PLANNED_BEFORE = {tavern = true, butcher = true}

local function key(pos)
	return pos.x .. "," .. pos.y .. "," .. pos.z
end

-- Starts the record of the village round `bell` if there is none; true if it did.
function M.note_bell(index, bell, now)
	if not index or not bell then return false end
	if index.read_village(bell, M.RADIUS) then return false end
	local started = false
	index.update_village(bell, M.RADIUS, function(entry)
		if entry.game then return end
		entry.game = "mineclonia"
		entry.bell = {x = bell.x, y = bell.y, z = bell.z}
		entry.buildings = entry.buildings or {}
		entry.placement = "pending"
		entry.found_at = now
		started = true
	end)
	if started then
		core.log("action", string.format("[living_villages] Mineclonia village found by its bell at %s",
			core.pos_to_string(bell)))
	end
	return started
end

-- The buildings of `names` not yet planned for the village of `entry`, in order.
function M.unplanned(entry, names)
	local planned = entry.planned
	if not planned then
		planned = {}
		for _, b in ipairs(entry.buildings or {}) do planned[b.name] = true end
		if entry.placement == "placed" then
			for name in pairs(PLANNED_BEFORE) do planned[name] = true end
		end
	end
	local missing = {}
	for _, name in ipairs(names) do
		if not planned[name] then missing[#missing + 1] = name end
	end
	return missing
end

function M.notice(self, index, now)
	local bell = self._bell
	if not bell then return false end
	local k = key(bell)
	if seen[self] == k then return false end
	seen[self] = k
	local started = M.note_bell(index, bell, now or (core.get_gametime and core.get_gametime()))
	local entry = index and index.read_village(bell, M.RADIUS)
	if entry and entry.game == "mineclonia" and M.on_pending
		and (entry.placement == "pending" or #M.unplanned(entry, M.WANTED) > 0) then
		local home = key(entry.bell or entry.center)
		if not handed[home] then
			handed[home] = true
			M.on_pending(entry)
		end
	end
	return started
end

return M

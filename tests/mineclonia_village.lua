-- Run with: lua tests/mineclonia_village.lua
-- mineclonia_village.lua: a Mineclonia village found by its villagers' bell.
local logs = {}
minetest = {
	log = function(_, message) logs[#logs + 1] = message end,
	pos_to_string = function(p) return "(" .. p.x .. "," .. p.y .. "," .. p.z .. ")" end,
	get_gametime = function() return 500 end,
}
local village = dofile("mineclonia_village.lua")

-- The records as village_index.lua keeps them: read the nearest within a radius, or
-- change it, starting one centred on the position if none is that close.
local function distance(a, b)
	local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end
local function new_index()
	local index = {known = {}, reads = 0}
	local function nearest(pos)
		local best, best_distance
		for _, entry in ipairs(index.known) do
			local d = distance(entry.center, pos)
			if not best_distance or d < best_distance then best, best_distance = entry, d end
		end
		return best, best_distance
	end
	function index.read_village(pos, radius)
		index.reads = index.reads + 1
		local entry, d = nearest(pos)
		if entry and d <= radius then return entry end
	end
	function index.update_village(pos, radius, change)
		local entry, d = nearest(pos)
		if not entry or d > radius then
			entry = {center = {x = pos.x, y = pos.y, z = pos.z}}
			table.insert(index.known, entry)
		end
		change(entry)
		return entry
	end
	return index
end

local bell = {x = 100, y = 20, z = -40}

-- The first villager with a bell starts the village's record, once.
do
	local index = new_index()
	local a, b = {_bell = bell}, {_bell = {x = 100, y = 20, z = -40}}
	assert(village.notice(a, index) == true)
	assert(#index.known == 1)
	local entry = index.known[1]
	assert(entry.game == "mineclonia" and entry.placement == "pending" and entry.found_at == 500)
	assert(entry.bell.x == 100 and entry.bell.z == -40 and entry.center.y == 20)
	assert(type(entry.buildings) == "table" and #entry.buildings == 0)
	assert(logs[#logs]:find("found by its bell at %(100,20,%-40%)"))
	-- The same bell from another villager, or a second bell in the same village, starts none.
	assert(village.notice(b, index) == false)
	assert(village.notice({_bell = {x = 120, y = 21, z = -30}}, index) == false)
	assert(#index.known == 1)
	-- A step with the same bell does not read the records again.
	local reads = index.reads
	for _ = 1, 10 do village.notice(a, index) end
	assert(index.reads == reads)
	-- Placement already done stays done: the record is never started twice.
	entry.placement = "placed"
	assert(village.notice({_bell = bell}, index) == false and entry.placement == "placed")
end

-- A bell further off is another village.
do
	local index = new_index()
	village.notice({_bell = bell}, index)
	assert(village.notice({_bell = {x = 100 + village.RADIUS + 10, y = 20, z = -40}}, index) == true)
	assert(#index.known == 2)
end

-- No bell, or no records (village_index.lua needs mod storage), does nothing.
do
	local index = new_index()
	assert(village.notice({}, index) == false and #index.known == 0)
	assert(village.notice({_bell = bell}, nil) == false)
end

-- A villager whose bell changes is looked at again.
do
	local index = new_index()
	local v = {_bell = bell}
	village.notice(v, index)
	v._bell = {x = 400, y = 20, z = 400}
	assert(village.notice(v, index) == true and #index.known == 2)
end

-- A village still "pending" is handed to on_pending once a session, new or not; one placed is not.
do
	local index = new_index()
	local handed = {}
	village.on_pending = function(entry) handed[#handed + 1] = entry end
	local far = {x = 900, y = 20, z = 900}
	village.notice({_bell = far}, index)
	assert(#handed == 1 and handed[1].placement == "pending" and handed[1].bell.x == 900)
	village.notice({_bell = far}, index)
	village.notice({_bell = {x = 905, y = 20, z = 900}}, index)
	assert(#handed == 1, "once a session")
	-- One left pending from before (no villager has noticed it this session) is handed over too.
	local old = {x = -900, y = 20, z = 900}
	index.update_village(old, village.RADIUS, function(entry)
		entry.game, entry.bell, entry.placement = "mineclonia", old, "pending"
	end)
	village.notice({_bell = old}, index)
	assert(#handed == 2 and handed[2].bell.x == -900)
	-- Placed: never again.
	local done = {x = 900, y = 20, z = -900}
	index.update_village(done, village.RADIUS, function(entry)
		entry.game, entry.bell, entry.placement = "mineclonia", done, "placed"
	end)
	village.notice({_bell = done}, index)
	assert(#handed == 2)
	village.on_pending = nil
end

-- Each building is planned once: one this mod places later (the church) is planned for a
-- village already placed, the rest left alone.
do
	local names = {"tavern", "church", "butcher"}
	local function list(t) return table.concat(t, ",") end
	assert(list(village.unplanned({placement = "pending", buildings = {}}, names)) == "tavern,church,butcher")
	-- Placed before `planned` was kept: the tavern and the butcher were planned then, placed or not.
	assert(list(village.unplanned({placement = "placed", buildings = {{name = "tavern"}}}, names)) == "church")
	assert(list(village.unplanned({placement = "placed", buildings = {}, planned = {tavern = true, church = true,
		butcher = true}}, names)) == "")
	assert(list(village.unplanned({placement = "placed", planned = {tavern = true, butcher = true}}, names)) == "church")

	local index = new_index()
	local handed = {}
	village.on_pending = function(entry) handed[#handed + 1] = entry end
	village.WANTED = names
	local old = {x = 1900, y = 20, z = 1900}
	index.update_village(old, village.RADIUS, function(entry)
		entry.game, entry.bell, entry.placement = "mineclonia", old, "placed"
		entry.buildings = {{name = "tavern"}, {name = "butcher"}}
	end)
	village.notice({_bell = old}, index)
	assert(#handed == 1, "placed before the church: handed over for it")
	local done = {x = -1900, y = 20, z = 1900}
	index.update_village(done, village.RADIUS, function(entry)
		entry.game, entry.bell, entry.placement = "mineclonia", done, "placed"
		entry.planned = {tavern = true, church = true, butcher = true}
	end)
	village.notice({_bell = done}, index)
	assert(#handed == 1, "all planned: left alone")
	village.on_pending, village.WANTED = nil, {}
end

print("mineclonia_village.lua: ok")

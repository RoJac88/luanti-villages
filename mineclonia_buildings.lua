-- Places this mod's buildings in a Mineclonia village on its first load (docs/mineclonia-port.md,
-- "Our buildings in a Mineclonia village", step 2b). mineclonia_village.lua hands over a
-- village whose record is still "pending"; `start` generates the area round its bell, reads it
-- (mineclonia_sites.survey), and for the tavern, then the butcher:
--   - chooses a site (mineclonia_sites.choose; the butcher on free ground only),
--   - takes away the houses the site replaces, whole, and lets their villagers' beds go
--     (mineclonia_claims.release), so Mineclonia's bed search finds them others,
--   - levels the footprint: ground filled up to the site's floor, everything above cleared,
--   - places the schematic one node above the floor, its entrance toward the bell
--     (mineclonia_layout.facing), and constructs what a schematic does not (containers, the
--     smoker, the jukebox, the tavern's plates),
--   - lays a grass path from its entrance to the nearest street (mineclonia_layout.path).
-- Then the record says "placed" and lists each building, as on VoxeLibre. A building with no
-- site is left out and logged.
local core = minetest
local sites = dofile(core.get_modpath("living_villages") .. "/mineclonia_sites.lua")
local layout = dofile(core.get_modpath("living_villages") .. "/mineclonia_layout.lua")
local claims = dofile(core.get_modpath("living_villages") .. "/mineclonia_claims.lua")
local village = dofile(core.get_modpath("living_villages") .. "/mineclonia_village.lua")
local M = {}

-- What is placed, in order: the tavern and the church belong in the middle; the butcher
-- anywhere on free ground.
M.ORDER = {{name = "tavern"}, {name = "church"}, {name = "butcher", free_only = true}}
-- Their names, for mineclonia_village.lua (init.lua hands them to the copy that notices villagers).
M.WANTED = {}
for _, want in ipairs(M.ORDER) do M.WANTED[#M.WANTED + 1] = want.name end
village.WANTED = M.WANTED

local VILLAGER = "mobs_mc:villager"
local DIRT, GRASS, PATH = "mcl_core:dirt", "mcl_core:dirt_with_grass", "mcl_core:grass_path"
-- Nodes a schematic leaves unconstructed that need their on_construct: containers by group,
-- these by name.
local CONSTRUCT = {
	["mcl_smoker:smoker"] = true, ["mcl_furnaces:furnace"] = true, ["mcl_jukebox:jukebox"] = true,
	["mcl_hoppers:hopper"] = true, ["mcl_campfires:campfire"] = true, ["mcl_itemframes:plate"] = true,
}

local busy = {}

local function key(p) return p.x .. "," .. p.y .. "," .. p.z end
local function hkey(x, z) return x .. "," .. z end
local function group(name, g) return core.get_item_group(name, g) end

local function log(message, ...)
	core.log("action", "[living_villages] " .. string.format(message, ...))
end

-- The villagers round the bell: all of them, and how many live at this bell.
local function villagers_near(bell, radius)
	local all, here = {}, 0
	for _, object in ipairs(core.get_objects_inside_radius(bell, radius)) do
		local e = object:get_luaentity()
		if e and e.name == VILLAGER then
			all[#all + 1] = e
			if e._bell and key(e._bell) == key(bell) then here = here + 1 end
		end
	end
	return all, here
end

local function reader(minp, maxp)
	local vm = core.get_voxel_manip()
	local e1, e2 = vm:read_from_map(minp, maxp)
	local va = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
	local data = vm:get_data()
	local names = {}
	return function(x, y, z)
		if va:contains(x, y, z) then
			local id = data[va:index(x, y, z)]
			local name = names[id]
			if not name then
				name = core.get_name_from_content_id(id)
				names[id] = name
			end
			return name
		end
		local node = core.get_node_or_nil({x = x, y = y, z = z})
		return node and node.name
	end
end

-- Takes a replaced house away, whole; returns how many of its beds villagers had.
local function remove_house(house, area, people)
	local removed = {}
	for _, cell in ipairs(house.cells) do removed[key(cell)] = true end
	local released = 0
	for _, e in ipairs(people) do
		if e._home and removed[key(e._home)] then
			claims.release(e, "bed", "its house made way for a building of ours")
			released = released + 1
		end
	end
	-- Top down, so nothing above is left hanging while what holds it goes.
	table.sort(house.cells, function(a, b) return a.y > b.y end)
	for _, cell in ipairs(house.cells) do
		if core.get_node(cell).name ~= "air" then core.remove_node(cell) end
	end
	-- A floor sunk into the ground leaves a hole; the ground round it is the column's.
	for _, cell in ipairs(house.cells) do
		local column = area.columns[hkey(cell.x, cell.z)]
		if column and column.surface and cell.y <= column.surface + 1 and cell.y > column.surface then
			local below = core.get_node({x = cell.x, y = cell.y - 1, z = cell.z}).name
			if sites.is_ground(below, group) and core.get_node(cell).name == "air" then
				core.set_node({x = cell.x, y = cell.y - 1, z = cell.z}, {name = GRASS})
			end
		end
	end
	return released
end

-- Ground up to `floor` under the footprint, air above it to the building's height.
local function level(area, lo, hi, floor, height)
	local vm = core.get_voxel_manip()
	local e1, e2 = vm:read_from_map({x = lo.x, y = floor - 16, z = lo.z}, {x = hi.x, y = floor + height + 2, z = hi.z})
	local va = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
	local data = vm:get_data()
	local air, dirt, grass = core.get_content_id("air"), core.get_content_id(DIRT), core.get_content_id(GRASS)
	for x = lo.x, hi.x do
		for z = lo.z, hi.z do
			local column = area.columns[hkey(x, z)]
			local surface = column and column.surface or floor
			for y = math.max(surface + 1, floor - 16), floor do data[va:index(x, y, z)] = dirt end
			for y = floor + 1, floor + height + 2 do data[va:index(x, y, z)] = air end
			local top = va:index(x, floor, z)
			if data[top] == dirt or surface ~= floor then data[top] = grass end
		end
	end
	vm:set_data(data)
	vm:write_to_map(true)
end

local function construct(lo, hi)
	for _, pos in ipairs(core.find_nodes_in_area(lo, hi, {"group:container"})) do
		local def = core.registered_nodes[core.get_node(pos).name]
		if def and def.on_construct then def.on_construct(pos) end
	end
	local names = {}
	for name in pairs(CONSTRUCT) do if core.registered_nodes[name] then names[#names + 1] = name end end
	for _, pos in ipairs(core.find_nodes_in_area(lo, hi, names)) do
		local name = core.get_node(pos).name
		local def = core.registered_nodes[name]
		local meta = core.get_meta(pos)
		if def and def.on_construct and meta:get_inventory():get_size("main") == 0 then def.on_construct(pos) end
		if name == "mcl_itemframes:plate" and rawget(_G, "mcl_itemframes") and mcl_itemframes.update_entity then
			mcl_itemframes.update_entity(pos)
		end
	end
end

-- Mineclonia's villagers find job blocks and beds through search caches (mcl_util
-- spatialindex.lua) that read each 16-node section once and hear of later nodes only through
-- on_placenode, which place_schematic does not fire: a smoker we place in a section already
-- read stays unseen until the server restarts (thinkpad world, 2026-11-30: no butcher took
-- ours). So those caches' own on_placenode handlers are told, and only they: the rest (the
-- creative inventory, awards) want a player.
local cache_handlers
local function notify_caches(lo, hi)
	if not cache_handlers then
		cache_handlers = {}
		for _, handler in ipairs(core.registered_on_placenodes or {}) do
			local info = debug.getinfo(handler, "S")
			if info and info.source and info.source:find("spatialindex.lua", 1, true) then
				cache_handlers[#cache_handlers + 1] = handler
			end
		end
	end
	if #cache_handlers == 0 then return 0 end
	local names = {"group:bed_bottom"}
	for _, name in ipairs(rawget(_G, "mobs_mc") and mobs_mc.jobsites or {}) do names[#names + 1] = name end
	local found = core.find_nodes_in_area(lo, hi, names)
	for _, pos in ipairs(found) do
		local node = core.get_node(pos)
		for _, handler in ipairs(cache_handlers) do handler(pos, node, nil, {name = "air"}, ItemStack(""), nil) end
	end
	return #found
end

local function lay_path(area, steps, entrance, floor)
	local laid = 0
	local function pave(x, y, z)
		local pos = {x = x, y = y, z = z}
		local name = core.get_node(pos).name
		if sites.is_ground(name, group) or group(name, "soil") >= 2 then
			core.set_node(pos, {name = PATH})
			laid = laid + 1
			for up = 1, 2 do
				local above = {x = x, y = y + up, z = z}
				if sites.classify(core.get_node(above).name, group) ~= sites.BUILDING then core.remove_node(above) end
			end
		end
	end
	-- The entrance stands at the floor, the foot of the steps. Lower ground there (a street a
	-- node down: thinkpad world, 2026-12-02, the church's door 1.5 over the path) is filled
	-- up first, so the walk from it is a step down at most.
	local at = area.columns[hkey(entrance.x, entrance.z)]
	if at and at.surface and at.surface < floor then
		for y = at.surface, floor - 1 do
			local pos = {x = entrance.x, y = y, z = entrance.z}
			local name = core.get_node(pos).name
			if y > at.surface or name == PATH then core.set_node(pos, {name = DIRT}) end
		end
		local top = {x = entrance.x, y = floor, z = entrance.z}
		if sites.classify(core.get_node(top).name, group) ~= sites.BUILDING then core.set_node(top, {name = DIRT}) end
	end
	pave(entrance.x, floor, entrance.z)
	for _, step in ipairs(steps) do
		local column = area.columns[hkey(step.x, step.z)]
		if column and column.surface then pave(step.x, column.surface, step.z) end
	end
	return laid
end

local function within(lo, hi, x, z) return x >= lo.x and x <= hi.x and z >= lo.z and z <= hi.z end

local function place_all(index, entry, minp, maxp, opts)
	local bell = vector.new(entry.bell)
	local config = sites.config
	local people, here = villagers_near(bell, config.reach + config.house_span + 16)
	local claimed = {}
	for _, e in ipairs(people) do
		if e._job_site then claimed[key(e._job_site)] = true end
	end
	local height = 12
	local get = reader(minp, maxp)
	local reach = config.reach + 4
	local area = sites.survey(get, group,
		{x = bell.x - reach, y = bell.y - 16, z = bell.z - reach},
		{x = bell.x + reach, y = bell.y + 24, z = bell.z + reach},
		{height = height, claimed = function(x, y, z) return claimed[x .. "," .. y .. "," .. z] end,
			worn = opts and opts.worn})
	local taken, beds_removed, placed, cleared = {}, 0, {}, {}
	-- Only what is not yet planned (a village placed before the church gets the church), and
	-- clear of the buildings already there, which the survey reads as houses.
	local todo = {}
	for _, name in ipairs(village.unplanned(entry, village.WANTED)) do todo[name] = true end
	for _, b in ipairs(entry.buildings or {}) do
		local kind = layout.BUILDINGS[b.name]
		if kind and b.pos then
			local fx, fz = layout.footprint(kind.size, tonumber(b.rotat) or 0)
			taken[#taken + 1] = {minp = {x = b.pos.x, z = b.pos.z}, maxp = {x = b.pos.x + fx - 1, z = b.pos.z + fz - 1}}
		end
	end
	local standing = #taken
	local function in_standing(x, z)
		for i = 1, standing do if within(taken[i].minp, taken[i].maxp, x, z) then return true end end
		return false
	end
	for _, want in ipairs(M.ORDER) do
		if todo[want.name] then
			local building = layout.BUILDINGS[want.name]
			local function blocked_by(lo, hi)
				return function(x, z)
					if within(lo, hi, x, z) then return true end
					for _, t in ipairs(taken) do if within(t.minp, t.maxp, x, z) then return true end end
					return false
				end
			end
			-- A site whose entrance has a way to a street, facing the bell if it can: with the
			-- houses the site replaces counted as cleared.
			local function accept(site)
				local free = {}
				for k in pairs(cleared) do free[k] = true end
				for _, id in ipairs(site.houses) do
					for _, cell in ipairs(area.houses[id].cells) do
						-- A "house" reaching into one of our buildings is that building: never taken.
						if in_standing(cell.x, cell.z) then return false end
						free[hkey(cell.x, cell.z)] = true
					end
				end
				local first = layout.facing(building, site.minp, site.rotation, bell)
				for _, rotation in ipairs({first, (first + 180) % 360}) do
					local fx, fz = layout.footprint(building.size, rotation)
					local lo = {x = site.minp.x, z = site.minp.z}
					local hi = {x = lo.x + fx - 1, z = lo.z + fz - 1}
					local entrance = layout.entrance(building, lo, rotation)
					local steps = layout.path(area, sites, entrance, site.minp.y,
						{cleared = free, blocked = blocked_by(lo, hi)})
					if steps then
						site.turned, site.steps, site.entrance = rotation, steps, entrance
						return true
					end
				end
				return false
			end
			local site = sites.choose(area, bell, building.size, {
				villagers = here, taken = taken, beds_removed = beds_removed, free_only = want.free_only,
				accept = accept,
			})
			if not site then
				log("no site for the %s round the bell at %s", want.name, core.pos_to_string(bell))
			else
				local rotation = site.turned
				local fx, fz = layout.footprint(building.size, rotation)
				local lo = {x = site.minp.x, z = site.minp.z}
				local hi = {x = lo.x + fx - 1, z = lo.z + fz - 1}
				local floor = site.minp.y
				local released = 0
				for _, id in ipairs(site.houses) do
					local house = area.houses[id]
					released = released + remove_house(house, area, people)
					for _, cell in ipairs(house.cells) do cleared[hkey(cell.x, cell.z)] = true end
				end
				level(area, lo, hi, floor, building.size.y)
				local origin = {x = lo.x, y = floor + 1, z = lo.z}
				local file = core.get_modpath("living_villages") .. "/schematics/" .. building.file .. ".mts"
				core.place_schematic(origin, file, tostring(rotation), nil, true)
				construct(origin, {x = hi.x, y = floor + building.size.y, z = hi.z})
				notify_caches(origin, {x = hi.x, y = floor + building.size.y, z = hi.z})
				local entrance, steps = site.entrance, site.steps
				local laid = lay_path(area, steps or {}, entrance, floor)
				taken[#taken + 1] = {minp = {x = lo.x, z = lo.z}, maxp = {x = hi.x, z = hi.z}}
				beds_removed = beds_removed + site.beds
				placed[#placed + 1] = {
					name = want.name, pos = origin, rotat = tostring(rotation),
					entrance = {x = entrance.x, y = floor + 1, z = entrance.z},
					replaced = #site.houses, beds = site.beds,
				}
				log("placed the %s at %s (turned %d, entrance %s), %.0f from the bell at %s: replaced %d houses (%d beds,"
					.. " %d villagers rehoused) and %d field or decoration columns; path %s",
					want.name, core.pos_to_string(origin), rotation, core.pos_to_string(placed[#placed].entrance),
					math.sqrt((lo.x + hi.x - 2 * bell.x) ^ 2 + (lo.z + hi.z - 2 * bell.z) ^ 2) / 2,
					core.pos_to_string(bell), #site.houses, site.beds, released, site.light,
					steps and (#steps .. " steps to a street, " .. laid .. " laid") or "to no street")
			end
		end
	end
	index.update_village(bell, village.RADIUS, function(record)
		local planned = record.planned
		if not planned then
			planned = {}
			for _, name in ipairs(village.WANTED) do
				if not todo[name] then planned[name] = true end
			end
		end
		for name in pairs(todo) do planned[name] = true end
		record.planned = planned
		record.buildings = record.buildings or {}
		for _, b in ipairs(placed) do
			record.buildings[#record.buildings + 1] = b
			if b.name == "tavern" then record.tavern = vector.new(b.pos) end
		end
		record.placement = "placed"
	end)
	busy[key(bell)] = nil
end

-- Places the buildings of the village whose record is `entry` (pending), once. `opts.worn(x,
-- y, z)` says whether a grass path there is one villagers wore (paths.lua), which is built on
-- like the grass it was.
function M.start(index, entry, opts)
	if not index or not entry or not entry.bell then return false end
	local bell = vector.new(entry.bell)
	local k = key(bell)
	if busy[k] then return false end
	busy[k] = true
	local config = sites.config
	local r = config.reach + config.house_span + 8
	local minp = {x = bell.x - r, y = bell.y - 24, z = bell.z - r}
	local maxp = {x = bell.x + r, y = bell.y + 32, z = bell.z + r}
	log("placing our buildings round the bell at %s", core.pos_to_string(bell))
	core.emerge_area(minp, maxp, function(_, _, remaining)
		if remaining > 0 then return end
		local ok, err = pcall(place_all, index, entry, minp, maxp, opts)
		if not ok then
			busy[k] = nil
			core.log("error", "[living_villages] placing our buildings round the bell at "
				.. core.pos_to_string(bell) .. " failed: " .. tostring(err))
		end
	end)
	return true
end

return M

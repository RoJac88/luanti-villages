-- Where this mod's buildings go in a Mineclonia village (docs/mineclonia-port.md, "Our
-- buildings in a Mineclonia village"). The tavern and the church belong in the middle, but
-- Mineclonia's houses, streets and fields have taken the ground round its bell, so a site
-- there may replace some of the village: fields and decoration cheaply, a whole house dearly
-- and only when the village can spare its beds; never the bell, a claimed job block or a
-- street. The butcher goes anywhere and replaces nothing (`free_only`).
--
-- `survey` reads the area round the bell once into a summary per column: the natural ground
-- (`surface`), the worst thing standing on it, and which houses. A house is the connected
-- building nodes (`flood`), counted once with its beds and whether it holds a claimed job
-- block. `choose` then scores each candidate footprint from its columns alone: its distance
-- from the bell plus what it replaces. Plain functions of a node getter, so tests need no
-- engine.
local M = {}

-- Classes, worst last: a column takes the worst of what stands on its ground.
M.FREE, M.LIGHT, M.BUILDING, M.STREET, M.KEEP = 1, 2, 3, 4, 5

M.config = {
	-- How far from the bell no footprint comes: the plaza, where villagers gather and the
	-- holiday market stands (market_site.lua).
	plaza = 7,
	-- How far out sites are tried, from the bell.
	reach = 40,
	-- Most a footprint's natural ground may vary, in nodes; the placing levels it.
	level = 3,
	-- What a footprint column of field or decoration adds to the score (a tavern's 160 columns
	-- of field, 3.2), and each house it replaces: a house goes for a site 5 nodes nearer. A
	-- tavern in a middle of houses replaces two to four (a test village: free ground 30 out
	-- beat a central site at 12 a house); the spare beds limit how many.
	light_cost = 0.02,
	house_cost = 5,
	-- Beds a village keeps beyond one a villager, for births.
	spare_beds = 2,
	-- Largest house a flood accepts, in nodes, and across; anything bigger is no house.
	house_nodes = 4000,
	house_span = 32,
	-- Least gap between two of our footprints.
	gap = 3,
}

local NATURAL_GROUPS = {"dirt", "sand", "overworld_carvable", "sandstone", "grass_block", "ice"}
local CLEARED_GROUPS = {"plant", "flower", "leaves", "tree", "double_plant", "snow_layer"}
local LIGHT_GROUPS = {"fence", "lantern", "torch", "flower_pot", "composter", "wool"}
local STREETS = {["mcl_core:grass_path"] = true}
local NATURAL_NAMES = {["mcl_core:gravel"] = true, ["mcl_core:clay"] = true}

local function any_group(group, name, list)
	for _, g in ipairs(list) do
		if (group(name, g) or 0) > 0 then return true end
	end
	return false
end

-- Whether `name` is the natural ground a column stands on.
function M.is_ground(name, group)
	if NATURAL_NAMES[name] then return true end
	if (group(name, "soil") or 0) >= 2 then return false end -- farmland
	return any_group(group, name, NATURAL_GROUPS)
end

-- What standing on the ground `name` is: cleared freely (air, plants, trees), a field or
-- decoration (LIGHT), a building node, a street, or never touched (KEEP: the bell, water).
-- `group(name, g)` is core.get_item_group.
function M.classify(name, group)
	if name == "air" or name == "ignore" or name == "mcl_villages:village_block" then return M.FREE end
	if STREETS[name] then return M.STREET end
	if (group(name, "bell") or 0) > 0 or (group(name, "liquid") or 0) > 0 then return M.KEEP end
	if (group(name, "soil") or 0) >= 2 or name == "mcl_farming:hay_block" then return M.LIGHT end
	if any_group(group, name, CLEARED_GROUPS) then return M.FREE end
	if any_group(group, name, LIGHT_GROUPS) then return M.LIGHT end
	if M.is_ground(name, group) then return M.FREE end
	return M.BUILDING
end

local function hkey(x, z) return x .. "," .. z end
local function key(x, y, z) return x .. "," .. y .. "," .. z end

-- The area round the bell, from `get(x, y, z)` (a node name) over minp..maxp:
-- columns[hkey] = {surface = y or nil, class, houses = {id = true}}, houses[id] = {beds,
-- claimed, nodes, cells, minp, maxp, whole}. `opts.claimed(x, y, z)` says whether a job block there
-- is claimed; `opts.height` is how far above the ground a footprint reaches; `opts.worn(x, y,
-- z)` says whether a grass path there is one villagers wore (paths.lua: our own, which grows
-- back), which counts as the ground it was, not a street. A lived-in village's middle is
-- mostly worn (thinkpad world: 3189 of 7900 columns), and no tavern found a site in it.
function M.survey(get, group, minp, maxp, opts)
	opts = opts or {}
	local config = opts.config or M.config
	local height = opts.height or 12
	local area = {minp = minp, maxp = maxp, columns = {}, houses = {}, beds = 0}
	local house_of = {}
	local function inside(x, y, z)
		return x >= minp.x and x <= maxp.x and y >= minp.y and y <= maxp.y and z >= minp.z and z <= maxp.z
	end
	local function flood(x0, y0, z0)
		local id = #area.houses + 1
		local house = {beds = 0, claimed = false, nodes = 0, whole = true, cells = {},
			minp = {x = x0, y = y0, z = z0}, maxp = {x = x0, y = y0, z = z0}}
		area.houses[id] = house
		local stack = {{x0, y0, z0}}
		house_of[key(x0, y0, z0)] = id
		while #stack > 0 do
			local p = table.remove(stack)
			local x, y, z = p[1], p[2], p[3]
			local name = get(x, y, z)
			house.nodes = house.nodes + 1
			house.cells[house.nodes] = {x = x, y = y, z = z}
			if (group(name, "bed_bottom") or 0) > 0 then house.beds = house.beds + 1 end
			if opts.claimed and opts.claimed(x, y, z) then house.claimed = true end
			local lo, hi = house.minp, house.maxp
			lo.x, lo.y, lo.z = math.min(lo.x, x), math.min(lo.y, y), math.min(lo.z, z)
			hi.x, hi.y, hi.z = math.max(hi.x, x), math.max(hi.y, y), math.max(hi.z, z)
			if house.nodes > config.house_nodes or hi.x - lo.x > config.house_span
				or hi.z - lo.z > config.house_span then
				house.whole = false
				break
			end
			for _, d in ipairs({{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) do
				local nx, ny, nz = x + d[1], y + d[2], z + d[3]
				local k = key(nx, ny, nz)
				if not house_of[k] then
					if not inside(nx, ny, nz) then
						-- Runs past what was surveyed: not known whole.
						local n = get(nx, ny, nz)
						if n and M.classify(n, group) == M.BUILDING then house.whole = false end
					elseif M.classify(get(nx, ny, nz), group) == M.BUILDING then
						house_of[k] = id
						stack[#stack + 1] = {nx, ny, nz}
					end
				end
			end
		end
		return id
	end
	for x = minp.x, maxp.x do
		for z = minp.z, maxp.z do
			local column = {class = M.FREE, houses = {}}
			area.columns[hkey(x, z)] = column
			for y = maxp.y, minp.y, -1 do
				local name = get(x, y, z)
				if M.is_ground(name, group) or (STREETS[name] and opts.worn and opts.worn(x, y, z)) then
					column.surface = y
					break
				end
			end
			local top = column.surface and math.min(maxp.y, column.surface + height) or maxp.y
			local bottom = column.surface and column.surface + 1 or minp.y
			for y = bottom, top do
				local name = get(x, y, z)
				local class = M.classify(name, group)
				if class == M.BUILDING then
					local id = house_of[key(x, y, z)] or flood(x, y, z)
					column.houses[id] = true
					if (group(name, "bed_bottom") or 0) > 0 then area.beds = area.beds + 1 end
				end
				if class > column.class then column.class = class end
			end
		end
	end
	return area
end

local function overlaps(a_min, a_max, b_min, b_max, gap)
	return a_min.x - gap <= b_max.x and a_max.x + gap >= b_min.x
		and a_min.z - gap <= b_max.z and a_max.z + gap >= b_min.z
end

-- Horizontal distance from `p` to the nearest point of the box lo..hi.
local function box_distance(p, lo, hi)
	local dx = math.max(lo.x - p.x, 0, p.x - hi.x)
	local dz = math.max(lo.z - p.z, 0, p.z - hi.z)
	return math.sqrt(dx * dx + dz * dz)
end

-- The score of the footprint lo..hi (x, z), or nil and why it cannot be used.
-- `state.beds_left` is how many beds the village can still lose.
function M.score(area, bell, lo, hi, opts)
	local config = opts.config or M.config
	if box_distance(bell, lo, hi) < config.plaza then return nil, "plaza" end
	for _, taken in ipairs(opts.taken or {}) do
		if overlaps(lo, hi, taken.minp, taken.maxp, config.gap) then return nil, "taken" end
	end
	local low, high, light, houses = math.huge, -math.huge, 0, {}
	for x = lo.x, hi.x do
		for z = lo.z, hi.z do
			local column = area.columns[hkey(x, z)]
			if not column then return nil, "outside" end
			if not column.surface then return nil, "no ground" end
			if column.class == M.KEEP then return nil, "kept" end
			if column.class == M.STREET then return nil, "street" end
			if opts.free_only and column.class ~= M.FREE then return nil, "not free" end
			if column.class == M.LIGHT then light = light + 1 end
			for id in pairs(column.houses) do houses[id] = true end
			low, high = math.min(low, column.surface), math.max(high, column.surface)
		end
	end
	if high - low > config.level then return nil, "uneven" end
	local beds, count = 0, 0
	for id in pairs(houses) do
		local house = area.houses[id]
		if house.claimed then return nil, "claimed job block" end
		if not house.whole then return nil, "not a house" end
		beds, count = beds + house.beds, count + 1
	end
	if beds > (opts.beds_left or 0) then return nil, "beds" end
	local centre = {x = (lo.x + hi.x) / 2, z = (lo.z + hi.z) / 2}
	local dx, dz = centre.x - bell.x, centre.z - bell.z
	local score = math.sqrt(dx * dx + dz * dz) + light * config.light_cost + count * config.house_cost
	-- The floor: the footprint's most common ground height, rounded down when two tie.
	local heights = {}
	for x = lo.x, hi.x do
		for z = lo.z, hi.z do
			local y = area.columns[hkey(x, z)].surface
			heights[y] = (heights[y] or 0) + 1
		end
	end
	local floor, most = nil, -1
	for y, n in pairs(heights) do
		if n > most or (n == most and y < floor) then floor, most = y, n end
	end
	local replaced = {}
	for id in pairs(houses) do replaced[#replaced + 1] = id end
	table.sort(replaced)
	return {score = score, minp = {x = lo.x, y = floor, z = lo.z}, maxp = {x = hi.x, y = floor, z = hi.z},
		houses = replaced, beds = beds, light = light}
end

-- The best site for a footprint `size` ({x, z}) round `bell`, trying both orientations
-- (`rotation` 0 keeps x along x, 90 swaps them), or nil. `opts.villagers` is how many live
-- there; `opts.taken` the footprints already placed; `opts.free_only` keeps it off
-- anything but free ground; `opts.accept(site)`, if given, must say yes too, asked of the
-- sites best first (mineclonia_buildings.lua: a way from the entrance to a street).
function M.choose(area, bell, size, opts)
	opts = opts or {}
	local config = opts.config or M.config
	local beds_left = area.beds - (opts.villagers or 0) - config.spare_beds - (opts.beds_removed or 0)
	local scoring = {config = config, taken = opts.taken, free_only = opts.free_only,
		beds_left = math.max(beds_left, 0)}
	local found = {}
	for _, rotation in ipairs({0, 90}) do
		local sx, sz = size.x, size.z
		if rotation == 90 then sx, sz = sz, sx end
		for x = bell.x - config.reach, bell.x + config.reach - sx + 1 do
			for z = bell.z - config.reach, bell.z + config.reach - sz + 1 do
				local lo, hi = {x = x, z = z}, {x = x + sx - 1, z = z + sz - 1}
				local site = M.score(area, bell, lo, hi, scoring)
				if site then
					site.rotation = rotation
					found[#found + 1] = site
				end
			end
		end
	end
	table.sort(found, function(a, b)
		if a.score ~= b.score then return a.score < b.score end
		if a.minp.x ~= b.minp.x then return a.minp.x < b.minp.x end
		if a.minp.z ~= b.minp.z then return a.minp.z < b.minp.z end
		return a.rotation < b.rotation
	end)
	for _, site in ipairs(found) do
		if not opts.accept or opts.accept(site) then return site end
	end
	return nil
end

return M

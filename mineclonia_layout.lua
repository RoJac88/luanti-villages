-- How one of this mod's buildings sits on a site in a Mineclonia village (docs/mineclonia-port.md,
-- "Our buildings in a Mineclonia village"): which way it faces, where its entrance lands, and
-- the path from there to the village's streets. Plain functions, tested without the engine;
-- mineclonia_buildings.lua places with them.
local M = {}

-- Each building's schematic (schematics/<name>.mts), its size, and its entrance: the cell
-- outside its main door, at the ground, from which the steps lead in (schematic x, z).
M.BUILDINGS = {
	tavern = {file = "tavern", size = {x = 16, y = 10, z = 10}, entrance = {x = 0, z = 5}},
	butcher = {file = "butcher", size = {x = 9, y = 11, z = 7}, entrance = {x = -1, z = 3}},
	-- VoxeLibre's stock church as church_schematic.lua furnishes it, without its foundation
	-- layer (tools/church_mts.py): the door in its west wall, the steps from x 0.
	church = {file = "church", size = {x = 13, y = 14, z = 14}, entrance = {x = -1, z = 6}},
}

-- Where schematic cell (x, z) of a schematic `size` lands, from the site's corner, when
-- core.place_schematic turns it by `rotation` (Luanti Schematic::blitToVManip: at 90 a cell's
-- x becomes its z and its z the far side's x).
function M.rotate(x, z, size, rotation)
	if rotation == 90 then return z, size.x - 1 - x end
	if rotation == 180 then return size.x - 1 - x, size.z - 1 - z end
	if rotation == 270 then return size.z - 1 - z, x end
	return x, z
end

-- The footprint across x and z when turned by `rotation`.
function M.footprint(size, rotation)
	if rotation == 90 or rotation == 270 then return size.z, size.x end
	return size.x, size.z
end

-- The entrance's position for a building placed at `minp` turned by `rotation`.
function M.entrance(building, minp, rotation)
	local x, z = M.rotate(building.entrance.x, building.entrance.z, building.size, rotation)
	return {x = minp.x + x, z = minp.z + z}
end

-- Of the two turns that give the footprint mineclonia_sites.choose picked (`rotation` 0
-- or 90), the one whose entrance is nearer the bell.
function M.facing(building, minp, rotation, bell)
	local best, best_distance
	for _, r in ipairs({rotation, rotation + 180}) do
		local e = M.entrance(building, minp, r)
		local dx, dz = e.x - bell.x, e.z - bell.z
		local d = dx * dx + dz * dz
		if not best_distance or d < best_distance then best, best_distance = r, d end
	end
	return best
end

local function hkey(x, z) return x .. "," .. z end

-- The shortest walk over the surveyed columns (mineclonia_sites.survey) from `from` to the
-- nearest street column, as a list of {x, z} from the first step off `from` to the last
-- before the street, or nil. A step goes to a column of free ground or field, at most one
-- node up or down, never into `blocked(x, z)` (the footprints). `cleared[hkey]` columns (a
-- replaced house's) count as free; `from_y` is the entrance's ground.
function M.path(area, sites, from, from_y, opts)
	opts = opts or {}
	local reach = opts.reach or 40
	local cleared = opts.cleared or {}
	local function column(x, z) return area.columns[hkey(x, z)] end
	local function surface(x, z)
		if x == from.x and z == from.z then return from_y end
		local c = column(x, z)
		return c and c.surface
	end
	local start = hkey(from.x, from.z)
	local previous = {[start] = false}
	local queue, head = {{from.x, from.z}}, 1
	while queue[head] do
		local x, z = queue[head][1], queue[head][2]
		head = head + 1
		for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
			local nx, nz = x + d[1], z + d[2]
			local k = hkey(nx, nz)
			local c = column(nx, nz)
			if previous[k] == nil and c and c.surface and math.abs(nx - from.x) <= reach
				and math.abs(nz - from.z) <= reach and not (opts.blocked and opts.blocked(nx, nz))
				and math.abs(c.surface - surface(x, z)) <= 1 then
				local class = cleared[k] and sites.FREE or c.class
				if class == sites.STREET then
					local steps, at = {}, hkey(x, z)
					while at and at ~= start do
						table.insert(steps, 1, at)
						at = previous[at]
					end
					local list = {}
					for _, s in ipairs(steps) do
						local px, pz = s:match("^(-?%d+),(-?%d+)$")
						list[#list + 1] = {x = tonumber(px), z = tonumber(pz)}
					end
					return list
				end
				if class == sites.FREE or class == sites.LIGHT then
					previous[k] = hkey(x, z)
					queue[#queue + 1] = {nx, nz}
				end
			end
		end
	end
	return nil
end

return M

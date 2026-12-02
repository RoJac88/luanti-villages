-- Run with: lua tests/mineclonia_layout.lua
-- mineclonia_layout.lua: how our buildings sit on a site in a Mineclonia village.
local layout = dofile("mineclonia_layout.lua")
local sites = dofile("mineclonia_sites.lua")

-- Every cell of a 16 x 10 schematic lands inside the turned footprint, each on its own.
for _, rotation in ipairs({0, 90, 180, 270}) do
	local size = {x = 16, z = 10}
	local fx, fz = layout.footprint(size, rotation)
	local seen, count = {}, 0
	for x = 0, size.x - 1 do
		for z = 0, size.z - 1 do
			local rx, rz = layout.rotate(x, z, size, rotation)
			assert(rx >= 0 and rx < fx and rz >= 0 and rz < fz, rotation .. ": " .. rx .. "," .. rz)
			local k = rx .. "," .. rz
			assert(not seen[k])
			seen[k] = true
			count = count + 1
		end
	end
	assert(count == 160)
end
-- A quarter turn takes the west edge (x 0) to the north (z largest... z = size.x - 1 - x).
local x, z = layout.rotate(0, 5, {x = 16, z = 10}, 90)
assert(x == 5 and z == 15)
x, z = layout.rotate(0, 5, {x = 16, z = 10}, 180)
assert(x == 15 and z == 4)
x, z = layout.rotate(0, 5, {x = 16, z = 10}, 270)
assert(x == 4 and z == 0)
-- Two turns are a half turn.
for _, c in ipairs({{0, 0}, {3, 7}, {15, 9}}) do
	local size = {x = 16, z = 10}
	local ax, az = layout.rotate(c[1], c[2], size, 90)
	local bx, bz = layout.rotate(ax, az, {x = 10, z = 16}, 90)
	local hx, hz = layout.rotate(c[1], c[2], size, 180)
	assert(bx == hx and bz == hz)
end

-- The tavern faces its entrance toward the bell.
local tavern = layout.BUILDINGS.tavern
local minp = {x = 10, z = -5}
-- Bell to the west: unturned, the west door (x 0) is nearer than turned round.
assert(layout.facing(tavern, minp, 0, {x = 0, z = 0}) == 0)
assert(layout.facing(tavern, minp, 0, {x = 40, z = 0}) == 180)
local e = layout.entrance(tavern, minp, 0)
assert(e.x == 10 and e.z == 0)
e = layout.entrance(tavern, minp, 180)
assert(e.x == 25 and e.z == -1)
-- Turned a quarter: the entrance is on a z side.
local r = layout.facing(tavern, {x = -5, z = 10}, 90, {x = 0, z = 0})
local re = layout.entrance(tavern, {x = -5, z = 10}, r)
assert(re.z == 10 or re.z == 25)
assert(re.z == 10, "the side toward the bell")

-- The church's entrance is outside its west door (x 2, z 6 to 7), at the foot of the steps.
local church = layout.BUILDINGS.church
local ce = layout.entrance(church, {x = 0, z = 0}, 0)
assert(ce.x == -1 and ce.z == 6)
ce = layout.entrance(church, {x = 0, z = 0}, 180)
assert(ce.x == 13 and ce.z == 7, "turned round, outside the east side")

-- A path from the entrance to the nearest street, round what is blocked, over steps of one.
do
	local area = {columns = {}}
	for px = -20, 20 do
		for pz = -20, 20 do area.columns[px .. "," .. pz] = {surface = 0, class = sites.FREE, houses = {}} end
	end
	for pz = -20, 20 do area.columns["10," .. pz].class = sites.STREET end
	-- A wall of house between, with a gap at the north end.
	for pz = -20, 15 do area.columns["5," .. pz].class = sites.BUILDING end
	local path = layout.path(area, sites, {x = 0, z = 0}, 0, {})
	assert(path and #path > 10, "round the house")
	local last = path[#path]
	assert(last.x == 9, "ends beside the street")
	for _, step in ipairs(path) do assert(area.columns[step.x .. "," .. step.z].class ~= sites.BUILDING) end
	-- The house replaced: straight across.
	local cleared = {}
	for pz = -20, 15 do cleared["5," .. pz] = true end
	local straight = layout.path(area, sites, {x = 0, z = 0}, 0, {cleared = cleared})
	assert(#straight == 9, "straight: " .. #straight)
	-- Blocked by a footprint, and no way over a two-node step.
	assert(layout.path(area, sites, {x = 0, z = 0}, 0, {cleared = cleared,
		blocked = function(bx) return bx == 3 end}) == nil)
	for pz = -20, 20 do area.columns["7," .. pz].surface = 2 end
	assert(layout.path(area, sites, {x = 0, z = 0}, 0, {cleared = cleared}) == nil)
	for pz = -20, 20 do area.columns["7," .. pz].surface = 1 end
	assert(layout.path(area, sites, {x = 0, z = 0}, 0, {cleared = cleared}), "one up is a step")
end

print("mineclonia_layout.lua: ok")

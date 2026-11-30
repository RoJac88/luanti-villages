-- Run with: lua tests/mineclonia_sites.lua
-- mineclonia_sites.lua: where our buildings go in a Mineclonia village.
local sites = dofile("mineclonia_sites.lua")

local GROUPS = {
	["mcl_core:dirt"] = {dirt = 1, soil = 1},
	["mcl_core:dirt_with_grass"] = {dirt = 2, soil = 1, grass_block = 1},
	["mcl_core:stone"] = {overworld_carvable = 1, stone = 1},
	["mcl_core:sand"] = {sand = 1},
	["mcl_farming:soil_wet"] = {soil = 3},
	["mcl_farming:wheat_7"] = {plant = 1},
	["mcl_flowers:tallgrass"] = {plant = 1},
	["mcl_trees:tree_oak"] = {tree = 1},
	["mcl_trees:wood_oak"] = {wood = 1},
	["mcl_core:cobble"] = {cobble = 1},
	["mcl_core:glass"] = {glass = 1},
	["mcl_beds:bed_red_bottom"] = {bed = 1, bed_bottom = 1},
	["mcl_beds:bed_red_top"] = {bed = 1},
	["mcl_composters:composter"] = {composter = 1},
	["mcl_fences:oak_fence"] = {fence = 1},
	["mcl_lanterns:lantern_floor"] = {lantern = 1},
	["mcl_bells:bell"] = {bell = 1},
	["mcl_core:water_source"] = {liquid = 3, water = 3},
	["mcl_smoker:smoker"] = {},
}
local function group(name, g) return (GROUPS[name] or {})[g] or 0 end

-- Classes.
assert(sites.classify("air", group) == sites.FREE)
assert(sites.classify("mcl_flowers:tallgrass", group) == sites.FREE)
assert(sites.classify("mcl_trees:tree_oak", group) == sites.FREE, "a tree is cleared")
assert(sites.classify("mcl_farming:soil_wet", group) == sites.LIGHT, "farmland is a field")
assert(sites.classify("mcl_farming:hay_block", group) == sites.LIGHT)
assert(sites.classify("mcl_fences:oak_fence", group) == sites.LIGHT)
assert(sites.classify("mcl_core:grass_path", group) == sites.STREET)
assert(sites.classify("mcl_bells:bell", group) == sites.KEEP)
assert(sites.classify("mcl_core:water_source", group) == sites.KEEP)
assert(sites.classify("mcl_core:cobble", group) == sites.BUILDING)
assert(sites.classify("mcl_beds:bed_red_bottom", group) == sites.BUILDING)
assert(sites.is_ground("mcl_core:dirt_with_grass", group) and sites.is_ground("mcl_core:stone", group))
assert(not sites.is_ground("mcl_farming:soil_wet", group), "farmland is not natural ground")

-- A flat world: dirt at y 0, the bell on it at the origin.
local function new_world()
	local world = {nodes = {}, claimed = {}}
	function world.set(x, y, z, name) world.nodes[x .. "," .. y .. "," .. z] = name end
	function world.get(x, y, z)
		local name = world.nodes[x .. "," .. y .. "," .. z]
		if name then return name end
		return y <= 0 and "mcl_core:dirt" or "air"
	end
	-- A house: cobble walls 3 high round x0..x1, z0..z1 on the ground, `beds` beds inside.
	function world.house(x0, z0, x1, z1, beds)
		for x = x0, x1 do
			for z = z0, z1 do
				local wall = x == x0 or x == x1 or z == z0 or z == z1
				for y = 1, 3 do
					if wall or y == 3 then world.set(x, y, z, "mcl_core:cobble") end
				end
			end
		end
		for i = 1, beds or 0 do world.set(x0 + i, 1, z0 + 1, "mcl_beds:bed_red_bottom") end
	end
	function world.field(x0, z0, x1, z1)
		for x = x0, x1 do
			for z = z0, z1 do world.set(x, 0, z, "mcl_farming:soil_wet"); world.set(x, 1, z, "mcl_farming:wheat_7") end
		end
	end
	function world.street(x0, z0, x1, z1)
		for x = x0, x1 do for z = z0, z1 do world.set(x, 0, z, "mcl_core:grass_path") end end
	end
	world.set(0, 1, 0, "mcl_bells:bell")
	return world
end
local bell = {x = 0, y = 1, z = 0}
local function survey(world, r)
	r = r or 50
	return sites.survey(world.get, group, {x = -r, y = -8, z = -r}, {x = r, y = 16, z = r}, {
		height = 10, claimed = function(x, y, z) return world.claimed[x .. "," .. y .. "," .. z] end,
	})
end

-- Columns and houses.
do
	local world = new_world()
	world.house(10, 10, 15, 15, 2)
	world.field(20, 0, 24, 4)
	world.street(0, 20, 10, 21)
	local area = survey(world)
	assert(area.columns["12,12"].surface == 0 and area.columns["12,12"].class == sites.BUILDING)
	assert(#area.houses == 1 and area.houses[1].beds == 2 and area.houses[1].whole)
	assert(area.houses[1].minp.x == 10 and area.houses[1].maxp.z == 15)
	assert(area.beds == 2)
	assert(area.columns["22,2"].class == sites.LIGHT and area.columns["22,2"].surface == -1,
		"a field's ground is under its farmland")
	assert(area.columns["5,20"].class == sites.STREET)
	assert(area.columns["0,0"].class == sites.KEEP)
	assert(area.columns["30,30"].class == sites.FREE and area.columns["30,30"].surface == 0)
end

-- Same distance from the bell: free ground beats a field, a field beats a house.
do
	local world = new_world()
	world.field(-20, 10, -11, 19)
	world.house(10, -20, 19, -11, 1)
	-- Plenty of beds elsewhere, so the house may go.
	world.house(-45, -45, -36, -40, 8)
	local area = survey(world)
	local opts = {beds_left = 6}
	local free = sites.score(area, bell, {x = 10, z = 10}, {x = 19, z = 19}, opts)
	local field = sites.score(area, bell, {x = -20, z = 10}, {x = -11, z = 19}, opts)
	local house = sites.score(area, bell, {x = 10, z = -20}, {x = 19, z = -11}, opts)
	assert(free and field and house)
	assert(free.score < field.score and field.score < house.score)
	assert(field.light == 100 and #house.houses == 1 and house.beds == 1)
	assert(field.score - free.score < 3, "a field costs a little")
	assert(house.score - free.score >= 5, "a house a lot")
	assert(free.minp.y == 0 and field.minp.y == -1, "the floor is the footprint's ground")
	-- A house goes only with beds to spare.
	local none, why = sites.score(area, bell, {x = 10, z = -20}, {x = 19, z = -11}, {beds_left = 0})
	assert(none == nil and why == "beds")
	-- Never off free ground when free_only.
	assert(select(2, sites.score(area, bell, {x = -20, z = 10}, {x = -11, z = 19}, {free_only = true})) == "not free")
end

-- Never the plaza, a street, the bell, water, a claimed job block, or uneven ground.
do
	local world = new_world()
	world.street(20, 0, 21, 30)
	world.house(-20, -20, -12, -12, 3)
	world.set(-15, 1, -15, "mcl_composters:composter")
	world.claimed["-14,1,-14"] = true
	world.set(-14, 1, -14, "mcl_smoker:smoker")
	world.set(30, 0, -30, "mcl_core:water_source")
	for x = -30, -21 do for z = 20, 29 do world.set(x, 1, z, "mcl_core:dirt") end end
	for x = -30, -26 do for z = 20, 29 do for y = 2, 5 do world.set(x, y, z, "mcl_core:dirt") end end end
	local area = survey(world)
	local opts = {beds_left = 10}
	assert(select(2, sites.score(area, bell, {x = 2, z = 2}, {x = 9, z = 9}, opts)) == "plaza")
	assert(select(2, sites.score(area, bell, {x = 16, z = 5}, {x = 25, z = 12}, opts)) == "street")
	assert(select(2, sites.score(area, bell, {x = -22, z = -22}, {x = -10, z = -10}, opts)) == "claimed job block")
	assert(select(2, sites.score(area, bell, {x = 26, z = -34}, {x = 34, z = -26}, opts)) == "kept")
	assert(select(2, sites.score(area, bell, {x = -32, z = 20}, {x = -22, z = 29}, opts)) == "uneven")
	assert(select(2, sites.score(area, bell, {x = 45, z = 45}, {x = 60, z = 50}, opts)) == "outside")
	-- Clear of what is taken, by the gap.
	local taken = {{minp = {x = 10, z = 10}, maxp = {x = 19, z = 19}}}
	assert(select(2, sites.score(area, bell, {x = 12, z = 21}, {x = 18, z = 26}, {taken = taken})) == "taken")
end

-- A building too big to be a house, or running past the survey, is never replaced.
do
	local world = new_world()
	for x = -40, 0 do for z = 15, 18 do world.set(x, 1, z, "mcl_core:cobble") end end
	local area = survey(world)
	assert(area.houses[1].whole == false)
	assert(select(2, sites.score(area, bell, {x = -20, z = 12}, {x = -10, z = 20}, {beds_left = 99})) == "not a house")
	local small = survey(world, 20)
	assert(small.houses[1].whole == false, "runs past what was surveyed")
end

-- In a village whose middle is houses round the plaza, the tavern replaces the nearest
-- house it may, not free ground at the edge; the butcher, free only, goes to the edge.
do
	local world = new_world()
	-- A ring of houses round the plaza, each with one bed, streets between.
	local ring = {{8, -6, 17, 5}, {-17, -6, -8, 5}, {-6, 8, 5, 17}, {-6, -17, 5, -8}}
	for _, h in ipairs(ring) do world.house(h[1], h[2], h[3], h[4], 1) end
	-- Spare beds in houses further out.
	world.house(30, 30, 38, 36, 6)
	-- Fields filling the rest of the middle, so free ground starts beyond them.
	world.field(8, 8, 28, 28); world.field(-28, 8, -8, 28); world.field(-28, -28, -8, -8); world.field(8, -28, 28, -8)
	world.field(-7, 18, 7, 28); world.field(-7, -28, 7, -18); world.field(18, -7, 28, 7); world.field(-28, -7, -18, 7)
	local area = survey(world)
	local tavern = sites.choose(area, bell, {x = 16, z = 10}, {villagers = 4})
	assert(tavern, "a tavern site")
	local dx, dz = (tavern.minp.x + tavern.maxp.x) / 2, (tavern.minp.z + tavern.maxp.z) / 2
	assert(math.sqrt(dx * dx + dz * dz) < 24, "the tavern is in the middle: " .. dx .. "," .. dz)
	assert(#tavern.houses > 0 or tavern.light > 0, "it replaced something of the village's")
	-- Beds: 4 + 6 = 10, 4 villagers and 2 for births leave 4 to lose.
	assert(tavern.beds <= 4)
	local butcher = sites.choose(area, bell, {x = 9, z = 7}, {villagers = 4, free_only = true,
		taken = {tavern}})
	assert(butcher and #butcher.houses == 0 and butcher.light == 0)
	local bx, bz = (butcher.minp.x + butcher.maxp.x) / 2, (butcher.minp.z + butcher.maxp.z) / 2
	assert(math.sqrt(bx * bx + bz * bz) > 20, "the butcher takes free ground, out past the fields")
	-- The church after the tavern keeps clear of it, and of the beds the tavern took.
	local church = sites.choose(area, bell, {x = 12, z = 9}, {villagers = 4, taken = {tavern},
		beds_removed = tavern.beds})
	assert(church and church.beds + tavern.beds <= 4)
	assert(church.maxp.x + 3 < tavern.minp.x or church.minp.x - 3 > tavern.maxp.x
		or church.maxp.z + 3 < tavern.minp.z or church.minp.z - 3 > tavern.maxp.z)
end

-- A middle of nothing but houses: the tavern replaces some, whole, within the beds the
-- village can lose; with no beds to spare it goes out to free ground.
do
	local world = new_world()
	for _, cx in ipairs({-20, -10, 10, 20}) do
		for _, cz in ipairs({-20, -10, 10, 20}) do world.house(cx - 4, cz - 4, cx + 4, cz + 4, 1) end
	end
	for _, c in ipairs({{0, -20}, {0, -10}, {0, 10}, {0, 20}, {-20, 0}, {-10, 0}, {10, 0}, {20, 0}}) do
		world.house(c[1] - 3, c[2] - 3, c[1] + 3, c[2] + 3, 1)
	end
	world.house(-46, -46, -38, -40, 6)
	local area = survey(world)
	assert(area.beds == 30)
	local tavern = sites.choose(area, bell, {x = 16, z = 10}, {villagers = 20})
	assert(tavern and #tavern.houses > 0 and tavern.beds <= 8, "replaces houses within 30 - 20 - 2 beds")
	local dx, dz = (tavern.minp.x + tavern.maxp.x) / 2, (tavern.minp.z + tavern.maxp.z) / 2
	assert(math.sqrt(dx * dx + dz * dz) < 24, "in the middle: " .. dx .. "," .. dz)
	for _, id in ipairs(tavern.houses) do assert(area.houses[id].whole) end
	local crowded = sites.choose(area, bell, {x = 16, z = 10}, {villagers = 28})
	assert(crowded and #crowded.houses == 0, "no beds to spare: no house goes")
end

-- A worn path (paths.lua: villagers walked the grass bare) is the ground it was, not a street.
do
	local world = new_world()
	world.street(10, -5, 30, 5)
	local worn = function(x, y, z) return y == 0 and x >= 10 and x <= 30 and z >= -5 and z <= 5 and x ~= 20 end
	local area = sites.survey(world.get, group, {x = -50, y = -8, z = -50}, {x = 50, y = 16, z = 50}, {height = 10, worn = worn})
	assert(area.columns["15,0"].class == sites.FREE and area.columns["15,0"].surface == 0)
	assert(area.columns["20,0"].class == sites.STREET, "a generated street stays one")
	local site = sites.score(area, bell, {x = 10, z = -5}, {x = 19, z = 4}, {})
	assert(site, "built over")
end

print("mineclonia_sites.lua: ok")

-- Run with: lua tests/house_schematic.lua
minetest = {}
local furnish, house = dofile("house_schematic.lua")

-- Each stock house, from its fixture, gets one chest per bed, nearer that bed than any other.
local function load(name)
	local t = dofile("tests/fixtures/buildings/" .. name .. ".lua")
	local data = {}
	for i, id in ipairs(t.ids) do data[i] = {name = t.names[id + 1], param2 = t.param2 and t.param2[i] or 0} end
	return {size = t.size, data = data}
end
local function cells(schematic, pattern)
	local found = {}
	local size = schematic.size
	for i, cell in ipairs(schematic.data) do
		if cell.name:find(pattern) then
			local n = i - 1
			found[#found + 1] = {x = n % size.x, y = math.floor(n / size.x) % size.y, z = math.floor(n / (size.x * size.y))}
		end
	end
	return found
end
local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

for _, name in ipairs({"small_house", "medium_house", "large_house"}) do
	local schematic = load(name)
	assert(#cells(schematic, "^mcl_chests:") == 0, name .. " starts with no chest")
	assert(furnish(schematic), name)
	local chests, beds = cells(schematic, "^mcl_chests:chest$"), cells(schematic, "^mcl_beds:.*_bottom$")
	assert(#chests == #beds and #beds > 0, name .. ": a chest per bed")
	for _, bed in ipairs(beds) do
		table.sort(chests, function(a, b) return distance(a, bed) < distance(b, bed) end)
		assert(distance(chests[1], bed) <= 2.5, name .. ": a chest beside each bed")
		assert(#chests == 1 or distance(chests[1], bed) < distance(chests[2], bed), name .. ": its own chest is nearest")
	end
	assert(not furnish(schematic), name .. ": never twice")
end
-- Other buildings, and a changed layout, are left alone.
assert(not furnish(load("tavern")) and not furnish(load("library")))
local changed = load("small_house")
changed.data[3 * 9 * 9 + 2 * 9 + 5 + 1].name = "mcl_core:wood"
assert(not furnish(changed))

-- The generator's loot stays in a chest beside a bed (ticket 50): nothing wraps its fill.
assert(house.empty_house_chest == nil)

print("house_schematic.lua: ok")

-- Run with: lua tests/builder_crafts.lua
-- What a Builder crafts for its project (ticket 49), and what it wants for the rest.
minetest = {get_modpath = function() return "." end}

local crafts = dofile("builder_crafts.lua")

local OAK, BIRCH = "mcl_core:wood", "mcl_core:birchwood"
local STICK, GLASS, INGOT = "mcl_core:stick", "mcl_core:glass", "mcl_core:iron_ingot"
local PRICED = {
	[OAK] = 4, [BIRCH] = 4, [STICK] = 2, ["mcl_core:cobble"] = 2.5, ["mcl_core:stone"] = 3, [GLASS] = 9,
	["mcl_dye:red"] = 5, ["mcl_dye:white"] = 5, ["mcl_core:coal_lump"] = 5, [INGOT] = 50,
	["mcl_core:iron_nugget"] = 5, ["mcl_wool:white"] = 20,
}
local function price(item) return PRICED[item] end

-- Its pouch and chests as one store.
local function store(held)
	local io = {held = held}
	function io.count(item) return held[item] or 0 end
	function io.take(item, n)
		assert((held[item] or 0) >= n, "took more " .. item .. " than it held")
		held[item] = held[item] - n
	end
	function io.add(item, n) held[item] = (held[item] or 0) + n end
	return io
end
local function row(item, need, fields)
	local r = {item = item, need = need, in_chests = 0, carried = 0, missing = need}
	for k, v in pairs(fields or {}) do r[k] = v end
	return r
end

-- Slabs from planks, at once: three planks make six.
do
	local io = store({[OAK] = 3})
	local slabs = row("mcl_stairs:slab_wood", 6, {swaps = true})
	local result = crafts.run(io, {slabs}, price)
	assert(io.held["mcl_stairs:slab_wood"] == 6 and io.held[OAK] == 0)
	assert(slabs.missing == 0 and slabs.carried == 6 and result.made["mcl_stairs:slab_wood"] == 6)
	assert(next(result.wants) == nil and result.planks == 0)
end

-- The building's own planks come first: with five held and four needed as planks, one is
-- free, too few for a batch of slabs, so it wants two more planks, of any wood.
do
	local io = store({[OAK] = 5})
	local planks, slabs = row(OAK, 4, {swaps = true, carried = 4, missing = 0}), row("mcl_stairs:slab_wood", 6, {swaps = true})
	local result = crafts.run(io, {planks, slabs}, price)
	assert(io.held[OAK] == 5 and slabs.missing == 6, "nothing crafted")
	assert(result.planks == 2 and result.handled["mcl_stairs:slab_wood"] and next(result.wants) == nil)
end

-- A stock building's oak stairs may be birch: it makes them from the birch planks it has.
do
	local io = store({[BIRCH] = 6})
	local stairs = row("mcl_stairs:stair_wood", 4, {swaps = true})
	crafts.run(io, {stairs}, price)
	assert(io.held["mcl_stairs:stair_birchwood"] == 4 and stairs.missing == 0)
	-- A player's order wants its very stairs: oak planks, bought as such.
	io = store({[BIRCH] = 6})
	stairs = row("mcl_stairs:stair_wood", 4)
	local result = crafts.run(io, {stairs}, price)
	assert(stairs.missing == 4 and io.held[BIRCH] == 6)
	assert(result.wants[OAK] == 6 and result.planks == 0)
end

-- A fence takes sticks, which it makes from planks on the way: six planks, four and two.
do
	local io = store({[OAK] = 6})
	local fences = row("mcl_fences:fence", 3, {swaps = true})
	local result = crafts.run(io, {fences}, price)
	assert(io.held["mcl_fences:fence"] == 3 and io.held[OAK] == 0 and io.held[STICK] == 2, "two sticks over")
	assert(result.made[STICK] == 4)
end

-- Only whole batches it can finish: seven planks make one batch of doors (six), not two.
do
	local io = store({[OAK] = 7})
	local doors = row("mcl_doors:wooden_door", 5, {swaps = true})
	local result = crafts.run(io, {doors}, price)
	assert(io.held["mcl_doors:wooden_door"] == 3 and io.held[OAK] == 1 and doors.missing == 2)
	assert(result.planks == 5, "the second batch's six, less the one plank left")
end

-- Stone bricks from stone, and their slabs from those: it wants the stone.
do
	local io = store({})
	local result = crafts.run(io, {row("mcl_stairs:slab_stonebrick", 6)}, price)
	assert(result.wants["mcl_core:stone"] == 4, "three bricks for six slabs, a batch of four from four stone")
end

-- A hopper takes a chest, which takes planks.
do
	local io = store({[INGOT] = 5, [OAK] = 8})
	crafts.run(io, {row("mcl_hoppers:hopper", 1)}, price)
	assert(io.held["mcl_hoppers:hopper"] == 1 and io.held[INGOT] == 0 and io.held[OAK] == 0)
end

-- A magenta pane may be any colour in a stock building: it plans one it has dye for.
do
	local io = store({})
	local panes = row("xpanes:pane_magenta_flat", 10, {swaps = true})
	local result = crafts.run(io, {panes}, price)
	assert(result.handled["xpanes:pane_magenta_flat"])
	assert(result.wants[GLASS] == 8 and (result.wants["mcl_dye:white"] or result.wants["mcl_dye:red"]) == 1)
end

-- Carpet of any colour from wool of any colour.
do
	local io = store({["mcl_wool:grey"] = 2})
	local carpet = row("mcl_wool:silver_carpet", 5, {swaps = true})
	local result = crafts.run(io, {carpet}, price)
	assert(io.held["mcl_wool:grey_carpet"] == 3 and carpet.missing == 2 and result.wool == 2)
end

-- Two rows never count the same free planks: twelve planks, slabs and stairs.
do
	local io = store({})
	local result = crafts.run(io, {row("mcl_stairs:slab_wood", 6, {swaps = true}), row("mcl_stairs:stair_wood", 4, {swaps = true})}, price)
	assert(result.planks == 9, result.planks)
end

-- Nothing it cannot make or buy: plates take nether quartz.
do
	local result = crafts.run(store({}), {row("mcl_itemframes:plate", 5)}, price)
	assert(not result.handled["mcl_itemframes:plate"] and next(result.wants) == nil)
end

-- Every item a building it may put up needs is crafted, bought, sold by the Builder, or one
-- of the few a player must bring (the review in ticket 49).
do
	local stock_world = dofile("tests/support/stock_world.lua")
	stock_world.install(stock_world.new())
	local materials = dofile("builder_materials.lua")
	local goods = dofile("goods.lua")
	local BOUGHT = {
		["mcl_core:cobble"] = true, ["mcl_core:glass"] = true, ["mcl_core:stone"] = true,
		["mcl_core:tree"] = true, ["mcl_core:wood"] = true, ["mcl_core:dirt"] = true,
		["mcl_farming:wheat_seeds"] = true, ["mcl_books:bookshelf"] = true, ["mcl_itemframes:frame"] = true,
	}
	-- Smelted (the Builder smelts nothing), or nether quartz.
	local PLAYER = {
		["mcl_core:stone_smooth"] = true, ["mcl_stairs:slab_stone"] = true, ["mcl_core:brick_block"] = true,
		["mcl_stairs:stair_brick_block"] = true, ["mcl_colorblocks:hardened_clay"] = true,
		["mcl_itemframes:plate"] = true, ["mcl_core:stripped_oak_bark"] = true,
	}
	local families = dofile("builder_families.lua")
	for _, name in ipairs({"church", "small_house", "medium_house", "large_house", "lamp", "well", "belltower",
		"village_blacksmith", "village_butcher", "village_library", "village_tavern", "village_greenhouse",
		"village_duplex", "village_fisherman_hut", "village_woodcutter_shed", "village_tower_house", "village_quarry"}) do
		local fixture = dofile("tests/fixtures/buildings/" .. name .. ".lua")
		for i = 1, #fixture.ids do
			local cost = materials.cost(fixture.names[fixture.ids[i] + 1])
			for item in pairs(cost or {}) do
				local made = crafts.craftable(item)
				for _, other in ipairs(families.members(item)) do made = made or crafts.craftable(other) end
				assert(made or BOUGHT[item] or materials.SALES[item] or PLAYER[item] or goods.CATEGORIES.flower[item],
					name .. " needs " .. item .. ", which nothing provides")
			end
		end
	end
end

print("builder_crafts: ok")

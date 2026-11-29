-- What a Builder crafts for its project (ticket 49). Waiting in requires_materials, short of
-- slabs, doors, beds and the like that nobody in the village sells, it makes them from what
-- its pouch and chests hold past the building's own needs, at once, by the game's recipes
-- (one mod-side exception, the red bed: builder_market.lua). What it still lacks it wants
-- as the ingredients, the leaves of its recipes: planks as logs of any species, wool of any
-- colour, and the rest as items with a price. Nothing is smelted: smooth stone, terracotta
-- and bricks stay things to buy or bring. Bookshelves and item frames are other jobs' work
-- and are bought, not made.
--
-- A row another of its family may stand in for (a stock building, builder_families.lua) can
-- be made as any member: oak stairs as birch from birch planks, a magenta pane as a red one,
-- since red dye is what the village has. The row's own item is tried first.
--
-- Pure over an `io` (count, take, add) and a price function, so tests drive it directly.
local core = minetest
local goods = dofile(core.get_modpath("living_villages") .. "/goods.lua")
local families = dofile(core.get_modpath("living_villages") .. "/builder_families.lua")

local M = {}

local STICK, PLANKS_ANY, WOOL_ANY, LOGS_ANY = "mcl_core:stick", "planks", "wool", "log"
local COBBLE, STONE, STONEBRICK, GLASS = "mcl_core:cobble", "mcl_core:stone", "mcl_core:stonebrick", "mcl_core:glass"
local INGOT, NUGGET = "mcl_core:iron_ingot", "mcl_core:iron_nugget"
local FUEL = {"mcl_core:coal_lump", "mcl_core:charcoal_lump"}
M.RED_BED, M.RED_DYE = "mcl_beds:bed_red_bottom", "mcl_dye:red"
-- How deep a recipe may reach for ingredients it makes itself: a lantern's torch's stick.
local MAX_DEPTH = 4

local function sorted(set)
	local list = {}
	for item in pairs(set) do list[#list + 1] = item end
	table.sort(list)
	return list
end
local CATEGORY_ITEMS = {
	[PLANKS_ANY] = sorted(goods.CATEGORIES.planks),
	[WOOL_ANY] = sorted(goods.CATEGORIES.wool),
	[LOGS_ANY] = sorted(goods.CATEGORIES.log),
}

-- item -> list of recipes; a recipe is {count, from = {spec...}}, a spec {items, n, any}:
-- `n` of any of `items`, which are a category's members when `any` names it.
local recipes = {}
local function add(item, count, ...)
	local from = {}
	for _, part in ipairs({...}) do
		local what, n = part[1], part[2]
		if CATEGORY_ITEMS[what] then
			from[#from + 1] = {items = CATEGORY_ITEMS[what], n = n, any = what}
		else
			from[#from + 1] = {items = type(what) == "table" and what or {what}, n = n}
		end
	end
	recipes[item] = recipes[item] or {}
	table.insert(recipes[item], {count = count, from = from})
end

-- Wood, per species: its own planks.
for _, wood in ipairs(families.WOODS) do
	local planks = wood.planks
	if wood.slab then add(wood.slab, 6, {planks, 3}) end
	if wood.stair then add(wood.stair, 4, {planks, 6}) end
	if wood.door then add(wood.door, 3, {planks, 6}) end
	if wood.trapdoor then add(wood.trapdoor, 2, {planks, 6}) end
	if wood.fence then add(wood.fence, 3, {planks, 4}, {STICK, 2}) end
	if wood.gate then add(wood.gate, 1, {planks, 2}, {STICK, 4}) end
	if wood.plate then add(wood.plate, 1, {planks, 2}) end
	if wood.button then add(wood.button, 1, {planks, 1}) end
end
for _, wood in ipairs(families.DECOR_WOODS) do
	add("mcl_decor:chair_" .. wood.name, 2, {wood.planks, 3}, {STICK, 4})
	add("mcl_decor:table_" .. wood.name, 2, {wood.planks, 3}, {STICK, 4})
end
-- Any planks.
add(STICK, 4, {PLANKS_ANY, 2})
add("mcl_chests:chest", 1, {PLANKS_ANY, 8})
add("mcl_crafting_table:crafting_table", 1, {PLANKS_ANY, 4})
-- The red bed, mod-side: VoxeLibre's takes wool of its own colour (builder_market.lua, 19i).
add(M.RED_BED, 1, {WOOL_ANY, 3}, {PLANKS_ANY, 3}, {M.RED_DYE, 1})
-- Cobble.
add("mcl_stairs:slab_cobble", 6, {COBBLE, 3})
add("mcl_stairs:stair_cobble", 4, {COBBLE, 6})
add("mcl_walls:cobble", 6, {COBBLE, 6})
add("mcl_furnaces:furnace", 1, {COBBLE, 8})
add("mesecons_walllever:wall_lever_off", 1, {COBBLE, 1}, {STICK, 1})
-- Stone, which masons smelt from cobble, and its bricks.
add(STONEBRICK, 4, {STONE, 4})
add("mcl_stairs:slab_stonebrick", 6, {STONEBRICK, 3})
add("mcl_stairs:stair_stonebrick", 4, {STONEBRICK, 6})
add("mcl_walls:stonebrick", 6, {STONEBRICK, 6})
add("mcl_core:stonebrickcarved", 1, {"mcl_stairs:slab_stonebrick", 2})
add("mesecons_button:button_stone_off", 1, {STONE, 1})
add("mesecons_pressureplates:pressure_plate_stone_off", 1, {STONE, 2})
-- Glass: clear panes, and stained glass in the colours the village has dye for.
add("xpanes:pane_natural_flat", 16, {GLASS, 6})
for _, colour in ipairs({"red", "white"}) do
	add("mcl_core:glass_" .. colour, 8, {GLASS, 8}, {"mcl_dye:" .. colour, 1})
	add("xpanes:pane_" .. colour .. "_flat", 16, {"mcl_core:glass_" .. colour, 6})
end
-- Wool: carpet of its own colour, a white banner.
for _, colour in ipairs(families.COLOURS) do
	add("mcl_wool:" .. colour .. "_carpet", 3, {"mcl_wool:" .. colour, 2})
end
add("mcl_banners:banner_item_white", 1, {"mcl_wool:white", 6}, {STICK, 1})
-- Fire and light.
add("mcl_torches:torch", 4, {STICK, 1}, {FUEL, 1})
add("mcl_campfires:campfire_lit", 1, {STICK, 3}, {FUEL, 1}, {LOGS_ANY, 3})
add("mcl_lanterns:lantern_floor", 1, {NUGGET, 8}, {"mcl_torches:torch", 1})
add("mcl_lanterns:chain", 2, {NUGGET, 2}, {INGOT, 1})
-- Farm.
add("mcl_farming:hay_block", 1, {"mcl_farming:wheat_item", 9})
-- Flower pots as labourers make them (recipes.lua's labour).
add("mcl_flowerpots:flower_pot", 1, {{COBBLE, STONE}, 3})
add("mcl_flowerpots:flower_pot", 1, {PLANKS_ANY, 3})
-- Iron from the alchemist's ingots.
add("mcl_doors:iron_door", 3, {INGOT, 6})
add("mcl_doors:iron_trapdoor", 1, {INGOT, 4})
add("xpanes:bar_flat", 16, {INGOT, 6})
add("mcl_hoppers:hopper", 1, {INGOT, 5}, {"mcl_chests:chest", 1})
add("mcl_core:ironblock", 1, {INGOT, 9})
add("mcl_anvils:anvil", 1, {"mcl_core:ironblock", 3}, {INGOT, 4})

M.RECIPES = recipes

function M.craftable(item)
	return recipes[item] ~= nil
end

-- The items a row may be made as, its own first: its family's members that have a recipe
-- where any member will do.
local function candidates(row)
	local list = {}
	for _, item in ipairs(row.swaps and families.members(row.item) or {row.item}) do
		if recipes[item] then list[#list + 1] = item end
	end
	return list
end
M.candidates = candidates

-- A pool of materials: what is free to craft with. `free(item)` is what it holds past what the
-- building needs as it is; `take` and `add` move goods. A simulation is a pool over another,
-- keeping its own changes.
local function simulation(base)
	local delta = {}
	local pool = {}
	function pool.free(item) return base.free(item) + (delta[item] or 0) end
	function pool.take(item, n) delta[item] = (delta[item] or 0) - n end
	function pool.add(item, n) delta[item] = (delta[item] or 0) + n end
	return pool
end

-- Takes up to n of a spec's items from the pool; returns how many.
local function take_free(pool, items, n)
	local taken = 0
	for _, item in ipairs(items) do
		if taken >= n then break end
		local got = math.min(n - taken, math.max(pool.free(item), 0))
		if got > 0 then
			pool.take(item, got)
			taken = taken + got
		end
	end
	return taken
end

-- The recipe of an item to use: the first whose ingredients the pool holds, else the first.
local function choose(pool, item)
	local list = recipes[item]
	for _, recipe in ipairs(list) do
		local ok = true
		for _, spec in ipairs(recipe.from) do
			local have = 0
			for _, other in ipairs(spec.items) do have = have + math.max(pool.free(other), 0) end
			if have < spec.n then ok = false break end
		end
		if ok then return recipe end
	end
	return list[1]
end

-- Makes at least n of item in the pool, reaching into ingredients it can make itself;
-- what is missing goes in `leaves` as {spec, n}. Returns how many were made. `made`, when
-- given, hears each craft as item -> count.
local function make(pool, item, n, depth, leaves, made)
	local recipe = choose(pool, item)
	local batches = math.ceil(n / recipe.count)
	for _, spec in ipairs(recipe.from) do
		local want = batches * spec.n
		want = want - take_free(pool, spec.items, want)
		if want > 0 then
			local sub
			if depth < MAX_DEPTH then
				for _, other in ipairs(spec.items) do
					if recipes[other] then sub = other break end
				end
			end
			if sub then
				make(pool, sub, want, depth + 1, leaves, made)
				want = want - take_free(pool, {sub}, want)
			end
			if want > 0 then
				leaves[#leaves + 1] = {spec = spec, n = want}
				-- Counted as had, so the rest of the recipe is planned as if it were.
			end
		end
	end
	local count = batches * recipe.count
	pool.add(item, count)
	if made then made[item] = (made[item] or 0) + count end
	return count
end

-- How a missing ingredient can be had: "planks" or "wool" of any kind, "log" of any
-- species, or an item with a price. Nil when there is no way.
local function source(spec, loose, price)
	local any = spec.any
	if not any and loose then
		local planks, wool = true, true
		for _, item in ipairs(spec.items) do
			if not goods.CATEGORIES.planks[item] then planks = false end
			if not goods.CATEGORIES.wool[item] then wool = false end
		end
		any = planks and PLANKS_ANY or wool and WOOL_ANY or nil
	end
	if any then return any end
	for _, item in ipairs(spec.items) do
		if price(item) then return "item", item end
	end
	return nil
end

-- Whether every leaf can be had.
local function obtainable(leaves, loose, price)
	for _, leaf in ipairs(leaves) do
		if not source(leaf.spec, loose, price) then return false end
	end
	return true
end

-- The pool of what is free past the building's needs: each row holds what covers it, its own
-- item first, then its family's where any will do (as builder_families.cover counts them).
local function real_pool(io, rows)
	local reserved = {}
	local seen = {}
	local function held(item)
		if seen[item] == nil then seen[item] = io.count(item) end
		return seen[item] - (reserved[item] or 0)
	end
	for _, row in ipairs(rows) do
		local need = row.need
		for _, item in ipairs(row.swaps and families.members(row.item) or {row.item}) do
			if need <= 0 then break end
			local got = math.min(need, math.max(held(item), 0))
			reserved[item] = (reserved[item] or 0) + got
			need = need - got
		end
	end
	local pool = {reserved = reserved}
	function pool.free(item) return io.count(item) - (reserved[item] or 0) end
	function pool.take(item, n) io.take(item, n) end
	function pool.add(item, n) io.add(item, n) end
	return pool
end

-- Crafts what the short rows can be made of, then plans the rest. `io`: count(item) held in
-- pouch and chests, take(item, n), add(item, n) to the pouch. `price(item)` or nil. Rows'
-- `missing` and `carried` are brought up to date with what it made. Returns
-- {made = item -> count, wants = item -> count, planks = n, wool = n, logs = n,
-- handled = row item -> true for rows it makes rather than buys}.
function M.run(io, rows, price, log)
	local pool = real_pool(io, rows)
	local result = {made = {}, wants = {}, planks = 0, wool = 0, logs = 0, handled = {}}
	for _, row in ipairs(rows) do
		local list = row.missing > 0 and candidates(row) or {}
		for _, item in ipairs(list) do
			if row.missing <= 0 then break end
			local recipe = recipes[item][1]
			-- The most batches the pool covers without anything missing.
			local batches = math.ceil(row.missing / recipe.count)
			while batches > 0 do
				local leaves = {}
				make(simulation(pool), item, batches * recipe.count, 0, leaves)
				if #leaves == 0 then break end
				batches = batches - 1
			end
			if batches > 0 then
				local made = {}
				local count = make(pool, item, math.min(row.missing, batches * recipe.count), 0, {}, made)
				local filled = math.min(row.missing, count)
				pool.reserved[item] = (pool.reserved[item] or 0) + filled
				row.carried, row.missing = (row.carried or 0) + filled, row.missing - filled
				for made_item, n in pairs(made) do
					result.made[made_item] = (result.made[made_item] or 0) + n
					if log then log(made_item, n) end
				end
			end
		end
	end
	-- The rest, wanted as ingredients: one simulation for all rows, so none counts the same
	-- free goods twice. A row none of whose members can be had is left to buy or bring.
	local plan = simulation(pool)
	for _, row in ipairs(rows) do
		if row.missing > 0 then
			local loose = row.swaps == true
			for _, item in ipairs(candidates(row)) do
				local trial = simulation(plan)
				local leaves = {}
				make(trial, item, row.missing, 0, leaves)
				if obtainable(leaves, loose, price) then
					-- What the row takes is not free for the next.
					plan.take(item, make(plan, item, row.missing, 0, {}))
					result.handled[row.item] = true
					for _, leaf in ipairs(leaves) do
						local kind, what = source(leaf.spec, loose, price)
						if kind == "item" and what then
							result.wants[what] = (result.wants[what] or 0) + leaf.n
						elseif kind == PLANKS_ANY then
							result.planks = result.planks + leaf.n
						elseif kind == WOOL_ANY then
							result.wool = result.wool + leaf.n
						elseif kind == LOGS_ANY then
							result.logs = result.logs + leaf.n
						end
					end
					break
				end
			end
		end
	end
	return result
end

return M

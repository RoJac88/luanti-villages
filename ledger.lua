-- What things are worth to one villager (docs/villager-economy-design.md, ticket 3). Pure:
-- it reads trade_tables.lua and what the caller passes, and touches no engine state.
--
-- Base prices, in emeralds, come from VoxeLibre's own trade tables. A villager buying N
-- of an item for E emeralds prices it at E/N; one selling N for E emeralds (and perhaps
-- a second ingredient, priced where known) at the same. An item both bought and sold
-- somewhere is priced at the geometric mean of the two, since vanilla buys cheap and
-- sells dear. Items in no table (logs, cobble, seeds) are priced in HAND_PRICES,
-- consistent with what crafting makes of them. Every price is then multiplied by SCALE
-- (ticket 11h): at vanilla's prices an emerald is 32 sticks, so a sale of a few cheap
-- goods came to a fraction of one and could not be paid. Every emerald amount in the
-- mod scales with it; a stick is worth 2.
--
-- A profession's inputs are what its trade table buys, less what it makes itself (a
-- farmer buys crops from players but grows them); its outputs are what it sells. That is
-- the dependency graph between professions.
--
-- A crafting profession (recipes.lua) also wants what its recipes take, CRAFT_BATCH
-- crafts' worth, and coal for those that smelt; what it makes counts among its outputs.
-- Some needs are for a purpose rather than an item (goods.lua, ticket 15): food by its
-- points, fuel by burn seconds (coal, charcoal, and logs, planks and sticks it does not
-- need as such), logs and planks of any species. Such a need and its spare are reckoned
-- on the category, and the need is listed under every member it could take, in that
-- member's count (`group` names the category), so any of them fills it.
--
-- assess() turns one villager's state into targets (what it wants to hold), needs,
-- surplus and a value for any item: base price times urgency, which rises from 1 toward
-- 3 as a need nears its whole target and falls toward 0.5 the further a holding runs
-- past its target and reserve.
local core = minetest
local tables = dofile(core.get_modpath("living_villages") .. "/trade_tables.lua")
local trade_names = dofile(core.get_modpath("living_villages") .. "/trade_names.lua")
-- Mineclonia's smiths find VoxeLibre's trade tables under their own names.
trade_names.alias(tables.professions)
local goods = dofile(core.get_modpath("living_villages") .. "/goods.lua")
local recipes = dofile(core.get_modpath("living_villages") .. "/recipes.lua")

local EMERALD = "mcl_core:emerald"
-- Emeralds now per emerald at vanilla's prices.
local SCALE = 64
-- A dinner at the tavern, in emeralds: what a villager pays, what a meal's worth of food
-- earns its producer, and the default for a player. Near a loaf's worth (SCALE / 6) and
-- a little more for the keeper's cooking; at a vanilla emerald (64) it took six loaves'
-- worth for one loaf, and money piled up in the pantry.
local DINNER = 18
-- Since ticket 21e the keeper prices dinner (dinner.lua): DINNER is only the seed of every
-- villager's reference price for this pseudo-item, which no inventory ever holds.
local DINNER_ITEM = "living_villages:dinner"
-- Food a villager wants by it, beyond the tavern's dinners: STOCK_DAYS of it once it has
-- more than STOCK_MONEY emeralds, five dinners; with less, it relies on the tavern and
-- wants food by it only when starving, a day's worth.
local STOCK_DAYS = 2
local STOCK_MONEY = 5 * DINNER
local STARVING_DAYS = 1
-- The most of one input a villager wants at once.
local INPUT_CAP = 32
-- Of a target, this share is never sold.
local RESERVE_SHARE = 0.25
local MAX_URGENCY, MIN_URGENCY = 3, 0.5
-- Crafts' worth of each recipe input it wants to hold, and lumps of fuel.
local CRAFT_BATCH = 4
local FUEL_BATCH = 4
-- The member a category's other members are valued against when wanted for it (E7).
local BURN_REFERENCE = {fuel = "mcl_core:coal_lump"}
local COAL = "mcl_core:coal_lump"
-- The money factor (ticket 21a, docs/villager-economy-design.md's Price discovery): what
-- an emerald is worth to a villager falls with how many it holds. Its marginal value is
-- lambda = (CUSHION / emeralds) ^ GAMMA, within 1 / LAMBDA_SPAN and LAMBDA_SPAN, and
-- every value is divided by it: at CUSHION (four dinners) a value is as it was, a
-- villager with one emerald values everything at an eighth, and one with 3000 pays some
-- six times a price for what it wants. Money then goes from the rich to whoever sells
-- what they want, and a broke seller's goods come cheap. ColonyFood, 2026-11-15: two
-- farmers and the mason held 3940 of some 4700 emeralds and bought almost nothing.
local CUSHION = 4 * DINNER
local GAMMA = 0.5
local LAMBDA_SPAN = 8

local HAND_PRICES = {
	-- A log is four planks, a plank two sticks (the fletcher buys 32 sticks for one).
	["mcl_core:tree"] = 0.25,
	["mcl_core:wood"] = 0.0625,
	["mcl_core:sapling"] = 0.05,
	-- A little under stone, which the mason buys at 20 for one.
	["mcl_core:cobble"] = 0.04,
	-- A fishing rod (ticket 19c): three sticks and two string.
	["mcl_fishing:fishing_rod"] = 0.22,
	-- Wooden tools (ticket 19d): their planks and sticks.
	["mcl_tools:pick_wood"] = 0.25,
	["mcl_farming:hoe_wood"] = 0.1875,
	-- Coal's price: the smiths take it in coal's place.
	["mcl_core:charcoal_lump"] = 1 / 15,
	-- Sugar cane makes paper one for one (the librarian buys 24 paper for one).
	["mcl_core:reeds"] = 1 / 24,
	["mcl_farming:wheat_seeds"] = 0.01,
	["mcl_farming:beetroot_seeds"] = 0.01,
	-- Prepared foods: what goes in, and a little for the cooking.
	["mcl_farming:potato_item_baked"] = 0.06,
	-- The butcher's cooked beef, at its cooked porkchop's price (ticket 11e).
	["mcl_mobitems:cooked_beef"] = 0.2,
	["mcl_mushrooms:mushroom_brown"] = 0.05,
	["mcl_mushrooms:mushroom_red"] = 0.05,
	-- A flower makes a dye (12 for one at the shepherd).
	["mcl_flowers:poppy"] = 1 / 12,
	["mcl_flowers:dandelion"] = 1 / 12,
	["mcl_flowers:tulip_red"] = 1 / 12,
	["mcl_flowers:allium"] = 1 / 12,
	["mcl_flowers:azure_bluet"] = 1 / 12,
	["mcl_flowers:blue_orchid"] = 1 / 12,
	["mcl_flowers:oxeye_daisy"] = 1 / 12,
	["mcl_flowers:tulip_orange"] = 1 / 12,
	["mcl_flowers:tulip_white"] = 1 / 12,
	["mcl_flowers:tulip_pink"] = 1 / 12,
	["mcl_flowers:cornflower"] = 1 / 12,
	["mcl_flowers:lily_of_the_valley"] = 1 / 12,
	-- Bone meal crafts into a white dye, so it is worth one (19h).
	["mcl_bone_meal:bone_meal"] = 1 / 12,
	-- A bone crafts into three bone meal; priced, a forager picks one up (labour.lua).
	["mcl_mobitems:bone"] = 1 / 4,
}
-- Every single-trunk species' logs and saplings at oak's prices (labour.lua grows them).
for _, species in ipairs({"acacia", "spruce", "birch", "jungle"}) do
	HAND_PRICES["mcl_core:" .. species .. "tree"] = HAND_PRICES["mcl_core:tree"]
	HAND_PRICES["mcl_core:" .. species .. "sapling"] = HAND_PRICES["mcl_core:sapling"]
end

-- The alchemist's goods (ticket 20), priced at what their inputs cost at base prices, in
-- order, each from the ones before it: a nugget is one stone (E12c: at four, an iron axe
-- cost about 550 against villagers' 240 on average, and none was ever bought in lv_pair
-- e12b; four cobble a nugget is no vanilla recipe either), an ingot nine nuggets, a
-- gold nugget two ingots' nuggets, a gold ingot nine gold nuggets, a flint four logs, glass
-- two stone and a pane one glass, the first three with half a lump of coal (ticket 28c). These replace the trade tables' prices, so a smith values
-- iron at what the alchemist can sell it for, and glass gets cheaper.
local STONE, LOG = "mcl_core:stone", "mcl_core:tree"
local IRON_NUGGET, IRON = "mcl_core:iron_nugget", "mcl_core:iron_ingot"
local GOLD_NUGGET, GOLD = "mcl_core:gold_nugget", "mcl_core:gold_ingot"
local FLINT, GLASS, PANE = "mcl_core:flint", "mcl_core:glass", "xpanes:pane_natural_flat"
local TORCH, STICK, CHARCOAL, PLANKS = "mcl_torches:torch", "mcl_core:stick", "mcl_core:charcoal_lump", "mcl_core:wood"
-- Its fuel, half a lump a craft (ticket 28c), is in the cost, so an ingot is still nine nuggets.
local ALCHEMY_FUEL = 0.5
local COST_PRICED = {
	{IRON_NUGGET, {{STONE, 1}, {COAL, ALCHEMY_FUEL}}},
	{IRON, {{IRON_NUGGET, 9}}},
	{GOLD_NUGGET, {{IRON_NUGGET, 18}}},
	{GOLD, {{GOLD_NUGGET, 9}}},
	{FLINT, {{LOG, 4}, {COAL, ALCHEMY_FUEL}}},
	{GLASS, {{STONE, 2}, {COAL, ALCHEMY_FUEL}}},
	{PANE, {{GLASS, 1}}},
	-- The labourers' goods (ticket 23a) that no trade table prices, at their inputs: 4
	-- torches from a stick and a lump of charcoal, a flower pot from 3 stone, a barrel from
	-- 7 planks, an armor stand from 6 sticks and a stone. The cost floor below puts a pot of
	-- planks at its planks, should they cost more.
	{TORCH, {{STICK, 0.25}, {CHARCOAL, 0.25}}},
	{"mcl_flowerpots:flower_pot", {{STONE, 3}}},
	{"mcl_barrels:barrel_closed", {{PLANKS, 7}}},
	{"mcl_armor_stand:armor_stand", {{STICK, 6}, {STONE, 1}}},
}
-- A good a profession's recipe makes from iron, gold or flint is priced at no less than its
-- inputs and fuel at these prices times COST_FLOOR, so the smiths, the armorer and the
-- fletcher still gain on each craft.
local FLOORED_INPUTS = {[IRON] = true, [IRON_NUGGET] = true, [GOLD] = true, [GOLD_NUGGET] = true, [FLINT] = true}
local COST_FLOOR = 1.25
local SMELTS_PER_LUMP = 8

-- What a profession makes for itself, so never needs to buy.
local MAKES = {
	farmer = {
		["mcl_farming:wheat_item"] = true, ["mcl_farming:potato_item"] = true, ["mcl_farming:carrot_item"] = true,
		["mcl_farming:beetroot_item"] = true, ["mcl_farming:pumpkin"] = true, ["mcl_farming:melon"] = true,
	},
	fisherman = {
		["mcl_fishing:fish_raw"] = true, ["mcl_fishing:salmon_raw"] = true,
		["mcl_fishing:clownfish_raw"] = true, ["mcl_fishing:pufferfish_raw"] = true,
	},
	shepherd = {},
	-- Its herd's (herd.lua, ticket 11e).
	leatherworker = {["mcl_mobitems:leather"] = true, ["mcl_mobitems:beef"] = true},
	-- Its chickens' (coop.lua, ticket 24).
	butcher = {["mcl_mobitems:feather"] = true, ["mcl_mobitems:chicken"] = true},
}
for name in pairs({white = 1, brown = 1, black = 1, grey = 1}) do MAKES.shepherd["mcl_wool:" .. name] = true end

-- Vanilla trade wants a profession does not buy from villagers (ticket 37b): the cleric's
-- rotten flesh, which only players sell it, at its window (trade_window.lua), and which it
-- holds as the source of its leather, never a target; its glass bottles, which it makes from
-- glass and keeps as its premium base (premium.lua).
local NOT_BOUGHT = {
	cleric = {["mcl_mobitems:rotten_flesh"] = true, ["mcl_potions:glass_bottle"] = true},
}

-- Roles this mod adds, which have no vanilla table of their own.
local ROLES = {
	keeper = {
		-- None fixed (ticket 39g): it buys dishes ready made, as many as the pantry is short
		-- of its target (goods.lua's dish category, `_villages_dish_short`), and a few of
		-- each it has heard of (keeper_supply.dish_wants). Its fixed 9 bread, 6 potatoes, 6
		-- cooked fish and 6 cooked beef were wanted again every shift, whatever the pantry
		-- held, and the potatoes were for its own baking.
		inputs = {},
		outputs = {
			-- What its tavern serves of the village's. Its menu's mushroom stew and pumpkin
			-- pie are not: it makes neither, so nothing here supplies them (ticket 40c).
			["mcl_farming:bread"] = true, ["mcl_farming:potato_item_baked"] = true, ["mcl_fishing:fish_cooked"] = true,
		},
	},
	-- The alchemist (ticket 20): its inputs change with what it holds (alchemist.targets,
	-- by way of possessions.assess), so none is fixed here.
	alchemist = {
		inputs = {},
		outputs = {
			[IRON_NUGGET] = true, [IRON] = true, [GOLD_NUGGET] = true, [GOLD] = true, [FLINT] = true,
			[GLASS] = true, [PANE] = true,
		},
	},
}

-- What a villager wants for its own sake comes from its savings (comforts.lua, ticket 19),
-- by way of `extra`.

local M = {
	EMERALD = EMERALD, SCALE = SCALE, DINNER = DINNER, DINNER_ITEM = DINNER_ITEM, CUSHION = CUSHION, GAMMA = GAMMA, LAMBDA_SPAN = LAMBDA_SPAN, STOCK_DAYS = STOCK_DAYS, STOCK_MONEY = STOCK_MONEY,
	STARVING_DAYS = STARVING_DAYS, MAX_URGENCY = MAX_URGENCY, MIN_URGENCY = MIN_URGENCY,
	COAL = COAL, COST_FLOOR = COST_FLOOR, version = tables.version,
}

local function mean(spec) return (spec.min + spec.max) / 2 end

-- Base prices.

local prices
local function derive()
	local bought, sold = {}, {}
	local function note(list, item, price)
		list[item] = list[item] or {}
		table.insert(list[item], price)
	end
	local compound = {}
	for _, profession in pairs(tables.professions) do
		for _, trade in ipairs(profession.trades) do
			local wanted, offered = trade.wanted, trade.offered[1]
			if offered.item == EMERALD and #wanted == 1 then
				note(bought, wanted[1].item, mean(offered) / mean(wanted[1]))
			elseif wanted[1].item == EMERALD and offered.item ~= EMERALD then
				if #wanted == 1 then
					note(sold, offered.item, mean(wanted[1]) / mean(offered))
				else
					table.insert(compound, trade)
				end
			end
		end
	end
	local function average(list)
		local total = 0
		for _, p in ipairs(list) do total = total + p end
		return total / #list
	end
	local function combine(item)
		local b, s = bought[item], sold[item]
		if b and s then return math.sqrt(average(b) * average(s)) end
		return (b and average(b)) or (s and average(s))
	end
	local result = {}
	for item, price in pairs(HAND_PRICES) do result[item] = price end
	for item in pairs(bought) do result[item] = combine(item) end
	for item in pairs(sold) do result[item] = combine(item) end
	-- Emeralds and a second ingredient: the second at its own price, where known.
	for _, trade in ipairs(compound) do
		local extra = trade.wanted[2]
		local extra_price = result[extra.item]
		if extra_price then
			note(sold, trade.offered[1].item,
				(mean(trade.wanted[1]) + mean(extra) * extra_price) / mean(trade.offered[1]))
			result[trade.offered[1].item] = combine(trade.offered[1].item)
		end
	end
	-- Every species' logs and planks, at oak's where nothing else prices them (ticket 15:
	-- a need for logs takes any species).
	for log, planks in pairs(goods.SPECIES) do
		result[log] = result[log] or result["mcl_core:tree"]
		result[planks] = result[planks] or result["mcl_core:wood"]
	end
	for item, price in pairs(result) do result[item] = price * SCALE end
	result[EMERALD] = 1
	for _, entry in ipairs(COST_PRICED) do
		local cost = 0
		for _, input in ipairs(entry[2]) do cost = cost + result[input[1]] * input[2] end
		result[entry[1]] = cost
	end
	-- The cost floor, in a fixed order so a test sees the same prices every run: a priced
	-- recipe output is seeded at no less than its inputs and fuel (ticket 21d: a craft
	-- that loses at its seed prices is never made, so never traded, and its price never
	-- learns; vanilla's prices put bricks under their clay and white wool under grey wool
	-- and dye), and one made from iron, gold or flint at COST_FLOOR times that. Two passes,
	-- so a floor reaches what is made from a floored good.
	local all = {}
	for profession, list in pairs(recipes) do
		for _, recipe in ipairs(list) do all[#all + 1] = {profession = profession, recipe = recipe} end
	end
	table.sort(all, function(a, b)
		if a.recipe.makes ~= b.recipe.makes then return a.recipe.makes < b.recipe.makes end
		return a.profession < b.profession
	end)
	for _ = 1, 2 do
		for _, entry in ipairs(all) do
			local recipe = entry.recipe
			local uses = false
			for _, input in ipairs(recipe.from) do uses = uses or FLOORED_INPUTS[input[1]] == true end
			-- One made from iron, gold or flint that nothing else prices is priced by its
			-- floor alone (ticket 29: the tool smith's iron pick, the armorer's cauldron).
			if result[recipe.makes] or uses then
				local cost = (recipe.fuel or 0) / SMELTS_PER_LUMP * (result[COAL] or 0)
				for _, input in ipairs(recipe.from) do cost = cost + (result[input[1]] or 0) * input[2] end
				local floor = (uses and COST_FLOOR or 1) * cost / recipe.count
				if floor > (result[recipe.makes] or 0) then result[recipe.makes] = floor end
			end
		end
	end
	return result
end

-- An item's base price in emeralds, or nil if nothing prices it.
function M.price(item)
	if item == DINNER_ITEM then return DINNER end
	prices = prices or derive()
	return prices[item]
end

-- The dependency graph.

-- Goods the village supplies (ticket 39e). What labourers gather (labour.lua's ACTIVITIES;
-- tests/labour.lua checks the two agree): ledger.lua cannot read labour.lua, which reads it.
local GATHERED = {
	"mcl_core:cobble", "mcl_core:reeds", "mcl_core:apple", "mcl_farming:sweet_berry",
	"mcl_flowers:poppy", "mcl_flowers:dandelion", "mcl_flowers:lily_of_the_valley",
	"mcl_core:tree", "mcl_core:birchtree", "mcl_core:sprucetree", "mcl_core:jungletree", "mcl_core:acaciatree",
	"mcl_core:sapling", "mcl_core:birchsapling", "mcl_core:sprucesapling", "mcl_core:junglesapling",
	"mcl_core:acaciasapling",
	-- A forager picks up a skeleton's bones (goods.lua); the butcher's coop lays eggs.
	"mcl_mobitems:bone", "mcl_throwing:egg",
}
local supplied

-- Whether something in the village makes `item` (ticket 39e): a profession that makes it
-- for itself (MAKES), a recipe's output whose inputs are supplied (a labourer's too, ticket 40c), a role's output (the keeper's
-- dishes, the alchemist's iron), a conversion's product (wool to string, a poppy to red
-- dye) or what labourers gather.
function M.supplied(item)
	if not supplied then
		supplied = {}
		for _, item_of in ipairs(GATHERED) do supplied[item_of] = true end
		for _, set in pairs(MAKES) do
			for made in pairs(set) do supplied[made] = true end
		end
		for _, role in pairs(ROLES) do
			for made in pairs(role.outputs) do supplied[made] = true end
		end
		for _, list in pairs(goods.CONVERSIONS) do
			for _, conversion in ipairs(list) do supplied[conversion.to] = true end
		end
		for _, conversion in ipairs(goods.ANYONE) do supplied[conversion.to] = true end
		-- A recipe's output only once what it takes is supplied (ticket 40c), so recipes
		-- built on recipes (logs to planks to sticks) are found over passes. An input
		-- nothing prices is gathered (sand, gravel), and a category's is any member. The
		-- butcher's cooked porkchop counted, though nothing here raises pigs, and the
		-- keeper wanted 36 of it (ColonyFood, 2026-11-21).
		local function have(item)
			return supplied[item] or not M.price(item) or goods.target_category(item) ~= nil
		end
		local found = true
		while found do
			found = false
			for _, list in pairs(recipes) do
				for _, recipe in ipairs(list) do
					if not supplied[recipe.makes] then
						local all = true
						for _, input in ipairs(recipe.from) do all = all and have(input[1]) == true end
						if all then supplied[recipe.makes], found = true, true end
					end
				end
			end
		end
	end
	return supplied[item] == true
end

-- Food, or what a recipe cooks into food (the leatherworker's raw beef, the fishermen's
-- fish, the farmers' wheat): ticket 40a prices a producer's own by supply (asks.lua).
local food_goods
function M.food_good(item)
	if goods.category_of(item) == "food" then return true end
	if not food_goods then
		food_goods = {}
		for _, list in pairs(recipes) do
			for _, recipe in ipairs(list) do
				if goods.category_of(recipe.makes) == "food" then
					for _, input in ipairs(recipe.from) do food_goods[input[1]] = true end
				end
			end
		end
	end
	return food_goods[item] == true
end

-- What a profession buys to work, as item to the batch it wants, up to max_tier.
-- A vanilla trade's want counts only for a good the village supplies (M.supplied) or one
-- in `available` (a set: goods a villager heard offered lately, or a player carries; ticket
-- 39e). The butcher's mutton, rabbit and porkchop, which nothing here makes, topped its
-- needs at 76 to 92 while it held 4 of the fish and beef the village had (ColonyFood,
-- 2026-11-21). A recipe's inputs always count: they are the mod's own.
function M.inputs(profession, max_tier, available)
	local role = ROLES[profession]
	if role then return role.inputs end
	local found = {}
	local entry = tables.professions[profession]
	if not entry then return found end
	local makes = MAKES[profession] or {}
	local not_bought = NOT_BOUGHT[profession] or {}
	-- A vanilla trade's want for iron, gold or flint counts only where its own recipes take
	-- it: at the alchemist's prices (ticket 20) a cleric's three gold ingots or a tool smith's
	-- thirty flint would hold hundreds of emeralds in goods it never uses.
	local uses = {}
	for _, recipe in ipairs(recipes[profession] or {}) do
		for _, input in ipairs(recipe.from) do uses[input[1]] = true end
	end
	-- A category's want (fuel, logs) is filled by any member, so it stands.
	local function exists(item)
		return M.supplied(item) or (available and available[item]) or goods.target_category(item) ~= nil
	end
	for _, trade in ipairs(entry.trades) do
		local offered = trade.offered[1]
		if trade.tier <= (max_tier or 5) and offered.item == EMERALD and #trade.wanted == 1 then
			local item = trade.wanted[1].item
			if exists(item) and not makes[item] and not not_bought[item] and (not FLOORED_INPUTS[item] or uses[item]) then found[item] = math.min(math.max(found[item] or 0, trade.wanted[1].min), INPUT_CAP) end
		end
	end
	for _, recipe in ipairs(recipes[profession] or {}) do
		for _, input in ipairs(recipe.from) do
			-- One it makes itself (MAKES) only for a craft, not a batch: it never buys it, and
			-- a batch would hold back what it sells, a leatherworker's leather from the
			-- librarian's books (ticket 24).
			-- None for a priced input nothing here supplies (the butcher's porkchop): it would
			-- be a need never met. One nothing prices (gravel, sand) the crafter gathers.
			local item = input[1]
			if makes[item] or exists(item) or not M.price(item) then
				local batch = makes[item] and 1 or CRAFT_BATCH
				found[item] = math.max(found[item] or 0, math.min(input[2] * batch, INPUT_CAP))
			end
		end
		if recipe.fuel then found[COAL] = math.max(found[COAL] or 0, FUEL_BATCH) end
	end
	return found
end

-- What a profession makes or sells, as a set, up to max_tier.
function M.outputs(profession, max_tier)
	local role = ROLES[profession]
	if role then return role.outputs end
	local found = {}
	for item in pairs(MAKES[profession] or {}) do found[item] = true end
	for _, recipe in ipairs(recipes[profession] or {}) do found[recipe.makes] = true end
	local entry = tables.professions[profession]
	for _, trade in ipairs(entry and entry.trades or {}) do
		local offered = trade.offered[1]
		if trade.tier <= (max_tier or 5) and offered.item ~= EMERALD then found[offered.item] = true end
	end
	return found
end

-- The professions whose outputs include the item, sorted.
function M.producers(item)
	local found = {}
	local names = {}
	for name in pairs(tables.professions) do names[#names + 1] = name end
	for name in pairs(ROLES) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do
		if M.outputs(name)[item] then found[#found + 1] = name end
	end
	return found
end

-- One villager.

-- From 1 with no need toward MAX_URGENCY as the need nears the whole target; below 1
-- toward MIN_URGENCY as the holding runs past the target and its reserve.
function M.urgency(held, target)
	if target > 0 and held < target then
		return 1 + (MAX_URGENCY - 1) * (target - held) / target
	end
	local keep = target + math.ceil(target * RESERVE_SHARE)
	if held <= keep then return 1 end
	return MIN_URGENCY + (1 - MIN_URGENCY) * keep / held
end

-- The marginal value of an emerald to one holding `emeralds` (the money factor, above);
-- 1 when not known.
function M.lambda(emeralds)
	if not emeralds then return 1 end
	local lambda = (CUSHION / math.max(emeralds, 1)) ^ GAMMA
	return math.min(math.max(lambda, 1 / LAMBDA_SPAN), LAMBDA_SPAN)
end

-- input: {id, profession, max_tier, held = {item = count}, food_points, hunger_per_day,
-- foods = {item = points} (food.POINTS), extra = {item = count} (a Builder's missing
-- materials, goods that wear out), extra_categories = {category = amount} (a Builder's
-- logs, in logs), worth = {item = emeralds} (the most an item is worth
-- to it whatever its need: what a good that wears out brings over its life, wants.lua),
-- least = {item = emeralds} (the least it will take for an item: a peddler's stock is
-- worth what it paid, labour.lua, ticket 12), prices = {key = factor} (its reference
-- prices as factors on the base price, a category's members under "group:<category>",
-- prices.lua, ticket 21b), unpaid = {item = true} (recipe inputs it wants none of, only
-- recipes that do not pay taking them, M.unpaid, ticket 21d), money = emeralds (what it has to
-- spend, for the money factor, M.lambda; none, as for the keeper, leaves values as
-- they are), dinner = emeralds (its reference price for a dinner, dinner.lua, ticket
-- 21e: STOCK_MONEY and the cushion are counted in dinners at it; DINNER unset), variety =
-- function(item) (a food's factor for what it ate lately, variety.lua, ticket 34; 1 unset)}. `worth` and `least` are in emeralds and bound the value after the money
-- factor.
-- Returns {targets, needs, surplus, value = function(item), urgency = function(item)}:
-- urgency is the need's own (M.urgency), before `worth` caps the value, so a good that
-- wears out, wanted whole, is still as urgent as any other need (trade_trips.lua).
function M.assess(input)
	local targets, wanted = {}, {}
	local function want(item, count)
		if count > (targets[item] or 0) then targets[item] = count end
	end
	-- A category's amount, in its units: alternatives, so the largest ask stands.
	local function want_category(category, amount)
		if amount > (wanted[category] or 0) then wanted[category] = amount end
	end
	-- Food by it, from any food: STOCK_DAYS with money to spare, a day's when starving.
	local food_days = 0
	local dinners = (input.dinner or DINNER) / DINNER
	if ((input.held or {})[EMERALD] or 0) > STOCK_MONEY * dinners then
		food_days = STOCK_DAYS
	elseif input.food_points and input.food_points <= 0 then
		food_days = STARVING_DAYS
	end
	local food_need = (input.hunger_per_day or 0) * food_days
	if food_need > 0 then want_category("food", food_need) end
	for item, batch in pairs(M.inputs(input.profession, input.max_tier, input.available)) do
		-- None for recipes that do not pay (ticket 21d, M.unpaid).
		if not (input.unpaid or {})[item] then
			local category = goods.target_category(item)
			if category then want_category(category, batch * goods.units(category, item)) else want(item, batch) end
		end
	end
	for item, count in pairs(input.extra or {}) do targets[item] = (targets[item] or 0) + count end
	-- A category wanted beyond the job's (a Builder's logs for planks, builder_market.lua).
	for category, amount in pairs(input.extra_categories or {}) do want_category(category, amount) end

	local raw = input.held or {}
	-- The category an item counts toward: none when it is wanted for itself.
	local function category_of(item)
		if targets[item] then return nil end
		return goods.active(item, wanted)
	end
	local held_units = {}
	for item, count in pairs(raw) do
		local category = category_of(item)
		if category then held_units[category] = (held_units[category] or 0) + count * goods.units(category, item) end
	end

	local needs, surplus, group = {}, {}, {}
	for item, target in pairs(targets) do
		local short = target - (raw[item] or 0)
		if short > 0 then needs[item] = short end
	end
	local categories = {}
	for category, amount in pairs(wanted) do
		local have = held_units[category] or 0
		categories[category] = {target = amount, held = have, short = math.max(amount - have, 0)}
		if amount > have then
			for item, units in pairs(goods.CATEGORIES[category]) do
				-- A food nothing here supplies only while some is about (`available`, ticket
				-- 40c): a need for it would never be met. The keeper's 36 pumpkin pies, stews and
				-- porkchops were told before the dishes the butcher cooks. Food alone: fuel's coal
				-- and wool's colours come from outside what M.supplied knows.
				if M.price(item) and category_of(item) == category
					and (goods.category_of(item) ~= "food" or M.supplied(item)
						or (input.available and input.available[item])) then
					needs[item] = math.ceil((amount - have) / units)
					group[item] = category
				end
			end
		end
	end
	-- Spare: past the target and its reserve; for a category, the members held most of.
	local members = {}
	for item, count in pairs(raw) do
		if item ~= EMERALD then
			local category = category_of(item)
			if category then
				members[category] = members[category] or {}
				table.insert(members[category], item)
			else
				local target = targets[item] or 0
				local spare = count - target - math.ceil(target * RESERVE_SHARE)
				if spare > 0 then surplus[item] = spare end
			end
		end
	end
	for category, list in pairs(members) do
		local amount = wanted[category] or 0
		local spare_units = (held_units[category] or 0) - amount - math.ceil(amount * RESERVE_SHARE)
		table.sort(list, function(a, b)
			if raw[a] ~= raw[b] then return raw[a] > raw[b] end
			return a < b
		end)
		for _, item in ipairs(list) do
			local units = goods.units(category, item)
			local spare = math.min(raw[item], math.floor(spare_units / units))
			if spare > 0 then
				surplus[item] = spare
				spare_units = spare_units - spare * units
			end
		end
	end

	local function urgency(item)
		local category = category_of(item)
		if category then return M.urgency(held_units[category] or 0, wanted[category] or 0) end
		return M.urgency(raw[item] or 0, targets[item] or 0)
	end
	local lambda = M.lambda(input.money and input.money / dinners)
	-- Food first (ticket 22b): a starving villager values food with a money factor of at
	-- most 1, as one of average means would, so its last emeralds go on food. ColonyFood,
	-- 2026-11-15: at λ 6 and food at ×0.09, one holding 2 valued a loaf at 0.8 and turned
	-- down a dinner at 1 while 370 potatoes sat in the farm chest.
	local starving = input.food_points ~= nil and input.food_points <= 0
	local function divisor(item)
		if starving and lambda > 1 and goods.category_of(item) == "food" then return 1 end
		return lambda
	end
	-- Variety (ticket 34): a food it ate a lot of lately is worth less to it, before the caps.
	local function variety(item)
		return input.variety and goods.category_of(item) == "food" and input.variety(item) or 1
	end
	local value
	function value(item)
		local price = M.price(item)
		if not price then return nil end
		if item == EMERALD then return 1 end
		-- Wanted for a category it is priced apart from (a log or planks burned as fuel), it is
		-- worth its units of the category at the reference member's value (experiment E7): the
		-- butcher valued a log at its timber price, 137 to it, wanted 16, and paid 20 to 74
		-- each for 1.5 smelts while charcoal, 8 smelts, sold at 7 (lv_pair e5).
		local active = category_of(item)
		local reference = active and BURN_REFERENCE[active]
		if reference and item ~= reference and goods.category_of(item) ~= active then
			local per = value(reference)
			local units, reference_units = goods.units(active, item), goods.units(active, reference)
			if not per or not units or not reference_units then return nil end
			return per * units / reference_units
		end
		-- Its reference price's factor (prices.lua): a category's members share one.
		local beliefs = input.prices
		local category = beliefs and goods.category_of(item)
		local factor = beliefs and (category and beliefs["group:" .. category] or beliefs[item]) or 1
		local value = price * factor * urgency(item) / divisor(item) * variety(item)
		local most = input.worth and input.worth[item]
		if most then value = math.min(value, most) end
		local least = input.least and input.least[item]
		if least then value = math.max(value, least) end
		-- The most it is worth, last, after the money factor and `least` (ticket 30: an
		-- alchemist's input at what its goods pay).
		local ceiling = input.ceiling and input.ceiling[item]
		return ceiling and math.min(value, ceiling) or value
	end
	return {targets = targets, needs = needs, surplus = surplus, value = value, urgency = urgency,
		categories = categories, group = group, lambda = lambda, variety = variety,
		-- Its value with no money in it, for goods against goods (exchange.lua's barter):
		-- two broke villagers swap at what the goods are worth to them, not what an emerald is.
		real = function(item)
			local v = value(item)
			return v and v * divisor(item)
		end}
end

-- Production by margin (ticket 21d, docs/villager-economy-design.md's Price discovery).
-- `price_of(item)` is what one villager reckons an item trades for (prices.lua's reference
-- price times its ask factor, possessions.prices_of). An input that names a category (its
-- third field), or any log or planks, is reckoned at its cheapest member.
local function members_of(input)
	local named = input[3]
	if named then return goods.CATEGORIES[named] end
	local category = goods.target_category(input[1])
	if category == "log" or category == "planks" then return goods.CATEGORIES[category] end
	return nil
end
M.members_of = members_of

-- An input nothing prices (gravel, sand) is gathered, never bought: it counts as 0.
local function input_price(input, price_of)
	local members = members_of(input)
	if not members then return price_of(input[1]) or 0 end
	local best
	for item in pairs(members) do
		local price = price_of(item)
		if price and (not best or price < best) then best = price end
	end
	return best or 0
end

-- What one craft of the recipe earns over what its inputs and fuel would sell for: nil if
-- its output has no price.
function M.margin(recipe, price_of, fuel_price)
	local made = price_of(recipe.makes)
	if not made then return nil end
	local margin = made * recipe.count
	for _, input in ipairs(recipe.from) do
		margin = margin - input_price(input, price_of) * input[2]
	end
	if recipe.fuel then margin = margin - (fuel_price or price_of(COAL) or 0) * recipe.fuel / SMELTS_PER_LUMP end
	return margin
end

-- What each recipe input is worth to the crafter at most: what its best recipe's output
-- returns, less the other inputs and fuel, per one of it ({item = emeralds}, every member
-- of a category input). An armorer whose armour stops selling bids less for iron.
function M.imputed(list, price_of, max_tier)
	local caps = {}
	for _, recipe in ipairs(list or {}) do
		if (recipe.tier or 1) <= (max_tier or 5) then
			local margin = M.margin(recipe, price_of)
			if margin then
				for _, input in ipairs(recipe.from) do
					local own = input_price(input, price_of) or 0
					local worth = math.max((margin + own * input[2]) / input[2], 0)
					for item in pairs(members_of(input) or {[input[1]] = true}) do
						if not caps[item] or worth > caps[item] then caps[item] = worth end
					end
				end
			end
		end
	end
	return caps
end

-- The recipe inputs only recipes that do not pay take ({item = true}): a crafter wants
-- none of them (ticket 21d). A margin of 0 pays, so goods priced at their inputs' cost
-- (COST_PRICED, the alchemist's) are made until the market says otherwise.
function M.unpaid(list, price_of, max_tier)
	local paying, idle = {}, {}
	for _, recipe in ipairs(list or {}) do
		if (recipe.tier or 1) <= (max_tier or 5) then
			local margin = M.margin(recipe, price_of)
			local target = margin and margin >= 0 and paying or idle
			for _, input in ipairs(recipe.from) do target[input[1]] = true end
		end
	end
	for item in pairs(paying) do idle[item] = nil end
	return idle
end

-- The items with the largest need or surplus first, by value, for news and the inspector.
function M.top(list, value, n)
	local items = {}
	for item, count in pairs(list) do items[#items + 1] = {item = item, count = count, worth = count * (value(item) or 0)} end
	table.sort(items, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.item < b.item
	end)
	local out = {}
	for i = 1, math.min(n or #items, #items) do out[i] = items[i] end
	return out
end

return M

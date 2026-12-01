-- Run with: lua tests/production.lua
local now, day, time = 1000, 5, 9000 / 24000
local settings = {}
local logs = {}

vector = {
	new = function(a) return {x = a.x, y = a.y, z = a.z} end,
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
}

minetest = {
	get_modpath = function() return "." end,
	get_gametime = function() return now end,
	get_day_count = function() return day end,
	get_timeofday = function() return time end,
	get_item_group = function() return 0 end,
	registered_nodes = {},
	settings = {
		get = function(_, name) return settings[name] end,
		get_bool = function(_, name, default)
			if settings[name] == nil then return default end
			return settings[name]
		end,
	},
	log = function(_, message) logs[#logs + 1] = message end,
	pos_to_string = function(p) return "(" .. p.x .. "," .. p.y .. "," .. p.z .. ")" end,
	get_objects_inside_radius = function() return {} end,
}

local production = dofile("production.lua")
local possessions = dofile("possessions.lua")
local tables = dofile("trade_tables.lua")
local recipes = dofile("recipes.lua")

-- Every output is sold by its profession, goes into another of its own recipes, is what
-- its trade table buys (the cartographer's paper), or is what the keeper buys for the
-- tavern (the butcher's cooked beef, ticket 11e), or is food, or a good that wears out.
local ledger_inputs = dofile("ledger.lua").inputs
local keeper_buys = ledger_inputs("keeper", 1)
local foods = dofile("food.lua").POINTS
-- A good that wears out, of any tier (wants.lua): its users buy it.
local worn = {}
for _, good in ipairs(dofile("wants.lua").GOODS) do
	for _, tier in ipairs(good.tiers or {good}) do worn[tier.item] = true end
end
-- A premium good's input (premium.lua, ticket 37d): the weapon smith's iron sword.
local premium_inputs = {}
for profession in pairs(dofile("premium.lua").LINES) do
	for _, offer in ipairs(dofile("premium.lua").offers(profession)) do
		for _, input in ipairs(offer.inputs) do premium_inputs[input.item] = true end
	end
end
for profession, list in pairs(recipes) do
	-- The alchemist is a role and makes no vanilla craft (ticket 20): tests/alchemist_trade.lua.
	-- Nor are the labourers (ticket 23a), who have no profession: tested below.
	if profession == "alchemist" or profession == "labour" then list = {} end
	local entry = tables.professions[profession] or ((profession == "alchemist" or profession == "labour") and {trades = {}})
	assert(entry, profession .. " has a trade table")
	local sold, used = {}, {}
	local bought = {}
	for _, trade in ipairs(entry.trades) do
		sold[trade.offered[1].item] = true
		if #trade.wanted == 1 then bought[trade.wanted[1].item] = true end
	end
	for _, recipe in ipairs(list) do
		for _, input in ipairs(recipe.from) do used[input[1]] = true end
	end
	for _, recipe in ipairs(list) do
		-- Food sells to any hungry villager (goods.lua's food category, ticket 15).
		assert(sold[recipe.makes] or used[recipe.makes] or bought[recipe.makes] or keeper_buys[recipe.makes] or foods[recipe.makes]
			or worn[recipe.makes] or dofile("comforts.lua").by_item[recipe.makes] or premium_inputs[recipe.makes],
			profession .. " neither sells nor uses " .. recipe.makes)
		assert(recipe.count >= 1 and #recipe.from >= 1 and recipe.tier >= 1)
	end
end

local function smith(fields)
	local pos = {x = 0, y = 1, z = 0}
	local v = {_id = "tobias", _profession = "tool_smith", _jobsite = {x = 1, y = 1, z = 0}, _villages_food = 10}
	for k, value in pairs(fields or {}) do v[k] = value end
	v.object = {get_pos = function() return pos end}
	v.move_to = function(p) pos = p end
	return v
end
local function count(v, item) return possessions.count(v, item) end

-- With nothing to craft with it makes nothing, banks nothing, and holds its restock.
local idle = smith()
assert(production.choose(idle) == nil)
assert(production.work(idle, 600) == 0 and idle._villages_craft == nil)
assert(production.restock_held(idle) == "nothing to craft with")
assert(production.status(idle) == "nothing to craft with")

-- With cobble and sticks: every stone tool sells for an emerald, so the one that takes
-- least, the shovel (1 cobble), adds the most.
local tobias = smith()
possessions.add(tobias, "mcl_core:cobble", 7)
possessions.add(tobias, "mcl_core:stick", 6)
assert(production.restock_held(tobias) == nil)
assert(production.choose(tobias).makes == "mcl_tools:shovel_stone")
-- Heard of a farmer that needs a hoe, at more than its own value: it makes that first.
tobias._villages_market_news = {{kind = "needs", item = "mcl_farming:hoe_stone", count = 1, who = "farmer1",
	price = 150, heard = now, hops = 1}}
assert(production.choose(tobias).makes == "mcl_farming:hoe_stone")
-- An ask below its own value changes nothing.
tobias._villages_market_news[1].price = 1
assert(production.choose(tobias).makes == "mcl_tools:shovel_stone")
tobias._villages_market_news = nil
-- 100 s banks toward 120; 30 more makes one, carrying 10 over.
assert(production.work(tobias, 100) == 0 and tobias._villages_craft == 100)
assert(production.work(tobias, 30) == 1 and tobias._villages_craft == 10)
assert(count(tobias, "mcl_tools:shovel_stone") == 1 and count(tobias, "mcl_core:cobble") == 6)
assert(logs[#logs]:find("made 1 mcl_tools:shovel_stone", 1, true))
-- A long gap makes several, up to what the inputs allow: 4 sticks make two more.
assert(production.work(tobias, 1000) == 2)
assert(count(tobias, "mcl_core:stick") == 0 and tobias._villages_craft == nil, "nothing left: nothing banked")

-- A librarian's four books for its premium trades (ticket 37) go into no bookshelf: from
-- journeyman up it crafts only with books past them.
do
	local BOOK = "mcl_books:book"
	local lib = smith({_id = "libby", _profession = "librarian"})
	possessions.add(lib, "mcl_core:wood", 6)
	possessions.add(lib, BOOK, 4)
	assert(production.choose(lib).makes == "mcl_books:bookshelf", "an apprentice keeps none")
	lib._max_trade_tier = 3
	assert(production.choose(lib) == nil, "its four books are kept")
	possessions.add(lib, BOOK, 3)
	assert(production.choose(lib).makes == "mcl_books:bookshelf", "three past them make one")
end

-- The shepherd dyes grey wool white with white dye (19h): nobody bought grey.
do
	local shep = smith({_id = "sheila", _profession = "shepherd"})
	assert(production.choose(shep) == nil, "no dye, nothing to make")
	assert(production.restock_held(shep) == nil, "its wool restocks from its flock, dye or not")
	possessions.add(shep, "mcl_wool:grey", 5)
	possessions.add(shep, "mcl_dye:white", 2)
	-- White wool is seeded at no less than grey wool and dye (ticket 21d), so dyeing pays.
	assert(production.choose(shep).makes == "mcl_wool:white")
	-- Not once white sells for less than they would (its ask fallen).
	shep._villages_asks = {["mcl_wool:white"] = 0.5}
	assert(production.choose(shep) == nil, "it does not pay")
	shep._villages_asks = nil
	-- Unasked, one in stock is enough.
	assert(production.work(shep, 1000) == 1 and count(shep, "mcl_wool:white") == 1)
	assert(count(shep, "mcl_wool:grey") == 4 and count(shep, "mcl_dye:white") == 1)
	-- Heard of a cartographer wanting white wool, it dyes on.
	shep._villages_market_news = {{kind = "needs", item = "mcl_wool:white", count = 14, who = "carto",
		price = 80, heard = now, hops = 1}}
	assert(production.work(shep, 1000) == 1 and count(shep, "mcl_wool:white") == 2 and count(shep, "mcl_dye:white") == 0)
end

-- Hungry works at half the rate; starving at a quarter (ticket 18), and holds its restock.
local hungry = smith({_villages_food = 2})
possessions.add(hungry, "mcl_core:cobble", 3)
possessions.add(hungry, "mcl_core:stick", 2)
assert(production.work(hungry, 200) == 0 and hungry._villages_craft == 100)
local starving = smith({_villages_food = 0})
possessions.add(starving, "mcl_core:cobble", 3)
possessions.add(starving, "mcl_core:stick", 2)
assert(production.work(starving, 400) == 0 and starving._villages_craft == 100)
assert(production.work(starving, 80) == 1, "slowly, but it makes one")
assert(production.restock_held(starving) == "starving")

-- Fuel: a lump is 8 smelts, charcoal burned first, the rest kept for the next item. A
-- smoker's dish takes half a smelt (E6).
-- (With over 5 dinners' emeralds it wants two days' food, 8 points: one cooked beef's 6 leave
-- it wanting a second, tickets 15 and 17. Beef, not porkchop: nothing here raises pigs, so
-- cooked porkchop is no food it wants, ticket 40c.)
local bram = smith({_id = "bram", _profession = "butcher", _villages_food = 4})
possessions.add(bram, "mcl_core:emerald", 100)
possessions.add(bram, "mcl_mobitems:beef", 2)
possessions.add(bram, "mcl_core:coal_lump", 1)
possessions.add(bram, "mcl_core:charcoal_lump", 1)
assert(production.work(bram, 240) == 2)
assert(count(bram, "mcl_mobitems:cooked_beef") == 2 and count(bram, "mcl_core:coal_lump") == 1)
assert(count(bram, "mcl_core:charcoal_lump") == 0 and bram._villages_fuel == 7)
-- Any fuel will do (ticket 15): planks burn 1.5 smelts each, and the butcher cooks fish.
local planker = smith({_id = "planker", _profession = "butcher", _villages_food = 4})
possessions.add(planker, "mcl_core:emerald", 100)
possessions.add(planker, "mcl_fishing:fish_raw", 2)
possessions.add(planker, "mcl_core:wood", 3)
assert(production.work(planker, 240) == 2, "cooks both fish")
assert(count(planker, "mcl_fishing:fish_cooked") == 2 and count(planker, "mcl_core:wood") == 2)
assert(math.abs((planker._villages_fuel or 0) - 0.5) < 1e-9, planker._villages_fuel)
-- Any species will do (ticket 15): a cartographer with birch logs and white wool splits
-- them into birch planks, sticks from those, and a banner.
do
	local carto = smith({_id = "carto", _profession = "cartographer", _villages_food = 20, _max_trade_tier = 4})
	possessions.add(carto, "mcl_core:birchtree", 1)
	possessions.add(carto, "mcl_wool:white", 6)
	local made = 0
	for _ = 1, 6 do
		local recipe = production.choose(carto)
		if not recipe then break end
		assert(production.make(carto, recipe))
		made = made + 1
	end
	-- Log to four birch planks, two batches of sticks, then the banner.
	assert(made == 4 and count(carto, "mcl_core:birchtree") == 0 and count(carto, "mcl_core:wood") == 0)
	assert(count(carto, "mcl_banners:banner_item_white") == 1 and count(carto, "mcl_wool:white") == 0, "a banner")
	assert(logs[#logs - 3]:find("made 4 mcl_core:birchwood"), "birch planks, not oak")
	-- A spruce plank is planks: the bookshelf recipe's oak planks take it.
	assert(production.have("mcl_core:wood", function(i) return ({["mcl_core:sprucewood"] = 6})[i] end) == 6)
end
-- A cartographer makes its own paper from a forager's cane (ColonyFood, day 113), and so
-- wants the cane.
do
	local carto = smith({_id = "carto2", _profession = "cartographer", _villages_food = 20})
	assert((ledger_inputs("cartographer")["mcl_core:reeds"] or 0) > 0, "it wants cane")
	possessions.add(carto, "mcl_core:reeds", 3)
	local recipe = production.choose(carto)
	assert(recipe and recipe.makes == "mcl_core:paper", "paper from cane")
	assert(production.make(carto, recipe))
	assert(count(carto, "mcl_core:paper") == 3 and count(carto, "mcl_core:reeds") == 0)
end
-- Making for itself (ticket 26d): a cartographer that wants a banner for its own sake values
-- the banner's wool by its own value for a banner, not the banner's market price, and makes
-- one where the market price would not pay. One that wants none does not (ColonyFood, day
-- 693: it valued wool at 60 for a 3,072 banner while the shepherds asked 120).
do
	local comforts = dofile("comforts.lua")
	local BANNER, WOOL = "mcl_banners:banner_item_white", "mcl_wool:white"
	local function wants_banner(id)
		for _, taste in ipairs(comforts.tastes(id)) do
			if taste.item == BANNER then return true end
		end
		return false
	end
	local fond, plain
	for i = 1, 5000 do
		local id = "carto-" .. i
		if not fond and comforts.tastes(id)[1].item == BANNER then fond = id end
		if not plain and not wants_banner(id) then plain = id end
		if fond and plain then break end
	end
	assert(fond and plain)
	-- Wool dear and banners cheap at market: six wool and a stick cost more than a banner.
	local beliefs = {[WOOL] = 4, ["group:wool"] = 4, [BANNER] = 0.25}
	local function carto(id)
		local v = smith({_id = id, _profession = "cartographer", _villages_food = 20, _max_trade_tier = 4,
			_villages_prices = beliefs})
		possessions.add(v, "mcl_core:emerald", 3000)
		return v
	end
	local yes, no = carto(fond), carto(plain)
	local yes_view, no_view = possessions.assess(yes), possessions.assess(no)
	assert((yes_view.needs[BANNER] or 0) > 0 and yes_view.own_use and yes_view.own_use[BANNER], "it wants a banner")
	assert(not (no_view.own_use and no_view.own_use[BANNER]), "the other does not")
	assert(yes_view.value(WOOL) > 2 * no_view.value(WOOL),
		string.format("wool %.1f against %.1f", yes_view.value(WOOL), no_view.value(WOOL)))
	for _, v in ipairs({yes, no}) do
		possessions.add(v, WOOL, 6)
		possessions.add(v, "mcl_core:stick", 1)
	end
	local made = production.choose(yes)
	assert(made and made.makes == BANNER, "it makes its own banner")
	made = production.choose(no)
	assert(not made or made.makes ~= BANNER, "a banner does not pay at market")
	-- Sticks, an input of its own recipes, are never lifted.
	assert(not yes_view.own_use["mcl_core:stick"])
end
-- No fuel and no lump: raw meat stays raw.
local cold = smith({_id = "cold", _profession = "butcher"})
possessions.add(cold, "mcl_mobitems:chicken", 3)
assert(production.choose(cold) == nil and production.restock_held(cold) == "nothing to craft with")

-- A full stock of an output: it stops making that one.
local full = smith()
possessions.add(full, "mcl_core:cobble", 1)
possessions.add(full, "mcl_core:stick", 2)
possessions.add(full, "mcl_tools:shovel_stone", production.STOCK)
assert(production.choose(full) == nil)

-- Nobody wants a tool it already holds one of: it keeps its cobble and sticks until
-- someone asks, then makes that one past the first.
local idle = smith({_id = "idle"})
possessions.add(idle, "mcl_core:cobble", 6)
possessions.add(idle, "mcl_core:stick", 4)
for _, tool in ipairs({"mcl_tools:pick_stone", "mcl_tools:axe_stone", "mcl_tools:shovel_stone", "mcl_farming:hoe_stone"}) do
	possessions.add(idle, tool, production.UNASKED_STOCK)
end
assert(production.choose(idle, nil, nil, {}) == nil, "makes nothing nobody wants")
assert(production.choose(idle, nil, nil, {["mcl_farming:hoe_stone"] = 1}).makes == "mcl_farming:hoe_stone")
-- Holding none, it still makes one.
local fresh = smith({_id = "fresh"})
possessions.add(fresh, "mcl_core:cobble", 1)
possessions.add(fresh, "mcl_core:stick", 2)
assert(production.choose(fresh, nil, nil, {}).makes == "mcl_tools:shovel_stone")

-- Outputs that feed another recipe: a librarian with cane and leather makes paper, then books.
local lena = smith({_id = "lena", _profession = "librarian"})
possessions.add(lena, "mcl_core:reeds", 3)
possessions.add(lena, "mcl_mobitems:leather", 1)
assert(production.choose(lena).makes == "mcl_core:paper")
assert(production.work(lena, 360) == 1 and count(lena, "mcl_core:paper") == 3)
assert(production.choose(lena).makes == "mcl_books:book")

-- Clock time counts only at work by the jobsite.
local walker = smith()
possessions.add(walker, "mcl_core:cobble", 3)
possessions.add(walker, "mcl_core:stick", 2)
assert(production.at_work(walker))
walker.move_to({x = 10, y = 1, z = 0})
assert(not production.at_work(walker), "away from the jobsite")
walker.move_to({x = 0, y = 1, z = 0})
time = 0.9
assert(not production.at_work(walker), "not the work stage")
time = 9000 / 24000

-- The restock guard: a vanilla call that set order "work" and unlocked trades is undone
-- for a villager that can make nothing; one with inputs keeps its restock.
local function vanilla_arrives(self)
	self.order = "work"
	self._trades = "unlocked"
end
local def = {do_custom = function(self) vanilla_arrives(self) end}
production.install(def)
local stuck = smith({_trades = "locked"})
def.do_custom(stuck, 0.1)
assert(stuck._trades == "locked" and stuck.order == "work", "restock held back")
assert(logs[#logs]:find("did not restock: nothing to craft with"))
local supplied = smith({_trades = "locked"})
possessions.add(supplied, "mcl_core:cobble", 3)
possessions.add(supplied, "mcl_core:stick", 2)
def.do_custom(supplied, 0.1)
assert(supplied._trades == "unlocked", "restocked")
-- Already at work: nothing to undo.
local working = smith({_trades = "locked", order = "work"})
def.do_custom(working, 0.1)
assert(working._trades == "unlocked")
-- Not a crafting profession: vanilla restocks.
local nitwit = smith({_profession = "nitwit", _trades = "locked"})
def.do_custom(nitwit, 0.1)
assert(nitwit._trades == "unlocked" and production.status(nitwit) == "not a crafting profession")
-- A cleric makes clocks (ticket 29), but its trades are vanilla's: it restocks with nothing
-- to make one from.
local cleric = smith({_profession = "cleric", _trades = "locked"})
def.do_custom(cleric, 0.1)
assert(cleric._trades == "unlocked" and production.restock_held(cleric) == nil, "restocked")
possessions.add(cleric, "mcl_core:gold_ingot", 1)
possessions.add(cleric, "mcl_core:iron_ingot", 1)
assert(production.make(cleric, recipes.cleric[1]) and possessions.count(cleric, "mcl_clock:clock") == 1, "a clock")

-- Tiers from village supply: three days with a craft from belongings at the tier raise it.
minetest.serialize = function(v) return v end
minetest.deserialize = function(v) return v end
local texture = "mobs_mc_villager_toolsmith.png^mobs_mc_stone.png"
local tier_smith = smith({_id = "tier", _max_trade_tier = 1, _trades = {{tier = 1}, {tier = 1}, {tier = 2}, {tier = 3}}})
tier_smith.object.get_properties = function() return {textures = {texture}} end
tier_smith.object.set_properties = function(_, p) texture = p.textures[1] end
possessions.add(tier_smith, "mcl_core:cobble", 30)
possessions.add(tier_smith, "mcl_core:stick", 30)
local shovel = recipes.tool_smith[3]
assert(production.supplied(tier_smith, shovel))
assert(production.make(tier_smith, shovel) and production.make(tier_smith, shovel))
assert(tier_smith._villages_tier_supply.days == 1, "one day, however many crafts")
assert(production.tier_status(tier_smith) == "tier 1, 1/3 days of village supply", production.tier_status(tier_smith))
-- Each craft is in its tally: the shovels made, the cobble and sticks used.
assert(tier_smith._villages_tally.made["mcl_tools:shovel_stone"] == 2)
assert(tier_smith._villages_tally.used["mcl_core:cobble"] == 2 and tier_smith._villages_tally.used["mcl_core:stick"] == 4)
day = day + 1
production.make(tier_smith, shovel)
day = day + 1
production.make(tier_smith, shovel)
assert(tier_smith._max_trade_tier == 2 and tier_smith._max_tradenum == 3, "up a tier, and its trades with it")
assert(texture == "mobs_mc_villager_toolsmith.png^mobs_mc_iron.png", texture)
assert(tier_smith._villages_tier_supply == nil and logs[#logs]:find("rose to tier 2"))
-- On Mineclonia: `_trades` is a table of its trade objects, which core.deserialize refuses,
-- and the tier rises through its own level_up; one with a profession it lacks rises in
-- ours only.
minetest.deserialize = function(v) assert(type(v) == "string", "deserialize called with " .. type(v)) return nil end
mobs_mc = {villager_trades = {butcher = {}}}
local function mineclonia_villager(profession)
	local v = smith({_id = "mcla" .. profession, _profession = profession, _max_trade_tier = 1, _tier = 1,
		_trades = {{tier = 1}}, _villages_tier_supply = {tier = 1, days = 2, day = day - 1}})
	v.level_up = function(self) self._tier = self._tier + 1 self.leveled = (self.leveled or 0) + 1 end
	return v
end
local mcla_butcher = mineclonia_villager("butcher")
assert(production.count_supply(mcla_butcher), "rises")
assert(mcla_butcher._max_trade_tier == 2 and mcla_butcher._tier == 2 and mcla_butcher.leveled == 1, "through level_up")
local mcla_builder = mineclonia_villager("builder")
assert(production.count_supply(mcla_builder) and mcla_builder._max_trade_tier == 2)
assert(mcla_builder._tier == 1 and mcla_builder.leveled == nil, "no level_up for a profession Mineclonia lacks")
-- Already at the tier on Mineclonia's side (a player's trades): no second rise.
local ahead = mineclonia_villager("butcher")
ahead._tier = 2
assert(production.count_supply(ahead) and ahead._tier == 2 and ahead.leveled == nil)
mobs_mc = nil
minetest.deserialize = function(v) return v end
-- From the stash it does not count: what a player left there is not village supply.
local stash_smith = smith({_id = "stash", _max_trade_tier = 1})
assert(not production.supplied(stash_smith, shovel))
-- Fuel counts too: smelts left over, or a lump in its belongings.
local smelter = smith({_id = "smelter", _profession = "butcher", _villages_fuel = 3})
possessions.add(smelter, "mcl_mobitems:porkchop", 1)
assert(production.supplied(smelter, recipes.butcher[1]))
-- A lump burned is in the tally as used.
possessions.add(smelter, "mcl_mobitems:porkchop", 1)
possessions.add(smelter, "mcl_core:charcoal_lump", 1)
smelter._villages_fuel = nil
assert(production.make(smelter, recipes.butcher[1]))
assert(smelter._villages_tally.used["mcl_core:charcoal_lump"] == 1 and smelter._villages_tally.used["mcl_mobitems:porkchop"] == 1)
possessions.add(smelter, "mcl_mobitems:porkchop", 1)
smelter._villages_fuel = 3
smelter._villages_fuel = nil
assert(not production.supplied(smelter, recipes.butcher[1]))
-- Tier 5 is the top.
local master = smith({_max_trade_tier = 5})
assert(production.tier_status(master) == "tier 5 (top)")
-- The Builder is a mason to vanilla, but crafts nothing.
assert(production.recipes(smith({_profession = "mason", _villages_builder = true})) == nil)
assert(not production.count_supply(master) and master._villages_tier_supply == nil)

-- With the economy off, nothing is installed and nothing is held.
settings.living_villages_economy = false
assert(production.restock_held(starving) == nil)
local off = {do_custom = function() end}
local plain = off.do_custom
production.install(off)
assert(off.do_custom == plain)

-- Idle crafters (ticket 19b): with nothing it can make when its work day starts, a
-- crafter labours that day; asked once a day, in the work stage.
do
	local saved = time
	local bare = smith({_id = "ida-idle"})
	time = 2000 / 24000
	assert(production.idle_today(bare) == false and bare._villages_idle == nil, "not asked outside the work stage")
	time = 9000 / 24000
	assert(production.idle_today(bare) == true and bare._villages_idle.day == day)
	assert(logs[#logs]:find("ida%-id %(tool_smith%) has nothing to make today and labours"), logs[#logs])
	-- Cobble that comes in later the same day brings it back within IDLE_RECHECK (E6).
	possessions.add(bare, "mcl_core:cobble", 3)
	possessions.add(bare, "mcl_core:stick", 2)
	local saved_now = now
	assert(production.idle_today(bare) == true, "not asked again yet")
	now = now + production.IDLE_RECHECK
	assert(production.idle_today(bare) == false, "back to its jobsite once it can make something")
	assert(logs[#logs]:find("has work again"), logs[#logs])
	now = saved_now
	day = day + 1
	assert(production.idle_today(bare) == false, "back to its jobsite the next day")
	day = day - 1
	-- Never a nitwit, an unemployed villager, one with no jobsite, a woodcutter, a child,
	-- or a profession with no recipes.
	assert(production.idle_today(smith({_id = "n1", _profession = "nitwit"})) == false)
	assert(production.idle_today(smith({_id = "u1", _profession = "unemployed"})) == false)
	assert(production.idle_today(smith({_id = "j1", _jobsite = false})) == false)
	assert(production.idle_today(smith({_id = "w1", _villages_woodcutter = true})) == false)
	assert(production.idle_today(smith({_id = "c1", child = true})) == false)
	assert(production.idle_today(smith({_id = "f1", _profession = "farmer"})) == false)
	-- Nor a shepherd, though it now dyes wool (19h): its flock is its work.
	assert(production.idle_today(smith({_id = "s1", _profession = "shepherd"})) == false)

	-- A fisherman whose fishing does not pay labours (LongTown, 2026-11-28): with no pond in
	-- reach today, or holding FISH_GLUT of the fish the butcher cooks. Pufferfish never
	-- sell, so they do not count.
	local fisher = smith({_id = "fia-fisher", _profession = "fisherman"})
	assert(production.idle_today(fisher) == false, "fish to catch, water in reach")
	local wet = smith({_id = "fib-fisher", _profession = "fisherman", _villages_no_water = day})
	assert(production.idle_today(wet) == true)
	assert(logs[#logs]:find("fib%-fi %(fisherman%) has no pond in reach and labours"), logs[#logs])
	local stale = smith({_id = "fic-fisher", _profession = "fisherman", _villages_no_water = day - 1})
	assert(production.idle_today(stale) == false, "yesterday's dry day is tried again")
	local full = smith({_id = "fid-fisher", _profession = "fisherman"})
	possessions.add(full, "mcl_fishing:fish_raw", 20)
	possessions.add(full, "mcl_fishing:salmon_raw", 12)
	assert(production.idle_today(full) == true and logs[#logs]:find("32 fish unsold"), logs[#logs])
	local puffy = smith({_id = "fie-fisher", _profession = "fisherman"})
	possessions.add(puffy, "mcl_fishing:pufferfish_raw", 64)
	assert(production.idle_today(puffy) == false, "pufferfish are not a glut")
	-- Sold down, it goes back to fishing at the next look.
	possessions.take(full, "mcl_fishing:fish_raw", 10)
	local saved_now2 = now
	now = now + production.IDLE_RECHECK
	assert(production.idle_today(full) == false and logs[#logs]:find("goes back to fishing"), logs[#logs])
	now = saved_now2
	time = saved
end

-- Production by margin (ticket 21d).
do
	local ledger = dofile("ledger.lua")
	local saved = time
	time = 9000 / 24000
	-- A crafter whose goods all sell for less than their inputs labours, inputs and all.
	local loser = smith({_id = "lou-loses"})
	possessions.add(loser, "mcl_core:cobble", 6)
	possessions.add(loser, "mcl_core:stick", 8)
	assert(production.choose(loser), "it pays at its seed prices")
	-- Tools are dear at their seed prices: it has learnt they fetch a sixteenth.
	local prices = dofile("prices.lua")
	loser._villages_prices = {}
	for _, recipe in ipairs(production.recipes(loser)) do
		if recipe.makes ~= "mcl_core:stick" then loser._villages_prices[prices.key(recipe.makes)] = 1 / 32 end
	end
	assert(production.choose(loser) == nil)
	assert(production.idle_today(loser) == true)
	time = saved
	-- An armorer's iron is worth no more to it than its armour returns, so its bid falls
	-- with its armour's price. One with no taste for a cauldron or a clock, which would
	-- value iron for its own use (ticket 26d).
	local IRON = "mcl_core:iron_ingot"
	local armorer = smith({_id = "arm2", _profession = "armorer", _max_trade_tier = 1})
	for _, taste in ipairs(dofile("comforts.lua").tastes("arm2")) do
		assert(taste.item ~= "mcl_cauldrons:cauldron" and taste.item ~= "mcl_clock:clock")
	end
	possessions.add(armorer, "mcl_core:emerald", 5000)
	local dear = possessions.assess(armorer).value(IRON)
	armorer._villages_asks = {}
	for _, recipe in ipairs(production.recipes(armorer)) do armorer._villages_asks[recipe.makes] = 0.5 end
	local cheap = possessions.assess(armorer).value(IRON)
	assert(cheap < dear, cheap .. " " .. dear)
	assert(cheap <= ledger.imputed(production.recipes(armorer), possessions.prices_of(armorer), 1)[IRON] + 1e-9)
	-- At a quarter, no armour pays over its iron and coal: it wants no iron at all.
	for item in pairs(armorer._villages_asks) do armorer._villages_asks[item] = 0.25 end
	assert(not possessions.assess(armorer).needs[IRON])
end

-- Labourers craft while they wait (ticket 23a).
do
	local function labourer(id)
		local v = smith({_id = id, _profession = "nitwit"})
		v._jobsite = nil -- a nil field in smith's list overrides nothing
		v._villages_labour = {day = day, activity = "quarrier"}
		v._villages_econ_clock = 0
		return v
	end
	local function asked(v, item, price)
		v._villages_market_news = {{kind = "needs", item = item, count = 4, who = "rich", price = price, heard = now, hops = 1}}
	end
	local POT, LANTERN, TORCH = "mcl_flowerpots:flower_pot", "mcl_lanterns:lantern_floor", "mcl_torches:torch"
	-- A quarrier with cobble, asked for flower pots at a good price: it makes them, at home,
	-- and only while it waits.
	local q = labourer("quinn")
	possessions.add(q, "mcl_core:cobble", 9)
	asked(q, POT, 200)
	local chosen = production.choose(q, nil, nil, nil, production.LABOUR)
	assert(chosen and chosen.makes == POT, chosen and chosen.makes)
	local t0 = now
	assert(production.labour_step(q, now, true) == 0, "the first step only reads the clock")
	q._villages_econ_clock = 130
	now = now + 6
	assert(production.labour_step(q, now, false) == 0 and q._villages_labour_craft == nil, "working: nothing banked")
	q._villages_econ_clock = 260
	now = now + 6
	assert(production.labour_step(q, now, true) == 1, "waiting: 130 s banked, one pot made")
	assert(count(q, POT) == 1 and count(q, "mcl_core:cobble") == 6)
	assert(q._max_trade_tier == nil and q._villages_tier_supply == nil, "no tier for a labourer")
	now = t0
	-- From stone, and from planks of any species.
	local s = labourer("stoney")
	possessions.add(s, "mcl_core:stone", 3)
	asked(s, POT, 200)
	assert(production.make(s, production.choose(s, nil, nil, nil, production.LABOUR), true))
	assert(count(s, POT) == 1 and count(s, "mcl_core:stone") == 0)
	local w = labourer("woody")
	possessions.add(w, "mcl_core:birchwood", 3)
	asked(w, POT, 200)
	assert(production.make(w, production.choose(w, nil, nil, nil, production.LABOUR), true))
	assert(count(w, POT) == 1 and count(w, "mcl_core:birchwood") == 0)
	-- A lantern from nuggets and a torch; torches from a stick and charcoal.
	local l = labourer("lamp")
	possessions.add(l, "mcl_core:iron_nugget", 8)
	possessions.add(l, "mcl_core:stick", 1)
	possessions.add(l, "mcl_core:charcoal_lump", 1)
	asked(l, LANTERN, 1000)
	local first = production.choose(l, nil, nil, nil, production.LABOUR)
	assert(first.makes == TORCH, first.makes)
	assert(production.make(l, first, true) and count(l, TORCH) == 4)
	local second = production.choose(l, nil, nil, nil, production.LABOUR)
	assert(second.makes == LANTERN, second.makes)
	assert(production.make(l, second, true))
	assert(count(l, LANTERN) == 1 and count(l, TORCH) == 3 and count(l, "mcl_core:iron_nugget") == 0)
	-- Asked for lanterns with no nuggets: its plan is the lantern, and it wants the nuggets
	-- and a torch, and tells the nuggets.
	local p = labourer("planner")
	asked(p, LANTERN, 1000)
	local plan = production.labour_plan(p)
	assert(plan and plan.makes == LANTERN, plan and plan.makes)
	p._villages_labour_plan = {day = day, checked = now, index = production.labour_index(plan)}
	local view = possessions.assess(p)
	assert((view.needs["mcl_core:iron_nugget"] or 0) == 8, tostring(view.needs["mcl_core:iron_nugget"]))
	assert((view.needs[TORCH] or 0) == 1)
	assert(dofile("market_news.lua").recipe_inputs(p)["mcl_core:iron_nugget"])
	-- Its plan's inputs are worth what the bid makes them (ticket 23d): at the lantern's
	-- reference price nuggets were worth no more than their cost, never urgent enough for
	-- a trip. labour_step keeps the caps with the plan.
	local cheap = view.value("mcl_core:iron_nugget")
	p._villages_labour_plan = nil
	p._villages_econ_clock = 0
	production.labour_step(p, now + 100, true)
	p._villages_econ_clock = 10
	production.labour_step(p, now + 200, true)
	local caps = p._villages_labour_plan.caps
	assert(caps and caps["mcl_core:iron_nugget"] > 100, caps and tostring(caps["mcl_core:iron_nugget"]))
	local dear = possessions.assess(p).value("mcl_core:iron_nugget")
	assert(dear >= caps["mcl_core:iron_nugget"] / 2 and dear > cheap, dear .. " vs " .. cheap)
	assert(dofile("trade_trips.lua").urgency(possessions.assess(p), "mcl_core:iron_nugget") >= 2)
	-- A painting asked at 500: wool at the shepherds' 90 is worth buying.
	local pt = labourer("painter")
	possessions.add(pt, "mcl_core:stick", 8)
	asked(pt, "mcl_paintings:painting", 500)
	local wool_plan = production.labour_plan(pt)
	assert(wool_plan and wool_plan.makes == "mcl_paintings:painting", wool_plan and wool_plan.makes)
	local asks_heard = dofile("market_news.lua").asking(dofile("market_news.lua").heard(pt, now))
	pt._villages_labour_plan = {day = day, checked = now, index = production.labour_index(wool_plan),
		caps = production.labour_caps(pt, wool_plan, asks_heard)}
	local pview = possessions.assess(pt)
	assert(pview.value("mcl_wool:white") > 90 and pview.value("mcl_wool:red") > 90, tostring(pview.value("mcl_wool:white")))
	-- Once it holds the wool, its floor goes: it is not bought twice.
	possessions.add(pt, "mcl_wool:red", 1)
	assert(possessions.assess(pt).value("mcl_wool:white") < 90)
	-- Asked for pots: it wants three stone or cobble, either.
	local c = labourer("cat")
	asked(c, POT, 200)
	local pot_plan = production.labour_plan(c)
	assert(pot_plan and pot_plan.makes == POT)
	c._villages_labour_plan = {day = day, checked = now, index = production.labour_index(pot_plan)}
	view = possessions.assess(c)
	assert((view.needs["mcl_core:cobble"] or 0) >= 3 and view.group and view.group["mcl_core:cobble"] == "stone")
	-- Nobody asks for anything: no plan, no wants. Yesterday's plan counts for nothing.
	local idle = labourer("idle")
	assert(production.labour_plan(idle) == nil)
	c._villages_labour_plan.day = day - 1
	assert(not possessions.assess(c).needs["mcl_core:cobble"])
	-- Not labouring today: no plan counts.
	c._villages_labour_plan.day = day
	c._villages_labour = {day = day - 1, activity = "quarrier"}
	assert(possessions.labour_plan(c) == nil)
	-- An idle crafter labours but buys no plan's inputs: its money is for its own trade's.
	c._villages_labour = {day = day, activity = "quarrier"}
	assert(possessions.labour_plan(c) ~= nil)
	c._jobsite = {x = 0, y = 0, z = 0}
	assert(possessions.labour_plan(c) == nil and not possessions.assess(c).needs["mcl_core:cobble"])
	c._jobsite = nil
end

-- A librarian binds a book and a feather into a book and quill (ticket 32), a comfort.
do
	local librarian = smith({_id = "lib-quill", _profession = "librarian"})
	possessions.add(librarian, "mcl_books:book", 1)
	possessions.add(librarian, "mcl_mobitems:feather", 1)
	local recipe = production.choose(librarian)
	assert(recipe and recipe.makes == "mcl_books:writable_book", recipe and recipe.makes)
	assert(possessions.assess(librarian).targets["mcl_mobitems:feather"] == 4, "it buys feathers")
end

-- The butcher (ticket 39f): its cooking takes a furnace's smelt, 10 s an item, not a craft's
-- 120; it bakes potatoes for the tavern; its raw inputs follow the dishes it hears asked
-- for, each villager's need once, a category's shared among the dishes that fill it.
do
	local butcher = smith({_id = "bu", _profession = "butcher"})
	local list = production.recipes(butcher)
	local baked, fish
	for _, recipe in ipairs(list) do
		assert(recipe.seconds == 10 and recipe.demand, recipe.makes)
		assert(production.cost(butcher, recipe) == 10)
		if recipe.makes == "mcl_farming:potato_item_baked" then baked = recipe end
		if recipe.makes == "mcl_fishing:fish_cooked" then fish = recipe end
	end
	assert(baked and baked.from[1][1] == "mcl_farming:potato_item")
	assert(production.input_demand(butcher, {}) == nil, "nothing asked for")
	local heard = {
		{kind = "needs", item = "mcl_fishing:fish_cooked", who = "a", count = 5},
		{kind = "needs", item = "mcl_fishing:fish_cooked", who = "a", count = 3},
		{kind = "needs", item = "mcl_fishing:fish_cooked", who = "b", count = 2},
		{kind = "has", item = "mcl_fishing:fish_cooked", who = "c", count = 9},
	}
	local demand = production.input_demand(butcher, heard)
	assert(demand["mcl_fishing:fish_raw"] == 7, tostring(demand["mcl_fishing:fish_raw"]))
	assert(demand["mcl_farming:potato_item"] == nil)
	-- What it holds cooked comes off.
	possessions.add(butcher, "mcl_fishing:fish_cooked", 3)
	assert(production.input_demand(butcher, heard)["mcl_fishing:fish_raw"] == 4)
	possessions.take(butcher, "mcl_fishing:fish_cooked", 3)
	-- The keeper's 12 dishes of any kind, shared among its 6.
	demand = production.input_demand(butcher, {{kind = "needs", item = "mcl_farming:bread", group = "dish", who = "k", count = 12}})
	assert(demand["mcl_fishing:fish_raw"] == 2 and demand["mcl_farming:potato_item"] == 2 and demand["mcl_mobitems:beef"] == 2)
	-- At most DEMAND_CAP, and its view wants that on top of its batch.
	demand = production.input_demand(butcher, {{kind = "needs", item = "mcl_fishing:fish_cooked", who = "a", count = 500}})
	assert(demand["mcl_fishing:fish_raw"] == production.DEMAND_CAP)
	local batch = possessions.assess(butcher).targets["mcl_fishing:fish_raw"]
	butcher._villages_input_demand = demand
	assert(possessions.assess(butcher).targets["mcl_fishing:fish_raw"] == batch + production.DEMAND_CAP)
	-- A dish in 10 s of work, not 120: a day's 425 s cooks dozens, not 3 or 4.
	possessions.add(butcher, "mcl_fishing:fish_raw", 2)
	possessions.add(butcher, "mcl_core:coal_lump", 1)
	butcher._villages_input_demand = nil
	assert(production.work(butcher, 10) == 1 and count(butcher, "mcl_fishing:fish_cooked") == 1)
	assert(fish)
	possessions.take(butcher, "mcl_fishing:fish_cooked", count(butcher, "mcl_fishing:fish_cooked"))

	-- Cooking ahead: a dish sold today or yesterday and asked at RICH_MARGIN times its cost
	-- is wanted AHEAD past what it heard asked for, less what it holds.
	local asks = dofile("asks.lua")
	local cooked = "mcl_fishing:fish_cooked"
	assert(asks.ask(butcher, cooked) >= production.RICH_MARGIN * asks.replacement(butcher, cooked))
	assert(production.ahead(butcher, cooked, day) == 0, "not sold lately")
	logs = {}
	butcher._villages_ask_sold = {[cooked] = {day = day - 1, count = 0}}
	assert(production.ahead(butcher, cooked, day) == production.AHEAD)
	demand = production.input_demand(butcher, heard)
	assert(demand["mcl_fishing:fish_raw"] == 7 + production.AHEAD, tostring(demand["mcl_fishing:fish_raw"]))
	assert(demand["mcl_fishing:salmon_raw"] == nil, "salmon not sold")
	assert(butcher._villages_cooking_ahead[cooked])
	assert(logs[#logs]:find("cooks ahead mcl_fishing:fish_cooked", 1, true), logs[#logs])
	possessions.add(butcher, cooked, 10)
	assert(production.input_demand(butcher, heard)["mcl_fishing:fish_raw"] == 7 + production.AHEAD - 10)
	possessions.take(butcher, cooked, 10)
	-- Two days since its last sale, or asked near its cost, it cooks to what it heard.
	butcher._villages_ask_sold = {[cooked] = {day = day - 2, count = 0}}
	assert(production.input_demand(butcher, heard)["mcl_fishing:fish_raw"] == 7)
	assert(butcher._villages_cooking_ahead == nil)
	assert(logs[#logs]:find("stops cooking ahead", 1, true), logs[#logs])
	butcher._villages_ask_sold = {[cooked] = {day = day, count = 3}}
	butcher._villages_asks = {[cooked] = asks.replacement(butcher, cooked) / asks.ask(butcher, cooked) * 1.5}
	assert(production.ahead(butcher, cooked, day) == 0, "margin under RICH_MARGIN")
	butcher._villages_asks, butcher._villages_ask_sold = nil, nil
end

print("production.lua: ok")

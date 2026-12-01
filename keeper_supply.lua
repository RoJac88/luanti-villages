-- Keeps the tavern's pantry (tavern_pantry.lua) stocked (docs/villager-economy-design.md,
-- ticket 1). Every generated tavern has a pantry: the stock schematic's chest stands 3
-- behind the jukebox, filled with ordinary village loot. So that its dinners go on, the
-- keeper supplies it:
--
-- * In its free hours, while the pantry holds fewer than its target, it walks to the
--   nearest farmer's work chest with food within SUPPLY_RADIUS of the jukebox (the chest
--   nearest a claimed composter, the one farmer.lua stores its surplus in). It takes up
--   to its carry of bread, the raw plates' potatoes and then carrots and carries them back to its jukebox, from where it
--   fills the pantry (a pantry chest behind the bar may have nowhere to stand by it).
--   Stocked to demand (ticket 22c): the target is the last evening's demand (dinner.demand:
--   meals served and guests it ran out on) and a quarter more (STOCK_MARGIN), at least TARGET_MEALS,
--   and it carries that many, at least CARRY and at most CARRY_MAX. A dish served as
--   seconds (meal.lua) counts as a meal. The margin (2026-11-16): stocked to exactly the
--   last evening's 21, the pantry was down to 5 after dinner, and one day the keeper
--   could not reach a farm chest left 16 without. ColonyRich, 2026-11-15: at a fixed 12
--   and 24, the tavern ran out most evenings, dinner rose to 13 and 352 potatoes sat in the
--   farm chest. Now a dinner in demand draws more food out, and its price falls back.
--   Only the farmer bakes bread, and only the butcher cooks meat and fish (recipes.lua):
--   the keeper buys those ready made.
-- * It buys what it takes (ticket 4): setting out, it takes up to PURSE emeralds from
--   the pantry (and, short there, from its own float, below), and leaves in the work
--   chest what the food is worth, for its farmer to collect: the farmer's ask posted at
--   the chest for each (ticket 39a, farm_stock.chest_ask, its own reference price for that
--   food with none), and notes what it took there for the farmer to take up as sales.
--   Before 39a it paid its reference price for a loaf for each meal the food made (21e).
--   Dinner money, a player's too, passes through the pantry to the
--   food producers (ticket 11b; at vanilla's prices, rounded, 8 wheat paid nothing while
--   its dinners took 1 emerald each, and money piled up in the pantry). It takes only
--   the food its purse pays for (ticket 27): what is left of a whole emerald, a fraction,
--   it owes in the chest's `villages_keeper_tab` and pays first next time, up to TAB_CAP
--   (1). It used to take the food anyway and owe the rest, up to a cap that grew with
--   the tavern; in ColonyFood (2026-11-20) it owed the two farms 1,950, a quarter of the
--   village's money, as dinner sold at 1 for food it paid 1.2 for. A larger tab, from
--   then, is written off when it next fetches there. What it did not spend goes back in
--   the pantry. Ticket 39b: the dish each food makes costs what it paid
--   (dinner.note_cost), and the plate cost, which prices dinner, is the average over what
--   the pantry holds (`price_plate`, on its shift and when it stocks the pantry). Paying
--   from its float no longer raises dinner (ticket 27's `dear`, gone).
-- * It cooks nothing (ticket 45): every dish in the pantry is bought, the butcher's and a
--   farmer's bread. The raw potatoes it fetches are the raw plates' reserve (meal.lua,
--   potatoes_wanted). It used to bake potatoes as a last resort (39g, rationed by 41 and
--   44), and its cheap baked potatoes kept its plate cost, and so its bids for dishes,
--   under the butcher's prices.
-- * Dishes it bought in conversation or on a trade trip (ticket 11e: cooked beef and
--   cooked fish from the butcher, bread from a farmer, keeper inputs in ledger.lua) go
--   from its belongings into the pantry on
--   its shift. It pays for them with the tavern's money: on shift it
--   tops its own emeralds up to FLOAT from the pantry, where dinner money goes, and from
--   the purse in its pouch (ticket 44), so it does not run out of its starting money.
-- * A few of every dish (ticket 35): each dish it heard offered in the last week
--   (keeper.known_dishes), but its fixed inputs and the baked potato, it wants up to
--   keeper.MIN_DISHES of in the pantry (M.dish_wants, `_villages_dish_wants`, set on its
--   shift), at no more than a plate's cost times dinner.MARGIN_MAX (possessions.assess,
--   ticket 39d; its dinner price before), or the cheapest ask it heard for the dish where
--   that is higher (M.dish_bids, `_villages_dish_bids`, ticket 46b), but never over what
--   its guests will pay for a dinner (dinner.guest_cap), so the menu has
--   something new for a guest tired of the rest (ticket 34) and never at a loss. Every
--   prepared food is on the menu (keeper.dishes), and shelving takes from its stash too.
-- * A newly generated tavern's chest gets STARTING_STOCK on top of its loot, through
--   settlements.fill_chest, which the village generator calls for every chest it places.
--
-- What it carries goes in the pouch (farm_stock.lua). Nothing is saved but the pouch and
-- the times of the next check and dish; the trip itself is a planned walk like any other.
local core = minetest
local common = dofile(core.get_modpath("living_villages") .. "/common.lua")
local clock = dofile(core.get_modpath("living_villages") .. "/economy_clock.lua")
local ledger = dofile(core.get_modpath("living_villages") .. "/ledger.lua")
local SCALE = ledger.SCALE
local pantry = dofile(core.get_modpath("living_villages") .. "/tavern_pantry.lua")
local roles = dofile(core.get_modpath("living_villages") .. "/chest_roles.lua")
local stock = dofile(core.get_modpath("living_villages") .. "/farm_stock.lua")
local keeper = dofile(core.get_modpath("living_villages") .. "/keeper.lua")
local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")
local food = dofile(core.get_modpath("living_villages") .. "/food.lua")
local dinner = dofile(core.get_modpath("living_villages") .. "/dinner.lua")
local tally = dofile(core.get_modpath("living_villages") .. "/economy_tally.lua")
local prices = dofile(core.get_modpath("living_villages") .. "/prices.lua")
local market = dofile(core.get_modpath("living_villages") .. "/keeper_market.lua")
local till = dofile(core.get_modpath("living_villages") .. "/tavern_till.lua")

local SUPPLY_RADIUS = 48
local COMPOSTER_HEIGHT = 8
local CARRY = 24
local CARRY_MAX = 64
local TARGET_MEALS = 12
local STOCK_MARGIN = 1.25
local CHECK_SECONDS = 30
local RETRY_SECONDS = 120
-- A source it could not walk to is passed over this long, so the next nearest gets a
-- turn rather than the keeper trying the nearest, and nothing else, for ever.
local SKIP_SECONDS = 600
-- How often its shift's round runs (float, shelve, eat, price the plate). Named for the
-- cooking it did before ticket 45.
local COOK_SECONDS = 20
-- In emeralds at ledger.SCALE (ticket 11h).
local PURSE = 8 * SCALE
local DINNER = ledger.DINNER
-- What it may owe a chest: a fraction of an emerald (ticket 27).
local TAB_CAP = 1
-- What it keeps on it from the pantry, for the dishes it buys: the whole purse, so a
-- dish dear in a short week is still within its reach (run of 2026-11-13: eight dinners'
-- 144 could not buy one cooked salmon while the pantry held 530).
local FLOAT = PURSE
local TAB = "villages_keeper_tab"
-- The tab is kept to 4 places: a third and two thirds written down must still make one.
local EPSILON = 1e-3
local EMERALD = "mcl_core:emerald"
-- How near the chest a walk must end for the keeper to reach into it.
local REACH = 3

local BREAD = "mcl_farming:bread"
local POTATO = "mcl_farming:potato_item"
-- Carrots and beetroot are a last resort (meal.lua serves a raw plate of them with no
-- dish in the pantry, or to a guest who cannot pay a dinner), fetched after the rest, and
-- they count toward no meal the pantry holds.
local CARROT = "mcl_farming:carrot_item"
local CARROTS_PER_MEAL = 4
-- What it fetches, most wanted first.
local BEETROOT = "mcl_farming:beetroot_item"
local SUPPLIES = {BREAD, POTATO, CARROT, BEETROOT}
-- Raw potatoes it never bakes, for RESERVE_PLATES raw plates (meal.lua, ticket 39h): a
-- starving guest always eats. They count toward no meal the pantry holds, so its fetches
-- bring them on top of its dinners.
local RESERVE_PLATES = 4
local RAW_RESERVE = {[POTATO] = RESERVE_PLATES * food.raw_portion(POTATO)}
local STARTING_STOCK = {{BREAD, 9}, {POTATO, 6}}
-- Dinners each supply makes: bread a dish, the rest raw plates.
local MEALS = {[BREAD] = 1, [POTATO] = 1 / food.raw_portion(POTATO), [CARROT] = 1 / CARROTS_PER_MEAL,
	[BEETROOT] = 1 / CARROTS_PER_MEAL}

local COMPOSTERS = {"mcl_composters:composter", "mcl_composters:composter_ready"}
for level = 1, 7 do COMPOSTERS[#COMPOSTERS + 1] = "mcl_composters:composter_" .. level end

local M = {
	SUPPLY_RADIUS = SUPPLY_RADIUS, CARRY = CARRY, CARRY_MAX = CARRY_MAX, TARGET_MEALS = TARGET_MEALS, STOCK_MARGIN = STOCK_MARGIN,
	CHECK_SECONDS = CHECK_SECONDS, RETRY_SECONDS = RETRY_SECONDS, SKIP_SECONDS = SKIP_SECONDS, COOK_SECONDS = COOK_SECONDS,
	STARTING_STOCK = STARTING_STOCK, PURSE = PURSE, DINNER = DINNER, TAB_CAP = TAB_CAP, TAB = TAB, FLOAT = FLOAT,
	RAW_RESERVE = RAW_RESERVE,
}

-- Every dish it serves (keeper.dishes, ticket 35: MENU's and any other prepared food).
local function menu_items()
	return keeper.dishes()
end

-- Ticket 35: for each dish it heard offered lately (keeper.known_dishes), how many short
-- of keeper.MIN_DISHES the pantry is, 0 for none. The baked potato too since ticket 39g:
-- the butcher bakes them.
function M.dish_wants(self, chests, day)
	local wants = {}
	for _, item in ipairs(keeper.known_dishes(self, day)) do
		-- 0 for one it has enough of: still its own, so one it carries is never spare.
		wants[item] = math.max(keeper.MIN_DISHES - pantry.count(chests, item), 0)
	end
	return wants
end

-- The prepared dishes the pantry holds, raw food left out.
function M.dishes(chests)
	local total = 0
	for _, item in ipairs(menu_items()) do total = total + pantry.count(chests, item) end
	return total
end

-- Tonight's demand (ticket 39g): the last evening's (dinner.demand), TARGET_MEALS before
-- there is one.
function M.tonight(self)
	local demand = dinner.demand(self)
	return demand > 0 and demand or TARGET_MEALS
end

-- What it buys for the pantry (ticket 39g), set on its shift and when it stocks the
-- pantry: a few of each dish it knows (`_villages_dish_wants`), and as many dishes of
-- any kind as the pantry is short of its target past those (`_villages_dish_short`,
-- goods.lua's dish category, possessions.assess).
-- Experiment E8: the dishes it carries count with the pantry's. It shelves what it buys
-- at its shift, so all day its few of each looked unfilled and the shortfall nothing: it
-- bought 3 of each of the butcher's three dishes a day for a demand of 13 (lv_pair e7).
function M.held_dishes(self)
	local total = 0
	for _, item in ipairs(menu_items()) do total = total + possessions.count(self, item) end
	return total
end

function M.update_wants(self, chests)
	local wants = M.dish_wants(self, chests, core.get_day_count())
	local wanted = 0
	for item, count in pairs(wants) do wanted = wanted + math.max(count - possessions.count(self, item), 0) end
	self._villages_dish_wants = wants
	-- At market (ticket 51) it stocks for the days to the next one.
	local days = self._villages_at_market == core.get_day_count() and market.STOCK_DAYS or 1
	local short = M.target(self) * days - M.dishes(chests) - M.held_dishes(self) - wanted
	self._villages_dish_short = short > 0 and short or nil
	self._villages_dish_bids = M.dish_bids(self)
end

-- Ticket 46b: the most it pays for each dish, {dish = emeralds}, or nil for none over its
-- plate cap: what a plate earns (the plate cost times dinner.MARGIN_MAX, ticket 39d), or
-- the cheapest ask it heard for the dish (market news, `_villages_market_news`), the
-- higher. Its plate cost is an average over what the pantry last held, and with the
-- pantry empty it stayed at 0.47, a cap of 0.94 under the butcher's 1.18 for cooked beef:
-- the tavern served 0 to 8 a night while the butcher held 16 (ColonyFood, 2026-11-22).
-- Dinner is still the plate cost times its margin, so a dearer dish raises it.
-- An ask over what its guests will pay for a dinner (dinner.guest_cap) is no bid.
function M.dish_bids(self)
	local cap = dinner.plate(self) * dinner.MARGIN_MAX
	local guests = dinner.guest_cap(self)
	local bids
	for _, entry in ipairs(self._villages_market_news or {}) do
		local item = entry.item
		if entry.kind == "has" and not entry.group and entry.who ~= self._id and entry.price and entry.price > cap
			and (not guests or entry.price <= guests) and food.is_prepared(item) then
			bids = bids or {}
			if not bids[item] or entry.price < bids[item] then bids[item] = entry.price end
		end
	end
	return bids
end

-- How many dinners the pantry holds: its dishes. It cooks none (ticket 45), so raw food
-- counts only as raw plates (meal.lua).
function M.meals(chests)
	return M.dishes(chests)
end

local function is_pantry(chests, pos)
	for _, chest in ipairs(chests) do
		if vector.equals(chest, pos) then return true end
	end
	return false
end

-- Dinners' worth of supplies in a chest (MEALS).
local function meals_in(pos)
	local total = 0
	for _, item in ipairs(SUPPLIES) do total = total + stock.chest_count(pos, item) * MEALS[item] end
	return total
end

-- The farmer's work chest with the most meals to fetch, the nearest of equals, never a
-- pantry chest, nor one `skip(pos)` passes over. The nearest one always had all the
-- tavern's money: one farmer held 1169 emeralds while the other's chest held 345 potatoes
-- nobody fetched (ColonyFood, 2026-11-14). Taking from the fullest pays each farm for
-- what it grows.
function M.source(jukebox, chests, skip)
	local r = SUPPLY_RADIUS
	local minp = {x = jukebox.x - r, y = jukebox.y - COMPOSTER_HEIGHT, z = jukebox.z - r}
	local maxp = {x = jukebox.x + r, y = jukebox.y + COMPOSTER_HEIGHT, z = jukebox.z + r}
	local best, best_meals, best_distance
	local function consider(pos)
		if not pos or is_pantry(chests, pos) or (skip and skip(pos)) then return end
		local meals = meals_in(pos)
		if meals > 0 then
			local distance = vector.distance(pos, jukebox)
			if not best or meals > best_meals or (meals == best_meals and distance < best_distance) then
				best, best_meals, best_distance = pos, meals, distance
			end
		end
	end
	for _, composter in ipairs(core.find_nodes_in_area(minp, maxp, COMPOSTERS)) do
		if core.get_meta(composter):get_string("villager") ~= "" then consider(stock.find_chests(composter)[1]) end
	end
	return best
end

local function carried(self)
	local total = 0
	for _, item in ipairs(SUPPLIES) do total = total + stock.count(self, item) end
	return total
end

-- The meals it stocks the pantry to, and carries a trip (ticket 22c).
function M.target(self)
	return math.max(TARGET_MEALS, math.ceil(dinner.demand(self) * STOCK_MARGIN))
end

function M.carry(self)
	return math.min(math.max(CARRY, M.target(self)), CARRY_MAX)
end

-- What it may owe a chest: a fraction (ticket 27; it grew with the tavern before).
function M.tab_cap()
	return TAB_CAP
end

-- What the keeper pays for one of a food at `chest` (ticket 39a): the farmer's ask posted
-- there (farm_stock.chest_ask), or with none its own reference price for that food, not
-- for a loaf: a potato is a potato.
function M.unit(keeper_self, chest, item)
	local ask = chest and stock.chest_ask(chest, item)
	if ask then return ask end
	return prices.price(keeper_self and keeper_self._villages_prices, item) or 0
end

-- What the keeper pays for goods taken from `chest`, in emeralds, fractions kept.
function M.worth(goods, keeper_self, chest)
	local value = 0
	for item, count in pairs(goods) do value = value + count * M.unit(keeper_self, chest, item) end
	return value
end

-- The dishes the pantry holds, as {dish = count}; raw food left out.
function M.dish_counts(chests)
	local counts = {}
	for _, item in ipairs(menu_items()) do
		local count = pantry.count(chests, item)
		if count > 0 then counts[item] = count end
	end
	return counts
end

-- Notes its plate cost (dinner.plate_cost, ticket 39b) from what the pantry holds.
function M.price_plate(self, chests)
	local cost = dinner.plate_cost(self, M.dish_counts(chests))
	if cost then self._villages_plate_cost = cost end
	return cost
end

-- What the keeper owes this chest from before.
function M.tab(pos)
	return tonumber(core.get_meta(pos):get_string(TAB)) or 0
end


-- Its purse: up to PURSE from the pantry, and, short there, from its own emeralds (the
-- float, refilled from the pantry on shift), so a pantry with no money left still buys
-- the food the next dinners pay for.
local function take_purse(self, chests)
	for _, chest in ipairs(chests) do
		local want = PURSE - stock.count(self, EMERALD)
		if want <= 0 then break end
		stock.take_from_chest(self, chest, EMERALD, want)
	end
	local short = math.min(PURSE - stock.count(self, EMERALD), possessions.emeralds(self))
	if short > 0 then
		possessions.take(self, EMERALD, short)
		stock.add(self, EMERALD, short)
	end
end

-- Writes off a tab over TAB_CAP, from when it took food it could not pay for.
local function write_off(self, chest)
	local tab = M.tab(chest)
	if tab <= TAB_CAP then return end
	core.get_meta(chest):set_string(TAB, "")
	core.log("action", string.format("[living_villages] keeper %s wrote off %.2f emerald(s) it owed at %s",
		tostring(self._id), tab, core.pos_to_string(chest)))
end

-- Pays for what it took from the chest, and what it owed there, from its purse.
-- Returns what it paid and what it still owes.
function M.pay(self, chest, taken)
	local due = M.tab(chest) + M.worth(taken, self, chest)
	local paid = stock.put_in_chest(self, chest, EMERALD, math.min(math.floor(due + EPSILON), stock.count(self, EMERALD)))
	tally.paid(self, paid)
	local owed = due - paid
	local cap = M.tab_cap()
	if owed > cap then
		core.log("action", string.format("[living_villages] keeper %s forgave %.2f emerald(s) owed at %s",
			tostring(self._id), owed - cap, core.pos_to_string(chest)))
		owed = cap
	end
	if owed < EPSILON then owed = 0 end
	core.get_meta(chest):set_string(TAB, owed > 0 and string.format("%.4f", owed) or "")
	return paid, owed
end

-- The raw potatoes worth fetching: what the raw plates' reserve lacks (ticket 39h).
-- Unlimited with no pantry at hand. It bakes none (ticket 45): with its own baked potatoes
-- at a plate cost of about 0.27 it bid at most twice that for a dish, under the butcher's
-- 0.6 to 0.8, and served nearly every plate itself while the butcher sold 2 dishes in four
-- days (ColonyFood, days 1009 to 1012). Tickets 41 and 44 rationed its baking instead.
function M.potatoes_wanted(self, chests)
	if not chests then return math.huge end
	return math.max((RAW_RESERVE[POTATO] or 0) - pantry.count(chests, POTATO), 0)
end

local function fetch(self, chest)
	write_off(self, chest)
	local room = M.carry(self) - carried(self)
	local purse = stock.count(self, EMERALD)
	local budget = purse - M.tab(chest)
	local taken, short = {}, 0
	local jukebox = keeper.claimed_jukebox(self)
	local chests = jukebox and pantry.chests(jukebox)
	for _, item in ipairs(SUPPLIES) do
		if room <= 0 then break end
		local unit = M.unit(self, chest, item)
		local want = math.min(room, stock.chest_count(chest, item))
		if item == POTATO then
			want = math.min(want, math.max(M.potatoes_wanted(self, chests) - stock.count(self, POTATO), 0))
		end
		local afford = unit > 0 and math.max(math.floor((budget + EPSILON) / unit), 0) or want
		local moved = stock.take_from_chest(self, chest, item, math.min(want, afford))
		if moved > 0 then
			taken[item] = moved
			-- The farmer takes these up as sales at its next visit (farmer.lua), and each costs
			-- what it paid (dinner.note_cost).
			stock.note_chest_sale(chest, item, moved, moved * unit)
			dinner.note_cost(self, item, moved, moved * unit)
		end
		short = short + want - moved
		budget, room = budget - moved * unit, room - moved
	end
	local paid, owed = M.pay(self, chest, taken)
	core.log("action", string.format("[living_villages] keeper %s fetched %d food for the pantry, paying %d emerald(s), owing %.2f",
		tostring(self._id), carried(self), paid, owed))
	if short > 0 then
		core.log("action", string.format("[living_villages] keeper %s left %d food its purse could not pay for",
			tostring(self._id), short))
	end
end

local function deliver(self, jukebox)
	local chests = pantry.chests(jukebox)
	if not chests then return end
	local delivered = 0
	local goods = {EMERALD}
	for _, item in ipairs(SUPPLIES) do goods[#goods + 1] = item end
	for _, item in ipairs(goods) do
		for _, chest in ipairs(chests) do
			local count = stock.count(self, item)
			if count == 0 then break end
			local moved = stock.put_in_chest(self, chest, item, count)
			if item ~= EMERALD then delivered = delivered + moved end
		end
	end
	core.log("action", string.format("[living_villages] keeper %s stocked the pantry with %d food",
		tostring(self._id), delivered))
	M.price_plate(self, chests)
	M.update_wants(self, chests)
end

local function busy(self)
	local walk = self._villages_goto_route
	return self.state == "gowp" or self.following ~= nil or (walk ~= nil and walk.status == "planning")
end

-- Sources each keeper could not reach, by position, until when. Not saved.
local unreachable = setmetatable({}, {__mode = "k"})

local function spot(pos)
	return string.format("%d,%d,%d", math.floor(pos.x + 0.5), math.floor(pos.y + 0.5), math.floor(pos.z + 0.5))
end

local function skipped(self, now)
	return function(pos)
		local list = unreachable[self]
		return list ~= nil and (list[spot(pos)] or 0) > now
	end
end

local function pass_over(self, target, now)
	if not target then return end
	unreachable[self] = unreachable[self] or {}
	unreachable[self][spot(target)] = now + SKIP_SECONDS
end

-- The errand for the walk under way, by keeper: {target, arrive}. Not saved; a keeper
-- reloaded mid-walk starts its errand again.
local errands = setmetatable({}, {__mode = "k"})

local function go(self, target, now, arrive)
	self._villages_supply_target = vector.new(target)
	errands[self] = {target = vector.new(target), arrive = arrive}
	local started = self:gopath(target, function(entity)
		entity._villages_supply_target = nil
		errands[entity] = nil
		local pos = entity.object:get_pos()
		if pos and vector.distance(pos, target) <= REACH then
			arrive(entity)
		else
			pass_over(entity, target, core.get_gametime())
			core.log("action", string.format("[living_villages] keeper %s stopped %s short of %s",
				tostring(entity._id):sub(1, 6), pos and string.format("%.1f", vector.distance(pos, target)) or "?",
				core.pos_to_string(target)))
		end
	end, true)
	if started == false then
		self._villages_supply_target = nil
		self._villages_supply_next = now + RETRY_SECONDS
		pass_over(self, target, now)
		core.log("action", string.format("[living_villages] keeper %s found no way to %s, passing it over for %d s",
			tostring(self._id):sub(1, 6), core.pos_to_string(target), SKIP_SECONDS))
	end
end

-- Errands by taste (ticket 49). The keeper sees every dish it serves (meal.lua's
-- `_villages_served_dishes`), the sum of what its guests ate at the tavern, and each guest
-- picks the dish it ate least of lately (variety.lua): a dish served often is one they
-- tire of. Before fetching bread from a farm it asks whether a dish it wants for the
-- pantry, with a seller heard of, is one its guests are no more tired of than bread
-- (possessions.variety_of); if so it goes for that first: its trade trip (trade_trips.lua,
-- which ranks the dishes by their value, the same taste in it) gets PREFER_SECONDS before
-- a farm fetch starts. Each dish is preferred so once per PREFER_AGAIN, so a trip that
-- keeps failing does not keep it from the farms.
local PREFER_SECONDS = 90
local PREFER_AGAIN = 600

-- The dish it would rather go for than a farm's bread, and the two tastes; or nil.
function M.preferred_dish(self, now)
	local wants = self._villages_dish_wants or {}
	-- Only at an ask it would pay (possessions.assess's dish worth): it set off for the
	-- butcher's dishes asked over its cap, bought nothing and lost its free stage to three
	-- such errands while the farms waited (LongTown, 2026-11-28).
	local plate_cap = dinner.plate(self) * dinner.MARGIN_MAX
	local guests = dinner.guest_cap(self) or math.huge
	local bids = self._villages_dish_bids or {}
	local short = (self._villages_dish_short or 0) > 0
	local taste = possessions.variety_of(self)
	local bread = taste(BREAD)
	local tried = self._villages_preferred or {}
	local best, best_taste
	for _, entry in ipairs(self._villages_market_news or {}) do
		local item = entry.item
		if entry.kind == "has" and entry.who ~= self._id and item ~= BREAD and food.is_prepared(item)
			and ((wants[item] or 0) > 0 or (short and wants[item] == nil)) and (entry.count or 0) > 0
			and (tried[item] or 0) <= now
			and (not entry.price or entry.price <= math.min(math.max(plate_cap, bids[item] or 0), guests)) then
			local t = taste(item)
			if t >= bread and (not best or t > best_taste or (t == best_taste and item < best)) then
				best, best_taste = item, t
			end
		end
	end
	return best, best_taste, bread
end

local function supply(self, jukebox, now)
	if self._villages_supply_target then
		local route, pos = self._villages_goto_route, self.object:get_pos()
		-- The walk ended without arriving, but near enough to reach: do the errand from
		-- here. On Mineclonia a walk arrives only within 0.8 of its final cell, and the
		-- keeper stopped 1.5 and 2.5 from the farm chests and passed both over, every
		-- trip, while its pantry stood empty (thinkpad world, 2026-12-01).
		local errand = errands[self]
		errands[self] = nil
		if errand and pos and vector.equals(errand.target, self._villages_supply_target)
			and vector.distance(pos, errand.target) <= REACH then
			self._villages_supply_target = nil
			core.log("action", string.format("[living_villages] keeper %s stopped %.1f from %s, near enough",
				tostring(self._id):sub(1, 6), vector.distance(pos, errand.target), core.pos_to_string(errand.target)))
			errand.arrive(self)
			return
		end
		-- Too far: try again later.
		core.log("action", string.format("[living_villages] keeper %s gave up walking to %s (%s away, state %s, route %s)",
			tostring(self._id):sub(1, 6), core.pos_to_string(self._villages_supply_target),
			pos and string.format("%.1f", vector.distance(pos, self._villages_supply_target)) or "?", tostring(self.state),
			route and (tostring(route.status) .. "/" .. tostring(route.reason)) or "none"))
		pass_over(self, self._villages_supply_target, now)
		self._villages_supply_target = nil
		self._villages_supply_next = now + RETRY_SECONDS
		return
	end
	if now < (self._villages_supply_next or 0) then return end
	self._villages_supply_next = now + CHECK_SECONDS
	local chests = pantry.chests(jukebox)
	if not chests then return end
	-- Delivered from beside the jukebox, its own post, which it reaches every shift: a
	-- pantry chest behind the bar may have nowhere to stand by it (seed 2007's tavern).
	if carried(self) > 0 then
		return go(self, jukebox, now, function(entity) deliver(entity, jukebox) end)
	end
	if M.meals(chests) >= M.target(self) then return end
	-- What it still wants, with what it bought since the last look (E8).
	M.update_wants(self, chests)
	-- A trade trip under way (ticket 49): no farm fetch to pull it off its walk.
	if self._villages_trade_trip then return end
	local dish, dish_taste, bread_taste = M.preferred_dish(self, now)
	if dish then
		self._villages_preferred = self._villages_preferred or {}
		self._villages_preferred[dish] = now + PREFER_AGAIN
		self._villages_supply_next = now + PREFER_SECONDS
		core.log("action", string.format("[living_villages] keeper %s goes for %s (taste %.2f) before the farms' bread (%.2f)",
			tostring(self._id):sub(1, 6), dish, dish_taste, bread_taste))
		return
	end
	local source = M.source(jukebox, chests, skipped(self, now))
	if not source then
		self._villages_supply_next = now + RETRY_SECONDS
		return
	end
	take_purse(self, chests)
	go(self, source, now, function(entity) fetch(entity, source) end)
end

-- Moves the menu's dishes from its belongings, and its stash, where a porter leaves what
-- it bought (ticket 35), into the pantry. Returns how many.
function M.shelve(self, chests)
	local moved = 0
	local held = possessions.held(self)
	for _, item in ipairs(menu_items()) do
		local count = held[item] or 0
		while count > 0 and pantry.has_room(chests, item, 1) and possessions.take_held(self, item, 1) == 1 do
			pantry.put(chests, item, 1)
			count, moved = count - 1, moved + 1
		end
	end
	if moved > 0 then
		core.log("action", string.format("[living_villages] keeper %s put %d bought dishes in the pantry",
			tostring(self._id):sub(1, 6), moved))
	end
	return moved
end

-- Tops its emeralds up to FLOAT from the pantry and, short there, from its pouch (the
-- purse it set out with, the tavern's money too). Returns how many it took.
-- Ticket 44: a trip that fetched no food left the purse in the pouch, with nothing carried
-- to take it back to the pantry; the pantry held no money to float it, and it bought dishes
-- from its 0 to 6 emeralds while 360 sat in its pouch (ColonyFood, 2026-11-21).
function M.float(self, chests, all)
	-- At market (ticket 51), all the pantry's money: it shops for days.
	local short = all and math.huge or FLOAT - possessions.emeralds(self)
	-- Back from market, what it did not spend over FLOAT goes back in the pantry: the
	-- tavern's money, not its own to spend.
	if self._villages_at_market and short < 0 and self._villages_at_market ~= core.get_day_count() then
		local back = 0
		while back < -short and pantry.has_room(chests, EMERALD, 1) and possessions.take(self, EMERALD, 1) == 1 do
			pantry.put(chests, EMERALD, 1)
			back = back + 1
		end
		self._villages_at_market = nil
		return -back
	end
	local taken = 0
	while taken < short and pantry.take(chests, EMERALD) do taken = taken + 1 end
	local pouch = math.min(short - taken, stock.count(self, EMERALD))
	if pouch > 0 then
		stock.take(self, EMERALD, pouch)
		taken = taken + pouch
	end
	if taken > 0 then possessions.add(self, EMERALD, taken) end
	return taken
end

-- What the pantry keeps: food, and the till's emeralds.
local function pantry_goods(item)
	if item == EMERALD or food.POINTS[item] ~= nil or food.LAST_RESORT[item] ~= nil then return true end
	for _, dish in ipairs(menu_items()) do
		if dish == item then return true end
	end
	return false
end

local function plain(stack)
	if stack:get_wear() > 0 then return false end
	local meta = stack:get_meta()
	return not meta or next(meta:to_table().fields) == nil
end

-- Takes what is not food out of the pantry as its own (ticket 50): a generated tavern's
-- loot, or anything a player left there. Into its stash as it is, else into its belongings
-- if it carries no wear or metadata, else it stays put. Nothing is lost, and the pantry's
-- slots stay for food. Returns how many items it moved.
function M.clear_pantry(self, chests)
	local stash = possessions.claim_stash(self)
	local stash_invs = {}
	for _, half in ipairs(stash and possessions.halves(stash) or {}) do
		stash_invs[#stash_invs + 1] = core.get_meta(half):get_inventory()
	end
	local moved = 0
	for _, pos in ipairs(chests) do
		local inv = core.get_meta(pos):get_inventory()
		for slot, stack in ipairs(inv:get_list("main") or {}) do
			if not stack:is_empty() and not pantry_goods(stack:get_name()) then
				local count = stack:get_count()
				for _, stash_inv in ipairs(stash_invs) do
					if stack:is_empty() then break end
					stack = stash_inv:add_item("main", stack)
				end
				if not stack:is_empty() and plain(stack) then
					possessions.add(self, stack:get_name(), stack:get_count())
					stack:clear()
				end
				moved = moved + count - stack:get_count()
				inv:set_stack("main", slot, stack)
			end
		end
	end
	if moved > 0 then
		core.log("action", string.format("[living_villages] keeper %s took %d non-food item(s) from its pantry",
			tostring(self._id):sub(1, 6), moved))
	end
	return moved
end

-- The keeper eats from its own pantry, free (2026-11-13: behind the bar, it never sat
-- down to dinner and starved all run). Once a day, at or below possessions.EAT_AT, the
-- dishes first, until above it; a starving keeper takes raw food too if there is no dish.
function M.feed_keeper(self, chests)
	local today = core.get_day_count()
	if self._villages_dined_day == today or food.points(self) > possessions.EAT_AT then return {} end
	local eaten = {}
	local function eat_from(items)
		for _, item in ipairs(items) do
			while food.points(self) <= possessions.EAT_AT and pantry.take(chests, item) do
				food.receive(self, item)
				eaten[#eaten + 1] = item
			end
		end
	end
	eat_from(menu_items())
	if food.points(self) <= 0 then eat_from({CARROT, BEETROOT, POTATO}) end
	if #eaten > 0 then
		self._villages_dined_day = today
		core.log("action", string.format("[living_villages] keeper %s ate %d from its pantry",
			tostring(self._id):sub(1, 6), #eaten))
	end
	return eaten
end

local function cook_tick(self, jukebox, now)
	if self.order ~= "work" or now < (self._villages_cook_next or 0) then return end
	self._villages_cook_next = now + COOK_SECONDS
	local chests = pantry.chests(jukebox)
	if chests then
		M.clear_pantry(self, chests)
		M.float(self, chests)
		-- The till over a few days' food goes to the alms fund (tavern_till.lua).
		till.tithe(self, chests, jukebox, core.get_day_count(), FLOAT)
		M.shelve(self, chests)
		M.feed_keeper(self, chests)
		M.price_plate(self, chests)
		-- What it buys for the pantry (possessions.assess).
		M.update_wants(self, chests)
	end
end

-- Each tick of a keeper's do_custom.
function M.step(self, now)
	if not self._villages_keeper or self.child or busy(self) then return end
	local jukebox = keeper.claimed_jukebox(self)
	if not jukebox then return end
	-- Its dinner price for the day, posted at the jukebox (dinner.lua, ticket 21e).
	dinner.settle(self, jukebox, core.get_day_count())
	local stage = common.schedule_stage(nil, self)
	if stage == "staff" then
		cook_tick(self, jukebox, now)
	elseif stage == "free" and market.open(common.is_holiday()) and not self._villages_supply_target
		and carried(self) == 0 then
		-- Market day (ticket 51): round the stalls, not the farms.
		local day = core.get_day_count()
		local chests = pantry.chests(jukebox)
		if self._villages_at_market ~= day and chests then
			self._villages_at_market = day
			M.float(self, chests, true)
			M.update_wants(self, chests)
			core.log("action", string.format("[living_villages] keeper %s goes to market with %d emerald(s), wanting %d dishes",
				tostring(self._id):sub(1, 6), possessions.emeralds(self), self._villages_dish_short or 0))
		end
		-- With no stall showing food, the farms as on any day.
		if not market.step(self, now, day, market.go) then
			supply(self, jukebox, now)
		end
	elseif stage == "free" then
		supply(self, jukebox, now)
	else
		self._villages_supply_target = nil
	end
end

-- Adds the starting stock to a chest the village generator fills, if it is a pantry.
function M.stock_new_pantry(pos)
	local role = roles.of(pos)
	if not role or role.kind ~= "job" or role.name ~= roles.JUKEBOX then return false end
	local chests = {pos}
	for _, entry in ipairs(STARTING_STOCK) do pantry.put(chests, entry[1], entry[2]) end
	core.log("action", "[living_villages] stocked a new tavern pantry at " .. core.pos_to_string(pos))
	return true
end

function M.install(def)
	if not clock.enabled() then return end
	local original = def.do_custom
	def.do_custom = function(self, dtime)
		local result = original(self, dtime)
		if result ~= false then M.step(self, core.get_gametime()) end
		return result
	end
	if settlements and settlements.fill_chest then
		local original_fill = settlements.fill_chest
		settlements.fill_chest = function(pos, ...)
			local result = original_fill(pos, ...)
			M.stock_new_pantry(pos)
			return result
		end
	end
end

return M

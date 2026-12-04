-- What a church's pulpit says about its village (ticket 48, the parish register;
-- docs/villager-economy-design.md). The village is the pulpit's radius, so a hand-built
-- church with a crafted pulpit reports as a generated one does: nothing here reads the
-- village record or needs a Builder. Each pulpit reports on its own radius.
--
-- 48a reads the loaded villagers around the pulpit when a player looks: the day of the
-- week, the people, the trades present and those missing for five stars, idle hands, the
-- food states and the alms fund. 48b adds the emeralds they paid one another today and
-- yesterday (economy_tally.paid) and the latest death (parish_deaths.lua). 48e adds what the
-- village lacks, from the cleric's market news: shortages, and the professions that would
-- make them with none present (economy_report's, which the Builder's bench showed until then). This file is pure: pulpit_menu.lua gathers the villagers
-- and the church and draws the page.
--
-- Five stars needs every profession in COUNTED, which is all of VoxeLibre's but the
-- fisherman. No stock building holds a tool smith's, weapon smith's or mason's jobsite
-- (economy_report.BUILDINGS), so the page names what is missing for a player to place.
-- The keeper, a Builder and an alchemist count by their role, as economy_report.present
-- has them, so a Builder (a mason to vanilla) is not the village's mason, nor an
-- alchemist (a cleric) its cleric.
local core = minetest
local economy_report = dofile(core.get_modpath("living_villages") .. "/economy_report.lua")
local tally = dofile(core.get_modpath("living_villages") .. "/economy_tally.lua")
local trade_names = dofile(core.get_modpath("living_villages") .. "/trade_names.lua")

local COUNTED = {
	"farmer", "shepherd", "fletcher", "librarian", "cartographer", "cleric",
	"armorer", "butcher", "leatherworker", "tool_smith", "weapon_smith", "mason",
}
-- The order the page lists trades in: the counted ones, the fisherman, then the roles.
local ORDER = {}
for _, name in ipairs(COUNTED) do ORDER[#ORDER + 1] = name end
for _, name in ipairs({"fisherman", "keeper", "builder", "alchemist"}) do ORDER[#ORDER + 1] = name end
local NOT_TRADES = {nitwit = true, unemployed = true}
local FOOD_STATES = {"full", "fed", "hungry", "starving"}

local M = {COUNTED = COUNTED, ORDER = ORDER, FOOD_STATES = FOOD_STATES}

-- A villager's trade as the page names it: a child, its role (the keeper, a Builder, an
-- alchemist), else its profession, by our name (trade_names.lua).
function M.trade_of(villager)
	if villager.child then return "child" end
	return (villager._villages_keeper and "keeper") or (villager._villages_builder and "builder")
		or (villager._villages_alchemist and "alchemist")
		or (villager._profession and trade_names.ours(villager._profession)) or "villager"
end

-- {name, count} for each trade present, in ORDER, then any other, by name.
function M.trades(present)
	local list, listed = {}, {}
	for _, name in ipairs(ORDER) do
		if present[name] then
			list[#list + 1] = {name = name, count = present[name]}
			listed[name] = true
		end
	end
	local others = {}
	for name, count in pairs(present) do
		if not listed[name] and not NOT_TRADES[name] then others[#others + 1] = {name = name, count = count} end
	end
	table.sort(others, function(a, b) return a.name < b.name end)
	for _, entry in ipairs(others) do list[#list + 1] = entry end
	return list
end

-- The COUNTED professions with none present, in order.
function M.missing(present)
	local list = {}
	for _, name in ipairs(COUNTED) do
		if not present[name] then list[#list + 1] = name end
	end
	return list
end

-- What the village lacks, from the cleric's news as the bench had it from its Builder's
-- (ticket 48e): {shortages, gaps} (economy_report), or nil with no news.
function M.needs(heard, present)
	if not heard then return nil end
	local shortages = economy_report.shortages(heard)
	return {shortages = shortages, gaps = economy_report.gaps(shortages, present)}
end

-- The emeralds `villagers` paid other villagers in trade on `day` (economy_tally.paid).
function M.paid(villagers, day)
	local total = 0
	for _, villager in ipairs(villagers) do
		local _, _, money = tally.on(villager, day)
		total = total + (money and money.paid or 0)
	end
	return total
end

-- The report. `adults` and `children` are the villagers around the pulpit; `opts`:
--   day, weekday (index), weekday_name,
--   state(villager): its food state (food.state),
--   economy: whether the village economy is on,
--   church: {claimed = whether a cleric holds the pulpit, here = that cleric is loaded,
--            fund, target (nil before its first service)},
--   death: the latest death within the radius (parish_deaths.latest), or nil,
--   tavern: {keepers, diners (meals served last evening), price (posted dinner)} (48c),
--   dinner_ref: the villagers' mean reference price for a dinner, for the rating (48d),
--   heard: the cleric's market news, own and hearsay, or nil with no cleric loaded (48e).
function M.build(adults, children, opts)
	local present = economy_report.present(adults)
	local idle = economy_report.idle(adults, opts.day)
	local labouring = 0
	for _, entry in ipairs(idle) do
		if entry.activity then labouring = labouring + 1 end
	end
	local food = {}
	for _, state in ipairs(FOOD_STATES) do food[state] = 0 end
	for _, villager in ipairs(adults) do
		local state = opts.state(villager)
		food[state] = (food[state] or 0) + 1
	end
	return {
		day = opts.day, weekday = opts.weekday, weekday_name = opts.weekday_name,
		adults = #adults, children = #children,
		trades = M.trades(present), missing = M.missing(present),
		idle = #idle, labouring = labouring,
		food = food,
		paid_today = M.paid(adults, opts.day), paid_yesterday = M.paid(adults, opts.day - 1),
		death = opts.death,
		keepers = opts.tavern and opts.tavern.keepers or 0,
		diners = opts.tavern and opts.tavern.diners or 0,
		dinner_price = opts.tavern and opts.tavern.price,
		dinner_ref = opts.dinner_ref,
		needs = M.needs(opts.heard, present),
		economy = opts.economy,
		church = opts.church or {},
	}
end

return M

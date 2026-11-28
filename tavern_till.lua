-- The tavern's till: what the pantry holds over a few days' food goes to the alms fund.
--
-- A dinner is priced at its plate cost times a margin of at least 1 (dinner.lua), so every
-- evening leaves a profit in the pantry, and the keeper spends it only on dishes and the odd
-- comfort. In LongTown (2026-11-28) its money grew from about 690 emeralds (9% of the
-- village's) on day 1 to about 2,200 (28%) by day 30. Guests got poorer, the most they would
-- pay for a dinner fell from 28 to 13, and bread was left in the pantry while the starving
-- were turned away. The keeper works through the holiday, so it never stood in the
-- congregation to give at the service (alms.lua).
--
-- Once a day on its shift (keeper_supply.lua), the till is the pantry's emeralds and the
-- keeper's own. Its cap is the keeper's FLOAT and TILL_DAYS of the evening's demand at the
-- plate cost (dinner.demand, dinner.plate). What the till holds over the cap is taken from
-- the pantry, then from the keeper's own emeralds over `float` (on market day it carries
-- all the pantry's money: the first till found the pantry empty and gave nothing), and
-- given to a cleric with a claimed pulpit within CLERIC_REACH of the jukebox, as a
-- donation (alms.receive): the cleric keeps its share, and the fund over its target goes
-- out at the next service, poorest first. With no such cleric loaded, the till keeps it.
local core = minetest
local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")
local pantry = dofile(core.get_modpath("living_villages") .. "/tavern_pantry.lua")
local dinner = dofile(core.get_modpath("living_villages") .. "/dinner.lua")
local cleric = dofile(core.get_modpath("living_villages") .. "/cleric.lua")
local alms = dofile(core.get_modpath("living_villages") .. "/alms.lua")

local VILLAGER = "mobs_mc:villager"
local EMERALD = pantry.EMERALD
local TILL_DAYS = 5
local CLERIC_REACH = 96

local M = {TILL_DAYS = TILL_DAYS, CLERIC_REACH = CLERIC_REACH}

-- What the till may hold: `float` and TILL_DAYS of demand at the plate cost.
function M.cap(keeper, float)
	return float + TILL_DAYS * dinner.demand(keeper) * dinner.plate(keeper)
end

-- What the till holds over its cap, in whole emeralds (0 for none).
function M.excess(keeper, chests, float)
	local till = pantry.count(chests, EMERALD) + possessions.emeralds(keeper)
	return math.max(math.floor(till - M.cap(keeper, float)), 0)
end

-- A cleric with a claimed pulpit within CLERIC_REACH of `pos`; not an alchemist.
function M.cleric_near(pos)
	for _, object in ipairs(core.get_objects_inside_radius(pos, CLERIC_REACH)) do
		local e = object:get_luaentity()
		if e and e.name == VILLAGER and e._profession == "cleric" and not e.child and not e._villages_alchemist
			and cleric.claimed_pulpit(e) then
			return e
		end
	end
	return nil
end

-- Gives the excess to the alms fund, once a day. Returns what it gave.
function M.tithe(keeper, chests, jukebox, day, float)
	if keeper._villages_tithe_day == day then return 0 end
	local excess = M.excess(keeper, chests, float)
	if excess == 0 then
		keeper._villages_tithe_day = day
		return 0
	end
	local priest = M.cleric_near(jukebox)
	if not priest then return 0 end
	keeper._villages_tithe_day = day
	local gift = 0
	while gift < excess and pantry.take(chests, EMERALD) do gift = gift + 1 end
	local own = math.min(excess - gift, math.max(math.floor(possessions.emeralds(keeper) - float), 0))
	if own > 0 then gift = gift + possessions.take(keeper, EMERALD, own) end
	if gift == 0 then return 0 end
	alms.receive(priest, gift, "the tavern of keeper " .. tostring(keeper._id):sub(1, 6))
	return gift
end

return M

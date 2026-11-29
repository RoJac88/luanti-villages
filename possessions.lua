-- What a villager owns (docs/villager-economy-design.md, ticket 2): its belongings, carried
-- with it, and its stash, a chest by its bed.
--
-- Belongings (`_villages_belongings`, item name to count) are kept apart from the work
-- pouch (`_villages_farm_pouch`, farm_stock.lua). The farmer, the Builder and the keeper
-- treat the pouch as goods for their job: they empty it into work chests, wait for it to
-- be empty, drop it when the job goes. A villager's emeralds and its own things must
-- survive all of that. Both drop where the villager dies.
--
-- Emeralds: 3 to 6 when a villager is first seen as an adult. A kit: the goods of its
-- profession (KITS), the first time it has one, once in its life, so taking a job away
-- and back cannot mint more.
--
-- The stash is the chest nearest its bed, within living_villages_stash_radius (8), that
-- no one else holds. A claim is written in the chest's meta: `villages_owner` (the
-- villager's _id) and `villages_owner_bed` (the bed it was claimed from). It belongs to
-- the bed, so a villager who takes a bed whose owner is gone (the bed names someone
-- else, or no one) takes the chest with what is in it. Work chests are never stashes:
-- the tavern's pantry (by a jukebox), a farm's chest (beside a composter), a Builder's
-- (by its bench). farm_stock.find_chests leaves stashes out, so farmers, Builders and
-- keepers never take from one.
--
-- It eats what it owns (ticket 4), once a day: dinner is at the tavern (meal.lua, which
-- marks the day in `_villages_dined_day`), and one that did not dine there (no tavern in
-- reach, nothing in its pantry, no money) eats its own prepared food (food.is_prepared)
-- in the home stage that follows, at or below EAT_AT points, until above it. Between
-- dinners it eats only when starving, but then anything it has, raw food too, until full
-- (food.FULL): eating only until hungry no more left it a dinner short for good
-- (2026-11-16, see meal.lua's seconds). It takes the best food in its belongings, then in
-- its stash if it stands within STASH_REACH of it. An adult never fed
-- (`_villages_food` unset, never 0 once set) starts at EAT_AT points: fed, not full.
-- Otherwise a new village starts out starving, crafting nothing and restocking nothing
-- (production.lua).
--
-- A starving villager walks slower (STARVING_SPEED of its speed, kept in
-- `_villages_slowed` until it eats) and stops work early (`_villages_starving`, which
-- common.lua's schedule reads).
--
-- Food it owns, in points (belongings and stash), is what makes a villager a parent
-- (births.lua): at least PARENT_FOOD each, a sign of a village that eats well. A birth
-- takes none of it.
local core = minetest
local clock = dofile(core.get_modpath("living_villages") .. "/economy_clock.lua")
local stock = dofile(core.get_modpath("living_villages") .. "/farm_stock.lua")
local ledger = dofile(core.get_modpath("living_villages") .. "/ledger.lua")
local food = dofile(core.get_modpath("living_villages") .. "/food.lua")
local wants = dofile(core.get_modpath("living_villages") .. "/wants.lua")
local comforts = dofile(core.get_modpath("living_villages") .. "/comforts.lua")
local tally = dofile(core.get_modpath("living_villages") .. "/economy_tally.lua")
local asks = dofile(core.get_modpath("living_villages") .. "/asks.lua")
local dinner = dofile(core.get_modpath("living_villages") .. "/dinner.lua")
local goods = dofile(core.get_modpath("living_villages") .. "/goods.lua")
local alchemist = dofile(core.get_modpath("living_villages") .. "/alchemist.lua")
local prices = dofile(core.get_modpath("living_villages") .. "/prices.lua")
local recipes = dofile(core.get_modpath("living_villages") .. "/recipes.lua")
local commission = dofile(core.get_modpath("living_villages") .. "/commission.lua")
local variety = dofile(core.get_modpath("living_villages") .. "/variety.lua")
local premium = dofile(core.get_modpath("living_villages") .. "/premium.lua")

local DEFAULT_STASH_RADIUS = 8
local STASH_HEIGHT = 3
local CLAIM_SECONDS = 60
local STACK = 64
-- What share of a labour plan's input cap it is worth at least while short (ticket 23d).
local PLAN_SHARE = 0.5
local OWNER, OWNER_BED = "villages_owner", "villages_owner_bed"
local EMERALD = "mcl_core:emerald"
-- herd.lua's HERD_WHEAT, held by a leatherworker for breeding (ticket 11e).
local HERD_WHEAT_ITEM, HERD_WHEAT = "mcl_farming:wheat_item", 8
-- coop.lua's COOP_SEEDS, held by a butcher for breeding its chickens (ticket 24).
local COOP_SEEDS_ITEM, COOP_SEEDS = "mcl_farming:wheat_seeds", 4
-- market_stall.lua's banner and BANNER_DAYS (ticket 12): a stall keeper wants a banner.
local BANNER, BANNER_DAYS = "mcl_banners:banner_item_white", 3
-- How long a good nothing here makes counts as about once heard offered (ticket 39e):
-- keeper.lua's KNOWN_DAYS for dishes.
local OFFERED_DAYS = 7
-- Work chests, and how near their node they are.
local PANTRY_RADIUS = 6
local WORKSHOP_RADIUS = 6
local JUKEBOX = "mcl_jukebox:jukebox"
local BENCH = "living_villages:builder_block"
local COMPOSTERS = {"mcl_composters:composter", "mcl_composters:composter_ready"}
for level = 1, 7 do COMPOSTERS[#COMPOSTERS + 1] = "mcl_composters:composter_" .. level end
-- It eats at or below this many points, one item at a time, best first.
local EAT_AT = food.FULL - food.HUNGRY
local STASH_REACH = 4
-- Of a good it sells, the most it keeps on itself for a sale in person (M.stash_spare).
local CARRY = 8
-- Free slots stash_spare leaves in a stash; food it makes may take all but FOOD_FREE_SLOTS
-- of them (ticket 47b).
local STASH_FREE_SLOTS, FOOD_FREE_SLOTS = 3, 2
-- Goods with no price a villager keeps only so many of, belongings and stash together: its
-- stash sheds the rest (ticket 47a). The butcher's eggs, coop.lua's EGG_KEEP: it throws
-- them to grow its flock, and nobody buys them.
local SHED = {["mcl_throwing:egg"] = 16}
-- How often it looks at its food: the home stage after dinner is a game hour, 50 s.
local EAT_CHECK_SECONDS = 10
local STARVING_SPEED = 0.7
-- Food points each parent must own: two days of food.
local PARENT_FOOD = 8
local DOUBLE_HALVES = {["mcl_chests:chest_left"] = true, ["mcl_chests:chest_right"] = true,
	["mcl_chests:trapped_chest_left"] = true, ["mcl_chests:trapped_chest_right"] = true,
	["mcl_chests:trapped_chest_on_left"] = true, ["mcl_chests:trapped_chest_on_right"] = true}
-- What may be a stash: any chest, trapped ones too (open, a trapped chest is swapped for its
-- `_on` node, meta and all). A player left emeralds in a trapped chest by a villager's
-- bed to give it money and nothing came of it (ColonyFood, 2026-11-15, ticket 21a).
local STASH_NODES = {}
for _, name in ipairs(stock.CHEST_NODES) do STASH_NODES[#STASH_NODES + 1] = name end
for _, suffix in ipairs({"", "_small", "_left", "_right", "_on", "_on_small", "_on_left", "_on_right"}) do
	STASH_NODES[#STASH_NODES + 1] = "mcl_chests:trapped_chest" .. suffix
end
local IS_STASH_NODE = {}
for _, name in ipairs(STASH_NODES) do IS_STASH_NODE[name] = true end

-- What a profession starts with: a little of what it works with, from its trade table's
-- side of things, enough for a crafting profession (recipes.lua) to make its first goods.
-- Professions not here start with emeralds only.
local KITS = {
	farmer = {{"mcl_farming:bread", 3}, {"mcl_farming:wheat_seeds", 8}},
	fisherman = {{"mcl_fishing:fish_raw", 4}},
	shepherd = {{"mcl_wool:white", 4}},
	fletcher = {{"mcl_core:stick", 16}, {"mcl_core:flint", 4}, {"mcl_mobitems:feather", 4}},
	librarian = {{"mcl_core:paper", 8}, {"mcl_mobitems:leather", 2}},
	cartographer = {{"mcl_core:paper", 8}},
	armorer = {{"mcl_core:iron_ingot", 4}, {"mcl_core:coal_lump", 4}},
	weapon_smith = {{"mcl_core:iron_ingot", 3}, {"mcl_core:coal_lump", 4}, {"mcl_core:stick", 2}},
	tool_smith = {{"mcl_core:iron_ingot", 2}, {"mcl_core:coal_lump", 4}, {"mcl_core:stick", 4}, {"mcl_core:cobble", 6}},
	leatherworker = {{"mcl_mobitems:leather", 4}},
	butcher = {{"mcl_mobitems:porkchop", 4}, {"mcl_core:coal_lump", 4}},
	cleric = {{"mcl_potions:glass_bottle", 4}},
	mason = {{"mcl_core:clay_lump", 8}, {"mcl_core:stone", 8}},
}

local M = {
	KITS = KITS, EMERALD = EMERALD, OWNER = OWNER, OWNER_BED = OWNER_BED, CLAIM_SECONDS = CLAIM_SECONDS, EAT_AT = EAT_AT,
	STARVING_SPEED = STARVING_SPEED, PARENT_FOOD = PARENT_FOOD,
}

-- Belongings.

local function belongings(self)
	self._villages_belongings = self._villages_belongings or {}
	return self._villages_belongings
end

function M.count(self, name)
	local held = self._villages_belongings
	return held and held[name] or 0
end

function M.total(self)
	local total = 0
	for _, count in pairs(self._villages_belongings or {}) do total = total + count end
	return total
end

function M.add(self, name, count)
	local held = belongings(self)
	held[name] = (held[name] or 0) + (count or 1)
end

-- Takes up to count. Returns how many.
function M.take(self, name, count)
	local held = self._villages_belongings
	local have = held and held[name] or 0
	local taken = math.min(have, count or 1)
	if taken <= 0 then return 0 end
	held[name] = have - taken > 0 and have - taken or nil
	if not next(held) then self._villages_belongings = nil end
	return taken
end

-- {item = count} of its belongings that are another's: a commission's output (ticket
-- 26b), and what a porter carries to its client.
function M.owed(self)
	local owed = {}
	local c = commission.of(self)
	if c then owed[c.item] = (owed[c.item] or 0) + c.count end
	local trip = self._villages_trade_trip
	if trip and trip.client and trip.item and (trip.bought or 0) > 0 then
		owed[trip.item] = (owed[trip.item] or 0) + trip.bought
	end
	return owed
end

-- M.take, of what is its own: never what it owes (M.owed). In ColonyFood (2026-11-20)
-- a porter enjoyed the barrel it had just made for its client, and delivered nothing.
function M.take_own(self, name, count)
	local own = M.count(self, name) - (M.owed(self)[name] or 0)
	return M.take(self, name, math.min(count or 1, math.max(own, 0)))
end

function M.emeralds(self)
	return M.count(self, EMERALD)
end

function M.drop_all(self, pos)
	local held = self._villages_belongings
	if not held or not pos then return end
	self._villages_belongings = nil
	for name, count in pairs(held) do
		while count > 0 do
			local stack = math.min(count, STACK)
			core.add_item(pos, name .. " " .. stack)
			count = count - stack
		end
	end
end

-- A number from 0 to n - 1 that is always the same for this villager.
local function roll(self, n)
	local sum = 0
	for i = 1, #tostring(self._id) do sum = sum + tostring(self._id):byte(i) * i end
	return sum % n
end

-- Emeralds when first seen as an adult; a kit the first time it has a profession that has one.
-- One endowed before prices scaled (`_villages_emerald_scale` unset) has its emeralds
-- multiplied up to ledger.SCALE once.
function M.endow(self)
	if self.child or not self._id then return false end
	local given = false
	if not self._villages_endowed then
		M.add(self, EMERALD, (3 + roll(self, 4)) * ledger.SCALE)
		self._villages_endowed, self._villages_emerald_scale = true, ledger.SCALE
		given = true
	elseif self._villages_emerald_scale ~= ledger.SCALE then
		-- Endowed at vanilla's prices (before ticket 11h): its emeralds scale once.
		local held = M.emeralds(self)
		if held > 0 then M.add(self, EMERALD, held * (ledger.SCALE / (self._villages_emerald_scale or 1) - 1)) end
		self._villages_emerald_scale = ledger.SCALE
		given = true
	end
	local kit = KITS[self._profession]
	if kit and not self._villages_kit then
		for _, entry in ipairs(kit) do M.add(self, entry[1], entry[2]) end
		self._villages_kit = self._profession
		given = true
	end
	if given then
		core.log("action", string.format("[living_villages] villager %s (%s) now owns %s",
			tostring(self._id), tostring(self._profession), M.status(self)))
	end
	return given
end

-- The stash.

local function stash_radius()
	local value = core.settings and tonumber(core.settings:get("living_villages_stash_radius"))
	return value or DEFAULT_STASH_RADIUS
end

local function near(pos, radius, names)
	return #core.find_nodes_in_area(
		{x = pos.x - radius, y = pos.y - radius, z = pos.z - radius},
		{x = pos.x + radius, y = pos.y + radius, z = pos.z + radius}, names) > 0
end

-- The tavern's pantry or a farm's chest: whatever emeralds are in it are its keeper's
-- or its farmer's (dinner money, pay for food), never a Builder's purse or a rent drop.
function M.is_food_chest(pos)
	return near(pos, PANTRY_RADIUS, {JUKEBOX}) or near(pos, 1, COMPOSTERS)
end

-- A chest that does a job: the tavern's pantry, a farm's chest, a Builder's.
function M.is_work_chest(pos)
	return near(pos, PANTRY_RADIUS, {JUKEBOX}) or near(pos, 1, COMPOSTERS) or near(pos, WORKSHOP_RADIUS, {BENCH})
end

-- Whether the villager the chest names still holds the bed it was claimed from.
local function holder_present(meta)
	local owner = meta:get_string(OWNER)
	if owner == "" then return false end
	local bed = core.string_to_pos(meta:get_string(OWNER_BED))
	return bed ~= nil and core.get_meta(bed):get_string("villager") == owner
end

-- The chest and, if it is half of a double chest, its other half.
local function halves(pos)
	local found = {pos}
	local node = core.get_node_or_nil(pos)
	if node and DOUBLE_HALVES[node.name] then
		for _, other in ipairs(core.find_nodes_in_area(vector.subtract(pos, 1), vector.add(pos, 1), STASH_NODES)) do
			if vector.distance(other, pos) == 1 then
				local other_node = core.get_node_or_nil(other)
				if other_node and DOUBLE_HALVES[other_node.name] then table.insert(found, other) end
			end
		end
	end
	return found
end

M.halves = halves

-- What a claimed stash says when pointed at (ticket 21a), so a player can tell whose it is
-- and leave it emeralds: "Stash of the farmer 84ebb7".
local function stash_label(self)
	local role = self._villages_keeper and "keeper" or self._villages_builder and "Builder"
		or self._villages_alchemist and "alchemist" or tostring(self._profession or "villager")
	return string.format("Stash of the %s %s", role:gsub("_", " "), tostring(self._id):sub(1, 6))
end

local function set_owner(pos, id, bed, label)
	for _, half in ipairs(halves(pos)) do
		local meta = core.get_meta(half)
		meta:set_string(OWNER, id or "")
		meta:set_string(OWNER_BED, bed and core.pos_to_string(bed) or "")
		meta:set_string("infotext", id and label or "")
	end
end

-- Keeps the stash's label up to date with its owner's job.
local function relabel(pos, self)
	local label = stash_label(self)
	if core.get_meta(pos):get_string("infotext") ~= label then
		for _, half in ipairs(halves(pos)) do core.get_meta(half):set_string("infotext", label) end
	end
end

local function owned_by(pos, self)
	local node = core.get_node_or_nil(pos)
	if not node then return false end
	return IS_STASH_NODE[node.name] == true and core.get_meta(pos):get_string(OWNER) == self._id
end

-- The villager's stash, claiming one if it has none or its bed moved. Nil without a bed.
function M.claim_stash(self)
	local bed = self._bed
	if self.child or not self._id or not bed then return nil end
	local radius = stash_radius()
	local current = self._villages_stash
	if current and owned_by(current, self) and vector.distance(current, bed) <= radius * 2 then
		local claimed_from = core.string_to_pos(core.get_meta(current):get_string(OWNER_BED))
		if claimed_from and vector.equals(claimed_from, bed) then
			relabel(current, self)
			return current
		end
	end
	if current and owned_by(current, self) then set_owner(current, nil, nil) end
	self._villages_stash = nil
	local chests = core.find_nodes_in_area(
		{x = bed.x - radius, y = bed.y - STASH_HEIGHT, z = bed.z - radius},
		{x = bed.x + radius, y = bed.y + STASH_HEIGHT, z = bed.z + radius}, STASH_NODES)
	table.sort(chests, function(a, b) return vector.distance(a, bed) < vector.distance(b, bed) end)
	for _, pos in ipairs(chests) do
		local meta = core.get_meta(pos)
		local owner = meta:get_string(OWNER)
		if not core.is_protected(pos, "") and meta:get_inventory():get_size("main") > 0
			and not M.is_work_chest(pos)
			and (owner == "" or owner == self._id or not holder_present(meta)) then
			if owner ~= "" and owner ~= self._id then
				core.log("action", string.format("[living_villages] villager %s inherits the stash at %s from %s",
					tostring(self._id), core.pos_to_string(pos), owner))
			elseif owner == "" then
				core.log("action", string.format("[living_villages] villager %s claims the stash at %s",
					tostring(self._id), core.pos_to_string(pos)))
			end
			set_owner(pos, self._id, bed, stash_label(self))
			self._villages_stash = vector.new(pos)
			return pos
		end
	end
	return nil
end

-- Foods, most points first.
local FOODS_BY_POINTS = {}
for item in pairs(food.POINTS) do FOODS_BY_POINTS[#FOODS_BY_POINTS + 1] = item end
table.sort(FOODS_BY_POINTS, function(a, b)
	if food.POINTS[a] ~= food.POINTS[b] then return food.POINTS[a] > food.POINTS[b] end
	return a < b
end)
-- The last resorts (food.LAST_RESORT) after every food: a starving villager eats them only
-- once it has nothing else.
local last_resorts = {}
for item in pairs(food.LAST_RESORT) do last_resorts[#last_resorts + 1] = item end
table.sort(last_resorts)
for _, item in ipairs(last_resorts) do FOODS_BY_POINTS[#FOODS_BY_POINTS + 1] = item end
M.FOODS_BY_POINTS = FOODS_BY_POINTS

-- Food points in its belongings.
function M.food_carried(self)
	local total = 0
	for item, points in pairs(food.POINTS) do total = total + M.count(self, item) * points end
	return total
end

-- The foods `allowed`, most points for what it is tired of first (ticket 34), then as
-- FOODS_BY_POINTS: a last resort, with no points, after every food.
function M.by_taste(self, allowed)
	local factor = M.variety_of(self)
	local list, score, rank = {}, {}, {}
	for i, item in ipairs(FOODS_BY_POINTS) do
		if allowed(item) then
			list[#list + 1] = item
			score[item], rank[item] = (food.POINTS[item] or 0) * factor(item), i
		end
	end
	table.sort(list, function(a, b)
		if math.abs(score[a] - score[b]) > 1e-9 then return score[a] > score[b] end
		return rank[a] < rank[b]
	end)
	return list
end

local function stash_food(self, allowed)
	local stash = self._villages_stash
	local pos = self.object and self.object:get_pos()
	if not stash or not pos or vector.distance(pos, stash) > STASH_REACH or not owned_by(stash, self) then return nil end
	for _, item in ipairs(M.by_taste(self, allowed)) do
		do
			for _, half in ipairs(halves(stash)) do
				local inv = core.get_meta(half):get_inventory()
				if inv:remove_item("main", item .. " 1"):get_count() == 1 then return item end
			end
		end
	end
	return nil
end

-- Emeralds in its stash go into its belongings when it stands within STASH_REACH of it. A
-- porter leaves what is left of its client's purse there (trade_trips.lua), and nothing
-- took it out again: 495 of a farmer's emeralds sat in its chest, out of its budget and
-- its donations (ColonyFood, 2026-11-14). It also collects them when it gets up, from
-- anywhere within reach of its bed (`reach`, M.step), so a gift a player leaves in its
-- stash reaches it within a day (ticket 21a). Returns how many it took.
function M.collect_stash_emeralds(self, reach)
	local stash = self._villages_stash
	local pos = self.object and self.object:get_pos()
	if not stash or not pos or vector.distance(pos, stash) > (reach or STASH_REACH) or not owned_by(stash, self) then
		return 0
	end
	local taken = 0
	for _, half in ipairs(halves(stash)) do
		local inv = core.get_meta(half):get_inventory()
		local here = 0
		for _, item in ipairs(inv:get_list("main") or {}) do
			if item:get_name() == EMERALD then here = here + item:get_count() end
		end
		if here > 0 then taken = taken + inv:remove_item("main", EMERALD .. " " .. here):get_count() end
	end
	if taken > 0 then
		M.add(self, EMERALD, taken)
		M.earn(self, taken)
		core.log("action", string.format("[living_villages] villager %s collected %d emerald(s) from its stash at %s",
			tostring(self._id):sub(1, 6), taken, core.pos_to_string(stash)))
	end
	return taken
end

-- Spare goods go into its stash when it stands within `reach` of it (STASH_REACH, or near
-- its bed as it gets up, M.step), so a buyer who finds it away from home can still buy:
-- a stash only ever held what was put in it, and villagers put in emeralds and food,
-- never their goods. The alchemist carried 228 spare nuggets while three of seven trips
-- for them found it out and its stash empty, a commission among them (ColonyFood,
-- 2026-11-19). Of each good's surplus it keeps half on itself, at most CARRY, for sales in
-- person (exchange.lua sells from belongings); food stays with it (it eats from its
-- belongings first), but for food it makes (ticket 46a: the butcher's dishes, a farmer's
-- bread), and so does a peddler's stock, its trade being to carry it. What
-- the chest has no room for stays carried. Returns how many it put in. First its stash
-- sheds what SHED keeps it from holding (ticket 47a).
-- How many of the item stash_spare may put in the stash: the room on its stacks of it,
-- plus whole stacks in the free slots beyond STASH_FREE_SLOTS, kept for what a porter, a
-- commission or a purchase brings. In ColonyFood (2026-11-19) a leatherworker's stash
-- filled with 576 logs and charcoal, and a commissioned armor stand found no room.
local function stash_room(stash, item, keep_free)
	local def = core.registered_items and core.registered_items[item]
	local max = def and def.stack_max or 64
	local free, partial = 0, 0
	for _, half in ipairs(halves(stash)) do
		local inv = core.get_meta(half):get_inventory()
		local list = inv:get_list("main") or {}
		local used = 0
		for _, stack in ipairs(list) do
			if not stack:is_empty() then
				used = used + 1
				if stack:get_name() == item then partial = partial + math.max(max - stack:get_count(), 0) end
			end
		end
		free = free + math.max((inv:get_size("main") or 0) - used, 0)
	end
	return partial + math.max(free - (keep_free or STASH_FREE_SLOTS), 0) * max
end

-- Ticket 47a: takes out of the stash what SHED keeps it from holding, and discards it.
-- The butcher's chest held 12 stacks of eggs and 7 of feathers in 24 of its 27 slots,
-- so none of its dishes fitted, and 312 of 397 trips for them found it empty
-- (ColonyFood, 2026-11-22). Returns how many it discarded.
local function shed(self, stash)
	local gone = 0
	for item, keep in pairs(SHED) do
		local stashed = 0
		for _, half in ipairs(halves(stash)) do
			for _, stack in ipairs(core.get_meta(half):get_inventory():get_list("main") or {}) do
				if stack:get_name() == item then stashed = stashed + stack:get_count() end
			end
		end
		local excess = math.min(M.count(self, item) + stashed - keep, stashed)
		local left = excess
		for _, half in ipairs(halves(stash)) do
			if left <= 0 then break end
			left = left - core.get_meta(half):get_inventory():remove_item("main", item .. " " .. left):get_count()
		end
		if excess > 0 then
			gone = gone + excess - left
			core.log("action", string.format("[living_villages] villager %s discarded %d %s from its stash at %s",
				tostring(self._id):sub(1, 6), excess - left, item, core.pos_to_string(stash)))
		end
	end
	return gone
end
M.SHED = SHED

function M.stash_spare(self, reach, view)
	local stash = self._villages_stash
	local pos = self.object and self.object:get_pos()
	if not stash or not pos or vector.distance(pos, stash) > (reach or STASH_REACH) or not owned_by(stash, self) then
		return 0
	end
	shed(self, stash)
	local labour = self._villages_labour
	local day = core.get_day_count and core.get_day_count() or 0
	if labour and labour.day == day and labour.activity == "peddler" then return 0 end
	view = view or M.assess(self)
	local owed = M.owed(self)
	local put = 0
	-- Ticket 46a: the food its recipes make goes in too. The butcher carried its dishes,
	-- and 25 of 36 trips for them found it out and its stash empty, the keeper's among
	-- them, while it held 16 cooked beef (ColonyFood, 2026-11-22).
	local makes = {}
	for _, recipe in ipairs(M.recipes_of(self) or {}) do makes[recipe.makes] = true end
	local items = {}
	for item in pairs(view.surplus or {}) do items[#items + 1] = item end
	table.sort(items)
	for _, item in ipairs(items) do
		local spare = math.floor(view.surplus[item])
		local carried = M.count(self, item)
		local move = math.min(carried - (owed[item] or 0), spare) - math.min(CARRY, math.ceil(spare / 2))
		-- Food it makes may take a slot kept for deliveries (ticket 47b): its dishes reach
		-- the stash whatever else fills it.
		if move > 0 then move = math.min(move, stash_room(stash, item, makes[item] and FOOD_FREE_SLOTS)) end
		if item ~= EMERALD and (not food.POINTS[item] or makes[item]) and move > 0 then
			local left = move
			for _, half in ipairs(halves(stash)) do
				if left <= 0 then break end
				left = core.get_meta(half):get_inventory():add_item("main", item .. " " .. left):get_count()
			end
			local moved = move - left
			if moved > 0 then
				M.take(self, item, moved)
				put = put + moved
				core.log("action", string.format("[living_villages] villager %s left %d %s in its stash at %s, keeps %d",
					tostring(self._id):sub(1, 6), moved, item, core.pos_to_string(stash), carried - moved))
			end
		end
	end
	return put
end

-- The villager's stage of the day; common.lua's, loaded when first asked (a test may set it).
function M.stage_of(self)
	M.common = M.common or dofile(core.get_modpath("living_villages") .. "/common.lua")
	return M.common.schedule_stage(nil, self)
end

local function today()
	return core.get_day_count and core.get_day_count() or 0
end

-- Whether it may eat now: "starving" (anything, up to food.FULL), "dinner" (its own
-- prepared food in the home stage after a dinner it did not have at the tavern, up to
-- above EAT_AT), or nil.
function M.meal_now(self)
	if self.child or self._villages_sleeping then return nil end
	local points = food.points(self)
	if points <= 0 then return "starving" end
	if points <= EAT_AT and self._villages_dined_day ~= today() and M.stage_of(self) == "home" then return "dinner" end
	return nil
end

-- Eats from its belongings, then its stash, as meal_now allows (or `meal`, the same
-- kinds). Returns what it ate.
function M.eat(self, meal)
	meal = meal or M.meal_now(self)
	if not meal or self.child or self._villages_sleeping then return {} end
	local allowed = meal == "dinner" and food.is_prepared
		or function(item) return food.POINTS[item] ~= nil or food.LAST_RESORT[item] ~= nil end
	local function more()
		if meal == "dinner" then return food.points(self) <= EAT_AT end
		return food.points(self) < food.FULL
	end
	local eaten = {}
	while more() do
		local item
		for _, candidate in ipairs(M.by_taste(self, allowed)) do
			if M.take(self, candidate, 1) == 1 then item = candidate break end
		end
		item = item or stash_food(self, allowed)
		if not item then break end
		food.receive(self, item)
		eaten[#eaten + 1] = item
		tally.note(self, nil, {[item] = 1})
	end
	if meal == "dinner" and #eaten > 0 then self._villages_dined_day = today() end
	if #eaten > 0 and self.object and core.sound_play then
		core.sound_play("mcl_hunger_bite", {max_hear_distance = 12, gain = 0.33, object = self.object}, true)
	end
	return eaten
end

-- Food points it owns: belongings and stash.
function M.food_owned(self)
	local total = 0
	for item, count in pairs(M.held(self)) do total = total + (food.POINTS[item] or 0) * count end
	return total
end

-- Whether it owns food enough to become a parent (births.lua).
-- An alchemist owns no food and needs none: it counts as fed (ticket 20).
function M.can_parent(self)
	return not food.births_need_food() or self._villages_alchemist == true or M.food_owned(self) >= PARENT_FOOD
end

-- Slows a starving villager and marks it for common.lua's shorter working day; puts it
-- back once it is not.
function M.apply_hunger(self)
	local starving = not self.child and food.state(self) == "starving"
	self._villages_starving = starving or nil
	local slowed = self._villages_slowed
	if starving and not slowed then
		self._villages_slowed = {walk = self.walk_velocity, run = self.run_velocity}
		if self.walk_velocity then self.walk_velocity = self.walk_velocity * STARVING_SPEED end
		if self.run_velocity then self.run_velocity = self.run_velocity * STARVING_SPEED end
	elseif not starving and slowed then
		self.walk_velocity, self.run_velocity = slowed.walk, slowed.run
		self._villages_slowed = nil
	end
	return starving
end

local next_check = setmetatable({}, {__mode = "k"})
local next_meal = setmetatable({}, {__mode = "k"})

local was_sleeping = setmetatable({}, {__mode = "k"})

function M.step(self, now)
	if self.child or not self._id then return end
	-- Getting up, it takes what was left in its stash, from as far as a stash may be
	-- from its bed.
	if self._villages_sleeping then
		was_sleeping[self] = true
	elseif was_sleeping[self] then
		was_sleeping[self] = nil
		M.claim_stash(self)
		M.collect_stash_emeralds(self, 2 * stash_radius())
		M.stash_spare(self, 2 * stash_radius())
	end
	if now >= (next_meal[self] or 0) then
		next_meal[self] = now + EAT_CHECK_SECONDS
		if self._villages_food == nil then self._villages_food = EAT_AT end
		M.eat(self)
		M.apply_hunger(self)
	end
	if now < (next_check[self] or 0) then return end
	next_check[self] = now + CLAIM_SECONDS
	M.endow(self)
	M.claim_stash(self)
	M.collect_stash_emeralds(self)
	M.stash_spare(self)
	-- It takes up comforts it holds, and puts down those used up (comforts.lua).
	comforts.update(self, M.in_dinners(self, M.emeralds(self)), M.take_own, now, M.count)
	-- Its asks for what it did not sell yesterday come down (asks.lua): a farmer's chest
	-- counts as its spare (`_villages_chest_spare`, farmer.lua, ticket 39a), so a full chest
	-- the keeper takes little of lowers what it pays.
	local day = today()
	if self._villages_asks_day ~= day then
		local surplus = M.assess(self).surplus
		if self._villages_chest_spare then
			local merged = {}
			for item, count in pairs(surplus) do merged[item] = count end
			for item, count in pairs(self._villages_chest_spare) do merged[item] = (merged[item] or 0) + count end
			surplus = merged
		end
		asks.daily(self, surplus, day, M.in_dinners(self, M.money(self)))
	end
end

-- Emeralds thrown to it (ticket 36): vanilla's pickup (mcl_mobs check_item_pickup, only
-- with no player within 2 nodes) hands `stack` to it, and an adult takes them into its
-- belongings, for no gossip: only a donation to the cleric is good for a player's name
-- (trade_window.lua). Returns what is left of the stack, or nil for one it leaves to
-- vanilla (food: breeding, as before). "mcl_core:emerald" in pick_up is a pattern, so the
-- emerald block reaches here too, and is left lying.
function M.pick_up(self, stack)
	local name = stack:get_name()
	if name ~= EMERALD then
		if name:find(EMERALD, 1, true) then return stack end
		return nil
	end
	if self.child or not self._id then return stack end
	local count = stack:get_count()
	M.add(self, EMERALD, count)
	core.log("action", string.format("[living_villages] villager %s picked up %d emerald(s)",
		tostring(self._id):sub(1, 6), count))
	stack:take_item(count)
	return stack
end

function M.install(def)
	if not clock.enabled() then return end
	local pick_up = {EMERALD}
	for _, item in ipairs(def.pick_up or {}) do pick_up[#pick_up + 1] = item end
	def.pick_up = pick_up
	local original_pick_up = def.on_pick_up
	def.on_pick_up = function(self, itementity)
		local left = M.pick_up(self, ItemStack(itementity.itemstring))
		if left then return left end
		if original_pick_up then return original_pick_up(self, itementity) end
		return ItemStack(itementity.itemstring)
	end
	local original_custom = def.do_custom
	def.do_custom = function(self, dtime)
		M.step(self, core.get_gametime())
		return original_custom(self, dtime)
	end
	local original_die = def.on_die
	def.on_die = function(self, pos, cause)
		M.drop_all(self, pos or self.object:get_pos())
		if original_die then return original_die(self, pos, cause) end
	end
end

-- What it holds: its belongings and its stash's contents.
function M.held(self)
	local held = {}
	for name, count in pairs(self._villages_belongings or {}) do held[name] = count end
	local stash = self._villages_stash
	if stash and owned_by(stash, self) then
		for _, pos in ipairs(halves(stash)) do
			for _, item in ipairs(core.get_meta(pos):get_inventory():get_list("main") or {}) do
				if not item:is_empty() then held[item:get_name()] = (held[item:get_name()] or 0) + item:get_count() end
			end
		end
	end
	return held
end

-- Takes up to count of the item from its belongings, then its stash wherever it stands
-- (a craftsman brings what it needs from home: production.lua). Returns how many.
function M.take_held(self, name, count)
	local taken = M.take(self, name, count)
	local stash = self._villages_stash
	if taken >= count or not stash or not owned_by(stash, self) then return taken end
	for _, half in ipairs(halves(stash)) do
		local inv = core.get_meta(half):get_inventory()
		taken = taken + inv:remove_item("main", name .. " " .. (count - taken)):get_count()
		if taken >= count then break end
	end
	return taken
end

-- Whether two beds are in one house: within 5 across and 4 up or down, as near as beds
-- tell (the farmer's household, the keeper's).
function M.same_house(a, b)
	return a ~= nil and b ~= nil and math.abs(a.x - b.x) <= 5 and math.abs(a.z - b.z) <= 5 and math.abs(a.y - b.y) <= 4
end

-- Whose trade data its ledger reads (ledger.inputs and outputs): a role's over the vanilla
-- profession beneath it. A keeper is a butcher, a Builder a mason and an alchemist a
-- cleric to vanilla (keeper.lua, builder.lua, alchemist.lua), and none trades as one.
function M.trade_key(self)
	return (self._villages_keeper and "keeper") or (self._villages_builder and "builder")
		or (self._villages_alchemist and "alchemist") or self._profession
end

-- What it earned (LongTown, 2026-11-28): a running total in `_villages_earned` of the
-- emeralds its goods and work brought in, a sale in person (exchange.lua) or the pay left
-- in its stash, farm chest or barrel as it collects it. Rent is billed against it
-- (rent.lua), so a tenant living on alms pays none. Alms, donations and gifts are not
-- earnings.
function M.earn(self, amount)
	if amount and amount > 0 then self._villages_earned = (self._villages_earned or 0) + amount end
end

function M.earned(self)
	return self._villages_earned or 0
end

-- A Builder keeps BUILDER_RESERVE dinners (at its dinner scale) back from what it spends
-- on anything but food (LongTown, 2026-11-28): it spent its purse, its rent and its alms
-- on materials, 1,711 emeralds in 20 days, and ate on alms at every service.
local BUILDER_RESERVE = 4
M.BUILDER_RESERVE = BUILDER_RESERVE

-- What it may spend on `item`: its emeralds, less a Builder's reserve unless `item` is
-- food (nil item: not food).
function M.budget(self, item)
	local emeralds = M.emeralds(self)
	if not self._villages_builder or (item and goods.category_of(item) == "food") then return emeralds end
	local reserve = math.ceil(BUILDER_RESERVE * ledger.DINNER * dinner.scale(self))
	return math.max(emeralds - reserve, 0)
end

-- Its own emeralds, for the money factor (ledger.lambda, ticket 21a): a porter's purse
-- is its client's (trade_trips.lua), so what is left of one is left out. Nil for the
-- keeper, whose emeralds are a float topped up from the pantry: its values stay as they
-- are.
function M.money(self)
	if self._villages_keeper then return nil end
	local emeralds = M.emeralds(self)
	local trip = self._villages_trade_trip
	local client = type(trip) == "table" and trip.client
	if client and client.purse then emeralds = emeralds - math.max(client.purse - (trip.spent or 0), 0) end
	-- Nor a commission's price while undelivered (ticket 26b).
	emeralds = emeralds - commission.reserve(self, math.max(emeralds, 0))
	return math.max(emeralds, 0)
end

-- `emeralds` counted at the seed dinner price (ledger.DINNER) rather than its own reference
-- price for one (dinner.lua, ticket 21e), for the thresholds counted in dinners: savings,
-- the comfort step, the cushion. Nil stays nil.
function M.in_dinners(self, emeralds)
	return emeralds and emeralds / dinner.scale(self)
end

-- What it reckons an item trades for (ticket 21d): its reference price (prices.lua) times
-- its ask factor (asks.lua), so goods it cannot sell count for what it now asks.
function M.prices_of(self)
	return function(item)
		local price = prices.price(self._villages_prices, item)
		return price and price * asks.factor(self, item)
	end
end

-- Its recipes (recipes.lua), as production.recipes gives them: an alchemist's own list,
-- none for a keeper or a Builder.
function M.recipes_of(self)
	if self._villages_alchemist then return recipes.alchemist end
	if self._villages_keeper or self._villages_builder then return nil end
	return recipes[self._profession]
end

-- Whether it labours today (labour.lua's `_villages_labour`), so crafts from
-- recipes.labour while its activity waits (ticket 23a).
function M.labouring(self)
	local labour = self._villages_labour
	return not self.child and labour ~= nil and core.get_day_count ~= nil and labour.day == core.get_day_count()
end

-- The labour recipe it plans to buy inputs for today (production.labour_step), or nil.
function M.labour_plan(self)
	-- A commission's recipe, whatever the day's activity (ticket 26b).
	local commissioned = not self.child and commission.labour_of(self)
	if commissioned then return recipes.labour[commissioned.index] end
	local plan = self._villages_labour_plan
	if not plan or not plan.index or not M.labouring(self) or plan.day ~= core.get_day_count() then return nil end
	-- An idle crafter, one with a jobsite and nothing of its own to make, gathers but buys
	-- no labour craft's inputs: its money is for its own trade's. A new village's butcher,
	-- with no fish to cook, paid 438 emeralds for 9 logs to saw into planks, sold one
	-- plank, and could not then buy the fish and beef the fishermen and the leatherworker
	-- held (lv_pair aa, 2026-11-22).
	if self._jobsite then return nil end
	return recipes.labour[plan.index]
end

-- A keeper's inputs count as the dish they make (variety, ticket 34).
local DISH_OF = {["mcl_farming:potato_item"] = "mcl_farming:potato_item_baked"}

-- Its factor for a food, from what it ate lately (variety.lua, ticket 34): 1 for every
-- food when starving, for the alchemist, which does not eat, or with no day count. A
-- keeper's, for what it buys, is from the dishes its guests ate (`_villages_served_dishes`,
-- meal.lua), each input as the dish it makes.
function M.variety_of(self)
	local day = core.get_day_count and core.get_day_count()
	if not day or self.child or self._villages_alchemist or food.state(self) == "starving" then
		return function() return 1 end
	end
	if self._villages_keeper then
		local served = self._villages_served_dishes
		return function(item) return variety.factor(served, DISH_OF[item] or item, day) end
	end
	local meals = self._villages_meals
	return function(item) return variety.factor(meals, item, day) end
end

-- Goods nothing in the village makes that it heard offered within OFFERED_DAYS
-- (`_villages_heard_offered`, market_news.lua, ticket 39e), and those in `offered` (a set:
-- what a player at its trade window carries): a vanilla want for one counts again. Older
-- ones are forgotten. Nil when there are none.
function M.available(self, offered)
	local heard, day = self._villages_heard_offered, core.get_day_count and core.get_day_count()
	local set
	for item, when in pairs(heard or {}) do
		if day and day - when >= OFFERED_DAYS then
			heard[item] = nil
		else
			set = set or {}
			set[item] = true
		end
	end
	if heard and next(heard) == nil then self._villages_heard_offered = nil end
	for item, count in pairs(offered or {}) do
		if count > 0 then
			set = set or {}
			set[item] = true
		end
	end
	return set
end

-- `least` with each input of `recipe` it holds too few of for one craft at no less than
-- `share` (default PLAN_SHARE) of its cap in `caps` (ticket 23d): a plan's or a
-- commission's inputs.
local function plan_floors(self, recipe, caps, least, share)
	share = share or PLAN_SHARE
	local held = M.held(self)
	for _, input in ipairs(recipe.from) do
		local category = input[3] or goods.target_category(input[1])
		if category ~= input[3] and category ~= "log" and category ~= "planks" then category = nil end
		local members = category and goods.CATEGORIES[category] or {[input[1]] = true}
		local have = 0
		for item in pairs(members) do have = have + (held[item] or 0) end
		if have < input[2] then
			for item in pairs(members) do
				local floor = share * (caps[item] or 0)
				if floor > 0 then
					least = least or {}
					least[item] = math.max(least[item] or 0, floor)
				end
			end
		end
	end
	return least
end

-- The ledger's view of this villager (ledger.lua): its targets, needs, surplus and values.
-- A keeper by its role; a Builder or an alchemist has no vanilla trade of its own.
-- `offered` (may be nil) is what a player at its window carries (M.available).
function M.assess(self, offered)
	local extra, worth = wants.targets(self)
	-- Comforts for its savings (comforts.lua, ticket 19).
	-- Not on a commission's price it has yet to earn (ticket 26b).
	local own_emeralds = M.emeralds(self)
	own_emeralds = own_emeralds - commission.reserve(self, own_emeralds)
	local comfort, comfort_worth, comfort_categories = comforts.targets(self, M.in_dinners(self, own_emeralds),
		core.get_gametime(), M.count)
	for item, count in pairs(comfort) do extra[item] = (extra[item] or 0) + count end
	for item, value in pairs(comfort_worth) do worth[item] = math.max(worth[item] or 0, value) end
	for item, count in pairs(self._villages_builder and self._villages_builder_wants or {}) do
		extra[item] = (extra[item] or 0) + count
	end
	-- What its demand recipes' inputs follow (production.input_demand, ticket 39f): the
	-- butcher's raw fish, beef and potatoes for the dishes it hears asked for.
	for item, count in pairs(not self.child and self._villages_input_demand or {}) do
		extra[item] = (extra[item] or 0) + count
	end
	-- A keeper's few of each dish (keeper_supply.dish_wants, ticket 35): no fewer than it
	-- holds, so one it carries to the pantry is never spare. Every dish it buys is worth no
	-- more to it than a plate can earn: the plate cost times the top margin (ticket 39d).
	-- It bought loaves at up to its dinner price, and each one raised that price
	-- (ColonyFood, 2026-11-21).
	-- Ticket 46b: or the cheapest ask it heard for the dish, where that is higher
	-- (keeper_supply.dish_bids), and while the pantry is short of the dish it is worth
	-- that much to it, its own hunger and money aside: it buys for the tavern. Fed, it
	-- valued cooked beef at about 1 under its cap of 1.5.
	-- Never more than its guests will pay for a dinner (dinner.guest_cap): with the butcher
	-- the only cook, both caps followed what the keeper had already paid.
	local dish_least
	if self._villages_keeper and not self.child then
		local cap = dinner.plate(self) * dinner.MARGIN_MAX
		local bids = self._villages_dish_bids or {}
		local short = (self._villages_dish_short or 0) > 0
		local guests = dinner.guest_cap(self)
		for item in pairs(goods.CATEGORIES.dish) do
			local bid = math.max(cap, bids[item] or 0)
			if guests then bid = math.min(bid, guests) end
			worth[item] = math.min(worth[item] or math.huge, bid)
			if short then
				dish_least = dish_least or {}
				dish_least[item] = bid
			end
		end
		local held
		-- The pantry's shortfall (E8) on each dish it knows as well: those are the dishes on
		-- offer. The dish category leaves out a good wanted by name, so the shortfall fell only
		-- on dishes nobody made (its needs read 60 baked potatoes, cooked beef and cooked
		-- chicken, lv_pair e7) and the butcher's three dishes stayed at their few each.
		-- Split among them, not the whole of it on each: on each, a shortfall of 28 at market
		-- read 112 bread and 49 cooked fish, and every trip set off for dozens (lv_pair e8).
		local known = 0
		for _ in pairs(self._villages_dish_wants or {}) do known = known + 1 end
		local spread = known > 0 and math.ceil(math.max(self._villages_dish_short or 0, 0) / known) or 0
		for item, count in pairs(self._villages_dish_wants or {}) do
			held = held or M.held(self)
			extra[item] = (extra[item] or 0) + math.max(count, held[item] or 0) + spread
			local bid = math.max(cap, bids[item] or 0)
			if guests then bid = math.min(bid, guests) end
			worth[item] = math.min(worth[item] or math.huge, bid)
			if count > 0 or spread > 0 then
				dish_least = dish_least or {}
				dish_least[item] = bid
			end
		end
	end
	-- The base good of its premium trades (premium.keeps, ticket 37), from journeyman up:
	-- a target, so it is never spare below it and its trips restock it.
	for item, count in pairs(premium.keeps(self) or {}) do extra[item] = (extra[item] or 0) + count end
	-- A leatherworker breeds its herd on wheat (herd.lua's HERD_WHEAT).
	if self._profession == "leatherworker" and not self.child then
		extra[HERD_WHEAT_ITEM] = (extra[HERD_WHEAT_ITEM] or 0) + HERD_WHEAT
	end
	-- A butcher breeds its chickens on wheat seeds (coop.lua's COOP_SEEDS); not the keeper.
	if self._profession == "butcher" and not self._villages_keeper and self._jobsite and not self.child then
		extra[COOP_SEEDS_ITEM] = (extra[COOP_SEEDS_ITEM] or 0) + COOP_SEEDS
	end
	-- One that kept a stall lately and has no banner flying wants one, worth no more than
	-- its price (market_stall.lua).
	local stall_day, day = self._villages_stall_day, core.get_day_count and core.get_day_count()
	if stall_day and day and day - stall_day <= BANNER_DAYS and (self._villages_banner_left or 0) <= 0 then
		extra[BANNER] = (extra[BANNER] or 0) + 1
		worth[BANNER] = math.min(worth[BANNER] or math.huge, ledger.price(BANNER) or math.huge)
	end
	-- A peddler (labour.lua): buying, it wants its lot at its bid and no more; holding it,
	-- it takes no less than the bid, so it never sells at a loss.
	local least = dish_least
	local peddle = self._villages_peddle
	if peddle then
		if peddle.buying then
			extra[peddle.item] = (extra[peddle.item] or 0) + peddle.count
			worth[peddle.item] = peddle.bid
		end
		least = least or {}
		least[peddle.item] = peddle.bid
	end
	-- A labourer (ticket 23a) wants one craft's worth of its plan's inputs, a category's
	-- (stone, wool, planks) as the category.
	local labour_categories
	local plan = M.labour_plan(self)
	for _, input in ipairs(plan and plan.from or {}) do
		local category = input[3] or goods.target_category(input[1])
		if category == "log" or category == "planks" or input[3] then
			labour_categories = labour_categories or {}
			labour_categories[category] = math.max(labour_categories[category] or 0,
				input[2] * (goods.units(category, input[1]) or 1))
		else
			extra[input[1]] = (extra[input[1]] or 0) + input[2]
		end
	end
	-- Production by margin (ticket 21d): a recipe input is worth no more than what its best
	-- recipe's output returns, and one only recipes that do not pay take is not wanted.
	-- A labourer's plan caps its own inputs alike, and no others: its cobble and logs sell
	-- at their own price.
	-- The caps come with the plan (production.labour_caps), its output at the best bid heard.
	-- An input it is short of for one craft is worth at least PLAN_SHARE of its cap (ticket
	-- 23d): bought to sell on, not to use, its money factor does not shrink it. A labourer
	-- with 134 emeralds valued wool at 8 for a painting bid at 500 while the shepherds asked
	-- 90 (ColonyFood, 2026-11-15).
	-- A commission's (ticket 26b) are reckoned with its output at the price it is paid, and
	-- the output is a need it holds back at that price: worth no more to it, sold for no less.
	-- A crafter's (E12) alike: its output held back at the price, and its inputs capped and
	-- floored below as a plan's are, from its trade's recipe.
	local crafting = not self.child and commission.of(self)
	crafting = crafting and crafting.trade and crafting or nil
	local labour_commission = plan and commission.labour_of(self)
	local commissioned = labour_commission or crafting
	if commissioned then
		local unit = commissioned.price / math.max(commissioned.count, 1)
		extra[commissioned.item] = (extra[commissioned.item] or 0) + commissioned.count
		worth[commissioned.item] = math.min(worth[commissioned.item] or math.huge, unit)
		least = least or {}
		least[commissioned.item] = math.max(least[commissioned.item] or 0, unit)
	end
	if plan then
		local planned = labour_commission and commission.caps(labour_commission, M.prices_of(self))
			or self._villages_labour_plan.caps
		local caps = planned or ledger.imputed({plan}, M.prices_of(self), 5)
		for item, cap in pairs(caps) do
			worth[item] = math.min(worth[item] or math.huge, cap)
		end
		if planned then least = plan_floors(self, plan, caps, least) end
	end
	if crafting then
		local caps = commission.caps(crafting, M.prices_of(self))
		for item, cap in pairs(caps) do worth[item] = math.min(worth[item] or math.huge, cap) end
		-- The client paid its inputs at its prices times PRICE_SLACK: those prices are the floor.
		least = plan_floors(self, commission.recipe(crafting), caps, least, 1 / commission.PRICE_SLACK)
	end
	local list = not self.child and M.recipes_of(self)
	local unpaid, uncapped, tier
	local price_of = M.prices_of(self)
	if list then
		tier = self._max_trade_tier or 1
		if self._villages_alchemist then tier = 5 end
		uncapped = {}
		for item, value in pairs(worth) do uncapped[item] = value end
		-- Its commissioned good (E12) at no less than it is paid, so its other recipes' caps
		-- leave the commission's inputs at the commission's.
		local cap_price = price_of
		if crafting then
			cap_price = M.lifted(price_of, {[crafting.item] = crafting.price / math.max(crafting.count, 1)})
		end
		for item, cap in pairs(ledger.imputed(list, cap_price, tier)) do
			worth[item] = math.min(worth[item] or math.huge, cap)
		end
		unpaid = ledger.unpaid(list, price_of, tier)
	end
	-- An alchemist (ticket 20) wants stone, fuel and logs for the flint it is short of,
	-- whether they pay or not, at no less than its budget's bid (ticket 28) and no more
	-- than what its goods pay (ticket 30, after the money factor).
	local categories, ceiling
	if self._villages_alchemist and not self.child then
		local held = M.held(self)
		categories = alchemist.targets(held)
		unpaid = nil
		ceiling = alchemist.caps(self, held)
		for item, floor in pairs(alchemist.floors(categories, M.emeralds(self), dinner.scale(self))) do
			least = least or {}
			least[item] = math.max(least[item] or 0, floor)
			ceiling[item] = math.max(ceiling[item] or 0, floor)
		end
	elseif self._villages_builder and (self._villages_builder_logs or self._villages_builder_wool) then
		categories = {log = self._villages_builder_logs, wool = self._villages_builder_wool}
	elseif self._villages_keeper and not self.child and (self._villages_dish_short or 0) > 0 then
		-- The dishes the pantry is short of its target, any dish (ticket 39g).
		categories = {dish = self._villages_dish_short}
	end
	for category, amount in pairs(labour_categories or {}) do
		categories = categories or {}
		categories[category] = math.max(categories[category] or 0, amount)
	end
	-- A flower for a comfort, and for each pot (comforts.lua, ticket 23b): wanted together.
	for category, count in pairs(comfort_categories or {}) do
		categories = categories or {}
		categories[category] = (categories[category] or 0) + count
	end
	local input = {
		id = self._id,
		profession = M.trade_key(self),
		max_tier = self._max_trade_tier or 1,
		available = M.available(self, offered),
		held = M.held(self),
		food_points = food.points(self),
		hunger_per_day = (self.child or self._villages_alchemist) and 0 or food.hunger_per_day(),
		foods = food.POINTS,
		-- What a Builder's chests are short of (builder_market.lua), and goods that wear out (wants.lua).
		extra = extra,
		-- Logs a Builder splits into the planks it is short of, and wool of any colour for
		-- the red beds it makes (builder_market.lua); an alchemist's stone and logs.
		extra_categories = categories,
		worth = worth,
		least = least,
		ceiling = ceiling,
		-- What it believes things are worth (prices.lua).
		prices = self._villages_prices,
		unpaid = unpaid,
		-- What it has to spend, for the money factor (ledger.lambda, ticket 21a).
		money = M.money(self),
		dinner = dinner.reference(self),
		variety = M.variety_of(self),
	}
	local view = ledger.assess(input)
	-- Making for itself (ticket 26d): an output it wants for its own sake is reckoned at no
	-- less than its own value for it, so its inputs are worth what that good is to it.
	local own = M.own_use(self, view, extra)
	view.own_use = own
	if own and list then
		local lifted = M.lifted(price_of, own)
		input.worth = uncapped
		for item, cap in pairs(ledger.imputed(list, lifted, tier)) do
			uncapped[item] = math.min(uncapped[item] or math.huge, cap)
		end
		input.unpaid = ledger.unpaid(list, lifted, tier)
		view = ledger.assess(input)
		view.own_use = own
	end
	return view
end

-- The goods it makes and wants for its own sake (`extra`: comforts, goods that wear out),
-- at its value for them where that is over its market price; nil if none (ticket 26d).
-- Its recipes' and, labouring, the labour recipes' outputs; never one of those recipes'
-- inputs (sticks, planks, paper, torches), whose need comes from the recipes. The cartographer
-- wanted three banners at 3,072 and made banners, but valued their wool at 60, a banner's
-- price over six, while the shepherds asked 120 (ColonyFood, day 693).
function M.own_use(self, view, extra)
	if self.child then return nil end
	local lists = {}
	lists[#lists + 1] = M.recipes_of(self)
	if M.labouring(self) then lists[#lists + 1] = recipes.labour end
	local inputs = {}
	for _, list in ipairs(lists) do
		for _, recipe in ipairs(list) do
			for _, input in ipairs(recipe.from) do inputs[input[1]] = true end
		end
	end
	local price_of, own = M.prices_of(self), nil
	for _, list in ipairs(lists) do
		for _, recipe in ipairs(list) do
			local item = recipe.makes
			if (extra[item] or 0) > 0 and (view.needs[item] or 0) > 0 and not inputs[item] then
				local value, price = view.value(item), price_of(item)
				if value and value > (price or 0) then
					own = own or {}
					own[item] = value
				end
			end
		end
	end
	return own
end

-- `price_of` with the goods in `own` (M.own_use) at no less than its value for them.
function M.lifted(price_of, own)
	if not own then return price_of end
	return function(item)
		local price = price_of(item)
		local value = own[item]
		if value and value > (price or 0) then return value end
		return price
	end
end

local function list_status(list, value)
	local parts = {}
	for _, entry in ipairs(ledger.top(list, value, 5)) do
		table.insert(parts, entry.count .. " " .. entry.item:gsub("^.*:", ""))
	end
	return #parts > 0 and table.concat(parts, ", ") or "none"
end

-- Its five largest needs and surpluses, for the inspector.
function M.ledger_status(self)
	local view = M.assess(self)
	return list_status(view.needs, view.value), list_status(view.surplus, view.value)
end

-- One line each for the Lookup Tool inspector (diagnostic.lua).
function M.status(self)
	local parts = {}
	for name, count in pairs(self._villages_belongings or {}) do
		table.insert(parts, count .. " " .. name:gsub("^.*:", ""))
	end
	table.sort(parts)
	return #parts > 0 and table.concat(parts, ", ") or "none"
end

function M.stash_status(self)
	local stash = self._villages_stash
	if not stash then return "none" end
	return core.pos_to_string(stash) .. (owned_by(stash, self) and "" or " (claim lost)")
end

return M

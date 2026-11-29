-- The Builder in the market (docs/villager-economy-design.md, Exchange between villagers;
-- ticket 11). While its project waits in requires_materials, builder.lua hands each
-- materials report here:
--
-- * Wants. What its chests and pouch are short of, of the priced items (ledger.price),
--   goes in `_villages_builder_wants` (item -> count). possessions.assess adds it to its
--   ledger as `extra`, so its market news posts the shortage and it values the goods
--   urgently (ledger.lua), and trade trips (trade_trips.lua) take it to sellers, in its
--   work stage too. An unpriced material it cannot buy: a player must bring it.
-- * Logs for planks. Planks it is short of, where any wood will do (builder_families.lua),
--   it buys as logs of any species (`_villages_builder_logs`, in logs, a quarter of the
--   planks: ledger.assess's `extra_categories`), and splits what it gets four planks a log
--   as it stows them, and a porter delivering logs to it hands over the planks
--   (trade_trips.lua). Logs a player leaves in its chests are not split: those are for a
--   building that wants logs, and a player can make planks.
-- * Crafts (ticket 49, builder_crafts.lua). Slabs, stairs, doors, fences, carpets, panes,
--   iron goods and the like it makes itself, at once, from what its pouch and its chests hold
--   past the building's own needs, and wants their ingredients: wool of any colour
--   (`_villages_builder_wool`, the ledger's `extra_categories`), planks with its other planks
--   as logs, and the rest among its wants. Red beds (19i) are one of them: nobody makes beds,
--   so it makes the red beds it is short of, and any bed where any colour will do, from three
--   wool of any colour, three planks and a red dye each, a mod-side craft (VoxeLibre beds take
--   wool of their own colour). Anyone sells red dye from a poppy or a red tulip (goods.lua).
-- * Stowing. What it bought sits in its belongings; the materials report counts its pouch
--   (farm_stock.lua), so bought materials move there, any of an item's family with it.
-- * Purse. Its own emeralds, topped up to PURSE from emeralds left in its bench chests:
--   whoever leaves emeralds there is paying for materials, rent included (rent.lua).
--   Never from a farm's chest or the pantry in its reach (possessions.is_food_chest):
--   a probe run caught it taking the pay the keeper had just left a farmer.
-- * Delivery. A porter it hires (trade_trips.lua) delivers to its nearest bench chest,
--   kept in `_villages_builder_drop`.
--
-- Not short, or past requires_materials, the wants are cleared. With the economy off
-- nothing is wanted.
local core = minetest
local clock = dofile(core.get_modpath("living_villages") .. "/economy_clock.lua")
local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")
local ledger = dofile(core.get_modpath("living_villages") .. "/ledger.lua")
local stock = dofile(core.get_modpath("living_villages") .. "/farm_stock.lua")
local goods = dofile(core.get_modpath("living_villages") .. "/goods.lua")
local families = dofile(core.get_modpath("living_villages") .. "/builder_families.lua")
local crafts = dofile(core.get_modpath("living_villages") .. "/builder_crafts.lua")

-- In emeralds at ledger.SCALE (ticket 11h).
local PURSE = 8 * ledger.SCALE
local EMERALD = "mcl_core:emerald"

local PLANKS_PER_LOG = 4

local M = {PURSE = PURSE, PLANKS_PER_LOG = PLANKS_PER_LOG, RED_BED = crafts.RED_BED, RED_DYE = crafts.RED_DYE}

local function sorted(set)
	local list = {}
	for item in pairs(set) do list[#list + 1] = item end
	table.sort(list)
	return list
end
local WOOL = sorted(goods.CATEGORIES.wool)

-- What crafting sees of its pouch and chests: counts, its pouch first when it uses them up.
local function crafting_io(self, chests)
	local io = {}
	function io.count(item)
		local total = stock.count(self, item)
		for _, chest in ipairs(chests) do total = total + stock.chest_count(chest, item) end
		return total
	end
	function io.take(item, count)
		for _, chest in ipairs(chests) do
			local short = count - stock.count(self, item)
			if short <= 0 then break end
			stock.take_from_chest(self, chest, item, short)
		end
		stock.take(self, item, math.min(count, stock.count(self, item)))
	end
	function io.add(item, count)
		stock.add(self, item, count)
	end
	return io
end

-- Its own chests: within its reach a farm's chest or the pantry may stand, whose goods and
-- emeralds are the farmer's or the keeper's.
local function own_chests(report)
	local own = {}
	for _, chest in ipairs(report.chests or {}) do
		if not possessions.is_food_chest(chest) then own[#own + 1] = chest end
	end
	return own
end

local function craft(self, report, price)
	local id = tostring(self._id):sub(1, 6)
	return crafts.run(crafting_io(self, own_chests(report)), report.rows, price, function(item, count)
		core.log("action", string.format("[living_villages] builder %s crafted %d %s", id, count, item))
	end)
end

-- Planks a log splits into, or nil for anything else (goods.lua's species).
function M.split(item)
	return goods.SPECIES[item]
end

-- Moves `count` of `item` from its belongings to its pouch, as planks if it is a log.
-- Returns what landed in the pouch and how many.
local function stow(self, item, count)
	possessions.take(self, item, count)
	local planks = M.split(item)
	if planks then item, count = planks, count * PLANKS_PER_LOG end
	stock.add(self, item, count)
	return item, count
end

-- Takes in a materials report (builder.materials_report) that is short.
function M.update(self, report)
	if not clock.enabled() then
		-- Nothing to buy, but what its chests hold it still crafts with.
		craft(self, report, function() return nil end)
		return M.clear(self)
	end
	local by_item = {}
	for _, row in ipairs(report.rows) do by_item[row.item] = row end
	-- What it bought: each row's item, or any of its family where it may be swapped, and logs.
	local stowed = {}
	for _, row in ipairs(report.rows) do
		for _, item in ipairs(row.swaps and families.members(row.item) or {row.item}) do
			local bought = not stowed[item] and possessions.count(self, item) or 0
			stowed[item] = true
			if bought > 0 then stow(self, item, bought) end
		end
	end
	for log in pairs(goods.SPECIES) do
		local bought = possessions.count(self, log)
		if bought > 0 then
			local planks, count = stow(self, log, bought)
			core.log("action", string.format("[living_villages] builder %s split %d %s into %d %s",
				tostring(self._id):sub(1, 6), bought, log, count, planks))
		end
	end
	-- Wool and ingredients bought for its crafts: whatever it wanted last time.
	for _, item in ipairs(WOOL) do
		local bought = possessions.count(self, item)
		if bought > 0 then stow(self, item, bought) end
	end
	for item in pairs(self._villages_builder_wants or {}) do
		local bought = not stowed[item] and possessions.count(self, item) or 0
		stowed[item] = true
		if bought > 0 then stow(self, item, bought) end
	end
	-- Counted again by family: one bought birch plank covers an oak one.
	local carried = {}
	for _, row in ipairs(report.rows) do
		for _, item in ipairs(row.swaps and families.members(row.item) or {row.item}) do
			carried[item] = stock.count(self, item)
		end
	end
	local need, swappable = {}, {}
	for _, row in ipairs(report.rows) do
		need[row.item] = row.need - row.in_chests
		swappable[row.item] = row.swaps
	end
	local covered = families.cover(need, swappable, carried)
	for item, row in pairs(by_item) do
		row.carried = covered[item]
		row.missing = math.max(row.need - row.in_chests - row.carried, 0)
	end
	-- What it can craft it makes, and wants the ingredients of the rest (builder_crafts.lua).
	local made = craft(self, report, ledger.price)
	local wants, planks
	if made.planks > 0 then planks = made.planks end
	for item, count in pairs(made.wants) do
		wants = wants or {}
		wants[item] = count
	end
	for _, row in ipairs(report.rows) do
		if row.missing > 0 and row.swaps and goods.CATEGORIES.planks[row.item] then
			planks = (planks or 0) + row.missing
		elseif row.missing > 0 and made.handled[row.item] then
			-- Made, not bought: its ingredients are wanted above.
		elseif row.missing > 0 and ledger.price(row.item) then
			wants = wants or {}
			wants[row.item] = (wants[row.item] or 0) + row.missing
		end
	end
	local logs = (planks and math.ceil(planks / PLANKS_PER_LOG) or 0) + made.logs
	self._villages_builder_wants = wants
	self._villages_builder_logs = logs > 0 and logs or nil
	self._villages_builder_wool = made.wool > 0 and made.wool or nil
	local own = own_chests(report)
	self._villages_builder_drop = own[1] and vector.new(own[1]) or nil
	local have = possessions.emeralds(self)
	if (wants or logs > 0 or made.wool > 0) and have < PURSE then
		for _, chest in ipairs(own) do
			local moved = stock.take_from_chest(self, chest, EMERALD, PURSE - have)
			if moved > 0 then
				stock.take(self, EMERALD, moved)
				possessions.add(self, EMERALD, moved)
				have = have + moved
				core.log("action", string.format("[living_villages] builder %s took %d emerald(s) from %s to buy materials",
					tostring(self._id):sub(1, 6), moved, core.pos_to_string(chest)))
			end
			if have >= PURSE then break end
		end
	end
	return wants
end

function M.clear(self)
	self._villages_builder_wants = nil
	self._villages_builder_logs = nil
	self._villages_builder_wool = nil
	self._villages_builder_drop = nil
end

-- Whether it wants anything from the market.
function M.wanting(self)
	return self._villages_builder_wants ~= nil or self._villages_builder_logs ~= nil
		or self._villages_builder_wool ~= nil
end

-- One line for the inspector.
function M.status(self)
	local parts = {}
	for item, count in pairs(self._villages_builder_wants or {}) do parts[#parts + 1] = count .. " " .. item:gsub("^.*:", "") end
	if self._villages_builder_logs then parts[#parts + 1] = self._villages_builder_logs .. " logs (any)" end
	if self._villages_builder_wool then parts[#parts + 1] = self._villages_builder_wool .. " wool (any)" end
	table.sort(parts)
	return #parts > 0 and table.concat(parts, ", ") or "nothing"
end

return M

-- Goods that wear out (docs/villager-economy-design.md, ticket 11d): goods that do a
-- villager good for a while and then are used up. Data as recipes.lua is, and the few
-- functions that read it; it touches no engine state but what it is handed.
--
-- Each good names its item, who wants it (a profession, or the labour activity of a
-- villager still labouring: labour.lua's `_villages_labour`), what wears it (`use`: one harvest,
-- felling or cobble mined is one use), how many uses it lasts and its rate: how much
-- faster that work goes with it. Every effect is a bonus over the rates without it.
--
-- A good in use is held in `_villages_wants` ({[key] = {item, left}}), apart from its
-- belongings; a worn-out one is gone. The ledger (possessions.assess) wants one when
-- none is in use or the one in use is nearly worn (NEARLY_WORN of its uses left), and
-- values it at most at what it brings over its life (`worth`): its uses, times the
-- goods one use yields at their price, times the rate's gain. Market news posts the
-- need, and conversations and trade trips buy it as any other.
--
-- A good may come in tiers (`tiers`, best first, each {item, uses, rate}), as hoes do
-- (ticket 18): one in use is the best tier it holds when it takes one up, and wears and
-- works by its own uses and rate. The ledger still asks for `item`, the tier the village
-- makes, and values every tier at its own worth, so a better one is bought when offered.
-- A good with a `starter` (ticket 29) asks for that cheaper tier too while it has none in
-- use at all, so it is never left working by hand waiting on the one it asks for.
-- A hoe's rate is no speed but the harvest's yield (farmer.lua), and how much its
-- tending speeds growth: the farmer waits on the crop, not the crop on the farmer.
--
-- A book (ticket 11e) lasts days, not uses: every adult wants one, and reads one it holds
-- whenever it next works (M.use, and production.lua's crafting through M.reading_rate).
-- For BOOK.days of game time after (`_villages_wants.book.until`) its work goes BOOK.rate
-- faster; then the book is used up. Its worth is that gain on DAILY_WORK a day.
local core = minetest
local game = dofile(core.get_modpath("living_villages") .. "/game.lua")
local ledger = dofile(core.get_modpath("living_villages") .. "/ledger.lua")

local M = {}

M.GOODS = {
	-- Every tool comes in tiers (ticket 29): stone, iron, gold and diamond, the farmer's hoe
	-- and the quarrier's pick wood too, as the tool smith's first ones before any cobble
	-- sells. Each better tier works faster (or, a hoe, yields more); gold works as well as
	-- diamond but wears out fastest of all. Uses are about half VoxeLibre's. Each asks for
	-- the iron tier, the village's from the alchemist's ingots, and the stone one only while
	-- it has none in use (`starter`): nobody bought iron goods, so iron had no use.
	{key = "hoe", item = "mcl_farming:hoe_iron", starter = "mcl_farming:hoe_stone", professions = {farmer = true},
		use = "harvest", uses = 128, rate = 2, yields = {["mcl_farming:wheat_item"] = 2}, effect = "yield",
		tiers = {
			{item = "mcl_farming:hoe_diamond", uses = 512, rate = 2.5},
			{item = "mcl_farming:hoe_gold", uses = 16, rate = 2.5},
			{item = "mcl_farming:hoe_iron", uses = 128, rate = 2},
			{item = "mcl_farming:hoe_stone", uses = 64, rate = 1.5},
			{item = "mcl_farming:hoe_wood", uses = 30, rate = 1.25},
		}},
	-- The weapon smith's iron axe.
	{key = "axe", item = "mcl_tools:axe_iron", starter = "mcl_tools:axe_stone", activities = {woodcutter = true},
		use = "fell", uses = 64, rate = 2, yields = {["mcl_core:tree"] = 5},
		tiers = {
			{item = "mcl_tools:axe_diamond", uses = 256, rate = 2.5},
			{item = "mcl_tools:axe_gold", uses = 8, rate = 2.5},
			{item = "mcl_tools:axe_iron", uses = 64, rate = 2},
			{item = "mcl_tools:axe_stone", uses = 32, rate = 1.5},
		}},
	-- The leatherworker's axe (ticket 31): a better one takes more leather from each cow it
	-- slaughters (herd.lua), the yield times its rate, scaled as the pick is. A slaughter is
	-- one use, fewer a day than fellings, so it lasts fewer: an iron one still pays twice its
	-- price in leather.
	-- Its own key: a leatherworker labouring as a woodcutter on an idle day holds both.
	{key = "cleaver", item = "mcl_tools:axe_iron", starter = "mcl_tools:axe_stone", professions = {leatherworker = true},
		use = "slaughter", uses = 32, rate = 4, yields = {["mcl_mobitems:leather"] = 2}, effect = "yield",
		tiers = {
			{item = "mcl_tools:axe_diamond", uses = 128, rate = 5},
			{item = "mcl_tools:axe_gold", uses = 12, rate = 5},
			{item = "mcl_tools:axe_iron", uses = 32, rate = 4},
			{item = "mcl_tools:axe_stone", uses = 16, rate = 3},
		}},
	-- Mining by hand is slow (labour.lua's MINE_SECONDS), so a pick pays (ticket 19d): a
	-- stone one about keeps up with a generator. The pick hastens the generator too
	-- (labour.lua refills a mined cell REGEN_SECONDS over its rate), so a better one both
	-- mines and refills faster: 1.6 s a block and a 0.2 s refill at gold or diamond's 5.
	{key = "pickaxe", item = "mcl_tools:pick_iron", starter = "mcl_tools:pick_stone", activities = {quarrier = true},
		use = "mine", uses = 128, rate = 4, yields = {["mcl_core:cobble"] = 1},
		tiers = {
			{item = "mcl_tools:pick_diamond", uses = 512, rate = 5},
			{item = "mcl_tools:pick_gold", uses = 16, rate = 5},
			{item = "mcl_tools:pick_iron", uses = 128, rate = 4},
			{item = "mcl_tools:pick_stone", uses = 64, rate = 3},
			{item = "mcl_tools:pick_wood", uses = 30, rate = 2},
		}},
	-- A rod (ticket 19c) makes a catch likelier, not quicker (fisherman.lua): one cast in
	-- four lands a fish by hand. About half VoxeLibre's 65 uses.
	{key = "rod", item = "mcl_fishing:fishing_rod", professions = {fisherman = true}, use = "fish",
		uses = 32, rate = 1.5, yields = {["mcl_fishing:fish_raw"] = 0.25}, effect = "yield"},
}
M.BOOK = {key = "book", item = "mcl_books:book", days = 3, rate = 1.2}
-- Game seconds in a day at the default time_speed (72).
M.DAY_SECONDS = 1200
-- A day's work, in emeralds, for a book's worth: four dinners.
M.DAILY_WORK = 4 * ledger.DINNER
-- Of its uses, this share left and it wants the next one.
M.NEARLY_WORN = 1 / 8
-- Uses between the lines that log how fast the work goes.
M.LOG_EVERY = 16
-- A gap between two uses up to this long is work going on; a longer one is walking,
-- waiting for a crop or another stage, which the pace leaves out (run 48: 16 harvests
-- took 111 s one time and 2053 s the next, by hand).
M.BURST_GAP = 5

-- Nothing wears out for an alchemist, which wants no goods for itself (ticket 20).
local function wanted_by(self, good)
	if self.child or not self._id or self._villages_alchemist then return false end
	if good.professions and good.professions[self._profession] then return true end
	-- A labour activity counts only while it labours: one that took a job that day still
	-- carries the morning's `_villages_labour` (run 45, a tool smith wanting an axe).
	-- So does a crafter labouring with nothing to make today (production.lua, ticket 19b).
	local idle = self._villages_idle
	local labours = game.labours(self)
		or (idle ~= nil and idle.idle and idle.day == core.get_day_count())
	local labour = self._villages_labour
	return labours and good.activities ~= nil and labour ~= nil and good.activities[labour.activity] == true
end

-- The goods this villager wants, in M.GOODS order.
function M.goods(self)
	local list = {}
	for _, good in ipairs(M.GOODS) do
		if wanted_by(self, good) then table.insert(list, good) end
	end
	return list
end

function M.in_use(self, good)
	local held = self._villages_wants
	return held and held[good.key] or nil
end

-- The tiers of a good, best first: its own list, or the good itself.
function M.tiers(good)
	return good.tiers or {good}
end

-- The tier of `good` that `item` is, or nil.
function M.tier(good, item)
	for _, tier in ipairs(M.tiers(good)) do
		if tier.item == item then return tier end
	end
	return nil
end

-- What one good brings over its life, in emeralds: the given tier's, or the good's own.
function M.worth(good, tier)
	tier = tier or good
	local per_use = 0
	for item, count in pairs(good.yields) do per_use = per_use + count * (ledger.price(item) or 0) end
	return tier.uses * per_use * (tier.rate - 1)
end

local function reads(self)
	return not self.child and self._id ~= nil and not self._villages_alchemist
end

function M.book_worth()
	return M.BOOK.days * M.DAILY_WORK * (M.BOOK.rate - 1)
end

-- For the ledger: {item = 1} for each good it should get, and {item = worth} for each it wants.
function M.targets(self, now)
	local targets, worth = {}, {}
	for _, good in ipairs(M.goods(self)) do
		local current = M.in_use(self, good)
		local uses = current and (M.tier(good, current.item) or good).uses or good.uses
		if not current or current.left <= uses * M.NEARLY_WORN then targets[good.item] = 1 end
		if good.starter and not current then targets[good.starter] = 1 end
		-- Two goods may share an item (the woodcutter's axe and the leatherworker's): the better worth.
		for _, tier in ipairs(M.tiers(good)) do worth[tier.item] = math.max(worth[tier.item] or 0, M.worth(good, tier)) end
	end
	if reads(self) then
		local book = self._villages_wants and self._villages_wants.book
		now = now or core.get_gametime()
		local length = M.BOOK.days * M.DAY_SECONDS
		if not book or book["until"] - now <= length * M.NEARLY_WORN then targets[M.BOOK.item] = 1 end
		worth[M.BOOK.item] = M.book_worth()
	end
	return targets, worth
end

-- The rate a book gives its work now: BOOK.rate while one is being read, else 1. With
-- none being read it opens one it holds, through take(self, item, count); one read to
-- the end is used up.
function M.reading_rate(self, take, now)
	if not reads(self) then return 1 end
	now = now or core.get_gametime()
	local held = self._villages_wants
	local book = held and held.book
	if book and now >= book["until"] then
		held.book = nil
		if not next(held) then self._villages_wants = nil end
		core.log("action", string.format("[living_villages] villager %s finished reading its %s",
			tostring(self._id):sub(1, 6), M.BOOK.item))
		book = nil
	end
	if not book and take and take(self, M.BOOK.item, 1) > 0 then
		book = {item = M.BOOK.item, ["until"] = now + M.BOOK.days * M.DAY_SECONDS}
		self._villages_wants = self._villages_wants or {}
		self._villages_wants.book = book
		core.log("action", string.format("[living_villages] villager %s reads a %s",
			tostring(self._id):sub(1, 6), M.BOOK.item))
	end
	return book and M.BOOK.rate or 1
end

-- Not saved: for the lines that log the pace.
local paces = setmetatable({}, {__mode = "k"})

-- Logs every LOG_EVERY uses: how long they took, and the seconds per use while working
-- (the gaps of at most BURST_GAP between one use and the next), which the rate divides.
local function note_pace(self, good, tool, now)
	local pace = paces[self]
	if not pace then
		pace = {}
		paces[self] = pace
	end
	local entry = pace[good.use]
	if not entry or entry.tool ~= tool then
		entry = {tool = tool, count = 0, since = now, busy = 0, gaps = 0}
		pace[good.use] = entry
	end
	if entry.last and now - entry.last <= M.BURST_GAP then
		entry.busy = entry.busy + (now - entry.last)
		entry.gaps = entry.gaps + 1
	end
	entry.last = now
	entry.count = entry.count + 1
	if entry.count >= M.LOG_EVERY then
		local each = entry.gaps > 0 and string.format("%.2f s each while working", entry.busy / entry.gaps) or "no run of work"
		core.log("action", string.format("[living_villages] villager %s: %d %s in %d s (%s) %s",
			tostring(self._id):sub(1, 6), entry.count, good.use, math.floor(now - entry.since + 0.5), each,
			tool and ("with a " .. tool) or "by hand"))
		pace[good.use] = {tool = tool, count = 0, since = now, busy = 0, gaps = 0, last = now}
	end
end

-- One `use` of work (harvest, fell, mine): wears the good in use, taking a new one from
-- what it holds through take(self, item, count) when it has none. Returns the rate to
-- divide the work's time by: the good's, or 1, times a book's (reading_rate).
function M.use(self, use, take, now)
	local reading = M.reading_rate(self, take, now)
	return M.tool_use(self, use, take, now) * reading
end

-- The tool part of M.use.
function M.tool_use(self, use, take, now)
	for _, good in ipairs(M.goods(self)) do
		if good.use == use then
			self._villages_wants = self._villages_wants or {}
			local current = self._villages_wants[good.key]
			if not current and take then
				for _, tier in ipairs(M.tiers(good)) do
					if take(self, tier.item, 1) > 0 then
						current = {item = tier.item, left = tier.uses}
						self._villages_wants[good.key] = current
						core.log("action", string.format("[living_villages] villager %s takes up a %s",
							tostring(self._id):sub(1, 6), tier.item))
						break
					end
				end
			end
			if not current then
				note_pace(self, good, nil, now or 0)
				if not next(self._villages_wants) then self._villages_wants = nil end
				return 1
			end
			local tier = M.tier(good, current.item) or good
			current.left = current.left - 1
			note_pace(self, good, current.item, now or 0)
			if current.left <= 0 then
				self._villages_wants[good.key] = nil
				if not next(self._villages_wants) then self._villages_wants = nil end
				core.log("action", string.format("[living_villages] villager %s wore out its %s",
					tostring(self._id):sub(1, 6), current.item))
			end
			return tier.rate
		end
	end
	return 1
end

-- The rate of the good in use for `use`, without wearing it: 1 with none.
function M.tool_rate(self, use)
	for _, good in ipairs(M.goods(self)) do
		if good.use == use then
			local current = M.in_use(self, good)
			return current and (M.tier(good, current.item) or good).rate or 1
		end
	end
	return 1
end

-- One line for the inspector.
function M.status(self)
	local parts = {}
	for _, good in ipairs(M.GOODS) do
		local current = M.in_use(self, good)
		if current then
			local uses = (M.tier(good, current.item) or good).uses
			table.insert(parts, string.format("%s, %d of %d uses left", current.item, current.left, uses))
		end
	end
	local book = self._villages_wants and self._villages_wants.book
	if book then
		table.insert(parts, string.format("reading a book, %d s left", math.max(math.floor(book["until"] - core.get_gametime()), 0)))
	end
	return #parts > 0 and table.concat(parts, "; ") or "none"
end

return M

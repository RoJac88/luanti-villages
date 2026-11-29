-- Villagers trade beds (ticket 50). A villager takes the nearest free bed when it first looks
-- (vanilla), before it has a job, and its job comes later: the first to pass a free jukebox
-- or pulpit takes it, wherever it sleeps. In a hand-built village, or one whose jobs changed
-- hands, the Builder ends up sleeping by the tavern and the keeper by the bench. Only a
-- generated village pairs beds with job blocks (village_staffing.lua).
--
-- So, by day, every SECONDS or so, an adult looks at the loaded adults whose beds are
-- within RADIUS of its own, and trades beds with the one whose trade shortens their two
-- walks to work the most, by at least MIN_GAIN nodes in all. One with no job walks nowhere:
-- trading with it is worth what the other gains. Neither may be asleep or seeking a job.
--
-- What it owns moves with it. A personal stash belongs to its bed (possessions.lua,
-- chest_roles.lua), so traded as is each would inherit the other's chest and all in it.
-- Instead the goods cross over: what was in A's stash goes into B's old chest, now A's,
-- and the other way round, stack by stack, so tools and enchanted things keep what they
-- carry. A villager whose new bed has no stash takes its goods into its belongings, if
-- none carries wear or metadata. If either cannot be done, the beds stay as they are.
-- Job stashes are the job's and stay where they are.
local core = minetest
local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")

local M = {}

local SECONDS, JITTER = 90, 30
local RADIUS = 64
local MIN_GAIN = 8
-- By day only, between waking and dinner: nobody is in bed or on its way there.
local FROM, UNTIL = 7000, 15000
M.SECONDS, M.RADIUS, M.MIN_GAIN = SECONDS, RADIUS, MIN_GAIN

local function enabled()
	return not core.settings or core.settings:get_bool("living_villages_bed_swap", true)
end

-- How far a villager walks from a bed to its job block: none without a job.
local function walk(v, bed)
	if not v._jobsite then return 0 end
	return vector.distance(bed, v._jobsite)
end

-- What trading beds saves the two of them, in nodes walked.
function M.gain(a, b)
	local now = walk(a, a._bed) + walk(b, b._bed)
	local traded = walk(a, b._bed) + walk(b, a._bed)
	return now - traded
end

-- Whether a villager may trade its bed now.
function M.eligible(v)
	return v._id ~= nil and not v.child and v._bed ~= nil and v.order ~= "sleep"
		and v._villages_farm_seek == nil and v._villages_bed_route == nil
end

-- The partner it gains most with, at least MIN_GAIN, and the gain; or nil.
function M.best(self, others)
	local best, best_gain
	for _, other in ipairs(others) do
		if other ~= self and other._id ~= self._id and M.eligible(other)
			and vector.distance(other._bed, self._bed) <= RADIUS then
			local gain = M.gain(self, other)
			if gain >= MIN_GAIN and (not best or gain > best_gain) then best, best_gain = other, gain end
		end
	end
	return best, best_gain
end

-- Its stash, if it holds one claimed from its bed.
local function stash_of(v)
	local pos = v._villages_stash
	if not pos or not v._bed then return nil end
	local meta = core.get_meta(pos)
	if meta:get_string(possessions.OWNER) ~= v._id then return nil end
	local bed = core.string_to_pos(meta:get_string(possessions.OWNER_BED))
	if not bed or not vector.equals(bed, v._bed) then return nil end
	return pos
end

local function inventories(pos)
	local found = {}
	for _, half in ipairs(possessions.halves(pos)) do
		found[#found + 1] = {pos = half, inv = core.get_meta(half):get_inventory()}
	end
	return found
end

-- Every stack in a stash.
local function goods(halves)
	local stacks = {}
	for _, half in ipairs(halves or {}) do
		for _, stack in ipairs(half.inv:get_list("main") or {}) do
			if not stack:is_empty() then stacks[#stacks + 1] = stack end
		end
	end
	return stacks
end

local function slots(halves)
	local n = 0
	for _, half in ipairs(halves or {}) do n = n + half.inv:get_size("main") end
	return n
end

-- Whether a stack can go into belongings, which keep a count per item name.
local function plain(stack)
	if stack:get_wear() > 0 then return false end
	local meta = stack:get_meta()
	return not meta or next(meta:to_table().fields) == nil
end

local function all_plain(stacks)
	for _, stack in ipairs(stacks) do
		if not plain(stack) then return false end
	end
	return true
end

-- Empties a stash and fills it with these stacks, one a slot: they fit (checked first).
local function fill(halves, stacks)
	local at = 1
	for _, half in ipairs(halves) do
		local list = {}
		for slot = 1, half.inv:get_size("main") do
			list[slot] = stacks[at] or ""
			at = at + 1
		end
		half.inv:set_list("main", list)
	end
end

local function set_owner(halves, v, bed)
	for _, half in ipairs(halves) do
		local meta = core.get_meta(half.pos)
		meta:set_string(possessions.OWNER, v and v._id or "")
		meta:set_string(possessions.OWNER_BED, v and core.pos_to_string(bed) or "")
		if not v then meta:set_string("infotext", "") end
	end
end

-- How the goods follow their owners: {a = halves, b = halves, a_goods, b_goods}, or nil
-- when they cannot.
local function stash_plan(a, b)
	local sa, sb = stash_of(a), stash_of(b)
	local plan = {a = sa and inventories(sa), b = sb and inventories(sb)}
	plan.a_goods, plan.b_goods = goods(plan.a), goods(plan.b)
	-- A's goods go to B's old chest if there is one, else to A's belongings.
	if plan.b then
		if #plan.a_goods > slots(plan.b) then return nil end
	elseif not all_plain(plan.a_goods) then
		return nil
	end
	if plan.a then
		if #plan.b_goods > slots(plan.a) then return nil end
	elseif not all_plain(plan.b_goods) then
		return nil
	end
	return plan
end

local function to_belongings(v, stacks)
	for _, stack in ipairs(stacks) do possessions.add(v, stack:get_name(), stack:get_count()) end
end

-- Trades the two villagers' beds and what goes with them. Returns whether it did.
function M.trade(a, b)
	local plan = stash_plan(a, b)
	if not plan then return false end
	local bed_a, bed_b = vector.new(a._bed), vector.new(b._bed)
	if plan.b then fill(plan.b, plan.a_goods) else to_belongings(a, plan.a_goods) end
	if plan.a then fill(plan.a, plan.b_goods) else to_belongings(b, plan.b_goods) end
	-- Each chest now holds the goods of the villager who takes its bed.
	if plan.b then
		set_owner(plan.b, a, bed_b)
		a._villages_stash = vector.new(plan.b[1].pos)
	else
		a._villages_stash = nil
	end
	if plan.a then
		set_owner(plan.a, b, bed_a)
		b._villages_stash = vector.new(plan.a[1].pos)
	else
		b._villages_stash = nil
	end
	core.get_meta(bed_b):set_string("villager", a._id)
	core.get_meta(bed_a):set_string("villager", b._id)
	a._bed, b._bed = bed_b, bed_a
	for _, v in ipairs({a, b}) do
		v._villages_bed_exit, v._villages_bed_exit_bed, v._villages_bed_route = nil, nil, nil
		-- The new label, its own words (possessions.claim_stash keeps a stash claimed from its bed).
		possessions.claim_stash(v)
	end
	return true
end

local function now()
	return core.get_gametime()
end

local function by_day()
	local ticks = (core.get_timeofday() * 24000) % 24000
	return ticks >= FROM and ticks < UNTIL
end

local function loaded_adults(pos)
	local found = {}
	for _, object in ipairs(core.get_objects_inside_radius(pos, RADIUS)) do
		local entity = object:get_luaentity()
		if entity and entity.name == "mobs_mc:villager" and M.eligible(entity) then found[#found + 1] = entity end
	end
	return found
end

local function short(id)
	return tostring(id):sub(1, 6)
end

-- One look, when its time has come.
function M.step(self)
	if not enabled() or not by_day() or not M.eligible(self) then return end
	local t = now()
	if t < (self._villages_bed_swap_at or 0) then return end
	self._villages_bed_swap_at = t + SECONDS + math.random() * JITTER
	local partner, gain = M.best(self, loaded_adults(self._bed))
	if not partner then return end
	local bed_a, bed_b = self._bed, partner._bed
	local before = walk(self, bed_a) + walk(partner, bed_b)
	if M.trade(self, partner) then
		core.log("action", string.format(
			"[living_villages] villagers %s (%s) and %s (%s) trade beds %s and %s: walks to work %d -> %d",
			short(self._id), tostring(self._profession), short(partner._id), tostring(partner._profession),
			core.pos_to_string(bed_a), core.pos_to_string(bed_b), math.floor(before + 0.5), math.floor(before - gain + 0.5)))
	end
end

function M.install(def)
	local original_custom = def.do_custom
	def.do_custom = function(self, dtime)
		M.step(self)
		return original_custom(self, dtime)
	end
end

return M

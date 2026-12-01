-- A Mineclonia villager seen the way the rest of this mod sees a VoxeLibre one
-- (docs/mineclonia-port.md). Mineclonia owns every claim: it keeps a villager's bed in
-- `_home` and its job block in `_job_site`, as points of interest (mcl_villages), and
-- gives a villager no `_id`. The mod reads `_bed`, `_jobsite`, `_id` and the job or bed
-- node's `villager` meta (VoxeLibre's claim mark) in some sixty files.
--
-- So on Mineclonia: `activate` gives the villager an `_id`, which Mineclonia saves with
-- every other field; `sync`, at the top of each step (init.lua), copies `_home` into
-- `_bed` and `_job_site` into `_jobsite` and keeps the claim mark on both nodes, so
-- `has_claimed_bed` and its kin hold. A job block of one of this mod's roles (the
-- jukebox, the pulpit, the Builder's bench, the alchemist's stand: never a Mineclonia
-- POI) stays in `_jobsite` while Mineclonia gives the villager none. `release` lets a
-- claim go through Mineclonia (`relinquish_home`, `relinquish_job_site`).
--
-- None of the copies may be saved: Mineclonia's post_load_staticdata takes a villager
-- saved with `_bed`, `_jobsite`, or `state` and `_bell` for an old VoxeLibre one and
-- "upgrades" it, wiping `_id` and converting its trades. `without_copies` runs the save
-- with them taken off.
local core = minetest
local M = {}

-- How often the claim marks are written again, in case another module cleared one.
local MARK_SECONDS = 5

-- Fields the save must not carry (see above).
M.UNSAVED = {"_bed", "_jobsite", "state"}

-- Like VoxeLibre's mcl_util.gen_uuid: 32 hex digits from a generator seeded by the
-- clock, so ids made after a restart don't repeat earlier ones (math.random is not
-- seeded, and two villagers sharing an _id are taken for duplicates, init.lua).
local rng
local function next32()
	if not rng and PcgRandom then
		rng = PcgRandom(os.time() * 1000 + (core.get_us_time and core.get_us_time() % 1000000 or 0))
	end
	if rng then return rng:next() % 0x100000000 end
	return math.random(0, 0xffff) * 0x10000 + math.random(0, 0xffff)
end

function M.new_id()
	local parts = {}
	for i = 1, 4 do parts[i] = string.format("%08x", next32()) end
	return table.concat(parts)
end

local function same(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

local function own_job_block(pos)
	local node = pos and core.get_node_or_nil(pos)
	if not node then return false end
	return node.name:sub(1, 16) == "living_villages:" or node.name == "mcl_jukebox:jukebox"
end

local function mark(self, pos)
	local meta = core.get_meta(pos)
	if meta:get_string("villager") ~= self._id then meta:set_string("villager", self._id) end
end

local function unmark(self, pos)
	if not pos or not core.get_node_or_nil(pos) then return end
	local meta = core.get_meta(pos)
	if meta:get_string("villager") == self._id then meta:set_string("villager", "") end
end

-- Copies Mineclonia's claim `pos` into `field`; true when the field changed.
local function mirror(self, field, pos)
	local old = self[field]
	if pos then
		if same(old, pos) then return false end
		unmark(self, old)
		self[field] = {x = pos.x, y = pos.y, z = pos.z}
		mark(self, pos)
		return true
	end
	if not old then return false end
	unmark(self, old)
	self[field] = nil
	return true
end

function M.sync(self, now)
	if not self._id then return end
	local changed = mirror(self, "_bed", self._home)
	local job = self._job_site
	if job or not own_job_block(self._jobsite) then
		changed = mirror(self, "_jobsite", job) or changed
	end
	now = now or core.get_gametime()
	if changed or not self._villages_marked_at or now - self._villages_marked_at >= MARK_SECONDS then
		self._villages_marked_at = now
		if self._bed and core.get_node_or_nil(self._bed) then mark(self, self._bed) end
		if self._jobsite and core.get_node_or_nil(self._jobsite) then mark(self, self._jobsite) end
	end
end

function M.activate(self)
	if not self._id then self._id = M.new_id() end
	self._villages_marked_at = nil
	M.sync(self)
end

-- Whether the villager holds a job block of one of this mod's roles (the jukebox, the
-- pulpit, the bench...), which Mineclonia's job search must leave alone: a keeper is a
-- butcher underneath, and would walk off to claim a free smoker.
function M.holds_own_job(self)
	return self._job_site == nil and own_job_block(self._jobsite)
end

-- Lets the bed ("bed") or job block ("jobsite") go through Mineclonia; true if it had one.
function M.release(self, kind, reason)
	if kind == "bed" and self._home and self.relinquish_home then
		self:relinquish_home(reason)
	elseif kind == "jobsite" and self._job_site and self.relinquish_job_site then
		self:relinquish_job_site(reason)
	else
		return false
	end
	M.sync(self)
	return true
end

-- Runs `save(self)` with the copies off the villager, and puts them back.
function M.without_copies(self, save)
	local kept = {}
	for i, field in ipairs(M.UNSAVED) do kept[i], self[field] = self[field], nil end
	local data = save(self)
	for i, field in ipairs(M.UNSAVED) do self[field] = kept[i] end
	return data
end

return M

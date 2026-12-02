-- Run with: lua tests/mineclonia_claims.lua
-- mineclonia_claims.lua: a Mineclonia villager's claims as the mod reads them.
local nodes, metas, now = {}, {}, 100
local function key(pos) return pos.x .. "," .. pos.y .. "," .. pos.z end
minetest = {
	get_node_or_nil = function(pos) return nodes[key(pos)] and {name = nodes[key(pos)]} or nil end,
	get_meta = function(pos)
		local k = key(pos)
		metas[k] = metas[k] or {}
		return {
			get_string = function(_, name) return metas[k][name] or "" end,
			set_string = function(_, name, value) metas[k][name] = value end,
		}
	end,
	get_gametime = function() return now end,
}
local claims = dofile("mineclonia_claims.lua")
local function mark(pos) return (metas[key(pos)] or {}).villager or "" end

local bed, job, jukebox = {x = 1, y = 0, z = 0}, {x = 5, y = 0, z = 0}, {x = 9, y = 0, z = 0}
nodes[key(bed)], nodes[key(job)] = "mcl_beds:bed_red_bottom", "mcl_composters:composter"
nodes[key(jukebox)] = "mcl_jukebox:jukebox"

-- Activation: an _id, and the claims copied with their marks.
local v = {_home = {x = 1, y = 0, z = 0}, _job_site = {x = 5, y = 0, z = 0}}
claims.activate(v)
assert(type(v._id) == "string" and v._id:match("^%x+$") and #v._id == 32, "an _id of 32 hex digits")
local id = v._id
claims.activate(v)
assert(v._id == id, "kept across activations")
assert(v._bed.x == 1 and v._jobsite.x == 5, "copies")
assert(v._bed ~= v._home, "a copy, not Mineclonia's table")
assert(mark(bed) == id and mark(job) == id, "claim marks")
assert(claims.new_id() ~= claims.new_id())

-- Another module clears a mark: written again within MARK_SECONDS.
metas[key(job)].villager = ""
claims.sync(v)
assert(mark(job) == "", "not every step")
now = now + 5
claims.sync(v)
assert(mark(job) == id, "again after 5 s")

-- Mineclonia moves the job: the old mark goes, the new one comes.
local job2 = {x = 6, y = 0, z = 0}
nodes[key(job2)] = "mcl_composters:composter"
v._job_site = {x = 6, y = 0, z = 0}
claims.sync(v)
assert(v._jobsite.x == 6 and mark(job2) == id and mark(job) == "")
-- A mark someone else holds is not cleared.
metas[key(job2)].villager = "other"
v._job_site = nil
claims.sync(v)
assert(v._jobsite == nil and mark(job2) == "other")

-- One of the mod's role blocks stays while Mineclonia gives no job, and goes when it gives one.
v._jobsite, v._profession = {x = 9, y = 0, z = 0}, "butcher"
claims.sync(v)
assert(v._jobsite and v._jobsite.x == 9, "the jukebox stays")
v._job_site = {x = 5, y = 0, z = 0}
claims.sync(v)
assert(v._jobsite.x == 5, "Mineclonia's job wins")

-- Release goes through Mineclonia.
local reasons = {}
v.relinquish_home = function(self, reason) reasons[#reasons + 1] = reason; self._home = nil end
v.relinquish_job_site = function(self, reason) reasons[#reasons + 1] = reason; self._job_site = nil end
assert(claims.release(v, "bed", "unreachable"))
assert(v._home == nil and v._bed == nil and mark(bed) == "" and reasons[1] == "unreachable")
assert(not claims.release(v, "bed", "again"), "nothing left to let go")
assert(claims.release(v, "jobsite", "unreachable") and v._jobsite == nil)

-- The save carries none of the copies, and they come back after.
v._home, v._job_site, v.state = {x = 1, y = 0, z = 0}, {x = 5, y = 0, z = 0}, "gowp"
claims.sync(v)
local seen
local data = claims.without_copies(v, function(self)
	seen = {bed = self._bed, jobsite = self._jobsite, state = self.state, id = self._id, home = self._home}
	return "saved"
end)
assert(data == "saved")
assert(seen.bed == nil and seen.jobsite == nil and seen.state == nil, "Mineclonia's upgrade test sees none")
assert(seen.id == id and seen.home, "its own fields and the _id are saved")
assert(v._bed and v._jobsite and v.state == "gowp", "back on the live villager")

-- No _id yet (before activation): nothing copied.
local fresh = {_home = {x = 1, y = 0, z = 0}}
claims.sync(fresh)
assert(fresh._bed == nil)
-- Mineclonia's job search stays off a villager on one of our roles, not off one on its own job.
assert(claims.holds_own_job({_jobsite = jukebox, _profession = "butcher"}))
assert(not claims.holds_own_job({_jobsite = jukebox}), "not with no profession")
assert(not claims.holds_own_job({_jobsite = job, _job_site = job}))
assert(not claims.holds_own_job({}))
-- Mineclonia's upgrade test also fires on VoxeLibre-shaped trades, the trade tier and
-- "unemployed": the save carries none of them as Mineclonia reads them, activation puts the
-- tier back, and the trades are left behind (Mineclonia's own empty list on load).
do
	local keeper = {_id = "k1", _profession = "unemployed", _trades = "return {}", _max_trade_tier = 2,
		_trading_players = {p = true}}
	local saved
	claims.without_copies(keeper, function(self)
		saved = {}
		for k, v in pairs(self) do saved[k] = v end
		return "x"
	end)
	assert(saved._trades == nil and saved._max_trade_tier == nil and saved._profession == nil
		and saved._trading_players == nil, "nothing Mineclonia takes for an old villager")
	assert(saved._villages_trade_tier == 2)
	assert(keeper._trades == "return {}" and keeper._max_trade_tier == 2 and keeper._profession == "unemployed"
		and keeper._villages_trade_tier == nil, "the live villager unchanged")
	-- Loaded back: activation restores the tier.
	local loaded = {_id = "k1", _villages_trade_tier = 2}
	claims.activate(loaded)
	assert(loaded._max_trade_tier == 2 and loaded._villages_trade_tier == nil)
	-- Mineclonia's own trade list (a table) is saved as it is.
	local smith = {_id = "s1", _profession = "armorer", _trades = {{}}}
	claims.without_copies(smith, function(self) saved = {trades = self._trades} end)
	assert(type(saved.trades) == "table")
end

-- A job block of one of our roles is saved under our name and put back on activation; a
-- Mineclonia job block is Mineclonia's to save.
do
	local keeper = {_id = "k2", _jobsite = jukebox, _profession = "butcher"}
	local saved
	claims.without_copies(keeper, function(self) saved = {jobsite = self._jobsite, own = self._villages_own_job} end)
	assert(saved.jobsite == nil and saved.own and saved.own.x == 9)
	assert(keeper._villages_own_job == nil and keeper._jobsite == jukebox, "the live villager unchanged")
	local loaded = {_id = "k2", _villages_own_job = saved.own, _profession = "butcher"}
	claims.activate(loaded)
	assert(loaded._jobsite and loaded._jobsite.x == 9 and loaded._villages_own_job == nil)
	assert(claims.holds_own_job(loaded), "Mineclonia's job search stays off it after a restart")
	local smith = {_id = "s2", _job_site = job, _jobsite = job}
	claims.without_copies(smith, function(self) saved = {own = self._villages_own_job} end)
	assert(saved.own == nil)
end

-- A pulpit Mineclonia's librarian took and lost: one with no profession lets it go, and its
-- mark with it, while the cleric keeps its own.
do
	local pulpit = {x = 20, y = 0, z = 0}
	nodes[key(pulpit)] = "living_villages:pulpit"
	metas[key(pulpit)] = {villager = "lib"}
	local lib = {_id = "lib", _jobsite = {x = 20, y = 0, z = 0}}
	claims.sync(lib)
	assert(lib._jobsite == nil and mark(pulpit) == "", "no profession, no pulpit")
	local cleric = {_id = "cl", _profession = "cleric", _jobsite = {x = 20, y = 0, z = 0}}
	claims.sync(cleric)
	assert(cleric._jobsite and mark(pulpit) == "cl", "the cleric keeps it")
	local saved
	claims.without_copies(lib, function(self) saved = self._villages_own_job end)
	assert(saved == nil)
end

-- Activated with its jukebox in a block not loaded: the jukebox is kept, not cleared.
do
	local far = {x = 900, y = 0, z = 0}
	local loaded = {_id = "k3", _villages_own_job = far}
	claims.activate(loaded)
	assert(loaded._jobsite and loaded._jobsite.x == 900, "kept while its node is not loaded")
end

print("mineclonia_claims: ok")

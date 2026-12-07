-- Run with: lua tests/mineclonia_professions.lua
-- mineclonia_professions.lua: Mineclonia's asserting methods never see a profession it lacks.
mobs_mc = {villager_trades = {farmer = {}, butcher = {}}}
local professions = dofile("mineclonia_professions.lua")

assert(professions.known(nil) and professions.known("nitwit") and professions.known("farmer"))
assert(not professions.known("unemployed") and not professions.known("builder"))

local known = {farmer = true, butcher = true, nitwit = true}
local seen = {}
local function asserting(name)
	return function(self, arg)
		assert(self._profession == nil or known[self._profession], name .. " saw " .. tostring(self._profession))
		seen[#seen + 1] = name
		return arg, "second"
	end
end
local def = {}
for _, name in ipairs(professions.METHODS) do def[name] = asserting(name) end
def.mob_activate = function(self) seen[#seen + 1] = tostring(self._profession) end
-- A method the call gives a profession through.
def.relinquish_job_site = function(self) self._profession = "butcher" end
professions.install(def)

for _, profession in ipairs({"unemployed", "builder", "alchemist", "woodcutter", "farmer"}) do
	local v = {_profession = profession}
	local a, b = def.should_pick_up(v, 7)
	assert(a == 7 and b == "second", "results passed through")
	def.reload_trades(v)
	def.activate_trades(v)
	assert(v._profession == profession, profession .. " kept after the call")
end

-- A profession the call sets stays.
local v = {_profession = "builder"}
def.relinquish_job_site(v)
assert(v._profession == "butcher", "the call's own profession stays")

-- Saving and loading: the save holds no profession Mineclonia lacks, and loading puts it back.
local saved
def.get_staticdata = function(self)
	saved = {profession = self._profession, kept = self[professions.SAVED_AS]}
	return "data"
end
def.on_activate = function(self)
	-- Mineclonia reads the save here and looks the profession up.
	assert(self._profession == nil or known[self._profession], "activation saw " .. tostring(self._profession))
	self._profession, self[professions.SAVED_AS] = saved.profession, saved.kept
	return "activated"
end
professions.install(def)
for _, profession in ipairs({"builder", "unemployed", "farmer"}) do
	local v = {_profession = profession}
	assert(def.get_staticdata(v) == "data")
	assert(v._profession == profession and v[professions.SAVED_AS] == nil, "the villager unchanged by the save")
	assert(saved.profession == (profession == "farmer" and "farmer" or nil), "saved profession " .. tostring(saved.profession))
	local again = {}
	assert(def.on_activate(again, "data") == "activated")
	assert(again._profession == profession and again[professions.SAVED_AS] == nil, profession .. " back after loading")
end

-- Losing the job site leaves the profession: Mineclonia's own reset never runs.
local reset = {post_relinquish_job_site = function(self) self._profession = nil end}
professions.install(reset)
local mason = {_profession = "mason", _xp = 0}
reset.post_relinquish_job_site(mason)
assert(mason._profession == "mason", "the profession kept after losing the job site")

-- Methods Mineclonia lacks are left alone.
local bare = {}
professions.install(bare)
assert(next(bare) == nil, "nothing added")

print("mineclonia_professions: ok")

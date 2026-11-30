-- Run with: lua tests/panic.lua
local day, time, now = 10, 0.5, 1000
local setting = true
local flee_setting = true
local creative = {}
local sight = true
local logged = {}
local objects = {}
local spawned = {}
local spawn_ok = true

vector = {
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
	round = function(a) return {x = math.floor(a.x + 0.5), y = math.floor(a.y + 0.5), z = math.floor(a.z + 0.5)} end,
}

minetest = {
	get_modpath = function() return "." end,
	get_day_count = function() return day end,
	get_timeofday = function() return time end,
	get_gametime = function() return now end,
	settings = {get_bool = function(_, name, default)
		if name == "living_villages_golem_summon" then return setting end
		assert(name == "living_villages_flee", "the settings are read by their names")
		return flee_setting
	end},
	is_creative_enabled = function(name) return creative[name] == true end,
	log = function(_, message) logged[#logged + 1] = message end,
	pos_to_string = function(p) return string.format("(%d,%d,%d)", p.x, p.y, p.z) end,
	line_of_sight = function() return sight end,
	get_objects_inside_radius = function(pos, radius)
		local found = {}
		for _, object in ipairs(objects) do
			if vector.distance(pos, object:get_pos()) <= radius then found[#found + 1] = object end
		end
		return found
	end,
	find_nodes_in_area_under_air = function(p1, p2)
		return {{x = p1.x + 1, y = math.floor((p1.y + p2.y) / 2) - 1, z = p1.z + 1}}
	end,
}

local function entity(name, x, z)
	local self = {name = name, pos = {x = x, y = 0, z = z}}
	local object = {get_pos = function() return self.pos end, get_luaentity = function() return self end}
	self.object = object
	objects[#objects + 1] = object
	return self
end

mcl_mobs = {spawn = function(pos, name)
	if not spawn_ok then return nil end
	local golem = entity(name, pos.x, pos.z)
	spawned[#spawned + 1] = golem
	return golem.object
end}

local panic = dofile("panic.lua")

local failures = 0
local function expect(value, wanted, what)
	if value ~= wanted then
		failures = failures + 1
		print("FAIL: " .. what .. ": got " .. tostring(value) .. ", wanted " .. tostring(wanted))
	end
end

local vanilla_timer, vanilla_calls = nil, 0
local def = {
	do_custom = function(self) vanilla_timer = self._summon_timer vanilla_calls = vanilla_calls + 1 return "vanilla" end,
	on_punch = function(self, hitter, damage) self.health = self.health - (damage or 0) end,
}
-- Reputation by player name, the same from every villager.
local opinion = {}
local gossip_on = true
local gossip = {
	enabled = function() return gossip_on end,
	reputation = function(_, name) return opinion[name] or 0 end,
	REPUTATION_HOSTILE = -100,
}
panic.install(def, gossip)

local count = 0
local function villager(x, z)
	count = count + 1
	local self = entity("mobs_mc:villager", x, z)
	self._id = "villager" .. count
	self.health = 20
	self.state = "stand"
	self.turn_in_direction = function(s, dx, dz) s.turned = {x = dx, z = dz} end
	return self
end

local function reset()
	objects, spawned, logged = {}, {}, {}
	day, time, now, setting, sight, spawn_ok = 10, 0.5, now + 1000, true, true, true
	flee_setting, gossip_on, opinion, creative = true, true, {}, {}
end

local function rest(...)
	for _, v in ipairs({...}) do panic.slept(v) end
end

-- Vanilla's own check never reaches its 30 s.
do
	reset()
	local v = villager(0, 0)
	v._summon_timer = 29
	expect(def.do_custom(v, 1), "vanilla", "vanilla do_custom still runs")
	expect(vanilla_timer, 0, "vanilla's timer is held at 0")
	setting = false
	v._summon_timer = 29
	def.do_custom(v, 1)
	expect(vanilla_timer, 29, "off, vanilla's timer runs")
end

-- Sleep: within a day of the last moment asleep.
do
	reset()
	local v = villager(0, 0)
	expect(panic.rested(v), false, "never slept is not rested")
	time = 0.25
	panic.slept(v)
	day, time = 10, 0.9
	expect(panic.rested(v), true, "slept this morning covers tonight")
	day, time = 11, 0.24
	expect(panic.rested(v), true, "until it would wake again")
	day, time = 11, 0.3
	expect(panic.rested(v), false, "a day and more later it is not")
end

-- Panic: a zombie in sight near three rested villagers.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	entity("mobs_mc:zombie", 5, 5)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 1, "a zombie and three villagers summon a golem")
	expect(spawned[1] and spawned[1]._home ~= nil, true, "the golem gets a home")
	expect(b._villages_golem_seen, now, "the others remember it")
	-- Straight away again: the golem is seen.
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 1, "no second golem with one near")
end

-- Not enough villagers, or not rested, or not scared.
do
	reset()
	local a, b = villager(0, 0), villager(3, 0)
	rest(a, b)
	entity("mobs_mc:zombie", 5, 5)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 0, "two villagers are not enough")
	local c = villager(0, 3)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 0, "a villager that never slept does not count")
	rest(c)
	-- Past the last scare it had in sight.
	now = now + panic.PANIC_CHECK_SECONDS
	sight = false
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 0, "a zombie behind a wall does not scare")
	sight = true
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 1, "once rested and in sight it does")
end

do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	entity("mobs_mc:skeleton", 3, 3)
	entity("mobs_mc:zombie", 12, 0)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 0, "a skeleton, and a zombie past 8, do not scare")
	entity("mobs_mc:pillager", 14, 0)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 1, "a pillager at 14 does")
end

-- Hurt is panic too, and checks wait their 5 s.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	def.on_punch(a, nil, 1)
	a._villages_panic_scan = 2
	def.do_custom(a, 1)
	expect(#spawned, 0, "no check before the scan is due")
	def.do_custom(a, 1)
	expect(#spawned, 1, "hurt, it summons")
	expect(a._villages_panic_scan, panic.PANIC_CHECK_SECONDS, "next check in 5 s")
end

-- Memory: one that saw a golem 30 s ago no longer counts it.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	b._villages_golem_seen = now - 10
	entity("mobs_mc:zombie", 5, 5)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 0, "one remembering a golem does not count")
	now = now + panic.GOLEM_MEMORY_SECONDS
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 1, "after 30 s it does")
end

-- Asleep: no panic check.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	entity("mobs_mc:zombie", 5, 5)
	a._villages_sleeping = true
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(#spawned, 0, "a sleeper does not panic")
end

-- Gossip: five rested villagers, and the cap.
do
	reset()
	local group = {}
	for i = 1, 4 do group[i] = villager(i, 0) end
	rest(unpack(group))
	expect(panic.gossiped(group), false, "four are not enough to gossip one up")
	group[5] = villager(0, 2)
	rest(group[5])
	expect(panic.gossiped(group), true, "five are")
	expect(#spawned, 1, "one golem")
	-- Away from that golem, a second group; then a third with two golems about.
	spawned[1].pos = {x = 30, y = 0, z = 0}
	now = now + 60
	expect(panic.gossiped(group), true, "a second when the first walked off")
	spawned[2].pos = {x = -30, y = 0, z = 0}
	now = now + 60
	expect(panic.gossiped(group), false, "not with two within 48")
	setting = false
	now = now + 60
	expect(panic.gossiped(group), false, "off, gossip summons nothing")
end

-- No spot: nothing summoned, nobody remembers a golem.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	spawn_ok = false
	expect(panic.try_summon(a, 3, "panic"), false, "no room, no golem")
	expect(b._villages_golem_seen, nil, "and no memory of one")
end

local function player(name, x, z)
	local object = {pos = {x = x, y = 0, z = z}}
	object.get_pos = function() return object.pos end
	object.get_luaentity = function() return nil end
	object.is_player = function() return true end
	object.get_player_name = function() return name end
	objects[#objects + 1] = object
	return object
end

-- Fleeing: away from a zombie, skipping every other module while it runs.
do
	reset()
	local a = villager(0, 0)
	entity("mobs_mc:zombie", 5, 0)
	vanilla_calls = 0
	expect(def.do_custom(a, 1), nil, "a fleeing villager returns nothing, so do_states runs")
	expect(a.state, "runaway", "it runs")
	expect(a.turned and a.turned.x < 0, true, "away from the zombie")
	expect(vanilla_calls, 0, "the other modules are skipped")
	-- mcl_mobs ends the flight with stand; the zombie gone, the villager carries on.
	objects = {a.object}
	a.state = "stand"
	def.do_custom(a, 1)
	expect(vanilla_calls, 1, "after the flight the other modules run again")
end

do
	reset()
	local a = villager(0, 0)
	entity("mobs_mc:skeleton", 3, 0)
	def.do_custom(a, 1)
	expect(a.state, "stand", "a skeleton is not run from")
	entity("mobs_mc:zombie", 3, 3)
	sight = false
	def.do_custom(a, 1)
	expect(a.state, "stand", "nor a zombie behind a wall")
end

do
	reset()
	local seated, sleeper, trader = villager(0, 0), villager(2, 0), villager(0, 2)
	seated._villages_seated = true
	sleeper._villages_sleeping = true
	trader._trading_players = {someone = true}
	entity("mobs_mc:zombie", 4, 4)
	for _, v in ipairs({seated, sleeper, trader}) do def.do_custom(v, 1) end
	expect(seated.state, "stand", "a seated villager stays")
	expect(sleeper.state, "stand", "a sleeper stays")
	expect(trader.state, "stand", "one trading stays")
	rest(seated, sleeper, trader)
	seated._villages_panic_scan = 0
	def.do_custom(seated, 1)
	expect(#spawned, 1, "seated, it still panics for a golem, and a sleeper counts")
end

do
	reset()
	flee_setting = false
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	entity("mobs_mc:zombie", 5, 5)
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(a.state, "stand", "with fleeing off nobody runs")
	expect(#spawned, 1, "but golems still come")
end

-- A hated player is a hostile mob: run from, and a golem called.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	player("liked", 4, 0)
	def.do_custom(a, 1)
	expect(a.state, "stand", "a player thought nothing of is not run from")
	opinion.far = -500
	player("far", 10, 0)
	def.do_custom(a, 1)
	expect(a.state, "stand", "nor a hated one past 8")
	opinion.maker = -500
	creative.maker = true
	player("maker", 4, 4)
	def.do_custom(a, 1)
	expect(a.state, "stand", "nor one in creative")
	opinion.killer = -100
	player("killer", 5, 0)
	gossip_on = false
	def.do_custom(a, 1)
	expect(a.state, "stand", "with gossip off nobody is hated")
	gossip_on = true
	a._villages_panic_scan = 0
	def.do_custom(a, 1)
	expect(a.state, "runaway", "at -100, within 8, it runs")
	expect(#spawned, 1, "and calls a golem")
end

-- A hit: run from the hitter.
do
	reset()
	local a = villager(0, 0)
	local hitter = player("anyone", -3, 0)
	def.on_punch(a, hitter, 2)
	def.do_custom(a, 1)
	expect(a.state, "runaway", "hurt, it runs")
	expect(a.turned and a.turned.x > 0, true, "away from whoever hit it")
end

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("panic: all tests passed")

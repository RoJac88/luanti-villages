-- Run with: lua tests/golem_summon.lua
local day, time, now = 10, 0.5, 1000
local setting = true
local sight = true
local logged = {}
local objects = {}
local spawned = {}
local spawn_ok = true

vector = {
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
}

minetest = {
	get_modpath = function() return "." end,
	get_day_count = function() return day end,
	get_timeofday = function() return time end,
	get_gametime = function() return now end,
	settings = {get_bool = function(_, name, default)
		assert(name == "living_villages_golem_summon", "the setting is read by its name")
		return setting
	end},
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

local golem_summon = dofile("golem_summon.lua")

local failures = 0
local function expect(value, wanted, what)
	if value ~= wanted then
		failures = failures + 1
		print("FAIL: " .. what .. ": got " .. tostring(value) .. ", wanted " .. tostring(wanted))
	end
end

local vanilla_timer
local def = {
	do_custom = function(self) vanilla_timer = self._summon_timer return "vanilla" end,
	on_punch = function(self, hitter, damage) self.health = self.health - (damage or 0) end,
}
golem_summon.install(def)

local count = 0
local function villager(x, z)
	count = count + 1
	local self = entity("mobs_mc:villager", x, z)
	self._id = "villager" .. count
	self.health = 20
	return self
end

local function reset()
	objects, spawned, logged = {}, {}, {}
	day, time, now, setting, sight, spawn_ok = 10, 0.5, now + 1000, true, true, true
end

local function rest(...)
	for _, v in ipairs({...}) do golem_summon.slept(v) end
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
	expect(golem_summon.rested(v), false, "never slept is not rested")
	time = 0.25
	golem_summon.slept(v)
	day, time = 10, 0.9
	expect(golem_summon.rested(v), true, "slept this morning covers tonight")
	day, time = 11, 0.24
	expect(golem_summon.rested(v), true, "until it would wake again")
	day, time = 11, 0.3
	expect(golem_summon.rested(v), false, "a day and more later it is not")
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
	expect(a._villages_panic_scan, golem_summon.PANIC_CHECK_SECONDS, "next check in 5 s")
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
	now = now + golem_summon.GOLEM_MEMORY_SECONDS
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
	expect(golem_summon.gossiped(group), false, "four are not enough to gossip one up")
	group[5] = villager(0, 2)
	rest(group[5])
	expect(golem_summon.gossiped(group), true, "five are")
	expect(#spawned, 1, "one golem")
	-- Away from that golem, a second group; then a third with two golems about.
	spawned[1].pos = {x = 30, y = 0, z = 0}
	now = now + 60
	expect(golem_summon.gossiped(group), true, "a second when the first walked off")
	spawned[2].pos = {x = -30, y = 0, z = 0}
	now = now + 60
	expect(golem_summon.gossiped(group), false, "not with two within 48")
	setting = false
	now = now + 60
	expect(golem_summon.gossiped(group), false, "off, gossip summons nothing")
end

-- No spot: nothing summoned, nobody remembers a golem.
do
	reset()
	local a, b, c = villager(0, 0), villager(3, 0), villager(0, 3)
	rest(a, b, c)
	spawn_ok = false
	expect(golem_summon.try_summon(a, 3, "panic"), false, "no room, no golem")
	expect(b._villages_golem_seen, nil, "and no memory of one")
end

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("golem_summon: all tests passed")

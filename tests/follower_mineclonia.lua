-- Run with: lua tests/follower_mineclonia.lua
-- follower.lua on Mineclonia: the planner's route is walked by Mineclonia's own
-- navigation (session_navigate), a leg of waypoints at a time, and only this
-- module calls the walk's arrival callback.
vector = {
	new = function(a) return {x = a.x, y = a.y, z = a.z} end,
	zero = function() return {x = 0, y = 0, z = 0} end,
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
}
mcl_mobs = {mob_class = {}}
mobs_mc = {villager_base = {}}
minetest = {
	get_modpath = function() return "." end,
	get_item_group = function() return 0 end,
	registered_nodes = {air = {walkable = false}},
	get_node_or_nil = function() return {name = "air"} end,
	log = function() end,
	get_day_count = function() return 3 end,
	get_timeofday = function() return 0.5 end,
	pos_to_string = function(pos) return "(" .. pos.x .. "," .. pos.y .. "," .. pos.z .. ")" end,
}
local follower = dofile("follower.lua")

-- A villager on a straight route of 15 cells along x, at y 0.
local function villager()
	local self = {state = "gowp", order = "stand", sessions = {}, cancelled = 0, poll = "wait"}
	self.pos = {x = 0, y = -0.5, z = 0}
	self.object = {
		get_pos = function() return self.pos end,
		set_velocity = function() end, set_acceleration = function() end,
	}
	self.session_navigate = function(_, target) self.sessions[#self.sessions + 1] = target end
	self.poll_navigation_state = function() return self.poll end
	self.cancel_navigation = function() self.cancelled = self.cancelled + 1 end
	self.halt_in_tracks = function() end
	self.set_animation = function() end
	self.current_target = {pos = {x = 1, y = 0, z = 0}}
	self.waypoints = {}
	for x = 2, 15 do self.waypoints[#self.waypoints + 1] = {pos = {x = x, y = 0, z = 0}} end
	return self
end

local arrived = 0
local self = villager()
self.callback_arrived = function() arrived = arrived + 1 end
follower.begin(self)
assert(self.waypoints == nil and self.current_target == nil, "Mineclonia's waypoint fields are left to it")
assert(self.callback_arrived == nil, "Mineclonia's navigation calls callback_arrived itself")
assert(self._villages_follow.native and self._villages_native_walk)
assert(#self.sessions == 1 and self.sessions[1].x == 6, "the first leg ends 6 waypoints on")

-- Mineclonia ends a leg: on to the next one.
self.poll, self.pos = "arrived", {x = 6, y = -0.5, z = 0}
follower.follow(self, 0.1)
assert(#self.sessions == 2 and self.sessions[2].x == 12, "second leg")
assert(arrived == 0)
self.pos = {x = 12.4, y = -0.5, z = 0.3}
follower.follow(self, 0.1)
assert(#self.sessions == 3 and self.sessions[3].x == 15, "the last leg ends on the final cell")
-- Walking: nothing happens.
self.poll = "wait"
follower.follow(self, 0.1)
assert(#self.sessions == 3 and arrived == 0)
-- On the final cell: arrived, Mineclonia's navigation ended.
self.poll, self.pos = "arrived", {x = 15.2, y = -0.5, z = 0}
follower.follow(self, 0.1)
assert(arrived == 1, "arrives once on the final cell")
assert(self._villages_follow == nil and self.state == "stand" and self._villages_native_walk == nil)
assert(self.cancelled >= 1)

-- Mineclonia finds no way: the walk is given up with a reason, for navigation.lua to plan again.
self = villager()
self.callback_arrived = function() arrived = arrived + 1 end
follower.begin(self)
self.poll = "failed"
follower.follow(self, 0.1)
assert(arrived == 1, "no arrival")
assert(self._villages_follow_failed and self._villages_follow_failed.reason:find("no way"))
assert(self.state == "stand")

-- Mineclonia stops well short of a leg's end: given up too.
self = villager()
follower.begin(self)
self.poll, self.pos = "arrived", {x = 2, y = -0.5, z = 0}
follower.follow(self, 0.1)
assert(self._villages_follow_failed and self._villages_follow_failed.reason:find("short"))

-- A walk ended elsewhere (navigation's stop) ends Mineclonia's navigation too, once.
self = villager()
follower.begin(self)
self._villages_follow = nil
local before = self.cancelled
follower.end_native(self)
assert(self.cancelled == before + 1 and self._villages_native_walk == nil)
follower.end_native(self)
assert(self.cancelled == before + 1)
print("follower_mineclonia: ok")

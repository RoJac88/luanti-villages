local now = 100
local support_available = true
local support_node = "stone"
local wooden_door = false
local door_name, door_param2 = "mcl_doors:wooden_door_b_1", nil
local iron_door = false
local iron_door_param2 = nil
local iron_door_name = "mcl_doors:iron_door_b_1"
local glass_pane = false
local low_ceiling = false
local timeofday = 0.8
local jobsite_present = true
local nearby_objects = {}
local search_sites = {}
local job_search_scans = 0
local job_search_error
local jobsite_claimed = true
local globalstep = nil
local all_steps = {}
local water_sites = {}
local water_source_nodes = {}
local water_scans = 0
local raised_shore_nodes = {}
local logged = {}
-- Values for core.settings:get, by name.
local setting_values = {}
-- Route planning runs from the route queue's globalstep (#162); settle() lets
-- every pending search finish.
local function settle()
	for _ = 1, 200 do
		for _, step in ipairs(all_steps) do step(0.1) end
	end
end

local sapling_cells = {}
minetest = {
	registered_nodes = {
		["air"] = {walkable = false, liquidtype = "none"},
		["stone"] = {walkable = true},
		["mcl_beds:bed_red_bottom"] = {walkable = false, liquidtype = "none"},
		["mcl_composters:composter"] = {walkable = true},
		["mcl_doors:wooden_door_b_1"] = {walkable = false, liquidtype = "none"},
		["mcl_doors:iron_door_b_1"] = {walkable = false, liquidtype = "none"},
		["mcl_doors:iron_door_b_2"] = {walkable = false, liquidtype = "none"},
		["mcl_panes:glass_pane"] = {walkable = false, liquidtype = "none", collision_box = {type = "fixed"}},
		["test:low_slab"] = {walkable = true, collision_box = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, 0, 0.5}}},
		["test:stair"] = {walkable = true, collision_box = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}}},
		["test:fence"] = {walkable = true},
		["test:trapdoor"] = {walkable = true},
		["test:cactus"] = {walkable = true},
		["mcl_core:sapling"] = {walkable = false, liquidtype = "none"},
		["mcl_core:water_source"] = {liquidtype = "source"},
		["mcl_core:water_flowing"] = {liquidtype = "flowing"},
	},
	settings = {
		get = function(_, name) return setting_values[name] end,
		get_bool = function(_, _, default) return default end,
	},
	get_timeofday = function() return timeofday end,
	get_gametime = function() return now end,
	get_modpath = function() return "." end,
	get_node_or_nil = function(pos)
		if pos.x == 0 and pos.y == 0 and pos.z == 0 then return {name = "mcl_beds:bed_red_bottom"} end
		if jobsite_present and pos.x == 10 and pos.y == 0 and pos.z == 0 then
			return {name = "mcl_composters:composter"}
		end
		if (pos.x == 20 or pos.x == 30) and pos.y == 0 and pos.z == 0 then
			return {name = "mcl_composters:composter"}
		end
		if glass_pane and pos.x == 1 and pos.y == 0 and pos.z == 0 then
			return {name = "mcl_panes:glass_pane"}
		end
		if low_ceiling and pos.x == 1 and pos.y == 1 and pos.z == 0 then
			return {name = "mcl_panes:glass_pane"}
		end
		if iron_door and pos.x == 1 and pos.y == 0 and pos.z == 0 then
			return {name = iron_door_name, param2 = iron_door_param2}
		end
		if wooden_door and pos.x == 1 and pos.y == 0 and pos.z == 0 then
			return {name = door_name, param2 = door_param2}
		end
		if sapling_cells[pos.x .. ":" .. pos.y .. ":" .. pos.z] then return {name = "mcl_core:sapling"} end
		local water_node = water_source_nodes[pos.x .. ":" .. pos.y .. ":" .. pos.z]
		if water_node then return {name = water_node} end
		local shore_node = raised_shore_nodes[pos.x .. ":" .. pos.y .. ":" .. pos.z]
		if shore_node then return {name = shore_node} end
		if pos.y == -1 and support_available then return {name = support_node} end
		return {name = "air"}
	end,
	find_node_near = function() return nil end,
	get_meta = function() return {get_string = function() return "" end, set_string = function() end} end,
	find_nodes_in_area = function(minp, maxp, nodenames)
		if nodenames[1] == "group:water" then
			water_scans = water_scans + 1
			-- The real engine bounds the returned sites to minp/maxp; match
			-- that here so vertical- and horizontal-band tests can rely on
			-- out-of-range seeds genuinely never being offered, the same way
			-- flood_fill_pond's own neighbor walk is bounded once a seed is.
			local bounded = {}
			for _, site in ipairs(water_sites) do
				if site.x >= minp.x and site.x <= maxp.x
					and site.y >= minp.y and site.y <= maxp.y
					and site.z >= minp.z and site.z <= maxp.z then
					table.insert(bounded, site)
				end
			end
			return bounded
		end
		job_search_scans = job_search_scans + 1
		if job_search_error then error(job_search_error) end
		return search_sites
	end,
	get_item_group = function(name, group)
		return group == "bed" and name:find("bed", 1, true) and 1
			or group == "door" and name:find("door", 1, true) and 1
			or group == "door_iron" and name:find("iron_door", 1, true) and 1
			or group == "fence" and name == "test:fence" and 1
			or group == "slab" and name == "test:low_slab" and 1
			or group == "trapdoor" and name == "test:trapdoor" and 1
			or group == "cactus" and name == "test:cactus" and 1
			or group == "sapling" and name == "mcl_core:sapling" and 1 or 0
	end,
	get_objects_inside_radius = function() return nearby_objects end,
	hash_node_position = function(pos) return pos.x .. ":" .. pos.y .. ":" .. pos.z end,
	register_globalstep = function(callback) globalstep = callback; table.insert(all_steps, callback) end,
	log = function(level, message) table.insert(logged, message) end,
	pos_to_string = function(pos) return "(" .. pos.x .. "," .. pos.y .. "," .. pos.z .. ")" end,
}
vector = {
	new = function(pos) return {x = pos.x, y = pos.y, z = pos.z} end,
	zero = function() return {x = 0, y = 0, z = 0} end,
	round = function(pos) return {x = math.floor(pos.x + 0.5), y = math.floor(pos.y + 0.5), z = math.floor(pos.z + 0.5)} end,
	distance = function(a, b)
		local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
		return math.sqrt(x * x + y * y + z * z)
	end,
}
mcl_beds = {get_bed_top = function(pos)
	return {x = pos.x, y = pos.y + 1, z = pos.z}
end}
mcl_mobs = {mob_class = {}}

local def = {
	on_activate = function() end,
	do_custom = function() end,
}
local install_nav, nav = dofile("navigation.lua")
install_nav(def)

local entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
assert(def.gopath(entity, entity._bed, function() end, true))
settle()
assert(entity._villages_bed_route.status == "travelling" and entity.state == "gowp")
assert(not (entity._target.x == 0 and entity._target.z == 0), "the walk ends beside the bed")
entity.callback_arrived(entity)
assert(entity.order == "sleep")
assert(entity._villages_bed_route.status == "arrived")

-- A pane is non-walkable but has collision geometry, so it cannot be used as
-- a standing position beside a bed.
glass_pane = true
local pane_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
assert(def.gopath(pane_entity, pane_entity._bed, nil, true))
settle()
assert(pane_entity.state == "gowp" and not (pane_entity._target.x == 1 and pane_entity._target.z == 0))
glass_pane = false

-- The standing box needs a clear head node as well as a clear feet node.
low_ceiling = true
local low_ceiling_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
assert(def.gopath(low_ceiling_entity, low_ceiling_entity._bed, nil, true))
settle()
assert(low_ceiling_entity.state == "gowp" and not (low_ceiling_entity._target.x == 1 and low_ceiling_entity._target.z == 0))
low_ceiling = false

-- The planner keeps the whole villager clear of anything at head height, like
-- the wall posts beside a tavern's steps (#93).
low_ceiling = true
local overhang_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(overhang_def)
local overhang_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
assert(overhang_def.gopath(overhang_entity, overhang_entity._bed, nil, true))
settle()
assert(overhang_entity.state == "gowp")
for _, waypoint in ipairs(overhang_entity.waypoints) do
	assert(not (waypoint.pos.x == 1 and waypoint.pos.z == 0), "the planner's route keeps clear of the overhang")
end

-- A trip this module does not otherwise manage (a keeper to its jukebox, a
-- guest to its seat) is planned the same way, to the target itself when a
-- villager can stand there.
local detour_arrivals = 0
local detour_arrived = function() detour_arrivals = detour_arrivals + 1 end
local detour_entity = {
	_jobsite = {x = 50, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
timeofday = 0.3
assert(overhang_def.gopath(detour_entity, {x = -2, y = 0, z = 0}, detour_arrived, true))
settle()
timeofday = 0.8
assert(detour_entity.state == "gowp" and detour_entity._target.x == -2 and detour_entity._target.z == 0,
	"an unmanaged trip keeps its own target")
detour_entity.callback_arrived(detour_entity)
assert(detour_arrivals == 1, "and its own arrival callback")
for _, waypoint in ipairs(detour_entity.waypoints) do
	assert(not (waypoint.pos.x == 1 and waypoint.pos.z == 0), "the detour keeps clear of the overhang")
end
-- A sapling is stepped around (a tree grown around a villager suffocates it), unless
-- the walk ends on it.
sapling_cells["3:0:0"] = true
local sapling_entity = {
	_jobsite = {x = 50, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
timeofday = 0.3
assert(overhang_def.gopath(sapling_entity, {x = -2, y = 0, z = 0}, nil, true))
settle()
timeofday = 0.8
assert(sapling_entity.state == "gowp")
for _, waypoint in ipairs(sapling_entity.waypoints) do
	assert(not (waypoint.pos.x == 3 and waypoint.pos.z == 0), "around the sapling")
end
local onto_entity = {
	_jobsite = {x = 50, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 2} end,
		set_velocity = function() end,
	},
}
timeofday = 0.3
assert(overhang_def.gopath(onto_entity, {x = 3, y = 0, z = 0}, nil, true))
settle()
timeofday = 0.8
assert(onto_entity.state == "gowp" and onto_entity._target.x == 3, "a sapling it walks to is reached")
sapling_cells["3:0:0"] = nil

-- When no route exists, the failure is recorded so that vanilla's
-- ready_to_path holds off the next attempt.
support_available = false
local stuck_entity = {
	_jobsite = {x = 50, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
timeofday = 0.3
assert(overhang_def.gopath(stuck_entity, {x = -2, y = 0, z = 0}, nil, true) == false, "nowhere to stand")
settle()
timeofday = 0.8
assert(stuck_entity.state == "stand" and stuck_entity._pf_last_failed, "a failed trip sets the pathfinding cooldown")
support_available = true
low_ceiling = false

def.do_custom(entity, 0.1)
settle()
assert(entity._villages_bed_route.status == "arrived")

local failed_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(failed_def)
support_available = false
local failed_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(not failed_def.gopath(failed_entity, failed_entity._bed, nil, true))
assert(failed_entity.state == "stand")
assert(failed_entity._villages_bed_route.status == "retry")
assert(failed_entity._villages_bed_route.reason:find("no safe standing", 1, true))
assert(not failed_entity._villages_bed_route.target)
support_available = true

-- A bottom slab is a real half-height floor and may be used for an approach.
support_node = "test:low_slab"
local slab_support_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0.5, z = 0} end,
		set_velocity = function() end,
	},
}
assert(def.gopath(slab_support_entity, slab_support_entity._bed, nil, true))
settle()
assert(slab_support_entity._villages_bed_route.status == "travelling", "plans an approach on a bottom slab")

-- Fallback routes still reject fences, trapdoors and hazards as support.
for _, unsafe_support in ipairs({"test:fence", "test:trapdoor", "test:cactus"}) do
	support_node = unsafe_support
	local unsafe_entity = {
		_bed = {x = 0, y = 0, z = 0}, state = "stand",
		object = {
			get_pos = function() return {x = 5, y = 0, z = 0} end,
			set_velocity = function() end,
		},
	}
	assert(not failed_def.gopath(unsafe_entity, unsafe_entity._bed, nil, true))
	assert(unsafe_entity._villages_bed_route.reason:find("no safe standing", 1, true))
end
support_node = "test:stair"
local stair_support_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(def.gopath(stair_support_entity, stair_support_entity._bed, nil, true))
settle()
support_node = "stone"

local cooldown_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(cooldown_def)
local cooldown_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand", _pf_last_failed = os.time(),
	ready_to_path = function() return false end,
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(not cooldown_def.gopath(cooldown_entity, cooldown_entity._bed, nil, true))
assert(cooldown_entity._villages_bed_route.reason == "pathfinder cooldown")

local fallback_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(fallback_def)
local fallback_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(fallback_def.gopath(fallback_entity, fallback_entity._bed, nil, true))
settle()
assert(fallback_entity.state == "gowp")
assert(fallback_entity.current_target and fallback_entity.waypoints)

local door_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(door_def)
wooden_door = true
local door_node = minetest.get_node_or_nil
minetest.get_node_or_nil = function(pos)
	-- Force the only valid bed approach to be beyond the door; otherwise the
	-- cost-aware planner correctly chooses a shorter route around it.
	if pos.y == -1 and pos.z ~= 0 then return {name = "air"} end
	return door_node(pos)
end
local door_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(door_def.gopath(door_entity, door_entity._bed, nil, true))
settle()
local opens_door = door_entity.current_target.action and door_entity.current_target.action.action == "open"
for _, waypoint in ipairs(door_entity.waypoints) do
	if waypoint.action and waypoint.action.action == "open" then opens_door = true end
end
assert(opens_door)

-- A route that starts on the cell in front of the door keeps that cell's open
-- action: the start waypoint is dropped as "already there", and with it the
-- action that opens the door, so the villager walked into the closed door and
-- stood there (#202).
local at_door_pos = {x = 2.4, y = 0, z = 0}
local door_actions = {}
local at_door_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return at_door_pos end,
		set_velocity = function() end,
		get_velocity = function() return vector.zero() end,
		get_yaw = function() return 0 end,
	},
	do_pathfind_action = function(_, action) table.insert(door_actions, action) end,
}
assert(door_def.gopath(at_door_entity, at_door_entity._bed, nil, true))
settle()
local door_in_front = at_door_entity.current_target.action and at_door_entity.current_target.action.action == "open"
assert(door_in_front, "a route starting in front of a door must still open it")
-- The follower works that door as its step once on the cell's centre.
local follower_def = {check_gowp = function() end}
dofile("follower.lua").install(follower_def)
at_door_pos = {x = 2, y = 0, z = 0}
follower_def.check_gowp(at_door_entity, 0.1)
assert(#door_actions == 1 and door_actions[1].action == "open" and door_actions[1].target.x == 1,
	"the follower must open the door at the start cell")

-- The same with the door cell itself as the destination.
local to_door_actions = {}
local to_door_pos = {x = 2.4, y = 0, z = 0}
local to_door_entity = {
	state = "stand",
	object = {
		get_pos = function() return to_door_pos end,
		set_velocity = function() end,
		get_velocity = function() return vector.zero() end,
		get_yaw = function() return 0 end,
	},
	do_pathfind_action = function(_, action) table.insert(to_door_actions, action) end,
}
assert(door_def.gopath(to_door_entity, {x = 1, y = 0, z = 0}, nil, true))
settle()
assert(to_door_entity.current_target.action and to_door_entity.current_target.action.action == "open",
	"a route to the door cell from the cell in front of it must open the door")
to_door_pos = {x = 2, y = 0, z = 0}
follower_def.check_gowp(to_door_entity, 0.1)
assert(#to_door_actions == 1 and to_door_actions[1].action == "open")

-- A villager standing in the door's own cell, with the door shut, opens it
-- before leaving across the leaf.
local in_door_actions = {}
local in_door_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 1, y = 0, z = 0} end,
		set_velocity = function() end,
	},
	do_pathfind_action = function(_, action) table.insert(in_door_actions, action) end,
}
assert(door_def.gopath(in_door_entity, in_door_entity._bed, nil, true))
settle()
assert(in_door_entity.current_target.action and in_door_entity.current_target.action.action == "open"
	and in_door_entity.current_target.action.target.x == 1, "a route starting in the door's cell must open it")
minetest.get_node_or_nil = door_node
wooden_door = false

-- A waypoint's action fires when the mover leaves it for the next one. When
-- the destination sits just past a door, the door is the second-to-last
-- waypoint and the destination itself is last, so a close action attached to
-- the destination would never fire. It must close on arrival instead (#60).
local trailing_close_action = nil
local trailing_door_def = {
	on_activate = function() end,
	do_custom = function() end,
	do_pathfind_action = function(_, action) trailing_close_action = action end,
}
dofile("navigation.lua")(trailing_door_def)
local trailing_door_node = minetest.get_node_or_nil
minetest.get_node_or_nil = function(pos)
	if pos.y == -1 and pos.z ~= 0 then return {name = "air"} end
	if pos.x == 2 and pos.y == 0 and pos.z == 0 then return {name = "mcl_doors:wooden_door_b_1"} end
	return trailing_door_node(pos)
end
local trailing_door_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	do_pathfind_action = trailing_door_def.do_pathfind_action,
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(trailing_door_def.gopath(trailing_door_entity, trailing_door_entity._bed, nil, true))
settle()
local no_close_waypoint = trailing_door_entity.current_target.action == nil
for _, waypoint in ipairs(trailing_door_entity.waypoints) do
	if waypoint.action and waypoint.action.action == "close" then no_close_waypoint = false end
end
assert(no_close_waypoint, "a close action must not be attached to the final waypoint")
trailing_door_entity.callback_arrived(trailing_door_entity)
assert(trailing_close_action and trailing_close_action.action == "close" and trailing_close_action.target.x == 2,
	"arrival must close the door just behind the destination")

-- A stale native callback from a superseded route must not close its old
-- trailing door, just as it must not complete the wrapped arrival callback.
trailing_close_action = nil
local superseded_trailing_entity = {
	_bed = {x = 0, y = 0, z = 0}, state = "stand",
	do_pathfind_action = trailing_door_def.do_pathfind_action,
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(trailing_door_def.gopath(superseded_trailing_entity, superseded_trailing_entity._bed, nil, true))
settle()
local stale_trailing_arrived = superseded_trailing_entity.callback_arrived
superseded_trailing_entity.state = "stand"
assert(trailing_door_def.gopath(superseded_trailing_entity, superseded_trailing_entity._bed, nil, true))
settle()
stale_trailing_arrived(superseded_trailing_entity)
assert(not trailing_close_action, "a superseded route must not close its old trailing door")
minetest.get_node_or_nil = trailing_door_node

-- A stair presents a full vertical face from the side, not just the low front
-- face. The fallback planner must jump directly onto it from any cardinal
-- direction rather than needing to detour to a particular facing side (#64).
local stair_side_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(stair_side_def)
local stair_side_node = minetest.get_node_or_nil
minetest.get_node_or_nil = function(pos)
	if pos.x == 0 and pos.y == 1 and pos.z == 0 then return {name = "mcl_beds:bed_red_bottom"} end
	if pos.x == 0 and pos.y == 0 and pos.z == 0 then return {name = "air"} end
	-- The only support at the bed's height is the top of this stair, one node
	-- to its side rather than in front of it.
	if pos.x == 1 and pos.y == 0 and pos.z == 0 then return {name = "test:stair"} end
	-- Support only the corridor leading to that side. Every other direction
	-- into the bed's approach is unsupported, so reaching it can only happen
	-- by jumping onto the stair from here, not by detouring to some other
	-- side the default floor would otherwise make just as easy.
	if pos.y == -1 and not (pos.z == 0 and pos.x >= 1) then return {name = "air"} end
	return stair_side_node(pos)
end
local stair_side_entity = {
	_bed = {x = 0, y = 1, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(stair_side_def.gopath(stair_side_entity, stair_side_entity._bed, nil, true))
settle()
assert(stair_side_entity._target and stair_side_entity._target.x == 1
	and stair_side_entity._target.y == 1 and stair_side_entity._target.z == 0,
	"the planner must reach the bed by jumping onto the stair from its side")
-- Pin the actual rise edge, not just the final target, so a regression that
-- reached the same target by some other means would still be caught.
local side_rise = stair_side_entity.waypoints[#stair_side_entity.waypoints - 1].pos
local side_arrival = stair_side_entity.waypoints[#stair_side_entity.waypoints].pos
assert(side_rise.x == 2 and side_rise.y == 0 and side_rise.z == 0
	and side_arrival.x == 1 and side_arrival.y == 1 and side_arrival.z == 0,
	"the route must rise directly from the stair's side, not some other approach")
minetest.get_node_or_nil = stair_side_node

local proactive_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(proactive_def)
local proactive_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "walk",
	gopath = proactive_def.gopath,
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
-- Supply the bed claim required by the proactive controller. A player claim on
-- either bed half must suppress the trip, just as it suppresses sleeping.
local top_claimed_by_player = false
minetest.get_meta = function(pos)
	return {get_string = function(_, name)
		if name == "villager" and pos.y == 0
			and (pos.x == 0 or (jobsite_claimed and pos.x == 10)) then return "villager-1" end
		if name == "player" and top_claimed_by_player and pos.y == 1 then return "player" end
		return ""
	end, set_string = function() end}
end
proactive_def.do_custom(proactive_entity, 0.1)
settle()
assert(proactive_entity._target and not (proactive_entity._target.x == 0 and proactive_entity._target.z == 0))
assert(proactive_entity._villages_bed_route.status == "travelling")

top_claimed_by_player = true
local blocked_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "walk",
	gopath = proactive_def.gopath,
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
proactive_def.do_custom(blocked_entity, 0.1)
settle()
assert(not blocked_entity._target)
assert(not blocked_entity._villages_bed_route)
assert(blocked_entity._bed == nil, "a player's respawn bed is let go")

-- A villager already standing near its claimed bed at nightfall needs no
-- trip, but must still get order = "sleep" promptly rather than waiting on
-- VoxeLibre's five-second do_activity poll (#61).
top_claimed_by_player = false
local already_home_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "stand",
	gopath = proactive_def.gopath,
	object = {
		get_pos = function() return {x = 1, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
proactive_def.do_custom(already_home_entity, 0.1)
settle()
assert(not already_home_entity._target, "an already-close villager must not be sent on a bed trip")
assert(already_home_entity.order == "sleep",
	"an already-close villager must get order = sleep immediately, not after VoxeLibre's poll")

-- VoxeLibre chooses and claims the jobsite. During its existing work periods,
-- adapt only the trip to that claimed solid node into a safe approach route.
timeofday = 0.4
local callback_target = nil
local job_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(job_def)
local job_entity = {
	_id = "villager-1", _jobsite = {x = 10, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 15, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
timeofday = 0.7
assert(job_def.gopath(job_entity, job_entity._jobsite, nil, true))
settle()
assert(job_entity._villages_goto_route and job_entity.state == "gowp", "outside work hours the trip is unmanaged")
assert(not job_entity._villages_job_route)
job_entity.state = "stand"

timeofday = 0.4
assert(job_def.gopath(job_entity, job_entity._jobsite, function(_, target)
	callback_target = target
end, true))
settle()
local job_target = job_entity._target
assert(job_target and not (job_target.x == 10 and job_target.z == 0))
assert(job_entity._villages_job_route.status == "travelling")
job_entity.callback_arrived(job_entity)
assert(job_entity._villages_job_route.status == "arrived")
assert(callback_target and callback_target.x == job_target.x and callback_target.z == job_target.z)

-- Getting off the top of a stair is a plain one-node drop to a lower,
-- supported neighbor; it must not be treated as needing a detour around to
-- the stair's low front face (#64).
local off_stair_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(off_stair_def)
local off_stair_node = minetest.get_node_or_nil
minetest.get_node_or_nil = function(pos)
	if pos.x == 9 and pos.y == 0 and pos.z == 0 then return {name = "test:stair"} end
	return off_stair_node(pos)
end
local off_stair_entity = {
	_id = "villager-1", _jobsite = {x = 10, y = 0, z = 0}, state = "stand",
	object = {
		-- Standing on top of the stair, one node higher and to the side of the
		-- jobsite's own approach column.
		get_pos = function() return {x = 9, y = 1, z = 0} end,
		set_velocity = function() end,
	},
}
assert(off_stair_def.gopath(off_stair_entity, off_stair_entity._jobsite, nil, true))
settle()
assert(off_stair_entity.current_target and #off_stair_entity.waypoints == 0,
	"stepping off the stair must be a direct one-node drop, not a detour")
minetest.get_node_or_nil = off_stair_node

jobsite_present = false
job_entity._villages_job_route = nil
job_entity.state = "stand"
assert(job_def.gopath(job_entity, job_entity._jobsite, nil, true))
settle()
assert(job_entity._villages_goto_route and not job_entity._villages_job_route, "a missing jobsite is no managed trip")

-- When native look_for_job sends its nearest raw node to gopath, redirect the
-- trip to the nearest *reachable* free station.  The first candidate lacks a
-- safe cardinal approach; importantly, no claim is made by this layer.
jobsite_present = true
jobsite_claimed = false
search_sites = {{x = 20, y = 0, z = 0}, {x = 30, y = 0, z = 0}}
local original_node = minetest.get_node_or_nil
minetest.get_node_or_nil = function(pos)
	-- The four cells beside the site at x = 20 have no floor.
	if pos.y == -1 and math.abs(pos.x - 20) + math.abs(pos.z) == 1 then return {name = "air"} end
	return original_node(pos)
end
local searching_entity = {
	_id = "villager-1", state = "stand",
	object = {
		get_pos = function() return {x = 15, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(job_def.gopath(searching_entity, {x = 10, y = 0, z = 0}, nil, true))
settle()
assert(searching_entity._target and searching_entity._target.x >= 29)
assert(searching_entity._villages_job_search_route.status == "travelling")
assert(not searching_entity._jobsite)
minetest.get_node_or_nil = original_node
search_sites = {}
jobsite_claimed = true

-- job_seek.lua's search plans only to the block it chose.
do
	local asked
	local real_find = minetest.find_nodes_in_area
	minetest.find_nodes_in_area = function(minp, maxp, names)
		if names[1] ~= "group:water" then asked = {minp = minp, maxp = maxp, names = names} end
		return real_find(minp, maxp, names)
	end
	jobsite_present = true
	jobsite_claimed = false
	search_sites = {{x = 30, y = 0, z = 0}}
	-- Its own copy of the module: the mark is kept per copy, and the game loads one.
	local install_farm, farm_nav = dofile("navigation.lua")
	local farm_def = {on_activate = function() end, do_custom = function() end, gopath = function() return true end}
	install_farm(farm_def)
	local farm_seeker = {
		_id = "villager-1", state = "stand",
		gopath = function(self, ...) return farm_def.gopath(self, ...) end,
		object = {
			get_pos = function() return {x = 15, y = 0, z = 0} end,
			set_velocity = function() end,
		},
	}
	asked = nil
	assert(farm_nav.seek_job(farm_seeker, {x = 30, y = 0, z = 0}))
	settle()
	assert(asked == nil, "no box is searched")
	assert(farm_seeker._villages_job_search_route.status == "travelling")
	assert(farm_seeker._target and farm_seeker._target.x >= 29)
	assert(not farm_seeker._jobsite)
	-- The next search, not job_seek.lua's, is the ordinary one.
	local ordinary = {
		_id = "villager-1", state = "stand",
		object = {
			get_pos = function() return {x = 15, y = 0, z = 0} end,
			set_velocity = function() end,
		},
	}
	assert(farm_def.gopath(ordinary, {x = 10, y = 0, z = 0}, nil, true))
	settle()
	assert(#asked.names > 1 and asked.maxp.x == 15 + 48)
	minetest.find_nodes_in_area = real_find
	search_sites = {}
	jobsite_claimed = true
end

-- A search with no viable station is reported as a local retry instead of
-- sending the villager back to the known-bad raw-node route.
jobsite_claimed = false
search_sites = {{x = 20, y = 0, z = 0}}
minetest.get_node_or_nil = function(pos)
	-- The four cells beside the site at x = 20 have no floor.
	if pos.y == -1 and math.abs(pos.x - 20) + math.abs(pos.z) == 1 then return {name = "air"} end
	return original_node(pos)
end
local no_site_entity = {
	_id = "villager-1", state = "stand",
	object = {
		get_pos = function() return {x = 15, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(job_def.gopath(no_site_entity, {x = 10, y = 0, z = 0}, nil, true))
assert(no_site_entity._villages_job_search_route.status == "planning", "the search waits its turn")
settle()
assert(no_site_entity._villages_job_search_route.status == "retry")
assert(no_site_entity._villages_job_search_route.reason == "no reachable unclaimed workstation")
local scans_after_failure = job_search_scans
assert(not job_def.gopath(no_site_entity, {x = 10, y = 0, z = 0}, nil, true))
assert(job_search_scans == scans_after_failure, "job-search retry must not rescan during its cooldown")
minetest.get_node_or_nil = original_node
search_sites = {}
jobsite_claimed = true

-- A cleric's pulpit (cleric.lua) is claimed by this mod, not vanilla, but trips
-- to it get the same managed routes: a search trip arrives beside the pulpit,
-- and so does the commute to a claimed one (#125).
local pulpit_claimed = false
local pulpit_node, pulpit_meta = minetest.get_node_or_nil, minetest.get_meta
minetest.get_node_or_nil = function(pos)
	if pos.x == 40 and pos.y == 0 and pos.z == 0 then return {name = "living_villages:pulpit"} end
	return pulpit_node(pos)
end
minetest.get_meta = function(pos)
	if pos.x == 40 and pos.y == 0 and pos.z == 0 then
		return {get_string = function(_, name)
			return name == "villager" and pulpit_claimed and "villager-1" or ""
		end}
	end
	return pulpit_meta(pos)
end
local pulpit_arrivals = 0
local pulpit_seeker = {
	_id = "villager-1", state = "stand",
	object = {get_pos = function() return {x = 35, y = 0, z = 0} end, set_velocity = function() end},
}
assert(job_def.gopath(pulpit_seeker, {x = 40, y = 0, z = 0}, function() pulpit_arrivals = pulpit_arrivals + 1 end, true))
settle()
local pulpit_target = pulpit_seeker._target
assert(pulpit_target and math.abs(pulpit_target.x - 40) + math.abs(pulpit_target.z) == 1 and pulpit_target.y == 0,
	"a pulpit trip ends on a cardinal neighbor, where the claim on arrival finds it")
assert(pulpit_seeker._villages_job_search_route.status == "travelling")
pulpit_seeker.callback_arrived(pulpit_seeker)
assert(pulpit_arrivals == 1 and pulpit_seeker._villages_job_search_route.status == "arrived")

local failing_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(failing_def)
pulpit_claimed = true
local pulpit_cleric = {
	_id = "villager-1", _jobsite = {x = 40, y = 0, z = 0}, state = "stand",
	object = {get_pos = function() return {x = 35, y = 0, z = 0} end, set_velocity = function() end},
}
assert(failing_def.gopath(pulpit_cleric, pulpit_cleric._jobsite, nil, true),
	"the planner routes the commute to a claimed pulpit")
settle()
assert(pulpit_cleric._villages_job_route.status == "travelling")
minetest.get_node_or_nil, minetest.get_meta = pulpit_node, pulpit_meta
pulpit_claimed = false

-- If an accepted bed route stalls, planner recovery must retain the original
-- caller's arrival callback just as it does for jobsites.
jobsite_present = true
top_claimed_by_player = false
local bed_callback_called = false
local recovery_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(recovery_def)
local recovery_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
timeofday = 0.8
assert(recovery_def.gopath(recovery_entity, recovery_entity._bed, function()
	bed_callback_called = true
end, true))
recovery_entity.state = "stand"
recovery_def.do_custom(recovery_entity, 0.1)
settle()
assert(recovery_entity.state == "gowp")
recovery_entity.callback_arrived(recovery_entity)
assert(bed_callback_called)

-- A fallback planner failure is preserved in route diagnostics instead of being
-- reported as a generic native-path cancellation.
local exhausted_recovery_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(recovery_def.gopath(exhausted_recovery_entity, exhausted_recovery_entity._bed, nil, true))
settle()
exhausted_recovery_entity.state = "stand"
support_available = false
local no_bed_approach_node = minetest.get_node_or_nil
minetest.get_node_or_nil = function(pos)
	if pos.y == -1 and pos.x >= 4 then return {name = "stone"} end
	return no_bed_approach_node(pos)
end
exhausted_recovery_entity._villages_follow_failed = {reason = "no progress along the route"}
recovery_def.do_custom(exhausted_recovery_entity, 0.1)
settle()
assert(exhausted_recovery_entity._villages_bed_route.status == "retry")
assert(exhausted_recovery_entity._villages_bed_route.reason:find("stair planner", 1, true))
assert(exhausted_recovery_entity._villages_bed_route.reason:find("after 0 nodes", 1, true))
assert(exhausted_recovery_entity._villages_bed_route.planner.searched == 0)
minetest.get_node_or_nil = no_bed_approach_node
support_available = true

-- A wooden door that becomes iron after planning ends the follower's walk
-- (follower.lua gives up on a blocked door), and the planner plans again.
local changed_door_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "gowp",
	_villages_bed_route = {status = "travelling", id = 1, target = {x = -1, y = 0, z = 0}},
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
iron_door = true
recovery_def.do_pathfind_action(changed_door_entity, {
	type = "door", action = "open", target = {x = 1, y = 0, z = 0},
})
assert(changed_door_entity._villages_blocked_door)
changed_door_entity.state = "stand"
changed_door_entity._villages_follow_failed = {reason = "door cannot be crossed"}
recovery_def.do_custom(changed_door_entity, 0.1)
settle()
assert(changed_door_entity.state == "gowp" and changed_door_entity._villages_bed_route.replans == 1)
iron_door = false

-- A villager pressed against an iron door stands in the door's cell. Its walk
-- starts on its own side of the leaf, never across it inside the house, where
-- the way on looked free and it pushed at the door for ever (the Mod world).
-- param2 3 puts the leaf on the east edge; the cell east of the door is nearest.
iron_door, iron_door_param2 = true, 3
local start = nav.walk_start({x = 1.05, y = 0.5, z = 0})
assert(start and start.x <= 1, "a walk must not start across the iron door's leaf")
-- Without the door the nearest cell is east, as before.
iron_door = false
start = nav.walk_start({x = 1.05, y = 0.5, z = 0})
assert(start.x == 1 or start.x == 2)
iron_door, iron_door_param2 = false, nil

-- A work-period interruption invalidates a farm route and its chosen crop as
-- one unit, so farmer.lua can choose a fresh crop next time work begins.
timeofday = 0.7
local interrupted_farmer = {
	_villages_farm_target = {x = 2, y = 0, z = 0},
	_villages_farm_route = {status = "travelling"},
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
job_def.do_custom(interrupted_farmer, 0.1)
settle()
assert(not interrupted_farmer._villages_farm_route)
assert(not interrupted_farmer._villages_farm_target)

-- #72: a fisherman travels to a stand at the water's edge, mirroring the
-- farm-plot destination but standing beside the water rather than at an
-- already-claimed node.
timeofday = 0.4
local fish_site = {x = 50, y = 0, z = 0}
water_source_nodes[fish_site.x .. ":" .. fish_site.y .. ":" .. fish_site.z] = "mcl_core:water_source"
local fish_entity = {
	_id = "villager-1", _villages_fish_target = vector.new(fish_site), state = "stand",
	object = {
		get_pos = function() return {x = 55, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
local fish_arrived_called = false
assert(job_def.gopath(fish_entity, fish_entity._villages_fish_target, function()
	fish_arrived_called = true
end, true))
settle()
assert(fish_entity._target and not (fish_entity._target.x == fish_site.x and fish_entity._target.z == fish_site.z),
	"the fisherman must stand beside the water, not on it")
assert(fish_entity._villages_fish_route.status == "travelling")
fish_entity.callback_arrived(fish_entity)
assert(fish_entity._villages_fish_route.status == "arrived")
assert(fish_arrived_called)

-- A stand already occupied by another loaded villager is skipped for an
-- unoccupied one instead of failing the whole route.
fish_entity._villages_fish_route = nil
fish_entity.state = "stand"
local original_objects_near = minetest.get_objects_inside_radius
local occupied_stand = {x = fish_site.x + 1, y = 0, z = fish_site.z}
minetest.get_objects_inside_radius = function(pos)
	if pos.x == occupied_stand.x and pos.y == occupied_stand.y and pos.z == occupied_stand.z then
		return {{get_luaentity = function() return {name = "mobs_mc:villager"} end}}
	end
	return {}
end
assert(job_def.gopath(fish_entity, fish_entity._villages_fish_target, nil, true))
settle()
assert(not (fish_entity._target.x == occupied_stand.x and fish_entity._target.z == occupied_stand.z),
	"an occupied stand must be skipped for another candidate")
minetest.get_objects_inside_radius = original_objects_near

-- Every candidate stand occupied is reported as no safe standing space,
-- exactly like a bed or jobsite with no free approach.
fish_entity._villages_fish_route = nil
fish_entity.state = "stand"
nearby_objects = {{get_luaentity = function() return {name = "mobs_mc:villager"} end}}
assert(not job_def.gopath(fish_entity, fish_entity._villages_fish_target, nil, true))
assert(fish_entity._villages_fish_route.status == "retry")
assert(fish_entity._villages_fish_route.reason:find("no safe standing", 1, true))
nearby_objects = {}

-- #72 review fix: a natural shore commonly sits a block above the water's
-- own surface (sand or dirt right up to and including the water's own y
-- level), so the walkable stand is the block on top of that shore, not
-- beside it at the water's own height. raised_ok must find that stand
-- instead of reporting "no safe standing space" against an anchor whose
-- only dry neighbors are solid ground, not open air, at the water's height.
local raised_fish_site = {x = 60, y = 0, z = 0}
water_source_nodes[raised_fish_site.x .. ":" .. raised_fish_site.y .. ":" .. raised_fish_site.z] = "mcl_core:water_source"
for _, offset in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
	local shore = {x = raised_fish_site.x + offset[1], y = raised_fish_site.y, z = raised_fish_site.z + offset[2]}
	raised_shore_nodes[shore.x .. ":" .. shore.y .. ":" .. shore.z] = "stone"
end
local raised_fish_entity = {
	_id = "villager-1", _villages_fish_target = vector.new(raised_fish_site), state = "stand",
	object = {
		get_pos = function() return {x = 65, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(job_def.gopath(raised_fish_entity, raised_fish_entity._villages_fish_target, nil, true),
	"a raised (sand-at-water-level) shore must still yield a route, not \"no safe standing space\"")
settle()
assert(raised_fish_entity._target and raised_fish_entity._target.y == 1,
	"the stand must be one block above the water's own height, on top of the shore")
water_source_nodes[raised_fish_site.x .. ":" .. raised_fish_site.y .. ":" .. raised_fish_site.z] = nil
raised_shore_nodes = {}

-- A work-period interruption invalidates a fish route and its target as one
-- unit, so fisherman.lua can choose a fresh spot next time work begins.
timeofday = 0.7
local interrupted_fisherman = {
	_villages_fish_target = {x = 2, y = 0, z = 0},
	_villages_fish_route = {status = "travelling"},
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
job_def.do_custom(interrupted_fisherman, 0.1)
settle()
assert(not interrupted_fisherman._villages_fish_route)
assert(not interrupted_fisherman._villages_fish_target)
water_source_nodes[fish_site.x .. ":" .. fish_site.y .. ":" .. fish_site.z] = nil

-- A close action waits while another villager is actively crossing the same
-- wooden door, then uses the normal mob close action once the doorway clears.
wooden_door = true
local closed_action = nil
local door_action_def = {
	on_activate = function() end,
	do_custom = function() return false end,
	do_pathfind_action = function(_, action) closed_action = action end,
}
dofile("navigation.lua")(door_action_def)
local door_entity = {
	state = "gowp",
	object = {
		set_velocity = function() end,
		get_pos = function() return {x = 0, y = 0, z = 0} end,
		get_luaentity = function() return {name = "mobs_mc:villager", state = "gowp"} end,
	},
}
nearby_objects = {{
	get_luaentity = function() return {name = "mobs_mc:villager", state = "gowp"} end,
}}
local close = {type = "door", action = "close", target = {x = 1, y = 0, z = 0}}
door_action_def.do_pathfind_action(door_entity, close)
assert(not closed_action)
assert(globalstep)
-- The initiating villager can still be pathfinding just past the doorway; it
-- must not prevent its own deferred close from being retried.
nearby_objects = {door_entity.object}
door_action_def.on_activate(door_entity)
globalstep(0.1)
assert(closed_action == close)
wooden_door = false

-- The door cell of #121 is entered from the north and left to the east, and the
-- door was left open with its leaf along the east edge. Vanilla leaves an open
-- door alone, and the villager pushes at the leaf; closing it swings the leaf
-- to the south edge and clears the turn.
local turn_actions = {}
local turn_def = {
	on_activate = function() end,
	do_custom = function() return false end,
	do_pathfind_action = function(_, action) table.insert(turn_actions, action) end,
}
dofile("navigation.lua")(turn_def)
local function door_walker(from, to)
	return {
		state = "gowp",
		object = {set_velocity = function() end, get_pos = function() return from end},
		current_target = {pos = from},
		waypoints = {{pos = {x = 1, y = 0, z = 0}}, {pos = to}},
	}
end
local open_door = {type = "door", action = "open", target = {x = 1, y = 0, z = 0}}
wooden_door = true
door_name, door_param2 = "mcl_doors:spruce_door_b_2", 3
turn_def.do_pathfind_action(door_walker({x = 1, y = 0, z = -1}, {x = 2, y = 0, z = 0}), open_door)
assert(#turn_actions == 1 and turn_actions[1].action == "close"
	and turn_actions[1].target.x == 1, "an open door whose leaf blocks the turn must be closed")
-- A straight crossing from the north is clear of that leaf, so it stays as it is.
turn_actions = {}
turn_def.do_pathfind_action(door_walker({x = 1, y = 0, z = -1}, {x = 1, y = 0, z = 1}), open_door)
assert(#turn_actions == 0)
-- A closed door in the way of a straight crossing is opened, as before.
door_name, door_param2 = "mcl_doors:wooden_door_b_1", 0
turn_def.do_pathfind_action(door_walker({x = 1, y = 0, z = -1}, {x = 1, y = 0, z = 1}), open_door)
assert(#turn_actions == 1 and turn_actions[1].action == "open")
-- The native mover fires a second open action from the door cell itself. It
-- must keep the entry the first one saw, not read the entry as empty and swing
-- a closed door's leaf onto the edge the villager is still coming in by.
turn_actions = {}
door_name, door_param2 = "mcl_doors:wooden_door_b_1", 0
local native = door_walker({x = 0, y = 0, z = 0}, {x = 2, y = 0, z = 0})
native.current_target = {pos = {x = 0, y = 0, z = 0}}
turn_def.do_pathfind_action(native, open_door)
native.current_target = table.remove(native.waypoints, 1)
turn_def.do_pathfind_action(native, open_door)
assert(#turn_actions == 0, "both actions must leave the door as the first chose")
door_name, door_param2 = "mcl_doors:spruce_door_b_2", 3
-- A route with no way through the door's cell in either state is reported
-- blocked so that the villager replans, and the door is left alone.
turn_actions = {}
door_name, door_param2 = "mcl_doors:spruce_door_b_2", 3
local diagonal = door_walker({x = 1, y = 0, z = -1}, {x = 0, y = 0, z = 1})
diagonal.current_target.pos = {x = 2, y = 0, z = -1}
turn_def.do_pathfind_action(diagonal, open_door)
assert(#turn_actions == 0 and diagonal._villages_blocked_door)
-- Without a route to judge by, the action is vanilla's.
turn_def.do_pathfind_action({object = {set_velocity = function() end}}, open_door)
assert(#turn_actions == 1 and turn_actions[1] == open_door)
wooden_door = false
door_name, door_param2 = "mcl_doors:wooden_door_b_1", nil

-- An iron door is walked through while a player has it open, and never worked:
-- open with its leaf on the east edge, a straight crossing from the north is clear.
iron_door, iron_door_name, iron_door_param2 = true, "mcl_doors:iron_door_b_2", 3
turn_actions = {}
local through_iron = door_walker({x = 1, y = 0, z = -1}, {x = 1, y = 0, z = 1})
turn_def.do_pathfind_action(through_iron, open_door)
assert(#turn_actions == 0 and not through_iron._villages_blocked_door, "an open iron door is crossed as it stands")
-- Shut (leaf on the north edge), the walk gives up rather than open it.
iron_door, iron_door_name, iron_door_param2 = true, "mcl_doors:iron_door_b_1", 0
local shut_iron = door_walker({x = 1, y = 0, z = -1}, {x = 1, y = 0, z = 1})
turn_def.do_pathfind_action(shut_iron, open_door)
assert(#turn_actions == 0 and shut_iron._villages_blocked_door, "a shut iron door ends the walk")
-- Nor does a villager close one behind it.
turn_def.do_pathfind_action(door_walker({x = 1, y = 0, z = 1}, {x = 1, y = 0, z = 2}),
	{type = "door", action = "close", target = {x = 1, y = 0, z = 0}})
assert(#turn_actions == 0, "a villager never closes an iron door")
iron_door, iron_door_param2 = false, nil

-- A canceled or superseded route must not run its old arrival callback.
local ownership_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(ownership_def)
local ownership_callback_calls = 0
local ownership_entity = {
	_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
timeofday = 0.8
assert(ownership_def.gopath(ownership_entity, ownership_entity._bed, function()
	ownership_callback_calls = ownership_callback_calls + 1
end, true))
settle()
local stale_callback = ownership_entity.callback_arrived
local first_route_id = ownership_entity._villages_bed_route.id
ownership_entity.state = "stand"
assert(ownership_def.gopath(ownership_entity, ownership_entity._bed, function()
	ownership_callback_calls = ownership_callback_calls + 1
end, true))
settle()
assert(ownership_entity._villages_bed_route.id ~= first_route_id)
stale_callback(ownership_entity)
assert(ownership_entity._villages_bed_route.status == "travelling")
assert(ownership_callback_calls == 0)
ownership_entity.callback_arrived(ownership_entity)
assert(ownership_entity._villages_bed_route.status == "arrived")
assert(ownership_callback_calls == 1)

local market_walk_entity = {
	_id = "market-walker", state = "stand",
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
assert(ownership_def.gopath(market_walk_entity, {x = 2, y = 0, z = 2}, function() end, true, "market-session"))
settle()
local market_route = market_walk_entity._villages_goto_route
assert(market_route and market_route.market_token == "market-session", "generic goto retains market session identity")
assert(market_walk_entity._villages_follow.route_field == "_villages_goto_route"
	and market_walk_entity._villages_follow.route_id == market_route.id,
	"follower identifies the route it belongs to")
market_walk_entity.callback_arrived(market_walk_entity)
assert(market_walk_entity._villages_goto_route.status == "arrived"
	and market_walk_entity._villages_goto_route.market_token == "market-session",
	"arrival preserves the route's market session identity")

-- Market cleanup can invalidate only its own queued or active goto route.
local market_route_entity = {
	state = "gowp", waypoints = {}, _target = {x = 1},
	_villages_follow = {route_field = "_villages_goto_route", route_id = 41},
	_villages_goto_route = {status = "travelling", id = 41, market_token = "market-a"},
	object = {set_velocity = function() end},
}
assert(nav.cancel_goto(market_route_entity, "market-stale") == false, "stale market session cannot cancel a replacement")
assert(market_route_entity._villages_goto_route.id == 41 and market_route_entity.state == "gowp")
assert(nav.cancel_goto(market_route_entity, "market-a"), "owned market route cancels")
assert(market_route_entity._villages_goto_route == nil and market_route_entity.state == "stand")
local queued_market_route = {_villages_goto_route = {status = "planning", id = 42, market_token = "market-b"}}
assert(nav.cancel_goto(queued_market_route, "market-b"), "owned planning route is invalidated")
assert(queued_market_route._villages_goto_route == nil, "late planner result has no current route identity")

-- Following cancels an owned route instead of allowing recovery to override the
-- player's instruction on the next villager tick.
local following_entity = {
	following = {}, state = "gowp",
	_villages_bed_route = {status = "travelling", id = 1},
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
ownership_def.do_custom(following_entity, 0.1)
settle()
assert(not following_entity._villages_bed_route)
assert(following_entity.state == "stand")
local following_without_route = {
	following = {}, state = "stand",
	_villages_follow = {route_field = "_villages_bed_route", route_id = 2},
	object = {get_pos = function() return {x = 0, y = 0, z = 0} end, set_velocity = function() end},
}
ownership_def.do_custom(following_without_route, 0.1)
settle()
assert(following_without_route._villages_follow ~= nil,
	"canceling absent routes with a stale follower leaves unrelated follower state alone")

local stalled_def = {
	on_activate = function() end,
	do_custom = function() end,
}
dofile("navigation.lua")(stalled_def)

-- Reloading a villager with an owned route clears the native waypoint state as
-- well as Villages' bookkeeping, avoiding an unmanaged resumed trip.
local activated_entity = {
	state = "gowp", _target = {x = 1}, current_target = {pos = {x = 1}}, waypoints = {},
	callback_arrived = function() end,
	_villages_bed_route = {status = "travelling", id = 1},
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
stalled_def.on_activate(activated_entity)
assert(activated_entity.state == "stand")
assert(not activated_entity._target and not activated_entity.current_target and not activated_entity.waypoints)
assert(not activated_entity.callback_arrived and not activated_entity._villages_bed_route)

-- The same reload cleanup applies to an in-progress fishing-spot route.
local activated_fisherman = {
	state = "gowp", _target = {x = 1}, current_target = {pos = {x = 1}}, waypoints = {},
	callback_arrived = function() end,
	_villages_fish_route = {status = "travelling", id = 1}, _villages_fish_target = {x = 1, y = 0, z = 0},
	object = {
		get_pos = function() return {x = 5, y = 0, z = 0} end,
		set_velocity = function() end,
	},
}
stalled_def.on_activate(activated_fisherman)
assert(activated_fisherman.state == "stand")
assert(not activated_fisherman._target and not activated_fisherman.current_target and not activated_fisherman.waypoints)
assert(not activated_fisherman.callback_arrived and not activated_fisherman._villages_fish_route)
assert(not activated_fisherman._villages_fish_target)

-- Regression test (#84): mcl_mobs serializes every field of the entity, so a
-- saved route writes its arrival callback into the staticdata as a dumped Lua
-- function. The engine has already deprecated dumping functions; once it stops
-- supporting them, core.deserialize returns nil for the whole string and the
-- villager loses every saved field -- its _id, bed, jobsite and trades -- with
-- its claims silently orphaned. on_activate discards routes anyway, so none of
-- this trip state may reach the save, and the live entity must keep it.
local saved_fields
local staticdata_def = {
	on_activate = function() end,
	do_custom = function() end,
	get_staticdata = function(self)
		-- mcl_mobs' own: it sets the live mob's state to "stand" as well.
		self.state = "stand"
		saved_fields = {}
		for field, value in pairs(self) do saved_fields[field] = value end
		return "saved"
	end,
}
dofile("navigation.lua")(staticdata_def)

-- #195: the engine saves a block's villagers whenever the block is written, and a
-- door opening or closing writes it. mcl_mobs' get_staticdata sets the live state
-- to "stand", which ended the walk through the door a few seconds later: the route
-- was cancelled and the villager stood short of its bed. The save says "stand"
-- (a reload must not resume a walk) but the live villager keeps walking.
local walking = {_id = "walker", state = "gowp", _villages_follow = {final = {x = 1, y = 0, z = 1}}}
staticdata_def.get_staticdata(walking)
assert(saved_fields.state == "stand", "the saved copy of a walking villager says stand")
assert(walking.state == "gowp", "a save must not end the live villager's walk")
assert(walking._villages_follow, "nor drop the follower's state")
local standing = {_id = "stander", state = "walk"}
staticdata_def.get_staticdata(standing)
assert(standing.state == "stand", "other states are mcl_mobs' own to reset")

local travelling = {
	object = {set_velocity = function() end},
	_villages_bed_route = {status = "travelling", callback = function() end},
	_villages_fish_target = {x = 1, y = 0, z = 1},
	_villages_job_search_diagnostics = {route_id = 12, job_id = 8, state = "yielded"},
	_id = "zoe",
}
assert(staticdata_def.get_staticdata(travelling) == "saved")
assert(saved_fields._id == "zoe", "ordinary villager fields must still be saved")
assert(not saved_fields._villages_bed_route,
	"a route (and the live callback it holds) must not be written to staticdata")
assert(not saved_fields._villages_fish_target,
	"a trip target must not be written to staticdata")
assert(not saved_fields._villages_job_search_diagnostics
	and travelling._villages_job_search_diagnostics.job_id == 8,
	"workstation diagnostics stay live but are omitted from staticdata")
assert(travelling._villages_bed_route and travelling._villages_fish_target,
	"the live villager must keep its trip state across a save")
staticdata_def.on_activate(travelling, "", 0)
assert(not travelling._villages_job_search_diagnostics,
	"workstation diagnostics are discarded on activation")

-- Review of #162: polling, superseded detours and holding a waiting villager.
do
	timeofday = 0.8
	low_ceiling = true
	local hold_def = {
		on_activate = function() end,
		do_custom = function() end,
	}
	dofile("navigation.lua")(hold_def)
	local function new_entity()
		return {
			_id = "villager-1", _bed = {x = 0, y = 0, z = 0}, state = "stand",
			object = {get_pos = function() return {x = 5, y = 0.5, z = 0} end, set_velocity = function() end},
		}
	end
	-- Polling while the search is queued keeps the one route and the one job.
	local polled = new_entity()
	assert(hold_def.gopath(polled, polled._bed, nil, true))
	local first_id = polled._villages_bed_route.id
	assert(polled._villages_bed_route.status == "planning")
	polled._pf_last_failed = os.time()
	assert(hold_def.gopath(polled, polled._bed, nil, true))
	assert(polled._villages_bed_route.id == first_id and polled._villages_bed_route.status == "planning",
		"a repeated gopath reuses the planning route")
	-- The villager is held on every tick, even if vanilla would walk it off.
	polled.state = "walk"
	assert(hold_def.do_custom(polled, 0.1) == false, "a planning villager skips vanilla's states")
	assert(polled.state == "stand", "and stands still")
	settle()
	assert(polled._villages_bed_route.status == "travelling")
	assert(polled._villages_bed_route.id == first_id)

	-- A detour that a later trip superseded must not start.
	local called = {}
	local first_callback = function() called.first = true end
	local second_callback = function() called.second = true end
	local detoured = new_entity()
	detoured._bed = nil
	detoured._jobsite = {x = 50, y = 0, z = 0}
	timeofday = 0.3
	assert(hold_def.gopath(detoured, {x = -2, y = 0, z = 0}, first_callback, true))
	assert(detoured.state == "stand" and hold_def.do_custom(detoured, 0.1) == false, "a detour waits in place")
	low_ceiling = false
	assert(hold_def.gopath(detoured, {x = 8, y = 0, z = 0}, second_callback, true))
	settle()
	timeofday = 0.8
	detoured.callback_arrived(detoured)
	assert(called.second and not called.first, "the superseded detour does not restore its callback")
	assert(detoured.waypoints[#detoured.waypoints].pos.x == 8 or detoured._target.x == 8, "nor its path")
	low_ceiling = false
end

-- The planner chooses every route (#163) and the follower walks it (#164).
do
	timeofday = 0.8
	low_ceiling, wooden_door, glass_pane = false, false, false
	local planner_def = {
		on_activate = function() end,
		do_custom = function() end,
	}
	local install_planner, navigation_api = dofile("navigation.lua")
	install_planner(planner_def)
	local function new_entity(bed)
		return {
			_id = "villager-1", _bed = bed and {x = 0, y = 0, z = 0}, state = "stand", order = "stand",
			gopath = function(...) return planner_def.gopath(...) end,
			object = {get_pos = function() return {x = 5, y = 0.5, z = 0} end, set_velocity = function() end},
		}
	end
	local function ends_at(entity, x)
		local last = entity.waypoints[#entity.waypoints] or entity.current_target
		return last.pos.x == x
	end

	-- A managed trip is planned, then walked by the follower.
	local sleeper = new_entity(true)
	assert(planner_def.gopath(sleeper, sleeper._bed, nil, true))
	assert(sleeper._villages_bed_route.status == "planning")
	assert(sleeper.state == "stand", "a villager waits where it is while the search runs")
	settle()
	assert(sleeper._villages_bed_route.status == "travelling" and sleeper.state == "gowp")
	assert(sleeper._target and sleeper.current_target, "the mover has its target and waypoint")
	sleeper.callback_arrived(sleeper)
	assert(sleeper.order == "sleep" and sleeper._villages_bed_route.status == "arrived")

	-- So is any other trip, to the target itself when a villager can stand there.
	local arrivals = {}
	local walker = new_entity()
	assert(planner_def.gopath(walker, {x = 8, y = 0, z = 0}, function(entity, target)
		table.insert(arrivals, target)
	end, true))
	assert(walker._villages_goto_route.status == "planning" and walker.order == nil)
	-- Polling the same request keeps its one search; another target replaces it.
	local goto_id = walker._villages_goto_route.id
	assert(planner_def.gopath(walker, {x = 8, y = 0, z = 0}, nil, true))
	assert(walker._villages_goto_route.id == goto_id)
	assert(planner_def.do_custom(walker, 0.1) == false, "a waiting villager is held")
	settle()
	assert(walker.state == "gowp" and ends_at(walker, 8) and walker._target.x == 8)
	assert(walker._villages_goto_route.status == "travelling")
	assert(planner_def.gopath(walker, {x = 9, y = 0, z = 0}, nil, true) == nil, "gopath does not interrupt a walk")
	walker.callback_arrived(walker)
	assert(#arrivals == 1 and arrivals[1].x == 8 and walker._villages_goto_route.status == "arrived")

	local changed = new_entity()
	local ignored = false
	assert(planner_def.gopath(changed, {x = 8, y = 0, z = 0}, function() ignored = true end, true))
	assert(planner_def.gopath(changed, {x = 9, y = 0, z = 0}, nil, true))
	settle()
	assert(ends_at(changed, 9) and not ignored, "the newer request is the one walked")

	-- A target in solid ground is approached from beside it.
	local beside = new_entity()
	jobsite_present = true
	assert(planner_def.gopath(beside, {x = 10, y = 0, z = 0}, nil, true))
	settle()
	assert(beside.state == "gowp")
	local last = beside.waypoints[#beside.waypoints].pos
	assert(math.abs(last.x - 10) <= 1 and math.abs(last.z) <= 1 and not (last.x == 10 and last.z == 0))

	-- The planner keeps the villager clear of an overhang, whoever asked.
	low_ceiling = true
	local ducker = new_entity()
	assert(planner_def.gopath(ducker, {x = -2, y = 0, z = 0}, nil, true))
	settle()
	assert(ducker.state == "gowp")
	for _, waypoint in ipairs(ducker.waypoints) do
		assert(not (waypoint.pos.x == 1 and waypoint.pos.z == 0), "no waypoint under the overhang")
	end
	low_ceiling = false

	-- vanilla's failure cooldown holds a request back, and a failed search sets it.
	local waiting = new_entity()
	function waiting:ready_to_path() return false end
	assert(planner_def.gopath(waiting, {x = 8, y = 0, z = 0}, nil, true) == nil)
	assert(waiting._villages_goto_route == nil and waiting.state == "stand")
	local cooling = new_entity(true)
	function cooling:ready_to_path() return false end
	assert(planner_def.gopath(cooling, cooling._bed, nil, true) == false)
	assert(cooling._villages_bed_route.status == "retry" and cooling._villages_bed_route.reason == "pathfinder cooldown")
	local trapped = new_entity()
	support_available = false
	assert(planner_def.gopath(trapped, {x = 8, y = 0, z = 0}, nil, true) == false, "nowhere to stand")
	support_available = true
	assert(trapped._villages_goto_route.status == "retry" and trapped._pf_last_failed, "a failed request sets the cooldown")
	assert(trapped.state == "stand")
	-- The retry holds back that walk only: a trip somewhere else is planned (the
	-- Markets world's bell walk, refused after a failed stall walk).
	assert(planner_def.gopath(trapped, {x = 8, y = 0, z = 0}, nil, true) == false, "the same walk waits")
	assert(planner_def.gopath(trapped, {x = 4, y = 0, z = 0}, nil, true), "another is planned")
	settle()

	-- A repeated managed request keeps the walk it has (review of #163).
	local commuter = new_entity(true)
	assert(planner_def.gopath(commuter, commuter._bed, nil, true))
	settle()
	commuter.current_target.failed_attempts = 50
	local walk_target = commuter.current_target
	assert(planner_def.gopath(commuter, commuter._bed, nil, true) == nil)
	assert(commuter.state == "gowp" and commuter.current_target == walk_target
		and walk_target.failed_attempts == 50, "the walk is not restarted")

	-- A target beyond the planner's range of the villager is still routed to
	-- (#182): the church search finds a pulpit 41 from the bed, which can be
	-- 55 from where the villager stands.
	local far = new_entity()
	far.object = {get_pos = function() return {x = -2663, y = 0.5, z = 266} end, set_velocity = function() end}
	assert(planner_def.gopath(far, {x = -2608, y = 0, z = 254}, nil, true))
	settle()
	assert(far._villages_goto_route.status == "travelling" and far.state == "gowp",
		"a target 55 away is planned: " .. tostring(far._villages_goto_route.status))
	local unreachable = new_entity()
	unreachable.object = far.object
	-- The cap is five times the setting; a small one keeps this search quick.
	setting_values.living_villages_route_max_nodes = "1024"
	local unreachable_lost
	assert(planner_def.gopath(unreachable, {x = -2663 + 300, y = 0, z = 266},
		{lost = function(_, reason) unreachable_lost = reason end}, true) ~= nil)
	assert(not unreachable_lost)
	settle()
	assert(unreachable._villages_goto_route.status == "retry", "the widened box is still capped")
	assert(unreachable_lost, "a search that finds nothing reports the walk lost")

	-- Far searches that find nothing are not repeated every 30 s (#252): the wait
	-- doubles with each failure to a cap, and starts over after the villager has
	-- moved 20 nodes or found a route.
	local first_retry = unreachable._villages_goto_route.retry_at - now
	assert(first_retry == 30, "first failure waits 30 s: " .. tostring(first_retry))
	now = now + 31
	assert(planner_def.gopath(unreachable, {x = -2663 + 300, y = 0, z = 266}, nil, true) ~= nil)
	settle()
	assert(unreachable._villages_goto_route.status == "retry")
	assert(unreachable._villages_goto_route.retry_at - now == 60, "second failure waits 60 s")
	assert(unreachable._villages_far_failed.count == 2)
	assert(nav.backoff_seconds(1) == 30 and nav.backoff_seconds(3) == 120
		and nav.backoff_seconds(4) == 240 and nav.backoff_seconds(9) == 240, "the wait doubles to a cap")
	-- Moved far from where it failed: starts over.
	unreachable.object = {get_pos = function() return {x = -2663 + 100, y = 0.5, z = 266} end, set_velocity = function() end}
	now = now + 61
	assert(planner_def.gopath(unreachable, {x = -2663 + 400, y = 0, z = 266}, nil, true) ~= nil)
	settle()
	assert(unreachable._villages_far_failed.count == 1, "a villager that moved starts over")
	setting_values.living_villages_route_max_nodes = nil

	-- The node budget grows with the distance (#252).
	assert(nav.nodes_for_reach(10) == 4096 and nav.nodes_for_reach(48) == 4096, "up to 48 is the setting")
	assert(nav.nodes_for_reach(96) == 16384, "twice as far, four times the nodes")
	assert(nav.nodes_for_reach(70) > 4096 and nav.nodes_for_reach(70) < nav.nodes_for_reach(80))
	assert(nav.nodes_for_reach(500) == 20480, "capped at five times the setting")
	setting_values.living_villages_route_max_nodes = "1000"
	assert(nav.nodes_for_reach(48) == 1000 and nav.nodes_for_reach(500) == 5000, "the setting is respected")
	setting_values.living_villages_route_max_nodes = nil

	-- A trip that needs more than the setting's nodes but less than its scaled
	-- budget is found: a wall across the way forces a long detour.
	local wall_keys = {}
	for z = -60, 59 do
		for y = 0, 1 do
			local key = "35:" .. y .. ":" .. z
			raised_shore_nodes[key], wall_keys[#wall_keys + 1] = "stone", key
		end
	end
	local detour = new_entity()
	detour.object = {get_pos = function() return {x = 0, y = 0.5, z = 0} end, set_velocity = function() end}
	assert(planner_def.gopath(detour, {x = 70, y = 0, z = 0}, nil, true))
	settle()
	assert(detour._villages_goto_route.status == "travelling",
		"a long detour is planned: " .. tostring(detour._villages_goto_route.status) .. " " .. tostring(detour._villages_goto_route.reason))
	assert(detour._villages_goto_route.planner.searched > 4096,
		"it needed more than the base budget: " .. tostring(detour._villages_goto_route.planner.searched))
	for _, key in ipairs(wall_keys) do raised_shore_nodes[key] = nil end

	-- A search still queued for one trip does not overwrite the next trip's route.
	local switcher = new_entity(true)
	assert(planner_def.gopath(switcher, {x = 8, y = 0, z = 0}, nil, true))
	assert(planner_def.gopath(switcher, switcher._bed, nil, true))
	settle()
	assert(switcher._villages_goto_route == nil, "the superseded search is dropped")
	assert(switcher._villages_bed_route.status == "travelling" and switcher._target.x ~= 8)

	-- A trip another module's mover took over tells its caller it was lost, once.
	local losses, reached = {}, 0
	local function walk_callbacks()
		return {arrived = function() reached = reached + 1 end,
			lost = function(_, reason) table.insert(losses, reason) end}
	end
	local taken = new_entity()
	assert(planner_def.gopath(taken, {x = 8, y = 0, z = 0}, walk_callbacks(), true))
	settle()
	taken.state = "stand"
	planner_def.do_custom(taken, 0.1)
	assert(taken._villages_goto_route == nil)
	assert(#losses == 1 and losses[1] == "taken over by another mover" and reached == 0)
	planner_def.do_custom(taken, 0.1)
	assert(#losses == 1, "reported once")
	-- A plain callback is still accepted, and a lost walk without a handler is quiet.
	local quiet = new_entity()
	assert(planner_def.gopath(quiet, {x = 8, y = 0, z = 0}, function() reached = reached + 1 end, true))
	settle()
	quiet.state = "stand"
	planner_def.do_custom(quiet, 0.1)
	assert(quiet._villages_goto_route == nil and reached == 0)

	-- Taken over where it was going, it arrived: the callback fires (the rent errand
	-- and trade trips once checked where they stood instead).
	local finished = new_entity()
	assert(planner_def.gopath(finished, {x = 5, y = 0, z = 1}, walk_callbacks(), true))
	settle()
	assert(finished._villages_goto_route.status == "travelling")
	finished.state = "stand"
	planner_def.do_custom(finished, 0.1)
	assert(reached == 1 and #losses == 1 and finished._villages_goto_route.status == "arrived")

	-- Canceled by its owner, or superseded while planned, it is lost too.
	local canceled = new_entity()
	assert(planner_def.gopath(canceled, {x = 8, y = 0, z = 0}, walk_callbacks(), true, "token"))
	settle()
	assert(navigation_api.cancel_goto(canceled, "token"))
	assert(#losses == 2 and losses[2] == "canceled")
	local replaced = new_entity()
	assert(planner_def.gopath(replaced, {x = 8, y = 0, z = 0}, walk_callbacks(), true))
	assert(planner_def.gopath(replaced, {x = 9, y = 0, z = 0}, nil, true))
	assert(#losses == 3 and losses[3] == "superseded by another trip")
	settle()
	assert(#losses == 3 and reached == 1)

	-- The workstation search plans its routes too.
	search_sites = {{x = 20, y = 0, z = 0}, {x = 30, y = 0, z = 0}}
	jobsite_claimed = false
	local seeker = new_entity()
	timeofday = 0.3
	assert(planner_def.gopath(seeker, {x = 20, y = 0, z = 0}, nil, true))
	do
	local search_route = seeker._villages_job_search_route
	local first_search_read = navigation_api.job_search_diagnostics(seeker, search_route)
	local second_search_read = navigation_api.job_search_diagnostics(seeker, search_route)
	assert(first_search_read.route_id == search_route.id and first_search_read.live
		and first_search_read.job_id and first_search_read.job_state == "waiting")
	assert(first_search_read.resumes == second_search_read.resumes
		and search_route.status == "planning", "diagnostic inspection leaves the queued search untouched")
	settle()
	assert(seeker._villages_job_search_route.status == "travelling" and seeker.state == "gowp")
	local finished_search = navigation_api.job_search_diagnostics(seeker, search_route)
	assert(finished_search.route_id == search_route.id and finished_search.job_state == "completed"
		and not finished_search.live and finished_search.examined == #search_sites
		and finished_search.nodes_searched > 0, "the route keeps its completed search account")
	local orphan = navigation_api.job_search_diagnostics(new_entity(), {status = "planning", id = 9001})
	assert(orphan.state == "no matching telemetry" and not orphan.live,
		"a planning route without matching history does not inherit another search")
	end
	timeofday = 0.8
	search_sites = {}

	-- The work-to-home transition cancels this exact pending job and retains its identity as
	-- canceled, without attaching it to a later route.
	search_sites = {{x = 20, y = 0, z = 0}}
	do
	local canceled_seeker = new_entity()
	timeofday = 0.3
	assert(planner_def.gopath(canceled_seeker, {x = 20, y = 0, z = 0}, nil, true))
	local canceled_route = canceled_seeker._villages_job_search_route
	timeofday = 0.8
	planner_def.do_custom(canceled_seeker, 0.1)
	local canceled_search = navigation_api.job_search_diagnostics(canceled_seeker, canceled_route)
	assert(canceled_search.route_id == canceled_route.id and canceled_search.job_state == "canceled"
		and not canceled_search.live, "stage cleanup cancels the route's own queue job")
	end
	search_sites = {}

	-- Queue errors are retained against the failed route after it becomes retry.
	do
		job_search_error = "test workstation scan error"
		local broken = new_entity()
		timeofday = 0.3
		assert(planner_def.gopath(broken, {x = 20, y = 0, z = 0}, nil, true))
		local failed_route = broken._villages_job_search_route
		settle()
		local failed_search = navigation_api.job_search_diagnostics(broken, failed_route)
		assert(broken._villages_job_search_route.status == "retry"
			and failed_search.job_state == "failed" and failed_search.error:find("test workstation scan error", 1, true))
		job_search_error = nil
	end

	-- A bed trip supersedes a queued workstation scan by its own route ID.
	do
		search_sites = {{x = 20, y = 0, z = 0}}
		local replaced = new_entity(true)
		timeofday = 0.3
		assert(planner_def.gopath(replaced, {x = 20, y = 0, z = 0}, nil, true))
		local old_search_route = replaced._villages_job_search_route
		assert(planner_def.gopath(replaced, replaced._bed, nil, true))
		local superseded = navigation_api.job_search_diagnostics(replaced, old_search_route)
		assert(superseded.job_state == "superseded" and not superseded.live)
		replaced._villages_bed_route = nil
		replaced._villages_follow = nil
		search_sites = {}
	end
	timeofday = 0.8

	-- A walk the follower gave up on (#164) is planned again from where the
	-- villager stands, twice at most, and then backs off with the reason.
	local gave_up = new_entity(true)
	assert(planner_def.gopath(gave_up, gave_up._bed, nil, true))
	settle()
	assert(gave_up.state == "gowp" and gave_up._villages_follow, "the planner's walk is the follower's")
	for attempt = 1, 2 do
		gave_up.state = "stand"
		gave_up._villages_follow = nil
		gave_up._villages_follow_failed = {reason = "no progress along the route"}
		planner_def.do_custom(gave_up, 0.1)
		settle()
		assert(gave_up.state == "gowp" and gave_up._villages_bed_route.replans == attempt,
			"replanned after the follower gave up, attempt " .. attempt)
	end
	gave_up.state = "stand"
	gave_up._villages_follow = nil
	gave_up._villages_follow_failed = {reason = "blocked by another villager"}
	planner_def.do_custom(gave_up, 0.1)
	settle()
	assert(gave_up._villages_bed_route.status == "retry"
		and gave_up._villages_bed_route.reason:find("blocked by another villager", 1, true), "then backs off")

	-- A queued market plan may finish after a player opens a trade. It stays a
	-- planning record without starting a follower; the controller can cancel and
	-- submit it again once the trade closes.
	local trading_seller = new_entity()
	trading_seller._villages_market_session = {id = "market:trade"}
	assert(planner_def.gopath(trading_seller, {x = 8, y = 0, z = 0}, nil, true, "market:trade"))
	trading_seller._trading_players = {player = true}
	settle()
	assert(trading_seller._villages_goto_route.status == "trade_paused"
		and trading_seller.state == "stand" and not trading_seller._villages_follow,
		"a queued market plan cannot start walking under a trade")
	assert(navigation_api.cancel_goto(trading_seller, "market:trade"),
		"the controller can invalidate the trade-paused market result")
	trading_seller._trading_players = nil
	assert(planner_def.gopath(trading_seller, {x = 8, y = 0, z = 0}, nil, true, "market:trade"))
	settle()
	assert(trading_seller._villages_goto_route.status == "travelling"
		and trading_seller.state == "gowp", "the market route starts after trade ends")
	local browser = new_entity()
	browser._villages_bell = {walk_token = "bell:browser"}
	assert(planner_def.gopath(browser, {x = 9, y = 0, z = 0}, nil, true, "bell:browser"))
	browser._trading_players = {player = true}
	settle()
	assert(browser._villages_goto_route.status == "trade_paused"
		and browser.state == "stand" and not browser._villages_follow,
		"a queued browser route cannot start walking under a trade")
	assert(navigation_api.cancel_goto(browser, "bell:browser"),
		"the bell controller can invalidate a trade-paused browser route")
	browser._trading_players = nil
	assert(planner_def.gopath(browser, {x = 9, y = 0, z = 0}, nil, true, "bell:browser"))
	settle()
	assert(browser._villages_goto_route.status == "travelling" and browser.state == "gowp",
		"the browser route starts after the trade ends")

end

math.random = real_random

-- A claimed bed no route reaches (a house shut with an iron door, the Mod world)
-- is let go after living_villages_unreachable_claim_tries searches in a row find
-- none, and a found route starts the count over.
do
	local walled_node = minetest.get_node_or_nil
	local claimed = {["0:0:0"] = "shut-in"}
	local saved_meta = minetest.get_meta
	minetest.get_meta = function(pos)
		local k = pos.x .. ":" .. pos.y .. ":" .. pos.z
		return {
			get_string = function(_, name) return name == "villager" and claimed[k] or "" end,
			set_string = function(_, name, value) if name == "villager" then claimed[k] = value end end,
		}
	end
	local walled = true
	minetest.get_node_or_nil = function(pos)
		if walled and (pos.y == 0 or pos.y == 1) and math.max(math.abs(pos.x), math.abs(pos.z)) == 2 then
			return {name = "stone"}
		end
		return walled_node(pos)
	end
	setting_values.living_villages_unreachable_claim_tries = "3"
	setting_values.living_villages_route_max_nodes = "300"
	local release_def = {on_activate = function() end, do_custom = function() end}
	local install_release, release_api = dofile("navigation.lua")
	install_release(release_def)
	local released = {}
	release_api.on_claim_released(function(_, kind, pos) table.insert(released, {kind = kind, pos = pos}) end)
	local shut_in = {
		_id = "shut-in", _bed = {x = 0, y = 0, z = 0}, state = "stand",
		object = {get_pos = function() return {x = 5, y = 0.5, z = 0} end, set_velocity = function() end},
	}
	timeofday = 0.8
	local function try()
		now = now + 100
		shut_in.state = "stand"
		release_def.gopath(shut_in, shut_in._bed, nil, true)
		settle()
	end
	try()
	try()
	assert(shut_in._bed and #released == 0 and shut_in._villages_unreachable.bed.count == 2)
	-- The house opened for a while: the count starts over.
	walled = false
	try()
	assert(shut_in._villages_unreachable == nil, "a found route clears the count")
	walled = true
	try(); try()
	assert(shut_in._bed and #released == 0)
	try()
	assert(shut_in._bed == nil and claimed["0:0:0"] == "", "the bed is let go")
	assert(#released == 1 and released[1].kind == "bed" and released[1].pos.x == 0)
	minetest.get_node_or_nil, minetest.get_meta = walled_node, saved_meta
	setting_values.living_villages_unreachable_claim_tries = nil
	setting_values.living_villages_route_max_nodes = nil
end

-- A player's respawn bed set from its foot: mcl_spawn names the player in the
-- bottom's meta, vanilla's search reads only the top. A bedless villager sent
-- there walks to the nearest free bed instead, and one that claimed it lets go.
do
	local saved_node, saved_meta, saved_find = minetest.get_node_or_nil, minetest.get_meta, minetest.find_nodes_in_area
	local beds = {["0:0:0"] = true, ["0:0:8"] = true}
	local metas = {["0:0:0"] = {player = "singleplayer"}, ["0:0:8"] = {}}
	minetest.get_node_or_nil = function(pos)
		if beds[pos.x .. ":" .. pos.y .. ":" .. pos.z] then return {name = "mcl_beds:bed_red_bottom"} end
		if pos.y == -1 then return {name = "stone"} end
		return {name = "air"}
	end
	minetest.get_meta = function(pos)
		local m = metas[pos.x .. ":" .. pos.y .. ":" .. pos.z] or {}
		return {
			get_string = function(_, name) return m[name] or "" end,
			set_string = function(_, name, value) m[name] = value end,
		}
	end
	minetest.find_nodes_in_area = function() return {{x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 8}} end
	vector.add = vector.add or function(a, n) return {x = a.x + n, y = a.y + n, z = a.z + n} end
	vector.subtract = vector.subtract or function(a, n) return {x = a.x - n, y = a.y - n, z = a.z - n} end
	local bed_def = {on_activate = function() end, do_custom = function() end}
	dofile("navigation.lua")(bed_def)
	local bedless = {
		_id = "bedless", state = "stand",
		object = {get_pos = function() return {x = 4, y = 0.5, z = 0} end, set_velocity = function() end},
	}
	timeofday = 0.8
	assert(bed_def.gopath(bedless, {x = 0, y = 0, z = 0}, nil, true))
	settle()
	local route = bedless._villages_goto_route
	assert(route and route.goal.z == 8, "sent to the free bed, not the player's")
	-- Vanilla claimed it anyway, standing beside it: let go.
	metas["0:0:0"].villager = "bedless"
	bedless._bed, bedless.state = {x = 0, y = 0, z = 0}, "stand"
	bed_def.do_custom(bedless, 0.1)
	assert(bedless._bed == nil and metas["0:0:0"].villager == "", "the player's bed is let go")
	minetest.get_node_or_nil, minetest.get_meta, minetest.find_nodes_in_area = saved_node, saved_meta, saved_find
end

print("navigation.lua: ok")

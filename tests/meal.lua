-- Run with: lua tests/meal.lua
table.copy = table.copy or function(value)
	local result = {}
	for k, v in pairs(value) do result[k] = v end
	return result
end
local time = 15600 / 24000
local now, day = 0, 3
local nodes, metas, stacks = {}, {}, {}
local function key(pos) return pos.x .. "," .. pos.y .. "," .. pos.z end
local function parse(k)
	local x, y, z = k:match("(-?%d+),(-?%d+),(-?%d+)")
	return {x = tonumber(x), y = tonumber(y), z = tonumber(z)}
end

vector = {
	new = function(a) return {x = a.x, y = a.y, z = a.z} end,
	equals = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
	round = function(a) return {x = math.floor(a.x + 0.5), y = math.floor(a.y + 0.5), z = math.floor(a.z + 0.5)} end,
	zero = function() return {x = 0, y = 0, z = 0} end,
	dir_to_rotation = function() return {x = 0, y = 0, z = 0} end,
}

local groups = {
	["mcl_decor:chair_wooden"] = {chair = 1},
	["mcl_decor:table_wooden"] = {table = 1},
}
local facedirs = {[0] = {x = 0, y = 0, z = 1}, {x = 1, y = 0, z = 0}, {x = 0, y = 0, z = -1}, {x = -1, y = 0, z = 0}}
local entities, objects, particles, sounds = {}, {}, 0, 0

local function stack(name)
	return {is_empty = function() return name == nil or name == "" end}
end

minetest = {
	get_modpath = function() return "." end,
	get_timeofday = function() return time end,
	get_gametime = function() return now end,
	get_day_count = function() return day end,
	get_item_group = function(name, group) return (groups[name] or {})[group] or 0 end,
	facedir_to_dir = function(param2) return facedirs[param2 % 4] end,
	wallmounted_to_dir = function() return {x = 0, y = -1, z = 0} end,
	registered_items = {
		["mcl_farming:bread"] = {inventory_image = "bread.png"},
		["mcl_farming:potato_item_baked"] = {inventory_image = "potato.png", wield_scale = {x = 1, y = 1}},
		["mcl_mobitems:cooked_chicken"] = {inventory_image = "chicken.png"},
	},
	registered_nodes = {
		air = {walkable = false},
		["mcl_core:stone"] = {walkable = true},
		["mcl_jukebox:jukebox"] = {walkable = true},
		["mcl_decor:chair_wooden"] = {walkable = true, collision_box = {type = "fixed", fixed = {-0.25, -0.5, -0.25, 0.25, 0.5, 0.25}}},
		["mcl_decor:table_wooden"] = {walkable = true},
		["mcl_itemframes:plate"] = {walkable = false},
	},
	serialize = function(value) return value end,
	deserialize = function(value) return value end,
	log = function() end,
	pos_to_string = function(p) return "(" .. p.x .. "," .. p.y .. "," .. p.z .. ")" end,
	get_node_or_nil = function(pos)
		local node = nodes[key(pos)]
		if type(node) == "string" then return {name = node, param2 = 1} end
		return node or {name = "air", param2 = 0}
	end,
	get_meta = function(pos)
		local k = key(pos)
		metas[k] = metas[k] or {}
		return {
			get_string = function(_, field) return metas[k][field] or "" end,
			set_string = function(_, field, value) metas[k][field] = value end,
			get_inventory = function()
				return {get_stack = function() return stack(stacks[k]) end}
			end,
		}
	end,
	find_nodes_in_area = function(minp, maxp, names)
		local found = {}
		for k, node in pairs(nodes) do
			local p = parse(k)
			local name = type(node) == "string" and node or node.name
			local match = false
			for _, wanted in ipairs(names) do
				local group = wanted:match("^group:(.+)")
				match = match or (group and minetest.get_item_group(name, group) > 0) or name == wanted
			end
			if match and p.x >= minp.x and p.x <= maxp.x and p.y >= minp.y and p.y <= maxp.y
				and p.z >= minp.z and p.z <= maxp.z then
				table.insert(found, p)
			end
		end
		table.sort(found, function(a, b) return key(a) < key(b) end)
		return found
	end,
	get_objects_inside_radius = function(pos, radius)
		local found = {}
		for _, object in ipairs(objects) do
			local p = object:get_pos()
			if p and vector.distance(p, pos) <= radius then table.insert(found, object) end
		end
		return found
	end,
	add_entity = function(pos, name)
		local entity = {name = name, pos = pos}
		entity.object = {
			get_pos = function() return not entity.removed and entity.pos or nil end,
			set_rotation = function() end,
			set_properties = function(_, props) entity.props = props end,
			remove = function() entity.removed = true end,
			get_luaentity = function() return entity end,
		}
		table.insert(entities, entity)
		table.insert(objects, entity.object)
		return entity.object
	end,
	add_particle = function() particles = particles + 1 end,
	sound_play = function() sounds = sounds + 1 end,
}

-- A room: a jukebox, and one table with a plate on it and a chair either
-- side facing it.
for x = -3, 8 do
	for z = -4, 6 do nodes[key({x = x, y = -1, z = z})] = "mcl_core:stone" end
end
local jukebox = {x = 0, y = 0, z = 0}
local west, east = {x = 2, y = 0, z = 0}, {x = 4, y = 0, z = 0}
local tabletop, plate = {x = 3, y = 0, z = 0}, {x = 3, y = 1, z = 0}
nodes[key(jukebox)] = "mcl_jukebox:jukebox"
nodes[key(tabletop)] = "mcl_decor:table_wooden"
nodes[key(plate)] = "mcl_itemframes:plate"
nodes[key(west)] = {name = "mcl_decor:chair_wooden", param2 = 3}
nodes[key(east)] = {name = "mcl_decor:chair_wooden", param2 = 1}

local def = {
	on_activate = function() end,
	do_custom = function() end,
	get_staticdata = function(self)
		local saved = {}
		for k, v in pairs(self) do if type(v) ~= "table" or k:match("^_villages") then saved[k] = v end end
		return saved
	end,
	set_animation = function() end,
	gopath = function(self, target, callback)
		self.state = "gowp"
		self.arrive = callback
		return true
	end,
}
local meal = dofile("meal.lua")
dofile("tavern.lua")(def, meal)

local function villager(id, pos)
	local self = {
		_id = id, _profession = "farmer", state = "stand", _bed = {x = 0, y = 0, z = 2},
		_trades = {{traded_once = true}}, collisionbox = {-0.3, -0.01, -0.3, 0.3, 1.94, 0.3},
	}
	self.set_yaw = function() end
	self.object = {
		get_pos = function() return pos end,
		set_pos = function(_, p) pos = p end,
		set_velocity = function() end,
		set_acceleration = function() end,
		set_properties = function() end,
		set_bone_override = function() end,
		get_luaentity = function() return self end,
	}
	return setmetatable(self, {__index = def})
end

local function meals_shown()
	local count = 0
	for _, entity in ipairs(entities) do
		if not entity.removed then count = count + 1 end
	end
	return count
end

-- The keeper: claimed the jukebox, and stands at it working.
local kate = villager("kate", {x = 0, y = 0, z = 1})
kate._villages_keeper, kate._jobsite, kate.order = true, jukebox, "work"
metas[key(jukebox)] = {villager = "kate"}
local keeper_object = kate.object
table.insert(objects, keeper_object)

-- A guest sits, waits a moment, and is served on the plate in front of it.
local alice = villager("alice", {x = 1, y = -0.49, z = 1})
def.do_custom(alice, 0.1)
assert(alice._villages_seated)
def.do_custom(alice, 0.1)
assert(not alice._villages_meal, "not served the moment she sits")
now = now + 3
def.do_custom(alice, 0.1)
assert(alice._villages_meal and meals_shown() == 1, "served")
local shown = entities[#entities]
assert(shown.name == "living_villages:meal" and shown.props.wield_item == alice._villages_meal.item)
assert(shown.pos.x == 3 and math.abs(shown.pos.y - 0.58) < 1e-6, "on the plate")
assert(stacks[key(plate)] == nil, "nothing put in the plate's inventory")
assert(alice._villages_meal_day == day)
-- Seated at a staffed tavern, she swapped market news with the keeper, once today.
assert(alice._villages_tavern_news == day and not kate._villages_tavern_news)
local told_kate = false
for _, entry in ipairs(kate._villages_market_news or {}) do
	if entry.who == "alice" then told_kate = true end
end
assert(told_kate, "the keeper heard her news")
def.do_custom(alice, 0.1)
assert(particles > 0 and sounds > 0, "eats: particles and the bite sound")

-- The plate is hers: the guest across the table waits for it.
local bob = villager("bob", {x = 3, y = -0.49, z = 1})
def.do_custom(bob, 0.1)
assert(bob._villages_seated and vector.equals(bob._villages_seat.chair, east))
now = now + 2
def.do_custom(bob, 0.1)
assert(not bob._villages_meal, "one meal per plate")

-- The keeper leaves mid-meal: alice finishes hers (a meal lasts 6 s).
keeper_object.get_pos = function() return {x = 30, y = 0, z = 30} end
now = now + 2
def.do_custom(alice, 0.1)
assert(alice._villages_meal, "finishes the meal")

-- The meal ends and the plate clears; once per evening.
now = now + 7
def.do_custom(alice, 0.1)
assert(not alice._villages_meal and meals_shown() == 0, "plate empties")
now = now + 10
def.do_custom(alice, 0.1)
assert(not alice._villages_meal, "no second meal")
assert(not alice._villages_seated and alice._villages_seat == nil, "done eating: gets up (#115)")
def.do_custom(alice, 0.1)
assert(not alice._villages_seated, "and does not sit again the same evening")

-- No keeper, no meal; it resumes when the keeper returns.
def.do_custom(bob, 0.1)
assert(not bob._villages_meal, "no keeper on duty")
keeper_object.get_pos = function() return {x = 0, y = 0, z = 1} end
def.do_custom(bob, 0.1)
assert(bob._villages_meal, "keeper back: served")

-- A player puts something on the plate: the meal goes, the item stays.
stacks[key(plate)] = "mcl_core:apple"
def.do_custom(bob, 0.1)
assert(not bob._villages_meal and meals_shown() == 0 and stacks[key(plate)] == "mcl_core:apple")
now = now + 5
def.do_custom(bob, 0.1)
assert(not bob._villages_meal, "counted as the evening's meal")

-- A player's plate is never served on.
alice._villages_meal_day = nil
def.do_custom(alice, 0.1)
assert(alice._villages_seated, "sits again for a new evening's dinner")
now = now + 5
def.do_custom(alice, 0.1)
assert(not alice._villages_meal, "plate holds a player's item")
stacks[key(plate)] = nil

-- Saved mid-meal: the entity is not saved, the meal day is, and a reload
-- does not serve again the same evening.
now = now + 5
def.do_custom(alice, 0.1)
assert(alice._villages_meal)
local saved = def.get_staticdata(alice)
assert(saved._villages_meal == nil and saved._villages_meal_day == day)
assert(alice._villages_meal, "still eating after the save")
def.on_activate(alice, saved, 0)
assert(alice._villages_meal == nil)
alice._villages_meal_day = saved._villages_meal_day
now = now + 5
def.do_custom(alice, 0.1)
def.do_custom(alice, 0.1)
assert(not alice._villages_meal, "one meal per evening across a reload")

-- A new evening: served again. Home ends the meal and clears the plate.
-- (The reload unloaded the first meal's entity with the guest.)
for _, entity in ipairs(entities) do entity.removed = true end
day = day + 1
now = now + 5
def.do_custom(alice, 0.1)
assert(alice._villages_seated)
def.do_custom(alice, 0.1)
now = now + 5
def.do_custom(alice, 0.1)
assert(alice._villages_meal, "served the next evening")
time = 17600 / 24000
def.do_custom(alice, 0.1)
assert(not alice._villages_meal and meals_shown() == 0 and meal.plates[key(plate)] == nil, "Home clears the meal")

-- A guest unloads mid-meal while its plate stays loaded: once its hold
-- lapses, the other guest is served there, and the orphaned display goes
-- first, so the plate never shows two meals.
time = 15600 / 24000
day = day + 1
now = now + 5
for _, guest in ipairs({alice, bob}) do
	def.do_custom(guest, 0.1)
	assert(guest._villages_seated)
	def.do_custom(guest, 0.1)
end
now = now + 5
def.do_custom(alice, 0.1)
def.do_custom(bob, 0.1)
local eater, waiter = alice, bob
if bob._villages_meal then eater, waiter = bob, alice end
assert(eater._villages_meal and not waiter._villages_meal and meals_shown() == 1)
-- The eater unloads: it never ticks again, and its display stays.
now = now + 6
def.do_custom(waiter, 0.1)
assert(waiter._villages_meal and meals_shown() == 1, "orphan cleared, one meal on the plate")



-- Players at the table (#19, player_meals.lua): the same loop, fed by bites.
now = now + 60
day = day + 1
for _, entity in ipairs(entities) do entity.removed = true end
local hunger, saturation = {}, {}
local connected = {}
local ppos, php = {}, {}
local function player(name, h)
	hunger[name], saturation[name] = h, 0
	ppos[name], php[name] = {x = 2, y = 0, z = 0}, 20
	local object = {get_pos = function() return ppos[name] end, get_hp = function() return php[name] end, name = name}
	connected[name] = object
	return object
end
minetest.get_player_by_name = function(name) return connected[name] end
mcl_hunger = {
	get_hunger = function(p) return hunger[p.name] end,
	set_hunger = function(p, h) hunger[p.name] = math.min(20, h) end,
	saturate = function(name, s) saturation[name] = saturation[name] + s end,
}
mcl_cozy = {players = {}}
local pm = dofile("player_meals.lua")
local pm_seat = dofile("seat.lua")
local on_leave
minetest.settings = {get_bool = function(_, _, default) return default end, get = function() return nil end}
minetest.register_globalstep = function() end
local logs = {}
minetest.log = function(_, text) table.insert(logs, text) end
minetest.register_chatcommand = function() end
minetest.register_on_leaveplayer = function(f) on_leave = f end
pm.install(meal, pm_seat)
local function step(seconds)
	for _ = 1, seconds / 0.25 do
		now = now + 0.25
		pm.step(0.25, pm_seat)
	end
end
local function sit(name, chair)
	mcl_cozy.players[name] = {chair, "sit"}
	ppos[name] = {x = chair.x, y = chair.y, z = chair.z}
end
local function stand_up(name) mcl_cozy.players[name] = nil end
local function eating()
	local hold = meal.plates[key(plate)]
	return hold and hold.until_time >= now and hold.id:match("^player:") and hold
end

player("pat", 10)
sit("pat", west)
step(2)
assert(not eating() and meals_shown() == 0, "not before the wait")
step(2)
assert(eating() and meals_shown() == 1, "served after the wait")
assert(stacks[key(plate)] == nil, "nothing written to the plate")
assert(hunger.pat >= 10 and hunger.pat < 13, "credited by bites so far, not yet in full")
step(14)
assert(hunger.pat == 13, "3 hunger points in all: " .. hunger.pat)
assert(math.abs(saturation.pat - 1.5) < 0.2, "a little saturation " .. saturation.pat)
assert(meals_shown() == 0 and not eating(), "plate clear")
step(5)
stand_up("pat")
step(1)
sit("pat", west)
step(6)
assert(not eating() and hunger.pat == 13, "second sitting the same day gets nothing")

-- A new day serves again; a full player is served but not fed beyond the cap.
day = day + 1
player("pat", 20)
stand_up("pat")
step(1)
sit("pat", west)
step(6)
assert(eating() and meals_shown() == 1, "a full player is still served")
step(14)
assert(hunger.pat == 20 and saturation.pat == 0, "full: cap")

-- One point of room: one point given.
day = day + 1
player("pat", 19)
stand_up("pat")
step(1)
sit("pat", west)
step(20)
assert(hunger.pat == 20 and not eating())

-- Standing up early stops the meal and credits only the bites taken.
day = day + 1
player("pat", 5)
stand_up("pat")
step(1)
sit("pat", west)
step(3.6)
assert(eating())
step(1.2)
stand_up("pat")
step(0.4)
local got = hunger.pat
assert(not eating() and meals_shown() == 0, "display cleared on standing")
assert(got > 5 and got < 8, "partial credit: " .. got)
step(10)
assert(hunger.pat == got)

-- Any eating gives at least a point: one bite, then up.
day = day + 1
player("pat", 5)
stand_up("pat")
step(1)
sit("pat", west)
step(3.5)
assert(eating() and hunger.pat == 6, "first bite gives a point: " .. hunger.pat)
stand_up("pat")
step(0.5)
assert(not eating() and meals_shown() == 0)

-- Death mid-meal: the entry stays in mcl_cozy, the meal and the display end at once.
day = day + 1
player("pat", 5)
sit("pat", west)
step(5)
assert(eating())
local before = hunger.pat
php.pat = 0
step(0.5)
assert(not eating() and meals_shown() == 0 and hunger.pat == before, "dead: stopped")
step(10)
assert(hunger.pat == before and meals_shown() == 0)
php.pat = 20
step(8)
assert(not eating(), "that day's meal was served: no second")
mcl_cozy.players.pat = nil
step(0.5)

-- Teleported away mid-meal.
day = day + 1
player("pat", 5)
sit("pat", west)
step(5)
assert(eating())
ppos.pat = {x = 40, y = 0, z = 40}
step(0.5)
before = hunger.pat
assert(not eating() and meals_shown() == 0, "teleported: stopped")
step(10)
assert(hunger.pat == before)
mcl_cozy.players.pat = nil
step(0.5)

-- Teleported before being served: nothing is used up.
day = day + 1
player("pat", 5)
sit("pat", west)
step(1)
ppos.pat = {x = 40, y = 0, z = 40}
step(0.5)
assert(pm.diners.pat == nil and pm.eaten["pat@0,0,0"] == nil)
mcl_cozy.players.pat = nil
step(0.5)

-- The day changes while seated and fed: a new day, a new meal.
day = day + 1
player("pat", 5)
sit("pat", west)
step(18)
assert(hunger.pat == 8 and not eating())
day = day + 1
step(5)
assert(eating(), "next day, served again")
mcl_cozy.players.pat = nil
step(0.5)

assert(#logs > 0)
-- The diagnostics say why: the keeper's absence, then the plate.
logs = {}
day = day + 1
player("pat", 5)
keeper_object.get_pos = function() return {x = 30, y = 0, z = 30} end
sit("pat", west)
step(5)
assert(pm.report("pat"):find("keeper is not loaded"), pm.report("pat"))
assert(logs[#logs]:find("keeper is not loaded") and #logs == 1, "logged once per change")
keeper_object.get_pos = function() return {x = 0, y = 0, z = 1} end
stacks[key(plate)] = "mcl_core:apple"
step(1)
assert(pm.report("pat"):find("plate holds an item"))
stacks[key(plate)] = nil
step(1)
assert(logs[#logs]:find("eating"))
mcl_cozy.players.pat = nil
step(0.5)
assert(logs[#logs]:find("stopped: stood up"))

-- Disconnect mid-meal.
day = day + 1
player("pat", 5)
sit("pat", west)
step(5)
assert(eating())
local connected_object = {get_player_name = function() return "pat" end}
connected.pat = nil
on_leave(connected_object)
step(0.4)
assert(not eating() and meals_shown() == 0 and next(pm.diners) == nil, "disconnect clears")
mcl_cozy.players.pat = nil

-- Seat taken: another player takes over the chair, the first is out.
day = day + 1
player("pat", 5)
player("quin", 5)
sit("pat", west)
step(5)
assert(eating())
mcl_cozy.players.pat = nil
sit("quin", west)
step(0.4)
assert(pm.diners.pat == nil and pm.diners.quin and not eating(), "new sitter starts afresh")
mcl_cozy.players.quin = nil
step(0.4)

-- Two players at one plate: one meal, the other waits for the plate.
day = day + 1
player("pat", 5)
player("quin", 5)
sit("pat", west)
sit("quin", east)
step(4)
assert(meals_shown() == 1, "one meal per plate")
local first = hunger.pat > 5 and "pat" or "quin"
local second = first == "pat" and "quin" or "pat"
assert(hunger[second] == 5, "the other has had nothing yet")
step(14)
assert(hunger[first] == 8)
step(8)
assert(hunger[second] > 5, "served when the plate was free")
mcl_cozy.players.pat, mcl_cozy.players.quin = nil, nil
step(0.4)

-- Keeper off duty: seated, but nothing is served; it starts when he is back.
day = day + 1
player("pat", 5)
keeper_object.get_pos = function() return {x = 30, y = 0, z = 30} end
sit("pat", west)
step(8)
assert(not eating() and hunger.pat == 5, "no keeper, no meal")
keeper_object.get_pos = function() return {x = 0, y = 0, z = 1} end
step(1)
assert(eating(), "keeper on duty: served")
mcl_cozy.players.pat = nil
step(0.4)

-- Outside a staffed tavern nothing changes: no jukebox near the chair.
day = day + 1
nodes[key({x = 20, y = 0, z = 20})] = {name = "mcl_decor:chair_wooden", param2 = 3}
nodes[key({x = 19, y = 0, z = 20})] = "mcl_decor:table_wooden"
nodes[key({x = 19, y = 1, z = 20})] = "mcl_itemframes:plate"
player("pat", 5)
sit("pat", {x = 20, y = 0, z = 20})
step(10)
assert(meals_shown() == 0 and hunger.pat == 5 and pm.diners.pat.table == nil, "not a tavern")
mcl_cozy.players.pat = nil
step(0.4)

-- A villager's reservation: the player in the chair wins it, and the villager's
-- hold on the plate does not block the player once the villager stood.
day = day + 1
player("pat", 5)
local ben = villager("ben", {x = 1, y = -0.49, z = 1})
def.do_custom(ben, 0.1)
assert(ben._villages_seated and vector.equals(ben._villages_seat.chair, west))
sit("pat", west)
def.do_custom(ben, 0.1)
assert(not ben._villages_seated, "villager gives the chair to the player")
step(5)
assert(eating() and meals_shown() == 1, "player served")

-- A pantry (tavern_pantry.lua): a chest within reach of the jukebox makes dinner real.
mcl_cozy.players.pat = nil
step(0.4)
for _, entity in ipairs(entities) do entity.removed = true end
local chest = {x = -2, y = 0, z = 0}
nodes[key(chest)] = "mcl_chests:chest"
local pantry_items = {}
local function inventory_of(list)
	local function parse(item)
		local name, count = item:match("^(%S+)%s*(%d*)")
		return name, tonumber(count) or 1
	end
	return {
		get_size = function() return 27 end,
		get_list = function()
			local stacks_out = {}
			for name, count in pairs(list) do
				table.insert(stacks_out, {get_name = function() return name end, get_count = function() return count end})
			end
			return stacks_out
		end,
		contains_item = function(_, _, item)
			local name, count = parse(item)
			return (list[name] or 0) >= count
		end,
		remove_item = function(_, _, item)
			local name, count = parse(item)
			local moved = math.min(list[name] or 0, count)
			list[name] = (list[name] or 0) - moved
			if list[name] == 0 then list[name] = nil end
			return {get_count = function() return moved end}
		end,
		room_for_item = function() return true end,
		add_item = function(_, _, item)
			local name, count = parse(item)
			list[name] = (list[name] or 0) + count
			return {get_count = function() return 0 end}
		end,
	}
end
local plain_meta = minetest.get_meta
minetest.get_meta = function(pos)
	local meta = plain_meta(pos)
	if key(pos) == key(chest) then meta.get_inventory = function() return inventory_of(pantry_items) end end
	return meta
end
minetest.is_protected = function() return false end

-- A villager guest: nothing in the pantry, nothing served.
day = day + 1
local vera = {_id = "vera", _villages_seat = {table = tabletop}}
vera.object = {get_pos = function() return {x = 2, y = 0, z = 0} end}
now = now + 10
meal.tick(vera, 0.1, jukebox)
now = now + 5
meal.tick(vera, 0.1, jukebox)
assert(not vera._villages_meal and meal.explain(vera, jukebox) == "the pantry is empty")
-- A loaf in the pantry, but she has no emerald: not served, nothing used up.
pantry_items["mcl_farming:bread"] = 1
meal.tick(vera, 0.1, jukebox)
assert(not vera._villages_meal and meal.explain(vera, jukebox):find("cannot pay"), meal.explain(vera, jukebox))
assert(pantry_items["mcl_farming:bread"] == 1)
-- Fed well enough already: she does not order, emerald or not.
-- A dinner costs the keeper's posted price (dinner.lua, ticket 39b): with no plate cost
-- known, a loaf's base price at the starting margin, rounded up.
local ledger = dofile("ledger.lua")
local dinner = dofile("dinner.lua")
local P = math.ceil(ledger.price("mcl_farming:bread") * dinner.MARGIN_START)
assert(dinner.price(kate) == P)
vera._villages_belongings = {["mcl_core:emerald"] = 128}
vera._villages_food = 10
meal.tick(vera, 0.1, jukebox)
assert(not vera._villages_meal and meal.explain(vera, jukebox) == "the diner is not hungry")
-- Hungry with an emerald: served, she pays into the pantry, and it feeds her.
vera._villages_food = nil
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_meal.item == "mcl_farming:bread", "served from the pantry")
assert(pantry_items["mcl_farming:bread"] == nil, "taken out of the pantry")
assert(vera._villages_food == 4, "fed when served")
assert(vera._villages_belongings["mcl_core:emerald"] == 128 - P and pantry_items["mcl_core:emerald"] == P, "paid a dinner")
assert(logs[#logs]:find("villager vera paid " .. P .. " emerald%(s%) for dinner at the tavern at"), "the payment is logged")
assert((vera._villages_tally and vera._villages_tally.money and vera._villages_tally.money.paid or 0) == P, "a dinner is trade (ticket 48b)")
-- Paying taught her what a dinner costs (dinner.lua).
assert(math.abs(dinner.reference(vera) - P) < math.abs(ledger.DINNER - P))
now = now + 20
meal.tick(vera, 0.1, jukebox)
assert(not vera._villages_meal)
-- No dish in the pantry, but carrots: a last-resort plate of four, at dinner's price.
-- (Her first evening, broke with a loaf left, marked the dinner down: back to 1 here.)
day = day + 1
kate._villages_dinner = nil
pantry_items["mcl_core:emerald"] = nil
pantry_items["mcl_farming:carrot_item"] = 3
vera._villages_food = 0
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(not vera._villages_meal and meal.explain(vera, jukebox) == "the pantry is empty", "three carrots are no plate")
pantry_items["mcl_farming:carrot_item"] = 5
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_meal.item == "mcl_farming:carrot_item", "a plate of carrots")
assert(pantry_items["mcl_farming:carrot_item"] == 1 and vera._villages_food == 4, "four carrots, four points")
assert(pantry_items["mcl_core:emerald"] == P, "paid a dinner")
now = now + 20
meal.tick(vera, 0.1, jukebox)
-- With a dish in the pantry, the carrots stay.
day = day + 1
pantry_items["mcl_farming:carrot_item"] = 8
pantry_items["mcl_farming:bread"] = 1
vera._villages_food = 0
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_meal.item == "mcl_farming:bread" and pantry_items["mcl_farming:carrot_item"] == 8)
now = now + 20
meal.tick(vera, 0.1, jukebox)
pantry_items["mcl_farming:carrot_item"] = nil
-- Seconds (2026-11-16): still at or below 8 points after a dish, she is served more, each
-- at the price of the first, up to 3 in all. (A raw plate is never a second: above, the
-- carrots stayed after the loaf.)
day = day + 1
pantry_items["mcl_core:emerald"] = nil
pantry_items["mcl_farming:bread"] = 5
vera._villages_food = 0
local vera_had = vera._villages_belongings["mcl_core:emerald"]
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_food == 12, "three loaves: " .. tostring(vera._villages_food))
assert(pantry_items["mcl_farming:bread"] == 2)
local vera_paid = vera_had - vera._villages_belongings["mcl_core:emerald"]
assert(vera_paid > 0 and vera_paid % 3 == 0 and pantry_items["mcl_core:emerald"] == vera_paid, "paid for each")
assert(logs[#logs]:find("villager vera had 2 more dish%(es%) at the tavern"), logs[#logs])
now = now + 20
meal.tick(vera, 0.1, jukebox)
-- Hungry, at 4 (and well off, so a dinner is worth its price to her): two dishes take her
-- above 8, and that is all.
day = day + 1
vera._villages_belongings["mcl_core:emerald"] = 5000
vera._villages_food = 4
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_food == 12 and pantry_items["mcl_farming:bread"] == nil,
	tostring(vera._villages_food) .. " " .. meal.explain(vera, jukebox))
now = now + 20
meal.tick(vera, 0.1, jukebox)
-- The pantry runs out before she is above 8: that counts as running out (dinner.lua).
day = day + 1
pantry_items["mcl_farming:bread"] = 1
vera._villages_food = 0
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_food == 4 and pantry_items["mcl_farming:bread"] == nil)
assert(kate._villages_dinner and kate._villages_dinner.out, "ran out on her seconds")
now = now + 20
meal.tick(vera, 0.1, jukebox)
-- Back to a dinner factor of 1 for what follows.
day = day + 1
kate._villages_dinner = nil
-- Take-home dishes (ticket 48c): fed, and owning no food, she buys two loaves to keep at
-- the dinner price, up to two days' food; the pantry keeps its last three for later guests.
do
	pantry_items["mcl_farming:bread"] = 10
	pantry_items["mcl_core:emerald"] = nil
	vera._villages_food = 4
	vera._villages_belongings["mcl_farming:bread"] = nil
	now = now + 10
	meal.tick(vera, 0.1, jukebox)
	assert(vera._villages_food == 12 and vera._villages_belongings["mcl_farming:bread"] == 2,
		tostring(vera._villages_belongings["mcl_farming:bread"]))
	assert(pantry_items["mcl_farming:bread"] == 6)
	assert(logs[#logs]:find("villager vera took 2 dish%(es%) home"), logs[#logs])
	now = now + 20
	meal.tick(vera, 0.1, jukebox)
	-- Holding two days' food, she takes none; nor past the pantry's last three.
	day = day + 1
	vera._villages_food = 4
	now = now + 10
	meal.tick(vera, 0.1, jukebox)
	assert(vera._villages_belongings["mcl_farming:bread"] == 2 and pantry_items["mcl_farming:bread"] == 4)
	now = now + 20
	meal.tick(vera, 0.1, jukebox)
	day = day + 1
	vera._villages_belongings["mcl_farming:bread"] = nil
	pantry_items["mcl_farming:bread"] = 5
	vera._villages_food = 4
	now = now + 10
	meal.tick(vera, 0.1, jukebox)
	assert((vera._villages_belongings["mcl_farming:bread"] or 0) == 0 and pantry_items["mcl_farming:bread"] == 3)
	now = now + 20
	meal.tick(vera, 0.1, jukebox)
	day = day + 1
	pantry_items["mcl_farming:bread"] = nil
	kate._villages_dinner = nil
end
-- Variety (ticket 34): she is served the dish she ate least of lately, not bread again;
-- the keeper notes each dish its guests ate.
pantry_items["mcl_core:emerald"] = nil
pantry_items["mcl_farming:bread"] = 3
pantry_items["mcl_farming:potato_item_baked"] = 3
vera._villages_meals = {[day] = {["mcl_farming:bread"] = 6}}
vera._villages_belongings["mcl_core:emerald"] = 5000
vera._villages_food = 4
kate._villages_served_dishes = nil
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_meal.item == "mcl_farming:potato_item_baked", "a change from bread")
assert(vera._villages_meals[day]["mcl_farming:potato_item_baked"] == 2, "both dishes baked potato")
assert(kate._villages_served_dishes[day]["mcl_farming:potato_item_baked"] == 2, "the keeper noted them")
now = now + 20
meal.tick(vera, 0.1, jukebox)
pantry_items["mcl_farming:bread"], pantry_items["mcl_farming:potato_item_baked"] = nil, nil
day = day + 1
kate._villages_dinner = nil
-- A dish off the old menu (ticket 35): a cooked chicken the keeper bought is served too.
pantry_items["mcl_core:emerald"] = nil
pantry_items["mcl_mobitems:cooked_chicken"] = 1
vera._villages_food = 7
now = now + 10
meal.tick(vera, 0.1, jukebox)
assert(vera._villages_meal and vera._villages_meal.item == "mcl_mobitems:cooked_chicken", meal.explain(vera, jukebox))
assert(pantry_items["mcl_mobitems:cooked_chicken"] == nil)
now = now + 20
meal.tick(vera, 0.1, jukebox)
day = day + 1
kate._villages_dinner = nil
-- Broke (2026-11-13): short of a dinner's price, a raw plate of carrots or beetroot for
-- one emerald, dish or no dish in the pantry; with no emerald, nothing, and no seat.
day = day + 1
pantry_items["mcl_core:emerald"] = nil
pantry_items["mcl_farming:bread"] = 1
pantry_items["mcl_farming:beetroot_item"] = 5
local bo = {_id = "bo", _villages_seat = {table = tabletop}, _villages_food = 0,
	_villages_belongings = {["mcl_core:emerald"] = 3}}
bo.object = {get_pos = function() return {x = 2, y = 0, z = 0} end}
assert(meal.would_serve(bo, jukebox), "it would be served: a seat for it")
now = now + 10
meal.tick(bo, 0.1, jukebox)
now = now + 5
meal.tick(bo, 0.1, jukebox)
assert(bo._villages_meal and bo._villages_meal.item == "mcl_farming:beetroot_item", "a raw plate, not the loaf")
assert(pantry_items["mcl_farming:beetroot_item"] == 1 and pantry_items["mcl_farming:bread"] == 1 and bo._villages_food == 4)
assert(bo._villages_belongings["mcl_core:emerald"] == 2 and pantry_items["mcl_core:emerald"] == 1, "one emerald")
now = now + 20
meal.tick(bo, 0.1, jukebox)
day = day + 1
-- Merely hungry with no emerald: no seat. Starving with none (ticket 39h): the raw plate free.
bo._villages_food, bo._villages_belongings["mcl_core:emerald"] = 2, 0
pantry_items["mcl_farming:beetroot_item"] = 8
assert(not meal.would_serve(bo, jukebox), "no emerald, not starving: no seat")
assert(meal.explain(bo, jukebox):find("cannot pay"))
bo._villages_food = 0
assert(meal.would_serve(bo, jukebox), "starving: a seat")
now = now + 10
meal.tick(bo, 0.1, jukebox)
now = now + 5
meal.tick(bo, 0.1, jukebox)
assert(bo._villages_meal and bo._villages_meal.item == "mcl_farming:beetroot_item", "the raw plate")
assert(pantry_items["mcl_farming:beetroot_item"] == 4 and bo._villages_food == 4, "fed")
assert(bo._villages_belongings["mcl_core:emerald"] == 0 and (pantry_items["mcl_core:emerald"] or 0) == 1, "for nothing")
now = now + 20
meal.tick(bo, 0.1, jukebox)
-- Raw potatoes (ticket 39h): with no carrots or beetroot, 4 potatoes make the plate.
do
	pantry_items["mcl_farming:beetroot_item"] = nil
	pantry_items["mcl_farming:bread"] = nil
	pantry_items["mcl_farming:potato_item"] = 5
	local po = {_id = "po", _villages_seat = {table = tabletop}, _villages_food = 0,
		_villages_belongings = {["mcl_core:emerald"] = 3}}
	po.object = bo.object
	assert(meal.would_serve(po, jukebox))
	now = now + 10
	meal.tick(po, 0.1, jukebox)
	now = now + 5
	meal.tick(po, 0.1, jukebox)
	assert(po._villages_meal and po._villages_meal.item == "mcl_farming:potato_item", "a plate of potatoes")
	assert(pantry_items["mcl_farming:potato_item"] == 1 and po._villages_food == 4)
	assert(po._villages_belongings["mcl_core:emerald"] == 2, "one emerald")
	now = now + 20
	meal.tick(po, 0.1, jukebox)
	pantry_items["mcl_farming:potato_item"] = nil
	pantry_items["mcl_farming:bread"] = 1
	pantry_items["mcl_farming:beetroot_item"] = 8
end
-- Starving and able to pay but unwilling (ticket 22b): the raw plate at one emerald, as
-- if broke. Merely hungry and unwilling: nothing.
do
	day = day + 1
	pantry_items["mcl_farming:bread"] = 1
	-- Able to pay tonight's price, whatever the evenings before made it.
	local Q = dinner.price(kate)
	local cheapskate = {_id = "cheap", _villages_seat = {table = tabletop}, _villages_food = 0,
		_villages_prices = {["group:food"] = 0.05}, _villages_belongings = {["mcl_core:emerald"] = Q + 2}}
	cheapskate.object = {get_pos = function() return {x = 2, y = 0, z = 0} end}
	local hungry = {_id = "hun", _villages_seat = {table = tabletop}, _villages_food = 2, _villages_prices = {["group:food"] = 0.05},
		_villages_belongings = {["mcl_core:emerald"] = Q + 2}}
	hungry.object = cheapskate.object
	assert(meal.explain(hungry, jukebox):find("not worth"), meal.explain(hungry, jukebox))
	-- What it would pay is noted for the keeper's dish ceiling (dinner.valued); one that
	-- cannot pay, at what it holds.
	local values = kate._villages_dinner.values or {}
	assert(values.hun and values.hun < Q, tostring(values.hun))
	local broke = {_id = "brk", _villages_seat = {table = tabletop}, _villages_food = 2,
		_villages_belongings = {["mcl_core:emerald"] = 0}}
	broke.object = cheapskate.object
	if Q > 1 then
		meal.explain(broke, jukebox)
		assert(kate._villages_dinner.values.brk == 0, tostring(kate._villages_dinner.values.brk))
	end
	now = now + 10
	meal.tick(cheapskate, 0.1, jukebox)
	now = now + 5
	meal.tick(cheapskate, 0.1, jukebox)
	assert(cheapskate._villages_meal and cheapskate._villages_meal.item == "mcl_farming:beetroot_item", "the raw plate")
	assert(cheapskate._villages_belongings["mcl_core:emerald"] == Q + 1 and pantry_items["mcl_farming:bread"] == 1)
	now = now + 20
	meal.tick(cheapskate, 0.1, jukebox)
end
-- One that can pay but is not hungry takes no seat either.
assert(not meal.would_serve({_id = "fed", _villages_food = 12, _villages_belongings = {["mcl_core:emerald"] = 99}}, jukebox))
pantry_items["mcl_farming:beetroot_item"], pantry_items["mcl_farming:bread"] = nil, nil
pantry_items["mcl_core:emerald"] = 18
-- The keeper's household eats free: a bed in the keeper's house.
day = day + 1
local hal = {_id = "hal", _villages_seat = {table = tabletop}, _bed = {x = 1, y = 0, z = 3}}
hal.object = {get_pos = function() return {x = 2, y = 0, z = 0} end}
pantry_items["mcl_farming:bread"] = 1
now = now + 10
meal.tick(hal, 0.1, jukebox)
now = now + 5
meal.tick(hal, 0.1, jukebox)
assert(hal._villages_meal and hal._villages_food == 4 and pantry_items["mcl_core:emerald"] == 18, "household eats free")
now = now + 20
meal.tick(hal, 0.1, jukebox)
-- The cleric eats free too (ticket 24), with no emerald.
day = day + 1
local cleo = {_id = "cleo", _profession = "cleric", _villages_seat = {table = tabletop}, _bed = {x = 30, y = 0, z = 30}}
cleo.object = {get_pos = function() return {x = 2, y = 0, z = 0} end}
assert(not (meal.explain(cleo, jukebox) or ""):find("cannot pay"), meal.explain(cleo, jukebox))
pantry_items["mcl_farming:bread"] = 1
now = now + 10
meal.tick(cleo, 0.1, jukebox)
now = now + 5
meal.tick(cleo, 0.1, jukebox)
assert(cleo._villages_meal and cleo._villages_food == 4 and pantry_items["mcl_core:emerald"] == 18, "the cleric eats free")
now = now + 20
meal.tick(cleo, 0.1, jukebox)
pantry_items["mcl_core:emerald"] = nil
-- Over its savings the cleric pays, and dines without weighing the price (ticket 27).
day = day + 1
local rich = {_id = "rich-cleric", _profession = "cleric", _villages_seat = {table = tabletop},
	_bed = {x = 40, y = 0, z = 40}, _villages_belongings = {["mcl_core:emerald"] = 3000}}
rich.object = {get_pos = function() return {x = 2, y = 0, z = 0} end}
pantry_items["mcl_farming:bread"] = 1
now = now + 10
meal.tick(rich, 0.1, jukebox)
now = now + 5
meal.tick(rich, 0.1, jukebox)
local paid = 3000 - (rich._villages_belongings and rich._villages_belongings["mcl_core:emerald"] or 0)
assert(rich._villages_meal and paid > 0 and (pantry_items["mcl_core:emerald"] or 0) == paid, "the rich cleric pays " .. paid)
now = now + 20
meal.tick(rich, 0.1, jukebox)
pantry_items["mcl_core:emerald"] = nil

-- A player pays the tavern's posted dinner price (dinner.lua) into the pantry for the meal.
day = day + 1
local purses = {}
local plain_player = player
player = function(name, h)
	local object = plain_player(name, h)
	purses[name] = purses[name] or {}
	object.get_inventory = function() return inventory_of(purses[name]) end
	return object
end
player("pat", 5)
-- Posted by the keeper each tick (keeper_supply.lua).
local posted = dinner.settle(kate, jukebox, day)
assert(dinner.posted(jukebox) == posted)
purses.pat["mcl_core:emerald"] = posted
pantry_items["mcl_farming:potato_item_baked"] = 1
sit("pat", west)
step(5)
assert(eating(), "a paying player is served")
assert((kate._villages_dinner.served or 0) >= 1, "counted toward the evening's demand (ticket 22c)")
assert(purses.pat["mcl_core:emerald"] == nil and pantry_items["mcl_core:emerald"] == posted, "paid into the pantry")
assert(pantry_items["mcl_farming:potato_item_baked"] == nil, "the meal came out of the pantry")
step(14)
assert(hunger.pat == 8, "fed by the bites as before")
mcl_cozy.players.pat = nil
step(0.4)

-- No emerald: not served, and the report says why. Nothing is used up.
day = day + 1
player("pat", 5)
pantry_items["mcl_farming:bread"] = 2
sit("pat", west)
step(6)
assert(not eating() and pm.report("pat"):find("cannot pay"), pm.report("pat"))
assert(pantry_items["mcl_farming:bread"] == 2 and pantry_items["mcl_core:emerald"] == posted)
mcl_cozy.players.pat = nil
step(0.4)

print("meal.lua: ok")

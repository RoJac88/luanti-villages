-- Run with: lua tests/herd.lua
local now = 1000
local logs, objects, nodes = {}, {}, {}
local function key(p) return p.x .. "," .. p.y .. "," .. p.z end

vector = {
	new = function(a) return {x = a.x, y = a.y, z = a.z} end,
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
	round = function(a) return {x = math.floor(a.x + 0.5), y = math.floor(a.y + 0.5), z = math.floor(a.z + 0.5)} end,
}

-- A flat stone floor at y = 0, air above.
for x = -10, 10 do for z = -10, 10 do nodes[key({x = x, y = 0, z = z})] = "mcl_core:stone" end end

local function cow_at(pos, fields)
	local cow = {name = "mobs_mc:cow", health = 10}
	for k, v in pairs(fields or {}) do cow[k] = v end
	local object = {pos = vector.new(pos)}
	function object:get_pos() return self.pos end
	function object:set_pos(p) self.pos = vector.new(p) end
	function object:get_luaentity() return cow end
	function object:is_player() return false end
	function object:remove() objects[self] = nil cow.removed = true end
	cow.object = object
	objects[object] = true
	return cow
end

minetest = {
	get_modpath = function() return "." end,
	get_gametime = function() return now end,
	get_timeofday = function() return 0.5 end,
	settings = {get = function() return nil end, get_bool = function(_, _, default) return default end},
	log = function(_, message) logs[#logs + 1] = message end,
	registered_items = {},
	registered_nodes = {["mcl_core:stone"] = {walkable = true}, air = {walkable = false}},
	get_node_or_nil = function(p) return {name = nodes[key(p)] or "air"} end,
	get_objects_inside_radius = function(center, radius)
		local list = {}
		for object in pairs(objects) do
			if vector.distance(object:get_pos(), center) <= radius then list[#list + 1] = object end
		end
		return list
	end,
	add_entity = function(pos) return cow_at(pos).object end,
	pos_to_string = function(p) return "(" .. p.x .. "," .. p.y .. "," .. p.z .. ")" end,
}
mcl_mobs = {spawn_child = function(pos) return cow_at(pos, {child = true}).object end}

local herd = dofile("herd.lua")
local possessions = dofile("possessions.lua")
local BEEF, LEATHER, WHEAT = "mcl_mobitems:beef", "mcl_mobitems:leather", "mcl_farming:wheat_item"
local jobsite = {x = 0, y = 1, z = 0}
local function logged(text)
	for _, line in ipairs(logs) do if line:find(text, 1, true) then return true end end
	return false
end

local worker = {_id = "leather1", _profession = "leatherworker", _jobsite = jobsite, _villages_food = 12,
	object = {get_pos = function() return jobsite end}}

-- A spot to set a cow on: on the floor, two air above, beside the jobsite.
local spot = herd.spot(jobsite)
assert(spot and spot.y == 1 and math.max(math.abs(spot.x), math.abs(spot.z)) == 2)

-- No cow near: the herd is seeded once.
local list, wild = herd.scan(worker, jobsite)
assert(#list == 0 and #wild == 0)
list = herd.gather(worker, jobsite, list, wild)
assert(#list == herd.SEED_COWS and list[1]._villages_herder == "leather1" and logged("started a herd of 2"))
assert(worker._villages_herd_seeded)
-- With two cows it takes on no wild one: the herd grows by breeding.
local stray = cow_at({x = 5, y = 1, z = 0})
local far = cow_at({x = 30, y = 1, z = 0})
local others = cow_at({x = 3, y = 1, z = 3}, {_villages_herder = "someone"})
list, wild = herd.scan(worker, jobsite)
assert(#list == 2 and #wild == 1 and wild[1] == stray)
list = herd.gather(worker, jobsite, list, wild)
assert(#list == 2 and not stray._villages_herder, "a herd of two takes on none")
-- The whole herd dies: a wild cow that comes near is taken on, up to two, so a player
-- can restart it. One far off, or another's, is not; nor is it seeded again.
for _, cow in ipairs(list) do cow.object:remove() end
local second = cow_at({x = -4, y = 1, z = 2})
local third = cow_at({x = 2, y = 1, z = -4})
list, wild = herd.scan(worker, jobsite)
assert(#list == 0 and #wild == 3)
list = herd.gather(worker, jobsite, list, wild)
assert(#list == herd.SEED_COWS and not logged("started a herd of 0"))
local adopted = 0
for _, cow in ipairs({stray, second, third}) do
	if cow._villages_herder == "leather1" then adopted = adopted + 1 end
end
assert(adopted == 2 and not far._villages_herder and others._villages_herder == "someone")
-- A third is left wild; bring the herd back to three for what follows.
for _, cow in ipairs({stray, second, third}) do cow._villages_herder = "leather1" end
list = herd.scan(worker, jobsite)
assert(#list == 3)

-- Bound to the jobsite: a cow past BOUND walks back, one past LEASH is set down beside it.
do
	local wanderer = cow_at({x = 15, y = 1, z = 0}, {_villages_herder = "leather1"})
	local runaway = cow_at({x = 25, y = 1, z = 0}, {_villages_herder = "leather1"})
	local walked, args
	wanderer.gopath = function(_, target, ...) walked, args = target, {n = select("#", ...), ...} end
	assert(herd.keep_near(jobsite, {wanderer, runaway, stray}) == 2)
	assert(walked and vector.distance(walked, jobsite) <= 6, "walks home")
	assert(args.n == 2 and args[1] == nil and args[2] == true, "VoxeLibre's gopath(target, callback, prioritised)")
	assert(vector.distance(runaway.object:get_pos(), jobsite) <= 6, "set down beside the jobsite")
	wanderer.object:remove()
	runaway.object:remove()
end

-- Breeding takes two wheat and makes a calf of the herd.
assert(herd.tend(worker, jobsite, list) == nil, "no wheat, no calf")
possessions.add(worker, WHEAT, 4)
assert(herd.tend(worker, jobsite, list) == "bred" and possessions.count(worker, WHEAT) == 2)
list = herd.scan(worker, jobsite)
assert(#list == 4)
-- A calf grown: four adults, the herd's size. One more calf, then no room.
for _, cow in ipairs(list) do cow.child = nil end
assert(herd.tend(worker, jobsite, list) == "bred")
list = herd.scan(worker, jobsite)
assert(#list == 5 and herd.tend(worker, jobsite, list) == nil, "a full herd and a calf: no more")
-- Grown past the herd size: one is slaughtered for its beef and leather.
for _, cow in ipairs(list) do cow.child = nil end
assert(herd.tend(worker, jobsite, list) == "slaughtered")
assert(possessions.count(worker, BEEF) >= 1 and possessions.count(worker, LEATHER) >= 0)
assert(#herd.scan(worker, jobsite) == herd.HERD_SIZE and logged("slaughtered a cow for"))
-- The drops' ranges.
local lo = cow_at({x = 2, y = 1, z = 2}, {_villages_herder = "leather1"})
local beef, leather = herd.slaughter(worker, lo, function(a) return a end)
assert(beef == 1 and leather == herd.LEATHER_MIN and lo.removed, "by hand: the least leather")
local hi = cow_at({x = 2, y = 1, z = 2}, {_villages_herder = "leather1"})
beef, leather = herd.slaughter(worker, hi, function(_, b) return b end)
assert(beef == 3 and leather == herd.LEATHER_MAX)

-- An axe multiplies the leather (ticket 31): it takes up the best one held and wears it.
local IRON_AXE, STONE_AXE = "mcl_tools:axe_iron", "mcl_tools:axe_stone"
local axeman = {_id = "leather3", _profession = "leatherworker", _jobsite = jobsite, _villages_food = 12,
	_villages_belongings = {[STONE_AXE] = 1, [IRON_AXE] = 1}}
local cow = cow_at({x = 2, y = 1, z = 2}, {_villages_herder = "leather3"})
beef, leather = herd.slaughter(axeman, cow, function(a) return a end)
assert(leather == herd.LEATHER_MIN * 4 and axeman._villages_wants.cleaver.item == IRON_AXE, "iron: four times")
assert(possessions.count(axeman, STONE_AXE) == 1 and possessions.count(axeman, IRON_AXE) == 0)
assert(logged("axe rate 4"))
-- Worn out after its uses, the stone one is taken up next.
axeman._villages_wants.cleaver.left = 1
herd.slaughter(axeman, cow_at({x = 2, y = 1, z = 2}), function(a) return a end)
beef, leather = herd.slaughter(axeman, cow_at({x = 2, y = 1, z = 2}), function(a) return a end)
assert(leather == herd.LEATHER_MIN * 3 and axeman._villages_wants.cleaver.item == STONE_AXE, "then stone: three times")

-- A leatherworker wants wheat for its herd.
local view = possessions.assess({_id = "leather2", _profession = "leatherworker", _villages_food = 12})
assert((view.targets[WHEAT] or 0) >= herd.HERD_WHEAT)
-- And an axe: the iron one, and the stone one while it has none in use.
assert(view.targets[IRON_AXE] == 1 and view.targets[STONE_AXE] == 1)

assert(herd.status(worker):find("cows", 1, true) and herd.status({_profession = "farmer"}) == "not a leatherworker")

-- On Mineclonia a cow's gopath is (target, speed_bonus, animation): no `true`,
-- which became its animation and crashed the server's next step.
do
	mobs_mc = {villager_base = {}}
	local mcl_herd = dofile("herd.lua")
	mobs_mc = nil
	local wanderer = cow_at({x = 15, y = 1, z = 0}, {_villages_herder = "leather1"})
	local walked, args
	wanderer.gopath = function(_, target, ...) walked, args = target, {n = select("#", ...)} end
	assert(mcl_herd.keep_near(jobsite, {wanderer}) == 1)
	assert(walked and vector.distance(walked, jobsite) <= 6 and args.n == 0, "Mineclonia's gopath(target)")
	wanderer.object:remove()
end

print("herd.lua: ok")

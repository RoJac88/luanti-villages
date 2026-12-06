-- Run with: lua tests/cartographer_maps.lua
vector = {round = function(p) return {x = math.floor(p.x + 0.5), y = math.floor(p.y + 0.5), z = math.floor(p.z + 0.5)} end}
minetest = {get_modpath = function() return "." end}
lv_maps = {}
local maps_module = dofile("cartographer_maps.lua")
local goods = dofile("premium.lua").LINES.cartographer.goods

-- Ocean temples from tier 3, woodland cabins from 4: the levels of the map offers.
local function set(list)
	local s = {}
	for _, k in ipairs(list) do s[k] = true end
	return s
end
assert(#maps_module.kinds_for(goods, 2) == 0)
local three = set(maps_module.kinds_for(goods, 3))
assert(three.ocean_temple and not three.woodland_cabin)
local five = set(maps_module.kinds_for(goods, 5))
assert(five.ocean_temple and five.woodland_cabin)

-- Without lv_maps (or with no map line) there is nothing to install.
assert(maps_module.install({goods = goods}) == nil)
assert(maps_module.install({maps = {}}) == nil)

-- Installed: cartographers start their village's charts; the trade window asks by its
-- cartographer's position, answered for its village's centre.
local charted, step = {}, nil
local maps = {
	enabled = function(kind) return kind ~= "woodland_cabin" or maps_enabled_cabin end,
	chart = function(kind, center) charted[#charted + 1] = {kind = kind, center = center} return true end,
	available = function(center, kind, name) return 2, nil, center end,
	take = function(center, kind, name) return {center = center, kind = kind, name = name}, function() end end,
}
maps_enabled_cabin = true
local village
local villages = {
	read_village = function() return village end,
	update_village = function(pos) village = {center = pos} return village end,
}
local cartographer = {name = "mobs_mc:villager", _profession = "cartographer", _max_trade_tier = 3,
	object = {get_pos = function() return {x = 10.4, y = 5, z = 9.6} end}}
local child = {name = "mobs_mc:villager", _profession = "cartographer", _max_trade_tier = 5, child = true,
	object = cartographer.object}
local engine = {
	luaentities = {cartographer, child},
	register_globalstep = function(f) step = f end,
}
local view = maps_module.install({maps = maps, village_index = villages, goods = goods, engine = engine})
assert(view)
-- No village record yet: nothing to sell.
local n, why = view.available({x = 10, y = 5, z = 10}, "ocean_temple", "p")
assert(n == 0 and why == "has no village to chart from")
assert(view.take({x = 10, y = 5, z = 10}, "ocean_temple", "p") == nil)
-- The first step: a tier 3 cartographer starts an ocean chart round a new village record.
step(0.1)
assert(#charted == 1 and charted[1].kind == "ocean_temple", "no woodland chart below tier 4; a child charts nothing")
assert(charted[1].center.x == 10 and charted[1].center.z == 10)
-- Again only after ENLIST_SECONDS.
step(1)
assert(#charted == 1)
-- At tier 4 the woodland chart too, unless the cabin can't be charted here.
cartographer._max_trade_tier = 4
step(maps_module.ENLIST_SECONDS)
assert(#charted == 3 and charted[3].kind == "woodland_cabin")
maps_enabled_cabin = false
step(maps_module.ENLIST_SECONDS)
assert(#charted == 4 and charted[4].kind == "ocean_temple")
-- The trade window's view, by the village centre.
village = {center = {x = 0, y = 0, z = 0}}
local count, _, center = view.available({x = 10, y = 5, z = 10}, "ocean_temple", "p")
assert(count == 2 and center == village.center)
local stack = view.take({x = 10, y = 5, z = 10}, "woodland_cabin", "p")
assert(stack.center == village.center and stack.kind == "woodland_cabin" and stack.name == "p")

print("cartographer_maps tests passed")

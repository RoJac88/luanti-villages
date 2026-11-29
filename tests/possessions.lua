-- Run with: lua tests/possessions.lua
local now = 0
local nodes, metas, sizes, dropped, logs = {}, {}, {}, {}, {}
local settings = {}
local protected = {}
local function key(pos) return pos.x .. "," .. pos.y .. "," .. pos.z end
local function parse(k)
	local x, y, z = k:match("(-?%d+),(-?%d+),(-?%d+)")
	return {x = tonumber(x), y = tonumber(y), z = tonumber(z)}
end

vector = {
	new = function(a) return {x = a.x, y = a.y, z = a.z} end,
	equals = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
	distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
	add = function(a, n) return {x = a.x + n, y = a.y + n, z = a.z + n} end,
	subtract = function(a, n) return {x = a.x - n, y = a.y - n, z = a.z - n} end,
}

minetest = {
	get_modpath = function() return "." end,
	get_gametime = function() return now end,
	settings = {
		get = function(_, name) return settings[name] end,
		get_bool = function(_, name, default)
			if settings[name] == nil then return default end
			return settings[name]
		end,
	},
	log = function(_, message) table.insert(logs, message) end,
	is_protected = function(pos) return protected[key(pos)] == true end,
	pos_to_string = function(p) return "(" .. key(p) .. ")" end,
	string_to_pos = function(s)
		if s == "" then return nil end
		return parse(s)
	end,
	add_item = function(pos, item) table.insert(dropped, item) end,
	get_node_or_nil = function(pos) return {name = nodes[key(pos)] or "air"} end,
	get_meta = function(pos)
		local k = key(pos)
		metas[k] = metas[k] or {}
		return {
			get_string = function(_, field) return metas[k][field] or "" end,
			set_string = function(_, field, value) metas[k][field] = value end,
			get_inventory = function()
				return {get_size = function() return sizes[k] or 0 end, get_list = function() return {} end}
			end,
		}
	end,
	find_nodes_in_area = function(minp, maxp, names)
		local wanted = {}
		for _, name in ipairs(names) do wanted[name] = true end
		local found = {}
		for k, name in pairs(nodes) do
			local p = parse(k)
			if wanted[name] and p.x >= minp.x and p.x <= maxp.x and p.y >= minp.y and p.y <= maxp.y
				and p.z >= minp.z and p.z <= maxp.z then
				table.insert(found, p)
			end
		end
		table.sort(found, function(a, b) return key(a) < key(b) end)
		return found
	end,
}

minetest.log = function(_, message) table.insert(logs, message) end
local possessions = dofile("possessions.lua")
-- The stage of the day and the day, for eating (a test's own, not common.lua's).
local stage, day = "work", 1
possessions.stage_of = function() return stage end
minetest.get_day_count = function() return day end
local stock = dofile("farm_stock.lua")

local function chest(pos, name)
	nodes[key(pos)] = name or "mcl_chests:chest_small"
	sizes[key(pos)] = 27
end
local function bed(pos, owner)
	nodes[key(pos)] = "mcl_beds:bed_red_bottom"
	metas[key(pos)] = {villager = owner}
end

-- Belongings: kept apart from the work pouch.
local v = {_id = "ann", _profession = "farmer"}
possessions.add(v, "mcl_core:emerald", 2)
possessions.add(v, "mcl_core:emerald")
assert(possessions.emeralds(v) == 3 and possessions.total(v) == 3)
assert(possessions.take(v, "mcl_core:emerald", 5) == 3 and v._villages_belongings == nil)
assert(possessions.take(v, "mcl_core:emerald", 1) == 0)
assert(v._villages_farm_pouch == nil, "the work pouch is not touched")

-- Endowment: 3 to 6 vanilla emeralds (192 to 384 at the economy's scale, ticket 11h)
-- once, and a kit for the first profession that has one.
assert(possessions.endow(v))
local emeralds = possessions.emeralds(v)
assert(emeralds >= 192 and emeralds <= 384 and emeralds % 64 == 0, emeralds)
assert(possessions.count(v, "mcl_farming:bread") == 3 and v._villages_kit == "farmer")
assert(not possessions.endow(v), "only once")
v._profession = "librarian"
assert(not possessions.endow(v), "no second kit after a change of job")
assert(possessions.count(v, "mcl_core:paper") == 0)
-- The same villager always gets the same number.
local twin = {_id = "ann", _profession = "nitwit"}
possessions.endow(twin)
assert(possessions.emeralds(twin) == emeralds and possessions.total(twin) == emeralds, "nitwits get no kit")
-- A child gets nothing yet; grown up, it does.
local kid = {_id = "kid", child = true, _profession = "unemployed"}
assert(not possessions.endow(kid) and kid._villages_belongings == nil)
kid.child = nil
assert(possessions.endow(kid) and possessions.emeralds(kid) >= 192 and not kid._villages_kit)
kid._profession = "mason"
assert(possessions.endow(kid) and possessions.count(kid, "mcl_core:stone") == 8, "kit with its first job")
-- Endowed at vanilla's prices, before the scale: its emeralds are multiplied once.
local old = {_id = "old", _profession = "nitwit", _villages_endowed = true, _villages_belongings = {["mcl_core:emerald"] = 5}}
assert(possessions.endow(old) and possessions.emeralds(old) == 320 and old._villages_emerald_scale == 64)
assert(not possessions.endow(old) and possessions.emeralds(old) == 320, "only once")

-- Death drops what it owns, in stacks.
local rich = {_id = "rich"}
possessions.add(rich, "mcl_core:stone", 70)
possessions.drop_all(rich, {x = 0, y = 0, z = 0})
table.sort(dropped)
assert(#dropped == 2 and dropped[1] == "mcl_core:stone 6" and dropped[2] == "mcl_core:stone 64")
assert(rich._villages_belongings == nil)

-- The stash: the nearest chest to its bed.
local ann_bed = {x = 0, y = 0, z = 0}
bed(ann_bed, "ann")
v._bed = ann_bed
local near, far = {x = 2, y = 0, z = 0}, {x = 5, y = 0, z = 0}
chest(near)
chest(far)
assert(vector.equals(possessions.claim_stash(v), near))
assert(metas[key(near)].villages_owner == "ann" and metas[key(near)].villages_owner_bed == "(0,0,0)")
assert(vector.equals(possessions.claim_stash(v), near), "kept")
assert(possessions.stash_status(v) == "(2,0,0)")

-- A bed is no work block: its chests are no job's.
assert(#stock.find_chests(ann_bed) == 0)

-- Another villager with a bed beside hers takes the next free chest, never hers.
local bob_bed = {x = 0, y = 0, z = 1}
bed(bob_bed, "bob")
local bob = {_id = "bob", _bed = bob_bed}
assert(vector.equals(possessions.claim_stash(bob), far))

-- Job stashes are never personal: a chest as near a jukebox, a composter or a bench as its
-- bed is that job's (chest_roles.lua); one nearer the bed is the bed's.
local cy = {_id = "cy", _bed = {x = 100, y = 0, z = 0}}
bed(cy._bed, "cy")
local pantry = {x = 101, y = 0, z = 0}
chest(pantry)
nodes[key({x = 102, y = 0, z = 0})] = "mcl_jukebox:jukebox"
assert(possessions.claim_stash(cy) == nil, "pantry")
nodes[key({x = 102, y = 0, z = 0})] = nil
nodes[key({x = 104, y = 0, z = 0})] = "mcl_composters:composter_2"
assert(possessions.claim_stash(cy), "a composter further than the bed does not make it a farm's")
metas[key(pantry)], cy._villages_stash = nil, nil
nodes[key({x = 104, y = 0, z = 0})] = nil
nodes[key({x = 102, y = 0, z = 0})] = "mcl_composters:composter_2"
assert(possessions.claim_stash(cy) == nil, "farm chest")
nodes[key({x = 102, y = 0, z = 0})] = "living_villages:builder_block"
assert(possessions.claim_stash(cy) == nil, "builder's chest")
nodes[key({x = 102, y = 0, z = 0})] = nil
protected[key(pantry)] = true
assert(possessions.claim_stash(cy) == nil, "protected")
protected[key(pantry)] = nil
sizes[key(pantry)] = 0
assert(possessions.claim_stash(cy) == nil, "no inventory yet")
sizes[key(pantry)] = 27
assert(vector.equals(possessions.claim_stash(cy), pantry))

-- A double chest is claimed whole.
local dee = {_id = "dee", _bed = {x = 200, y = 0, z = 0}}
bed(dee._bed, "dee")
chest({x = 202, y = 0, z = 0}, "mcl_chests:chest_left")
chest({x = 202, y = 0, z = 1}, "mcl_chests:chest_right")
possessions.claim_stash(dee)
assert(metas["202,0,0"].villages_owner == "dee" and metas["202,0,1"].villages_owner == "dee")

-- Succession: the bed passes to someone else, and the chest with it.
metas[key(ann_bed)].villager = "eve"
local eve = {_id = "eve", _bed = ann_bed}
assert(vector.equals(possessions.claim_stash(eve), near), "ann no longer holds the bed")
assert(metas[key(near)].villages_owner == "eve" and logs[#logs]:find("inherits"))
-- Ann's claim is gone; she has no stash until she finds one.
assert(possessions.stash_status(v) == "(2,0,0) (claim lost)")
-- But a holder still in its bed keeps its chest.
local fay = {_id = "fay", _bed = {x = 0, y = 0, z = -1}}
bed(fay._bed, "fay")
local got = possessions.claim_stash(fay)
assert(not got or not vector.equals(got, near), "eve still holds the bed")

-- Moving to another bed gives up the old chest and claims by the new one.
local new_bed = {x = 300, y = 0, z = 0}
bed(new_bed, "bob")
chest({x = 301, y = 0, z = 0})
bob._bed = new_bed
assert(vector.equals(possessions.claim_stash(bob), {x = 301, y = 0, z = 0}))
assert(metas[key(far)].villages_owner == "", "old stash released")

-- No bed, no stash; a child has none.
assert(possessions.claim_stash({_id = "gus"}) == nil)
assert(possessions.claim_stash({_id = "hal", child = true, _bed = ann_bed}) == nil)

-- step does both, once a minute.
local ivy = {_id = "ivy", _profession = "farmer", _bed = {x = 400, y = 0, z = 0}}
bed(ivy._bed, "ivy")
chest({x = 401, y = 0, z = 0})
possessions.step(ivy, now)
assert(ivy._villages_endowed and ivy._villages_stash)
ivy._villages_stash = nil
possessions.step(ivy, now + 1)
assert(ivy._villages_stash == nil, "waits a minute")
now = now + possessions.CLAIM_SECONDS
possessions.step(ivy, now)
assert(ivy._villages_stash)
-- A farmer's chest counts as its spare in the daily look at its asks (ticket 39a): 400
-- potatoes the keeper took none of mark its ask down.
do
	local asks = dofile("asks.lua")
	ivy._villages_chest_spare = {["mcl_farming:potato_item"] = 400}
	ivy._villages_asks_day = day
	day = day + 1
	now = now + possessions.CLAIM_SECONDS
	possessions.step(ivy, now)
	assert(ivy._villages_asks_day == day and asks.factor(ivy, "mcl_farming:potato_item") < 1)
	day = day - 1
end

-- install drops belongings on death; off with the economy.
local def = {do_custom = function() return "vanilla" end, on_die = function() return "died" end}
possessions.install(def)
local jo = {_id = "jo", object = {get_pos = function() return {x = 0, y = 0, z = 0} end}}
possessions.add(jo, "mcl_core:emerald", 4)
dropped = {}
assert(def.on_die(jo, nil) == "died" and dropped[1] == "mcl_core:emerald 4")
assert(def.do_custom(jo, 0.1) == "vanilla" and jo._villages_endowed)
settings.living_villages_economy = false
local plain = {do_custom = function() end}
local before = plain.do_custom
possessions.install(plain)
assert(plain.do_custom == before)

-- Eating, once a day: dinner at home (when it had none at the tavern), its own prepared
-- food, at or below 8 points, until above; between dinners only when starving, but then
-- anything, until full (12). Not a child.
settings.living_villages_economy = nil
local kim = {_id = "kim", _villages_food = 8, _villages_belongings = {["mcl_farming:bread"] = 2, ["mcl_farming:carrot_item"] = 3}}
assert(#possessions.eat(kim) == 0, "not at work")
stage = "home"
kim._villages_food = 9
assert(#possessions.eat(kim) == 0, "not hungry enough")
kim._villages_food = 8
kim._villages_dined_day = day
assert(#possessions.eat(kim) == 0, "it dined at the tavern")
kim._villages_dined_day = nil
local eaten = possessions.eat(kim)
assert(#eaten == 1 and eaten[1] == "mcl_farming:bread" and kim._villages_food == 12)
assert(kim._villages_dined_day == day, "its dinner for the day")
assert(kim._villages_tally.used["mcl_farming:bread"] == 1, "a meal is in its tally")
assert(possessions.food_carried(kim) == 4 + 3)
-- Raw food is no dinner.
day = 2
kim._villages_food = 5
kim._villages_belongings["mcl_farming:bread"] = 0
assert(#possessions.eat(kim) == 0 and possessions.count(kim, "mcl_farming:carrot_item") == 3)
-- Starving, at any time: anything, raw too, all it has until full (2026-11-16: eating
-- only until hungry no more left it a dinner short for good).
stage = "work"
kim._villages_food = 0
kim._villages_belongings["mcl_farming:bread"] = 1
possessions.eat(kim)
assert(kim._villages_food == 7 and possessions.count(kim, "mcl_farming:bread") == 0
	and possessions.count(kim, "mcl_farming:carrot_item") == 0, tostring(kim._villages_food))
-- No further than full.
kim._villages_food = 0
possessions.add(kim, "mcl_farming:bread", 5)
possessions.eat(kim)
assert(kim._villages_food == 12 and possessions.count(kim, "mcl_farming:bread") == 2, tostring(kim._villages_food))
possessions.take(kim, "mcl_farming:bread", 2)
kim._villages_food = 1
assert(#possessions.eat(kim) == 0, "hungry is not starving")
-- Raw fish is a last resort too (2026-11-13): no dinner, but eaten when starving.
possessions.add(kim, "mcl_fishing:fish_raw", 6)
stage = "home"
kim._villages_food, kim._villages_dined_day = 5, nil
assert(#possessions.eat(kim) == 0 and possessions.count(kim, "mcl_fishing:fish_raw") == 6, "no dinner of raw fish")
stage = "work"
kim._villages_food = 0
possessions.eat(kim)
assert(kim._villages_food == 6 and possessions.count(kim, "mcl_fishing:fish_raw") == 0, "starving, it eats its catch")
-- Variety (ticket 34): of foods as filling, the one it ate less of lately; the meal is noted.
do
	local BREAD, BAKED = "mcl_farming:bread", "mcl_farming:potato_item_baked"
	local saved_stage = stage
	stage = "home"
	local liv = {_id = "liv", _villages_food = 8, _villages_belongings = {[BREAD] = 2, [BAKED] = 2},
		_villages_meals = {[day] = {[BREAD] = 3}}}
	local ate = possessions.eat(liv)
	assert(#ate == 1 and ate[1] == BAKED, tostring(ate[1]))
	assert(liv._villages_meals[day][BAKED] == 1, "noted for variety")
	-- More points still win over a little tiredness: a pie (6) over a fresh loaf (4).
	local pia = {_id = "pia", _villages_food = 8, _villages_belongings = {[BREAD] = 1, ["mcl_farming:pumpkin_pie"] = 1},
		_villages_meals = {[day] = {["mcl_farming:pumpkin_pie"] = 1}}}
	assert(possessions.eat(pia)[1] == "mcl_farming:pumpkin_pie")
	-- Its values follow: bread is worth less to it than to one that ate none.
	local fresh = {_id = "fre", _villages_food = 8, _villages_belongings = {}}
	local tired = {_id = "tir", _villages_food = 8, _villages_belongings = {}, _villages_meals = {[day] = {[BREAD] = 3}}}
	assert(possessions.assess(tired).value(BREAD) < possessions.assess(fresh).value(BREAD))
	assert(possessions.assess(tired).value(BAKED) == possessions.assess(fresh).value(BAKED))
	-- Starving, it is tired of nothing.
	tired._villages_food = 0
	assert(possessions.variety_of(tired)(BREAD) == 1)
	-- A keeper by its guests' dishes, a potato as the baked potato it makes.
	local keeper = {_id = "kee", _villages_keeper = true, _villages_food = 8, _villages_belongings = {},
		_villages_meals = {[day] = {[BREAD] = 9}},
		_villages_served_dishes = {[day] = {[BAKED] = 10}}}
	local f = possessions.variety_of(keeper)
	assert(f(BREAD) == 1 and f("mcl_farming:potato_item") < 1 and f(BAKED) == f("mcl_farming:potato_item"))
	stage = saved_stage
end
-- A keeper's few of each dish (ticket 35): a need, and one it carries is never spare, even
-- with the pantry stocked (a want of 0). Every dish it buys, its fixed inputs too, is worth
-- no more than a plate can earn: the plate cost times the top margin (ticket 39d).
do
	local CHICKEN, SALMON = "mcl_mobitems:cooked_chicken", "mcl_fishing:salmon_cooked"
	local dinner = dofile("dinner.lua")
	local k = {_id = "kd", _villages_keeper = true, _villages_food = 8, _villages_plate_cost = 1.5,
		_villages_belongings = {[SALMON] = 4}, _villages_dish_wants = {[CHICKEN] = 3, [SALMON] = 0}}
	local cap = 1.5 * dinner.MARGIN_MAX
	local v = possessions.assess(k)
	assert(v.needs[CHICKEN] == 3 and v.value(CHICKEN) <= cap + 1e-9, tostring(v.value(CHICKEN)))
	assert(not v.needs[SALMON] and not (v.surplus or {})[SALMON], "carried to the pantry, not sold")
	-- Its fixed inputs alike: a loaf it buys at no more than 3, whatever its loaf price.
	k._villages_prices = {["group:food"] = 4}
	v = possessions.assess(k)
	assert(v.value("mcl_farming:bread") <= cap + 1e-9 and v.value("mcl_fishing:fish_cooked") <= cap + 1e-9)
	-- Ticket 46b: a dish it heard asked over its cap it bids the ask for, and while short
	-- of it, values it at that whatever its hunger and money.
	k._villages_prices = nil
	k._villages_dish_bids = {[CHICKEN] = 4.5}
	v = possessions.assess(k)
	assert(math.abs(v.value(CHICKEN) - 4.5) < 1e-9, tostring(v.value(CHICKEN)))
	assert(v.value("mcl_fishing:fish_cooked") <= cap + 1e-9, "other dishes keep the cap")
	-- Never over what its guests will pay for a dinner (dinner.guest_cap).
	k._villages_dinner = {ceiling = 2}
	v = possessions.assess(k)
	assert(v.value(CHICKEN) <= 2 + 1e-9 and v.value("mcl_fishing:fish_cooked") <= 2 + 1e-9, tostring(v.value(CHICKEN)))
	k._villages_dinner = nil
	k._villages_dish_bids = nil
	v = possessions.assess(k)
	assert(math.abs(v.value(CHICKEN) - cap) < 1e-9, "a wanted dish at its cap: " .. v.value(CHICKEN))
	-- Without the wants, a keeper has no such need.
	k._villages_dish_wants = nil
	assert(not possessions.assess(k).needs[CHICKEN])
end
-- A librarian's books for its premium trades (ticket 37): kept from journeyman up, so
-- they are a need below 4 and never spare up to that.
do
	local BOOK = "mcl_books:book"
	local lib = {_id = "lib", _profession = "librarian", _max_trade_tier = 3, _villages_food = 8,
		_villages_belongings = {[BOOK] = 1}}
	local v = possessions.assess(lib)
	assert((v.needs[BOOK] or 0) >= 3, tostring(v.needs[BOOK]))
	lib._villages_belongings[BOOK] = 4
	assert(not (possessions.assess(lib).surplus or {})[BOOK], "its four books are not for sale")
	-- Four more than an apprentice wants (it wants books for its bookshelves too).
	local journeyman = possessions.assess(lib).targets[BOOK]
	lib._max_trade_tier = 2
	assert(possessions.assess(lib).targets[BOOK] == journeyman - 4)
end
kim._villages_food = 1
stage = "home"
-- Its stash, only within reach.
local kim_bed, kim_chest = {x = 500, y = 0, z = 0}, {x = 502, y = 0, z = 0}
bed(kim_bed, "kim")
chest(kim_chest)
kim._bed = kim_bed
assert(possessions.claim_stash(kim))
local larder = {["mcl_farming:bread"] = 3}
local larder_room -- items the chest still takes; nil for no limit
local stash_meta = minetest.get_meta
minetest.get_meta = function(pos)
	local meta = stash_meta(pos)
	if key(pos) == key(kim_chest) then
		meta.get_inventory = function()
			return {
				get_size = function() return 27 end,
				get_list = function()
					local list = {}
					for name, n in pairs(larder) do
						if n > 0 then
							list[#list + 1] = {get_name = function() return name end, get_count = function() return n end,
								is_empty = function() return false end}
						end
					end
					return list
				end,
				add_item = function(_, _, item)
					local name, given = item:match("^(%S+)%s*(%d*)")
					given = tonumber(given) or 1
					local n = larder_room and math.min(larder_room, given) or given
					if larder_room then larder_room = larder_room - n end
					larder[name] = (larder[name] or 0) + n
					return {get_count = function() return given - n end}
				end,
				remove_item = function(_, _, item)
					local name, wanted = item:match("^(%S+)%s*(%d*)")
					local n = math.min(larder[name] or 0, tonumber(wanted) or 1)
					larder[name] = (larder[name] or 0) - n
					return {get_count = function() return n end}
				end,
			}
		end
	end
	return meta
end
local kim_at = {x = 520, y = 0, z = 0}
kim.object = {get_pos = function() return kim_at end}
kim._villages_food = 4
assert(#possessions.eat(kim) == 0 and larder["mcl_farming:bread"] == 3, "too far from its stash")
kim_at = {x = 501, y = 0, z = 0}
possessions.eat(kim)
assert(kim._villages_food == 12 and larder["mcl_farming:bread"] == 1)
-- Emeralds a porter left in its stash go into its belongings once it is there
-- (ColonyFood, 2026-11-14: 495 sat in a farmer's chest).
larder["mcl_core:emerald"] = 30
local kim_had = possessions.emeralds(kim)
kim_at = {x = 520, y = 0, z = 0}
assert(possessions.collect_stash_emeralds(kim) == 0, "too far")
kim_at = {x = 501, y = 0, z = 0}
local earned_before = possessions.earned(kim)
assert(possessions.collect_stash_emeralds(kim) == 30 and larder["mcl_core:emerald"] == 0)
assert(possessions.earned(kim) == earned_before + 30, "pay collected from its stash is earned")
assert(possessions.emeralds(kim) == kim_had + 30)
assert(possessions.collect_stash_emeralds(kim) == 0, "nothing left")
-- take_held: belongings first, then the stash from anywhere (production.lua).
kim_at = {x = 600, y = 0, z = 0}
larder["mcl_core:cobble"] = 5
possessions.add(kim, "mcl_core:cobble", 2)
assert(possessions.take_held(kim, "mcl_core:cobble", 4) == 4)
assert(possessions.count(kim, "mcl_core:cobble") == 0 and larder["mcl_core:cobble"] == 3)
assert(possessions.take_held(kim, "mcl_core:cobble", 9) == 3, "all there is")
-- take_own (comforts.lua's take): never what it carries for another. In ColonyFood
-- (2026-11-20) a porter enjoyed the barrel it had made for its client.
local BARREL = "mcl_barrels:barrel_closed"
possessions.add(kim, BARREL, 2)
kim._villages_trade_trip = {item = BARREL, bought = 1, client = {id = "cli"}}
assert(possessions.owed(kim)[BARREL] == 1)
assert(possessions.take_own(kim, BARREL, 2) == 1 and possessions.count(kim, BARREL) == 1, "the client's stays")
assert(possessions.take_own(kim, BARREL, 1) == 0, "none of its own left")
kim._villages_trade_trip = nil
kim._villages_commission = {index = 1, item = BARREL, count = 1, client = "cli", price = 60, day = 0}
assert(possessions.take_own(kim, BARREL, 1) == 0, "a commission's output is the client's")
kim._villages_commission = nil
assert(possessions.take_own(kim, BARREL, 1) == 1 and possessions.count(kim, BARREL) == 0)
-- Spare goods go into its stash once it is there, so a buyer who finds it out can buy
-- (the alchemist's nuggets, ColonyFood 2026-11-19): of each surplus it keeps half, at
-- most 8, on itself; food and emeralds stay carried.
local NUG = "mcl_core:iron_nugget"
local function spare_view(surplus) return {surplus = surplus} end
possessions.add(kim, NUG, 40)
possessions.add(kim, "mcl_lanterns:lantern_floor", 1)
kim_at = {x = 520, y = 0, z = 0}
assert(possessions.stash_spare(kim, nil, spare_view({[NUG] = 40})) == 0, "too far")
kim_at = {x = 501, y = 0, z = 0}
local bread_before, emeralds_before = larder["mcl_farming:bread"] or 0, possessions.emeralds(kim)
possessions.add(kim, "mcl_farming:bread", 5)
local put = possessions.stash_spare(kim, nil, spare_view({[NUG] = 40, ["mcl_lanterns:lantern_floor"] = 1,
	["mcl_farming:bread"] = 5, ["mcl_core:emerald"] = 10}))
assert(put == 32 and larder[NUG] == 32 and possessions.count(kim, NUG) == 8, "keeps 8 nuggets: " .. put)
assert(possessions.count(kim, "mcl_lanterns:lantern_floor") == 1 and not larder["mcl_lanterns:lantern_floor"],
	"a single spare lantern stays with it")
assert((larder["mcl_farming:bread"] or 0) == bread_before and possessions.emeralds(kim) == emeralds_before,
	"food and emeralds stay carried")
assert(possessions.held(kim)[NUG] == 40, "what it holds is the same")
-- Only spare goods: a surplus counted with the stash moves only what is beyond the keep.
assert(possessions.stash_spare(kim, nil, spare_view({[NUG] = 40})) == 0, "nothing more to put in")
-- A full chest: what does not fit stays carried.
possessions.add(kim, NUG, 20)
larder_room = 5
assert(possessions.stash_spare(kim, nil, spare_view({[NUG] = 28})) == 5 and possessions.count(kim, NUG) == 23)
larder_room = nil
-- It leaves 3 slots free for what a porter or a commission brings: with 25 of 27 slots
-- used, a new good takes none, and one it already stashes only tops up its stack.
for i = 1, 24 do larder["test:filler" .. i] = 1 end
possessions.add(kim, "mcl_core:flint", 20)
assert(possessions.stash_spare(kim, nil, spare_view({["mcl_core:flint"] = 20})) == 0, "no slot for a new good")
local nug_room = 64 - larder[NUG]
assert(possessions.stash_spare(kim, nil, spare_view({[NUG] = 23 + nug_room})) == math.min(nug_room, 15),
	"tops up its stack only")
for i = 1, 24 do larder["test:filler" .. i] = nil end
possessions.take(kim, "mcl_core:flint", 20)
-- A peddler's stock is its trade: it keeps it on itself.
kim._villages_labour = {day = minetest.get_day_count(), activity = "peddler"}
assert(possessions.stash_spare(kim, nil, spare_view({[NUG] = 28})) == 0, "a peddler carries its stock")
kim._villages_labour = nil
-- Food it makes goes in like any good (ticket 46a): a butcher's spare cooked beef, half
-- kept on it, while bread it does not make stays carried.
do
	local BEEF = "mcl_mobitems:cooked_beef"
	kim._profession = "butcher"
	possessions.add(kim, BEEF, 10)
	local loaves = larder["mcl_farming:bread"] or 0
	assert(possessions.stash_spare(kim, nil, spare_view({[BEEF] = 10, ["mcl_farming:bread"] = 5})) == 5)
	assert(larder[BEEF] == 5 and possessions.count(kim, BEEF) == 5, "keeps half for sales in person")
	assert((larder["mcl_farming:bread"] or 0) == loaves, "a butcher's bread stays carried")
	larder[BEEF] = nil
	possessions.take(kim, BEEF, 5)
	-- Ticket 47b: with only the slots kept for deliveries free, its food takes one; a good
	-- it does not make takes none.
	local function entries() local n = 0 for _, c in pairs(larder) do if c > 0 then n = n + 1 end end return n end
	local fillers = 0
	while entries() < 24 do fillers = fillers + 1; larder["test:full" .. fillers] = 1 end
	possessions.add(kim, BEEF, 10)
	possessions.add(kim, "mcl_core:flint", 20)
	assert(possessions.stash_spare(kim, nil, spare_view({[BEEF] = 10, ["mcl_core:flint"] = 20})) == 5)
	assert(larder[BEEF] == 5 and not larder["mcl_core:flint"], "the dish gets a delivery slot, the flint none")
	larder[BEEF] = nil
	possessions.take(kim, BEEF, 5)
	possessions.take(kim, "mcl_core:flint", 20)
	for i = 1, fillers do larder["test:full" .. i] = nil end
	-- Ticket 47a: its stash sheds eggs past what it keeps, its own carried ones counted.
	local EGG = "mcl_throwing:egg"
	assert(possessions.SHED[EGG] == dofile("coop.lua").EGG_KEEP)
	larder[EGG] = 40
	possessions.add(kim, EGG, 4)
	possessions.stash_spare(kim, nil, spare_view({}))
	assert(larder[EGG] == 12 and possessions.count(kim, EGG) == 4, tostring(larder[EGG]))
	possessions.stash_spare(kim, nil, spare_view({}))
	assert(larder[EGG] == 12, "nothing more to shed")
	possessions.take(kim, EGG, 4)
	larder[EGG] = nil
	kim._profession = nil
end
assert(possessions.same_house({x = 0, y = 0, z = 0}, {x = 5, y = 4, z = -5}))
assert(not possessions.same_house({x = 0, y = 0, z = 0}, {x = 6, y = 0, z = 0}) and not possessions.same_house(nil, kim_bed))
minetest.get_meta = stash_meta
assert(#possessions.eat({_id = "tot", child = true, _villages_belongings = {["mcl_farming:bread"] = 1}}) == 0)

-- An adult never fed starts at 8 points; one fed down to 0 stays there; a child takes none.
local newcomer = {_id = "newcomer"}
possessions.step(newcomer, 10000)
assert(newcomer._villages_food == 8, tostring(newcomer._villages_food))
local spent = {_id = "spent", _villages_food = 0}
possessions.step(spent, 10000)
assert(spent._villages_food == 0)
local tot = {_id = "tot2", child = true}
possessions.step(tot, 10000)
assert(tot._villages_food == nil)

-- A Builder is a mason to vanilla, but has no mason's wants; a real mason has.
do
	local mason = {_id = "mo", _profession = "mason", _villages_food = 20}
	local builder = {_id = "bo", _profession = "mason", _villages_builder = true, _villages_food = 20}
	assert(possessions.assess(mason).needs["mcl_core:stone"], "the mason wants stone")
	assert(not possessions.assess(builder).needs["mcl_core:stone"], "the Builder does not")
end

-- Ticket 39e: a good nothing here makes is wanted while some is about: heard offered within
-- a week (`_villages_heard_offered`, market_news.lua), or carried by a player at its window.
do
	local mutton = "mcl_mobitems:mutton"
	local butcher = {_id = "bm", _profession = "butcher", _max_trade_tier = 5, _villages_food = 20}
	assert(not possessions.assess(butcher).needs[mutton], "nothing makes mutton")
	assert(possessions.assess(butcher, {[mutton] = 3}).needs[mutton], "a player carries some")
	assert(not possessions.assess(butcher, {[mutton] = 0}).needs[mutton])
	butcher._villages_heard_offered = {[mutton] = day - 2}
	assert(possessions.assess(butcher).needs[mutton], "heard offered two days ago")
	butcher._villages_heard_offered = {[mutton] = day - 7}
	assert(not possessions.assess(butcher).needs[mutton], "a week ago: forgotten")
	assert(butcher._villages_heard_offered == nil)
end

-- An alchemist is a cleric to vanilla, but wants none of the cleric's goods and no food,
-- and counts as fed for a birth (ticket 20).
do
	local cleric = {_id = "cq", _profession = "cleric", _villages_food = 20}
	local alch = {_id = "aq", _profession = "cleric", _villages_alchemist = true, _villages_food = 0}
	assert(possessions.trade_key(alch) == "alchemist" and possessions.trade_key(cleric) == "cleric")
	assert(next(possessions.assess(cleric).needs) ~= nil, "the cleric wants its trade's goods")
	local needs = possessions.assess(alch).needs
	assert(needs["mcl_core:cobble"] and needs["mcl_core:stone"] and needs["mcl_core:tree"], "stone and logs (20c)")
	assert(not needs["mcl_mobitems:rotten_flesh"] and not needs["mcl_farming:bread"], "no cleric's goods, no food")
	assert(possessions.can_parent(alch))
end

-- A parent owns two days of food; a birth takes none of it.
do
	local pat = {_id = "pat", _villages_belongings = {["mcl_farming:bread"] = 1, ["mcl_core:apple"] = 1}}
	assert(possessions.food_owned(pat) == 7 and not possessions.can_parent(pat))
	possessions.add(pat, "mcl_farming:carrot_item", 1)
	assert(possessions.can_parent(pat))
	settings.living_villages_births_need_food = false
	assert(possessions.can_parent({_id = "none"}), "the setting off")
	settings.living_villages_births_need_food = nil
end

-- A starving villager walks slower and stops work early, until it eats.
do
	local sal = {_id = "sal", _villages_food = 0, walk_velocity = 2, run_velocity = 4}
	assert(possessions.apply_hunger(sal) and sal._villages_starving)
	assert(sal.walk_velocity == 2 * possessions.STARVING_SPEED and sal.run_velocity == 4 * possessions.STARVING_SPEED)
	possessions.apply_hunger(sal)
	assert(sal.walk_velocity == 2 * possessions.STARVING_SPEED, "slowed once")
	sal._villages_food = 3
	assert(not possessions.apply_hunger(sal) and not sal._villages_starving)
	assert(sal.walk_velocity == 2 and sal.run_velocity == 4 and not sal._villages_slowed)
end

-- A villager whose pot wants a flower (ticket 23b) needs any flower, a lily of the valley
-- too, told as the flower category.
do
	local comforts = dofile("comforts.lua")
	local pot = "mcl_flowerpots:flower_pot"
	local id
	for i = 1, 5000 do
		if comforts.tastes("pots" .. i)[1].item == pot then id = "pots" .. i break end
	end
	local rich = {_id = id, _profession = "nitwit", _villages_food = 20,
		_villages_belongings = {["mcl_core:emerald"] = comforts.SAVINGS + comforts.STEP}}
	rich._villages_comforts = {{item = pot, ["until"] = minetest.get_gametime() + 8 * dofile("wants.lua").DAY_SECONDS}}
	local view = possessions.assess(rich)
	assert(view.needs["mcl_flowers:lily_of_the_valley"] == 1 and view.group["mcl_flowers:lily_of_the_valley"] == "flower")
	assert(view.needs["mcl_flowers:poppy"] == 1 and not view.needs[pot], "the pot's slot is full")
end

-- Emeralds thrown to it (ticket 36): an adult takes them, a child doesn't, the emerald
-- block stays lying, and food is left to vanilla.
do
	local function stack(name, count)
		local st = {name = name, count = count}
		function st:get_name() return self.name end
		function st:get_count() return self.count end
		function st:take_item(n) self.count = self.count - n end
		return st
	end
	local ida = {_id = "ida", _villages_belongings = {}}
	local left = possessions.pick_up(ida, stack("mcl_core:emerald", 12))
	assert(left:get_count() == 0 and possessions.emeralds(ida) == 12, "taken into its belongings")
	assert(not ida._villages_gossip, "no gossip")
	local kid = {_id = "kid", child = true, _villages_belongings = {}}
	assert(possessions.pick_up(kid, stack("mcl_core:emerald", 3)):get_count() == 3 and possessions.emeralds(kid) == 0)
	assert(possessions.pick_up(ida, stack("mcl_core:emeraldblock", 1)):get_count() == 1, "the block stays")
	assert(possessions.pick_up(ida, stack("mcl_farming:bread", 1)) == nil, "food is vanilla's")
end

-- Earnings and budgets (LongTown, 2026-11-28): only positive amounts count; anyone but a
-- Builder may spend all its emeralds, a Builder all but its reserve unless on food.
do
	local e = {_villages_belongings = {["mcl_core:emerald"] = 500}}
	possessions.earn(e, 10); possessions.earn(e, 0); possessions.earn(e, -5)
	assert(possessions.earned(e) == 10)
	assert(possessions.budget(e, "mcl_core:cobble") == 500 and possessions.budget(e) == 500)
	e._villages_builder = true
	assert(possessions.budget(e, "mcl_core:cobble") < 500 and possessions.budget(e, "mcl_farming:bread") == 500)
	e._villages_belongings["mcl_core:emerald"] = 1
	assert(possessions.budget(e, "mcl_core:cobble") == 0, "never below nothing")
end

print("possessions.lua: ok")

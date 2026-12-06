-- The cartographer's explorer maps (ticket 38), with lv_maps installed (an optional mod:
-- github.com/RoJac88/luanti_maps). lv_maps charts structures and draws their maps; this
-- decides who charts and where. A cartographer charts each kind from the level of its map
-- offer (premium.lua's MAPS: ocean temples at tier 3, woodland cabins at 4, trial chambers at 5),
-- around its village's centre, and the trade window sells the maps of the village of the
-- cartographer it is trading with.
local core = minetest
local M = {}

-- A cartographer's village: the village_index record within this of it.
M.VILLAGE_RADIUS = 160
-- Seconds between looks for cartographers.
M.ENLIST_SECONDS = 30

-- The kinds a cartographer of `tier` charts: the chart of each map offer (`goods`, premium
-- goods) at or below its tier.
function M.kinds_for(goods, tier)
	local list = {}
	for _, good in ipairs(goods or {}) do
		if good.chart and tier >= good.level then list[#list + 1] = good.chart end
	end
	return list
end

-- deps: maps (lv_maps), village_index (read_village, update_village), goods (the
-- cartographer's premium goods), engine (core). Returns the trade window's view,
-- `available(pos, kind, name)` and `take(pos, kind, name)` by the cartographer's position,
-- or nil without lv_maps.
function M.install(deps)
	local maps, villages, goods = deps.maps, deps.village_index, deps.goods
	local engine = deps.engine or core
	if not maps or not goods then return nil end

	local function enlist()
		for _, entity in pairs(engine.luaentities or {}) do
			if entity.name == "mobs_mc:villager" and entity._profession == "cartographer" and not entity.child
				and entity.object then
				local pos = entity.object:get_pos()
				if pos then
					for _, kind in ipairs(M.kinds_for(goods, entity._max_trade_tier or 1)) do
						if maps.enabled(kind) then
							local village = villages.read_village(pos, M.VILLAGE_RADIUS)
								or villages.update_village(vector.round(pos), M.VILLAGE_RADIUS, function() end)
							maps.chart(kind, village.center)
						end
					end
				end
			end
		end
	end
	local wait = 0
	engine.register_globalstep(function(dtime)
		wait = wait - dtime
		if wait > 0 then return end
		wait = M.ENLIST_SECONDS
		enlist()
	end)

	local function center(pos)
		local village = villages.read_village(pos, M.VILLAGE_RADIUS)
		return village and village.center
	end
	return {
		available = function(pos, kind, name)
			local c = center(pos)
			if not c then return 0, "has no village to chart from" end
			return maps.available(c, kind, name)
		end,
		take = function(pos, kind, name)
			local c = center(pos)
			if not c then return nil end
			return maps.take(c, kind, name)
		end,
	}
end

return M

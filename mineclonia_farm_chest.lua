-- A chest beside a Mineclonia farmer's composter.
--
-- Our farmer (farmer.lua) harvests into its pouch and empties it at the chest nearest its
-- composter (farm_stock.find_chests, within chest_roles' reach): its own bread and wheat go
-- into its belongings there, to eat and to sell, and the rest into the chest, which the keeper
-- buys from (keeper_supply.lua). On VoxeLibre our farm buildings come with that chest.
-- Mineclonia's farms have none: on the thinkpad world (2026-12-01) no composter had a chest
-- within 8, and its three farmers starved carrying 9 to 12 loaves and up to 121 potatoes.
--
-- So on Mineclonia a farmer whose composter has no chest places one on free ground beside it:
-- an air cell over a solid block that is not farmland, a crop, a street, a fence or a
-- container, and not beside another chest, which it would join. Mineclonia's farms are
-- raised, edged with stairs, with the composter on the edge: when no full block is free the
-- chest stands on the edge too.
local core = minetest
local M = {}

M.CHEST = "mcl_chests:chest_small"
local PATH = "mcl_core:grass_path"
-- The chests a chest placed beside would join into a double one (Mineclonia gives them no
-- group of their own; the composter is a container too, so not group:container).
local CHESTS = {}
for _, base in ipairs({"chest", "trapped_chest", "trapped_chest_on"}) do
	for _, part in ipairs({"_small", "_left", "_right"}) do CHESTS[#CHESTS + 1] = "mcl_chests:" .. base .. part end
end

-- Cells round the composter, nearest first, its own level before a step up or down.
local OFFSETS = {}
for ring = 1, 2 do
	for _, dy in ipairs({0, 1, -1}) do
		for dx = -ring, ring do
			for dz = -ring, ring do
				if math.max(math.abs(dx), math.abs(dz)) == ring then
					OFFSETS[#OFFSETS + 1] = {x = dx, y = dy, z = dz, d = dx * dx + dz * dz}
				end
			end
		end
	end
end
-- Within a ring and a level, the sides before the corners.
table.sort(OFFSETS, function(a, b)
	local ra = math.max(math.abs(a.x), math.abs(a.z))
	local rb = math.max(math.abs(b.x), math.abs(b.z))
	if ra ~= rb then return ra < rb end
	local la, lb = a.y == 0 and 0 or (a.y == 1 and 1 or 2), b.y == 0 and 0 or (b.y == 1 and 1 or 2)
	if la ~= lb then return la < lb end
	if a.d ~= b.d then return a.d < b.d end
	if a.x ~= b.x then return a.x < b.x end
	return a.z < b.z
end)

local function name_at(pos)
	local node = core.get_node_or_nil(pos)
	return node and node.name
end

-- Whether a chest may stand on a block of this name: 2 a full block, 1 a stair or slab (the
-- edge of a Mineclonia farm, where its composter stands too), nil none.
local function floor_kind(name)
	if not name or name == PATH or name:sub(1, 12) == "mcl_farming:" then return nil end
	if core.get_item_group(name, "container") > 0 or core.get_item_group(name, "fence") > 0
		or core.get_item_group(name, "wall") > 0 then
		return nil
	end
	local def = core.registered_nodes[name]
	if not def or def.walkable == false then return nil end
	if def.drawtype == nil or def.drawtype == "normal" then return 2 end
	if core.get_item_group(name, "stair") > 0 or core.get_item_group(name, "slab") > 0 then return 1 end
	return nil
end

local function free(pos)
	return name_at(pos) == "air"
		and #core.find_nodes_in_area({x = pos.x - 1, y = pos.y, z = pos.z - 1},
			{x = pos.x + 1, y = pos.y, z = pos.z + 1}, CHESTS) == 0
		and not core.is_protected(pos, "")
end

-- Where a chest beside the composter at `job` can go, or nil: on a full block if any is
-- free, else on a stair or slab.
function M.spot(job)
	for _, wanted in ipairs({2, 1}) do
		for _, o in ipairs(OFFSETS) do
			local pos = {x = job.x + o.x, y = job.y + o.y, z = job.z + o.z}
			if floor_kind(name_at({x = pos.x, y = pos.y - 1, z = pos.z})) == wanted and free(pos) then
				return pos
			end
		end
	end
	return nil
end

-- Places a chest beside the composter at `job`, facing away from it. Returns where, or nil.
function M.place(job, who)
	local pos = M.spot(job)
	if not pos then return nil end
	local away = {x = pos.x - job.x, y = 0, z = pos.z - job.z}
	if math.abs(away.x) >= math.abs(away.z) then away.z = 0 else away.x = 0 end
	core.set_node(pos, {name = M.CHEST, param2 = core.dir_to_facedir(away)})
	core.log("action", string.format("[living_villages] placed a chest at %s for farmer %s's composter at %s",
		core.pos_to_string(pos), tostring(who or "?"):sub(1, 6), core.pos_to_string(job)))
	return pos
end

return M

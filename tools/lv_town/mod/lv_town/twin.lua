-- The village saved for its Mineclonia twin (tools/lv_town/README.md, "The Mineclonia twin").
-- At the end of a good build, the setup saves the village so another game can rebuild it as
-- it stands:
--
--   twin/village.mts    every node in the box, air too (core.create_schematic)
--   twin/meta.lua       each node's metadata in the box: chests and what is in them, the
--                       stash and claim marks, job blocks' fields
--   twin/mobs.lua       every mob in the box: villagers with their own fields (`_id`,
--                       `_profession`, `_bed`, `_jobsite`, the trade tier and every
--                       `_villages_*` field), other mobs by name and place
--   twin/twin.json      the box, the ground, and how many of each were saved
--
-- Positions in meta.lua and mobs.lua are world positions; the box's corner is in twin.json.
-- Records are plain tables (no functions, no userdata), as core.serialize needs.
local M = {}

M.DIR = "twin"
-- Each villager's own fields kept besides `_villages_*`.
M.FIELDS = {"_id", "_profession", "_max_trade_tier", "_xp", "_bed", "_jobsite", "child", "nametag"}

local function plain(value, seen)
	local kind = type(value)
	if kind == "string" or kind == "number" or kind == "boolean" then return value end
	if kind ~= "table" then
		-- An ItemStack in metadata: its item string.
		if kind == "userdata" and value.to_string then return value:to_string() end
		return nil
	end
	seen = seen or {}
	if seen[value] then return nil end
	seen[value] = true
	local out = {}
	for k, v in pairs(value) do
		local key = type(k) == "string" or type(k) == "number"
		local copy = key and plain(v, seen)
		if copy ~= nil then out[k] = copy end
	end
	seen[value] = nil
	return out
end
M.plain = plain

local function round(pos)
	return {x = math.floor(pos.x * 100 + 0.5) / 100, y = math.floor(pos.y * 100 + 0.5) / 100,
		z = math.floor(pos.z * 100 + 0.5) / 100}
end

-- A mob's record: its name and place, and for a villager its own fields.
function M.mob_record(entity, pos)
	local record = {name = entity.name, pos = round(pos)}
	if entity.name ~= "mobs_mc:villager" then
		record.child = entity.child or nil
		return record
	end
	local fields = {}
	for _, key in ipairs(M.FIELDS) do
		local copy = plain(entity[key])
		if copy ~= nil then fields[key] = copy end
	end
	for key, value in pairs(entity) do
		if type(key) == "string" and key:sub(1, 10) == "_villages_" then
			local copy = plain(value)
			if copy ~= nil then fields[key] = copy end
		end
	end
	record.fields = fields
	return record
end

-- A node's metadata record from meta:to_table(): its fields and inventory lists.
function M.meta_record(pos, data)
	return {pos = {x = pos.x, y = pos.y, z = pos.z}, fields = plain(data.fields or {}),
		inventory = plain(data.inventory or {})}
end

-- Saves the box (minp, maxp) under world/twin with `core`'s map and entities. Returns the
-- summary written to twin.json.
function M.save(core, world, minp, maxp, ground)
	local dir = world .. "/" .. M.DIR
	core.mkdir(dir)
	local mts = dir .. "/village.mts"
	assert(core.create_schematic(minp, maxp, nil, mts), "could not write " .. mts)
	local meta = {}
	for _, pos in ipairs(core.find_nodes_with_meta(minp, maxp)) do
		meta[#meta + 1] = M.meta_record(pos, core.get_meta(pos):to_table() or {})
	end
	table.sort(meta, function(a, b)
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		if a.pos.y ~= b.pos.y then return a.pos.y < b.pos.y end
		return a.pos.z < b.pos.z
	end)
	local mobs, counts = {}, {}
	for _, entity in pairs(core.luaentities) do
		local pos = entity.object and entity.object:get_pos()
		local inside = pos and pos.x >= minp.x and pos.x <= maxp.x and pos.y >= minp.y and pos.y <= maxp.y
			and pos.z >= minp.z and pos.z <= maxp.z
		if inside and entity.name and entity.name:find("^mobs_mc:") then
			mobs[#mobs + 1] = M.mob_record(entity, pos)
			counts[entity.name] = (counts[entity.name] or 0) + 1
		end
	end
	table.sort(mobs, function(a, b)
		local ia = a.fields and a.fields._id or ""
		local ib = b.fields and b.fields._id or ""
		if a.name ~= b.name then return a.name < b.name end
		if ia ~= ib then return ia < ib end
		return a.pos.x < b.pos.x or (a.pos.x == b.pos.x and a.pos.z < b.pos.z)
	end)
	local function write(name, text)
		local f = assert(io.open(dir .. "/" .. name, "w"))
		f:write(text)
		f:close()
	end
	write("meta.lua", core.serialize(meta))
	write("mobs.lua", core.serialize(mobs))
	local summary = {minp = minp, maxp = maxp, ground = ground, meta = #meta, mobs = counts}
	write("twin.json", core.write_json(summary, true))
	return summary
end

return M

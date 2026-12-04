-- The Mineclonia twin of the standard test village (tools/lv_twin/build.sh): rebuilds the
-- village a VoxeLibre build saved (tools/lv_town/mod/lv_town/twin.lua) in a flat Mineclonia
-- world, then reports how much of it Mineclonia kept. Once, with lv_twin_setup = true and no
-- setup.done:
--
--   1. forceload and emerge the saved box
--   2. place twin/village.mts over it, every node, air included, and list the node names
--      Mineclonia has no node for, even through its aliases
--   3. each saved node's metadata: its own on_construct first (Mineclonia's formspecs and
--      inventory sizes), then the saved fields but the formspec, and the saved inventories
--   4. the mobs: animals by name and place; each villager with its `_id` and `_villages_*`
--      fields, claiming its saved bed, the bell, and its job block through Mineclonia
--      (claim_home, claim_bell, claim_poi), or for one of this mod's roles (the jukebox, the
--      pulpit...) that role's profession and the block as `_jobsite`
--   5. after SETTLE seconds, the census: for each villager, whether its profession, bed, job
--      block, stash and role are what VoxeLibre had (twin_report.json), then setup.done
local core = minetest

local WORLD = core.get_worldpath()
local DIR = WORLD .. "/twin"
local DONE, FAILED = WORLD .. "/setup.done", WORLD .. "/setup.failed"
local SETUP = core.settings:get_bool("lv_twin_setup", false)
local SETTLE = tonumber(core.settings:get("lv_twin_settle")) or 60
local VILLAGER = "mobs_mc:villager"
-- This mod's roles: the flag each sets, and the block.
local ROLES = {"keeper", "builder", "alchemist", "woodcutter"}
-- VoxeLibre's professions under Mineclonia's names: the same trade, so not a difference.
local MINECLONIA_NAME = {weapon_smith = "weaponsmith", tool_smith = "toolsmith"}
-- VoxeLibre's out of work: Mineclonia gives them no profession at all.
local UNEMPLOYED = {unemployed = true}

-- A saved position as a vector: Mineclonia calls vector methods on the positions it is
-- given (pos:add), and a plain table crashed its redstone on the first on_construct.
local function vec(pos)
	return pos and vector.new(pos.x, pos.y, pos.z) or nil
end

local function log(fmt, ...)
	core.log("action", "[lv_twin] " .. string.format(fmt, ...))
end

local function exists(path)
	local f = io.open(path, "r")
	if f then f:close() return true end
	return false
end

local function read(path)
	local f = assert(io.open(path, "r"), "no " .. path)
	local text = f:read("*a")
	f:close()
	return text
end

local function write(path, text)
	local f = assert(io.open(path, "w"))
	f:write(text)
	f:close()
end

if not SETUP or exists(DONE) or exists(FAILED) then return end

local claims = dofile(core.get_modpath("living_villages") .. "/mineclonia_claims.lua")

local summary = core.parse_json(read(DIR .. "/twin.json"))
local MINP, MAXP = vec(summary.minp), vec(summary.maxp)
local report = {ground = summary.ground, unknown = {}, villagers = {}}

local function finish(ok, why)
	report.ok, report.why = ok, why
	write(WORLD .. "/twin_report.json", core.write_json(report, true))
	write(ok and DONE or FAILED, (why or "ok") .. "\n")
	log("%s%s", ok and "SETUP DONE" or "SETUP FAILED: ", why or "")
	core.request_shutdown("lv_twin setup " .. (ok and "done" or "failed"), false, 3)
end

local function same(a, b)
	if a == nil or b == nil then return a == b end
	return a.x == b.x and a.y == b.y and a.z == b.z
end

local function where(pos)
	return pos and core.pos_to_string(pos) or "none"
end

local function resolve(name)
	return core.registered_aliases[name] or name
end

-- 5. The census.
local placed = {} -- _id -> what VoxeLibre had: {profession, bed, jobsite, stash, role}
local function role_of(fields)
	for _, role in ipairs(ROLES) do
		if fields["_villages_" .. role] then return role end
	end
	return nil
end

local function census()
	local found, kept, problems = 0, 0, {}
	local seen = {}
	for _, e in pairs(core.luaentities) do
		local want = e.name == VILLAGER and e._id and placed[e._id]
		if want then
			seen[e._id] = true
			found = found + 1
			local profession = e._profession or "unemployed"
			local wrong = {}
			if profession ~= want.profession and profession ~= MINECLONIA_NAME[want.profession] then wrong[#wrong + 1] = "profession " .. profession .. " not " .. want.profession end
			if not same(e._bed, want.bed) then wrong[#wrong + 1] = "bed " .. where(e._bed) .. " not " .. where(want.bed) end
			if not same(e._jobsite, want.jobsite) then
				-- What stands at each: a node Mineclonia rebuilt differently, or another one taken.
				local function at(pos) return pos and (" (" .. core.get_node(pos).name .. ")") or "" end
				wrong[#wrong + 1] = "job block " .. where(e._jobsite) .. at(e._jobsite) .. " not "
					.. where(want.jobsite) .. at(want.jobsite)
			end
			if not same(e._villages_stash, want.stash) then
				wrong[#wrong + 1] = "stash " .. where(e._villages_stash) .. " not " .. where(want.stash)
			end
			if role_of(e) ~= want.role then wrong[#wrong + 1] = "role " .. tostring(role_of(e)) .. " not " .. tostring(want.role) end
			report.villagers[#report.villagers + 1] = {id = e._id:sub(1, 6), want = want.profession, wrong = wrong}
			if #wrong == 0 then
				kept = kept + 1
			else
				problems[#problems + 1] = e._id:sub(1, 6) .. " (" .. want.profession .. "): " .. table.concat(wrong, ", ")
			end
		end
	end
	local missing = 0
	for id, want in pairs(placed) do
		if not seen[id] then
			missing = missing + 1
			problems[#problems + 1] = id:sub(1, 6) .. " (" .. want.profession .. "): gone"
		end
	end
	table.sort(problems)
	report.kept, report.found, report.missing = kept, found, missing
	log("census: %d of %d villagers kept everything, %d gone", kept, report.placed_villagers, missing)
	for _, line in ipairs(problems) do log("  %s", line) end
	finish(true)
end

-- 4. The mobs.
local function phase_mobs()
	local mobs = core.deserialize(read(DIR .. "/mobs.lua"), true)
	local bells = core.find_nodes_in_area(MINP, MAXP, {"group:bell"})
	report.bells = #bells
	if #bells ~= 1 then return finish(false, #bells .. " bells in the box") end
	local bell = bells[1]
	local counts, young = {}, 0
	report.placed_villagers = 0
	for _, record in ipairs(mobs) do
		local fields = record.fields
		if record.name ~= VILLAGER then
			if record.child then
				young = young + 1
			else
				core.add_entity(vec(record.pos), record.name)
				counts[record.name] = (counts[record.name] or 0) + 1
			end
		elseif fields.child then
			young = young + 1
		else
			local object = core.add_entity(vec(record.pos), VILLAGER)
			local e = object and object:get_luaentity()
			if e then
				for key, value in pairs(fields) do
					if key == "_id" or key:sub(1, 10) == "_villages_" then e[key] = value end
				end
				local profession = fields._profession or "unemployed"
				local bed, job = vec(fields._bed), vec(fields._jobsite)
				e._villages_stash = vec(fields._villages_stash)
				local want = {profession = profession, bed = bed, jobsite = job,
					stash = e._villages_stash, role = role_of(fields)}
				placed[fields._id] = want
				report.placed_villagers = report.placed_villagers + 1
				if bed then e:claim_home(bed) end
				e:claim_bell(bell)
				local node = job and core.get_node(job).name
				local role = node and claims.ROLE_PROFESSION[node]
				if role then
					e:set_profession(role)
					e._jobsite = job
				elseif job then
					e:claim_poi(job)
				elseif not UNEMPLOYED[profession] then
					e:set_profession(MINECLONIA_NAME[profession] or profession)
				end
				claims.sync(e)
			end
		end
	end
	local shape = {}
	for name, n in pairs(counts) do shape[#shape + 1] = name:gsub("^mobs_mc:", "") .. "=" .. n end
	table.sort(shape)
	report.animals, report.young_skipped = counts, young
	log("mobs: %d villagers, animals %s, %d young left out", report.placed_villagers, table.concat(shape, " "), young)
	core.after(SETTLE, census)
end

-- 3. The metadata.
local function phase_meta()
	local meta = core.deserialize(read(DIR .. "/meta.lua"), true)
	local done, failed = 0, {}
	for _, record in ipairs(meta) do
		local pos = vec(record.pos)
		local name = core.get_node(pos).name
		local def = core.registered_nodes[name]
		if def and def.on_construct then pcall(def.on_construct, pos) end
		local m = core.get_meta(pos)
		for key, value in pairs(record.fields) do
			if key ~= "formspec" then m:set_string(key, tostring(value)) end
		end
		local inv = m:get_inventory()
		local ok = true
		for list, items in pairs(record.inventory) do
			if inv:get_size(list) < #items then inv:set_size(list, #items) end
			for i, item in ipairs(items) do
				local stack = ItemStack(item)
				if not stack:is_empty() and not stack:is_known() then ok = false end
				inv:set_stack(list, i, stack)
			end
		end
		if ok then done = done + 1 else failed[#failed + 1] = core.pos_to_string(pos) .. " " .. name end
	end
	report.meta, report.meta_unknown_items = done, failed
	log("metadata: %d nodes, %d with items Mineclonia lacks", done, #failed)
	core.after(2, phase_mobs)
end

-- 2. The village.
local function phase_place()
	local path = DIR .. "/village.mts"
	local schematic = core.read_schematic(path, {})
	if not schematic then return finish(false, "cannot read " .. path) end
	local names = {}
	for _, n in ipairs(schematic.data) do names[n.name] = (names[n.name] or 0) + 1 end
	local unknown, kinds = {}, 0
	for name, count in pairs(names) do
		kinds = kinds + 1
		if not core.registered_nodes[resolve(name)] then unknown[#unknown + 1] = {name = name, count = count} end
	end
	table.sort(unknown, function(a, b) return a.count > b.count end)
	report.node_kinds, report.unknown = kinds, unknown
	log("village: %d kinds of node, %d Mineclonia lacks", kinds, #unknown)
	for _, u in ipairs(unknown) do log("  lacks %s (%d)", u.name, u.count) end
	if not core.place_schematic(MINP, path, "0", nil, true) then return finish(false, "could not place " .. path) end
	core.after(5, phase_meta)
end

-- 1. Load the box.
core.after(3, function()
	core.set_timeofday(0.3)
	local n = 0
	for bx = math.floor(MINP.x / 16), math.floor(MAXP.x / 16) do
		for by = math.floor(MINP.y / 16), math.floor(MAXP.y / 16) do
			for bz = math.floor(MINP.z / 16), math.floor(MAXP.z / 16) do
				core.forceload_block({x = bx * 16, y = by * 16, z = bz * 16}, true)
				n = n + 1
			end
		end
	end
	log("forceloaded %d blocks, emerging %s to %s", n, where(MINP), where(MAXP))
	core.emerge_area(MINP, MAXP, function(_, _, remaining)
		if remaining == 0 then core.after(2, phase_place) end
	end)
end)

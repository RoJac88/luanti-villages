-- What a chest is for (ticket 50): a job's or a villager's, decided by where it stands. A
-- chest belongs to whatever is nearest it within REACH (living_villages_chest_reach, 8):
--
-- * a work block, which makes it a job stash: the farm's (a composter), the tavern's pantry
--   (the jukebox) or the Builder's (its bench). Whoever holds that job uses it, a successor
--   takes it over, and others deliver to it or fetch from it.
-- * a bed, which makes it a personal stash, claimed by the villager sleeping there
--   (possessions.lua): its money, food and spare goods.
--
-- A work block wins a tie. A chest with neither in reach is nobody's. The two halves of a
-- double chest are one chest, judged by the half nearer either. A barrel is a job stash of
-- its own: a fisherman's barrel is its job block and its container at once (fisherman.lua).
-- Other jobs keep what they make in their personal stash.
--
-- Pointed at, a chest says which it is: "Job stash of the keeper b0b7b0 (tavern pantry)",
-- "Personal stash of the farmer 84ebb7".
local core = minetest
local families = dofile(core.get_modpath("living_villages") .. "/builder_families.lua")

local M = {}

local DEFAULT_REACH = 8
local JUKEBOX, BENCH = "mcl_jukebox:jukebox", "living_villages:builder_block"
local COMPOSTERS = {"mcl_composters:composter", "mcl_composters:composter_ready"}
for level = 1, 7 do COMPOSTERS[#COMPOSTERS + 1] = "mcl_composters:composter_" .. level end
local WORK_BLOCKS = {JUKEBOX, BENCH}
for _, name in ipairs(COMPOSTERS) do WORK_BLOCKS[#WORK_BLOCKS + 1] = name end
local BARRELS = {["mcl_barrels:barrel_closed"] = true, ["mcl_barrels:barrel_open"] = true}
local DOUBLE_HALVES = {["mcl_chests:chest_left"] = true, ["mcl_chests:chest_right"] = true,
	["mcl_chests:trapped_chest_left"] = true, ["mcl_chests:trapped_chest_right"] = true,
	["mcl_chests:trapped_chest_on_left"] = true, ["mcl_chests:trapped_chest_on_right"] = true}
local CHESTS = {}
for name in pairs(DOUBLE_HALVES) do CHESTS[#CHESTS + 1] = name end
for _, name in ipairs({"mcl_chests:chest", "mcl_chests:chest_small", "mcl_chests:trapped_chest",
	"mcl_chests:trapped_chest_small", "mcl_chests:trapped_chest_on", "mcl_chests:trapped_chest_on_small"}) do
	CHESTS[#CHESTS + 1] = name
end

-- Bed bottoms of every colour: the half a villager's _bed names.
local BEDS = {}
for _, colour in ipairs(families.COLOURS) do BEDS[#BEDS + 1] = "mcl_beds:bed_" .. colour .. "_bottom" end

-- What each work block makes a chest, and who works there.
local PLACES = {[JUKEBOX] = {place = "tavern pantry", worker = "keeper"}, [BENCH] = {place = "workshop", worker = "Builder"}}
for _, name in ipairs(COMPOSTERS) do PLACES[name] = {place = "farm", worker = "farmer"} end
local BARREL_PLACE = {place = "fishing barrel", worker = "fisherman"}

M.COMPOSTERS, M.JUKEBOX, M.BENCH = COMPOSTERS, JUKEBOX, BENCH

function M.reach()
	local value = core.settings and tonumber(core.settings:get("living_villages_chest_reach"))
	return value or DEFAULT_REACH
end

local function lo(pos, r) return {x = pos.x - r, y = pos.y - r, z = pos.z - r} end
local function hi(pos, r) return {x = pos.x + r, y = pos.y + r, z = pos.z + r} end

local function same(a, b)
	return a.x == b.x and a.y == b.y and a.z == b.z
end

local function distance(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
end

local function name_at(pos)
	local node = core.get_node_or_nil(pos)
	return node and node.name
end

-- The chest and, if it is half of a double chest, its other half.
function M.halves(pos)
	local found = {pos}
	if DOUBLE_HALVES[name_at(pos) or ""] then
		for _, other in ipairs(core.find_nodes_in_area(lo(pos, 1), hi(pos, 1), CHESTS)) do
			if distance(other, pos) == 1 and DOUBLE_HALVES[name_at(other) or ""] then
				table.insert(found, other)
			end
		end
	end
	return found
end

local function nearest(pos, reach, names, keep)
	local best, best_distance
	for _, found in ipairs(core.find_nodes_in_area(lo(pos, reach), hi(pos, reach), names)) do
		local distance = distance(pos, found)
		if distance <= reach and (not keep or keep(found)) and (not best or distance < best_distance) then
			best, best_distance = found, distance
		end
	end
	return best, best_distance
end

-- What the chest at pos is: {kind = "job", job = block pos, name = block name}, {kind =
-- "personal", bed = bed pos}, or nil.
function M.of(pos)
	local own = name_at(pos)
	if not own then return nil end
	if BARRELS[own] then return {kind = "job", job = {x = pos.x, y = pos.y, z = pos.z}, name = own} end
	local reach = M.reach()
	if reach <= 0 then return nil end
	local job, job_distance, bed, bed_distance
	for _, half in ipairs(M.halves(pos)) do
		local j, jd = nearest(half, reach, WORK_BLOCKS)
		if j and (not job or jd < job_distance) then job, job_distance = j, jd end
		local b, bd = nearest(half, reach, BEDS)
		if b and (not bed or bd < bed_distance) then bed, bed_distance = b, bd end
	end
	if job and (not bed or job_distance <= bed_distance) then
		return {kind = "job", job = job, name = name_at(job)}
	end
	if bed then return {kind = "personal", bed = bed} end
	return nil
end

function M.is_job(pos)
	local role = M.of(pos)
	return role ~= nil and role.kind == "job"
end

-- A job stash of the farm or the tavern: what is in it is food, and its emeralds are the
-- farmer's or the keeper's.
function M.is_food(pos)
	local role = M.of(pos)
	if not role or role.kind ~= "job" then return false end
	return role.name == JUKEBOX or (PLACES[role.name] or {}).place == "farm"
end

-- The chests (no barrels) whose job block is this one, nearest it first.
function M.job_chests(job)
	local reach = M.reach()
	if reach <= 0 then return {} end
	local chests = {}
	for _, pos in ipairs(core.find_nodes_in_area(lo(job, reach), hi(job, reach), CHESTS)) do
		local role = M.of(pos)
		if role and role.kind == "job" and same(role.job, job) then chests[#chests + 1] = pos end
	end
	table.sort(chests, function(a, b) return distance(a, job) < distance(b, job) end)
	return chests
end

local function set_label(pos, text)
	for _, half in ipairs(M.halves(pos)) do
		local meta = core.get_meta(half)
		if meta:get_string("infotext") ~= text then meta:set_string("infotext", text) end
	end
end

-- The words for a job stash: its worker, by the job block's claim, and its place.
function M.job_label(job, block_name)
	local place = BARRELS[block_name] and BARREL_PLACE or PLACES[block_name] or {place = "work", worker = "worker"}
	local holder = core.get_meta(job):get_string("villager")
	if holder == "" then return string.format("Job stash of the %s (no %s)", place.place, place.worker) end
	return string.format("Job stash of the %s %s (%s)", place.worker, holder:sub(1, 6), place.place)
end

-- Labels a job stash, and lets go a personal claim left on it from before ticket 50 (a
-- stash beside a far bench): theft and trading read that claim, and a job's chest is nobody's.
function M.label_job(pos, role)
	role = role or M.of(pos)
	if not role or role.kind ~= "job" then return end
	set_label(pos, M.job_label(role.job, role.name))
	for _, half in ipairs(M.halves(pos)) do
		local meta = core.get_meta(half)
		if meta:get_string("villages_owner") ~= "" then
			meta:set_string("villages_owner", "")
			meta:set_string("villages_owner_bed", "")
		end
	end
end

function M.personal_label(role_name, id)
	return string.format("Personal stash of the %s %s", (role_name:gsub("_", " ")), tostring(id):sub(1, 6))
end

function M.label(pos, text)
	set_label(pos, text)
end

return M

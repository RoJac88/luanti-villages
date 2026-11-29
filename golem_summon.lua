-- Villagers summon iron golems more as they do in Java Minecraft, in place of VoxeLibre's
-- rule (mobs_mc/villager.lua, check_summon: every 30 s, any "monster" within 10 and 3
-- villagers within 10, no golem within 16). VoxeLibre's check is a local, so it is kept
-- from firing by holding its timer (_summon_timer) at 0 before vanilla's do_custom runs.
--
-- A villager wants a golem when it slept within the last game day (RESTED_DAYS, from the
-- last moment it was seen asleep, so a night's sleep covers the whole next night) and has
-- not seen a golem within GOLEM_SEEN_RADIUS in the last GOLEM_MEMORY_SECONDS. It calls for
-- one in two ways, as Java does:
--   panic: every PANIC_CHECK_SECONDS while hurt in the last HURT_SECONDS or with one of
--     Java's villager-scaring mobs (HOSTILES, each at Java's distance) in sight; needs
--     PANIC_VILLAGERS such villagers, itself among them, in the box SUMMON_BOX around it;
--   gossip: when a conversation runs its full time (conversation.lua), the villager that
--     speaks for the group; needs GOSSIP_VILLAGERS.
-- The golem goes on a free spot within SPAWN_XZ, SPAWN_Y, at most SPAWN_TRIES tries, and
-- every villager counted remembers seeing it. Unlike Java's, it is given the spot as its
-- _home, as VoxeLibre's village golems are (mcl_villages), so it stays about the village.
-- Golems never despawn (spawn_class "passive") and wander up to 40 from home, so peacetime
-- gossip does not call one with GOSSIP_GOLEM_CAP already within GOSSIP_GOLEM_RADIUS; a
-- panic has no cap.
--
-- VoxeLibre's villagers never flee monsters (no runaway_from), so panic here only calls
-- golems. Skeletons, spiders and creepers do not count, as in Java. Off, vanilla's rule
-- stands.
local core = minetest

local VILLAGER = "mobs_mc:villager"
local GOLEM = "mobs_mc:iron_golem"
local RESTED_DAYS = 1
local GOLEM_MEMORY_SECONDS = 30
local GOLEM_SEEN_RADIUS = 16
local HURT_SECONDS = 10
local PANIC_CHECK_SECONDS = 5
local PANIC_VILLAGERS = 3
local GOSSIP_VILLAGERS = 5
local GOSSIP_GOLEM_CAP, GOSSIP_GOLEM_RADIUS = 2, 48
local SUMMON_BOX = 10
local SPAWN_XZ, SPAWN_Y = 8, 6
local SPAWN_TRIES = 10
local EYE = 1.5
-- Java's VillagerHostilesSensor distances. Names VoxeLibre lacks are never matched.
local HOSTILES = {
	["mobs_mc:zombie"] = 8,
	["mobs_mc:baby_zombie"] = 8,
	["mobs_mc:husk"] = 8,
	["mobs_mc:baby_husk"] = 8,
	["mobs_mc:drowned"] = 8,
	["mobs_mc:villager_zombie"] = 8,
	["mobs_mc:vex"] = 8,
	["mobs_mc:vindicator"] = 10,
	["mobs_mc:zoglin"] = 10,
	["mobs_mc:evoker"] = 12,
	["mobs_mc:illusioner"] = 12,
	["mobs_mc:ravager"] = 12,
	["mobs_mc:pillager"] = 15,
}
local HOSTILE_RADIUS = 15

local function enabled()
	return not core.settings or core.settings:get_bool("living_villages_golem_summon", true)
end

-- Game time in days: a skipped night moves it on, as it moves the clock villagers sleep by.
local function today()
	return core.get_day_count() + core.get_timeofday()
end

local function sees(a, b)
	if not core.line_of_sight then return true end
	return core.line_of_sight({x = a.x, y = a.y + EYE, z = a.z}, {x = b.x, y = b.y + EYE, z = b.z}) ~= false
end

-- init.lua calls this every tick a villager lies asleep.
local function slept(self)
	self._villages_slept = today()
end

local function rested(self)
	return self._villages_slept ~= nil and today() - self._villages_slept <= RESTED_DAYS
end

local function remembers_golem(self)
	local seen = self._villages_golem_seen
	return seen ~= nil and core.get_gametime() - seen < GOLEM_MEMORY_SECONDS
end

local function wants_golem(self)
	return rested(self) and not remembers_golem(self)
end

-- A golem within GOLEM_SEEN_RADIUS: noted, as Java's golem sensor does.
local function golem_near(self, pos)
	for _, object in ipairs(core.get_objects_inside_radius(pos, GOLEM_SEEN_RADIUS)) do
		local entity = object:get_luaentity()
		if entity and entity.name == GOLEM then
			self._villages_golem_seen = core.get_gametime()
			return true
		end
	end
	return false
end

local function golems_within(pos, radius)
	local count = 0
	for _, object in ipairs(core.get_objects_inside_radius(pos, radius)) do
		local entity = object:get_luaentity()
		if entity and entity.name == GOLEM then count = count + 1 end
	end
	return count
end

local function hostile_in_sight(pos)
	for _, object in ipairs(core.get_objects_inside_radius(pos, HOSTILE_RADIUS)) do
		local entity = object:get_luaentity()
		local reach = entity and HOSTILES[entity.name]
		local at = reach and object:get_pos()
		if at and vector.distance(pos, at) <= reach and sees(pos, at) then return true end
	end
	return false
end

local function panicking(self, pos)
	local hurt = self._villages_hurt_at
	if hurt and core.get_gametime() - hurt < HURT_SECONDS then return true end
	return hostile_in_sight(pos)
end

-- The villagers in the box around pos that want a golem.
local function willing(pos)
	local list = {}
	-- Enough to reach the box's corners.
	for _, object in ipairs(core.get_objects_inside_radius(pos, SUMMON_BOX * 1.75)) do
		local entity = object:get_luaentity()
		local at = entity and entity.name == VILLAGER and object:get_pos()
		if at and math.abs(at.x - pos.x) <= SUMMON_BOX and math.abs(at.y - pos.y) <= SUMMON_BOX
			and math.abs(at.z - pos.z) <= SUMMON_BOX and wants_golem(entity) then
			list[#list + 1] = entity
		end
	end
	return list
end

local function spawn_near(pos)
	local spots = core.find_nodes_in_area_under_air(
		{x = math.floor(pos.x) - SPAWN_XZ, y = math.floor(pos.y) - SPAWN_Y, z = math.floor(pos.z) - SPAWN_XZ},
		{x = math.floor(pos.x) + SPAWN_XZ, y = math.floor(pos.y) + SPAWN_Y, z = math.floor(pos.z) + SPAWN_XZ},
		{"group:solid"})
	for _ = 1, math.min(SPAWN_TRIES, #spots) do
		local spot = table.remove(spots, math.random(#spots))
		local at = {x = spot.x, y = spot.y + 1, z = spot.z}
		local object = mcl_mobs.spawn(at, GOLEM)
		if object then
			local golem = object.get_luaentity and object:get_luaentity()
			if golem then golem._home = {x = at.x, y = at.y, z = at.z} end
			return object, at
		end
	end
	return nil
end

-- Java's spawnGolemIfNeeded: self calls, `needed` willing villagers answer.
local function try_summon(self, needed, why)
	if not enabled() or not wants_golem(self) then return false end
	local pos = self.object:get_pos()
	if not pos or golem_near(self, pos) then return false end
	if why == "gossip" and golems_within(pos, GOSSIP_GOLEM_RADIUS) >= GOSSIP_GOLEM_CAP then return false end
	local group = willing(pos)
	if #group < needed then return false end
	local object, at = spawn_near(pos)
	if not object then return false end
	local now = core.get_gametime()
	for _, villager in ipairs(group) do villager._villages_golem_seen = now end
	core.log("action", string.format("[living_villages] golem: villager %s summoned one at %s (%s, %d villagers)",
		tostring(self._id):sub(1, 6), core.pos_to_string(at), why, #group))
	return true
end

-- conversation.lua, when a conversation ran its full time: the first member speaks.
local function gossiped(members)
	local speaker = members and members[1]
	if speaker and not speaker._villages_sleeping then return try_summon(speaker, GOSSIP_VILLAGERS, "gossip") end
	return false
end

local function install(def)
	local original_punch = def.on_punch or (mcl_mobs and mcl_mobs.mob_class and mcl_mobs.mob_class.on_punch)
	if original_punch then
		def.on_punch = function(self, ...)
			local health = self.health
			local result = original_punch(self, ...)
			if self.health and health and self.health < health then self._villages_hurt_at = core.get_gametime() end
			return result
		end
	end

	local original_custom = def.do_custom
	def.do_custom = function(self, dtime)
		if not enabled() then return original_custom(self, dtime) end
		-- Keeps vanilla's check_summon from ever reaching its 30 s.
		self._summon_timer = 0
		local result = original_custom(self, dtime)
		if self._villages_sleeping then return result end
		local scan = (self._villages_panic_scan or math.random() * PANIC_CHECK_SECONDS) - dtime
		self._villages_panic_scan = scan
		if scan > 0 then return result end
		self._villages_panic_scan = PANIC_CHECK_SECONDS
		local pos = self.object:get_pos()
		if pos and wants_golem(self) and panicking(self, pos) then try_summon(self, PANIC_VILLAGERS, "panic") end
		return result
	end
end

return {
	install = install,
	slept = slept,
	gossiped = gossiped,
	-- Exposed for tests.
	rested = rested,
	wants_golem = wants_golem,
	try_summon = try_summon,
	HOSTILES = HOSTILES,
	PANIC_VILLAGERS = PANIC_VILLAGERS,
	GOSSIP_VILLAGERS = GOSSIP_VILLAGERS,
	GOSSIP_GOLEM_CAP = GOSSIP_GOLEM_CAP,
	GOLEM_MEMORY_SECONDS = GOLEM_MEMORY_SECONDS,
	PANIC_CHECK_SECONDS = PANIC_CHECK_SECONDS,
}

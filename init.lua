-- Keep VoxeLibre's villager AI, trades, and bed ownership. Add a sleeping pose
-- adapted from Mineclonia and bed-limited village births.
local core = minetest
-- Off unless living_villages_profile is set; first, so it sees the globalsteps registered below.
local profile = dofile(core.get_modpath("living_villages") .. "/profile.lua")
local common = dofile(core.get_modpath("living_villages") .. "/common.lua")
local cells = dofile(core.get_modpath("living_villages") .. "/cells.lua")
local is_sleep_time = common.is_sleep_time
local is_standing_space = common.is_standing_space
local is_suffocating = common.is_suffocating
local far_trips = dofile(core.get_modpath("living_villages") .. "/far_trips.lua")
local death_log = dofile(core.get_modpath("living_villages") .. "/death_log.lua")
local parish_deaths = dofile(core.get_modpath("living_villages") .. "/parish_deaths.lua")
local food = dofile(core.get_modpath("living_villages") .. "/food.lua")
local parish_report = dofile(core.get_modpath("living_villages") .. "/parish_report.lua")
local builder_climb = dofile(core.get_modpath("living_villages") .. "/builder_climb.lua")
local panic = dofile(core.get_modpath("living_villages") .. "/panic.lua")
local game = dofile(core.get_modpath("living_villages") .. "/game.lua")
local follower = dofile(core.get_modpath("living_villages") .. "/follower.lua")
local tavern_spot = dofile(core.get_modpath("living_villages") .. "/tavern_spot.lua")
local mineclonia_claims = dofile(core.get_modpath("living_villages") .. "/mineclonia_claims.lua")
local mineclonia_village = dofile(core.get_modpath("living_villages") .. "/mineclonia_village.lua")
-- core.register_entity requires the loading mod's own name-prefix context
-- (register.lua's check_modname_prefix reads core.get_current_modname()),
-- which is only valid during a mod's own normal load -- not from inside the
-- core.register_on_mods_loaded callback below, where every mod has already
-- finished loading and get_current_modname() no longer resolves to
-- "living_villages". fisherman.lua's own living_villages:bobber registration must
-- therefore run from here, at ordinary top-level load time, rather than
-- from a dofile inside that callback like the other behavior modules.
local install_fisherman, fisherman_override = dofile(core.get_modpath("living_villages") .. "/fisherman.lua")
local keeper = dofile(core.get_modpath("living_villages") .. "/keeper.lua")
local cleric = dofile(core.get_modpath("living_villages") .. "/cleric.lua")
-- The roles job_blocks.lua claims through; the Builder joins once it is installed.
local woodcutter = dofile(core.get_modpath("living_villages") .. "/woodcutter.lua")
local alchemist = dofile(core.get_modpath("living_villages") .. "/alchemist.lua")
local job_roles = {keeper = keeper, cleric = cleric, woodcutter = woodcutter, alchemist = alchemist}
-- One copy: it holds back the villagers of a village still being placed.
local village_staffing = dofile(core.get_modpath("living_villages") .. "/village_staffing.lua")
-- Registers living_villages:meal, so it loads here for the same reason.
local path_storage = core.get_mod_storage()
local meal = dofile(core.get_modpath("living_villages") .. "/meal.lua")
-- The prop service owns orphan cleanup callbacks and must be loaded once while
-- this mod's normal-load registration context is active. Bell and market share it.
local market_site = dofile(core.get_modpath("living_villages") .. "/market_site.lua")
local market_props = dofile(core.get_modpath("living_villages") .. "/market_props.lua").new({
	site = market_site, storage = path_storage, common = common, resolve = game.resolve,
})
local market = dofile(core.get_modpath("living_villages") .. "/market.lua")
-- Registers the abandoned-composter ABM, likewise.
dofile(core.get_modpath("living_villages") .. "/farm_compost.lua")
-- Registers living_villages:pulpit, likewise.
dofile(core.get_modpath("living_villages") .. "/pulpit.lua")
-- Its right-click, the parish register (ticket 48).
dofile(core.get_modpath("living_villages") .. "/pulpit_menu.lua").install()
-- Registers living_villages:chopping_block, the woodcutter's (ticket 16), likewise.
dofile(core.get_modpath("living_villages") .. "/chopping_block.lua")
-- Registers living_villages:alchemy_stand, the alchemist's (ticket 20), likewise.
dofile(core.get_modpath("living_villages") .. "/alchemy_stand.lua")
dofile(core.get_modpath("living_villages") .. "/builder_block.lua")
-- Emerald ore, its smelting and the emerald block at the economy's scale (ticket 11h follow-up).
dofile(core.get_modpath("living_villages") .. "/emerald_supply.lua").install()
local MODEL = "living_villages_villager.b3d"
local BASE = "living_villages_villager_base.png^living_villages_villager_plains.png"
local SLEEP_BOX = {-0.25, 0, -0.25, 0.25, 0.3, 0.25}
-- Villager jump strength (see register_on_mods_loaded); vanilla mcl_mobs uses 4.
local JUMP_HEIGHT = 5
-- Villager walking speed in m/s (living_villages_walk_velocity); vanilla's is 1.2, which
-- left a spread-out village's errands, trips and market walks taking most of a stage.
-- Running and the walk animation scale with it, so legs keep pace with the ground.
local VANILLA_WALK = 1.2
local WALK_VELOCITY = tonumber(core.settings and core.settings:get("living_villages_walk_velocity")) or 1.8
if WALK_VELOCITY <= 0 then WALK_VELOCITY = VANILLA_WALK end
local WALK_SCALE = WALK_VELOCITY / VANILLA_WALK
-- A bed exit is the square a villager stepped into its bed from, so it is
-- always adjacent to the bed. Anything further is a record left over from
-- some other bed and must never be teleported back to (#84).
local BED_EXIT_RADIUS = 3
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

local function pos_string(pos)
	if not pos then return "?" end
	return string.format("(%.1f,%.1f,%.1f)", pos.x, pos.y, pos.z)
end

local profession_overlay = {
	farmer = "farmer",
	fisherman = "fisherman",
	fletcher = "fletcher",
	shepherd = "shepherd",
	librarian = "librarian",
	cartographer = "cartographer",
	armorer = "armorer",
	leatherworker = "leatherworker",
	butcher = "butcher",
	weapon_smith = "weaponsmith",
	tool_smith = "toolsmith",
	cleric = "cleric",
	mason = "mason",
	nitwit = "nitwit",
}
local badges = {"stone", "iron", "gold", "emerald", "diamond"}
local animation = {
	stand_start = 0, stand_end = 0,
	walk_start = 0, walk_end = 40, walk_speed = math.floor(35 * WALK_SCALE + 0.5),
	run_start = 0, run_end = 40, run_speed = math.floor(35 * WALK_SCALE + 0.5),
	sleep_start = 82, sleep_end = 82, sleep_speed = 0,
}

local function skin(self)
	local texture = BASE
	-- A keeper is a butcher underneath (keeper.lua), so it needs its own look
	-- ahead of the profession lookup rather than the butcher's apron.
	if self._villages_keeper and not self.child then
		local tier = math.max(1, math.min(5, self._max_trade_tier or 1))
		return texture .. "^" .. keeper.OVERLAY .. "^living_villages_villager_badge_" .. badges[tier] .. ".png"
	end
	-- An alchemist is a cleric underneath (alchemist.lua), in a robe of its own colour.
	if self._villages_alchemist and not self.child then
		local tier = math.max(1, math.min(5, self._max_trade_tier or 1))
		return texture .. "^" .. alchemist.OVERLAY .. "^living_villages_villager_badge_" .. badges[tier] .. ".png"
	end
	local overlay = profession_overlay[self._profession]
	if overlay then
		texture = texture .. "^living_villages_villager_profession_" .. overlay .. ".png"
		if overlay ~= "nitwit" then
			local tier = math.max(1, math.min(5, self._max_trade_tier or 1))
			texture = texture .. "^living_villages_villager_badge_" .. badges[tier] .. ".png"
		end
	end
	return texture
end

-- mcl_mobs/api.lua aliases (not copies) self.base_size when computing a
-- child's rendered scale: `local vis_size = self.base_size; vis_size.x =
-- vis_size.x * .5`. That mutates self.base_size in place, so every
-- reactivation while still a child halves it again; it decays toward zero
-- over enough mapblock unload/reload cycles. Growing up then copies that
-- decayed self.base_size straight into visual_size, rendering the villager
-- invisible. Not something this mod can fix upstream, so re-assert the
-- correct scale here the same way mesh/texture drift is already corrected.
local child_growth = dofile(core.get_modpath("living_villages") .. "/child_growth.lua")

local function expected_visual_size(self)
	if self.child then
		local scale = child_growth.scale(self)
		return {x = scale, y = scale}
	end
	return {x = 1, y = 1}
end

local function refresh_visual(self)
	local texture = skin(self)
	local props = self.object:get_properties()
	if not props then return end
	local size = expected_visual_size(self)
	local current = props.visual_size
	-- The engine stores visual_size as float32, so a scale such as 0.57 reads
	-- back as 0.56999999; compare with a tolerance or a growing child is
	-- re-sent its properties on every step (#177).
	local size_ok = current and math.abs(current.x - size.x) < 1e-4
		and math.abs(current.y - size.y) < 1e-4
	if props.mesh ~= MODEL or not props.textures or props.textures[1] ~= texture or not size_ok then
		self.object:set_properties({mesh = MODEL, textures = {texture}, visual_size = size})
	end
	self.base_mesh = MODEL
	self.base_texture = {texture}
	self.base_size = {x = 1, y = 1}
end

-- Vanilla's own set_textures (mobs_mc/villager.lua:734, called directly from
-- remove_job/employ on every ~5s activity poll, not throttled or gated by
-- this mod at all) overwrites the object's textures with VoxeLibre's own
-- profession skin outright, bypassing refresh_visual entirely. A throttled
-- correction here used to leave that visible for up to its own interval
-- after every one of those calls -- a general flicker back to the plain
-- villager look, not specific to any one profession. refresh_visual already
-- compares before it ever calls set_properties, so checking every tick
-- costs a few field reads in the common case, not a property set; do that
-- instead of waiting out a timer.
--
-- get_properties builds the whole property table, though, and on every step of every
-- villager it was the largest part of this wrapper (profile.lua, 2026-11-19). Every one of
-- vanilla's set_textures calls comes with a change to what is compared below: employ and
-- remove_job change _profession and _jobsite, a trade tier _max_trade_tier, and a spawn is
-- a new entity. So while those stay as they were it skips the read, and still makes it
-- every VISUAL_RECHECK_SECONDS in case anything else repaints. A growing child's size
-- changes all the time: it is always checked.
local VISUAL_RECHECK_SECONDS = 2
local visual_seen = setmetatable({}, {__mode = "k"})

local function tick_visual(self)
	local seen = visual_seen[self]
	local now = core.get_gametime()
	if seen and not self.child and now < seen.until_time and seen.profession == self._profession
		and seen.jobsite == self._jobsite and seen.tier == self._max_trade_tier
		and seen.keeper == self._villages_keeper and seen.alchemist == self._villages_alchemist then
		self.base_mesh = MODEL
		self.base_texture = {seen.texture}
		self.base_size = {x = 1, y = 1}
		return
	end
	refresh_visual(self)
	if self.child then
		visual_seen[self] = nil
		return
	end
	visual_seen[self] = {until_time = now + VISUAL_RECHECK_SECONDS, profession = self._profession,
		jobsite = self._jobsite, tier = self._max_trade_tier, keeper = self._villages_keeper,
		alchemist = self._villages_alchemist, texture = self.base_texture and self.base_texture[1]}
end

local function normal_box(self, original_box)
	local box = table.copy(original_box)
	if self.child then
		for i, value in ipairs(box) do box[i] = value * 0.5 end
	end
	return box
end

local function claimed_bed(self)
	local pos = self._bed
	if not pos then return end
	local node = core.get_node_or_nil(pos)
	if not node or core.get_item_group(node.name, "bed") ~= 1 then return end
	local meta = core.get_meta(pos)
	if meta:get_string("villager") ~= self._id then return end
	if meta:get_string("player") ~= "" then return end
	local top = mcl_beds.get_bed_top(pos)
	if core.get_meta(top):get_string("player") ~= "" then return end
	return pos, node
end

-- Where a sleeper with no usable exit is set down on waking: the standing cell beside
-- either half of its bed, level with it or a step up or down, nearest `from`; nil if
-- there is none. A bed pushed against a wall is climbed onto and got into from the top,
-- so the exit recorded was on the bed itself and no standing space, and the villager was
-- left lying there: stepping off it in a lag spike, the engine sank it under the bed into
-- the ground (floor_guard.lua), twice beside one ColonyFood bed (2026-11-18 and -19).
local function beside_bed(bed, from)
	local halves = {{x = bed.x, y = bed.y, z = bed.z}}
	local top = mcl_beds and mcl_beds.get_bed_top and mcl_beds.get_bed_top(bed)
	if top and (top.x ~= bed.x or top.z ~= bed.z) then halves[2] = {x = top.x, y = top.y, z = top.z} end
	local best, best_distance
	for _, half in ipairs(halves) do
		for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
			for _, dy in ipairs({0, -1, 1}) do
				local cell = {x = half.x + d[1], y = half.y + dy, z = half.z + d[2]}
				local is_bed = false
				for _, other in ipairs(halves) do
					if other.x == cell.x and other.z == cell.z then is_bed = true end
				end
				if not is_bed and cells.can_stand(cell) then
					local pos = cells.standing_position(cell)
					local distance = from and vector.distance(from, pos) or 0
					if is_standing_space(pos, true) and (not best or distance < best_distance) then
						best, best_distance = pos, distance
					end
				end
			end
		end
	end
	return best
end

local function occupied_by_other(self, bed)
	for _, object in ipairs(core.get_objects_inside_radius(bed, 0.6)) do
		if object ~= self.object then
			local other = object:get_luaentity()
			if other and other.name == "mobs_mc:villager"
				and other._villages_sleeping and other._bed
				and vector.equals(other._bed, bed) then
				return true
			end
		end
	end
	return false
end

-- Luanti/Minetest can duplicate an entity across a mapblock save/reload if
-- the server stops (or crashes) between the block being written with the
-- entity still in its static list and the entity's own removal from the
-- active object set completing. VoxeLibre's villager only assigns _id once,
-- in on_spawn, and copies it forward through get_staticdata/on_activate like
-- any other field, so a duplicated mapblock reload produces two live
-- entities sharing the same _id. This mod cannot fix that upstream race, but
-- it can notice the collision here (both bed and jobsite claims already key
-- off _id, so a collision otherwise silently corrupts both) and drop one.
-- Comparing keys, rather than simply removing whichever side is doing the
-- noticing, guarantees the same survivor regardless of which of the two
-- copies happens to activate first: each side independently reaches the
-- same conclusion about who stays. Position alone is not a safe key: the
-- engine can duplicate an entity at its exact position, and a tie there
-- would send both copies down the "remove the other" branch, so if removal
-- does not invalidate the object synchronously both could end up removed.
-- ObjectRef has no get_id()/equivalent stable handle in this API, but two
-- distinct Lua objects always tostring() to distinct addresses within a
-- single server run, which is all the tie-break needs: it only has to be
-- consistent for the two objects being compared right now, not stable
-- across restarts.
local function duplicate_key(pos, object)
	return string.format("%.3f:%.3f:%.3f:%s", pos.x, pos.y, pos.z, tostring(object))
end

local function find_duplicate(self, pos)
	local id = self._id
	if not id or not pos then return end
	for _, object in ipairs(core.get_objects_inside_radius(pos, 64)) do
		if object ~= self.object then
			local other = object:get_luaentity()
			if other and other.name == "mobs_mc:villager" and other._id == id then
				return other
			end
		end
	end
end

-- object:remove() bypasses on_die, so VoxeLibre never clears the removed
-- copy's bed and jobsite claims and they stay owned by an _id that no longer
-- has a live villager standing anywhere near them (#84). Release them here
-- instead -- but only the ones the survivor does not hold itself: both copies
-- share an _id, so a claim the survivor still uses would otherwise be freed
-- out from under it.
local function release_claims(loser, survivor)
	for _, field in ipairs({"_bed", "_jobsite"}) do
		local pos = loser[field]
		local kept = survivor[field]
		if pos and not (kept and vector.equals(kept, pos)) then
			local meta = core.get_meta(pos)
			if meta:get_string("villager") == loser._id then
				meta:set_string("villager", "")
				core.log("action", string.format(
					"[living_villages] released %s %s held by removed duplicate villager %s",
					field, pos_string(pos), tostring(loser._id)))
			end
		end
	end
end

local function remove_duplicate(loser, survivor, loser_pos, survivor_pos)
	core.log("warning", string.format(
		"[living_villages] removing duplicate villager %s at %s, keeping the copy at %s",
		tostring(loser._id), pos_string(loser_pos), pos_string(survivor_pos)))
	release_claims(loser, survivor)
	loser.object:remove()
end

local function resolve_duplicate(self)
	local pos = self.object:get_pos()
	local dup = find_duplicate(self, pos)
	if not dup then return false end
	local dup_pos = dup.object:get_pos()
	if not dup_pos then return false end
	if duplicate_key(pos, self.object) > duplicate_key(dup_pos, dup.object) then
		remove_duplicate(self, dup, pos, dup_pos)
		return true
	end
	remove_duplicate(dup, self, dup_pos, pos)
	return false
end

local function sleep_position(bed, node)
	local dir = core.facedir_to_dir(node.param2)
	local pos = vector.offset(bed, dir.x * 0.35, 0.06, dir.z * 0.35)
	local yaw = atan2(dir.z, dir.x) + math.pi / 2
	return pos, yaw
end

-- Loaded below, at normal load: it wraps the generator, and there must be only one of it.
local village_index
-- paths.lua as installed, for the paths villagers wore (mineclonia_buildings.lua).
local paths_api
-- Installed below too (cartographer_maps.lua, ticket 38a, with lv_maps): the live charts the
-- trade window sells maps of.
local charting

core.register_on_mods_loaded(function()
	local def = core.registered_entities["mobs_mc:villager"]
	if not def then
		core.log("warning", "[living_villages] mobs_mc:villager is unavailable")
		return
	end

	-- Times each install's do_custom and on_step (profile.lua); nothing unless profiling.
	local function mark(name) profile.mark(def, name) end
	mark("vanilla")

	-- Wraps vanilla's do_custom alone, before anything below captures it, so
	-- only vanilla ever sees the stand-in trade list it gives a nitwit.
	-- Mineclonia keeps its nitwits itself.
	if not game.mineclonia then dofile(core.get_modpath("living_villages") .. "/nitwit.lua")(def) end
	mark("nitwit")
	-- Mineclonia's own methods never see a profession it lacks (ours, or "unemployed"). First,
	-- so only its code is wrapped: on_activate is its mob_activate.
	if game.mineclonia then
		dofile(core.get_modpath("living_villages") .. "/mineclonia_professions.lua").install(def)
	end

	local original_box = table.copy(def.initial_properties.collisionbox)
	-- A villager on carpet stands 1/16 node higher. The vanilla 1.94 top
	-- then clips a 2-node doorway ceiling by 1/80 node, trapping it inside
	-- the doorway (#311). Leave enough clearance for carpet while keeping
	-- the model and its horizontal collision footprint intact.
	original_box[5] = math.min(original_box[5], 1.92)
	def.initial_properties.collisionbox = table.copy(original_box)
	-- mcl_mobs jumps at jump_height + 0.3 m/s against 1.5 g: vanilla's 4 peaks
	-- at 0.63 m, so a full block is cleared only by step-up at the very top of
	-- the jump, and a villager seen in play often bumps a single block and
	-- falls back. 5 peaks at 0.95 m, which clears it with room to spare and is
	-- still short of a 1.5-node fence.
	-- Mineclonia's physics is Minecraft's: jump_height is a launch speed of 8.4
	-- (0.42 blocks a tick) against far stronger gravity, so 5 there lifts a villager
	-- 0.4 nodes and it hops in place below any full block it cannot step (0.6) onto.
	-- It walks by movement_speed, never walk_velocity. Both stay Mineclonia's.
	if not game.mineclonia then
		def.jump_height = JUMP_HEIGHT
		def.walk_velocity = WALK_VELOCITY
		def.run_velocity = (def.run_velocity or 2 * VANILLA_WALK) * WALK_SCALE
	end
	local original_anim = table.copy(def.animation)
	local original_child_anim = table.copy(def._child_animations)
	local original_head_swivel = def.head_swivel
	local original_head_bone_position = def.head_bone_position
	local original_activate = def.on_activate
	local original_custom = def.do_custom
	local original_die = def.on_die
	local original_animation = def.set_animation or mcl_mobs.mob_class.set_animation
	local original_staticdata = def.get_staticdata or mcl_mobs.mob_class.get_staticdata
	-- mob_class:set_yaw(yaw, delay) does not rotate the model itself; it only
	-- records self.target_yaw/self.delay. A separate check_smooth_rotation(),
	-- which runs every tick regardless of do_custom's return value, is what
	-- actually calls object:set_yaw() each tick, smoothly turning toward
	-- target_yaw. Calling the raw object:set_yaw() directly (as this file
	-- used to) never updates target_yaw, so check_smooth_rotation keeps
	-- chasing whatever heading the villager's own AI last wanted before it
	-- fell asleep, fighting our forced yaw and spinning the villager. Route
	-- through the mob's own set_yaw instead, like set_animation above.
	local mob_set_yaw = def.set_yaw or mcl_mobs.mob_class.set_yaw
	-- Mineclonia's pathfinder, before navigation.lua wraps it (see the end of this function).
	local native_gopath = def.gopath or mcl_mobs.mob_class.gopath

	def.initial_properties.mesh = MODEL
	def.animation = table.copy(animation)
	def._child_animations = table.copy(animation)
	def.head_swivel = "Head_Control"
	def.head_bone_position = vector.new(0, 6.48, 0)

	-- An exit is only good for the bed it was recorded beside, and only while
	-- the square it names is still somewhere a villager can stand: the player
	-- may have built over it while the villager slept, and a villager set down
	-- inside an opaque node suffocates within seconds (#84).
	local function usable_bed_exit(self)
		local exit, bed = self._villages_bed_exit, self._villages_bed_exit_bed
		if not exit then return end
		if not bed or vector.distance(exit, bed) > BED_EXIT_RADIUS then return end
		-- Carpet in the exit's own cell is fine: the large house lays it all
		-- round the bed, and refusing it left the sleeper where it lay, on a
		-- bed it could not walk from (#191).
		if not is_standing_space(exit, true) then return end
		return exit
	end

	local function wake(self)
		local exit = usable_bed_exit(self)
		if not exit then
			-- Beside the bed instead, rather than left lying on it.
			-- The bed it lies in: an exit's bed may be another, across the village (#84).
			local bed = claimed_bed(self)
			local beside = bed and beside_bed(bed, self.object:get_pos())
			if beside then
				core.log("action", string.format(
					"[living_villages] villager %s woke with no usable bed exit (%s); set down beside its bed at %s",
					tostring(self._id), pos_string(self._villages_bed_exit), pos_string(beside)))
				exit = beside
			elseif self._villages_bed_exit then
				core.log("action", string.format(
					"[living_villages] villager %s woke with no usable bed exit (%s); leaving it where it lies",
					tostring(self._id), pos_string(self._villages_bed_exit)))
			end
		end
		self._villages_sleeping = nil
		self._villages_bed_exit = nil
		self._villages_bed_exit_bed = nil
		self.collisionbox = normal_box(self, original_box)
		self.object:set_properties({collisionbox = self.collisionbox})
		-- Return to the position from which this villager entered the bed. That
		-- position was already safe for its full standing collision box, unlike
		-- the sleeping position within the bed itself. Record the move: this is
		-- the only place this mod relocates a villager on its own, so a burial
		-- that follows one of these lines is this mod's doing, and a burial with
		-- no such line is not (#84).
		if exit then
			core.log("action", string.format(
				"[living_villages] villager %s left its bed for %s",
				tostring(self._id), pos_string(exit)))
			self.object:set_pos(exit)
		end
		self._current_animation = nil
		original_animation(self, "stand")
	end

	local function begin_sleep(self, bed, node)
		local pos, yaw = sleep_position(bed, node)
		-- Record the square this villager is stepping into bed from, replacing
		-- any exit left over from an earlier night: a villager can claim a
		-- different bed between two sleeps, and returning it to the old bed's
		-- exit teleports it across the village, often into a wall (#84). The
		-- one position that is never an exit is the sleeping position itself,
		-- which is where a villager reactivating in its bed already stands --
		-- keep the exit it entered from in that case.
		local standing = self.object:get_pos()
		-- Never a spot it could not stand in again: got into from the top, that is the bed.
		if standing and vector.distance(standing, pos) >= 0.5 and is_standing_space(standing, true) then
			self._villages_bed_exit = {x = standing.x, y = standing.y, z = standing.z}
			self._villages_bed_exit_bed = {x = bed.x, y = bed.y, z = bed.z}
		end
		self._villages_sleeping = true
		self.state = "stand"
		self.object:set_pos(pos)
		self.object:set_velocity(vector.zero())
		self.object:set_acceleration(vector.zero())
		-- self.acc is the mob's own Lua-side steering vector: on_step adds it
		-- to velocity every tick (mcl_mobs/api.lua), so it must be cleared
		-- too, not just the object's own velocity/acceleration.
		self.acc = vector.zero()
		mob_set_yaw(self, yaw)
		self.collisionbox = table.copy(SLEEP_BOX)
		if self.child then
			for i, value in ipairs(self.collisionbox) do
				self.collisionbox[i] = value * 0.5
			end
		end
		self.object:set_properties({collisionbox = self.collisionbox})
		self._current_animation = nil
		original_animation(self, "sleep")
	end

	def.set_animation = function(self, name, fixed_frame)
		if self._villages_sleeping and name ~= "die" then name = "sleep" end
		return original_animation(self, name, fixed_frame)
	end

	-- Save only VoxeLibre-compatible entity fields. This also makes uninstalling
	-- the mod safe while villagers are asleep. mcl_mobs serializes every field
	-- of self (api.lua's get_staticdata), so a bed exit left in place would
	-- survive a mapblock unload and outlive the night it belongs to; the
	-- villager that reloads can claim another bed entirely, and waking would
	-- then teleport it back to the old one (#84). A position to step back into
	-- is only meaningful for as long as the villager is lying in that bed, so
	-- drop it from the save rather than reasoning about its age later.
	def.get_staticdata = function(self)
		local sleeping, box = self._villages_sleeping, self.collisionbox
		local anim, child_anim = self.animation, self._child_animations
		local swivel, bone = self.head_swivel, self.head_bone_position
		local exit, exit_bed = self._villages_bed_exit, self._villages_bed_exit_bed
		local activated_at = self._villages_activated_at
		self._villages_sleeping = nil
		self._villages_bed_exit = nil
		self._villages_bed_exit_bed = nil
		self._villages_activated_at = nil
		self.collisionbox = normal_box(self, original_box)
		self.animation = original_anim
		self._child_animations = original_child_anim
		self.head_swivel = original_head_swivel
		self.head_bone_position = original_head_bone_position
		local saved = original_staticdata(self)
		self._villages_sleeping, self.collisionbox = sleeping, box
		self._villages_bed_exit, self._villages_bed_exit_bed = exit, exit_bed
		self._villages_activated_at = activated_at
		self.animation, self._child_animations = anim, child_anim
		self.head_swivel, self.head_bone_position = swivel, bone
		return saved
	end

	-- Villagers leave no corpse and drop nothing, so a death looks exactly like
	-- a disappearance in game. Record what killed each one, with the state that
	-- distinguishes the known causes from each other: suffocation inside a node
	-- after a bad teleport reports an environment cause and an opaque
	-- standing_in node, while a fall, a mob, or the void each name themselves
	-- (#84).
	def.on_die = function(self, pos, cmi_cause)
		local cause = cmi_cause and cmi_cause.type or "unknown"
		local node = cmi_cause and cmi_cause.node
		local detail = type(node) == "string" and (" node " .. node) or ""
		local puncher = cmi_cause and cmi_cause.puncher
		if puncher then
			local entity = puncher.get_luaentity and puncher:get_luaentity()
			detail = detail .. " by " .. (puncher.is_player and puncher:is_player()
				and puncher:get_player_name() or entity and tostring(entity.name) or "?")
		end
		local died_at = pos or self.object:get_pos()
		local loaded = self._villages_activated_at
		local since_load = ""
		if loaded and died_at then
			since_load = string.format(", activated at %s (%.1f below)",
				pos_string(loaded), loaded.y - died_at.y)
		end
		-- What it was doing (death_log.lua); never in the way of dying.
		local ok, context = pcall(death_log.context, self, died_at)
		core.log("action", string.format(
			"[living_villages] villager %s died at %s: %s%s (standing in %s, order %s%s%s%s)",
			tostring(self._id), pos_string(died_at), tostring(cause),
			detail, tostring(self.standing_in), tostring(self.order),
			self._villages_sleeping and ", asleep" or "", since_load, ok and context or ""))
		-- The pulpit's latest death (ticket 48b); never in the way of dying either.
		pcall(function()
			parish_deaths.note({
				pos = died_at, day = core.get_day_count(), id = self._id, trade = parish_report.trade_of(self),
				cause = parish_deaths.cause(cmi_cause, not self.child and food.state(self) == "starving"),
			})
		end)
		if original_die then return original_die(self, pos, cmi_cause) end
	end

	def.on_activate = function(self, staticdata, dtime)
		local result = original_activate(self, staticdata, dtime)
		if not self.object:get_pos() then return result end
		-- An _id and VoxeLibre-shaped claims before anything reads them.
		if game.mineclonia then mineclonia_claims.activate(self) end
		if resolve_duplicate(self) then return result end
		self._villages_sleeping = nil
		self.animation = self.child and table.copy(def._child_animations)
			or table.copy(def.animation)
		self.head_swivel = def.head_swivel
		self.head_bone_position = def.head_bone_position
		-- mcl_mobs keeps the adult source box in base_colbox and halves it for
		-- children. Older saved villagers still carry the vanilla 1.94 top;
		-- sync that source box too so later growth does not restore it (#311).
		self.base_colbox = table.copy(self.base_colbox or original_box)
		self.base_colbox[5] = math.min(self.base_colbox[5], original_box[5])
		self.collisionbox = normal_box(self, original_box)
		self.object:set_properties({collisionbox = self.collisionbox})
		refresh_visual(self)
		-- A villager that arrives already sealed inside a node was buried before
		-- this session began, and will suffocate in a few seconds no matter what
		-- happens now. Say so at the moment it loads, so its death can be told
		-- apart from one that starts here, among the living (#84). No rescue:
		-- a villager buried by the world dying is the world working.
		-- Where a villager loaded, kept only in memory. A villager that dies
		-- well below where it activated fell there; one that dies where it
		-- loaded was already there. Nothing else in the game reports that
		-- difference, and it is the difference between this mod burying a
		-- villager and the world handing one over already buried (#84).
		local activated_at = self.object:get_pos()
		self._villages_activated_at =
			{x = activated_at.x, y = activated_at.y, z = activated_at.z}
		local suffocating, node_name = is_suffocating(activated_at)
		if suffocating then
			core.log("warning", string.format(
				"[living_villages] villager %s activated already buried in %s at %s; it will suffocate",
				tostring(self._id), tostring(node_name), pos_string(self.object:get_pos())))
		end
		local bed, node = claimed_bed(self)
		if self.order == "sleep" and is_sleep_time(self) and bed
			and vector.distance(self.object:get_pos(), bed) < 2
			and not occupied_by_other(self, bed) then
			begin_sleep(self, bed, node)
		end
		return result
	end

	def.do_custom = function(self, dtime)
		if self._villages_sleeping then
			local bed, node = claimed_bed(self)
			if self.order ~= "sleep" or not is_sleep_time(self) or not bed
				or vector.distance(self.object:get_pos(), bed) >= 1 then
				wake(self)
			else
				-- Do not call the vanilla villager do_custom (original_custom)
				-- while asleep: its periodic do_activity() re-checks the bed
				-- every ~5s and, given any excuse (the villager's position has
				-- drifted even slightly), issues its own turn_in_direction()/
				-- gopath() calls. Those queue a fresh target_yaw the same way
				-- ours does, and since check_smooth_rotation() runs every tick
				-- regardless of do_custom's return value, it would chase that
				-- competing target and fight our fixed sleep pose. Re-pin
				-- position/velocity/yaw every tick instead, since the earlier
				-- physics/motion steps in on_step run before do_custom either
				-- way and can still nudge the villager.
				tick_visual(self)
				-- A night's sleep, which golem summoning asks for (panic.lua).
				panic.slept(self)
				local pos, yaw = sleep_position(bed, node)
				self.object:set_pos(pos)
				self.object:set_velocity(vector.zero())
				self.object:set_acceleration(vector.zero())
				self.acc = vector.zero()
				mob_set_yaw(self, yaw)
				return false
			end
		end

		-- Up a Builder's scaffolding, held there as a sleeper is in bed, and for the same
		-- reasons: vanilla's AI would walk it off, and physics would drop it (builder_climb.lua).
		if builder_climb.step(self, dtime) then
			tick_visual(self)
			return false
		end

		-- Vanilla's get_activity() takes no villager, so name this one for it:
		-- a keeper keeps different hours from everyone else (#22).
		local result = far_trips.call(self, common.as_villager, self, original_custom, self, dtime)
		if result == false then return false end

		tick_visual(self)

		-- The order and the hour first: the bed's checks read its node and meta.
		if self.order ~= "sleep" or not is_sleep_time(self) then return result end
		local bed, node = claimed_bed(self)
		if bed and vector.distance(self.object:get_pos(), bed) < 2
			and not occupied_by_other(self, bed) then
			begin_sleep(self, bed, node)
			return false
		end
		return result
	end

	-- VoxeLibre's get_activity (mobs_mc/villager.lua) is a leaked global that
	-- do_activity looks up by name on every call, so replacing it here moves
	-- vanilla villagers onto this mod's schedule (#22). If the upstream API in
	-- #35 lands, this becomes a call to it.
	if get_activity then
		get_activity = common.get_activity
	else
		core.log("warning", "[living_villages] VoxeLibre's get_activity is gone; villagers keep the vanilla schedule")
	end

	mark("init")
	dofile(core.get_modpath("living_villages") .. "/births.lua")(def)
	mark("births")
	child_growth.install(def)
	mark("child_growth")
	local install_navigation, navigation_api = dofile(core.get_modpath("living_villages") .. "/navigation.lua")
	install_navigation(def)
	mark("navigation")
	local farmer = dofile(core.get_modpath("living_villages") .. "/farmer.lua")
	farmer.install(def)
	mark("farmer")
	install_fisherman(def)
	mark("fisherman")
	keeper.install(def)
	mark("keeper")
	dofile(core.get_modpath("living_villages") .. "/keeper_supply.lua").install(def)
	mark("keeper_supply")
	local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")
	possessions.install(def)
	mark("possessions")
	-- A bed let go for want of a way there takes its stash with it.
	navigation_api.on_claim_released(function(self, kind)
		if kind == "bed" then possessions.release_stash(self) end
	end)
	-- Mineclonia owns the claims (mineclonia_claims.lua): no swapping beds behind its back.
	if not game.mineclonia then dofile(core.get_modpath("living_villages") .. "/bed_swap.lua").install(def) end
	mark("bed_swap")
	local labour = dofile(core.get_modpath("living_villages") .. "/labour.lua")
	labour.install(def)
	mark("labour")
	dofile(core.get_modpath("living_villages") .. "/production.lua").install(def)
	mark("production")
	-- The leatherworker's cow herd (herd.lua, ticket 11e): leather and beef.
	dofile(core.get_modpath("living_villages") .. "/herd.lua").install(def)
	mark("herd")
	-- The butcher's chickens (coop.lua, ticket 24): feathers for the fletcher.
	dofile(core.get_modpath("living_villages") .. "/coop.lua").install(def)
	mark("coop")
	cleric.install(def)
	mark("cleric")
	woodcutter.install(def)
	mark("woodcutter")
	alchemist.install(def)
	mark("alchemist")
	-- Outside every job above, which it keeps from an unemployed villager with a block to go to.
	-- Mineclonia's own search (acquire_job_site) finds an unemployed villager its job.
	if not game.mineclonia then
		dofile(core.get_modpath("living_villages") .. "/job_seek.lua").install(def, navigation_api, job_roles)
	else
		-- It knows nothing of the chopping block or the alchemist's stand.
		dofile(core.get_modpath("living_villages") .. "/mineclonia_job_seek.lua").install(def, job_roles)
	end
	mark("job_seek")
	-- Outside job_seek, so that a Builder's house keeps its own villager.
	local builder
	-- Asked by activity_override, which is set further down.
	if dofile(core.get_modpath("living_villages") .. "/builder_house.lua").enabled() then
		builder = dofile(core.get_modpath("living_villages") .. "/builder.lua")
		builder.install(def, navigation_api, village_index)
		job_roles.builder = builder
		mark("builder")
	end
	-- Outside every role above, so none of them sees a child with a job (#262).
	dofile(core.get_modpath("living_villages") .. "/child_jobs.lua").install(def)
	mark("child_jobs")
	-- Outside every job module: a villager of a village still being placed waits for staffing.
	village_staffing.install_villager(def, job_roles)
	mark("village_staffing")
	-- One copy of seat.lua, so that its reservations cover both the tavern's
	-- chairs and the church's.
	local seat = dofile(core.get_modpath("living_villages") .. "/seat.lua")
	dofile(core.get_modpath("living_villages") .. "/tavern.lua")(def, meal, seat)
	mark("tavern")
	dofile(core.get_modpath("living_villages") .. "/player_meals.lua").install(meal, seat)
	-- After the tavern, so its seated-guest check sees a pew first.
	local church = dofile(core.get_modpath("living_villages") .. "/church.lua")
	church.install(def, seat, cleric)
	mark("church")
	local bell = dofile(core.get_modpath("living_villages") .. "/bell.lua")
	-- With the economy on, stalls show and sell real surplus (market_stall.lua, ticket 12).
	if dofile(core.get_modpath("living_villages") .. "/economy_clock.lua").enabled() then
		market.use_economy(dofile(core.get_modpath("living_villages") .. "/market_stall.lua"))
	end
	local market_controller = market.new({site = market_site, props = market_props, navigation = navigation_api})
	-- /living_villages_market, for testing the market and labour by hand.
	dofile(core.get_modpath("living_villages") .. "/market_test.lua").install()
	bell.install(def, market_controller, navigation_api)
	mark("bell")
	-- The shepherd's flock (#215) steers VoxeLibre's own sheep and, while the shepherd
	-- grazes it, answers get_activity for it. A farmer out in its field and a fisherman at the water are answered the same way.
	local flock = dofile(core.get_modpath("living_villages") .. "/flock.lua")
	flock.install(def, core.registered_entities["mobs_mc:sheep"], bell, navigation_api)
	mark("flock")
	local trade_trips = dofile(core.get_modpath("living_villages") .. "/trade_trips.lua")
	-- A trade trip first: a farmer on one is not sent back to its field.
	common.activity_override = function(villager, stage)
		return trade_trips.activity_override(villager, stage)
			or flock.activity_override(villager, stage) or farmer.activity_override(villager, stage)
			or fisherman_override(villager, stage) or (builder and builder.activity_override(villager, stage))
			or woodcutter.activity_override(villager, stage) or labour.activity_override(villager, stage)
	end
	dofile(core.get_modpath("living_villages") .. "/well.lua").install(def)
	mark("well")
	-- The morning at the bell (#329), the well's visit at the bell; one of the two a morning.
	dofile(core.get_modpath("living_villages") .. "/bell_hangout.lua").install(def, bell)
	mark("bell_hangout")
	local gossip = dofile(core.get_modpath("living_villages") .. "/gossip.lua")
	gossip.install(def, core.registered_entities["mobs_mc:iron_golem"], core.registered_entities["mobs_mc:villager_zombie"])
	mark("gossip")
	-- With the economy on, the mod's own trade window in place of vanilla's (ticket 14).
	-- Installed after gossip so it decides first on a right-click.
	dofile(core.get_modpath("living_villages") .. "/trade_window.lua").install(def, {
		possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua"),
		gossip = gossip,
		clock = dofile(core.get_modpath("living_villages") .. "/economy_clock.lua"),
		charting = charting,
	})
	-- Taking from a stash in sight of a villager is gossip about the taker.
	dofile(core.get_modpath("living_villages") .. "/theft.lua").install(gossip, def)
	mark("theft")
	-- Donations and alms at the holiday service (alms.lua): good gossip about donors.
	dofile(core.get_modpath("living_villages") .. "/alms.lua").install(def, gossip)
	mark("alms")
	dofile(core.get_modpath("living_villages") .. "/need_bubble.lua").install()
	-- Sounds, particles and a steady shake for the cure, whose vanilla cues are easy to miss.
	if core.registered_entities["mobs_mc:villager_zombie"] then
		dofile(core.get_modpath("living_villages") .. "/cure_feedback.lua").install(core.registered_entities["mobs_mc:villager_zombie"])
	end
	-- After the well and bell, which it only reads; before wander.lua, whose legs it stops.
	local market_news = dofile(core.get_modpath("living_villages") .. "/market_news.lua")
	-- The alchemist overhears every loaded villager's news (ticket 24).
	market_news.install(def)
	mark("market_news")
	local market_exchange = dofile(core.get_modpath("living_villages") .. "/exchange.lua")
	-- Trade trips (trade_trips.lua): its own walks, and porters hired when a conversation ends.
	trade_trips.install(def)
	mark("trade_trips")
	-- Rent to the Builder's bench (rent.lua): billing and its errand, and paid when a
	-- conversation ends, before the trades.
	local rent = dofile(core.get_modpath("living_villages") .. "/rent.lua")
	rent.install(def)
	mark("rent")
	local trade = {exchange = function(members)
		rent.settle(members)
		local made = market_exchange.exchange(members)
		trade_trips.hire(members)
		return made
	end}
	-- A finished conversation is Java's gossip, which can summon a golem (panic.lua).
	local talk_gossip = {exchange = function(members)
		gossip.exchange(members)
		panic.gossiped(members)
	end}
	dofile(core.get_modpath("living_villages") .. "/conversation.lua").install(def, talk_gossip, market_news, trade)
	mark("conversation")
	-- Outermost, so it sees "walk" after everything else has had its say.
	dofile(core.get_modpath("living_villages") .. "/wander.lua")(def)
	mark("wander")
	-- Outermost of all: a fleeing villager skips every other module (panic.lua).
	panic.install(def, gossip)
	mark("panic")
	dofile(core.get_modpath("living_villages") .. "/diagnostic.lua")(def, flock, navigation_api, farmer, gossip, builder)
	mark("diagnostic")
	paths_api = dofile(core.get_modpath("living_villages") .. "/paths.lua")
	paths_api.install(def, path_storage)
	mark("paths")
	dofile(core.get_modpath("living_villages") .. "/floor_guard.lua")(def)
	mark("floor_guard")
	dofile(core.get_modpath("living_villages") .. "/env_touch.lua")(def)
	mark("env_touch")
	-- Out of a tree trunk grown around it before the suffocation check (tree_rescue.lua).
	dofile(core.get_modpath("living_villages") .. "/tree_rescue.lua").install(def)
	mark("tree_rescue")
	-- Off a table or chair it was left standing on (furniture_rescue.lua), whatever an
	-- inner do_custom returns.
	dofile(core.get_modpath("living_villages") .. "/furniture_rescue.lua").install(def)
	mark("furniture_rescue")
	-- Outermost of all, so the economic clock runs whatever an inner do_custom returns.
	dofile(core.get_modpath("living_villages") .. "/economy_clock.lua").install(def)
	mark("economy_clock")
	-- Mineclonia's AI walks through its own gopath and never runs check_gowp, so a call it
	-- makes into the planner above starts a route no one walks (game.lua). Outermost, so
	-- the keeper's and the Builder's wrappers never see one either.
	if game.mineclonia then
		local ours = def.gopath
		def.gopath = function(self, target, arg2, arg3, ...)
			if game.native_gopath(arg2, arg3) then
				return native_gopath(self, target, arg2, arg3, ...)
			end
			return ours(self, target, arg2, arg3, ...)
		end
		-- No check_gowp either: walk this mod's routes from here (follower.lua), and
		-- keep Mineclonia's AI, which runs after do_custom, from taking the villager
		-- off one while it lasts.
		local inner = def.do_custom
		def.do_custom = function(self, dtime, ...)
			-- Mineclonia's claims as the mod reads them, before any module does.
			mineclonia_claims.sync(self)
			mineclonia_village.notice(self, village_index)
			local result = inner(self, dtime, ...)
			if self._villages_follow and self.state == "gowp" then
				follower.follow(self, dtime)
				return false
			end
			-- A guest at its spot in the tavern stands still: Mineclonia's AI walked guests
			-- about among the chairs and up onto the tables (tavern_spot.lua).
			if tavern_spot.still(self) then return false end
			-- So does a villager at its place in church, the cleric by the pulpit above all.
			if church.still(self) then return false end
			-- A walk ended elsewhere (navigation's stop, a seat, the church) leaves
			-- Mineclonia's navigation still bound for its cell.
			follower.end_native(self)
			return result
		end
		-- A villager on one of our roles keeps it: Mineclonia's job search (which takes a
		-- free job block of the villager's profession) stays off it.
		local acquire = def.acquire_job_site
		if acquire then
			def.acquire_job_site = function(self, ...)
				if mineclonia_claims.holds_own_job(self) then return false end
				return acquire(self, ...)
			end
		end
		-- The copies stay off the save (mineclonia_claims.lua).
		local save = def.get_staticdata
		def.get_staticdata = function(self)
			return mineclonia_claims.without_copies(self, save)
		end
	end
	profile.wrap_staticdata(def)
end)

dofile(core.get_modpath("living_villages") .. "/tavern_schematic.lua")
dofile(core.get_modpath("living_villages") .. "/church_schematic.lua")
dofile(core.get_modpath("living_villages") .. "/belltower_schematic.lua")
dofile(core.get_modpath("living_villages") .. "/church_site.lua")
dofile(core.get_modpath("living_villages") .. "/library_schematic.lua")
dofile(core.get_modpath("living_villages") .. "/farm_schematic.lua")
dofile(core.get_modpath("living_villages") .. "/house_schematic.lua")
-- After the furnishers, which edit the stock buildings this swaps for its own.
dofile(core.get_modpath("living_villages") .. "/village_buildings.lua").install(rawget(_G, "settlements"),
	rawget(_G, "mcl_structures"))
dofile(core.get_modpath("living_villages") .. "/builder_house.lua").install(rawget(_G, "settlements"))
-- Load order: after every module that edits a building's schematic (the ones above
-- and belltower_schematic.lua, once it exists): ground_layer builds its variants
-- from whatever mts holds when the first sandy building is placed.
if not dofile(core.get_modpath("living_villages") .. "/ground_layer.lua").install(rawget(_G, "settlements")) then
	core.log("warning", "[living_villages] ground layer not installed: settlements.place_schematics "
		.. "or settlements.schematic_table is missing; sand villages keep dirt under buildings")
end
-- Outside ground_layer: each swaps its own variant in per building and restores what it
-- found, so the two compose whichever wraps the other.
if not dofile(core.get_modpath("living_villages") .. "/loomless_house.lua").install(rawget(_G, "settlements")) then
	core.log("warning", "[living_villages] loomless houses not installed: settlements.place_schematics "
		.. "or settlements.schematic_table is missing; every small house keeps its loom")
end
village_index = dofile(core.get_modpath("living_villages") .. "/village_index.lua")
-- On Mineclonia a village still "pending" gets our buildings placed (step 2b of the design),
-- unless living_villages_mineclonia_buildings is off.
if game.mineclonia and core.settings:get_bool("living_villages_mineclonia_buildings", true) then
	local mineclonia_buildings = dofile(core.get_modpath("living_villages") .. "/mineclonia_buildings.lua")
	local function worn(x, y, z)
		return paths_api ~= nil and paths_api.is_worn(core.hash_node_position({x = x, y = y, z = z}))
	end
	mineclonia_village.on_pending = function(entry) mineclonia_buildings.start(village_index, entry, {worn = worn}) end
	-- Each dofile makes its own copy of mineclonia_village.lua: this one notices villagers.
	mineclonia_village.WANTED = mineclonia_buildings.WANTED
end
-- The cartographer's charts (ticket 38a): sites for explorer maps, found by generating land,
-- with lv_maps installed (an optional mod); without it the cartographer sells no maps.
do
	local maps = rawget(_G, "lv_maps")
	local line = dofile(core.get_modpath("living_villages") .. "/premium.lua").LINES.cartographer
	charting = dofile(core.get_modpath("living_villages") .. "/cartographer_maps.lua").install({
		maps = maps, village_index = village_index, goods = line and line.goods})
	-- Charts this mod kept before lv_maps took them over.
	local old = maps and path_storage:get_string("charting") or ""
	if old ~= "" and maps.adopt(old) then
		path_storage:set_string("charting", "")
		core.log("action", "[living_villages] handed the explorer map charts to lv_maps")
	end
end
-- Outermost, so one batch covers every building of the village.
if not village_staffing.install(rawget(_G, "settlements"), rawget(_G, "mcl_structures"), job_roles, core,
		path_storage) then
	core.log("warning", "[living_villages] new villages are not staffed: settlements.place_schematics "
		.. "or mcl_structures.place_schematic is missing; villagers find their own jobs")
end

-- After church_site.lua: the planner reserves the church itself and replaces its wrapper.
do
	local planner = dofile(core.get_modpath("living_villages") .. "/site_planner.lua")
	local globals = {
		settlements = rawget(_G, "settlements"),
		mcl_vars = rawget(_G, "mcl_vars"),
		max_height_difference = rawget(_G, "max_height_difference"),
		half_map_chunk_size = rawget(_G, "half_map_chunk_size"),
	}
	if planner.install(globals) then planner.register_command(globals) end
	-- Terraform runs on the planner's levelled sites, so it goes in with it.
	local smoothing = dofile(core.get_modpath("living_villages") .. "/village_smoothing.lua")
	smoothing.install(globals)
	-- Public, deliberately small API for mods that prepare their own building sites.
	local api = rawget(_G, "living_villages") or {}
	_G.living_villages = api
	local fragments = dofile(core.get_modpath("living_villages") .. "/village_fragments.lua")
	local boundary = dofile(core.get_modpath("living_villages") .. "/village_boundary.lua")
	local terrain_settlements = rawget(_G, "settlements")
	local terrain_mcl_vars = rawget(_G, "mcl_vars")
	api.terrain = {
		boundary_structure_protection = 1,
		volume = function(plan, schematic_table, options)
			local env = type(options) == "table" and options.env
			local engine = type(env) == "table" and env.engine or core
			return smoothing.volume(plan, schematic_table, options, engine)
		end,
		boundary_volume = boundary.volume,
		smooth_boundary = function(rectangles, ground_y, options)
			local opts = options or {}
			local overrides = type(opts) == "table" and opts.env or {}
			local env = {
				engine = type(overrides) == "table" and overrides.engine or core,
				settlements = type(overrides) == "table" and overrides.settlements or terrain_settlements,
			}
			if type(overrides) == "table" then
				for key, value in pairs(overrides) do env[key] = value end
			end
			local engine = env.engine
			local structure_test = fragments.structure_test(engine)
			env.load_node = env.load_node or (terrain_mcl_vars and function(pos) return terrain_mcl_vars.get_node(pos) end)
			env.scan = env.scan or function(area, ignore_at, conservative)
				return fragments.scan_structures(area, function(name)
					local def = engine.registered_nodes[name]
					local groups = def and def.groups or {}
					return structure_test(name) or (conservative and ((groups.tree or 0) > 0 or (groups.leaves or 0) > 0))
				end, engine, true, ignore_at)
			end
			env.clear_trees = env.clear_trees or function(zone, protected)
				return fragments.clear_trees(zone, nil, engine, protected)
			end
			return boundary.smooth(rectangles, ground_y, opts, env)
		end,
		terraform = function(plan, pr, options)
			local opts = {}
			for key, value in pairs(options or {}) do opts[key] = value end
			opts.no_fallback = true
			local overrides = opts.env or {}
			local env = {
				engine = overrides.engine or core,
				settlements = overrides.settlements or terrain_settlements,
			}
			for key, value in pairs(overrides) do env[key] = value end
			local engine = env.engine
			local structure_test = fragments.structure_test(engine)
			env.load_node = env.load_node or (terrain_mcl_vars and function(pos) return terrain_mcl_vars.get_node(pos) end)
			env.scan = env.scan or function(area)
				return fragments.scan_structures(area, structure_test, engine)
			end
			env.clear_trees = env.clear_trees or function(zone, protected)
				return fragments.clear_trees(zone, nil, engine, protected)
			end
			return smoothing.terraform(plan, pr, env, opts.config, opts)
		end,
		targets = smoothing.targets,
		pads = smoothing.pads,
		structure_test = fragments.structure_test,
	}
end

-- Villages start without VoxeLibre's generated paths (#12): they wobble over
-- the ground and ignore doors. paths.lua wears real ones where villagers walk.
-- build_a_settlement looks settlements.paths up at the call, so replacing it
-- here is enough.
if rawget(_G, "settlements") and settlements.paths
		and not (core.settings and core.settings:get_bool("living_villages_generated_paths", false)) then
	settlements.paths = function() end
end

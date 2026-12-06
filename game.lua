-- Which game the mod runs in (docs/mineclonia-port.md): VoxeLibre, its home, or Mineclonia.
-- Told by Mineclonia's villager base class, which VoxeLibre's mobs_mc does not have, rather
-- than by the game id, so a Mineclonia fork or a renamed install still counts.
--
-- `native_gopath(arg2, arg3)` tells a call to the villager's gopath that Mineclonia's own AI
-- made from one this mod made. Mineclonia calls gopath(target, speed_bonus, animation,
-- tolerance, penalties): a number or nil, then a string or nil. This mod calls
-- gopath(target, callback, prioritised): a callback (a function or an {arrived, lost} table)
-- or prioritised true, always one of the two (navigation.lua's retry passes on what its
-- caller gave). On Mineclonia `init.lua` sends native calls straight to Mineclonia's
-- pathfinder, past this mod's route planner, whose routes Mineclonia never walks: it has
-- no check_gowp.
local core = minetest
local M = {}

function M.detect(mobs)
	if type(mobs) == "table" and mobs.villager_base ~= nil then return "mineclonia" end
	return "voxelibre"
end

M.id = M.detect(rawget(_G, "mobs_mc"))
M.mineclonia = M.id == "mineclonia"

-- Out of work: VoxeLibre's "unemployed", Mineclonia's no profession at all (its nitwit is
-- "nitwit", as VoxeLibre's).
function M.unemployed(self)
	return self._profession == "unemployed" or (M.mineclonia and self._profession == nil)
end

-- A villager that labours (labour.lua) rather than works a job: a nitwit, or one out of work
-- with no job block.
function M.labours(self)
	return self._profession == "nitwit" or (M.unemployed(self) and not self._jobsite)
end

-- The name a node or item goes by in this game: Mineclonia keeps VoxeLibre's names as
-- aliases (mcl_core:tree is mcl_trees:tree_oak), and a node read back from the map has the
-- real name. nil stays nil.
function M.resolve(name)
	local aliases = name and core and core.registered_aliases
	return aliases and aliases[name] or name
end

-- Turn a mob to face along (dx, dz). VoxeLibre's mob_class:turn_in_direction takes the
-- turn smoothly, over `delay`; Mineclonia has none, and its set_yaw takes the yaw the mob
-- faces (its rotate_axis takes off self.rotate), which turns it at once.
function M.turn_toward(self, dx, dz, delay)
	if dx == 0 and dz == 0 then return end
	if self.turn_in_direction then return self:turn_in_direction(dx, dz, delay) end
	if self.set_yaw then return self:set_yaw(-math.atan2(dx, dz)) end
end

-- The speed to hand a mob's set_velocity: VoxeLibre's walk_velocity and run_velocity.
-- Mineclonia's mobs have neither (set_velocity(nil) crashed vm-mc as a shepherd pulled a
-- sheep, 2026-12-06); they walk at movement_speed, and a run is 1.25 of it, a panicking
-- sheep's speed in Minecraft.
function M.walk_speed(self, run)
	if self.walk_velocity then return run and self.run_velocity or self.walk_velocity end
	local speed = self.movement_speed or 1
	return run and speed * 1.25 or speed
end

-- Stop a mob where it stands: VoxeLibre's stand(); Mineclonia's halt_in_tracks, with the
-- stand animation, which is what Mineclonia's own mobs do to stop.
function M.stand(self)
	if self.stand then return self:stand() end
	if self.halt_in_tracks then self:halt_in_tracks() end
	self.state = "stand"
	if self.set_animation then self:set_animation("stand") end
end

-- Add a mob. VoxeLibre's mcl_mobs.spawn; on Mineclonia that call is deprecated and logs an
-- ERROR each time, so the entity is added as it does it, with core.add_entity.
function M.spawn(pos, name)
	if M.mineclonia then return core.add_entity(pos, name) end
	local mobs = rawget(_G, "mcl_mobs")
	return mobs and mobs.spawn and mobs.spawn(pos, name)
end

function M.native_gopath(arg2, arg3)
	local t = type(arg2)
	return t ~= "function" and t ~= "table" and arg3 ~= true
end

return M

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

function M.native_gopath(arg2, arg3)
	local t = type(arg2)
	return t ~= "function" and t ~= "table" and arg3 ~= true
end

return M

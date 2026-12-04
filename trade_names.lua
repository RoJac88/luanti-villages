-- Two trades Mineclonia spells its own way. VoxeLibre and this mod say "weapon_smith" and
-- "tool_smith"; Mineclonia's villagers carry "weaponsmith" and "toolsmith" in `_profession`,
-- and must keep them, since Mineclonia looks its trades and skins up by them. Our tables
-- are keyed by our names, so a Mineclonia smith got no kit, no recipes, no stall goods and
-- no premium trades.
local M = {}

M.OURS = {weaponsmith = "weapon_smith", toolsmith = "tool_smith"}

-- Our name for a trade.
function M.ours(name)
	return M.OURS[name] or name
end

-- Lets a table keyed by our trade names answer to Mineclonia's too. The extra names do not
-- show in pairs(), so a loop over the table sees each trade once.
function M.alias(t)
	return setmetatable(t, {__index = function(_, key)
		local ours = M.OURS[key]
		return ours and rawget(t, ours) or nil
	end})
end

return M

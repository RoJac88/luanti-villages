-- Mineclonia and the professions it does not know.
--
-- Our code gives villagers professions Mineclonia has no entry for: "unemployed" (VoxeLibre's
-- name for none, child_jobs.lua and the roles that resign) and our own roles, "builder",
-- "alchemist" and "woodcutter". Mineclonia's villager looks its profession up in a table of
-- its own and asserts it is there, in its item pickup (every few seconds), in giving up a
-- job site, in loading trades and in loading a
-- save. On the thinkpad world a newborn grown
-- up "unemployed" stopped the server in `should_pick_up` (2026-12-01).
--
-- So each of those methods sees no profession, which is Mineclonia's unemployed, for the
-- length of the call, and the villager keeps ours afterwards unless the call gave it one; and
-- a save carries such a profession under a name of ours, put back once Mineclonia has read it.
--
-- A villager also keeps its profession when it loses its job block. Mineclonia takes the
-- profession of a villager that has never traded with a player (`_xp` 0), which is every
-- one of ours, when its job site goes: destroyed, or given up because its own walk there ran
-- past a minute. On the thinkpad twin (2026-12-06, day 9) the mason quarried at the generator
-- for our production, Mineclonia's walk to its stonecutter timed out, and the mason was left
-- with none. VoxeLibre keeps the profession in both cases, and Mineclonia's own job search
-- takes the freed block back.
local M = {}

-- The methods that look the profession up and assert it is there.
M.METHODS = {"should_pick_up", "relinquish_job_site", "reload_trades", "activate_trades"}

-- Where a save keeps a profession Mineclonia lacks: under its own name, its profession
-- saved as none, so Mineclonia reads the save without looking it up.
M.SAVED_AS = "_villages_profession"

-- Whether Mineclonia has the profession: its trade table holds every profession but the
-- nitwit, which has none.
function M.known(name)
	if name == nil or name == "nitwit" then return true end
	local mobs_mc = rawget(_G, "mobs_mc")
	return mobs_mc ~= nil and mobs_mc.villager_trades ~= nil and mobs_mc.villager_trades[name] ~= nil
end

-- Calls `method` with the villager's profession hidden when Mineclonia does not know it.
local function hidden(method)
	return function(self, ...)
		local profession = self._profession
		if M.known(profession) then return method(self, ...) end
		self._profession = nil
		local results = {method(self, ...)}
		if self._profession == nil then self._profession = profession end
		return unpack(results)
	end
end

-- Install before anything else wraps the villager, so only Mineclonia's own code is
-- wrapped: its on_activate is mob_activate, which reads the save and looks the profession
-- up at once.
function M.install(def)
	for _, name in ipairs(M.METHODS) do
		if def[name] then def[name] = hidden(def[name]) end
	end
	if def.post_relinquish_job_site then
		def.post_relinquish_job_site = function(self)
			local log = rawget(_G, "core") and core.log
			if log then
				log("action", "[living_villages] villager " .. tostring(self._id or "?"):sub(1, 6) .. " ("
					.. tostring(self._profession) .. ") lost its job site and keeps its profession")
			end
		end
	end
	local save, activate = def.get_staticdata, def.on_activate
	if save then
		def.get_staticdata = function(self, ...)
			local profession = self._profession
			if M.known(profession) then return save(self, ...) end
			self._profession, self[M.SAVED_AS] = nil, profession
			local data = save(self, ...)
			self._profession, self[M.SAVED_AS] = profession, nil
			return data
		end
	end
	if activate then
		def.on_activate = function(self, ...)
			local results = {activate(self, ...)}
			local profession = self[M.SAVED_AS]
			if profession ~= nil then
				self[M.SAVED_AS] = nil
				if self._profession == nil then self._profession = profession end
			end
			return unpack(results)
		end
	end
end

return M

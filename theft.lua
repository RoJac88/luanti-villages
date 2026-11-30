-- Taking from a villager's stash (docs/villager-economy-design.md, Possessions, Theft;
-- ticket 9). Nothing is locked: a player may open any chest. But a player who takes
-- from a claimed stash (possessions.lua's `villages_owner` meta) within WITNESS_RADIUS
-- (16) of a villager that can see it, awake, gives that villager `minor_negative`
-- gossip about the player (gossip.lua), as a hit does, which the villager then passes
-- on in conversation. One theft per witness and player counts once in COOLDOWN seconds,
-- so emptying a chest stack by stack is one theft, not a dozen.
--
-- What was taken is written in the chest's meta (`villages_missing`). The owner finds
-- it when it next looks, once a minute (its own do_custom wrapper here), and logs the loss;
-- its ledger already counts the stash, so whatever it needed of what went missing it
-- now needs more, and says so in market news (market_news.lua).
--
-- Chests' on_metadata_inventory_take (mcl_chests/api.lua, which only logs) is wrapped,
-- for every chest node a stash can be. Off with the economy.
--
-- Taking a villager's bed is theft too, economy or not: a player who sets its respawn
-- point on a bed a villager holds (mcl_spawn clears the villager's claim, and
-- navigation.lua sends the villager off it) gives the owner `minor_negative` gossip,
-- and every awake villager in sight as for a stash. An owner not loaded then hears of
-- it when it next is (until a restart).
local core = minetest
local clock = dofile(core.get_modpath("living_villages") .. "/economy_clock.lua")
local stock = dofile(core.get_modpath("living_villages") .. "/farm_stock.lua")
local possessions = dofile(core.get_modpath("living_villages") .. "/possessions.lua")

local WITNESS_RADIUS = 16
local EYE = 1.5
local COOLDOWN = 60
local VILLAGER = "mobs_mc:villager"
local MISSING = "villages_missing"

local M = {WITNESS_RADIUS = WITNESS_RADIUS, COOLDOWN = COOLDOWN, MISSING = MISSING}

local noted = {}

local function sees(a, b)
	if not core.line_of_sight then return true end
	return core.line_of_sight({x = a.x, y = a.y + EYE, z = a.z}, {x = b.x, y = b.y + EYE, z = b.z}) ~= false
end

local function add_missing(pos, name, count)
	local meta = core.get_meta(pos)
	local missing = core.deserialize(meta:get_string(MISSING)) or {}
	missing[name] = (missing[name] or 0) + count
	meta:set_string(MISSING, core.serialize(missing))
end

-- Awake villagers within WITNESS_RADIUS of `seen_from` that see it note `minor_negative`
-- gossip about the player `name`, once in COOLDOWN each; `except` (an _id) is left out.
local function witness(gossip, name, seen_from, except)
	local now = core.get_gametime()
	local witnesses = {}
	for _, object in ipairs(core.get_objects_inside_radius(seen_from, WITNESS_RADIUS)) do
		local villager = object:get_luaentity()
		local at = villager and villager.name == VILLAGER and not villager._villages_sleeping and object:get_pos()
		if at and villager._id ~= except and sees(at, seen_from) then
			local key = tostring(villager._id) .. "|" .. name
			if not noted[key] or now - noted[key] >= COOLDOWN then
				noted[key] = now
				gossip.add(villager, name, "minor_negative")
				witnesses[#witnesses + 1] = villager
			end
		end
	end
	return witnesses
end

-- A player took `stack` from the chest at pos. Returns the witnesses who noted it.
function M.taken(gossip, pos, stack, player)
	if not clock.enabled() or not player or not player.is_player or not player:is_player() then return {} end
	local owner = core.get_meta(pos):get_string(possessions.OWNER)
	if owner == "" or stack:is_empty() then return {} end
	add_missing(pos, stack:get_name(), stack:get_count())
	local name = player:get_player_name()
	local witnesses = witness(gossip, name, player:get_pos() or pos)
	core.log("action", string.format("[living_villages] theft: %s took %d %s from %s's stash at %s, seen by %d",
		name, stack:get_count(), stack:get_name(), owner:sub(1, 6), core.pos_to_string(pos), #witnesses))
	return witnesses
end

-- What has gone from the villager's stash since it last looked, cleared as it reads.
function M.discover(self)
	local stash = self._villages_stash
	if not stash or core.get_meta(stash):get_string(possessions.OWNER) ~= self._id then return nil end
	local found
	for _, half in ipairs(possessions.halves(stash)) do
		local meta = core.get_meta(half)
		local missing = core.deserialize(meta:get_string(MISSING))
		if missing then
			meta:set_string(MISSING, "")
			found = found or {}
			for item, count in pairs(missing) do found[item] = (found[item] or 0) + count end
		end
	end
	if found then
		local parts = {}
		for item, count in pairs(found) do parts[#parts + 1] = count .. " " .. item end
		table.sort(parts)
		core.log("action", string.format("[living_villages] villager %s found %s gone from its stash",
			tostring(self._id):sub(1, 6), table.concat(parts, ", ")))
	end
	return found
end

-- Bed owners robbed while not loaded: villager _id to the thieves' names.
local robbed = {}
-- How far the owner of a taken bed is looked for among loaded villagers.
local OWNER_SEARCH = 128

-- A player made the bed whose bottom is at `bottom`, held by the villager `owner`
-- (an _id), its respawn point. Returns the witnesses who noted it.
function M.bed_taken(gossip, bottom, owner, player)
	local name = player:get_player_name()
	local victim
	for _, object in ipairs(core.get_objects_inside_radius(bottom, OWNER_SEARCH)) do
		local villager = object:get_luaentity()
		if villager and villager.name == VILLAGER and villager._id == owner then victim = villager end
	end
	if victim then
		gossip.add(victim, name, "minor_negative")
	else
		robbed[owner] = robbed[owner] or {}
		table.insert(robbed[owner], name)
	end
	local witnesses = witness(gossip, name, player:get_pos() or bottom, owner)
	core.log("action", string.format("[living_villages] theft: %s took %s's bed at %s, seen by %d",
		name, owner:sub(1, 6), core.pos_to_string(bottom), #witnesses))
	return witnesses
end

-- The owner, loaded again, hears its bed was taken.
function M.hear_robbed(gossip, self)
	local thieves = self._id and robbed[self._id]
	if not thieves then return end
	robbed[self._id] = nil
	for _, name in ipairs(thieves) do gossip.add(self, name, "minor_negative") end
end

-- Wraps mcl_spawn.set_player_spawn_pos: a bed respawn point set on a bed a villager
-- holds is theft. The owner is read before mcl_spawn clears it.
local function install_bed_theft(gossip)
	if not (mcl_spawn and mcl_spawn.set_player_spawn_pos and mcl_beds and mcl_beds.get_bed_bottom) then return end
	local original = mcl_spawn.set_player_spawn_pos
	mcl_spawn.set_player_spawn_pos = function(player, pos, on_bed, ...)
		local bottom = on_bed and pos and player and player.is_player and player:is_player()
			and mcl_beds.get_bed_bottom(pos)
		local owner = bottom and core.get_meta(bottom):get_string("villager") or ""
		local result = original(player, pos, on_bed, ...)
		-- Only once the claim really passed to the player.
		if owner ~= "" and core.get_meta(pos):get_string("player") == player:get_player_name() then
			M.bed_taken(gossip, bottom, owner, player)
		end
		return result
	end
end

function M.install(gossip, def)
	install_bed_theft(gossip)
	local original_robbed_custom = def.do_custom
	def.do_custom = function(self, dtime)
		if next(robbed) then M.hear_robbed(gossip, self) end
		return original_robbed_custom(self, dtime)
	end
	if not clock.enabled() then return end
	for _, node in ipairs(stock.CHEST_NODES) do
		local registered = core.registered_nodes[node]
		if registered then
			local original = registered.on_metadata_inventory_take
			core.override_item(node, {
				on_metadata_inventory_take = function(pos, listname, index, stack, player)
					if original then original(pos, listname, index, stack, player) end
					M.taken(gossip, pos, stack, player)
				end,
			})
		end
	end
	local original_custom = def.do_custom
	local next_look = setmetatable({}, {__mode = "k"})
	def.do_custom = function(self, dtime)
		local now = core.get_gametime()
		if not self.child and now >= (next_look[self] or 0) then
			next_look[self] = now + possessions.CLAIM_SECONDS
			M.discover(self)
		end
		return original_custom(self, dtime)
	end
end

return M

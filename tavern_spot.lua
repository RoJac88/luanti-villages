-- A place to stand at the tavern for a guest with no chair.
--
-- A guest that does not sit (the chairs taken, or it would not be served) stood wherever it
-- arrived, within tavern.lua's ARRIVE_DISTANCE of the jukebox, which is in the dining room.
-- On Mineclonia its AI then walked it about among the chairs and tables, and a villager steps
-- up 0.6: onto a chair's seat (0.5), and from the seat onto the table beside it. On the
-- thinkpad world (2026-12-01) furniture_rescue.lua stepped guests off tables and chairs 53
-- times over two dinners, and each climbed back.
--
-- So it takes a spot: the nearest cell to it, within RADIUS of the jukebox, at its level or one
-- below, that a villager can stand in, not on furniture, with no chair or table on any side,
-- and no other guest's; with none such, any not on furniture. It walks there and stands still
-- (`_villages_tavern_still`, which on Mineclonia keeps its AI off the guest, init.lua). A spot
-- is held HOLD_SECONDS and renewed each tick, so one left by a guest that went away frees
-- itself.
local core = minetest
local common = dofile(core.get_modpath("living_villages") .. "/common.lua")

local M = {}

M.RADIUS = 5
M.HOLD_SECONDS = 10
-- At the spot: this near its centre, horizontally.
M.REACH = 0.6
-- A spot it could not walk to is passed over for this long.
local SKIP_SECONDS = 60
local FURNITURE = {"chair", "table"}
local SIDES = {{x = 1, z = 0}, {x = -1, z = 0}, {x = 0, z = 1}, {x = 0, z = -1}}

local held = {}

local function key(pos)
	return pos.x .. "," .. pos.y .. "," .. pos.z
end

local function now()
	return core.get_gametime()
end

local function furniture(pos)
	local node = core.get_node_or_nil(pos)
	if not node then return false end
	for _, group in ipairs(FURNITURE) do
		if core.get_item_group(node.name, group) > 0 then return true end
	end
	return false
end

local function held_by_other(cell, id)
	local hold = held[key(cell)]
	return hold ~= nil and hold.id ~= id and hold.until_time >= now()
end

-- Whether a guest may stand at `cell`: 2 clear of furniture, 1 only not on it, nil not at all.
function M.kind(cell)
	if not common.is_standing_space(cell, true) then return nil end
	if furniture({x = cell.x, y = cell.y - 1, z = cell.z}) then return nil end
	for _, side in ipairs(SIDES) do
		if furniture({x = cell.x + side.x, y = cell.y, z = cell.z + side.z}) then return 1 end
	end
	return 2
end

-- The spot for guest `id` at `from` by the jukebox, or nil.
function M.pick(jukebox, id, from, skipped)
	local best = {}
	for x = jukebox.x - M.RADIUS, jukebox.x + M.RADIUS do
		for z = jukebox.z - M.RADIUS, jukebox.z + M.RADIUS do
			-- Its level or one down, never up: not on the jukebox, a counter or a chest.
			for y = jukebox.y - 1, jukebox.y do
				local cell = {x = x, y = y, z = z}
				local kind = (x - jukebox.x) ^ 2 + (z - jukebox.z) ^ 2 <= M.RADIUS * M.RADIUS
					and not held_by_other(cell, id) and not (skipped and skipped[key(cell)])
					and M.kind(cell)
				if kind then
					local d = (x - from.x) ^ 2 + (y - from.y) ^ 2 + (z - from.z) ^ 2
					local b = best[kind]
					if not b or d < b.d or (d == b.d and key(cell) < key(b.cell)) then best[kind] = {cell = cell, d = d} end
				end
			end
		end
	end
	local found = best[2] or best[1]
	return found and found.cell or nil
end

function M.release(self)
	local spot = self._villages_tavern_spot
	if spot then
		local hold = held[key(spot)]
		if hold and hold.id == self._id then held[key(spot)] = nil end
	end
	self._villages_tavern_spot, self._villages_tavern_still = nil, nil
end

local function halt(self)
	if self.cancel_navigation then self:cancel_navigation() end
	if self.halt_in_tracks then self:halt_in_tracks() end
end

-- Each tick a guest with no chair spends at the tavern. Returns true while it walks to its
-- spot, false once there (it stands still) or with none to go to.
function M.stand(self, jukebox)
	local pos = self.object:get_pos()
	if not pos or not self._id then return false end
	local spot = self._villages_tavern_spot
	if spot and (held_by_other(spot, self._id) or not M.kind(spot)) then
		M.release(self)
		spot = nil
	end
	if not spot then
		local skipped = self._villages_tavern_spot_skipped
		if skipped then
			local live = {}
			for k, until_time in pairs(skipped) do if until_time > now() then live[k] = until_time end end
			skipped = next(live) and live or nil
			self._villages_tavern_spot_skipped = skipped
		end
		spot = M.pick(jukebox, self._id, vector.round(pos), skipped)
		if not spot then return false end
		self._villages_tavern_spot = spot
	end
	held[key(spot)] = {id = self._id, until_time = now() + M.HOLD_SECONDS}
	local dx, dz = spot.x - pos.x, spot.z - pos.z
	if dx * dx + dz * dz <= M.REACH * M.REACH and math.abs(math.floor(pos.y + 0.5) - spot.y) <= 1 then
		if not self._villages_tavern_still then halt(self) end
		self._villages_tavern_still = true
		return false
	end
	self._villages_tavern_still = nil
	if self.state ~= "gowp" and not self:gopath(spot, function() end, true) then
		self._villages_tavern_spot_skipped = self._villages_tavern_spot_skipped or {}
		self._villages_tavern_spot_skipped[key(spot)] = now() + SKIP_SECONDS
		M.release(self)
		return false
	end
	return true
end

-- On Mineclonia, whether its AI stays off the guest this tick: standing at its spot.
function M.still(self)
	return self._villages_tavern_still == true and self._villages_tavern_target ~= nil
end

M.held = held
return M

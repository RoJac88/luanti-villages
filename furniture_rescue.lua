-- A villager left standing on a table or a chair steps down off it.
--
-- On the thinkpad Mineclonia world (2026-12-01) farmer a2307f stood on a tavern table for a
-- whole day after a dinner, among chairs and other tables, with a route to walk and never a
-- step taken: Mineclonia's navigation finds no way down, and it starved carrying 12 loaves.
-- How it got up is likely Mineclonia's jump (8.4, against VoxeLibre's 5.3), which clears a
-- table; nothing in this mod sends a villager onto one, and a dinner guest sits pinned to its
-- chair's seat (seat.lua), not on top of it.
--
-- So a villager, not attached or seated, whose floor is a table or a chair for REST seconds
-- in a row is moved to the nearest cell it can stand in whose floor is not furniture: a level
-- down first, where the room's floor is, then its own level, nearest ring first, out to
-- RINGS. With none it is left where it is. One only crossing a table is off it well before
-- REST.
local core = minetest
local cells = dofile(core.get_modpath("living_villages") .. "/cells.lua")

local M = {}

M.REST = 5
M.RINGS = 3
local CHECK_EVERY = 1
local FURNITURE = {"table", "chair"}

-- Where mcl_mobs samples the feet: the collision box's base plus a quarter node.
local FEET_OFFSET = 0.01 + 0.25
-- An entity standing on a floor at feet - 1 sits this far under its feet node's centre.
local STAND_OFFSET = 0.49

local function round(value)
	return math.floor(value + 0.5)
end

-- Cells round it, nearest first: a level down, then its own level.
local OFFSETS = {}
for ring = 1, M.RINGS do
	for _, dy in ipairs({-1, 0}) do
		local level = {}
		for dx = -ring, ring do
			for dz = -ring, ring do
				if math.max(math.abs(dx), math.abs(dz)) == ring then
					level[#level + 1] = {x = dx, y = dy, z = dz, d = dx * dx + dz * dz}
				end
			end
		end
		table.sort(level, function(a, b)
			if a.d ~= b.d then return a.d < b.d end
			if a.x ~= b.x then return a.x < b.x end
			return a.z < b.z
		end)
		for _, o in ipairs(level) do OFFSETS[#OFFSETS + 1] = o end
	end
end

-- The furniture node at `pos`, or nil.
local function furniture_at(pos)
	local node = core.get_node_or_nil(pos)
	if not node then return nil end
	for _, group in ipairs(FURNITURE) do
		if core.get_item_group(node.name, group) > 0 then return node.name end
	end
	return nil
end

-- The table or chair it stands on, or nil.
function M.on_furniture(pos)
	local feet = round(pos.y + FEET_OFFSET)
	return furniture_at({x = round(pos.x), y = feet - 1, z = round(pos.z)})
end

-- The nearest position off furniture it can stand in, or nil.
function M.step_down(pos)
	local x, z, feet = round(pos.x), round(pos.z), round(pos.y + FEET_OFFSET)
	for _, o in ipairs(OFFSETS) do
		local at = {x = x + o.x, y = feet + o.y - STAND_OFFSET, z = z + o.z}
		if cells.has_standing_space(at) and not furniture_at({x = at.x, y = feet + o.y - 1, z = at.z}) then
			return at
		end
	end
	return nil
end

-- Not saved: a villager reloaded on a table waits REST again.
local state = setmetatable({}, {__mode = "k"})

-- Counts the time it has stood on furniture and steps it down after REST; true if moved.
function M.check(self, dtime)
	local s = state[self]
	if not s then s = {wait = 0, rest = 0} state[self] = s end
	s.wait = s.wait + (dtime or 0)
	if s.wait < CHECK_EVERY then return false end
	local elapsed = s.wait
	s.wait = 0
	local object = self.object
	local pos = object and object:get_pos()
	local furniture = pos and M.on_furniture(pos)
	-- A seated guest is pinned to its chair by seat.lua, which also stands it up.
	if not furniture or self._villages_seated or object:get_attach() then s.rest = 0 return false end
	s.rest = s.rest + elapsed
	if s.rest < M.REST then return false end
	local to = M.step_down(pos)
	if not to then return false end
	s.rest = 0
	object:set_pos(to)
	object:set_velocity({x = 0, y = 0, z = 0})
	core.log("action", string.format("[living_villages] villager %s stood on %s at (%.1f,%.1f,%.1f); stepped down to (%d,%d,%d)",
		tostring(self._id), furniture, pos.x, pos.y, pos.z, to.x, round(to.y), to.z))
	return true
end

function M.install(def)
	local inner = def.do_custom
	def.do_custom = function(self, dtime, ...)
		M.check(self, dtime)
		if inner then return inner(self, dtime, ...) end
	end
end

return M

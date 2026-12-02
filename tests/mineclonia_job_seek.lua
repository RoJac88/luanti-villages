-- Run with: lua tests/mineclonia_job_seek.lua
-- On Mineclonia a villager out of work walks to the nearest free chopping block or
-- alchemist's stand and claims it; one it cannot reach is passed over.
local nodes, metas, now = {}, {}, 100
local function key(p) return p.x .. "," .. p.y .. "," .. p.z end
vector = {distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end}
minetest = {
	get_modpath = function() return "." end,
	get_gametime = function() return now end,
	get_node_or_nil = function(p) return nodes[key(p)] and {name = nodes[key(p)]} or nil end,
	get_meta = function(p)
		local k = key(p)
		metas[k] = metas[k] or {}
		return {get_string = function(_, f) return metas[k][f] or "" end, set_string = function(_, f, v) metas[k][f] = v end}
	end,
	find_nodes_in_area = function(_, _, names)
		local found = {}
		for k, name in pairs(nodes) do
			for _, wanted in ipairs(names) do
				if name == wanted then
					local x, y, z = k:match("(-?%d+),(-?%d+),(-?%d+)")
					found[#found + 1] = {x = tonumber(x), y = tonumber(y), z = tonumber(z)}
				end
			end
		end
		return found
	end,
	get_item_group = function() return 0 end,
}
-- common.lua: a box round the bed, and work time always.
local real_dofile = dofile
dofile = function(path)
	if path:find("common.lua$") then
		return {farm_job_box = function(p) return p, p end, is_work_time = function() return true end,
			schedule_stage = function() return "work" end, is_workstation_node = function() return false end,
			workstation_profession = function() return nil end, workstation_search_nodes = function() return {} end}
	end
	return real_dofile(path)
end
mobs_mc = {villager_base = {}}
local seek = dofile("mineclonia_job_seek.lua")
dofile = real_dofile
mobs_mc = nil

local claimed = {}
local roles = {
	woodcutter = {BLOCK = "living_villages:chopping_block", employ = function(self, pos)
		minetest.get_meta(pos):set_string("villager", self._id)
		self._jobsite, self._profession = pos, "nitwit"
		claimed[#claimed + 1] = {"chopping", self._id}
		return true
	end},
	alchemist = {BLOCK = "living_villages:alchemy_stand", employ = function(self, pos)
		minetest.get_meta(pos):set_string("villager", self._id)
		self._jobsite, self._profession = pos, "cleric"
		claimed[#claimed + 1] = {"alchemy", self._id}
		return true
	end},
}
local far, near = {x = 30, y = 0, z = 0}, {x = 10, y = 0, z = 0}
nodes[key(far)], nodes[key(near)] = "living_villages:chopping_block", "living_villages:alchemy_stand"

-- Mineclonia's out of work: no profession. It walks to the nearer one, the stand.
local pos = {x = 0, y = 0, z = 0}
local walked, arrive
local v = {_id = "v", _bed = {x = 0, y = 0, z = 0}, object = {get_pos = function() return pos end},
	gopath = function(_, target, callback) walked, arrive = target, callback return true end}
local def = {do_custom = function() return true end}
seek.install(def, roles)
def.do_custom(v, 0.1)
assert(walked and key(walked) == key(near), "the nearest block")
assert(#claimed == 0, "not claimed before it gets there")
-- Not again before SCAN_SECONDS.
walked = nil
def.do_custom(v, 0.1)
assert(walked == nil)
-- On arrival it is the alchemist.
pos = {x = 9, y = 0, z = 0}
arrive(v)
assert(claimed[1][1] == "alchemy" and v._profession == "cleric" and metas[key(near)].villager == "v")
-- Employed now: it looks no more.
now = now + 100
def.do_custom(v, 0.1)
assert(walked == nil, "has a job")

-- One that cannot walk there passes it over, and is not after it again for a while.
local w = {_id = "w", _bed = {x = 0, y = 0, z = 0}, object = {get_pos = function() return {x = 0, y = 0, z = 0} end},
	gopath = function(self, target) self.tried = target return false end}
def.do_custom(w, 0.1)
assert(w.tried and key(w.tried) == key(far))
w.tried = nil
now = now + seek.SCAN_SECONDS + 1
def.do_custom(w, 0.1)
assert(w.tried == nil, "skipped while unreachable")
now = now + seek.UNREACHABLE_SECONDS
def.do_custom(w, 0.1)
assert(w.tried and key(w.tried) == key(far), "tried again later")

-- One beside a block claims it at once; one with a profession never looks.
local x = {_id = "x", _bed = far, object = {get_pos = function() return {x = 31, y = 0, z = 0} end},
	gopath = function() error("no walk needed") end}
now = now + 100
def.do_custom(x, 0.1)
assert(claimed[2][1] == "chopping" and claimed[2][2] == "x")
local farmer = {_id = "f", _profession = "farmer", _bed = far, object = {get_pos = function() return far end},
	gopath = function() error("employed") end}
def.do_custom(farmer, 0.1)

print("mineclonia_job_seek: ok")

-- On Mineclonia, a villager out of work takes a free chopping block or alchemist's stand
-- near its bed. job_seek.lua does this on VoxeLibre and is not installed here: Mineclonia's
-- own job search (acquire_job_site) finds its workstations, but knows nothing of these
-- two blocks, so no one would ever take one. The keeper, the cleric and the Builder look
-- for their own blocks themselves.
--
-- Every SCAN_SECONDS through its working hours (or free time) an eligible villager
-- (job_blocks.eligible) looks for the nearest free one, walks there and claims it on
-- arrival (job_blocks.claim). A block it could not walk to is passed over for a while.
local core = minetest
local common = dofile(core.get_modpath("living_villages") .. "/common.lua")
local job_blocks = dofile(core.get_modpath("living_villages") .. "/job_blocks.lua")

local M = {}

M.SCAN_SECONDS = 15
M.UNREACHABLE_SECONDS = 300
-- Close enough to claim: beside the block, as a planned approach ends.
M.REACH = 2.5

-- Per villager, kept out of the save: {next = gametime, skip = {key = until}}.
local searches = setmetatable({}, {__mode = "k"})

local function key(pos)
	return pos.x .. "," .. pos.y .. "," .. pos.z
end

-- The block names it looks for: the woodcutter's and the alchemist's, those installed.
function M.names(roles)
	local names = {}
	if roles.woodcutter then names[#names + 1] = roles.woodcutter.BLOCK end
	if roles.alchemist then names[#names + 1] = roles.alchemist.BLOCK end
	return names
end

-- The free block nearest its bed (or where it stands) it has not lately failed to reach.
function M.sought(self, roles, search, now)
	local from = self._bed or (self.object and self.object:get_pos())
	if not from then return nil end
	local names = M.names(roles)
	if #names == 0 then return nil end
	local minp, maxp = common.farm_job_box(from)
	local sites = core.find_nodes_in_area(minp, maxp, names)
	return job_blocks.nearest_free(from, sites, roles, function(site)
		return (search.skip[key(site)] or 0) > now
	end)
end

local function claim_at(entity, site, roles)
	local here = entity.object and entity.object:get_pos()
	if here and vector.distance(here, site) <= M.REACH + 0.5 then job_blocks.claim(entity, site, roles) end
end

function M.step(self, roles, now)
	local search = searches[self]
	if not search then
		search = {skip = {}}
		searches[self] = search
	end
	if now < (search.next or 0) then return end
	search.next = now + M.SCAN_SECONDS
	local site = M.sought(self, roles, search, now)
	if not site then return end
	local pos = self.object:get_pos()
	if pos and vector.distance(pos, site) <= M.REACH then
		job_blocks.claim(self, site, roles)
		return
	end
	local started = self:gopath(site, function(entity) claim_at(entity, site, roles) end, true)
	if started == false then
		search.skip[key(site)] = now + M.UNREACHABLE_SECONDS
		-- navigation.lua's failure backoff is per trip kind, not per target.
		self._villages_job_search_route = nil
	end
end

function M.install(def, roles)
	local original_custom = def.do_custom
	def.do_custom = function(self, dtime)
		local result = original_custom(self, dtime)
		if result == false or self.following or self.state == "gowp" or not job_blocks.eligible(self) then
			return result
		end
		if common.is_work_time(self) or common.schedule_stage(nil, self) == "free" then
			M.step(self, roles, core.get_gametime())
		end
		return result
	end
end

return M

-- Run with: lua tests/chest_roles.lua
-- A chest is a job stash or a personal stash by what is nearest it (ticket 50).
local support = dofile("tests/support/farm_world.lua")
local world = support.new()
local roles = dofile("chest_roles.lua")

local bench, bed = {x = 0, y = 0, z = 0}, {x = 6, y = 0, z = 0}
world.set(bench, "living_villages:builder_block")
world.set(bed, "mcl_beds:bed_blue_bottom")

-- Nearer the bench: the Builder's. Nearer the bed: personal. A tie goes to the job.
support.chest(world, {x = 2, y = 0, z = 0})
support.chest(world, {x = 5, y = 0, z = 0})
support.chest(world, {x = 3, y = 0, z = 0})
assert(roles.of({x = 2, y = 0, z = 0}).kind == "job")
assert(roles.of({x = 5, y = 0, z = 0}).kind == "personal")
assert(roles.of({x = 3, y = 0, z = 0}).kind == "job", "a tie")
assert(not roles.is_food({x = 2, y = 0, z = 0}), "a workshop holds no food")

-- Out of reach of both: nobody's.
support.chest(world, {x = 0, y = 0, z = 20})
assert(roles.of({x = 0, y = 0, z = 20}) == nil)

-- A double chest is judged whole, by its half nearer either.
support.chest(world, {x = 3, y = 0, z = 9}, "mcl_chests:chest_left")
support.chest(world, {x = 4, y = 0, z = 9}, "mcl_chests:chest_right")
world.set({x = 4, y = 0, z = 12}, "mcl_composters:composter_3")
local role = roles.of({x = 3, y = 0, z = 9})
assert(role.kind == "job" and role.name == "mcl_composters:composter_3")
assert(roles.is_food({x = 3, y = 0, z = 9}))

-- Labels: the job stash names its worker by the block's claim, both halves alike; a claim
-- left from a personal stash is let go.
world.meta({x = 4, y = 0, z = 9}).fields.villages_owner = "ann"
world.meta({x = 4, y = 0, z = 12}).fields.villager = "84ebb7aa"
roles.label_job({x = 3, y = 0, z = 9})
for _, x in ipairs({3, 4}) do
	local fields = world.meta({x = x, y = 0, z = 9}).fields
	assert(fields.infotext == "Job stash of the farmer 84ebb7 (farm)", fields.infotext)
	assert((fields.villages_owner or "") == "")
end
roles.label_job({x = 2, y = 0, z = 0})
assert(world.meta({x = 2, y = 0, z = 0}).fields.infotext == "Job stash of the workshop (no Builder)")
assert(roles.personal_label("cleric", "da0229ff") == "Personal stash of the cleric da0229")

-- The bench's own chests, nearest first: not the bed's, not the farm's.
local own = roles.job_chests(bench)
assert(#own == 2 and own[1].x == 2 and own[2].x == 3)

-- A barrel is a job stash of its own, whatever is near: the fisherman's job block.
local barrel = {x = 5, y = 0, z = 1}
world.set(barrel, "mcl_barrels:barrel_closed")
role = roles.of(barrel)
assert(role.kind == "job" and role.job.x == 5 and role.job.z == 1)
world.meta(barrel).fields.villager = "f15e00aa"
roles.label_job(barrel)
assert(world.meta(barrel).fields.infotext == "Job stash of the fisherman f15e00 (fishing barrel)")

print("chest_roles: ok")

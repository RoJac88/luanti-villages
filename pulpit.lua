-- The church's pulpit (#21). A church needs a centrepiece villagers can
-- recognise, but the stock one is a brewing stand, the cleric's jobsite, and the
-- natural one, the lectern, is the librarian's. This is a lectern in everything
-- but name and jobsite, so librarians ignore it. Registered at load time, not
-- from register_on_mods_loaded: register_node checks the current mod name.
local core = minetest

local lectern = core.registered_nodes["mcl_lectern:lectern"]
if not lectern then
	core.log("warning", "[living_villages] mcl_lectern:lectern is missing; the pulpit was not registered")
	return
end

local pulpit = table.copy(lectern)
for _, field in ipairs({"name", "mod_origin", "type"}) do pulpit[field] = nil end
pulpit.description = "Pulpit"
pulpit._tt_help = "Marks a church for villagers"
pulpit._doc_items_longdesc = "A pulpit stands in a church, where villagers gather to listen. Unlike a lectern, it is not a jobsite for librarians."
pulpit._doc_items_usagehelp = nil
pulpit.tiles = {"living_villages_pulpit.png"}
pulpit.drops = "living_villages:pulpit"
-- Mineclonia makes every node in group:lectern a librarian's jobsite, and a librarian took
-- the church's pulpit (thinkpad world, 2026-12-02): the pulpit is in no such group.
pulpit.groups.lectern = nil
core.register_node("living_villages:pulpit", pulpit)

-- A pulpit placed while it was still in the group may carry a librarian's point of interest
-- (mcl_villages), which Mineclonia only checks near a player: dropped as the pulpit loads, so
-- the librarian holding it gives it up (its validate_job_sites finds no POI). The same for the
-- alchemist's stand, once a cleric's (alchemy_stand.lua).
core.register_lbm({
	name = "living_villages:own_blocks_no_poi",
	nodenames = {"living_villages:pulpit", "living_villages:alchemy_stand"},
	run_at_every_load = true,
	action = function(pos)
		local villages = rawget(_G, "mcl_villages")
		local poi = villages and villages.get_poi and villages.get_poi(pos)
		if not poi then return end
		villages.remove_poi(poi.id)
		core.log("action", string.format("[living_villages] the %s at %s is no %s",
			core.get_node(pos).name, core.pos_to_string(pos), tostring(poi.data)))
	end,
})

core.register_craft({
	type = "shapeless",
	output = "living_villages:pulpit",
	recipe = {"mcl_lectern:lectern", "mcl_wool:purple_carpet"},
})

core.register_craft({
	type = "fuel",
	recipe = "living_villages:pulpit",
	burntime = 15,
})

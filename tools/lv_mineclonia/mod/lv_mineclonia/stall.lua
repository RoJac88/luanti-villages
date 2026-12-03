-- run.sh --scenario stall: a market stall (market_site.lua, market_props.lua) found, put up and
-- packed away on Mineclonia's flat world, with Mineclonia's own tables and item frames. PASS
-- when both frames show their item and packing leaves air
-- with no dropped items or display entities.
local core = minetest
local modpath = core.get_modpath("living_villages")
local site = dofile(modpath .. "/market_site.lua")
local props = dofile(modpath .. "/market_props.lua").new({
	site = site, storage = core.get_mod_storage(), resolve = dofile(modpath .. "/game.lua").resolve,
	validate_session = function() return true end,
})
local out = io.open(core.get_worldpath() .. "/mineclonia.log", "w")
local CENTER = vector.new(0, 9, 0)

local function finish(text)
	out:write(text, "\n")
	out:close()
	core.request_shutdown()
end

local function entities(layout)
	local shown, dropped = 0, 0
	for _, frame in ipairs(layout.frames) do
		for _, object in ipairs(core.get_objects_inside_radius(frame, 1.4)) do
			local entity = object:get_luaentity()
			if entity and entity.name == "__builtin:item" then dropped = dropped + 1 end
			if entity and entity.name == "mcl_itemframes:item"
				and vector.distance(object:get_pos(), frame) < 0.6 then shown = shown + 1 end
		end
	end
	return shown, dropped
end

local function run()
	local search = site.begin_search(CENTER, "tester", {})
	local status, reservation
	repeat status, reservation = site.step_search(search) until status ~= "pending"
	if status ~= "found" then return finish("FAIL no stall site: " .. site.reasons(search)) end
	local layout = reservation.layout
	out:write("site at ", core.pos_to_string(layout.first), "\n")
	local stall, failure = props.setup(layout, "tester", core.get_day_count(),
		{"mcl_core:apple", "mcl_farming:bread"}, reservation)
	if not stall then return finish("FAIL setup: " .. tostring(failure)) end
	local shown = entities(layout)
	for i, frame in ipairs(layout.frames) do
		out:write(string.format("frame %d %s on %s\n", i, core.get_node(frame).name,
			core.get_node(layout.tables[i]).name))
	end
	if shown ~= 2 then return finish("FAIL frames showing an item: " .. shown) end
	local cleaned = props.cleanup(stall)
	core.after(1, function()
		local left, dropped = entities(layout)
		for i = 1, 2 do
			for _, p in ipairs({layout.tables[i], layout.frames[i]}) do
				if core.get_node(p).name ~= "air" then return finish("FAIL left " .. core.get_node(p).name) end
			end
		end
		if not cleaned or left ~= 0 or dropped ~= 0 then
			return finish(string.format("FAIL packing: cleaned %s, %d displays and %d items left",
				tostring(cleaned), left, dropped))
		end
		finish("PASS")
	end)
end

core.after(2, function()
	local lo, hi = vector.offset(CENTER, -32, -10, -32), vector.offset(CENTER, 32, 12, 32)
	for x = -32, 32, 16 do for z = -32, 32, 16 do core.forceload_block(vector.new(x, 9, z), true) end end
	core.emerge_area(lo, hi, function(_, _, remaining)
		if remaining > 0 then return end
		core.after(2, function()
			local ok, err = pcall(run)
			if not ok then finish("FAIL error: " .. tostring(err)) end
		end)
	end)
end)

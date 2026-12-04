-- Run with: lua tests/trade_names.lua
-- Mineclonia's "weaponsmith" and "toolsmith" find what our tables hold for the smiths.
minetest = {get_modpath = function() return "." end}
local names = dofile("trade_names.lua")

assert(names.ours("weaponsmith") == "weapon_smith" and names.ours("toolsmith") == "tool_smith")
assert(names.ours("farmer") == "farmer" and names.ours("tool_smith") == "tool_smith")

local t = names.alias({tool_smith = 1, farmer = 2})
assert(t.toolsmith == 1 and t.tool_smith == 1 and t.weaponsmith == nil and t.nobody == nil)
local seen = 0
for _ in pairs(t) do seen = seen + 1 end
assert(seen == 2, "a loop sees each trade once")

-- The tables a smith's day reads.
local recipes = dofile("recipes.lua")
assert(recipes.weaponsmith == recipes.weapon_smith and recipes.toolsmith == recipes.tool_smith and recipes.toolsmith)
for name in pairs(recipes) do assert(name ~= "weaponsmith" and name ~= "toolsmith") end
local premium = dofile("premium.lua")
assert(#premium.offers("toolsmith") > 0 and #premium.offers("toolsmith") == #premium.offers("tool_smith"))
assert(premium.keeps({_profession = "weaponsmith", _max_trade_tier = 5}))

print("trade_names.lua: ok")

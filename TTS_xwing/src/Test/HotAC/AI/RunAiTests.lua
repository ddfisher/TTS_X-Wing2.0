-- Runs the HotAC AI tests with plain Lua, outside TTS:
--   cd TTS_xwing/src && lua5.2 Test/HotAC/AI/RunAiTests.lua [-v] [-p pattern]
-- Each *_spec.lua returns its LuaUnit test classes by name, so a runner that
-- discovers *_spec.lua files picks these up too.
package.path = './?.lua;../../?.lua;' .. package.path

local lu = require("Test.luaunit")

local specs = {
    "Test.HotAC.AI.AiGeometry_spec",
    "Test.HotAC.AI.AiManeuver_spec",
    "Test.HotAC.AI.AiFormation_spec",
    "Test.HotAC.AI.AiActivation_spec",
    "Test.HotAC.AI.AiBehaviour_spec",
    "Test.HotAC.AI.AiTargeting_spec",
    "Test.HotAC.AI.AiAttack_spec",
    "Test.HotAC.AI.AiController_spec",
    -- needs the offline TTS harness (Test/Offline); returns no tests without it
    "Test.HotAC.AI.AiGlobal_spec",
}
for _, spec in ipairs(specs) do
    for name, class in pairs(require(spec)) do
        _G[name] = class
    end
end

os.exit(lu.LuaUnit.run(...))

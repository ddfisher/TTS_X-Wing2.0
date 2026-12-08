-- Things TTS's Lua (MoonSharp) does differently from Lua 5.2, which the offline tests can't catch by
-- running the code: so the mission setup's source is checked for them.
local lu = require("Test.luaunit")
local Loader = require("Test.Offline.Loader")

local MODULES = {
    "Game.HotAC.Mission.MissionSetup",
    "Game.HotAC.Mission.MissionPlan",
    "Game.HotAC.Mission.MissionDraws",
    "Game.HotAC.Mission.Squads",
    "Game.HotAC.Mission.ObstacleLayout",
    "Game.HotAC.Mission.Geometry",
    "Game.HotAC.Mission.Board",
    "Game.HotAC.Mission.Random",
    "Game.HotAC.Mission.Pieces",
}

local function lines(module)
    local file = assert(io.open(Loader.resolve(module)))
    local out = {}
    for line in file:lines() do out[#out + 1] = line end
    file:close()
    return out
end

local TestMissionLint = {}

function TestMissionLint:test_no_bare_locals_in_blocks()
    -- MoonSharp can leave `local x` (with no value) in a loop holding a value from before, as Needle in a
    -- Haystack's random pilot draw found: give such locals their nil out loud
    for _, module in ipairs(MODULES) do
        for i, line in ipairs(lines(module)) do
            local code = line:gsub("%-%-.*$", "")
            if code:match("^%s+local [%a_][%w_]*[%w_, ]*%s*$") and not code:match("^%s+local function") then
                lu.fail(string.format("%s:%d: a local with no value: %s", module, i, line))
            end
        end
    end
end

function TestMissionLint:test_no_lazy_patterns()
    -- MoonSharp fails "(.-)" over a long text with "pattern too complex"
    for _, module in ipairs(MODULES) do
        for i, line in ipairs(lines(module)) do
            local code = line:gsub("%-%-.*$", "")
            if code:find('.-', 1, true) and code:find('["\']', 1) then
                lu.fail(string.format("%s:%d: a lazy pattern: %s", module, i, line))
            end
        end
    end
end

return { TestMissionLint = TestMissionLint }

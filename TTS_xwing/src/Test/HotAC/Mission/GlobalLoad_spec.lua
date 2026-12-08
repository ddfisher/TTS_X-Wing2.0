-- Global loads with the HOTAC mission setup in it, and its panel callbacks are Global functions.
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")

local TestMissionInGlobal = {}

function TestMissionInGlobal:test_global_has_the_mission_panel()
    TTS.newObject({ guid = "8c3322", name = "" })
    local env = TTS.loadGlobal("Global")
    for _, fn in ipairs({ "HotacMission_Toggle", "HotacMission_SetUp", "HotacMission_Next", "HotacMission_Clear",
        "HotacMission_Squad", "HotacMission_Choose", "HotacMission_Players", "HotacMission_Init" }) do
        lu.assertEquals("function", type(rawget(env, fn)), fn)
    end
    -- what's chosen (and the plan, once there is one) is saved with the game
    env.HotacMission_Players(nil, "3")
    local saved = TTS.JSON.decode(env.onSave())
    lu.assertEquals(3, saved.HotacMission.choice.players)
end

return { TestMissionInGlobal = TestMissionInGlobal }

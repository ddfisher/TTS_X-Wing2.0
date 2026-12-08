-- The layout controller: HotAC on a save's first load, and the HOTAC Obstacles
-- bag that the HotAC layouts spawn.
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")
local Loader = require("Test.Offline.Loader")
local ObstaclesBag = require("Game.HotAC.ObstaclesBag")

local STANDARD, HOTAC, EPIC_HOTAC = 1, 3, 4
local BAG_POSITION = { -46.20, 1.00, 13.20 }

-- A table with every object the layout system requires, and the controller on it.
local function loadController(saveState)
    local file = assert(io.open(Loader.resolve("Layouts.LayoutElements")))
    local source = file:read("*a")
    file:close()
    for guid in source:gmatch("RequireFromGUID%(['\"](%x+)['\"]%)") do
        if getObjectFromGUID(guid) == nil then
            TTS.newObject({ guid = guid, name = "Element " .. guid })
        end
    end
    TTS.newObject({ type = "Surface", name = "Table" })
    local controller = TTS.newObject({ guid = "b3992e", name = "Layout Controller" })
    local env = TTS.loadScript("Layouts.LayoutController", controller)
    env.onLoad(saveState or "")
    return env, controller
end

local function savedState(controller)
    return JSON.decode(controller.script_state)
end

local function bags()
    return getObjectsWithTag(ObstaclesBag.TAG)
end

local TestLayoutDefault = {}

function TestLayoutDefault:test_a_fresh_table_switches_to_hotac()
    local env, controller = loadController("")
    lu.assertEquals(env.getLayoutState(), STANDARD)
    TTS.settle()
    lu.assertEquals(env.getLayoutState(), HOTAC)
    lu.assertTrue(savedState(controller).defaultLayoutApplied)
    lu.assertEquals(savedState(controller).index, HOTAC)
end

function TestLayoutDefault:test_the_shipped_save_switches_to_hotac()
    -- the Layout Controller state in the Workshop save
    local env = loadController('{"active":true,"index":1,"requiredObjectGuids":{},"tempObjs":[]}')
    TTS.settle()
    lu.assertEquals(env.getLayoutState(), HOTAC)
end

function TestLayoutDefault:test_only_the_first_load_switches()
    local env = loadController('{"active":true,"index":1,"tempObjs":[],"defaultLayoutApplied":true}')
    TTS.settle()
    lu.assertEquals(env.getLayoutState(), STANDARD)
    lu.assertEquals(#bags(), 0)
end

function TestLayoutDefault:test_epic_hotac_counts_as_hotac()
    local env, controller = loadController('{"active":true,"index":4,"tempObjs":[]}')
    TTS.settle()
    lu.assertEquals(env.getLayoutState(), EPIC_HOTAC)
    lu.assertTrue(savedState(controller).defaultLayoutApplied)
    lu.assertEquals(#bags(), 1)
end

function TestLayoutDefault:test_a_disabled_layout_system_stays_put()
    local env = loadController('{"active":false,"index":1,"tempObjs":[]}')
    TTS.settle()
    lu.assertEquals(env.getLayoutState(), STANDARD)
end

local TestHotACObstaclesBag = {}

function TestHotACObstaclesBag:test_hotac_spawns_the_bag_in_place()
    loadController("")
    TTS.settle()
    local found = bags()
    lu.assertEquals(#found, 1)
    local bag = found[1]
    lu.assertEquals(bag.getName(), "HOTAC Obstacles")
    lu.assertEquals(bag.type, "Bag")
    lu.assertTrue(bag.getPosition():equals(Vector(BAG_POSITION)))
    lu.assertTrue(bag.getLock())
    lu.assertEquals(#bag.getObjects(), 26)
end

function TestHotACObstaclesBag:test_the_bag_holds_the_hotac_pieces()
    local names = {}
    for _, piece in ipairs(ObstaclesBag.data().ContainedObjects) do
        names[piece.Nickname] = (names[piece.Nickname] or 0) + 1
    end
    lu.assertEquals(names["Refueling Station"], 5)
    for _, name in ipairs({ "Cloud 1", "Cloud 6", "Cloud Edge 1", "Cloud Edge 4", "Minefield", "Command Center",
        "Shield Generator", "Sensor Array", "Fuel Tank", "Turbolaser", "Cargo Container", "Container",
        "Escape Pod", "Tracking Token", "Beacon" }) do
        lu.assertEquals(names[name], 1, name)
    end
end

function TestHotACObstaclesBag:test_a_saved_hotac_table_gets_its_bag_back()
    -- e.g. the bag was deleted, or the save predates it
    local env = loadController('{"active":true,"index":3,"tempObjs":[],"defaultLayoutApplied":true}')
    TTS.settle()
    lu.assertEquals(env.getLayoutState(), HOTAC)
    lu.assertEquals(#bags(), 1)
end

function TestHotACObstaclesBag:test_an_existing_bag_is_kept()
    loadController('{"active":true,"index":3,"tempObjs":[],"defaultLayoutApplied":true}')
    TTS.settle()
    local bag = bags()[1]
    bag.takeObject({ index = 0 })
    TTS.settle()

    -- save and load again
    local controller = getObjectFromGUID("b3992e")
    local env = TTS.loadScript("Layouts.LayoutController", controller)
    env.onLoad(controller.script_state)
    TTS.settle()
    lu.assertEquals(bags(), { bag })
    lu.assertEquals(#bag.getObjects(), 25)
end

function TestHotACObstaclesBag:test_a_bag_added_by_hand_is_used()
    local handmade = spawnObjectJSON({ json = JSON.encode({ Name = "Bag", Nickname = "HOTAC Obstacles" }) })
    TTS.settle()
    loadController("")
    TTS.settle()
    lu.assertEquals(bags(), { handmade })
    lu.assertTrue(handmade.getPosition():equals(Vector(BAG_POSITION)))
end

function TestHotACObstaclesBag:test_other_layouts_hide_the_bag_and_hotac_brings_it_back()
    local env = loadController("")
    TTS.settle()
    local bag = bags()[1]

    env.Layout.Switch(STANDARD)
    TTS.settle()
    lu.assertTrue(bag.getPosition().y < 0)
    lu.assertFalse(bag.interactable)

    env.Layout.Switch(HOTAC)
    TTS.settle()
    lu.assertEquals(bags(), { bag })
    lu.assertTrue(bag.getPosition():equals(Vector(BAG_POSITION)))
    lu.assertTrue(bag.interactable)
end

function TestHotACObstaclesBag:test_switching_after_the_bag_was_deleted()
    local env = loadController("")
    TTS.settle()
    bags()[1].destruct()

    env.Layout.Switch(STANDARD)
    TTS.settle()
    lu.assertEquals(#bags(), 0)

    env.Layout.Switch(HOTAC)
    TTS.settle()
    lu.assertEquals(#bags(), 1)
end

function TestHotACObstaclesBag:test_the_standard_layout_spawns_no_bag()
    local env = loadController('{"active":true,"index":3,"tempObjs":[],"defaultLayoutApplied":true}')
    TTS.settle()
    bags()[1].destruct()
    env.Layout.Switch(STANDARD)
    TTS.settle()
    lu.assertEquals(#bags(), 0)
end

return {
    TestLayoutDefault = TestLayoutDefault,
    TestHotACObstaclesBag = TestHotACObstaclesBag,
}

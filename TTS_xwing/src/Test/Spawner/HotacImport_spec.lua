-- The Data Pad's HotAC Import: paste the HotAC builder's TTS export and spawn it,
-- with only pilot cards for the pilots that are there for their abilities.
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")
local Loader = require("Test.Offline.Loader")

-- Exports from the HotAC builder (xwing-hotac hotacTTSExport), as copied:
-- an X-Wing pilot with two bought pilot abilities, and a Y-Wing pilot.
local XWING_WITH_ABILITIES = '{"name":"Red Five","faction":"rebelalliance","pilots":[' ..
    '{"id":"redsquadronveteran","ship":"t65xwing","upgrades":{"astromech":["r2astromech"],"torpedo":["protontorpedoes"]}},' ..
    '{"id":"lukeskywalker","ship":"t65xwing","upgrades":{}},' ..
    '{"id":"garvendreis-t65xwing","ship":"t65xwing","upgrades":{}}],"version":"2.0.0"}'
local YWING = '{"name":"Red Five","faction":"rebelalliance","pilots":[' ..
    '{"id":"goldsquadronveteran","ship":"btla4ywing","upgrades":{"turret":["ioncannonturret"]}}],"version":"2.0.0"}'

-- with the pilot's callsign and HotAC Initiative (the builder's XWS "vendor" data)
local XWING_NAMED = '{"name":"Red Five","faction":"rebelalliance","pilots":[' ..
    '{"id":"redsquadronveteran","ship":"t65xwing","upgrades":{"astromech":["r2astromech"]},' ..
    '"vendor":{"hotac":{"name":"Red Five","initiative":5}}},' ..
    '{"id":"lukeskywalker","ship":"t65xwing","upgrades":{}}],"version":"2.0.0"}'

local DATAPAD_GUID = "a4dbbf"
local ACCESSORIES_GUID = "53ad3d"
local COMPOSITE_BASE_GUID = "8c3322"
local OBSTACLES_GUID = "203cb8"

local function loadDataPad()
    local pad = TTS.newObject({ guid = DATAPAD_GUID, name = "DataPad" })
    local env = TTS.loadScript("Game.Component.Spawner.DataPad", pad)
    env.onLoad("")
    return pad, env
end

local function buttonLabels(obj)
    local labels = {}
    for _, b in ipairs(obj.getButtons() or {}) do
        table.insert(labels, b.label)
    end
    return labels
end

-- The squad the Data Pad handed to Global's spawner
local function spawnedSquads()
    local squads = {}
    for _, call in ipairs(TTS.world.globalCalls) do
        if call.fn == "newSpawner" then
            table.insert(squads, call.params)
        end
    end
    return squads
end

local function hotacImport(pad, text)
    TTS.clickButton(pad, "^HotAC Import$")
    -- paste, then Enter (TTS calls the input function while editing)
    TTS.typeInput(pad, 0, text .. "\n", "Red", true)
end

local TestHotacImport = {}

function TestHotacImport:test_the_main_menu_has_hotac_import()
    local pad = loadDataPad()
    lu.assertTrue(table.contains(buttonLabels(pad), "HotAC Import"))
end

function TestHotacImport:test_clicking_the_paste_labels_does_nothing()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^HotAC Import$")
    TTS.clickButton(pad, "^Paste HotAC pilot$")
    TTS.clickButton(pad, "^Back$")
    TTS.clickButton(pad, "^Spawn List$")
    TTS.clickButton(pad, "^Legacy Points$")
    TTS.clickButton(pad, "^XWS Spawner$")
    TTS.clickButton(pad, "^Paste XWS$")
    lu.assertEquals(0, #spawnedSquads())
end

function TestHotacImport:test_the_paste_heading_says_where_to_paste()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^HotAC Import$")
    TTS.clickButton(pad, "^Paste HotAC pilot$", "Red")
    local hints = TTS.messagesMatching("Click the box below, paste the TTS export")
    lu.assertEquals(1, #hints)
    lu.assertEquals("chat:Red", hints[1].kind)
end

function TestHotacImport:test_pasting_spawns_without_choosing_a_ruleset()
    local pad = loadDataPad()
    hotacImport(pad, YWING)
    local squads = spawnedSquads()
    lu.assertEquals(1, #squads)
    local squad = squads[1]
    lu.assertEquals("rebelalliance", squad.Faction)
    lu.assertEquals(1, #squad.Pilots)
    lu.assertEquals("goldsquadronveteran", squad.Pilots[1].id)
    lu.assertFalse(squad.Pilots[1].cardOnly)
    lu.assertEquals("Ion Cannon Turret", squad.Upgrades[1][1].name)
    -- the 2.0 Legacy card images
    lu.assertStrContains(squad.Pilots[1].card, "/2.0-legacy/")
    -- and back at the main menu
    lu.assertTrue(table.contains(buttonLabels(pad), "HotAC Import"))
end

function TestHotacImport:test_ability_pilots_come_as_cards_only()
    local pad = loadDataPad()
    hotacImport(pad, XWING_WITH_ABILITIES)
    local squad = spawnedSquads()[1]
    lu.assertEquals(3, #squad.Pilots)
    lu.assertEquals("redsquadronveteran", squad.Pilots[1].id)
    lu.assertFalse(squad.Pilots[1].cardOnly)
    lu.assertEquals("lukeskywalker", squad.Pilots[2].id)
    lu.assertTrue(squad.Pilots[2].cardOnly)
    lu.assertEquals("garvendreis-t65xwing", squad.Pilots[3].id)
    lu.assertTrue(squad.Pilots[3].cardOnly)
    -- the HotAC pilot keeps its upgrades
    local upgrades = {}
    for _, upgrade in ipairs(squad.Upgrades[1]) do table.insert(upgrades, upgrade.name) end
    table.sort(upgrades)
    lu.assertEquals({ "Proton Torpedoes", "R2 Astromech" }, upgrades)
    lu.assertEquals(1, #TTS.messagesMatching("Pilot cards only, for their abilities: Luke Skywalker, Garven Dreis"))
end

function TestHotacImport:test_the_one_ship_gets_no_colour_marking()
    -- three X-Wing pilots, but only one X-Wing: no red/yellow/... ID to tell them apart
    local pad = loadDataPad()
    hotacImport(pad, XWING_WITH_ABILITIES)
    local squad = spawnedSquads()[1]
    local primary = squad.Customization[squad.Pilots[1].name]
    lu.assertEquals(0, primary.tint.a)
    lu.assertNil(primary.modeltint)
end

function TestHotacImport:test_the_spawn_button_works_too()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^HotAC Import$")
    TTS.typeInput(pad, 0, YWING, "Red", false) -- pasted, then clicked away
    TTS.clickButton(pad, "^Spawn Pilot$", "Red")
    lu.assertEquals(1, #spawnedSquads())
end

function TestHotacImport:test_something_else_pasted_is_refused()
    local pad = loadDataPad()
    hotacImport(pad, "not a list")
    lu.assertEquals(0, #spawnedSquads())
    lu.assertEquals(1, #TTS.messagesMatching("isn't a pilot from the HotAC builder"))
end

function TestHotacImport:test_nothing_pasted()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^HotAC Import$")
    TTS.clickButton(pad, "^Spawn Pilot$", "Red")
    lu.assertEquals(0, #spawnedSquads())
    lu.assertEquals(1, #TTS.messagesMatching("Paste the TTS export"))
end

function TestHotacImport:test_the_xws_spawner_still_spawns_every_ship()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^Spawn List$")
    TTS.clickButton(pad, "^Legacy Points$")
    TTS.clickButton(pad, "^XWS Spawner$")
    TTS.typeInput(pad, 0, XWING_WITH_ABILITIES .. "\n", "Red", true)
    local squad = spawnedSquads()[1]
    lu.assertEquals(3, #squad.Pilots)
    for _, pilot in ipairs(squad.Pilots) do
        lu.assertFalse(pilot.cardOnly)
    end
    lu.assertEquals(0, #TTS.messagesMatching("Pilot cards only"))
end

function TestHotacImport:test_the_pilot_gets_their_callsign_and_initiative()
    local pad = loadDataPad()
    hotacImport(pad, XWING_NAMED)
    local squad = spawnedSquads()[1]
    local pilot = squad.Pilots[1]
    lu.assertEquals("redsquadronveteran", pilot.id)
    lu.assertEquals("Red Five", pilot.name)
    lu.assertEquals("Red Five", pilot.Data.name)
    lu.assertEquals(5, pilot.Data.initiative)
    lu.assertNotNil(squad.Customization["Red Five"])
    lu.assertStrContains(pilot.list, "Red Five - ")
    -- the ability pilot's card is still that pilot's
    lu.assertEquals("Luke Skywalker", squad.Pilots[2].name)
    lu.assertEquals(5, squad.Pilots[2].Data.initiative)
    lu.assertEquals(1, #TTS.messagesMatching("Red Five is Initiative 5 %(the Red Squadron Veteran card shows 3%)"))
end

function TestHotacImport:test_no_initiative_note_when_the_card_matches()
    local pad = loadDataPad()
    hotacImport(pad, (XWING_NAMED:gsub('"initiative":5', '"initiative":3')))
    lu.assertEquals(3, spawnedSquads()[1].Pilots[1].Data.initiative)
    lu.assertEquals(0, #TTS.messagesMatching("is Initiative"))
end

function TestHotacImport:test_the_xws_spawner_uses_the_callsign_and_initiative_too()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^Spawn List$")
    TTS.clickButton(pad, "^Legacy Points$")
    TTS.clickButton(pad, "^XWS Spawner$")
    TTS.typeInput(pad, 0, XWING_NAMED .. "\n", "Red", true)
    local squad = spawnedSquads()[1]
    lu.assertEquals("Red Five", squad.Pilots[1].name)
    lu.assertEquals(5, squad.Pilots[1].Data.initiative)
end

function TestHotacImport:test_unusable_vendor_data_is_ignored()
    local function vendor(json)
        return '{"faction":"rebelalliance","pilots":[{"id":"redsquadronveteran","ship":"t65xwing","upgrades":{},' ..
            '"vendor":' .. json .. '}],"version":"2.0.0"}'
    end
    for _, json in ipairs({
        '{"hotac":{"name":"   ","initiative":9}}',
        '{"hotac":{"name":5,"initiative":"high"}}',
        '{"hotac":{"initiative":2.5}}',
        '{"hotac":"Red Five"}',
        '{"yasb":{"name":"Red Five","initiative":5}}',
        '"hotac"',
    }) do
        TTS.reset()
        local pad = loadDataPad()
        hotacImport(pad, vendor(json))
        local squad = spawnedSquads()[1]
        lu.assertNotNil(squad, json)
        lu.assertEquals("Red Squadron Veteran", squad.Pilots[1].name, json)
        lu.assertEquals(3, squad.Pilots[1].Data.initiative, json)
    end
end

function TestHotacImport:test_a_callsign_loses_chat_colour_brackets_quotes_and_stars()
    local pad = loadDataPad()
    hotacImport(pad, (XWING_NAMED:gsub('"name":"Red Five"', '"name":" [ff0000]\\"Red*\\" Five "')))
    lu.assertEquals("ff0000Red Five", spawnedSquads()[1].Pilots[1].name)
end

function TestHotacImport:test_a_named_stand_in_gives_no_limited_bullet()
    local pad = loadDataPad()
    hotacImport(pad, (XWING_NAMED:gsub('"id":"redsquadronveteran"', '"id":"lukeskywalker"')))
    local squad = spawnedSquads()[1]
    lu.assertEquals("Red Five", squad.Pilots[1].name)
    lu.assertNil(squad.Pilots[1].Data.limited)
    -- the ability pilot's card keeps its own
    lu.assertEquals(1, squad.Pilots[2].Data.limited)
end

function TestHotacImport:test_a_callsign_is_trimmed_and_kept_short()
    local pad = loadDataPad()
    local long = string.rep("x", 100)
    hotacImport(pad, (XWING_NAMED:gsub('"name":"Red Five","initiative"', '"name":"  ' .. long .. '","initiative"')))
    lu.assertEquals(string.rep("x", 58), spawnedSquads()[1].Pilots[1].name)
end

------------------------------------------------------------------------------
-- The spawner: what lands on the table for a card-only pilot
------------------------------------------------------------------------------

local function accessoriesBag()
    local contents = {}
    for i, name in ipairs({ "Unassigned Dial", "Charge", "Force", "Shield", "Energy" }) do
        table.insert(contents, { Name = "Custom_Model", Nickname = name, GUID = string.format("acc%03d", i) })
    end
    return TTS.newObject({ guid = ACCESSORIES_GUID, name = "Accessories", type = "Bag", contents = contents })
end

local function loadSpawner()
    accessoriesBag()
    TTS.newObject({ guid = OBSTACLES_GUID, name = "Obstacles", type = "Bag" })
    local base = TTS.newObject({ guid = COMPOSITE_BASE_GUID, name = "Composite base" })
    -- (the real one runs Ship/CompositeBase.lua)
    base.setLuaScript("function initContextMenu() end function DisableAttachedColliders() end")
    local env = TTS.newEnv(nil)
    env.bagGuids = { Accessories = ACCESSORIES_GUID, Obstacles = OBSTACLES_GUID }
    env.CompositeBase_GUID = COMPOSITE_BASE_GUID
    env.ShouldShowShipPointsTrackerForCurrentLayout = function() return false end
    local Spawner = env.require("Game.Component.Spawner.Spawner")
    -- the pilot card script it downloads (from the repository)
    local file = assert(io.open(Loader.resolve("Game.Component.Spawner.PilotCard")))
    local pilotCardScript = file:read("*a")
    file:close()
    for _, request in ipairs(TTS.world.webRequests) do
        if request.url:find("PilotCard%.lua$") then
            TTS.respond(request, pilotCardScript)
        end
    end
    return Spawner
end

local function countNamed(name)
    local n = 0
    for _, obj in ipairs(TTS.spawned()) do
        if obj.getName() == name and getObjectFromGUID(obj.getGUID()) ~= nil then
            n = n + 1
        end
    end
    return n
end

local function spawnFromHotacImport(text)
    local pad = loadDataPad()
    hotacImport(pad, text)
    local squad = spawnedSquads()[1]
    squad.spawnCard = pad
    TTS.settle()
    local Spawner = loadSpawner()
    Spawner.newSpawner(squad)
    TTS.settle()
    return squad
end

function TestHotacImport:test_card_only_pilots_spawn_no_ship_or_dial()
    local squad = spawnFromHotacImport(XWING_WITH_ABILITIES)
    -- every pilot card
    lu.assertEquals(1, countNamed(squad.Pilots[1].name))
    lu.assertEquals(1, countNamed("Luke Skywalker"))
    lu.assertEquals(1, countNamed("Garven Dreis"))
    -- but one ship and one dial
    lu.assertEquals(1, countNamed("Composite base"))
    lu.assertEquals(1, countNamed("Ship"))
    lu.assertEquals(1, countNamed("Unassigned Dial"))
    lu.assertEquals(0, #TTS.messagesMatching("Spawner failed"))
end

function TestHotacImport:test_the_ship_and_card_go_by_the_callsign()
    local squad = spawnFromHotacImport(XWING_NAMED)
    local base
    for _, obj in ipairs(TTS.spawned()) do
        if obj.getName() == "Composite base" and getObjectFromGUID(obj.getGUID()) ~= nil then base = obj end
    end
    lu.assertNotNil(base)
    lu.assertEquals("Red Five", base.getTable("UiData").name)
    lu.assertEquals("init5", base.getTable("UiData").init)
    lu.assertEquals(5, base.getTable("Data").initiative)
    -- the pilot card, named for the ship
    lu.assertEquals(1, countNamed("Red Five"))
    lu.assertEquals(0, countNamed("Red Squadron Veteran"))
    lu.assertEquals(1, countNamed("Luke Skywalker"))
    lu.assertEquals(0, #TTS.messagesMatching("Spawner failed"))
end

function TestHotacImport:test_a_plain_list_spawns_a_ship_and_dial_per_pilot()
    local pad = loadDataPad()
    TTS.clickButton(pad, "^Spawn List$")
    TTS.clickButton(pad, "^Legacy Points$")
    TTS.clickButton(pad, "^XWS Spawner$")
    TTS.typeInput(pad, 0, XWING_WITH_ABILITIES .. "\n", "Red", true)
    local squad = spawnedSquads()[1]
    squad.spawnCard = pad
    TTS.settle()
    loadSpawner().newSpawner(squad)
    TTS.settle()
    lu.assertEquals(3, countNamed("Composite base"))
    lu.assertEquals(3, countNamed("Unassigned Dial"))
end

function TestHotacImport:test_ships_with_no_card_or_dial()
    -- HOTAC AI ships (mission setup): a ship each, with no pilot card or dial
    local pad = loadDataPad()
    TTS.clickButton(pad, "^Spawn List$")
    TTS.clickButton(pad, "^Legacy Points$")
    TTS.clickButton(pad, "^XWS Spawner$")
    TTS.typeInput(pad, 0, XWING_WITH_ABILITIES .. "\n", "Red", true)
    local squad = spawnedSquads()[1]
    squad.spawnCard = pad
    for _, p in ipairs(squad.Pilots) do
        p.noCard = true
        p.noDial = true
    end
    local done
    squad.onComplete = function(guids, err) done = { guids = guids, err = err } end
    TTS.settle()
    loadSpawner().newSpawner(squad)
    TTS.settle()
    lu.assertEquals(3, countNamed("Composite base"))
    lu.assertEquals(0, countNamed("Unassigned Dial"))
    for _, p in ipairs(squad.Pilots) do lu.assertEquals(0, countNamed(p.name), p.name .. "'s card") end
    lu.assertNotNil(done)
    lu.assertNotNil(done.guids, tostring(done.err))
end

function TestHotacImport:test_a_wait_that_runs_at_once()
    -- if Wait runs its function before handing back its ID, the Spawner still finishes
    local Wait = TTS.Wait
    local condition, frames = Wait.condition, Wait.frames
    Wait.condition = function(fn, cond, ...)
        if cond() then
            fn()
            return 9999
        end
        return condition(fn, cond, ...)
    end
    local ok, err = pcall(function()
        local pad = loadDataPad()
        TTS.clickButton(pad, "^Spawn List$")
        TTS.clickButton(pad, "^Legacy Points$")
        TTS.clickButton(pad, "^XWS Spawner$")
        TTS.typeInput(pad, 0, XWING_WITH_ABILITIES .. "\n", "Red", true)
        local squad = spawnedSquads()[1]
        squad.spawnCard = pad
        local done
        squad.onComplete = function(guids, e) done = { guids = guids, err = e } end
        TTS.settle()
        loadSpawner().newSpawner(squad)
        TTS.settle()
        lu.assertNotNil(done)
        lu.assertNotNil(done.guids, tostring(done.err))
        lu.assertEquals(3, countNamed("Composite base"))
    end)
    Wait.condition, Wait.frames = condition, frames
    if not ok then error(err, 0) end
end

return { TestHotacImport = TestHotacImport }

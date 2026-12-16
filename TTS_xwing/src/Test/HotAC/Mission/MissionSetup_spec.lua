-- The HOTAC Mission panel on a simulated table: Set up mission puts down the obstacles,
-- the mission's pieces and the first wave (through the real Data Pad's spawn list, and a
-- stand-in for the Spawner); Reinforcements brings in the squads still to come.
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")
local Data = require("Game.HotAC.Mission.MissionData")
local MissionPlan = require("Game.HotAC.Mission.MissionPlan")
local Board = require("Game.HotAC.Mission.Board")
local Pieces = require("Game.HotAC.Mission.Pieces")

local DATAPAD_GUID = "a4dbbf"
local OBSTACLES_GUID = "203cb8"
local TAG = "HotacMission"

local function bagPiece(name, scale)
    return {
        Name = "Custom_Model",
        Nickname = name,
        Tags = { "Obstacle" },
        Transform = { posX = 0, posY = 0, posZ = 0, rotX = 0, rotY = 0, rotZ = 0, scaleX = scale or 1, scaleY = 1, scaleZ = scale or 1 },
    }
end

--- A table with the Data Pad, the Obstacles bag and some Rebel ships; Global's stand-in loaded with
--- a Spawner stand-in that spawns each pilot's ship (and pilot card) a few frames later.
local function table_(rebels)
    local pad = TTS.newObject({ guid = DATAPAD_GUID, name = "DataPad" })
    TTS.loadScript("Game.Component.Spawner.DataPad", pad).onLoad("")
    local contents = {}
    for _, piece in pairs(Pieces.OBSTACLES) do contents[#contents + 1] = bagPiece(piece.name) end
    for _, name in ipairs(Pieces.GAS_CLOUDS) do contents[#contents + 1] = bagPiece(name) end
    TTS.newObject({ guid = OBSTACLES_GUID, name = "Obstacles", type = "Bag", contents = contents })
    for i, init in ipairs(rebels or {}) do
        local ship = TTS.newObject({ name = "Rebel " .. i, tags = { "Ship" }, position = { -40, 1, -30 + i * 3 } })
        ship.setTable("Data", { Faction = "rebelalliance", initiative = 1, Size = "small" })
        ship.setTable("UiData", { init = "init" .. init })
    end

    local world = { spawnLists = {}, ai = {}, round = 1 }
    local env = TTS.loadGlobal("Test.HotAC.Mission.MissionHost")
    env.SetHotacAI = function(args)
        args.ship.setTable("HotacAI", args.config)
        world.ai[args.ship.getName()] = args.config
    end
    env.MissionSetup.init({
        seed = function() return 4242 end,
        round = function() return world.round end,
        newSpawner = function(list)
            table.insert(world.spawnLists, list)
            local at = list.spawnCard.getPosition()
            Wait.frames(function()
                local guids = {}
                for _, p in ipairs(list.Pilots) do
                    if not p.noCard then
                        local card = spawnObject({ type = "Card", position = at })
                        card.setName(p.name)
                        table.insert(guids, card.getGUID())
                    end
                    -- like the real base, it takes its name a little after the squad is done
                    local ship = spawnObject({ type = "Custom_Model", position = at })
                    ship.setTable("Data", p.Data)
                    ship.addTag("Ship")
                    ship.setLock(false)
                    Wait.frames(function() ship.setName(p.name) end, 1)
                    table.insert(guids, ship.getGUID())
                end
                list.onComplete(guids)
            end, 3)
        end,
    })
    -- rays find a cloud within half a unit of its centre (its stand-in's bounds are 1 x 1)
    TTS.world.physicsCast = function(params)
        local o = params.origin
        local hits = {}
        for _, obj in ipairs(getAllObjects()) do
            if tostring(obj.getName()):find("Cloud") then
                local p = obj.getPosition()
                if (o[1] - p.x) ^ 2 + (o[3] - p.z) ^ 2 <= 0.25 then
                    table.insert(hits, { hit_object = obj, point = p, distance = 1 })
                end
            end
        end
        return hits
    end
    return env, world
end

local function missionObjects(name)
    local out = {}
    for _, obj in ipairs(getObjectsWithTag(TAG)) do
        if name == nil or obj.getName() == name then out[#out + 1] = obj end
    end
    return out
end

local function onBoard(obj)
    local x, y = Board.fromWorld(obj.getPosition())
    return x >= 0 and x <= Board.SIZE and y >= 0 and y <= Board.SIZE
end

local function shipsNamed(prefix)
    local out = {}
    for _, obj in ipairs(getObjectsWithTag("Ship")) do
        if obj.getName():find("^" .. prefix) then out[#out + 1] = obj end
    end
    return out
end

local TestMissionSetup = {}

function TestMissionSetup:test_set_up_puts_the_mission_on_the_table()
    local env, world = table_({ 4, 3 })
    env.MissionSetup.setUp("needle-haystack")
    TTS.settle()
    local state = env.MissionSetup.state()
    lu.assertFalse(state.busy)
    lu.assertEquals(2, state.plan.players)
    lu.assertEquals(3, state.plan.rebelInit) -- the Rebels' average Initiative, rounded down

    -- ten ion clouds (the HOTAC bag's, measured), each on the board
    local clouds = 0
    for _, obj in ipairs(missionObjects()) do
        if obj.getName():find("^Cloud") then
            clouds = clouds + 1
            lu.assertTrue(onBoard(obj), obj.getName() .. " on the board")
        end
    end
    lu.assertEquals(10, clouds)
    lu.assertEquals(0, #TTS.messagesMatching("couldn't measure"))
    -- a tracking token in 4 + 2 of them
    lu.assertEquals(6, #missionObjects("Tracking token 1") + #missionObjects("Tracking token 2") + #missionObjects("Tracking token 3")
        + #missionObjects("Tracking token 4") + #missionObjects("Tracking token 5") + #missionObjects("Tracking token 6"))

    -- the allied ship, flown by the players, through the Data Pad's list
    local ally = shipsNamed("Recovery Ship")[1]
    lu.assertNotNil(ally)
    lu.assertEquals("rebelalliance", world.spawnLists[1].Faction)
    lu.assertEquals(Pieces.ALLY_PILOTS["YT-1300"], world.spawnLists[1].Pilots[1].id)
    lu.assertNil(world.ai["Recovery Ship"])

    -- the first wave at its vectors, as the plan placed it, with its AI orders
    for _, name in ipairs(MissionPlan.firstWave(state.plan, Data)) do
        local squad = MissionPlan.squad(state.plan, name)
        lu.assertNotNil(state.plan.deployed[name])
        for _, s in ipairs(squad.ships) do
            local ship = shipsNamed(s.name)[1]
            lu.assertNotNil(ship, s.name .. " spawned")
            local x, y = Board.fromWorld(ship.getPosition())
            lu.assertAlmostEquals(s.pose.x, x, 1e-6)
            lu.assertAlmostEquals(s.pose.y, y, 1e-6)
            lu.assertEquals(Board.shipRotY(s.pose.h), ship.getRotation().y)
            local ai = world.ai[s.name]
            lu.assertEquals(s.behaviour, ai.behaviour)
            lu.assertEquals(s.init, ai.init)
            lu.assertEquals(s.formation, ai.formation)
            lu.assertEquals(s.init, ship.getTable("Data").initiative)
            if s.behaviour == "strike" then
                lu.assertEquals("Recovery Ship", ai.objective)
                lu.assertEquals(ally.getGUID(), ai.objectiveGUID)
            end
            lu.assertTrue(ship.hasTag(TAG))
            lu.assertTrue(ship.getLock(), s.name .. " locked")
            -- set up, so its own menu keeps the AI items when the ship rebuilds it (it has no dial to do that)
            lu.assertTrue(ship.getVar("finished_setup"))
            -- no pilot card or dial: its AI sheet stands for them
            for _, obj in ipairs(missionObjects(s.name)) do lu.assertNotEquals("Card", obj.type) end
        end
    end
    for _, list in ipairs(world.spawnLists) do
        for _, p in ipairs(list.Pilots) do
            local ai = list.Faction == "galacticempire"
            lu.assertEquals(ai, p.noCard == true)
            lu.assertEquals(ai, p.noDial == true)
        end
    end
    -- one AI sheet for the TIE/ln Fighters
    lu.assertEquals(1, #missionObjects("AI sheet: TIE/ln Fighter"))
    lu.assertTrue(missionObjects("AI sheet: TIE/ln Fighter")[1].getLock())
    -- short chat lines
    for _, m in ipairs(TTS.messages) do lu.assertTrue(#m.text <= 94, m.text) end
    -- no grey or blue setup text (the setup is read in the Mission Pack)
    for _, m in ipairs(TTS.messages) do
        local c = m.color
        lu.assertNotNil(c, m.text)
        lu.assertFalse(c[1] == c[2] and c[2] == c[3], "grey: " .. m.text)
        lu.assertFalse(c[3] > c[1], "blue: " .. m.text)
    end
    lu.assertEquals(1, #TTS.messagesMatching("^HOTAC Mission: Needle in a Haystack"))
    lu.assertEquals(1, #TTS.messagesMatching("^Reinforcements arrive at rounds 5, 8, and when the special rules say%.$"))
    -- no briefing (it's in the Mission Pack), which isn't on this table
    lu.assertEquals(0, #TTS.messagesMatching("distress call"))
    lu.assertEquals(1, #TTS.messagesMatching("Mission Pack PDF isn't on the table"))
    if os.getenv("HOTAC_ECHO") then for _, m in ipairs(TTS.messages) do print(m.text) end end
end

--- Steps the world with a little gravity: each frame an unlocked ship above the mat falls a bit, and is
--- resting only once it's down on it (at `rest`). Without `rest`, ships never come to rest at all.
local function stepWithGravity(env, rest, maxFrames)
    for _ = 1, maxFrames or 2000 do
        for _, ship in ipairs(getObjectsWithTag("Ship")) do
            local o = rawget(ship, "__state")
            if rest == nil then
                if not o.locked then o.resting = false end
            elseif not o.locked and o.position.y > rest then
                o.position.y = math.max(rest, o.position.y - 0.02)
                o.resting = o.position.y == rest
            end
        end
        TTS.step(1)
        if not env.MissionSetup.state().busy then return end
    end
    error("the mission never finished setting up")
end

function TestMissionSetup:test_ships_are_locked_resting_on_the_mat()
    local env = table_({ 4, 3 })
    local REST = 1.09
    env.MissionSetup.setUp("needle-haystack")
    stepWithGravity(env, REST)
    TTS.settle()
    local state = env.MissionSetup.state()
    local n = 0
    for _, name in ipairs(MissionPlan.firstWave(state.plan, Data)) do
        for _, s in ipairs(MissionPlan.squad(state.plan, name).ships) do
            local ship = shipsNamed(s.name)[1]
            lu.assertNotNil(ship, s.name .. " spawned")
            -- down on the mat, not left hanging at the height it was dropped from
            lu.assertAlmostEquals(REST, ship.getPosition().y, 1e-6)
            local x, y = Board.fromWorld(ship.getPosition())
            lu.assertAlmostEquals(s.pose.x, x, 1e-6)
            lu.assertAlmostEquals(s.pose.y, y, 1e-6)
            lu.assertEquals(Board.shipRotY(s.pose.h), ship.getRotation().y)
            lu.assertTrue(ship.getLock(), s.name .. " locked")
            n = n + 1
        end
    end
    lu.assertTrue(n > 0)
    lu.assertAlmostEquals(REST, shipsNamed("Recovery Ship")[1].getPosition().y, 1e-6)
end

function TestMissionSetup:test_ships_that_never_come_to_rest_are_locked_anyway()
    local env = table_({ 4, 3 })
    env.MissionSetup.setUp("needle-haystack")
    stepWithGravity(env, nil)
    TTS.settle()
    local state = env.MissionSetup.state()
    lu.assertNotNil(state.plan.deployed[MissionPlan.firstWave(state.plan, Data)[1]])
    for _, ship in ipairs(getObjectsWithTag("Ship")) do
        if ship.hasTag(TAG) then
            lu.assertTrue(ship.getLock(), ship.getName() .. " locked")
            lu.assertAlmostEquals(env.MissionSetup.SHIP_DROP_Y, ship.getPosition().y, 1e-6)
        end
    end
end

function TestMissionSetup:test_reinforcements_come_on_demand()
    local env, world = table_({ 3, 3, 3 })
    env.MissionSetup.setUp("local-trouble")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    local later = MissionPlan.reinforcements(plan, Data)
    lu.assertTrue(#later > 0)
    local first = later[1]
    local before = #world.spawnLists
    env.HotacMission_Next()
    TTS.settle()
    lu.assertNotNil(plan.deployed[first.name])
    lu.assertTrue(#world.spawnLists > before)
    for _, s in ipairs(first.ships) do
        lu.assertNotNil(shipsNamed(s.name)[1], s.name .. " arrived")
        lu.assertNotNil(world.ai[s.name])
    end
    lu.assertTrue(#TTS.messagesMatching("^" .. first.name .. " arrives at vector") > 0)
end

--- A squad that fails to spawn hasn't arrived: it's still to come, to be brought in again.
function TestMissionSetup:test_a_squad_that_fails_to_spawn_can_come_again()
    local env = table_({ 3, 3, 3 })
    env.MissionSetup.setUp("local-trouble")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    local first = MissionPlan.reinforcements(plan, Data)[1]
    env.MissionSetup.init({ seed = function() return 1 end, newSpawner = function(list)
        Wait.frames(function() list.onComplete(nil, "no Data Pad") end, 2)
    end })
    env.HotacMission_Next()
    TTS.settle()
    lu.assertTrue(#TTS.messagesMatching("the Spawner failed") > 0)
    lu.assertNil(plan.deployed[first.name])
    lu.assertEquals(first.name, MissionPlan.reinforcements(plan, Data)[1].name)
    -- and the spawn's anchor is gone
    for _, obj in ipairs(missionObjects()) do lu.assertNotEquals("BlockSquare", obj.type) end
end

function TestMissionSetup:test_one_squad_by_its_button()
    local env = table_({ 2 })
    env.MissionSetup.setUp("imperial-entanglements")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    local later = MissionPlan.reinforcements(plan, Data)
    -- the second button: the second squad still to come
    env.HotacMission_Squad(nil, "-1", "hotacMissionSquad2")
    TTS.settle()
    lu.assertNotNil(plan.deployed[later[2].name])
    lu.assertNil(plan.deployed[later[1].name])
end

function TestMissionSetup:test_emplacements_and_markers()
    local env = table_({ 3, 3, 3 })
    env.MissionSetup.setUp("refueling-station")
    TTS.settle()
    lu.assertTrue(#missionObjects("Fuel Tank") >= 1)
    lu.assertEquals(1, #missionObjects("Command Center"))
    lu.assertTrue(#missionObjects("Shield Generator") >= 1)
    lu.assertTrue(#missionObjects("Turbolaser Tower") >= 1)
    lu.assertTrue(#missionObjects("Command hub") == 1)
    lu.assertStrContains(missionObjects("Fuel Tank")[1].getDescription(), "Hull")
    for _, obj in ipairs(missionObjects()) do
        if obj.getName() == "Asteroid 1" then lu.assertTrue(obj.getLock()) end
    end
end

function TestMissionSetup:test_clear_takes_it_all_away()
    local env = table_({ 3 })
    env.MissionSetup.setUp("capture-officer")
    TTS.settle()
    lu.assertTrue(#missionObjects() > 0)
    env.HotacMission_Clear()
    lu.assertEquals(0, #missionObjects())
    lu.assertNil(env.MissionSetup.state().plan)
    -- the Rebels stay
    lu.assertEquals(1, #shipsNamed("Rebel"))
end

function TestMissionSetup:test_setting_up_again_clears_the_last_mission()
    local env = table_({ 3 })
    env.MissionSetup.setUp("local-trouble")
    TTS.settle()
    local before = missionObjects()
    lu.assertTrue(#before > 0)
    env.MissionSetup.setUp("rescue-operatives")
    TTS.settle()
    lu.assertEquals("rescue-operatives", env.MissionSetup.state().plan.mission)
    for _, obj in ipairs(before) do lu.assertTrue(obj.isDestroyed()) end
    lu.assertNotNil(shipsNamed("Rebel Operatives")[1])
end

function TestMissionSetup:test_the_plan_is_saved_with_the_game()
    local env = table_({ 3, 4 })
    env.MissionSetup.setUp("bait")
    TTS.settle()
    local saved = TTS.JSON.decode(TTS.JSON.encode(env.MissionSetup.save()))
    local next1 = MissionPlan.reinforcements(env.MissionSetup.state().plan, Data)[1].name

    -- a fresh Global, as after loading the save
    local env2 = TTS.loadGlobal("Test.HotAC.Mission.MissionHost")
    env2.SetHotacAI = function() end
    env2.MissionSetup.init({ newSpawner = function(list) Wait.frames(function() list.onComplete({}) end, 1) end })
    env2.MissionSetup.restore(saved)
    lu.assertEquals("bait", env2.MissionSetup.state().plan.mission)
    lu.assertEquals(next1, MissionPlan.reinforcements(env2.MissionSetup.state().plan, Data)[1].name)
end

function TestMissionSetup:test_the_panel()
    local env = table_({ 5, 5 })
    env.HotacMission_Toggle()
    local xml = UI.getXmlTable()
    local panel = xml[#xml]
    lu.assertEquals("hotacMissionPanel", panel.attributes.id)
    local dropdown
    local function find(el)
        if el.attributes and el.attributes.id == "hotacMissionChoice" then dropdown = el end
        for _, c in ipairs(el.children or {}) do find(c) end
    end
    find(panel)
    lu.assertEquals(#Data.missions, #dropdown.children)
    local bait
    for i, m in ipairs(Data.missions) do
        if m.id == "bait" then bait = i end
    end
    env.HotacMission_Choose(nil, dropdown.children[bait].value)
    lu.assertEquals("bait", env.MissionSetup.state().choice.mission)
    env.HotacMission_Players(nil, "4")
    lu.assertEquals(4, env.MissionSetup.state().choice.players)
    env.HotacMission_Init(nil, "Auto")
    lu.assertEquals(0, env.MissionSetup.state().choice.init)
    TTS.settle()
    lu.assertStrContains(UI.getValue("hotacMissionInfo"), "For 4 players, Rebel Initiative 5")
    env.HotacMission_SetUp()
    TTS.settle()
    lu.assertEquals("bait", env.MissionSetup.state().plan.mission)
    lu.assertEquals(4, env.MissionSetup.state().plan.players)
    -- a Button's label is its text attribute
    lu.assertStrContains(UI.getAttribute("hotacMissionNext", "text"), "Reinforcements: ")
    lu.assertEquals("true", UI.getAttribute("hotacMissionSquad1", "active"))
    lu.assertStrContains(UI.getAttribute("hotacMissionSquad1", "text"), "Bring in ")
end

function TestMissionSetup:test_the_panel_rows_dont_stretch()
    local env = table_({ 5, 5 })
    env.HotacMission_Toggle()
    TTS.settle()
    local xml = UI.getXmlTable()
    local panel = xml[#xml]
    local layout = panel.children[1]
    lu.assertEquals("VerticalLayout", layout.tag)
    -- every row of the panel is a fixed height: a row that may grow takes a share of any spare height
    local sum = 0
    for _, row in ipairs(layout.children) do
        local a = row.attributes
        lu.assertEquals("0", a.flexibleHeight, a.id or row.tag)
        lu.assertEquals(a.minHeight, a.preferredHeight, a.id or row.tag)
        if a.active ~= "false" then sum = sum + tonumber(a.preferredHeight) + 6 end
    end
    -- and the panel is as tall as its rows, with no spare height
    lu.assertEquals(tostring(sum - 6 + 20), UI.getAttribute("hotacMissionPanel", "height"))
    env.HotacMission_SetUp()
    TTS.settle()
    local squads = 0
    for i = 1, 12 do
        if UI.getAttribute("hotacMissionSquad" .. i, "active") == "true" then squads = squads + 1 end
    end
    lu.assertTrue(squads > 0)
    lu.assertEquals(tostring(sum - 6 + 20 + squads * (28 + 6)), UI.getAttribute("hotacMissionPanel", "height"))
end

function TestMissionSetup:test_chat_lines_are_wrapped()
    local env = table_({ 3 })
    local lines = env.MissionSetup.wrap("  one two three four five six seven\nabcdefghijklmnop", 12)
    lu.assertEquals({ "  one two", "three four", "five six", "seven", "abcdefghijkl", "mnop" }, lines)
    -- no patterns: TTS's Lua (MoonSharp) fails a pattern over a long text with "pattern too complex"
    local saved = { gmatch = string.gmatch, match = string.match, gsub = string.gsub }
    local function refuse() error("a pattern in wrap") end
    string.gmatch, string.match, string.gsub = refuse, refuse, refuse
    local ok, err = pcall(env.MissionSetup.wrap, string.rep("A long briefing, ", 100) .. "\nand more.", 90)
    string.gmatch, string.match, string.gsub = saved.gmatch, saved.match, saved.gsub
    lu.assertTrue(ok, tostring(err))
end

function TestMissionSetup:test_an_ai_sheet_per_ship_type()
    local env = table_({ 3, 3, 3, 3 })
    env.MissionSetup.setUp("local-trouble")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    while #MissionPlan.reinforcements(plan, Data) > 0 do
        env.HotacMission_Next()
        TTS.settle()
    end
    local types, sheets = {}, 0
    for name in pairs(plan.deployed) do
        for _, s in ipairs(MissionPlan.squad(plan, name).ships) do
            if Pieces.AI_SHEETS[s.card] then types[s.card] = true end
        end
    end
    for _, obj in ipairs(missionObjects()) do
        if obj.getName():find("^AI sheet: ") then sheets = sheets + 1 end
    end
    local n = 0
    for _ in pairs(types) do n = n + 1 end
    lu.assertTrue(n > 1)
    lu.assertEquals(n, sheets)
end

--- The face URL the mock deck gives the card with this CardID.
local function faceOf(cardId)
    return "https://steamusercontent-a.akamaihd.net/ugc/" .. cardId .. "/"
end

--- Shaun Tiernan's HotAC bag on the table, holding the Imperial Pilot deck (face down, as in the mod).
-- mismatchedKeys: like the real save, each card's own CustomDeck key is not its CardID's deck number
-- (card 133900 carries "1330"). In the save that entry still has the card's own picture; here it has
-- the next card's, so only the deck's CustomDeck, which has the right keys, gives the right face. numberKeys: the deck's CustomDeck keyed by numbers, as TTS's getData
-- can hand it over.
local function pilotDeckInBag(mismatchedKeys, numberKeys)
    local back = "https://steamusercontent-a.akamaihd.net/ugc/" .. Pieces.IMPERIAL_PILOT_DECK.back .. "/C7E4/"
    local cards, ids, deckFaces = {}, {}, {}
    local all = Pieces.IMPERIAL_PILOT_DECK.cards
    for n, c in ipairs(all) do
        local key = math.floor(c.id / 100)
        local face = { FaceURL = faceOf(c.id), BackURL = back }
        deckFaces[numberKeys and key or tostring(key)] = face
        local own = mismatchedKeys and { FaceURL = faceOf(all[n % #all + 1].id), BackURL = back } or face
        cards[#cards + 1] = {
            Name = "CardCustom", Nickname = "", CardID = c.id,
            CustomDeck = { [mismatchedKeys and tostring(1329 + n) or tostring(key)] = own },
            Transform = { posX = 0, posY = 0, posZ = 0, rotX = 0, rotY = 180, rotZ = 180, scaleX = 1, scaleY = 1, scaleZ = 1 },
        }
        ids[#ids + 1] = c.id
    end
    local deckCustom = (mismatchedKeys or numberKeys) and deckFaces or { ["1339"] = { BackURL = back } }
    local deck = { Name = "Deck", Nickname = "", DeckIDs = ids, CustomDeck = deckCustom, ContainedObjects = cards }
    TTS.newObject({ name = "Shaun Tiernan's HotAC", type = "Infinite", contents = {
        { Name = "Custom_Model_Bag", Nickname = "HotAC", ContainedObjects = { { Name = "Deck", ContainedObjects = {} }, deck } } } })
end

function TestMissionSetup:test_each_ship_type_puts_out_its_one_card_from_the_deck()
    local env = table_({ 4, 4, 4, 4 })
    pilotDeckInBag()
    env.MissionSetup.setUp("pride-empire")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    while #MissionPlan.reinforcements(plan, Data) > 0 do
        env.HotacMission_Next()
        TTS.settle()
    end
    -- the Defenders come in four squads, and all fly the one card
    local defenders = {}
    for name in pairs(plan.deployed) do
        for _, s in ipairs(MissionPlan.squad(plan, name).ships) do
            if s.card == "tie-defender" then defenders[s.squad] = s.pilotCardId end
        end
    end
    local squads = 0
    for _, id in pairs(defenders) do
        squads = squads + 1
        lu.assertEquals(plan.typeCards["tie-defender"].cardId, id)
    end
    lu.assertTrue(squads > 1)
    -- one card out per carded type, the deck's card, face up under that type's sheet
    local cards = {}
    for _, obj in ipairs(missionObjects()) do
        local name = obj.getName()
        if name:find(" pilot card$") then cards[#cards + 1] = obj end
    end
    local types = 0
    for card, rec in pairs(plan.typeCards) do
        if rec.cardId then
            types = types + 1
            local ai = nil
            for _, c in ipairs(Data.aiCards) do if c.id == card then ai = c end end
            local out = missionObjects(ai.name .. " pilot card")
            lu.assertEquals(1, #out, card)
            lu.assertEquals("CardCustom", out[1].type)
            lu.assertEquals(faceOf(rec.cardId), out[1].getCustomObject().face)
            lu.assertEquals("HOTAC Imperial Pilot card " .. rec.cardId, out[1].getGMNotes())
            lu.assertEquals(0, out[1].getRotation().z)
            lu.assertTrue(out[1].getLock())
            local sheet = missionObjects("AI sheet: " .. ai.name)[1]
            lu.assertAlmostEquals(sheet.getPosition().x, out[1].getPosition().x, 1e-6)
            lu.assertTrue(out[1].getPosition().z < sheet.getPosition().z)
        end
    end
    lu.assertTrue(types > 1)
    lu.assertEquals(types, #cards)
    lu.assertEquals(0, #TTS.messagesMatching("Imperial Pilot deck isn't"))
    -- and a save keeps them, and Clear mission takes them away
    lu.assertEquals(types, (function() local n = 0 for _ in pairs(env.MissionSetup.save().pilotCards) do n = n + 1 end return n end)())
    env.MissionSetup.clear()
    TTS.settle()
    for _, obj in ipairs(cards) do lu.assertTrue(obj.isDestroyed()) end
end

--- Each card put out shows the face of the card the plan drew for its type.
local function assertCardsShowTheirFaces(env)
    local plan = env.MissionSetup.state().plan
    local n = 0
    for card, guid in pairs(env.MissionSetup.state().pilotCards) do
        n = n + 1
        local obj = getObjectFromGUID(guid)
        lu.assertNotNil(obj, card)
        lu.assertEquals(faceOf(plan.typeCards[card].cardId), obj.getCustomObject().face, card)
        lu.assertTrue(obj.getCustomObject().back:find(Pieces.IMPERIAL_PILOT_DECK.back, 1, true) ~= nil)
    end
    lu.assertTrue(n > 0)
    lu.assertEquals(0, #TTS.messagesMatching("can't find the picture"))
end

function TestMissionSetup:test_a_card_whose_own_deck_key_is_wrong_gets_the_decks_face()
    local env = table_({ 4, 4, 4, 4 })
    pilotDeckInBag(true)
    env.MissionSetup.setUp("pride-empire")
    TTS.settle()
    assertCardsShowTheirFaces(env)
end

function TestMissionSetup:test_a_deck_keyed_by_numbers_still_gives_the_right_face()
    local env = table_({ 4, 4, 4, 4 })
    pilotDeckInBag(true, true)
    env.MissionSetup.setUp("pride-empire")
    TTS.settle()
    assertCardsShowTheirFaces(env)
end

function TestMissionSetup:test_the_face_comes_from_the_deck_then_the_card()
    local face = table_({ 4 }).MissionSetup.pilotCardFace
    local deckFace = { FaceURL = "deck", BackURL = "b" }
    local ownFace = { FaceURL = "own", BackURL = "b" }
    local card = { CardID = 134800, CustomDeck = { ["1339"] = ownFace } }
    lu.assertEquals("deck", face({ CustomDeck = { [1348] = deckFace } }, card).FaceURL)
    lu.assertEquals("deck", face({ CustomDeck = { ["1348"] = deckFace } }, card).FaceURL)
    lu.assertEquals("own", face({ CustomDeck = {} }, card).FaceURL)
    lu.assertNil(face({}, { CardID = 134800 }))
end

function TestMissionSetup:test_without_the_deck_no_cards_come_out()
    local env = table_({ 4, 4, 4, 4 })
    env.MissionSetup.setUp("pride-empire")
    TTS.settle()
    lu.assertEquals(1, #TTS.messagesMatching("Imperial Pilot deck isn't on the table"))
    for _, obj in ipairs(missionObjects()) do
        lu.assertNil(obj.getName():find(" pilot card$"))
    end
end

function TestMissionSetup:test_a_failure_says_where()
    local env = table_({ 3 })
    env.MissionSetup.init({
        seed = function() return 1 end,
        newSpawner = function()
            local t = {}
            t[nil] = 1
        end,
    })
    env.MissionSetup.setUp("local-trouble")
    TTS.settle()
    local failed = TTS.messagesMatching("failed")
    lu.assertTrue(#failed > 0)
    local text = ""
    for _, m in ipairs(TTS.messages) do text = text .. m.text .. " " end
    lu.assertStrContains(text, "starting the Spawner")
    lu.assertStrContains(text, "index is nil")
    lu.assertFalse(env.MissionSetup.state().busy)
end

--- A cloud edge's flat side is found exactly, even where its bounds are loose about it.
function TestMissionSetup:test_a_cloud_edges_flat_side_is_measured_exactly()
    local env = table_({ 3 })
    local piece = TTS.newObject({ name = "Cloud Edge 1", position = { 10, 1, 10 }, scale = { 8, 0.2, 8 } })
    -- a disc of radius 3, cut flat 1 unit east of its pivot
    TTS.world.physicsCast = function(params)
        local dx, dz = params.origin[1] - 10, params.origin[3] - 10
        if dx <= 1 and dx * dx + dz * dz <= 9 then return { { hit_object = piece, point = { 0, 1, 0 }, distance = 1 } } end
        return {}
    end
    local co = coroutine.create(env.MissionSetup.measureOutline)
    local ok, out = coroutine.resume(co, piece, true)
    while coroutine.status(co) ~= "dead" do ok, out = coroutine.resume(co) end
    lu.assertTrue(ok, tostring(out))
    lu.assertEquals({ x = 1, y = 0 }, out.flat)
    local maxX = -math.huge
    for _, q in ipairs(out) do maxX = math.max(maxX, q[1]) end
    lu.assertAlmostEquals(1 / Board.MM, maxX, 0.2)
    -- the whole flat side, not just a corner of it
    local onIt = 0
    for _, q in ipairs(out) do if math.abs(q[1] - maxX) < 0.01 then onIt = onIt + 1 end end
    lu.assertEquals(2, onIt)
end

--- A PDF just taken out grows to its page's size after it has loaded: the second copy keeps clear of it.
function TestMissionSetup:test_the_second_mission_pack_keeps_clear_of_a_new_first_copy()
    local env = table_({ 3 })
    local pdf = { Name = "Custom_PDF", Nickname = "", CustomPDF = { PDFUrl = "https://steamusercontent-a.akamaihd.net/ugc/"
        .. env.MissionSetup.MISSION_PACK.url .. "/E578/", PDFPage = 0 } }
    TTS.newObject({ name = "Shaun Tiernan's HotAC", type = "Infinite", contents = {
        { Name = "Custom_Model_Bag", Nickname = "HotAC", ContainedObjects = { pdf } } } })
    local pack = env.MissionSetup.MISSION_PACK
    env.MissionSetup.setUp("capture-officer")
    -- until the second copy is first put beside the first
    local first, second = nil, nil
    for _ = 1, 2000 do
        TTS.step(1)
        first, second = getObjectsWithTag(pack.tag)[1], getObjectsWithTag(pack.nextTag)[1]
        if second and second.Book.getPage() == pack.pageIndex(6) + 1 then break end
    end
    lu.assertNotNil(second)
    lu.assertAlmostEquals(first.getPosition().x + first.getBounds().size.x * pack.spacing, second.getPosition().x, 1e-6)
    -- then the first takes its page's size
    first.setScale({ 4, 1, 4 })
    TTS.settle()
    lu.assertAlmostEquals(first.getPosition().x + 4 * pack.spacing, second.getPosition().x, 1e-6)
end

function TestMissionSetup:test_the_mission_pack_opens_at_the_mission()
    local env = table_({ 3 })
    local pdf = { Name = "Custom_PDF", Nickname = "", CustomPDF = { PDFUrl = "https://steamusercontent-a.akamaihd.net/ugc/"
        .. env.MissionSetup.MISSION_PACK.url .. "/E578/", PDFPage = 0 } }
    TTS.newObject({ name = "Shaun Tiernan's HotAC", type = "Infinite", contents = {
        { Name = "Custom_Model_Bag", Nickname = "HotAC", ContainedObjects = { { Name = "Deck" }, pdf } } } })
    env.MissionSetup.setUp("capture-officer")
    TTS.settle()
    local pack = env.MissionSetup.MISSION_PACK
    local packs = getObjectsWithTag(pack.tag)
    lu.assertEquals(1, #packs)
    lu.assertEquals(pack.pageIndex(6), packs[1].Book.getPage())
    -- and a second copy just to its right at the next page, as a mission takes two
    local nexts = getObjectsWithTag(pack.nextTag)
    lu.assertEquals(1, #nexts)
    lu.assertFalse(nexts[1].hasTag(pack.tag))
    lu.assertEquals(pack.pageIndex(6) + 1, nexts[1].Book.getPage())
    local a, b = packs[1].getPosition(), nexts[1].getPosition()
    lu.assertAlmostEquals(a.x + packs[1].getBounds().size.x * pack.spacing, b.x, 1e-6)
    lu.assertAlmostEquals(a.z, b.z, 1e-6)
    -- the next mission turns the same copies' pages
    env.MissionSetup.setUp("local-trouble")
    TTS.settle()
    lu.assertEquals(1, #getObjectsWithTag(pack.tag))
    lu.assertEquals(1, #getObjectsWithTag(pack.nextTag))
    lu.assertEquals(pack.pageIndex(4) + 1, getObjectsWithTag(pack.nextTag)[1].Book.getPage())
    lu.assertEquals(0, #TTS.messagesMatching("Mission Pack PDF isn't"))
end

function TestMissionSetup:test_reinforcements_text()
    local env = table_({ 3 })
    local text = env.MissionSetup.reinforcementsText
    lu.assertEquals("Reinforcements arrive at rounds 2, 4, 11.", text({ { arrival = 4 }, { arrival = 2 }, { arrival = 11 }, { arrival = 4 } }))
    lu.assertEquals("Reinforcements arrive at round 3.", text({ { arrival = 3 } }))
    lu.assertEquals("Reinforcements arrive when the special rules say.", text({ { arrival = "special" } }))
    lu.assertNil(text({}))
end

function TestMissionSetup:test_revenge_aces_hunt_the_pilots()
    local env, world = table_({ 2, 5 })
    env.MissionSetup.setUp("revenge")
    TTS.settle()
    lu.assertEquals(0, #shipsNamed("Ace"))
    env.HotacMission_Next() -- both Aces are due in round 1
    TTS.settle()
    lu.assertEquals(2, #shipsNamed("Ace"))
    lu.assertEquals("Rebel 2", world.ai["Ace 1"].hunting)
    lu.assertEquals("Rebel 2", world.ai["Ace 1"].objective)
    lu.assertEquals("Rebel 1", world.ai["Ace 2"].hunting)
end

-- Scans and draws

--- A piece's right-click item, by its label
local function menuItem(obj, label)
    for _, item in ipairs(rawget(obj, "__state").context_menu) do
        if item.label == label then return item end
    end
    return nil
end

--- The chat, with HOTAC_ECHO set
local function echo()
    if os.getenv("HOTAC_ECHO") then for _, m in ipairs(TTS.messages) do print(m.text) end end
end

--- Puts a ship 2 units (55 mm) east of a piece: at range 1 of it.
local function beside(ship, piece)
    local p = piece.getPosition()
    ship.setPosition({ p.x + 2, p.y, p.z })
    ship.setRotation({ 0, 0, 0 })
end

function TestMissionSetup:test_scanning_the_tracking_tokens()
    local env = table_({ 3, 3 })
    env.MissionSetup.setUp("needle-haystack")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    local token = missionObjects("Tracking token 1")[1]
    lu.assertEquals("Tracking token 1", token.memo)
    lu.assertNotNil(menuItem(token, "Scan"))
    -- no Rebel ship at range 1: nothing happens
    menuItem(token, "Scan").fn("Red")
    TTS.settle()
    lu.assertEquals(1, #TTS.messagesMatching("^HOTAC: No Rebel ship is at range 1 of Tracking token 1%.$"))
    lu.assertFalse(token.isDestroyed())
    -- Rebel 1 flies to each and scans it
    local rebel = shipsNamed("Rebel 1")[1]

    for i = 1, 6 do
        local t = missionObjects("Tracking token " .. i)[1]
        beside(rebel, t)
        menuItem(t, "Scan").fn("Red")
        TTS.settle()
        lu.assertTrue(t.isDestroyed(), "Tracking token " .. i .. " taken away")
    end
    lu.assertEquals(6, #TTS.messagesMatching("^Rebel 1 scans Tracking token %d: %d+, .*%+1 XP%.$"))
    for _, name in ipairs({ "Escape Pod", "Container" }) do
        local piece = missionObjects(name)[1]
        lu.assertNotNil(piece, name)
        lu.assertTrue(piece.getLock(), name .. " locked")
        lu.assertTrue(onBoard(piece))
    end
    echo()
    -- the Phantom squad comes next round
    lu.assertEquals(2, MissionPlan.squad(plan, "Phantom").arrival)
    lu.assertEquals(1, #TTS.messagesMatching("^Phantom arrives next round %(round 2%)%.$"))
    for _, m in ipairs(TTS.messages) do lu.assertTrue(#m.text <= 94, m.text) end
end

function TestMissionSetup:test_the_rd_station_and_docking_ports()
    local env, world = table_({ 3, 3, 3, 3, 3 })
    world.round = 3
    env.MissionSetup.setUp("cloak-dagger")
    TTS.settle()
    local rebel = shipsNamed("Rebel 1")[1]
    local tokens = 0
    for i = 1, 10 do
        local t = missionObjects("Tracking token " .. i)[1]
        if t then
            tokens = tokens + 1
            beside(rebel, t)
            menuItem(t, "Scan").fn("Blue")
            TTS.settle()
            lu.assertTrue(t.isDestroyed())
        end
    end
    lu.assertEquals(10, tokens)
    lu.assertEquals(1, #TTS.messagesMatching("the R&D Station is found!$"))
    for _, name in ipairs({ "Command Center", "Sensor Array", "Shield Generator", "Turbolaser Tower 1", "Turbolaser Tower 2" }) do
        local piece = missionObjects(name)[1]
        lu.assertNotNil(piece, name)
        lu.assertTrue(piece.getLock(), name .. " locked")
        lu.assertStrContains(piece.getDescription(), "Hull")
    end
    -- with 5 players, two Docking Ports, each launching a TIE Phantom as an AI ship
    for n = 1, 2 do
        lu.assertNotNil(missionObjects("Docking Port Turbolaser " .. n)[1])
        local ship = shipsNamed("Port " .. n)[1]
        lu.assertNotNil(ship, "Port " .. n)
        lu.assertEquals("tie-phantom", world.ai["Port " .. n].card)
        lu.assertTrue(onBoard(ship))
        lu.assertEquals(1, #TTS.messagesMatching("^Port " .. n .. " arrives at its Docking Port:$"))
    end
    lu.assertNotNil(env.MissionSetup.state().plan.deployed["Port 1"])
    echo()
end

function TestMissionSetup:test_finding_and_securing_the_spys_channel()
    local env, world = table_({ 3, 3 })
    world.round = 6
    env.MissionSetup.setUp("secure-holonet")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    local spy = nil
    for _, name in ipairs(plan.draws.channelNames) do
        local channel = missionObjects(name)[1]
        lu.assertNotNil(menuItem(channel, "Channel destroyed"), name)
        menuItem(channel, "Channel disabled").fn("Red")
        TTS.settle()
        lu.assertNil(menuItem(channel, "Channel disabled"))
        if plan.draws.identified then
            spy = channel
            break
        end
        lu.assertStrContains(channel.getName(), name .. " (channel ")
        -- greyed out: not the spy's
        lu.assertEquals(env.MissionSetup.LOOKS.cleared.tint, channel.getColorTint())
        lu.assertNil(rawget(channel, "__state").highlight)
    end
    lu.assertNotNil(spy)
    lu.assertStrContains(spy.getName(), "(spy's channel)")
    -- highlighted: the spy's
    lu.assertEquals(env.MissionSetup.LOOKS.found.tint, spy.getColorTint())
    lu.assertEquals(env.MissionSetup.LOOKS.found.highlight, rawget(spy, "__state").highlight)
    lu.assertEquals(7, MissionPlan.squad(plan, "Inspection").arrival)
    -- the Slicer Techs must be at range 1 to scan it
    local item = menuItem(spy, "Slicer Techs scan")
    lu.assertNotNil(item)
    item.fn("Red")
    TTS.settle()
    lu.assertEquals(1, #TTS.messagesMatching("^HOTAC: Slicer Techs isn't at range 1 of "))
    beside(shipsNamed("Slicer Techs")[1], spy)
    for _ = 1, 30 do
        if plan.draws.secured then break end
        menuItem(spy, "Slicer Techs scan").fn("Red")
        TTS.settle()
    end
    lu.assertTrue(plan.draws.secured)
    lu.assertEquals(1, #TTS.messagesMatching("the channel is secure!"))
    lu.assertEquals(env.MissionSetup.LOOKS.secured.highlight, rawget(spy, "__state").highlight)
    -- highlights aren't saved: a load gives them again
    spy.highlightOff()
    env.MissionSetup.restore(TTS.JSON.decode(TTS.JSON.encode(env.MissionSetup.save())))
    TTS.settle()
    lu.assertEquals(env.MissionSetup.LOOKS.secured.highlight, rawget(spy, "__state").highlight)
    lu.assertNil(menuItem(spy, "Slicer Techs scan"))
    echo()
end

function TestMissionSetup:test_the_defector_joins_the_rebels()
    local env, world = table_({ 3, 3, 3, 3 })
    env.MissionSetup.setUp("defector")
    TTS.settle()
    local plan = env.MissionSetup.state().plan
    local rebel = shipsNamed("Rebel 1")[1]
    rebel.setVar("owningPlayer", "Red")
    local defector = nil
    for _, name in ipairs(plan.draws.prototypes) do
        local ship = shipsNamed(name)[1]
        local items = env.HotacMission_ShipMenu({ ship = ship })
        lu.assertEquals("Scan", items[1].label)
        beside(rebel, ship)
        env.HotacMission_ShipAction({ ship = ship, action = items[1].id, color = "Red" })
        TTS.settle()
        if not plan.draws.defector then lu.assertEquals({}, env.HotacMission_ShipMenu({ ship = ship })) end
        if plan.draws.defector then
            defector = ship
            break
        end
    end
    lu.assertNotNil(defector)
    lu.assertEquals("The Defector", defector.getName())
    lu.assertNil(defector.getTable("HotacAI"))
    lu.assertFalse(defector.getVar("isAi"))
    lu.assertFalse(defector.getLock())
    lu.assertEquals("Red", defector.getVar("owningPlayer"))
    lu.assertEquals({ { id = "lost", label = "Destroyed" } }, env.HotacMission_ShipMenu({ ship = defector }))
    lu.assertEquals(1, #TTS.messagesMatching("^Rebel 1 scans Prototype %d: 1, the Defector! %+1 XP%.$"))
    for _, name in ipairs(plan.draws.prototypes) do
        local ship = shipsNamed(name)[1]
        if ship and ship ~= defector then
            local ai = ship.getTable("HotacAI")
            lu.assertEquals("strike", ai.behaviour)
            lu.assertEquals("The Defector", ai.objective)
            lu.assertEquals(defector.getGUID(), ai.objectiveGUID)
            lu.assertNil(ai.formation)
            lu.assertEquals({}, env.HotacMission_ShipMenu({ ship = ship }))
        end
    end
    -- other squads' ships have no such items
    lu.assertEquals({}, env.HotacMission_ShipMenu({ ship = shipsNamed("Alpha")[1] }))
    echo()
end

function TestMissionSetup:test_a_ships_own_menu_has_the_missions_items()
    local env = table_({ 3 })
    env.MissionSetup.setUp("defector")
    TTS.settle()
    local ship = shipsNamed("Prototype 1")[1]
    local script = TTS.loadScript("Ship.CompositeBase", ship)
    script.finished_setup = true
    script.isAi = true
    ship.setTable("Data", { Size = "small" })
    script.initContextMenu()
    lu.assertNotNil(menuItem(ship, "AI status"))
    lu.assertNotNil(menuItem(ship, "Scan"))
    lu.assertNotNil(menuItem(ship, "Destroyed unscanned"))
    -- it draws through Global
    menuItem(ship, "Destroyed unscanned").fn("Red")
    TTS.settle()
    lu.assertEquals(1, #TTS.messagesMatching("^Prototype 1 was number %d"))
    script.initContextMenu()
    lu.assertNil(menuItem(ship, "Scan"))
end

function TestMissionSetup:test_the_draws_are_saved_with_the_game()
    local env = table_({ 3, 3 })
    env.MissionSetup.setUp("needle-haystack")
    TTS.settle()
    local rebel = shipsNamed("Rebel 1")[1]
    local t1 = missionObjects("Tracking token 1")[1]
    beside(rebel, t1)
    menuItem(t1, "Scan").fn("Red")
    TTS.settle()
    local saved = TTS.JSON.decode(TTS.JSON.encode(env.MissionSetup.save()))
    local left = #env.MissionSetup.state().plan.draws.bags.signals
    -- the menus aren't saved
    local t2 = missionObjects("Tracking token 2")[1]
    t2.clearContextMenu()
    local env2 = TTS.loadGlobal("Test.HotAC.Mission.MissionHost")
    env2.SetHotacAI = function() end
    env2.MissionSetup.init({ newSpawner = function(list) Wait.frames(function() list.onComplete({}) end, 1) end })
    env2.MissionSetup.restore(saved)
    TTS.settle()
    lu.assertEquals(left, #env2.MissionSetup.state().plan.draws.bags.signals)
    lu.assertNotNil(menuItem(t2, "Scan"))
    beside(rebel, t2)
    menuItem(t2, "Scan").fn("Red")
    TTS.settle()
    lu.assertEquals(left - 1, #env2.MissionSetup.state().plan.draws.bags.signals)
    lu.assertTrue(t2.isDestroyed())
end

return { TestMissionSetup = TestMissionSetup }

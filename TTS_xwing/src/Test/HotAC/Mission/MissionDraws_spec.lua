-- The HOTAC missions' draw bags: scanning tracking tokens (Needle in a Haystack, Cloak and Dagger),
-- disabling holonet channels (Secure the Holonet Receiver) and scanning TIE Defenders (Defector), as the
-- xwing-hotac engine's mission scripts do. Pure Lua, no TTS.
local lu = require("Test.luaunit")
local Data = require("Game.HotAC.Mission.MissionData")
local MissionPlan = require("Game.HotAC.Mission.MissionPlan")
local MissionDraws = require("Game.HotAC.Mission.MissionDraws")

local function newPlan(id, players, seed)
    return MissionPlan.new(Data, id, { players = players, rebelInit = 3, seed = seed or 7 })
end

local function sorted(list)
    local out = {}
    for i, x in ipairs(list) do out[i] = x end
    table.sort(out)
    return out
end

local function ids(actions)
    local out = {}
    for _, a in ipairs(actions) do out[#out + 1] = a.id end
    return out
end

local function texts(res)
    local out = {}
    for _, line in ipairs(res.say) do out[#out + 1] = line[1] end
    return table.concat(out, " ")
end

local function ctx(kind, extra)
    local c = { kind = kind, scanner = "Rebel 1", pilot = true, at = { x = 400, y = 300 }, round = 4, rebels = { { x = 457, y = 860 } } }
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

local TestMissionDraws = {}

function TestMissionDraws:test_the_missions_with_a_bag()
    local with = {}
    for _, m in ipairs(Data.missions) do
        if m.draws then with[#with + 1] = m.id end
        lu.assertEquals(m.draws ~= nil, m.bags ~= nil, m.id)
    end
    lu.assertEquals({ "needle-haystack", "cloak-dagger", "secure-holonet", "defector" }, with)
    -- each fills its plan's bags for its player count
    for _, id in ipairs(with) do
        for players = 1, 6 do
            local plan = newPlan(id, players)
            lu.assertNotNil(plan.draws, id)
            for key, list in pairs(MissionPlan.missionById(Data, id).bags[players]) do
                lu.assertEquals(list, sorted(plan.draws.bags[key]), id .. " " .. key)
            end
        end
    end
    lu.assertNil(newPlan("local-trouble", 3).draws)
    lu.assertNil(MissionDraws.status(newPlan("local-trouble", 3)))
end

function TestMissionDraws:test_a_number_for_each_prototype()
    -- the engine's bag has a number per TIE Defender of the Prototype squad: the plan's squad has as many
    for players = 1, 6 do
        local plan = newPlan("defector", players)
        local squad = MissionPlan.squad(plan, "Prototype")
        lu.assertEquals(#squad.ships, #plan.draws.bags.defector, players .. " players")
        lu.assertEquals(#squad.ships, #MissionDraws.ships(plan))
    end
end

function TestMissionDraws:test_needle_in_a_haystack()
    local plan = newPlan("needle-haystack", 2)
    lu.assertEquals({ 1, 2, 9, 10, 11, 12 }, sorted(plan.draws.bags.signals))
    lu.assertEquals({ "scan" }, ids(MissionDraws.actions(plan, "Tracking token 1", "token")))
    lu.assertEquals("rebel", MissionDraws.actions(plan, "Tracking token 1", "token")[1].scanner)
    lu.assertEquals({}, MissionDraws.actions(plan, "Escape Pod", "token"))
    lu.assertEquals({}, MissionDraws.actions(plan, "Tracking token 1", "ship"))
    local found = {}
    for i = 1, 6 do
        local key = "Tracking token " .. i
        local res = MissionDraws.perform(plan, Data, key, "scan", ctx("token"))
        lu.assertTrue(res.remove)
        lu.assertStrContains(texts(res), "Rebel 1 scans " .. key .. ": ")
        lu.assertStrContains(texts(res), "+1 XP")
        for _, p in ipairs(res.place) do
            found[p.token] = (found[p.token] or 0) + 1
            lu.assertEquals(400, p.x)
            lu.assertEquals(300, p.y)
            if p.token == "pod" then
                -- the Phantom squad comes next round
                lu.assertEquals({ squad = "Phantom", round = 5 }, res.arrive)
                lu.assertStrContains(texts(res), "the Escape Pod!")
                lu.assertStrContains(texts(res), "Phantom arrives next round (round 5).")
            end
        end
        -- scanned once
        lu.assertEquals({}, MissionDraws.actions(plan, key, "token"))
        lu.assertNil(MissionDraws.perform(plan, Data, key, "scan", ctx("token")))
    end
    lu.assertEquals({ pod = 1, container = 1 }, found)
    lu.assertEquals(0, #plan.draws.bags.signals)
    lu.assertStrContains(MissionDraws.status(plan), "Escape Pod found, Container found")
end

function TestMissionDraws:test_the_recovery_ship_earns_no_xp()
    local plan = newPlan("needle-haystack", 1)
    local res = MissionDraws.perform(plan, Data, "Tracking token 1", "scan", ctx("token", { scanner = "Recovery Ship", pilot = false }))
    lu.assertStrContains(texts(res), "Recovery Ship scans Tracking token 1")
    lu.assertFalse(texts(res):find("XP", 1, true) ~= nil)
end

function TestMissionDraws:test_cloak_and_dagger_station_and_ports()
    -- 5 players: two Docking Ports (1 and 2); 3 is a false signal
    local plan = newPlan("cloak-dagger", 5)
    local station, squads, falses = {}, {}, 0
    for i = 1, 10 do
        local at = { x = 30, y = 880 } -- by the south-west corner: the station keeps in from the edges
        local res = MissionDraws.perform(plan, Data, "Tracking token " .. i, "scan", ctx("token", { at = at }))
        lu.assertTrue(res.remove)
        for _, p in ipairs(res.place) do
            lu.assertEquals("emplacement", p.kind)
            lu.assertNotNil(p.hull)
            if p.name:find("^Docking Port") then
                lu.assertEquals("turbolaser", p.type)
            else
                station[#station + 1] = p
            end
        end
        if res.squad then
            squads[#squads + 1] = res.squad
            lu.assertEquals("tie-phantom", res.squad.card)
            lu.assertEquals(1, res.squad.count)
        end
        if texts(res):find("false signal", 1, true) then falses = falses + 1 end
    end
    lu.assertEquals(5, #station)
    local names = {}
    for _, p in ipairs(station) do
        names[#names + 1] = p.name
        lu.assertTrue(p.x >= 1.6 * 101.6 - 1.1 * 101.6 and p.y <= 914.4 - 1.6 * 101.6 + 0.5 * 101.6, p.name)
    end
    table.sort(names)
    lu.assertEquals({ "Command Center", "Sensor Array", "Shield Generator", "Turbolaser Tower 1", "Turbolaser Tower 2" }, names)
    lu.assertEquals(2, #squads)
    lu.assertEquals(5, falses) -- 3-7
    lu.assertTrue(plan.draws.station)
    lu.assertStrContains(MissionDraws.status(plan), "Station signals: 3 of 3, Docking Ports: 2 of 2")
end

function TestMissionDraws:test_cloak_and_dagger_has_no_ports_for_three_players()
    local plan = newPlan("cloak-dagger", 3)
    for i = 1, 10 do
        local res = MissionDraws.perform(plan, Data, "Tracking token " .. i, "scan", ctx("token"))
        lu.assertNil(res.squad)
    end
end

function TestMissionDraws:test_a_station_turret_faces_the_nearest_rebel()
    local plan = newPlan("cloak-dagger", 3)
    plan.draws.aside = { 10, 11 }
    plan.draws.bags.signals = { 12 }
    -- a Rebel due south of the station
    local res = MissionDraws.perform(plan, Data, "Tracking token 1", "scan", ctx("token", { at = { x = 457, y = 400 }, rebels = { { x = 457, y = 800 } } }))
    for _, p in ipairs(res.place) do
        if p.name == "Shield Generator" then lu.assertAlmostEquals(180, p.h, 10) end
    end
end

function TestMissionDraws:test_secure_the_holonet()
    local plan = newPlan("secure-holonet", 3)
    lu.assertEquals({ 1, 2, 3, 10, 11, 12 }, sorted(plan.draws.bags.holonet))
    local channels = plan.draws.channelNames
    lu.assertEquals(6, #channels) -- a relay per player, and three sensor arrays
    lu.assertEquals({ "disable", "destroy" }, ids(MissionDraws.actions(plan, "Sensor Array 1", "emplacement")))
    lu.assertEquals({}, MissionDraws.actions(plan, "Sensor Array 1", "token"))
    lu.assertEquals({}, MissionDraws.actions(plan, "Slicer Techs", "ship"))
    -- the bag always has the 12 until the spy's channel is found
    local spy = nil
    for _, name in ipairs(channels) do
        local res = MissionDraws.perform(plan, Data, name, "disable", ctx("emplacement"))
        lu.assertNotNil(res.rename)
        if plan.draws.identified == name then
            spy = name
            lu.assertEquals(name .. " (spy's channel)", res.rename)
            lu.assertEquals({ squad = "Inspection", round = 5 }, res.arrive)
            lu.assertStrContains(texts(res), "Inspection arrives next round (round 5).")
            break
        end
        lu.assertStrContains(texts(res), name .. " disabled: channel ")
        lu.assertEquals({ "destroy" }, ids(MissionDraws.actions(plan, name, "emplacement")))
    end
    lu.assertNotNil(spy)
    lu.assertTrue(#plan.draws.bags.holonet > 0)
    lu.assertEquals({ "secure", "destroy" }, ids(MissionDraws.actions(plan, spy, "emplacement")))
    lu.assertEquals("Slicer Techs", MissionDraws.actions(plan, spy, "emplacement")[1].scanner)
    lu.assertStrContains(MissionDraws.status(plan), "Spy's channel found.")
    local looks = MissionDraws.looks(plan)
    lu.assertEquals("found", looks[spy])
    for _, name in ipairs(channels) do
        if name ~= spy then lu.assertEquals((plan.draws.channels[name] or {}).disabled ~= nil and "cleared" or nil, looks[name], name) end
    end
    -- the Slicer Techs draw until the 12 comes up; what isn't 12 goes back
    local before = #plan.draws.bags.holonet
    for _ = 1, 50 do
        local res = MissionDraws.perform(plan, Data, spy, "secure", ctx("emplacement", { scanner = "Slicer Techs", pilot = false }))
        if plan.draws.secured then
            lu.assertStrContains(texts(res), "the channel is secure!")
            break
        end
        lu.assertStrContains(texts(res), ": not yet.")
        lu.assertEquals(before, #plan.draws.bags.holonet)
    end
    lu.assertTrue(plan.draws.secured)
    lu.assertEquals({ "destroy" }, ids(MissionDraws.actions(plan, spy, "emplacement")))
end

function TestMissionDraws:test_a_second_twelve_goes_back()
    local plan = newPlan("secure-holonet", 2)
    plan.draws.identified = "Sensor Array 3"
    plan.draws.bags.holonet = { 12, 4 }
    local res = MissionDraws.perform(plan, Data, "Sensor Array 1", "disable", ctx("emplacement"))
    lu.assertEquals("Sensor Array 1 (channel 4)", res.rename)
    lu.assertEquals({ 12 }, plan.draws.bags.holonet)
end

function TestMissionDraws:test_destroying_the_spys_channel_fails_the_mission()
    local plan = newPlan("secure-holonet", 2)
    plan.draws.bags.holonet = { 12 }
    local res = MissionDraws.perform(plan, Data, "Satellite Relay 1", "destroy", ctx("emplacement"))
    lu.assertTrue(plan.draws.lost)
    lu.assertStrContains(texts(res), "the mission fails")
    lu.assertStrContains(texts(res), "All players lose 1 XP.")
    lu.assertEquals({}, MissionDraws.actions(plan, "Satellite Relay 1", "emplacement"))
    lu.assertEquals("destroyed", MissionDraws.looks(plan)["Satellite Relay 1"])
    lu.assertEquals({}, MissionDraws.looks(newPlan("needle-haystack", 2)))
end

function TestMissionDraws:test_defector()
    local plan = newPlan("defector", 6)
    local ships = MissionDraws.ships(plan)
    lu.assertEquals(4, #ships)
    lu.assertEquals({ "scan", "destroyed" }, ids(MissionDraws.actions(plan, ships[1], "ship")))
    lu.assertEquals({}, MissionDraws.actions(plan, "Alpha 1", "ship"))
    local defector = nil
    for _, name in ipairs(ships) do
        local res = MissionDraws.perform(plan, Data, name, "scan", ctx("ship"))
        lu.assertStrContains(texts(res), "Rebel 1 scans " .. name .. ": ")
        lu.assertStrContains(texts(res), "+1 XP")
        lu.assertEquals({}, MissionDraws.actions(plan, name, "ship"))
        if res.defect then
            defector = name
            lu.assertEquals("The Defector", res.defect)
            lu.assertEquals(3, #res.strike)
            for _, other in ipairs(res.strike) do lu.assertNotEquals(name, other) end
            break
        end
    end
    lu.assertNotNil(defector)
    -- once she's found, the rest can't be scanned
    for _, name in ipairs(ships) do lu.assertEquals({}, MissionDraws.actions(plan, name, "ship")) end
    lu.assertStrContains(MissionDraws.status(plan), "is with you")
    -- her destruction now fails the mission
    lu.assertEquals({ "lost" }, ids(MissionDraws.actions(plan, "The Defector", "ship")))
    lu.assertEquals("The Defector", MissionDraws.ships(plan)[5])
    local res = MissionDraws.perform(plan, Data, "The Defector", "lost", ctx("ship"))
    lu.assertStrContains(texts(res), "The mission fails.")
    lu.assertTrue(plan.draws.dead)
    lu.assertEquals({}, MissionDraws.actions(plan, "The Defector", "ship"))
    lu.assertEquals("The Defector is dead.", MissionDraws.status(plan))
end

function TestMissionDraws:test_a_defender_destroyed_before_contact()
    local plan = newPlan("defector", 4)
    plan.draws.bags.defector = { 1 }
    local ship = MissionDraws.ships(plan)[2]
    local res = MissionDraws.perform(plan, Data, ship, "destroyed", ctx("ship"))
    lu.assertTrue(plan.draws.dead)
    lu.assertNil(res.defect)
    lu.assertStrContains(texts(res), "the Defector is dead")
    lu.assertEquals({}, MissionDraws.actions(plan, MissionDraws.ships(plan)[1], "ship"))
end

function TestMissionDraws:test_draws_follow_the_plans_seed()
    local a, b = newPlan("needle-haystack", 3, 99), newPlan("needle-haystack", 3, 99)
    for i = 1, 7 do
        local ra = MissionDraws.perform(a, Data, "Tracking token " .. i, "scan", ctx("token"))
        local rb = MissionDraws.perform(b, Data, "Tracking token " .. i, "scan", ctx("token"))
        lu.assertEquals(texts(ra), texts(rb))
    end
end

function TestMissionDraws:test_a_squad_built_in_play()
    local plan = newPlan("cloak-dagger", 4)
    local squad = MissionPlan.addSquad(plan, Data, { name = "Port 1", card = "tie-phantom", count = 1, arrival = 3,
        at = { x = 300, y = 350, h = 180, label = "its Docking Port" } })
    lu.assertEquals("Port 1", squad.ships[1].name)
    lu.assertEquals("tie-phantom", squad.ships[1].card)
    local due = nil
    for _, r in ipairs(MissionPlan.reinforcements(plan, Data)) do
        if r.name == "Port 1" then due = r.arrival end
    end
    lu.assertEquals(3, due)
    local deployed = MissionPlan.deploy(plan, Data, "Port 1", {})
    lu.assertTrue(deployed.at)
    lu.assertEquals("its Docking Port", deployed.vector)
    lu.assertAlmostEquals(300, squad.ships[1].pose.x, 1e-6)
    lu.assertAlmostEquals(350, squad.ships[1].pose.y, 1e-6)
    lu.assertEquals(180, squad.ships[1].pose.h)
    -- its own number, after the mission's other ships
    local numbers = {}
    for _, s in ipairs(plan.squads) do
        for _, ship in ipairs(s.ships) do
            lu.assertNil(numbers[ship.number])
            numbers[ship.number] = true
        end
    end
end

return { TestMissionDraws = TestMissionDraws }

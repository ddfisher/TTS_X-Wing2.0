-- The HOTAC mission plan: squads built by the Campaign Book's tables, obstacles laid out
-- range 1 apart, squads placed in formation at their vectors. Pure Lua, no TTS.
local lu = require("Test.luaunit")
local Data = require("Game.HotAC.Mission.MissionData")
local MissionPlan = require("Game.HotAC.Mission.MissionPlan")
local Squads = require("Game.HotAC.Mission.Squads")
local Geometry = require("Game.HotAC.Mission.Geometry")
local Pieces = require("Game.HotAC.Mission.Pieces")

local function mission(id) return MissionPlan.missionById(Data, id) end

local function names(list)
    local out = {}
    for _, x in ipairs(list) do out[#out + 1] = x.name or x end
    return out
end

local function laidOut(id, players, seed)
    local plan = MissionPlan.new(Data, id, { players = players, rebelInit = 3, seed = seed })
    local kinds = MissionPlan.obstacleKinds(plan, Data, Data.shapes)
    return plan, kinds, MissionPlan.layOutObstacles(plan, Data, kinds, Data.shapes)
end

local TestMissionData = {}

function TestMissionData:test_every_mission_of_the_pack()
    lu.assertEquals(17, #Data.missions)
    lu.assertEquals("local-trouble", Data.missions[1].id)
    lu.assertStrContains(Data.source, "xwing-hotac@")
end

function TestMissionData:test_every_piece_has_a_tts_piece_or_pilot()
    for _, m in ipairs(Data.missions) do
        for _, s in ipairs(m.squads) do
            for _, v in ipairs(s.vectors) do
                lu.assertNotNil(MissionPlan.vector(m, v), m.id .. " " .. s.name .. " vector " .. v)
            end
        end
        for players = 1, 6 do
            for _, p in ipairs(m.pieces[players] or {}) do
                if p.kind == "emplacement" then
                    lu.assertNotNil(Pieces.EMPLACEMENTS[p.type], m.id .. " " .. p.name)
                elseif p.kind == "ally" then
                    lu.assertNotNil(Pieces.ALLY_PILOTS[p.ship], m.id .. " " .. p.name)
                end
            end
        end
    end
    for _, card in ipairs(Data.aiCards) do
        lu.assertNotNil(Pieces.IMPERIAL_PILOTS[card.id], card.id)
    end
    for _, kind in ipairs({ "asteroid", "debris" }) do
        for _, shape in ipairs(Data.shapes[kind]) do
            lu.assertNotNil(Pieces.OBSTACLES[shape.name], shape.name)
        end
    end
end

local TestMissionSquads = {}

-- The Campaign Book's squad tables (p28-29): columns by players, "4↑" upgrades by Initiative
function TestMissionSquads:test_columns_add_ships_by_players()
    local alpha = mission("local-trouble").squads[1]
    lu.assertEquals(1, #Squads.squadTypes(alpha, 1, 2))
    local more = #Squads.squadTypes(alpha, 6, 2)
    lu.assertTrue(more > 1)
end

function TestMissionSquads:test_the_same_seed_draws_the_same_squads()
    local a = MissionPlan.new(Data, "capture-officer", { players = 4, rebelInit = 4, seed = 99 })
    local b = MissionPlan.new(Data, "capture-officer", { players = 4, rebelInit = 4, seed = 99 })
    lu.assertEquals(a.squads, b.squads)
    lu.assertEquals(a.rngState, b.rngState)
end

function TestMissionSquads:test_ships_are_numbered_and_named_by_squad()
    local plan = MissionPlan.new(Data, "local-trouble", { players = 3, rebelInit = 2, seed = 5 })
    local number = 0
    for _, squad in ipairs(plan.squads) do
        for i, s in ipairs(squad.ships) do
            number = number + 1
            lu.assertEquals(number, s.number)
            lu.assertEquals(squad.name, s.squad)
            lu.assertEquals(Squads.shipName(squad.name, i), s.name)
            lu.assertTrue(s.init >= 1 and s.init <= 6)
        end
    end
end

function TestMissionSquads:test_elites_get_the_tiers_the_rebels_reach()
    local card = { basic = { init = 1, abilities = { { name = "A" } } }, elite = { init = 3, abilities = { { name = "B" } } },
        tiers = { { minInit = 4, init = 4, abilities = { { name = "C" } } }, { minInit = 6, init = 6, abilities = {} } } }
    lu.assertEquals(1, (Squads.pilotFor(card, false, 6)))
    local init, abilities = Squads.pilotFor(card, true, 3)
    lu.assertEquals(3, init)
    lu.assertEquals({ "A", "B" }, names(abilities))
    init, abilities = Squads.pilotFor(card, true, 5)
    lu.assertEquals(4, init)
    lu.assertEquals({ "A", "B", "C" }, names(abilities))
end

function TestMissionSquads:test_first_wave_and_reinforcements()
    local plan = MissionPlan.new(Data, "imperial-entanglements", { players = 4, rebelInit = 3, seed = 1 })
    lu.assertEquals({ "Alpha", "Beta" }, MissionPlan.firstWave(plan, Data))
    for _, name in ipairs(MissionPlan.firstWave(plan, Data)) do MissionPlan.deploy(plan, Data, name, {}) end
    -- by round, then the order of the table
    lu.assertEquals({ "Gamma", "Decimator", "Delta" }, names(MissionPlan.reinforcements(plan, Data)))
end

function TestMissionSquads:test_special_arrivals_come_last()
    local plan = MissionPlan.new(Data, "needle-haystack", { players = 4, rebelInit = 3, seed = 1 })
    local later = MissionPlan.reinforcements(plan, Data)
    lu.assertEquals("special", later[#later].arrival)
end

-- Revenge: no squad table, one Elite TIE Interceptor per player hunting a Rebel (p30)
function TestMissionSquads:test_revenge_sends_an_ace_after_each_pilot()
    local rebels = { { name = "Wedge", init = 3 }, { name = "Biggs", init = 5 }, { name = "Porkins", init = 2 } }
    local plan = MissionPlan.new(Data, "revenge", { players = 3, rebelInit = 3, seed = 8, rebels = rebels })
    lu.assertEquals({}, MissionPlan.firstWave(plan, Data))
    local later = MissionPlan.reinforcements(plan, Data)
    lu.assertEquals({ "Ace 1", "Ace 2", "Ace 3" }, names(later))
    local vectors, hunted = {}, {}
    for _, r in ipairs(later) do
        lu.assertEquals(1, r.arrival)
        lu.assertEquals(1, #r.vectors)
        lu.assertNil(vectors[r.vectors[1]], "no two Aces share a vector")
        vectors[r.vectors[1]] = true
        local ace = r.ships[1]
        lu.assertEquals("tie-interceptor", ace.card)
        lu.assertTrue(ace.elite)
        hunted[#hunted + 1] = ace.hunting
    end
    -- highest Initiative first
    lu.assertEquals({ "Biggs", "Wedge", "Porkins" }, hunted)
    lu.assertEquals("Biggs", MissionPlan.objectiveFor(plan, Data, "Ace 1"))
end

local TestMissionObstacles = {}

-- Every mission, at a few table sizes: its obstacles all down, range 1 apart (or its own spacing)
function TestMissionObstacles:test_every_mission_lays_out_range_1_apart()
    for _, m in ipairs(Data.missions) do
        for _, players in ipairs({ 1, 5 }) do
            local plan, kinds, obstacles = laidOut(m.id, players, 20 + players)
            lu.assertEquals(#kinds, #obstacles, m.id .. " " .. players .. "p: every obstacle placed")
            local spacing = m.obstacles.spacing or Geometry.RANGE
            for i = 1, #obstacles do
                local a = obstacles[i]
                lu.assertTrue(Geometry.insideBoard(a.poly), m.id .. ": on the board")
                for j = i + 1, #obstacles do
                    local b = obstacles[j]
                    local d
                    if a.kind == "mine" and b.kind == "mine" then
                        d = math.sqrt((a.pose.x - b.pose.x) ^ 2 + (a.pose.y - b.pose.y) ^ 2) - 80
                    else
                        d = Geometry.distance(a.poly, b.poly)
                    end
                    lu.assertTrue(d >= spacing - 2, string.format("%s %dp: %s and %s are %.1f mm apart", m.id, players, tostring(a.name or a.kind), tostring(b.name or b.kind), d))
                end
            end
            lu.assertNotNil(plan.rngState)
        end
    end
end

function TestMissionObstacles:test_asteroids_come_from_a_shuffled_stack()
    local plan = MissionPlan.new(Data, "sensor-net", { players = 2, rebelInit = 3, seed = 4 })
    local kinds = MissionPlan.obstacleKinds(plan, Data, Data.shapes)
    lu.assertEquals(12, #kinds)
    local seen = {}
    for _, k in ipairs(kinds) do
        lu.assertEquals("asteroid", k.kind)
        lu.assertNil(seen[k.name], "each of the 12 asteroids once")
        seen[k.name] = true
    end
end

function TestMissionObstacles:test_sensor_beacons_sit_on_asteroids()
    local plan, _, obstacles = laidOut("sensor-net", 2, 6)
    local pieces = MissionPlan.pieces(plan, Data, obstacles)
    local beacons = 0
    for _, p in ipairs(pieces) do
        if p.type == "beacon" then
            beacons = beacons + 1
            local on = false
            for _, o in ipairs(obstacles) do
                if o.index == p.onObstacle then on = o.pose.x == p.x and o.pose.y == p.y end
            end
            lu.assertTrue(on)
        end
    end
    lu.assertEquals(4, beacons)
end

function TestMissionObstacles:test_tread_softly_meshes_three_minefields_a_player()
    local plan = MissionPlan.new(Data, "tread-softly", { players = 2, rebelInit = 3, seed = 2 })
    local pieces = MissionPlan.pieces(plan, Data, {})
    local mines = {}
    for _, p in ipairs(pieces) do
        if p.kind == "minefield" then mines[#mines + 1] = p end
    end
    lu.assertEquals(6, #mines)
    for i = 1, #mines do
        for j = i + 1, #mines do
            local d = math.sqrt((mines[i].x - mines[j].x) ^ 2 + (mines[i].y - mines[j].y) ^ 2) - 80
            lu.assertTrue(d >= 100 - 1e-6)
        end
    end
end

local TestMissionDeploy = {}

local function occupiedBy(obstacles)
    local out = {}
    for _, o in ipairs(obstacles) do out[#out + 1] = o.poly end
    return out
end

function TestMissionDeploy:test_a_squad_sets_up_in_formation_at_its_vector()
    local plan, _, obstacles = laidOut("capture-officer", 4, 3)
    local occupied = occupiedBy(obstacles)
    local name = MissionPlan.firstWave(plan, Data)[1]
    local d = MissionPlan.deploy(plan, Data, name, occupied)
    local m = mission("capture-officer")
    local vector = MissionPlan.vector(m, d.vector)
    lu.assertNotNil(vector)
    for i, s in ipairs(d.ships) do
        lu.assertEquals(vector.h, s.pose.h)
        lu.assertEquals(d.vector, s.vector)
        lu.assertStrContains(s.formation, name .. ":")
        local square = Geometry.square(s.pose, s.base)
        lu.assertTrue(Geometry.insideBoard(square))
        -- near its vector (formations are side by side, 130 mm apart)
        lu.assertTrue(math.abs(s.pose.x - vector.x) + math.abs(s.pose.y - vector.y) < 700)
        for j = i + 1, #d.ships do
            lu.assertFalse(Geometry.overlaps(square, Geometry.square(d.ships[j].pose, d.ships[j].base)))
        end
        for _, o in ipairs(obstacles) do
            lu.assertFalse(Geometry.overlaps(square, o.poly), s.name .. " clear of the obstacles")
        end
    end
    lu.assertEquals(d.vector, plan.deployed[name])
    lu.assertNil(MissionPlan.deploy(plan, Data, name, occupied), "a squad arrives once")
end

function TestMissionDeploy:test_formations_split_by_type_and_initiative_four_at_most()
    local ships = {}
    for i = 1, 6 do ships[i] = { name = "S" .. i, number = i, squad = "S", card = "tie-fighter", init = 1 } end
    ships[7] = { name = "S7", number = 7, squad = "S", card = "tie-fighter", init = 3 }
    local groups = Squads.formations(ships)
    lu.assertEquals({ 4, 2, 1 }, { #groups[1], #groups[2], #groups[3] })
end

function TestMissionDeploy:test_strike_squads_go_for_the_mission_ally()
    local plan = MissionPlan.new(Data, "imperial-entanglements", { players = 2, rebelInit = 3, seed = 3 })
    for _, s in ipairs(plan.squads) do
        if s.ai == "strike" then
            lu.assertEquals("Quantum Storm", MissionPlan.objectiveFor(plan, Data, s.name))
        end
    end
end

function TestMissionDeploy:test_a_plan_survives_saving_as_json()
    local TTS = require("Test.Offline.TTS")
    local plan = MissionPlan.new(Data, "bait", { players = 3, rebelInit = 4, seed = 12 })
    for _, name in ipairs(MissionPlan.firstWave(plan, Data)) do MissionPlan.deploy(plan, Data, name, {}) end
    local saved = TTS.JSON.decode(TTS.JSON.encode(plan))
    saved.deployed = saved.deployed or {}
    lu.assertEquals(names(MissionPlan.reinforcements(plan, Data)), names(MissionPlan.reinforcements(saved, Data)))
    local next1 = MissionPlan.reinforcements(plan, Data)[1].name
    local a = MissionPlan.deploy(plan, Data, next1, {})
    local b = MissionPlan.deploy(saved, Data, next1, {})
    lu.assertEquals(a.vector, b.vector)
    lu.assertEquals(a.ships[1].pose, b.ships[1].pose)
end

local TestMissionText = {}

function TestMissionText:test_squads_are_described_for_the_players()
    local plan = MissionPlan.new(Data, "local-trouble", { players = 1, rebelInit = 2, seed = 1 })
    local lines = MissionPlan.describeSquad(Data, plan.squads[1])
    lu.assertStrContains(lines[1], "Alpha 1: TIE/ln Fighter, Initiative 1")
    lu.assertEquals("round 3", MissionPlan.arrivalText(3))
    lu.assertEquals("Friendly territory, 10 turns", MissionPlan.territoryText(mission("local-trouble")))
end

-- Cloud edges (Needle in a Haystack): each goes with its flat side against a side of the board.
local TestCloudEdges = {}

--- Half a cloud: flat along y = 0 from -w to w, bulging to y = depth.
local function halfCloud(w, depth)
    local out = { { -w, 0 } }
    for k = 1, 11 do
        local a = math.pi * k / 12
        out[#out + 1] = { -w * math.cos(a), depth * math.sin(a) }
    end
    out[#out + 1] = { w, 0 }
    return out
end

--- Which side of the board the flat side of a placed half cloud lies against, or nil.
local function sideAgainst(outline, pose)
    local w = outline[1][1]
    local ends = Geometry.placeShape({ { w, 0 }, { -w, 0 } }, pose)
    local B = Geometry.BOARD
    local near = function(v, at) return math.abs(v - at) < 0.5 end
    if near(ends[1].y, 0) and near(ends[2].y, 0) then return "N" end
    if near(ends[1].y, B) and near(ends[2].y, B) then return "S" end
    if near(ends[1].x, 0) and near(ends[2].x, 0) then return "W" end
    if near(ends[1].x, B) and near(ends[2].x, B) then return "E" end
    return nil
end

function TestCloudEdges:test_cloud_edges_lie_flat_against_a_side()
    local shapes = { asteroid = Data.shapes.asteroid, debris = Data.shapes.debris, gas = {} }
    for i, g in ipairs(Data.shapes.gas) do shapes.gas[i] = { name = "Cloud " .. i, poly = g.poly } end
    for i = 1, 4 do
        shapes.gas[#shapes.gas + 1] = { name = "Cloud Edge " .. i, poly = halfCloud(60 + 15 * i, 50 + 5 * i), edge = true }
    end
    local sides = {}
    for seed = 1, 12 do
        local plan = MissionPlan.new(Data, "needle-haystack", { players = 3, rebelInit = 3, seed = seed })
        local kinds = MissionPlan.obstacleKinds(plan, Data, shapes)
        local placed = MissionPlan.layOutObstacles(plan, Data, kinds, shapes)
        local edges = 0
        for _, o in ipairs(placed) do
            lu.assertTrue(Geometry.insideBoard(o.poly), "seed " .. seed .. " " .. o.name)
            if kinds[o.index].edge then
                edges = edges + 1
                local side = sideAgainst(shapes.gas[o.shape].poly, o.pose)
                lu.assertNotNil(side, "seed " .. seed .. " " .. o.name .. " isn't flat against a side")
                sides[side] = true
            end
        end
        for _, k in ipairs(kinds) do
            if k.edge then lu.assertTrue(edges > 0) end
        end
        -- the rest still range 1 apart from the edges' clouds
        for i = 1, #placed do
            for j = i + 1, #placed do
                lu.assertTrue(Geometry.closestPoints(placed[i].poly, placed[j].poly) >= Geometry.RANGE - 0.5,
                    "seed " .. seed .. ": " .. placed[i].name .. " and " .. placed[j].name)
            end
        end
    end
    -- any side of the board
    local n = 0
    for _ in pairs(sides) do n = n + 1 end
    lu.assertTrue(n >= 3)
end

--- The engine's clouds cut for an edge go with their straight side (the heading it faces) against an
--- edge the area runs along: Needle in a Haystack's runs along the north, east and west edges.
function TestCloudEdges:test_the_engines_edge_clouds_go_against_the_areas_edges()
    local B = Geometry.BOARD
    local seen = {}
    for seed = 1, 10 do
        local _, kinds, placed = laidOut("needle-haystack", 2, seed)
        for _, o in ipairs(placed) do
            local shape = Data.shapes.gas[o.shape]
            if o.kind == "gas" and shape.edge then
                lu.assertEquals(shape.edge, kinds[o.index].edge)
                -- at least two corners (the straight side's ends) on one edge
                local on = { N = 0, E = 0, S = 0, W = 0 }
                for _, q in ipairs(o.poly) do
                    if q.y < 0.5 then on.N = on.N + 1 end
                    if q.x > B - 0.5 then on.E = on.E + 1 end
                    if q.y > B - 0.5 then on.S = on.S + 1 end
                    if q.x < 0.5 then on.W = on.W + 1 end
                end
                local side = nil
                for k, n in pairs(on) do if n >= 2 then side = k end end
                lu.assertNotNil(side, "seed " .. seed .. " " .. o.name)
                lu.assertNotEquals("S", side)
                -- the straight side faces out of that edge
                local out = (o.pose.h + shape.edge) % 360
                lu.assertAlmostEquals(({ N = 0, E = 90, S = 180, W = 270 })[side], out, 0.01)
                seen[side] = true
            end
        end
    end
    lu.assertTrue(seen.N and seen.E and seen.W)
end

--- A measured edge piece gives its flat side, which needn't be its longest, and the mat's edge is a little in.
function TestCloudEdges:test_the_measured_flat_side_goes_against_the_mat_edge()
    local ObstacleLayout = require("Game.HotAC.Mission.ObstacleLayout")
    local B = Geometry.BOARD
    -- flat along x = -50; the side from (-50, 50) to (100, 80) is longer
    local outline = { { -50, -50 }, { -50, 50 }, { 100, 80 }, { 60, -40 }, flat = { x = -1, y = 0 } }
    local inset = 2.15
    local Random = require("Game.HotAC.Mission.Random")
    local sides = {}
    local rng = Random.new(7)
    for seed = 1, 20 do
        local placed = ObstacleLayout.layOut({ area = { x = 0, y = 0, w = B, h = B } },
            { { outline = outline, turnable = true, edge = true, inset = inset } }, {}, rng)
        local p = placed[1]
        lu.assertNotEquals(false, p)
        local ends = Geometry.placeShape({ { -50, -50 }, { -50, 50 } }, p.pose)
        local function near(v, at) return math.abs(v - at) < 0.05 end
        local side = (near(ends[1].y, inset) and near(ends[2].y, inset) and "N")
            or (near(ends[1].y, B - inset) and near(ends[2].y, B - inset) and "S")
            or (near(ends[1].x, inset) and near(ends[2].x, inset) and "W")
            or (near(ends[1].x, B - inset) and near(ends[2].x, B - inset) and "E")
        lu.assertTrue(side ~= false and side ~= nil, "seed " .. seed)
        sides[side] = true
        -- the whole piece on the mat
        for _, q in ipairs(p.poly) do
            lu.assertTrue(q.x >= inset - 0.05 and q.x <= B - inset + 0.05 and q.y >= inset - 0.05 and q.y <= B - inset + 0.05)
        end
    end
    local n = 0
    for _ in pairs(sides) do n = n + 1 end
    lu.assertTrue(n >= 3)
end

-- The Imperial Pilot deck on the table: one card per ship type for the whole mission

local TestPilotDeck = {}

local TABLE_CARDS = Pieces.IMPERIAL_PILOT_DECK.cards

local function pilotById(id)
    for _, p in ipairs(Data.pilotDeck) do
        if p.id == id then return p end
    end
    return nil
end

function TestPilotDeck:test_every_card_of_the_deck_is_one_of_the_engines_pilots()
    local perType = {}
    local ids = {}
    for _, c in ipairs(TABLE_CARDS) do
        local p = pilotById(c.pilot)
        lu.assertNotNil(p, c.pilot)
        lu.assertNil(ids[c.id], "card " .. c.id .. " twice")
        ids[c.id] = true
        perType[p.card] = (perType[p.card] or 0) + 1
    end
    lu.assertEquals(24, #TABLE_CARDS)
    lu.assertEquals({
        ["lambda"] = 4, ["tie-advanced"] = 4, ["tie-bomber"] = 4,
        ["tie-defender"] = 4, ["tie-interceptor"] = 4, ["tie-phantom"] = 4,
    }, perType)
end

function TestPilotDeck:test_a_type_the_deck_has_draws_only_its_cards()
    local deck = Squads.newDeck(Data, nil, TABLE_CARDS)
    local inDeck = {}
    for _, c in ipairs(TABLE_CARDS) do inDeck[c.id] = c.pilot end
    -- every Interceptor in the deck is one of the table's cards, and the one it has twice comes up twice
    local interceptors = Squads.pilotsFor(deck, "tie-interceptor")
    lu.assertEquals(4, #interceptors)
    for _, p in ipairs(interceptors) do lu.assertEquals(inDeck[p.cardId], p.id) end
    local lambdas = {}
    for _, p in ipairs(Squads.pilotsFor(deck, "lambda")) do lambdas[#lambdas + 1] = p.id end
    table.sort(lambdas)
    lu.assertEquals({
        "t-4a-lambda-class-shuttle-p12-1", "t-4a-lambda-class-shuttle-p12-2",
        "t-4a-lambda-class-shuttle-p12-3", "t-4a-lambda-class-shuttle-p12-3",
    }, lambdas)
    -- a type it has none of draws from the engine's cards
    local vt49 = Squads.pilotsFor(deck, "vt-49")
    lu.assertEquals(3, #vt49)
    for _, p in ipairs(vt49) do lu.assertNil(p.cardId) end
end

--- Every carded ship of a plan by type: { [card] = { ships } }
local function byType(plan)
    local out = {}
    for _, sq in ipairs(plan.squads) do
        for _, s in ipairs(sq.ships) do
            if s.card ~= "tie-fighter" and not s.noCard then
                out[s.card] = out[s.card] or {}
                table.insert(out[s.card], s)
            end
        end
    end
    return out
end

function TestPilotDeck:test_each_type_flies_one_card_in_every_squad_of_the_mission()
    local inDeck = {}
    for _, c in ipairs(TABLE_CARDS) do inDeck[c.id] = c.pilot end
    local shared = 0
    for _, m in ipairs(Data.missions) do
        for seed = 1, 8 do
            local plan = MissionPlan.new(Data, m.id, { players = 6, rebelInit = 5, seed = seed, tableCards = TABLE_CARDS })
            for card, ships in pairs(byType(plan)) do
                local first = ships[1]
                local squads = {}
                for _, s in ipairs(ships) do
                    lu.assertEquals(first.pilot, s.pilot, m.id .. " " .. card)
                    lu.assertEquals(first.pilotCardId, s.pilotCardId, m.id .. " " .. card)
                    squads[s.squad] = true
                end
                local n = 0
                for _ in pairs(squads) do n = n + 1 end
                if n > 1 then shared = shared + 1 end
                -- the plan keeps it, and a type the deck has flies one of its cards
                lu.assertEquals({ pilot = first.pilot, cardId = first.pilotCardId }, plan.typeCards[card])
                if card == "vt-49" or card == "tie-advanced-v1" then
                    lu.assertNil(first.pilotCardId)
                else
                    lu.assertEquals(inDeck[first.pilotCardId], first.pilot, m.id .. " " .. card)
                end
            end
        end
    end
    -- types in more than one squad came up
    lu.assertTrue(shared > 20)
end

function TestPilotDeck:test_the_card_is_random()
    local seen = {}
    for seed = 1, 40 do
        local plan = MissionPlan.new(Data, "pride-empire", { players = 4, rebelInit = 3, seed = seed, tableCards = TABLE_CARDS })
        seen[plan.typeCards["tie-defender"].cardId] = true
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    lu.assertEquals(4, n)
end

function TestPilotDeck:test_a_squad_added_in_play_flies_the_missions_card()
    local plan = MissionPlan.new(Data, "cloak-dagger", { players = 4, rebelInit = 3, seed = 3, tableCards = TABLE_CARDS })
    local phantom = plan.typeCards["tie-phantom"]
    lu.assertNotNil(phantom)
    local squad = MissionPlan.addSquad(plan, Data, { name = "Docking Port", card = "tie-phantom", arrival = 2, at = { x = 0, y = 0, h = 0 } })
    lu.assertEquals(phantom.pilot, squad.ships[1].pilot)
    lu.assertEquals(phantom.cardId, squad.ships[1].pilotCardId)
end

function TestPilotDeck:test_without_the_deck_ships_fly_the_engines_cards()
    local plan = MissionPlan.new(Data, "pride-empire", { players = 4, rebelInit = 3, seed = 5 })
    local defenders = byType(plan)["tie-defender"]
    lu.assertTrue(#defenders > 1)
    for _, s in ipairs(defenders) do
        lu.assertNil(s.pilotCardId)
        lu.assertEquals(defenders[1].pilot, s.pilot)
    end
end


return {
    TestPilotDeck = TestPilotDeck,
    TestMissionData = TestMissionData,
    TestMissionSquads = TestMissionSquads,
    TestMissionObstacles = TestMissionObstacles,
    TestMissionDeploy = TestMissionDeploy,
    TestMissionText = TestMissionText,
    TestCloudEdges = TestCloudEdges,
}

-- Tests for Game/HotAC/AI/AiController.lua, with a fake table (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local C = require("Game.HotAC.AI.AiController")
local G = require("Game.HotAC.AI.AiGeometry")
local M = require("Game.HotAC.AI.AiManeuver")
local BehaviourDB = require("Game.HotAC.AI.BehaviourDB")

local T = {}

local RS = BehaviourDB.rule_sets[1]
local TIE_DIAL = { 'wtl1', 'wtr1', 'wbl2', 'bs2', 'wbr2', 'wtl2', 'wtr2', 'wtl3', 'wbl3', 'bs3', 'wbr3', 'wtr3',
    'ws4', 'rk4', 'ws5', 'rk3' }
local BOARD = { minX = 0, maxX = 900, minZ = 0, maxZ = 900 }
local FACE_T, FACE_B, FACE_L, FACE_R = 180, 0, 90, 270

-- A rough model of where a maneuver ends: good enough to tell which edge it crosses
local function finalPose(pose, code)
    local m = M.parse(code)
    local dist = 40 * m.speed + 40
    local turn = 0
    if m.kind == 'b' then turn = 45 elseif m.kind == 't' then turn = 90 end
    if m.dir == 'l' then turn = -turn end
    local mid = pose.rot + turn / 2
    local f = G.forward(mid)
    local rot = pose.rot + turn
    if m.kind == 'k' then rot = rot + 180 end
    return { x = pose.x + f.x * dist, z = pose.z + f.z * dist, rot = rot % 360 }
end

-- A fake table for the controller
local function newWorld(opts)
    local w = { ships = {}, objects = {}, said = {}, rolls = opts and opts.rolls or {}, rolled = 0, hits = {}, board = BOARD }
    function w.add(s)
        s.size = s.size or 'small'
        s.moveSet = s.moveSet or TIE_DIAL
        s.stress = s.stress or 0
        s.config = s.config or {}
        s.side = s.side or 'imperial'
        s.init = s.init or 1
        table.insert(w.ships, s)
        w.objects[s.name] = s
        return s
    end
    local world = {}
    world.info = function(s) return s end
    world.aiShips = function()
        local out = {}
        for _, s in ipairs(w.ships) do
            if s.side == 'imperial' and not s.gone then table.insert(out, s) end
        end
        return out
    end
    world.board = function() return w.board end
    world.behaviour = function() return RS.ships['tielnfighter'] end
    world.ruleSet = function() return RS end
    local function dist(a, b) return math.sqrt((a.pose.x - b.pose.x) ^ 2 + (a.pose.z - b.pose.z) ^ 2) end
    world.range = function(a, b) return G.rangeBand(math.max(0, dist(a, b) - 40)) end
    world.selectTarget = function(s)
        local best, bd
        for _, o in ipairs(w.ships) do
            if o.side ~= s.side and (bd == nil or dist(s, o) < bd) then best, bd = o, dist(s, o) end
        end
        return best
    end
    world.strikeTarget = function(s, objectives)
        for _, o in ipairs(objectives) do
            local obj = w.objects[o]
            if obj and obj.pose then return obj end
        end
        return nil
    end
    world.findObject = function(objectives)
        for _, o in ipairs(objectives) do
            if w.objects[o] then return w.objects[o] end
        end
        return nil
    end
    world.position = function(obj) return obj.pose and { x = obj.pose.x, z = obj.pose.z } or obj.point end
    world.getShip = function(id)
        for _, s in ipairs(w.ships) do if s.id == id then return s end end
        return nil
    end
    world.targetBearing = function(s, t)
        local arc
        if G.inBullseye(s.pose, s.size, t.pose) then
            arc = 'bullseye'
        else
            arc = RS.degreesToArc(G.bearing(s.pose, t.pose)).target_arc
        end
        return { arc = arc, range = world.range(s, t), closing = G.inFrontOf(t.pose, t.size, s.pose), angle = G.bearing(s.pose, t.pose) }
    end
    world.finalPose = function(s, code) return finalPose(s.pose, code) end
    world.hitsObstacle = function(s, code) return w.hits[s.id .. ':' .. code] end
    world.startsOnObstacle = function() return false end
    world.d6 = function()
        w.rolled = w.rolled + 1
        return w.rolls[w.rolled] or 1
    end
    world.setConfig = function(s, cfg) s.config = cfg end
    world.setHeading = function(s, rot) s.pose.rot = rot end
    world.say = function(text) table.insert(w.said, text) end
    w.world = world
    return w
end

function T:test_flee_ai_facing_its_edge_flies_straight_off_at_fastest_speed_and_escapes()
    local w = newWorld()
    local s = w.add({ id = 'f', name = 'Shuttle', pose = { x = 450, z = 750, rot = FACE_T }, config = { behaviour = 'flee', fleeEdge = 'north' } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 300, rot = FACE_T } })
    local c = C.new(w.world)
    local plan = c:plan(s)
    lu.assertEquals(plan.move, 's5')
    lu.assertEquals(plan.escapes, 'T')
    lu.assertEquals(w.rolled, 0)
    local out = c:afterMove(s, plan, { full = true })
    lu.assertEquals(out.escaped, 'T')
    -- it's out of play: no longer in the activation order
    lu.assertEquals(c:remaining(), {})
end

function T:test_flee_ai_may_only_leave_by_its_own_edge()
    local w = newWorld({ rolls = { 6 } })
    -- facing the left edge at range 2, fleeing to the right edge, far away: whatever it rolls,
    -- it must not go off the left edge
    local s = w.add({ id = 'f', name = 'TIE', pose = { x = 150, z = 450, rot = FACE_L }, config = { behaviour = 'flee', fleeEdge = 'R' } })
    local c = C.new(w.world)
    local plan = c:plan(s)
    lu.assertFalse(G.offBoard(finalPose(s.pose, plan.move), 'small', BOARD))
    lu.assertNil(plan.escapes)
end

function T:test_flee_ai_with_no_edge_of_its_own_may_leave_by_any()
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 'f', name = 'TIE', pose = { x = 40, z = 450, rot = FACE_L }, config = { behaviour = 'flee' } })
    local plan = C.new(w.world):plan(s)
    lu.assertTrue(plan.anyEdge)
    lu.assertEquals(plan.escapes, 'L')
    -- with an edge of its own, only that one
    s.config.fleeEdge = 'R'
    lu.assertNil(C.new(w.world):plan(s).anyEdge)
end

function T:test_flee_to_an_object_heads_for_it_and_leaves_by_the_nearest_edge()
    local w = newWorld({ rolls = { 3 } })
    w.objects['Escape Point'] = { point = { x = 450, z = 880 } }
    local s = w.add({ id = 'f', name = 'TIE', pose = { x = 450, z = 200, rot = FACE_T }, config = { behaviour = 'flee', fleeTo = 'Escape Point' } })
    local plan = C.new(w.world):plan(s)
    -- straight ahead, range 4+: bullseye distant at its fastest
    lu.assertEquals(plan.move, 's5')
    lu.assertEquals(plan.exitEdge, 'T')
    lu.assertEquals(plan.point, { x = 450, z = 880 })
end

function T:test_attack_ai_keeps_to_the_board()
    -- target dead ahead and far: bullseye distant, a 5 straight, which would go off the top edge
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 'a', name = 'TIE', pose = { x = 450, z = 700, rot = FACE_T } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 452, z = 895, rot = FACE_B } })
    w.objects['X-Wing'].pose.z = 1300 -- (off the board, far ahead)
    local plan = C.new(w.world):plan(s)
    lu.assertNotEquals(plan.move, 's5')
    lu.assertFalse(G.offBoard(finalPose(s.pose, plan.move), 'small', BOARD))
    lu.assertStrContains(table.concat(plan.notes, '; '), 'would leave the board')
end

function T:test_a_ship_that_cant_stay_on_the_board_is_destroyed()
    local w = newWorld()
    w.board = { minX = 0, maxX = 100, minZ = 0, maxZ = 100 }
    local s = w.add({ id = 'a', name = 'TIE', pose = { x = 50, z = 50, rot = FACE_T } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 50, z = 300, rot = FACE_B } })
    local plan = C.new(w.world):plan(s)
    lu.assertTrue(plan.destroyed)
    lu.assertNil(plan.move)
end

function T:test_swerving_around_an_obstacle()
    -- the target dead ahead at range 2, closing: bullseye near, a 6 is a 2 straight. It hits an obstacle.
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 'a', name = 'TIE', pose = { x = 450, z = 300, rot = FACE_T } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 450, rot = FACE_B } })
    w.hits['a:s2'] = { name = 'Asteroid' }
    local plan = C.new(w.world):plan(s)
    lu.assertTrue(plan.move == 'bl2' or plan.move == 'br2')
    lu.assertNil(plan.obstacle)
    lu.assertEquals(plan.difficulty, 'w')
end

function T:test_ai_doesnt_swerve_for_a_gas_cloud()
    -- as above, but the obstacle is a gas cloud: it flies into it (p32) and suffers its effects
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 'a', name = 'TIE', pose = { x = 450, z = 300, rot = FACE_T } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 450, rot = FACE_B } })
    local gas = { name = 'Gas Cloud' }
    w.hits['a:s2'] = gas
    w.world.blocksMove = function(ship, code)
        local o = w.hits[ship.id .. ':' .. code]
        return o ~= nil and o.name ~= 'Gas Cloud'
    end
    local plan = C.new(w.world):plan(s)
    lu.assertEquals(plan.move, 's2')
    lu.assertEquals(plan.obstacle, gas)
end

function T:test_formation_shares_the_leaders_target_and_maneuver()
    local w = newWorld({ rolls = { 6, 1, 1, 1 } })
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    local x = w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 440, z = 450, rot = FACE_B } })
    local c = C.new(w.world)
    local ships, init = c:nextStep()
    lu.assertEquals(init, 1)
    lu.assertEquals(ships, { a1, a2 })
    local p1 = c:plan(a1)
    lu.assertEquals(p1.move, 's2')
    lu.assertEquals(w.rolled, 1)
    c:afterMove(a1, p1, { full = true })
    local p2 = c:plan(a2)
    lu.assertEquals(p2.move, 's2')
    lu.assertEquals(p2.target, x)
    lu.assertEquals(w.rolled, 1) -- it didn't roll
    lu.assertTrue(p2.inFormation)
    lu.assertEquals(p2.notes, {})
    lu.assertEquals(p2.goal, { verb = 'targets', name = 'X-Wing' })
    -- the table roll is detail for debugging, not for the chat
    lu.assertStrContains(table.concat(p1.debug, '; '), 'table, rolled')
    lu.assertEquals(p1.notes, {})
end

function T:test_a_stressed_follower_cant_fly_a_red_formation_maneuver()
    -- target behind at range 1: back_right near is { [1] = 'k4', ... }: the leader rolls a 1, a red 4 K-turn
    local w = newWorld({ rolls = { 1, 1 } })
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 500, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', stress = 1, pose = { x = 500, z = 500, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 430, z = 380, rot = FACE_T } })
    local c = C.new(w.world)
    local p1 = c:plan(a1)
    lu.assertEquals(p1.move, 'k4')
    lu.assertEquals(p1.difficulty, 'r')
    local p2 = c:plan(a2)
    lu.assertNotEquals(p2.move, 'k4')
    lu.assertNotEquals(M.difficulty(TIE_DIAL, p2.move), 'r')
    lu.assertEquals(w.rolled, 2)
    lu.assertStrContains(table.concat(p2.notes, '; '), "can't fly its formation's red maneuver")
end

function T:test_an_ionised_ship_flies_the_ion_maneuver_but_still_chooses_for_its_formation()
    local w = newWorld({ rolls = { 6 } })
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', ionised = true, pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 440, z = 450, rot = FACE_B } })
    local c = C.new(w.world)
    local p1 = c:plan(a1)
    lu.assertEquals(p1.move, 's1')
    lu.assertEquals(p1.difficulty, 'b')
    lu.assertEquals(c:plan(a2).move, 's2')
end

function T:test_breaking_formation_once_everyone_has_moved()
    local w = newWorld()
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    local a3 = w.add({ id = 'a3', name = 'Alpha 3', pose = { x = 800, z = 300, rot = FACE_T }, config = { formation = 'A', number = 3 } })
    local c = C.new(w.world)
    c.state.activated = { a1 = true, a2 = true }
    lu.assertEquals(c:checkFormation(a1), {})
    c.state.activated.a3 = true
    lu.assertEquals(c:checkFormation(a3), { { name = 'Alpha 3', reason = 'out of range 1 of its formation' } })
    lu.assertNil(a3.config.formation)
    lu.assertEquals(a1.config.formation, 'A')
    lu.assertStrContains(w.said[1], 'Alpha 3 breaks formation')
end

function T:test_a_ship_that_broke_formation_by_accident_rejoins_it_turned_back_in_line()
    local w = newWorld()
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    -- nudged on the table: 6 degrees off the others
    local a3 = w.add({ id = 'a3', name = 'Alpha 3', pose = { x = 560, z = 300, rot = FACE_T + 6 }, config = { formation = 'A', number = 3 } })
    local c = C.new(w.world)
    c.state.round = 3
    c.state.activated = { a1 = true, a2 = true, a3 = true }
    lu.assertEquals({ { name = 'Alpha 3', reason = 'facing a different way from most of its formation' } }, c:checkFormation(a3))
    lu.assertNil(a3.config.formation)
    lu.assertEquals({ id = 'A', round = 3, reason = 'facing a different way from most of its formation' }, a3.config.leftFormation)
    lu.assertStrContains(table.concat(c:formationStatus(a3), ' '), 'left formation A in round 3')

    local out = c:rejoinFormation(a3)
    lu.assertEquals('A', out.formation)
    lu.assertEquals({ 'Alpha 3' }, out.names)
    lu.assertEquals('A', a3.config.formation)
    lu.assertNil(a3.config.leftFormation)
    lu.assertEquals(FACE_T, a3.pose.rot)
    lu.assertStrContains(out.notes[1], 'Alpha 3 turned 6 degrees to face the same way as Alpha 1')
    lu.assertEquals(1, #out.notes)
    -- the others are untouched; asking again says it's already in
    lu.assertEquals('A', a1.config.formation)
    lu.assertEquals('A', a2.config.formation)
    local again, err = c:rejoinFormation(a3)
    lu.assertNil(again)
    lu.assertStrContains(err, 'already in formation A')
end

function T:test_rejoining_brings_back_the_ship_left_alone_when_a_pair_broke_up()
    local w = newWorld()
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 800, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    local c = C.new(w.world)
    c.state.activated = { a1 = true, a2 = true }
    lu.assertEquals(2, #c:checkFormation(a2))
    lu.assertNil(a1.config.formation)
    lu.assertNil(a2.config.formation)
    -- moved back into place by hand, then put back in formation
    a2.pose.x = 500
    local out = c:rejoinFormation(a2)
    lu.assertEquals({ 'Alpha 2', 'Alpha 1' }, out.names)
    lu.assertEquals({}, out.notes)
    lu.assertEquals('A', a1.config.formation)
    lu.assertEquals('A', a2.config.formation)
end

function T:test_rejoining_a_nudged_pair_turns_the_nudged_ship_not_the_leader()
    local w = newWorld()
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T + 6 }, config = { formation = 'A', number = 2 } })
    local c = C.new(w.world)
    c.state.round = 2
    c.state.activated = { a1 = true, a2 = true }
    lu.assertEquals(2, #c:checkFormation(a2))
    local out = c:rejoinFormation(a2)
    lu.assertEquals({ 'Alpha 2', 'Alpha 1' }, out.names)
    lu.assertEquals(FACE_T, a1.pose.rot)
    lu.assertEquals(FACE_T, a2.pose.rot)
    lu.assertEquals(1, #out.notes)
    lu.assertStrContains(out.notes[1], 'Alpha 2 turned 6 degrees to face the same way as Alpha 1')
end

function T:test_a_ship_left_alone_in_an_earlier_round_comes_back_with_a_rejoining_ship()
    local w = newWorld()
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T },
        config = { leftFormation = { id = 'A', round = 2, reason = 'no other ship left in its formation' } } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 900, z = 300, rot = FACE_T },
        config = { leftFormation = { id = 'A', round = 2, reason = 'out of range 1 of its formation' } } })
    local a3 = w.add({ id = 'a3', name = 'Alpha 3', pose = { x = 500, z = 300, rot = FACE_T },
        config = { leftFormation = { id = 'A', round = 1, reason = 'out of range 1 of its formation' } } })
    local c = C.new(w.world)
    local out = c:rejoinFormation(a3)
    lu.assertEquals({ 'Alpha 3', 'Alpha 1' }, out.names)
    lu.assertEquals('A', a1.config.formation)
    lu.assertNil(a2.config.formation)
end

function T:test_a_ship_cannot_rejoin_a_formation_with_no_one_left_in_it()
    local w = newWorld()
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 900, z = 300, rot = FACE_T },
        config = { leftFormation = { id = 'A', round = 2, reason = 'out of range 1 of its formation' } } })
    local a3 = w.add({ id = 'a3', name = 'Alpha 3', pose = { x = 500, z = 300, rot = FACE_T },
        config = { leftFormation = { id = 'A', round = 1, reason = 'out of range 1 of its formation' } } })
    local c = C.new(w.world)
    local out, err = c:rejoinFormation(a3)
    lu.assertNil(out)
    lu.assertStrContains(err, "Alpha 3 can't rejoin formation A")
    lu.assertNil(a3.config.formation)
    lu.assertEquals(1, a3.config.leftFormation.round)
    lu.assertNil(a2.config.formation)
end

function T:test_rejoining_after_a_mistaken_hit_by_rebel_restores_the_whole_formation()
    local w = newWorld()
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    local a3 = w.add({ id = 'a3', name = 'Alpha 3', pose = { x = 560, z = 300, rot = FACE_T }, config = { formation = 'A', number = 3 } })
    local b1 = w.add({ id = 'b1', name = 'Beta 1', pose = { x = 200, z = 600, rot = FACE_T }, config = { leftFormation = { id = 'A', round = 1, reason = 'out of range 1 of its formation' } } })
    local c = C.new(w.world)
    c:breakWholeFormation('A', 'Alpha 2 was damaged by a Rebel')
    lu.assertNil(a1.config.formation)
    local out = c:rejoinFormation(a2)
    lu.assertEquals({ 'Alpha 2', 'Alpha 1', 'Alpha 3' }, out.names)
    lu.assertEquals('A', a1.config.formation)
    lu.assertEquals('A', a3.config.formation)
    -- a ship that left on its own isn't pulled back with them
    lu.assertNil(b1.config.formation)
    local none, err = c:rejoinFormation(w.add({ id = 'c1', name = 'Gamma 1', pose = { x = 0, z = 0, rot = 0 } }))
    lu.assertNil(none)
    lu.assertStrContains(err, 'has not left a formation')
end

function T:test_formation_status_names_the_leader_the_ships_and_its_place()
    local w = newWorld({ rolls = { 6 } })
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    local a3 = w.add({ id = 'a3', name = 'Alpha 3', pose = { x = 900, z = 300, rot = FACE_T }, config = { formation = 'A', number = 3 } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 440, z = 450, rot = FACE_B } })
    local c = C.new(w.world)
    lu.assertEquals({
        'Formation A: the leader, 1st of 3 (Alpha 1, Alpha 2, Alpha 3).',
        'No maneuver chosen yet this round: Alpha 1 chooses it.',
    }, c:formationStatus(a1))
    local p1 = c:plan(a1)
    local lines = c:formationStatus(a2)
    lu.assertEquals('Formation A: 2nd of 3, led by Alpha 1 (Alpha 1, Alpha 2, Alpha 3).', lines[1])
    lu.assertEquals('This round it flies ' .. p1.shared .. '; it targets X-Wing.', lines[2])
    lu.assertEquals(2, #lines)
    lu.assertStrContains(c:formationStatus(a3)[3], 'would break formation (out of range 1 of its formation)')
    lu.assertEquals({ 'Not in a formation.' }, c:formationStatus(w.objects['X-Wing']))
end

function T:test_colliding_with_a_rebel_breaks_the_whole_formation()
    local w = newWorld({ rolls = { 6 } })
    local a1 = w.add({ id = 'a1', name = 'Alpha 1', pose = { x = 440, z = 300, rot = FACE_T }, config = { formation = 'A', number = 1 } })
    local a2 = w.add({ id = 'a2', name = 'Alpha 2', pose = { x = 500, z = 300, rot = FACE_T }, config = { formation = 'A', number = 2 } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 440, z = 450, rot = FACE_B } })
    local c = C.new(w.world)
    local p1 = c:plan(a1)
    local out = c:afterMove(a1, p1, { full = false, collidedEnemy = true })
    lu.assertEquals(out.brokeFormation, { 'Alpha 1', 'Alpha 2' })
    lu.assertNil(a1.config.formation)
    lu.assertNil(a2.config.formation)
end

function T:test_escort_ai_protects_its_charge_at_range_1()
    local w = newWorld({ rolls = { 6 } })
    local e = w.add({ id = 'e', name = 'Escort', pose = { x = 440, z = 300, rot = FACE_T }, config = { behaviour = 'escort', objective = 'Shuttle' } })
    local shuttle = w.add({ id = 's', name = 'Shuttle', pose = { x = 520, z = 300, rot = FACE_T } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 440, z = 600, rot = FACE_B } })
    local c = C.new(w.world)
    local plan = c:plan(e)
    -- it moves like Attack AI: at the Rebel
    lu.assertEquals(plan.target.name, 'X-Wing')
    lu.assertEquals(c:afterMove(e, plan, { full = true, mayAct = true }).protect, shuttle)
    -- no protect when it can't act (stressed, red maneuver, overlap), or when the shuttle is far
    lu.assertNil(c:afterMove(e, plan, { full = true, mayAct = false }).protect)
    shuttle.pose.x = 800
    lu.assertNil(c:afterMove(e, plan, { full = true, mayAct = true }).protect)
end

function T:test_strike_ai_pursues_its_objective()
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 's', name = 'Striker', pose = { x = 450, z = 300, rot = FACE_T }, config = { behaviour = 'strike', objective = 'Transport' } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 420, rot = FACE_B } })
    local transport = w.add({ id = 't', name = 'Transport', side = 'rebel', pose = { x = 200, z = 300, rot = FACE_T } })
    local plan = C.new(w.world):plan(s)
    lu.assertEquals(plan.target, transport)
end

function T:test_strike_ai_flies_at_an_objective_that_isnt_a_ship()
    local w = newWorld({ rolls = { 2 } })
    w.objects['Relay'] = { point = { x = 450, z = 800 } }
    local s = w.add({ id = 's', name = 'Striker', pose = { x = 450, z = 300, rot = FACE_T }, config = { behaviour = 'strike', objective = 'Relay' } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 100, z = 300, rot = FACE_B } })
    local plan = C.new(w.world):plan(s)
    lu.assertNil(plan.target)
    lu.assertEquals(plan.point, { x = 450, z = 800 })
    lu.assertEquals(plan.move, 's5') -- bullseye, range 4+, rolled 2
end

function T:test_strike_ai_with_nothing_to_pursue_flies_as_attack()
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 's', name = 'Striker', pose = { x = 450, z = 300, rot = FACE_T }, config = { behaviour = 'strike', objective = 'Gone' } })
    local x = w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 450, rot = FACE_B } })
    local plan = C.new(w.world):plan(s)
    lu.assertEquals(plan.target, x)
    lu.assertStrContains(table.concat(plan.notes, '; '), 'flies as Attack AI')
end

function T:test_hunting_ace_targets_its_rebel_over_a_nearer_one()
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 's', name = 'Ace 1', pose = { x = 450, z = 300, rot = FACE_T }, config = { behaviour = 'attack', hunting = 'Wedge' } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 420, rot = FACE_B } })
    local wedge = w.add({ id = 'wedge', name = 'Wedge', side = 'rebel', pose = { x = 200, z = 300, rot = FACE_T } })
    local plan = C.new(w.world):plan(s)
    lu.assertEquals(plan.target, wedge)
    lu.assertEquals(plan.goal, { verb = 'hunts', name = 'Wedge' })
end

function T:test_hunting_ace_whose_rebel_is_gone_targets_the_nearest()
    local w = newWorld({ rolls = { 6 } })
    local s = w.add({ id = 's', name = 'Ace 1', pose = { x = 450, z = 300, rot = FACE_T }, config = { behaviour = 'attack', hunting = 'Wedge' } })
    local x = w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 420, rot = FACE_B } })
    lu.assertEquals(C.new(w.world):plan(s).target, x)
end

function T:test_touching_target_counts_as_range_1_behind()
    local w = newWorld({ rolls = { 1 } })
    local s = w.add({ id = 'a', name = 'TIE', pose = { x = 450, z = 300, rot = FACE_T } })
    w.add({ id = 'x', name = 'X-Wing', side = 'rebel', pose = { x = 450, z = 340, rot = FACE_B } })
    local plan = C.new(w.world):plan(s)
    -- back_right near: { [1] = 'k4', ... }
    lu.assertEquals(plan.move, 'k4')
end

function T:test_initiative_steps_and_rounds()
    local w = newWorld()
    local a = w.add({ id = 'a', name = 'Alpha 2', init = 1 })
    local b = w.add({ id = 'b', name = 'Alpha 1', init = 1 })
    local e = w.add({ id = 'e', name = 'Elite', init = 4, config = { init = 4 } })
    for _, s in ipairs({ a, b, e }) do s.pose = { x = 450, z = 450, rot = 0 } end
    local c = C.new(w.world)
    local ships, init = c:nextStep()
    lu.assertEquals(init, 1)
    lu.assertEquals(ships, { b, a })
    c.state.activated.a, c.state.activated.b = true, true
    ships, init = c:nextStep()
    lu.assertEquals(init, 4)
    lu.assertEquals(ships, { e })
    c.state.activated.e = true
    ships, init = c:nextStep()
    lu.assertNil(init)
    lu.assertEquals(c:newRound(), 2)
    lu.assertEquals(#c:remaining(), 3)
end

return { TestAiController = T }

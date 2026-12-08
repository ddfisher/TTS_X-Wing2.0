-- Tests for Game/HotAC/AI/AiManeuver.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local M = require("Game.HotAC.AI.AiManeuver")
local BehaviourDB = require("Game.HotAC.AI.BehaviourDB")

local T = {}

local RS = BehaviourDB.rule_sets[1]
local TIE = RS.ships['tielnfighter']
-- a TIE/ln's dial
local TIE_DIAL = { 'wtl1', 'wtr1', 'wbl2', 'bs2', 'wbr2', 'wtl2', 'wtr2', 'wtl3', 'wbl3', 'bs3', 'wbr3', 'wtr3',
    'ws4', 'rk4', 'ws5', 'rk3', 'rs1' }
local BOARD = { minX = 0, maxX = 900, minZ = 0, maxZ = 900 }
local FACE_T = 180

function T:test_parse_and_format_move_codes()
    lu.assertEquals(M.parse('s2'), { kind = 's', speed = 2, suffix = '' })
    lu.assertEquals(M.parse('bl3s'), { kind = 'b', dir = 'l', speed = 3, suffix = 's' })
    lu.assertEquals(M.parse('tr3t'), { kind = 't', dir = 'r', speed = 3, suffix = 't' })
    lu.assertNil(M.parse('x'))
    for _, c in ipairs({ 's2', 'k4', 'bl3s', 'tr3t', 's1r', 'tl1' }) do
        lu.assertEquals(M.format(M.parse(c)), c)
    end
end

function T:test_mirror_swaps_only_the_direction()
    lu.assertEquals(M.mirror('tr3t'), 'tl3t')
    lu.assertEquals(M.mirror('bl2'), 'br2')
    lu.assertEquals(M.mirror('s2r'), 's2r')
    lu.assertEquals(M.mirror('k4'), 'k4')
end

function T:test_bearing_keys_group_speeds()
    lu.assertEquals(M.bearingKey('bl1'), M.bearingKey('bl3'))
    lu.assertNotEquals(M.bearingKey('bl3'), M.bearingKey('bl3s'))
    lu.assertNotEquals(M.bearingKey('s2'), M.bearingKey('k2'))
end

function T:test_similarity()
    lu.assertEquals(M.similarity('s3', 's3'), 0)
    lu.assertEquals(M.similarity('s3', 's2'), 1)
    lu.assertEquals(M.similarity('s3', 'br3'), 2)
    lu.assertEquals(M.similarity('s3', 'tr3'), 4)
    lu.assertEquals(M.similarity('s3', 'k3'), 2)
    lu.assertEquals(M.similarity('bl2', 'br2'), 4)
end

function T:test_dial_drops_red_maneuvers_while_stressed()
    lu.assertTrue(M.onDial(M.dial(TIE_DIAL, false), 'k4'))
    lu.assertFalse(M.onDial(M.dial(TIE_DIAL, true), 'k4'))
    lu.assertTrue(M.onDial(M.dial(TIE_DIAL, true), 's2'))
    lu.assertEquals(M.difficulty(TIE_DIAL, 'k4'), 'r')
    lu.assertEquals(M.difficulty(TIE_DIAL, 's2'), 'b')
    lu.assertNil(M.difficulty(TIE_DIAL, 'bl1'))
end

function T:test_closest_speed_and_fastest()
    local dial = M.dial(TIE_DIAL, false)
    -- the p21 example: a TIE can't fly a 1 bank, so its closest is a 2 bank
    lu.assertEquals(M.closestSpeed(dial, 'bl1', 1), 'bl2')
    lu.assertEquals(M.closestSpeed(dial, 's1', 1), 's1')
    lu.assertEquals(M.closestSpeed(M.dial(TIE_DIAL, true), 's1', 1), 's2')
    lu.assertEquals(M.fastestForBearing(dial, 'br2'), 'br3')
    lu.assertEquals(M.fastestForBearing(dial, 's2'), 's5')
    lu.assertEquals(M.fastestForBearing(dial, 'k3'), 'k4')
    lu.assertNil(M.fastestForBearing(dial, 'bl3s'))
end

function T:test_range_bracket()
    lu.assertEquals(M.rangeBracket(1, true, false), 'near')
    lu.assertEquals(M.rangeBracket(2, true, false), 'near')
    lu.assertEquals(M.rangeBracket(2, false, false), 'far')
    lu.assertEquals(M.rangeBracket(1, false, false), 'far')
    lu.assertEquals(M.rangeBracket(3, true, false), 'far')
    lu.assertEquals(M.rangeBracket(4, true, false), 'distant')
    lu.assertEquals(M.rangeBracket(5, false, false), 'distant')
    lu.assertEquals(M.rangeBracket(1, true, true), 'stress')
end

function T:test_roll_table_reads_sparse_tables_and_mirrors_the_left()
    -- TIE front_right near = { [1] = 'k4', [3] = 'tr1', [5] = 'br2' }
    lu.assertEquals(M.rollTable(TIE.move_table, 'front_right', 'near', 1, RS.flipArc), 'k4')
    lu.assertEquals(M.rollTable(TIE.move_table, 'front_right', 'near', 2, RS.flipArc), 'k4')
    lu.assertEquals(M.rollTable(TIE.move_table, 'front_right', 'near', 4, RS.flipArc), 'tr1')
    lu.assertEquals(M.rollTable(TIE.move_table, 'front_right', 'near', 6, RS.flipArc), 'br2')
    lu.assertEquals(M.rollTable(TIE.move_table, 'front_left', 'near', 6, RS.flipArc), 'bl2')
    lu.assertEquals(M.rollTable(TIE.move_table, 'left_front', 'far', 1, RS.flipArc), 'tl1')
    lu.assertEquals(M.rollTable(TIE.move_table, 'bullseye', 'distant', 6, RS.flipArc), 's5')
end

function T:test_flee_facing_its_edge_at_range_1_2_flies_straight_off_at_fastest_speed()
    local code, why = M.towardPoint({
        pose = { x = 450, z = 750, rot = FACE_T }, size = 'small', point = { x = 450, z = 900 },
        edge = 'T', board = BOARD, fastest = true, moveSet = TIE_DIAL, stressed = false,
        moveTable = TIE.move_table, d6 = 1, degreesToArc = RS.degreesToArc, flipArc = RS.flipArc,
    })
    lu.assertEquals(code, 's5')
    lu.assertStrContains(why, 'top edge at range 2')
    -- stressed: fastest white or blue straight
    code = M.towardPoint({
        pose = { x = 450, z = 750, rot = FACE_T }, size = 'small', point = { x = 450, z = 900 },
        edge = 'T', board = BOARD, fastest = true, moveSet = { 'ws2', 'rs5', 'bs3' }, stressed = true,
        moveTable = TIE.move_table, d6 = 1, degreesToArc = RS.degreesToArc, flipArc = RS.flipArc,
    })
    lu.assertEquals(code, 's3')
end

function T:test_flee_to_an_edge_behind_rolls_and_takes_the_fastest_speed_for_the_bearing()
    -- facing the bottom edge, fleeing to the top one, far away: the back_right distant table
    -- (TIE: { [1] = 'k3', [5] = 'tr1' }), so a 5 is a turn right: flown at its fastest, a 3 turn
    local opts = {
        pose = { x = 450, z = 450, rot = 2 }, size = 'small', point = { x = 450, z = 900 },
        edge = 'T', board = BOARD, fastest = true, moveSet = TIE_DIAL, stressed = false,
        moveTable = TIE.move_table, d6 = 5, degreesToArc = RS.degreesToArc, flipArc = RS.flipArc,
    }
    local code = M.towardPoint(opts)
    lu.assertEquals(code:sub(1, 2) == 'tr' or code:sub(1, 2) == 'tl', true)
    lu.assertEquals(M.speedOf(code), 3)
    opts.d6 = 1
    lu.assertEquals(M.towardPoint(opts), 'k4') -- a 3 K-turn, at its fastest: 4
end

function T:test_point_straight_ahead_is_in_the_bullseye()
    local code = M.towardPoint({
        pose = { x = 450, z = 100, rot = FACE_T }, size = 'small', point = { x = 450, z = 600 },
        fastest = false, moveSet = TIE_DIAL, stressed = false,
        moveTable = TIE.move_table, d6 = 3, degreesToArc = RS.degreesToArc, flipArc = RS.flipArc,
    })
    -- range 5 (clamped to 4): bullseye distant { [1] = 's4', [2] = 's5' }
    lu.assertEquals(code, 's5')
end

function T:test_keep_on_board_picks_the_most_similar_maneuver_that_stays_on()
    local dial = M.dial(TIE_DIAL, false)
    local leaves = { s5 = true, s4 = true, s3 = true, k4 = false }
    local stays = function(c) return not leaves[c] end
    local code, note = M.keepOnBoard('s5', dial, stays)
    lu.assertEquals(code, 's2')
    lu.assertStrContains(note, 'would leave the board')
    lu.assertEquals(M.keepOnBoard('bl2', dial, stays), 'bl2')
    local none, why = M.keepOnBoard('s5', dial, function() return false end)
    lu.assertNil(none)
    lu.assertStrContains(why, 'every maneuver')
end

function T:test_swerve_bearings()
    lu.assertEquals(M.swerveBearings('s2'), { 'bl', 'br' })
    lu.assertEquals(M.swerveBearings('k4'), { 'bl', 'br' })
    lu.assertEquals(M.swerveBearings('bl2'), { 'tl', 's' })
    lu.assertEquals(M.swerveBearings('br2'), { 's', 'tr' })
    lu.assertEquals(M.swerveBearings('tl1'), { 'bl' })
    lu.assertEquals(M.swerveBearings('tr3t'), { 'br' })
end

function T:test_swerve_the_book_examples()
    local dial = M.dial(TIE_DIAL, false)
    local stays = function() return true end
    -- "A TIE Fighter attempting a 1 [turn] will collide with an asteroid. Changing the maneuver's
    -- bearing would result in a 1 [bank], but the TIE Fighter can't perform that maneuver. Instead
    -- it chooses the next closest speed for that maneuver it has; a 2 [bank]."
    local code, note = M.swerve('tl1', dial, function(c) return c == 'tl1' end, stays, nil, false)
    lu.assertEquals(code, 'bl2')
    lu.assertStrContains(note, 'swerves')
    -- "The TIE selects a 4 [K-turn]. Since this maneuver will overlap, swerving changes it to a
    -- 3 [bank]. This new maneuver will still cause the TIE Fighter to overlap, so it simply
    -- performs the original 4 [K-turn]"
    code, note = M.swerve('k4', dial, function() return true end, stays, nil, false)
    lu.assertEquals(code, 'k4')
    lu.assertStrContains(note, 'still hit')
end

function T:test_swerve_goes_toward_the_target_and_not_off_the_board()
    local dial = M.dial(TIE_DIAL, false)
    local hits = function(c) return c == 's2' end
    local dist = { bl2 = 300, br2 = 100 }
    local code = M.swerve('s2', dial, hits, function() return true end, function(c) return dist[c] end, false)
    lu.assertEquals(code, 'br2')
    code = M.swerve('s2', dial, hits, function(c) return c ~= 'br2' end, function(c) return dist[c] end, false)
    lu.assertEquals(code, 'bl2')
    -- a ship that starts on an obstacle doesn't swerve
    lu.assertEquals(M.swerve('s2', dial, hits, function() return true end, nil, true), 's2')
end

return { TestAiManeuver = T }

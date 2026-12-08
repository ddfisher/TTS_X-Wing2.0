-- Tests for Game/HotAC/AI/AiGeometry.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local G = require("Game.HotAC.AI.AiGeometry")

local T = {}

local BOARD = { minX = 0, maxX = 900, minZ = 0, maxZ = 900 }
-- rotations that face each edge (a ship faces RotateDeg({0,0,-1}, rot))
local FACE_T, FACE_B, FACE_L, FACE_R = 180, 0, 90, 270

local function near(a, b) lu.assertAlmostEquals(a, b, 1e-6) end

function T:test_forward_and_right_match_the_mods_ai_frame()
    local f, r = G.forward(0), G.right(0)
    near(f.x, 0); near(f.z, -1)
    -- the old AI code takes {f.z, 0, -f.x} as the right-hand tangent
    near(r.x, f.z); near(r.z, -f.x)
    local f2 = G.forward(FACE_T)
    near(f2.x, 0); near(f2.z, 1)
end

function T:test_bearing_is_positive_to_the_right()
    -- facing -z (rotation 0), a ship's right is -x; facing +z, it's +x
    near(G.bearing({ x = 0, z = 0, rot = FACE_B }, { x = -100, z = 0 }), 90)
    local pose = { x = 0, z = 0, rot = FACE_T }
    near(G.bearing(pose, { x = 0, z = 100 }), 0)
    near(G.bearing(pose, { x = 100, z = 0 }), 90)
    near(G.bearing(pose, { x = -100, z = 0 }), -90)
    near(math.abs(G.bearing(pose, { x = 0, z = -100 })), 180)
end

function T:test_range_band()
    lu.assertEquals(G.rangeBand(0), 0)
    lu.assertEquals(G.rangeBand(0.4), 0)
    lu.assertEquals(G.rangeBand(1), 1)
    lu.assertEquals(G.rangeBand(100), 1)
    lu.assertEquals(G.rangeBand(100.5), 2)
    lu.assertEquals(G.rangeBand(300), 3)
    lu.assertEquals(G.rangeBand(301), 4)
end

function T:test_base_to_point_measures_from_the_base_edge()
    local pose = { x = 450, z = 450, rot = 0 }
    near(G.baseToPoint(pose, 'small', { x = 450, z = 450 }), 0)
    near(G.baseToPoint(pose, 'small', { x = 450, z = 350 }), 80) -- 100 ahead, 20 from centre to front edge
    near(G.baseToPoint(pose, 'large', { x = 450, z = 350 }), 60)
end

function T:test_closing_is_in_front_of_the_line_across_the_targets_front()
    local target = { x = 0, z = 0, rot = FACE_T } -- faces +z, front edge at z = 20
    lu.assertTrue(G.inFrontOf(target, 'small', { x = 300, z = 21 }))
    lu.assertFalse(G.inFrontOf(target, 'small', { x = 300, z = 19 }))
    lu.assertFalse(G.inFrontOf(target, 'small', { x = 0, z = -100 }))
end

function T:test_bullseye_is_the_rulers_width_straight_ahead()
    local pose = { x = 0, z = 0, rot = FACE_T }
    lu.assertTrue(G.inBullseye(pose, 'small', { x = 7, z = 300 }))
    lu.assertFalse(G.inBullseye(pose, 'small', { x = 8, z = 300 }))
    lu.assertFalse(G.inBullseye(pose, 'small', { x = 0, z = -300 }))
end

function T:test_edge_names()
    lu.assertEquals(G.normalizeEdge('north'), 'T')
    lu.assertEquals(G.normalizeEdge('South'), 'B')
    lu.assertEquals(G.normalizeEdge(' w '), 'L')
    lu.assertEquals(G.normalizeEdge('right'), 'R')
    lu.assertEquals(G.normalizeEdge('R'), 'R')
    lu.assertNil(G.normalizeEdge('the shuttle'))
    lu.assertNil(G.normalizeEdge(nil))
end

function T:test_edge_point_and_nearest_edge()
    local p = { x = 100, z = 600 }
    lu.assertEquals(G.edgePoint(p, 'T', BOARD), { x = 100, z = 900 })
    lu.assertEquals(G.edgePoint(p, 'B', BOARD), { x = 100, z = 0 })
    lu.assertEquals(G.edgePoint(p, 'L', BOARD), { x = 0, z = 600 })
    lu.assertEquals(G.edgePoint(p, 'R', BOARD), { x = 900, z = 600 })
    lu.assertEquals(G.nearestEdge(p, BOARD), 'L')
    lu.assertEquals(G.nearestEdge({ x = 450, z = 880 }, BOARD), 'T')
    lu.assertEquals(G.edgeCrossed({ x = 450, z = 930 }, BOARD), 'T')
end

function T:test_off_board_is_any_part_of_the_base()
    lu.assertFalse(G.offBoard({ x = 450, z = 450, rot = 0 }, 'small', BOARD))
    lu.assertFalse(G.offBoard({ x = 20, z = 450, rot = 0 }, 'small', BOARD))
    lu.assertTrue(G.offBoard({ x = 19, z = 450, rot = 0 }, 'small', BOARD))
    -- a base turned 45 degrees reaches further
    lu.assertTrue(G.offBoard({ x = 25, z = 450, rot = 45 }, 'small', BOARD))
    lu.assertTrue(G.offBoard({ x = 450, z = 890, rot = 0 }, 'large', BOARD))
end

function T:test_facing_edge_and_its_range()
    local edge, range = G.facingEdge({ x = 450, z = 820, rot = FACE_T }, 'small', BOARD)
    lu.assertEquals(edge, 'T'); lu.assertEquals(range, 1) -- front at 840: 60mm
    edge, range = G.facingEdge({ x = 450, z = 700, rot = FACE_T }, 'small', BOARD)
    lu.assertEquals(edge, 'T'); lu.assertEquals(range, 2)
    edge, range = G.facingEdge({ x = 450, z = 450, rot = FACE_L }, 'small', BOARD)
    lu.assertEquals(edge, 'L'); lu.assertEquals(range, 5)
    edge = G.facingEdge({ x = 450, z = 450, rot = FACE_B }, 'small', BOARD)
    lu.assertEquals(edge, 'B')
    edge = G.facingEdge({ x = 450, z = 450, rot = FACE_R }, 'small', BOARD)
    lu.assertEquals(edge, 'R')
    -- heading diagonally into a corner: the edge it reaches first
    edge = G.facingEdge({ x = 800, z = 500, rot = FACE_R - 30 }, 'small', BOARD)
    lu.assertEquals(edge, 'R')
end

return { TestAiGeometry = T }

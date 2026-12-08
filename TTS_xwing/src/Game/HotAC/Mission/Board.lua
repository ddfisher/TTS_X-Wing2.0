-- Where a HOTAC mission's board is on the table, and how the xwing-hotac engine's
-- frame (millimetres from the board's north-west corner, y growing southwards,
-- headings clockwise from north) maps onto TTS's world (x east, z north,
-- rotations about y clockwise seen from above).
--
-- The board is the HotAC layout's 3' x 3' play area: its edges (Board Edge L/R/T/B in
-- Layouts/HotAC.lua) are at x = -19.55 and 13.55, z = 16.55 and -16.55, so its centre is
-- (-3, 0) and it is 33.1 units across (910 mm at Dim's 0.03637 units per mm).

local Board = {}

Board.SIZE = 914.4
Board.MM = 0.03637 -- TTS units per mm (Dim.mm_igu_ratio)
Board.CENTRE = { x = -3, z = 0 }
--- The mat's edges are this far from its centre (units): the inner faces of the Board Edge blocks
--- (0.5 thick, centred 16.55 out), about 9 mm inside the 914.4 mm the engine lays out on, so a piece
--- meant to touch an edge goes MAT_INSET mm in from the engine's.
Board.MAT_HALF = 16.55 - 0.25
Board.MAT_INSET = Board.SIZE / 2 - Board.MAT_HALF / Board.MM
--- The height pieces are dropped from, just above the mat (it is at y = 1)
Board.Y = 1.25

--- A point on the board (mm) as a TTS world position { x, y, z }.
function Board.toWorld(x, y, height)
    local half = Board.SIZE / 2
    return {
        Board.CENTRE.x + (x - half) * Board.MM,
        height or Board.Y,
        Board.CENTRE.z - (y - half) * Board.MM,
    }
end

--- A TTS world position as a point on the board (mm): x, y.
function Board.fromWorld(pos)
    local px = pos.x or pos[1]
    local pz = pos.z or pos[3]
    local half = Board.SIZE / 2
    return half + (px - Board.CENTRE.x) / Board.MM, half - (pz - Board.CENTRE.z) / Board.MM
end

--- An offset of (dx, dy) mm in a piece's own frame, turned to heading h (clockwise), as the engine turns
--- its outlines.
function Board.turn(dx, dy, h)
    local c, s = math.cos(math.rad(h)), math.sin(math.rad(h))
    return dx * c - dy * s, dx * s + dy * c
end

--- The y rotation that turns a piece measured at rotation 0 to heading h.
function Board.pieceRotY(h)
    return ((h % 360) + 360) % 360
end

--- A ship's y rotation for heading h: ship models face their base's -z, so a ship at rotation 0
--- faces south.
function Board.shipRotY(h)
    return ((h + 180) % 360 + 360) % 360
end

--- A ship's heading from its y rotation.
function Board.shipHeading(rotY)
    return ((rotY - 180) % 360 + 360) % 360
end

return Board

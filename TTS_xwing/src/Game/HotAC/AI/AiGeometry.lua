-- ~~~~~~
-- HotAC AI geometry: pure 2D helpers for the AI rules (Campaign Book pp. 19-23),
-- ported from xwing-hotac's play engine (src/play/engine/ai.ts, arcs.ts).
--
-- No TTS calls in here, so it can be tested outside the game. Everything is in
-- millimetres on the table plane, in TTS's own frame:
--   * a point is { x = mm, z = mm } (TTS world x and z, converted to mm)
--   * a pose is { x = mm, z = mm, rot = degrees } where rot is the ship's TTS
--     rotation around y. A ship faces Vect.RotateDeg({0, 0, -1}, rot), as in the
--     rest of the mod's AI code.
--   * a board is { minX = mm, maxX = mm, minZ = mm, maxZ = mm }
-- Board edges use the mod's approach vector letters: T (+z), B (-z), L (-x),
-- R (+x). The play engine's north/south/west/east are T/B/L/R.
-- ~~~~~~

local G = {}

G.RANGE_MM = 100
-- the width of the range ruler: the bullseye arc's width
G.BULLSEYE_WIDTH = 15
-- base sizes; a huge base is treated as its stands for these purposes
G.BASE_MM = { small = 40, medium = 60, large = 80, huge = 80 }

local function rad(d)
    return d * math.pi / 180
end

G.baseSize = function(size)
    return G.BASE_MM[size or 'small'] or G.BASE_MM.small
end

-- Unit vector a ship with this rotation faces
G.forward = function(rot)
    local r = rad(rot)
    return { x = -math.sin(r), z = -math.cos(r) }
end

-- Unit vector to the ship's right (the side the mod's AI tables call "right")
G.right = function(rot)
    local r = rad(rot)
    return { x = -math.cos(r), z = math.sin(r) }
end

-- A point's position relative to a pose: how far ahead, and how far to the right
G.toLocal = function(pose, p)
    local dx, dz = p.x - pose.x, p.z - pose.z
    local f, r = G.forward(pose.rot), G.right(pose.rot)
    return dx * f.x + dz * f.z, dx * r.x + dz * r.z
end

-- A point at (ahead, right) of a pose
G.fromLocal = function(pose, ahead, right)
    local f, r = G.forward(pose.rot), G.right(pose.rot)
    return { x = pose.x + ahead * f.x + right * r.x, z = pose.z + ahead * f.z + right * r.z }
end

-- Signed angle (degrees, -180..180) from a pose's facing to a point: positive is to its right
G.bearing = function(pose, p)
    local ahead, right = G.toLocal(pose, p)
    return math.deg(math.atan2(right, ahead))
end

-- Smallest signed difference between two rotations, in degrees (-180..180)
G.angleDiff = function(a, b)
    local d = (b - a) % 360
    if d > 180 then d = d - 360 end
    return d
end

-- The four corners of a ship's base
G.corners = function(pose, size)
    local h = G.baseSize(size) / 2
    return {
        G.fromLocal(pose, h, -h),
        G.fromLocal(pose, h, h),
        G.fromLocal(pose, -h, h),
        G.fromLocal(pose, -h, -h),
    }
end

-- Distance (mm) from the closest point of a base to a point (0 if it's on the base)
G.baseToPoint = function(pose, size, p)
    local h = G.baseSize(size) / 2
    local ahead, right = G.toLocal(pose, p)
    local da = math.max(math.abs(ahead) - h, 0)
    local dr = math.max(math.abs(right) - h, 0)
    return math.sqrt(da * da + dr * dr)
end

-- The range band a distance (mm) falls in: 0 when touching (within 0.5mm), then 1, 2, 3, ...
G.rangeBand = function(mm)
    if mm <= 0.5 then return 0 end
    return math.ceil(mm / G.RANGE_MM - 1e-9)
end

-- Whether a point is in front of the line across the front of a ship's base:
-- for the AI, the target is Closing when the AI ship is in front of it (p20)
G.inFrontOf = function(pose, size, p)
    local ahead = G.toLocal(pose, p)
    return ahead > G.baseSize(size) / 2
end

-- Whether a point is in a ship's bullseye arc (the range ruler's width straight ahead)
G.inBullseye = function(pose, size, p)
    local ahead, right = G.toLocal(pose, p)
    return ahead > G.baseSize(size) / 2 and math.abs(right) <= G.BULLSEYE_WIDTH / 2
end

----------------------------------------------------------------------------
-- Board edges

local EDGE_ALIASES = {
    t = 'T', top = 'T', n = 'T', north = 'T',
    b = 'B', bottom = 'B', s = 'B', south = 'B',
    l = 'L', left = 'L', w = 'L', west = 'L',
    r = 'R', right = 'R', e = 'R', east = 'R',
}

-- 'north', 'top', 't' -> 'T' and so on; nil for anything that isn't an edge
G.normalizeEdge = function(edge)
    if type(edge) ~= 'string' then return nil end
    return EDGE_ALIASES[edge:lower():match('^%s*(.-)%s*$')]
end

G.EDGE_NAMES = { T = 'top', B = 'bottom', L = 'left', R = 'right' }

-- The nearest point of an edge to a point: where a fleeing ship heads (p19)
G.edgePoint = function(p, edge, board)
    if edge == 'T' then return { x = p.x, z = board.maxZ } end
    if edge == 'B' then return { x = p.x, z = board.minZ } end
    if edge == 'L' then return { x = board.minX, z = p.z } end
    return { x = board.maxX, z = p.z }
end

-- How far a point is inside the board from each edge (negative: past it)
local function edgeGaps(p, board)
    return {
        { 'T', board.maxZ - p.z },
        { 'B', p.z - board.minZ },
        { 'L', p.x - board.minX },
        { 'R', board.maxX - p.x },
    }
end

-- The edge nearest a point
G.nearestEdge = function(p, board)
    local best, bestGap = nil, math.huge
    for _, e in ipairs(edgeGaps(p, board)) do
        if e[2] < bestGap then
            best, bestGap = e[1], e[2]
        end
    end
    return best
end

-- The edge a ship that has left the board went out by (the one its centre is nearest, or furthest past)
G.edgeCrossed = function(pose, board)
    return G.nearestEdge(pose, board)
end

-- Whether any part of a ship's base is off the board
G.offBoard = function(pose, size, board)
    for _, c in ipairs(G.corners(pose, size)) do
        if c.x < board.minX or c.x > board.maxX or c.z < board.minZ or c.z > board.maxZ then
            return true
        end
    end
    return false
end

-- The edge straight ahead of a ship, and the range from its base to that edge
-- (the statcards' "If facing edge at Range 1-2")
G.facingEdge = function(pose, size, board)
    local f = G.forward(pose.rot)
    local hits = {}
    if f.z > 1e-9 then table.insert(hits, { 'T', (board.maxZ - pose.z) / f.z }) end
    if f.z < -1e-9 then table.insert(hits, { 'B', (board.minZ - pose.z) / f.z }) end
    if f.x < -1e-9 then table.insert(hits, { 'L', (board.minX - pose.x) / f.x }) end
    if f.x > 1e-9 then table.insert(hits, { 'R', (board.maxX - pose.x) / f.x }) end
    table.sort(hits, function(a, b) return a[2] < b[2] end)
    local edge = hits[1][1]
    local gap = math.huge
    for _, c in ipairs(G.corners(pose, size)) do
        for _, e in ipairs(edgeGaps(c, board)) do
            if e[1] == edge and e[2] < gap then gap = e[2] end
        end
    end
    return edge, math.max(1, G.rangeBand(math.max(0, gap)))
end

return G

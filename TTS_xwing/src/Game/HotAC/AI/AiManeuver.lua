-- ~~~~~~
-- HotAC AI maneuver rules (Campaign Book pp. 19-21), ported from xwing-hotac's
-- play engine (src/play/engine/ai.ts rollManeuver, movement.ts aiAdjust).
--
-- Pure Lua, no TTS calls: anything that needs the table (where a maneuver
-- ends, whether it hits an obstacle) is passed in as a function, so the rules
-- can be tested outside the game.
--
-- Maneuvers are the mod's move codes: 's2' straight, 'k4' Koiogran turn,
-- 'bl2'/'br2' banks, 'tl1'/'tr1' turns, with suffixes for the advanced ones
-- ('bl3s' Segnor's loop, 'tr3t' Tallon roll, 's1r' reverse). A ship's dial is
-- its Data.moveSet: codes prefixed with their difficulty, e.g. 'ws2', 'rk4'.
-- ~~~~~~

local G = require("Game.HotAC.AI.AiGeometry")

local M = {}

----------------------------------------------------------------------------
-- Move codes

-- { kind = 's'|'k'|'b'|'t', dir = 'l'|'r'|nil, speed = n, suffix = '' }
M.parse = function(code)
    if type(code) ~= 'string' then return nil end
    local kind, speed, suffix = code:match('^([sk])(%d)(.*)$')
    if kind then
        return { kind = kind, speed = tonumber(speed), suffix = suffix }
    end
    local dir
    kind, dir, speed, suffix = code:match('^([bt])([lr])(%d)(.*)$')
    if kind then
        return { kind = kind, dir = dir, speed = tonumber(speed), suffix = suffix }
    end
    return nil
end

M.format = function(m)
    return m.kind .. (m.dir or '') .. tostring(m.speed) .. (m.suffix or '')
end

-- The maneuver's bearing without its speed: two codes with the same key differ only in speed
M.bearingKey = function(code)
    local m = M.parse(code)
    if not m then return code end
    return m.kind .. (m.dir or '') .. '#' .. m.suffix
end

M.withSpeed = function(code, speed)
    local m = M.parse(code)
    m.speed = speed
    return M.format(m)
end

M.speedOf = function(code)
    local m = M.parse(code)
    return m and m.speed
end

-- Swap left and right ("for targets on the port side ... reversing the maneuver icons", p20)
M.mirror = function(code)
    local m = M.parse(code)
    if not m or not m.dir then return code end
    m.dir = (m.dir == 'l') and 'r' or 'l'
    return M.format(m)
end

-- Koiogran turns, Segnor's loops, Tallon rolls (and other suffixed variants)
M.isAdvanced = function(code)
    local m = M.parse(code)
    return m ~= nil and (m.kind == 'k' or m.suffix ~= '')
end

-- 1 turn left, 2 bank left, 3 straight, 4 bank right, 5 turn right: the
-- template an advanced maneuver uses
M.bearingIndex = function(code)
    local m = M.parse(code)
    if not m then return nil end
    if m.kind == 's' or m.kind == 'k' then return 3 end
    local left = m.dir == 'l'
    if m.kind == 'b' then return left and 2 or 4 end
    return left and 1 or 5
end

-- How different two maneuvers are, for the board edge rule (movement.ts similarity)
M.similarity = function(a, b)
    local ia, ib = M.bearingIndex(a), M.bearingIndex(b)
    local bearingDist
    if ia == nil or ib == nil then
        bearingDist = (M.bearingKey(a) == M.bearingKey(b)) and 0 or 3
    else
        bearingDist = math.abs(ia - ib)
    end
    local adv = (M.isAdvanced(a) ~= M.isAdvanced(b)) and 2 or 0
    return bearingDist * 2 + adv + math.abs((M.speedOf(a) or 0) - (M.speedOf(b) or 0))
end

----------------------------------------------------------------------------
-- The dial

-- 'b', 'w', 'r' (or 'p'), or nil if it isn't on the dial
M.difficulty = function(moveSet, code)
    for _, raw in ipairs(moveSet or {}) do
        if raw:sub(2) == code then
            return raw:sub(1, 1)
        end
    end
    return nil
end

-- The maneuvers a ship may choose: its dial, without red ones while stressed (p20)
M.dial = function(moveSet, stressed)
    local out = {}
    for _, raw in ipairs(moveSet or {}) do
        local diff = raw:sub(1, 1)
        if not (stressed and diff == 'r') then
            table.insert(out, raw:sub(2))
        end
    end
    return out
end

M.onDial = function(dial, code)
    for _, c in ipairs(dial) do
        if c == code then return true end
    end
    return false
end

-- The maneuver with this bearing at the speed closest to `speed` (on a tie, the faster)
M.closestSpeed = function(dial, code, speed)
    local key = M.bearingKey(code)
    local best, bestD, bestS = nil, math.huge, -1
    for _, c in ipairs(dial) do
        if M.bearingKey(c) == key then
            local s = M.speedOf(c)
            local d = math.abs(s - speed)
            if d < bestD or (d == bestD and s > bestS) then
                best, bestD, bestS = c, d, s
            end
        end
    end
    return best
end

-- Flee AI: "use the fastest speed for the selected bearing" (p19)
M.fastestForBearing = function(dial, code)
    local key = M.bearingKey(code)
    local best, bestS = nil, -1
    for _, c in ipairs(dial) do
        if M.bearingKey(c) == key and M.speedOf(c) > bestS then
            best, bestS = c, M.speedOf(c)
        end
    end
    return best
end

----------------------------------------------------------------------------
-- Choosing from the statcard's table

-- The range band for the table (p20): Range 1-2 closing is 'near'; Range 3, or
-- a target that's moving away (fleeing) at Range 1-2 is 'far' ("move outward
-- one range band if the target is moving away"); Range 4+ is 'distant'.
M.rangeBracket = function(range, closing, stressed)
    if stressed then return 'stress' end
    if range >= 4 then return 'distant' end
    if range == 3 or not closing then return 'far' end
    return 'near'
end

-- Roll on a move table. The mod's tables are sparse (an entry covers its roll
-- and the rolls above it up to the next entry) and hold only the right-hand
-- arcs: a target on the left uses the mirrored arc, and the maneuver is
-- mirrored too (p20).
M.rollTable = function(moveTable, arc, bracket, d6, flipArc)
    local flipped = moveTable[arc] == nil
    if flipped then arc = flipArc(arc) end
    local tbl = moveTable[arc] and moveTable[arc][bracket]
    if not tbl then return nil end
    local code
    local roll = d6
    while code == nil and roll > 0 do
        code = tbl[roll]
        roll = roll - 1
    end
    if code and flipped then code = M.mirror(code) end
    return code
end

-- The table a point is in, as the AI sees it (ai.ts bearingTo for a point):
-- bullseye if it's in the bullseye arc, otherwise by its bearing. The range is
-- from the closest point of the AI ship's base, 1-4. A point has no facing,
-- so it counts as closing.
M.pointBearing = function(pose, size, point, degreesToArc)
    local range = math.min(4, math.max(1, G.rangeBand(G.baseToPoint(pose, size, point))))
    if G.inBullseye(pose, size, point) then
        return 'bullseye', range
    end
    local arc = degreesToArc(G.bearing(pose, point))
    return arc.target_arc, range
end

-- The maneuver to fly toward a point: a Flee AI's edge (the nearest point of
-- it), an escape point, or a Strike objective that isn't a ship.
--   opts.pose, opts.size, opts.point: the AI ship and where it's going
--   opts.edge: the edge it's fleeing to (if the point is on an edge)
--   opts.board: the board (for the edge rule)
--   opts.fastest: Flee AI flies the fastest speed for the bearing it rolls
--   opts.moveSet, opts.stressed, opts.moveTable
--   opts.d6: the die roll, or a function that rolls it (only rolled if the table is used)
--   opts.degreesToArc, opts.flipArc: the rule set's
-- Returns the move code and a short explanation.
M.towardPoint = function(opts)
    local dial = M.dial(opts.moveSet, opts.stressed)
    -- the statcards' flee box: "If facing edge at Range 1-2 move at fastest speed" straight off it
    -- (the tables' close bands turn back after passing a ship, which an edge can't be)
    if opts.edge and opts.board then
        local facing, range = G.facingEdge(opts.pose, opts.size, opts.board)
        if facing == opts.edge and range <= 2 then
            local straight = M.fastestForBearing(dial, 's1')
            if straight then
                return straight, string.format('faces the %s edge at range %d: fastest straight', G.EDGE_NAMES[facing], range)
            end
        end
    end
    local arc, range = M.pointBearing(opts.pose, opts.size, opts.point, opts.degreesToArc)
    local bracket = M.rangeBracket(range, true, opts.stressed)
    local d6 = type(opts.d6) == 'function' and opts.d6() or opts.d6
    local code = M.rollTable(opts.moveTable, arc, bracket, d6, opts.flipArc)
    local detail = string.format('%s at range %d, %s table, rolled %d', arc, range, bracket, d6)
    if code == nil then
        return M.closestSpeed(dial, 's2', 2) or 's1', detail .. ': no entry, flies straight'
    end
    if opts.fastest then
        code = M.fastestForBearing(dial, code) or code
    end
    if not M.onDial(dial, code) then
        code = M.closestSpeed(dial, code, M.speedOf(code)) or M.closestSpeed(dial, 's2', 2) or code
    end
    return code, detail
end

----------------------------------------------------------------------------
-- Adjusting before moving (p21)

-- Board edges: "AI ships make every effort to avoid the board edge. If their
-- chosen maneuver causes them to leave the board, select the most similar
-- maneuver that still keeps on the board. If there is no possible maneuver
-- that achieves this, the AI ship is destroyed."
--   stays(code) -> whether the ship stays on the board (or may leave there)
-- Returns the code (nil if none stays on) and a note (nil if unchanged).
M.keepOnBoard = function(code, dial, stays)
    if stays(code) then return code, nil end
    local options = {}
    for i, c in ipairs(dial) do
        table.insert(options, { code = c, sim = M.similarity(code, c), i = i })
    end
    table.sort(options, function(a, b)
        if a.sim ~= b.sim then return a.sim < b.sim end
        return a.i < b.i
    end)
    for _, o in ipairs(options) do
        if stays(o.code) then
            return o.code, string.format('%s would leave the board: flies %s instead', code, o.code)
        end
    end
    return nil, 'every maneuver would leave the board'
end

-- The bearings 45 degrees either side (Koiogran turns become banks)
M.swerveBearings = function(code)
    local m = M.parse(code)
    if not m then return {} end
    if m.kind == 's' or m.kind == 'k' then
        if m.suffix == 'r' then return {} end
        return { 'bl', 'br' }
    elseif m.kind == 'b' then
        return m.dir == 'l' and { 'tl', 's' } or { 's', 'tr' }
    else
        return m.dir == 'l' and { 'bl' } or { 'br' }
    end
end

-- Swerving (p21): "If the AI ship's maneuver template or ship base will overlap
-- an obstacle, it attempts to Swerve. Adjust the intended bearing of the
-- maneuver 45 degrees in either direction and then select a new maneuver at
-- the same speed (or closest speed possible within the limitations of the
-- ship's dial) that brings it closest to its target. If the ship's new
-- maneuver will still collide with the obstacle, perform the original
-- maneuver chosen and suffer the collision." A ship that starts on an
-- obstacle doesn't swerve.
--   hits(code) -> whether it overlaps an obstacle
--   stays(code) -> whether it stays on the board
--   distance(code) -> how far from its target it ends (nil: no target)
-- Returns the code to fly and a note (nil if it didn't hit anything).
M.swerve = function(code, dial, hits, stays, distance, startsOnObstacle)
    if startsOnObstacle or not hits(code) then return code, nil end
    local speed = M.speedOf(code)
    local options = {}
    for _, b in ipairs(M.swerveBearings(code)) do
        local c = M.closestSpeed(dial, b .. '1', speed)
        if c and stays(c) then table.insert(options, c) end
    end
    if #options == 0 then
        return code, string.format("can't swerve from %s: hits the obstacle", code)
    end
    if distance then
        local d = {}
        for _, c in ipairs(options) do d[c] = distance(c) or 0 end
        table.sort(options, function(a, b) return d[a] < d[b] end)
    end
    local best = options[1]
    if hits(best) then
        return code, string.format('swerving to %s would still hit an obstacle: flies %s and hits it', best, code)
    end
    return best, string.format('swerves from %s to %s to miss an obstacle', code, best)
end

return M

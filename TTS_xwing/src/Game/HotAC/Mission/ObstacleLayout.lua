-- Lays a mission's obstacles out at random, beyond range 1 of each other (the Mission
-- Pack: "Range >1 apart") and of the board edges where the mission says so: a port of
-- the xwing-hotac engine's placeObstacles (missions.ts) and layOut (obstacle-layout.ts).
-- Dropped one at a time at random, the first ones can leave no room for the last, so
-- when that fails they're pushed apart, all at once, until they fit.
--
-- Each piece is measured by its outline's convex hull, which is never smaller than the
-- piece: pieces the layout keeps range 1 apart are at least that far apart on the table.
-- Pure Lua: no TTS API.

local Geometry = require("Game.HotAC.Mission.Geometry")

local ObstacleLayout = {}

--- Random places tried for each piece when dropping it.
ObstacleLayout.DROP_TRIES = 120
--- Rounds of pushing apart, the most pushes in each, and pushes without getting closer before giving a round up.
ObstacleLayout.ROUNDS = 20
ObstacleLayout.PUSHES = 60
ObstacleLayout.STALL = 12

local boxOf, boxGap, closestPoints, centroid = Geometry.box, Geometry.boxGap, Geometry.closestPoints, Geometry.centroid
local sqrt = math.sqrt

local function len(x, y) return sqrt(x * x + y * y) end

local function moved(p, dx, dy)
    if dx == 0 and dy == 0 then return p end
    return {
        index = p.index,
        pose = { x = p.pose.x + dx, y = p.pose.y + dy, h = p.pose.h },
        poly = Geometry.translate(p.poly, dx, dy),
        at = { x = p.at.x + dx, y = p.at.y + dy },
        region = p.region,
        r = p.r,
        side = p.side,
    }
end

--- The flat side of an edge piece's hull: the outward normal { x, y } and how far along it the side
--- lies from the piece's centre. The normal is the one `given` (a measured piece's, or the engine's
--- heading for it), else its hull's longest side's.
local function flatSide(hull, given)
    local mid = centroid(hull)
    local bestL, nx, ny = -1, 0, 1
    if given then nx, ny, bestL = given.x, given.y, math.huge end
    for i = 1, given and 0 or #hull do
        local a, b = hull[i], hull[i % #hull + 1]
        local ex, ey = b.x - a.x, b.y - a.y
        local l = len(ex, ey)
        if l > bestL then
            bestL = l
            nx, ny = ey / l, -ex / l
            if (a.x - mid.x) * nx + (a.y - mid.y) * ny < 0 then nx, ny = -nx, -ny end
        end
    end
    local d = -math.huge
    for _, q in ipairs(hull) do d = math.max(d, q.x * nx + q.y * ny) end
    return { x = nx, y = ny, d = d }
end

-- The board's sides by the heading facing out of each: the outward normal, and the side's place along it.
local SIDES = {
    [0] = { x = 0, y = -1, at = function() return 0 end },
    [90] = { x = 1, y = 0, at = function(B) return B end },
    [180] = { x = 0, y = 1, at = function(B) return B end },
    [270] = { x = -1, y = 0, at = function() return 0 end },
}

--- The board edges a rectangle runs along, as the heading facing out of each (the engine's edgesAlong).
function ObstacleLayout.edgesAlong(r)
    local B = Geometry.BOARD
    local out = {}
    if r.y <= 1 then out[#out + 1] = 0 end
    if r.x + r.w >= B - 1 then out[#out + 1] = 90 end
    if r.y + r.h >= B - 1 then out[#out + 1] = 180 end
    if r.x <= 1 then out[#out + 1] = 270 end
    return out
end

--- The edges a mission's edge pieces can go against: those its obstacle area runs along (none if it
--- shares them out among regions).
function ObstacleLayout.edgesFor(rules)
    if rules.polys and #rules.polys > 0 then return {} end
    return ObstacleLayout.edgesAlong(rules.area)
end

--- How far apart two outlines are, and which way the second lies from the first (a unit vector).
local function apart(a, b)
    local d, pa, pb = closestPoints(a, b)
    local dx, dy = nil, nil
    if d > 0 then
        dx, dy = pb.x - pa.x, pb.y - pa.y
    else
        local ca, cb = centroid(a), centroid(b)
        dx, dy = cb.x - ca.x, cb.y - ca.y
    end
    local l = len(dx, dy)
    if l < 1e-6 then return d, 1, 0 end
    return d, dx / l, dy / l
end

--- How far apart two pieces are, and which way the second lies from the first. A piece with `r` is a
--- circle about its pose (a minefield token): measured exactly, and much faster than as a polygon.
local function between(a, b)
    if a.r and b.r then
        local dx, dy = b.pose.x - a.pose.x, b.pose.y - a.pose.y
        local l = len(dx, dy)
        local d = math.max(0, l - a.r - b.r)
        if l < 1e-6 then return d, 1, 0 end
        return d, dx / l, dy / l
    end
    if a.r or b.r then
        local c, q = a, b
        if b.r then c, q = b, a end
        local d, at, inside = Geometry.pointToPolygon(c.pose, q.poly)
        local dx, dy = nil, nil
        if inside then
            local m = centroid(q.poly)
            dx, dy, d = c.pose.x - m.x, c.pose.y - m.y, 0
        else
            dx, dy, d = c.pose.x - at.x, c.pose.y - at.y, math.max(0, d - c.r)
        end
        local l = len(dx, dy)
        if l < 1e-6 then dx, dy, l = 1, 0, 1 end
        -- (dx, dy) points from the polygon to the circle
        if c == a then return d, -dx / l, -dy / l end
        return d, dx / l, dy / l
    end
    return apart(a.poly, b.poly)
end

--- Lays out `items` (each { outline = { {x, y}, ... } about its centre at heading 0, turnable = bool,
--- radius = the radius if it's a circle, edge = set for a cloud edge, put down with its flat side
--- against a board edge the area runs along: the heading its flat side faces, or true to find it (the
--- outline's `flat` normal, else its longest side), inset = how far in from the board's edge, mm })
--- by a mission's obstacle rules. Returns, for each item, { pose = { x, y, h }, poly } or false if it
--- found no place.
---   rules.area     the rectangle {x, y, w, h} the pieces' centres are dropped in
---   rules.polys    convex regions to share the pieces out among, in turn, instead of the area
---   rules.spacing  how far apart, mm (range 1 by default)
---   rules.edge     how far from the board edges, mm
---   rules.avoid    areas to keep out of
---   fixed          polygons already on the board, kept as far away as the pieces are from each other
---   rng            a Random
---   yield          optional: called now and then, so a long layout can be spread over frames
function ObstacleLayout.layOut(rules, items, fixed, rng, yield)
    local S = rules.spacing or Geometry.RANGE
    local edge = rules.edge or 0
    local area = rules.area
    local regions = rules.polys
    local avoid = {}
    for _, a in ipairs(rules.avoid or {}) do avoid[#avoid + 1] = { area = a, poly = Geometry.areaOutline(a) } end
    local fixedList = {}
    for _, poly in ipairs(fixed or {}) do fixedList[#fixedList + 1] = { poly = poly, box = boxOf(poly) } end
    local hulls = {}
    local flats = {}
    for i, item in ipairs(items) do
        hulls[i] = Geometry.convexHull(item.outline)
        if item.edge then
            local given = item.outline.flat
            if not given and type(item.edge) == "number" then
                local e = math.rad(item.edge)
                given = { x = math.sin(e), y = -math.cos(e) }
            end
            flats[i] = flatSide(hulls[i], given)
            flats[i].inset = item.inset or 0
        end
    end
    local edges = ObstacleLayout.edgesFor(rules)
    local B = Geometry.BOARD
    local work = 0
    local function tick(n)
        work = work + n
        if yield and work > 2000 then
            work = 0
            yield()
        end
    end

    local function allowed(p)
        if not Geometry.insideBoard(p.poly) then return false end
        if p.side then
            -- against its side of the board, wherever the mission's area is
        elseif p.region then
            for _, q in ipairs(p.poly) do
                if not Geometry.pointInPolygon(q, p.region) then return false end
            end
        elseif p.at.x < area.x - 0.01 or p.at.x > area.x + area.w + 0.01 or p.at.y < area.y - 0.01 or p.at.y > area.y + area.h + 0.01 then
            return false
        end
        if edge > 0 and not p.side and Geometry.edgeDistance(p.poly) < edge - 0.01 then return false end
        for _, a in ipairs(avoid) do
            if Geometry.polyTouchesArea(p.poly, a.area) or Geometry.overlaps(p.poly, a.poly) then return false end
        end
        return true
    end

    --- A random place along a side of the board for edge piece i, its flat side flush against it.
    local function dropOnEdge(i)
        local f = flats[i]
        if #edges == 0 then return nil end
        local sd = SIDES[edges[math.floor(rng:next() * #edges) + 1]]
        local h = math.deg(math.atan2(sd.y, sd.x) - math.atan2(f.y, f.x)) % 360
        local turned = Geometry.placeShape(hulls[i], { x = 0, y = 0, h = h })
        -- across the side, from one end of the board to the other
        local tx, ty = -sd.y, sd.x
        local lo, hi = math.huge, -math.huge
        for _, q in ipairs(turned) do
            local t = q.x * tx + q.y * ty
            lo, hi = math.min(lo, t), math.max(hi, t)
        end
        local tMin, tMax = 0, B
        if tx + ty < 0 then tMin, tMax = -B, 0 end
        local side = {
            nx = sd.x, ny = sd.y, tx = tx, ty = ty,
            -- just inside the edge
            n = sd.at(B) - f.inset - f.d - 0.005,
            lo = tMin + f.inset - lo, hi = tMax - f.inset - hi,
        }
        if side.hi < side.lo then return nil end
        local t = side.lo + rng:next() * (side.hi - side.lo)
        local cx, cy = sd.x * side.n + tx * t, sd.y * side.n + ty * t
        local pose = { x = cx, y = cy, h = h }
        local p = { index = i, pose = pose, poly = Geometry.placeShape(hulls[i], pose), at = { x = cx, y = cy }, side = side }
        if allowed(p) then return p end
        return nil
    end

    --- A random place for piece i (or nil if it fell where it can't go).
    local function drop(i)
        tick(2 * #hulls[i])
        if flats[i] then return dropOnEdge(i) end
        local cx, cy, region = nil, nil, nil
        if regions and #regions > 0 then
            -- shared out in turn, so each gets as many (Imperial Entanglements: "x6/area")
            region = regions[(i - 1) % #regions + 1]
            local b = boxOf(region)
            cx = b.x0 + rng:next() * (b.x1 - b.x0)
            cy = b.y0 + rng:next() * (b.y1 - b.y0)
        else
            cx = area.x + rng:next() * area.w
            cy = area.y + rng:next() * area.h
        end
        local h = items[i].turnable == false and 0 or rng:next() * 360
        local pose = { x = cx, y = cy, h = h }
        local p = { index = i, pose = pose, poly = Geometry.placeShape(hulls[i], pose), at = { x = cx, y = cy }, region = region, r = items[i].radius }
        if allowed(p) then return p end
        return nil
    end

    --- Pushes a piece back into its region or area, out of the areas to avoid, and away from the edges.
    local function keepIn(p)
        local q = p
        for _, a in ipairs(avoid) do
            local d, dx, dy = apart(a.poly, q.poly)
            if d <= 0 then q = moved(q, dx * 5, dy * 5) end
        end
        if q.side then
            -- an edge piece only slides along its side
            local sd = q.side
            local x, y = q.pose.x, q.pose.y
            local t = math.min(math.max(x * sd.tx + y * sd.ty, sd.lo), sd.hi)
            local wx, wy = sd.nx * sd.n + sd.tx * t, sd.ny * sd.n + sd.ty * t
            return moved(q, wx - x, wy - y)
        elseif q.region then
            local r = q.region
            local mid = centroid(r)
            for i = 1, #r do
                local a, b = r[i], r[i % #r + 1]
                local nx, ny = a.y - b.y, b.x - a.x
                local l = len(nx, ny)
                nx, ny = nx / l, ny / l
                if (mid.x - a.x) * nx + (mid.y - a.y) * ny < 0 then nx, ny = -nx, -ny end
                local out = 0
                for _, pt in ipairs(q.poly) do
                    out = math.max(out, -((pt.x - a.x) * nx + (pt.y - a.y) * ny))
                end
                if out > 0 then q = moved(q, nx * (out + 0.01), ny * (out + 0.01)) end
            end
        else
            local tx = math.min(math.max(q.at.x, area.x), area.x + area.w)
            local ty = math.min(math.max(q.at.y, area.y), area.y + area.h)
            q = moved(q, tx - q.at.x, ty - q.at.y)
        end
        local b = boxOf(q.poly)
        local dx = math.max(0, edge - b.x0) - math.max(0, b.x1 - (B - edge))
        local dy = math.max(0, edge - b.y0) - math.max(0, b.y1 - (B - edge))
        return moved(q, dx, dy)
    end

    local boxes = {}
    --- How far short of range 1 two outlines are (0 if they're far enough).
    local function shortOf(a, ab, b, bb)
        if boxGap(ab, bb) >= S then return 0 end
        tick(#a.poly * #b.poly)
        local d = between(a, b)
        if d >= S then return 0 end
        return S - d
    end
    local function shortfall(pieces, i, p, pb)
        local t = 0
        for _, f in ipairs(fixedList) do t = t + shortOf(p, pb, f, f.box) end
        for j = 1, #items do
            local o = pieces[j]
            if j ~= i and o then t = t + shortOf(p, pb, o, boxes[j]) end
        end
        return t
    end

    --- A random place for piece i: the first clear of the rest, else the least short of them.
    local function dropAt(pieces, i)
        local best, bestS = nil, nil
        for _ = 1, ObstacleLayout.DROP_TRIES do
            local p = drop(i)
            if p then
                local s = shortfall(pieces, i, p, boxOf(p.poly))
                if not best or s < bestS then best, bestS = p, s end
                if s == 0 then break end
            end
        end
        return best
    end

    -- the biggest first, as the hardest to fit (pieces for a board edge before them)
    local order = {}
    local size = {}
    for i = 1, #items do
        local b = boxOf(hulls[i])
        size[i] = (b.x1 - b.x0) * (b.y1 - b.y0) + (flats[i] and 1e9 or 0)
        order[i] = i
    end
    table.sort(order, function(a, b)
        if size[a] ~= size[b] then return size[a] > size[b] end
        return a < b
    end)

    local pieces = {}
    for _, i in ipairs(order) do
        pieces[i] = dropAt(pieces, i)
        if pieces[i] then boxes[i] = boxOf(pieces[i].poly) end
    end

    --- How bad a layout is: pieces missing, overlapping or out of place first, then the total shortfall.
    local function score(ps)
        local bad, total = 0, 0
        for i = 1, #items do
            local p = ps[i]
            if not p then
                bad = bad + 1
            else
                if not allowed(p) then bad = bad + 1 end
                for _, f in ipairs(fixedList) do
                    local s = shortOf(p, boxes[i], f, f.box)
                    if s >= S then bad = bad + 1 end
                    total = total + s
                end
                for j = i + 1, #items do
                    local o = ps[j]
                    if o then
                        local s = shortOf(p, boxes[i], o, boxes[j])
                        if s >= S then bad = bad + 1 end
                        total = total + s
                    end
                end
            end
        end
        return { bad, total }
    end
    local function better(a, b) return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) end
    local function copy(ps)
        local out = {}
        for i = 1, #items do out[i] = ps[i] end
        return out
    end

    local now = score(pieces)
    local best = { pieces = copy(pieces), score = now }
    local done = now[1] == 0 and now[2] == 0
    local round = 0
    while not done and round < ObstacleLayout.ROUNDS do
        round = round + 1
        local roundBest = now
        local stale = 0
        local push = 0
        while push < ObstacleLayout.PUSHES and stale < ObstacleLayout.STALL do
            push = push + 1
            -- each pair too close pushes apart, half each (all of it off an obstacle already down)
            local dx, dy = {}, {}
            for i = 1, #items do dx[i], dy[i] = 0, 0 end
            for i = 1, #items do
                local p = pieces[i]
                if p then
                    for _, f in ipairs(fixedList) do
                        if boxGap(boxes[i], f.box) < S then
                            tick(#p.poly * #f.poly)
                            local d, ux, uy = between(f, p)
                            if d < S then
                                dx[i] = dx[i] + ux * (S - d + 0.5)
                                dy[i] = dy[i] + uy * (S - d + 0.5)
                            end
                        end
                    end
                    for j = i + 1, #items do
                        local o = pieces[j]
                        if o and boxGap(boxes[i], boxes[j]) < S then
                            tick(#p.poly * #o.poly)
                            local d, ux, uy = between(p, o)
                            if d < S then
                                local k = (S - d) / 2 + 0.5
                                dx[i], dy[i] = dx[i] - ux * k, dy[i] - uy * k
                                dx[j], dy[j] = dx[j] + ux * k, dy[j] + uy * k
                            end
                        end
                    end
                end
            end
            local still = true
            for i = 1, #items do
                local p = pieces[i]
                if p then
                    if len(dx[i], dy[i]) >= 0.1 then still = false end
                    pieces[i] = keepIn(moved(p, dx[i], dy[i]))
                    boxes[i] = boxOf(pieces[i].poly)
                end
            end
            now = score(pieces)
            if better(now, best.score) then best = { pieces = copy(pieces), score = now } end
            if now[1] == 0 and now[2] == 0 then
                done = true
                break
            end
            -- pushes that cancel out, or that get no closer to a fit, are stuck
            if still then break end
            if better(now, roundBest) then
                roundBest = now
                stale = 0
            else
                stale = stale + 1
            end
        end
        if done then break end
        -- stuck: drop a piece that found no place yet, else the one furthest short of range 1, somewhere else
        local worst, most = nil, 0
        for i = 1, #items do
            if not pieces[i] then
                worst, most = i, math.huge
                break
            end
        end
        if not worst then
            for i = 1, #items do
                local p = pieces[i]
                local s = shortfall(pieces, i, p, boxes[i]) + (allowed(p) and 0 or 10 * S)
                if s > most then worst, most = i, s end
            end
        end
        if not worst then break end
        local p = (pieces[worst] and drop(worst)) or dropAt(pieces, worst)
        if p then
            pieces[worst] = p
            boxes[worst] = boxOf(p.poly)
        end
    end

    local out = done and pieces or best.pieces
    if not done then
        -- no layout range 1 apart: keep the best, leaving out any piece out of place or overlapping another
        for i = 1, #items do
            local p = out[i]
            if p then
                local bad = not allowed(p)
                for _, f in ipairs(fixedList) do
                    if Geometry.overlaps(p.poly, f.poly) then bad = true end
                end
                for j = 1, i - 1 do
                    if out[j] and Geometry.overlaps(p.poly, out[j].poly) then bad = true end
                end
                if bad then out[i] = nil end
            end
        end
    end
    local result = {}
    for i = 1, #items do
        local p = out[i]
        if p then
            result[i] = { pose = p.pose, poly = Geometry.placeShape(items[i].outline, p.pose), hull = p.poly }
        else
            result[i] = false
        end
    end
    return result
end

return ObstacleLayout

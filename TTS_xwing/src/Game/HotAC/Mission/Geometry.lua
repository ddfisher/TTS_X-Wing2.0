-- Plane geometry for laying out a HOTAC mission, in the xwing-hotac engine's frame:
-- millimetres on the 914.4 mm board, x from the west edge, y from the north edge
-- (so y grows southwards, "down" the board), headings in degrees clockwise from north.
-- Points are { x = , y = }; polygons are lists of points. Pure Lua: no TTS API.

local Geometry = {}

Geometry.BOARD = 914.4
Geometry.RANGE = 100

local sin, cos, rad, sqrt, huge = math.sin, math.cos, math.rad, math.sqrt, math.huge

function Geometry.v(x, y) return { x = x, y = y } end

--- Unit vector pointing along a heading.
function Geometry.dirOf(h)
    return { x = sin(rad(h)), y = -cos(rad(h)) }
end

--- Unit vector pointing to the right of a heading.
function Geometry.rightOf(h)
    return Geometry.dirOf(h + 90)
end

--- A point given in a pose's frame: `forward` mm ahead of it and `right` mm to its right.
function Geometry.localPoint(pose, forward, right)
    local d, r = Geometry.dirOf(pose.h), Geometry.rightOf(pose.h)
    return { x = pose.x + d.x * forward + r.x * right, y = pose.y + d.y * forward + r.y * right }
end

function Geometry.normHeading(h)
    return ((h % 360) + 360) % 360
end

--- An outline given about its centre at heading 0 ({ {x, y}, ... } pairs, as the engine's shapes),
--- turned to a pose's heading (clockwise) and moved to its position.
function Geometry.placeShape(poly, pose)
    local c, s = cos(rad(pose.h)), sin(rad(pose.h))
    local out = {}
    for i, p in ipairs(poly) do
        local x, y = p[1] or p.x, p[2] or p.y
        out[i] = { x = pose.x + x * c - y * s, y = pose.y + x * s + y * c }
    end
    return out
end

function Geometry.translate(poly, dx, dy)
    local out = {}
    for i, p in ipairs(poly) do out[i] = { x = p.x + dx, y = p.y + dy } end
    return out
end

--- A square base (or any square) of a size, centred on a pose and turned to its heading.
function Geometry.square(pose, size)
    local h = size / 2
    return Geometry.placeShape({ { -h, -h }, { h, -h }, { h, h }, { -h, h } }, pose)
end

--- A circle as a polygon of n sides that holds the whole circle.
function Geometry.circle(cx, cy, r, n)
    n = n or 16
    local out = {}
    local rr = r / cos(math.pi / n)
    for i = 0, n - 1 do
        local a = (i / n) * 2 * math.pi
        out[#out + 1] = { x = cx + rr * cos(a), y = cy + rr * sin(a) }
    end
    return out
end

function Geometry.rect(r)
    return { { x = r.x, y = r.y }, { x = r.x + r.w, y = r.y }, { x = r.x + r.w, y = r.y + r.h }, { x = r.x, y = r.y + r.h } }
end

function Geometry.centroid(poly)
    local x, y = 0, 0
    for _, p in ipairs(poly) do
        x = x + p.x
        y = y + p.y
    end
    return { x = x / #poly, y = y / #poly }
end

function Geometry.box(poly)
    local x0, y0, x1, y1 = huge, huge, -huge, -huge
    for _, p in ipairs(poly) do
        if p.x < x0 then x0 = p.x end
        if p.y < y0 then y0 = p.y end
        if p.x > x1 then x1 = p.x end
        if p.y > y1 then y1 = p.y end
    end
    return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

--- The gap between two boxes (0 if they meet): two outlines are never closer than their boxes.
function Geometry.boxGap(a, b)
    local dx = math.max(0, a.x0 - b.x1, b.x0 - a.x1)
    local dy = math.max(0, a.y0 - b.y1, b.y0 - a.y1)
    return sqrt(dx * dx + dy * dy)
end

function Geometry.pointInPolygon(p, poly)
    local inside = false
    local j = #poly
    for i = 1, #poly do
        local a, b = poly[i], poly[j]
        if (a.y > p.y) ~= (b.y > p.y) and p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x then
            inside = not inside
        end
        j = i
    end
    return inside
end

--- The closest point to p on segment ab, and its distance.
local function closestOnSegment(p, a, b)
    local abx, aby = b.x - a.x, b.y - a.y
    local l2 = abx * abx + aby * aby
    local t = 0
    if l2 > 0 then
        t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / l2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local q = { x = a.x + abx * t, y = a.y + aby * t }
    local dx, dy = p.x - q.x, p.y - q.y
    return q, sqrt(dx * dx + dy * dy)
end
Geometry.closestOnSegment = closestOnSegment

--- How far a point is from a polygon's outline, and the closest point on it; `inside` if it's in the polygon.
function Geometry.pointToPolygon(p, poly)
    local best, at = huge, poly[1]
    for i = 1, #poly do
        local q, d = closestOnSegment(p, poly[i], poly[i % #poly + 1])
        if d < best then best, at = d, q end
    end
    return best, at, Geometry.pointInPolygon(p, poly)
end

local function cross(ox, oy, ax, ay, bx, by)
    return (ax - ox) * (by - oy) - (ay - oy) * (bx - ox)
end

local function segmentsCross(a, b, c, d)
    local d1 = cross(c.x, c.y, d.x, d.y, a.x, a.y)
    local d2 = cross(c.x, c.y, d.x, d.y, b.x, b.y)
    local d3 = cross(a.x, a.y, b.x, b.y, c.x, c.y)
    local d4 = cross(a.x, a.y, b.x, b.y, d.x, d.y)
    return ((d1 > 0 and d2 < 0) or (d1 < 0 and d2 > 0)) and ((d3 > 0 and d4 < 0) or (d3 < 0 and d4 > 0))
end

--- Whether two simple polygons (convex or not) overlap: their edges cross, or one is inside the other.
function Geometry.overlaps(a, b)
    if #a == 0 or #b == 0 then return false end
    if Geometry.boxGap(Geometry.box(a), Geometry.box(b)) > 0 then return false end
    for i = 1, #a do
        local p, q = a[i], a[i % #a + 1]
        for j = 1, #b do
            if segmentsCross(p, q, b[j], b[j % #b + 1]) then return true end
        end
    end
    return Geometry.pointInPolygon(a[1], b) or Geometry.pointInPolygon(b[1], a)
end

--- How far apart two polygons are (0 if they overlap), and the closest points on each.
function Geometry.closestPoints(a, b)
    if Geometry.overlaps(a, b) then
        local c = Geometry.centroid(b)
        return 0, c, c
    end
    local best, pa, pb = huge, a[1], b[1]
    -- a vertex further from the other outline's box than the closest yet can't be closer to the outline
    local ab, bb = Geometry.box(a), Geometry.box(b)
    local function boxDistance(p, x)
        local dx = math.max(x.x0 - p.x, 0, p.x - x.x1)
        local dy = math.max(x.y0 - p.y, 0, p.y - x.y1)
        return sqrt(dx * dx + dy * dy)
    end
    for i = 1, #a do
        local p = a[i]
        if boxDistance(p, bb) < best then
            for j = 1, #b do
                local q, d = closestOnSegment(p, b[j], b[j % #b + 1])
                if d < best then best, pa, pb = d, p, q end
            end
        end
    end
    for j = 1, #b do
        local p = b[j]
        if boxDistance(p, ab) < best then
            for i = 1, #a do
                local q, d = closestOnSegment(p, a[i], a[i % #a + 1])
                if d < best then best, pa, pb = d, q, p end
            end
        end
    end
    return best, pa, pb
end

function Geometry.distance(a, b)
    return (Geometry.closestPoints(a, b))
end

--- The convex hull of a polygon's points (anticlockwise on screen), for quick and safe spacing checks.
function Geometry.convexHull(poly)
    local pts = {}
    for i, p in ipairs(poly) do pts[i] = { x = p[1] or p.x, y = p[2] or p.y } end
    table.sort(pts, function(p, q) return p.x < q.x or (p.x == q.x and p.y < q.y) end)
    if #pts < 3 then return pts end
    local lower, upper = {}, {}
    for _, p in ipairs(pts) do
        while #lower >= 2 and cross(lower[#lower - 1].x, lower[#lower - 1].y, lower[#lower].x, lower[#lower].y, p.x, p.y) <= 0 do
            lower[#lower] = nil
        end
        lower[#lower + 1] = p
    end
    for i = #pts, 1, -1 do
        local p = pts[i]
        while #upper >= 2 and cross(upper[#upper - 1].x, upper[#upper - 1].y, upper[#upper].x, upper[#upper].y, p.x, p.y) <= 0 do
            upper[#upper] = nil
        end
        upper[#upper + 1] = p
    end
    lower[#lower] = nil
    upper[#upper] = nil
    for _, p in ipairs(upper) do lower[#lower + 1] = p end
    return lower
end

function Geometry.insideBoard(poly)
    local B = Geometry.BOARD
    for _, p in ipairs(poly) do
        if p.x < -0.01 or p.y < -0.01 or p.x > B + 0.01 or p.y > B + 0.01 then return false end
    end
    return true
end

--- How far a polygon is from the nearest board edge.
function Geometry.edgeDistance(poly)
    local B = Geometry.BOARD
    local d = huge
    for _, p in ipairs(poly) do
        d = math.min(d, p.x, p.y, B - p.x, B - p.y)
    end
    return d
end

-- Mission areas: { rect = {x, y, w, h} }, { circle = {x, y, r} } or { poly = { points } }

function Geometry.inArea(area, p, slop)
    slop = slop or 0.5
    if area.rect then
        local r = area.rect
        return p.x >= r.x - slop and p.x <= r.x + r.w + slop and p.y >= r.y - slop and p.y <= r.y + r.h + slop
    elseif area.circle then
        local c = area.circle
        local dx, dy = p.x - c.x, p.y - c.y
        return sqrt(dx * dx + dy * dy) <= c.r + slop
    else
        return Geometry.pointInPolygon(p, area.poly)
    end
end

--- Whether any of a polygon is in an area (its corners or its centre: good enough for obstacles).
function Geometry.polyTouchesArea(poly, area)
    if Geometry.inArea(area, Geometry.centroid(poly), 0) then return true end
    for _, p in ipairs(poly) do
        if Geometry.inArea(area, p, 0) then return true end
    end
    return false
end

--- An area's outline as a polygon (a circle as a 32-gon around it).
function Geometry.areaOutline(area)
    if area.rect then return Geometry.rect(area.rect) end
    if area.circle then return Geometry.circle(area.circle.x, area.circle.y, area.circle.r, 32) end
    return area.poly
end

return Geometry

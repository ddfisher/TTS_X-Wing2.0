-- ~~~~~~
-- HotAC AI target selection helpers (Campaign Book p19), ported from
-- xwing-hotac's play engine (src/play/engine/ai.ts nearestBy, selectTarget).
--
-- Candidates are plain tables:
--   { id = guid, range = band (0 touching), distance = mm, angle = degrees off dead ahead }
-- ~~~~~~

local T = {}

-- Distances this close (mm) count as "similar"
T.SIMILAR_MM = 5

-- "Determining Nearest": the target that is physically nearest in the
-- shortest range band; of targets at similar distances, the one closest to
-- being directly ahead of the AI ship.
T.nearerThan = function(a, b)
    local ra, rb = math.max(1, a.range), math.max(1, b.range)
    if ra ~= rb then return ra < rb end
    if math.abs(a.distance - b.distance) > T.SIMILAR_MM then return a.distance < b.distance end
    local oa, ob = math.abs(a.angle or 0), math.abs(b.angle or 0)
    if oa ~= ob then return oa < ob end
    return tostring(a.id) < tostring(b.id)
end

-- Nearest first. (Picking the nearest each time, rather than table.sort with
-- nearerThan, which isn't a strict order: "similar" doesn't chain, and Lua's
-- sort can fail on that.)
T.sortNearest = function(cands)
    local rest, out = {}, {}
    for _, c in ipairs(cands) do table.insert(rest, c) end
    while #rest > 0 do
        local bi = 1
        for i = 2, #rest do
            if T.nearerThan(rest[i], rest[bi]) and not T.nearerThan(rest[bi], rest[i]) then bi = i end
        end
        table.insert(out, table.remove(rest, bi))
    end
    return out
end

-- "Touching: AI ships ignore targets they are touching unless there are no
-- other targets within range."
T.touchingPool = function(cands)
    local notTouching, inRange = {}, false
    for _, c in ipairs(cands) do
        if c.range > 0 then
            table.insert(notTouching, c)
            if c.range <= 3 then inRange = true end
        end
    end
    if inRange then return notTouching end
    return cands
end

-- The nearest candidate, after the touching rule
T.nearest = function(cands)
    return T.sortNearest(T.touchingPool(cands))[1]
end

return T

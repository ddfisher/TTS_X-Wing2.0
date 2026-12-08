-- ~~~~~~
-- HotAC AI formations (Campaign Book p19, p21, p23), ported from xwing-hotac's
-- play engine (src/play/engine/formation.ts and ai.ts aiActivate).
--
-- A squad's ships of one type and Initiative fly in formation. The first of
-- them to activate (its lowest-numbered ship) selects the target and the
-- maneuver from its own position and facing; the rest select the same target
-- and fly the same maneuver, each swerving on its own (p21).
--
-- Breaking Formation (p23): a ship leaves when (1) it's no longer at range 1
-- of any other ship in the formation, or (2) it's no longer facing the same
-- way as the majority of the formation; the whole formation breaks when (3)
-- one of its ships collides with, or suffers damage from, a Rebel ship.
--
-- Pure Lua: ships are plain tables
--   { id = guid, number = n, rot = degrees, activated = bool, deviated = bool }
-- and anything that measures the table is passed in.
-- ~~~~~~

local G = require("Game.HotAC.AI.AiGeometry")

local F = {}

-- Ships within this many degrees of each other face the same way. (The play
-- engine uses 1 degree; TTS physics can nudge a resting model a little, so
-- this allows a touch more. Swerves differ by 45 degrees, so it can't hide one.)
F.SAME_HEADING = 2

-- A formation's ships, lowest number first
F.sortByNumber = function(members)
    local out = {}
    for _, s in ipairs(members) do table.insert(out, s) end
    table.sort(out, function(a, b)
        if (a.number or math.huge) ~= (b.number or math.huge) then
            return (a.number or math.huge) < (b.number or math.huge)
        end
        return tostring(a.id) < tostring(b.id)
    end)
    return out
end

-- The choice this formation made this round, if one of its ships has already chosen
--   state: { [formationId] = { round = n, move = code, target = guid|nil, point = {x,z}|nil, edge = 'T'|nil } }
F.sharedChoice = function(state, formationId, round)
    local c = state and formationId and state[formationId]
    if c and c.round == round then return c end
    return nil
end

F.recordChoice = function(state, formationId, round, choice)
    choice.round = round
    state[formationId] = choice
    return choice
end

-- How a ship that isn't the first of its formation to activate flies:
--   'ion': ionized, it flies the ion maneuver (it still targets the formation's target)
--   'own': stressed, and the formation's maneuver is red for it: it rolls on
--          its own stressed table for the formation's target (ai.ts aiActivate)
--   'shared': the formation's maneuver
F.followerMove = function(ionised, stressed, sharedDifficulty)
    if ionised then return 'ion' end
    if stressed and sharedDifficulty == 'r' then return 'own' end
    return 'shared'
end

-- Whether a ship flew off its formation's maneuver: it swerved, kept to the
-- board, overlapped a ship, flew the ion maneuver or its stressed table.
-- Breaking formation over facing goes to the ships that did, when there's no majority.
F.deviated = function(sharedMove, flownMove, fullMove)
    return sharedMove == nil or sharedMove ~= flownMove or not fullMove
end

-- Once every ship in a formation has moved and acted, which of them break
-- off (formation.ts checkFormation). Out of range 1 of all the others
-- (condition 1, checked again among those left until none leaves); not
-- facing the way most of the formation faces (condition 2). With no majority
-- (a formation of two that disagrees, or an even split), the ships that flew
-- the formation's maneuver as chosen keep the formation; then the larger
-- group; then the one with the lowest-numbered ship. A ship left on its own
-- is no longer in a formation.
--   members: the formation's ships still in play
--   rangeBetween(a, b) -> the range band between two ships
-- Returns { { id = guid, reason = text }, ... } in number order, or nil if some ship has yet to move.
F.checkBreak = function(members, rangeBetween)
    for _, s in ipairs(members) do
        if not s.activated then return nil end
    end
    members = F.sortByNumber(members)
    local out = {}
    if #members < 2 then
        for _, s in ipairs(members) do
            table.insert(out, { id = s.id, reason = 'no other ship left in its formation' })
        end
        return out
    end

    -- condition 2: group the ships by heading
    local groups = {}
    for _, s in ipairs(members) do
        local placed = false
        for _, gr in ipairs(groups) do
            if math.abs(G.angleDiff(gr[1].rot, s.rot)) <= F.SAME_HEADING then
                table.insert(gr, s)
                placed = true
                break
            end
        end
        if not placed then table.insert(groups, { s }) end
    end
    local function asChosen(gr)
        local n = 0
        for _, s in ipairs(gr) do
            if not s.deviated then n = n + 1 end
        end
        return n
    end
    local keep, facing
    for _, gr in ipairs(groups) do
        if #gr * 2 > #members then keep = gr end
    end
    if keep then
        facing = 'facing a different way from most of its formation'
    else
        local sorted = {}
        for _, gr in ipairs(groups) do table.insert(sorted, gr) end
        table.sort(sorted, function(a, b)
            if asChosen(a) ~= asChosen(b) then return asChosen(a) > asChosen(b) end
            if #a ~= #b then return #a > #b end
            return (a[1].number or 0) < (b[1].number or 0)
        end)
        keep = sorted[1]
        facing = 'facing a different way from its formation, off the maneuver it chose'
    end
    local kept = {}
    for _, s in ipairs(keep) do kept[s.id] = true end

    -- condition 1: measured among the formation as it stood, then among the ships left, until none leaves
    local function alone(among)
        local out2 = {}
        for _, s in ipairs(among) do
            local near = false
            for _, o in ipairs(among) do
                if o ~= s and rangeBetween(s, o) <= 1 then
                    near = true
                    break
                end
            end
            if not near then table.insert(out2, s) end
        end
        return out2
    end
    local gone = {}
    local first = {}
    for _, s in ipairs(alone(members)) do first[s.id] = true end
    for _, s in ipairs(members) do
        if first[s.id] then
            gone[s.id] = 'out of range 1 of its formation'
        elseif not kept[s.id] then
            gone[s.id] = facing
        end
    end
    while true do
        local left = {}
        for _, s in ipairs(members) do
            if not gone[s.id] then table.insert(left, s) end
        end
        local more = alone(left)
        if #more == 0 or #left < 2 then
            if #left == 1 then gone[left[1].id] = 'no other ship left in its formation' end
            break
        end
        for _, s in ipairs(more) do gone[s.id] = 'out of range 1 of its formation' end
    end
    for _, s in ipairs(members) do
        if gone[s.id] then table.insert(out, { id = s.id, reason = gone[s.id] }) end
    end
    return out
end

return F

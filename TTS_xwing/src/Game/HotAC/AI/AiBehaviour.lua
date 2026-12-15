-- ~~~~~~
-- HotAC AI behaviours (Campaign Book p19 "Other A.I. Target Selections") and
-- the per-ship AI settings.
--
--   attack  the statcard's own targeting (the default)
--   strike  "relentlessly pursue a specific target (usually a mission
--           objective) and use that target for movement and action selection"
--   flee    "Mission special rules will specify a board edge. These ships will
--           use the nearest point of that board edge as their target. When
--           performing a maneuver, use the fastest speed for the selected
--           bearing." Fleeing to a point (an escape area marker) works the
--           same way, and the ship leaves by the edge nearest that point.
--   escort  "These ships only have modified Action Selection. If their escort
--           target is within Range 1, they will use the Protect Action on it."
--
-- A ship's settings live in its "HotacAI" table (the mission setup writes it):
--   { behaviour = 'attack'|'strike'|'flee'|'escort',
--     objective = name or GUID (or several, comma separated) of the Strike/Escort target,
--     objectiveGUID = GUID of that target,
--     fleeEdge = 'T'|'B'|'L'|'R' (or north/south/west/east, top/bottom/left/right),
--     fleeTo = name or GUID of an object to flee toward,
--     formation = id shared by the ships flying together,
--     leftFormation = { id, round, reason, whole } of the formation it last broke off,
--     number = the number on its base (activation order within an Initiative),
--     init = its Initiative, squad = its squad's name, ... }
--
-- Pure Lua, no TTS calls.
-- ~~~~~~

local G = require("Game.HotAC.AI.AiGeometry")

local B = {}

B.MODES = { attack = true, strike = true, flee = true, escort = true }

local function trim(s)
    return (s or ''):match('^%s*(.-)%s*$')
end

local function copy(t)
    local out = {}
    for k, v in pairs(t or {}) do out[k] = v end
    return out
end

-- The ship's behaviour: its settings', else Strike if it has an old-style
-- Strike target list ("strike name1,name2"), else Attack
B.behaviourOf = function(config, strikeTargets)
    local b = config and config.behaviour
    if type(b) == 'string' and B.MODES[b:lower()] then return b:lower() end
    if strikeTargets and #strikeTargets > 0 then return 'strike' end
    return 'attack'
end

-- The names/GUIDs of a Strike or Escort ship's objective(s)
B.objectives = function(config, strikeTargets)
    local out, seen = {}, {}
    local function add(v)
        v = trim(v)
        if v ~= '' and not seen[v] then
            seen[v] = true
            table.insert(out, v)
        end
    end
    if config then
        if config.objectiveGUID then add(config.objectiveGUID) end
        if type(config.objective) == 'string' then
            for part in config.objective:gmatch('[^,]+') do add(part) end
        elseif type(config.objective) == 'table' then
            for _, part in ipairs(config.objective) do add(part) end
        end
    end
    for _, part in ipairs(strikeTargets or {}) do add(part) end
    return out
end

-- Whether a target (by name and GUID) is one of the ship's objectives
B.isObjective = function(objectives, name, guid)
    name, guid = trim(name), trim(guid)
    for _, o in ipairs(objectives) do
        if o == name or o == guid then return true end
    end
    return false
end

B.fleeEdge = function(config)
    return config and G.normalizeEdge(config.fleeEdge)
end

-- A short label for the chat as a ship activates: its behaviour, an escort's
-- charge and its formation ("Attack AI, formation Alpha", "Escort AI for Shuttle")
B.label = function(config, strikeTargets)
    local b = B.behaviourOf(config, strikeTargets)
    local out = b:sub(1, 1):upper() .. b:sub(2) .. ' AI'
    if b == 'escort' then
        local objs = B.objectives(config, strikeTargets)
        if #objs > 0 then out = out .. ' for ' .. table.concat(objs, ', ') end
    end
    if config and config.formation then out = out .. ', formation ' .. tostring(config.formation) end
    return out
end

-- A one-line summary for the chat
B.describe = function(config, strikeTargets)
    local b = B.behaviourOf(config, strikeTargets)
    local parts = { b:sub(1, 1):upper() .. b:sub(2) .. ' AI' }
    local objs = B.objectives(config, strikeTargets)
    if (b == 'strike' or b == 'escort') then
        table.insert(parts, #objs > 0 and ('target: ' .. table.concat(objs, ', ')) or 'no target set')
    elseif b == 'flee' then
        local edge = B.fleeEdge(config)
        if config and config.fleeTo then
            table.insert(parts, 'toward ' .. config.fleeTo)
        else
            table.insert(parts, edge and ('to the ' .. G.EDGE_NAMES[edge] .. ' edge') or 'to the nearest edge')
        end
    end
    if b == 'attack' and config and type(config.hunting) == 'string' and config.hunting ~= '' then
        table.insert(parts, 'hunting ' .. config.hunting)
    end
    if config and config.formation then table.insert(parts, 'formation ' .. tostring(config.formation)) end
    if config and config.number then table.insert(parts, 'number ' .. tostring(config.number)) end
    return table.concat(parts, ', ')
end

-- Applies an "ai ..." command typed into a ship's description:
--   ai attack | ai strike <names> | ai escort <name> | ai flee [edge or name]
--   ai formation <id> | ai formation none | ai number <n> | ai status
-- Returns the new settings and a message, or nil and an error.
B.applyCommand = function(config, cmd)
    local rest = trim(cmd):match('^[aA][iI]%s+(.*)$')
    if not rest then return nil, 'not an ai command' end
    local word, arg = rest:match('^(%S+)%s*(.-)%s*$')
    word = (word or ''):lower()
    local out = copy(config)
    if word == 'attack' then
        out.behaviour = 'attack'
    elseif word == 'strike' or word == 'escort' then
        if arg == '' then return nil, word .. ' needs a target: ai ' .. word .. ' <name>' end
        out.behaviour = word
        out.objective = arg
        out.objectiveGUID = nil
    elseif word == 'flee' then
        out.behaviour = 'flee'
        out.fleeEdge, out.fleeTo = nil, nil
        if arg ~= '' then
            local edge = G.normalizeEdge(arg)
            if edge then out.fleeEdge = edge else out.fleeTo = arg end
        end
    elseif word == 'formation' then
        out.leftFormation = nil
        if arg == '' or arg:lower() == 'none' or arg:lower() == 'off' then
            out.formation = nil
        else
            out.formation = arg
        end
    elseif word == 'number' then
        local n = tonumber(arg)
        if not n then return nil, 'ai number needs a number' end
        out.number = n
    elseif word == 'status' then
        return out, nil
    else
        return nil, 'unknown ai command "' .. word .. '" (attack, strike, escort, flee, formation, number, status)'
    end
    return out, nil
end

return B

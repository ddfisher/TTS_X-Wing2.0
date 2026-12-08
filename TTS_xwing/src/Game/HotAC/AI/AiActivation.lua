-- ~~~~~~
-- HotAC AI activation order (Campaign Book p17, p18): AI ships activate in
-- Initiative order, lowest first, and before Rebel ships of the same
-- Initiative; AI ships of the same Initiative go in the order of the numbers
-- on their bases, lowest to highest.
--
-- They engage the other way round, highest Initiative first, still before the
-- Rebels of the same Initiative ("The Empire always has initiative") and in
-- the order of their numbers (xwing-hotac engine.ts order).
--
-- Pure Lua: ships are plain tables { id = guid, init = n, number = n|nil, name = text }.
-- ~~~~~~

local A = {}

local function before(a, b)
    local ia, ib = a.init or 0, b.init or 0
    if ia ~= ib then return ia < ib end
    local na, nb = a.number or math.huge, b.number or math.huge
    if na ~= nb then return na < nb end
    local ma, mb = a.name or '', b.name or ''
    if ma ~= mb then return ma < mb end
    return tostring(a.id) < tostring(b.id)
end

-- All the ships in activation order
A.order = function(ships)
    local out = {}
    for _, s in ipairs(ships) do table.insert(out, s) end
    table.sort(out, before)
    return out
end

-- The ships still to activate this round, in order
A.remaining = function(ships, activated)
    local out = {}
    for _, s in ipairs(A.order(ships)) do
        if not activated[s.id] then table.insert(out, s) end
    end
    return out
end

-- The next Initiative step: the lowest Initiative with an AI ship still to
-- activate, and those ships in order. Nil when every ship has activated.
A.nextStep = function(ships, activated)
    local rest = A.remaining(ships, activated)
    if #rest == 0 then return nil, {} end
    local init = rest[1].init or 0
    local step = {}
    for _, s in ipairs(rest) do
        if (s.init or 0) == init then table.insert(step, s) end
    end
    return init, step
end

local function engagesBefore(a, b)
    local ia, ib = a.init or 0, b.init or 0
    if ia ~= ib then return ia > ib end
    return before(a, b)
end

-- All the ships in engagement order
A.engageOrder = function(ships)
    local out = {}
    for _, s in ipairs(ships) do table.insert(out, s) end
    table.sort(out, engagesBefore)
    return out
end

-- The ships still to engage this round, in order
A.engageRemaining = function(ships, engaged)
    local out = {}
    for _, s in ipairs(A.engageOrder(ships)) do
        if not engaged[s.id] then table.insert(out, s) end
    end
    return out
end

-- The next Engagement step: the highest Initiative with an AI ship still to
-- engage, and those ships in order. Nil when every ship has engaged.
A.nextEngageStep = function(ships, engaged)
    local rest = A.engageRemaining(ships, engaged)
    if #rest == 0 then return nil, {} end
    local init = rest[1].init or 0
    local step = {}
    for _, s in ipairs(rest) do
        if (s.init or 0) == init then table.insert(step, s) end
    end
    return init, step
end

-- A ship's number: the one stored for it, or else the last number in its name ("Alpha 3", "TIE Fighter #12")
A.numberFromName = function(name)
    if type(name) ~= 'string' then return nil end
    local n = name:match('(%d+)%D*$')
    return n and tonumber(n) or nil
end

return A

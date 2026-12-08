-- ~~~~~~
-- HotAC AI weapons: an AI ship's primary weapons, from its printed stats, and
-- the ordnance and cannons the Imperial pilot cards give it ("Imperial AI and
-- Elite Pilot Cards" v2.07.25), as xwing-hotac's play engine has them
-- (src/play/engine/data.ts primaryWeapons, ai-abilities.ts printedWeapon).
--
-- A weapon is a plain table:
--   { id, name, source = 'primary' | the card's name, arc, attack,
--     minRange, maxRange, rangeBonus, requires = 'lock' | 'focus' | nil,
--     charges = its most charges (nil for none), effect, note }
-- arc: 'front', 'rear', 'turret', 'doubleturret', 'bullseye', 'fullfront',
-- 'left', 'right'.
--
-- Pure Lua, no TTS calls.
-- ~~~~~~

local Stats = require("Game.HotAC.AI.AiShipStats")

local W = {}

-- The stat field for each primary arc, in the order a card lists them
W.PRIMARY_ARCS = {
    { field = 'attack', arc = 'front', name = 'primary weapon' },
    { field = 'attackb', arc = 'rear', name = 'rear primary weapon' },
    { field = 'attackt', arc = 'turret', name = 'turret' },
    { field = 'attackdt', arc = 'doubleturret', name = 'double turret' },
    { field = 'attackbull', arc = 'bullseye', name = 'bullseye primary weapon' },
    { field = 'attackf', arc = 'fullfront', name = 'primary weapon' },
    { field = 'attackl', arc = 'left', name = 'left primary weapon' },
    { field = 'attackr', arc = 'right', name = 'right primary weapon' },
}

-- A ship type's printed stats, or nil if it isn't known
W.stats = function(shipId)
    return shipId and Stats[shipId] or nil
end

-- The primary weapons of a ship type: each is range 1-3 and gets the range bonuses
W.primaryWeapons = function(stats)
    local out = {}
    for _, p in ipairs(W.PRIMARY_ARCS) do
        local value = stats and stats[p.field]
        if value and value > 0 then
            table.insert(out, {
                id = 'primary-' .. p.arc,
                name = p.name,
                source = 'primary',
                arc = p.arc,
                attack = value,
                minRange = 1,
                maxRange = 3,
                rangeBonus = true,
            })
        end
    end
    return out
end

-- The Imperial pilot cards' weapons. effect:
--   hitToCrit    "Change 1 [Hit] result to a [Crit] result" (after the dice are modified)
--   critsToHits  "after the Modify Attack Dice step, change all [Crit] results to [Hit] results"
--   ion          1 [Hit] damage, and ion tokens for the other results
--   critsFirst   crits are cancelled before hits; after it hits the defender loses 1 shield (Plasma Torpedoes)
-- note: what it does that the players resolve themselves
W.ORDNANCE = {
    ['advanced proton torpedoes'] = { name = 'Advanced Proton Torpedoes', arc = 'front', attack = 5, minRange = 1, maxRange = 1,
        charges = 1, requires = 'lock', effect = 'hitToCrit' },
    ['cluster missiles'] = { name = 'Cluster Missiles', arc = 'front', attack = 3, minRange = 1, maxRange = 2,
        charges = 1, requires = 'lock',
        note = 'after this attack it may attack again, as a bonus attack against a different target at range 0-1 of the defender, ignoring the Lock requirement' },
    ['concussion missiles'] = { name = 'Concussion Missiles', arc = 'front', attack = 3, minRange = 2, maxRange = 3,
        charges = 3, requires = 'lock', note = 'if it hits, each ship at range 0-1 of the defender exposes 1 of its damage cards' },
    ['heavy laser cannon'] = { name = 'Heavy Laser Cannon', arc = 'bullseye', attack = 4, minRange = 2, maxRange = 3,
        effect = 'critsToHits' },
    ['homing missiles'] = { name = 'Homing Missiles', arc = 'front', attack = 4, minRange = 2, maxRange = 3,
        charges = 1, requires = 'lock',
        note = "the defender may choose to suffer 1 hit instead: then these dice don't count and the attack hits" },
    ['ion cannon'] = { name = 'Ion Cannon', arc = 'bullseye', attack = 3, minRange = 1, maxRange = 3, effect = 'ion' },
    ['ion pulse missile'] = { name = 'Ion Pulse Missile', arc = 'front', attack = 3, minRange = 2, maxRange = 3,
        charges = 1, requires = 'lock', effect = 'ion' },
    ['plasma torpedoes'] = { name = 'Plasma Torpedoes', arc = 'front', attack = 3, minRange = 2, maxRange = 3,
        charges = 2, requires = 'lock', effect = 'critsFirst' },
    ['proton rockets'] = { name = 'Proton Rockets', arc = 'front', attack = 5, minRange = 1, maxRange = 2,
        charges = 1, requires = 'focus' },
    ['proton torpedoes'] = { name = 'Proton Torpedoes', arc = 'front', attack = 4, minRange = 2, maxRange = 3,
        charges = 1, requires = 'lock', effect = 'hitToCrit' },
}

-- Missiles, torpedoes and rockets have the ordnance icon: no range bonuses (cannons get them)
W.isOrdnance = function(name)
    local n = (name or ''):lower()
    return n:find('torpedo') ~= nil or n:find('missile') ~= nil or n:find('rocket') ~= nil
end

local function trim(s)
    return (s or ''):match('^%s*(.-)%s*$')
end

-- An ordnance or cannon card by name (any case), or nil
W.lookup = function(name)
    return W.ORDNANCE[trim(name):lower()]
end

-- The weapon a card gives, with its charges left. entry: { name, charges = left, max = its most }
W.cardWeapon = function(entry)
    local def = W.lookup(entry.name)
    if not def then return nil end
    local w = {}
    for k, v in pairs(def) do w[k] = v end
    w.id = 'card-' .. def.name
    w.source = def.name
    w.rangeBonus = not W.isOrdnance(def.name)
    if def.charges then
        w.maxCharges = entry.max or def.charges
        w.charges = entry.charges or w.maxCharges
    end
    -- the TIE Advanced v1's 4-charge Cluster Missiles: "Fire primary if you only have 1 target at range 1"
    if def.name == 'Cluster Missiles' and (w.maxCharges or 0) >= 4 then
        w.primaryIfOneAtRange1 = true
    end
    return w
end

-- Every weapon of a ship: its primaries, then its cards' (config.weapons, in the order they were added)
W.weaponsOf = function(shipId, config)
    local out = W.primaryWeapons(W.stats(shipId))
    for _, entry in ipairs((config and config.weapons) or {}) do
        local w = W.cardWeapon(entry)
        if w then table.insert(out, w) end
    end
    return out
end

-- The names of the cards W.ORDNANCE knows, for a help message
W.names = function()
    local out = {}
    for _, def in pairs(W.ORDNANCE) do table.insert(out, def.name) end
    table.sort(out)
    return out
end

-- "ai weapon <name> [charges]", "ai weapon none": the new list of card weapons, or nil and an error
W.applyCommand = function(weapons, arg)
    arg = trim(arg)
    local out = {}
    for _, e in ipairs(weapons or {}) do table.insert(out, { name = e.name, charges = e.charges, max = e.max }) end
    if arg == '' then
        return nil, 'ai weapon needs a card: ' .. table.concat(W.names(), ', ') .. ' (or "none")'
    end
    if arg:lower() == 'none' or arg:lower() == 'off' then
        return {}, nil
    end
    local name, count = arg:match('^(.-)%s+(%d+)$')
    if not name then name = arg end
    local def = W.lookup(name)
    if not def then
        return nil, 'unknown weapon "' .. name .. '": ' .. table.concat(W.names(), ', ')
    end
    -- adding a card it has again refills (or resets) its charges
    for i = #out, 1, -1 do
        if out[i].name == def.name then table.remove(out, i) end
    end
    local max = tonumber(count) or def.charges
    table.insert(out, { name = def.name, charges = max, max = max })
    return out, nil
end

-- A short description of a ship's card weapons and their charges ("Proton Torpedoes (1/1)")
W.describe = function(weapons)
    local parts = {}
    for _, e in ipairs(weapons or {}) do
        if e.max then
            table.insert(parts, string.format('%s (%d/%d charges)', e.name, e.charges or e.max, e.max))
        else
            table.insert(parts, e.name)
        end
    end
    return table.concat(parts, ', ')
end

return W

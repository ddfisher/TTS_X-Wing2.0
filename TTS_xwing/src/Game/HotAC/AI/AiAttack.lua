-- ~~~~~~
-- HotAC AI attacks (Campaign Book p22, "Step 4: Attack Targets" and "Rolling
-- Attack and Defense Dice"), ported from xwing-hotac's play engine
-- (src/play/engine/ai.ts aiAttackChoice; attack.ts stepAttack,
-- aiModifyAttackDice, resolveAttack; dice.ts).
--
-- A.plan(world, ship) works out an AI ship's whole attack: its target and
-- weapon, its dice, the tokens it spends on them, and the defense dice the
-- defender rolls. Global.lua's AIModule carries it out on the table and asks
-- the defender for its evade results.
--
-- The world, as for AiController, plus:
--   world.info(ship).shipId -> the ship's Data.shipId
--   world.attackTokens(ship) -> { focus, calculate, deplete, disarm, cloak } (counts)
--   world.attackTargets(ship, weapon) -> the enemy ships in the weapon's arc:
--       { ship, id, name, range, obstructed, bullseye, distance (mm), angle, shipId }
--   world.hasLock(ship, target) -> bool: the AI ship has the target locked
--   world.onAsteroid(ship) -> bool
--   world.random(n) -> 1..n
--
-- Pure Lua, no TTS calls.
-- ~~~~~~

local T = require("Game.HotAC.AI.AiTargeting")
local W = require("Game.HotAC.AI.AiWeapons")
local B = require("Game.HotAC.AI.AiBehaviour")

local A = {}

-- RR Attack: "There is always a minimum of 0 and a maximum of 6"
A.MAX_DICE = 6

-- The faces of the eight-sided dice
A.ATTACK_FACES = { 'hit', 'hit', 'hit', 'crit', 'focus', 'focus', 'blank', 'blank' }
A.DEFENSE_FACES = { 'evade', 'evade', 'evade', 'focus', 'focus', 'blank', 'blank', 'blank' }

-- The statcards' attack priorities (p22 step 4), by ship id. "Nearest Enemy" for the rest.
A.RULES = {
    tieadvancedx1 = { 'locked', 'nearest' },
    tiesabomber = { 'locked', 'nearest' },
    tiededefender = { 'locked', 'nearest' },
    vt49decimator = { 'locked', 'nearest' },
}

A.rulesFor = function(shipId)
    return A.RULES[shipId] or { 'nearest' }
end

----------------------------------------------------------------------------
-- Choosing the attack

-- How good an attack is: its red dice, less a little for the defender's range
-- 3 die and an obstruction's die (ai.ts aiAttackChoice "value")
A.value = function(c)
    local w = c.weapon
    local v = w.attack
    if w.rangeBonus and c.range <= 1 then v = v + 1 end
    if w.rangeBonus and c.range == 3 then v = v - 0.5 end
    if c.obstructed then v = v - 0.5 end
    return v
end

local function special(c)
    return c.weapon.source == 'primary' and 0 or 1
end

-- The best attack against one defender: the most red dice, and on a tie a
-- special weapon (the statcards' "prio: Torpedo, Missile, front arc")
A.bestAgainst = function(choices, targetId)
    local mine, atRange1 = {}, {}
    for _, c in ipairs(choices) do
        if c.targetId == targetId then table.insert(mine, c) end
        if c.range <= 1 then atRange1[c.targetId] = true end
    end
    local targetsAtRange1 = 0
    for _ in pairs(atRange1) do targetsAtRange1 = targetsAtRange1 + 1 end
    local hasPrimary = false
    for _, c in ipairs(mine) do
        if special(c) == 0 then hasPrimary = true end
    end
    local best = nil
    for _, c in ipairs(mine) do
        -- the TIE Advanced v1's Cluster Missiles: "Fire primary if you only have 1 target at range 1"
        local barred = hasPrimary and c.weapon.primaryIfOneAtRange1 and c.range <= 1 and targetsAtRange1 == 1
        if not barred then
            if best == nil or A.value(c) > A.value(best) or (A.value(c) == A.value(best) and special(c) > special(best)) then
                best = c
            end
        end
    end
    return best
end

-- The defenders, nearest first (p19 "Determining Nearest", measured as the attack would be)
A.byNearest = function(choices)
    local cands, byId = {}, {}
    for _, c in ipairs(choices) do
        local cand = byId[c.targetId]
        if cand == nil then
            local best = A.bestAgainst(choices, c.targetId)
            if best then
                cand = { id = c.targetId, range = best.range, distance = c.distance or 0, angle = c.angle or 0, choice = best }
                byId[c.targetId] = cand
                table.insert(cands, cand)
            end
        elseif (c.distance or 0) < cand.distance then
            -- how far away it is: the shortest of the weapons' measurements
            cand.distance = c.distance
        end
    end
    table.sort(cands, T.nearerThan)
    return cands
end

-- The attack the AI makes (p22 step 4), and why:
--   opts.rules: the statcard's priorities ('locked', 'nearest')
--   opts.behaviour: 'strike' fires on its objective "unless they can make a
--     Range 1 attack against something else" (p19); opts.isObjective(choice)
--   opts.isHunted(choice): a Revenge Ace attacks the Rebel it hunts when it
--     can (the play engine's aiAttack hook for that mission)
A.choose = function(choices, opts)
    opts = opts or {}
    if #choices == 0 then return nil end
    if opts.isHunted then
        local hunted = {}
        for _, c in ipairs(choices) do
            if opts.isHunted(c) then table.insert(hunted, c) end
        end
        if #hunted > 0 then
            return A.bestAgainst(hunted, hunted[1].targetId), 'the Rebel it hunts'
        end
    end
    local nearest = A.byNearest(choices)
    if opts.behaviour == 'strike' and opts.isObjective then
        local range1Other, objective = false, nil
        for _, c in ipairs(choices) do
            if opts.isObjective(c) then
                objective = objective or c
            elseif c.range <= 1 then
                range1Other = true
            end
        end
        if objective and not range1Other then
            for _, cand in ipairs(nearest) do
                if opts.isObjective(cand.choice) then return cand.choice, 'its Strike target' end
            end
        end
    end
    for _, rule in ipairs(opts.rules or { 'nearest' }) do
        for _, cand in ipairs(nearest) do
            if rule == 'nearest' then return cand.choice, 'the nearest enemy' end
            if rule == 'locked' and cand.choice.locked then return cand.choice, 'the ship it has locked' end
        end
    end
    return nil
end

----------------------------------------------------------------------------
-- The dice

A.count = function(dice, face)
    local n = 0
    for _, d in ipairs(dice) do
        if d.face == face then n = n + 1 end
    end
    return n
end

A.faces = function(dice)
    local out = {}
    for _, d in ipairs(dice) do table.insert(out, d.face) end
    return out
end

local function clamp(n)
    return math.min(A.MAX_DICE, math.max(0, n))
end

-- How many attack dice (RR Attack 2a), and what changed the number.
-- opts: deplete (it has a deplete token), atc (Advanced Targeting Computer applies)
A.attackDiceCount = function(weapon, range, opts)
    opts = opts or {}
    local n, notes = weapon.attack, {}
    if weapon.rangeBonus and range <= 1 then
        n = n + 1
        table.insert(notes, '+1 at range 1')
    end
    if opts.atc then
        n = n + 1
        table.insert(notes, '+1 Advanced Targeting Computer')
    end
    if opts.deplete then
        n = n - 1
        table.insert(notes, '-1 deplete')
    end
    return clamp(n), notes
end

A.rollAttack = function(n, random)
    local dice = {}
    for i = 1, n do dice[i] = { face = A.ATTACK_FACES[random(8)] } end
    return dice
end

-- The AI attacker's dice (p22): "AI ships attempt to maximize the result of
-- each dice roll they make using any tokens and reroll abilities". "If the AI
-- has a target lock on the defender, use it to reroll all blanks. If the AI
-- does not have a focus token, also reroll all focus results. Spend a focus
-- token if there is at least 1 eye result to convert to a hit." Then a
-- calculate token for each focus result left (RR Calculate).
-- have: { lock = bool, focus = n, calculate = n }. Changes dice; returns
-- what it spent ({ lock, focus, calculate }) and a line for each step.
A.modifyAttack = function(dice, have, random)
    local spent, steps = { lock = false, focus = 0, calculate = 0 }, {}
    local focus, calculate = have.focus or 0, have.calculate or 0
    if have.lock then
        local n = 0
        for _, d in ipairs(dice) do
            if d.face == 'blank' or (focus == 0 and d.face == 'focus') then
                d.face = A.ATTACK_FACES[random(8)]
                d.rerolled = true
                n = n + 1
            end
        end
        if n > 0 then
            spent.lock = true
            table.insert(steps, string.format('spends its lock to reroll %d: %s', n, table.concat(A.faces(dice), ' ')))
        end
    end
    if focus > 0 and A.count(dice, 'focus') > 0 then
        for _, d in ipairs(dice) do
            if d.face == 'focus' then d.face = 'hit' end
        end
        spent.focus = 1
        table.insert(steps, 'spends its focus token: ' .. table.concat(A.faces(dice), ' '))
    end
    while calculate > spent.calculate and A.count(dice, 'focus') > 0 do
        for _, d in ipairs(dice) do
            if d.face == 'focus' then
                d.face = 'hit'
                break
            end
        end
        spent.calculate = spent.calculate + 1
        table.insert(steps, 'spends a calculate token: ' .. table.concat(A.faces(dice), ' '))
    end
    return spent, steps
end

-- What changes the dice once they're modified: Advanced Targeting Computer
-- (TIE Advanced x1 statcard: "change 1 Hit result into a Critical Hit
-- result") and the weapon's own effect. Returns a line for each change.
A.afterModify = function(weapon, dice, atc)
    local steps = {}
    local function hitToCrit(why)
        for _, d in ipairs(dice) do
            if d.face == 'hit' then
                d.face = 'crit'
                table.insert(steps, why .. ' changes a hit to a crit')
                return
            end
        end
    end
    if atc then hitToCrit('Advanced Targeting Computer') end
    if weapon.effect == 'hitToCrit' then hitToCrit(weapon.name) end
    if weapon.effect == 'critsToHits' and A.count(dice, 'crit') > 0 then
        for _, d in ipairs(dice) do
            if d.face == 'crit' then d.face = 'hit' end
        end
        table.insert(steps, weapon.name .. ' changes its crits to hits')
    end
    return steps
end

-- How many defense dice the defender rolls (RR Attack 3a), and why: its
-- agility, +1 at range 3 (not for ordnance), +1 if obstructed
A.defenseDiceCount = function(agility, weapon, range, obstructed)
    local parts = {}
    local n = agility
    if agility then table.insert(parts, 'agility ' .. agility) end
    local extra = 0
    if weapon.rangeBonus and range == 3 then
        extra = extra + 1
        table.insert(parts, '+1 at range 3')
    end
    if obstructed then
        extra = extra + 1
        table.insert(parts, '+1 obstructed')
    end
    if n == nil then return nil, extra, parts end
    return clamp(n + extra), extra, parts
end

----------------------------------------------------------------------------
-- The result

-- Neutralize Results (RR Attack 4): each evade cancels a hit, then a crit
-- (crits first for Plasma Torpedoes)
A.neutralize = function(hits, crits, evades, critsFirst)
    if critsFirst then
        local c = math.min(crits, evades)
        crits, evades = crits - c, evades - c
        hits = math.max(0, hits - evades)
    else
        local h = math.min(hits, evades)
        hits, evades = hits - h, evades - h
        crits = math.max(0, crits - evades)
    end
    return hits, crits
end

-- What the defender suffers from the results left: { hits, crits, ions, shieldLoss }
A.damage = function(weapon, hits, crits)
    local total = hits + crits
    if total == 0 then return { hits = 0, crits = 0, ions = 0, shieldLoss = 0 } end
    if weapon.effect == 'ion' then
        -- "spend 1 [Hit] or [Crit] result to cause the defender to suffer 1 [Hit]. All other hits inflict Ion tokens"
        return { hits = 1, crits = 0, ions = total - 1, shieldLoss = 0 }
    end
    return { hits = hits, crits = crits, ions = 0, shieldLoss = weapon.effect == 'critsFirst' and 1 or 0 }
end

local function plural(n, one, many)
    return string.format('%d %s', n, n == 1 and one or (many or one .. 's'))
end

-- "2 hits and 1 crit", "no damage"
A.describeDamage = function(d)
    local parts = {}
    if d.hits > 0 then table.insert(parts, plural(d.hits, 'hit')) end
    if d.crits > 0 then table.insert(parts, plural(d.crits, 'crit')) end
    local text = #parts > 0 and table.concat(parts, ' and ') or 'no damage'
    if d.ions > 0 then text = text .. ', and ' .. plural(d.ions, 'ion token') end
    if d.shieldLoss > 0 then text = text .. ', and loses 1 shield' end
    return text
end

----------------------------------------------------------------------------
-- The whole attack

-- The attacks a ship could make now: every weapon it can fire (its charges,
-- its requirement), at every enemy in the weapon's arc and range
A.choices = function(world, ship, weapons, tokens)
    local out, locks = {}, {}
    local function locked(t)
        if locks[t.id] == nil then locks[t.id] = world.hasLock(ship, t.ship) and true or false end
        return locks[t.id]
    end
    for _, w in ipairs(weapons) do
        if w.charges == nil or w.charges > 0 then
            for _, t in ipairs(world.attackTargets(ship, w)) do
                local inRange = t.range ~= nil and t.range >= w.minRange and t.range <= w.maxRange
                local inArc = w.arc ~= 'bullseye' or t.bullseye
                if inRange and inArc then
                    local ok = true
                    if w.requires == 'lock' then ok = locked(t) end
                    if w.requires == 'focus' then ok = (tokens.focus or 0) > 0 end
                    if ok then
                        table.insert(out, {
                            target = t.ship, targetId = t.id, targetName = t.name, targetShipId = t.shipId,
                            weapon = w, range = t.range, obstructed = t.obstructed and true or false,
                            bullseye = t.bullseye, distance = t.distance, angle = t.angle,
                            locked = locked(t),
                        })
                    end
                end
            end
        end
    end
    return out
end

-- Why the ship can't attack at all, or nil
A.cannotAttack = function(world, ship, tokens)
    if (tokens.cloak or 0) > 0 then return "it's cloaked" end
    if (tokens.disarm or 0) > 0 then return "it's disarmed" end
    if world.onAsteroid(ship) then return "it's on an asteroid" end
    return nil
end

-- The AI ship's attack, worked out in full. Returns the plan, or nil and why it doesn't attack.
-- plan = { target, targetName, weapon, range, obstructed, why, rolled = {faces}, dice = {faces},
--          notes = {lines}, spend = { lock, focus, calculate, deplete, charge },
--          hits, crits, defense = { dice = n or nil, extra = n, parts = {...} } }
A.plan = function(world, ship)
    local info = world.info(ship)
    local tokens = world.attackTokens(ship)
    local why = A.cannotAttack(world, ship, tokens)
    if why then return nil, string.format("%s doesn't attack: %s.", info.name, why) end
    local weapons = W.weaponsOf(info.shipId, info.config)
    if #weapons == 0 then
        return nil, string.format("%s doesn't attack: its ship (%s) has no primary weapon the AI knows.", info.name, tostring(info.shipId))
    end
    local choices = A.choices(world, ship, weapons, tokens)
    local objectives = B.objectives(info.config, info.strikeTargets)
    local behaviour = B.behaviourOf(info.config, info.strikeTargets)
    local hunting = info.config and info.config.hunting
    local isHunted = nil
    if behaviour == 'attack' and type(hunting) == 'string' and hunting ~= '' then
        isHunted = function(c) return B.isObjective({ hunting }, c.targetName, c.targetId) end
    end
    local choice, reason = A.choose(choices, {
        rules = A.rulesFor(info.shipId),
        behaviour = behaviour,
        isObjective = function(c) return B.isObjective(objectives, c.targetName, c.targetId) end,
        isHunted = isHunted,
    })
    if choice == nil then
        return nil, string.format('%s has no enemy in arc and range, so it doesn\'t attack.', info.name)
    end

    local w = choice.weapon
    local notes = {}
    local atc = info.shipId == 'tieadvancedx1' and w.source == 'primary' and choice.locked
    local deplete = (tokens.deplete or 0) > 0
    local n, countNotes = A.attackDiceCount(w, choice.range, { deplete = deplete, atc = atc })
    local dice = A.rollAttack(n, world.random)
    local rolled = A.faces(dice)
    local spent, steps = A.modifyAttack(dice, {
        lock = choice.locked,
        focus = tokens.focus or 0,
        calculate = tokens.calculate or 0,
    }, world.random)
    for _, s in ipairs(steps) do table.insert(notes, s) end
    for _, s in ipairs(A.afterModify(w, dice, atc)) do table.insert(notes, s) end

    local stats = W.stats(choice.targetShipId)
    local defDice, defExtra, defParts = A.defenseDiceCount(stats and stats.agility, w, choice.range, choice.obstructed)
    return {
        target = choice.target,
        targetId = choice.targetId,
        targetName = choice.targetName,
        weapon = w,
        range = choice.range,
        obstructed = choice.obstructed,
        why = reason,
        count = n,
        countNotes = countNotes,
        rolled = rolled,
        dice = A.faces(dice),
        notes = notes,
        spend = {
            lock = spent.lock,
            focus = spent.focus,
            calculate = spent.calculate,
            deplete = deplete,
            charge = w.charges ~= nil,
        },
        hits = A.count(dice, 'hit'),
        crits = A.count(dice, 'crit'),
        defense = { dice = defDice, extra = defExtra, parts = defParts },
    }
end

return A

-- Tests for Game/HotAC/AI/AiAttack.lua and AiWeapons.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local A = require("Game.HotAC.AI.AiAttack")
local W = require("Game.HotAC.AI.AiWeapons")
local B = require("Game.HotAC.AI.AiBehaviour")

local T = {}

-- a die that rolls these faces in turn (1-3 hit, 4 crit, 5-6 focus, 7-8 blank)
local FACE = { hit = 1, crit = 4, focus = 5, blank = 7 }
local function rolls(...)
    local list, i = { ... }, 0
    return function(n)
        lu.assertEquals(n, 8)
        i = i + 1
        local f = list[i]
        if f == nil then error('rolled more dice than expected') end
        return FACE[f]
    end
end

local function dice(...)
    local out = {}
    for _, f in ipairs({ ... }) do table.insert(out, { face = f }) end
    return out
end

local function primary(attack)
    return { id = 'primary-front', name = 'primary weapon', source = 'primary', arc = 'front', attack = attack or 2,
        minRange = 1, maxRange = 3, rangeBonus = true }
end

local function card(name, charges)
    return W.cardWeapon({ name = name, charges = charges })
end

----------------------------------------------------------------------------
-- Weapons

function T:test_primary_weapons_come_from_the_printed_stats()
    local tie = W.weaponsOf('tielnfighter', {})
    lu.assertEquals(#tie, 1)
    lu.assertEquals(tie[1].attack, 2)
    lu.assertEquals(tie[1].arc, 'front')
    lu.assertTrue(tie[1].rangeBonus)
    local lambda = W.weaponsOf('lambdaclasst4ashuttle', nil)
    lu.assertEquals({ lambda[1].arc, lambda[1].attack, lambda[2].arc, lambda[2].attack }, { 'front', 3, 'rear', 2 })
    local vt49 = W.weaponsOf('vt49decimator')
    lu.assertEquals({ vt49[1].arc, vt49[1].attack }, { 'doubleturret', 3 })
    -- the mod's own ids where the builder's differ
    lu.assertEquals(W.weaponsOf('tiededefender')[1].attack, 3)
    lu.assertEquals(W.stats('tiededefender').agility, 3)
    lu.assertEquals(#W.weaponsOf('nosuchship'), 0)
end

function T:test_card_weapons_and_their_charges()
    local ws = W.weaponsOf('tiesabomber', { weapons = { { name = 'Proton Torpedoes', charges = 0, max = 1 }, { name = 'Ion Cannon' } } })
    lu.assertEquals(#ws, 3)
    local torps, ion = ws[2], ws[3]
    lu.assertEquals({ torps.attack, torps.minRange, torps.maxRange, torps.requires, torps.charges }, { 4, 2, 3, 'lock', 0 })
    -- ordnance gets no range bonus; a cannon does
    lu.assertFalse(torps.rangeBonus)
    lu.assertTrue(ion.rangeBonus)
    lu.assertNil(ion.charges)
    lu.assertEquals(ion.arc, 'bullseye')
    lu.assertTrue(card('Cluster Missiles', 4).primaryIfOneAtRange1 == nil)
    lu.assertTrue(W.cardWeapon({ name = 'Cluster Missiles', max = 4 }).primaryIfOneAtRange1)
end

function T:test_the_weapon_command()
    local list, err = W.applyCommand(nil, 'proton torpedoes')
    lu.assertNil(err)
    lu.assertEquals(list, { { name = 'Proton Torpedoes', charges = 1, max = 1 } })
    list = W.applyCommand(list, 'Cluster Missiles 4')
    lu.assertEquals(list[2], { name = 'Cluster Missiles', charges = 4, max = 4 })
    -- adding it again refills it
    list[1].charges = 0
    list = W.applyCommand(list, 'Proton Torpedoes')
    lu.assertEquals(list[2], { name = 'Proton Torpedoes', charges = 1, max = 1 })
    lu.assertEquals(W.applyCommand(list, 'none'), {})
    local bad
    list, bad = W.applyCommand({}, 'Death Star')
    lu.assertNil(list)
    lu.assertStrContains(bad, 'unknown weapon')
    -- through the description command
    local cfg = B.applyCommand({ number = 1 }, 'ai weapon Heavy Laser Cannon')
    lu.assertEquals(cfg.weapons, { { name = 'Heavy Laser Cannon' } })
    lu.assertStrContains(B.describe(cfg), 'weapons: Heavy Laser Cannon')
    cfg = B.applyCommand(cfg, 'ai weapon none')
    lu.assertNil(cfg.weapons)
end

----------------------------------------------------------------------------
-- Choosing the attack

local function choice(target, weapon, range, extra)
    local c = { targetId = target, targetName = target, weapon = weapon, range = range, distance = range * 100 - 50, angle = 0 }
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

function T:test_nearest_is_the_range_band_then_the_distance()
    local p = primary()
    local c, why = A.choose({
        choice('far', p, 3),
        choice('near', p, 2, { distance = 190 }),
        choice('nearer', p, 2, { distance = 120 }),
    }, { rules = { 'nearest' } })
    lu.assertEquals(c.targetId, 'nearer')
    lu.assertEquals(why, 'the nearest enemy')
    -- similar distances: the one more nearly ahead
    c = A.choose({
        choice('left', p, 2, { distance = 150, angle = -40 }),
        choice('ahead', p, 2, { distance = 152, angle = 5 }),
    })
    lu.assertEquals(c.targetId, 'ahead')
end

function T:test_a_locked_ship_first_when_the_statcard_says_so()
    local p = primary()
    local list = { choice('near', p, 1), choice('locked', p, 3, { locked = true }) }
    lu.assertEquals(A.choose(list, { rules = { 'locked', 'nearest' } }).targetId, 'locked')
    lu.assertEquals(A.choose(list, { rules = { 'nearest' } }).targetId, 'near')
    -- nothing locked: the nearest
    local c, why = A.choose({ choice('near', p, 1), choice('far', p, 3) }, { rules = { 'locked', 'nearest' } })
    lu.assertEquals(c.targetId, 'near')
    lu.assertEquals(why, 'the nearest enemy')
end

function T:test_strike_ai_fires_on_its_objective_unless_it_has_a_range_1_shot_at_something_else()
    local p = primary()
    local isObjective = function(c) return c.targetId == 'transport' end
    local opts = { behaviour = 'strike', isObjective = isObjective, rules = { 'nearest' } }
    local c, why = A.choose({ choice('xwing', p, 2), choice('transport', p, 3) }, opts)
    lu.assertEquals(c.targetId, 'transport')
    lu.assertEquals(why, 'its Strike target')
    lu.assertEquals(A.choose({ choice('xwing', p, 1), choice('transport', p, 3) }, opts).targetId, 'xwing')
end

function T:test_the_weapon_with_the_most_red_dice()
    local p, torps = primary(2), card('Proton Torpedoes', 1)
    -- range 2: torpedoes' 4 beat the primary's 2
    lu.assertEquals(A.choose({ choice('x', p, 2), choice('x', torps, 2) }).weapon.name, 'Proton Torpedoes')
    -- range 1: the Advanced Proton Torpedoes' 5 beat the primary's 2 + 1
    local apt = card('Advanced Proton Torpedoes', 1)
    lu.assertEquals(A.choose({ choice('x', p, 1), choice('x', apt, 1) }).weapon.name, 'Advanced Proton Torpedoes')
    -- a tie (Cluster Missiles' 3, the primary's 2 + 1 at range 1): the special weapon
    local cluster = card('Cluster Missiles', 1)
    lu.assertEquals(A.choose({ choice('x', p, 1), choice('x', cluster, 1) }).weapon.name, 'Cluster Missiles')
    -- "Fire primary if you only have 1 target at range 1"
    local v1 = W.cardWeapon({ name = 'Cluster Missiles', max = 4 })
    lu.assertEquals(A.choose({ choice('x', p, 1), choice('x', v1, 1) }).weapon.name, 'primary weapon')
    lu.assertEquals(A.choose({ choice('x', p, 1), choice('x', v1, 1), choice('y', p, 1, { distance = 90 }) }).weapon.name,
        'Cluster Missiles')
    -- obstructed and at range 3 it's worth less
    lu.assertEquals(A.value(choice('x', p, 3, { obstructed = true })), 1)
end

----------------------------------------------------------------------------
-- The dice

function T:test_attack_dice()
    local p, torps = primary(2), card('Proton Torpedoes', 1)
    lu.assertEquals(A.attackDiceCount(p, 1), 3)
    lu.assertEquals(A.attackDiceCount(p, 2), 2)
    lu.assertEquals(A.attackDiceCount(card('Advanced Proton Torpedoes', 1), 1), 5)
    lu.assertEquals(A.attackDiceCount(torps, 2), 4)
    local n, notes = A.attackDiceCount(p, 1, { deplete = true, atc = true })
    lu.assertEquals(n, 3)
    lu.assertEquals(notes, { '+1 at range 1', '+1 Advanced Targeting Computer', '-1 deplete' })
    lu.assertEquals(A.attackDiceCount(primary(6), 1), 6)
end

function T:test_a_lock_rerolls_blanks_and_without_a_focus_token_focus_results_too()
    local d = dice('hit', 'focus', 'blank')
    local spent, steps = A.modifyAttack(d, { lock = true, focus = 1 }, rolls('focus'))
    lu.assertEquals(A.faces(d), { 'hit', 'hit', 'hit' })
    lu.assertEquals(spent, { lock = true, focus = 1, calculate = 0 })
    lu.assertEquals(steps, { 'spends its lock to reroll 1: hit focus focus', 'spends its focus token: hit hit hit' })

    d = dice('hit', 'focus', 'blank')
    spent = A.modifyAttack(d, { lock = true, focus = 0 }, rolls('crit', 'blank'))
    lu.assertEquals(A.faces(d), { 'hit', 'crit', 'blank' })
    lu.assertTrue(d[2].rerolled and d[3].rerolled)
    lu.assertEquals(spent, { lock = true, focus = 0, calculate = 0 })
end

function T:test_a_lock_with_nothing_to_reroll_is_kept()
    local d = dice('hit', 'focus')
    local spent = A.modifyAttack(d, { lock = true, focus = 1 }, rolls())
    lu.assertFalse(spent.lock)
    lu.assertEquals(A.faces(d), { 'hit', 'hit' })
end

function T:test_calculate_tokens_change_one_focus_result_each()
    local d = dice('focus', 'focus', 'focus')
    local spent = A.modifyAttack(d, { calculate = 2 }, rolls())
    lu.assertEquals(spent.calculate, 2)
    lu.assertEquals(A.faces(d), { 'hit', 'hit', 'focus' })
    -- a focus token first, and then no calculate is needed
    d = dice('focus', 'blank')
    spent = A.modifyAttack(d, { focus = 1, calculate = 1 }, rolls())
    lu.assertEquals(spent, { lock = false, focus = 1, calculate = 0 })
    -- nothing to change: nothing spent
    d = dice('hit', 'blank')
    lu.assertEquals(A.modifyAttack(d, { focus = 1, calculate = 1 }, rolls()), { lock = false, focus = 0, calculate = 0 })
end

function T:test_after_the_dice_are_modified()
    local d = dice('hit', 'hit', 'crit')
    lu.assertEquals(A.afterModify(card('Proton Torpedoes'), d, false), { 'Proton Torpedoes changes a hit to a crit' })
    lu.assertEquals(A.faces(d), { 'crit', 'hit', 'crit' })
    d = dice('crit', 'hit', 'crit')
    A.afterModify(card('Heavy Laser Cannon'), d, false)
    lu.assertEquals(A.faces(d), { 'hit', 'hit', 'hit' })
    d = dice('focus', 'hit')
    lu.assertEquals(A.afterModify(primary(), d, true), { 'Advanced Targeting Computer changes a hit to a crit' })
    lu.assertEquals(A.faces(d), { 'focus', 'crit' })
end

function T:test_defense_dice()
    local p, torps = primary(), card('Proton Torpedoes')
    lu.assertEquals({ A.defenseDiceCount(2, p, 2, false) }, { 2, 0, { 'agility 2' } })
    lu.assertEquals({ A.defenseDiceCount(2, p, 3, true) }, { 4, 2, { 'agility 2', '+1 at range 3', '+1 obstructed' } })
    -- ordnance: no range 3 die
    lu.assertEquals(A.defenseDiceCount(2, torps, 3, false), 2)
    -- an unknown ship: just the extra dice
    lu.assertEquals({ A.defenseDiceCount(nil, p, 3, false) }, { nil, 1, { '+1 at range 3' } })
end

function T:test_results_and_damage()
    lu.assertEquals({ A.neutralize(2, 1, 1) }, { 1, 1 })
    lu.assertEquals({ A.neutralize(2, 1, 3) }, { 0, 0 })
    lu.assertEquals({ A.neutralize(1, 2, 2) }, { 0, 1 })
    -- Plasma Torpedoes: crits first
    lu.assertEquals({ A.neutralize(1, 2, 2, true) }, { 1, 0 })
    lu.assertEquals(A.damage(card('Ion Cannon'), 1, 2), { hits = 1, crits = 0, ions = 2, shieldLoss = 0 })
    lu.assertEquals(A.damage(card('Plasma Torpedoes'), 1, 0), { hits = 1, crits = 0, ions = 0, shieldLoss = 1 })
    lu.assertEquals(A.damage(primary(), 0, 0), { hits = 0, crits = 0, ions = 0, shieldLoss = 0 })
    lu.assertEquals(A.describeDamage(A.damage(card('Ion Cannon'), 1, 2)), '1 hit, and 2 ion tokens')
    lu.assertEquals(A.describeDamage({ hits = 2, crits = 1, ions = 0, shieldLoss = 0 }), '2 hits and 1 crit')
end

----------------------------------------------------------------------------
-- The whole attack, through a fake world

local function fakeWorld(opts)
    local w = {}
    local ships = opts.ships
    w.info = function(s)
        return { id = s.id, name = s.name, shipId = s.shipId, config = s.config or {}, strikeTargets = s.strikeTargets }
    end
    w.attackTokens = function(s) return s.tokens or {} end
    w.attackTargets = function(s, weapon)
        local out = {}
        for _, t in ipairs(ships) do
            if t.side ~= s.side and (t.arcs or { front = true })[weapon.arc] then
                table.insert(out, { ship = t, id = t.id, name = t.name, shipId = t.shipId, range = t.range,
                    obstructed = t.obstructed, bullseye = t.bullseye, distance = t.range * 100 - 50, angle = 0 })
            end
        end
        return out
    end
    w.hasLock = function(s, t) return (s.locks or {})[t.id] == true end
    w.onAsteroid = function(s) return s.onAsteroid == true end
    w.random = opts.random
    return w
end

function T:test_a_tie_spends_its_lock_and_focus_on_the_nearest_rebel()
    local tie = { id = 'tie', name = 'Alpha 1', side = 'imp', shipId = 'tielnfighter',
        tokens = { focus = 1 }, locks = { xw = true } }
    local xw = { id = 'xw', name = 'Wedge', side = 'reb', shipId = 't65xwing', range = 3, obstructed = true }
    local yw = { id = 'yw', name = 'Dutch', side = 'reb', shipId = 'btla4ywing', range = 1 }
    local world = fakeWorld({ ships = { tie, xw, yw }, random = rolls('blank', 'focus', 'hit') })
    local plan = A.plan(world, tie)
    -- the TIE/ln's statcard: the nearest enemy, Dutch at range 1 (3 dice); it has no lock on him
    lu.assertEquals(plan.targetName, 'Dutch')
    lu.assertEquals(plan.count, 3)
    lu.assertEquals(plan.rolled, { 'blank', 'focus', 'hit' })
    lu.assertEquals(plan.dice, { 'blank', 'hit', 'hit' })
    lu.assertEquals(plan.spend, { lock = false, focus = 1, calculate = 0, deplete = false, charge = false })
    lu.assertEquals({ plan.hits, plan.crits }, { 2, 0 })
    -- a Y-Wing's agility 1, no range 3 die
    lu.assertEquals(plan.defense.dice, 1)
end

function T:test_a_tie_advanced_attacks_the_ship_it_has_locked_with_its_targeting_computer()
    local adv = { id = 'adv', name = 'Beta 1', side = 'imp', shipId = 'tieadvancedx1', locks = { xw = true } }
    local xw = { id = 'xw', name = 'Wedge', side = 'reb', shipId = 't65xwing', range = 3, obstructed = true }
    local yw = { id = 'yw', name = 'Dutch', side = 'reb', shipId = 'btla4ywing', range = 1 }
    -- 3 dice (2, +1 ATC); the lock rerolls the blank and the focus (no focus token)
    local world = fakeWorld({ ships = { adv, xw, yw }, random = rolls('hit', 'focus', 'blank', 'hit', 'hit') })
    local plan = A.plan(world, adv)
    lu.assertEquals(plan.targetName, 'Wedge')
    lu.assertEquals(plan.why, 'the ship it has locked')
    lu.assertEquals(plan.countNotes, { '+1 Advanced Targeting Computer' })
    lu.assertEquals(plan.dice, { 'crit', 'hit', 'hit' })
    lu.assertTrue(plan.spend.lock)
    lu.assertEquals(plan.defense.dice, 4)
    lu.assertEquals(plan.defense.parts, { 'agility 2', '+1 at range 3', '+1 obstructed' })
end

function T:test_a_bomber_fires_its_torpedoes_at_a_locked_ship_and_spends_a_charge()
    local bomber = { id = 'b', name = 'Gamma 1', side = 'imp', shipId = 'tiesabomber', locks = { xw = true },
        config = { weapons = { { name = 'Proton Torpedoes', charges = 1, max = 1 } } } }
    local xw = { id = 'xw', name = 'Wedge', side = 'reb', shipId = 't65xwing', range = 2 }
    local world = fakeWorld({ ships = { bomber, xw }, random = rolls('hit', 'hit', 'blank', 'focus', 'hit', 'crit') })
    local plan = A.plan(world, bomber)
    lu.assertEquals(plan.weapon.name, 'Proton Torpedoes')
    lu.assertEquals(plan.count, 4)
    lu.assertEquals(plan.dice, { 'crit', 'hit', 'hit', 'crit' })
    lu.assertTrue(plan.spend.charge)
    lu.assertEquals(plan.notes, { 'spends its lock to reroll 2: hit hit hit crit', 'Proton Torpedoes changes a hit to a crit' })
    -- with no charge left, its primary weapon
    bomber.config.weapons[1].charges = 0
    world.random = rolls('hit', 'hit')
    lu.assertEquals(A.plan(world, bomber).weapon.name, 'primary weapon')
    -- without the lock it can't fire them either
    bomber.config.weapons[1].charges = 1
    bomber.locks = {}
    world.random = rolls('hit', 'hit')
    lu.assertEquals(A.plan(world, bomber).weapon.name, 'primary weapon')
end

function T:test_a_revenge_ace_attacks_the_rebel_it_hunts_when_it_can()
    local ace = { id = 'ace', name = 'Ace', side = 'imp', shipId = 'tieininterceptor', config = { hunting = 'Wedge' } }
    local xw = { id = 'xw', name = 'Wedge', side = 'reb', shipId = 't65xwing', range = 3 }
    local yw = { id = 'yw', name = 'Dutch', side = 'reb', shipId = 'btla4ywing', range = 1 }
    local world = fakeWorld({ ships = { ace, xw, yw }, random = rolls('hit', 'hit', 'hit') })
    local plan = A.plan(world, ace)
    lu.assertEquals(plan.targetName, 'Wedge')
    lu.assertEquals(plan.why, 'the Rebel it hunts')
    -- out of its arc: the nearest
    xw.range = 4
    world.random = rolls('hit', 'hit', 'hit', 'hit')
    lu.assertEquals(A.plan(world, ace).targetName, 'Dutch')
end

function T:test_when_it_doesnt_attack()
    local tie = { id = 'tie', name = 'Alpha 1', side = 'imp', shipId = 'tielnfighter' }
    local xw = { id = 'xw', name = 'Wedge', side = 'reb', shipId = 't65xwing', range = 4 }
    local world = fakeWorld({ ships = { tie, xw }, random = rolls() })
    local plan, why = A.plan(world, tie)
    lu.assertNil(plan)
    lu.assertEquals(why, "Alpha 1 has no enemy in arc and range, so it doesn't attack.")
    -- touching: range 0
    xw.range = 0
    lu.assertNil(A.plan(world, tie))
    xw.range = 2
    tie.onAsteroid = true
    plan, why = A.plan(world, tie)
    lu.assertEquals(why, "Alpha 1 doesn't attack: it's on an asteroid.")
    tie.onAsteroid = false
    tie.tokens = { cloak = 1 }
    lu.assertStrContains(select(2, A.plan(world, tie)), "cloaked")
    tie.tokens = {}
    tie.shipId = 'mysteryship'
    lu.assertStrContains(select(2, A.plan(world, tie)), 'no primary weapon the AI knows')
end

function T:test_a_bullseye_weapon_needs_the_bullseye()
    local def = { id = 'd', name = 'Delta 1', side = 'imp', shipId = 'tiededefender',
        config = { weapons = { { name = 'Heavy Laser Cannon' } } } }
    local xw = { id = 'xw', name = 'Wedge', side = 'reb', shipId = 't65xwing', range = 2,
        arcs = { front = true, bullseye = true } }
    local world = fakeWorld({ ships = { def, xw }, random = rolls('hit', 'hit', 'hit') })
    lu.assertEquals(A.plan(world, def).weapon.name, 'primary weapon')
    xw.bullseye = true
    world.random = rolls('crit', 'hit', 'hit', 'focus')
    local plan = A.plan(world, def)
    lu.assertEquals(plan.weapon.name, 'Heavy Laser Cannon')
    -- its crits become hits once the dice are modified
    lu.assertEquals(plan.dice, { 'hit', 'hit', 'hit', 'focus' })
    lu.assertEquals({ plan.hits, plan.crits }, { 3, 0 })
end

return { TestAiAttack = T }

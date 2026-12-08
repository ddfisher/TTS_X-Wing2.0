-- Tests for Game/HotAC/AI/AiFormation.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local F = require("Game.HotAC.AI.AiFormation")

local T = {}

-- ships on a line, `x` apart in range bands
local function ship(id, number, x, rot, deviated)
    return { id = id, number = number, x = x, rot = rot or 0, activated = true, deviated = deviated or false }
end
local function rangeBetween(a, b) return math.abs(a.x - b.x) end

local function reasons(breaks)
    local out = {}
    for _, b in ipairs(breaks) do out[b.id] = b.reason end
    return out
end

function T:test_waits_until_every_ship_has_activated()
    local a, b = ship('a', 1, 0), ship('b', 2, 1)
    b.activated = false
    lu.assertNil(F.checkBreak({ a, b }, rangeBetween))
end

function T:test_a_tight_formation_facing_the_same_way_holds()
    lu.assertEquals(F.checkBreak({ ship('a', 1, 0), ship('b', 2, 1), ship('c', 3, 1, 1.5), ship('d', 4, 0) }, rangeBetween), {})
end

function T:test_condition_1_out_of_range_1_of_the_formation()
    local r = reasons(F.checkBreak({ ship('a', 1, 0), ship('b', 2, 1), ship('c', 3, 3) }, rangeBetween))
    lu.assertEquals(r, { c = 'out of range 1 of its formation' })
end

function T:test_condition_1_is_checked_again_among_the_ships_left()
    -- d is near only c, and c swerved away from the others' heading: once c goes, d is alone
    local r = reasons(F.checkBreak({ ship('a', 1, 0), ship('b', 2, 1), ship('c', 3, 2, 45, true), ship('d', 4, 3) }, rangeBetween))
    lu.assertEquals(r.c, 'facing a different way from most of its formation')
    lu.assertEquals(r.d, 'out of range 1 of its formation')
    lu.assertNil(r.a)
end

function T:test_condition_2_facing_a_different_way_from_the_majority()
    local r = reasons(F.checkBreak({ ship('a', 1, 0), ship('b', 2, 1, 45, true), ship('c', 3, 1) }, rangeBetween))
    lu.assertEquals(r, { b = 'facing a different way from most of its formation' })
end

function T:test_no_majority_the_ships_that_flew_the_choice_keep_it()
    -- a pair that disagrees: the one that swerved leaves, and the other, alone, is no longer a formation
    local r = reasons(F.checkBreak({ ship('a', 1, 0, 45, true), ship('b', 2, 1, 0) }, rangeBetween))
    lu.assertEquals(r.a, 'facing a different way from its formation, off the maneuver it chose')
    lu.assertEquals(r.b, 'no other ship left in its formation')
    -- an even split where both flew as chosen: the larger group, then the lowest-numbered ship's
    r = reasons(F.checkBreak({ ship('a', 1, 0, 90), ship('b', 2, 1, 90), ship('c', 3, 1, 0), ship('d', 4, 0, 0) }, rangeBetween))
    lu.assertNil(r.a)
    lu.assertNil(r.b)
    lu.assertNotNil(r.c)
    lu.assertNotNil(r.d)
end

function T:test_a_lone_ship_is_not_a_formation()
    lu.assertEquals(F.checkBreak({ ship('a', 1, 0) }, rangeBetween), { { id = 'a', reason = 'no other ship left in its formation' } })
end

function T:test_shared_choice_lasts_one_round()
    local state = {}
    F.recordChoice(state, 'Alpha', 3, { move = 'br2', target = 'x' })
    lu.assertEquals(F.sharedChoice(state, 'Alpha', 3).move, 'br2')
    lu.assertNil(F.sharedChoice(state, 'Alpha', 4))
    lu.assertNil(F.sharedChoice(state, 'Beta', 3))
end

function T:test_follower_moves()
    lu.assertEquals(F.followerMove(true, true, 'r'), 'ion')
    lu.assertEquals(F.followerMove(false, true, 'r'), 'own')
    lu.assertEquals(F.followerMove(false, true, 'w'), 'shared')
    lu.assertEquals(F.followerMove(false, false, 'r'), 'shared')
end

function T:test_deviated()
    lu.assertFalse(F.deviated('br2', 'br2', true))
    lu.assertTrue(F.deviated('br2', 's2', true))
    lu.assertTrue(F.deviated('br2', 'br2', false))
    lu.assertTrue(F.deviated(nil, 'br2', true))
end

return { TestAiFormation = T }

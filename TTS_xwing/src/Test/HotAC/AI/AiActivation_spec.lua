-- Tests for Game/HotAC/AI/AiActivation.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local A = require("Game.HotAC.AI.AiActivation")

local T = {}

local SHIPS = {
    { id = 'e', init = 3, number = 5, name = 'Alpha 5' },
    { id = 'a', init = 1, number = 2, name = 'Alpha 2' },
    { id = 'b', init = 1, number = 1, name = 'Alpha 1' },
    { id = 'c', init = 4, name = 'Beta' },
    { id = 'd', init = 1, number = 3, name = 'Alpha 3' },
}

local function ids(list)
    local out = {}
    for _, s in ipairs(list) do table.insert(out, s.id) end
    return out
end

function T:test_order_is_initiative_then_number()
    lu.assertEquals(ids(A.order(SHIPS)), { 'b', 'a', 'd', 'e', 'c' })
end

function T:test_next_step_is_the_lowest_initiative_still_to_go()
    local init, step = A.nextStep(SHIPS, {})
    lu.assertEquals(init, 1)
    lu.assertEquals(ids(step), { 'b', 'a', 'd' })
    init, step = A.nextStep(SHIPS, { a = true, b = true, d = true })
    lu.assertEquals(init, 3)
    lu.assertEquals(ids(step), { 'e' })
    init, step = A.nextStep(SHIPS, { a = true, b = true, c = true, d = true, e = true })
    lu.assertNil(init)
    lu.assertEquals(step, {})
end

function T:test_remaining_skips_activated_ships()
    lu.assertEquals(ids(A.remaining(SHIPS, { b = true, e = true })), { 'a', 'd', 'c' })
end

function T:test_engagement_is_highest_initiative_first_then_number()
    lu.assertEquals(ids(A.engageOrder(SHIPS)), { 'c', 'e', 'b', 'a', 'd' })
    local init, step = A.nextEngageStep(SHIPS, {})
    lu.assertEquals(init, 4)
    lu.assertEquals(ids(step), { 'c' })
    init, step = A.nextEngageStep(SHIPS, { c = true, e = true })
    lu.assertEquals(init, 1)
    lu.assertEquals(ids(step), { 'b', 'a', 'd' })
    lu.assertEquals(ids(A.engageRemaining(SHIPS, { c = true, a = true })), { 'e', 'b', 'd' })
    init, step = A.nextEngageStep(SHIPS, { a = true, b = true, c = true, d = true, e = true })
    lu.assertNil(init)
    lu.assertEquals(step, {})
end

function T:test_number_from_name()
    lu.assertEquals(A.numberFromName('Alpha 3'), 3)
    lu.assertEquals(A.numberFromName('TIE Fighter #12'), 12)
    lu.assertEquals(A.numberFromName('Gamma 2 (Elite)'), 2)
    lu.assertNil(A.numberFromName('TIE/ln Fighter'))
    lu.assertNil(A.numberFromName(nil))
end

return { TestAiActivation = T }

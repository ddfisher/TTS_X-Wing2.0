-- Tests for Game/HotAC/AI/AiTargeting.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local T0 = require("Game.HotAC.AI.AiTargeting")

local T = {}

function T:test_nearest_is_by_range_band_then_distance_then_dead_ahead()
    local a = { id = 'a', range = 2, distance = 150, angle = 0 }
    local b = { id = 'b', range = 1, distance = 99, angle = 170 }
    lu.assertEquals(T0.nearest({ a, b }).id, 'b')
    local c = { id = 'c', range = 2, distance = 120, angle = 90 }
    lu.assertEquals(T0.nearest({ a, c }).id, 'c')
    -- similar distances (within 5mm): the one more nearly ahead
    local d = { id = 'd', range = 2, distance = 153, angle = -10 }
    lu.assertEquals(T0.nearest({ d, { id = 'e', range = 2, distance = 150, angle = 40 } }).id, 'd')
end

function T:test_touching_targets_are_ignored_unless_nothing_else_is_in_range()
    local touching = { id = 't', range = 0, distance = 0, angle = 0 }
    local r2 = { id = 'r2', range = 2, distance = 150, angle = 0 }
    local r4 = { id = 'r4', range = 4, distance = 350, angle = 0 }
    lu.assertEquals(T0.nearest({ touching, r2 }).id, 'r2')
    lu.assertEquals(T0.nearest({ touching, r4 }).id, 't')
    lu.assertNil(T0.nearest({}))
end

function T:test_many_targets_at_chained_similar_distances_sort_without_error()
    -- 4mm apart each: neighbours are "similar", the ends aren't, so this isn't a strict order
    local cands = {}
    for i = 1, 12 do
        table.insert(cands, { id = 'c' .. i, range = 2, distance = 100 + 4 * i, angle = (i * 37) % 90 })
    end
    local sorted = T0.sortNearest(cands)
    lu.assertEquals(#sorted, 12)
    lu.assertNotNil(T0.nearest(cands))
end

return { TestAiTargeting = T }

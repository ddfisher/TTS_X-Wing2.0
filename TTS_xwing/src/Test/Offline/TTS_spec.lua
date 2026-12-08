-- Checks the offline TTS stand-in itself, so other tests can rely on it.
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")

local TestOfflineTTS = {}

function TestOfflineTTS:test_json_round_trip()
    local value = { name = "Bag", list = { 1, 2.5, "x" }, nested = { ok = true }, empty = {} }
    local decoded = JSON.decode(JSON.encode(value))
    lu.assertEquals(decoded, value)
end

function TestOfflineTTS:test_json_decode_of_empty_string_is_nil()
    lu.assertNil(JSON.decode(""))
end

function TestOfflineTTS:test_json_decodes_unicode_escapes()
    lu.assertEquals(JSON.decode('"\\u201cHi\\u201d"'), "“Hi”")
end

function TestOfflineTTS:test_vector_indexes_by_axis_and_number()
    local v = Vector(1, 2, 3)
    lu.assertEquals(v.x, 1)
    lu.assertEquals(v[3], 3)
    local sum = v + Vector(1, 1, 1)
    lu.assertEquals({ sum.x, sum.y, sum.z }, { 2, 3, 4 })
end

function TestOfflineTTS:test_wait_frames_and_condition()
    local log = {}
    Wait.frames(function() table.insert(log, "frames") end, 3)
    local ready = false
    Wait.condition(function() table.insert(log, "condition") end, function() return ready end)
    TTS.step(2)
    lu.assertEquals(log, {})
    TTS.step(1)
    lu.assertEquals(log, { "frames" })
    ready = true
    TTS.step(1)
    lu.assertEquals(log, { "frames", "condition" })
end

function TestOfflineTTS:test_wait_time_uses_the_frame_clock()
    local fired = false
    Wait.time(function() fired = true end, 1)
    TTS.step(TTS.FPS - 1)
    lu.assertFalse(fired)
    TTS.step(1)
    lu.assertTrue(fired)
end

function TestOfflineTTS:test_spawn_object_json_with_contents()
    local bag = spawnObjectJSON({
        json = JSON.encode({
            Name = "Bag", Nickname = "Things", Tags = { "Stuff" },
            ContainedObjects = { { Name = "Custom_Model", Nickname = "Rock", GUID = "aaaaaa" } },
        }),
        position = { 1, 2, 3 },
    })
    lu.assertTrue(bag.spawning)
    TTS.settle()
    lu.assertFalse(bag.spawning)
    lu.assertEquals(bag.getName(), "Things")
    lu.assertEquals(getObjectsWithTag("Stuff"), { bag })
    lu.assertEquals(bag.getObjects()[1].name, "Rock")
    local rock = bag.takeObject({ guid = "aaaaaa", position = { 0, 5, 0 } })
    lu.assertEquals(rock.getName(), "Rock")
    lu.assertEquals(#bag.getObjects(), 0)
end

function TestOfflineTTS:test_object_scripts_have_their_own_globals()
    local a = TTS.newObject({ name = "A" })
    local b = TTS.newObject({ name = "B" })
    local envA = TTS.newEnv(a)
    local envB = TTS.newEnv(b)
    load("counter = 1", "a", "t", envA)()
    load("counter = 2", "b", "t", envB)()
    lu.assertEquals(envA.counter, 1)
    lu.assertEquals(envB.counter, 2)
    lu.assertNil(rawget(_G, "counter"))
    lu.assertEquals(envA.self, a)
end

function TestOfflineTTS:test_case_insensitive_require()
    local a = require("TTS_Lib.Vector.Vector")
    local b = require("TTS_lib.Vector.Vector")
    lu.assertIs(a, b)
end

return { TestOfflineTTS = TestOfflineTTS }

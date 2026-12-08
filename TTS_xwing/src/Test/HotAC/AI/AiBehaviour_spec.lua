-- Tests for Game/HotAC/AI/AiBehaviour.lua (run outside TTS: see RunAiTests.lua)
local lu = require("Test.luaunit")
local B = require("Game.HotAC.AI.AiBehaviour")

local T = {}

function T:test_behaviour_defaults_to_attack_and_keeps_old_strike_lists()
    lu.assertEquals(B.behaviourOf(nil, nil), 'attack')
    lu.assertEquals(B.behaviourOf({ behaviour = 'Escort' }, nil), 'escort')
    lu.assertEquals(B.behaviourOf({}, { 'Shuttle' }), 'strike')
    lu.assertEquals(B.behaviourOf({ behaviour = 'flee' }, { 'Shuttle' }), 'flee')
    lu.assertEquals(B.behaviourOf({ behaviour = 'nonsense' }, nil), 'attack')
end

function T:test_objectives_from_the_setup_table_and_old_strike_lists()
    lu.assertEquals(B.objectives({ objective = 'Relay 1, Relay 2', objectiveGUID = 'abc123' }, { 'Relay 2', 'X' }),
        { 'abc123', 'Relay 1', 'Relay 2', 'X' })
    lu.assertTrue(B.isObjective({ 'Relay 1' }, ' Relay 1 ', 'zzz'))
    lu.assertTrue(B.isObjective({ 'abc123' }, 'Anything', 'abc123'))
    lu.assertFalse(B.isObjective({ 'Relay 1' }, 'Relay 2', 'zzz'))
end

function T:test_flee_edge_accepts_the_engines_and_the_mods_names()
    lu.assertEquals(B.fleeEdge({ fleeEdge = 'north' }), 'T')
    lu.assertEquals(B.fleeEdge({ fleeEdge = 'R' }), 'R')
    lu.assertNil(B.fleeEdge({}))
end

function T:test_commands()
    local cfg = B.applyCommand({ number = 2 }, 'ai flee north')
    lu.assertEquals(cfg, { number = 2, behaviour = 'flee', fleeEdge = 'T' })
    cfg = B.applyCommand(cfg, 'AI flee Escape Marker')
    lu.assertEquals(cfg.fleeTo, 'Escape Marker')
    lu.assertNil(cfg.fleeEdge)
    cfg = B.applyCommand(cfg, 'ai escort Imperial Shuttle')
    lu.assertEquals(cfg.behaviour, 'escort')
    lu.assertEquals(cfg.objective, 'Imperial Shuttle')
    cfg = B.applyCommand(cfg, 'ai formation Alpha')
    lu.assertEquals(cfg.formation, 'Alpha')
    cfg = B.applyCommand(cfg, 'ai formation none')
    lu.assertNil(cfg.formation)
    cfg = B.applyCommand(cfg, 'ai number 7')
    lu.assertEquals(cfg.number, 7)
    cfg = B.applyCommand(cfg, 'ai strike Relay 1,Relay 2')
    lu.assertEquals(cfg.behaviour, 'strike')
    lu.assertEquals(B.objectives(cfg), { 'Relay 1', 'Relay 2' })
    cfg = B.applyCommand(cfg, 'ai attack')
    lu.assertEquals(cfg.behaviour, 'attack')
    local bad, err = B.applyCommand(cfg, 'ai escort')
    lu.assertNil(bad)
    lu.assertStrContains(err, 'needs a target')
    bad, err = B.applyCommand(cfg, 'ai dance')
    lu.assertNil(bad)
    lu.assertStrContains(err, 'unknown')
end

function T:test_describe()
    lu.assertEquals(B.describe({ behaviour = 'flee', fleeEdge = 'south', formation = 'A', number = 3 }),
        'Flee AI, to the bottom edge, formation A, number 3')
    lu.assertEquals(B.describe({ behaviour = 'escort', objective = 'Shuttle' }), 'Escort AI, target: Shuttle')
    lu.assertEquals(B.describe({}), 'Attack AI')
end

return { TestAiBehaviour = T }

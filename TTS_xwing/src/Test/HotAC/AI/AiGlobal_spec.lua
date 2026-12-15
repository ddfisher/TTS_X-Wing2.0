-- The AI as Global.lua runs it, on the offline TTS stand-in (Test/Offline/TTS.lua):
-- activation by Initiative, formations, Escort AI's Protect, Flee AI leaving
-- the board, description commands and saving. Movement uses the mod's real
-- move tables; what needs the physics engine (arcs, obstacles, tokens) is
-- stubbed. Skips itself where the offline harness or Global can't load.
local lu = require("Test.luaunit")

local okTTS, TTS = pcall(require, "Test.Offline.TTS")
if not okTTS or type(TTS) ~= 'table' or not TTS.loadGlobal then
    return {}
end
local Dim = require("Dim")

local T = {}

local TIE_DIAL = { 'wtl1', 'wtr1', 'wbl2', 'bs2', 'wbr2', 'wtl2', 'wtr2', 'wtl3', 'wbl3', 'bs3', 'wbr3', 'wtr3',
    'ws4', 'rk4', 'ws5', 'rk3' }
local mm = Dim.Convert_mm_igu
-- a ship's rotation for facing -z (toward the bottom edge) and +z (the top edge)
local FACE_B, FACE_T = 0, 180

function T:setUp()
    TTS.reset()
    TTS.echo = os.getenv("AI_ECHO") ~= nil -- AI_ECHO=1 prints the chat log
    local ok, G = pcall(TTS.loadGlobal, "Global")
    if not ok then
        lu.skip("Global.lua doesn't load offline yet: " .. tostring(G))
    end
    self.G = G
    local lut = TTS.newObject({ name = 'MoveLUT' })
    TTS.loadScript("Game.Mechanic.Movement.MoveLUT", lut)
    G.MoveData.LUT.Parse(lut)
    -- the HotAC mat: 914mm square, centred at x = -3
    TTS.newObject({ guid = '79e109', name = 'HotAC mat', position = { -3, 1, 0 }, scale = { mm(914), 1, mm(914) } })
    G.IsHotACLayout = function() return true end

    -- TTS objects are userdata, the stand-in's are tables: give the move code a {pos, rot}
    local entryToPos = G.MoveModule.EntryToPos
    G.MoveModule.EntryToPos = function(entry, s)
        if type(s) == 'table' and s.getPosition then
            local p, r = s.getPosition(), s.getRotation()
            s = { pos = { p.x, p.y, p.z }, rot = { r.x, r.y, r.z } }
        end
        return entryToPos(entry, s)
    end

    -- what needs the physics engine
    self.tokens, self.actions, self.moves = {}, {}, {}
    G.TokenModule.GetShipTokenCount = function(s, t) return (self.tokens[s.getName()] or {})[t] or 0 end
    G.DialModule.PerformAction = function(s, a) table.insert(self.actions, s.getName() .. ':' .. a) end
    G.ArcCheck.GetBullseyeTargets = function() return {} end
    G.ArcCheck.GetOwnArcLineSegments = function() return {} end
    G.ArcCheck.GetTargetLineSegmentsInArc = function() return {} end
    local function dist(a, b)
        local p, q = a.getPosition(), b.getPosition()
        return math.sqrt((p.x - q.x) ^ 2 + (p.z - q.z) ^ 2)
    end
    G.ArcCheck.GetDistanceBetweenShips = function(a, b)
        local len = math.max(0, dist(a, b) - mm(40))
        return { length = len, range = math.floor(Dim.Convert_igu_mm(len) / 100) + 1 }
    end
    G.ArcCheck.GetPotentialTargets = function(s)
        local out = {}
        for _, o in ipairs(G.getAllObjects()) do
            if o ~= s and o.hasTag('Ship') and o.getVar('owningPlayer') ~= s.getVar('owningPlayer') then
                table.insert(out, o)
            end
        end
        return out
    end
    G.ArcCheck.GetTargetsInRelationToArc = function() return {} end
    G.MoveModule.MoveProbe.TryFullMove = function() return {} end
    G.MoveModule.CheckMineAndObstacleCollisions = function() return {} end
    G.MoveModule.PerformMove = function(code, s, _, finish)
        table.insert(self.moves, s.getName() .. ':' .. code)
        local fin = G.MoveModule.GetFinalPosData(code, s, true)
        s.setPosition(fin.finPos.pos)
        s.setRotation(fin.finPos.rot)
        G.Wait.frames(function() finish(s) end, 5)
        return true
    end
    G.AIModule.SelectAction = function(s)
        table.insert(self.actions, s.getName() .. ':actions')
        return false
    end
    G.AIModule.HasTargetLockOnShip = function() return false end
    -- every die rolls a 6
    G.math.random = function() return 6 end
end

-- A ship at (x, z) mm from the board's centre
function T:ship(name, owner, x, z, rot, init)
    local o = TTS.newObject({ name = name, type = 'Figurine', tags = { 'Ship' },
        position = { -3 + mm(x), 1, mm(z) }, rotation = { 0, rot, 0 } })
    o.setTable('Data', { shipId = 'tielnfighter', Size = 'small', moveSet = TIE_DIAL, initiative = init or 1,
        actSet = { 'F', 'BR', 'E' } })
    o.setVar('owningPlayer', owner)
    return o
end

function T:activate()
    self.G.AIActivateNextInitiative()
    TTS.settle()
end

function T:test_activates_by_initiative_with_formations_escorts_and_fleeing()
    local G = self.G
    local a1 = self:ship('Alpha 1', 'Blue', 0, 200, FACE_B, 1)
    local a2 = self:ship('Alpha 2', 'Blue', 50, 200, FACE_B, 1)
    local escort = self:ship('Escort 3', 'Blue', 250, 0, FACE_B, 2)
    self:ship('Shuttle', 'Blue', 300, -150, FACE_B, 2)
    local runner = self:ship('Runner 4', 'Blue', -200, 380, FACE_T, 3)
    self:ship('X-Wing', 'Red', 20, -250, FACE_T, 3)
    G.SetHotacAI({ ship = a2, config = { formation = 'Alpha', number = 2 } })
    G.SetHotacAI({ ship = a1, config = { formation = 'Alpha', number = 1 } })
    G.SetHotacAI({ ship = escort, config = { behaviour = 'escort', objective = 'Shuttle', number = 3 } })
    G.SetHotacAI({ ship = runner, config = { number = 4 } })
    G.XW_cmd.Process(runner, 'ai flee North')
    lu.assertEquals(runner.getTable('HotacAI').fleeEdge, 'T')

    self:activate()
    -- Initiative 1: the formation, lowest number first, both flying the leader's maneuver
    lu.assertEquals(self.moves, { 'Alpha 1:s4', 'Alpha 2:s4' })
    lu.assertEquals(self.actions, { 'Alpha 1:actions', 'Alpha 2:actions' })
    local hl = '[' .. G.AIModule.TARGET_HEX .. ']'
    lu.assertEquals(TTS.messagesMatching('^Alpha 1 %(')[1].text, 'Alpha 1 (Attack AI, formation Alpha) targets ' .. hl .. 'X-Wing[-]')
    lu.assertEquals(TTS.messagesMatching('^Alpha 2 %(')[1].text, 'Alpha 2 (Attack AI, formation Alpha) ' .. hl .. 'flies in formation[-]')
    lu.assertEquals(#TTS.messagesMatching('Next: Rebels at Initiative 1 or less, then AI Initiative 2'), 1)

    self:activate()
    -- Initiative 2: the escort, at range 1 of its shuttle after moving, protects it instead of its own actions
    lu.assertEquals(self.moves[3], 'Escort 3:s4')
    lu.assertEquals(self.actions[3], 'Shuttle:Evade')

    self:activate()
    -- Initiative 3: facing its edge at range 1, it flies straight off at its fastest speed
    lu.assertEquals(self.moves[4], 'Runner 4:s5')
    lu.assertEquals(#TTS.messagesMatching('Runner 4 flees off the top edge'), 1)

    -- the next press starts a new round; the ship that fled is out of it
    self:activate()
    lu.assertEquals(#TTS.messagesMatching('round 2 begins'), 1)
    lu.assertEquals(self.moves[5], 'Alpha 1:s4')
    lu.assertEquals(self.moves[6], 'Alpha 2:s4')

    -- the AI's round survives a save and load
    local saved = G.JSON.decode(G.JSON.encode(G.AIModule.GetSaveData()))
    G.AIModule.state = nil
    G.AIModule.RestoreSaveData(saved)
    lu.assertEquals(G.AIModule.state.round, 2)
    lu.assertTrue(G.AIModule.state.escaped[runner.getGUID()])
end

function T:test_a_stressed_ship_flies_its_stressed_table()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    self:ship('X-Wing', 'Red', 0, -300, FACE_T, 3)
    G.SetHotacAI({ ship = tie, config = {} })
    self.tokens['Alpha 1'] = { Stress = 1 }
    self:activate()
    -- dead ahead (the bullseye check is stubbed out, so its front arc), stressed:
    -- { [1] = 'br2', [4] = 's2', [6] = 's3' }: a 3 straight, blue, which clears its stress, so it then acts
    lu.assertEquals(self.moves, { 'Alpha 1:s3' })
    lu.assertEquals(self.actions, { 'Alpha 1:Stress', 'Alpha 1:actions' })
end

function T:test_a_red_maneuver_gives_no_stress_but_skips_actions()
    local G = self.G
    -- an X-Wing touching its tail: range 1 behind, the back_right near table { [1] = 'k4', ... }
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    self:ship('X-Wing', 'Red', 0, 40, FACE_B, 3)
    G.SetHotacAI({ ship = tie, config = {} })
    G.math.random = function() return 1 end
    self:activate()
    lu.assertEquals(self.moves, { 'Alpha 1:k4' })
    lu.assertEquals(self.actions, {})
    lu.assertEquals(#TTS.messagesMatching('flew a red maneuver: action skipped'), 1)
end

function T:test_the_chat_names_the_target_in_its_own_colour()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    self:ship('X-Wing', 'Red', 0, -250, FACE_T, 3)
    G.SetHotacAI({ ship = tie, config = { formation = 'Alpha', number = 1 } })
    self:activate()
    local lines = TTS.messagesMatching('^Alpha 1 %(')
    lu.assertEquals(#lines, 1)
    lu.assertEquals(lines[1].text, 'Alpha 1 (Attack AI, formation Alpha) targets [' .. G.AIModule.TARGET_HEX .. ']X-Wing[-]')
    -- the table and roll stay out of the chat
    lu.assertEquals(#TTS.messagesMatching('rolled'), 0)
end

function T:test_the_turn_marker_starts_the_ai_round()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    self:ship('X-Wing', 'Red', 0, -250, FACE_T, 3)
    G.SetHotacAI({ ship = tie, config = { formation = 'Alpha' } })
    local marker = TTS.newObject({ name = 'Turn Marker', position = { -41.5, 1, 27 } })
    local env = TTS.loadScript('Game.Mechanic.TurnMarker', marker)
    env.onLoad('')
    local slot = 0
    local function nextTurn()
        slot = slot + 1
        marker.setPosition({ -41.5 + 6 * slot, 1, 27 })
        env.onDrop()
    end
    nextTurn() -- turn 1: the AI is already in round 1
    lu.assertEquals(G.AIModule.state.round, 1)
    self:activate()
    lu.assertTrue(G.AIModule.state.activated[tie.getGUID()])
    nextTurn() -- turn 2
    lu.assertEquals(G.AIModule.state.round, 2)
    lu.assertNil(G.AIModule.state.activated[tie.getGUID()])
    lu.assertEquals(#TTS.messagesMatching('AI round 2 begins'), 1)
    -- picking the marker up and putting it back isn't a new turn
    self:activate()
    env.onDrop()
    lu.assertEquals(G.AIModule.state.round, 2)
    lu.assertTrue(G.AIModule.state.activated[tie.getGUID()])
    -- the AI started round 3 itself: the marker catching up changes nothing
    self:activate()
    lu.assertEquals(G.AIModule.state.round, 3)
    nextTurn()
    lu.assertEquals(G.AIModule.state.round, 3)
    lu.assertTrue(G.AIModule.state.activated[tie.getGUID()])
    -- a reset counter is a new game: the formation's old choices and the ships that fled are forgotten
    G.AIModule.state.escaped['gone'] = true
    lu.assertNotNil(G.AIModule.state.formations['Alpha'])
    env.reset()
    nextTurn()
    lu.assertEquals(G.AIModule.state.round, 1)
    lu.assertNil(G.AIModule.state.escaped['gone'])
    lu.assertNil(G.AIModule.state.formations['Alpha'])
end

function T:test_the_action_stack_waits_for_a_barrel_roll_to_finish()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    local other = self:ship('Alpha 2', 'Blue', 100, 0, FACE_B, 1)
    -- a barrel roll: it comes to rest a few frames later and calls back
    G.MoveModule.PerformMove = function(code, s, _, finish)
        G.Wait.frames(function() finish(s) end, 5)
        return true
    end
    local cm = G.AIModule.current_move
    cm.Reset()
    cm.ship = tie
    cm.in_progress = true
    cm.action_stack = { 'r1' }
    G.AIModule.ProcessActionStack(tie)
    lu.assertTrue(cm.in_progress) -- still rolling
    -- a late callback from another ship's move doesn't touch this activation
    G.AIModule.ProcessActionStack(other)
    lu.assertTrue(cm.in_progress)
    TTS.settle()
    lu.assertFalse(cm.in_progress)
end

function T:test_actions_without_a_target_dont_fail()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    for _, cond in ipairs({ 'inTargetsArc', 'targetMoved', 'targetLocked', 'targetWithinRange' }) do
        lu.assertFalse(G.AIModule.CheckProbeConditions(tie, nil, {}, { [cond] = true }))
        lu.assertTrue(G.AIModule.CheckProbeConditions(tie, nil, {}, { [cond] = false }))
    end
end

function T:test_an_objective_that_isnt_a_ship_must_be_on_the_board()
    local G = self.G
    TTS.newObject({ name = 'Shuttle', type = 'Card', tag = 'Card', position = { -3, 1, 0 } })
    TTS.newObject({ name = 'Shuttle', position = { 40, 1, 0 } }) -- off the mat
    lu.assertNil(G.AIModule.world.findObject({ 'Shuttle' }))
    local relay = TTS.newObject({ name = 'Shuttle', position = { -3, 1, 2 } })
    lu.assertEquals(G.AIModule.world.findObject({ 'Shuttle' }), relay)
end

function T:test_gas_clouds_dont_block_a_move()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    local gas = TTS.newObject({ name = 'Gas Cloud 1' })
    local rock = TTS.newObject({ name = 'Asteroid 3' })
    local hits = {}
    G.AIModule.Probe = function(_, code) return { collObs = hits[code] and hits[code][1], collObsList = hits[code] } end
    hits['s2'] = { gas }
    lu.assertFalse(G.AIModule.world.blocksMove(tie, 's2'))
    hits['s2'] = { gas, rock }
    lu.assertTrue(G.AIModule.world.blocksMove(tie, 's2'))
end

function T:test_description_commands()
    local G = self.G
    local tie = self:ship('Alpha 1', 'Blue', 0, 0, FACE_B, 1)
    G.XW_cmd.Process(tie, 'ai escort Imperial Shuttle')
    lu.assertTrue(tie.getVar('isAi'))
    lu.assertEquals(tie.getTable('HotacAI').objective, 'Imperial Shuttle')
    G.XW_cmd.Process(tie, 'ai formation Alpha')
    G.XW_cmd.Process(tie, 'ai number 3')
    lu.assertEquals(#TTS.messagesMatching('Escort AI, target: Imperial Shuttle, formation Alpha, number 3'), 1)
    G.XW_cmd.Process(tie, 'strike Relay 1, Relay 2')
    lu.assertEquals(tie.getTable('HotacAI').behaviour, 'strike')
    G.XW_cmd.Process(tie, 'ai attack')
    lu.assertNil(tie.getTable('StrikeTargets'))
end

function T:test_status_shows_the_formation_and_a_ship_can_rejoin_it()
    local G = self.G
    local a1 = self:ship('Alpha 1', 'Blue', 0, 200, FACE_B, 1)
    local a2 = self:ship('Alpha 2', 'Blue', 50, 200, FACE_B + 5, 1)
    local a3 = self:ship('Alpha 3', 'Blue', 100, 200, FACE_B, 1)
    G.SetHotacAI({ ship = a1, config = { formation = 'Alpha', number = 1 } })
    G.SetHotacAI({ ship = a2, config = { formation = 'Alpha', number = 2 } })
    G.SetHotacAI({ ship = a3, config = { formation = 'Alpha', number = 3 } })
    G.AIShowStatus({ ship = a2 })
    lu.assertEquals(1, #TTS.messagesMatching('Formation Alpha: 2nd of 3, led by Alpha 1 %(Alpha 1, Alpha 2, Alpha 3%)'))
    lu.assertEquals(1, #TTS.messagesMatching('as it stands it would break formation %(facing a different way'))

    -- "AI hit by Rebel" by mistake breaks the whole formation; rejoining puts it all back
    G.AIBreakFormation({ ship = a3 })
    lu.assertNil(a1.getTable('HotacAI').formation)
    -- what it left survives the ship's own save (its settings go through JSON)
    lu.assertEquals('Alpha', G.JSON.decode(G.JSON.encode(a1.getTable('HotacAI'))).leftFormation.id)
    G.AIShowStatus({ ship = a1 })
    lu.assertEquals(1, #TTS.messagesMatching('Not in a formation: it left formation Alpha in round 1 %(Alpha 3 was damaged by a Rebel%)'))
    G.AIRejoinFormation({ ship = a1 })
    lu.assertEquals(1, #TTS.messagesMatching('Alpha 1, Alpha 2, Alpha 3 rejoin formation Alpha'))
    lu.assertEquals(1, #TTS.messagesMatching('Alpha 2 turned 5 degrees to face the same way as Alpha 1'))
    for _, s in ipairs({ a1, a2, a3 }) do
        lu.assertEquals('Alpha', s.getTable('HotacAI').formation)
    end
    lu.assertEquals(FACE_B, a2.getRotation().y)
    G.AIRejoinFormation({ ship = a1 })
    lu.assertEquals(1, #TTS.messagesMatching('Alpha 1 is already in formation Alpha'))
end

return { TestAiGlobal = T }

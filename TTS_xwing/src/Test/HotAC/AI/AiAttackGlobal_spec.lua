-- AI attacks as Global.lua runs them, on the offline TTS stand-in
-- (Test/Offline/TTS.lua): engagement by Initiative, the tokens and charges an
-- attack spends, and what the chat says. What needs the physics engine
-- (arcs, ranges, obstructions, tokens) is stubbed. Skips itself where the
-- offline harness or Global can't load.
local lu = require("Test.luaunit")

local okTTS, TTS = pcall(require, "Test.Offline.TTS")
if not okTTS or type(TTS) ~= 'table' or not TTS.loadGlobal then
    return {}
end
local Dim = require("Dim")

local T = {}

local FACE = { hit = 1, crit = 4, focus = 5, blank = 7 }

function T:setUp()
    TTS.reset()
    local ok, G = pcall(TTS.loadGlobal, "Global")
    if not ok then
        lu.skip("Global.lua doesn't load offline yet: " .. tostring(G))
    end
    self.G = G
    G.IsHotACLayout = function() return true end

    -- the table, stubbed: targets[attacker name] = { { ship, range, obstructed, bullseye }, ... }
    self.targets, self.tokens, self.locks, self.actions, self.destroyed = {}, {}, {}, {}, {}
    G.TokenModule.GetShipTokenCount = function(s, t) return (self.tokens[s.getName()] or {})[t] or 0 end
    G.DialModule.PerformAction = function(s, a, _, args)
        table.insert(self.actions, s.getName() .. ':' .. a .. ((args and args.remove) and ':remove' or ''))
    end
    G.ArcCheck.GetTargetsInRelationToArc = function(s, arcs, _, range)
        local out = {}
        for _, t in ipairs(self.targets[s.getName()] or {}) do
            local mm = t.range * 100 - 50
            table.insert(out, {
                ship = t.ship,
                in_arc = true,
                bullseye = t.bullseye or false,
                obstructed = t.obstructed and 'obstructed' or 'unobstructed',
                closest = { length = Dim.Convert_mm_igu(mm), range = t.range },
            })
        end
        return out
    end
    G.MoveModule.CheckMineAndObstacleCollisions = function() return {} end
    G.AIModule.HasTargetLockOnShip = function(a, d) return self.locks[a.getName()] == d.getName() end
    G.AIModule.LockToken = function(a, d)
        if self.locks[a.getName()] ~= d.getName() then return nil end
        return { destruct = function() table.insert(self.destroyed, 'lock:' .. a.getName()) end }
    end
    G.TokenModule.UnAssignToken = function() end
    self.dice = {}
    G.math.random = function(n)
        local f = table.remove(self.dice, 1)
        if f == nil then error('rolled more dice than expected') end
        return FACE[f]
    end
end

function T:ship(name, owner, shipId, init)
    local o = TTS.newObject({ name = name, type = 'Figurine', tags = { 'Ship' } })
    o.setTable('Data', { shipId = shipId, Size = 'small', moveSet = {}, initiative = init or 1 })
    o.setVar('owningPlayer', owner)
    return o
end

function T:roll(...)
    for _, f in ipairs({ ... }) do table.insert(self.dice, f) end
end

function T:test_engages_by_initiative_spending_tokens_and_charges()
    local G = self.G
    local a1 = self:ship('Alpha 1', 'Blue', 'tielnfighter', 1)
    local a2 = self:ship('Alpha 2', 'Blue', 'tielnfighter', 1)
    local bomber = self:ship('Gamma 1', 'Blue', 'tiesabomber', 3)
    local wedge = self:ship('Wedge', 'Red', 't65xwing', 2)
    local dutch = self:ship('Dutch', 'Red', 'btla4ywing', 4)
    G.SetHotacAI({ ship = a1, config = { number = 1 } })
    G.SetHotacAI({ ship = a2, config = { number = 2 } })
    G.SetHotacAI({ ship = bomber, config = {} })
    G.XW_cmd.Process(bomber, 'ai weapon Proton Torpedoes')
    lu.assertEquals(bomber.getTable('HotacAI').weapons, { { name = 'Proton Torpedoes', charges = 1, max = 1 } })

    self.targets['Gamma 1'] = { { ship = wedge, range = 2 } }
    self.targets['Alpha 1'] = { { ship = wedge, range = 3, obstructed = true }, { ship = dutch, range = 1 } }
    self.targets['Alpha 2'] = {}
    self.tokens['Alpha 1'] = { Focus = 1, Calculate = 1 }
    self.locks['Gamma 1'] = 'Wedge'

    -- Initiative 3 first: the bomber's torpedoes at the Wedge it has locked
    self:roll('hit', 'blank', 'focus', 'hit', 'crit', 'hit')
    G.AIAttackNextInitiative()
    lu.assertEquals(#TTS.messagesMatching('AI engagement, Initiative 3: Gamma 1'), 1)
    lu.assertEquals(#TTS.messagesMatching('Gamma 1 attacks Wedge %(the ship it has locked%) with its Proton Torpedoes at range 2%.'), 1)
    lu.assertEquals(#TTS.messagesMatching('Rolls 4 attack dice: hit blank focus hit'), 1)
    lu.assertEquals(#TTS.messagesMatching('Spends its lock to reroll 2: hit crit hit hit'), 1)
    lu.assertEquals(#TTS.messagesMatching('Proton Torpedoes changes a hit to a crit'), 1)
    lu.assertEquals(#TTS.messagesMatching('Spends 1 charge of Proton Torpedoes %(0 left%)'), 1)
    lu.assertEquals(#TTS.messagesMatching('Result: 2 hits and 2 crits%. Wedge rolls 2 defense dice %(agility 2%)%.'), 1)
    lu.assertEquals(self.destroyed, { 'lock:Gamma 1' })
    lu.assertEquals(bomber.getTable('HotacAI').weapons[1].charges, 0)
    lu.assertEquals(#TTS.messagesMatching('Rebels at Initiative 3 to 2 attack now'), 1)

    -- Initiative 1: Alpha 1 at Dutch, its nearest, at range 1; Alpha 2 has no shot
    self:roll('focus', 'focus', 'blank')
    G.AIAttackNextInitiative()
    lu.assertEquals(#TTS.messagesMatching('Alpha 1 attacks Dutch %(the nearest enemy%) with its primary weapon at range 1%.'), 1)
    lu.assertEquals(#TTS.messagesMatching('Rolls 3 attack dice %(%+1 at range 1%): focus focus blank'), 1)
    lu.assertEquals(#TTS.messagesMatching('Spends its focus token: hit hit blank'), 1)
    lu.assertEquals(#TTS.messagesMatching("Alpha 2 has no enemy in arc and range, so it doesn't attack"), 1)
    lu.assertEquals(#TTS.messagesMatching('Dutch rolls 1 defense die %(agility 1%)'), 1)
    lu.assertEquals(self.actions, { 'Alpha 1:Focus:remove' })
    lu.assertEquals(#TTS.messagesMatching('Every AI ship has attacked this round. Rebels still to attack go now.'), 1)

    G.AIAttackNextInitiative()
    lu.assertEquals(#TTS.messagesMatching('Every AI ship has attacked this round. "AI: activate next Initiative" starts the next round.'), 1)

    -- the round's attacks survive a save and load, and a new round clears them
    local saved = G.JSON.decode(G.JSON.encode(G.AIModule.GetSaveData()))
    G.AIModule.RestoreSaveData(saved)
    lu.assertTrue(G.AIModule.state.engaged[a2.getGUID()])
    G.AINewRound()
    lu.assertEquals(G.AIModule.state.engaged, {})
    -- with no charge left the bomber fires its primary weapon
    self:roll('hit', 'hit')
    G.AIAttack({ ship = bomber })
    lu.assertEquals(#TTS.messagesMatching('Gamma 1 attacks Wedge %(the ship it has locked%) with its primary weapon at range 2'), 1)
end

function T:test_a_miss_and_an_unknown_ship()
    local G = self.G
    local a1 = self:ship('Alpha 1', 'Blue', 'tielnfighter', 1)
    local odd = self:ship('Odd 1', 'Blue', 'mysteryship', 1)
    local wedge = self:ship('Wedge', 'Red', 't65xwing', 2)
    G.SetHotacAI({ ship = a1, config = {} })
    G.SetHotacAI({ ship = odd, config = {} })
    self.targets['Alpha 1'] = { { ship = wedge, range = 2 } }
    self:roll('blank', 'focus')
    G.AIAttackAll()
    lu.assertEquals(#TTS.messagesMatching('Result: no hits%. The attack misses%.'), 1)
    lu.assertEquals(#TTS.messagesMatching("Odd 1 doesn't attack: its ship %(mysteryship%) has no primary weapon the AI knows"), 1)
    G.AIShowStatus({ ship = a1 })
    lu.assertEquals(#TTS.messagesMatching('has not activated and has attacked this round'), 1)
end

return { TestAiAttackGlobal = T }

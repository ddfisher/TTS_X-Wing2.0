-- ~~~~~~
-- HotAC AI activation: what an AI ship does when it activates (Campaign Book
-- pp. 19-23), ported from xwing-hotac's play engine (src/play/engine/ai.ts
-- aiActivate, chooseManeuver; formation.ts; movement.ts aiAdjust).
--
-- The controller decides; Global.lua's AIModule carries it out on the table.
-- Everything it needs to know about the table comes through a "world" object,
-- so the rules can be tested outside TTS with a fake one:
--
--   world.info(ship) -> { id, name, pose = {x,z,rot} (mm), size, moveSet,
--                         stress = n, ionised = bool, init = n,
--                         config = HotacAI table, strikeTargets = {names} }
--   world.aiShips() -> the AI ships in play
--   world.board() -> { minX, maxX, minZ, maxZ } (mm), or nil when there's no HotAC mat
--   world.behaviour(ship) -> its BehaviourDB entry (move_table, special_move_difficulties)
--   world.ruleSet() -> the BehaviourDB rule set (degreesToArc, flipArc)
--   world.selectTarget(ship) -> the statcard's target ship (Attack AI), or nil
--   world.strikeTarget(ship, objectives) -> the nearest objective ship, or nil
--   world.findObject(objectives) -> any object named by one of them, or nil
--   world.position(obj) -> {x, z} (mm)
--   world.targetBearing(ship, target) -> { arc, range, closing, angle }
--   world.finalPose(ship, code) -> {x, z, rot}: where a maneuver ends (ignoring ships)
--   world.hitsObstacle(ship, code) -> the obstacle it would overlap, or nil
--   world.startsOnObstacle(ship) -> bool
--   world.range(a, b) -> range band between two ships
--   world.d6() -> 1..6
--   world.setConfig(ship, config)
--   world.say(text)
-- ~~~~~~

local G = require("Game.HotAC.AI.AiGeometry")
local M = require("Game.HotAC.AI.AiManeuver")
local F = require("Game.HotAC.AI.AiFormation")
local A = require("Game.HotAC.AI.AiActivation")
local B = require("Game.HotAC.AI.AiBehaviour")

local C = {}
C.__index = C

-- The ion maneuver (p20): a 1 straight, flown blue
C.ION_MOVE = 's1'

C.new = function(world, state)
    local self = setmetatable({}, C)
    self.world = world
    self.state = state or C.newState()
    return self
end

C.newState = function()
    return { round = 1, activated = {}, formations = {}, deviated = {}, escaped = {} }
end

local function say(self, text)
    if self.world.say then self.world.say(text) end
end

----------------------------------------------------------------------------
-- Activation order

-- A ship's number for ordering: its setting, else the number in its name
C.numberOf = function(info)
    return tonumber(info.config and info.config.number) or A.numberFromName(info.name)
end

function C:orderInfo(ship)
    local info = self.world.info(ship)
    return {
        id = info.id,
        ship = ship,
        init = tonumber(info.config and info.config.init) or info.init or 0,
        number = C.numberOf(info),
        name = info.name,
    }
end

function C:shipsInPlay()
    local out = {}
    for _, ship in ipairs(self.world.aiShips()) do
        local o = self:orderInfo(ship)
        if not self.state.escaped[o.id] then table.insert(out, o) end
    end
    return out
end

-- The next Initiative step's ships, in the order they activate, and that Initiative
function C:nextStep()
    local init, step = A.nextStep(self:shipsInPlay(), self.state.activated)
    local ships = {}
    for _, o in ipairs(step) do table.insert(ships, o.ship) end
    return ships, init
end

-- Every AI ship still to activate this round, in order
function C:remaining()
    local ships = {}
    for _, o in ipairs(A.remaining(self:shipsInPlay(), self.state.activated)) do table.insert(ships, o.ship) end
    return ships
end

-- Starts the next round, or round `round` (from the Turn Marker)
function C:newRound(round)
    self.state.round = round or ((self.state.round or 1) + 1)
    self.state.activated = {}
    return self.state.round
end

----------------------------------------------------------------------------
-- Choosing the maneuver (steps 1 and 2)

-- The maneuver from the statcard's table for a target ship
function C:tableManeuver(ship, info, target, stressed, beh, debug)
    local world, rs = self.world, self.world.ruleSet()
    local b = world.targetBearing(ship, target)
    local arc, range, closing = b.arc, b.range, b.closing
    if range == nil then
        -- couldn't measure it (it's far off, or out of the arc segments): distant
        range, closing = 4, true
    end
    if range <= 0 then
        -- "Touching ... treat the target as being at Range 1 behind the AI ship" (p19)
        arc = rs.degreesToArc((b.angle or 0) < 0 and -179 or 179).target_arc
        range, closing = 1, true
    end
    local bracket = M.rangeBracket(range, closing, stressed)
    local d6 = world.d6()
    local code = M.rollTable(beh.move_table, arc, bracket, d6, rs.flipArc)
    table.insert(debug, string.format('%s in its %s arc at range %d%s: %s table, rolled %d',
        world.info(target).name or 'target', arc, range,
        stressed and '' or (closing and ', closing' or ', fleeing'), bracket, d6))
    return self:onDial(info, beh, code, stressed, debug)
end

-- Keeps a rolled maneuver to one the ship can fly (the closest speed for its bearing)
function C:onDial(info, beh, code, stressed, debug)
    local dial = M.dial(info.moveSet, stressed)
    if code == nil then
        local c = M.closestSpeed(dial, 's2', 2) or 's1'
        table.insert(debug, 'no maneuver in the table: flies ' .. c)
        return c
    end
    if M.onDial(dial, code) then return code end
    if not stressed and beh.special_move_difficulties and beh.special_move_difficulties[code] then return code end
    local c = M.closestSpeed(dial, code, M.speedOf(code) or 2)
    if c then
        table.insert(debug, code .. ' is not on its dial: flies ' .. c)
        return c
    end
    return code
end

-- Where a Flee AI ship is going: { point, edge (the edge it may leave by), onEdge (the point is on it) }
function C:fleeDestination(ship, info)
    local world, cfg = self.world, info.config or {}
    local board = world.board()
    if cfg.fleeTo then
        local obj = world.findObject({ cfg.fleeTo })
        if obj then
            local p = world.position(obj)
            return { point = p, edge = board and G.nearestEdge(p, board), onEdge = false, goal = { verb = 'flees toward', name = cfg.fleeTo } }
        end
        say(self, string.format('%s: can\'t find "%s" to flee toward; flees to the nearest edge', info.name, cfg.fleeTo))
    end
    if not board then return nil end
    local edge = B.fleeEdge(cfg) or G.nearestEdge(info.pose, board)
    -- with no edge of its own it heads for the nearest, but may leave by any (movement.ts aiAdjust)
    return { point = G.edgePoint(info.pose, edge, board), edge = edge, onEdge = true, anyEdge = B.fleeEdge(cfg) == nil, goal = { verb = 'flees to', name = 'the ' .. G.EDGE_NAMES[edge] .. ' edge' } }
end

-- The maneuver toward a point (a Flee AI's edge or escape point, a Strike objective that isn't a ship)
function C:pointManeuver(ship, info, dest, fastest, stressed, beh, debug)
    local world, rs = self.world, self.world.ruleSet()
    local code, detail = M.towardPoint({
        pose = info.pose, size = info.size, point = dest.point,
        edge = dest.onEdge and dest.edge or nil, board = world.board(),
        fastest = fastest, moveSet = info.moveSet, stressed = stressed,
        moveTable = beh.move_table, d6 = world.d6,
        degreesToArc = rs.degreesToArc, flipArc = rs.flipArc,
    })
    table.insert(debug, detail)
    return code
end

-- Steps 1 and 2 for a ship choosing for itself (and its formation):
-- returns { move, target (ship), point, edge, fleeing }
function C:choose(ship, info, behaviour, stressed, beh, notes, debug)
    local world = self.world
    local function nameOf(obj, fallback)
        local i = world.info(obj)
        return (i and i.name) or fallback or 'its target'
    end
    if behaviour == 'flee' then
        local dest = self:fleeDestination(ship, info)
        if not dest then
            table.insert(notes, 'no HotAC play mat to find the board edges: flies as Attack AI')
        else
            local code = self:pointManeuver(ship, info, dest, true, stressed, beh, debug)
            return { move = code, point = dest.point, edge = dest.edge, fleeing = true, anyEdge = dest.anyEdge, goal = dest.goal }
        end
    end
    if behaviour == 'strike' then
        local objectives = B.objectives(info.config, info.strikeTargets)
        local target = world.strikeTarget(ship, objectives)
        if target then
            return { move = self:tableManeuver(ship, info, target, stressed, beh, debug), target = target,
                goal = { verb = 'targets', name = nameOf(target) } }
        end
        local obj = world.findObject(objectives)
        if obj then
            local p = world.position(obj)
            local name = (world.nameOf and world.nameOf(obj)) or objectives[1] or 'its objective'
            return { move = self:pointManeuver(ship, info, { point = p }, false, stressed, beh, debug), point = p,
                goal = { verb = 'heads for', name = name } }
        end
        -- "Strike squads with nothing to pursue fly as Attack squads"
        table.insert(notes, 'its objective is gone: flies as Attack AI')
    end
    -- A hunting Ace (Revenge) goes after its assigned Rebel while that Rebel is in play
    local hunted = info.config and info.config.hunting
    if type(hunted) == 'string' and hunted ~= '' then
        local prey = world.strikeTarget(ship, { hunted })
        if prey then
            return { move = self:tableManeuver(ship, info, prey, stressed, beh, debug), target = prey,
                goal = { verb = 'hunts', name = nameOf(prey, hunted) } }
        end
    end
    local target = world.selectTarget(ship)
    if not target then
        local code = M.closestSpeed(M.dial(info.moveSet, stressed), 's2', 2) or 's1'
        table.insert(notes, 'no target: flies straight')
        return { move = code }
    end
    return { move = self:tableManeuver(ship, info, target, stressed, beh, debug), target = target,
        goal = { verb = 'targets', name = nameOf(target) } }
end

----------------------------------------------------------------------------
-- The activation plan

-- Decides an AI ship's maneuver. Returns a plan, or nil and why not:
--   plan.move: the move code to fly (nil if it's destroyed for leaving the board)
--   plan.difficulty: 'b'|'w'|'r' as flown ('b' for the ion maneuver)
--   plan.target / plan.point: what it's after (for its actions)
--   plan.behaviour, plan.fleeing, plan.exitEdge (the edge it may leave by)
--   plan.obstacle: the obstacle it will overlap, if any
--   plan.destroyed: it can't stay on the board
--   plan.goal: { verb, name }: what it's after, for the chat ('targets', 'X-Wing')
--   plan.inFormation: it flies the maneuver its formation's first ship chose
--   plan.notes: what else players should know (formation, ionized, swerves, board edge)
--   plan.debug: how it chose (arcs, ranges, tables, rolls)
function C:plan(ship)
    local world = self.world
    local info = world.info(ship)
    local beh = world.behaviour(ship)
    if beh == nil or beh.move_table == nil then
        return nil, 'No AI routine found for ' .. tostring(info.name)
    end
    local cfg = info.config or {}
    local behaviour = B.behaviourOf(cfg, info.strikeTargets)
    local stressed = (info.stress or 0) > 0
    local ionised = info.ionised and true or false
    local notes, debug = {}, {}
    local plan = { ship = ship, id = info.id, behaviour = behaviour, notes = notes, debug = debug, ionised = ionised, stressed = stressed }

    -- formations: the first of it to activate chooses, the rest fly its choice (p19)
    local formation = cfg.formation
    local shared = formation and F.sharedChoice(self.state.formations, formation, self.state.round)
    local choice
    if shared then
        choice = { target = shared.target and world.getShip and world.getShip(shared.target) or nil,
            point = shared.point, edge = shared.edge, fleeing = shared.fleeing, goal = shared.goal }
        if shared.target and not choice.target then choice.target = nil end
        local how = F.followerMove(ionised, stressed, M.difficulty(info.moveSet, shared.move))
        if how == 'ion' then
            choice.move = C.ION_MOVE
            table.insert(notes, 'ionized: flies the ion maneuver')
        elseif how == 'own' then
            -- a stressed ship can't fly its formation's red maneuver: it rolls on its stressed table
            table.insert(notes, "stressed: can't fly its formation's red maneuver")
            if choice.target then
                choice.move = self:tableManeuver(ship, info, choice.target, stressed, beh, debug)
            elseif choice.point then
                choice.move = self:pointManeuver(ship, info, { point = choice.point, edge = choice.edge, onEdge = choice.fleeing and choice.edge ~= nil },
                    choice.fleeing, stressed, beh, debug)
            else
                choice = self:choose(ship, info, behaviour, stressed, beh, notes, debug)
            end
        else
            choice.move = shared.move
            plan.inFormation = true
            table.insert(debug, 'formation maneuver: ' .. shared.move)
        end
        plan.shared = shared.move
    elseif ionised and not formation then
        -- ionized, it doesn't select a maneuver (p20), but it still selects its target, for its actions
        if behaviour ~= 'flee' then
            choice = self:choose(ship, info, behaviour, stressed, beh, notes, debug)
        else
            choice = {}
        end
        choice.move = C.ION_MOVE
        table.insert(notes, 'ionized: flies the ion maneuver')
    else
        choice = self:choose(ship, info, behaviour, stressed, beh, notes, debug)
        if formation then
            F.recordChoice(self.state.formations, formation, self.state.round, {
                move = choice.move,
                target = choice.target and world.info(choice.target).id or nil,
                point = choice.point, edge = choice.edge, fleeing = choice.fleeing, goal = choice.goal,
            })
            plan.shared = choice.move
            if ionised then
                table.insert(notes, 'ionized: flies the ion maneuver')
                choice.move = C.ION_MOVE
            end
        end
    end
    plan.target, plan.point, plan.fleeing, plan.goal = choice.target, choice.point, choice.fleeing, choice.goal
    plan.exitEdge = choice.fleeing and choice.edge or nil
    plan.anyEdge = choice.fleeing and choice.anyEdge or nil
    local move = choice.move

    if not ionised then
        local board = world.board()
        local dial = M.dial(info.moveSet, stressed)
        -- a fleeing ship may leave by its edge; every other maneuver must keep it on the board (p21)
        local function stays(code)
            if not board then return true end
            local fp = world.finalPose(ship, code)
            if not G.offBoard(fp, info.size, board) then return true end
            return plan.exitEdge ~= nil and (plan.anyEdge or G.edgeCrossed(fp, board) == plan.exitEdge)
        end
        local note
        move, note = M.keepOnBoard(move, dial, stays)
        if note then table.insert(notes, note) end
        if move == nil then
            plan.destroyed = true
            return plan
        end
        local aim = plan.point or (plan.target and world.position(plan.target))
        local function distance(code)
            if not aim then return nil end
            local fp = world.finalPose(ship, code)
            return math.sqrt((fp.x - aim.x) ^ 2 + (fp.z - aim.z) ^ 2)
        end
        -- obstacles it swerves for (not gas clouds, p32)
        local function hits(code)
            if world.blocksMove then return world.blocksMove(ship, code) end
            return world.hitsObstacle(ship, code) ~= nil
        end
        move, note = M.swerve(move, dial, hits, stays, aim and distance or nil, world.startsOnObstacle(ship))
        if note then table.insert(notes, note) end
        plan.obstacle = world.hitsObstacle(ship, move)
        plan.difficulty = M.difficulty(info.moveSet, move)
            or (beh.special_move_difficulties and beh.special_move_difficulties[move]) or 'w'
        if board and plan.exitEdge then
            local fp = world.finalPose(ship, move)
            if G.offBoard(fp, info.size, board) then
                plan.escapes = plan.anyEdge and (G.edgeCrossed(fp, board) or plan.exitEdge) or plan.exitEdge
            end
        end
    else
        plan.difficulty = 'b'
    end
    plan.move = move
    return plan
end

----------------------------------------------------------------------------
-- After it moves

-- result: { full = bool (no ship overlap), collidedEnemy = bool, tookAction = bool }
-- Returns { escaped = edge|nil, protect = ship|nil, brokeFormation = {names} }
function C:afterMove(ship, plan, result)
    local world = self.world
    local info = world.info(ship)
    local cfg = info.config or {}
    local out = {}
    self.state.activated[info.id] = true
    if plan.escapes then
        self.state.escaped[info.id] = true
        out.escaped = plan.escapes
        return out
    end
    if cfg.formation and plan.move then
        if F.deviated(plan.shared, plan.move, result.full) then
            self.state.deviated[info.id] = self.state.round
        end
    end
    -- condition 3: it collided with a Rebel ship (not for Imperial collisions)
    if cfg.formation and result.collidedEnemy then
        out.brokeFormation = self:breakWholeFormation(cfg.formation, 'collided with a Rebel ship')
    end
    -- Escort AI: Protect its escort target at range 1, in place of its other actions
    if plan.behaviour == 'escort' and result.mayAct then
        local objectives = B.objectives(cfg, info.strikeTargets)
        local escortee = world.strikeTarget(ship, objectives)
        if escortee and world.range(ship, escortee) <= 1 then
            out.protect = escortee
        end
    end
    return out
end

-- A ship leaves its formation. It remembers which one, when and why, so that
-- players can put it back if it left by accident (rejoinFormation).
--   whole: the whole formation broke at once (condition 3)
function C:leaveFormation(ship, why, whole)
    local cfg = {}
    for k, v in pairs(self.world.info(ship).config or {}) do cfg[k] = v end
    if cfg.formation == nil then return end
    cfg.leftFormation = { id = cfg.formation, round = self.state.round, reason = why, whole = whole or nil }
    cfg.formation = nil
    self.world.setConfig(ship, cfg)
end

-- Every ship in a formation breaks it (p23 condition 3). Returns their names.
function C:breakWholeFormation(formation, why)
    local names = {}
    for _, ship in ipairs(self.world.aiShips()) do
        local info = self.world.info(ship)
        if info.config and info.config.formation == formation then
            self:leaveFormation(ship, why, true)
            table.insert(names, info.name)
        end
    end
    if #names > 0 then
        say(self, string.format('%s break%s formation (%s)', table.concat(names, ', '), #names == 1 and 's' or '', why))
    end
    return names
end

-- Once a ship has finished activating: when its whole formation has moved and
-- acted, the ships that break off it (p23 conditions 1 and 2) leave it.
-- Returns { {name, reason}, ... }.
function C:checkFormation(ship)
    local world = self.world
    local info = world.info(ship)
    local formation = info.config and info.config.formation
    if not formation then return {} end
    local members, byId = {}, {}
    for _, s in ipairs(world.aiShips()) do
        local i = world.info(s)
        if i.config and i.config.formation == formation and not self.state.escaped[i.id] then
            table.insert(members, {
                id = i.id, ship = s, name = i.name, number = C.numberOf(i), rot = i.pose.rot,
                activated = self.state.activated[i.id] == true,
                deviated = self.state.deviated[i.id] == self.state.round,
            })
            byId[i.id] = members[#members]
        end
    end
    local breaks = F.checkBreak(members, function(a, b) return world.range(a.ship, b.ship) end)
    if not breaks then return {} end
    local out = {}
    for _, br in ipairs(breaks) do
        local m = byId[br.id]
        self:leaveFormation(m.ship, br.reason, false)
        table.insert(out, { name = m.name, reason = br.reason })
        if br.reason ~= 'no other ship left in its formation' then
            say(self, string.format('%s breaks formation (%s)', m.name, br.reason))
        end
    end
    return out
end

----------------------------------------------------------------------------
-- Formation status, and putting a ship back in its formation

-- The reason F.checkBreak gives a ship that leaves only because the others did
local ALONE_REASON = 'no other ship left in its formation'

-- How far a ship may be turned to line it up with its formation when it
-- rejoins: enough for a model nudged on the table, far short of a bank (45)
C.STRAIGHTEN_LIMIT = 15

local function ordinal(n)
    local last2, last = n % 100, n % 10
    if last2 >= 11 and last2 <= 13 then return n .. 'th' end
    if last == 1 then return n .. 'st' end
    if last == 2 then return n .. 'nd' end
    if last == 3 then return n .. 'rd' end
    return n .. 'th'
end

-- A formation's ships still in play, lowest number first:
--   { { id, ship, name, number, rot, activated, deviated }, ... }
function C:formationMembers(formation)
    local members = {}
    for _, s in ipairs(self.world.aiShips()) do
        local i = self.world.info(s)
        if i.config and i.config.formation == formation and not self.state.escaped[i.id] then
            table.insert(members, {
                id = i.id, ship = s, name = i.name, number = C.numberOf(i), rot = i.pose.rot,
                activated = self.state.activated[i.id] == true,
                deviated = self.state.deviated[i.id] == self.state.round,
            })
        end
    end
    return F.sortByNumber(members)
end

-- The ships that would break off this formation if it were checked now
-- (as though every ship had moved): { [id] = reason }
function C:wouldBreak(members)
    local asMoved = {}
    for _, m in ipairs(members) do
        local c = {}
        for k, v in pairs(m) do c[k] = v end
        c.activated = true
        table.insert(asMoved, c)
    end
    local world = self.world
    local out = {}
    for _, br in ipairs(F.checkBreak(asMoved, function(a, b) return world.range(a.ship, b.ship) end) or {}) do
        out[br.id] = br.reason
    end
    return out
end

-- Lines for the chat on a ship's formation: which one, its leader and ships,
-- the ship's place in it, this round's choice, and anything that would break it off.
function C:formationStatus(ship)
    local world = self.world
    local info = world.info(ship)
    local cfg = info.config or {}
    local formation = cfg.formation
    if not formation then
        local left = cfg.leftFormation
        if type(left) == 'table' and left.id then
            return { string.format('Not in a formation: it left formation %s in round %s (%s). ' ..
                'Right-click it and choose "AI rejoin formation" to put it back.',
                tostring(left.id), tostring(left.round or '?'), tostring(left.reason or 'broke formation')) }
        end
        return { 'Not in a formation.' }
    end
    local members = self:formationMembers(formation)
    local names, place = {}, nil
    for i, m in ipairs(members) do
        table.insert(names, m.name)
        if m.id == info.id then place = i end
    end
    local lines = {}
    if #members <= 1 then
        table.insert(lines, string.format('Formation %s: the only ship left in it (it leaves the formation once it has moved).', tostring(formation)))
    else
        local where
        if place == 1 then
            where = string.format('the leader, 1st of %d', #members)
        else
            where = string.format('%s of %d, led by %s', place and ordinal(place) or 'not in play', #members, members[1].name)
        end
        table.insert(lines, string.format('Formation %s: %s (%s).', tostring(formation), where, table.concat(names, ', ')))
    end
    local choice = F.sharedChoice(self.state.formations, formation, self.state.round)
    if choice then
        local line = 'This round it flies ' .. tostring(choice.move)
        if choice.goal then line = line .. '; it ' .. choice.goal.verb .. ' ' .. tostring(choice.goal.name) end
        table.insert(lines, line .. '.')
    else
        table.insert(lines, string.format('No maneuver chosen yet this round: %s chooses it.',
            members[1] and members[1].name or info.name))
    end
    if #members > 1 then
        local breaks = self:wouldBreak(members)
        if breaks[info.id] == ALONE_REASON then
            local others = {}
            for _, m in ipairs(members) do
                if m.id ~= info.id and breaks[m.id] and breaks[m.id] ~= ALONE_REASON then
                    table.insert(others, m.name .. ' (' .. breaks[m.id] .. ')')
                end
            end
            table.insert(lines, 'Warning: as it stands it would be left on its own and leave the formation, because '
                .. (#others > 0 and table.concat(others, ', ') or 'the others') .. ' would break off.')
        elseif breaks[info.id] then
            table.insert(lines, 'Warning: as it stands it would break formation (' .. breaks[info.id] .. ').')
        end
    end
    return lines
end

-- Puts a ship back in the formation it left, with the ships that left it at
-- the same time: the whole formation if it broke at once (a collision, or "AI
-- hit by Rebel"), or the others that left that round if it would otherwise be
-- alone (a pair that broke up). Ships turned a
-- little off their formation's heading are lined up with it.
-- Returns { formation = id, names = {...}, notes = {...} }, or nil and why not.
function C:rejoinFormation(ship)
    local world = self.world
    local info = world.info(ship)
    local cfg = info.config or {}
    if cfg.formation then
        return nil, string.format('%s is already in formation %s.', info.name, tostring(cfg.formation))
    end
    local left = cfg.leftFormation
    if type(left) ~= 'table' or not left.id then
        return nil, string.format('%s has not left a formation.', info.name)
    end
    local formation = left.id
    if self.state.escaped[info.id] then
        return nil, string.format('%s has fled the board.', info.name)
    end

    local saved = {}
    local function rejoin(s)
        local before = world.info(s).config or {}
        local c = {}
        for k, v in pairs(before) do c[k] = v end
        table.insert(saved, { ship = s, config = before })
        c.formation = c.leftFormation.id
        c.leftFormation = nil
        world.setConfig(s, c)
    end
    local back = { ship }
    rejoin(ship)
    -- the ships that left with it
    local function bringBack(with)
        for _, s in ipairs(world.aiShips()) do
            local i = world.info(s)
            local l = i.config and i.config.leftFormation
            if s ~= ship and not (i.config and i.config.formation) and type(l) == 'table' and l.id == formation
                and not self.state.escaped[i.id] and with(l) then
                rejoin(s)
                table.insert(back, s)
            end
        end
    end
    if left.whole then
        bringBack(function(l) return l.round == left.round and l.whole end)
    end
    if #self:formationMembers(formation) < 2 then
        bringBack(function(l) return l.round == left.round end)
    end
    -- ships that left only because they were left on their own, in any round
    if #self:formationMembers(formation) < 2 then
        bringBack(function(l) return l.reason == ALONE_REASON end)
    end
    if #self:formationMembers(formation) < 2 then
        for i = #saved, 1, -1 do world.setConfig(saved[i].ship, saved[i].config) end
        return nil, string.format('%s can\'t rejoin formation %s: no other ship of it is left to fly with.',
            info.name, tostring(formation))
    end

    -- line up ships that were only nudged off the formation's heading. They line up with a ship
    -- that stays in, else one that would only be left on its own, else the leader.
    local notes = {}
    local members = self:formationMembers(formation)
    local breaks = self:wouldBreak(members)
    local ref
    for _, m in ipairs(members) do
        if not breaks[m.id] then ref = m break end
    end
    if not ref then
        for _, m in ipairs(members) do
            if breaks[m.id] == ALONE_REASON then ref = m break end
        end
    end
    ref = ref or members[1]
    if ref and world.setHeading then
        local turned = false
        for _, m in ipairs(members) do
            local d = math.abs(G.angleDiff(ref.rot, m.rot))
            if breaks[m.id] and d > F.SAME_HEADING and d <= C.STRAIGHTEN_LIMIT then
                world.setHeading(m.ship, ref.rot)
                table.insert(notes, string.format('%s turned %.0f degrees to face the same way as %s', m.name, d, ref.name))
                turned = true
            end
        end
        if turned then
            members = self:formationMembers(formation)
            breaks = self:wouldBreak(members)
        end
    end
    local why = 0
    for _, m in ipairs(members) do
        if breaks[m.id] and breaks[m.id] ~= ALONE_REASON then why = why + 1 end
    end
    for _, m in ipairs(members) do
        -- a ship left on its own only because another breaks off needs no move of its own
        if breaks[m.id] and not (breaks[m.id] == ALONE_REASON and why > 0) then
            table.insert(notes, string.format('%s would still break formation (%s): move it back into place', m.name, breaks[m.id]))
        end
    end

    local names = {}
    for _, s in ipairs(back) do table.insert(names, world.info(s).name) end
    return { formation = formation, names = names, notes = notes }
end

return C

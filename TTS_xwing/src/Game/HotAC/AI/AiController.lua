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

-- Every ship in a formation breaks it (p23 condition 3). Returns their names.
function C:breakWholeFormation(formation, why)
    local names = {}
    for _, ship in ipairs(self.world.aiShips()) do
        local info = self.world.info(ship)
        if info.config and info.config.formation == formation then
            local cfg = {}
            for k, v in pairs(info.config) do cfg[k] = v end
            cfg.formation = nil
            self.world.setConfig(ship, cfg)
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
        local cfg = {}
        for k, v in pairs(world.info(m.ship).config or {}) do cfg[k] = v end
        cfg.formation = nil
        world.setConfig(m.ship, cfg)
        table.insert(out, { name = m.name, reason = br.reason })
        if br.reason ~= 'no other ship left in its formation' then
            say(self, string.format('%s breaks formation (%s)', m.name, br.reason))
        end
    end
    return out
end

return C

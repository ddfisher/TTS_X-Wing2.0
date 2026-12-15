-- Works out a HOTAC mission's setup, as plain data: its Imperial squads (drawn at setup, as
-- the Campaign Book has it), where its obstacles go, what else its setup puts on the board
-- (emplacements, allied ships, tokens), and where each squad sets up when it arrives. The
-- mission data comes from the xwing-hotac play engine (MissionData.lua); the TTS side
-- (MissionSetup.lua) only spawns what this says. A plan is a plain table, so it can be
-- saved with the game and picked up again for reinforcements. Pure Lua: no TTS API.

local Geometry = require("Game.HotAC.Mission.Geometry")
local Random = require("Game.HotAC.Mission.Random")
local Squads = require("Game.HotAC.Mission.Squads")
local ObstacleLayout = require("Game.HotAC.Mission.ObstacleLayout")
local MissionDraws = require("Game.HotAC.Mission.MissionDraws")

local MissionPlan = {}

local MINEFIELD_RADIUS = 40 -- the 80 mm minefield token (p32)
local EMPLACEMENT_MM = 40
MissionPlan.ALLY_BASE_MM = { ["HWK-290"] = 40, ["YT-1300"] = 80, ["GR-75 Medium Transport"] = 80 }

function MissionPlan.missionById(data, id)
    for _, m in ipairs(data.missions) do
        if m.id == id then return m end
    end
    return nil
end

function MissionPlan.vector(mission, name)
    for _, v in ipairs(mission.vectors) do
        if v.name == name then return v end
    end
    return nil
end

local function rngOf(plan)
    local r = Random.new(1)
    r.state = plan.rngState
    return r
end

local function saveRng(plan, r)
    plan.rngState = r.state
end

--- A new plan for a mission. opts: players (1-6), rebelInit (the Rebels' average Initiative, rounded
--- down), seed, removedCards (Imperial pilot cards a campaign took out of the deck), tableCards (the
--- Imperial Pilot deck on the table, as Squads.newDeck takes it). Each ship type flies one Imperial Pilot
--- card for the whole mission: `typeCards` keeps them, by AI card (Squads.build).
function MissionPlan.new(data, missionId, opts)
    local mission = MissionPlan.missionById(data, missionId)
    if not mission then error("Unknown mission " .. tostring(missionId)) end
    local players = math.max(1, math.min(6, math.floor(opts.players or 1)))
    local rebelInit = math.max(1, math.min(6, math.floor(opts.rebelInit or 2)))
    local rng = Random.new(opts.seed or os.time())
    local plan = {
        mission = mission.id,
        players = players,
        rebelInit = rebelInit,
        seed = opts.seed,
        squads = {},
        deployed = {},
        tableCards = opts.tableCards,
        removedCards = opts.removedCards,
        typeCards = {},
    }
    local deck = Squads.newDeck(data, opts.removedCards, opts.tableCards)
    for _, s in ipairs(Squads.build(mission, deck, players, rebelInit, rng, plan.typeCards)) do
        local def = s.squad
        plan.squads[#plan.squads + 1] = { name = def.name, ships = s.ships, arrival = def.arrival, vectors = def.vectors, ai = def.ai }
    end
    if mission.scripted == "aces" then MissionPlan.buildAces(plan, mission, deck, opts.rebels, rng) end
    saveRng(plan, rng)
    -- the number bags its special rules draw from
    MissionDraws.setUp(plan, mission)
    return plan
end

--- Adds a squad a mission's rules build in play (Cloak and Dagger's Docking Port TIE Phantom): `count`
--- ships of AI card `card`, each drawing a pilot card of its type (basic, at the Rebels' Initiative), set
--- up at `at` ({ x, y, h, label }) rather than at a vector, due in round `arrival`. As the engine's
--- buildImperials. Returns the squad.
function MissionPlan.addSquad(plan, data, spec)
    local deck = Squads.newDeck(data, plan.removedCards, plan.tableCards)
    local rng = rngOf(plan)
    local pilot = MissionPlan.typeCard(plan, deck, spec.card, rng)
    saveRng(plan, rng)
    local number = 0
    for _, s in ipairs(plan.squads) do
        for _, ship in ipairs(s.ships) do number = math.max(number, ship.number or 0) end
    end
    local init, abilities = Squads.pilotFor(pilot, false, plan.rebelInit)
    local ships = {}
    local count = spec.count or 1
    for i = 1, count do
        ships[i] = {
            name = Squads.shipName(spec.name, i, count == 1),
            number = number + i,
            squad = spec.name,
            card = spec.card,
            elite = false,
            init = init,
            pilot = pilot.id,
            pilotNumber = pilot.number,
            pilotCardId = pilot.cardId,
            abilities = abilities,
            behaviour = "attack",
            random = false,
            noCard = false,
        }
    end
    local squad = { name = spec.name, ships = ships, arrival = spec.arrival, vectors = {}, ai = "attack", at = spec.at }
    plan.squads[#plan.squads + 1] = squad
    return squad
end

--- The mission's Imperial Pilot card for a ship type (plan.typeCards): the one it has, else one drawn at
--- random from that type's cards, kept for the rest of the mission.
function MissionPlan.typeCard(plan, deck, card, rng)
    plan.typeCards = plan.typeCards or {}
    local p = Squads.cardFor(deck, plan.typeCards[card])
    if p then return p end
    p = rng:pick(Squads.pilotsFor(deck, card))
    plan.typeCards[card] = Squads.cardRecord(p)
    return p
end

--- Revenge (p30): one Elite TIE Interceptor per player, each hunting a Rebel, highest Initiative first,
--- and using that pilot's own Initiative for its pilot card's rows. They all fly the Interceptors' one card
--- for the mission (the Mission Pack has each player draw one; the playgroup flies one card per type).
--- Each arrives in round 1 at its own vector, no two the same. `rebels` is { { name, init }, ... } (players' ships), or nil to use the
--- average Initiative for all of them. As the engine's Revenge setup script.
function MissionPlan.buildAces(plan, mission, deck, rebels, rng)
    local byInit = {}
    for i, r in ipairs(rebels or {}) do byInit[i] = { name = r.name, init = r.init or plan.rebelInit, i = i } end
    if #byInit == 0 then
        for i = 1, plan.players do byInit[i] = { name = nil, init = plan.rebelInit, i = i } end
    end
    table.sort(byInit, function(a, b)
        if a.init ~= b.init then return a.init > b.init end
        return a.i < b.i
    end)
    local free = {}
    for _, v in ipairs(mission.vectors) do free[#free + 1] = v.name end
    for n = 1, math.min(12, plan.players) do
        local hunted = byInit[(n - 1) % #byInit + 1]
        local pilot = MissionPlan.typeCard(plan, deck, "tie-interceptor", rng)
        local init, abilities = Squads.pilotFor(pilot, true, hunted.init)
        local vi = rng:int(1, #free)
        local vector = table.remove(free, vi)
        local name = "Ace " .. n
        plan.squads[#plan.squads + 1] = {
            name = name,
            arrival = 1,
            vectors = { vector },
            ai = "attack",
            hunting = hunted.name,
            ships = { {
                name = name,
                number = n,
                squad = name,
                card = "tie-interceptor",
                elite = true,
                init = init,
                pilot = pilot.id,
                pilotNumber = pilot.number,
                pilotCardId = pilot.cardId,
                abilities = abilities,
                behaviour = "attack",
                random = false,
                noCard = false,
                hunting = hunted.name,
            } },
        }
    end
end

-- Obstacles

--- The obstacles a mission's rules call for, each with the shape it is drawn as: a list of
--- { kind = "asteroid" | "debris" | "gas" | "mine", shape = the shape's index in its kind's list, name }.
--- Shapes of a kind are drawn from a shuffled stack, refilled when it runs out, as the engine does; a
--- shape cut for a board edge (`edge`) only where the obstacles' area runs along one.
--- `shapes` is { asteroid = {...}, debris = {...}, gas = {...} } (MissionData's shapes, or the TTS pieces).
function MissionPlan.obstacleKinds(plan, data, shapes)
    local mission = MissionPlan.missionById(data, plan.mission)
    local o = mission.obstacles
    local rng = rngOf(plan)
    local out = {}
    local stacks = {}
    local edges = #ObstacleLayout.edgesFor(o) > 0
    local function draw(kind)
        local all = shapes[kind] or {}
        local function usable(i) return all[i].edge == nil or edges end
        local function find(list)
            for k, i in ipairs(list) do
                if usable(i) then return k end
            end
            return nil
        end
        local any = {}
        for i = 1, #all do any[i] = i end
        if not find(any) then return nil end
        local stack = stacks[kind] or {}
        if not find(stack) then
            local more = {}
            for i = 1, #all do more[i] = i end
            rng:shuffle(more)
            for _, i in ipairs(more) do stack[#stack + 1] = i end
        end
        local i = table.remove(stack, find(stack))
        stacks[kind] = stack
        return i
    end
    local function add(kind, n)
        for _ = 1, n or 0 do
            local i = kind ~= "mine" and draw(kind) or nil
            local s = i and shapes[kind][i] or {}
            out[#out + 1] = { kind = kind, shape = i, name = s.name, edge = s.edge, inset = s.inset }
        end
    end
    add("gas", o.gas)
    add("asteroid", o.asteroids)
    add("debris", o.debris)
    add("mine", o.mines)
    saveRng(plan, rng)
    return out
end

--- An obstacle's outline about its centre: the shape's own, or the minefield token's circle.
function MissionPlan.outlineOf(kindEntry, shapes)
    if kindEntry.kind == "mine" then
        local c = Geometry.circle(0, 0, MINEFIELD_RADIUS, 16)
        local out = {}
        for i, p in ipairs(c) do out[i] = { p.x, p.y } end
        return out
    end
    return shapes[kindEntry.kind][kindEntry.shape].poly
end

--- The polygons of the pieces a mission's setup puts down before its obstacles (the wreck in Nobody Home),
--- which the obstacles keep clear of.
local function fixedPolys(mission, players)
    local out = {}
    for _, p in ipairs(mission.pieces[players] or {}) do
        if p.kind == "obstacle" then out[#out + 1] = p.poly end
    end
    return out
end

--- Lays out the obstacles: `kinds` from obstacleKinds, `outlines` (optional) the outline to use for each
--- (the TTS side measures the pieces it has; by default the shapes'). Returns a list of
--- { kind, shape, name, pose = { x, y, h }, poly }, leaving out any piece that found no place.
function MissionPlan.layOutObstacles(plan, data, kinds, shapes, outlines, yield)
    local mission = MissionPlan.missionById(data, plan.mission)
    local items = {}
    for i, k in ipairs(kinds) do
        local outline = outlines and outlines[i]
        items[i] = {
            outline = outline or MissionPlan.outlineOf(k, shapes),
            turnable = k.kind ~= "mine",
            radius = (k.kind == "mine" and not outline) and MINEFIELD_RADIUS or nil,
            edge = k.edge,
            inset = k.inset,
        }
    end
    local rng = rngOf(plan)
    local placed = ObstacleLayout.layOut(mission.obstacles, items, fixedPolys(mission, plan.players), rng, yield)
    saveRng(plan, rng)
    local out = {}
    for i, p in ipairs(placed) do
        if p then
            out[#out + 1] = { kind = kinds[i].kind, shape = kinds[i].shape, name = kinds[i].name, pose = p.pose, poly = p.poly, index = i }
        end
    end
    return out
end

-- The mission's own pieces

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

--- Minefields in a mesh, each just beyond range 1 of two others where it can be (Tread Softly, p18):
--- a port of the engine's meshMinefields.
local function meshMinefields(rng, n)
    local G = Geometry.BOARD / 9
    local B = Geometry.BOARD
    local centres = {}
    local out = {}
    for i = 1, n do
        local best, bestScore = nil, -math.huge
        for _ = 1, 300 do
            local x = 1.4 * G + rng:next() * (B - 2.8 * G)
            local y = 1.4 * G + rng:next() * (B - 3.8 * G)
            local ds = {}
            local tooClose = false
            for _, c in ipairs(centres) do
                local dx, dy = x - c.x, y - c.y
                local d = math.sqrt(dx * dx + dy * dy) - 2 * MINEFIELD_RADIUS
                if d < 100 then
                    tooClose = true
                    break
                end
                ds[#ds + 1] = d
            end
            if not tooClose then
                table.sort(ds)
                local score = 0
                if #centres > 0 then
                    for k = 1, math.min(2, #ds) do score = score - math.abs(ds[k] - 115) end
                    if #ds < 2 and #centres >= 2 then score = score - 1000 end
                end
                if score > bestScore then
                    best, bestScore = { x = x, y = y }, score
                end
            end
        end
        if not best then break end
        centres[#centres + 1] = best
        out[#out + 1] = { kind = "minefield", name = "Minefield " .. i, x = best.x, y = best.y, h = 0, owner = "imperial" }
    end
    return out
end

--- What the mission's setup puts on the board besides its obstacles and Imperial squads, for this plan's
--- player count: the engine's fixed pieces, plus the ones it places at random by the mission's rules
--- (which need the obstacles, as laid out). Each is a record with `kind` ("emplacement", "ally", "marker",
--- "obstacle", "minefield", "token") and its place (x, y, h).
function MissionPlan.pieces(plan, data, obstacles)
    local mission = MissionPlan.missionById(data, plan.mission)
    local out = {}
    for _, p in ipairs(mission.pieces[plan.players] or {}) do out[#out + 1] = copy(p) end
    local rng = rngOf(plan)
    if mission.random == "minefield-mesh" then
        -- Tread Softly: 3 minefields per player, each just beyond range 1 of two others
        for _, m in ipairs(meshMinefields(rng, 3 * plan.players)) do out[#out + 1] = m end
    elseif mission.random == "asteroid-beacons" then
        -- Disable Sensor Net: two sensor beacons per player, each on its own asteroid, at random
        local asteroids = {}
        for _, o in ipairs(obstacles) do
            if o.kind == "asteroid" then asteroids[#asteroids + 1] = o end
        end
        rng:shuffle(asteroids)
        for i = 1, math.min(#asteroids, 2 * plan.players) do
            local a = asteroids[i]
            out[#out + 1] = { kind = "emplacement", type = "beacon", name = "Sensor Beacon " .. i, side = "imperial", x = a.pose.x, y = a.pose.y, h = 0, hull = 2, shields = 0, agility = 3, onObstacle = a.index }
        end
    elseif mission.random == "cloud-tracking-tokens" then
        -- a tracking token in the centre of each ion cloud; in Needle in a Haystack, 4 plus 1 per player in
        -- the clouds furthest from edge A (the south edge)
        local clouds = {}
        for _, o in ipairs(obstacles) do
            if o.kind == "gas" then clouds[#clouds + 1] = o end
        end
        local count = #clouds
        if mission.id == "needle-haystack" then
            table.sort(clouds, function(a, b) return a.pose.y < b.pose.y end)
            count = math.min(#clouds, 4 + plan.players)
        end
        for i = 1, count do
            out[#out + 1] = { kind = "token", token = "tracking", name = "Tracking token " .. i, x = clouds[i].pose.x, y = clouds[i].pose.y, h = 0 }
        end
    end
    saveRng(plan, rng)
    return out
end

--- The footprint of a piece, for keeping squads from setting up on it.
function MissionPlan.footprint(p)
    if p.kind == "obstacle" then return p.poly end
    if p.kind == "minefield" then return Geometry.circle(p.x, p.y, MINEFIELD_RADIUS, 16) end
    if p.kind == "ally" then return Geometry.square({ x = p.x, y = p.y, h = p.h or 0 }, MissionPlan.ALLY_BASE_MM[p.ship] or 40) end
    if p.kind == "emplacement" then return Geometry.square({ x = p.x, y = p.y, h = p.h or 0 }, EMPLACEMENT_MM) end
    return nil
end

-- Squads

function MissionPlan.squad(plan, name)
    for _, s in ipairs(plan.squads) do
        if s.name == name then return s end
    end
    return nil
end

--- The squads that set up with the mission, in order.
function MissionPlan.firstWave(plan, data)
    local out = {}
    for _, s in ipairs(plan.squads) do
        if s.arrival == "setup" then out[#out + 1] = s.name end
    end
    return out
end

--- The squads still waiting to arrive, in the order they're due: by round, then those the mission's rules
--- bring in ("special"). Each { name, arrival, vectors, ships }.
function MissionPlan.reinforcements(plan, data)
    local out = {}
    for i, s in ipairs(plan.squads) do
        if not plan.deployed[s.name] then
            out[#out + 1] = { name = s.name, arrival = s.arrival, vectors = s.vectors, ships = s.ships, hunting = s.hunting, order = i }
        end
    end
    local function rank(r)
        if r.arrival == "setup" then return 0 end
        if r.arrival == "special" then return 1000 end
        return r.arrival
    end
    table.sort(out, function(a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        return a.order < b.order
    end)
    return out
end

--- Who a squad's Strike or Escort AI goes after: Strike squads the mission's first allied ship (the
--- courier, the transport); Escort squads the first ship of the squad they guard (Capture the Officer's
--- shuttle); Revenge's Aces the Rebel each hunts. nil if the mission has none.
function MissionPlan.objectiveFor(plan, data, squadName)
    local mission = MissionPlan.missionById(data, plan.mission)
    local def = MissionPlan.squad(plan, squadName)
    if def.hunting then return def.hunting end
    if def.ai == "strike" then
        for _, p in ipairs(mission.pieces[plan.players] or {}) do
            if p.kind == "ally" then return p.name end
        end
    elseif def.ai == "escort" then
        for _, s in ipairs(plan.squads) do
            if s.ai ~= "escort" and s.ships[1] then return s.ships[1].name end
        end
    end
    return nil
end

--- Brings a squad in: rolls its vector (one of the vectors its table gives, at random) and places its ships
--- in formation there, clear of `occupied` (polygons; the ships placed are added to it). Marks it deployed.
--- Returns { name, vector = name, ships } (the ships with `pose` set), or nil if it has already arrived.
function MissionPlan.deploy(plan, data, name, occupied, vectorName)
    if plan.deployed[name] then return nil end
    local mission = MissionPlan.missionById(data, plan.mission)
    local squad = MissionPlan.squad(plan, name)
    if not squad then return nil end
    local def = squad
    local vector = nil
    if squad.at then
        -- a squad the rules put down at a place of their own (a Docking Port)
        vector = squad.at
        vectorName = squad.at.label or "its place"
    else
        local rng = rngOf(plan)
        vectorName = vectorName or (#def.vectors == 1 and def.vectors[1] or rng:pick(def.vectors))
        saveRng(plan, rng)
        vector = MissionPlan.vector(mission, vectorName)
    end
    if not vector then error("Mission " .. mission.id .. " has no vector " .. tostring(vectorName)) end
    local deck = Squads.newDeck(data)
    Squads.deploy(squad.ships, vector, deck, occupied)
    local objective = MissionPlan.objectiveFor(plan, data, name)
    for _, s in ipairs(squad.ships) do
        s.vector = vectorName
        s.objective = objective
    end
    plan.deployed[name] = vectorName
    return { name = name, vector = vectorName, at = squad.at ~= nil, ships = squad.ships }
end

-- Text for the players

local function capital(s) return (s:gsub("^%l", string.upper)) end

--- One line per ship type of a squad: "Beta: 2x TIE/ln Fighter (Initiative 1)", with each drawn pilot
--- card's number and abilities.
function MissionPlan.describeSquad(data, squad)
    local deck = Squads.newDeck(data)
    local lines = {}
    local seen = {}
    for _, s in ipairs(squad.ships) do
        local key = s.card .. ":" .. tostring(s.elite) .. ":" .. s.init
        if not seen[key] then
            seen[key] = { count = 0, ship = s, names = {} }
            lines[#lines + 1] = seen[key]
        end
        seen[key].count = seen[key].count + 1
        table.insert(seen[key].names, s.name)
    end
    local out = {}
    for _, l in ipairs(lines) do
        local s = l.ship
        local ai = deck.ai[s.card]
        local text = string.format("%s: %s%s, Initiative %d", table.concat(l.names, ", "), s.elite and "Elite " or "", ai and ai.name or s.card, s.init)
        if s.pilotNumber and s.pilotNumber ~= "" and not s.noCard then text = text .. " (pilot card " .. s.pilotNumber .. ")" end
        if s.shields then text = text .. string.format(", +%d shields", s.shields) end
        local names = {}
        for _, a in ipairs(s.abilities or {}) do names[#names + 1] = a.name end
        if #names > 0 then text = text .. ". " .. table.concat(names, "; ") end
        out[#out + 1] = text
    end
    return out
end

--- When a squad arrives, as the players should read it: "round 3", "at setup", or "when the rules say".
function MissionPlan.arrivalText(arrival)
    if arrival == "setup" then return "at setup" end
    if arrival == "special" then return "when the special rules say" end
    return "round " .. tostring(arrival)
end

function MissionPlan.territoryText(mission)
    return capital(mission.territory) .. " territory, " .. mission.turnLimit .. " turns"
end

return MissionPlan

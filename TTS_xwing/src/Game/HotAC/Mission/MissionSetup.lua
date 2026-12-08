--[[
    HOTAC mission setup on the table: the "HOTAC Mission" panel's Set up mission,
    Reinforcements and Clear mission.

    Set up mission works the mission out with MissionPlan (the xwing-hotac play engine's
    rules, ported), then puts it on the table: its obstacles range 1 apart, its
    emplacements, tokens and allied ships, and the Imperial squads that start on the
    board, each in formation at the approach vector it rolled, as AI ships. The squads
    that arrive later stay in the plan (drawn at setup, as the Campaign Book has it) until
    a Reinforcements button brings them in.

    Ships are spawned by the Data Pad's spawn list and the mod's Spawner, at a staging
    spot off the board (north for the Empire, south for allies, where their pilot cards
    and dials stay), then moved into place. The plan is saved with the game.

    Global requires this and calls MissionSetup.init once; the panel's buttons call the
    HotacMission_* globals defined here. Long work runs as a coroutine, a step a frame.
]]

local MissionPlan = require("Game.HotAC.Mission.MissionPlan")
local Geometry = require("Game.HotAC.Mission.Geometry")
local Board = require("Game.HotAC.Mission.Board")
local Pieces = require("Game.HotAC.Mission.Pieces")
local Squads = require("Game.HotAC.Mission.Squads")
local ObstaclesBag = require("Game.HotAC.ObstaclesBag")

local MissionSetup = {}

MissionSetup.TAG = "HotacMission"
MissionSetup.DATAPAD_GUID = "a4dbbf"
MissionSetup.OBSTACLES_BAG_GUID = "203cb8"
MissionSetup.FORMAT = "2.0-legacy"
--- Rays cast across a cloud each way to find its outline
MissionSetup.PROBE_GRID = 24
--- Frames to wait for a squad to spawn before giving up on it
MissionSetup.SPAWN_TIMEOUT = 60 * 60
--- Where spawned squads' pilot cards and dials go: the Empire's in rows north of the board, allies'
--- south of it. x runs from `x` to `maxX`; a new row starts `rowStep` further out.
MissionSetup.STAGING = {
    imperial = { x = -44, maxX = 34, z = 46, rowStep = 12, rotY = 180 },
    ally = { x = -12, maxX = 6, z = -34, rowStep = -6, rotY = 0 },
}
--- Where clouds are put down to measure, just north of the board
MissionSetup.MEASURE_AT = { x = -3, y = 1.5, z = 26 }
MissionSetup.BASE_MM = { small = 40, medium = 60, large = 80, huge = 80 }

local COLOR = { info = { 0.85, 0.85, 0.85 }, title = { 1, 0.8, 0.3 }, imperial = { 1, 0.45, 0.4 }, ally = { 0.55, 0.8, 1 }, warn = { 1, 0.6, 0.2 } }

local deps = {}
local data = nil

local state = {
    choice = { mission = nil, players = 0, init = 0 },
    plan = nil,     -- the MissionPlan, once a mission is set up
    layout = nil,   -- { obstacles = {...}, pieces = {...} } as placed (engine frame)
    staging = {},   -- next staging spot per side { x, z }
    busy = false,
}

--- The mission data (generated from the xwing-hotac engine), loaded the first time it's needed.
function MissionSetup.data()
    if data == nil then data = require("Game.HotAC.Mission.MissionData") end
    return data
end

local function say(text, color)
    printToAll(text, color or COLOR.info)
end

-- Running long work a step a frame

local function waitFrames(n)
    for _ = 1, n or 1 do coroutine.yield() end
end

--- Waits (yielding) until cond() holds; false if `frames` pass first.
local function waitUntil(cond, frames)
    local n = 0
    while not cond() do
        n = n + 1
        if frames and n > frames then return false end
        coroutine.yield()
    end
    return true
end

local refreshUI

--- Runs fn as a coroutine, a step a frame, unless something else is running.
local function run(what, fn)
    if state.busy then
        say("HOTAC: still busy with " .. state.busy .. ", try again in a moment.", COLOR.warn)
        return false
    end
    state.busy = what
    local co = coroutine.create(fn)
    local function step()
        local ok, err = coroutine.resume(co)
        if not ok then
            state.busy = false
            say("HOTAC: " .. what .. " failed: " .. tostring(err), COLOR.warn)
            refreshUI()
            return
        end
        if coroutine.status(co) == "dead" then
            state.busy = false
            refreshUI()
            return
        end
        Wait.frames(step, 1)
    end
    step()
    return true
end

-- Finding things on the table

local function findByName(name, isBag)
    for _, obj in ipairs(getAllObjects()) do
        if obj.getName() == name and (not isBag or obj.type == "Bag" or obj.tag == "Bag") then return obj end
    end
    return nil
end

local function dataPad()
    return getObjectFromGUID(MissionSetup.DATAPAD_GUID) or findByName("DataPad")
end

--- The saved-object tables of a bag's contents
local function contentsOf(bag)
    if bag == nil then return {} end
    return (bag.getData() or {}).ContainedObjects or {}
end

local function obstaclesBagContents()
    local bag = getObjectFromGUID(MissionSetup.OBSTACLES_BAG_GUID) or findByName("Obstacles", true)
    return contentsOf(bag)
end

--- The HOTAC Obstacles bag's contents: the bag on the table, else the copy the mod carries.
local function hotacContents()
    local bag = ObstaclesBag.find()
    if bag ~= nil then return contentsOf(bag) end
    local ok, d = pcall(ObstaclesBag.data)
    return ok and d and d.ContainedObjects or {}
end

local function pieceData(contents, name)
    for _, d in ipairs(contents) do
        if d.Nickname == name then return d end
    end
    return nil
end

--- The Rebel pilots' ships on the table: { name, init, guid }, in table order.
function MissionSetup.rebels()
    local out = {}
    for _, ship in ipairs(getObjectsWithTag("Ship")) do
        local d = ship.getTable("Data") or {}
        if d.Faction == "rebelalliance" and not ship.getVar("isAi") and not ship.hasTag(MissionSetup.TAG) then
            local ui = ship.getTable("UiData") or {}
            local init = tonumber(tostring(ui.init or ""):match("%d+")) or tonumber(d.initiative) or 2
            out[#out + 1] = { name = ship.getName(), init = init, guid = ship.getGUID() }
        end
    end
    return out
end

--- Players and Rebel Initiative for a setup: the panel's choices, or what the Rebel ships on the
--- table say ("Auto"). Returns players, rebelInit, rebels, how they were found (text).
function MissionSetup.force()
    local rebels = MissionSetup.rebels()
    local players, init = state.choice.players or 0, state.choice.init or 0
    local how = {}
    if players < 1 then
        players = math.max(1, math.min(6, #rebels))
        how[#how + 1] = #rebels > 0 and (#rebels .. " Rebel ship" .. (#rebels == 1 and "" or "s") .. " on the table")
            or "no Rebel ships on the table, so 1 player"
    end
    if init < 1 then
        if #rebels > 0 then
            local total = 0
            for _, r in ipairs(rebels) do total = total + r.init end
            init = math.floor(total / #rebels)
            how[#how + 1] = "average Initiative " .. init
        else
            init = 2
            how[#how + 1] = "Initiative 2"
        end
    end
    return players, math.max(1, math.min(6, init)), rebels, table.concat(how, ", ")
end

-- Putting pieces down

local function tagged(obj)
    if obj ~= nil then obj.addTag(MissionSetup.TAG) end
    return obj
end

--- 0 or 180: a piece's flip as it lies in its bag (kept, so it lies the same way up)
local function flip(r)
    local n = ((r or 0) % 360 + 360) % 360
    return (n > 90 and n < 270) and 180 or 0
end

--- Pieces put down on the board, left to settle there before they're locked
local settling = {}

--- Spawns a copy of a bag piece (its saved-object table) at a world position, turned to rotY. It
--- drops onto the board and is locked once it has settled (settleAndLock).
local function spawnPiece(d, pos, rotY, name, description)
    local t = d.Transform or {}
    local obj = spawnObjectData({ data = d, position = pos, rotation = { flip(t.rotX), rotY, flip(t.rotZ) } })
    tagged(obj)
    obj.setLock(false)
    settling[#settling + 1] = obj
    if name then obj.setName(name) end
    if description then obj.setDescription(description) end
    return obj
end

--- Waits for the pieces put down to come to rest (a few seconds at most), then locks them.
local function settleAndLock()
    local list = settling
    settling = {}
    waitFrames(5)
    waitUntil(function()
        for _, obj in ipairs(list) do
            if not obj.isDestroyed() and not obj.resting then return false end
        end
        return true
    end, 240)
    for _, obj in ipairs(list) do
        if not obj.isDestroyed() then obj.setLock(true) end
    end
end

--- A plain marker (a thin tinted block) for a piece the bags have no art for.
local function spawnMarker(name, x, y, h, sizeMm, description, color)
    local s = sizeMm * Board.MM
    local obj = spawnObject({
        type = "BlockSquare",
        position = Board.toWorld(x, y),
        rotation = { 0, Board.pieceRotY(h or 0), 0 },
        scale = { s, 0.1, s },
        sound = false,
    })
    tagged(obj)
    settling[#settling + 1] = obj
    obj.setName(name)
    obj.setColorTint(color or { 0.9, 0.75, 0.2 })
    if description then obj.setDescription(description) end
    return obj
end

local function statsText(p)
    local parts = {}
    if p.hull then parts[#parts + 1] = "Hull " .. p.hull end
    if p.shields and p.shields > 0 then parts[#parts + 1] = "Shields " .. p.shields end
    if p.agility then parts[#parts + 1] = "Agility " .. p.agility end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

--- How far a measured piece reaches from its pivot, as an outline in mm (engine frame, at
--- rotation 0): rays cast down across it. Nil if none of them hit it.
local function measureOutline(obj)
    local b = obj.getBounds()
    local size, centre = b.size, b.center
    if size.x <= 0 or size.z <= 0 then return nil end
    local N = MissionSetup.PROBE_GRID
    local sx, sz = size.x / N, size.z / N
    local x0, z0 = centre.x - size.x / 2 + sx / 2, centre.z - size.z / 2 + sz / 2
    local guid = obj.getGUID()
    local pos = obj.getPosition()
    local pts = {}
    for i = 0, N - 1 do
        for j = 0, N - 1 do
            local px, pz = x0 + i * sx, z0 + j * sz
            local hits = Physics.cast({
                origin = { px, centre.y + size.y + 5, pz },
                direction = { 0, -1, 0 },
                type = 1,
                max_distance = size.y + 10,
                debug = false,
            }) or {}
            for _, hit in ipairs(hits) do
                if hit.hit_object ~= nil and hit.hit_object.getGUID() == guid then
                    -- the whole cell the ray stands for, so the outline holds the piece
                    for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
                        local wx, wz = px + c[1] * sx / 2, pz + c[2] * sz / 2
                        pts[#pts + 1] = { x = (wx - pos.x) / Board.MM, y = -(wz - pos.z) / Board.MM }
                    end
                    break
                end
            end
        end
        coroutine.yield()
    end
    if #pts < 3 then return nil end
    local out = {}
    for i, p in ipairs(Geometry.convexHull(pts)) do out[i] = { p.x, p.y } end
    return out
end

-- Spawning ships

local function nextStaging(side, count)
    local s = MissionSetup.STAGING[side]
    local at = state.staging[side] or { x = s.x, z = s.z }
    local width = count * 3 + 1.5
    if at.x + width > s.maxX and at.x > s.x then at = { x = s.x, z = at.z + s.rowStep } end
    state.staging[side] = { x = at.x + width, z = at.z }
    return at
end

--- Applies the extra shields and hull a HOTAC ship has (the squad table's "+2 shields", Shield and
--- Hull Upgrade, the TIE Advanced v1's statcard hull) to its spawn list entry.
local function applyStats(pilot, spec)
    if spec.hull then pilot.Hull = spec.hull end
    if spec.shields then pilot.Shield = spec.shields end
    pilot.Shield = (pilot.Shield or 0) + (spec.extraShields or 0)
    pilot.Hull = (pilot.Hull or 0) + (spec.extraHull or 0)
end

--- Spawns ships through the Data Pad's spawn list and the Spawner, at a staging spot, then moves each
--- to its place. specs: { { xws, name, init, pose = { x, y, h } (engine frame), ... } }. Returns the
--- ships by name (missing ones left out). Runs in a coroutine.
local function spawnShips(specs, faction, side)
    if #specs == 0 then return {} end
    local pad = dataPad()
    if pad == nil then error("can't find the Data Pad to spawn ships with") end
    local idTable = { Pilots = {}, Upgrades = {}, Faction = faction, Format = MissionSetup.FORMAT }
    for i, s in ipairs(specs) do
        idTable.Pilots[i] = s.xws
        idTable.Upgrades[i] = {}
    end
    local list = pad.call("buildSpawnList", idTable)
    if type(list) ~= "table" or type(list.Pilots) ~= "table" then
        error("the Data Pad couldn't build a spawn list for " .. table.concat(idTable.Pilots, ", "))
    end
    local customization = {}
    for i, s in ipairs(specs) do
        local p = list.Pilots[i]
        customization[s.name] = (list.Customization or {})[p.name]
        p.name = s.name
        p.Data.name = s.name
        p.Data.initiative = s.init
        applyStats(p, s)
    end
    list.Customization = customization

    local at = nextStaging(side, #specs)
    local s = MissionSetup.STAGING[side]
    local anchor = spawnObject({
        type = "BlockSquare",
        position = { at.x, 1, at.z },
        rotation = { 0, s.rotY, 0 },
        scale = { 0.1, 0.1, 0.1 },
        sound = false,
    })
    anchor.setLock(true)
    local done, guids, failure = false, nil, nil
    list.spawnCard = anchor
    list.onComplete = function(g, err)
        done, guids, failure = true, g, err
    end
    deps.newSpawner(list)
    local finished = waitUntil(function() return done end, MissionSetup.SPAWN_TIMEOUT)
    anchor.destruct()
    if not finished then error("the squad took too long to spawn") end
    if guids == nil then error("the Spawner failed: " .. tostring(failure)) end

    -- everything it spawned is the mission's; the ships by name
    local ships, cards, spawned = {}, {}, {}
    for _, guid in ipairs(guids) do
        local obj = getObjectFromGUID(guid)
        if obj ~= nil then
            tagged(obj)
            spawned[#spawned + 1] = obj
            if obj.hasTag("Ship") then
                ships[obj.getName()] = obj
            elseif obj.type == "Card" then
                cards[obj.getName()] = obj
            end
        end
    end
    waitFrames(2)
    for _, spec in ipairs(specs) do
        local ship = ships[spec.name]
        if ship ~= nil then
            local from = ship.getPosition()
            local to = Board.toWorld(spec.pose.x, spec.pose.y, Board.Y + 0.1)
            local rot = { 0, Board.shipRotY(spec.pose.h), 0 }
            ship.setPosition(to)
            ship.setRotation(rot)
            -- the turret arc indicators the Spawner put down on the ship
            for _, obj in ipairs(spawned) do
                if obj ~= ship and tostring(obj.getName()):find("Arc Indicator", 1, true) then
                    local p = obj.getPosition()
                    if math.abs(p.x - from.x) < 0.6 and math.abs(p.z - from.z) < 0.6 then
                        obj.setPosition({ to[1], p.y - from.y + to[2], to[3] })
                        obj.setRotation(rot)
                    end
                end
            end
        else
            say("HOTAC: " .. spec.name .. " didn't spawn.", COLOR.warn)
        end
    end
    return ships, cards
end

--- Makes a ship an AI ship with its HOTAC orders (Global SetHotacAI where the AI has it).
local function enableAI(ship, config)
    if type(SetHotacAI) == "function" then
        SetHotacAI({ ship = ship, config = config })
        return
    end
    ship.setTable("HotacAI", config)
    if AIModule ~= nil then
        if config.behaviour == "strike" and config.objective then
            AIModule.EnableStrikeAI(ship, "strike " .. config.objective)
        else
            AIModule.EnableAI(ship, "ai")
        end
    end
end

local function hasAbility(ship, name)
    for _, a in ipairs(ship.abilities or {}) do
        if a.name == name then return true end
    end
    return false
end

--- The ships of a squad the plan has just deployed: spawned, put in formation and given their AI.
local function spawnSquad(deployed)
    local d = MissionSetup.data()
    local specs = {}
    for _, s in ipairs(deployed.ships) do
        specs[#specs + 1] = {
            xws = Pieces.IMPERIAL_PILOTS[s.card],
            name = s.name,
            init = s.init,
            pose = s.pose,
            extraShields = (s.shields or 0) + (hasAbility(s, "Shield Upgrade") and 1 or 0),
            extraHull = hasAbility(s, "Hull Upgrade") and 1 or 0,
            hull = Pieces.IMPERIAL_HULL[s.card],
        }
        if specs[#specs].xws == nil then error("no X-Wing pilot for the AI card " .. tostring(s.card)) end
    end
    local ships, cards = spawnShips(specs, "galacticempire", "imperial")
    local objectiveGUID = nil
    local objective = deployed.ships[1] and deployed.ships[1].objective
    if objective then
        -- the ship of that name (not its pilot card), else any piece
        for _, obj in ipairs(getObjectsWithTag("Ship")) do
            if obj.getName() == objective then objectiveGUID = obj.getGUID() end
        end
        if objectiveGUID == nil then
            local target = findByName(objective)
            objectiveGUID = target and target.getGUID() or nil
        end
    end
    for _, s in ipairs(deployed.ships) do
        local ship = ships[s.name]
        if ship ~= nil then
            local abilities = {}
            for _, a in ipairs(s.abilities or {}) do abilities[#abilities + 1] = a.name end
            enableAI(ship, {
                squad = s.squad,
                number = s.number,
                behaviour = s.behaviour,
                card = s.card,
                elite = s.elite,
                init = s.init,
                pilotCard = s.pilotNumber,
                abilities = abilities,
                formation = s.formation,
                vector = s.vector,
                fleeEdge = s.fleeEdge,
                objective = s.objective,
                objectiveGUID = objectiveGUID,
                hunting = s.hunting,
            })
            -- the HOTAC pilot card it drew, on its X-Wing pilot card
            local card = cards[s.name]
            if card ~= nil then
                local ai = Squads.newDeck(d).ai[s.card]
                local text = { string.format("HOTAC: %s%s, Initiative %d%s", s.elite and "Elite " or "", ai and ai.name or s.card,
                    s.init, (s.pilotNumber and s.pilotNumber ~= "" and not s.noCard) and (" (Imperial pilot card " .. s.pilotNumber .. ")") or "") }
                for _, a in ipairs(s.abilities or {}) do text[#text + 1] = a.name .. ": " .. a.text end
                card.setDescription(table.concat(text, "\n"))
            end
        end
    end
    local sq = MissionPlan.squad(state.plan, deployed.name)
    say(deployed.name .. " arrives at vector " .. deployed.vector .. ":", COLOR.imperial)
    for _, line in ipairs(MissionPlan.describeSquad(d, sq)) do say("  " .. line, COLOR.imperial) end
    if sq.hunting then say("  It hunts " .. sq.hunting .. ".", COLOR.imperial) end
end

-- What's on the board, for a squad arriving to keep clear of

local function occupiedNow()
    local out = {}
    for _, o in ipairs((state.layout or {}).obstacles or {}) do out[#out + 1] = o.poly end
    for _, p in ipairs((state.layout or {}).pieces or {}) do
        local f = MissionPlan.footprint(p)
        if f then out[#out + 1] = f end
    end
    for _, ship in ipairs(getObjectsWithTag("Ship")) do
        local x, y = Board.fromWorld(ship.getPosition())
        if x > -50 and x < Board.SIZE + 50 and y > -50 and y < Board.SIZE + 50 then
            local size = MissionSetup.BASE_MM[(ship.getTable("Data") or {}).Size or "small"] or 40
            out[#out + 1] = Geometry.square({ x = x, y = y, h = Board.shipHeading(ship.getRotation().y) }, size)
        end
    end
    return out
end

-- Setting up

--- The shapes obstacles are drawn from: the engine's asteroids and debris (this mod's own pieces), and
--- the clouds there are pieces for, with their saved-object tables.
local function obstacleShapes(d)
    local clouds = {}
    local hotac = hotacContents()
    for _, name in ipairs(Pieces.CLOUDS) do
        local pd = pieceData(hotac, name)
        if pd then clouds[#clouds + 1] = { name = name, data = pd } end
    end
    if #clouds == 0 then
        local core = obstaclesBagContents()
        for _, name in ipairs(Pieces.GAS_CLOUDS) do
            local pd = pieceData(core, name)
            if pd then clouds[#clouds + 1] = { name = name, data = pd } end
        end
    end
    for i, c in ipairs(clouds) do
        -- until it's measured, the engine's cloud of the same number stands in for it
        c.poly = d.shapes.gas[(i - 1) % #d.shapes.gas + 1].poly
    end
    return { asteroid = d.shapes.asteroid, debris = d.shapes.debris, gas = clouds }
end

local function placeObstacles(plan, d)
    local shapes = obstacleShapes(d)
    local kinds = MissionPlan.obstacleKinds(plan, d, shapes)
    if #kinds == 0 then return {} end
    -- clouds are put down to measure first; the layout uses what they really cover
    local outlines, cloudObjs = {}, {}
    local at = MissionSetup.MEASURE_AT
    for i, k in ipairs(kinds) do
        if k.kind == "gas" then
            local c = shapes.gas[k.shape]
            local obj = spawnPiece(c.data, { at.x, at.y, at.z }, 0, c.name)
            obj.setLock(true)
            -- an ion cloud is an obstacle (p32)
            obj.addTag("Obstacle")
            cloudObjs[i] = obj
            waitUntil(function() return not obj.spawning and not obj.loading_custom end, 600)
            waitFrames(3)
            outlines[i] = measureOutline(obj)
            if outlines[i] == nil then
                say("HOTAC: couldn't measure " .. c.name .. "; laying it out as the printed cloud.", COLOR.warn)
            end
            obj.setPosition({ at.x, -5, at.z })
        end
    end
    local placed = MissionPlan.layOutObstacles(plan, d, kinds, shapes, outlines, coroutine.yield)
    local core = obstaclesBagContents()
    local hotac = hotacContents()
    local used = {}
    for _, o in ipairs(placed) do
        used[o.index] = true
        local p = o.pose
        if o.kind == "gas" then
            local obj = cloudObjs[o.index]
            local r = obj.getRotation()
            obj.setPosition(Board.toWorld(p.x, p.y))
            obj.setRotation({ r.x, Board.pieceRotY(p.h), r.z })
            obj.setLock(false)
        elseif o.kind == "mine" then
            local pd = pieceData(hotac, Pieces.MINEFIELD)
            if pd then
                spawnPiece(pd, Board.toWorld(p.x, p.y), Board.pieceRotY(p.h), "Minefield").addTag("Obstacle")
            else
                spawnMarker("Minefield", p.x, p.y, 0, 80, "Minefield (p32)", { 0.8, 0.2, 0.2 }).addTag("Obstacle")
            end
        else
            local piece = Pieces.OBSTACLES[o.name]
            local pd = piece and pieceData(core, piece.name)
            if pd then
                -- the engine places an outline's centre; the piece goes by its mesh's pivot
                local dx, dy = Board.turn(piece.offset[1], piece.offset[2], p.h)
                spawnPiece(pd, Board.toWorld(p.x - dx, p.y - dy), Board.pieceRotY(p.h))
            else
                say("HOTAC: no " .. tostring(piece and piece.name or o.name) .. " in the Obstacles bag.", COLOR.warn)
            end
        end
    end
    for i, obj in pairs(cloudObjs) do
        if not used[i] then obj.destruct() end
    end
    if #placed < #kinds then
        say(string.format("HOTAC: %d of the %d obstacles wouldn't fit range 1 apart and were left out.", #kinds - #placed, #kinds), COLOR.warn)
    end
    local out = {}
    for _, o in ipairs(placed) do
        out[#out + 1] = { kind = o.kind, name = o.name, pose = o.pose, poly = o.poly, index = o.index }
    end
    return out
end

local function placePieces(plan, d, obstacles)
    local pieces = MissionPlan.pieces(plan, d, obstacles)
    local hotac = hotacContents()
    local allies, notes = {}, {}
    local markerOf = {}
    for _, p in ipairs(pieces) do
        if p.kind == "marker" then markerOf[p.id] = p end
    end
    local obstacleIds = {}
    for _, p in ipairs(pieces) do
        local pos = p.x and Board.toWorld(p.x, p.y) or nil
        if p.kind == "emplacement" then
            local pd = pieceData(hotac, Pieces.EMPLACEMENTS[p.type] or "")
            local desc = statsText(p)
            if pd then
                spawnPiece(pd, pos, Board.pieceRotY(p.h or 0), p.name, desc)
            else
                spawnMarker(p.name, p.x, p.y, p.h, 40, desc, { 0.6, 0.6, 0.65 })
            end
        elseif p.kind == "token" or p.kind == "minefield" then
            local name = p.kind == "token" and Pieces.TRACKING_TOKEN or Pieces.MINEFIELD
            local pd = pieceData(hotac, name)
            if pd then
                local obj = spawnPiece(pd, pos, 0, p.name)
                if p.kind == "minefield" then obj.addTag("Obstacle") end
            else
                spawnMarker(p.name, p.x, p.y, 0, p.kind == "minefield" and 80 or 25, nil, { 0.8, 0.2, 0.2 })
            end
        elseif p.kind == "obstacle" then
            -- a piece that is an obstacle only (Nobody Home's crippled shuttle)
            obstacleIds[p.id] = true
            local b = Geometry.box(p.poly)
            local c = Geometry.centroid(p.poly)
            local m = markerOf[p.id]
            local name = m and ((m.label and (m.label .. ": ") or "") .. (m.title or p.id)) or p.id
            spawnMarker(name, c.x, c.y, 0, math.max(b.x1 - b.x0, b.y1 - b.y0), "An obstacle.", { 0.5, 0.5, 0.5 }).addTag("Obstacle")
        elseif p.kind == "ally" then
            allies[#allies + 1] = p
        elseif p.kind ~= "marker" then
            notes[#notes + 1] = tostring(p.name or p.kind)
        end
    end
    for _, p in ipairs(pieces) do
        if p.kind == "marker" and not obstacleIds[p.id] then
            local size = p.r and 2 * p.r or Pieces.MARKER_MM[p.markerKind] or 30
            spawnMarker((p.label and p.title and p.label ~= p.title) and (p.label .. ": " .. p.title) or (p.title or p.label or p.id),
                p.x, p.y, 0, size, nil, { 0.9, 0.75, 0.2 })
        end
    end
    if #notes > 0 then say("HOTAC: not placed (no piece for them): " .. table.concat(notes, ", "), COLOR.warn) end
    -- allied ships, flown by the players
    local specs = {}
    for _, p in ipairs(allies) do
        local xws = Pieces.ALLY_PILOTS[p.ship]
        if xws then
            specs[#specs + 1] = { xws = xws, name = p.name, init = p.init or 1, pose = { x = p.x, y = p.y, h = p.h or 0 }, hull = p.hull, shields = p.shields }
        else
            say("HOTAC: no X-Wing pilot for the allied " .. tostring(p.ship) .. " " .. tostring(p.name) .. ".", COLOR.warn)
        end
    end
    local ships = spawnShips(specs, "rebelalliance", "ally")
    for _, p in ipairs(allies) do
        if ships[p.name] then
            say(string.format("%s (%s) is yours to fly%s.", p.name, p.ship,
                p.placedByPlayers and "; set it up where the mission says (it's at the usual spot)" or ""), COLOR.ally)
        end
    end
    return pieces
end

local function edgesText(list)
    return table.concat(list, ", ")
end

local function announce(plan, d, how)
    local m = MissionPlan.missionById(d, plan.mission)
    say(string.format("HOTAC Mission: %s (Mission Pack p%d, %s)", m.name, m.page, m.arc or ""), COLOR.title)
    say(string.format("%s. %d player%s, Rebel Initiative %d%s.", MissionPlan.territoryText(m), plan.players,
        plan.players == 1 and "" or "s", plan.rebelInit, how ~= "" and (" (" .. how .. ")") or ""), COLOR.title)
    if m.briefing then say(m.briefing) end
    if m.setupHint then say("Setup: " .. m.setupHint, COLOR.ally) end
    if m.escapeEdges and #m.escapeEdges > 0 then say("Rebels may leave by the " .. edgesText(m.escapeEdges) .. " edge" .. (#m.escapeEdges == 1 and "" or "s") .. ".", COLOR.ally) end
    for _, o in ipairs(m.objectives or {}) do
        say(o.label .. ": " .. o.text, COLOR.ally)
    end
    for _, r in ipairs(m.specialRules or {}) do say("Special rule: " .. r) end
end

local function announceReinforcements(plan, d)
    local later = MissionPlan.reinforcements(plan, d)
    if #later == 0 then return end
    local parts = {}
    for _, r in ipairs(later) do
        parts[#parts + 1] = string.format("%s %s (vector %s)", r.name, MissionPlan.arrivalText(r.arrival),
            #r.vectors == 1 and r.vectors[1] or (table.concat(r.vectors, "/") .. ", rolled when it arrives"))
    end
    say("Reinforcements to come: " .. table.concat(parts, "; ") .. ". Use the HOTAC Mission panel's Reinforcements to bring them in.", COLOR.imperial)
end

--- Removes everything a mission put on the table.
local function clearTable()
    for _, obj in ipairs(getObjectsWithTag(MissionSetup.TAG)) do obj.destruct() end
    state.staging = {}
end

function MissionSetup.setUp(missionId)
    local d = MissionSetup.data()
    missionId = missionId or state.choice.mission or d.missions[1].id
    return run("setting up the mission", function()
        if state.plan ~= nil then
            say("HOTAC: clearing the last mission first.")
            clearTable()
            waitFrames(2)
        end
        state.plan, state.layout = nil, nil
        local players, rebelInit, rebels, how = MissionSetup.force()
        local plan = MissionPlan.new(d, missionId, {
            players = players,
            rebelInit = rebelInit,
            seed = deps.seed(),
            rebels = rebels,
        })
        state.plan = plan
        state.layout = { obstacles = {}, pieces = {} }
        announce(plan, d, how)
        state.layout.obstacles = placeObstacles(plan, d)
        state.layout.pieces = placePieces(plan, d, state.layout.obstacles)
        settleAndLock()
        for _, name in ipairs(MissionPlan.firstWave(plan, d)) do
            local deployed = MissionPlan.deploy(plan, d, name, occupiedNow())
            if deployed then spawnSquad(deployed) end
        end
        announceReinforcements(plan, d)
        refreshUI()
    end)
end

--- Brings in one squad (by name), or all the squads due soonest (the next round any is due).
function MissionSetup.reinforce(name)
    local d = MissionSetup.data()
    if state.plan == nil then
        say("HOTAC: set up a mission first.", COLOR.warn)
        return false
    end
    local later = MissionPlan.reinforcements(state.plan, d)
    local names = {}
    if name then
        names = { name }
    elseif #later > 0 then
        local due = later[1].arrival
        for _, r in ipairs(later) do
            if r.arrival == due then names[#names + 1] = r.name end
        end
    end
    if #names == 0 then
        say("HOTAC: no reinforcements left to come.", COLOR.warn)
        return false
    end
    return run("bringing in reinforcements", function()
        for _, n in ipairs(names) do
            local deployed = MissionPlan.deploy(state.plan, d, n, occupiedNow())
            if deployed then spawnSquad(deployed) end
        end
        announceReinforcements(state.plan, d)
    end)
end

function MissionSetup.clear()
    if state.busy then
        say("HOTAC: still busy with " .. state.busy .. ".", COLOR.warn)
        return false
    end
    clearTable()
    state.plan, state.layout = nil, nil
    say("HOTAC: mission cleared.")
    refreshUI()
    return true
end

function MissionSetup.state() return state end

-- The panel

local PANEL = "hotacMissionPanel"
local SQUAD_BUTTONS = 12

local function missionLabel(m)
    return string.format("%s (%s)", m.name, m.arc or ("p" .. m.page))
end

local function options(list, selected)
    local out = {}
    for _, text in ipairs(list) do
        local a = {}
        if text == selected then a.selected = "true" end
        out[#out + 1] = { tag = "Option", attributes = a, value = text }
    end
    return out
end

local function countOptions()
    return { "Auto", "1", "2", "3", "4", "5", "6" }
end

local function button(id, text, onClick, extra)
    local a = { id = id, onClick = onClick, minHeight = "34", fontSize = "15" }
    for k, v in pairs(extra or {}) do a[k] = v end
    return { tag = "Button", attributes = a, value = text }
end

local function text(id, value, extra)
    local a = { id = id, fontSize = "14", color = "#E0E0E0", alignment = "MiddleLeft" }
    for k, v in pairs(extra or {}) do a[k] = v end
    return { tag = "Text", attributes = a, value = value }
end

local function panelXml(active)
    local d = MissionSetup.data()
    local labels, selected = {}, nil
    for _, m in ipairs(d.missions) do
        labels[#labels + 1] = missionLabel(m)
        if m.id == state.choice.mission then selected = labels[#labels] end
    end
    local function countChoice(n) return (n or 0) > 0 and tostring(n) or "Auto" end
    local squads = {}
    for i = 1, SQUAD_BUTTONS do
        squads[#squads + 1] = button("hotacMissionSquad" .. i, "", "HotacMission_Squad", { active = "false", fontSize = "13", minHeight = "28" })
    end
    local children = {
        { tag = "HorizontalLayout", attributes = { minHeight = "34", childForceExpandWidth = "false" }, children = {
            text("hotacMissionTitle", "HOTAC Mission", { fontSize = "20", fontStyle = "Bold", color = "#FFD060", flexibleWidth = "1" }),
            button("hotacMissionClose", "X", "HotacMission_Toggle", { minWidth = "34", preferredWidth = "34" }),
        } },
        { tag = "Dropdown", attributes = { id = "hotacMissionChoice", onValueChanged = "HotacMission_Choose", minHeight = "34", fontSize = "15" },
            children = options(labels, selected) },
        { tag = "HorizontalLayout", attributes = { minHeight = "32", spacing = "6" }, children = {
            text("hotacMissionPlayersLabel", "Players"),
            { tag = "Dropdown", attributes = { id = "hotacMissionPlayers", onValueChanged = "HotacMission_Players", fontSize = "14" },
                children = options(countOptions(), countChoice(state.choice.players)) },
            text("hotacMissionInitLabel", "Rebel Init"),
            { tag = "Dropdown", attributes = { id = "hotacMissionInit", onValueChanged = "HotacMission_Init", fontSize = "14" },
                children = options(countOptions(), countChoice(state.choice.init)) },
        } },
        text("hotacMissionInfo", "", { minHeight = "54", fontSize = "13" }),
        { tag = "HorizontalLayout", attributes = { minHeight = "38", spacing = "6" }, children = {
            button("hotacMissionSetUp", "Set up mission", "HotacMission_SetUp"),
            button("hotacMissionClear", "Clear mission", "HotacMission_Clear"),
        } },
        button("hotacMissionNext", "Reinforcements", "HotacMission_Next", { minHeight = "38" }),
    }
    for _, b in ipairs(squads) do children[#children + 1] = b end
    return {
        tag = "Panel",
        attributes = {
            id = PANEL,
            active = active and "true" or "false",
            width = "380", height = "640",
            rectAlignment = "MiddleRight", offsetXY = "-20 0",
            color = "rgba(0.08,0.1,0.13,0.94)",
            allowDragging = "true", returnToOriginalPositionWhenReleased = "false",
        },
        children = {
            { tag = "VerticalLayout", attributes = { padding = "10 10 10 10", spacing = "6", childForceExpandHeight = "false" }, children = children },
        },
    }
end

local function panelBuilt()
    for _, el in ipairs(UI.getXmlTable() or {}) do
        if el.attributes and el.attributes.id == PANEL then return true end
    end
    return false
end

local function showPanel(show)
    if panelBuilt() then
        UI.setAttribute(PANEL, "active", show and "true" or "false")
        refreshUI()
        return
    end
    if not show then return end
    local xml = UI.getXmlTable() or {}
    table.insert(xml, panelXml(true))
    UI.setXmlTable(xml)
    Wait.condition(function() refreshUI() end, function() return not UI.loading end, 5)
end

--- The panel's texts and buttons, as things stand.
refreshUI = function()
    if not panelBuilt() then return end
    local d = MissionSetup.data()
    local info
    if state.busy then
        info = "Working: " .. state.busy .. "..."
    elseif state.plan then
        local m = MissionPlan.missionById(d, state.plan.mission)
        info = string.format("On the table: %s, %d players, Rebel Initiative %d.", m.name, state.plan.players, state.plan.rebelInit)
    else
        local players, init, _, how = MissionSetup.force()
        local m = MissionPlan.missionById(d, state.choice.mission or d.missions[1].id)
        info = string.format("%s: %s\nFor %d players, Rebel Initiative %d (%s).", m.name, m.summary or "", players, init, how ~= "" and how or "as chosen")
    end
    UI.setValue("hotacMissionInfo", info)
    local later = state.plan and MissionPlan.reinforcements(state.plan, d) or {}
    if #later > 0 then
        local due = later[1].arrival
        local names = {}
        for _, r in ipairs(later) do
            if r.arrival == due then names[#names + 1] = r.name end
        end
        UI.setValue("hotacMissionNext", "Reinforcements: " .. table.concat(names, ", ") .. " (" .. MissionPlan.arrivalText(due) .. ")")
        UI.setAttribute("hotacMissionNext", "interactable", "true")
    else
        UI.setValue("hotacMissionNext", state.plan and "No reinforcements left" or "Reinforcements")
        UI.setAttribute("hotacMissionNext", "interactable", "false")
    end
    for i = 1, SQUAD_BUTTONS do
        local r = later[i]
        local id = "hotacMissionSquad" .. i
        if r then
            UI.setValue(id, string.format("Bring in %s now (due %s)", r.name, MissionPlan.arrivalText(r.arrival)))
            UI.setAttribute(id, "active", "true")
        else
            UI.setAttribute(id, "active", "false")
        end
    end
end
MissionSetup.refreshUI = function() refreshUI() end

local function missionFromLabel(label)
    for _, m in ipairs(MissionSetup.data().missions) do
        if missionLabel(m) == label then return m.id end
    end
    return nil
end

local function countFrom(value)
    return tonumber(value) or 0
end

-- Globals for the panel's buttons (Global UI calls them as fn(player, value, id)) and the layout's
-- HOTAC MISSION button (Global.call("HotacMission_Toggle")).

local panelOpen = false

function HotacMission_Toggle()
    panelOpen = not (panelOpen and panelBuilt())
    showPanel(panelOpen)
end

function HotacMission_Choose(_, value)
    state.choice.mission = missionFromLabel(value) or state.choice.mission
    refreshUI()
end

function HotacMission_Players(_, value)
    state.choice.players = countFrom(value)
    refreshUI()
end

function HotacMission_Init(_, value)
    state.choice.init = countFrom(value)
    refreshUI()
end

function HotacMission_SetUp()
    MissionSetup.setUp(state.choice.mission)
end

function HotacMission_Clear()
    MissionSetup.clear()
end

function HotacMission_Next()
    MissionSetup.reinforce()
end

function HotacMission_Squad(_, _, id)
    local i = tonumber(tostring(id or ""):match("(%d+)$"))
    local later = state.plan and MissionPlan.reinforcements(state.plan, MissionSetup.data()) or {}
    if i and later[i] then MissionSetup.reinforce(later[i].name) end
end

-- Saving

function MissionSetup.save()
    return {
        choice = state.choice,
        plan = state.plan,
        layout = state.layout,
        staging = state.staging,
    }
end

function MissionSetup.restore(saved)
    state.choice = saved.choice or state.choice
    state.plan = saved.plan
    state.layout = saved.layout
    state.staging = saved.staging or {}
    if state.plan then state.plan.deployed = state.plan.deployed or {} end
end

--- Hooks into Global: deps.newSpawner (Spawner.newSpawner), deps.saveManager (to save the plan with
--- the game), deps.seed (optional: the random seed for a new mission).
function MissionSetup.init(d)
    deps = d or {}
    deps.seed = deps.seed or function() return os.time() end
    if deps.saveManager then
        deps.saveManager.Register("HotacMission", MissionSetup.save, MissionSetup.restore)
    end
end

return MissionSetup

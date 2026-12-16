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
    spot off the board (north for the Empire, south for allies), then moved into place
    and locked. Imperial AI ships get no X-Wing pilot card or dial: the first ship of each
    type to arrive puts that type's AI sheet out north of the board instead, with the HOTAC
    Imperial Pilot card the type flies this mission (one for the whole mission, drawn at
    random from the deck in Shaun Tiernan's HotAC bag) face up under it. Allied ships,
    flown by the players, keep theirs. The plan is saved with the game.

    In the missions with a draw bag of number tokens (MissionDraws), the pieces the players
    scan or disable get right-click items that draw from it and carry out what the number
    means: a Prototype TIE Defender's come from its own menu (Ship/CompositeBase.lua asks
    HotacMission_ShipMenu), the tokens' and emplacements' are added here.

    Global requires this and calls MissionSetup.init once; the panel's buttons call the
    HotacMission_* globals defined here. Long work runs as a coroutine, a step a frame.
]]

local MissionPlan = require("Game.HotAC.Mission.MissionPlan")
local MissionDraws = require("Game.HotAC.Mission.MissionDraws")
local Geometry = require("Game.HotAC.Mission.Geometry")
local Board = require("Game.HotAC.Mission.Board")
local Pieces = require("Game.HotAC.Mission.Pieces")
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
--- Ships are dropped onto the mat (its top is at y = 1) from this height, unlocked, and locked in place
--- once they have come to rest on it, or after SHIP_SETTLE_TIMEOUT frames at most. A height a ship
--- seems to have come to rest at below SHIP_REST_MIN_Y (fallen through the mat) isn't believed.
MissionSetup.SHIP_DROP_Y = Board.Y
MissionSetup.SHIP_SETTLE_TIMEOUT = 60 * 4
MissionSetup.SHIP_REST_MIN_Y = 0.9
--- Frames to wait for the clouds' meshes to load before measuring them anyway
MissionSetup.CLOUD_LOAD_TIMEOUT = 60 * 10
--- Where squads are spawned (and allies' pilot cards and dials stay): the Empire's in rows north of the board, allies'
--- south of it. x runs from `x` to `maxX`; a new row starts `rowStep` further out.
MissionSetup.STAGING = {
    imperial = { x = 2, maxX = 34, z = 54, rowStep = 12, rotY = 180 },
    ally = { x = -12, maxX = 6, z = -34, rowStep = -6, rotY = 0 },
}
--- Where clouds are put down to measure, just north of the board
MissionSetup.MEASURE_AT = { x = -3, y = 1.5, z = 26 }
MissionSetup.BASE_MM = { small = 40, medium = 60, large = 80, huge = 80 }
--- The Imperial AI sheets: the bag they come from, and where they're put out (a row north of the board)
MissionSetup.AI_SHEETS_BAG_GUID = "0c4ffb"
MissionSetup.AI_SHEETS_BAG_NAME = "Imperial AI Sheets"
MissionSetup.AI_SHEET_URL = "https://raw.githubusercontent.com/JohnnyCheese/TTS_X-Wing2.0/master/assets/Items/aisheets/"
MissionSetup.SHEETS_AT = { x = -38, z = 37, step = 9, rotY = 180, scale = 3 }
--- Where the Imperial Pilot card a ship type flies is put out: face up under its AI sheet (at the sheet's x),
--- between the sheets and the Turn Tracker
MissionSetup.PILOT_CARD_AT = { z = 30.3, rotY = 180 }
--- The HOTAC Mission Pack (a PDF in Shaun Tiernan's HotAC bag), opened at the mission's page, with a
--- second copy to its right at the next page (a mission takes two): the PDF (by its URL), where it's
--- put out, and its page index for a printed page number (the PDF's first page is p1)
MissionSetup.MISSION_PACK = {
    url = "1018321498139708353",
    tag = "HotacMissionPack",
    nextTag = "HotacMissionPackNext",
    -- the second copy's centre is this many widths of the first to its right
    spacing = 1.2,
    -- and is put there again this often (seconds), this many times, while a new copy takes its size
    settleEvery = 0.25,
    settleTimes = 24,
    -- above the row of AI sheets (left of where squads are spawned)
    at = { x = -27, y = 1.5, z = 50 },
    rotY = 180,
    pageIndex = function(page) return page - 1 end,
}
--- Chat lines longer than this are split at spaces (TTS doesn't show very long lines well)
MissionSetup.CHAT_WIDTH = 90

local COLOR = { info = { 0.85, 0.85, 0.85 }, title = { 1, 0.8, 0.3 }, imperial = { 1, 0.45, 0.4 }, ally = { 0.55, 0.8, 1 }, warn = { 1, 0.6, 0.2 } }

local deps = {}
local data = nil

local state = {
    choice = { mission = nil, players = 0, init = 0 },
    plan = nil,     -- the MissionPlan, once a mission is set up
    layout = nil,   -- { obstacles = {...}, pieces = {...} } as placed (engine frame)
    staging = {},   -- next staging spot per side { x, z }
    sheets = {},    -- the AI sheets out on the table, by AI card (ship type)
    pilotCards = {}, -- the Imperial Pilot cards out on the table, by AI card (ship type)
    menus = {},     -- the pieces given right-click items for the mission's draws, by GUID
    busy = false,
}

--- The mission data (generated from the xwing-hotac engine), loaded the first time it's needed.
function MissionSetup.data()
    if data == nil then data = require("Game.HotAC.Mission.MissionData") end
    return data
end

--- The pieces of text between `sep` (a plain string), in order.
local function split(text, sep)
    local out, from = {}, 1
    while true do
        local at = text:find(sep, from, true)
        out[#out + 1] = text:sub(from, (at or 0) - 1)
        if not at then return out end
        from = at + #sep
    end
end

--- Splits text into lines of at most `width` characters, at spaces (and at its own line breaks). It uses
--- no patterns: TTS's Lua gives up on a pattern run over a long text ("pattern too complex").
function MissionSetup.wrap(text, width)
    local lines = {}
    for _, para in ipairs(split(tostring(text), "\n")) do
        -- a paragraph keeps its indent
        local indent = 0
        while para:sub(indent + 1, indent + 1) == " " do indent = indent + 1 end
        local line = para:sub(1, indent)
        local bare = true
        for _, word in ipairs(split(para:sub(indent + 1), " ")) do
            if word ~= "" then
                if bare then
                    line = line .. word
                    bare = false
                elseif #line + 1 + #word <= width then
                    line = line .. " " .. word
                else
                    lines[#lines + 1] = line
                    line = word
                end
            end
        end
        -- a word longer than a line is cut
        while #line > width do
            lines[#lines + 1] = line:sub(1, width)
            line = line:sub(width + 1)
        end
        lines[#lines + 1] = line
    end
    return lines
end

local function say(text, color)
    local lines = MissionSetup.wrap(text, MissionSetup.CHAT_WIDTH)
    for i, line in ipairs(lines) do
        -- the lines after the first indented, so a long message still reads as one
        if line ~= "" or i == 1 then printToAll((i > 1 and "    " or "") .. line, color or COLOR.info) end
    end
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

--- A yield for long sums (the obstacle layout): it gives the frame back only once it has run a while,
--- so the work goes as fast as it can without freezing the game.
local function spreadOut()
    local clock = os and os.clock
    local since = clock and clock() or 0
    return function()
        if clock and clock() - since < 0.012 then return end
        coroutine.yield()
        since = clock and clock() or 0
    end
end

--- Runs fn(...) (which mustn't yield) and returns what it returns; if it fails, fails with what it was
--- doing and where (an error inside a coroutine reaches TTS's chat without its line).
local function guarded(what, fn, ...)
    local args = { n = select("#", ...), ... }
    local trace = debug and debug.traceback
    local spread = table.unpack or unpack
    local results = { xpcall(function() return fn(spread(args, 1, args.n)) end,
        function(err)
            local where = trace and trace("", 2) or ""
            -- the first few lines say where
            local lines = {}
            for _, line in ipairs(split(tostring(where), "\n")) do
                local at = 1
                while line:sub(at, at) == " " or line:sub(at, at) == "\t" do at = at + 1 end
                line = line:sub(at)
                if #lines < 4 and line ~= "" and not line:find("traceback", 1, true) then lines[#lines + 1] = line end
            end
            return tostring(err) .. (#lines > 0 and (" [" .. table.concat(lines, " < ") .. "]") or "")
        end) }
    if not results[1] then error(what .. ": " .. tostring(results[2]), 0) end
    return results[2], results[3], results[4]
end

local refreshUI

--- What the work running now is doing, shown on the panel (and in a failure)
local function step(what)
    state.step = what
    if refreshUI then refreshUI() end
end

--- Runs fn as a coroutine, a step a frame, unless something else is running.
local function run(what, fn)
    if state.busy then
        say("HOTAC: still busy with " .. state.busy .. (state.step and (" (" .. state.step .. ")") or "") .. ", try again in a moment.", COLOR.warn)
        return false
    end
    state.busy, state.step = what, nil
    local co = coroutine.create(fn)
    local function resume()
        local ok, err = coroutine.resume(co)
        if not ok then
            say("HOTAC: " .. what .. " failed" .. (state.step and (" while " .. state.step) or "") .. ": " .. tostring(err), COLOR.warn)
            state.busy, state.step = false, nil
            refreshUI()
            return
        end
        if coroutine.status(co) == "dead" then
            state.busy, state.step = false, nil
            refreshUI()
            return
        end
        Wait.frames(resume, 1)
    end
    resume()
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
--- For a cloud edge (`flat`), the outline also carries `flat`, its flat side's outward normal: the
--- side of its bounds whose outermost row of cells is fullest (the models' flat sides lie along an
--- axis), found to a fraction of a millimetre so the side can go flush against the board's edge.
local function measureOutline(obj, flat)
    local b = obj.getBounds()
    local size, centre = b.size, b.center
    if size.x <= 0 or size.z <= 0 then return nil end
    local N = MissionSetup.PROBE_GRID
    local sx, sz = size.x / N, size.z / N
    local x0, z0 = centre.x - size.x / 2 + sx / 2, centre.z - size.z / 2 + sz / 2
    local guid = obj.getGUID()
    local pos = obj.getPosition()
    local function hitsAt(px, pz)
        local hits = Physics.cast({
            origin = { px, centre.y + size.y + 5, pz },
            direction = { 0, -1, 0 },
            type = 1,
            max_distance = size.y + 10,
            debug = false,
        }) or {}
        for _, hit in ipairs(hits) do
            if hit.hit_object ~= nil and hit.hit_object.getGUID() == guid then return true end
        end
        return false
    end
    local hit = {}
    local any = false
    for i = 0, N - 1 do
        hit[i] = {}
        for j = 0, N - 1 do
            hit[i][j] = hitsAt(x0 + i * sx, z0 + j * sz)
            any = any or hit[i][j]
        end
        coroutine.yield()
    end
    if not any then return nil end

    -- the flat side: { nx, nz } outward in the world, and the world coordinate it lies at along that
    local side = nil
    if flat then
        local best = -1
        -- each side of the bounds: its outermost row of cells with a hit in it, and how full it is
        for _, f in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
            for k = 0, N - 1 do
                local cells = {}
                for m = 0, N - 1 do
                    local i, j = nil, nil
                    if f[1] ~= 0 then
                        i, j = (f[1] < 0) and k or (N - 1 - k), m
                    else
                        i, j = m, (f[2] < 0) and k or (N - 1 - k)
                    end
                    if hit[i][j] then cells[#cells + 1] = { i = i, j = j } end
                end
                if #cells > 0 then
                    if #cells > best then best, side = #cells, { nx = f[1], nz = f[2], cells = cells } end
                    break
                end
            end
        end
        -- how far out the side reaches, from a few of those cells: the furthest found
        local step = side.nx ~= 0 and sx or sz
        local far = -math.huge
        local cells = side.cells
        for _, c in ipairs({ cells[math.max(1, math.floor(#cells / 4))], cells[math.ceil(#cells / 2)], cells[math.max(1, math.ceil(3 * #cells / 4))] }) do
            local cx, cz = x0 + c.i * sx, z0 + c.j * sz
            local lo, hi = 0, step
            for _ = 1, 14 do
                local mid = (lo + hi) / 2
                if hitsAt(cx + side.nx * mid, cz + side.nz * mid) then lo = mid else hi = mid end
            end
            far = math.max(far, (cx * side.nx + cz * side.nz) + lo)
        end
        side.at = far
        side.row = {}
        for _, c in ipairs(cells) do side.row[c.i .. "," .. c.j] = true end
    end

    local pts = {}
    for i = 0, N - 1 do
        for j = 0, N - 1 do
            if hit[i][j] then
                local px, pz = x0 + i * sx, z0 + j * sz
                -- the whole cell the ray stands for, so the outline holds the piece
                for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
                    local wx, wz = px + c[1] * sx / 2, pz + c[2] * sz / 2
                    if side then
                        -- the flat side exactly where it was found
                        local along = wx * side.nx + wz * side.nz
                        local outer = side.row[i .. "," .. j] and (c[1] * side.nx + c[2] * side.nz) > 0
                        if along > side.at or outer then
                            wx, wz = wx + side.nx * (side.at - along), wz + side.nz * (side.at - along)
                        end
                    end
                    pts[#pts + 1] = { x = (wx - pos.x) / Board.MM, y = -(wz - pos.z) / Board.MM }
                end
            end
        end
    end
    if #pts < 3 then return nil end
    local out = {}
    for i, p in ipairs(Geometry.convexHull(pts)) do out[i] = { p.x, p.y } end
    -- engine frame: x east, y south
    if side then out.flat = { x = side.nx, y = -side.nz } end
    return out
end
MissionSetup.measureOutline = measureOutline

-- Spawning ships

local function nextStaging(side, count)
    local s = MissionSetup.STAGING[side]
    local at = state.staging[side] or { x = s.x, z = s.z }
    local width = count * 3 + 1.5
    if at.x + width > s.maxX and at.x > s.x then
        -- the next row, back to the first after the last (what's left there is small: tokens)
        local z = at.z + s.rowStep
        if math.abs(z - s.z) >= math.abs(s.rowStep) * (s.rows or 2) then z = s.z end
        at = { x = s.x, z = z }
    end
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

--- The name a spawned ship base goes by: the spawn list's (its Data or UiData), or its own.
local function shipName(obj)
    local data = obj.getTable("Data") or {}
    local ui = obj.getTable("UiData") or {}
    local name = obj.getName()
    if name ~= nil and name ~= "" then return name end
    return data.name or ui.name
end

--- Spawns ships through the Data Pad's spawn list and the Spawner, at a staging spot, then moves each
--- to its place and locks it. specs: { { xws, name, init, pose = { x, y, h } (engine frame), ... } }.
--- ai: AI ships, spawned with no pilot card or dial. Returns the ships by name (missing ones left
--- out). Runs in a coroutine.
local function spawnShips(specs, faction, side, ai)
    if #specs == 0 then return {} end
    local pad = dataPad()
    if pad == nil then error("can't find the Data Pad to spawn ships with") end
    -- AI ships get no colour marks on their bases (their names tell them apart)
    local idTable = { Pilots = {}, Upgrades = {}, Faction = faction, Format = MissionSetup.FORMAT, NoColorMarks = ai == true }
    for i, s in ipairs(specs) do
        idTable.Pilots[i] = s.xws
        idTable.Upgrades[i] = {}
    end
    local list = guarded("building the spawn list for " .. table.concat(idTable.Pilots, ", "), pad.call, "buildSpawnList", idTable)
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
        if ai then
            p.noCard = true
            p.noDial = true
        end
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
    -- the mission's, so clearing it takes it away if the squad never finishes
    tagged(anchor)
    local done, guids, failure = false, nil, nil
    list.spawnCard = anchor
    list.onComplete = function(g, err)
        done, guids, failure = true, g, err
    end
    guarded("starting the Spawner", deps.newSpawner, list)
    local finished = waitUntil(function() return done end, MissionSetup.SPAWN_TIMEOUT)
    -- (left for the Spawner, which may still be using it, if it never finished)
    if not finished then error("the squad took too long to spawn") end
    anchor.destruct()
    if guids == nil then error("the Spawner failed: " .. tostring(failure)) end

    -- everything it spawned is the mission's; the ships by name (the Spawner spawns them in the
    -- list's order, so a ship whose name hasn't come through yet goes by its place in it)
    local ships, spawned, inOrder = {}, {}, {}
    for _, guid in ipairs(guids) do
        local obj = getObjectFromGUID(guid)
        if obj ~= nil then
            tagged(obj)
            spawned[#spawned + 1] = obj
            if obj.hasTag("Ship") then inOrder[#inOrder + 1] = obj end
        end
    end
    local wanted = {}
    for _, spec in ipairs(specs) do wanted[spec.name] = true end
    for _, obj in ipairs(inOrder) do
        local name = shipName(obj)
        if name and wanted[name] and not ships[name] then ships[name] = obj end
    end
    if #inOrder == #specs then
        for i, spec in ipairs(specs) do
            if ships[spec.name] == nil then
                local taken = false
                for _, obj in pairs(ships) do
                    if obj == inOrder[i] then taken = true end
                end
                if not taken then ships[spec.name] = inOrder[i] end
            end
        end
    end
    waitFrames(2)
    -- Each ship is dropped, unlocked, just above its spot and left to come to rest on the mat, and only
    -- then put exactly in place and locked: locked where it was dropped, it would hang above the mat
    -- (and keep that height through every move, which keeps a ship's height).
    local placing = {}
    for _, spec in ipairs(specs) do
        local ship = ships[spec.name]
        if ship ~= nil then
            local to = Board.toWorld(spec.pose.x, spec.pose.y, MissionSetup.SHIP_DROP_Y)
            local rot = { 0, Board.shipRotY(spec.pose.h), 0 }
            local from = ship.getPosition()
            -- the turret arc indicators the Spawner put down on the ship: they go with it, held (locked)
            -- at the height they had over it until it has come to rest
            local arcs = {}
            for _, obj in ipairs(spawned) do
                if obj ~= ship and tostring(obj.getName()):find("Arc Indicator", 1, true) then
                    local at = obj.getPosition()
                    if math.abs(at.x - from.x) < 0.6 and math.abs(at.z - from.z) < 0.6 then
                        arcs[#arcs + 1] = { obj = obj, rise = at.y - from.y, locked = obj.getLock() }
                        obj.setLock(true)
                        obj.setPosition({ to[1], to[2] + at.y - from.y, to[3] })
                        obj.setRotation(rot)
                    end
                end
            end
            placing[#placing + 1] = { ship = ship, to = to, rot = rot, arcs = arcs }
            ship.setLock(false)
            ship.setPosition(to)
            ship.setRotation(rot)
        else
            say("HOTAC: " .. spec.name .. " didn't spawn.", COLOR.warn)
        end
    end
    if #placing == 0 then return ships end
    waitFrames(5)
    waitUntil(function()
        for _, p in ipairs(placing) do
            if not p.ship.isDestroyed() and not p.ship.resting then return false end
        end
        return true
    end, MissionSetup.SHIP_SETTLE_TIMEOUT)
    for _, p in ipairs(placing) do
        local ship = p.ship
        if not ship.isDestroyed() then
            -- at the height it came to rest at (kept within the drop, should it not have come to rest)
            local y = ship.getPosition().y
            if not (y >= MissionSetup.SHIP_REST_MIN_Y and y <= p.to[2]) then y = p.to[2] end
            local to = { p.to[1], y, p.to[3] }
            ship.setPosition(to)
            ship.setRotation(p.rot)
            ship.setLock(true)
            for _, a in ipairs(p.arcs) do
                if not a.obj.isDestroyed() then
                    a.obj.setPosition({ to[1], to[2] + a.rise, to[3] })
                    a.obj.setRotation(p.rot)
                    a.obj.setLock(a.locked)
                end
            end
        end
    end
    return ships
end

--- The saved-object table of the AI sheet for an AI card, from the Imperial AI Sheets bag (nil if the bag
--- isn't there or hasn't it).
local function sheetData(file)
    local bag = getObjectFromGUID(MissionSetup.AI_SHEETS_BAG_GUID) or findByName(MissionSetup.AI_SHEETS_BAG_NAME, true)
    for _, d in ipairs(contentsOf(bag)) do
        for _, deck in pairs(d.CustomDeck or {}) do
            if tostring(deck.FaceURL or ""):find("/" .. file .. ".JPG", 1, true) then return d end
        end
    end
    return nil
end

--- Puts out the AI sheet of each ship type in a squad that has none out yet, in a row north of the board.
local function showSheets(deployed)
    for _, s in ipairs(deployed.ships) do
        local file = Pieces.AI_SHEETS[s.card]
        local out = state.sheets[s.card]
        if file and not (out and getObjectFromGUID(out)) then
            local n = 0
            for _ in pairs(state.sheets) do n = n + 1 end
            local at = MissionSetup.SHEETS_AT
            local pos = { at.x + n * at.step, 1.05, at.z }
            local rot = { 0, at.rotY, 0 }
            local d = sheetData(file)
            local obj = nil
            if d then
                obj = spawnObjectData({ data = d, position = pos, rotation = rot })
            else
                local url = MissionSetup.AI_SHEET_URL .. file .. ".JPG"
                obj = spawnObject({ type = "CardCustom", position = pos, rotation = rot, scale = { at.scale, 1, at.scale }, sound = false })
                obj.setCustomObject({ face = url, back = url })
            end
            tagged(obj)
            local ai = nil
            for _, c in ipairs(MissionSetup.data().aiCards or {}) do
                if c.id == s.card then ai = c end
            end
            obj.setName("AI sheet: " .. (ai and ai.name or s.card))
            obj.setLock(true)
            state.sheets[s.card] = obj.getGUID()
        end
    end
end

--- The saved-object table of the Imperial Pilot deck (Pieces.IMPERIAL_PILOT_DECK): a deck on the table, else
--- one in a bag (Shaun Tiernan's HotAC bag has it). nil if there's none.
function MissionSetup.pilotDeckData()
    local back = Pieces.IMPERIAL_PILOT_DECK.back
    local function isDeck(d)
        if d.Name ~= "Deck" and d.Name ~= "DeckCustom" then return false end
        for _, cd in pairs(d.CustomDeck or {}) do
            if tostring(cd.BackURL or ""):find(back, 1, true) then return true end
        end
        return false
    end
    local function search(list)
        for _, d in ipairs(list or {}) do
            if isDeck(d) then return d end
            local found = search(d.ContainedObjects)
            if found then return found end
        end
        return nil
    end
    local bags = {}
    for _, obj in ipairs(getAllObjects()) do
        local kind = obj.type or obj.tag
        if kind == "Deck" then
            local d = obj.getData() or {}
            if isDeck(d) then return d end
        elseif kind == "Bag" or kind == "Infinite" then
            bags[#bags + 1] = obj
        end
    end
    -- the HotAC bags first: the deck is in one, and the other bags can be big to read
    local function hotac(bag) return tostring(bag.getName()):find("HotAC", 1, true) ~= nil end
    local ordered = {}
    for _, bag in ipairs(bags) do if hotac(bag) then ordered[#ordered + 1] = bag end end
    for _, bag in ipairs(bags) do if not hotac(bag) then ordered[#ordered + 1] = bag end end
    bags = ordered
    for _, bag in ipairs(bags) do
        local found = search((bag.getData() or {}).ContainedObjects)
        if found then return found end
    end
    return nil
end

--- The cards of Pieces.IMPERIAL_PILOT_DECK that the deck has (as MissionPlan.new takes them), or nil if
--- there's no deck.
function MissionSetup.tableCards()
    local deck = MissionSetup.pilotDeckData()
    if deck == nil then return nil end
    local has = {}
    for _, c in ipairs(deck.ContainedObjects or {}) do
        if c.CardID then has[c.CardID] = true end
    end
    local out = {}
    for _, c in ipairs(Pieces.IMPERIAL_PILOT_DECK.cards) do
        if has[c.id] then out[#out + 1] = c end
    end
    return out
end

--- What a card of the Imperial Pilot deck shows, for a copy put out on its own: its CustomDeck entry
--- ({ FaceURL, BackURL, ... }), or nil. TTS shows a card in a deck by the deck's entry for its CardID's
--- deck number (CardID // 100), so that comes first; the card's own entries are the fallback. In the save
--- a card's own key isn't its CardID's deck number (card 133900 carries 1330), and TTS can hand
--- CustomDeck's keys to Lua as numbers or as strings, so both are tried.
function MissionSetup.pilotCardFace(deck, cardData)
    local id = tonumber(cardData.CardID)
    local key = id and math.floor(id / 100)
    local function usable(face)
        return type(face) == "table" and type(face.FaceURL) == "string" and face.FaceURL ~= "" and face or nil
    end
    local function entry(custom)
        if type(custom) ~= "table" or key == nil then return nil end
        return usable(custom[key]) or usable(custom[tostring(key)])
    end
    local face = entry(deck and deck.CustomDeck) or entry(cardData.CustomDeck)
    if face == nil and type(cardData.CustomDeck) == "table" then
        for _, f in pairs(cardData.CustomDeck) do face = face or usable(f) end
    end
    return face
end

--- Puts out the Imperial Pilot card of each ship type in a squad that flies one from the deck and hasn't it
--- out yet: a new card with that card's face, face up under that type's AI sheet. (A new card, not a copy of
--- the deck's card data: in the save, each card's own CustomDeck entry has its picture under the wrong key,
--- and TTS looks the picture up by CardID // 100, so a copy came out blank.)
local function showPilotCards(deployed)
    local deck = nil
    local d = MissionSetup.data()
    for _, s in ipairs(deployed.ships) do
        local out = state.pilotCards[s.card]
        if s.pilotCardId and not s.noCard and not (out and getObjectFromGUID(out)) then
            deck = deck or MissionSetup.pilotDeckData()
            if deck == nil then
                say("HOTAC: the Imperial Pilot deck isn't on the table or in a bag, so its cards can't be put out.", COLOR.warn)
                return
            end
            local cardData = nil
            for _, c in ipairs(deck.ContainedObjects or {}) do
                if tonumber(c.CardID) == tonumber(s.pilotCardId) then cardData = c end
            end
            local face = cardData and MissionSetup.pilotCardFace(deck, cardData)
            local ai = nil
            for _, c in ipairs(d.aiCards or {}) do
                if c.id == s.card then ai = c end
            end
            local name = ai and ai.name or s.card
            if face == nil then
                say("HOTAC: can't find the picture of the " .. name .. "'s Imperial Pilot card (" .. tostring(s.pilotCardId) .. ") in the deck.", COLOR.warn)
            else
                local sheet = state.sheets[s.card] and getObjectFromGUID(state.sheets[s.card])
                local x = sheet and sheet.getPosition().x or MissionSetup.SHEETS_AT.x
                local at = MissionSetup.PILOT_CARD_AT
                local t = cardData.Transform or {}
                local obj = spawnObject({
                    type = "CardCustom",
                    position = { x, 1.05, at.z },
                    rotation = { 0, at.rotY, 0 },
                    scale = { t.scaleX or 1, t.scaleY or 1, t.scaleZ or 1 },
                    sound = false,
                })
                obj.setCustomObject({ face = face.FaceURL, back = face.BackURL or face.FaceURL })
                tagged(obj)
                obj.setName(name .. " pilot card")
                obj.setDescription("Every " .. name .. " flies this card this mission.")
                obj.setGMNotes("HOTAC Imperial Pilot card " .. tostring(s.pilotCardId))
                obj.setLock(true)
                state.pilotCards[s.card] = obj.getGUID()
            end
        end
    end
end

--- Makes a ship an AI ship with its HOTAC orders (Global SetHotacAI where the AI has it).
local function enableAI(ship, config)
    if type(SetHotacAI) == "function" then
        SetHotacAI({ ship = ship, config = config })
    else
        ship.setTable("HotacAI", config)
        if AIModule ~= nil then
            if config.behaviour == "strike" and config.objective then
                AIModule.EnableStrikeAI(ship, "strike " .. config.objective)
            else
                AIModule.EnableAI(ship, "ai")
            end
        end
    end
    -- No dial is placed to finish its setup, so finish it here (as the squadron tool does): the
    -- ship's own menu, which it rebuilds when it loads, has the AI items only once it's set up.
    ship.setVar("finished_setup", true)
    if ship.getVar("initContextMenu") then ship.call("initContextMenu") end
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
    step("spawning " .. deployed.name)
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
    local ships = spawnShips(specs, "galacticempire", "imperial", true)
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
            guarded("giving " .. s.name .. " its AI", enableAI, ship, {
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
        end
    end
    guarded("putting out the AI sheets", showSheets, deployed)
    guarded("putting out the Imperial Pilot cards", showPilotCards, deployed)
    local sq = MissionPlan.squad(state.plan, deployed.name)
    if deployed.at then
        say(deployed.name .. " arrives at " .. deployed.vector .. ":", COLOR.imperial)
    else
        say(deployed.name .. " arrives at vector " .. deployed.vector .. ":", COLOR.imperial)
    end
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
        -- a cloud edge goes with its flat side against a side of the board
        -- (its flat side is found when it's measured, and goes against the mat's edge, a little in from
        -- the engine's board's)
        local edge = name:find("Edge", 1, true) ~= nil
        if pd then clouds[#clouds + 1] = { name = name, data = pd, edge = edge or nil, inset = edge and Board.MAT_INSET or nil } end
    end
    if #clouds == 0 then
        local core = obstaclesBagContents()
        for _, name in ipairs(Pieces.GAS_CLOUDS) do
            local pd = pieceData(core, name)
            if pd then clouds[#clouds + 1] = { name = name, data = pd } end
        end
    end
    -- until it's measured, one of the engine's clouds stands in for it: a cloud edge by one cut for an
    -- edge (and the heading its flat side faces), the rest by the others
    local engine = { [true] = {}, [false] = {} }
    for _, g in ipairs(d.shapes.gas) do table.insert(engine[g.edge ~= nil], g) end
    local used = { [true] = 0, [false] = 0 }
    for _, c in ipairs(clouds) do
        local isEdge = c.edge ~= nil
        local list = #engine[isEdge] > 0 and engine[isEdge] or d.shapes.gas
        used[isEdge] = used[isEdge] + 1
        local g = list[(used[isEdge] - 1) % #list + 1]
        c.poly = g.poly
        if isEdge and g.edge ~= nil then c.edge = g.edge end
    end
    return { asteroid = d.shapes.asteroid, debris = d.shapes.debris, gas = clouds }
end

local function placeObstacles(plan, d)
    local shapes = guarded("finding the obstacle pieces", obstacleShapes, d)
    local kinds = guarded("choosing the obstacles", MissionPlan.obstacleKinds, plan, d, shapes)
    if #kinds == 0 then return {} end
    -- clouds are put down to measure first; the layout uses what they really cover
    local outlines, cloudObjs = {}, {}
    local at = MissionSetup.MEASURE_AT
    local clouds = 0
    for i, k in ipairs(kinds) do
        if k.kind == "gas" then
            local c = shapes.gas[k.shape]
            -- below the table until it's measured
            local obj = spawnPiece(c.data, { at.x, -5, at.z }, 0, c.name)
            obj.setLock(true)
            -- an ion cloud is an obstacle (p32)
            obj.addTag("Obstacle")
            cloudObjs[i] = obj
            clouds = clouds + 1
        end
    end
    if clouds > 0 then
        step("measuring " .. clouds .. " cloud" .. (clouds == 1 and "" or "s"))
        -- all loading at once (their meshes come from the web), 10 seconds at most
        local loaded = waitUntil(function()
            for _, obj in pairs(cloudObjs) do
                if obj.spawning or obj.loading_custom then return false end
            end
            return true
        end, MissionSetup.CLOUD_LOAD_TIMEOUT)
        if not loaded then say("HOTAC: the clouds' meshes are slow to load; measuring them as they are.", COLOR.warn) end
        waitFrames(3)
        for i, obj in pairs(cloudObjs) do
            obj.setPosition({ at.x, at.y, at.z })
            waitFrames(1)
            outlines[i] = measureOutline(obj, kinds[i].edge)
            if outlines[i] == nil then
                say("HOTAC: couldn't measure " .. obj.getName() .. "; laying it out as the printed cloud.", COLOR.warn)
            end
            obj.setPosition({ at.x, -5, at.z })
        end
    end
    step("laying out " .. #kinds .. " obstacles")
    local placed = MissionPlan.layOutObstacles(plan, d, kinds, shapes, outlines, spreadOut())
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

--- An emplacement or token (or minefield) of the mission, from the HOTAC Obstacles bag's contents, else
--- a plain marker. Emplacements and tokens remember the name they were put down with (their memo), which
--- the mission's draws know them by.
local function placePiece(p, hotac)
    local pos = Board.toWorld(p.x, p.y)
    local obj = nil
    if p.kind == "emplacement" then
        local pd = pieceData(hotac, Pieces.EMPLACEMENTS[p.type] or "")
        local desc = statsText(p)
        if pd then
            obj = spawnPiece(pd, pos, Board.pieceRotY(p.h or 0), p.name, desc)
        else
            obj = spawnMarker(p.name, p.x, p.y, p.h, 40, desc, { 0.6, 0.6, 0.65 })
        end
    else
        local name = p.kind == "token" and (Pieces.TOKENS[p.token or "tracking"] or Pieces.TRACKING_TOKEN) or Pieces.MINEFIELD
        local pd = pieceData(hotac, name)
        if pd then
            obj = spawnPiece(pd, pos, 0, p.name)
            if p.kind == "minefield" then obj.addTag("Obstacle") end
        else
            obj = spawnMarker(p.name, p.x, p.y, 0, p.kind == "minefield" and 80 or 25, nil, { 0.8, 0.2, 0.2 })
        end
    end
    if p.kind ~= "minefield" then obj.memo = p.name end
    return obj
end

local function placePieces(plan, d, obstacles)
    local pieces = guarded("working out the mission's pieces", MissionPlan.pieces, plan, d, obstacles)
    local hotac = hotacContents()
    local allies, notes = {}, {}
    local markerOf = {}
    for _, p in ipairs(pieces) do
        if p.kind == "marker" then markerOf[p.id] = p end
    end
    local obstacleIds = {}
    for _, p in ipairs(pieces) do
        if p.kind == "emplacement" or p.kind == "token" or p.kind == "minefield" then
            placePiece(p, hotac)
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
    spawnShips(specs, "rebelalliance", "ally")
    return pieces
end

local function announce(plan, d, how)
    local m = MissionPlan.missionById(d, plan.mission)
    say(string.format("HOTAC Mission: %s (Mission Pack p%d, %s)", m.name, m.page, m.arc or ""), COLOR.title)
    say(string.format("%s. %d player%s, Rebel Initiative %d%s.", MissionPlan.territoryText(m), plan.players,
        plan.players == 1 and "" or "s", plan.rebelInit, how ~= "" and (" (" .. how .. ")") or ""), COLOR.title)
    -- the setup, objectives and special rules are read in the Mission Pack
end

--- "Reinforcements arrive at rounds 2, 4, 8." for the squads still to come (nil if none are).
function MissionSetup.reinforcementsText(later)
    if #later == 0 then return nil end
    local rounds, seen, special = {}, {}, false
    for _, r in ipairs(later) do
        if type(r.arrival) == "number" then
            if not seen[r.arrival] then
                seen[r.arrival] = true
                rounds[#rounds + 1] = r.arrival
            end
        else
            special = true
        end
    end
    table.sort(rounds)
    local text = nil
    if #rounds > 0 then
        text = "Reinforcements arrive at round" .. (#rounds == 1 and " " or "s ") .. table.concat(rounds, ", ")
        if special then text = text .. ", and when the special rules say" end
    else
        text = "Reinforcements arrive when the special rules say"
    end
    return text .. "."
end

local function announceReinforcements(plan, d)
    local text = MissionSetup.reinforcementsText(MissionPlan.reinforcements(plan, d))
    if text then say(text, COLOR.imperial) end
end

--- The saved-object table of the Mission Pack PDF, from whichever bag on the table holds it (nil if none).
local function missionPackData()
    local want = MissionSetup.MISSION_PACK.url
    local function search(list)
        for _, d in ipairs(list or {}) do
            if d.Name == "Custom_PDF" and tostring((d.CustomPDF or {}).PDFUrl or ""):find(want, 1, true) then return d end
            local found = search(d.ContainedObjects)
            if found then return found end
        end
        return nil
    end
    for _, obj in ipairs(getAllObjects()) do
        if obj.type == "Bag" or obj.tag == "Bag" or obj.type == "Infinite" or obj.tag == "Infinite" then
            local found = search((obj.getData() or {}).ContainedObjects)
            if found then return found end
        end
    end
    return nil
end

--- Opens the HOTAC Mission Pack at a mission's page, and a second copy to its right at the next page:
--- the ones out on the table, else copies taken out of its bag. Returns false if there's none to be found.
function MissionSetup.openMissionPack(page)
    local pack = MissionSetup.MISSION_PACK
    local function loaded(obj) return obj.isDestroyed() or not (obj.spawning or obj.loading_custom) end
    local first = getObjectsWithTag(pack.tag)[1]
    if first == nil then
        local d = missionPackData()
        if d == nil then return false end
        first = spawnObjectData({ data = d, position = { pack.at.x, pack.at.y, pack.at.z }, rotation = { 0, pack.rotY, 0 } })
    end
    first.addTag(pack.tag)
    local second = getObjectsWithTag(pack.nextTag)[1]
    if second == nil then
        local d = missionPackData() or first.getData()
        local at = first.getPosition()
        second = spawnObjectData({ data = d, position = { at.x + 10, at.y, at.z }, rotation = first.getRotation() })
        second.removeTag(pack.tag)
        second.addTag(pack.nextTag)
    end
    local index = pack.pageIndex(page)
    -- once the PDFs have loaded
    Wait.condition(function()
        if not first.isDestroyed() then first.Book.setPage(index) end
    end, function() return loaded(first) end, 30)
    --- The second copy to the right of the first, as it's read from the Rebels' side.
    local function placeSecond()
        if first.isDestroyed() or second.isDestroyed() then return end
        local at, width = first.getPosition(), first.getBounds().size.x
        local want = { at.x + width * pack.spacing, at.y, at.z }
        local now = second.getPosition()
        if math.abs(now.x - want[1]) > 0.01 or math.abs(now.z - want[3]) > 0.01 then second.setPosition(want) end
    end
    Wait.condition(function()
        if second.isDestroyed() then return end
        second.Book.setPage(index + 1)
        placeSecond()
        -- a PDF just taken out is still growing to its page's size for a moment after it has loaded,
        -- so it's measured again for a few seconds
        Wait.time(placeSecond, pack.settleEvery, pack.settleTimes)
    end, function() return loaded(first) and loaded(second) end, 30)
    return true
end

--- Places a squad and spawns it. It only counts as arrived once it's on the table, so a squad that
--- failed to spawn is still among the reinforcements, to be brought in again.
local function bringIn(plan, d, name)
    local deployed = guarded("placing " .. name, MissionPlan.deploy, plan, d, name, guarded("finding what's on the board", occupiedNow))
    if not deployed then return end
    plan.deployed[name] = nil
    spawnSquad(deployed)
    plan.deployed[name] = deployed.vector
end

--- Removes everything a mission put on the table.
local function clearTable()
    for _, obj in ipairs(getObjectsWithTag(MissionSetup.TAG)) do obj.destruct() end
    state.staging = {}
    state.sheets = {}
    state.pilotCards = {}
end

function MissionSetup.setUp(missionId)
    local d = MissionSetup.data()
    missionId = missionId or state.choice.mission or d.missions[1].id
    return run("setting up the mission", function()
        if state.plan ~= nil then
            clearTable()
            waitFrames(2)
        end
        state.plan, state.layout = nil, nil
        state.menus = {}
        local players, rebelInit, rebels, how = MissionSetup.force()
        local plan = guarded("planning the mission", MissionPlan.new, d, missionId, {
            players = players,
            rebelInit = rebelInit,
            seed = deps.seed(),
            rebels = rebels,
            tableCards = MissionSetup.tableCards(),
        })
        state.plan = plan
        state.layout = { obstacles = {}, pieces = {} }
        guarded("announcing the mission", announce, plan, d, how)
        if plan.tableCards == nil and next(plan.typeCards or {}) ~= nil then
            say("HOTAC: the Imperial Pilot deck isn't on the table or in a bag; the ships fly cards drawn from the rules' list, and none are put out.", COLOR.warn)
        end
        local m = MissionPlan.missionById(d, plan.mission)
        if m.page and not guarded("opening the Mission Pack", MissionSetup.openMissionPack, m.page) then
            say("HOTAC: the Mission Pack PDF isn't on the table or in a bag; the mission is on its page " .. m.page .. ".", COLOR.warn)
        end
        step("placing obstacles")
        state.layout.obstacles = placeObstacles(plan, d)
        step("placing the mission's pieces")
        state.layout.pieces = placePieces(plan, d, state.layout.obstacles)
        step("letting the pieces settle")
        settleAndLock()
        for _, name in ipairs(MissionPlan.firstWave(plan, d)) do
            bringIn(plan, d, name)
        end
        guarded("listing the reinforcements", announceReinforcements, plan, d)
        MissionSetup.attachMenus()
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
            bringIn(state.plan, d, n)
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
    state.menus = {}
    say("HOTAC: mission cleared.")
    refreshUI()
    return true
end

function MissionSetup.state() return state end

-- Scans and draws (MissionDraws): right-click items on the pieces they act on

local EMPLACEMENT_MM = 40

local function contains(list, x)
    for _, y in ipairs(list or {}) do
        if y == x then return true end
    end
    return false
end

--- An AI ship (the mission's, or one given the AI by hand)
local function isAiShip(ship)
    return ship.getVar("isAi") == true or ship.getTable("HotacAI") ~= nil
end

--- What kind of mission piece an object is ("ship", "token", "emplacement"), and the name the mission's
--- draws know it by: a ship's name, or the name a piece was put down with (its memo).
local function pieceOf(obj)
    if obj == nil or obj.isDestroyed() then return nil, nil end
    if obj.hasTag("Ship") then return "ship", obj.getName() end
    local key = obj.memo
    if key == nil or key == "" then return nil, nil end
    for _, p in ipairs((state.layout or {}).pieces or {}) do
        if p.name == key and (p.kind == "token" or p.kind == "emplacement") then return p.kind, key end
    end
    return nil, key
end

--- A piece's outline on the board (mm), to measure range to: a ship's base, an emplacement's 40 mm
--- square, or a token's disc.
local function outlineOf(obj, kind)
    local x, y = Board.fromWorld(obj.getPosition())
    if kind == "ship" then
        local size = MissionSetup.BASE_MM[(obj.getTable("Data") or {}).Size or "small"] or 40
        return Geometry.square({ x = x, y = y, h = Board.shipHeading(obj.getRotation().y) }, size)
    elseif kind == "emplacement" then
        return Geometry.square({ x = x, y = y, h = obj.getRotation().y }, EMPLACEMENT_MM)
    end
    local size = obj.getBounds().size
    return Geometry.circle(x, y, math.max(1, math.min(size.x, size.z) / 2 / Board.MM), 16)
end

--- The Rebel ship (any ship not flown by the AI, or the one named `who`) at range 1 of a piece that does
--- a scan: the clicking player's own if theirs is in range, else the nearest. Nil if none is.
local function scannerFor(obj, kind, who, color)
    local target = outlineOf(obj, kind)
    local guid = obj.getGUID()
    local best, bestD, mine = nil, math.huge, nil
    for _, ship in ipairs(getObjectsWithTag("Ship")) do
        if ship.getGUID() ~= guid and not isAiShip(ship) and (who == "rebel" or ship.getName() == who) then
            local d = Geometry.distance(outlineOf(ship, "ship"), target)
            if d <= Geometry.RANGE + 0.5 then
                if color ~= nil and mine == nil and ship.getVar("owningPlayer") == color then mine = ship end
                if d < bestD then best, bestD = ship, d end
            end
        end
    end
    return mine or best
end

--- Where the Rebel ships are on the board (mm), for the pieces that turn to the nearest.
local function rebelPositions()
    local out = {}
    for _, ship in ipairs(getObjectsWithTag("Ship")) do
        if not isAiShip(ship) then
            local x, y = Board.fromWorld(ship.getPosition())
            if x > 0 and x < Board.SIZE and y > 0 and y < Board.SIZE then out[#out + 1] = { x = x, y = y } end
        end
    end
    return out
end

--- The Defector joins the Rebels: no longer an AI ship (the players fly her, and the AI's attacks can
--- target her), and the other Prototypes strike at her.
local function defect(ship, name, strike, color)
    ship.setTable("HotacAI", nil)
    ship.setTable("StrikeTargets", nil)
    ship.setVar("isAi", false)
    ship.setName(name)
    ship.setLock(false)
    if color ~= nil then ship.setVar("owningPlayer", color) end
    if ship.getVar("initContextMenu") then ship.call("initContextMenu") end
    local guid = ship.getGUID()
    for _, other in ipairs(getObjectsWithTag("Ship")) do
        if contains(strike, other.getName()) and isAiShip(other) then
            local config = other.getTable("HotacAI") or {}
            config.behaviour = "strike"
            config.objective = name
            config.objectiveGUID = guid
            config.formation = nil
            other.setTable("HotacAI", config)
            other.setTable("StrikeTargets", nil)
        end
    end
end

--- Carries out what a draw says (in a coroutine: pieces put down settle before they're locked).
local function applyDraw(obj, key, res, color)
    local d = MissionSetup.data()
    for _, line in ipairs(res.say) do say(line[1], COLOR[line[2]] or COLOR.title) end
    if res.rename then obj.setName(res.rename) end
    if res.remove then
        local pieces = state.layout.pieces
        for i = #pieces, 1, -1 do
            if pieces[i].name == key and pieces[i].kind == "token" then table.remove(pieces, i) end
        end
        state.menus[obj.getGUID()] = nil
        obj.destruct()
    end
    if #res.place > 0 then
        step("putting down " .. #res.place .. " piece" .. (#res.place == 1 and "" or "s"))
        local hotac = hotacContents()
        for _, p in ipairs(res.place) do
            placePiece(p, hotac)
            table.insert(state.layout.pieces, p)
        end
        settleAndLock()
    end
    if res.arrive then
        local squad = MissionPlan.squad(state.plan, res.arrive.squad)
        if squad then squad.arrival = res.arrive.round end
    end
    if res.defect then guarded("bringing the Defector over", defect, obj, res.defect, res.strike, color) end
    if res.squad then
        local spec = res.squad
        spec.arrival = (deps.round and deps.round()) or 1
        guarded("building " .. spec.name, MissionPlan.addSquad, state.plan, d, spec)
        bringIn(state.plan, d, spec.name)
    end
    MissionSetup.attachMenus()
end

--- Does one of a piece's draw actions (its right-click item): checks a scanner is at range 1 when it
--- needs one, then draws and carries out what the number means. color: the player who clicked.
function MissionSetup.act(obj, actionId, color)
    if state.plan == nil then return false end
    local kind, key = pieceOf(obj)
    local action = nil
    for _, a in ipairs(MissionDraws.actions(state.plan, key, kind)) do
        if a.id == actionId then action = a end
    end
    if action == nil then return false end
    if state.busy then
        say("HOTAC: still busy with " .. state.busy .. ", try again in a moment.", COLOR.warn)
        return false
    end
    local scanner = nil
    if action.scanner then
        scanner = scannerFor(obj, kind, action.scanner, color)
        if scanner == nil then
            local who = action.scanner == "rebel" and "No Rebel ship is" or (action.scanner .. " isn't")
            say("HOTAC: " .. who .. " at range 1 of " .. key .. ".", COLOR.warn)
            return false
        end
    end
    local x, y = Board.fromWorld(obj.getPosition())
    local ctx = {
        kind = kind,
        scanner = scanner and scanner.getName() or nil,
        pilot = scanner ~= nil and not scanner.hasTag(MissionSetup.TAG),
        at = { x = x, y = y },
        round = deps.round and deps.round() or nil,
        rebels = rebelPositions(),
    }
    return run("drawing for " .. key, function()
        local res = guarded("drawing for " .. key, MissionDraws.perform, state.plan, MissionSetup.data(), key, actionId, ctx)
        if res ~= nil then applyDraw(obj, key, res, color) end
    end)
end

--- A right-click item on a piece (its own function, so each item keeps its own piece and action).
local function addMenuItem(obj, action)
    obj.addContextMenuItem(action.label, function(color) MissionSetup.act(obj, action.id, color) end, false)
end

--- How a piece the draws have marked looks: a tint (greyed out if it isn't what was sought), and a
--- highlight on the one that is (highlights aren't saved: they're given again with the menus).
MissionSetup.LOOKS = {
    cleared = { tint = { 0.35, 0.35, 0.35 } },
    destroyed = { tint = { 0.12, 0.12, 0.12 } },
    found = { tint = { 1, 0.85, 0.3 }, highlight = { 1, 0.85, 0 } },
    secured = { tint = { 0.55, 1, 0.55 }, highlight = { 0.2, 1, 0.2 } },
}

--- Gives the mission's pieces their right-click items for its draws, and their looks, as things stand:
--- tokens and emplacements here; ships rebuild their own menus, which ask HotacMission_ShipMenu.
function MissionSetup.attachMenus()
    if state.plan == nil then return end
    local ships = MissionDraws.ships(state.plan)
    local looks = MissionDraws.looks(state.plan)
    for _, obj in ipairs(getObjectsWithTag(MissionSetup.TAG)) do
        if obj.hasTag("Ship") then
            if contains(ships, obj.getName()) and obj.getVar("initContextMenu") then obj.call("initContextMenu") end
        else
            local kind, key = pieceOf(obj)
            local actions = kind and MissionDraws.actions(state.plan, key, kind) or {}
            local guid = obj.getGUID()
            if #actions > 0 or state.menus[guid] then
                obj.clearContextMenu()
                for _, a in ipairs(actions) do addMenuItem(obj, a) end
                state.menus[guid] = #actions > 0 or nil
            end
            local look = key and MissionSetup.LOOKS[looks[key] or ""] or nil
            if look then
                obj.setColorTint(look.tint)
                if look.highlight then obj.highlightOn(look.highlight) else obj.highlightOff() end
            end
        end
    end
end

-- The panel

local PANEL = "hotacMissionPanel"
local SQUAD_BUTTONS = 12

-- Row heights. Every row is fixed (flexibleHeight 0): a HorizontalLayout that force-expands its
-- children's height asks for a share of any spare height in the panel, which made the rows with
-- dropdowns and buttons tall. The panel is sized to its rows instead, so there is no spare height.
local PAD, GAP = 10, 6
local ROW = { title = 34, choice = 34, counts = 30, info = 88, buttons = 34, next = 34, squad = 28 }

--- The panel's height for so many "Bring in a squad" buttons showing
local function panelHeight(squads)
    local rows = { ROW.title, ROW.choice, ROW.counts, ROW.info, ROW.buttons, ROW.next }
    local h = 2 * PAD + GAP * (#rows - 1)
    for _, r in ipairs(rows) do h = h + r end
    return h + squads * (GAP + ROW.squad)
end

--- Layout attributes for a row of the given height that doesn't grow
local function fixed(height, extra)
    local a = { minHeight = tostring(height), preferredHeight = tostring(height), flexibleHeight = "0" }
    for k, v in pairs(extra or {}) do a[k] = v end
    return a
end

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
    local a = fixed(ROW.buttons, { id = id, onClick = onClick, text = text, fontSize = "15" })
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
        squads[#squads + 1] = button("hotacMissionSquad" .. i, "Bring in a squad", "HotacMission_Squad", fixed(ROW.squad, { active = "false", fontSize = "13" }))
    end
    local children = {
        { tag = "HorizontalLayout", attributes = fixed(ROW.title, { childForceExpandWidth = "false" }), children = {
            text("hotacMissionTitle", "HOTAC Mission", { fontSize = "20", fontStyle = "Bold", color = "#FFD060", flexibleWidth = "1" }),
            button("hotacMissionClose", "X", "HotacMission_Toggle", fixed(ROW.title, { minWidth = "34", preferredWidth = "34", flexibleWidth = "0" })),
        } },
        { tag = "Dropdown", attributes = fixed(ROW.choice, { id = "hotacMissionChoice", onValueChanged = "HotacMission_Choose", fontSize = "15" }),
            children = options(labels, selected) },
        { tag = "HorizontalLayout", attributes = fixed(ROW.counts, { spacing = "6", childForceExpandWidth = "false" }), children = {
            text("hotacMissionPlayersLabel", "Players", { preferredWidth = "60", flexibleWidth = "0" }),
            { tag = "Dropdown", attributes = { id = "hotacMissionPlayers", onValueChanged = "HotacMission_Players", fontSize = "14", flexibleWidth = "1" },
                children = options(countOptions(), countChoice(state.choice.players)) },
            text("hotacMissionInitLabel", "Rebel Init", { preferredWidth = "80", flexibleWidth = "0" }),
            { tag = "Dropdown", attributes = { id = "hotacMissionInit", onValueChanged = "HotacMission_Init", fontSize = "14", flexibleWidth = "1" },
                children = options(countOptions(), countChoice(state.choice.init)) },
        } },
        text("hotacMissionInfo", "", fixed(ROW.info, {
            fontSize = "13", alignment = "UpperLeft", horizontalOverflow = "Wrap",
            resizeTextForBestFit = "true", resizeTextMinSize = "10", resizeTextMaxSize = "13",
        })),
        { tag = "HorizontalLayout", attributes = fixed(ROW.buttons, { spacing = "6" }), children = {
            button("hotacMissionSetUp", "Set up mission", "HotacMission_SetUp"),
            button("hotacMissionClear", "Clear mission", "HotacMission_Clear"),
        } },
        button("hotacMissionNext", "Reinforcements", "HotacMission_Next", fixed(ROW.next)),
    }
    for _, b in ipairs(squads) do children[#children + 1] = b end
    return {
        tag = "Panel",
        attributes = {
            id = PANEL,
            active = active and "true" or "false",
            width = "380", height = tostring(panelHeight(0)),
            -- pinned by its top edge, so it grows and shrinks downward as squad buttons come and go
            rectAlignment = "UpperRight", offsetXY = "-20 -200",
            color = "rgba(0.08,0.1,0.13,0.94)",
            allowDragging = "true", returnToOriginalPositionWhenReleased = "false",
        },
        children = {
            { tag = "VerticalLayout", attributes = {
                padding = string.format("%d %d %d %d", PAD, PAD, PAD, PAD), spacing = tostring(GAP),
                childForceExpandHeight = "false", childAlignment = "UpperCenter",
            }, children = children },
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

--- A button's label (a Button's text is its "text" attribute: UI.setValue doesn't change it)
local function setButtonText(id, value)
    UI.setAttribute(id, "text", value)
end

--- The panel's texts and buttons, as things stand.
refreshUI = function()
    if not panelBuilt() then return end
    local d = MissionSetup.data()
    local info = nil
    if state.busy then
        info = "Working: " .. state.busy .. (state.step and (": " .. state.step) or "") .. "..."
    elseif state.plan then
        local m = MissionPlan.missionById(d, state.plan.mission)
        info = string.format("On the table: %s, %d players, Rebel Initiative %d.", m.name, state.plan.players, state.plan.rebelInit)
        local draws = MissionDraws.status(state.plan)
        if draws then info = info .. "\n" .. draws end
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
        setButtonText("hotacMissionNext", "Reinforcements: " .. table.concat(names, ", ") .. " (" .. MissionPlan.arrivalText(due) .. ")")
        UI.setAttribute("hotacMissionNext", "interactable", "true")
    else
        setButtonText("hotacMissionNext", state.plan and "No reinforcements left" or "Reinforcements")
        UI.setAttribute("hotacMissionNext", "interactable", "false")
    end
    local shown = 0
    for i = 1, SQUAD_BUTTONS do
        local r = later[i]
        local id = "hotacMissionSquad" .. i
        if r then
            setButtonText(id, string.format("Bring in %s now (due %s)", r.name, MissionPlan.arrivalText(r.arrival)))
            UI.setAttribute(id, "active", "true")
            shown = shown + 1
        else
            UI.setAttribute(id, "active", "false")
        end
    end
    -- grow and shrink with the squad buttons, so the rows never stretch to fill spare height
    local height = tostring(panelHeight(shown))
    if UI.getAttribute(PANEL, "height") ~= height then UI.setAttribute(PANEL, "height", height) end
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

-- A ship's right-click items for the mission's draws: Ship/CompositeBase.lua's initContextMenu asks for
-- them (Global.call("HotacMission_ShipMenu", { ship })) and its items call HotacMission_ShipAction.

function HotacMission_ShipMenu(args)
    local ship = args and args.ship
    if ship == nil or state.plan == nil or not ship.hasTag(MissionSetup.TAG) then return {} end
    local out = {}
    for _, a in ipairs(MissionDraws.actions(state.plan, ship.getName(), "ship")) do
        out[#out + 1] = { id = a.id, label = a.label }
    end
    return out
end

function HotacMission_ShipAction(args)
    if args and args.ship then MissionSetup.act(args.ship, args.action, args.color) end
end

-- Saving

function MissionSetup.save()
    return {
        choice = state.choice,
        plan = state.plan,
        layout = state.layout,
        staging = state.staging,
        sheets = state.sheets,
        pilotCards = state.pilotCards,
    }
end

function MissionSetup.restore(saved)
    state.choice = saved.choice or state.choice
    state.plan = saved.plan
    state.layout = saved.layout
    state.staging = saved.staging or {}
    state.sheets = saved.sheets or {}
    state.pilotCards = saved.pilotCards or {}
    state.menus = {}
    if state.plan then
        state.plan.deployed = state.plan.deployed or {}
        -- the right-click items aren't saved: once the table has loaded, give them again
        Wait.frames(function() MissionSetup.attachMenus() end, 30)
    end
end

--- Hooks into Global: deps.newSpawner (Spawner.newSpawner), deps.saveManager (to save the plan with
--- the game), deps.seed (optional: the random seed for a new mission), deps.round (optional: the round
--- it is, for the squads a draw brings in next round).
function MissionSetup.init(d)
    deps = d or {}
    deps.seed = deps.seed or function() return os.time() end
    if deps.saveManager then
        deps.saveManager.Register("HotacMission", MissionSetup.save, MissionSetup.restore)
    end
end

return MissionSetup

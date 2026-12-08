-- The HOTAC missions' draw bags of number tokens, and what scanning and drawing does in play:
-- a port of the xwing-hotac play engine's mission scripts (campaign/arc-phantoms.ts and
-- arc-defection.ts) for the four missions that have a bag (MissionData's `draws` and `bags`):
--
--   * Needle in a Haystack (escape-pod): a Rebel ship scans a tracking token at range 1 and draws:
--     12 is the Escape Pod (the Phantom squad arrives next round), 11 the Container.
--   * Cloak and Dagger (rd-station): scanning a signal token draws: once 10, 11 and 12 are all out,
--     the R&D Station is put down there; 1-3 is a Docking Port (a Turbolaser and a TIE Phantom)
--     with 4, 5 or 6 players.
--   * Secure the Holonet Receiver (holonet): a channel disabled or destroyed draws: a 12 drawn for
--     a disabled channel marks the spy's (the Inspection squad arrives next round), and the Slicer
--     Techs scan it until they draw the 12 to secure it.
--   * Defector (defector): scanning a Prototype TIE Defender draws: 1 is the Defector, who joins
--     the Rebels; the other Prototypes then strike at her.
--
-- The state lives in the plan (plan.draws), so it is saved with the game. What a draw does to the
-- table comes back as plain data for MissionSetup to carry out. Pure Lua: no TTS API.

local Random = require("Game.HotAC.Mission.Random")

local MissionDraws = {}

local G = 101.6
local B = 914.4

local function rngOf(plan)
    local r = Random.new(1)
    r.state = plan.rngState
    return r
end

local function copyList(list)
    local out = {}
    for i, x in ipairs(list or {}) do out[i] = x end
    return out
end

local function has(list, x)
    for _, y in ipairs(list or {}) do
        if y == x then return true end
    end
    return false
end

local function startsWith(text, prefix)
    return tostring(text):sub(1, #prefix) == prefix
end

--- Draws a number at random from a bag (and takes it out); nil if the bag is empty.
local function draw(plan, key)
    local bag = plan.draws.bags[key] or {}
    plan.draws.bags[key] = bag
    if #bag == 0 then return nil end
    local rng = rngOf(plan)
    local n = table.remove(bag, rng:int(1, #bag))
    plan.rngState = rng.state
    return n
end

local function putBack(plan, key, n)
    if n ~= nil then table.insert(plan.draws.bags[key], n) end
end

local function squadNamed(plan, name)
    for _, s in ipairs(plan.squads or {}) do
        if s.name == name then return s end
    end
    return nil
end

--- "Rebel 1 scans Tracking token 3" (or just the piece, if nobody scanned it)
local function scans(ctx, key)
    return ctx.scanner and (ctx.scanner .. " scans " .. key) or key
end

--- " +1 XP" if a player's pilot did it (an allied ship the players fly earns none)
local function xp(ctx)
    return ctx.pilot and " +1 XP." or ""
end

--- A squad due to arrive when the special rules say: it comes next round.
local function arriveNext(plan, res, ctx, name)
    local squad = squadNamed(plan, name)
    if squad == nil or (plan.deployed or {})[name] then return end
    local round = (ctx.round or 0) + 1
    res.arrive = { squad = name, round = round }
    res.say[#res.say + 1] = { name .. " arrives next round (round " .. round .. ").", "imperial" }
end

--- The heading (clockwise from north) from a point to the nearest Rebel ship; south if there's none.
local function towardNearest(rebels, x, y)
    local best, bestD = nil, math.huge
    for _, r in ipairs(rebels or {}) do
        local d = (r.x - x) ^ 2 + (r.y - y) ^ 2
        if d < bestD then best, bestD = r, d end
    end
    if best == nil then return 180 end
    local h = math.deg(math.atan2(best.x - x, -(best.y - y)))
    return (h % 360 + 360) % 360
end

local function clampIn(v)
    return math.min(B - 1.6 * G, math.max(1.6 * G, v))
end

local function emplacement(data, type, name, x, y, h)
    local e = (data.emplacements or {})[type] or {}
    return { kind = "emplacement", type = type, name = name or e.name or type, side = "imperial",
        x = x, y = y, h = h, hull = e.hull, shields = e.shields, agility = e.agility }
end

local RULES = {}

-- Needle in a Haystack (p24)

RULES["escape-pod"] = {
    actions = function(plan, key, kind)
        local d = plan.draws
        if kind ~= "token" or not startsWith(key, "Tracking token") or d.done[key] then return {} end
        return { { id = "scan", label = "Scan", scanner = "rebel" } }
    end,
    perform = function(plan, data, key, action, ctx, res)
        local d = plan.draws
        d.done[key] = true
        res.remove = true
        local n = draw(plan, "signals")
        local at = ctx.at or { x = 0, y = 0 }
        if n == 12 then
            d.pod = true
            res.place[#res.place + 1] = { kind = "token", token = "pod", name = "Escape Pod", x = at.x, y = at.y, h = 0 }
            res.say[#res.say + 1] = { scans(ctx, key) .. ": 12, the Escape Pod!" .. xp(ctx), "title" }
            arriveNext(plan, res, ctx, "Phantom")
        elseif n == 11 then
            d.container = true
            res.place[#res.place + 1] = { kind = "token", token = "container", name = "Container", x = at.x, y = at.y, h = 0 }
            res.say[#res.say + 1] = { scans(ctx, key) .. ": 11, the Container." .. xp(ctx), "title" }
        else
            res.say[#res.say + 1] = { scans(ctx, key) .. ": " .. tostring(n or "the bag is empty") .. ", a false signal." .. xp(ctx), "title" }
        end
    end,
    status = function(plan)
        local d = plan.draws
        return "Escape Pod " .. (d.pod and "found" or "not found yet") .. (d.container and ", Container found" or "")
            .. ". " .. #d.bags.signals .. " numbers in the bag."
    end,
}

-- Cloak and Dagger (p28)

-- The R&D Station's emplacements, in grid squares from where it's put down
local STATION = {
    { "turbolaser", "Turbolaser Tower 1", -1.0, 0 },
    { "shield", nil, -0.35, 0 },
    { "command", nil, 0.3, -0.4 },
    { "sensor", nil, 0.3, 0.4 },
    { "turbolaser", "Turbolaser Tower 2", 1.0, 0 },
}

RULES["rd-station"] = {
    actions = RULES["escape-pod"].actions,
    perform = function(plan, data, key, action, ctx, res)
        local d = plan.draws
        d.done[key] = true
        res.remove = true
        local n = draw(plan, "signals")
        local at = ctx.at or { x = 0, y = 0 }
        -- docking ports (and their Phantoms) with 4, 5 or 6 players
        local ports = math.max(0, plan.players - 3)
        if n ~= nil and n >= 10 then
            d.aside[#d.aside + 1] = n
            if #d.aside < 3 then
                res.say[#res.say + 1] = { scans(ctx, key) .. ": " .. n .. ", a station signal (" .. #d.aside .. " of 3).", "title" }
                return
            end
            d.station = true
            local x, y = clampIn(at.x), clampIn(at.y)
            for _, e in ipairs(STATION) do
                local ex, ey = x + e[3] * G, y + e[4] * G
                res.place[#res.place + 1] = emplacement(data, e[1], e[2], ex, ey, towardNearest(ctx.rebels, ex, ey))
            end
            res.say[#res.say + 1] = { scans(ctx, key) .. ": " .. n .. ", the R&D Station is found!", "title" }
        elseif n ~= nil and n <= 3 and n <= ports then
            d.ports = (d.ports or 0) + 1
            local x, y = clampIn(at.x), clampIn(at.y)
            res.place[#res.place + 1] = emplacement(data, "turbolaser", "Docking Port Turbolaser " .. n, x, y, towardNearest(ctx.rebels, x, y))
            res.squad = { name = "Port " .. n, card = "tie-phantom", count = 1, at = { x = x, y = y + 0.5 * G, h = 180, label = "its Docking Port" } }
            res.say[#res.say + 1] = { scans(ctx, key) .. ": " .. n .. ", a Docking Port with a TIE Phantom!", "imperial" }
        else
            res.say[#res.say + 1] = { scans(ctx, key) .. ": " .. tostring(n or "the bag is empty") .. ", a false signal.", "title" }
        end
    end,
    status = function(plan)
        local d = plan.draws
        local ports = math.max(0, plan.players - 3)
        return "Station signals: " .. math.min(3, #d.aside) .. " of 3" .. (ports > 0 and (", Docking Ports: " .. (d.ports or 0) .. " of " .. ports) or "")
            .. ". " .. #d.bags.signals .. " numbers in the bag."
    end,
}

-- Secure the Holonet Receiver (p32)

local function channelState(d, key)
    d.channels[key] = d.channels[key] or {}
    return d.channels[key]
end

RULES["holonet"] = {
    setUp = function(plan, mission)
        local d = plan.draws
        d.channelNames = {}
        for _, p in ipairs((mission.pieces or {})[plan.players] or {}) do
            if p.kind == "emplacement" and (p.type == "relay" or p.type == "sensor") then d.channelNames[#d.channelNames + 1] = p.name end
        end
    end,
    actions = function(plan, key, kind)
        local d = plan.draws
        if kind ~= "emplacement" or not has(d.channelNames, key) then return {} end
        local c = channelState(d, key)
        if c.destroyed then return {} end
        local out = {}
        if c.disabled == nil then out[#out + 1] = { id = "disable", label = "Channel disabled" } end
        if d.identified == key and not d.secured then
            out[#out + 1] = { id = "secure", label = "Slicer Techs scan", scanner = "Slicer Techs" }
        end
        out[#out + 1] = { id = "destroy", label = "Channel destroyed" }
        return out
    end,
    perform = function(plan, data, key, action, ctx, res)
        local d = plan.draws
        local c = channelState(d, key)
        if action == "disable" then
            local n = draw(plan, "holonet")
            -- once the spy's channel is found, a 12 drawn for another goes back and another is drawn
            if n == 12 and d.identified then
                local other = draw(plan, "holonet")
                putBack(plan, "holonet", 12)
                n = other
            end
            if n == 12 then
                putBack(plan, "holonet", 12)
                c.disabled = "spy"
                d.identified = key
                res.rename = key .. " (spy's channel)"
                res.say[#res.say + 1] = { key .. " disabled: 12, the spy's channel! +1 XP to its disabler.", "title" }
                arriveNext(plan, res, ctx, "Inspection")
            else
                c.disabled = n or 0
                res.rename = key .. " (channel " .. tostring(n or "-") .. ")"
                res.say[#res.say + 1] = { key .. " disabled: channel " .. tostring(n or "-") .. ". +1 XP to its disabler.", "title" }
            end
        elseif action == "destroy" then
            c.destroyed = true
            local n = draw(plan, "holonet")
            local relay = startsWith(key, "Satellite Relay") and " All players lose 1 XP." or ""
            if n == 12 or d.identified == key then
                d.lost = true
                res.say[#res.say + 1] = { key .. " destroyed" .. (n == 12 and ": 12 leaves the bag" or "")
                    .. ". The spy's channel is lost: the mission fails." .. relay, "imperial" }
            else
                res.say[#res.say + 1] = { key .. " destroyed: " .. tostring(n or "nothing") .. " leaves the bag." .. relay, "imperial" }
            end
        elseif action == "secure" then
            local n = draw(plan, "holonet")
            if n == 12 then
                d.secured = true
                res.say[#res.say + 1] = { "Slicer Techs draw 12: the channel is secure! Now jump to hyperspace.", "title" }
            else
                putBack(plan, "holonet", n)
                res.say[#res.say + 1] = { "Slicer Techs draw " .. tostring(n or "nothing") .. ": not yet.", "title" }
            end
        end
    end,
    -- how each channel looks once drawn for: greyed out if it isn't the spy's, highlighted if it is
    looks = function(plan)
        local d = plan.draws
        local out = {}
        for _, name in ipairs(d.channelNames) do
            local c = d.channels[name] or {}
            if c.destroyed then
                out[name] = "destroyed"
            elseif d.identified == name then
                out[name] = d.secured and "secured" or "found"
            elseif c.disabled ~= nil then
                out[name] = "cleared"
            end
        end
        return out
    end,
    status = function(plan)
        local d = plan.draws
        local off = 0
        for _, name in ipairs(d.channelNames) do
            if (d.channels[name] or {}).disabled ~= nil then off = off + 1 end
        end
        local spy = d.lost and "lost" or d.secured and "secure" or d.identified and "found" or "not found yet"
        return "Channels disabled: " .. off .. " of " .. #d.channelNames .. ". Spy's channel " .. spy .. "."
    end,
}

-- Defector (p34)

-- what the Defector's ship is called once she has joined the Rebels
local DEFECTOR = "The Defector"

RULES["defector"] = {
    setUp = function(plan)
        local d = plan.draws
        d.numbers = {}
        d.prototypes = {}
        for _, s in ipairs((squadNamed(plan, "Prototype") or {}).ships or {}) do d.prototypes[#d.prototypes + 1] = s.name end
        -- a number for each of the squad's TIE Defenders
        if #d.bags.defector ~= #d.prototypes then
            d.bags.defector = {}
            for i = 1, #d.prototypes do d.bags.defector[i] = i end
        end
    end,
    actions = function(plan, key, kind)
        local d = plan.draws
        if kind ~= "ship" or d.dead then return {} end
        -- once she's with the Rebels, her destruction fails the mission
        if d.defector and key == DEFECTOR then return { { id = "lost", label = "Destroyed" } } end
        if not has(d.prototypes, key) or d.numbers[key] ~= nil or d.defector then return {} end
        return {
            { id = "scan", label = "Scan", scanner = "rebel" },
            { id = "destroyed", label = "Destroyed unscanned" },
        }
    end,
    perform = function(plan, data, key, action, ctx, res)
        local d = plan.draws
        if action == "lost" then
            d.dead = true
            res.say[#res.say + 1] = { "The Defector is destroyed. The mission fails.", "imperial" }
            return
        end
        local n = draw(plan, "defector") or 0
        d.numbers[key] = n
        if action == "destroyed" then
            if n == 1 then
                d.dead = true
                res.say[#res.say + 1] = { key .. " was number 1: the Defector is dead. The mission fails.", "imperial" }
            else
                res.say[#res.say + 1] = { key .. " was number " .. n .. ", not the Defector.", "imperial" }
            end
            return
        end
        if n == 1 then
            d.defector = key
            res.defect = DEFECTOR
            res.strike = {}
            for _, name in ipairs(d.prototypes) do
                if name ~= key then res.strike[#res.strike + 1] = name end
            end
            res.say[#res.say + 1] = { scans(ctx, key) .. ": 1, the Defector!" .. xp(ctx), "title" }
            res.say[#res.say + 1] = { "She joins you; the other Prototypes go after her.", "imperial" }
        else
            res.say[#res.say + 1] = { scans(ctx, key) .. ": " .. n .. ", not the Defector." .. xp(ctx), "title" }
        end
    end,
    status = function(plan)
        local d = plan.draws
        if d.dead then return "The Defector is dead." end
        if d.defector then return "The Defector (" .. d.defector .. ") is with you." end
        local scanned = 0
        for _ in pairs(d.numbers) do scanned = scanned + 1 end
        return "TIE Defenders scanned: " .. scanned .. " of " .. #d.prototypes .. "."
    end,
}

--- Fills the mission's bags for the plan's player count (in MissionPlan.new, once its squads are built).
function MissionDraws.setUp(plan, mission)
    local rule = mission.draws and RULES[mission.draws]
    if rule == nil then return end
    local bags = {}
    for key, list in pairs((mission.bags or {})[plan.players] or {}) do bags[key] = copyList(list) end
    plan.draws = { rule = mission.draws, bags = bags, done = {}, aside = {}, channels = {} }
    if rule.setUp then rule.setUp(plan, mission) end
end

local function ruleOf(plan)
    return plan and plan.draws and RULES[plan.draws.rule] or nil
end

--- What can be done with a mission piece, by its name (`key`, its name when it was put down) and kind
--- ("token", "emplacement" or "ship"): a list of { id, label, scanner }, where scanner says who must be
--- at range 1 of it to do it ("rebel": any Rebel ship; else the ship of that name).
function MissionDraws.actions(plan, key, kind)
    local rule = ruleOf(plan)
    if rule == nil or key == nil or key == "" then return {} end
    return rule.actions(plan, key, kind)
end

--- Does an action: draws, and says what follows. ctx: scanner (the ship that scanned, by name), pilot
--- (whether a player's pilot did, for XP), at = { x, y } (the piece, board mm), round (the round it is),
--- rebels = { { x, y }, ... } (the Rebel ships). Returns { say = { { text, tone }, ... }, remove (take
--- the piece away), rename, place = { pieces to put down }, arrive = { squad, round }, squad (one to
--- build and bring in now: { name, card, count, at }), defect (the scanned ship's new name: it joins the
--- Rebels), strike (the ships that now strike at it) }; nil if the action can't be done.
function MissionDraws.perform(plan, data, key, actionId, ctx)
    local rule = ruleOf(plan)
    if rule == nil then return nil end
    local ok = false
    for _, a in ipairs(rule.actions(plan, key, ctx.kind)) do
        if a.id == actionId then ok = true end
    end
    if not ok then return nil end
    local res = { say = {}, place = {} }
    rule.perform(plan, data, key, actionId, ctx, res)
    return res
end

--- One short line on how the mission's draws stand, for the panel (nil if it has none).
function MissionDraws.status(plan)
    local rule = ruleOf(plan)
    return rule and rule.status(plan) or nil
end

--- How the pieces the draws have marked should look, by name: "cleared" (not what was sought),
--- "found", "secured" or "destroyed". Empty for a mission whose pieces don't change.
function MissionDraws.looks(plan)
    local rule = ruleOf(plan)
    return rule and rule.looks and rule.looks(plan) or {}
end

--- The ships the mission's draws act on (the Defector's Prototypes), by name.
function MissionDraws.ships(plan)
    local list = plan and plan.draws and plan.draws.prototypes
    if list == nil then return {} end
    local out = copyList(list)
    if plan.draws.defector then out[#out + 1] = DEFECTOR end
    return out
end

return MissionDraws

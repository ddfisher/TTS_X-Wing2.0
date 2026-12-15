-- Builds a mission's Imperial squads from its squad table, and places a squad in
-- formation at its approach vector: a port of the xwing-hotac engine's squadTypes,
-- drawPilotCard, buildSquads and deploySquad (missions.ts) and pilotFor (imperial.ts),
-- after the Campaign Book (pp. 18-19, 28-31). Pure Lua: no TTS API.

local Geometry = require("Game.HotAC.Mission.Geometry")

local Squads = {}

--- Base sizes in mm, by the AI card's ship size.
Squads.BASE_MM = { small = 40, medium = 60, large = 80, huge = 80 }

local function contains(list, x)
    for _, y in ipairs(list or {}) do
        if y == x then return true end
    end
    return false
end

--- The ship types a squad flies for this many players and this Rebel Initiative (p28-29):
--- a list of { card = AI card id or "random", elite = bool, shields = extra shields or nil }.
function Squads.squadTypes(squad, players, rebelInit)
    local out = {}
    for c = 1, math.max(1, math.min(players, #squad.columns)) do
        for _, e in ipairs(squad.columns[c]) do
            if not (e.minInit and rebelInit < e.minInit) then
                if e.shields then
                    -- "+2 shields" for the squad's first ship
                    if out[1] then out[1].shields = (out[1].shields or 0) + e.shields end
                else
                    for _ = 1, (e.count or 1) do
                        if e.op == "add" then
                            out[#out + 1] = { card = e.ship, elite = e.elite == true }
                        else
                            -- "4↑ship": a TIE Fighter (not an Elite) becomes this
                            for j, x in ipairs(out) do
                                if x.card == "tie-fighter" and not x.elite then
                                    out[j] = { card = e.ship, elite = e.elite == true }
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end

local function byId(list)
    local out = {}
    for _, x in ipairs(list) do out[x.id] = x end
    return out
end

--- The deck and AI cards a mission draws from (MissionData's pilotDeck and aiCards). `tableCards` is
--- the Imperial Pilot deck on the table, if there is one (Pieces.IMPERIAL_PILOT_DECK.cards: { { id =
--- its CardID, pilot = the engine's pilot id }, ... }): a ship type it has cards of draws only from
--- those, one entry per card (so a card it has twice comes up twice as often), each carrying its CardID
--- (`cardId`); a type it has none of draws from the engine's cards.
function Squads.newDeck(data, removedCards, tableCards)
    local pilots = data.pilotDeck
    if tableCards and #tableCards > 0 then
        local byPilot, onTable = byId(data.pilotDeck), {}
        local fromTable = {}
        for _, c in ipairs(tableCards) do
            local p = byPilot[c.pilot]
            if p then
                local copy = {}
                for k, v in pairs(p) do copy[k] = v end
                copy.cardId = c.id
                fromTable[#fromTable + 1] = copy
                onTable[p.card] = true
            end
        end
        pilots = {}
        for _, p in ipairs(data.pilotDeck) do
            if not onTable[p.card] then pilots[#pilots + 1] = p end
        end
        for _, p in ipairs(fromTable) do pilots[#pilots + 1] = p end
    end
    return { pilots = pilots, ai = byId(data.aiCards), removed = removedCards or {} }
end

--- What tells one card in the deck from another (a card on the table by its CardID).
function Squads.cardKey(p)
    return p.cardId or p.id
end

--- The card drawn for a ship type, as a plan keeps it: { pilot = the engine's pilot id, cardId = its
--- CardID if it's a card of the deck on the table }.
function Squads.cardRecord(p)
    return { pilot = p.id, cardId = p.cardId }
end

--- The deck's card for a record (Squads.cardRecord), or nil if the deck hasn't it.
function Squads.cardFor(deck, record)
    if record == nil then return nil end
    for _, p in ipairs(deck.pilots) do
        if p.id == record.pilot and p.cardId == record.cardId then return p end
    end
    for _, p in ipairs(deck.pilots) do
        if p.id == record.pilot then return p end
    end
    return nil
end

local function isRemoved(deck, p)
    return contains(deck.removed, p.id) or contains(deck.removed, p.card)
end

function Squads.isLarge(deck, card)
    local ai = deck.ai[card]
    return ai ~= nil and ai.size == "large"
end

--- The pilot cards of a ship type that are still in the deck (all of them, if the campaign took them all out).
function Squads.pilotsFor(deck, card)
    local all, left = {}, {}
    for _, p in ipairs(deck.pilots) do
        if p.card == card and deck.ai[p.card] then
            all[#all + 1] = p
            if not isRemoved(deck, p) then left[#left + 1] = p end
        end
    end
    return #left > 0 and left or all
end

--- A ship that draws no Imperial Pilot card: Initiative 1, no abilities.
function Squads.noCardPilot(deck, card)
    local ai = deck.ai[card]
    return {
        id = card .. "-no-card",
        card = card,
        ship = ai and ai.name or card,
        number = "",
        basic = { init = 1, abilities = {} },
        elite = { init = 1, abilities = {} },
        tiers = {},
    }
end

--- Draws an Imperial Pilot card (p30): a random ship type comes up as often as the deck has cards of it.
--- TIE Fighters have no cards in it. A card already drawn for this mission isn't drawn again while others
--- will do. `ok` says which cards will do; nil if none will.
function Squads.drawPilotCard(deck, rng, ok, used)
    local pool, fresh = {}, {}
    for _, p in ipairs(deck.pilots) do
        if p.card ~= "tie-fighter" and deck.ai[p.card] and not isRemoved(deck, p) and ok(p) then
            pool[#pool + 1] = p
            if not used[Squads.cardKey(p)] then fresh[#fresh + 1] = p end
        end
    end
    local from = #fresh > 0 and fresh or pool
    if #from == 0 then return nil end
    local card = rng:pick(from)
    used[Squads.cardKey(card)] = true
    return card
end

--- What a pilot card gives a ship: a basic ship its basic Initiative and abilities; an Elite its Elite
--- Initiative and abilities as well, plus each tier the Rebels' Initiative reaches, with its Initiative.
function Squads.pilotFor(card, elite, rebelInit)
    local abilities = {}
    for _, a in ipairs(card.basic.abilities) do abilities[#abilities + 1] = a end
    if not elite then return card.basic.init, abilities end
    local init = card.elite.init
    for _, a in ipairs(card.elite.abilities) do abilities[#abilities + 1] = a end
    for _, t in ipairs(card.tiers) do
        if rebelInit >= t.minInit then
            init = math.max(init, t.init)
            for _, a in ipairs(t.abilities) do abilities[#abilities + 1] = a end
        end
    end
    return math.min(6, init), abilities
end

--- A squad's ship names: "Alpha 1", or "Patrol 1-2" for a squad whose name ends in a number.
function Squads.shipName(squad, index, alone)
    if squad:match("%d$") then
        return alone and squad or (squad .. "-" .. index)
    end
    return squad .. " " .. index
end

--- Builds every Imperial ship of a mission (p28-31), as plain records grouped by squad:
--- { { squad = def, ships = { { name, number, squad, card, elite, init, pilot, abilities, shields,
---   behaviour, fleeEdge, random }, ... } }, ... }. A squad with no ships for this many players is left out.
--- Each ship type flies one card for the whole mission, whichever squad it's in (the playgroup's rule; the
--- Campaign Book's p30 has one per type per squad): `typeCards` (filled in, and returned) keeps it by
--- AI card, as Squads.cardRecord; a type already in it flies that card.
function Squads.build(mission, deck, players, rebelInit, rng, typeCards)
    typeCards = typeCards or {}
    local number = 1
    local used = {}
    --- The mission's card for a ship type: the one it has, else `draw()`'s, kept for the mission.
    local function missionCard(card, draw)
        local p = Squads.cardFor(deck, typeCards[card])
        if p then return p end
        p = draw()
        if p then typeCards[card] = Squads.cardRecord(p) end
        return p
    end
    local out = {}
    for _, squad in ipairs(mission.squads) do
        local types = Squads.squadTypes(squad, players, rebelInit)
        if #types > 0 then
            -- one Imperial Pilot card per type, the same for all its ships (p30), and for the whole mission
            local drawn = {}
            local function randomOk(p) return not contains(squad.notTypes, p.card) end
            -- (set to nil out loud: TTS's Lua can leave a bare `local` in a loop holding an old value)
            local randomPilot, redrawn = nil, nil
            local large = false
            for _, t in ipairs(types) do
                if t.card ~= "random" and Squads.isLarge(deck, t.card) then large = true end
            end
            local ships = {}
            for _, t in ipairs(types) do
                local card = t.card
                local randomType = card == "random"
                if randomType then
                    -- all the squad's random ships are the same (p29), so the card is drawn once; a squad has one
                    -- large ship at most (p30): if the card is a large ship and the squad already has one, the
                    -- others draw again (once, so they stay the same as each other)
                    randomPilot = randomPilot or Squads.drawPilotCard(deck, rng, randomOk, used)
                    if not randomPilot then error("No Imperial pilot cards left for squad " .. squad.name) end
                    local pilot = randomPilot
                    if Squads.isLarge(deck, pilot.card) then
                        if large then
                            redrawn = redrawn or Squads.drawPilotCard(deck, rng, function(p)
                                return randomOk(p) and not Squads.isLarge(deck, p.card)
                            end, used)
                            if not redrawn then error("No small-ship Imperial pilot cards left for squad " .. squad.name) end
                            pilot = redrawn
                        else
                            large = true
                        end
                    end
                    card = pilot.card
                    if not drawn[card] and not squad.noCard then
                        drawn[card] = missionCard(card, function() return pilot end)
                    end
                end
                if not deck.ai[card] then error("Unknown AI ship " .. tostring(card)) end
                if not drawn[card] then
                    if card == "tie-fighter" then
                        -- TIE Fighters are always Academy Pilots (p30)
                        drawn[card] = Squads.pilotsFor(deck, card)[1] or Squads.noCardPilot(deck, card)
                    elseif squad.noCard then
                        drawn[card] = Squads.noCardPilot(deck, card)
                    else
                        -- a specific type: draw until a card of that type comes up (p30)
                        drawn[card] = missionCard(card, function()
                            local pool = Squads.pilotsFor(deck, card)
                            local fresh = {}
                            for _, p in ipairs(pool) do
                                if not used[Squads.cardKey(p)] then fresh[#fresh + 1] = p end
                            end
                            local pilot = rng:pick(#fresh > 0 and fresh or pool)
                            used[Squads.cardKey(pilot)] = true
                            return pilot
                        end)
                    end
                end
                local pilot = drawn[card]
                local init, abilities = Squads.pilotFor(pilot, t.elite, rebelInit)
                ships[#ships + 1] = {
                    name = Squads.shipName(squad.name, #ships + 1),
                    number = number,
                    squad = squad.name,
                    card = card,
                    elite = t.elite,
                    init = init,
                    pilot = pilot.id,
                    pilotNumber = pilot.number,
                    pilotCardId = pilot.cardId,
                    abilities = abilities,
                    shields = t.shields,
                    behaviour = squad.ai,
                    fleeEdge = squad.fleeEdge,
                    random = randomType,
                    noCard = squad.noCard == true,
                }
                number = number + 1
            end
            out[#out + 1] = { squad = squad, ships = ships }
        end
    end
    return out, typeCards
end

-- Formations

--- Formation offsets (forward, right) for n ships of a base size: square formations, about 2 cm apart (p18).
function Squads.formationOffsets(n, base)
    local s = base + 20
    if n == 1 then return { { f = 0, r = 0 } } end
    if n == 2 then return { { f = 0, r = -s / 2 }, { f = 0, r = s / 2 } } end
    -- front row first (lowest numbers lead), then the back row along the edge
    local out = { { f = s / 2, r = -s / 2 }, { f = s / 2, r = s / 2 }, { f = -s / 2, r = -s / 2 }, { f = -s / 2, r = s / 2 } }
    if n == 3 then return { { f = s / 2, r = 0 }, out[3], out[4] } end
    return out
end

--- Keeps a pose's base on the board.
local function clampPose(p, base)
    local m = base * math.sqrt(2) / 2 + 1
    local B = Geometry.BOARD
    return { x = math.min(B - m, math.max(m, p.x)), y = math.min(B - m, math.max(m, p.y)), h = p.h }
end

--- The formations a squad flies in (p18-19): each type is its own formation, side by side, and its ships
--- share their Initiative too; no formation has more than 4 ships. Returns a list of lists of ships.
function Squads.formations(ships)
    local keys, groups = {}, {}
    for _, s in ipairs(ships) do
        local k = s.card .. ":" .. s.init
        if not groups[k] then
            groups[k] = {}
            keys[#keys + 1] = k
        end
        table.insert(groups[k], s)
    end
    local list = {}
    for _, k in ipairs(keys) do
        local g = groups[k]
        table.sort(g, function(a, b) return a.number < b.number end)
        for i = 1, #g, 4 do
            local chunk = {}
            for j = i, math.min(i + 3, #g) do chunk[#chunk + 1] = g[j] end
            list[#list + 1] = chunk
        end
    end
    return list
end

--- Places a squad's ships in formation at a vector ({ x, y, h }), sliding each inward until clear of the
--- `occupied` polygons (obstacles and ships already down; the ships placed here are added to it).
--- Sets each ship's `pose` and `formation`, and returns the ships.
function Squads.deploy(ships, vector, deck, occupied)
    occupied = occupied or {}
    local list = Squads.formations(ships)
    local offset = -((#list - 1) * 130) / 2
    for gi, group in ipairs(list) do
        local ai = deck.ai[group[1].card]
        local base = Squads.BASE_MM[ai and ai.size or "small"] or 40
        local centre = Geometry.localPoint(vector, 0, offset)
        centre.h = vector.h
        local slots = Squads.formationOffsets(#group, base)
        for i, s in ipairs(group) do
            local p = Geometry.localPoint(centre, slots[i].f, slots[i].r)
            local pose = clampPose({ x = p.x, y = p.y, h = vector.h }, base)
            local d = Geometry.dirOf(vector.h)
            for _ = 1, 40 do
                local poly = Geometry.square(pose, base)
                local hit = false
                for _, o in ipairs(occupied) do
                    if Geometry.overlaps(poly, o) then
                        hit = true
                        break
                    end
                end
                if not hit then break end
                pose = clampPose({ x = pose.x + d.x * 10, y = pose.y + d.y * 10, h = vector.h }, base)
            end
            s.pose = pose
            s.base = base
            s.formation = s.squad .. ":" .. s.card .. ":" .. gi
            occupied[#occupied + 1] = Geometry.square(pose, base)
        end
        offset = offset + 130
    end
    return ships
end

return Squads

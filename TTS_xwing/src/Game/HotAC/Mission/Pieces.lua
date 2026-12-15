-- The TTS pieces a HOTAC mission is played with: which object in which bag stands for each
-- obstacle, emplacement and token the xwing-hotac engine places, and which X-Wing pilot each
-- Imperial AI ship and allied ship is spawned as. Pure data.

local Pieces = {}

--- The engine's asteroid and debris shapes (MissionData.shapes, traced from this mod's own meshes)
--- by xws id: the piece's name in the Obstacles bag, and where the outline's centre is from the
--- mesh's pivot, in mm in the piece's own frame (x east, y south at rotation 0). Measured from
--- assets/models/obstacles/*-model.obj (Test/HotAC/MissionPieces_spec.lua checks them).
Pieces.OBSTACLES = {
    coreasteroid5 = { name = "Asteroid 1", offset = { -3.5, -0.5 } },
    coreasteroid4 = { name = "Asteroid 2", offset = { -2.0, 0.8 } },
    coreasteroid1 = { name = "Asteroid 3", offset = { -1.0, -0.2 } },
    coreasteroid3 = { name = "Asteroid 4", offset = { -2.6, 0.9 } },
    coreasteroid2 = { name = "Asteroid 5", offset = { -0.6, 0.5 } },
    coreasteroid0 = { name = "Asteroid 6", offset = { 1.3, 0.0 } },
    core2asteroid4 = { name = "TFA Asteroid 1", offset = { -1.3, -1.7 } },
    core2asteroid5 = { name = "TFA Asteroid 2", offset = { -0.5, 0.2 } },
    core2asteroid3 = { name = "TFA Asteroid 3", offset = { -0.2, -4.4 } },
    core2asteroid0 = { name = "TFA Asteroid 4", offset = { -1.0, -0.1 } },
    core2asteroid1 = { name = "TFA Asteroid 5", offset = { 3.1, 1.5 } },
    core2asteroid2 = { name = "TFA Asteroid 6", offset = { -0.5, -0.6 } },
    yt2400debris2 = { name = "Debrisfield 1", offset = { 0.0, 0.1 } },
    vt49decimatordebris1 = { name = "Debrisfield 2", offset = { -0.2, 2.4 } },
    vt49decimatordebris2 = { name = "Debrisfield 3", offset = { -0.7, 1.4 } },
    vt49decimatordebris0 = { name = "Debrisfield 4", offset = { -3.1, 4.7 } },
    yt2400debris1 = { name = "Debrisfield 5", offset = { -1.1, 5.3 } },
    yt2400debris0 = { name = "Debrisfield 6", offset = { 2.4, 1.5 } },
}

--- HOTAC's ten ion clouds, in the HOTAC Obstacles bag. Their outlines are measured on the table
--- when they're first put down (MissionSetup), so they needn't match the engine's printed tiles.
Pieces.CLOUDS = {
    "Cloud 1", "Cloud 2", "Cloud 3", "Cloud 4", "Cloud 5", "Cloud 6",
    "Cloud Edge 1", "Cloud Edge 2", "Cloud Edge 3", "Cloud Edge 4",
}
--- The core game's gas clouds, in the Obstacles bag: used if the HOTAC bag's clouds can't be found.
Pieces.GAS_CLOUDS = { "Gas Cloud 1", "Gas Cloud 2", "Gas Cloud 3", "Gas Cloud 4", "Gas Cloud 5", "Gas Cloud 6" }

--- Emplacements (Mission Pack p32-33) by the engine's type: the HOTAC Obstacles bag's piece.
Pieces.EMPLACEMENTS = {
    fuel = "Fuel Tank",
    command = "Command Center",
    shield = "Shield Generator",
    sensor = "Sensor Array",
    relay = "Sensor Array",
    cargo = "Cargo Container",
    turbolaser = "Turbolaser",
    beacon = "Beacon",
}

Pieces.MINEFIELD = "Minefield"
Pieces.TRACKING_TOKEN = "Tracking Token"
--- Tokens by the engine's kind: the HOTAC Obstacles bag's piece (the Escape Pod and Container are put
--- down when a scan finds them)
Pieces.TOKENS = {
    tracking = Pieces.TRACKING_TOKEN,
    pod = "Escape Pod",
    container = "Container",
}

--- The X-Wing pilot each Imperial AI card's ship is spawned as (its Initiative and abilities come
--- from the HOTAC Imperial pilot card it drew).
Pieces.IMPERIAL_PILOTS = {
    ["tie-fighter"] = "academypilot",
    ["tie-interceptor"] = "alphasquadronpilot",
    ["tie-advanced"] = "tempestsquadronpilot",
    ["tie-advanced-v1"] = "baronoftheempire",
    ["tie-bomber"] = "scimitarsquadronpilot",
    ["tie-defender"] = "deltasquadronpilot",
    ["tie-phantom"] = "sigmasquadronace",
    ["lambda"] = "omicrongrouppilot",
    ["vt-49"] = "patrolleader",
}

--- The AI sheet (Imperial AI Sheets bag, assets/Items/aisheets/<name>.JPG) shown for each AI card. The TIE
--- Advanced v1 has none.
Pieces.AI_SHEETS = {
    ["tie-fighter"] = "TIE-Ln-Fighter",
    ["tie-interceptor"] = "TIE-Interceptor",
    ["tie-advanced"] = "TIE-Advanced-x1",
    ["tie-bomber"] = "TIE-sa-Bomber",
    ["tie-defender"] = "TIE-d-Defender",
    ["tie-phantom"] = "TIE-ph-Phantom",
    ["lambda"] = "Lambda-Class-T-4A-Shuttle",
    ["vt-49"] = "VT-49-Decimator",
}

--- The Imperial Pilot deck in this mod: the 24-card deck (v2.1 cards) in Shaun Tiernan's HotAC bag,
--- found by its cards' back (`back`, part of its BackURL). Its cards have no names, so `cards` says
--- which of the engine's pilots (MissionData.pilotDeck) each one is, by its CardID. It has 4 cards each
--- of 6 ship types, and none for the VT-49 Decimator or the TIE Advanced v1. Its Lambda Shuttle cards are
--- the engine's p12-1, p12-2 and p12-3 twice (it has no p12-4), its Bombers p7-3 to p8-4 less p8-1 and
--- p8-2, and its Interceptors p6-1 to p6-4. Read off the cards' pictures.
Pieces.IMPERIAL_PILOT_DECK = {
    back = "1011563432455563489",
    cards = {
        { id = 133900, pilot = "t-4a-lambda-class-shuttle-p12-1" },
        { id = 134000, pilot = "t-4a-lambda-class-shuttle-p12-2" },
        { id = 155500, pilot = "t-4a-lambda-class-shuttle-p12-3" },
        { id = 134200, pilot = "t-4a-lambda-class-shuttle-p12-3" },
        { id = 134300, pilot = "tie-advanced-p9-2" },
        { id = 134400, pilot = "tie-advanced-p9-1" },
        { id = 134500, pilot = "tie-advanced-p9-3" },
        { id = 134600, pilot = "tie-advanced-p9-4" },
        { id = 134700, pilot = "tie-bomber-p7-3" },
        { id = 134800, pilot = "tie-bomber-p7-4" },
        { id = 134900, pilot = "tie-bomber-p8-3" },
        { id = 135000, pilot = "tie-bomber-p8-4" },
        { id = 135100, pilot = "tie-defender-p10-1" },
        { id = 135200, pilot = "tie-defender-p10-2" },
        { id = 135300, pilot = "tie-defender-p10-3" },
        { id = 135400, pilot = "tie-defender-p10-4" },
        { id = 135500, pilot = "tie-interceptor-p6-3" },
        { id = 135600, pilot = "tie-interceptor-p6-1" },
        { id = 135700, pilot = "tie-interceptor-p6-4" },
        { id = 135800, pilot = "tie-interceptor-p6-2" },
        { id = 135900, pilot = "tie-phantom-p11-1" },
        { id = 136000, pilot = "tie-phantom-p11-2" },
        { id = 136100, pilot = "tie-phantom-p11-3" },
        { id = 136200, pilot = "tie-phantom-p11-4" },
    },
}

--- Hull where the HOTAC AI statcard differs from the X-Wing ship (the TIE Advanced v1's card prints 3).
Pieces.IMPERIAL_HULL = {
    ["tie-advanced-v1"] = 3,
}

--- The X-Wing pilot each allied ship (flown by the players) is spawned as, by the engine's ship type.
Pieces.ALLY_PILOTS = {
    ["HWK-290"] = "rebelscout",
    ["YT-1300"] = "outerrimsmuggler",
    ["GR-75 Medium Transport"] = "echobaseevacuees",
}

--- The pieces' sizes in mm where the engine gives none: what a marker stands in for.
Pieces.MARKER_MM = { tile = 85.4, bay = 30, shuttle = 60 }

return Pieces

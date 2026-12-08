-- The TTS pieces for the engine's obstacle outlines, and the board mapping. Pure Lua.
local lu = require("Test.luaunit")
local Loader = require("Test.Offline.Loader")
local Data = require("Game.HotAC.Mission.MissionData")
local Pieces = require("Game.HotAC.Mission.Pieces")
local Board = require("Game.HotAC.Mission.Board")
local Geometry = require("Game.HotAC.Mission.Geometry")

-- The obstacles' meshes and their scale in the Obstacles bag (debris fields are scaled 1.1)
local MESHES = {
    ["Asteroid 1"] = "Core1", ["Asteroid 2"] = "Core2", ["Asteroid 3"] = "Core3", ["Asteroid 4"] = "Core4",
    ["Asteroid 5"] = "Core5", ["Asteroid 6"] = "Core6",
    ["TFA Asteroid 1"] = "TFA1", ["TFA Asteroid 2"] = "TFA2", ["TFA Asteroid 3"] = "TFA3", ["TFA Asteroid 4"] = "TFA4",
    ["TFA Asteroid 5"] = "TFA5", ["TFA Asteroid 6"] = "TFA6",
    ["Debrisfield 1"] = "Debris1", ["Debrisfield 2"] = "Debris2", ["Debrisfield 3"] = "Debris3",
    ["Debrisfield 4"] = "Debris4", ["Debrisfield 5"] = "Debris5", ["Debrisfield 6"] = "Debris6",
}

--- A mesh's footprint box in mm, at rotation 0 (TTS negates an OBJ's x; y grows south)
local function meshBox(file, scale)
    local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
    for line in io.lines(file) do
        local x, _, z = line:match("^v%s+(%S+)%s+(%S+)%s+(%S+)")
        if x then
            local mx, my = -tonumber(x) * scale / Board.MM, -tonumber(z) * scale / Board.MM
            x0, x1, y0, y1 = math.min(x0, mx), math.max(x1, mx), math.min(y0, my), math.max(y1, my)
        end
    end
    return x0, x1, y0, y1
end

local TestMissionPieces = {}

-- Each outline's centre is where Pieces says it is from the mesh's pivot: the piece is put down
-- by its pivot so that its outline lands where the layout put it
function TestMissionPieces:test_obstacle_offsets_match_the_meshes()
    for _, kind in ipairs({ "asteroid", "debris" }) do
        for _, shape in ipairs(Data.shapes[kind]) do
            local piece = Pieces.OBSTACLES[shape.name]
            local file = Loader.repoRoot .. "/assets/models/obstacles/" .. MESHES[piece.name] .. "-model.obj"
            local x0, x1, y0, y1 = meshBox(file, kind == "debris" and 1.1 or 1.0)
            local b = Geometry.box(Geometry.placeShape(shape.poly, { x = 0, y = 0, h = 0 }))
            local dx = ((x0 - b.x0) + (x1 - b.x1)) / 2
            local dy = ((y0 - b.y0) + (y1 - b.y1)) / 2
            lu.assertAlmostEquals(piece.offset[1], dx, 0.4, piece.name .. " x")
            lu.assertAlmostEquals(piece.offset[2], dy, 0.4, piece.name .. " y")
        end
    end
end

function TestMissionPieces:test_the_board_maps_onto_the_hotac_mat()
    -- the board's corners are the HotAC layout's board edges
    local nw = Board.toWorld(0, 0)
    local se = Board.toWorld(Board.SIZE, Board.SIZE)
    lu.assertAlmostEquals(-19.63, nw[1], 0.1)
    lu.assertAlmostEquals(16.63, nw[3], 0.1)
    lu.assertAlmostEquals(13.63, se[1], 0.1)
    lu.assertAlmostEquals(-16.63, se[3], 0.1)
    local x, y = Board.fromWorld({ x = nw[1], z = nw[3] })
    lu.assertAlmostEquals(0, x, 1e-9)
    lu.assertAlmostEquals(0, y, 1e-9)
end

function TestMissionPieces:test_headings_turn_the_same_way_on_the_table()
    -- engine: clockwise from north, y south. TTS: rotation about y is clockwise from above, z north.
    local dx, dy = Board.turn(0, -10, 90) -- a point north of the centre, turned a quarter
    lu.assertAlmostEquals(10, dx, 1e-9)    -- ends up east
    lu.assertAlmostEquals(0, dy, 1e-9)
    local p = Geometry.placeShape({ { 0, -10 } }, { x = 0, y = 0, h = 90 })[1]
    lu.assertAlmostEquals(dx, p.x, 1e-9)
    lu.assertAlmostEquals(dy, p.y, 1e-9)
    -- ships face their base's -z: heading north is a rotation of 180
    lu.assertEquals(180, Board.shipRotY(0))
    lu.assertEquals(270, Board.shipRotY(90))
    lu.assertEquals(90, Board.shipHeading(270))
end

return { TestMissionPieces = TestMissionPieces }

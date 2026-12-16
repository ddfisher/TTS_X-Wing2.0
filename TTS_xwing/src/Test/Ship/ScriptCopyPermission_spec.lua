-- TTS 2.0 stops a script that copies an object whose code could use setLuaScript ("Copying
-- Custom_Model would also copy code that could use setLuaScript to edit more scripts. Review in
-- Chat -> Permissions"). The Spawner copies the composite base prototype for every ship it puts
-- down (squads and HOTAC missions alike), so the base's script, with everything it requires, must
-- not mention it. The base's "Spawn Customizer" item asks Global to put the customizer down instead.
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")
local Loader = require("Test.Offline.Loader")

-- The object scripts that Global copies (clone / spawnObjectData) when it puts pieces down
local COPIED_SCRIPTS = { "Ship.CompositeBase", "Dial.UnassignedDial" }

local function readFile(path)
    local f = assert(io.open(path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

--- The sources a script is bundled from: its own and every module it requires, in turn.
local function bundledSources(rootModule)
    local out, seen, queue = {}, {}, { rootModule }
    while #queue > 0 do
        local name = table.remove(queue, 1)
        local key = name:lower()
        if not seen[key] then
            seen[key] = true
            local path = Loader.resolve(name)
            if path then
                local src = readFile(path)
                out[#out + 1] = { name = name, path = path, src = src }
                for dep in src:gmatch("require%s*%(?%s*[\"']([^\"']+)[\"']") do
                    queue[#queue + 1] = dep
                end
            end
        end
    end
    return out
end

local TestScriptCopyPermission = {}

function TestScriptCopyPermission:test_copied_object_scripts_never_mention_setLuaScript()
    for _, root in ipairs(COPIED_SCRIPTS) do
        local sources = bundledSources(root)
        lu.assertTrue(#sources > 0, root .. " not found")
        for _, s in ipairs(sources) do
            lu.assertNil(s.src:find("setLuaScript", 1, true),
                s.name .. " (bundled into " .. root .. ") mentions setLuaScript; TTS 2.0 would stop Global when it copies it")
        end
    end
end

local function newShip()
    local ship = TTS.newObject({ guid = "aaa111", name = "Red Five", type = "Custom_Model",
        position = { 10, 1, 5 }, rotation = { 0, 90, 0 }, scale = { 2, 2, 2 } })
    ship.setTable("Data", {
        Size = "large",
        mesh = "https://example.invalid/ship.obj",
        texture = 2,
        textures = { "https://example.invalid/a.png", "https://example.invalid/b.png" },
        Config = { States = { { Model = "wings open" }, { Model = "wings closed" } } },
    })
    return ship
end

local function spawnedCustomizer()
    for _, obj in ipairs(TTS.spawned()) do
        if obj.getTable("Configs") ~= nil then return obj end
    end
    return nil
end

function TestScriptCopyPermission:test_spawn_customizer_is_put_down_by_global()
    TTS.reset()
    TTS.newObject({ guid = "8c3322", name = "" })
    TTS.loadGlobal("Global")
    local ship = newShip()
    local base = TTS.loadScript("Ship.CompositeBase", ship)
    base.SpawnCustomizer()

    local customizer = spawnedCustomizer()
    lu.assertNotNil(customizer, "no customizer was spawned")
    lu.assertEquals(require("Ship.ShipCustomizer"), customizer.getLuaScript())
    lu.assertEquals({ "wings open", "wings closed" }, customizer.getTable("Configs"))
    local custom = rawget(customizer, "__state").custom
    lu.assertEquals("https://example.invalid/ship.obj", custom.mesh)
    lu.assertEquals("https://example.invalid/b.png", custom.diffuse)
    -- 3.5 to the ship's left, at half the ship's scale (a large ship)
    -- (turned 90°, the ship's right points along -z, so its left is +z)
    local pos = customizer.getPosition()
    lu.assertAlmostEquals(10, pos.x, 1e-6)
    lu.assertAlmostEquals(8.5, pos.z, 1e-6)
    lu.assertAlmostEquals(1, customizer.getScale().x, 1e-6)
end

return { TestScriptCopyPermission = TestScriptCopyPermission }

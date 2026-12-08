--[[
    Runs the mod's Lua tests outside Tabletop Simulator, with plain Lua 5.2
    (TTS runs MoonSharp, a Lua 5.2 interpreter).

        lua5.2 TTS_xwing/src/Test/Offline/run.lua            -- every test
        lua5.2 TTS_xwing/src/Test/Offline/run.lua -p Layout  -- tests whose names match
        lua5.2 TTS_xwing/src/Test/Offline/run.lua -v         -- verbose

    It runs every file under TTS_xwing/src/Test/ named *_spec.lua (each returns
    a table of LuaUnit test classes, by name), plus the older pure-logic tests
    listed below. Arguments are passed on to LuaUnit. Exits non-zero if a test
    fails. See Test/Offline/README.md.
]]

local function dirname(path)
    return path:match("^(.*)[/\\][^/\\]*$") or "."
end

local here = dirname(arg and arg[0] or "Test/Offline/run.lua")
package.path = here .. "/?.lua;" .. package.path
local Loader = require("Loader")
package.loaded["Loader"] = nil

-- From here on, `require` resolves mod modules like the TTS bundler does.
local loaded = Loader.installGlobalRequire()
loaded["test.offline.loader"] = Loader

local lu = require("Test.luaunit")
-- Tests written for the in-TTS runner use the same LuaUnit outside TTS.
Loader.shared["test.luaunit_tts"] = lu
Loader.shared["test.luaunit"] = lu

local TTS = require("Test.Offline.TTS")
Loader.shared["test.offline.tts"] = TTS
Loader.shared["test.offline.loader"] = Loader
-- the VSCode TTS plugin's console module, which Global requires
Loader.shared["vscode/console"] = true

-- Older tests that don't need TTS (by class name -> module)
local legacy = {
    TestMath = "Test.TTS_lib.TestMath",
    TestString = "Test.TTS_lib.TestString",
    TestTable = "Test.TTS_lib.TestTable",
    TestVector = "Test.TTS_lib.TestVector",
    TestMoveDataCoreDecode = "Test.Game.Mechanic.MoveData_CoreDecode_Test",
    TestMoveDataRollDecode = "Test.Game.Mechanic.MoveData_RollDecode_Test",
    TestMoveDataRollScale = "Test.Game.Mechanic.MoveData_RollScale_Test",
}

local failedToLoad = {}

local function register(name, class, source)
    if type(class) ~= "table" then
        table.insert(failedToLoad, source .. ": " .. name .. " is not a table of tests")
        return
    end
    if _G[name] ~= nil and _G[name] ~= class then
        table.insert(failedToLoad, source .. ": test class " .. name .. " is defined twice")
        return
    end
    _G[name] = class
end

for name, module in pairs(legacy) do
    TTS.reset()
    local ok, result = pcall(require, module)
    if ok then
        register(name, type(result) == "table" and result or _G[name], module)
    else
        table.insert(failedToLoad, module .. ": " .. tostring(result))
    end
end

for _, rel in ipairs(Loader.find("^Test/.*_spec%.lua$")) do
    local module = rel:gsub("%.lua$", ""):gsub("/", ".")
    TTS.reset()
    local ok, result = pcall(require, module)
    if not ok then
        table.insert(failedToLoad, rel .. ": " .. tostring(result))
    elseif type(result) ~= "table" then
        table.insert(failedToLoad, rel .. ": should return a table of test classes, by name")
    else
        for name, class in pairs(result) do
            register(name, class, rel)
        end
    end
end

-- Every test starts with an empty TTS world
local runner = lu.LuaUnit.new()
local originalSetUp = lu.LuaUnit.execOneFunction
lu.LuaUnit.execOneFunction = function(self, className, methodName, classInstance, methodInstance)
    TTS.reset()
    return originalSetUp(self, className, methodName, classInstance, methodInstance)
end

for _, problem in ipairs(failedToLoad) do
    io.stderr:write("Could not load tests: " .. problem .. "\n")
end

local status = runner:runSuite(table.unpack(arg or {}))
if #failedToLoad > 0 and status == 0 then
    status = 1
end
os.exit(status)

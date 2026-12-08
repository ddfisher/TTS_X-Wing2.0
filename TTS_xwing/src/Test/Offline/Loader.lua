--[[
    Module loading for running the mod's Lua outside Tabletop Simulator.

    In TTS, every object script is bundled (luabundle) from `require()`s that
    resolve against two roots: the repository root (for `TTS_lib.*`) and
    `TTS_xwing/src` (for everything else). The mod is developed on Windows, so
    module names are matched case-insensitively (`TTS_Lib` and `TTS_lib` are
    the same module), and some modules end in `.ttslua`.

    Each object script in TTS has its own global environment, and the modules it
    requires share that environment. `Loader.newRequire(env)` reproduces that:
    modules it loads run with `env` as their globals and are cached per
    environment, the way each bundled object script has its own copy.
]]

local Loader = {}

local function dirname(path)
    return path:match("^(.*)[/\\][^/\\]*$") or "."
end

local function normalizeSlashes(path)
    return (path:gsub("\\", "/"))
end

-- This file is TTS_xwing/src/Test/Offline/Loader.lua
local thisFile = normalizeSlashes(debug.getinfo(1, "S").source:sub(2))
Loader.srcRoot = dirname(dirname(dirname(thisFile)))  -- TTS_xwing/src
Loader.repoRoot = dirname(dirname(Loader.srcRoot))    -- repository root
Loader.roots = { Loader.srcRoot, Loader.repoRoot }
Loader.extensions = { ".lua", ".ttslua" }

local function listFiles(root)
    local files = {}
    local isWindows = package.config:sub(1, 1) == "\\"
    local cmd
    if isWindows then
        cmd = 'dir /s /b /a-d "' .. root:gsub("/", "\\") .. '"'
    else
        cmd = 'find "' .. root .. '" -type f \\( -name "*.lua" -o -name "*.ttslua" \\) -not -path "*/.git/*"'
    end
    local pipe = assert(io.popen(cmd))
    for line in pipe:lines() do
        table.insert(files, normalizeSlashes(line))
    end
    pipe:close()
    return files
end

-- lower-cased path relative to a root -> real path, first root wins
local index = nil

local function buildIndex()
    index = {}
    for _, root in ipairs(Loader.roots) do
        local prefix = root .. "/"
        for _, file in ipairs(listFiles(root)) do
            if file:sub(1, #prefix) == prefix then
                local rel = file:sub(#prefix + 1):lower()
                if index[rel] == nil then
                    index[rel] = file
                end
            end
        end
    end
end

--- Real path of a module, or nil
function Loader.resolve(name)
    if index == nil then buildIndex() end
    local rel = name:gsub("%.", "/"):lower()
    for _, ext in ipairs(Loader.extensions) do
        local path = index[rel .. ext]
        if path then return path end
    end
    return nil
end

--- All indexed files whose path relative to TTS_xwing/src matches a Lua pattern
function Loader.find(pattern)
    if index == nil then buildIndex() end
    local found = {}
    local prefix = Loader.srcRoot .. "/"
    for _, path in pairs(index) do
        if path:sub(1, #prefix) == prefix then
            local rel = path:sub(#prefix + 1)
            if rel:match(pattern) then
                table.insert(found, rel)
            end
        end
    end
    table.sort(found)
    return found
end

-- Modules every environment shares instead of loading its own copy
Loader.shared = {}

-- For names that aren't mod modules (Lua's own libraries)
Loader.fallbackRequire = nil

--- A `require` whose modules run with `env` as their globals.
--- @param env table the script's global environment
--- @param loaded table? the cache of loaded modules (default: a new one)
function Loader.newRequire(env, loaded)
    loaded = loaded or {}
    local loading = {}
    return function(name)
        local key = name:lower()
        if loaded[key] ~= nil then
            return loaded[key]
        end
        if Loader.shared[key] ~= nil then
            return Loader.shared[key]
        end
        if loading[key] then
            error("circular require of module '" .. name .. "'", 2)
        end
        local path = Loader.resolve(name)
        if path == nil and Loader.fallbackRequire ~= nil then
            local ok, result = pcall(Loader.fallbackRequire, name)
            if ok then
                loaded[key] = result
                return result
            end
        end
        if path == nil then
            error("module '" .. name .. "' not found under " .. table.concat(Loader.roots, " or "), 2)
        end
        local chunk, err = loadfile(path, "t", env)
        if chunk == nil then
            error(err, 2)
        end
        loading[key] = true
        local ok, result = pcall(chunk, name)
        loading[key] = nil
        if not ok then
            error(result, 0)
        end
        if result == nil then
            result = true
        end
        loaded[key] = result
        return result
    end
end

--- Make the plain global `require` resolve mod modules the TTS way.
function Loader.installGlobalRequire()
    local loaded = {}
    Loader.fallbackRequire = Loader.fallbackRequire or _G.require
    _G.require = Loader.newRequire(_G, loaded)
    return loaded
end

return Loader

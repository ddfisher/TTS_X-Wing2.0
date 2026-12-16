--[[
    A stand-in for the Tabletop Simulator scripting API, for running the mod's
    Lua outside TTS (see Test/Offline/README.md).

    It keeps a small simulated world: objects with GUIDs, bags with contents,
    a frame clock for Wait and coroutines, and a record of chat messages. It
    covers what the mod's tests have needed so far; extend it when a test
    calls something it doesn't have (a missing method errors as a call to nil).

        local TTS = require("Test.Offline.TTS")
        TTS.reset()                          -- a fresh, empty world
        local obj = TTS.newObject({ name = "Bag", type = "Bag" })
        TTS.step(10)                         -- advance 10 frames
        TTS.messages                         -- everything printed to chat
]]

local Loader = require("Test.Offline.Loader")

local TTS = {}

------------------------------------------------------------------------------
-- JSON (TTS's JSON.encode / JSON.decode)
------------------------------------------------------------------------------

local JSON = {}

local escapes = { ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
            return false
        end
        n = n + 1
    end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true, n
end

local function encodeValue(v, out)
    local t = type(v)
    if v == nil then
        table.insert(out, "null")
    elseif t == "boolean" then
        table.insert(out, tostring(v))
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            table.insert(out, "null")
        elseif math.floor(v) == v and math.abs(v) < 1e15 then
            table.insert(out, string.format("%d", v))
        else
            table.insert(out, string.format("%.14g", v))
        end
    elseif t == "string" then
        table.insert(out, '"' .. v:gsub('[%c"\\]', function(c)
            return escapes[c] or string.format("\\u%04x", c:byte())
        end) .. '"')
    elseif t == "table" then
        local mt = getmetatable(v)
        if mt and mt.__tojson then
            return encodeValue(mt.__tojson(v), out)
        end
        local array, n = isArray(v)
        if array and n > 0 then
            table.insert(out, "[")
            for i = 1, n do
                if i > 1 then table.insert(out, ",") end
                encodeValue(v[i], out)
            end
            table.insert(out, "]")
        elseif array then
            table.insert(out, "[]")
        else
            local keys = {}
            for k in pairs(v) do table.insert(keys, tostring(k)) end
            table.sort(keys)
            table.insert(out, "{")
            for i, k in ipairs(keys) do
                if i > 1 then table.insert(out, ",") end
                encodeValue(k, out)
                table.insert(out, ":")
                local value = v[k]
                if value == nil then value = v[tonumber(k)] end
                encodeValue(value, out)
            end
            table.insert(out, "}")
        end
    else
        error("JSON.encode: can't encode a " .. t)
    end
end

function JSON.encode(v)
    local out = {}
    encodeValue(v, out)
    return table.concat(out)
end

JSON.encode_pretty = JSON.encode

local function decodeError(str, pos, msg)
    error(string.format("JSON.decode: %s at character %d", msg, pos), 0)
end

local function skip(str, pos)
    return str:find("[^ \t\r\n]", pos) or #str + 1
end

local decodeValue

local function decodeString(str, pos)
    local parts = {}
    local i = pos + 1
    while true do
        local c = str:sub(i, i)
        if c == "" then decodeError(str, pos, "unterminated string") end
        if c == '"' then
            return table.concat(parts), i + 1
        elseif c == "\\" then
            local e = str:sub(i + 1, i + 1)
            local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
            if map[e] then
                table.insert(parts, map[e])
                i = i + 2
            elseif e == "u" then
                local code = tonumber(str:sub(i + 2, i + 5), 16) or decodeError(str, i, "bad \\u escape")
                if code >= 0xD800 and code <= 0xDBFF and str:sub(i + 6, i + 7) == "\\u" then
                    local low = tonumber(str:sub(i + 8, i + 11), 16)
                    code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
                    i = i + 12
                else
                    i = i + 6
                end
                -- UTF-8 encode
                if code < 0x80 then
                    table.insert(parts, string.char(code))
                elseif code < 0x800 then
                    table.insert(parts, string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40))
                elseif code < 0x10000 then
                    table.insert(parts, string.char(0xE0 + math.floor(code / 0x1000),
                        0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40))
                else
                    table.insert(parts, string.char(0xF0 + math.floor(code / 0x40000),
                        0x80 + math.floor(code / 0x1000) % 0x40, 0x80 + math.floor(code / 0x40) % 0x40,
                        0x80 + code % 0x40))
                end
            else
                decodeError(str, i, "bad escape")
            end
        else
            local j = str:find('["\\]', i) or #str + 1
            table.insert(parts, str:sub(i, j - 1))
            i = j
        end
    end
end

decodeValue = function(str, pos)
    pos = skip(str, pos)
    local c = str:sub(pos, pos)
    if c == "{" then
        local obj = {}
        pos = skip(str, pos + 1)
        if str:sub(pos, pos) == "}" then return obj, pos + 1 end
        while true do
            pos = skip(str, pos)
            if str:sub(pos, pos) ~= '"' then decodeError(str, pos, "expected a key") end
            local key
            key, pos = decodeString(str, pos)
            pos = skip(str, pos)
            if str:sub(pos, pos) ~= ":" then decodeError(str, pos, "expected ':'") end
            obj[key], pos = decodeValue(str, pos + 1)
            pos = skip(str, pos)
            local d = str:sub(pos, pos)
            if d == "}" then return obj, pos + 1 end
            if d ~= "," then decodeError(str, pos, "expected ',' or '}'") end
            pos = pos + 1
        end
    elseif c == "[" then
        local arr = {}
        pos = skip(str, pos + 1)
        if str:sub(pos, pos) == "]" then return arr, pos + 1 end
        local n = 0
        while true do
            n = n + 1
            arr[n], pos = decodeValue(str, pos)
            pos = skip(str, pos)
            local d = str:sub(pos, pos)
            if d == "]" then return arr, pos + 1 end
            if d ~= "," then decodeError(str, pos, "expected ',' or ']'") end
            pos = pos + 1
        end
    elseif c == '"' then
        return decodeString(str, pos)
    elseif str:sub(pos, pos + 3) == "true" then
        return true, pos + 4
    elseif str:sub(pos, pos + 4) == "false" then
        return false, pos + 5
    elseif str:sub(pos, pos + 3) == "null" then
        return nil, pos + 4
    else
        local num = str:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if num == nil or num == "" then decodeError(str, pos, "unexpected character") end
        return tonumber(num), pos + #num
    end
end

function JSON.decode(str)
    if type(str) ~= "string" or str:match("^%s*$") then
        return nil
    end
    local value, pos = decodeValue(str, 1)
    pos = skip(str, pos)
    if pos <= #str then decodeError(str, pos, "trailing characters") end
    return value
end

TTS.JSON = JSON

------------------------------------------------------------------------------
-- Vector and Color
------------------------------------------------------------------------------

local Vector = {}
local VectorMT = {}
local axisOf = { "x", "y", "z" }

local function vec(x, y, z)
    if type(x) == "table" then
        local t = x
        x = t.x or t[1]
        y = t.y or t[2]
        z = t.z or t[3]
    end
    return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VectorMT)
end

VectorMT.__index = function(v, k)
    if axisOf[k] then return rawget(v, axisOf[k]) end
    return Vector[k]
end
VectorMT.__newindex = function(v, k, value)
    if axisOf[k] then k = axisOf[k] end
    rawset(v, k, value)
end
VectorMT.__add = function(a, b) a, b = vec(a), vec(b); return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
VectorMT.__sub = function(a, b) a, b = vec(a), vec(b); return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
VectorMT.__mul = function(a, b)
    if type(a) == "number" then a, b = b, a end
    if type(b) == "number" then return vec(a.x * b, a.y * b, a.z * b) end
    a, b = vec(a), vec(b)
    return vec(a.x * b.x, a.y * b.y, a.z * b.z)
end
VectorMT.__div = function(a, b) return vec(a.x / b, a.y / b, a.z / b) end
VectorMT.__unm = function(a) return vec(-a.x, -a.y, -a.z) end
VectorMT.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
VectorMT.__tostring = function(v) return string.format("%s, %s, %s", v.x, v.y, v.z) end
VectorMT.__tojson = function(v) return { x = v.x, y = v.y, z = v.z } end

function Vector.copy(v) return vec(v.x, v.y, v.z) end
function Vector.magnitude(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
function Vector.sqrMagnitude(v) return v.x * v.x + v.y * v.y + v.z * v.z end
function Vector.normalized(v) local m = Vector.magnitude(v); return m == 0 and vec(0, 0, 0) or v / m end
function Vector.dot(a, b) b = vec(b); return a.x * b.x + a.y * b.y + a.z * b.z end
function Vector.cross(a, b) b = vec(b); return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
function Vector.lerp(a, b, t)
    b = vec(b)
    return vec(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
end
function Vector.distance(a, b) return Vector.magnitude(vec(a) - vec(b)) end
function Vector.equals(a, b, margin)
    margin = margin or 1e-3
    b = vec(b)
    return math.abs(a.x - b.x) <= margin and math.abs(a.y - b.y) <= margin and math.abs(a.z - b.z) <= margin
end
function Vector.get(v) return v.x, v.y, v.z end
function Vector.set(v, x, y, z) rawset(v, "x", x or v.x); rawset(v, "y", y or v.y); rawset(v, "z", z or v.z); return v end
function Vector.add(a, b) b = vec(b); return a:set(a.x + b.x, a.y + b.y, a.z + b.z) end
function Vector.sub(a, b) b = vec(b); return a:set(a.x - b.x, a.y - b.y, a.z - b.z) end
function Vector.scale(a, s)
    if type(s) == "number" then return a:set(a.x * s, a.y * s, a.z * s) end
    s = vec(s)
    return a:set(a.x * s.x, a.y * s.y, a.z * s.z)
end
function Vector.rotateOver(v, axis, angle)
    local r = math.rad(angle)
    local c, s = math.cos(r), math.sin(r)
    local x, y, z = v.x, v.y, v.z
    if axis == "x" then
        return v:set(x, y * c - z * s, y * s + z * c)
    elseif axis == "y" then
        return v:set(x * c + z * s, y, -x * s + z * c)
    else
        return v:set(x * c - y * s, x * s + y * c, z)
    end
end

setmetatable(Vector, { __call = function(_, x, y, z) return vec(x, y, z) end })
TTS.Vector = Vector
TTS.isVector = function(v) return getmetatable(v) == VectorMT end

local Color = {}
local ColorMT = {}
local channelOf = { "r", "g", "b", "a" }

local function col(r, g, b, a)
    if type(r) == "table" then
        local t = r
        r, g, b, a = t.r or t[1], t.g or t[2], t.b or t[3], t.a or t[4]
    end
    return setmetatable({ r = r or 0, g = g or 0, b = b or 0, a = a or 1 }, ColorMT)
end
ColorMT.__index = function(c, k)
    if channelOf[k] then return rawget(c, channelOf[k]) end
    return Color[k]
end
ColorMT.__eq = function(a, b) return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a end
ColorMT.__tostring = function(c) return string.format("%s, %s, %s, %s", c.r, c.g, c.b, c.a) end
ColorMT.__tojson = function(c) return { r = c.r, g = c.g, b = c.b, a = c.a } end

local namedColors = {
    White = { 1, 1, 1 }, Brown = { 0.443, 0.231, 0.09 }, Red = { 0.856, 0.1, 0.094 },
    Orange = { 0.956, 0.392, 0.113 }, Yellow = { 0.905, 0.898, 0.172 }, Green = { 0.192, 0.701, 0.168 },
    Teal = { 0.129, 0.694, 0.607 }, Blue = { 0.118, 0.53, 1 }, Purple = { 0.627, 0.125, 0.941 },
    Pink = { 0.96, 0.439, 0.807 }, Grey = { 0.5, 0.5, 0.5 }, Black = { 0.25, 0.25, 0.25 },
}
for name, rgb in pairs(namedColors) do
    Color[name] = col(rgb[1], rgb[2], rgb[3], 1)
end
function Color.fromString(name) return Color[name] end
function Color.copy(c) return col(c.r, c.g, c.b, c.a) end
function Color.get(c) return c.r, c.g, c.b, c.a end
function Color.toHex(c, includeAlpha)
    local function byte(v) return string.format("%02x", math.floor(math.max(0, math.min(1, v)) * 255 + 0.5)) end
    local hex = byte(c.r) .. byte(c.g) .. byte(c.b)
    if includeAlpha ~= false then hex = hex .. byte(c.a) end
    return hex
end
setmetatable(Color, { __call = function(_, r, g, b, a) return col(r, g, b, a) end })
TTS.Color = Color

------------------------------------------------------------------------------
-- The world: objects, frames, messages
------------------------------------------------------------------------------

local world

local function newGuid()
    world.nextGuid = world.nextGuid + 1
    return string.format("%06x", world.nextGuid)
end

local Object = {}
local ObjectMethods = {}

local function toVec(v)
    if v == nil then return nil end
    return vec(v)
end

--- Create an object in the world.
--- props: guid, name, type, tag, description, gm_notes, tags, position, rotation, scale,
---        locked, data (a TTS saved-object table, for bags' ContainedObjects), script
function TTS.newObject(props)
    props = props or {}
    local guid = props.guid or newGuid()
    while world.objects[guid] ~= nil do guid = newGuid() end
    local obj = {
        guid = guid,
        type = props.type or "Generic",
        tag = props.tag or props.type or "Generic",
        name = props.name or "",
        description = props.description or "",
        gm_notes = props.gm_notes or "",
        position = toVec(props.position) or vec(0, 0, 0),
        rotation = toVec(props.rotation) or vec(0, 0, 0),
        scale = toVec(props.scale) or vec(1, 1, 1),
        locked = props.locked or false,
        interactable = true,
        tooltip = true,
        spawning = props.spawning or false,
        resting = true,
        tags = {},
        tables = {},
        vars = {},
        buttons = {},
        inputs = {},
        attachments = {},
        contents = {},
        custom = props.custom or {},
        script_state = props.script_state or "",
        lua_script = props.lua_script or "",
        state_id = props.state_id or 1,
        destroyed = false,
        is_face_down = false,
        max_typed_number = -1,
        context_menu = {},
    }
    obj.UI = TTS.newUI()
    for _, t in ipairs(props.tags or {}) do obj.tags[t] = true end
    for _, child in ipairs(props.contents or (props.data and props.data.ContainedObjects) or {}) do
        table.insert(obj.contents, child)
    end
    local handle = setmetatable({ __state = obj }, Object)
    obj.handle = handle
    world.objects[guid] = handle
    table.insert(world.order, handle)
    return handle
end

Object.__index = function(handle, key)
    local obj = rawget(handle, "__state")
    -- (TTS also answers to PascalCase: obj.GetName())
    local method = ObjectMethods[key] or (type(key) == "string" and ObjectMethods[key:sub(1, 1):lower() .. key:sub(2)])
    if method then
        return function(...) return method(obj, ...) end
    end
    if key == "guid" or key == "name" or key == "type" or key == "tag" or key == "interactable"
        or key == "tooltip" or key == "spawning" or key == "resting" or key == "script_state"
        or key == "held_by_color" or key == "drag_selectable" or key == "hide_when_face_down"
        or key == "is_face_down" or key == "use_gravity" or key == "use_snap_points"
        or key == "max_typed_number" or key == "UI" or key == "value" or key == "memo" then
        return obj[key]
    end
    if key == "Book" then
        -- a Custom_PDF's pages (any object answers here; only PDFs do in TTS)
        obj.book = obj.book or { page = 0 }
        obj.book.setPage = obj.book.setPage or function(page) obj.book.page = page; return true end
        obj.book.getPage = obj.book.getPage or function() return obj.book.page end
        return obj.book
    end
    return nil
end

Object.__newindex = function(handle, key, value)
    rawget(handle, "__state")[key] = value
end

Object.__tostring = function(handle)
    local obj = rawget(handle, "__state")
    return obj.type .. " (" .. obj.guid .. ") " .. obj.name
end

local O = ObjectMethods
function O.getGUID(o) return o.guid end
function O.isDestroyed(o) return o.destroyed end
function O.getName(o) return o.name end
function O.setName(o, n) o.name = n; return true end
function O.getDescription(o) return o.description end
function O.setDescription(o, d) o.description = d; return true end
function O.getGMNotes(o) return o.gm_notes end
function O.setGMNotes(o, n) o.gm_notes = n; return true end
function O.getPosition(o) return o.position:copy() end
function O.setPosition(o, p) o.position = vec(p); return true end
function O.setPositionSmooth(o, p) o.position = vec(p); return true end
function O.getRotation(o) return o.rotation:copy() end
function O.setRotation(o, r) o.rotation = vec(r); return true end
function O.setRotationSmooth(o, r) o.rotation = vec(r); return true end
-- (turned about y only, as pieces on the table are; Unity's left-handed axes)
function O.getTransformRight(o)
    local a = math.rad(o.rotation.y)
    return vec(math.cos(a), 0, -math.sin(a))
end
function O.getTransformForward(o)
    local a = math.rad(o.rotation.y)
    return vec(math.sin(a), 0, math.cos(a))
end
function O.getScale(o) return o.scale:copy() end
function O.setScale(o, s) o.scale = vec(s); return true end
function O.isSmoothMoving(o) return false end
function O.getLock(o) return o.locked end
function O.setLock(o, l) o.locked = l; return true end
function O.lock(o) o.locked = true; return true end
function O.unlock(o) o.locked = false; return true end
function O.highlightOn(o, c) o.highlight = c; return true end
function O.highlightOff(o) o.highlight = nil; return true end
function O.setColorTint(o, c) o.tint = c; return true end
function O.getColorTint(o) return o.tint or Color(1, 1, 1) end
function O.addTag(o, t) o.tags[t] = true; return true end
function O.removeTag(o, t) o.tags[t] = nil; return true end
function O.hasTag(o, t) return o.tags[t] == true end
function O.getTags(o)
    local list = {}
    for t in pairs(o.tags) do table.insert(list, t) end
    table.sort(list)
    return list
end
function O.getTable(o, k) return o.tables[k] end
function O.setTable(o, k, v) o.tables[k] = v; return true end
function O.getVar(o, k)
    if o.script then return rawget(o.script, k) end
    return o.vars[k]
end
function O.setVar(o, k, v)
    if o.script then o.script[k] = v else o.vars[k] = v end
    return true
end
function O.call(o, fn, params)
    local f = o.script and rawget(o.script, fn) or o.vars[fn]
    if type(f) ~= "function" then
        error("call: object " .. o.guid .. " has no function '" .. tostring(fn) .. "'", 2)
    end
    return f(params)
end
function O.getStateId(o) return o.state_id end
function O.getCustomObject(o)
    local copy = {}
    for k, v in pairs(o.custom) do copy[k] = v end
    return copy
end
function O.setCustomObject(o, c)
    for k, v in pairs(c) do o.custom[k] = v end
    return true
end
function O.reload(o) return o.handle end
function O.getLuaScript(o) return o.lua_script end
function O.setLuaScript(o, s)
    o.lua_script = s
    o.script = nil
    if s ~= nil and s ~= "" then
        -- TTS reloads the object with the new script: run it, then its onLoad
        local env = TTS.newEnv(o.handle)
        local chunk, err = load(s, "=" .. (o.name ~= "" and o.name or o.guid) .. " script", "t", env)
        if chunk == nil then error(err, 2) end
        o.script = env
        chunk()
        if type(rawget(env, "onLoad")) == "function" then
            TTS.Wait.frames(function()
                if not o.destroyed then env.onLoad(o.script_state) end
            end, 1)
        end
    end
    return true
end
function O.addAttachment(o, other)
    table.insert(o.attachments, other)
    return true
end
function O.getAttachments(o) return o.attachments end
function O.removeAttachment(o, index) return table.remove(o.attachments, index + 1) end
function O.getChildren() return {} end
function O.addContextMenuItem(o, label, fn, keepOpen)
    table.insert(o.context_menu, { label = label, fn = fn, keep_open = keepOpen })
    return true
end
function O.clearContextMenu(o) o.context_menu = {}; return true end
function O.getBounds(o)
    return { center = o.position:copy(), size = o.scale:copy(), offset = vec(0, 0, 0) }
end
function O.positionToWorld(o, p) return o.position + vec(p) end
function O.positionToLocal(o, p) return vec(p) - o.position end
function O.flip() return true end

-- Buttons and inputs
function O.createButton(o, params)
    local b = {}
    for k, v in pairs(params) do b[k] = v end
    b.index = #o.buttons
    table.insert(o.buttons, b)
    return true
end
function O.getButtons(o)
    if #o.buttons == 0 then return nil end
    return o.buttons
end
function O.clearButtons(o) o.buttons = {}; return true end
function O.editButton(o, params)
    local b = o.buttons[(params.index or 0) + 1]
    if b == nil then return false end
    for k, v in pairs(params) do b[k] = v end
    return true
end
function O.removeButton(o, index)
    table.remove(o.buttons, index + 1)
    for i, b in ipairs(o.buttons) do b.index = i - 1 end
    return true
end
function O.createInput(o, params)
    local b = {}
    for k, v in pairs(params) do b[k] = v end
    b.index = #o.inputs
    table.insert(o.inputs, b)
    return true
end
function O.getInputs(o)
    if #o.inputs == 0 then return nil end
    return o.inputs
end
function O.clearInputs(o) o.inputs = {}; return true end
function O.editInput(o, params)
    local b = o.inputs[(params.index or 0) + 1]
    if b == nil then return false end
    for k, v in pairs(params) do b[k] = v end
    return true
end

-- Saved-object data
local function transformOf(o)
    return {
        posX = o.position.x, posY = o.position.y, posZ = o.position.z,
        rotX = o.rotation.x, rotY = o.rotation.y, rotZ = o.rotation.z,
        scaleX = o.scale.x, scaleY = o.scale.y, scaleZ = o.scale.z,
    }
end

function O.getData(o)
    local data = {}
    for k, v in pairs(o.data or {}) do data[k] = v end
    data.GUID = o.guid
    data.Name = o.type
    data.Nickname = o.name
    data.Description = o.description
    data.GMNotes = o.gm_notes
    data.Locked = o.locked
    data.Transform = transformOf(o)
    data.LuaScript = o.lua_script
    data.LuaScriptState = o.script_state
    data.Tags = O.getTags(o)
    if #data.Tags == 0 then data.Tags = nil end
    if o.type == "Bag" or o.type == "Infinite" or o.type == "Deck" or #o.contents > 0 then
        data.ContainedObjects = o.contents
    end
    return data
end
function O.getJSON(o) return JSON.encode(O.getData(o)) end

-- Containers
function O.getObjects(o)
    local list = {}
    for i, child in ipairs(o.contents) do
        table.insert(list, {
            index = i - 1,
            guid = child.GUID,
            name = child.Nickname or "",
            description = child.Description or "",
            gm_notes = child.GMNotes or "",
            tags = child.Tags or {},
            lua_script = child.LuaScript or "",
        })
    end
    return list
end
function O.getQuantity(o) return #o.contents end
function O.takeObject(o, params)
    params = params or {}
    local index
    if params.guid then
        for i, child in ipairs(o.contents) do
            if child.GUID == params.guid then index = i end
        end
        if index == nil then return nil end
    elseif params.index then
        index = params.index + 1
    else
        index = 1
    end
    local data = o.contents[index]
    if data == nil then return nil end
    if o.type ~= "Infinite" then
        table.remove(o.contents, index)
    end
    return TTS.spawnFromData(data, {
        position = params.position or (o.position + vec(0, 2, 0)),
        rotation = params.rotation,
        callback_function = params.callback_function,
    })
end
function O.putObject(o, other)
    local data = other.getData()
    table.insert(o.contents, data)
    other.destruct()
    return o.handle
end

function O.clone(o, params)
    params = params or {}
    local data = O.getData(o)
    data.GUID = nil
    local copy = TTS.spawnFromData(data, { position = params.position or o.position, rotation = o.rotation })
    return copy
end

function O.destruct(o)
    if o.destroyed then return false end
    o.destroyed = true
    world.objects[o.guid] = nil
    for i, h in ipairs(world.order) do
        if rawget(h, "__state") == o then
            table.remove(world.order, i)
            break
        end
    end
    for _, listener in ipairs(world.destroyListeners) do
        listener(o.handle)
    end
    return true
end

------------------------------------------------------------------------------
-- Spawning
------------------------------------------------------------------------------

local function finishSpawn(handle, callback)
    local o = rawget(handle, "__state")
    o.spawning = true
    TTS.Wait.frames(function()
        o.spawning = false
        if callback then callback(handle) end
    end, 1)
end

--- Spawn an object from a TTS saved-object table (as spawnObjectData does).
function TTS.spawnFromData(data, params)
    params = params or {}
    local t = data.Transform or {}
    local tags = {}
    for _, tag in ipairs(data.Tags or {}) do table.insert(tags, tag) end
    local guid = data.GUID
    if guid ~= nil and world.objects[guid] ~= nil then guid = nil end
    local handle = TTS.newObject({
        guid = guid,
        type = data.Name or "Generic",
        name = data.Nickname or "",
        description = data.Description or "",
        gm_notes = data.GMNotes or "",
        tags = tags,
        position = params.position or { t.posX or 0, t.posY or 0, t.posZ or 0 },
        rotation = params.rotation or { t.rotX or 0, t.rotY or 0, t.rotZ or 0 },
        scale = params.scale or { t.scaleX or 1, t.scaleY or 1, t.scaleZ or 1 },
        locked = data.Locked or false,
        contents = data.ContainedObjects,
        lua_script = data.LuaScript,
        script_state = data.LuaScriptState,
    })
    local o = rawget(handle, "__state")
    o.data = {}
    for k, v in pairs(data) do
        if k ~= "ContainedObjects" then o.data[k] = v end
    end
    table.insert(world.spawned, handle)
    if data.LuaScript ~= nil and data.LuaScript ~= "" then
        O.setLuaScript(o, data.LuaScript)
    end
    finishSpawn(handle, params.callback_function)
    return handle
end

------------------------------------------------------------------------------
-- Frames: Wait, coroutines
------------------------------------------------------------------------------

local Wait = {}

local function addWait(entry)
    world.nextWaitId = world.nextWaitId + 1
    entry.id = world.nextWaitId
    world.waits[entry.id] = entry
    return entry.id
end

function Wait.frames(fn, frames)
    return addWait({ kind = "frames", fn = fn, due = world.frame + math.max(frames or 1, 1) })
end

function Wait.time(fn, seconds, repetitions)
    local frames = math.max(math.ceil((seconds or 0) * TTS.FPS), 1)
    return addWait({ kind = "time", fn = fn, due = world.frame + frames, every = frames, repeats = repetitions or 1 })
end

function Wait.condition(fn, condition, timeout, timeoutFn)
    local deadline = timeout and (world.frame + math.ceil(timeout * TTS.FPS)) or nil
    return addWait({ kind = "condition", fn = fn, condition = condition, deadline = deadline, timeoutFn = timeoutFn })
end

function Wait.stop(id)
    world.waits[id] = nil
end

function Wait.stopAll()
    world.waits = {}
end

TTS.Wait = Wait
TTS.FPS = 60

--- Advance the world by `frames` frames (default 1).
function TTS.step(frames)
    for _ = 1, frames or 1 do
        world.frame = world.frame + 1
        local ids = {}
        for id in pairs(world.waits) do table.insert(ids, id) end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local w = world.waits[id]
            if w then
                if w.kind == "condition" then
                    if w.condition() then
                        world.waits[id] = nil
                        w.fn()
                    elseif w.deadline and world.frame >= w.deadline then
                        world.waits[id] = nil
                        if w.timeoutFn then w.timeoutFn() end
                    end
                elseif world.frame >= w.due then
                    if w.kind == "time" and w.repeats ~= 1 then
                        w.due = world.frame + w.every
                        if w.repeats > 1 then w.repeats = w.repeats - 1 end
                    else
                        world.waits[id] = nil
                    end
                    w.fn()
                end
            end
        end
        for i = #world.coroutines, 1, -1 do
            local co = world.coroutines[i]
            local ok, err = coroutine.resume(co)
            if not ok then
                table.remove(world.coroutines, i)
                error(err, 0)
            end
            if coroutine.status(co) == "dead" then
                table.remove(world.coroutines, i)
            end
        end
    end
end

--- Step until nothing is waiting (or `maxFrames` pass); returns the frames run.
function TTS.settle(maxFrames)
    maxFrames = maxFrames or 10000
    local n = 0
    while (next(world.waits) ~= nil or #world.coroutines > 0) and n < maxFrames do
        TTS.step(1)
        n = n + 1
    end
    return n
end

------------------------------------------------------------------------------
-- The global API an object script sees
------------------------------------------------------------------------------

local function record(kind, msg, color)
    table.insert(world.messages, { kind = kind, text = tostring(msg), color = color })
    if TTS.echo then io.stdout:write("[" .. kind .. "] " .. tostring(msg) .. "\n") end
end

local function makePlayer(color)
    return {
        color = color,
        steam_name = "Player " .. color,
        steam_id = "0",
        seated = true,
        host = color == "White",
        admin = true,
        setHandTransform = function(t) world.handTransforms[color] = t end,
        getHandTransform = function() return world.handTransforms[color] end,
        getHandCount = function() return 1 end,
        getHandObjects = function() return {} end,
        broadcast = function(msg, c) record("broadcast:" .. color, msg, c) end,
    }
end

local function globalObject()
    local g = {}
    function g.getVar(k)
        if world.globalEnv then return rawget(world.globalEnv, k) end
        return world.globalVars[k]
    end
    function g.setVar(k, v)
        if world.globalEnv then world.globalEnv[k] = v else world.globalVars[k] = v end
        return true
    end
    function g.getTable(k) return g.getVar(k) end
    function g.setTable(k, v) return g.setVar(k, v) end
    function g.call(fn, params)
        local f = g.getVar(fn)
        if type(f) ~= "function" then
            table.insert(world.globalCalls, { fn = fn, params = params })
            return nil
        end
        return f(params)
    end
    g.getGUID = function() return "-1" end
    g.guid = "-1"
    return g
end

--- An XML UI (Global's UI or an object's): keeps the XML and attributes set on it
function TTS.newUI()
    local ui = { xml = "", xmlTable = {}, attributes = {}, values = {} }
    local function attrs(id)
        ui.attributes[id] = ui.attributes[id] or {}
        return ui.attributes[id]
    end
    ui.setAttribute = function(id, name, value) attrs(id)[name] = value; return true end
    ui.getAttribute = function(id, name) return attrs(id)[name] end
    ui.setAttributes = function(id, values)
        for k, v in pairs(values) do attrs(id)[k] = v end
        return true
    end
    ui.getAttributes = function(id) return attrs(id) end
    ui.setXml = function(xml) ui.xml = xml; return true end
    ui.getXml = function() return ui.xml end
    ui.setXmlTable = function(t) ui.xmlTable = t; return true end
    ui.getXmlTable = function() return ui.xmlTable end
    ui.show = function(id) attrs(id).active = true; return true end
    ui.hide = function(id) attrs(id).active = false; return true end
    ui.setValue = function(id, v) ui.values[id] = v; return true end
    ui.getValue = function(id) return ui.values[id] end
    ui.setCustomAssets = function() return true end
    ui.getCustomAssets = function() return {} end
    ui.loading = false
    return ui
end

--- The TTS globals, bound to the current world. Copied into each script environment.
function TTS.api()
    local api = {}
    api.JSON = JSON
    -- MoonSharp's own json module
    api.json = { parse = JSON.decode, serialize = JSON.encode }
    api.Vector = Vector
    api.vector = function(x, y, z) return vec(x, y, z) end
    api.Color = Color
    api.color = function(r, g, b, a) return col(r, g, b, a) end
    api.stringColorToRGB = function(name) return Color[name] end
    api.Wait = Wait
    api.Global = world.global
    api.printToAll = function(msg, c) record("chat", msg, c) end
    api.printToColor = function(msg, playerColor, c) record("chat:" .. tostring(playerColor), msg, c) end
    api.broadcastToAll = function(msg, c) record("broadcast", msg, c) end
    api.broadcastToColor = function(msg, playerColor, c) record("broadcast:" .. tostring(playerColor), msg, c) end
    api.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        record("print", table.concat(parts, "\t"))
    end
    api.log = function(v, label) record("log", (label and (label .. " ") or "") .. tostring(v)) end
    api.logStyle = function() end
    api.getObjectFromGUID = function(guid) return world.objects[guid] end
    api.getAllObjects = function()
        local list = {}
        for _, h in ipairs(world.order) do table.insert(list, h) end
        return list
    end
    api.getObjects = api.getAllObjects
    api.getObjectsWithTag = function(tag)
        local list = {}
        for _, h in ipairs(world.order) do
            if rawget(h, "__state").tags[tag] then table.insert(list, h) end
        end
        return list
    end
    api.getObjectsWithAnyTags = function(tags)
        local list = {}
        for _, h in ipairs(world.order) do
            for _, tag in ipairs(tags) do
                if rawget(h, "__state").tags[tag] then
                    table.insert(list, h)
                    break
                end
            end
        end
        return list
    end
    api.destroyObject = function(obj) return obj.destruct() end
    api.spawnObject = function(params)
        params = params or {}
        local handle = TTS.newObject({
            type = params.type, position = params.position, rotation = params.rotation, scale = params.scale,
        })
        table.insert(world.spawned, handle)
        finishSpawn(handle, params.callback_function)
        return handle
    end
    api.spawnObjectData = function(params)
        return TTS.spawnFromData(params.data, params)
    end
    api.spawnObjectJSON = function(params)
        local data = JSON.decode(params.json)
        if data == nil then error("spawnObjectJSON: no JSON", 2) end
        return TTS.spawnFromData(data, params)
    end
    api.startLuaCoroutine = function(owner, fnName)
        local env = (owner == world.global) and world.globalEnv or rawget(owner, "__state").script
        local fn = env and rawget(env, fnName)
        if type(fn) ~= "function" then error("startLuaCoroutine: no function " .. tostring(fnName), 2) end
        table.insert(world.coroutines, coroutine.create(fn))
        return true
    end
    local playerActions = {}
    for _, action in ipairs({ "Copy", "Cut", "Delete", "FlipOver", "Group", "Paste", "PickUp", "Randomize",
        "RotateLeft", "RotateRight", "Select", "Under", "Change", "ChangeColor" }) do
        playerActions[action] = action
    end
    api.Player = setmetatable({
        Action = playerActions,
        getPlayers = function() return {} end,
        getColors = function() return { "White", "Red", "Blue" } end,
        getAvailableColors = function() return { "White", "Red", "Blue" } end,
    }, {
        __index = function(t, color)
            local p = world.players[color]
            if p == nil then
                p = makePlayer(color)
                world.players[color] = p
            end
            return p
        end,
    })
    api.Physics = {
        cast = function(params) return world.physicsCast(params) end,
    }
    api.WebRequest = {
        get = function(url, callback)
            local req = { url = url, callback = callback, method = "GET", is_done = false, is_error = false }
            table.insert(world.webRequests, req)
            return req
        end,
        post = function(url, form, callback)
            local req = { url = url, callback = callback, form = form, method = "POST", is_done = false, is_error = false }
            table.insert(world.webRequests, req)
            return req
        end,
    }
    api.UI = world.globalUI
    api.Turns = { enable = false, turn_color = "White" }
    -- Time.time is a number in TTS (seconds since the game started), read here from the frame clock
    api.Time = setmetatable({}, {
        __index = function(_, key)
            if key == "time" then return world.frame / TTS.FPS end
        end,
    })
    api.os = os
    -- TTS objects are userdata
    api.type = function(v)
        if getmetatable(v) == Object then return "userdata" end
        return type(v)
    end
    api.addContextMenuItem = function() return true end
    api.clearContextMenu = function() return true end
    api.addHotkey = function() return true end
    return api
end

--- A fresh, empty world. Call at the start of each test.
function TTS.reset()
    world = {
        nextGuid = 0x100000,
        objects = {},
        order = {},
        spawned = {},
        frame = 0,
        waits = {},
        nextWaitId = 0,
        coroutines = {},
        messages = {},
        players = {},
        handTransforms = {},
        webRequests = {},
        globalVars = {},
        globalCalls = {},
        globalEnv = nil,
        destroyListeners = {},
    }
    world.global = globalObject()
    world.globalUI = TTS.newUI()
    world.global.UI = world.globalUI
    -- default: report every Surface object as hit
    world.physicsCast = function(_)
        local hits = {}
        for _, h in ipairs(world.order) do
            if h.type == "Surface" then
                table.insert(hits, { hit_object = h, point = h.getPosition(), distance = 0 })
            end
        end
        return hits
    end
    TTS.world = world
    TTS.messages = world.messages
    TTS.Global = world.global
    -- refresh the globals Lua code outside object scripts sees
    for k, v in pairs(TTS.api()) do
        if k ~= "print" and k ~= "os" and k ~= "type" then
            _G[k] = v
        end
    end
    return world
end

--- Messages recorded so far whose text matches a Lua pattern
function TTS.messagesMatching(pattern)
    local found = {}
    for _, m in ipairs(world.messages) do
        if m.text:find(pattern) then table.insert(found, m) end
    end
    return found
end

--- Objects spawned (spawnObject, spawnObjectJSON, spawnObjectData, takeObject, clone) so far
function TTS.spawned()
    return world.spawned
end

--- Answer a pending WebRequest: TTS.respond(req, text) or TTS.respond(req, nil, "error")
function TTS.respond(req, text, err)
    req.is_done = true
    req.is_error = err ~= nil
    req.text = text
    req.error = err
    if req.callback then req.callback(req) end
end

------------------------------------------------------------------------------
-- Object scripts
------------------------------------------------------------------------------

--- A new global environment for an object script (or Global, when obj is nil).
function TTS.newEnv(obj)
    local env = TTS.api()
    env.self = obj or world.global
    env._G = env
    setmetatable(env, { __index = _G })
    env.require = Loader.newRequire(env)
    return env
end

--- Load an object script by module name and attach it to `obj`, as TTS does when
--- a save loads. Returns the script's environment. Does not call onLoad.
function TTS.loadScript(moduleName, obj)
    local env = TTS.newEnv(obj)
    if obj then
        rawget(obj, "__state").script = env
    else
        world.globalEnv = env
    end
    env.require(moduleName)
    return env
end

--- Load the Global script from a module (Global functions then answer Global.call).
function TTS.loadGlobal(moduleName)
    return TTS.loadScript(moduleName, nil)
end

--- Click a button on an object, by its label (a Lua pattern) or index.
function TTS.clickButton(obj, label, playerColor, altClick)
    local o = rawget(obj, "__state")
    for _, b in ipairs(o.buttons) do
        if b.index == label or (type(label) == "string" and tostring(b.label):find(label)) then
            local owner = b.function_owner or obj
            local env = (owner == world.global) and world.globalEnv or rawget(owner, "__state").script
            local fn = env and rawget(env, b.click_function)
            if type(fn) ~= "function" then
                error("button '" .. tostring(b.label) .. "' calls missing function " .. tostring(b.click_function), 2)
            end
            return fn(obj, playerColor or "White", altClick or false)
        end
    end
    local labels = {}
    for _, b in ipairs(o.buttons) do table.insert(labels, tostring(b.label)) end
    error("no button matching '" .. tostring(label) .. "' (buttons: " .. table.concat(labels, ", ") .. ")", 2)
end

--- Type into an input on an object, the way TTS calls its input_function.
function TTS.typeInput(obj, index, value, playerColor, stillEditing)
    local o = rawget(obj, "__state")
    local input = o.inputs[(index or 0) + 1]
    if input == nil then error("no input " .. tostring(index), 2) end
    input.value = value
    local owner = input.function_owner or obj
    local env = (owner == world.global) and world.globalEnv or rawget(owner, "__state").script
    return rawget(env, input.input_function)(obj, playerColor or "White", value, stillEditing == true)
end

TTS.reset()

return TTS

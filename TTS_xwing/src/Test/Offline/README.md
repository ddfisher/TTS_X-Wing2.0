# Running the tests outside Tabletop Simulator

The mod's logic can be tested with plain Lua, without starting TTS. TTS runs
MoonSharp, a Lua 5.2 interpreter, so the tests run on Lua 5.2:

```bash
sudo apt-get install lua5.2          # or: brew install lua@5.2 / any Lua 5.2
lua5.2 TTS_xwing/src/Test/Offline/run.lua             # every test
lua5.2 TTS_xwing/src/Test/Offline/run.lua -p Layout   # tests whose names match
lua5.2 TTS_xwing/src/Test/Offline/run.lua -v          # verbose
```

It exits non-zero if a test fails or a test file doesn't load. GitHub Actions
runs it on every push (`.github/workflows/lua-tests.yml`).

## Writing a test

Put a file named `*_spec.lua` anywhere under `TTS_xwing/src/Test/`; the runner
finds it. It returns its LuaUnit test classes by name:

```lua
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")

local TestThing = {}

function TestThing:test_something()
    lu.assertEquals(2 + 2, 4)
end

return { TestThing = TestThing }
```

Each test starts with an empty simulated table (`TTS.reset()` runs before it).

This copy of LuaUnit is set to put the expected value first:
`lu.assertEquals(expected, actual)`, so failures read the right way round.

## What's simulated

`Test/Offline/TTS.lua` stands in for the TTS API: `Vector`, `Color`, `JSON`,
`Wait` (on a frame clock), `spawnObject`, `spawnObjectJSON`, `spawnObjectData`,
objects with GUIDs, names, tags, tables, buttons and inputs, bags with
contents (`getObjects`, `takeObject`, `putObject`), `getObjectFromGUID`,
`getObjectsWithTag`, `Global`, `Player`, `Physics.cast` (reports every
`Surface`), `WebRequest`, and chat (`printToAll` etc. are recorded in
`TTS.messages`). Useful calls in tests:

- `TTS.newObject({ guid =, name =, type =, tags =, position =, ... })` puts an object on the table.
- `TTS.loadScript("Module.Name", obj)` runs an object script with its own globals, like TTS does; call its `onLoad` yourself. `TTS.loadGlobal("Global")` does the same for Global, so `Global.call` reaches it.
- `TTS.step(n)` advances n frames; `TTS.settle()` runs until nothing is waiting.
- `TTS.clickButton(obj, "Label")` and `TTS.typeInput(obj, index, text, color, stillEditing)` press an object's buttons and type in its inputs.
- `TTS.respond(request, text)` answers a `WebRequest`.

It covers what the tests so far needed. When code calls something it lacks,
you'll see "attempt to call a nil value": add it to `TTS.lua`.

`require` works like the TTS bundler: modules resolve from `TTS_xwing/src` and
the repository root, case-insensitively (`TTS_Lib` is `TTS_lib`), with `.lua`
or `.ttslua`.

Visual and physics behaviour (where things land, how they look) still needs
checking in TTS.

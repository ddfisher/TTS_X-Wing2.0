-- Commands typed in a ship's description box (XW_cmd in Global)
local lu = require("Test.luaunit")
local TTS = require("Test.Offline.TTS")

-- Global, with the modules that act on commands replaced by recorders
local function setUp()
    local env = TTS.loadGlobal("Global")
    local calls = {}
    local function record(name, busy)
        return function(...)
            local args = { ... }
            table.insert(calls, name .. "(" .. tostring(args[1]) .. ")")
            if busy then
                -- a move keeps the ship busy until it comes to rest
                local ship = args[2] or args[1]
                env.XW_cmd.SetBusy(ship)
            end
        end
    end
    env.MoveModule.PerformMove = record("move", true)
    env.MoveModule.UndoMove = function(ship)
        table.insert(calls, "undo")
        env.XW_cmd.SetBusy(ship)
    end
    env.MoveModule.RedoMove = function(ship)
        table.insert(calls, "redo")
        env.XW_cmd.SetBusy(ship)
    end
    env.RulerModule.ToggleRuler = function(_, ruler) table.insert(calls, "ruler(" .. ruler .. ")") end

    local ship = TTS.newObject({ name = "Red Five", tags = { "Ship" } })
    ship.setTable("Data", { Size = "small" })
    return env, ship, calls
end

-- What the table does every 0.2s: process a ship's description if it has one
local function check(env, ship)
    if ship.getDescription() ~= "" then
        return env.XW_cmd.Process(ship, ship.getDescription())
    end
    return false
end

local function finishMove(env, ship)
    env.XW_cmd.SetReady(ship)
end

local TestDescriptionCommands = {}

function TestDescriptionCommands:test_u_undoes()
    local env, ship, calls = setUp()
    ship.setDescription("u")
    lu.assertTrue(check(env, ship))
    lu.assertEquals({ "undo" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionCommands:test_capital_u_undoes_too()
    local env, ship, calls = setUp()
    ship.setDescription("U")
    check(env, ship)
    lu.assertEquals({ "undo" }, calls)
end

function TestDescriptionCommands:test_the_old_history_commands_still_work()
    for command, expected in pairs({ q = "undo", undo = "undo", z = "redo", redo = "redo" }) do
        local env, ship, calls = setUp()
        ship.setDescription(command)
        check(env, ship)
        lu.assertEquals({ expected }, calls, command)
    end
end

function TestDescriptionCommands:test_r_is_still_the_range_ruler()
    local env, ship, calls = setUp()
    ship.setDescription("r")
    check(env, ship)
    lu.assertEquals({ "ruler(R)" }, calls)
end

function TestDescriptionCommands:test_one_command_per_line_runs_in_order()
    local env, ship, calls = setUp()
    ship.setDescription("s2\nbl1\nu")

    lu.assertTrue(check(env, ship))
    lu.assertEquals({ "move(s2)" }, calls)
    lu.assertEquals("bl1\nu", ship.getDescription())

    -- still moving: the next command waits
    lu.assertFalse(check(env, ship))
    lu.assertEquals({ "move(s2)" }, calls)
    lu.assertEquals("bl1\nu", ship.getDescription())

    finishMove(env, ship)
    lu.assertTrue(check(env, ship))
    lu.assertEquals({ "move(s2)", "move(bl1)" }, calls)
    lu.assertEquals("u", ship.getDescription())

    finishMove(env, ship)
    lu.assertTrue(check(env, ship))
    lu.assertEquals({ "move(s2)", "move(bl1)", "undo" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionCommands:test_blank_lines_and_windows_line_ends_are_fine()
    local env, ship, calls = setUp()
    ship.setDescription("\r\n s2 \r\n\r\n r \r\n")
    check(env, ship)
    finishMove(env, ship)
    check(env, ship)
    lu.assertEquals({ "move(s2)", "ruler(R)" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionCommands:test_text_that_isnt_all_commands_is_left_alone()
    local env, ship, calls = setUp()
    ship.setDescription("s2\nremember the shields")
    lu.assertFalse(check(env, ship))
    lu.assertEquals({}, calls)
    lu.assertEquals("s2\nremember the shields", ship.getDescription())
end

function TestDescriptionCommands:test_a_single_command_is_unchanged()
    local env, ship, calls = setUp()
    ship.setDescription("  tr2  ")
    lu.assertTrue(check(env, ship))
    lu.assertEquals({ "move(tr2)" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionCommands:test_setup_marks_a_ship_set_up()
    local env, ship = setUp()
    local rebuilt = 0
    ship.setLuaScript("function initContextMenu() end")
    env.XW_cmd.MarkSetUp = (function(mark)
        return function(obj) rebuilt = rebuilt + 1; return mark(obj) end
    end)(env.XW_cmd.MarkSetUp)
    ship.setDescription("setup")
    lu.assertTrue(check(env, ship))
    lu.assertTrue(ship.getVar("finished_setup"))
    lu.assertEquals(1, rebuilt)
    lu.assertEquals("", ship.getDescription())
end

return { TestDescriptionCommands = TestDescriptionCommands }

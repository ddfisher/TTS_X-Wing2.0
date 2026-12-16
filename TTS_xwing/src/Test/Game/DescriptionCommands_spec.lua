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
    -- what's left ends with Enter, so it doesn't wait to be finished typing
    lu.assertEquals("bl1\nu\n", ship.getDescription())

    -- still moving: the next command waits
    lu.assertFalse(check(env, ship))
    lu.assertEquals({ "move(s2)" }, calls)
    lu.assertEquals("bl1\nu\n", ship.getDescription())

    finishMove(env, ship)
    lu.assertTrue(check(env, ship))
    lu.assertEquals({ "move(s2)", "move(bl1)" }, calls)
    lu.assertEquals("u\n", ship.getDescription())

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

-- The table's own check, every 0.2 s, which waits for a command to be finished

local function startChecking(env)
    TTS.Wait.time(env.event_check, 0.2, -1)
end

local function wait(seconds)
    TTS.step(math.floor(seconds * TTS.FPS))
end

-- Type a description one key at a time, as TTS 2.0 saves it
local function typeKeys(ship, keys, secondsPerKey)
    local text = ""
    for key in keys:gmatch(".") do
        text = text .. key
        ship.setDescription(text)
        wait(secondsPerKey or 0.15)
    end
end

function TestDescriptionCommands:test_a_typed_command_waits_for_enter()
    local env, ship, calls = setUp()
    startChecking(env)
    -- "b" and "bl" are rulers, and used to run on the way to "bl1"
    typeKeys(ship, "bl1")
    lu.assertEquals({}, calls)
    typeKeys(ship, "bl1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionCommands:test_a_pause_while_typing_runs_nothing()
    local env, ship, calls = setUp()
    startChecking(env)
    typeKeys(ship, "tr2", 1.5)
    lu.assertEquals({}, calls)
    typeKeys(ship, "tr2t\n")
    wait(0.5)
    lu.assertEquals({ "move(tr2t)" }, calls)
end

function TestDescriptionCommands:test_a_command_issued_by_a_script_runs_at_once()
    local env, ship, calls = setUp()
    startChecking(env)
    ship.setDescription("s1\n") -- as the dials and tokens write them
    wait(0.25)
    lu.assertEquals({ "move(s1)" }, calls)
end

function TestDescriptionCommands:test_a_command_without_enter_never_runs()
    local env, ship, calls = setUp()
    startChecking(env)
    ship.setDescription("s2")
    wait(10)
    lu.assertEquals({}, calls)
    lu.assertEquals("s2", ship.getDescription())
    ship.setDescription("s2\n")
    wait(0.25)
    lu.assertEquals({ "move(s2)" }, calls)
end

function TestDescriptionCommands:test_a_note_is_left_alone_after_enter()
    local env, ship, calls = setUp()
    startChecking(env)
    typeKeys(ship, "shields down\n", 0.05)
    wait(3)
    lu.assertEquals({}, calls)
    lu.assertEquals("shields down\n", ship.getDescription())
end

function TestDescriptionCommands:test_queued_commands_run_as_each_move_ends()
    local env, ship, calls = setUp()
    startChecking(env)
    ship.setDescription("s2\nbl1\n")
    wait(0.25)
    lu.assertEquals({ "move(s2)" }, calls)
    finishMove(env, ship)
    wait(0.25)
    lu.assertEquals({ "move(s2)", "move(bl1)" }, calls)
    lu.assertEquals("", ship.getDescription())
end

-- The description box. While a ship stays selected, TTS 2.0 keeps showing what was typed in
-- its box after the table clears the description, and each key typed saves the whole box.

local function select(env, selected)
    env.getSelectingPlayers = function() return selected and { "White" } or {} end
end

-- Opening the box shows the description
local function openBox(ship)
    return { text = ship.getDescription() }
end

-- Type in the box, a key at a time ("<" is Backspace); each key saves the whole box
local function typeInBox(box, ship, keys, secondsPerKey)
    for key in keys:gmatch(".") do
        if key == "<" then
            box.text = box.text:sub(1, -2)
        else
            box.text = box.text .. key
        end
        ship.setDescription(box.text)
        wait(secondsPerKey or 0.15)
    end
end

-- Change the box's text in steps, as editing it in place does
local function editBox(box, ship, ...)
    for _, text in ipairs({ ... }) do
        box.text = text
        ship.setDescription(text)
        wait(0.15)
    end
end

local TestDescriptionBox = {}

function TestDescriptionBox:test_typing_a_second_line_doesnt_run_the_first_again()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)" }, calls)
    lu.assertEquals("", ship.getDescription())
    finishMove(env, ship)
    typeInBox(box, ship, "s2\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
    finishMove(env, ship)
    typeInBox(box, ship, "br1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(br1)" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionBox:test_lines_typed_during_a_move_wait_their_turn()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    typeInBox(box, ship, "s2\n")
    typeInBox(box, ship, "br1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)" }, calls)
    -- the description keeps only what hasn't run
    lu.assertEquals("s2\nbr1\n", ship.getDescription())
    finishMove(env, ship)
    wait(0.25)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
    finishMove(env, ship)
    wait(0.25)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(br1)" }, calls)
    finishMove(env, ship)
    wait(1)
    lu.assertEquals(3, #calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionBox:test_deleting_a_line_runs_nothing()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    editBox(box, ship, "s2\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
    typeInBox(box, ship, "br1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(br1)" }, calls)
end

function TestDescriptionBox:test_editing_a_line_that_ran_runs_nothing()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    -- "bl" and "b" are rulers
    editBox(box, ship, "bl\ns2\n", "b\ns2\n", "br\ns2\n", "br1\ns2\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
    lu.assertEquals("", ship.getDescription())
    -- a new line still runs
    typeInBox(box, ship, "k0\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(k0)" }, calls)
end

function TestDescriptionBox:test_pressing_enter_again_on_a_line_runs_it_again()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "q\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "<")
    wait(0.25)
    typeInBox(box, ship, "\n")
    wait(0.5)
    lu.assertEquals({ "undo", "undo" }, calls)
end

function TestDescriptionBox:test_blank_lines_run_nothing_again()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "\n\n")
    wait(0.5)
    lu.assertEquals({ "move(s2)" }, calls)
end

function TestDescriptionBox:test_a_new_box_after_deselecting_runs_the_same_command()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    select(env, false)
    wait(0.5)
    select(env, true)
    box = openBox(ship)
    lu.assertEquals("", box.text)
    typeInBox(box, ship, "bl1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(bl1)" }, calls)
end

function TestDescriptionBox:test_a_line_being_typed_is_kept_after_deselecting()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s")
    wait(0.25)
    lu.assertEquals("s", ship.getDescription())
    select(env, false)
    wait(0.5)
    select(env, true)
    box = openBox(ship)
    lu.assertEquals("s", box.text)
    typeInBox(box, ship, "2\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
end

function TestDescriptionBox:test_lines_waiting_still_run_after_deselecting()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    typeInBox(box, ship, "s2\n")
    select(env, false)
    wait(0.5)
    lu.assertEquals({ "move(bl1)" }, calls)
    lu.assertEquals("s2\n", ship.getDescription())
    finishMove(env, ship)
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
    lu.assertEquals("", ship.getDescription())
end

function TestDescriptionBox:test_a_script_command_runs_while_the_ship_is_selected()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    ship.setDescription("s2\n") -- a dial with the same move
    wait(0.5)
    finishMove(env, ship)
    ship.setDescription("q\n") -- a hotkey or token
    wait(0.5)
    lu.assertEquals({ "move(s2)", "move(s2)", "undo" }, calls)
end

function TestDescriptionBox:test_a_note_after_a_command_is_left_alone()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "shields down\n", 0.05)
    wait(1)
    lu.assertEquals({ "move(s2)" }, calls)
    lu.assertEquals("shields down\n", ship.getDescription())
end

function TestDescriptionBox:test_lines_that_ran_dont_run_again_even_if_selection_isnt_seen()
    local env, ship, calls = setUp()
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s2\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
end

function TestDescriptionBox:test_editing_the_only_line_in_place_runs_nothing()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    editBox(box, ship, "bl\n", "b\n", "br\n", "br1\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)" }, calls)
end

function TestDescriptionBox:test_a_script_command_runs_and_the_box_isnt_forgotten()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    ship.setDescription("bl1\n") -- a dial; the box still shows "s2"
    wait(0.5)
    finishMove(env, ship)
    typeInBox(box, ship, "k")
    wait(0.5)
    lu.assertEquals({ "move(s2)", "move(bl1)" }, calls)
    typeInBox(box, ship, "0\n")
    wait(0.5)
    lu.assertEquals({ "move(s2)", "move(bl1)", "move(k0)" }, calls)
end

function TestDescriptionBox:test_a_script_command_matching_a_middle_typed_line_runs()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    for _, cmd in ipairs({ "bl1", "s2", "q" }) do
        typeInBox(box, ship, cmd .. "\n")
        wait(0.25)
        finishMove(env, ship)
    end
    ship.setDescription("s2\n") -- a dial
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "undo", "move(s2)" }, calls)
end

function TestDescriptionBox:test_a_script_command_matching_the_last_typed_line_runs_when_used_again()
    -- The box shows "s2", "q"; a dial writing "s2" reads as deleting "q", so runs nothing.
    -- Using the dial again runs it.
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "q\n")
    wait(0.25)
    finishMove(env, ship)
    ship.setDescription("s2\n")
    wait(0.5)
    lu.assertEquals({ "move(s2)", "undo" }, calls)
    ship.setDescription("s2\n")
    wait(0.5)
    lu.assertEquals({ "move(s2)", "undo", "move(s2)" }, calls)
end

function TestDescriptionBox:test_editing_a_note_in_place_keeps_it()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "note one\nnote two\n", 0.05)
    wait(0.5)
    editBox(box, ship, "note on\nnote two\n")
    wait(0.5)
    lu.assertEquals({}, calls)
    lu.assertEquals("note on\nnote two\n", ship.getDescription())
end

function TestDescriptionBox:test_typing_in_a_fresh_box_runs_even_if_the_deselect_wasnt_seen()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    box = openBox(ship) -- reselected between two checks
    lu.assertEquals("", box.text)
    typeInBox(box, ship, "s2\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(s2)" }, calls)
    finishMove(env, ship)
    typeInBox(box, ship, "k0\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(s2)", "move(k0)" }, calls)
end

function TestDescriptionBox:test_fast_typing_with_corrections_runs_each_line_once()
    -- Several keys between two checks of the description
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n", 0.05)
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s3<2\n", 0.05)
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "<<<k0\n", 0.05)
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "bx<r1\n", 0.05)
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(k0)", "move(br1)" }, calls)
end

function TestDescriptionBox:test_a_dial_after_a_note_runs()
    local env, ship, calls = setUp()
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "shields down\n", 0.05)
    wait(0.5)
    ship.setDescription("s2\n") -- a dial
    wait(1)
    lu.assertEquals({ "move(s2)" }, calls)
end

function TestDescriptionBox:test_a_dial_after_a_line_edited_in_place_runs()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    editBox(box, ship, "bl\n", "b\n", "br\n", "br1\n")
    wait(0.5)
    ship.setDescription("s2\n") -- a dial
    wait(1)
    lu.assertEquals({ "move(bl1)", "move(s2)" }, calls)
end

function TestDescriptionBox:test_select_all_and_fast_typing_runs_each_line_once()
    local env, ship, calls = setUp()
    select(env, true)
    startChecking(env)
    local box = openBox(ship)
    typeInBox(box, ship, "bl1\n")
    wait(0.25)
    finishMove(env, ship)
    typeInBox(box, ship, "s2\n")
    wait(0.25)
    finishMove(env, ship)
    editBox(box, ship, "k0") -- select all, then type "k0" fast (both keys in one poll)
    wait(0.3)
    typeInBox(box, ship, "\n")
    wait(0.5)
    finishMove(env, ship)
    typeInBox(box, ship, "r\n")
    wait(0.5)
    lu.assertEquals({ "move(bl1)", "move(s2)", "move(k0)", "ruler(R)" }, calls)
end

function TestDescriptionBox:test_fast_typing_after_a_dial_runs_each_line_once()
    local env, ship, calls = setUp()
    startChecking(env)
    ship.setDescription("s2\n") -- a dial, ship not selected
    wait(0.5)
    finishMove(env, ship)
    select(env, true)
    local box = openBox(ship)
    lu.assertEquals("", box.text)
    editBox(box, ship, "bl") -- two keys between polls
    typeInBox(box, ship, "1\n")
    wait(0.5)
    finishMove(env, ship)
    typeInBox(box, ship, "k0\n")
    wait(0.5)
    lu.assertEquals({ "move(s2)", "move(bl1)", "move(k0)" }, calls)
end

function TestDescriptionBox:test_match_lines_keeps_order()
    local env = TTS.loadGlobal("Global")
    lu.assertEquals({ [1] = 2 }, env.XW_cmd.MatchLines({ "bl1", "s2" }, { "s2", "br1" }))
    lu.assertEquals({ [1] = 1, [3] = 2 }, env.XW_cmd.MatchLines({ "s2", "s2" }, { "s2", "k0", "s2" }))
    lu.assertEquals({ [1] = 1 }, env.XW_cmd.MatchLines({ "s2" }, { "s2", "s2" }))
end

return { TestDescriptionCommands = TestDescriptionCommands, TestDescriptionBox = TestDescriptionBox }

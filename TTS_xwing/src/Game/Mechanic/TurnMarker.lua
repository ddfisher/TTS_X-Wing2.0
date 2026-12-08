local turnCount = 0
-- where the marker was when it last counted a turn: picking it up and putting
-- it back in the same place (or nudging it) isn't a new turn
local lastPos = nil

local function movedFromLastTurn()
    local p = self.getPosition()
    local moved = lastPos == nil or math.abs(p[1] - lastPos[1]) + math.abs(p[3] - lastPos[3]) > 1
    return moved, p
end

function onDrop()
    local moved, p = movedFromLastTurn()
    if not moved then
        return
    end
    lastPos       = { p[1], p[2], p[3] }
    turnCount     = turnCount + 1
    local message = "Beginning of Turn " .. turnCount .. "."
    if turnCount > 12 then
        message = message .. " Should you still be playing?"
    end
    printToAll(message, Color.Red)
    -- the HotAC AI starts this round too
    Global.call('AITurnMarkerRound', { turn = turnCount })
end

function reset()
    turnCount = 0
    lastPos = nil
end

function onLoad(save_state)
    self.addContextMenuItem("Reset Counter", reset)
    local p = self.getPosition()
    lastPos = { p[1], p[2], p[3] }
    if save_state and save_state ~= "" then
        local loadedData = JSON.decode(save_state)
        if loadedData then
            turnCount = loadedData.turnCount
        end
    end
end

function onSave()
    saveData = {}
    saveData.turnCount = turnCount
    return JSON.encode(saveData)
end

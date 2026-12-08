--[[
    The HOTAC Obstacles bag: clouds, stations, objectives and other HOTAC
    mission pieces. It isn't part of the save: the layout controller spawns it
    from ObstaclesBagData when the table switches to a HotAC layout, so it is
    there however the mod was loaded.

    Find it at runtime with ObstaclesBag.find() (by its tag, or by its name for
    a bag added to a save by hand). ObstaclesBag.data() is its saved-object
    table, for spawning copies of its contents without emptying the bag.
]]

local ObstaclesBag = {}

ObstaclesBag.NAME = "HOTAC Obstacles"
ObstaclesBag.TAG = "HotACObstaclesBag"

local dataJson = nil

--- The bag as a TTS saved-object JSON string (for spawnObjectJSON)
function ObstaclesBag.json()
    if dataJson == nil then
        dataJson = require("Game.HotAC.ObstaclesBagData")
    end
    return dataJson
end

--- The bag as a TTS saved-object table (a fresh copy each call); its pieces are
--- in .ContainedObjects
function ObstaclesBag.data()
    return JSON.decode(ObstaclesBag.json())
end

local function isBag(obj)
    return obj.type == "Bag" or obj.tag == "Bag"
end

--- The HOTAC Obstacles bag on the table, or nil
function ObstaclesBag.find()
    for _, obj in ipairs(getObjectsWithTag(ObstaclesBag.TAG)) do
        if isBag(obj) then
            return obj
        end
    end
    for _, obj in ipairs(getAllObjects()) do
        if obj.getName() == ObstaclesBag.NAME and isBag(obj) then
            obj.addTag(ObstaclesBag.TAG)
            return obj
        end
    end
    return nil
end

--- Spawn a new bag.
--- @param placement table { pos, rot, scale, lock } (a layout element's placement)
function ObstaclesBag.spawn(placement)
    placement = placement or {}
    return spawnObjectJSON({
        json = ObstaclesBag.json(),
        position = placement.pos,
        rotation = placement.rot,
        scale = placement.scale,
        sound = false,
        snap_to_grid = false,
        callback_function = function(bag)
            bag.setLock(placement.lock ~= false)
        end,
    })
end

--- The bag on the table, spawning one if there isn't. Returns the bag and whether
--- it was just spawned.
function ObstaclesBag.ensure(placement)
    local bag = ObstaclesBag.find()
    if bag ~= nil then
        return bag, false
    end
    return ObstaclesBag.spawn(placement), true
end

return ObstaclesBag

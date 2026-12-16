-- Puts a Ship Customizer down beside a ship (the ship's "Spawn Customizer" menu item).
--
-- This lives in Global, not in the ship's own script. TTS 2.0 stops a script that copies an object
-- whose code calls setLuaScript ("Copying Custom_Model would also copy code that could use
-- setLuaScript to edit more scripts"), and the Spawner copies the composite base prototype for every
-- ship it puts down. So the ship's script must not set scripts itself: it asks Global to.

local customizer_script = require("Ship.ShipCustomizer")

local CustomizerSpawn = {}

local sizemod = { small = 1.0, medium = 0.75, large = 0.5, huge = 0.25 }

--- The tint of the ship's model (its "Config" or "Ship" attachment), else white.
local function modelTint(ship)
    for _, attachment in pairs(ship.getAttachments()) do
        if attachment.name == "Config" or attachment.name == "Ship" then
            local part = ship.removeAttachment(attachment.index)
            local tint = part.getColorTint()
            ship.addAttachment(part)
            return tint
        end
    end
    return Color.White
end

--- Spawns a customizer for a ship, 3.5 to its left.
function CustomizerSpawn.spawn(ship)
    local data = ship.getTable('Data') or {}
    local scaleMod = sizemod[data.Size] or 1.0
    local customizer = spawnObject({
        type         = "Custom_Model",
        position     = ship.getPosition() - ship.getTransformRight() * 3.5,
        rotation     = ship.getRotation(),
        scale        = ship.getScale() * scaleMod,
        sound        = false,
        snap_to_grid = false,
    })
    local texture_url = data.textures and data.texture and data.textures[data.texture] or nil
    customizer.setCustomObject({
        type = 0,
        material = 3,
        mesh = data.mesh or
            'https://raw.githubusercontent.com/JohnnyCheese/TTS_X-Wing2.0/master/assets/models/minisculebox.obj',
        diffuse = texture_url,
    })
    local configs = {}
    if data.Config then
        for _, config in pairs(data.Config.States) do
            table.insert(configs, config.Model)
        end
    end
    customizer.setColorTint(modelTint(ship))
    customizer.setTable("Configs", configs)
    customizer.setLuaScript(customizer_script)
    return customizer
end

return CustomizerSpawn

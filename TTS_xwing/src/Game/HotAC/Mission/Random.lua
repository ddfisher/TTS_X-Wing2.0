-- A small seedable random number generator (Park-Miller), so a mission's setup can be
-- replayed from its seed and tested outside TTS. Pure Lua.

local Random = {}
Random.__index = Random

local M = 2147483647

function Random.new(seed)
    seed = math.floor(tonumber(seed) or os.time()) % M
    if seed <= 0 then seed = seed + M - 1 end
    return setmetatable({ state = seed }, Random)
end

--- A number in [0, 1).
function Random:next()
    self.state = (self.state * 16807) % M
    return (self.state - 1) / (M - 1)
end

--- A whole number from lo to hi (or 1 to lo).
function Random:int(lo, hi)
    if hi == nil then lo, hi = 1, lo end
    return lo + math.floor(self:next() * (hi - lo + 1))
end

--- One item of a list, at random.
function Random:pick(list)
    return list[self:int(1, #list)]
end

--- Shuffles a list in place (and returns it).
function Random:shuffle(list)
    for i = #list, 2, -1 do
        local j = self:int(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

return Random

local Input = {}

local actionsByKey = {
    space = "jump",
    f1 = "toggleDebug",
    f5 = "save",
    escape = "quit",
    e = "clearCactus",
}

local function sign(value)
    if value == 0 then return 0 end
    return value > 0 and 1 or -1
end

function Input.moveDirection()
    local down = love.keyboard.isDown
    local horizontal = (down("d", "right") and 1 or 0) - (down("a", "left") and 1 or 0)
    local vertical = (down("s", "down") and 1 or 0) - (down("w", "up") and 1 or 0)

    -- Convert screen directions into an isometric tile step.
    return sign(horizontal + vertical), sign(vertical - horizontal)
end

function Input.actionForKey(key)
    return actionsByKey[key]
end

return Input
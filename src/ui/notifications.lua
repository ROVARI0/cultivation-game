local Notifications = {}
local message, remaining = "", 0

function Notifications.show(text)
    message, remaining = text, 2
end

function Notifications.update(dt)
    remaining = math.max(0, remaining - dt)
end

function Notifications.active()
    return remaining > 0
end

function Notifications.draw()
    if remaining <= 0 then return end
    love.graphics.print(message, 21, 50)
    love.graphics.setColor(1, 1, 1, 1)
end

return Notifications

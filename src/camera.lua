local LOOK_AHEAD = 60

local Camera = {}
Camera.__index = Camera

function Camera.new(x, y, zoom)
    return setmetatable({x = x, y = y, zoom = zoom, offsetX = 0, offsetY = 0}, Camera)
end

function Camera:update(dt, x, y, directionX, directionY)
    local lookX, lookY = directionX or 0, directionY or 0
    local length = math.sqrt(lookX * lookX + lookY * lookY)
    if length > 0 then
        local scale = LOOK_AHEAD / length
        lookX, lookY = lookX * scale, lookY * scale
    end

    local lookBlend = 1 - math.exp(-7 * dt)
    self.offsetX = self.offsetX + (lookX - self.offsetX) * lookBlend
    self.offsetY = self.offsetY + (lookY - self.offsetY) * lookBlend

    local followBlend = 1 - math.exp(-8 * dt)
    self.x = self.x + (x + self.offsetX - self.x) * followBlend
    self.y = self.y + (y + self.offsetY - self.y) * followBlend
end

function Camera:screenToWorld(x, y)
    local width, height = love.graphics.getDimensions()
    return self.x + (x - width / 2) / self.zoom,
        self.y + (y - height / 2) / self.zoom
end

function Camera:attach()
    local width, height = love.graphics.getDimensions()
    love.graphics.push()
    love.graphics.translate(width / 2, height / 2)
    love.graphics.scale(self.zoom)
    love.graphics.translate(-self.x, -self.y)
end

function Camera:detach()
    love.graphics.pop()
end

return Camera
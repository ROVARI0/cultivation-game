local LOOK_AHEAD = 38
local FOLLOW_RATE = 16
local LOOK_RATE = 8
local RECENTER_RATE = 5.5

local Camera = {}
Camera.__index = Camera

-- Exact critically damped spring for a fixed target over one frame.
-- Retain velocity across changes of direction and key releases.
local function smooth(position, velocity, target, rate, dt)
    local distance = position - target
    local slope = velocity + rate * distance
    local decay = math.exp(-rate * dt)
    return target + (distance + slope * dt) * decay,
        (velocity - rate * slope * dt) * decay
end

function Camera.new(x, y, zoom)
    return setmetatable({
        x = x, y = y, zoom = zoom,
        velocityX = 0, velocityY = 0,
        offsetX = 0, offsetY = 0,
        offsetVelocityX = 0, offsetVelocityY = 0,
    }, Camera)
end

function Camera:update(dt, x, y, directionX, directionY)
    if dt <= 0 then return end
    local lookX, lookY = directionX or 0, directionY or 0
    local length = math.sqrt(lookX * lookX + lookY * lookY)
    local rate = RECENTER_RATE
    if length > 0 then
        rate = LOOK_RATE
        local scale = LOOK_AHEAD / length
        lookX, lookY = lookX * scale, lookY * scale
    end

    -- Ease the directional lead back independently of player tracking.
    self.offsetX, self.offsetVelocityX = smooth(
        self.offsetX, self.offsetVelocityX, lookX, rate, dt)
    self.offsetY, self.offsetVelocityY = smooth(
        self.offsetY, self.offsetVelocityY, lookY, rate, dt)
    self.x, self.velocityX = smooth(
        self.x, self.velocityX, x + self.offsetX, FOLLOW_RATE, dt)
    self.y, self.velocityY = smooth(
        self.y, self.velocityY, y + self.offsetY, FOLLOW_RATE, dt)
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

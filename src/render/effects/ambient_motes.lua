local g = love.graphics

local AmbientMotes = {}
AmbientMotes.__index = AmbientMotes

local DOT_COUNT = 7             -- Per repeating area at the default camera zoom.
local HORIZONTAL_SPAN = 1440    -- World pixels.
local VERTICAL_SPAN = 190
local BAND_START = 0.09         -- Fractions of the view height, measured from the top.
local BAND_END = 0.32
local BAND_FADE = 0.05
local PLAYER_CLEARANCE = 130   -- Screen pixels around the character's body.
local PLAYER_FADE = 45
local PLAYER_BODY_OFFSET = 26  -- World pixels above the character's feet.
local LOOP_SECONDS = 24        -- Time to travel one horizontal span.
local BLINKS_PER_LOOP = 7
local TEXTURE_SIZE = 32
local MAX_VISIBLE = 40
local TAU = 2 * math.pi

local function smoothstep(low, high, value)
    local t = math.max(0, math.min(1, (value - low) / (high - low)))
    return t * t * (3 - 2 * t)
end

local function makeTexture()
    local data = love.image.newImageData(TEXTURE_SIZE * 2, TEXTURE_SIZE)
    local half = TEXTURE_SIZE / 2
    data:mapPixel(function(x, y)
        -- The two colors share one texture and one draw batch.
        local dx = (x % TEXTURE_SIZE + 0.5 - half) / half
        local dy = (y + 0.5 - half) / half
        local radius = math.sqrt(dx * dx + dy * dy)
        local highlight = 1 - smoothstep(0.10, 0.27, radius)
        local alpha = radius < 0.32 and 1 or 0
        if x >= TEXTURE_SIZE then
            local white = 0.92 + 0.08 * highlight
            return white, white, white, alpha
        end
        return 1, 0.83 + 0.14 * highlight, 0.35 + 0.37 * highlight, alpha
    end)
    local image = g.newImage(data)
    image:setFilter("nearest", "nearest")
    data:release()
    return image
end

function AmbientMotes.new(seed)
    local rng = love.math.newRandomGenerator(seed)
    local texture = makeTexture()
    local width, height = texture:getDimensions()
    local yellow = g.newQuad(0, 0, TEXTURE_SIZE, TEXTURE_SIZE, width, height)
    local white = g.newQuad(TEXTURE_SIZE, 0, TEXTURE_SIZE, TEXTURE_SIZE, width, height)
    local particles = {}
    for i = 1, DOT_COUNT do
        particles[i] = {
            x = (i - 1 + 0.15 + 0.70 * rng:random()) * HORIZONTAL_SPAN / DOT_COUNT,
            y = (i - 1 + rng:random()) * VERTICAL_SPAN / DOT_COUNT,
            phase = rng:random() * TAU,
            quad = i % 2 == 0 and white or yellow,
            scale = (14 + rng:random() * 7) / TEXTURE_SIZE,
        }
    end
    return setmetatable({
        particles = particles,
        batch = g.newSpriteBatch(texture, MAX_VISIBLE, "stream"),
        time = 0,
    }, AmbientMotes)
end

function AmbientMotes:update(dt)
    self.time = (self.time + dt) % LOOP_SECONDS
end

function AmbientMotes:draw(camera, player)
    local width, height = g.getDimensions()
    local halfWidth, halfHeight = width / (2 * camera.zoom), height / (2 * camera.zoom)
    local margin = TEXTURE_SIZE / 2
    local left, right = camera.x - halfWidth - margin, camera.x + halfWidth + margin
    local viewTop = camera.y - halfHeight
    local viewHeight = height / camera.zoom
    local top = viewTop + viewHeight * BAND_START
    local bottom = viewTop + viewHeight * BAND_END
    local playerY = player.y - PLAYER_BODY_OFFSET
    local phase = self.time / LOOP_SECONDS * TAU
    local travel = self.time / LOOP_SECONDS * HORIZONTAL_SPAN
    local batch = self.batch
    batch:clear()

    for _, mote in ipairs(self.particles) do
        local motion = phase + mote.phase
        local x = (mote.x + travel) % HORIZONTAL_SPAN
        local y = mote.y + 6 * math.sin(2 * motion) + 3 * math.sin(3 * motion)
        local blink = 0.5 + 0.5 * math.sin(BLINKS_PER_LOOP * phase + mote.phase)
        local alpha = 0.17 + (0.72 + 0.11 * math.sin(motion)) * blink^2.0
        -- The dots travel in world space. Fade them where their routes enter
        -- or leave the upper band so camera movements never cut them off.
        local firstX = x + math.ceil((left - x) / HORIZONTAL_SPAN) * HORIZONTAL_SPAN
        local firstY = y + math.ceil((top - y) / VERTICAL_SPAN) * VERTICAL_SPAN
        for drawY = firstY, bottom, VERTICAL_SPAN do
            local screenHeight = (drawY - viewTop) / viewHeight
            local bandAlpha = smoothstep(BAND_START, BAND_START + BAND_FADE, screenHeight)
                * (1 - smoothstep(BAND_END - BAND_FADE, BAND_END, screenHeight))
            local dy = (drawY - playerY) * camera.zoom
            for drawX = firstX, right, HORIZONTAL_SPAN do
                if batch:getCount() >= MAX_VISIBLE then break end
                local dx = (drawX - player.x) * camera.zoom
                local distance = math.sqrt(dx * dx + dy * dy)
                local clearanceAlpha = smoothstep(PLAYER_CLEARANCE,
                    PLAYER_CLEARANCE + PLAYER_FADE, distance)
                local opacity = alpha * bandAlpha * clearanceAlpha
                if opacity > 0 then
                    batch:setColor(1, 1, 1, opacity)
                    batch:add(mote.quad, drawX, drawY, 0, mote.scale, mote.scale, margin, margin)
                end
            end
            if batch:getCount() >= MAX_VISIBLE then break end
        end
    end

    if batch:getCount() == 0 then return end
    g.push("all")
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("alpha", "alphamultiply")
    camera:attach()
    g.draw(batch)
    camera:detach()
    g.pop()
end

return AmbientMotes

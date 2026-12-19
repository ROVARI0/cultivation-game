local Config = require("src.config.world")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Streaming = {}

function Streaming.bounds(chunks, camera, player)
    local width, height = love.graphics.getDimensions()
    local x0, y0 = camera:screenToWorld(0, 0)
    local x1, y1 = camera:screenToWorld(width, height)
    local minX, minY = Projection.toTile(x0, y0, 0)
    local maxX, maxY = Projection.toTile(x1, y1, Config.maxElevation + 1)
    minY = select(2, Projection.toTile(x1, y0, 0))
    maxY = select(2, Projection.toTile(x0, y1, Config.maxElevation + 1))

    -- Snap drawing bounds so movement between tiles can reuse the terrain batch.
    local left = math.floor((minX - 4) / 8) * 8
    local top = math.floor((minY - 4) / 8) * 8
    local right = math.ceil((maxX + 5) / 8) * 8
    local bottom = math.ceil((maxY + 5) / 8) * 8
    local size = Config.chunkSize
    local cx0, cy0 = math.floor(left / size) - 1, math.floor(top / size) - 1
    local cx1, cy1 = math.floor(right / size) + 1, math.floor(bottom / size) + 1
    local bounds = cx0 .. "," .. cy0 .. "," .. cx1 .. "," .. cy1

    if bounds ~= chunks.viewBounds then
        chunks:prioritize(cx0, cy0, cx1, cy1, player.tileX, player.tileY)
        chunks.viewBounds = bounds
    end

    return left, top, right, bottom
end

function Streaming.findSavedTile(chunks, state)
    local x, y = state.x, state.y
    -- A chunk boundary must not look like the edge of a trapped area.
    local size = Config.chunkSize
    for cy = math.floor((y - 16) / size), math.floor((y + 16) / size) do
        for cx = math.floor((x - 16) / size), math.floor((x + 16) / size) do
            chunks:request(cx, cy)
        end
    end
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    local tile = chunks:get(x, y)
    if Terrain.hasOpenRoute(chunks, x, y) then return tile end

    -- Prefer the closest connected ground at the previous elevation.
    for distance = 1, 4 do
        local fallback
        for dx = -distance, distance do
            local dy = distance - math.abs(dx)
            for sign = -1, 1, 2 do
                local nx, ny = x + dx, y + dy * sign
                if Terrain.hasOpenRoute(chunks, nx, ny) then
                    local candidate = chunks:get(nx, ny)
                    if candidate.height == tile.height then
                        state.x, state.y = nx, ny
                        return candidate
                    end
                    fallback = fallback or {nx, ny, candidate}
                end
                if dy == 0 then break end
            end
        end
        if fallback then
            state.x, state.y = fallback[1], fallback[2]
            return fallback[3]
        end
    end

    state.x, state.y = Config.spawnX, Config.spawnY
    chunks:request(math.floor(state.x / size), math.floor(state.y / size))
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    return chunks:get(state.x, state.y)
end

return Streaming

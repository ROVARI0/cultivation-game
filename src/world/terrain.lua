local Projection = require("src.world.projection")
local Config = require("src.world.config")

local Terrain = {}
Terrain.edges = {
    {x = 0, y = -1, bit = 1, name = "n"},
    {x = 1, y = 0, bit = 2, name = "e"},
    {x = 0, y = 1, bit = 4, name = "s"},
    {x = -1, y = 0, bit = 8, name = "w"},
}
local edges = Terrain.edges
local MAX_ASCENT = 2
local MAX_DROP = 2

function Terrain.shore(chunks, x, y)
    local mask, bank = 0, "grass"
    for _, edge in ipairs(edges) do
        local neighbor = chunks:get(x + edge.x, y + edge.y)
        if neighbor and neighbor.material ~= "water" then
            mask = mask + edge.bit
            if neighbor.material == "sand" then bank = "sand" end
        end
    end
    return mask, bank
end

function Terrain.walkable(tile)
    return tile and tile.material ~= "water" and not tile.cactus and not tile.tree
end

function Terrain.canStep(chunks, x, y, tx, ty)
    local source, destination = chunks:get(x, y), chunks:get(tx, ty)
    if not Terrain.walkable(source) or not Terrain.walkable(destination) then return false end

    local dx, dy = math.abs(tx - x), math.abs(ty - y)
    local change = destination.height - source.height
    if change > MAX_ASCENT or change < -MAX_DROP then return false end
    if dx + dy == 1 then return true end
    if dx ~= 1 or dy ~= 1 then return false end

    local minimum = math.min(source.height, destination.height)
    local maximum = math.max(source.height, destination.height)
    local horizontal, vertical = chunks:get(tx, y), chunks:get(x, ty)
    return Terrain.walkable(horizontal) and Terrain.walkable(vertical)
        and horizontal.height >= minimum and horizontal.height <= maximum
        and vertical.height >= minimum and vertical.height <= maximum
end

function Terrain.pick(chunks, wx, wy)
    local baseX, baseY = Projection.toTile(wx, wy, 0)
    local cx, cy = math.floor(baseX + 0.5), math.floor(baseY + 0.5)
    local heightShift = Config.elevationStep / Config.tileHeight
    local reach = math.ceil((Config.maxElevation + 1) * heightShift)
    local bestX, bestY, best
    for y = cy - 1, cy + reach do
        for x = cx - 1, cx + reach do
            local tile = chunks:get(x, y)
            if tile then
                local sampleX, sampleY = Projection.toTile(wx, wy, tile.height)
                if math.abs(sampleX - x) <= 0.5 and math.abs(sampleY - y) <= 0.5 then
                    if not best or x + y > bestX + bestY
                        or (x + y == bestX + bestY and x > bestX) then
                        bestX, bestY, best = x, y, tile
                    end
                end
            end
        end
    end
    return bestX, bestY, best
end

return Terrain
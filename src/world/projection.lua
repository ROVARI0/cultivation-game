local Config = require("src.world.config")

local Projection = {}
local halfWidth = Config.tileWidth / 2
local halfHeight = Config.tileHeight / 2

function Projection.toWorld(tileX, tileY, elevation)
    return (tileX - tileY) * halfWidth,
        (tileX + tileY) * halfHeight - elevation * Config.elevationStep
end

function Projection.toTile(x, y, elevation)
    local diagonal = x / halfWidth
    local row = (y + elevation * Config.elevationStep) / halfHeight
    return (row + diagonal) / 2, (row - diagonal) / 2
end

return Projection

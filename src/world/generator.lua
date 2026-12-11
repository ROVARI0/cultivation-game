local bit = require("bit")

local Generator = {}
local cacti = {
    "mature-wide", "mature-tall", "medium-bloom",
    "young-double-flower", "young-single-flower",
}

local CACTUS_REGION_SIZE = 16
local CACTUS_BORDER = 4
local CACTUS_PLACEMENT_SIZE = CACTUS_REGION_SIZE - 2 * CACTUS_BORDER

local function hash(seed, x, y, salt)
    local value = (seed + x * 73856093 + y * 19349663 + salt * 83492791) % 2147483647
    value = bit.bxor(value, bit.rshift(value, 16))
    value = (value * 48271) % 2147483647
    value = bit.bxor(value, bit.rshift(value, 13))
    return (value * 69621) % 2147483647
end

local function sampleCactus(seed, x, y)
    local regionX = math.floor(x / CACTUS_REGION_SIZE)
    local regionY = math.floor(y / CACTUS_REGION_SIZE)
    if hash(seed, regionX, regionY, 401) % 3 ~= 0 then return nil end

    -- Each eligible region has one candidate inside its border.
    local candidateX = regionX * CACTUS_REGION_SIZE + CACTUS_BORDER
        + hash(seed, regionX, regionY, 409) % CACTUS_PLACEMENT_SIZE
    local candidateY = regionY * CACTUS_REGION_SIZE + CACTUS_BORDER
        + hash(seed, regionX, regionY, 419) % CACTUS_PLACEMENT_SIZE
    if x == candidateX and y == candidateY then
        return cacti[hash(seed, x, y, 173) % #cacti + 1]
    end
end

-- The smaller contribution from the second axis gives the shelves long, straight edges.
local function terraceDistance(x, y, centerX, centerY)
    local dx = math.abs(x - centerX)
    local dy = math.abs(y - centerY) * 1.25
    return math.max(dx, dy) + math.min(dx, dy) * 0.5
end

local function starterTerraceHeight(x, y)
    -- Limit the preview to the hill and its low approach from spawn.
    if x < -1 or x > 24 or y < 10 or y > 31 then return end

    local hill = terraceDistance(x, y, 11, 20)
    if hill <= 8 then
        -- Offset the summit to leave a wide shelf on the approach side.
        if terraceDistance(x, y, 8, 18) <= 3.5 then return 3 end
        return 2
    end
    if hill <= 12 or terraceDistance(x, y, 19, 25) <= 8 then
        return 1
    end
end

local function sampleTerrain(seed, x, y)
    local variant = hash(seed, x, y, 1) % 3 + 1

    -- Leave a clear starter ledge for the first jump.
    if x >= 20 and x <= 39 and y >= 24 and y <= 28 then
        return {
            material = "grass", height = x >= 25 and 2 or 1, variant = variant,
        }
    end

    local terraceHeight = starterTerraceHeight(x, y)
    if terraceHeight then
        return {material = "grass", height = terraceHeight, variant = variant}
    end

    local sx, sy = (seed % 997) * 0.37, (seed % 991) * 0.41
    local detail = love.math.noise(sx + x * 0.095, sy + y * 0.095)
    local broad = love.math.noise(sx + x * 0.036, sy - y * 0.036)
    local moisture = love.math.noise(sx - 47 + x * 0.024, sy + 19 + y * 0.024)
    local dx, dy = (x - 31.5) / 8, (y - 15) / 5.5
    local basin = dx * dx + dy * dy + (detail - 0.5) * 0.6
    local fromClearing = math.max(math.abs(x - 31.5) - 14, math.abs(y - 15) - 10, 0)
    local lake = math.min(basin, moisture * 9 + math.max(0, 0.9 - fromClearing * 0.08))
    if lake < 1 then
        return {material = "water", height = 0, variant = lake < 0.72 and 2 or 1}
    end

    local material = (lake < 1.24 or broad < 0.32) and "sand" or "grass"
    local hills = broad * 0.75 + detail * 0.25
    local height = lake > 1.35 and hills > 0.51 and 2 or 1
    if lake > 1.60 and hills > 0.64 then height = 3 end

    local cactus
    if material == "sand" and lake > 1.20 then
        cactus = sampleCactus(seed, x, y)
    end
    return {material = material, height = height, variant = variant, cactus = cactus}
end

local treeNeighbors = {{0, -1}, {1, 0}, {0, 1}, {-1, 0}}

local function sampleTree(seed, x, y, tile)
    -- Leave the starter terraces, jump approach, and pond access clear.
    if x >= -2 and x <= 40 and y >= 9 and y <= 31 then return end

    local offset = (seed % 997) * 0.37
    local patch = love.math.noise(offset + x * 0.048, offset + y * 0.048)
    local rank = hash(seed, x, y, 523)
    if patch < 0.45 or (patch < 0.55 and rank % 100 >= 20) then return end

    -- Choose local minima in world coordinates to keep trunks apart.
    for dy = -1, 1 do
        for dx = -1, 1 do
            if dx ~= 0 or dy ~= 0 then
                local other = hash(seed, x + dx, y + dy, 523)
                if other < rank or (other == rank and (dy < 0 or (dy == 0 and dx < 0))) then
                    return
                end
            end
        end
    end

    local levelGrass, shore = 0, false
    for _, offset in ipairs(treeNeighbors) do
        local neighbor = sampleTerrain(seed, x + offset[1], y + offset[2])
        if neighbor.material == "grass" and neighbor.height == tile.height then
            levelGrass = levelGrass + 1
        elseif neighbor.material == "water" then
            shore = true
        end
    end
    if levelGrass < 2 or (shore and hash(seed, x, y, 541) % 4 ~= 0) then return end

    local typeRoll = hash(seed, x, y, 557) % 100
    if patch < 0.55 or typeRoll < 22 then return "small" end
    if patch > 0.62 and typeRoll >= 70 then return "tall" end
    return "medium"
end

function Generator.sample(seed, x, y)
    local tile = sampleTerrain(seed, x, y)
    if tile.material == "grass" then tile.tree = sampleTree(seed, x, y, tile) end
    return tile
end

return Generator
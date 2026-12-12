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
            material = "grass",
            height = x >= 25 and 2 or 1,
            variant = variant,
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

local function groveStrength(seed, x, y)
    -- Keep the first jump, spawn turning space, and a route to the south bank open.
    if x >= 18 and x <= 34 and math.abs(y - 25) <= 2 then return 0 end
    if math.abs(x - 32) <= 2 and y >= 15 and y <= 25 then return 0 end

    local offset = (seed % 997) * 0.37
    local broad = love.math.noise(offset + x * 0.035, offset + y * 0.035)
    local detail = love.math.noise(offset + 73 + x * 0.13, offset - 19 + y * 0.13)
    local strength = broad * 0.76 + detail * 0.24

    -- Weight a grove west of the pond and thin the near bank gradually.
    local grove = ((x - 22) / 7)^2 + ((y - 14) / 6)^2
    local bank = ((x - 35) / 9)^2 + ((y - 21) / 5)^2
    return strength + 0.32 * math.max(0, 1 - grove)
        - 0.38 * math.max(0, 1 - bank)
end

local function treeCandidate(seed, x, y)
    local strength = groveStrength(seed, x, y)
    if strength < 0.42 then return end

    local density = math.min(0.34, 0.012 + 3.6 * (strength - 0.42)^2)
    if hash(seed, x, y, 523) % 10000 < density * 10000 then
        return strength
    end
end

local raisedTreeRetention = {
    [2] = 30,
    [3] = 12,
}

local function sampleTree(seed, x, y, tile)
    local strength = treeCandidate(seed, x, y)
    if not strength then return end

    -- Keep the main groves on low ground and scatter trees on raised land.
    local retention = raisedTreeRetention[tile.height]
    if retention and hash(seed, x, y, 613) % 100 >= retention then return end

    -- Two open, level neighbors leave room beside the trunk. Testing raw
    -- candidates keeps this decision independent of chunk generation order.
    local exits = 0
    for _, direction in ipairs(treeNeighbors) do
        local nx, ny = x + direction[1], y + direction[2]
        local neighbor = sampleTerrain(seed, nx, ny)
        if neighbor.material == "grass" and neighbor.height == tile.height
            and not treeCandidate(seed, nx, ny) then
            exits = exits + 1
            if exits == 2 then break end
        end
    end
    if exits < 2 then return end

    local roll = hash(seed, x, y, 557) % 100
    if roll < 8 then return "gold" end
    if roll < 22 then return "red" end
    if roll >= (strength >= 0.58 and 70 or 86) then return "pine" end
    return "green"
end

function Generator.sample(seed, x, y)
    local tile = sampleTerrain(seed, x, y)
    if tile.material == "grass" then
        tile.tree = sampleTree(seed, x, y, tile)
    end
    return tile
end

return Generator
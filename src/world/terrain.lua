local Terrain = {}
Terrain.edges = {
    {x = 0, y = -1, bit = 1, name = "n"},
    {x = 1, y = 0, bit = 2, name = "e"},
    {x = 0, y = 1, bit = 4, name = "s"},
    {x = -1, y = 0, bit = 8, name = "w"},
}
local edges = Terrain.edges
local MAX_ASCENT, MAX_DROP = 1, 2

local function reachableHeight(from, to)
    local change = to - from
    return change >= -MAX_DROP and change <= MAX_ASCENT
end

function Terrain.walkable(tile)
    if not tile or tile.material == "water" or tile.tree then return false end
    local detail = tile.detail
    if not detail then return true end
    -- These stones use the solid prop shadow but do not block movement.
    if detail.key == "moss-rocks" or detail.key == "moss-pair" then return true end
    return not detail.solid and not detail.stele and detail.key ~= "mushroom-log-down-right"
        and detail.key ~= "mushroom-log-up-right"
end

-- Every cardinal step in this search is reversible. A second one-way
-- drop cannot be used to prove that the player can get back.
local searchRadius = 12
local function connected(chunks, x, y, goalX, goalY)
    local first = chunks:get(x, y)
    if not Terrain.walkable(first) then return false end
    local queue = {{x, y, first.height}}
    local seen = {[0] = true}
    local head = 1
    while head <= #queue do
        local cell = queue[head]
        head = head + 1
        for _, edge in ipairs(edges) do
            local nx, ny = cell[1] + edge.x, cell[2] + edge.y
            local distance = math.max(math.abs(nx - x), math.abs(ny - y))
            if distance <= searchRadius then
                local tile = chunks:get(nx, ny)
                local id = (ny - y) * (2 * searchRadius + 1) + nx - x
                if not seen[id] and Terrain.walkable(tile)
                    and math.abs(tile.height - cell[3]) <= MAX_ASCENT then
                    if goalX then
                        if nx == goalX and ny == goalY then return true end
                    elseif distance == searchRadius then
                        return true
                    end
                    seen[id] = true
                    queue[#queue + 1] = {nx, ny, tile.height}
                end
            end
        end
    end
    return false
end

function Terrain.hasOpenRoute(chunks, x, y)
    return connected(chunks, x, y)
end

local function canReturn(chunks, x, y, tx, ty)
    -- Pathfinding and held keys may query the same drop every frame.
    if not chunks.revision then return connected(chunks, tx, ty, x, y) end
    if chunks.returnRevision ~= chunks.revision then
        chunks.returnRevision = chunks.revision
        chunks.returnPaths = {}
    end
    local key = x .. "," .. y .. "/" .. tx .. "," .. ty
    if chunks.returnPaths[key] == nil then
        chunks.returnPaths[key] = connected(chunks, tx, ty, x, y)
    end
    return chunks.returnPaths[key]
end

function Terrain.canStep(chunks, x, y, tx, ty)
    local source, destination = chunks:get(x, y), chunks:get(tx, ty)
    if not Terrain.walkable(source) or not Terrain.walkable(destination) then return false end

    local dx, dy = math.abs(tx - x), math.abs(ty - y)
    if not reachableHeight(source.height, destination.height) then return false end
    if dx > 1 or dy > 1 then return false end
    if source.height - destination.height > MAX_ASCENT
        and not canReturn(chunks, x, y, tx, ty) then return false end
    if dx + dy == 1 then return true end
    if dx ~= 1 or dy ~= 1 then return false end

    local minimum = math.min(source.height, destination.height)
    local maximum = math.max(source.height, destination.height)
    local horizontal, vertical = chunks:get(tx, y), chunks:get(x, ty)
    return Terrain.walkable(horizontal) and Terrain.walkable(vertical)
        and horizontal.height >= minimum and horizontal.height <= maximum
        and vertical.height >= minimum and vertical.height <= maximum
end

-- A small square around the feet in tile coordinates. Keep a tiny
-- tolerance so touching a wall still permits motion parallel to it.
local radius = 0.12
local epsilon = 0.000001

local function slideAxis(chunks, along, across, delta, height, swap)
    if delta == 0 then return along end
    local direction = delta > 0 and 1 or -1
    local target = along + delta
    local leading = math.floor(target + direction * radius + 0.5)
    local first = math.floor(across - radius + 0.5 + epsilon)
    local last = math.floor(across + radius + 0.5 - epsilon)
    for side = first, last do
        local x, y = leading, side
        if swap then x, y = y, x end
        local tile = chunks:get(x, y)
        local open = Terrain.walkable(tile)
        if not open or tile.height ~= height then
            local limit = leading - direction * (0.5 + radius)
            local travel = math.max(0, (limit - along) * direction)
            local ledge = open and reachableHeight(height, tile.height)
            if ledge and height - tile.height > MAX_ASCENT then
                local px, py = math.floor(along + 0.5), math.floor(across + 0.5)
                if swap then px, py = py, px end
                ledge = Terrain.canStep(chunks, px, py, x, y)
            end
            return along + direction * travel, ledge
        end
    end
    return target
end

function Terrain.walk(chunks, x, y, height, dx, dy)
    -- Keep each sweep shorter than the foot width, including slow frames.
    local count = math.max(1, math.ceil(math.max(math.abs(dx), math.abs(dy)) / radius))
    local ledge = false
    for i = 1, count do
        local hitX, hitY
        x, hitX = slideAxis(chunks, x, y, dx / count, height, false)
        y, hitY = slideAxis(chunks, y, x, dy / count, height, true)
        ledge = ledge or hitX or hitY
    end
    return x, y, ledge
end

return Terrain

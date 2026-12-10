local Terrain = require("src.world.terrain")
local Projection = require("src.world.projection")

local Navigation = {}
local directions = {
    {0,-1}, {1,0}, {0,1}, {-1,0},
    {1,1}, {-1,1}, {1,-1}, {-1,-1},
}

local function stepCost(dx, dy)
    local x, y = Projection.toWorld(dx, dy, 0)
    return math.sqrt(x * x + y * y)
end

local function key(x, y)
    return x .. "," .. y
end

local function push(heap, node)
    local i = #heap + 1
    heap[i] = node
    while i > 1 do
        local parent = math.floor(i / 2)
        if heap[parent].priority <= node.priority then break end
        heap[i] = heap[parent]
        i = parent
    end
    heap[i] = node
end

local function pop(heap)
    local node, last = heap[1], table.remove(heap)
    local i = 1
    while i * 2 <= #heap do
        local child = i * 2
        if heap[child + 1] and heap[child + 1].priority < heap[child].priority then
            child = child + 1
        end
        if last.priority <= heap[child].priority then break end
        heap[i] = heap[child]
        i = child
    end
    if #heap > 0 then heap[i] = last end
    return node
end

function Navigation.findPath(chunks, x, y, tx, ty)
    if not Terrain.walkable(chunks:get(tx, ty)) then return nil end
    local queue, costs = {}, {[key(x, y)] = 0}
    push(queue, {x = x, y = y, cost = 0, priority = stepCost(tx - x, ty - y)})

    for _ = 1, 2600 do
        if #queue == 0 then break end
        local current = pop(queue)
        if current.x == tx and current.y == ty then
            local reverse, path = {}, {}
            while current.parent do
                reverse[#reverse + 1] = current
                current = current.parent
            end
            for i = #reverse, 1, -1 do
                path[#path + 1] = {x = reverse[i].x, y = reverse[i].y}
            end
            return path
        end

        if current.cost == costs[key(current.x, current.y)] then
            for _, offset in ipairs(directions) do
                local nx, ny = current.x + offset[1], current.y + offset[2]
                local id = key(nx, ny)
                local cost = current.cost + stepCost(offset[1], offset[2])
                if cost < (costs[id] or math.huge)
                    and Terrain.canStep(chunks, current.x, current.y, nx, ny) then
                    costs[id] = cost
                    push(queue, {
                        x = nx, y = ny, cost = cost, parent = current,
                        priority = cost + stepCost(tx - nx, ty - ny),
                    })
                end
            end
        end
    end
    return nil
end

return Navigation
local Config = require("src.world.config")
local Generator = require("src.world.generator")

local Chunks = {}
Chunks.__index = Chunks
local size = Config.chunkSize

local function key(x, y)
    return x .. "," .. y
end

function Chunks.new(seed, removed)
    return setmetatable({
        seed = seed, removed = removed, loaded = {}, pending = {},
        requests = {}, revision = 0, count = 0,
    }, Chunks)
end

function Chunks:get(x, y)
    local cx, cy = math.floor(x / size), math.floor(y / size)
    local chunk = self.loaded[key(cx, cy)]
    return chunk and chunk.cells[(y - cy * size) * size + (x - cx * size) + 1]
end

function Chunks:removeCactus(x, y)
    local tile = self:get(x, y)
    if not tile or not tile.cactus then return false end
    tile.cactus = nil
    self.removed[key(x, y)] = true
    self.revision = self.revision + 1
    return true
end

function Chunks:request(cx, cy)
    local id = key(cx, cy)
    if not self.loaded[id] and not self.pending[id] then
        self.pending[id] = true
        self.requests[#self.requests + 1] = {x = cx, y = cy, id = id, cells = {}, row = 0}
    end
end

function Chunks:prioritize(left, top, right, bottom, playerX, playerY)
    for cy = top, bottom do
        for cx = left, right do self:request(cx, cy) end
    end

    for id, chunk in pairs(self.loaded) do
        if chunk.x < left - 1 or chunk.x > right + 1
            or chunk.y < top - 1 or chunk.y > bottom + 1 then
            self.loaded[id] = nil
            self.count = self.count - 1
            self.revision = self.revision + 1
        end
    end

    local nextRequests = {}
    for _, job in ipairs(self.requests) do
        if job.x >= left and job.x <= right and job.y >= top and job.y <= bottom then
            nextRequests[#nextRequests + 1] = job
        else
            self.pending[job.id] = nil
        end
    end
    local cx, cy = math.floor(playerX / size), math.floor(playerY / size)
    table.sort(nextRequests, function(a, b)
        local ad = math.abs(a.x - cx) + math.abs(a.y - cy)
        local bd = math.abs(b.x - cx) + math.abs(b.y - cy)
        if ad ~= bd then return ad < bd end
        if a.y ~= b.y then return a.y < b.y end
        return a.x < b.x
    end)
    self.requests = nextRequests
end

function Chunks:generate(maxRows, budget)
    local deadline = love.timer.getTime() + budget
    for _ = 1, maxRows do
        local job = self.requests[1]
        if not job or love.timer.getTime() >= deadline then return end
        local y = job.y * size + job.row
        for localX = 0, size - 1 do
            local x = job.x * size + localX
            local tile = Generator.sample(self.seed, x, y)
            if tile.cactus and self.removed[key(x, y)] then tile.cactus = nil end
            job.cells[job.row * size + localX + 1] = tile
        end

        job.row = job.row + 1
        if job.row == size then
            self.loaded[job.id] = job
            self.pending[job.id] = nil
            table.remove(self.requests, 1)
            self.count = self.count + 1
            self.revision = self.revision + 1
        end
    end
end

function Chunks:hasRequest()
    return #self.requests > 0
end

return Chunks

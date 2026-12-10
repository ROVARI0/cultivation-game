local Config = require("src.world.config")

local Save = {}
local sequence = 0

local function checksum(payload)
    return love.data.encode("string", "hex", love.data.hash("sha256", payload))
end

local function readSlot(slot)
    local packed = love.filesystem.read("terrain-world-" .. slot .. ".txt")
    if not packed then return nil end
    local digest, payload = packed:match("^([a-f0-9]+)\n(.*)$")
    if not digest or checksum(payload) ~= digest then return nil end

    local header, edits = payload:match("^([^\n]+)\n(.*)$")
    if not header then return nil end
    local schema, serial, generator, seed, x, y =
        header:match("^(%d+) (%d+) (%d+) (%d+) (%-?%d+) (%-?%d+)$")
    if tonumber(schema) ~= 1 or not x then return nil end

    local removed = {}
    for row in edits:gmatch("[^\n]+") do
        if not row:match("^%-?%d+,%-?%d+$") then return nil end
        removed[row] = true
    end
    return {
        sequence = tonumber(serial), generator = tonumber(generator),
        seed = tonumber(seed), x = tonumber(x), y = tonumber(y), removed = removed,
    }
end

function Save.load()
    local a, b = readSlot(0), readSlot(1)
    local latest = a
    if b and (not a or b.sequence > a.sequence) then latest = b end
    if latest then
        assert(latest.generator == Config.generatorVersion, "This save needs a different terrain generator version")
        sequence = latest.sequence
        return latest
    end
    sequence = 0
    return {seed = Config.seed, x = Config.spawnX, y = Config.spawnY, removed = {}}
end

function Save.write(seed, x, y, removed)
    local nextSequence = sequence + 1
    local lines = {("1 %d %d %d %d %d"):format(nextSequence, Config.generatorVersion, seed, x, y)}
    local keys = {}
    for position in pairs(removed) do keys[#keys + 1] = position end
    table.sort(keys)
    for _, position in ipairs(keys) do lines[#lines + 1] = position end

    local payload = table.concat(lines, "\n") .. "\n"
    local ok = love.filesystem.write(
        "terrain-world-" .. nextSequence % 2 .. ".txt",
        checksum(payload) .. "\n" .. payload
    )
    if ok then sequence = nextSequence end
    return ok
end

return Save

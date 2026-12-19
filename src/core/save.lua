local Config = require("src.config.world")

local Save = {}
local sequence = 0
local legacyPrefix = "terrain-world-"
local versionPrefix = ("terrain-world-v%d-"):format(Config.generatorVersion)
-- Terrain experiments always use their own slots, even on a fresh install.
local defaultPrefix = Config.generatorVersion == 5 and legacyPrefix or versionPrefix
local writePrefix = defaultPrefix

local function checksum(payload)
    return love.data.encode("string", "hex", love.data.hash("sha256", payload))
end

local function readSave(filename)
    local packed = love.filesystem.read(filename)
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
    local latest
    local function consider(state)
        if state and state.generator == Config.generatorVersion
            and (not latest or state.sequence > latest.sequence) then
            latest = state
        end
    end

    writePrefix = defaultPrefix
    for slot = 0, 1 do
        local legacy = readSave(legacyPrefix .. slot .. ".txt")
        if legacy and legacy.generator ~= Config.generatorVersion then
            -- A different terrain version still owns one of the shared slots.
            writePrefix = versionPrefix
        end
        consider(legacy)
    end
    for slot = 0, 1 do
        local filename = versionPrefix .. slot .. ".txt"
        if love.filesystem.getInfo(filename, "file") then
            writePrefix = versionPrefix
            consider(readSave(filename))
        end
    end

    if not latest and Config.generatorVersion == 5 then
        -- V6 saved a copy of the original V5 world before migration.
        for _, name in ipairs(love.filesystem.getDirectoryItems("")) do
            if name:match("^terrain%-world%-v5%-[a-f0-9]+%.bak$") then
                consider(readSave(name))
            end
        end
    end

    sequence = latest and latest.sequence or 0
    if latest then return latest end
    local seed = Config.randomizeNewWorld and love.math.random(1, 2147483646) or Config.seed
    local initial = {seed=seed, x=Config.spawnX, y=Config.spawnY, removed={}}
    -- Persist the fresh seed before the first manual save.
    if not Save.write(seed, initial.x, initial.y, initial.removed) then
        print("Could not persist new world seed. Use F5 to retry.")
    end
    return initial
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
        writePrefix .. nextSequence % 2 .. ".txt",
        checksum(payload) .. "\n" .. payload
    )
    if ok then sequence = nextSequence end
    return ok
end

return Save

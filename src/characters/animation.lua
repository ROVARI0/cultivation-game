local Config = require("src.config.player")
local Directions = require("src.characters.directions")
local FRAME_SIZE = Config.frameSize
local Animation = {}
local cache = {}

local function loadClip(kind, pose, root)
    local path = root .. kind .. "/" .. kind .. "-" .. pose[1] .. ".png"
    local image = love.graphics.newImage(path)
    image:setFilter("linear", "linear")

    local width, height = image:getDimensions()
    assert(height == FRAME_SIZE and width % FRAME_SIZE == 0,
        ("Expected one row of matching cells, got %dx%d in %s"):format(width, height, path))
    local frameCount = width / FRAME_SIZE
    local centered = kind == "run" or kind == "death"

    local frames = {}
    for index = 0, frameCount - 1 do
        frames[index + 1] = love.graphics.newQuad(
            index * FRAME_SIZE, 0,
            FRAME_SIZE, FRAME_SIZE,
            width, height
        )
    end

    return {
        image = image,
        path = path,
        frames = frames,
        footX = centered and 128 or pose[2],
        footY = centered and 248 or pose[3],
        scale = Config.spriteScale,
    }
end

-- Share clips between all actors, including after a respawn. The renderer
-- also keys its silhouette cache by the clip table.
function Animation.load(root, kinds)
    local clips = cache[root] or {}
    cache[root] = clips
    for _, kind in ipairs(kinds) do
        if not clips[kind] then
            local bank = {}
            for direction, pose in pairs(Directions.poses) do
                bank[direction] = loadClip(kind, pose, root)
            end
            clips[kind] = bank
        end
    end
    return clips
end

return Animation

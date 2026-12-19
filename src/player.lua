local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")

local Player = {}

local WALK_SPEED = 130
local ACCEL_TIME = 0.075
local RUN_SPEED = 208
local STRIDE_LENGTH = 104
local IDLE_LOOP_TIME = 1.5
local DEATH_FPS = 10

local FRAME_SIZE = 256
local SPRITE_SCALE = 0.29
Player.spriteScale = SPRITE_SCALE
local CHARACTER_DIR = "assets/characters/cultivators/"

local sharpenShader
local SHARPEN_SOURCE = [[
    vec4 premultipliedSample(Image sheet, vec2 uv)
    {
        vec4 sampleColor = Texel(sheet, uv);
        return vec4(sampleColor.rgb * sampleColor.a, sampleColor.a);
    }

    vec4 effect(vec4 tint, Image sheet, vec2 uv, vec2 screenPosition)
    {
        vec2 dx = dFdx(uv);
        vec2 dy = dFdy(uv);
        // Each display pixel spans roughly four source pixels per axis.
        // Average the covered area in premultiplied color to smooth the silhouette.
        vec4 average = vec4(0.0);
        for (int y = 0; y < 4; ++y) {
            for (int x = 0; x < 4; ++x) {
                vec2 offset = (vec2(float(x), float(y)) - 1.5) * 0.25;
                average += premultipliedSample(sheet, uv + dx * offset.x + dy * offset.y);
            }
        }
        average *= 0.0625;
        vec3 color = average.rgb / max(average.a, 0.0001);

        // Sharpen only opaque interior pixels. Keep alpha equal to area coverage.
        vec4 around = (
            premultipliedSample(sheet, uv - dx) +
            premultipliedSample(sheet, uv + dx) +
            premultipliedSample(sheet, uv - dy) +
            premultipliedSample(sheet, uv + dy)
        ) * 0.25;
        float interior = smoothstep(0.95, 1.0, min(average.a, around.a));
        vec3 neighbors = around.rgb / max(around.a, 0.0001);
        color += (color - neighbors) * (0.30 * interior);
        return vec4(clamp(color, 0.0, 1.0), average.a) * tint;
    }
]]

-- Direction, planted foot center and baseline for the new 256px cells.
local directions = {
    up = {"north", 128, 248},
    down = {"south", 128, 248},
    left = {"west", 119, 248},
    right = {"east", 137, 248},
    ["top-left"] = {"north-west", 123, 247},
    ["top-right"] = {"north-east", 133, 247},
    ["bottom-left"] = {"south-west", 122, 248},
    ["bottom-right"] = {"south-east", 134, 248},
}

local function loadClip(kind, pose)
    local path = CHARACTER_DIR .. kind .. "/" .. kind .. "-" .. pose[1] .. ".png"
    local image = love.graphics.newImage(path)
    image:setFilter("linear", "linear")

    local width, height = image:getDimensions()
    assert(height == FRAME_SIZE and width % FRAME_SIZE == 0,
        ("Expected one row of 256px cells, got %dx%d in %s"):format(width, height, path))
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
        scale = SPRITE_SCALE,
    }
end

local function facing(dx, dy)
    if math.abs(dx) <= math.abs(dy) * 0.4142 then
        return dy < 0 and "up" or "down"
    end

    if math.abs(dy) <= math.abs(dx) * 0.4142 then
        return dx < 0 and "left" or "right"
    end

    local vertical = dy < 0 and "top-" or "bottom-"
    local horizontal = dx < 0 and "left" or "right"
    return vertical .. horizontal
end

-- Keep texture and clip identities stable across respawns. The renderer
-- uses each clip as the key for its cached silhouette samples.
local function loadAnimations()
    if Player.idleClips then return end
    sharpenShader = love.graphics.newShader(SHARPEN_SOURCE)
    for _, kind in ipairs({"idle", "walk", "run", "death"}) do
        local bank = {}
        for direction, pose in pairs(directions) do
            bank[direction] = loadClip(kind, pose)
        end
        Player[kind .. "Clips"] = bank
    end
end

function Player.load(x, y, tile)
    loadAnimations()
    Player.dead, Player.deathTime, Player.running = false, 0, false

    Player.tileX, Player.tileY = x, y
    Player.gridX, Player.gridY = x, y
    Player.elevation = tile.height
    Player.x, Player.y = Projection.toWorld(x, y, Player.elevation)

    Player.facing, Player.stride = "right", 0
    Player.idleFacing, Player.idleTime = nil, 0
    Player.walking = false
    Player.keyboard = nil
    Player.walkSpeed = 0
end

function Player.stopWalk()
    Player.running = false
    Player.walkSpeed = 0
    Player.keyboard = nil
    Player.tileX = math.floor(Player.gridX + 0.5)
    Player.tileY = math.floor(Player.gridY + 0.5)
    Player.walking = false
end

function Player.die()
    if Player.dead then return false end
    Player.stopWalk()
    Player.dead, Player.deathTime = true, 0
    return true
end

function Player.move(chunks, dx, dy, running, resolveWalk)
    if Player.dead then return false end
    if dx == 0 and dy == 0 then return false end
    local vx, vy = Projection.toWorld(dx, dy, 0)
    local scale = 1 / math.sqrt(vx * vx + vy * vy)
    Player.keyboard = {resolveWalk = resolveWalk or Terrain.walk, chunks = chunks, vx = dx * scale, vy = dy * scale, running = running}
    Player.facing = facing(vx, vy)
    return true
end

local function walk(input, dt)
    -- Integrate the acceleration ramp, including frames that reach top speed.
    local speed = Player.walkSpeed
    Player.running = input.running == true
    local target = Player.running and RUN_SPEED or WALK_SPEED
    local acceleration = WALK_SPEED / ACCEL_TIME
    local ramp = math.min(dt, math.abs(target - speed) / acceleration)
    local change = acceleration * ramp
    Player.walkSpeed = math.max(speed - change, math.min(target, speed + change))
    local travel = (speed + Player.walkSpeed) * 0.5 * ramp + target * (dt - ramp)
    local x, y, ledge = input.resolveWalk(input.chunks, Player.gridX, Player.gridY,
        Player.elevation, input.vx * travel, input.vy * travel)
    local dx, dy = Projection.toWorld(x - Player.gridX, y - Player.gridY, 0)
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 0.000001 then
        Player.gridX, Player.gridY = x, y
        Player.tileX, Player.tileY = math.floor(x + 0.5), math.floor(y + 0.5)
        Player.x, Player.y = Projection.toWorld(x, y, Player.elevation)
        Player.walking = true
        Player.stride = (Player.stride + distance / STRIDE_LENGTH) % 1
        Player.idleFacing, Player.idleTime = nil, 0
    end
    return ledge
end

local function updateMotion(dt)
    Player.walking = false
    local ledge
    if Player.keyboard then
        ledge = walk(Player.keyboard, dt)
        Player.keyboard = nil
        if Player.walking then return ledge end
    end

    if Player.idleFacing == Player.facing then
        Player.idleTime = (Player.idleTime + dt) % IDLE_LOOP_TIME
    else
        Player.idleFacing, Player.idleTime = Player.facing, 0
    end
    return ledge
end

function Player.update(dt)
    if Player.dead then
        Player.deathTime = math.min(Player.deathTime + dt, #Player.deathClips[Player.facing].frames / DEATH_FPS)
        return
    end
    return updateMotion(dt)
end

-- Drawing, shadows and occlusion must sample the same physical sheet.
function Player.animationFrame()
    local direction = Player.facing
    if Player.dead then
        local clip = Player.deathClips[direction]
        return clip, math.min(#clip.frames, 1 + math.floor(Player.deathTime * DEATH_FPS))
    end

    local idle = Player.idleClips[direction]
    if Player.walking then
        local clip = (Player.running and Player.runClips or Player.walkClips)[direction]
        return clip, 1 + math.floor(Player.stride * #clip.frames)
    end
    return idle, 1 + math.floor(Player.idleTime / IDLE_LOOP_TIME * #idle.frames)
end

function Player.drawBody()
    local clip, frame = Player.animationFrame()
    love.graphics.setColor(1, 1, 1, 1)
    local previousShader = love.graphics.getShader()
    love.graphics.setShader(sharpenShader)
    love.graphics.draw(
        clip.image, clip.frames[frame],
        Player.x, Player.y, 0,
        clip.scale, clip.scale, clip.footX, clip.footY
    )
    love.graphics.setShader(previousShader)
end

return Player

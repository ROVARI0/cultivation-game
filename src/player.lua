local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")

local Player = {}

local WALK_SPEED = 130
local JUMP_TIME = 0.40
local JUMP_ARC = 0.82
local TALL_JUMP_TIME = 0.50
local TALL_JUMP_LIFT = 0.32
local TALL_JUMP_CLEARANCE = 0.35

local FRAME_TRAVEL = 104 / 6
local WALK_FRAME_COUNT = 6
local IDLE_FRAME_COUNT = 8
local IDLE_FPS = 8
local IDLE_LOOP_TIME = IDLE_FRAME_COUNT / IDLE_FPS
local BLINK_FRAME = 6
local BLINK_HOLD = 0.25
local BLINK_CYCLE = 3
local BLINK_START = BLINK_CYCLE - IDLE_LOOP_TIME
    + (BLINK_FRAME - 1) / IDLE_FPS

local IDLE_FOOT_Y = 243
local FRAME_SIZE = 256
local SPRITE_SCALE = 0.29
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
        vec2 quarterX = dx * 0.25;
        vec2 quarterY = dy * 0.25;

        vec4 subpixels = (
            premultipliedSample(sheet, uv - quarterX - quarterY) +
            premultipliedSample(sheet, uv - quarterX + quarterY) +
            premultipliedSample(sheet, uv + quarterX - quarterY) +
            premultipliedSample(sheet, uv + quarterX + quarterY)
        ) * 0.25;

        vec4 center = mix(premultipliedSample(sheet, uv), subpixels, 0.42);
        vec4 around = (
            premultipliedSample(sheet, uv - dx * 0.8) +
            premultipliedSample(sheet, uv + dx * 0.8) +
            premultipliedSample(sheet, uv - dy * 0.8) +
            premultipliedSample(sheet, uv + dy * 0.8)
        ) * 0.25;

        vec4 sharp = center + (center - around) * 0.42;
        float alpha = clamp(sharp.a, 0.0, 1.0);
        vec3 rgb = clamp(sharp.rgb / max(alpha, 0.0001), 0.0, 1.0);
        return vec4(rgb, alpha) * tint;
    }
]]

local directions = {
    up = {"north", 128, 246},
    down = {"south", 128, 244},
    left = {"west", 127, 243},
    right = {"east", 129, 243},
    ["top-left"] = {"north-west", 137, 242},
    ["top-right"] = {"north-east", 119, 242},
    ["bottom-left"] = {"south-west", 128, 243},
    ["bottom-right"] = {"south-east", 128, 242},
}

local function loadClip(kind, pose, frameCount, footY)
    local path = CHARACTER_DIR .. kind .. "/" .. kind .. "-" .. pose[1] .. ".png"
    local image = love.graphics.newImage(path)
    image:setFilter("linear", "linear")

    local width, height = image:getDimensions()
    assert(
        width == FRAME_SIZE * frameCount and height == FRAME_SIZE,
        ("Expected a %d x %d strip: %s"):format(
            FRAME_SIZE * frameCount, FRAME_SIZE, path
        )
    )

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
        footX = pose[2],
        footY = footY,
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

function Player.load(x, y, tile)
    sharpenShader = sharpenShader or love.graphics.newShader(SHARPEN_SOURCE)
    Player.clips, Player.idleClips = {}, {}

    for direction, pose in pairs(directions) do
        Player.clips[direction] = loadClip("walk", pose, WALK_FRAME_COUNT, pose[3])

        local idle = loadClip("idle", pose, IDLE_FRAME_COUNT, IDLE_FOOT_Y)
        idle.hasBlink = pose[1]:sub(1, 5) ~= "north"
        Player.idleClips[direction] = idle
    end

    Player.tileX, Player.tileY = x, y
    Player.gridX, Player.gridY = x, y
    Player.elevation = tile.height
    Player.x, Player.y = Projection.toWorld(x, y, Player.elevation)

    Player.facing, Player.stride = "down", 0
    Player.idleFacing, Player.idleTime = nil, 0
    Player.walking, Player.step = false, nil
end

local function startMotion(chunks, x, y, tx, ty, jumping)
    local source = chunks:get(x, y)
    if not Terrain.walkable(source) then return false end

    local sameTile = tx == x and ty == y
    if sameTile then
        if not jumping then return false end
    elseif not Terrain.canStep(chunks, x, y, tx, ty) then
        return false
    end

    local destination = chunks:get(tx, ty)
    if not jumping and source.height ~= destination.height then
        return false, "ledge"
    end

    -- tx/ty identify the landing tile for gameplay. endX/endY identify
    -- where the feet land, which can be off-center for a stationary hop.
    local endX, endY = tx, ty
    if sameTile then
        endX, endY = Player.gridX, Player.gridY
    end

    local vx, vy = Projection.toWorld(
        endX - Player.gridX, endY - Player.gridY, 0
    )
    local length = math.sqrt(vx * vx + vy * vy)
    if length < 0.0001 and not jumping then return false end

    if not sameTile then
        local dx, dy = Projection.toWorld(tx - x, ty - y, 0)
        Player.facing = facing(dx, dy)
    end

    local tallJump = jumping and math.abs(destination.height - source.height) == 2
    local duration = length / WALK_SPEED
    if jumping then
        duration = tallJump and TALL_JUMP_TIME or JUMP_TIME
    end

    Player.tileX, Player.tileY = x, y
    Player.step = {
        tx = tx,
        ty = ty,
        startX = Player.gridX,
        startY = Player.gridY,
        endX = endX,
        endY = endY,
        startZ = source.height,
        endZ = destination.height,
        jumping = jumping,
        tallJump = tallJump,
        length = length,
        duration = duration,
        elapsed = 0,
    }

    return true
end

function Player.startStep(chunks, tx, ty, jumping)
    if Player.step then return false end
    return startMotion(chunks, Player.tileX, Player.tileY, tx, ty, jumping)
end

function Player.stopWalk()
    local step = Player.step
    if not step or step.jumping then return end

    Player.tileX = math.floor(Player.gridX + 0.5)
    Player.tileY = math.floor(Player.gridY + 0.5)
    Player.step = nil
    Player.walking = false
end

function Player.move(chunks, dx, dy, jumping)
    local step = Player.step
    if step and step.jumping then return false end

    if step then
        if step.inputX ~= dx or step.inputY ~= dy then
            Player.stopWalk()
            step = nil
        elseif not jumping then
            return false
        end
    end

    local x = math.floor(Player.gridX + 0.5)
    local y = math.floor(Player.gridY + 0.5)
    local moved, reason = startMotion(chunks, x, y, x + dx, y + dy, jumping)

    -- Allow walking along an obstructed corner. At a valid ledge, stay
    -- facing the requested direction so Space can take the intended jump.
    if not moved and reason ~= "ledge" and dx ~= 0 and dy ~= 0 and not jumping then
        local firstReason
        moved, firstReason = startMotion(chunks, x, y, x + dx, y, false)

        if not moved then
            local secondReason
            moved, secondReason = startMotion(chunks, x, y, x, y + dy, false)
            reason = reason or firstReason or secondReason
        end
    end

    if not moved then
        if not step and (dx ~= 0 or dy ~= 0) then
            local screenX, screenY = Projection.toWorld(dx, dy, 0)
            Player.facing = facing(screenX, screenY)
        end
        return false, reason
    end

    Player.step.inputX, Player.step.inputY = dx, dy
    return true
end

function Player.update(dt)
    local step = Player.step
    Player.walking = step ~= nil and not step.jumping

    if not step then
        if Player.idleFacing == Player.facing then
            local clip = Player.idleClips[Player.facing]
            local duration = clip.hasBlink and BLINK_CYCLE or IDLE_LOOP_TIME
            Player.idleTime = (Player.idleTime + dt) % duration
        else
            Player.idleFacing, Player.idleTime = Player.facing, 0
        end
        return
    end

    Player.idleFacing, Player.idleTime = nil, 0

    local elapsed = math.min(step.duration, step.elapsed + dt)
    local fraction = elapsed / step.duration
    local travel = (elapsed - step.elapsed) / step.duration * step.length
    step.elapsed = elapsed

    local z = step.startZ + (step.endZ - step.startZ) * fraction
    local horizontal = fraction

    if step.tallJump then
        local descending = step.endZ < step.startZ
        local progress = descending and 1 - fraction or fraction
        local low = math.min(step.startZ, step.endZ)
        local high = math.max(step.startZ, step.endZ)
        local crossing = math.max(
            0, (progress - TALL_JUMP_LIFT) / (1 - TALL_JUMP_LIFT)
        )

        if progress < TALL_JUMP_LIFT then
            local lift = progress / TALL_JUMP_LIFT
            z = low + (high + TALL_JUMP_CLEARANCE - low) * lift * (2 - lift)
        else
            z = high + TALL_JUMP_CLEARANCE * (1 - crossing * crossing)
        end

        local glide = crossing * crossing * (3 - 2 * crossing)
        horizontal = descending and 1 - glide or glide
    elseif step.jumping then
        z = z + 4 * JUMP_ARC * fraction * (1 - fraction)
    end

    Player.gridX = step.startX + (step.endX - step.startX) * horizontal
    Player.gridY = step.startY + (step.endY - step.startY) * horizontal
    Player.elevation = z
    Player.x, Player.y = Projection.toWorld(Player.gridX, Player.gridY, z)

    if Player.walking then
        Player.stride = (Player.stride + travel / FRAME_TRAVEL) % WALK_FRAME_COUNT
    end

    if elapsed == step.duration then
        Player.tileX, Player.tileY = step.tx, step.ty
        Player.step = nil
    end
end

function Player.animationFrame()
    local step = Player.step

    -- A walk can finish during update, before the next held-key step starts.
    -- Keep its final stride frame when drawing that tile boundary.
    if step or Player.walking then
        local frame = step and step.jumping and 1 or math.floor(Player.stride) + 1
        return Player.clips[Player.facing], frame
    end

    local clip = Player.idleClips[Player.facing]
    local time = Player.idleTime

    if clip.hasBlink and time >= BLINK_START and time < BLINK_START + BLINK_HOLD then
        return clip, BLINK_FRAME
    end

    local frame = math.floor((time % IDLE_LOOP_TIME) * IDLE_FPS) + 1
    if clip.hasBlink and frame == BLINK_FRAME then
        frame = BLINK_FRAME + 1
    end

    return clip, frame
end

function Player.draw()
    local clip, frame = Player.animationFrame()

    local shadowX, shadowY = Player.x, Player.y
    local step = Player.step
    if step and step.jumping then
        local ground = step.elapsed < step.duration / 2 and step.startZ or step.endZ
        shadowX, shadowY = Projection.toWorld(Player.gridX, Player.gridY, ground)
    end

    love.graphics.setColor(0.14, 0.22, 0.04, 0.13)
    love.graphics.ellipse("fill", shadowX + 2, shadowY + 1, 13, 5)
    love.graphics.setColor(0.14, 0.22, 0.04, 0.19)
    love.graphics.ellipse("fill", shadowX + 1, shadowY, 9, 3)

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
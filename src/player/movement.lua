local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Directions = require("src.characters.directions")
local Config = require("src.config.player")
local Movement = {}

function Movement.stop(player)
    player.running = false
    player.walkSpeed = 0
    player.keyboard = nil
    player.tileX = math.floor(player.gridX + 0.5)
    player.tileY = math.floor(player.gridY + 0.5)
    player.walking = false
end

function Movement.queue(player, chunks, dx, dy, running, resolveWalk)
    if player.dead then return false end
    if dx == 0 and dy == 0 then return false end
    local vx, vy = Projection.toWorld(dx, dy, 0)
    local scale = 1 / math.sqrt(vx * vx + vy * vy)
    player.keyboard = {resolveWalk = resolveWalk or Terrain.walk, chunks = chunks, vx = dx * scale, vy = dy * scale, running = running}
    player.facing = Directions.facing(vx, vy)
    return true
end

local function walk(player, input, dt)
    -- Integrate the acceleration ramp, including frames that reach top speed.
    local speed = player.walkSpeed
    player.running = input.running == true
    local target = player.running and Config.runSpeed or Config.walkSpeed
    local acceleration = Config.walkSpeed / Config.accelerationTime
    local ramp = math.min(dt, math.abs(target - speed) / acceleration)
    local change = acceleration * ramp
    player.walkSpeed = math.max(speed - change, math.min(target, speed + change))
    local travel = (speed + player.walkSpeed) * 0.5 * ramp + target * (dt - ramp)
    local x, y, ledge = input.resolveWalk(input.chunks, player.gridX, player.gridY,
        player.elevation, input.vx * travel, input.vy * travel)
    local dx, dy = Projection.toWorld(x - player.gridX, y - player.gridY, 0)
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 0.000001 then
        player.gridX, player.gridY = x, y
        player.tileX, player.tileY = math.floor(x + 0.5), math.floor(y + 0.5)
        player.x, player.y = Projection.toWorld(x, y, player.elevation)
        player.walking = true
        player.stride = (player.stride + distance / Config.strideLength) % 1
        player.idleFacing, player.idleTime = nil, 0
    end
    return ledge
end

function Movement.update(player, dt)
    player.walking = false
    local ledge
    if player.keyboard then
        ledge = walk(player, player.keyboard, dt)
        player.keyboard = nil
        if player.walking then return ledge end
    end

    if player.idleFacing == player.facing then
        player.idleTime = (player.idleTime + dt) % Config.idleLoopTime
    else
        player.idleFacing, player.idleTime = player.facing, 0
    end
    return ledge
end

return Movement

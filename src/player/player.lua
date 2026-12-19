local Projection = require("src.world.projection")
local Config = require("src.config.player")
local Paths = require("src.config.assets")
local Sprite = require("src.characters.sprite")
local Animation = require("src.characters.animation")
local Movement = require("src.player.movement")
local Player = {spriteScale = Config.spriteScale}
local clips

function Player.load(x, y, tile)
    clips = Animation.load(Paths.player, {"idle", "walk", "run", "death"})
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
    Movement.stop(Player)
end

function Player.move(chunks, dx, dy, running, resolver)
    return Movement.queue(Player, chunks, dx, dy, running, resolver)
end

function Player.die()
    if Player.dead then return false end
    Player.stopWalk()
    Player.dead, Player.deathTime = true, 0
    return true
end

function Player.update(dt)
    if Player.dead then
        Player.deathTime = math.min(Player.deathTime + dt, #clips.death[Player.facing].frames / Config.deathFPS)
        return
    end
    return Movement.update(Player, dt)
end

-- Drawing, shadows and occlusion must sample the same physical sheet.
function Player.animationFrame()
    local direction = Player.facing
    if Player.dead then
        local clip = clips.death[direction]
        return clip, math.min(#clip.frames, 1 + math.floor(Player.deathTime * Config.deathFPS))
    end

    local idle = clips.idle[direction]
    if Player.walking then
        local clip = (Player.running and clips.run or clips.walk)[direction]
        return clip, 1 + math.floor(Player.stride * #clip.frames)
    end
    return idle, 1 + math.floor(Player.idleTime / Config.idleLoopTime * #idle.frames)
end

function Player.drawBody()
    Sprite.draw(Player)
end

return Player

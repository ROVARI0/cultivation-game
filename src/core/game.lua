local Config = require("src.config.world")
local Input = require("src.core.input")
local Chunks = require("src.world.chunks")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Camera = require("src.core.camera")
local Renderer = require("src.render.world_renderer")
local AmbientMotes = require("src.render.effects.ambient_motes")
local Player = require("src.player.player")
local Save = require("src.core.save")

local Realm = require("src.realm.soul_realm")
local Transition = require("src.realm.transition")
local Streaming = require("src.world.streaming")
local Notifications = require("src.ui.notifications")
local Debug = require("src.ui.debug")
local Overworld = require("src.render.overworld")
local View = require("src.config.render")
local Manager = require("src.npc.manager")
local disciples
local Game = {}
local camera, renderer, chunks, state, motes
local showDebug = false
local MAX_MOVEMENT_STEP = require("src.config.player").maxMovementStep
-- Keep a 1424 x 800 world view at the reference aspect ratio.
local function framing()
    local w,h = love.graphics.getDimensions()
    return math.max(View.minZoom, math.min(View.maxZoom, w/View.viewWidth, h/View.viewHeight))
end

local function stream()
    return Streaming.bounds(chunks, camera, Player)
end

function Game.load()
    love.graphics.setBackgroundColor(0.16, 0.23, 0.20)
    Realm.load()
    state = Save.load()
    chunks = Chunks.new(state.seed)

    local size = Config.chunkSize
    local tile = Streaming.findSavedTile(chunks, state)
    assert(Terrain.walkable(tile), "Saved spawn tile is blocked")
    Player.load(state.x, state.y, tile)

    Player.facing = "right"
    camera = Camera.new(Player.x, Player.y, framing())
    renderer = Renderer.new()
    motes = AmbientMotes.new(state.seed)
    disciples = Manager.new(chunks,Player)

    local left, top, right, bottom = stream()
    local neededX, neededY = math.floor(left / size), math.floor(top / size)
    local endX, endY = math.floor(right / size), math.floor(bottom / size)

    -- Finish the first visible chunks during loading.
    -- Later chunks are generated within the update budget.
    chunks:prioritize(neededX, neededY, endX, endY, state.x, state.y)
    while chunks:hasRequest() do chunks:generate(size, 0.02) end

    chunks.viewBounds = nil
    stream()
    renderer:prepare(chunks, left, top, right, bottom)

end

local function drive()
    if Player.dead then return 0, 0 end
    local dx, dy = Input.moveDirection()
    if dx ~= 0 or dy ~= 0 then
        Player.move(chunks, dx, dy, love.keyboard.isDown("lshift", "rshift"))
        return dx, dy
    end

    Player.stopWalk()
    return 0, 0
end

local function updateMovement(step)
    local dx, dy = drive()
    local touchingLedge = Player.update(step)
    if touchingLedge and not Notifications.active() then
        Notifications.show("Ledge ahead. Find a way around.")
    end

    local lookX, lookY = Projection.toWorld(dx, dy, 0)
    camera:update(step, Player.x, Player.y, lookX, lookY)
    return step, dx, dy
end

function Realm.onReturn()
    camera = Camera.new(Player.x, Player.y, framing())
    chunks.viewBounds = nil
    local left, top, right, bottom = stream()
    while chunks:hasRequest() do chunks:generate(Config.chunkSize, .02) end
    renderer:prepare(chunks,left,top,right,bottom)
    renderer:updateVisibility(chunks,Player,0,0,0)
end

function Game.update(dt)
    Notifications.update(dt)
    if Realm.update(dt) then return end
    camera.zoom = framing()
    -- Bound catch-up work after a stall. Render and stream once per frame.
    local step = math.min(dt, 0.10)
    local remaining = step
    local dx, dy
    repeat
        local used
        local x,y=Player.x,Player.y
        used, dx, dy = updateMovement(math.min(remaining, MAX_MOVEMENT_STEP))
        if Realm.checkGate(x,y) then return end
        remaining = remaining - used
    until remaining < 1e-9

    local left, top, right, bottom = stream()
    chunks:generate(24, 0.0018)
    renderer:prepare(chunks, left, top, right, bottom)
    renderer:updateVisibility(chunks, Player, dx, dy, step)
    disciples:update(Player,step)
    motes:update(dt)
end

function Game.draw()
    if Realm.active then
        Realm.draw(framing())
    else
        Overworld.draw(camera, renderer, disciples, Player, Realm, motes)
    end
    love.graphics.setColor(1, 1, 1, 1)
    if showDebug then Debug.controls() end
    Notifications.draw()
    if showDebug then Debug.stats(Player, chunks, state) end
    if Realm.fade then Transition.draw(1 - Realm.alpha, true) end
end

function Game.save()
    if Realm.home then
        local gate=Realm.home
        return Save.write(state.seed,math.floor(gate.x+.5),math.floor(gate.y+.5),state.removed)
    end
    return Save.write(state.seed, Player.tileX, Player.tileY, state.removed)
end

local function returnToSpawn()
    local x, y = Config.spawnX, Config.spawnY
    local size = Config.chunkSize
    chunks:prioritize(math.floor(x / size), math.floor(y / size),
        math.floor(x / size), math.floor(y / size), x, y)
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    local tile = chunks:get(x, y)
    if not Terrain.walkable(tile) then return Notifications.show("Spawn is blocked.") end
    Player.load(x, y, tile)
    Player.facing = "right"
    camera = Camera.new(Player.x, Player.y, framing())
    chunks.viewBounds = nil
    local left, top, right, bottom = stream()
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    renderer:prepare(chunks, left, top, right, bottom)
    Notifications.show("Returned to spawn.")
end

-- Hook for a future health system. F7 previews it in debug mode.
function Game.die()
    return Player.die()
end

function Game.keypressed(key)
    if key == "y" then
        if Realm.summon(chunks)==false then Notifications.show("Portal blocked. Face open space.") end
        return
    end
    if not Realm.active and not Realm.fade and not Realm.gate then
        if showDebug and key == "f7" then return Game.die() end
        if key == "f6" then Realm.gate=nil; return returnToSpawn() end
    end
    local action = Input.actionForKey(key)
    if action == "toggleDebug" then showDebug = not showDebug end
    if action == "save" then Notifications.show(Game.save() and "World saved." or "Save failed.") end
    if action == "quit" then love.event.quit() end

end

return Game

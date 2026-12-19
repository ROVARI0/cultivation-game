local Config = require("src.world.config")
local Input = require("src.input")
local Chunks = require("src.world.chunks")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Camera = require("src.camera")
local Renderer = require("src.render.world_renderer")
local AmbientMotes = require("src.render.ambient_motes")
local Player = require("src.player")
local Save = require("src.save")

local Realm = require("src.soul_realm")
local Portal = require("src.render.portal")
local Game = {}
local camera, renderer, chunks, state, motes
local streamBounds
local message, messageTime = "", 0
local showDebug = false
local worldCanvas
local MAX_MOVEMENT_STEP = 1 / 120
-- Keep a 1424 x 800 world view at the reference aspect ratio.
local function framing()
    local w,h = love.graphics.getDimensions()
    return math.max(.56, math.min(1.16,w/1424,h/800))
end


local function stream()
    local width, height = love.graphics.getDimensions()
    local x0, y0 = camera:screenToWorld(0, 0)
    local x1, y1 = camera:screenToWorld(width, height)
    local minX, minY = Projection.toTile(x0, y0, 0)
    local maxX, maxY = Projection.toTile(x1, y1, Config.maxElevation + 1)
    minY = select(2, Projection.toTile(x1, y0, 0))
    maxY = select(2, Projection.toTile(x0, y1, Config.maxElevation + 1))

    -- Snap drawing bounds so movement between tiles can reuse the terrain batch.
    local left = math.floor((minX - 4) / 8) * 8
    local top = math.floor((minY - 4) / 8) * 8
    local right = math.ceil((maxX + 5) / 8) * 8
    local bottom = math.ceil((maxY + 5) / 8) * 8
    local size = Config.chunkSize
    local cx0, cy0 = math.floor(left / size) - 1, math.floor(top / size) - 1
    local cx1, cy1 = math.floor(right / size) + 1, math.floor(bottom / size) + 1
    local bounds = cx0 .. "," .. cy0 .. "," .. cx1 .. "," .. cy1

    if bounds ~= streamBounds then
        chunks:prioritize(cx0, cy0, cx1, cy1, Player.tileX, Player.tileY)
        streamBounds = bounds
    end

    return left, top, right, bottom
end


local function notify(text)
    message, messageTime = text, 2
end

local function findSavedTile()
    local x, y = state.x, state.y
    -- A chunk boundary must not look like the edge of a trapped area.
    local size = Config.chunkSize
    for cy = math.floor((y - 16) / size), math.floor((y + 16) / size) do
        for cx = math.floor((x - 16) / size), math.floor((x + 16) / size) do
            chunks:request(cx, cy)
        end
    end
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    local tile = chunks:get(x, y)
    if Terrain.hasOpenRoute(chunks, x, y) then return tile end

    -- Prefer the closest connected ground at the previous elevation.
    for distance = 1, 4 do
        local fallback
        for dx = -distance, distance do
            local dy = distance - math.abs(dx)
            for sign = -1, 1, 2 do
                local nx, ny = x + dx, y + dy * sign
                if Terrain.hasOpenRoute(chunks, nx, ny) then
                    local candidate = chunks:get(nx, ny)
                    if candidate.height == tile.height then
                        state.x, state.y = nx, ny
                        return candidate
                    end
                    fallback = fallback or {nx, ny, candidate}
                end
                if dy == 0 then break end
            end
        end
        if fallback then
            state.x, state.y = fallback[1], fallback[2]
            return fallback[3]
        end
    end

    state.x, state.y = Config.spawnX, Config.spawnY
    chunks:request(math.floor(state.x / size), math.floor(state.y / size))
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    return chunks:get(state.x, state.y)
end

function Game.load()
    love.graphics.setBackgroundColor(0.16, 0.23, 0.20)
    Realm.load()
    state = Save.load()
    chunks = Chunks.new(state.seed)

    local size = Config.chunkSize
    local tile = findSavedTile()
    assert(Terrain.walkable(tile), "Saved spawn tile is blocked")
    Player.load(state.x, state.y, tile)

    Player.facing = "right"
    camera = Camera.new(Player.x, Player.y, framing())
    renderer = Renderer.new()
    motes = AmbientMotes.new(state.seed)

    local left, top, right, bottom = stream()
    local neededX, neededY = math.floor(left / size), math.floor(top / size)
    local endX, endY = math.floor(right / size), math.floor(bottom / size)

    -- Finish the first visible chunks during loading.
    -- Later chunks are generated within the update budget.
    chunks:prioritize(neededX, neededY, endX, endY, state.x, state.y)
    while chunks:hasRequest() do chunks:generate(size, 0.02) end

    streamBounds = nil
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
    if touchingLedge and messageTime <= 0 then
        notify("Ledge ahead. Find a way around.")
    end

    local lookX, lookY = Projection.toWorld(dx, dy, 0)
    camera:update(step, Player.x, Player.y, lookX, lookY)
    return step, dx, dy
end

function Realm.onReturn()
    camera = Camera.new(Player.x, Player.y, framing())
    streamBounds = nil
    local left, top, right, bottom = stream()
    while chunks:hasRequest() do chunks:generate(Config.chunkSize, .02) end
    renderer:prepare(chunks,left,top,right,bottom)
    renderer:updateVisibility(chunks,Player,0,0,0)
end

function Game.update(dt)
    messageTime = math.max(0, messageTime - dt)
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
    motes:update(dt)
end

-- Fractional camera motion and zoom are applied to the world before drawing the player.
local function beginWorld()
    local width, height = love.graphics.getDimensions()
    local left = camera.x - width / (2 * camera.zoom)
    local top = camera.y - height / (2 * camera.zoom)
    local originX, originY = math.floor(left) - 2, math.floor(top) - 2
    local canvasWidth = math.ceil(width / camera.zoom) + 5
    local canvasHeight = math.ceil(height / camera.zoom) + 5

    if not worldCanvas or worldCanvas:getWidth() ~= canvasWidth
        or worldCanvas:getHeight() ~= canvasHeight then
        worldCanvas = love.graphics.newCanvas(canvasWidth, canvasHeight, {dpiscale = 1})
        worldCanvas:setFilter("linear", "linear")
    end

    local previousCanvas = love.graphics.getCanvas()
    love.graphics.push("all")
    love.graphics.setCanvas(worldCanvas)
    love.graphics.clear(love.graphics.getBackgroundColor())
    love.graphics.origin()
    love.graphics.translate(-originX, -originY)

    return previousCanvas, (originX - left) * camera.zoom,
        (originY - top) * camera.zoom
end

local function drawWorld()
    local previousCanvas, offsetX, offsetY = beginWorld()
    renderer:draw(Player,1)

    love.graphics.setCanvas(previousCanvas)
    love.graphics.pop()

    love.graphics.push("all")
    love.graphics.setBlendMode("alpha", "premultiplied")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(worldCanvas, offsetX, offsetY, 0, camera.zoom)
    love.graphics.pop()

    -- Compare floor contacts, not the top of the portal sprite.
    local gate = Realm.gate
    if gate and gate.y <= Player.y then Realm.drawGate(camera) end
    renderer:drawPlayer(Player,camera)
    if gate and gate.y > Player.y then Realm.drawGate(camera) end
    motes:draw(camera, Player)
end

function Game.draw()
    if Realm.active then Realm.draw(framing()) else drawWorld() end

    love.graphics.setColor(0.09, 0.13, 0.10, 0.86)
    if showDebug then
    local controls = "WASD / Arrows   Shift Run   Y Portal   F5 Save   F1 Debug"
    love.graphics.rectangle("fill", 12, 12, love.graphics.getFont():getWidth(controls) + 18, 28, 4, 4)
    love.graphics.setColor(0.96, 0.95, 0.86, 1)
    love.graphics.print(controls, 21, 18)

    end
    love.graphics.setColor(1,1,1)
    if messageTime > 0 then
        love.graphics.print(message, 21, 50)
    end
    if showDebug then
        love.graphics.setColor(0, 0, 0, 0.78)
        love.graphics.rectangle("fill", 12, 68, 610, 49, 4, 4)
        love.graphics.setColor(1,1,1,1)
        love.graphics.printf("Source " .. love.filesystem.getSource(),21,94,590)
        love.graphics.print(("Seed %d   Tile %d, %d   Height %.1f   Chunks %d   Queued %d   FPS %d"):format(
            state.seed, Player.tileX, Player.tileY, Player.elevation, chunks.count,
            #chunks.requests, love.timer.getFPS()
        ), 21, 73)
    end
    Portal.transition(Realm.fade,Realm.alpha)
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
    if not Terrain.walkable(tile) then return notify("Spawn is blocked.") end
    Player.load(x, y, tile)
    Player.facing = "right"
    camera = Camera.new(Player.x, Player.y, framing())
    streamBounds = nil
    local left, top, right, bottom = stream()
    while chunks:hasRequest() do chunks:generate(size, 0.02) end
    renderer:prepare(chunks, left, top, right, bottom)
    notify("Returned to spawn.")
end

-- Hook for a future health system. F7 previews it in debug mode.
function Game.die()
    return Player.die()
end

function Game.keypressed(key)
    if key == "y" then
        if Realm.summon(chunks)==false then notify("Portal blocked. Face open space.") end
        return
    end
    if not Realm.active and not Realm.fade and not Realm.gate then
        if showDebug and key == "f7" then return Game.die() end
        if key == "f6" then Realm.gate=nil; return returnToSpawn() end
    end
    local action = Input.actionForKey(key)
    if action == "toggleDebug" then showDebug = not showDebug end
    if action == "save" then notify(Game.save() and "World saved." or "Save failed.") end
    if action == "quit" then love.event.quit() end

end

return Game
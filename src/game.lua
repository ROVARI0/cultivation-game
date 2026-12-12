local Config = require("src.world.config")
local Input = require("src.input")
local Chunks = require("src.world.chunks")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Camera = require("src.camera")
local Renderer = require("src.render.world_renderer")
local Player = require("src.player")
local Navigation = require("src.navigation")
local Save = require("src.save")

local Game = {}
local camera, renderer, chunks, state
local route, routeIndex, target
local streamBounds
local message, messageTime = "", 0
local showDebug = false
local worldCanvas, worldResample
local jumpBuffer = 0
local JUMP_BUFFER_TIME = 0.16
local CAMERA_ZOOM = 0.90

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
    local tile = assert(chunks:get(x, y))
    if not tile.tree then return tile end

    -- A save from before trees were added can land on a new trunk.
    local neighbors = {{0, -1}, {1, 0}, {0, 1}, {-1, 0}}
    local size = Config.chunkSize
    for _, offset in ipairs(neighbors) do
        local nx, ny = x + offset[1], y + offset[2]
        chunks:request(math.floor(nx / size), math.floor(ny / size))
    end
    while chunks:hasRequest() do chunks:generate(size, 0.02) end

    for _, offset in ipairs(neighbors) do
        local nx, ny = x + offset[1], y + offset[2]
        local neighbor = chunks:get(nx, ny)
        if Terrain.walkable(neighbor) and neighbor.height == tile.height then
            state.x, state.y = nx, ny
            return neighbor
        end
    end
end

function Game.load()
    love.graphics.setBackgroundColor(0.16, 0.23, 0.20)
    state = Save.load()
    chunks = Chunks.new(state.seed, state.removed)

    local size = Config.chunkSize
    local cx, cy = math.floor(state.x / size), math.floor(state.y / size)
    chunks:request(cx, cy)
    while chunks:hasRequest() do chunks:generate(size, 0.02) end

    local tile = findSavedTile()
    assert(Terrain.walkable(tile), "Saved spawn tile is blocked")
    Player.load(state.x, state.y, tile)

    camera = Camera.new(Player.x, Player.y, CAMERA_ZOOM)
    renderer = Renderer.new()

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

    route, routeIndex, target = nil, nil, nil
    jumpBuffer = 0
end

local function sign(value)
    if value == 0 then return 0 end
    return value > 0 and 1 or -1
end

local function drive()
    local dx, dy = Input.moveDirection()
    local jump = jumpBuffer > 0

    if dx ~= 0 or dy ~= 0 then
        route, target = nil, nil
        local moved, reason = Player.move(chunks, dx, dy, jump)
        if moved and jump then jumpBuffer = 0 end
        if reason == "ledge" and messageTime <= 0 then
            notify("Press Space to jump across the ledge.")
        end
        return dx, dy
    end

    if route then
        if Player.step then
            return sign(Player.step.tx - Player.tileX), sign(Player.step.ty - Player.tileY)
        end

        local waypoint = route[routeIndex]
        if not waypoint or not Terrain.canStep(chunks, Player.tileX, Player.tileY, waypoint.x, waypoint.y) then
            route, target = nil, nil
            return 0, 0
        end

        local dx, dy = waypoint.x - Player.tileX, waypoint.y - Player.tileY
        local tile = chunks:get(waypoint.x, waypoint.y)
        if tile.height ~= Player.elevation and not jump then
            if messageTime <= 0 then notify("Press Space to jump across the ledge.") end
            return dx, dy
        end

        if Player.startStep(chunks, waypoint.x, waypoint.y, jump) then
            routeIndex = routeIndex + 1
            if jump then jumpBuffer = 0 end
        end
        return dx, dy
    end

    Player.stopWalk()
    if jump and Player.move(chunks, 0, 0, true) then jumpBuffer = 0 end
    return 0, 0
end

function Game.update(dt)
    local step = math.min(dt, 0.05)
    local dx, dy = drive()
    local startedMotion = Player.step
    Player.update(step)
    local landedUpward = startedMotion and startedMotion.jumping
        and startedMotion.endZ > startedMotion.startZ and not Player.step
    if landedUpward then
        renderer:pressLandingTile(Player.tileX, Player.tileY)
    end
    renderer:updateLandingTiles(Player, step, startedMotion ~= nil and not landedUpward)
    jumpBuffer = math.max(0, jumpBuffer - dt)
    local lookX, lookY = Projection.toWorld(dx, dy, 0)

    local motion = Player.step
    local cameraY = Player.y
    if motion and motion.jumping then
        local progress = motion.elapsed / motion.duration
        local height = motion.startZ + (motion.endZ - motion.startZ) * progress
        cameraY = select(2, Projection.toWorld(Player.gridX, Player.gridY, height))
    end
    camera:update(step, Player.x, cameraY, lookX, lookY)

    local left, top, right, bottom = stream()
    chunks:generate(24, 0.0018)
    renderer:prepare(chunks, left, top, right, bottom)
    renderer:updateVisibility(chunks, Player, dx, dy, step)

    messageTime = math.max(0, messageTime - dt)
end

-- Reconstruct the pixel-aligned scene with a cubic filter. Pair adjacent
-- weights so hardware bilinear sampling does the work in four texture reads.
local worldResampleSource = [[
    extern vec2 canvasSize;

    vec4 cubicWeights(float phase) {
        float inverse = 1.0 - phase;
        float square = phase * phase;
        float cube = square * phase;
        return vec4(inverse * inverse * inverse,
            4.0 - 6.0 * square + 3.0 * cube,
            1.0 + 3.0 * phase + 3.0 * square - 3.0 * cube,
            cube) / 6.0;
    }

    vec4 effect(vec4 tint, Image scene, vec2 uv, vec2 screen) {
        vec2 pixel = uv * canvasSize - 0.5;
        vec2 base = floor(pixel);
        vec4 x = cubicWeights(fract(pixel.x));
        vec4 y = cubicWeights(fract(pixel.y));
        vec2 low = vec2(x.x + x.y, y.x + y.y);
        vec2 high = vec2(x.z + x.w, y.z + y.w);
        vec2 a = (base - 0.5 + vec2(x.y, y.y) / low) / canvasSize;
        vec2 b = (base + 1.5 + vec2(x.w, y.w) / high) / canvasSize;
        return tint * (
            Texel(scene, a) * low.x * low.y +
            Texel(scene, vec2(b.x, a.y)) * high.x * low.y +
            Texel(scene, vec2(a.x, b.y)) * low.x * high.y +
            Texel(scene, b) * high.x * high.y
        );
    }
]]

-- Keep the terrain raster aligned to world pixels as the camera moves.
-- Fractional camera motion and zoom are applied once to the finished scene.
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
        worldResample = worldResample or love.graphics.newShader(worldResampleSource)
        worldResample:send("canvasSize", {canvasWidth, canvasHeight})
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

function Game.draw()
    local previousCanvas, offsetX, offsetY = beginWorld()
    renderer:draw(Player)

    if target then
        local x, y = Projection.toWorld(target.x, target.y, target.z)
        love.graphics.setColor(1, 0.91, 0.6, 0.94)
        love.graphics.setLineWidth(2)
        love.graphics.ellipse("line", x, y, 8, 4)
    end

    love.graphics.setCanvas(previousCanvas)
    love.graphics.pop()

    love.graphics.push("all")
    love.graphics.setBlendMode("alpha", "premultiplied")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setShader(worldResample)
    love.graphics.draw(worldCanvas, offsetX, offsetY, 0, camera.zoom)
    love.graphics.pop()

    love.graphics.setColor(0.09, 0.13, 0.10, 0.86)
    love.graphics.rectangle("fill", 12, 12, 612, 28, 4, 4)
    love.graphics.setColor(0.96, 0.95, 0.86, 1)
    love.graphics.print("WASD / Arrows   Click to move   Space Jump   E Clear cactus   F5 Save   F1 Debug", 21, 18)

    if messageTime > 0 then
        love.graphics.print(message, 21, 50)
    end

    if showDebug then
        love.graphics.print(("Seed %d   Tile %d, %d   Height %.1f   Chunks %d   Queued %d   FPS %d"):format(
            state.seed, Player.tileX, Player.tileY, Player.elevation, chunks.count,
            #chunks.requests, love.timer.getFPS()
        ), 21, 73)
    end
end

local function pick(x, y)
    return renderer:pick(camera:screenToWorld(x, y))
end

function Game.mousepressed(x, y, button)
    if button ~= 1 then return end

    route, target = nil, nil
    local tx, ty, tile = pick(x, y)
    if not Terrain.walkable(tile) then
        notify("Choose a walkable tile.")
        return
    end

    local sx = Player.step and Player.step.tx or Player.tileX
    local sy = Player.step and Player.step.ty or Player.tileY
    route = Navigation.findPath(chunks, sx, sy, tx, ty)

    if route and #route > 0 then
        routeIndex = 1
        target = {x = tx, y = ty, z = tile.height}
    elseif not route then
        notify("No route through the loaded terrain.")
    end
end

function Game.save()
    return Save.write(state.seed, Player.tileX, Player.tileY, state.removed)
end

function Game.keypressed(key)
    local action = Input.actionForKey(key)
    if action == "jump" then
        jumpBuffer = JUMP_BUFFER_TIME
        return
    end
    if action == "toggleDebug" then showDebug = not showDebug end
    if action == "save" then notify(Game.save() and "World saved." or "Save failed.") end
    if action == "quit" then love.event.quit() end

    if action == "clearCactus" then
        local x, y, tile = pick(love.mouse.getPosition())
        if tile and tile.cactus and math.max(math.abs(x - Player.tileX), math.abs(y - Player.tileY)) <= 2
            and chunks:removeCactus(x, y) then
            notify(Game.save() and "Cactus cleared and saved." or "Save failed.")
        else
            notify("Point at the base of a nearby cactus.")
        end
    end
end

return Game
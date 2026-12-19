local Overworld = {}
local worldCanvas

-- Fractional camera motion and zoom are applied to the world before drawing the player.
local function beginWorld(camera)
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

function Overworld.draw(camera, renderer, disciples, Player, Realm, motes)
    local previousCanvas, offsetX, offsetY = beginWorld(camera)
    local actors=disciples:visible(camera)
    renderer:draw(Player,1,actors)

    love.graphics.setCanvas(previousCanvas)
    love.graphics.pop()

    love.graphics.push("all")
    love.graphics.setBlendMode("alpha", "premultiplied")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(worldCanvas, offsetX, offsetY, 0, camera.zoom)
    love.graphics.pop()

    -- Sort by projected floor contacts. Only the player triggers portals.
    actors[#actors+1]=Player
    if Realm.gate then actors[#actors+1]=Realm.gate end
    table.sort(actors,function(a,b)
        if a.y~=b.y then return a.y<b.y end
        if a==b then return false end
        if a==Player or b==Player then return b==Player end
        return a.x<b.x
    end)
    for _,actor in ipairs(actors) do
        if actor==Realm.gate then Realm.drawGate(camera)
        else renderer:drawPlayer(actor,camera) end
    end
    motes:draw(camera, Player)
end

return Overworld

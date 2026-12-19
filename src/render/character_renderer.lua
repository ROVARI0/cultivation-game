local Character = {}
local g = love.graphics
local bias = require("src.config.render").depthBias

-- The world already includes the foreground. Insert the actor behind its
-- actual premultiplied color and alpha without drawing that foreground twice.
local actorSource = [[
    extern Image foreground;
    extern vec3 frontTransform;

    vec4 effect(vec4 tint, Image actor, vec2 uv, vec2 pos) {
        vec4 a = Texel(actor, uv);
        vec4 f = Texel(foreground, uv * frontTransform.z + frontTransform.xy);
        return vec4(a.rgb * (1.0 - f.a) + f.rgb * a.a, a.a) * tint;
    }
]]

function Character.newLayers()
    local actor = g.newCanvas(128, 176, {dpiscale = 1})
    actor:setFilter("nearest", "nearest")
    local front = g.newCanvas(128, 176, {dpiscale = 1})
    front:setFilter("linear", "linear")
    local composite = g.newShader(actorSource)
    composite:send("foreground", front)

    return actor, front, composite
end

-- Reuse the same two small canvases for both layers. Props keep their
-- normal depth ordering, including the existing tree fade.
local function drawLayer(self, p, draw, left, top, zoom, x, y, dx, dy)
    g.push("all")
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("alpha")
    g.setCanvas(self.actor)
    g.clear(0, 0, 0, 0)
    g.origin()
    g.translate(dx, dy)
    g.scale(zoom)
    g.translate(-left, -top)
    draw()

    g.origin()
    g.translate(-left, -top)
    g.setCanvas(self.front)
    g.clear(0,0,0,0)
    for _,c in ipairs(self:nearbyObjects(p)) do
        if c.hoverLift and c.detailDepth > p.gridX + p.gridY + bias then
            self:drawCrystal(c)
        elseif c.prop and (c.detailDepth or c.x+c.y) > p.gridX+p.gridY+bias then
            if c.azurePhase then self.azure:draw(self,c,true) end
            self:range(c.prop,1)
        end
    end

    self.batch:setDrawRange()
    g.pop()

    g.push("all")
    g.origin()
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("alpha", "premultiplied")
    g.setShader(self.composite)
    g.draw(self.actor, x, y)
    g.pop()
end

-- The actor canvas is in screen pixels. Keep the foreground mask on the
-- world's pixel grid so its tree and cliff edges follow the terrain.
function Character.draw(self, p, camera)
    local left, top = math.floor(p.x) - 64, math.floor(p.y) - 110
    local zoom = camera.zoom
    local width, height = g.getDimensions()
    local screenX = (left - camera.x) * zoom + width / 2
    local screenY = (top - camera.y) * zoom + height / 2
    local x, y = math.floor(screenX), math.floor(screenY)
    local dx, dy = screenX - x, screenY - y

    -- Invert the fractional screen offset and zoom for mask lookup only.
    local maskWidth, maskHeight = self.front:getDimensions()
    self.composite:send("frontTransform", {
        -dx / (zoom * maskWidth), -dy / (zoom * maskHeight), 1 / zoom
    })

    -- The ground pass already clipped the shadow to the receiving tiles.
    drawLayer(self, p, p.drawBody, left, top, zoom, x, y, dx, dy)
end

return Character

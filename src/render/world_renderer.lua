local Assets = require("src.render.assets")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Config = require("src.world.config")

local Renderer = {}
Renderer.__index = Renderer

local g = love.graphics
local hw, hh = Config.tileWidth / 2, Config.tileHeight / 2
local rise = Config.elevationStep
local bias = 0.035
local opacity, fadeIn, hold, fadeOut = 0.30, 0.10, 0.12, 0.22
local frameScale = 0.30 -- Same sprite scale as Player.draw.

local names = {
    up = "north", down = "south", left = "west", right = "east",
    ["top-left"] = "north-west", ["top-right"] = "north-east",
    ["bottom-left"] = "south-west", ["bottom-right"] = "south-east",
}

-- A tall wall sprite can contain several blocks. Slice it along the
-- projected elevation boundaries so each block can have its own opacity.
local faceSource = [[
    extern vec2 origin;
    extern vec2 slope;
    extern vec2 heightSlope;
    extern float centerDepth;
    extern float centerHeight;
    extern vec2 levels;
    extern float foregroundOnly;

    vec4 effect(vec4 tint, Image tex, vec2 uv, vec2 pos) {
        vec2 d = pos - origin;
        if (foregroundOnly > 0.5 && centerDepth + dot(d, slope) <= 0.035) discard;
        float z = centerHeight + dot(d, heightSlope);
        if (z <= levels.x || z > levels.y) discard;
        return Texel(tex, uv) * tint;
    }
]]

-- The world already includes the foreground. Insert the actor behind its
-- actual premultiplied color and alpha without drawing that foreground twice.
local actorSource = [[
    extern Image foreground;

    vec4 effect(vec4 tint, Image actor, vec2 uv, vec2 pos) {
        vec4 a = Texel(actor, uv);
        vec4 f = Texel(foreground, uv);
        return vec4(a.rgb * (1.0 - f.a) + f.rgb * a.a, a.a) * tint;
    }
]]

function Renderer.new()
    local atlas, sprites = Assets.load()
    local actor = g.newCanvas(128, 176, {dpiscale = 1})
    local front = g.newCanvas(128, 176, {dpiscale = 1})
    local composite = g.newShader(actorSource)
    composite:send("foreground", front)

    return setmetatable({
        sprites = sprites, batch = g.newSpriteBatch(atlas, 16000, "dynamic"),
        actor = actor, front = front, composite = composite,
        shader = g.newShader(faceSource), silhouettes = {},
        cells = {}, rows = {}, active = {}, changes = {}, nearby = {},
    }, Renderer)
end

function Renderer:add(name, cell)
    local s = assert(self.sprites[name], name)
    return self.batch:add(s.quad, cell.sx, cell.sy, 0, s.scale, s.scale, s.originX, s.originY)
end

function Renderer:addFace(cell, name, side, low)
    local a, b, depth = 0, 1 / hh, cell.x + cell.y
    if side ~= "top" then
        a = side == "left" and 1 / hw or -1 / hw
        b, depth = 0, depth + 1
    end

    cell.faces[#cell.faces + 1] = {
        index = self:add(name, cell), side = side, low = low,
        a = a, b = b, depth = depth,
    }
end

function Renderer:prepare(chunks, left, top, right, bottom)
    if self.revision == chunks.revision and self.left == left and self.right == right
        and self.top == top and self.bottom == bottom then return end

    self.revision, self.left, self.right = chunks.revision, left, right
    self.top, self.bottom = top, bottom
    self.cells, self.rows, self.changes, self.nearby = {}, {}, {}, {}
    self.batch:clear()

    for row = left + top, right + bottom do
        local cells = {}
        self.rows[row] = cells

        for x = math.max(left, row - bottom), math.min(right, row - top) do
            local y = row - x
            local tile = chunks:get(x, y)
            if tile then
                local z, mat = tile.height, tile.material
                local sx, sy = Projection.toWorld(x, y, z)
                local c = {x=x, y=y, z=z, sx=sx, sy=sy, tile=tile, faces={}, id=x .. "," .. y}
                cells[#cells + 1], self.cells[c.id] = c, c

                if mat == "water" then
                    local mask, bank = Terrain.shore(chunks, x, y)
                    local name = mask > 0 and ("water/%s-shore-%02d"):format(bank, mask)
                        or ("water/open-%02d"):format(tile.variant)
                    self:addFace(c, name, "top")
                else
                    local south, east = chunks:get(x, y+1), chunks:get(x+1, y)
                    if south and south.height < z then
                        self:addFace(c, ("cliffs/%s-left-%d"):format(mat, z-south.height),
                            "left", south.height)
                    end
                    if east and east.height < z then
                        self:addFace(c, ("cliffs/%s-right-%d"):format(mat, z-east.height),
                            "right", east.height)
                    end

                    local west, north = chunks:get(x-1, y), chunks:get(x, y-1)
                    local rim = (west and west.height < z and 1 or 0)
                        + (north and north.height < z and 2 or 0)
                    local name = ("land/%s-%02d"):format(mat, tile.variant)
                    if rim > 0 then name = name .. "-rim-" .. rim end
                    self:addFace(c, name, "top")

                    if tile.cactus then
                        c.prop = self:add("cactus/" .. tile.cactus, c)
                    end
                end
            end
        end
    end
end

-- Return depth and the elevation block owning this pixel.
local function sample(c, f, x, y)
    local dx, dy = x-c.sx, y-c.sy
    if f.side == "top" then
        if math.abs(dx)/hw + math.abs(dy)/hh > 1 then return end
        return f.depth + dy/hh, c.z
    end

    local u = f.side == "left" and -dx or dx
    if u < 0 or u > hw then return end
    local drop = dy - hh * (1-u/hw)
    if drop < 0 or drop >= (c.z-f.low)*rise then return end
    return f.depth + f.a*dx, c.z-math.floor(drop/rise)
end

local function support(c, p)
    return (c.x == p.tileX and c.y == p.tileY)
        or (p.step and c.x == p.step.tx and c.y == p.step.ty)
end

-- Cache samples from the opaque pixels of each directional animation frame.
-- The samples select blocks. They never crop the visible fade.
function Renderer:bodyPoints(p)
    local dir = p.facing
    local frames = self.silhouettes[dir]
    local clip = p.clips[dir]

    if not frames then
        frames = {}
        local data = love.image.newImageData(
            "assets/characters/cultivators/walk-" .. names[dir] .. ".png"
        )
        for n, quad in ipairs(clip.frames) do
            local ox, oy, w, h = quad:getViewport()
            local points = {}
            for y = 0, math.floor(h * frameScale)-1, 2 do
                for x = 0, math.floor(w * frameScale)-1, 2 do
                    local _, _, _, alpha = data:getPixel(
                        ox+math.floor(x/frameScale), oy+math.floor(y/frameScale)
                    )
                    if alpha >= 0.4 then
                        points[#points+1] = {x-clip.footX*frameScale, y-clip.footY*frameScale}
                    end
                end
            end
            frames[n] = points
        end
        data:release()
        self.silhouettes[dir] = frames
    end

    return frames[p.walking and math.floor(p.stride)+1 or clip.idle]
end

local landingPoints = {}
for y = -hh+1, hh-1, 3 do
    local radius = hw*(1-math.abs(y)/hh)
    for x = -radius+1, radius-1, 3 do
        landingPoints[#landingPoints+1] = {x,y}
    end
end

local function selectBlocks(c, points, px, py, depth, depthSlope, hits)
    for _, point in ipairs(points) do
        local x, y = px+point[1], py+point[2]
        for _, face in ipairs(c.faces) do
            local d, level = sample(c, face, x, y)
            if d and d > depth + point[2]*depthSlope + bias then
                hits[level] = true
            end
        end
    end
end

local function landing(chunks, p, dx, dy)
    local gx, gy = math.floor(p.gridX+0.5), math.floor(p.gridY+0.5)
    local x, y = gx+dx, gy+dy
    local current = chunks:get(gx, gy)
    local from = current and current.height

    if p.step and p.step.jumping then
        x, y, from = p.step.tx, p.step.ty, p.step.startZ
    elseif not Terrain.canStep(chunks, gx, gy, x, y) then
        return
    end

    local t = chunks:get(x, y)
    if Terrain.walkable(t) and t.height ~= from then
        local sx, sy = Projection.toWorld(x, y, t.height)
        return {x=x, y=y, sx=sx, sy=sy, tile=t}
    end
end

function Renderer:updateVisibility(chunks, p, dx, dy, dt)
    local depth = p.gridX+p.gridY
    local marker = landing(chunks, p, dx, dy)
    self.marker, self.nearby, self.changes = marker, {}, {}
    local points = self:bodyPoints(p)

    for _, levels in pairs(self.active) do
        for _, state in pairs(levels) do state.hit = false end
    end

    local first = math.floor(depth)-6
    local last = math.ceil(depth+(Config.maxElevation*rise+128)/hh)+2

    for row = first, last do
        for _, c in ipairs(self.rows[row] or {}) do
            if math.abs(c.sx-p.x) <= hw*4 and c.tile.material ~= "water" then
                self.nearby[#self.nearby+1] = c
                if not support(c,p) then
                    local hits = {}

                    if c.z > p.elevation and row+1 > depth+bias
                        and math.abs(c.sx-p.x) <= hw+36 and c.sy-hh <= p.y+4
                        and c.sy+hh+c.z*rise >= p.y-78 then
                        selectBlocks(c, points, p.x, p.y, depth, 0, hits)
                    end

                    if marker and c.z > marker.tile.height
                        and math.abs(c.sx-marker.sx) < hw*2
                        and c.sy-hh < marker.sy+hh
                        and c.sy+hh+c.z*rise > marker.sy-hh then
                        selectBlocks(c, landingPoints, marker.sx, marker.sy,
                            marker.x+marker.y, 1/hh, hits)
                    end

                    for level in pairs(hits) do
                        local levels = self.active[c.id] or {}
                        self.active[c.id] = levels
                        local state = levels[level] or {alpha=1}
                        levels[level] = state
                        state.hit, state.wait = true, hold
                    end
                end
            end
        end
    end

    for id, levels in pairs(self.active) do
        local c = self.cells[id]
        if not c or support(c,p) then
            self.active[id] = nil
        else
            for level, state in pairs(levels) do
                if state.hit then
                    state.alpha = math.max(opacity, state.alpha-dt*(1-opacity)/fadeIn)
                elseif state.wait > 0 then
                    state.wait = math.max(0, state.wait-dt)
                else
                    state.alpha = math.min(1, state.alpha+dt*(1-opacity)/fadeOut)
                    if state.alpha >= 1 then levels[level] = nil end
                end
            end

            if next(levels) then
                self.changes[#self.changes+1] = c
            else
                self.active[id] = nil
            end
        end
    end

    table.sort(self.changes, function(a,b)
        return a.faces[1].index < b.faces[1].index
    end)
end

function Renderer:pick(x, y)
    local m = self.marker
    if m and math.abs(x-m.sx)/hw + math.abs(y-m.sy)/hh <= 0.58 then
        return m.x, m.y, m.tile
    end

    local best, depth, index, side
    for row = math.floor(y/hh)-1, math.ceil((y+Config.maxElevation*rise)/hh)+1 do
        for _, c in ipairs(self.rows[row] or {}) do
            for _, f in ipairs(c.faces) do
                local d = sample(c,f,x,y)
                if d and (not best or d > depth or (d == depth and f.index > index)) then
                    best, depth, index, side = c, d, f.index, f.side
                end
            end
        end
    end

    if best and side == "top" then return best.x, best.y, best.tile end
end

function Renderer:range(first, count)
    if count > 0 then
        self.batch:setDrawRange(first, count)
        g.draw(self.batch)
    end
end

function Renderer:drawCell(c, p, foreground)
    local levels = self.active[c.id]
    local shader = self.shader
    g.setShader(shader)
    shader:send("origin", {g.transformPoint(c.sx,c.sy)})
    shader:send("foregroundOnly", foreground and 1 or 0)

    for _, f in ipairs(c.faces) do
        shader:send("slope", {f.a,f.b})
        shader:send("centerDepth", f.depth-p.gridX-p.gridY)
        shader:send("centerHeight", c.z+(f.depth-c.x-c.y)*hh/rise)
        shader:send("heightSlope", {f.a*hh/rise,(f.b*hh-1)/rise})

        local sliced = levels and f.side ~= "top" and c.z-f.low > 1
        for level = sliced and f.low+1 or c.z, c.z do
            local state = levels and levels[level]
            local alpha = state and state.alpha or 1
            g.setColor(1,1,1,alpha)
            shader:send("levels", sliced and {level-1,level} or {-10000,10000})
            self:range(f.index,1)
        end
    end

    g.setColor(1,1,1,1)
    g.setShader()
end

function Renderer:draw(p)
    g.push("all")
    g.setColor(1,1,1,1)
    g.setBlendMode("alpha")

    local first = 1
    for _, c in ipairs(self.changes) do
        self:range(first,c.faces[1].index-first)
        self:drawCell(c,p,false)
        first = c.faces[#c.faces].index+1
    end
    self:range(first,self.batch:getCount()-first+1)
    self.batch:setDrawRange()

    local previous = g.getCanvas()
    local left, top = math.floor(p.x)-64, math.floor(p.y)-110
    g.push("all")
    g.setCanvas(self.actor)
    g.clear(0,0,0,0)
    g.origin()
    g.translate(-left,-top)
    p.draw()

    g.setCanvas(self.front)
    g.clear(0,0,0,0)
    for _, c in ipairs(self.nearby) do
        if not support(c,p) and c.z > p.elevation
            and c.x+c.y+1 > p.gridX+p.gridY+bias
            and math.abs(c.sx-p.x) <= hw+64 and c.sy-hh <= top+176
            and c.sy+hh+c.z*rise >= top then
            self:drawCell(c,p,true)
        end
        if c.prop and c.x+c.y > p.gridX+p.gridY+bias then
            self:range(c.prop,1)
        end
    end

    self.batch:setDrawRange()
    g.setCanvas(previous)
    g.pop()

    g.setBlendMode("alpha","premultiplied")
    g.setShader(self.composite)
    g.draw(self.actor,left,top)
    g.setShader()

    local m = self.marker
    if m then
        local w,h = hw*0.58,hh*0.58
        g.setBlendMode("alpha")
        g.setColor(1,0.94,0.70,0.6)
        g.setLineWidth(1.25)
        g.polygon("line",m.sx,m.sy-h,m.sx+w,m.sy,m.sx,m.sy+h,m.sx-w,m.sy)
    end

    g.pop()
end

return Renderer
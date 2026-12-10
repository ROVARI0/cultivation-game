local Assets = require("src.render.assets")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Config = require("src.world.config")

local Renderer = {}
Renderer.__index = Renderer

local halfWidth, halfHeight = Config.tileWidth / 2, Config.tileHeight / 2
local elevationStep = Config.elevationStep
local actorWidth, actorHeight = 112, 176
local actorOriginX, actorOriginY = 56, 104
local revealOpacity = 0.30
local revealInTime, revealHoldTime, revealOutTime = 0.10, 0.15, 0.22
local depthBias = 0.035

-- Probe the body in local sprite coordinates. The final mask still uses
-- the actual terrain and character pixels, including their alpha.
local bodyProbes = {
    {-7, -63}, {0, -66}, {7, -63},
    {-12, -51}, {0, -50}, {12, -51},
    {-9, -37}, {0, -34}, {9, -37},
    {-6, -20}, {0, -18}, {6, -20},
    {-4, -6}, {0, -3}, {4, -6},
}

local compositeSource = [[
    extern Image foregroundMask;

    vec4 effect(vec4 color, Image actor, vec2 uv, vec2 position)
    {
        return Texel(actor, uv) * (1.0 - Texel(foregroundMask, uv).a) * color;
    }
]]

local depthSource = [[
    extern vec3 depthPlane;

    vec4 effect(vec4 color, Image terrain, vec2 uv, vec2 position)
    {
        if (dot(depthPlane.xy, position) + depthPlane.z <= 0.0) discard;
        return Texel(terrain, uv) * color;
    }
]]

local cutawaySource = [[
    extern vec2 landingCenter;
    extern vec2 halfTile;
    extern vec3 relativeDepth;
    extern vec2 feetCenter;
    extern float protectFeet;
    extern float strength;

    vec4 effect(vec4 color, Image terrain, vec2 uv, vec2 position)
    {
        vec2 offset = position - landingCenter;
        float diamond = abs(offset.x) / halfTile.x + abs(offset.y) / halfTile.y;
        float inside = 1.0 - smoothstep(0.82, 1.01, diamond);
        float nearer = step(0.035, dot(relativeDepth.xy, offset) + relativeDepth.z);
        vec2 footOffset = (position - feetCenter) / vec2(10.0, 6.0);
        float footClearance = mix(1.0, smoothstep(0.55, 1.0, length(footOffset)), protectFeet);

        vec4 pixel = Texel(terrain, uv) * color;
        pixel.a *= 1.0 - strength * inside * nearer * footClearance;
        return pixel;
    }
]]

function Renderer.new()
    local atlas, sprites = Assets.load()
    local actor = love.graphics.newCanvas(actorWidth, actorHeight, {dpiscale = 1})
    local mask = love.graphics.newCanvas(actorWidth, actorHeight, {dpiscale = 1})
    local composite = love.graphics.newShader(compositeSource)
    composite:send("foregroundMask", mask)
    local cutaway = love.graphics.newShader(cutawaySource)
    cutaway:send("halfTile", {halfWidth, halfHeight})

    return setmetatable({
        sprites = sprites,
        batch = love.graphics.newSpriteBatch(atlas, 16000, "dynamic"),
        rows = {},
        faces = {},
        fades = {},
        active = {},
        blockers = {},
        cutawayFaces = {},
        cutaway = cutaway,
        actorCanvas = actor,
        foregroundMask = mask,
        composite = composite,
        depthShader = love.graphics.newShader(depthSource),
    }, Renderer)
end

function Renderer:add(name, sx, sy)
    local sprite = assert(self.sprites[name], name)
    return self.batch:add(sprite.quad, sx, sy, 0, sprite.scale, sprite.scale,
        sprite.originX, sprite.originY)
end

function Renderer:addFace(cell, name, side, low)
    local face = {
        cell = cell,
        side = side,
        low = low,
        index = self:add(name, cell.sx, cell.sy),
        id = cell.x .. "," .. cell.y .. "," .. side,
    }

    -- For every pixel, its ray intersects this face at a grid depth of
    -- depthX * worldX + depthY * worldY + depthOffset.
    if side == "left" then
        face.depthX, face.depthY, face.depthOffset = 1 / halfWidth, 0, 2 * cell.y + 1
    elseif side == "right" then
        face.depthX, face.depthY, face.depthOffset = -1 / halfWidth, 0, 2 * cell.x + 1
    else
        face.depthX, face.depthY, face.depthOffset = 0, 1 / halfHeight, cell.z * elevationStep / halfHeight
    end

    face.left = cell.sx - (side == "right" and 0 or halfWidth)
    face.right = cell.sx + (side == "left" and 0 or halfWidth)
    face.top = cell.sy - (side == "top" and halfHeight or 0)
    face.bottom = cell.sy + halfHeight + (low and (cell.z - low) * elevationStep or 0)

    cell.faces[#cell.faces + 1] = face
    self.faces[face.id] = face
end

function Renderer:prepare(chunks, left, top, right, bottom)
    if self.revision == chunks.revision and left == self.left and top == self.top
        and right == self.right and bottom == self.bottom then
        return
    end

    self.revision, self.left, self.top = chunks.revision, left, top
    self.right, self.bottom = right, bottom
    self.batch:clear()
    self.rows, self.faces = {}, {}

    for row = left + top, right + bottom do
        local cells = {}
        self.rows[row] = cells
        for x = math.max(left, row - bottom), math.min(right, row - top) do
            local y = row - x
            local tile = chunks:get(x, y)
            if tile then
                local z, material = tile.height, tile.material
                local sx, sy = Projection.toWorld(x, y, z)
                local cell = {x = x, y = y, z = z, sx = sx, sy = sy, tile = tile, faces = {}}
                cells[#cells + 1] = cell

                if material == "water" then
                    local mask, bank = Terrain.shore(chunks, x, y)
                    local name = mask > 0 and ("water/%s-shore-%02d"):format(bank, mask)
                        or ("water/open-%02d"):format(tile.variant)
                    self:addFace(cell, name, "top")
                else
                    local south, east = chunks:get(x, y + 1), chunks:get(x + 1, y)
                    if south and south.height < z then
                        self:addFace(cell, ("cliffs/%s-left-%d"):format(material, z - south.height),
                            "left", south.height)
                    end
                    if east and east.height < z then
                        self:addFace(cell, ("cliffs/%s-right-%d"):format(material, z - east.height),
                            "right", east.height)
                    end
                    local west, north = chunks:get(x - 1, y), chunks:get(x, y - 1)
                    local rim = (west and west.height < z and 1 or 0)
                        + (north and north.height < z and 2 or 0)
                    local ground = ("land/%s-%02d"):format(material, tile.variant)
                    if rim > 0 then ground = ground .. "-rim-" .. rim end
                    self:addFace(cell, ground, "top")
                    if tile.cactus then
                        cell.cactus = self:add("cactus/" .. tile.cactus, sx, sy)
                    end
                end
            end
        end
    end
end

local function drawOne(batch, index)
    batch:setDrawRange(index, 1)
    love.graphics.draw(batch)
end

local function faceDepth(face, x, y)
    local cell = face.cell
    local dx, dy = x - cell.sx, y - cell.sy
    if face.side == "top" then
        if math.abs(dx) / halfWidth + math.abs(dy) / halfHeight > 1 then return end
    else
        local sideX = face.side == "right" and dx or -dx
        if sideX < 0 or sideX > halfWidth then return end
        local edgeY = halfHeight * (1 - sideX / halfWidth)
        if dy < edgeY or dy > edgeY + (cell.z - face.low) * elevationStep then return end
    end

    return face.depthX * x + face.depthY * y + face.depthOffset
end

local function sameCell(cell, x, y)
    return cell.x == x and cell.y == y
end

local function isSupport(cell, player)
    local step = player.step
    return sameCell(cell, player.tileX, player.tileY)
        or (step and sameCell(cell, step.tx, step.ty))
end

local function markOverlap(marked, candidates, x, y, minimumDepth)
    for _, point in ipairs(bodyProbes) do
        local px, py = x + point[1], y + point[2]
        local nearest, nextFace
        local nearDepth, nextDepth = minimumDepth, minimumDepth

        for _, face in ipairs(candidates) do
            local depth = faceDepth(face, px, py)
            if depth and depth > nearDepth then
                nextFace, nextDepth = nearest, nearDepth
                nearest, nearDepth = face, depth
            elseif depth and depth > nextDepth then
                nextFace, nextDepth = face, depth
            end
        end

        if nearest then marked[nearest.id] = true end
        if nextFace then marked[nextFace.id] = true end
    end
end

local function destination(chunks, player, x, y, dx, dy)
    local step = player.step
    if step and step.jumping then
        if step.tx ~= player.tileX or step.ty ~= player.tileY then
            return step.tx, step.ty, chunks:get(step.tx, step.ty)
        end
    elseif Terrain.canStep(chunks, x, y, x + dx, y + dy) then
        return x + dx, y + dy, chunks:get(x + dx, y + dy)
    end
end

local function advanceLandingReveal(self, chunks, player, gx, gy, dx, dy, dt)
    local lx, ly, landing = destination(chunks, player, gx, gy, dx, dy)
    local step = player.step
    local current = chunks:get(gx, gy)
    local from = step and step.jumping and step.startZ or (current and current.height)
    local window = self.landingReveal

    self.landingMarker = nil
    if landing and from and landing.height ~= from then
        local x, y = Projection.toWorld(lx, ly, landing.height)
        if not window or window.tx ~= lx or window.ty ~= ly then
            window = {tx = lx, ty = ly, x = x, y = y, strength = 0}
        end
        window.strength = math.min(0.80, window.strength + dt * 8)
        self.landingMarker = {x = x, y = y, strength = window.strength}
    elseif window then
        window.strength = math.max(0, window.strength - dt * 3.6)
        if window.strength == 0 then window = nil end
    end

    self.landingReveal = window
    if window then
        window.footX = player.x
        window.footY = player.y
    end
end

local function overlapsLanding(face, window)
    local x, y = window.x, window.y
    return not sameCell(face.cell, window.tx, window.ty)
        and face.left < x + halfWidth and face.right > x - halfWidth
        and face.top < y + halfHeight and face.bottom > y - halfHeight
        and face.cell.x + face.cell.y + 1 > window.tx + window.ty - 1 + depthBias
end

function Renderer:updateVisibility(chunks, player, dx, dy, dt)
    local gx = math.floor(player.gridX + 0.5)
    local gy = math.floor(player.gridY + 0.5)
    advanceLandingReveal(self, chunks, player, gx, gy, dx, dy, dt)

    local window = self.landingReveal
    local depth = player.gridX + player.gridY
    local blockers, actorFaces, cutawayFaces, marked = {}, {}, {}, {}
    local firstRow = math.floor(depth) - 6
    local lastRow = math.ceil(depth + (Config.maxElevation * elevationStep + 80) / halfHeight) + 2

    for row = firstRow, lastRow do
        local cells = self.rows[row]
        if cells then
            for _, cell in ipairs(cells) do
                if math.abs(cell.sx - player.x) <= Config.tileWidth * 2.5 then
                    local supporting = isSupport(cell, player)
                    local actorFace = not supporting and cell.tile.material ~= "water"
                        and row + 1 > depth + depthBias
                    for _, face in ipairs(cell.faces) do
                        if actorFace and face.left <= player.x + 31 and face.right >= player.x - 31
                            and face.top <= player.y + 6 and face.bottom >= player.y - 76 then
                            blockers[#blockers + 1] = face
                            actorFaces[#actorFaces + 1] = face
                        end
                        if window and cell.tile.material ~= "water" and overlapsLanding(face, window) then
                            cutawayFaces[face] = supporting and 1 or 0
                        end
                    end
                    if cell.cactus and row > depth + depthBias
                        and math.abs(cell.sx - player.x) <= 90
                        and cell.sy >= player.y - 80 and cell.sy <= player.y + 108 then
                        blockers[#blockers + 1] = {index = cell.cactus}
                    end
                end
            end
        end
    end

    self.blockers, self.cutawayFaces = blockers, cutawayFaces
    markOverlap(marked, actorFaces, player.x, player.y, depth + depthBias)

    -- Keep a short hold for each face so a diagonal crossing cannot toggle it
    -- every time a probe slips across the edge of a tile.
    for id in pairs(marked) do
        local fade = self.fades[id] or {opacity = 1}
        fade.hold = revealHoldTime
        self.fades[id] = fade
    end

    self.active = {}
    for id, fade in pairs(self.fades) do
        local face = self.faces[id]
        if face and not isSupport(face.cell, player) then
            if not marked[id] then fade.hold = math.max(0, fade.hold - dt) end
            local change = (1 - revealOpacity) * dt
            if fade.hold > 0 then
                fade.opacity = math.max(revealOpacity, fade.opacity - change / revealInTime)
            else
                fade.opacity = math.min(1, fade.opacity + change / revealOutTime)
            end
            if fade.opacity < 1 then
                if not cutawayFaces[face] then self.active[#self.active + 1] = face end
            elseif fade.hold == 0 then
                self.fades[id] = nil
            end
        else
            self.fades[id] = nil
        end
    end
    for face in pairs(cutawayFaces) do self.active[#self.active + 1] = face end
    table.sort(self.active, function(a, b) return a.index < b.index end)
end

function Renderer:pick(x, y)
    local firstRow = math.floor(y / halfHeight) - 1
    local lastRow = math.ceil((y + Config.maxElevation * elevationStep) / halfHeight) + 1
    local best, bestDepth

    for row = firstRow, lastRow do
        local cells = self.rows[row]
        if cells then
            for _, cell in ipairs(cells) do
                if math.abs(x - cell.sx) <= halfWidth then
                    for _, face in ipairs(cell.faces) do
                        local depth = faceDepth(face, x, y)
                        local fade = self.fades[face.id]
                        if depth and (not fade or fade.opacity >= 0.70)
                            and (not best or depth > bestDepth
                                or (depth == bestDepth and face.index > best.index)) then
                            best, bestDepth = face, depth
                        end
                    end
                end
            end
        end
    end

    if best and best.side == "top" then
        local cell = best.cell
        return cell.x, cell.y, cell.tile
    end
end

function Renderer:beginCutaway()
    local window, shader = self.landingReveal, self.cutaway
    shader:send("landingCenter", {love.graphics.transformPoint(window.x, window.y)})
    shader:send("feetCenter", {love.graphics.transformPoint(window.footX, window.footY)})
    shader:send("strength", window.strength)
end

function Renderer:drawTerrainFace(face)
    local fade = self.fades[face.id]
    love.graphics.setColor(1, 1, 1, fade and fade.opacity or 1)
    local protectFeet = self.cutawayFaces[face]
    if protectFeet then
        local window, shader = self.landingReveal, self.cutaway
        local a, b = face.depthX, face.depthY
        local depthAtCenter = a * window.x + b * window.y + face.depthOffset
        shader:send("relativeDepth", {a, b - 1 / halfHeight,
            depthAtCenter - window.tx - window.ty})
        shader:send("protectFeet", protectFeet)
        love.graphics.setShader(shader)
    end
    drawOne(self.batch, face.index)
    if protectFeet then love.graphics.setShader() end
    love.graphics.setColor(1, 1, 1, 1)
end

function Renderer:drawTerrain()
    local batch = self.batch
    local count = batch:getCount()
    local first = 1
    if self.landingReveal then self:beginCutaway() end
    love.graphics.setColor(1, 1, 1, 1)
    for _, face in ipairs(self.active) do
        if face.index > first then
            batch:setDrawRange(first, face.index - first)
            love.graphics.draw(batch)
        end
        self:drawTerrainFace(face)
        first = face.index + 1
    end

    if first <= count then
        batch:setDrawRange(first, count - first + 1)
        love.graphics.draw(batch)
    end
    batch:setDrawRange()
end

function Renderer:drawLedgeMarkers()
    love.graphics.push("all")
    love.graphics.setLineWidth(1.25)
    local marker = self.landingMarker
    if marker then
        local x, y = marker.x, marker.y
        local width, height = halfWidth * 0.58, halfHeight * 0.58
        love.graphics.setColor(1, 0.94, 0.70, marker.strength * 0.75)
        love.graphics.polygon("line", x, y - height, x + width, y,
            x, y + height, x - width, y)
    end
    love.graphics.pop()
end

function Renderer:drawForegroundMask(player, left, top)
    local threshold = player.gridX + player.gridY + depthBias
    -- Max alpha keeps overlapping masks from darkening the actor twice.
    love.graphics.setBlendMode("lighten", "premultiplied")
    for _, blocker in ipairs(self.blockers) do
        if blocker.cell then
            local fade = self.fades[blocker.id]
            love.graphics.setColor(1, 1, 1, fade and fade.opacity or 1)
            love.graphics.setShader(self.depthShader)
            local a, b = blocker.depthX, blocker.depthY
            self.depthShader:send("depthPlane", {a, b, a * left + b * top + blocker.depthOffset - threshold})
        else
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.setShader()
        end
        drawOne(self.batch, blocker.index)
    end
    self.batch:setDrawRange()
end

function Renderer:draw(player)
    self:drawTerrain()
    self:drawLedgeMarkers()

    local previousCanvas = love.graphics.getCanvas()
    local left = math.floor(player.x) - actorOriginX
    local top = math.floor(player.y) - actorOriginY

    love.graphics.push("all")
    love.graphics.setCanvas(self.actorCanvas)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.origin()
    love.graphics.translate(-left, -top)
    love.graphics.setBlendMode("alpha")
    player.draw()

    love.graphics.setCanvas(self.foregroundMask)
    love.graphics.clear(0, 0, 0, 0)
    self:drawForegroundMask(player, left, top)
    love.graphics.setCanvas(previousCanvas)
    love.graphics.pop()

    love.graphics.push("all")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setBlendMode("alpha", "premultiplied")
    love.graphics.setShader(self.composite)
    love.graphics.draw(self.actorCanvas, left, top)
    love.graphics.pop()
end

return Renderer
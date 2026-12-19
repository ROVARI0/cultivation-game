local PlayerShadow = require("src.render.player_shadow")
local Azure = require("src.render.azure_stele")
local Assets = require("src.render.assets")
local Sun=require("src.render.sunlight")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Config = require("src.world.config")

local Renderer = {}
Renderer.__index = Renderer

local g = love.graphics
local hw, hh = Config.tileWidth / 2, Config.tileHeight / 2
local rise = Config.elevationStep
local bias = 0.035
local treeOpacity, treeFadeIn, treeHold, treeFadeOut = 0.48, 0.14, 0.10, 0.28
local rootInset=7
local crystalHoverHeight,crystalBobAmplitude,crystalBobPeriod=14,4,3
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

-- Read the atlas once so transparent corners of a canopy never trigger a fade.
local function buildTreeMasks(atlas, sprites)
    local masks = {}
    local data = atlas:newImageData()
    for name, sprite in pairs(sprites) do
        if sprite.stele or name:sub(1, #"trees/tree-") == "trees/tree-" then
            local x, y, width, height = sprite.quad:getViewport()
            local mask = {width = width, height = height, rows = {}}
            for row = 0, height - 1 do
                local pixels = {}
                for column = 0, width - 1 do
                    local _, _, _, alpha = data:getPixel(x + column, y + row)
                    pixels[column + 1] = alpha >= 0.35 and "1" or "0"
                end
                mask.rows[row + 1] = table.concat(pixels)
            end
            masks[sprite] = mask
        end
    end
    data:release()
    return masks
end

-- Keep a transparent guard around moving pixel sprites.
local function makeDetailTexture(atlas, sprite)
    if not sprite then return end
    local _, _, width, height = sprite.quad:getViewport()
    local texture = g.newCanvas(width + 2, height + 2, {dpiscale = 1})
    texture:setFilter("nearest", "nearest")
    g.push("all")
    g.origin()
    g.setCanvas(texture)
    g.clear(0, 0, 0, 0)
    g.setShader()
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("alpha", "alphamultiply")
    g.draw(atlas, sprite.quad, 1, 1)
    g.pop()
    return texture
end

function Renderer.new()
    local atlas, sprites = Assets.load()
    local ground, groundTiles = Assets.ground()
    -- Place the broad part of the roots on the tile center, keeping whole pixels.
    for name, sprite in pairs(sprites) do
        if name:sub(1, #"trees/tree-") == "trees/tree-" then
            sprite.originY = sprite.originY - rootInset
        end
    end
    local actor = g.newCanvas(128, 176, {dpiscale = 1})
    actor:setFilter("nearest", "nearest")
    local front = g.newCanvas(128, 176, {dpiscale = 1})
    front:setFilter("linear", "linear")
    local composite = g.newShader(actorSource)
    composite:send("foreground", front)


    return setmetatable({

        sun=Sun.new(), playerShadow=PlayerShadow.new(-1.54,.49,.74,.52),
        ground=ground, groundTiles=groundTiles,
        azure = sprites["detail/stele-azure-front-center"] and Azure.new(),
        crystalTexture = makeDetailTexture(atlas, sprites["detail/spirit-crystal"]),
        atlas = atlas, sprites = sprites, batch = g.newSpriteBatch(atlas, 16000, "dynamic"),
        actor = actor, front = front, composite = composite,
        silhouettes={}, treeMasks=buildTreeMasks(atlas,sprites), treeFades={},
        active={}, nearby={},
    },Renderer)
end
function Renderer:add(name, cell)
    local s = assert(self.sprites[name], name)
    return self.batch:add(s.quad, cell.sx, cell.sy, 0, s.scale, s.scale, s.originX, s.originY)
end

-- Keep the contact shadow out of the foreground mask. Only the sprite
-- itself can cover the player's feet.
local function positionDetail(renderer, cell)
    local detail = cell.tile.detail
    local sprite = renderer.sprites["detail/" .. detail.key]
    local shadow = renderer.sprites[cell.contactKey]
    -- Rotation padding belongs to the atlas only, not the contact shadow.
    local width = sprite.contactWidth or select(3, sprite.quad:getViewport())
    local x = cell.sx + detail.dx
    local y = cell.sy + detail.dy
    local batch = renderer.batch
    if cell.hoverLift then
        batch:set(cell.contact, shadow.quad, x, y, 0,
            0, 0, shadow.originX, shadow.originY)
        cell.crystalX = x - sprite.originX - 1
        cell.crystalY = y - sprite.originY - 1
        return
    end
    local angle = sprite.shadowAngle
    if sprite.stele then
        batch:set(cell.contact, shadow.quad, x + 2, y + 3, 0, width / 27, width / 40, shadow.originX, shadow.originY)
        batch:set(cell.prop, sprite.quad, x, y, 0, 1, 1, sprite.originX, sprite.originY)
        return
    end
    if detail.plant or detail.solid or detail.key=="mushrooms" or angle then
        -- Sunlight already supplies the grass contact patch.
        batch:set(cell.contact, shadow.quad, x, y, 0, 0, 0)
    else
        batch:set(cell.contact, shadow.quad, x + 2, y + 1, angle or 0,
        width / 32, 0.75, shadow.originX, shadow.originY)
    end
    batch:set(cell.prop, sprite.quad, x, y, 0, 1, 1,
        sprite.originX, sprite.originY)
end

-- A local minimum keeps neighboring tiles clear, including across chunk
-- boundaries. World coordinates keep placement independent of camera order.
function Renderer:prepare(chunks, left, top, right, bottom)
    if self.revision == chunks.revision and self.left == left and self.right == right
        and self.top == top and self.bottom == bottom then return end

    self.revision, self.left, self.right = chunks.revision, left, right
    self.top, self.bottom = top, bottom
    self.cells, self.rows, self.changes, self.nearby = {}, {}, {}, {}
    self.wetBanks, self.hoverCells = {}, {}
    self.batch:clear()
    self.ground:clear()
    self.trees,self.details={},{}
    local objects={}
    for row = left + top, right + bottom do
        local cells = {}
        self.rows[row] = cells

        for x = math.max(left, row - bottom), math.min(right, row - top) do
            local y = row - x
            local tile = chunks:get(x, y)
            if tile then
                local z, mat = tile.height, tile.material
                local sx, sy = Projection.toWorld(x, y, z)
                local c={x=x,y=y,z=z,sx=sx,sy=sy,tile=tile,id=x..","..y}
                cells[#cells+1],self.cells[c.id]=c,c
                local plain=not tile.tree and not tile.detail
                self.ground:add(self.groundTiles[tile.variant or 1],sx-hw,sy-hh)
                if not plain then
                    local o={x=x,y=y,z=z,sx=sx+(tile.ox or 0),sy=sy+(tile.oy or 0),tile=tile,id=c.id}
                    objects[#objects+1]=o
                    self.cells[c.id]=o
                end
            end
        end
    end
    table.sort(objects,function(a,b)
        if a.sy==b.sy then return a.sx<b.sx end
        return a.sy<b.sy
    end)
    self.objects=objects
    for _,c in ipairs(objects) do
        local x,y,tile=c.x,c.y,c.tile
        local row=(c.sy+rise)/hh
        c.detailDepth=row

        if tile.tree then
            local propName = "trees/tree-" .. tile.tree
            c.treeSprite = self.sprites[propName]
            self.trees[#self.trees+1]=c
            c.prop = self:add(propName, c)
        elseif tile.detail and self.sprites["detail/" .. tile.detail.key] then
            self.details[#self.details+1]=c
            c.contactKey = "detail/contact"
            if tile.detail.azure then
                c.azurePhase = ((x*0.381966+y*0.717+(chunks.seed or 0)*0.011)%1)*math.pi*2
                self.hoverCells[#self.hoverCells+1] = c
            elseif tile.detail.hoverPhase then
                c.contactKey = "detail/hover-shadow"
                c.hoverLift = crystalHoverHeight
                self.hoverCells[#self.hoverCells + 1] = c
            end
            c.contact = self:add(c.contactKey, c)
            if not c.hoverLift then
                c.prop = self:add("detail/" .. tile.detail.key, c)
                if tile.detail.stele then c.fadeSprite = self.sprites["detail/" .. tile.detail.key] end
            end
            c.detailDepth = row + tile.detail.dy / hh
            positionDetail(self, c)
        end

    end
end
-- Cache samples from the opaque pixels of each directional animation frame.
-- The samples select blocks. They never crop the visible fade.
function Renderer:bodyPoints(p)
    local clip, frame = p.animationFrame()
    local frames = self.silhouettes[clip]
    local scale = clip.scale

    if not frames then
        frames = {}
        local data = love.image.newImageData(clip.path)
        for n, quad in ipairs(clip.frames) do
            local ox, oy, w, h = quad:getViewport()
            local points = {}
            for y = 0, math.floor(h * scale)-1, 2 do
                for x = 0, math.floor(w * scale)-1, 2 do
                    local _, _, _, alpha = data:getPixel(
                        ox+math.floor(x/scale), oy+math.floor(y/scale)
                    )
                    if alpha >= 0.4 then
                        points[#points+1] = {x-clip.footX*scale, y-clip.footY*scale}
                    end
                end
            end
            -- Include the head and torso, excluding stray hair and foot contact.
            local body = {}
            local top = points[1] and points[1][2] or 0
            for _, point in ipairs(points) do
                if point[2] >= top * 0.93 and point[2] <= -3
                    and math.abs(point[1]) <= -top * 0.17 then
                    body[#body + 1] = point
                end
            end
            points.body = body
            frames[n] = points
        end
        data:release()
        self.silhouettes[clip] = frames
    end

    return frames[frame]
end

local function treeOverlapsCharacter(cell, sprite, mask, points, x, y)
    local left = cell.sx - sprite.originX * sprite.scale
    local top = cell.sy - sprite.originY * sprite.scale
    local right = left + mask.width * sprite.scale
    local bottom = top + mask.height * sprite.scale
    if x + 36 < left or x - 36 >= right or y + 6 < top or y - 78 >= bottom then
        return false
    end

    -- Require a few overlapping body pixels so touching one stray leaf
    -- or an antialiased outline doesn't reset the fade timer.
    local hits = 0
    for _, point in ipairs(points) do
        local column = math.floor((x + point[1] - left) / sprite.scale)
        local row = math.floor((y + point[2] - top) / sprite.scale)
        if column >= 0 and column < mask.width and row >= 0 and row < mask.height
            and mask.rows[row + 1]:sub(column + 1, column + 1) == "1" then
            hits = hits + 1
            if hits >= 4 then return true end
        end
    end
    return false
end

function Renderer:updateTreeVisibility(p, depth, points, dt)
    for _, state in pairs(self.treeFades) do
        state.covering = false
    end

    local footY = p.y
    for _, cell in ipairs(self.nearby) do
        local sprite = cell.treeSprite or cell.fadeSprite
        local mask = sprite and self.treeMasks[sprite]
        if mask and cell.detailDepth > depth + bias
            and treeOverlapsCharacter(cell, sprite, mask, points, p.x, footY) then
            local state = self.treeFades[cell.id] or {progress = 0}
            state.covering, state.wait = true, treeHold
            self.treeFades[cell.id] = state
        end
    end

    for id, state in pairs(self.treeFades) do
        local cell = self.cells[id]
        local sprite = cell and (cell.treeSprite or cell.fadeSprite)
        if not sprite then
            self.treeFades[id] = nil
        else
            if state.covering then
                state.progress = math.min(1, state.progress + dt / treeFadeIn)
            else
                local held = math.min(dt, state.wait)
                state.wait = state.wait - held
                state.progress = math.max(0, state.progress - (dt-held) / treeFadeOut)
            end
            local t = state.progress
            state.alpha = 1 - (1-treeOpacity)*t*t*(3-2*t)

            -- Both the world pass and the character's foreground pass use
            -- this same batch entry, so the tree is faded consistently.
            self.batch:setColor(1, 1, 1, state.alpha)
            self.batch:set(cell.prop, sprite.quad, cell.sx, cell.sy, 0,
                sprite.scale, sprite.scale, sprite.originX, sprite.originY)
            if state.alpha >= 1 then self.treeFades[id] = nil end
        end
    end
    self.batch:setColor(1, 1, 1, 1)
end


function Renderer:updateVisibility(chunks,p,dx,dy,dt)
    local depth=p.gridX+p.gridY
    local ground={}
    for row=math.floor(depth)-7,math.ceil(depth)+8 do
        for _,c in ipairs(self.rows[row] or {}) do
            if math.abs(c.sx-p.x)<260 then ground[#ground+1]=c end
        end
    end
    self.nearby={}
    for _,o in ipairs(self.objects) do
        if math.abs(o.sx-p.x)<175 and math.abs(o.sy-p.y)<240 then
            self.nearby[#self.nearby+1]=o
        end
    end
    self:updateTreeVisibility(p,depth,self:bodyPoints(p),dt)
    self.changes={}
    self.playerShadow:prepare(p,ground,self.changes,{})
end
function Renderer:range(first, count)
    if count > 0 then
        self.batch:setDrawRange(first, count)
        g.draw(self.batch)
    end
end

local function drawCrystal(renderer, cell)
    g.setBlendMode("alpha", "premultiplied")
    g.draw(renderer.crystalTexture, cell.crystalX, cell.crystalY - cell.hoverLift)
    g.setBlendMode("alpha", "alphamultiply")
end



function Renderer:draw(p,shadowOpacity)
    local now = love.timer.getTime()
    if self.azure then self.azure.time = now end
    local cycle = now / crystalBobPeriod
    g.push("all")
    g.setColor(1,1,1,1)
    g.setBlendMode("alpha")


    g.draw(self.ground)
    g.setShader()
    for _,c in ipairs(self.hoverCells) do
        if c.hoverLift then
            c.hoverLift=crystalHoverHeight+crystalBobAmplitude*math.sin((cycle+c.tile.detail.hoverPhase)*2*math.pi)
        end
    end
    self.sun:draw(self)
    for _,c in ipairs(self.changes) do self.playerShadow:draw(c,p,0,shadowOpacity or 1) end
    g.setShader()
    g.setColor(1,1,1,1)
    local first=1
    for _,moving in ipairs(self.hoverCells) do
        self:range(first,moving.contact-first+1)
        first=moving.contact+1
        if moving.azurePhase then self.azure:draw(self,moving,false)
        else drawCrystal(self,moving) end
    end
    self:range(first,self.batch:getCount()+1-first)
    self.batch:setDrawRange()
    g.pop()
end
-- Reuse the same two small canvases for both layers. Props keep their
-- normal depth ordering, including the existing tree fade.
local function drawLayer(self, p, draw, body, left, top, zoom, x, y, dx, dy)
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
    for _,c in ipairs(self.nearby) do
        if c.hoverLift and c.detailDepth > p.gridX + p.gridY + bias then
            drawCrystal(self, c)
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
function Renderer:drawPlayer(p, camera)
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
    drawLayer(self, p, p.drawBody, true, left, top, zoom, x, y, dx, dy)
end

return Renderer

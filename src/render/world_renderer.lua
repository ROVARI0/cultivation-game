local PlayerShadow = require("src.render.effects.player_shadow")
local Azure = require("src.render.effects.azure_stele")
local Assets = require("src.render.assets")
local Sun=require("src.render.effects.sunlight")
local Projection = require("src.world.projection")
local Config = require("src.config.world")

local Renderer = {}
Renderer.__index = Renderer

local g = love.graphics
local hw, hh = Config.tileWidth / 2, Config.tileHeight / 2
local rise = Config.elevationStep
local View = require("src.config.render")
local Character = require("src.render.character_renderer")
local Occlusion = require("src.render.occlusion")
local rootInset = View.rootInset
local crystalHoverHeight = View.crystalHeight
local crystalBobAmplitude = View.crystalAmplitude
local crystalBobPeriod = View.crystalPeriod
Renderer.drawPlayer = Character.draw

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
    local actor, front, composite = Character.newLayers()
    return setmetatable({

        sun=Sun.new(), playerShadow=PlayerShadow.new(-1.54,.49,.74,.52),
        ground=ground, groundTiles=groundTiles,
        azure = sprites["detail/stele-azure-front-center"] and Azure.new(),
        crystalTexture = makeDetailTexture(atlas, sprites["detail/spirit-crystal"]),
        atlas = atlas, sprites = sprites, batch = g.newSpriteBatch(atlas, 16000, "dynamic"),
        actor = actor, front = front, composite = composite,
        silhouettes={}, treeMasks=Occlusion.buildTreeMasks(atlas,sprites), treeFades={},
        nearby={}, shadowCells={}, shadowGround={}, shadowDrawn={},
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
    self.cells, self.rows, self.nearby = {}, {}, {}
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
local function groundNear(self,p)
    local depth=p.gridX+p.gridY
    local ground=self.shadowGround
    for i=#ground,1,-1 do ground[i]=nil end
    for row=math.floor(depth)-7,math.ceil(depth)+8 do
        for _,c in ipairs(self.rows[row] or {}) do
            if math.abs(c.sx-p.x)<260 then ground[#ground+1]=c end
        end
    end
    return ground
end

function Renderer:nearbyObjects(p)
    local nearby={}
    for _,o in ipairs(self.objects) do
        if math.abs(o.sx-p.x)<175 and math.abs(o.sy-p.y)<240 then
            nearby[#nearby+1]=o
        end
    end
    return nearby
end

function Renderer:updateVisibility(chunks,p,dx,dy,dt)
    self.nearby=self:nearbyObjects(p)
    Occlusion.update(self,p,p.gridX+p.gridY,Occlusion.bodyPoints(self,p),dt)
end

local function shadowFor(self,p,opacity)
    local cells, drawn = self.shadowCells, self.shadowDrawn
    for i=#cells,1,-1 do
        drawn[cells[i].id] = nil
        cells[i] = nil
    end
    self.playerShadow:prepare(p,groundNear(self,p),cells,drawn)
    for _,cell in ipairs(cells) do self.playerShadow:draw(cell,p,0,opacity) end
end
function Renderer:range(first, count)
    if count > 0 then
        self.batch:setDrawRange(first, count)
        g.draw(self.batch)
    end
end

function Renderer:drawCrystal(cell)
    g.setBlendMode("alpha", "premultiplied")
    g.draw(self.crystalTexture, cell.crystalX, cell.crystalY - cell.hoverLift)
    g.setBlendMode("alpha", "alphamultiply")
end

function Renderer:draw(p,shadowOpacity,disciples)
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
    shadowFor(self,p,shadowOpacity or 1)
    for _,npc in ipairs(disciples or {}) do shadowFor(self,npc,1) end
    g.setShader()
    g.setColor(1,1,1,1)
    local first=1
    for _,moving in ipairs(self.hoverCells) do
        self:range(first,moving.contact-first+1)
        first=moving.contact+1
        if moving.azurePhase then self.azure:draw(self,moving,false)
        else self:drawCrystal(moving) end
    end
    self:range(first,self.batch:getCount()+1-first)
    self.batch:setDrawRange()
    g.pop()
end
return Renderer

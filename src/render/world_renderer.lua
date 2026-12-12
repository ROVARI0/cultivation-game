local Assets = require("src.render.assets")
local Water = require("src.render.water")
local Projection = require("src.world.projection")
local Terrain = require("src.world.terrain")
local Config = require("src.world.config")

local Renderer = {}
Renderer.__index = Renderer

local g = love.graphics
local hw, hh = Config.tileWidth / 2, Config.tileHeight / 2
local rise = Config.elevationStep
local bias = 0.035
local grassSeam = {0.48, 0.58, 0.23}
local sandSeam = {0.74, 0.60, 0.38}
local opacity, fadeIn, hold, fadeOut = 0.25, 0.15, 0.10, 0.24
local treeOpacity, treeFadeIn, treeHold, treeFadeOut = 0.28, 0.12, 0.10, 0.24
-- Fixed daylight. Rotate the flattened sprite in the ground plane, then
-- compress its vertical screen component for the game's 2:1 projection.
local shadowAlpha = 0.39
local azimuth = math.rad(42)
local flatten = math.cos(math.rad(45))
local aspect = hh / hw
local reach = 1.52 * flatten
local shadowDirectionX = reach * math.cos(azimuth)
local shadowDirectionY = reach * math.sin(azimuth) * aspect
local shadowWidth = math.sin(azimuth)
local shadowTilt = -math.cos(azimuth) * aspect
local rootInset = 7

-- A tall wall sprite can contain several blocks. Slice it along the
-- projected elevation boundaries so each block can have its own opacity.
local impactDepth = 7
local pressTime, settleTime, releaseTime = 0.055, 0.22, 0.14

local faceSource = [[
    extern vec2 origin;
    extern vec2 slope;
    extern vec2 heightSlope;
    extern float centerDepth;
    extern float centerHeight;
    extern vec2 levels;
    extern float foregroundOnly;
    extern float topShift;
    extern float seamDepth;
    extern vec2 seamNeighbors;
    extern vec3 seamColor;
    extern float wallShift;
    extern float wallHeight;
    extern float shoreDrop;
    extern vec2 halfTile;
    extern float inverseAtlasHeight;

    #ifdef VERTEX
    vec4 position(mat4 transform_projection, vec4 vertex) {
        vertex.y += topShift;
        return transform_projection * vertex;
    }

    #endif

    #ifdef PIXEL
    vec4 effect(vec4 tint, Image tex, vec2 uv, vec2 pos) {
        vec2 d = pos - origin;
        d.y -= topShift;
        float edge = halfTile.y * (1.0 - abs(d.x) / halfTile.x);
        float drop = d.y - edge;
        if (wallShift > 0.0) {
            if (drop < wallShift) discard;
            float sourceDrop = (drop - wallShift) * wallHeight / (wallHeight - wallShift);
            uv.y += (sourceDrop - drop) * inverseAtlasHeight;
            d.y = edge + sourceDrop;
        }
        if (foregroundOnly > 0.5 && centerDepth + dot(d, slope) <= 0.035) discard;
        float z = centerHeight + dot(d, heightSlope);
        if (z <= levels.x || z > levels.y) discard;
        vec4 pixel = Texel(tex, uv);
        if (seamDepth > 0.0) {
            float halfDepth = halfTile.y * (1.0 - abs(d.x) / halfTile.x);
            float distance = d.y + halfDepth;
            float joined = d.x < 0.0 ? seamNeighbors.x : seamNeighbors.y;
            if (joined < 0.5 || abs(d.x) >= halfTile.x
                || distance < 0.0 || distance >= seamDepth) discard;

            // Fill the thin face below a shared edge while the tile is pressed.
            float shade = mix(0.86, 1.0, distance / seamDepth);
            pixel = vec4(seamColor * shade, 1.0);
        } else if (topShift > 0.0) {
            // Carry the contact shadow onto the lowered surface, inside the rear edges.
            float halfDepth = halfTile.y * (1.0 - abs(d.x) / halfTile.x);
            float rearDistance = max(0.0, d.y + halfDepth);
            float strength = min(1.0, topShift / 3.0);
            float shadow = strength * (1.0 - smoothstep(0.0, 2.0 + topShift, rearDistance));
            pixel.rgb *= mix(vec3(1.0), vec3(0.89, 0.95, 0.89), shadow);
        }
        if (shoreDrop >= 0.0) {
            // Use the actual wall coordinates so landings cannot shift the waterline.
            float fromSurface = drop - shoreDrop;
            if (fromSurface >= 0.0) {
                float fade = smoothstep(2.0, 8.0, fromSurface);
                vec3 bank = mix(vec3(0.15, 0.36, 0.38), vec3(0.36, 0.56, 0.55), fade);
                float glint = 1.0 - smoothstep(0.65, 1.55, abs(fromSurface - 1.65));
                pixel.rgb = mix(bank, vec3(0.44, 0.80, 0.73), glint);
            } else {
                float contact = smoothstep(-3.0, 0.0, fromSurface);
                pixel.rgb *= 1.0 - 0.43 * contact;
            }
        }
        return pixel * tint;
    }
    #endif
]]

-- Sample the tree alpha in reverse projection on each receiving top face.
local shadowSource = [[

    extern vec2 root;
    extern vec2 direction;
    extern vec2 across;
    extern vec2 pixelToUV;
    extern vec2 spriteOrigin;
    extern vec4 spriteBounds;
    extern float elevationDrop;

    float treeAlpha(Image atlas, vec2 source) {
        if (any(lessThan(source, spriteBounds.xy))
            || any(greaterThanEqual(source, spriteBounds.zw))) return 0.0;
        return Texel(atlas, source).a;
    }

    vec4 effect(vec4 tint, Image atlas, vec2 uv, vec2 pos) {
        vec2 d = pos - root;
        float det = across.x * direction.y - across.y * direction.x;
        float lateral = dot(d, vec2(direction.y, -direction.x)) / det;
        float travel = dot(d, vec2(-across.y, across.x)) / det;
        float height = travel - elevationDrop;
        float silhouette = 0.0;
        if (travel >= 0.0) {
            // Widen the sampling footprint with distance from the caster.
            // Keep the trunk crisp and diffuse the far edge of the canopy.
            float distanceFade = smoothstep(12.0, 145.0, travel);
            vec2 source = spriteOrigin + vec2(lateral, -height) * pixelToUV;
            vec2 radius = pixelToUV * mix(0.65, 2.6, distanceFade);
            vec2 x = vec2(radius.x, 0.0);
            vec2 y = vec2(0.0, radius.y);
            float center = treeAlpha(atlas, source);
            float sides = treeAlpha(atlas, source + x) + treeAlpha(atlas, source - x)
                        + treeAlpha(atlas, source + y) + treeAlpha(atlas, source - y);
            float corners = treeAlpha(atlas, source + x + y) + treeAlpha(atlas, source - x - y)
                          + treeAlpha(atlas, source + x - y) + treeAlpha(atlas, source - x + y);
            silhouette = (4.0 * center + 2.0 * sides + corners) / 16.0;
            silhouette *= 1.0 - 0.14 * distanceFade;
        }

        float contact = 0.0;
        if (elevationDrop == 0.0) {
            vec2 localRoot = (d - vec2(2.0, 2.0)) / vec2(23.0, 9.0);
            contact = 1.0 - smoothstep(0.36, 1.12, length(localRoot));
        }
        float coverage = max(silhouette, 1.6 * contact);
        float mask = coverage * tint.a * Texel(atlas, uv).a;
        return vec4(mask);
    }
]]

local shadowDisplaySource = [[
    extern float top;
    extern float foregroundLimit;

    vec4 effect(vec4 tint, Image masks, vec2 uv, vec2 pos) {
        if (pos.y - top <= foregroundLimit) discard;
        return vec4(tint.rgb, tint.a * Texel(masks, uv).r);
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

-- Read the atlas once so transparent corners of a canopy never trigger a fade.
local function buildTreeMasks(atlas, sprites)
    local masks = {}
    local data = atlas:newImageData()
    for name, sprite in pairs(sprites) do
        if name:sub(1, #"trees/tree-") == "trees/tree-" then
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

function Renderer.new()
    local atlas, sprites = Assets.load()
    -- Place the broad part of the roots on the tile center, keeping whole pixels.
    for name, sprite in pairs(sprites) do
        if name:sub(1, #"trees/tree-") == "trees/tree-" then
            sprite.originY = sprite.originY - rootInset
        end
    end
    local actor = g.newCanvas(128, 176, {dpiscale = 1})
    local front = g.newCanvas(128, 176, {dpiscale = 1})
    local composite = g.newShader(actorSource)
    composite:send("foreground", front)

    local shader = g.newShader(faceSource)
    shader:send("halfTile", {hw, hh})
    shader:send("inverseAtlasHeight", 1 / atlas:getHeight())

    local shadowShader = g.newShader(shadowSource)
    shadowShader:send("across", {shadowWidth, shadowTilt})
    shadowShader:send("direction", {shadowDirectionX, shadowDirectionY})

    return setmetatable({
        shadowShader = shadowShader, shadowDisplay = g.newShader(shadowDisplaySource),
        shadowPages = {},
        atlas = atlas, sprites = sprites, batch = g.newSpriteBatch(atlas, 16000, "dynamic"),
        actor = actor, front = front, composite = composite,
        shader = shader, silhouettes = {},
        treeMasks = buildTreeMasks(atlas, sprites), treeFades = {},
        landingTiles = {}, water = Water.new(),
        cells = {}, rows = {}, active = {}, changes = {}, nearby = {}, wetBanks = {},
    }, Renderer)
end

function Renderer:add(name, cell)
    local s = assert(self.sprites[name], name)
    return self.batch:add(s.quad, cell.sx, cell.sy, 0, s.scale, s.scale, s.originX, s.originY)
end

function Renderer:addFace(cell, name, side, low, wet)
    local a, b, depth = 0, 1 / hh, cell.x + cell.y
    if side ~= "top" then
        a = side == "left" and 1 / hw or -1 / hw
        b, depth = 0, depth + 1
    end

    cell.faces[#cell.faces + 1] = {
        index = self:add(name, cell), side = side, low = low,
        a = a, b = b, depth = depth, wet = wet,
    }
end

local function assignTreeShadows(renderer, trees)
    local atlasWidth, atlasHeight = renderer.atlas:getDimensions()
    local receivers = {}
    for _, tree in ipairs(trees) do
        local sprite = tree.treeSprite
        local u, v, width, height = sprite.quad:getViewport()
        local above = sprite.originY * sprite.scale + 3
        local below = (height - sprite.originY) * sprite.scale + 3
        local left = tree.sx - (sprite.originX * sprite.scale + 3) * shadowWidth
        local right = left + (width * sprite.scale + 6) * shadowWidth
        local margin = (math.max(sprite.originX, width - sprite.originX)
            * sprite.scale + 3) * math.abs(shadowTilt)
        local treeHeight = tree.z * rise
        local leftTile = Projection.toTile(left, tree.sy + treeHeight - margin, 0)
        local heightReach = above + treeHeight
        local projectedRight = right + heightReach * shadowDirectionX
        local projectedBottom = tree.sy + treeHeight + heightReach * shadowDirectionY + margin
        local rightTile = Projection.toTile(projectedRight, projectedBottom, 0)
        local _, bottomTile = Projection.toTile(left, projectedBottom, 0)
        local _, minY = Projection.toTile(projectedRight, tree.sy + treeHeight - margin, 0)
        local data = {
            bounds = {u / atlasWidth, v / atlasHeight,
                (u + width) / atlasWidth, (v + height) / atlasHeight},
            origin = {(u + sprite.originX) / atlasWidth, (v + sprite.originY) / atlasHeight},
            pixelToUV = {1 / (atlasWidth * sprite.scale),
                1 / (atlasHeight * sprite.scale)},
            sourceX = tree.sx,
        }
        for y = math.floor(minY), math.ceil(bottomTile) do
            for x = math.floor(leftTile), math.ceil(rightTile) do
                local cell = renderer.cells[x .. "," .. y]
                if cell and cell.tile.material ~= "water" then
                    local drop = (tree.z - cell.z) * rise
                    local near = math.max(0, drop - below)
                    local far = drop + above
                    local rootY = tree.sy + drop
                    if far > near and cell.sx + hw >= left + near * shadowDirectionX
                        and cell.sx - hw <= right + far * shadowDirectionX
                        and cell.sy + hh >= rootY + near * shadowDirectionY - margin
                        and cell.sy - hh <= rootY + far * shadowDirectionY + margin then
                        if not cell.treeShadows then
                            cell.treeShadows = {}
                            receivers[#receivers + 1] = cell
                        end
                        cell.treeShadows[#cell.treeShadows + 1] = {
                            sprite = data, drop = drop, rootY = rootY,
                        }
                    end
                end
            end
        end
    end
    return receivers
end

-- Bake the union once per terrain rebuild. Each tile gets its own mask
-- so moving the camera or pressing a tile never shifts its shadow samples.
local function bakeTreeShadows(renderer)
    local width, height = Config.tileWidth, Config.tileHeight
    local columns, rows = 12, 16
    local shader = renderer.shadowShader
    local pages = renderer.shadowPages
    local pageIndex = 0
    g.push("all")
    g.origin()
    g.setScissor()
    g.setShader(shader)
    g.setBlendMode("lighten", "premultiplied")
    g.setColor(1, 1, 1, shadowAlpha)
    for index, cell in ipairs(renderer.shadowReceivers) do
        local slot = (index - 1) % (columns * rows)
        if slot == 0 then
            pageIndex = pageIndex + 1
            if not pages[pageIndex] then
                local page = g.newCanvas(width * columns, height * rows, {dpiscale = 1})
                page:setFilter("nearest", "nearest")
                pages[pageIndex] = page
            end
            g.setCanvas(pages[pageIndex])
            g.clear(0, 0, 0, 0)
        end
        local x = (slot % columns) * width
        local y = math.floor(slot / columns) * height
        cell.shadowPage = pages[pageIndex]
        cell.shadowQuad = g.newQuad(x, y, width, height, width * columns, height * rows)
        for _, shadow in ipairs(cell.treeShadows) do
            local source = shadow.sprite
            shader:send("root", {x + hw + source.sourceX - cell.sx,
                y + hh + shadow.rootY - cell.sy})
            shader:send("spriteBounds", source.bounds)
            shader:send("spriteOrigin", source.origin)
            shader:send("pixelToUV", source.pixelToUV)
            shader:send("elevationDrop", shadow.drop)
            g.draw(renderer.atlas, cell.topSprite.quad, x, y)
        end
        cell.treeShadows = nil
    end
    g.pop()
end

function Renderer:prepare(chunks, left, top, right, bottom)
    if self.revision == chunks.revision and self.left == left and self.right == right
        and self.top == top and self.bottom == bottom then return end

    self.revision, self.left, self.right = chunks.revision, left, right
    self.top, self.bottom = top, bottom
    self.cells, self.rows, self.changes, self.nearby = {}, {}, {}, {}
    self.wetBanks = {}
    self.batch:clear()
    self.water:begin(chunks)
    local trees = {}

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
                    self.water:addCell(c)
                    c.sy = c.sy - Water.surfaceLift
                    -- Keep the flat surface available for picking.
                    c.faces[1] = {side = "top", depth = row, index = self.batch:getCount()}
                else
                    local south, east = chunks:get(x, y+1), chunks:get(x+1, y)
                    -- The tile coordinates keep each outline stable across camera updates.
                    local function dirt(seed)
                        if mat ~= "grass" then return "" end
                        local outer = south and east and south.height < z and east.height < z
                        local t = math.sin(x*72.31 + y*51.235 + seed)*7341.68 % 1
                        local mark = t < .105 and 2 or t < .29 and 1 or 0
                        if outer and seed == 1 and math.sin(x*72.31 + y*51.235)*7341.68 % 1 < .29 then
                            mark = 0
                        end
                        local dx = seed == 1 and -1 or 1
                        local behind = chunks:get(x + dx, y - dx)
                        local inner = behind and behind.height >= z
                        local style = math.floor(3 * (math.sin(x*139.77 + y*42.55 + seed)*3517.12 % 1))
                        return "-" .. (mark + (inner and 3 or 0) + style*6 + (outer and 18 or 0))
                    end
                    if south and south.height < z then
                        self:addFace(c, ("cliffs/%s-left-%d"):format(mat, z-south.height)..dirt(1),
                            "left", south.height, south.material == "water")
                    end
                    if east and east.height < z then
                        self:addFace(c, ("cliffs/%s-right-%d"):format(mat, z-east.height)..dirt(0),
                            "right", east.height, east.material == "water")
                    end

                    if (c.faces[1] and c.faces[1].wet) or (c.faces[2] and c.faces[2].wet) then
                        self.wetBanks[#self.wetBanks + 1] = c
                        self.changes[#self.changes + 1] = c
                    end

                    local west, north = chunks:get(x-1, y), chunks:get(x, y-1)
                    c.seamNeighbors = {
                        west and west.material ~= "water" and west.height >= z and 1 or 0,
                        north and north.material ~= "water" and north.height >= z and 1 or 0,
                    }
                    local rim = (west and west.height < z and 1 or 0)
                        + (north and north.height < z and 2 or 0)
                    local variant = tile.variant
                    if mat == "grass" then
                        -- One plain tile, eight highlights and seven grass details per shade.
                        local h=math.abs(math.sin(x*317.113+y*93.71)*43758.54)%1
                        local n=math.abs(math.sin(x*113.777+y*45.23)*22251.81)%1
                        variant=1
                        if h<.087 then variant=2+math.floor(n*8)
                        elseif h<.285 and not tile.tree then variant=10+math.floor(n*7) end
                        -- Select the matching atlas group for nearby contact shadows.
                        local shade = (west and west.height > z and 1 or 0)
                            + (north and north.height > z and 2 or 0)
                        variant = variant + 16 * shade
                    end
                    local name = ("land/%s-%02d"):format(mat, variant)
                    if rim > 0 then name = name .. "-rim-" .. rim end
                    c.topSprite = self.sprites[name]
                    self:addFace(c, name, "top")

                    if tile.cactus then
                        c.prop = self:add("cactus/" .. tile.cactus, c)
                    elseif tile.tree then
                        local treeName = "trees/tree-" .. tile.tree
                        c.treeSprite = self.sprites[treeName]
                        trees[#trees + 1] = c
                        c.prop = self:add(treeName, c)
                    end
                end
            end
        end
    end
    self.shadowReceivers = assignTreeShadows(self, trees)
    bakeTreeShadows(self)
    for _, cell in ipairs(self.shadowReceivers) do
        if not cell.faces[1].wet then
            local second = cell.faces[2]
            if not (second and second.wet) then
                self.changes[#self.changes + 1] = cell
            end
        end
    end
    table.sort(self.changes, function(a, b)
        return a.faces[1].index < b.faces[1].index
    end)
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
            frames[n] = points
        end
        data:release()
        self.silhouettes[clip] = frames
    end

    return frames[frame]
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

local function easeBetween(from, to, elapsed, duration)
    local t = math.min(1, elapsed / duration)
    return from + (to - from) * t * t * (3 - 2 * t)
end

function Renderer:pressLandingTile(x, y)
    local id = x .. "," .. y
    local previous = self.landingTiles[id]
    self.landingTiles[id] = {
        x = x, y = y, elapsed = 0,
        pressFrom = previous and previous.offset or 0,
        offset = previous and previous.offset or 0,
    }
    self.pressedTile = id
end

function Renderer:updateLandingTiles(p, dt, moved)
    if moved or self.pressedTile ~= p.tileX .. "," .. p.tileY then
        self.pressedTile = nil
    end

    self.playerSquash = 0
    for id, tile in pairs(self.landingTiles) do
        if id == self.pressedTile then
            tile.elapsed = math.min(pressTime + settleTime, tile.elapsed + dt)
            if tile.elapsed < pressTime then
                tile.offset = easeBetween(tile.pressFrom, impactDepth, tile.elapsed, pressTime)
            else
                tile.offset = easeBetween(impactDepth, 0, tile.elapsed - pressTime, settleTime)
            end
        else
            if not tile.releaseFrom then
                tile.releaseFrom, tile.elapsed = tile.offset, 0
            end
            tile.elapsed = math.min(releaseTime, tile.elapsed + dt)
            tile.offset = easeBetween(tile.releaseFrom, 0, tile.elapsed, releaseTime)
        end

        if tile.offset <= 0 then
            self.landingTiles[id] = nil
            if id == self.pressedTile then self.pressedTile = nil end
        else
            local distance = math.max(math.abs(p.gridX - tile.x), math.abs(p.gridY - tile.y))
            local weight = math.max(0, 1 - 2 * distance)
            if p.step and p.step.jumping then
                weight = weight * (1 - p.step.elapsed / p.step.duration)
            end
            self.playerSquash = self.playerSquash + tile.offset * weight
        end
    end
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

    local footY = p.y + (self.playerSquash or 0)
    for _, cell in ipairs(self.nearby) do
        local sprite = cell.treeSprite
        local mask = sprite and self.treeMasks[sprite]
        if mask and cell.x + cell.y > depth + bias
            and treeOverlapsCharacter(cell, sprite, mask, points, p.x, footY) then
            local state = self.treeFades[cell.id] or {alpha = 1}
            state.covering, state.wait = true, treeHold
            self.treeFades[cell.id] = state
        end
    end

    for id, state in pairs(self.treeFades) do
        local cell = self.cells[id]
        local sprite = cell and cell.treeSprite
        if not sprite then
            self.treeFades[id] = nil
        else
            if state.covering then
                state.alpha = math.max(treeOpacity,
                    state.alpha - dt * (1 - treeOpacity) / treeFadeIn)
            elseif state.wait > 0 then
                state.wait = math.max(0, state.wait - dt)
            else
                state.alpha = math.min(1,
                    state.alpha + dt * (1 - treeOpacity) / treeFadeOut)
            end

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

    self:updateTreeVisibility(p, depth, points, dt)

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

    local drawn = {}
    for _, c in ipairs(self.changes) do drawn[c.id] = true end
    for _, c in ipairs(self.wetBanks) do
        if not drawn[c.id] then
            self.changes[#self.changes + 1] = c
            drawn[c.id] = true
        end
    end

    for _, cell in ipairs(self.shadowReceivers) do
        if not drawn[cell.id] then
            self.changes[#self.changes + 1] = cell
            drawn[cell.id] = true
        end
    end

    for id, tile in pairs(self.landingTiles) do
        local c = self.cells[id]
        if c and tile.offset > 0 and not drawn[id] then
            self.changes[#self.changes+1] = c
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

function Renderer:drawTreeShadows(cell, player, foreground, squash, alpha)
    local shader = self.shadowDisplay
    local receiverY = cell.sy + squash
    g.setShader(shader)
    local _, screenY = g.transformPoint(cell.sx, receiverY)
    shader:send("top", screenY)
    shader:send("foregroundLimit", foreground
        and (player.gridX + player.gridY + bias - cell.x - cell.y) * hh or -hh)
    g.setColor(0.055, 0.095, 0.065, alpha)
    g.draw(cell.shadowPage, cell.shadowQuad, cell.sx - hw, receiverY - hh)
end

function Renderer:drawCell(c, p, foreground)
    local levels = self.active[c.id]
    local landingTile = self.landingTiles[c.id]
    local squash = landingTile and landingTile.offset or 0
    local shader = self.shader
    g.setShader(shader)
    shader:send("origin", {g.transformPoint(c.sx,c.sy)})
    shader:send("foregroundOnly", foreground and 1 or 0)

    for _, f in ipairs(c.faces) do
        shader:send("slope", {f.a,f.b})
        shader:send("centerDepth", f.depth-p.gridX-p.gridY)
        shader:send("centerHeight", c.z+(f.depth-c.x-c.y)*hh/rise)
        shader:send("heightSlope", {f.a*hh/rise,(f.b*hh-1)/rise})

        local isTop = f.side == "top"
        shader:send("topShift", isTop and squash or 0)
        shader:send("seamDepth", 0)
        shader:send("wallShift", isTop and 0 or squash)
        shader:send("wallHeight", isTop and rise or (c.z - f.low) * rise)
        shader:send("shoreDrop", f.wet and (c.z - f.low) * rise - Water.surfaceLift or -1)

        if isTop and squash > 0 and (c.seamNeighbors[1] == 1 or c.seamNeighbors[2] == 1) then
            shader:send("seamNeighbors", c.seamNeighbors)
            shader:send("seamColor", c.tile.material == "sand" and sandSeam or grassSeam)
            shader:send("topShift", 0)
            shader:send("seamDepth", squash)
            shader:send("levels", {-10000,10000})
            local state = levels and levels[c.z]
            g.setColor(1, 1, 1, state and state.alpha or 1)
            self:range(f.index,1)
            shader:send("seamDepth", 0)
            shader:send("topShift", squash)
        end

        local sliced = levels and not isTop and c.z-f.low > 1
        for level = sliced and f.low+1 or c.z, c.z do
            local state = levels and levels[level]
            local alpha = state and state.alpha or 1
            g.setColor(1,1,1,alpha)
            shader:send("levels", sliced and {level-1,level} or {-10000,10000})
            self:range(f.index,1)
        end
        if isTop and c.shadowQuad then
            local state = levels and levels[c.z]
            self:drawTreeShadows(c, p, foreground, squash, state and state.alpha or 1)
        end
    end

    g.setColor(1,1,1,1)
    g.setShader()
end

function Renderer:drawExposedGround()
    -- Terrain columns store their top and exposed walls. Supply a lower top
    -- behind a faded slice so the world background cannot show through it.
    local drawn = {}
    for _, cell in ipairs(self.changes) do
        local levels = self.active[cell.id]
        local exposedHeight
        if levels then
            for level, state in pairs(levels) do
                if state.alpha < 1 and (not exposedHeight or level - 1 < exposedHeight) then
                    exposedHeight = level - 1
                end
            end
        end

        if exposedHeight then
            -- Include the upslope neighbors whose lower surfaces project
            -- behind this column. A single diamond leaves holes at corners.
            local reach = math.ceil((cell.z - exposedHeight) * rise / (2 * hh))
            for y = cell.y - reach, cell.y do
                for x = cell.x - reach, cell.x do
                    local neighbor = self.cells[x .. "," .. y]
                    if neighbor and neighbor.z >= exposedHeight
                        and neighbor.tile.material ~= "water" then
                        local key = neighbor.id .. "," .. exposedHeight
                        if not drawn[key] then
                            drawn[key] = true
                            local tile = self.sprites["land/" .. neighbor.tile.material .. "-01"]
                            local sx, sy = Projection.toWorld(x, y, exposedHeight)
                            g.draw(self.atlas, tile.quad, sx, sy, 0, tile.scale,
                                tile.scale, tile.originX, tile.originY)
                        end
                    end
                end
            end
        end
    end
end

function Renderer:draw(p)
    g.push("all")
    g.setColor(1,1,1,1)
    g.setBlendMode("alpha")
    self:drawExposedGround()
    self.water:draw()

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
    g.push()
    g.translate(0,self.playerSquash or 0)
    p.draw()
    g.pop()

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

    g.pop()
end

return Renderer
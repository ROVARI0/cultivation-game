local Paths = require("src.config.assets")
local Config = require("src.config.world")

local SmallProps = require("src.world.props.small_props")
local Assets = {}
local root = Paths.terrain
local detailDirectory = root .. "small elements/"
local function detailPath(spec)
    if spec.path then return root .. spec.path end
    local path = detailDirectory .. spec.file .. ".png"
    if love.filesystem.getInfo(path, "file") then return path end
    if spec.optional then return end
    if not spec.hover then return path end

    if spec.downloadFilename then
        local downloaded = detailDirectory .. spec.downloadFilename
        if love.filesystem.getInfo(downloaded, "file") then return downloaded end
    end

    -- The download title may wrap the color and sprite words differently.
    for _, name in ipairs(love.filesystem.getDirectoryItems(detailDirectory)) do
        local lower = name:lower()
        if lower:sub(-4) == ".png" and lower:find("crystal", 1, true)
            and lower:find("red", 1, true) and lower:find("violet", 1, true)
            and love.filesystem.getInfo(detailDirectory .. name, "file") then
            return detailDirectory .. name
        end
    end
end

local function alphaBounds(data)
    local width, height = data:getDimensions()
    local left, top, right, bottom = width, height, -1, -1
    -- Ignore faint fringe pixels. A transparent guard keeps the atlas filter
    -- inside the source image while preserving the antialiased outline.
    for y = 0, height - 1 do
        for x = 0, width - 1 do
            local _, _, _, alpha = data:getPixel(x, y)
            if alpha > 0.16 then
                if x < left then left = x end
                if x > right then right = x end
                if y < top then top = y end
                bottom = y
            end
        end
    end
    if right < 0 then return end
    local guard = math.max(1, math.floor((bottom - top + 1) / 155))
    left, top = math.max(0, left - guard), math.max(0, top - guard)
    right = math.min(width - 1, right + guard)
    bottom = math.min(height - 1, bottom + guard)
    return left, top, right - left + 1, bottom - top + 1
end

-- A dedicated sheet lets the terrain batch use all 256 ground diamonds
-- without enlarging the object atlas or its CPU-side opacity masks.
function Assets.ground()
    local texture = love.graphics.newImage(root .. "land/meadow.png")
    texture:setFilter("nearest","nearest")
    local w,h = Config.tileWidth,Config.tileHeight
    local tw,th = texture:getDimensions()
    assert(tw == w*16 and th == h*16, "Unexpected meadow sheet size")
    local quads = {}
    for i=0,255 do
        quads[i+1] = love.graphics.newQuad((i%16)*w,math.floor(i/16)*h,w,h,tw,th)
    end
    return love.graphics.newSpriteBatch(texture,4096,"dynamic"),quads
end

function Assets.load()
    local g=love.graphics
    local atlasWidth, atlasHeight = 1024, 1024
    local atlas = love.graphics.newCanvas(atlasWidth, atlasHeight, {dpiscale = 1})
    atlas:setFilter("nearest", "nearest")
    local sprites = {}
    local x, y, rowHeight = 2, 2, 0

    local function reserve(path, width, height, originX, originY, heightHint)
        if x + width + 2 > atlasWidth then
            x, y, rowHeight = 2, y + rowHeight + 4, 0
        end
        assert(y + height + 2 <= atlasHeight, "Terrain atlas is full")
        sprites[path] = {
            quad = love.graphics.newQuad(x, y, width, height, atlasWidth, atlasHeight),
            originX = originX or Config.tileWidth / 2,
            originY = originY or Config.tileHeight / 2,
            scale = heightHint and heightHint / height or 1,
        }
        local px, py = x, y
        x = x + width + 4
        rowHeight = math.max(rowHeight, height)
        return px, py
    end

    local function image(path)
        return love.graphics.newImage(root .. path .. ".png")
    end

    -- Copy trees at native atlas resolution. Ground pivots are at the trunk.
    local function addTree(name)
        local path = "trees/tree-" .. name
        local texture = image(path)
        texture:setFilter("nearest","nearest")
        local w,h = texture:getDimensions()
        local px,py = reserve(path,w,h,w/2,h-3)
        g.draw(texture,px,py)
        texture:release()
    end
    g.push("all")
    g.setCanvas(atlas)
    g.clear(0,0,0,0)
    g.setBlendMode("replace")
    g.setColor(1,1,1,1)
    for _, name in ipairs({"pine", "green", "gold", "red"}) do
        addTree(name)
    end
    -- Reuse each source for its consecutive size variants during atlas creation.
    local previous
    for index, spec in ipairs(SmallProps.sprites) do
        local path = detailPath(spec)
        local texture
        local cropX, cropY, cropWidth, cropHeight = spec.x, spec.y, spec.w, spec.h
        if previous then
            texture = previous.texture
            cropX, cropY, cropWidth, cropHeight = unpack(previous.crop)
            previous = nil
        elseif path and (spec.hover or spec.autoCrop) then
            local data = love.image.newImageData(path)
            cropX, cropY, cropWidth, cropHeight = alphaBounds(data)
            if cropWidth then texture = love.graphics.newImage(data) end
            data:release()
        elseif path then
            texture = love.graphics.newImage(path)
        end
        if texture then
            texture:setFilter("nearest", "nearest")
            local sourceWidth, sourceHeight = texture:getDimensions()
            local crop = love.graphics.newQuad(cropX, cropY, cropWidth, cropHeight,
                sourceWidth, sourceHeight)
            local width = spec.width or math.max(1, math.floor(cropWidth * spec.height / cropHeight + 0.5))
            local key = "detail/" .. spec.key
            local originY = spec.groundOrigin and math.floor(spec.height * spec.groundOrigin + 0.5)
                or spec.height - (spec.hover and 1 or 2)
            local originX = math.floor(width / 2)
            local angle = spec.atlasAngle or 0
            -- Preserve the anchor when rotating a prop.
            -- Symmetric padding keeps the original ground pivot on a whole pixel.
            local padX, padY = 0, 0
            if angle ~= 0 then
                local sine = math.abs(math.sin(angle))
                padX = math.ceil(math.max(originY, spec.height - originY) * sine) + 1
                padY = math.ceil(math.max(originX, width - originX) * sine) + 1
            end
            local px, py = reserve(key, width + 2 * padX, spec.height + 2 * padY,
                originX + padX, originY + padY)
            sprites[key].stele = spec.stele
            sprites[key].shadowAngle = spec.shadowAngle
            sprites[key].contactWidth = width
            local sx, sy = width / cropWidth, spec.height / cropHeight
            love.graphics.draw(texture, crop, px + padX + originX, py + padY + originY,
                angle, sx, sy, originX / sx, originY / sy)
            crop:release()
            local nextSpec = SmallProps.sprites[index + 1]
            if spec.stele and nextSpec and nextSpec.path == spec.path then
                previous = {texture = texture, crop = {cropX, cropY, cropWidth, cropHeight}}
            else
                texture:release()
            end
        end
    end
    love.graphics.setShader()
    local px, py = reserve("detail/contact", 32, 10, 16, 5)
    love.graphics.setColor(0.12, 0.16, 0.06, 0.24)
    love.graphics.ellipse("fill", px + 16, py + 5, 15, 4, 24)
    px, py = reserve("detail/hover-shadow", 32, 14, 16, 7)
    -- Bake a feathered black oval once, using alpha alone for the falloff.
    for ring = 8, 1, -1 do
        local radius = ring / 8
        love.graphics.setColor(0, 0, 0, 0.36 * (1 - radius * radius))
        love.graphics.ellipse("fill", px + 16, py + 7, 15 * radius, 6 * radius, 32)
    end
    love.graphics.setColor(1, 1, 1, 1)

    love.graphics.setCanvas()
    love.graphics.pop()
    return atlas, sprites
end

return Assets

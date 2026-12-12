local Config = require("src.world.config")

local Assets = {}
local root = "assets/terrains/"
local cactusPlacement = {
    {"mature-wide", 186, 405, 112},
    {"mature-tall", 142, 342, 96},
    {"medium-bloom", 147.5, 343, 82},
    {"young-double-flower", 90, 284, 65},
    {"young-single-flower", 58, 255, 62},
}

function Assets.load()
    local atlasWidth, atlasHeight = 2048, 2048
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

    local function add(path, originX, originY, heightHint)
        local texture = image(path)
        local width, height = texture:getDimensions()
        local px, py = reserve(path, width, height, originX, originY, heightHint)
        love.graphics.draw(texture, px, py)
    end

    local function addTree(name, originX)
        local path = "trees/" .. name .. "-tree"
        local texture = image(path)
        local scale = 0.22
        local width, height = texture:getDimensions()
        local px, py = reserve(path, math.ceil(width * scale), math.ceil(height * scale),
            originX * scale, 677 * scale)
        texture:setFilter("linear", "linear")
        love.graphics.draw(texture, px, py, 0, scale, scale)
        texture:release()
        return sprites[path]
    end

    local straightAlpha = love.graphics.newShader([[
        vec4 effect(vec4 color, Image texture, vec2 uv, vec2 position)
        {
            vec4 pixel = Texel(texture, uv);
            return vec4(pixel.rgb / max(pixel.a, 0.0001), pixel.a);
        }
    ]])

    local rimShader = love.graphics.newShader([[
        extern vec2 tileOrigin;
        extern vec2 halfTile;
        extern vec2 exposed;
        extern vec3 rimColor;

        vec4 effect(vec4 color, Image texture, vec2 uv, vec2 position)
        {
            vec4 pixel = Texel(texture, uv);
            vec2 tile = position - tileOrigin;
            float edge = tile.y - abs(tile.x) * halfTile.y / halfTile.x;
            float width = tile.x < 0.0 ? exposed.x : exposed.y;
            float band = (1.0 - smoothstep(2.6, 4.4, edge)) * width;
            float outline = (1.0 - smoothstep(0.7, 1.6, edge)) * width;
            pixel.rgb = mix(pixel.rgb, rimColor, band * 0.64);
            pixel.rgb = mix(pixel.rgb, rimColor * 0.60, outline * 0.60);
            return pixel * color;
        }
    ]])
    rimShader:send("halfTile", {Config.tileWidth / 2, Config.tileHeight / 2})

    -- Variants 1–3 use the baked PNGs. Higher groups repeat those
    -- textures with a shadow from a west cliff, north cliff, or tree.
    local function grassTexture(index)
        local variant = (index - 1) % 3 + 1
        local shade = math.floor((index - 1) / 3)
        local name = ("land/grass-%02d"):format(variant)
        if shade == 0 then return image(name) end

        local data = love.image.newImageData(root .. name .. ".png")
        local halfWidth, halfHeight = data:getWidth() / 2, data:getHeight() / 2
        local westShadow = shade % 2 == 1
        local northShadow = math.floor(shade / 2) % 2 == 1
        local treeShadow = shade >= 4

        local function cliffLight(distance)
            return 1 - 0.23 * math.exp(-math.max(0, distance) / 5.5)
        end

        data:mapPixel(function(x, y, r, g, b, alpha)
            if alpha == 0 then return r, g, b, alpha end
            local dx, dy = x + 0.5 - halfWidth, y + 0.5 - halfHeight
            local diagonal = dx * halfHeight / halfWidth
            local light = 1
            if westShadow then light = light * cliffLight(halfHeight + dy + diagonal) end
            if northShadow then light = light * cliffLight(halfHeight + dy - diagonal) end
            if treeShadow then
                local distance = ((dx - 6) / 24)^2 + ((dy - 3) / 9)^2
                local core = math.max(0, math.min(1, (1 - distance) * 6))
                light = light * (1 - 0.25 * math.exp(-distance * 1.4) - 0.08 * core)
            end
            return r * light, g * light, b * light, alpha
        end)
        local texture = love.graphics.newImage(data)
        data:release()
        return texture
    end

    local function addGround(material, variant)
        local name = ("land/%s-%02d"):format(material, variant)
        local texture = material == "grass" and grassTexture(variant) or image(name)
        local width, height = texture:getDimensions()
        local px, py = reserve(name, width, height)
        love.graphics.draw(texture, px, py)

        local tint = material == "grass" and {0.22, 0.43, 0.35} or {0.53, 0.34, 0.18}
        rimShader:send("rimColor", tint)
        love.graphics.setShader(rimShader)
        for mask = 1, 3 do
            px, py = reserve(name .. "-rim-" .. mask, width, height)
            rimShader:send("tileOrigin", {px + width / 2, py})
            rimShader:send("exposed", {mask % 2, math.floor(mask / 2)})
            love.graphics.draw(texture, px, py)
        end
        love.graphics.setShader()
        texture:release()
    end

    local function addWalls(material, side)
        local path = "cliffs/" .. material .. "-" .. side
        local cap = image(path)
        local soil = image(path .. "-soil")
        local base = image("cliffs/base-" .. side)
        local width, height = cap:getDimensions()
        local step = Config.elevationStep
        assert(width == Config.tileWidth and height == Config.tileHeight + step,
            "Cliff image size does not match terrain dimensions")

        for drop = 1, Config.maxElevation do
            local wallHeight = height + (drop - 1) * step
            local wall = love.graphics.newCanvas(width, wallHeight, {dpiscale = 1})
            love.graphics.setCanvas(wall)
            love.graphics.clear(0, 0, 0, 0)
            love.graphics.setBlendMode("alpha")
            for layer = drop - 1, 0, -1 do
                love.graphics.draw(layer == 0 and cap or soil, 0, layer * step)
                if layer == drop - 1 then
                    love.graphics.draw(base, 0, layer * step)
                end
            end

            local px, py = reserve(path .. "-" .. drop, width, wallHeight)
            love.graphics.setCanvas(atlas)
            love.graphics.setBlendMode("replace", "premultiplied")
            love.graphics.setShader(straightAlpha)
            love.graphics.draw(wall, px, py)
            love.graphics.setShader()
            wall:release()
        end
        love.graphics.setBlendMode("replace")
    end

    love.graphics.push("all")
    love.graphics.setCanvas(atlas)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.setBlendMode("replace")
    love.graphics.setColor(1, 1, 1, 1)
    for _, material in ipairs({"grass", "sand"}) do
        local variantCount = material == "grass" and 24 or 3
        for variant = 1, variantCount do addGround(material, variant) end
        addWalls(material, "left")
        addWalls(material, "right")
        for mask = 1, 15 do add(("water/%s-shore-%02d"):format(material, mask)) end
    end
    add("water/open-01")
    add("water/open-02")
    for _, cactus in ipairs(cactusPlacement) do
        add("cactus/" .. cactus[1], cactus[2], cactus[3], cactus[4])
    end
    local pinkTree = addTree("pink", 364)
    local greenTree = addTree("green", 360)
    -- Keep the generator's tree IDs so existing worlds keep their tree positions.
    sprites["trees/tree-small"] = pinkTree
    sprites["trees/tree-medium"] = greenTree
    sprites["trees/tree-tall"] = greenTree
    rimShader:release()
    straightAlpha:release()
    love.graphics.setCanvas()
    love.graphics.pop()
    return atlas, sprites
end

return Assets
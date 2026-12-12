local Config = require("src.world.config")
local Terrain = require("src.world.terrain")

local Water = {}
Water.__index = Water
Water.surfaceLift = math.floor(Config.elevationStep / 2)

local g = love.graphics
local root = "assets/terrains/water/"
local width, height = Config.tileWidth, Config.tileHeight
local sourceStep, bedStep, firstDepth = 14, 30, 0
local levels = {"shallow", "middle", "deep"}
local clarity = {1, 0.61, 0.22}

local surfaceSource = [[
    extern Image lakebed;
    extern Image caustics;
    extern vec2 canvasSize;
    extern vec2 worldOrigin;
    extern float phase;

    vec4 effect(vec4 tint, Image surface, vec2 uv, vec2 screen) {
        vec4 water = Texel(surface, uv);
        if (water.a == 0.0) discard;

        vec4 bed = Texel(lakebed, screen / canvasSize);
        float depth = clamp((1.0 - tint.r) / 0.78, 0.0, 1.0);
        vec3 haze = mix(vec3(0.48, 0.64, 0.60), vec3(0.20, 0.48, 0.50), depth);
        vec3 color = mix(bed.rgb + haze * (1.0 - bed.a), haze, 0.08 + 0.25 * depth);

        vec2 world = screen - worldOrigin;
        vec2 lightUV = world / vec2(320.0, 180.0) + phase * vec2(3.0, -2.0);
        float light = Texel(caustics, lightUV).r;
        color = mix(color, vec3(0.94, 1.0, 1.0), light * mix(0.08, 0.03, depth));
        return vec4(color, water.a * tint.a);
    }
]]

-- Apply the palette once when building the atlas. Keep the PNG edge detail.
local palette = {
    shallow = {top = {128, 163, 154}, wall = {94, 148, 146}},
    middle = {top = {103, 154, 149}, wall = {79, 137, 138}},
    deep = {top = {63, 132, 135}, wall = {58, 117, 122}},
}

local function loadTop(name, level, variant)
    local data = love.image.newImageData(root .. name .. ".png")
    local _, base = data:getPixel(width / 2, height / 2)
    local rgb = palette[level].top
    data:mapPixel(function(x, y, r, green, b, alpha)
        if alpha == 0 then return 0, 0, 0, 0 end
        local detail = (green - base) * 1.35 + (variant - 1) / 255
        return rgb[1] / 255 + detail, rgb[2] / 255 + detail, rgb[3] / 255 + detail, alpha
    end)
    local image = g.newImage(data)
    data:release()
    return image
end

-- Enlarge the vertical part of each face without stretching its diagonal edge.
local function loadWall(name, side, level)
    local source = love.image.newImageData(root .. name .. ".png")
    assert(source:getWidth() == width and source:getHeight() == height + sourceStep,
        "Unexpected lakebed wall size: " .. name)

    local face = love.image.newImageData(width, height + bedStep)
    local firstX = side == "left" and 0 or width / 2
    local lastX = firstX + width / 2 - 1
    local rgb = palette[level].wall
    local shade = side == "left" and 1 or 0.94

    for x = firstX, lastX do
        local edge = height / 2 + math.ceil(math.min(x, width - 1 - x) / 2)
        for y = 0, bedStep - 1 do
            local sourceY = edge + math.floor(y * sourceStep / bedStep)
            local _, _, _, alpha = source:getPixel(x, sourceY)
            local light = shade * (1 - 0.035 * y / bedStep) / 255
            face:setPixel(x, edge + y, rgb[1] * light, rgb[2] * light, rgb[3] * light, alpha)
        end
    end

    local image = g.newImage(face)
    source:release()
    face:release()
    return image
end

local function loadAtlas()
    local columns, rows = 8, 6
    local strideX, strideY = width + 2, height + bedStep + 2
    local atlasWidth, atlasHeight = columns * strideX, rows * strideY
    local atlas = g.newCanvas(atlasWidth, atlasHeight, {dpiscale = 1})
    atlas:setFilter("nearest", "nearest")
    local quads, index = {}, 0

    local function add(name, image)
        image = image or g.newImage(root .. name .. ".png")
        local w, h = image:getDimensions()
        assert(w == width and h <= height + bedStep, "Unexpected water sprite size: " .. name)
        local x = (index % columns) * strideX + 1
        local y = math.floor(index / columns) * strideY + 1
        quads[name] = g.newQuad(x, y, w, h, atlasWidth, atlasHeight)
        g.draw(image, x, y)
        index = index + 1
    end

    g.push("all")
    g.setCanvas(atlas)
    g.origin()
    g.setShader()
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("replace")
    g.clear(0, 0, 0, 0)
    add("open-01")
    for _, level in ipairs(levels) do
        local prefix = "bed/" .. level .. "-"
        for variant = 1, 2 do
            local name = prefix .. "top-0" .. variant
            add(name, loadTop(name, level, variant))
        end
        for _, side in ipairs({"left", "right"}) do
            local name = prefix .. side
            add(name, loadWall(name, side, level))
        end
    end
    for _, bank in ipairs({"grass", "sand"}) do
        for mask = 1, 15 do
            add(("surface/%s-shore-%02d"):format(bank, mask))
        end
    end
    g.pop()
    return atlas, quads
end

function Water.new()
    local atlas, quads = loadAtlas()
    local caustics = g.newImage(root .. "lighting/caustics-mask.png")
    caustics:setFilter("linear", "linear")
    caustics:setWrap("repeat", "repeat")
    local shader = g.newShader(surfaceSource)
    shader:send("caustics", caustics)
    return setmetatable({
        quads = quads,
        bed = g.newSpriteBatch(atlas, 2048),
        surface = g.newSpriteBatch(atlas, 1024),
        shore = g.newSpriteBatch(atlas, 1024),
        shader = shader,
    }, Water)
end

function Water:begin(chunks)
    self.chunks = chunks
    self.depths = {}
    self.bed:clear()
    self.surface:clear()
    self.shore:clear()
    self.bedDirty = true
end

function Water:depthAt(x, y)
    local tile = self.chunks:get(x, y)
    if not tile or tile.material ~= "water" then return end

    local id = x .. "," .. y
    local cached = self.depths[id]
    if cached then return cached end

    local mask, bank = Terrain.shore(self.chunks, x, y)
    local level = mask ~= 0 and 1 or 2
    if mask == 0 and tile.variant == 2 then
        level = 3
        for _, edge in ipairs(Terrain.edges) do
            if Terrain.shore(self.chunks, x + edge.x, y + edge.y) ~= 0 then
                level = 2
                break
            end
        end
    end
    local depth = {level = level, mask = mask, bank = bank}
    self.depths[id] = depth
    return depth
end

local function add(batch, quad, x, y)
    batch:add(quad, x, y, 0, 1, 1, width / 2, height / 2)
end

function Water:addCell(cell)
    local x, y = cell.x, cell.y
    local depth = self:depthAt(x, y)
    local level = depth.level
    local sx, sy = cell.sx, cell.sy
    local bedY = sy + firstDepth + (level - 1) * bedStep

    local function addWall(side, neighbor)
        for layer = level, neighbor.level - 1 do
            local name = "bed/" .. levels[layer] .. "-" .. side
            add(self.bed, self.quads[name], sx, bedY + (layer - level) * bedStep)
        end
    end

    local south, east = self:depthAt(x, y + 1), self:depthAt(x + 1, y)
    if south then addWall("left", south) end
    if east then addWall("right", east) end

    local variant = (x + y * 3) % 2 + 1
    local top = ("bed/%s-top-%02d"):format(levels[level], variant)
    add(self.bed, self.quads[top], sx, bedY)

    self.surface:setColor(clarity[level], 1, 1, 1)
    add(self.surface, self.quads["open-01"], sx, sy - Water.surfaceLift)
    if depth.mask ~= 0 then
        local shore = ("surface/%s-shore-%02d"):format(depth.bank, depth.mask)
        add(self.shore, self.quads[shore], sx, sy - Water.surfaceLift)
    end
end

function Water:draw()
    if self.surface:getCount() == 0 then return end

    local target = g.getCanvas()
    local w, h = g.getDimensions()
    if target then w, h = target:getDimensions() end
    local ox, oy = g.transformPoint(0, 0)
    if not self.canvas or self.canvas:getWidth() ~= w or self.canvas:getHeight() ~= h then
        self.canvas = g.newCanvas(w, h, {dpiscale = 1})
        self.canvas:setFilter("nearest", "nearest")
        self.shader:send("lakebed", self.canvas)
        self.shader:send("canvasSize", {w, h})
        self.bedDirty = true
    end

    g.push("all")
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("alpha")
    if self.bedDirty or ox ~= self.ox or oy ~= self.oy then
        g.setCanvas(self.canvas)
        g.clear(0, 0, 0, 0)
        g.draw(self.bed)
        g.setCanvas(target)
        self.ox, self.oy, self.bedDirty = ox, oy, false
    end

    self.shader:send("worldOrigin", {ox, oy})
    self.shader:send("phase", (love.timer.getTime() * 1.5 % 256) / 256)
    g.setShader(self.shader)
    g.draw(self.surface)
    g.setShader()
    g.setColor(0.60, 0.81, 0.76, 0.60)
    g.draw(self.shore)
    g.pop()
end

return Water
local Config = require("src.world.config")
local Terrain = require("src.world.terrain")

local Water = {}
Water.__index = Water

local g = love.graphics
local root = "assets/terrains/water/"
local width, height = Config.tileWidth, Config.tileHeight
local sourceStep, bedStep, firstDepth = 14, 30, 8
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
        float clear = tint.r;
        vec3 haze = mix(vec3(0.25, 0.48, 0.53), vec3(0.52, 0.62, 0.59), clear);
        vec3 color = haze * (1.0 - bed.a) + mix(bed.rgb, haze * bed.a, 0.23 - 0.12 * clear);

        vec2 world = screen - worldOrigin;
        vec2 lightUV = world / vec2(288.0, 156.0) + phase * vec2(3.0, -2.0);
        float light = Texel(caustics, lightUV).r;
        float visibility = smoothstep(0.22, 1.0, clear);
        color = mix(color, vec3(0.73, 0.88, 0.77), light * visibility * bed.a * 0.18);
        return vec4(color, water.a * tint.a);
    }
]]

-- Enlarge the vertical part of each face without stretching its diagonal edge.
local function loadWall(name, side)
    local source = love.image.newImageData(root .. name .. ".png")
    assert(source:getWidth() == width and source:getHeight() == height + sourceStep,
        "Unexpected lakebed wall size: " .. name)

    local face = love.image.newImageData(width, height + bedStep)
    local firstX = side == "left" and 0 or width / 2
    local lastX = firstX + width / 2 - 1
    local shade = side == "left" and 0.94 or 0.80

    for x = firstX, lastX do
        local edge = height / 2 + math.ceil(math.min(x, width - 1 - x) / 2)
        for y = 0, bedStep - 1 do
            local sourceY = edge + math.floor(y * sourceStep / bedStep)
            local r, green, b, a = source:getPixel(x, sourceY)
            face:setPixel(x, edge + y, r * shade, green * shade, b * shade, a)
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

    local function add(name, side)
        local image = side and loadWall(name, side) or g.newImage(root .. name .. ".png")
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
        add(prefix .. "top-01")
        add(prefix .. "top-02")
        add(prefix .. "left", "left")
        add(prefix .. "right", "right")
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
    add(self.surface, self.quads["open-01"], sx, sy)
    if depth.mask ~= 0 then
        local shore = ("surface/%s-shore-%02d"):format(depth.bank, depth.mask)
        add(self.shore, self.quads[shore], sx, sy)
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
    self.shader:send("phase", (love.timer.getTime() % 256) / 256)
    g.setShader(self.shader)
    g.draw(self.surface)
    g.setShader()
    g.draw(self.shore)
    g.pop()
end

return Water
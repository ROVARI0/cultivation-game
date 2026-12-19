local Config = require("src.world.config")
local g = love.graphics
local hw, hh = Config.tileWidth / 2, Config.tileHeight / 2
local rise = Config.elevationStep
local Shadow = {}
Shadow.__index = Shadow

-- Project the current pose onto a common ground plane. Each tile draws its
-- own part at its real elevation.
local source = [[
    extern vec2 halfTile;
    extern vec2 root;
    extern vec2 footUV;
    extern vec2 units;
    extern vec4 bounds;
    extern vec2 lateralAxis;
    extern vec2 heightAxis;
    extern float gap;

    float mask(Image strip, vec2 uv) {
        if (any(lessThan(uv, bounds.xy)) || any(greaterThan(uv, bounds.zw))) return 0.0;
        return Texel(strip, uv).a;
    }

    // Two staggered rings avoid the repeating square edges of a sparse box filter.
    float silhouette(Image strip, vec2 uv, vec2 r) {
        vec2 x = vec2(r.x, 0.0);
        vec2 y = vec2(0.0, r.y);
        vec2 a = 0.7071 * (x + y);
        vec2 b = 0.7071 * (x - y);
        float inner = mask(strip, uv+x) + mask(strip, uv-x)
                    + mask(strip, uv+y) + mask(strip, uv-y)
                    + mask(strip, uv+a) + mask(strip, uv-a)
                    + mask(strip, uv+b) + mask(strip, uv-b);
        vec2 m = 1.75*x + 0.725*y;
        vec2 n = 1.75*x - 0.725*y;
        vec2 p = 0.725*x + 1.75*y;
        vec2 q = 0.725*x - 1.75*y;
        float outer = mask(strip, uv+m) + mask(strip, uv-m)
                    + mask(strip, uv+n) + mask(strip, uv-n)
                    + mask(strip, uv+p) + mask(strip, uv-p)
                    + mask(strip, uv+q) + mask(strip, uv-q);
        return (4.0 * mask(strip, uv) + 2.0 * inner + outer) / 28.0;
    }

    vec4 effect(vec4 tint, Image strip, vec2 uv, vec2 screen) {
        vec2 tile = uv * 2.0 - 1.0;
        vec2 grid = vec2(tile.y + tile.x, tile.y - tile.x);
        if (any(lessThan(grid, vec2(-1.0))) || any(greaterThanEqual(grid, vec2(1.0)))) discard;
        vec2 d = tile * halfTile - root;
        float side = dot(d, lateralAxis);
        float height = dot(d, heightAxis);
        if (abs(side) > 46.0 || height > 83.0 || height < -14.0) discard;

        // Keep the weight under the soles independent of stride and facing.
        vec2 feet = d - vec2(0.0, 0.7);
        float core = 1.0 - smoothstep(0.15, 1.0, length(feet / vec2(9.2, 3.7)));
        float ambient = 1.0 - smoothstep(0.0, 1.0, length(feet / vec2(15.5, 6.6)));
        float contact = 0.31 * core * exp(-gap * 0.29)
                      + 0.19 * ambient * exp(-gap * 0.115);

        float altitude = 1.0 - exp(-gap / 46.0);
        float distanceFade = smoothstep(0.0, 72.0, height);
        vec2 radius = vec2(0.46, 0.55) + vec2(0.28, 0.32) * distanceFade
                    + vec2(1.85, 2.35) * altitude;
        vec2 sourceUV = footUV + vec2(side, -height) * units;
        float coverage = silhouette(strip, sourceUV, units * radius);
        float opacity = mix(0.84, 0.37, altitude) * (1.0 - 0.06 * distanceFade);
        float projected = smoothstep(0.12, 0.72, coverage) * opacity;
        float alpha = projected + contact * (1.0 - projected);
        return vec4(tint.rgb, tint.a * alpha);
    }
]]

function Shadow.new(dx, dy, width, tilt)
    local shader = g.newShader(source)
    local sx, sy = dx * 0.78, dy * 0.78
    local det = width * sy - tilt * sx
    shader:send("halfTile", {hw, hh})
    shader:send("lateralAxis", {sy / det, -sx / det})
    shader:send("heightAxis", {-tilt / det, width / det})
    return setmetatable({
        shader = shader, receivers = {}, root = {},
        dx = sx, dy = sy, width = width, tilt = tilt,
    }, Shadow)
end

function Shadow:setPose(clip, frame)
    if self.clip == clip and self.frame == frame then return end
    local x, y, w, h = clip.frames[frame]:getViewport()
    local sw, sh = clip.image:getDimensions()
    self.clip, self.frame = clip, frame
    self.scaleX, self.scaleY = 2 * hw / sw, 2 * hh / sh
    self.shader:send("footUV", {(x + clip.footX) / sw, (y + clip.footY) / sh})
    self.shader:send("units", {1 / (sw * clip.scale), 1 / (sh * clip.scale)})
    self.shader:send("bounds", {(x + 0.5) / sw, (y + 0.5) / sh,
        (x + w - 0.5) / sw, (y + h - 0.5) / sh})
end

function Shadow:prepare(player, nearby, changes, drawn)
    self:setPose(player.animationFrame())

    -- Cull in grid coordinates. The projected silhouette is much narrower
    -- along one tile axis than its screen-aligned bounding rectangle.
    local center = 34.5
    local dx, dy = self.dx / hw, self.dy / hh
    local wx, wy = self.width / hw, self.tilt / hh
    local cx = player.gridX + (dy + dx) * center / 2
    local cy = player.gridY + (dy - dx) * center / 2
    local rx = 0.5 + (math.abs(dy + dx) * 48.5 + math.abs(wy + wx) * 46) / 2
    local ry = 0.5 + (math.abs(dy - dx) * 48.5 + math.abs(wy - wx) * 46) / 2
    local receivers = self.receivers
    for id in pairs(receivers) do receivers[id] = nil end
    for _, cell in ipairs(nearby) do
        local gap = player.elevation - cell.z
        if gap >= -0.0001 and gap <= 3.5 and math.abs(cell.x - cx) <= rx
            and math.abs(cell.y - cy) <= ry then
            receivers[cell.id] = true
            if not drawn[cell.id] then
                changes[#changes + 1] = cell
                drawn[cell.id] = true
            end
        end
    end
end

function Shadow:draw(cell, player, squash, alpha)
    if not self.receivers[cell.id] or alpha <= 0 then return end
    self.root[1] = player.x - cell.sx
    self.root[2] = (player.gridX + player.gridY - cell.x - cell.y) * hh
    self.shader:send("root", self.root)
    self.shader:send("gap", math.max(0, (player.elevation - cell.z) * rise))
    g.setShader(self.shader)
    g.setColor(0.047, 0.375, 0.318, alpha)
    g.draw(self.clip.image, cell.sx - hw, cell.sy + squash - hh, 0, self.scaleX, self.scaleY)
end

return Shadow

local Sprite = {}
local sharpenShader
local SHARPEN_SOURCE = [[
    vec4 premultipliedSample(Image sheet, vec2 uv)
    {
        vec4 sampleColor = Texel(sheet, uv);
        return vec4(sampleColor.rgb * sampleColor.a, sampleColor.a);
    }

    vec4 effect(vec4 tint, Image sheet, vec2 uv, vec2 screenPosition)
    {
        vec2 dx = dFdx(uv);
        vec2 dy = dFdy(uv);
        // Each display pixel spans roughly four source pixels per axis.
        // Average the covered area in premultiplied color to smooth the silhouette.
        vec4 average = vec4(0.0);
        for (int y = 0; y < 4; ++y) {
            for (int x = 0; x < 4; ++x) {
                vec2 offset = (vec2(float(x), float(y)) - 1.5) * 0.25;
                average += premultipliedSample(sheet, uv + dx * offset.x + dy * offset.y);
            }
        }
        average *= 0.0625;
        vec3 color = average.rgb / max(average.a, 0.0001);

        // Sharpen only opaque interior pixels. Keep alpha equal to area coverage.
        vec4 around = (
            premultipliedSample(sheet, uv - dx) +
            premultipliedSample(sheet, uv + dx) +
            premultipliedSample(sheet, uv - dy) +
            premultipliedSample(sheet, uv + dy)
        ) * 0.25;
        float interior = smoothstep(0.95, 1.0, min(average.a, around.a));
        vec3 neighbors = around.rgb / max(around.a, 0.0001);
        color += (color - neighbors) * (0.30 * interior);
        return vec4(clamp(color, 0.0, 1.0), average.a) * tint;
    }
]]

function Sprite.draw(actor)
    if not sharpenShader then
        sharpenShader = love.graphics.newShader(SHARPEN_SOURCE)
    end
    local clip, frame = actor.animationFrame()
    love.graphics.setColor(1, 1, 1, 1)
    local previousShader = love.graphics.getShader()
    love.graphics.setShader(sharpenShader)
    love.graphics.draw(
        clip.image, clip.frames[frame],
        actor.x, actor.y, 0,
        clip.scale, clip.scale, clip.footX, clip.footY
    )
    love.graphics.setShader(previousShader)
end

return Sprite

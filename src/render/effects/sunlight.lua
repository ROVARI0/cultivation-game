local Paths = require("src.config.assets")
-- World-space silhouettes. Canopies share one max-coverage layer so that
-- overlapping trees stay emerald and never accumulate into black patches.
local g=love.graphics
local Sun={}
Sun.__index=Sun
-- Red stores shadow coverage. Blue stores small fallen petals on selected canopies.
local silhouette=[[
    vec4 effect(vec4 tint, Image tex, vec2 uv, vec2 pixel) {
        return vec4(Texel(tex,uv).a*.79,0.,0.,1.);
    }
]]
local shade=[[
    vec4 effect(vec4 tint, Image layer, vec2 uv, vec2 px) {
        vec3 mask = Texel(layer,uv).rgb;
        float k=mask.r;
        vec3 color=mix(vec3(.18,.45,.26),vec3(.031,.332,.337),smoothstep(.20,.80,k));
        float petal = mask.b;
        return vec4(mix(color,vec3(1.0,.68,.72),petal),max(petal,k*.94));
    }
]]
function Sun.new()
    local masks={}
    for _,name in ipairs({"pine","gold","green","red"}) do
        masks[name]=g.newImage(Paths.shadows..name.."-canopy.png")
        masks[name]:setFilter("nearest","nearest")
    end
    return setmetatable({masks=masks,
        base=g.newImage(Paths.shadows .. "understory.png"),
        silhouette=g.newShader(silhouette),shade=g.newShader(shade)},Sun)
end

function Sun:draw(renderer)
    local w,h=g.getCanvas():getDimensions()
    if not self.layer or self.layer:getWidth()~=w or self.layer:getHeight()~=h then
        self.layer=g.newCanvas(w,h,{dpiscale=1})
    end
    local l,t=g.inverseTransformPoint(0,0)
    g.push("all")
    g.setCanvas(self.layer)
    g.clear(0,0,0,0)
    g.setBlendMode("lighten","premultiplied")
    g.setShader()
    for _,c in ipairs(renderer.trees) do
        local x,y=c.sx,c.sy
        if x>l-100 and x<l+w+190 and y>t-110 and y<t+h+80 then
            
            local flecks = (c.x*31+c.y*13)%4==0 and 1 or 0
            g.setColor(1,1,flecks,1)
            g.draw(self.masks[c.tile.tree],x-33,y+7,0,1,1,128,72)
        end
    end

    g.setColor(1,1,1,1)
    for _,c in ipairs(renderer.details) do
        local d=c.tile.detail
        local x,y=c.sx+d.dx,c.sy+d.dy
        if x>l-80 and x<l+w+150 and y>t-90 and y<t+h+60 then
            local s=renderer.sprites["detail/"..d.key]
            local lift=c.hoverLift or 0
            if d.plant or d.solid or d.key=="mushrooms" or s.shadowAngle then
                -- A broken patch of shade follows the actual footprint.
                local width = s.contactWidth
                local strength = d.plant and .48 or .92
                g.setShader()
                g.setColor(strength,strength,strength,1)
                g.draw(self.base,x-2,y+(s.shadowAngle and -12 or (d.solid and -3 or -1)),s.shadowAngle or 0,width/105,
                    math.min(1.22,width/(d.plant and 142 or 88)),56,17)
                g.setColor(1,1,1,1)
            else
                g.setShader(self.silhouette)
                -- Shear the local height axis toward screen lower left.
                g.draw(renderer.atlas,s.quad,x-lift,y+.43*lift,0,.78,-.43,s.originX,s.originY,1.26,-.72)
            end
        end
    end
    g.pop()
    g.push("all")
    g.origin()
    g.setShader(self.shade)
    g.draw(self.layer)
    g.pop()
end
return Sun

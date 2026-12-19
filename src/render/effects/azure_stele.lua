local Paths = require("src.config.assets")
local Azure = {}
Azure.__index = Azure
local g = love.graphics
local sin, cos, tau = math.sin, math.cos, math.pi*2
local path = Paths.steles .. "azure/"

local function fragment(side, duration, lift, drift, tilt, size)
    local image = g.newImage(path.."floating-stone-"..side..".png", {mipmaps=true})
    image:setFilter("nearest","nearest")
    image:setMipmapFilter("nearest")
    local w,h = image:getDimensions()
    return {image=image, ox=w/2, oy=h/2, scale=size/h,
        speed=tau/duration, lift=lift, drift=drift, tilt=math.rad(tilt)}
end

function Azure.new()
    return setmetatable({
        left=fragment("left",3.2,4,0.7,3,11),
        right=fragment("right",3.8,3,0.5,2,10),
    }, Azure)
end

local function drawOne(stone, x, ground, height, side, t, phase, alpha, foreground)
    local angle = t*stone.speed+phase
    local bob = sin(angle)
    local cx = x + stone.drift*cos(angle)
    local cy = ground-height-stone.lift*bob
    if not foreground then
        g.setColor(0.10,0.08,0.17,(0.23-0.045*bob)*alpha)
        g.ellipse("fill",x,ground,5,1.65,16)
    end
    g.setColor(1,1,1,alpha)
    g.draw(stone.image,cx,cy,stone.tilt*sin(angle+0.7),stone.scale,stone.scale,stone.ox,stone.oy)
    -- Two small rising glints on the outside of each shard.
    for i=0,1 do
        local age=(t/2.4+phase/tau+i*0.5)%1
        g.setColor(0.45,1,1,0.72*alpha*sin(math.pi*age))
        g.circle("fill",cx+side*(4+2*sin(age*5+phase)),cy-2-16*age,1.25-age*0.55,8)
    end
    g.setColor(1,1,1,1)
end

function Azure:draw(renderer,c,foreground)
    local state=renderer.treeFades[c.id]
    local alpha=state and state.alpha or 1
    local height=c.fadeSprite.originY
    local reach=c.fadeSprite.contactWidth*0.56
    local turn=c.tile.detail.turn
    local phase=c.azurePhase
    local y=c.sy+1
    drawOne(self.left,c.sx-reach,y+turn*2,height*0.37,-1,self.time,phase,alpha,foreground)
    drawOne(self.right,c.sx+reach,y-turn*2,height*0.33,1,self.time,phase+math.rad(140),alpha,foreground)
end

return Azure

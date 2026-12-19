local Paths = require("src.config.assets")
local g = love.graphics
local FX = {}
local SPARKLE_SPEED = require("src.config.realm").sparkleSpeed

function FX.load()
    FX.pot = g.newImage(Paths.cauldron, {mipmaps=true})
    FX.pot:setMipmapFilter("linear")
end

function FX.shadow(x,y,size,opacity)
    for i=10,1,-1 do
        g.setColor(.002,.003,.016,opacity*.13)
        g.ellipse("fill",x,y,size*i/10,size*.28*i/10)
    end
end

function FX.cauldron(x,y,t,opacity)
    local bottom=y-18-5*math.sin(t*2)
    local w,h=FX.pot:getDimensions()
    g.setColor(1,1,1,opacity)
    g.draw(FX.pot,x,bottom,0,126/h,126/h,w/2,h)
    g.setBlendMode("add")
    for i=1,38 do
        local seed=(i*.618034)%1
        local age=(t*SPARKLE_SPEED*(.62+.35*seed)+i*.27183)%1
        local side=i%2==0 and 1 or -1
        local start=4+32*((i*.723)%1)
        local dx=start+(47+16*seed-start)*math.sin(age*1.65)+4*math.sin(i+age*9)
        local px=math.floor(x+side*dx)
        local py=math.floor(bottom-6-start*.82-age*(55+48*seed))
        local a=opacity*math.sin(age*math.pi)^.6
        local size=math.ceil((1-age)*(3+i%3)+.35)
        g.setColor(.02,.26,1,.17*a)
        g.rectangle("fill",px-2,py-2,size+4,size+5)
        g.setColor(.14,.45+seed*.5,1,a)
        g.rectangle("fill",px,py,size,size+1)
    end
    g.setBlendMode("alpha")
end
return FX

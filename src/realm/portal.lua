local Paths = require("src.config.assets")
local g = love.graphics
local Portal = {openDuration=require("src.config.realm").openDuration}
local sheets, frames = {}, {}
local size = 320

function Portal.load()
    for _, name in ipairs({"north","east","west","south"}) do
        local sprite = g.newImage(Paths.portal..name..".png")
        sprite:setFilter("nearest","nearest")
        sheets[name] = sprite
    end
    for i=0,31 do
        frames[i]=g.newQuad(i%8*size,math.floor(i/8)*size,size,size,8*size,4*size)
    end
end

function Portal.draw(gate,now)
    local t=now-gate.opened
    local open=math.min(1,t/Portal.openDuration)
    if open<=0 then return end
    local scale=.375*(1-(1-open)^3)
    local radius=(gate.sprite=="east" or gate.sprite=="west") and 76 or 112
    g.push("all")
    g.translate(gate.x,gate.y)
    g.scale(scale)
    g.setColor(1,1,1,1)
    g.draw(sheets[gate.sprite],frames[math.floor(t/.03)%32],-160,-306)
    for i=1,26 do
        local seed=(i*.618034)%1
        local p=(t*(.44+.4*seed)+i*.273)%1
        local side=i%2==0 and 1 or -1
        local x=side*(radius*(.6+.42*math.sin(math.pi*p))+seed*34)+11*math.sin(7*p+i)
        local y=-12-p*314
        local s=4+(i%3)*2
        g.setColor(.12+.28*seed,.38+.6*seed,1,open*math.sin(p*math.pi))
        g.rectangle("fill",math.floor(x),math.floor(y),s,s)
    end
    g.pop()
end
return Portal

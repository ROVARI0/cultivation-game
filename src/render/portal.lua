local g = love.graphics
local Portal = {openDuration=.10, centerHeight=(306-160)*.375}
local sheets, frames = {}, {}
local reveal
local size = 320

function Portal.load()
    for _, name in ipairs({"north","east","west","south"}) do
        local sprite = g.newImage("assets/space-realm/portal/"..name..".png")
        sprite:setFilter("nearest","nearest")
        sheets[name] = sprite
    end
    for i=0,31 do
        frames[i]=g.newQuad(i%8*size,math.floor(i/8)*size,size,size,8*size,4*size)
    end
    -- Every cell has a fixed delay, so a revealed pixel never flickers off.
    reveal = g.newShader([[
        extern vec2 viewport;
        extern float progress;
        vec4 effect(vec4 color, Image tex, vec2 uv, vec2 px) {
            float stepSize = max(6.,floor(min(viewport.x,viewport.y)/64.));
            vec2 id=floor((px-viewport*.5)/stepSize+.5);
            float dist=length(id)*stepSize/(.5*length(viewport));
            float seed=fract(52.982*fract(dot(id,vec2(.06711,.00584))));
            float arrival=dist+.14*seed;
            float age=progress*1.22-arrival;
            if (age<=0.) return vec4(0.,0.,0.,1.);
            float flash=1.-smoothstep(0.,.052,age);
            return vec4(mix(vec3(.035,.20,.52),vec3(.30,.84,1.),seed),
                        flash*(.24+.64*seed));
        }
    ]])
end

function Portal.transition(phase,alpha)
    if not phase then return end
    g.push("all")
    local w,h=g.getDimensions()
    reveal:send("progress",1-alpha)
    reveal:send("viewport",{w,h})
    g.setShader(reveal)
    g.setColor(1,1,1,1)
    g.rectangle("fill",0,0,w,h)
    g.pop()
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

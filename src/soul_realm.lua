local Terrace=require("src.terrace")
local Watch=require("src.watch")
local Camera=require("src.camera")
local Player=require("src.player")
local Input=require("src.input")
local Projection=require("src.world.projection")
local FX=require("src.render.soul_effects")
local Portal=require("src.render.portal")
local g=love.graphics
local R={time=0,alpha=0}
local cx,cy=1280,720
-- Double each playable distance from the cauldron without moving the floor origin.
local realmScale=2
local left,right=cx-(cx-28)*realmScale,cx+(cx-28)*realmScale
local north,south=cy-(cy-80)*realmScale,cy+(cy-18)*realmScale
-- Keep cloud parallax inside the sky texture's padded margins.
local skyCamera={x=cx,y=cy}
-- Screen-space approach and the opposite-facing opening. Projected
-- diagonals move twice as far horizontally as vertically in this game.
local directions={
    up={0,-1,"south"}, down={0,1,"north"},
    left={-1,0,"east"}, right={1,0,"west"},
    ["top-left"]={-2,-1,"east"}, ["top-right"]={2,-1,"west"},
    ["bottom-left"]={-2,1,"east"}, ["bottom-right"]={2,1,"west"}
}
local function clamp(v,lo,hi) return math.max(lo,math.min(v,hi)) end

local triggerRadius=28
local spawnY=cy+352
local entryOffset=314

-- Match the exit's cell timing and radial reveal with the realm's blue palette.
local entryDuration=1.15
local wave
local waveSource=[[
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
            vec3 blue=mix(vec3(.012,.052,.17),vec3(.04,.30,.86),seed);
            return vec4(mix(blue,vec3(.13,.76,1.),smoothstep(.7,1.,seed)),
                        flash*(.24+.64*seed));
        }
    ]]

local function drawEntry()
    local w,h=g.getDimensions()
    wave:send("viewport",{w,h})
    wave:send("progress",R.entry/entryDuration)
    g.setShader(wave)
    g.setColor(1,1,1,1)
    g.rectangle("fill",0,0,w,h)
    g.setShader()
end

function R.load()
    Watch.load()
    Terrace.load()
    FX.load()
    Portal.load()
    wave=g.newShader(waveSource)
end

function R.summon(chunks)
    if R.entry or R.fade or Player.dead then return end
    local dir=directions[Player.facing]
    local length=math.sqrt(dir[1]^2+dir[2]^2)
    local Terrain=require("src.world.terrain")
    for _,distance in ipairs({116,96,74,54,36}) do
        local vx,vy=distance*dir[1]/length,distance*dir[2]/length
        local x,y=Player.x+vx,Player.y+vy
        local clear
        if R.active then
            clear=x>=left+18 and x<=right-18 and y>=north+36 and y<=south
        else
            local dx,dy=Projection.toTile(vx,vy,0)
            local a,b=Terrain.walk(chunks,Player.gridX,Player.gridY,Player.elevation,dx,dy)
            clear=math.abs(a-Player.gridX-dx)+math.abs(b-Player.gridY-dy)<.001
        end
        if clear then
            R.gate={x=x,y=y,opened=R.time,sprite=dir[3]}
            if not R.active then
                R.gate.origin={x=Player.gridX,y=Player.gridY,height=Player.elevation,facing=Player.facing}
            end
            return true
        end
    end
    return false
end

local function follow(dt,dx,dy)
    local cam=R.camera
    local distance=math.sqrt((Player.x-cx)^2+(Player.y-spawnY)^2)
    R.travel=math.max(R.travel,distance)
    local k=math.min(1,R.travel/360)
    local offset=entryOffset*(1-k*k*(3-2*k))
    cam:update(dt,Player.x,Player.y-offset,dx,dy)
    cam.x=clamp(cam.x,left+192,right-192)
    cam.y=clamp(cam.y,north+100,south-162)
    -- Keep room for a portal in front of the player at the near edge.
    cam.y=math.max(cam.y,Player.y-314)
    local px,py=Terrace.project(cam,Player.x,Player.y)
    skyCamera.x=cx+(cam.x-cx)/realmScale
    skyCamera.y=cy+(cam.y-cy)/realmScale
    Watch.update(skyCamera,px,py,dt)
end

local function cross()
    R.gate=nil
    if R.active then
        local gate=R.home
        Player.load(gate.x,gate.y,{height=gate.height})
        Player.stopWalk()
        Player.facing=gate.facing
        R.active,R.home,R.camera=nil,nil,nil
        R.onReturn()
        R.fade,R.alpha=true,1
    else
        local x,y=Projection.toTile(cx,spawnY,0)
        Player.load(x,y,{height=0})
        Player.facing="up"
        R.active=true
        R.entry=0
        R.travel=0
        R.camera=Camera.new(cx,spawnY-entryOffset,1)
        Watch.reset()
        follow(0,0,0)
    end
end

-- Sweep the feet along the movement segment so running cannot skip the trigger.
function R.checkGate(x,y)
    local gate=R.gate
    if not gate or Player.dead then return false end
    local dx,dy=Player.x-x,Player.y-y
    local len=dx*dx+dy*dy
    local t=len>0 and clamp(((gate.x-x)*dx+(gate.y-y)*dy)/len,0,1) or 0
    local nearX,nearY=x+t*dx-gate.x,y+t*dy-gate.y
    if nearX*nearX+nearY*nearY>triggerRadius^2 then return false end
    if not R.active then R.home=gate.origin end
    cross()
    return true
end

-- Keep the existing acceleration, facing and animation code on a flat floor.
local REALM_WALK_MULTIPLIER = 1.25
local REALM_RUN_MULTIPLIER = 1.10

local function boundedWalk(_,x,y,_,dx,dy)
    -- Apply the realm bonus before clamping, leaving player and camera timers alone.
    local multiplier = Player.running and REALM_RUN_MULTIPLIER or REALM_WALK_MULTIPLIER
    dx,dy = dx*multiplier,dy*multiplier
    local px,py=Projection.toWorld(x+dx,y+dy,0)
    return Projection.toTile(clamp(px,left,right),clamp(py,north,south),0)
end

function R.update(dt)
    dt=math.min(dt,.1)
    R.time=R.time+dt
    if R.entry then
        R.entry=R.entry+dt
        Player.update(dt)
        follow(dt,0,0)
        if R.entry+1e-8>=entryDuration then R.entry=nil end
        return true
    end
    if R.fade then
        R.alpha=math.max(0,R.alpha-dt/1.15)
        if R.alpha<1e-8 then R.fade,R.alpha=nil,0 end
        return true
    end
    if not R.active then return false end
    local dx,dy=Input.moveDirection()
    if dx==0 and dy==0 then Player.stopWalk()
    else Player.move(nil,dx,dy,love.keyboard.isDown("lshift","rshift"),boundedWalk) end
    local x,y=Player.x,Player.y
    Player.update(dt)
    if R.checkGate(x,y) then return true end
    local vx,vy=Projection.toWorld(dx,dy,0)
    follow(dt,vx,vy)
    return true
end

function R.drawGate(camera)
    camera:attach()
    Portal.draw(R.gate,R.time)
    camera:detach()
end

function R.draw(playerZoom)
    local w,h=g.getDimensions()
    local cam,t=R.camera,R.time
    local sx,sy=w/1280,h/720
    local unit=math.min(sx,sy)
    g.push("all")
    g.clear(.012,.018,.041)
    g.setColor(1,1,1,1)
    g.push()
    g.scale(sx,sy)
    Watch.draw(skyCamera)
    Terrace.draw(cam,w,h)
    g.pop()

    local x,y,s=Terrace.project(cam,cx,cy)
    local px,py=Terrace.project(cam,Player.x,Player.y)
    local visible=s>0 and y<925 and x>-200 and x<1480
    if visible then
        FX.shadow(x*sx,y*sy,(49+3*math.sin(t*2))*s*unit,.95-.12*math.sin(t*2))
    end
    FX.shadow(px*sx,py*sy,19*playerZoom,.9)
    local function vessel()
        if not visible then return end
        local overlap=math.min(68*s-math.abs(px-x),py-y+140*s,y+36-py)
        local opacity=1-.68*clamp(overlap/24,0,1)
        g.push()
        g.translate(x*sx,y*sy)
        g.scale(unit*math.min(s,1.24))
        FX.cauldron(0,0,t,opacity)
        g.pop()
    end
    local function drawPortal()
        local gx,gy,gs=Terrace.project(cam,R.gate.x,R.gate.y)
        if gs>0 and gy<855 then
            g.push()
            g.translate(gx*sx,gy*sy)
            g.scale(unit*clamp(gs,.8,1.05))
            g.translate(-R.gate.x,-R.gate.y)
            Portal.draw(R.gate,t)
            g.pop()
        end
    end
    -- Draw the three sprites from the farthest floor contact to the nearest.
    local gate=R.gate
    if gate and gate.y<=Player.y and gate.y<cy then drawPortal() end
    if cy<=Player.y then vessel() end
    if gate and gate.y<=Player.y and gate.y>=cy then drawPortal() end
    -- Perspective affects the foot position only. Share the overworld zoom.
    g.push()
    g.translate(px*sx,py*sy)
    g.scale(playerZoom)
    g.translate(-Player.x,-Player.y)
    Player.drawBody()
    g.pop()
    if gate and gate.y>Player.y and gate.y<cy then drawPortal() end
    if Player.y<cy then vessel() end
    if gate and gate.y>Player.y and gate.y>=cy then drawPortal() end
    if R.entry then drawEntry() end
    g.pop()
end
return R
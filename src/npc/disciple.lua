local Directions = require("src.characters.directions")
local Sprite = require("src.characters.sprite")
local Animation = require("src.characters.animation")
local Paths = require("src.config.assets")
local Config = require("src.config.npc")
local Motion = require("src.config.player")
local Projection=require("src.world.projection")
local Disciple={}
Disciple.__index=Disciple
local faces={"up","right","left","down","top-left","top-right","bottom-left","bottom-right"}
local clips

function Disciple.new(group,x,y,z)
    clips=clips or Animation.load(Paths.disciple, {"idle", "walk"})
    local rng=group.rng
    local wx,wy=Projection.toWorld(x,y,z)
    local a=setmetatable({
        gridX=x, gridY=y, elevation=z, x=wx,y=wy, homeX=wx, homeY=wy,
        radius=rng:random(Config.minHomeRadius, Config.maxHomeRadius),speed=rng:random(Config.minWalkSpeed, Config.maxWalkSpeed),facing=faces[rng:random(8)],
        stride=rng:random(),timer=rng:random()*6,mode="idle",turn=2+rng:random()*3,
        cooldown=rng:random()*3,elapsed=0,blocked=0,phase=rng:random()*Motion.idleLoopTime
    },Disciple)
    a.animationFrame=function()
        local moving=a.mode=="walk" and a.blocked==0
        local clip=clips[moving and "walk" or "idle"][a.facing]
        return clip,1+math.floor((moving and a.stride or a.phase/Motion.idleLoopTime)*#clip.frames)
    end
    a.drawBody=function() Sprite.draw(a) end
    return a
end

function Disciple:pause(rng)
    local rest=rng:random()<Config.restChance
    self.mode=rest and "rest" or "idle"
    self.timer=rest and rng:random(Config.restMin, Config.restMax)
        or Config.idleMin + (Config.idleMax - Config.idleMin)*rng:random()
    self.turn=1+rng:random()*4
    self.blocked=0
end

function Disciple:update(group,player,dt)
    local rng=group.rng
    self.phase=(self.phase+dt)%Motion.idleLoopTime
    self.cooldown=self.cooldown-dt
    local dx,dy=player.x-self.x,player.y-self.y
    if self.mode=="observe" then
        self.timer=self.timer-dt
        if self.timer<=0 then self.mode=self.resume; self.timer=self.savedTimer
        elseif not player.dead and dx*dx+dy*dy>64 then self.facing=Directions.facing(dx,dy) end
        return
    end
    if not player.dead and self.cooldown<=0 and dx*dx+dy*dy<Config.awarenessRadius^2 then
        self.cooldown=10+10*rng:random()
        if rng:random()<.65 then
            self.resume,self.savedTimer=self.mode,self.timer
            self.mode,self.timer="observe",2+rng:random()
            self.facing=Directions.facing(dx,dy)
            return
        end
    end
    if self.mode~="walk" then
        self.timer=self.timer-dt
        self.turn=self.turn-dt
        if self.turn<=0 then
            self.turn=3+4*rng:random()
            self.facing=faces[rng:random(8)]
            -- A resting disciple may turn toward a nearby peer.
            if rng:random()<.5 then
                for _,peer in ipairs(group.list) do
                    local vx,vy=peer.x-self.x,peer.y-self.y
                    if peer~=self and vx*vx+vy*vy<175^2 then
                        self.facing=Directions.facing(vx,vy)
                        break
                    end
                end
            end
        end
        if self.timer>0 then return end
        self.route=group.nav:route(self,group)
        if #self.route==0 then self:pause(rng); return end
        self.mode="walk"
    end
    local route=self.route
    local budget=self.speed*dt
    while budget>0 and #route>0 do
        local p=route[#route]
        local vx,vy=p.wx-self.x,p.wy-self.y
        local dist=math.sqrt(vx*vx+vy*vy)
        if dist<.001 then
            table.remove(route)
        else
            local step=math.min(budget,dist,4)
            local nx,ny=self.x+vx*step/dist,self.y+vy*step/dist
            if not group:clear(self,nx,ny,Config.separation) then
                self.blocked=self.blocked+dt
                if self.blocked>1 then
                    -- Retreat along the verified segment before choosing another path.
                    if p.prev and not p.retreat then
                        local x,y=p.prev.x,p.prev.y
                        local wx,wy=Projection.toWorld(x,y,self.elevation)
                        self.route={{wx=wx,wy=wy,retreat=true}}
                        self.blocked=0
                    else self:pause(rng) end
                end
                return
            end
            self.blocked=0
            self.facing=Directions.facing(vx,vy)
            self.x,self.y=nx,ny
            self.gridX,self.gridY=Projection.toTile(nx,ny,self.elevation)
            self.stride=(self.stride+step/Motion.strideLength)%1
            budget=budget-step
            if step==dist then table.remove(route) end
        end
    end
    if #route==0 then self:pause(rng) end
end
return Disciple

local Config = require("src.config.npc")
local Projection=require("src.world.projection")
local Nav=require("src.npc.pathfinding")
local Disciple=require("src.npc.disciple")
local Manager={}
Manager.__index=Manager

function Manager:clear(actor,x,y,gap)
    for _,other in ipairs(self.list) do
        if other~=actor and (x-other.x)^2+(y-other.y)^2<gap^2 then return false end
    end
    return true
end

function Manager.new(chunks,p)
    local rng=love.math.newRandomGenerator(chunks.seed+3347)
    local self=setmetatable({list={},rng=rng,nav=Nav.new(chunks)},Manager)
    -- Jitter a 5 by 3 layout, then widen the search if a patch is blocked.
    local columns = Config.spawnColumns
    local rows = math.ceil(Config.population / columns)
    for j=1,rows do
        local row = j - (rows+1)/2
        for i=1,columns do
            if #self.list >= Config.population then break end
            local col = i - (columns+1)/2
            for attempt=1,160 do
                local scatter=attempt>32
                local dx=scatter and rng:random(-1350,1350) or col*525+rng:random(-192,192)
                local dy=scatter and rng:random(-750,750) or row*490+rng:random(-192,192)
                local tx,ty=Projection.toTile(p.x+dx,p.y+dy,p.elevation)
                tx,ty=math.floor(tx+.5),math.floor(ty+.5)
                local z=self.nav:home(tx,ty)
                if z then
                    local x,y=Projection.toWorld(tx,ty,z)
                    if (x-p.x)^2+(y-p.y)^2>Config.minSpawnDistance^2 and self:clear(nil,x,y,Config.spawnGap) then
                        self.list[#self.list+1]=Disciple.new(self,tx,ty,z)
                        break
                    end
                end
            end
        end
    end
    return self
end

function Manager:update(player,dt)
    for _,a in ipairs(self.list) do
        a.elapsed=a.elapsed+dt
        if a.elapsed>=Config.distantInterval or (a.x-player.x)^2+(a.y-player.y)^2<Config.nearbyRadius^2 then
            a:update(self,player,a.elapsed)
            a.elapsed=0
        end
    end
end

function Manager:visible(camera)
    local w,h=love.graphics.getDimensions()
    local rx,ry=w/(2*camera.zoom)+135,h/(2*camera.zoom)+110
    local visible={}
    for _,a in ipairs(self.list) do
        if math.abs(camera.x-a.x)<rx and math.abs(camera.y-a.y)<ry then
            visible[#visible+1]=a
        end
    end
    return visible
end
return Manager

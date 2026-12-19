local Terrain = require("src.world.terrain")
local Projection = require("src.world.projection")
local Generator = require("src.world.generator")
local Nav = {}
Nav.__index = Nav

-- Only cache the small area visited by the disciples. Unloading a world
-- chunk must not strand a walker halfway between two waypoints.
function Nav.new(chunks)
    return setmetatable({chunks=chunks, cache={}}, Nav)
end

function Nav:get(x,y)
    local row = self.cache[y]
    if not row then row={}; self.cache[y]=row end
    if row[x]==nil then
        local tile = self.chunks:get(x,y) or Generator.sample(self.chunks.seed,x,y)
        local detail = tile.detail
        local rock = detail and (detail.key=="moss-rocks" or detail.key=="moss-pair")
        row[x] = Terrain.walkable(tile) and not rock and tile or false
    end
    return row[x]
end

function Nav:open(x,y,z)
    local tile = self:get(x,y)
    return tile and z==tile.height
end

local steps = {{1,0},{-1,0},{0,1},{0,-1},{1,1},{-1,-1},{1,-1},{-1,1}}
function Nav:step(x,y,dx,dy,z)
    if not self:open(x+dx,y+dy,z) then return false end
    -- Do not cut corners or cross ledges that stop the player.
    return dx==0 or dy==0 or (self:open(x+dx,y,z) and self:open(x,y+dy,z))
end

function Nav:home(x,y)
    local t=self:get(x,y)
    if not t or t.detail then return end
    local exits=0
    for _,s in ipairs(steps) do
        if self:step(x,y,s[1],s[2],t.height) then exits=exits+1 end
    end
    if exits>=3 then return t.height end
end

-- Breadth-first search gives a choice of reachable destinations and a
-- predecessor chain back to the current tile. Keep the whole route local.
function Nav:route(a,group)
    local start={x=math.floor(a.gridX+.5),y=math.floor(a.gridY+.5),dist=0}
    local queue,head,seen={start},1,{}
    local choices,best,home={},nil,nil
    local returnHome=group.rng:random()<.2
    local target=a.speed*(4+6*group.rng:random())
    local first=group.rng:random(8)
    while head<=#queue and not home do
        local p=queue[head]
        head=head+1
        if p==start then seen[p.x..":"..p.y]=true end
        if p.dist<target then
            for k=0,7 do
                local s=steps[(first+k)%8+1]
                local x,y=p.x+s[1],p.y+s[2]
                local id=x..":"..y
                if not seen[id] then
                    local wx,wy=Projection.toWorld(x,y,a.elevation)
                    local r=(wx-a.homeX)^2+(wy-a.homeY)^2
                    if r<=a.radius^2 and self:step(p.x,p.y,s[1],s[2],a.elevation)
                        and group:clear(a,wx,wy,42) then
                        seen[id]=true
                        local dx,dy=Projection.toWorld(s[1],s[2],0)
                        local node={x=x,y=y,wx=wx,wy=wy,prev=p,
                            dist=p.dist+math.sqrt(dx*dx+dy*dy)}
                        queue[#queue+1]=node
                        if node.dist>=a.speed*4 and node.dist<=a.speed*10 then
                            choices[#choices+1]=node
                        end
                        if not best or node.dist>best.dist then best=node end
                        if returnHome and r<1 and node.dist>130 then home=node end
                    end
                end
            end
        end
    end
    if home then best=home elseif #choices>0 then best=choices[group.rng:random(#choices)] end
    local route={}
    while best and best.prev do
        route[#route+1]=best
        best=best.prev
    end
    return route
end
return Nav

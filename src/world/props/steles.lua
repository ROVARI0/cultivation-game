local Paths = require("src.config.assets")
-- One shortlisted landmark per region. Compare shortlisted sites, not loaded
-- chunks, so a visit from the opposite direction produces the same map.
local Stele = {}
-- Minimum Euclidean distance in world tiles, including across chunk seams.
local separation = 40
local span = math.ceil(separation * 1.25)
local trials = 48
local reach = math.ceil(separation / span)
local sizes = {60, 80, 100}
local views = {"front-left", "front-center", "front-right"}

-- Resolve once at startup. The atlas and generator must use the same set.
-- Prefer Spiral when both full sets are installed.
local function selectFamily()
    for _, name in ipairs({"spiral", "moon"}) do
        local complete = true
        for _, view in ipairs(views) do
            local path = (Paths.steles .. "%s/%s-%s.png"):format(name, name, view)
            if not love.filesystem.getInfo(path, "file") then
                complete = false
                break
            end
        end
        if complete then return name end
    end

end

local family = selectFamily()
local azureHeight = 88 -- world pixels, before camera zoom
local azurePercent = 50 -- share of existing sites, no extra spawns
local function hasAzure()
    local root = Paths.steles .. "azure/"
    for _,view in ipairs(views) do
        if not love.filesystem.getInfo(root.."azure-"..view..".png","file") then return false end
    end
    return love.filesystem.getInfo(root.."floating-stone-left.png","file") ~= nil
        and love.filesystem.getInfo(root.."floating-stone-right.png","file") ~= nil
end
local azure = hasAzure()

function Stele.register(sprites)
    if azure then
        for _,view in ipairs(views) do
            sprites[#sprites+1] = {
                key="stele-azure-"..view, path="stone-steles/azure/azure-"..view..".png",
                height=azureHeight, groundOrigin=0.91, autoCrop=true, edgeBoost=0.72, stele=true,
            }
        end
    end
    if not family then return end
    for _, view in ipairs(views) do
        local name = family .. "-" .. view
        for i, height in ipairs(sizes) do
            sprites[#sprites+1] = {
                key = "stele-" .. name .. "-" .. i,
                path = "stone-steles/" .. family .. "/" .. name .. ".png",
                height = height, groundOrigin = 0.89, autoCrop = true,
                edgeBoost = 0.68, stele = true,
            }
        end
    end
end

-- sampleBase includes all existing props but never calls this module.
function Stele.create(hash, terrain, tree, sampleBase, reserved)
    local cache, queue, cursor = {}, {}, 1

    local function candidate(seed, x, y)
        if reserved(x,y) then return end
        local t = terrain(seed,x,y)
        if t.material ~= "grass" or tree(seed,x,y,t) then return end
        local left, right, woods, shore, sand, cliff = 0,0,0,false,false,false
        for dy=-3,3 do
            for dx=-3,3 do
                local d = dx*dx + dy*dy
                if d > 0 and d <= 10 then
                    local nx,ny = x+dx,y+dy
                    local a = terrain(seed,nx,ny)
                    local water = a.material == "water"
                    local wooded = a.material == "grass" and tree(seed,nx,ny,a)
                    local open = not water and not wooded and a.height == t.height
                    -- The four edge neighbors form safe approaches. Leave the
                    -- viewer-facing corner open and avoid blocking narrow routes.
                    if d <= 2 and (not open or (d==1 and a.material~="grass")) then return end
                    local depth, side = dx+dy, dx-dy
                    if depth>0 and math.abs(side)<=1 and
                        (a.height>t.height or (wooded and a.height>=t.height)) then return end
                    if depth>0 and open then
                        if side<0 then left=left+1 elseif side>0 then right=right+1 end
                    end
                    if wooded and depth<=0 then woods=woods+1 end
                    if water then shore=true
                    elseif a.material=="sand" then sand=true
                    elseif a.height<t.height then cliff=true end
                end
            end
        end
        if math.max(left,right)<2 then return end
        -- Fast prefilter matches the crystal and log candidate salts. Check
        -- the actual prop too, so rejected candidates do not reserve space.
        for dy=-4,4 do
            for dx=-4,4 do
                local d=dx*dx+dy*dy
                local nx,ny=x+dx,y+dy
                if d<25 and (d<=2 or hash(seed,nx,ny,1501)<0.023*2147483647
                    or (d<9 and hash(seed,nx,ny,1747)<0.18*2147483647)) then
                    local prop=sampleBase(seed,nx,ny).detail
                    if prop and (d<=2 or prop.hoverPhase or
                        (d<9 and prop.key:find("mushroom-log",1,true))) then return end
                end
            end
        end
        local roll=hash(seed,x,y,2913)%10
        local view=left>right and 1 or right>left and 3 or
            (roll<4 and 1 or roll<8 and 3 or 2)
        local score=hash(seed,x,y,2921)/2147483647*4 + (left+right)*0.15
        if woods>0 then score=score+1.65+math.min(woods,3)*0.16 end
        if cliff and t.height>1 then score=score+1.65 end
        if shore then score=score+1.5 elseif sand then score=score+0.8 end
        return {x=x,y=y,score=score,view=views[view]}
    end

    local function best(seed,rx,ry)
        local id=seed..":"..rx..":"..ry
        if cache[id]~=nil then return cache[id] end
        local pick=false
        for i=1,trials do
            local x=rx*span+hash(seed,rx,ry,3010+i*2)%span
            local y=ry*span+hash(seed,rx,ry,3011+i*2)%span
            local site=candidate(seed,x,y)
            if site and (not pick or site.score>pick.score) then pick=site end
        end
        if queue[cursor] then cache[queue[cursor]]=nil end
        queue[cursor],cache[id]=id,pick
        cursor=cursor%256+1
        return pick
    end

    return function(seed,x,y)
        if not family and not azure then return end
        local rx,ry=math.floor(x/span),math.floor(y/span)
        local p=best(seed,rx,ry)
        if not p or x~=p.x or y~=p.y then return end
        for j=ry-reach,ry+reach do
            for i=rx-reach,rx+reach do
                if i~=rx or j~=ry then
                    local q=best(seed,i,j)
                    if q and (q.x-x)^2+(q.y-y)^2<separation^2 and
                        (q.score>p.score or (q.score==p.score and (j<ry or (j==ry and i<rx)))) then return end
                end
            end
        end
        if azure and (not family or hash(seed,x,y,3539)%100 < azurePercent) then
            local turn = p.view=="front-left" and -1 or p.view=="front-right" and 1 or 0
            return {key="stele-azure-"..p.view,stele=true,azure=true,turn=turn,dx=0,dy=0}
        end
        local roll=hash(seed,x,y,3503)%100
        local size=roll<20 and 1 or roll<85 and 2 or 3
        return {key="stele-"..family.."-"..p.view.."-"..size,stele=true,dx=0,dy=0}
    end
end
return Stele

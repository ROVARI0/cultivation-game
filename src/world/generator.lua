local bit = require("bit")

local Generator = {}

local function hash(seed, x, y, salt)
    local value = (seed + x * 73856093 + y * 19349663 + salt * 83492791) % 2147483647
    value = bit.bxor(value, bit.rshift(value, 16))
    value = (value * 48271) % 2147483647
    value = bit.bxor(value, bit.rshift(value, 13))
    return (value * 69621) % 2147483647
end

local cfg=require("src.config.world")
local Projection = require("src.world.projection")
local CRYSTAL_ODDS = .018
local views={"front-left","front-center","front-right"}
local function decorate(tile,key,phase)
    if key=="pine" or key=="red" or key=="gold" or key=="green" then
        tile.tree=key
    else
        local d={key=key,dx=0,dy=0}
        d.solid=key=="oak-stump" or key=="moss-rocks" or key=="moss-pair"
        d.plant=key=="flower-cluster"
        if key=="spirit-crystal" then d.hoverPhase=phase end
        if key:match("^stele") then
            d.stele=true
            d.azure=key:match("azure")~=nil
            d.turn=key:match("left") and -1 or key:match("right") and 1 or 0
        end
        tile.detail=d
    end
    return tile
end

-- Author the opening grove in reference pixels. Snap each root to the
-- nearest walk grid cell so that collision, depth and the trunk agree.
local start={}
local starterX, starterY
local logX, logY
local LOG_ODDS = .024
local function isLog(key)
    return key=="mushroom-log-down-right" or key=="mushroom-log-up-right"
end
local function place(key,points)
    for _,v in ipairs(points) do
        local u,w=(v[1]-594)/46.72,(v[2]-336)/23.36
        local x,y=math.floor((w+u)/2+.5),math.floor((w-u)/2+.5)
        local id=x..","..y
        assert(not start[id],id.." duplicate "..key)
        start[id]={key=key,ox=math.floor((u-x+y)*56+.5),oy=math.floor((w-x-y)*28+.5)}
        if key == "spirit-crystal" then
            starterX = x * cfg.tileWidth/2 - y * cfg.tileWidth/2 + start[id].ox
            starterY = (x+y) * cfg.tileHeight/2 + start[id].oy
        elseif isLog(key) then
            local px,py = Projection.toWorld(x,y,0)
            logX,logY = px+start[id].ox,py+start[id].oy
        end
    end
end
place("gold",{{157,49},{481,236},{1078,238},{61,574},{976,586}})
place("green",{{45,80},{230,57},{323,119},{473,196},{469,41},{360,54},{1159,102},{979,505},{1181,641},{113,686}})
place("red",{{51,172},{268,105},{414,119},{1023,190},{1045,666},{1218,521}})
place("pine",{{103,96},{329,254},{420,254},{961,121},{1150,209},{54,672},{152,674},{247,700}})
place("mushroom-log-down-right",{{664,86}})
place("mushrooms",{{16,230},{464,279},{961,211},{109,565},{963,633}})
place("moss-rocks",{{166,378},{764,600}})
place("moss-pair",{{803,167}})
place("oak-stump",{{293,441}})
place("spirit-crystal",{{569,555}})
place("flower-cluster",{{328,626},{869,278},{599,143},{863,59},{1074,56}})

local function rare(seed,x,y,salt,radius,odds)
    local rank=hash(seed,x,y,salt)
    if rank>2147483647*odds then return false end
    for i=-radius,radius do
        for j=-radius,radius do
            if i*i+j*j<=radius*radius and hash(seed,x+i,y+j,salt)<rank then return false end
        end
    end
    return true
end
local function meadow(t,seed,x,y)
    if rare(seed,x,y,819,3,.013) then
        local key="flower-cluster"
        t.ox=hash(seed,x,y,821)%31-15
        t.oy=hash(seed,x,y,822)%15-7
        decorate(t,key)
    end
    return t
end

local function woods(seed,x,y)
    local a=seed%991
    return .73*love.math.noise(a+x*.057,y*.057+81)
        +.27*love.math.noise(y*.147,a+x*.147)
end
-- Local minima cross chunk boundaries without depending on loading order.
local function sampleBase(seed,x,y)
    -- These 256 diamonds form one seamless 16 by 16 field in map coordinates.
    -- Preserve adjacency across chunks, even at negative coordinates.
    local t={height=1,material="grass",variant=1+(x%16)+16*(y%16)}
    local i,j=x-cfg.spawnX,y-cfg.spawnY
    local a=start[i..","..j]
    local phase=hash(seed,x,y,551)/2147483647
    if a then
        t.ox,t.oy=a.ox,a.oy
        return decorate(t,a.key,phase)
    end
    if math.abs(i-j)<=14 and math.abs(i+j)<=18 then
        return t
    end
    local strength=woods(seed,x,y)
    local r=hash(seed,x,y,523)%10000
    local species=hash(seed,x,y,557)%100
    if r<math.min(3250,24000*math.max(0,strength-.36)^2) then
        return decorate(t,species<7 and "gold" or species<22 and "red" or species<57 and "pine" or "green",phase)
    end
    local key
    if strength<.5 and (i-j)^2+(i+j+12)^2>400 and rare(seed,x,y,611,17,.002) then
        key="stele-"..(species<50 and "azure-" or "moon-")..views[1+r%3]..(species<50 and "" or "-"..(1+species%3))
    elseif strength>.49 and rare(seed,x,y,623,4,LOG_ODDS) then
        -- Thin only existing log sites. Leave other prop positions intact.
        if hash(seed,x,y,947) % 100 < 15 then return t end
        key=species<50 and "mushroom-log-down-right" or "mushroom-log-up-right"
    elseif strength>.43 and rare(seed,x,y,541,2,.044) then
        key="mushrooms"
    elseif strength<.54 and rare(seed,x,y,571,4,CRYSTAL_ODDS) then
        key="spirit-crystal"
    end
    if not key and rare(seed,x,y,778,4,.008) then
        key=species<35 and "oak-stump" or species<70 and "moss-rocks" or "moss-pair"
    end
    if key then return decorate(t,key,phase) end
    return meadow(t,seed,x,y)
end

-- Distances use projected world pixels so camera movement, window resizing
-- and chunk loading order cannot change the world. Normal framing is 1424x800.
local CRYSTAL_GAP = 2200
local gapSquared = CRYSTAL_GAP * CRYSTAL_GAP
local function insideGap(px,py)
    return px*px + py*py < gapSquared
end

-- Precompute the isometric neighborhood once. Nearby rivals usually
-- eliminate a candidate before the outer part of the disk is visited.
local offsets = {}
local bound = math.ceil(CRYSTAL_GAP * math.sqrt(
    1/(cfg.tileWidth^2) + 1/(cfg.tileHeight^2)))
for dx=-bound,bound do
    for dy=-bound,bound do
        local px,py = Projection.toWorld(dx,dy,0)
        if (dx~=0 or dy~=0) and insideGap(px,py) then
            offsets[#offsets+1] = {dx,dy,px*px+py*py}
        end
    end
end
table.sort(offsets,function(a,b) return a[3]<b[3] end)

local function nearStarter(x,y)
    local px,py = Projection.toWorld(x-cfg.spawnX,y-cfg.spawnY,0)
    return insideGap(px-starterX,py-starterY)
end

local minSpacing = {mushrooms=3}
local function propKey(t)
    return t.detail and t.detail.key
end

-- The authored crystal always wins. Only compare real crystal sites.
-- sampleBase never calls this function, so cross-chunk checks cannot recurse.
local function keepCrystal(seed,x,y)
    if nearStarter(x,y) then return false end
    local priority = hash(seed,x,y,1559)
    for i=1,#offsets do
        local offset = offsets[i]
        local nx,ny = x+offset[1],y+offset[2]
        -- Fast rejection using the same initial roll as rare().
        if hash(seed,nx,ny,571) <= 2147483647 * CRYSTAL_ODDS then
            local rank = hash(seed,nx,ny,1559)
            if rank < priority or (rank == priority and (nx<x or (nx==x and ny<y))) then
                if not nearStarter(nx,ny) and propKey(sampleBase(seed,nx,ny))=="spirit-crystal" then
                    return false
                end
            end
        end
    end
    return true
end

-- Both orientations share one exclusion rectangle. Allow for the full
-- 94 x 70 sprite and edge rounding around the normal 1424 x 800 view.
local LOG_GAP_X, LOG_GAP_Y = 1552, 912
local function sameLogView(px,py)
    return math.abs(px)<LOG_GAP_X and math.abs(py)<LOG_GAP_Y
end

-- The rectangle fits inside the crystal disk. Reuse its sorted candidates.
local logOffsets = {}
for _,offset in ipairs(offsets) do
    if sameLogView(Projection.toWorld(offset[1],offset[2],0)) then
        logOffsets[#logOffsets+1] = offset
    end
end

local function nearOpeningLog(x,y)
    local px,py = Projection.toWorld(x-cfg.spawnX,y-cfg.spawnY,0)
    return sameLogView(px-logX,py-logY)
end

-- The opening log wins. Elsewhere, compare only existing log sites.
-- A stable rank resolves conflicts even across unloaded chunk boundaries.
local function keepLog(seed,x,y)
    if nearOpeningLog(x,y) then return false end
    local priority = hash(seed,x,y,1823)
    for i=1,#logOffsets do
        local offset = logOffsets[i]
        local nx,ny = x+offset[1],y+offset[2]
        if hash(seed,nx,ny,623) <= 2147483647 * LOG_ODDS then
            local rank = hash(seed,nx,ny,1823)
            if rank < priority or (rank==priority and (nx<x or (nx==x and ny<y))) then
                if not nearOpeningLog(nx,ny) and isLog(propKey(sampleBase(seed,nx,ny))) then
                    return false
                end
            end
        end
    end
    return true
end

-- Keep 34.2% of existing stump candidates to target 1.2 stumps per
-- surviving log, counting both orientations after screen spacing.
local STUMP_KEEP = 0.342

function Generator.sample(seed,x,y)
    local t=sampleBase(seed,x,y)
    local key=propKey(t)
    if key=="oak-stump" then
        if not t.ox and hash(seed,x,y,1913) >= STUMP_KEEP * 2147483647 then
            t.detail=nil
        end
        return t
    end
    if key=="spirit-crystal" then
        if not t.ox and not keepCrystal(seed,x,y) then t.detail=nil end
        return t
    end
    if isLog(key) then
        if not t.ox and not keepLog(seed,x,y) then t.detail=nil end
        return t
    end
    local spacing=minSpacing[key]
    if not spacing or t.ox then return t end

    local radius=spacing-1
    local priority=hash(seed,x,y,1559)
    for dx=-radius,radius do
        for dy=-radius,radius do
            local dist=dx*dx+dy*dy
            if dist>0 and dist<spacing*spacing then
                local neighbor=sampleBase(seed,x+dx,y+dy)
                local other=propKey(neighbor)
                if other==key then
                    local rank=hash(seed,x+dx,y+dy,1559)
                    if neighbor.ox or rank<priority or
                        (rank==priority and (dx<0 or (dx==0 and dy<0))) then
                        t.detail=nil
                        return t
                    end
                end
            end
        end
    end
    return t
end
return Generator

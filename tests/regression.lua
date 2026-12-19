-- Appended to a temporary copy of main.lua by tests/run.sh.
function love.errorhandler(message)
    print(message, debug.traceback())
    os.exit(1)
end

function love.run()
    assert(love.filesystem.getIdentity()=="cultivation-project1-regression")
    local generator=require("src.world.generator")
    -- Check terrain, tree placement and details against the original build.
    local samples={}
    for _,seed in ipairs({1,74831,123456}) do
        for x=-40,40 do
            for y=-40,40 do
                local t=generator.sample(seed,x,y)
                samples[#samples+1]=table.concat({t.height,t.material,t.variant,t.tree or "-",t.detail and t.detail.key or "-",t.ox or 0,t.oy or 0},",")
            end
        end
    end
    local digest=love.data.encode("string","hex",love.data.hash("sha256",table.concat(samples,";")))
    print("Terrain",digest)
    assert(digest=="cb51a48360aef90373c396fa173fa41c18920deac2f17395223cba3d079d37ad")

    -- Observe the actual group created by Game.load without a runtime test API.
    local Manager=require('src.npc.manager')
    local make=Manager.new
    local group
    Manager.new=function(...) group=make(...);return group end
    local S=require("src.core.save")
    assert(S.write(74831,22,25,{}))
    assert(S.load().seed==74831)
    Game.load()
    local R,P,g=require('src.realm.soul_realm'),require('src.player.player'),love.graphics
    local canvas=g.newCanvas(1280,720)
    local held={}
    love.keyboard.isDown=function(...) for _,k in ipairs({...}) do if held[k] then return true end end return false end
    local function frame(n)
        local clock=love.timer.getTime
        love.timer.getTime=function() return 12.25 end
        g.setCanvas(canvas);g.clear();Game.draw();g.setCanvas()
        love.timer.getTime=clock
        assert(love.filesystem.write(n..'.png',canvas:newImageData():encode('png')))
        print(n,P.x,P.y,P.facing,P.stride)
    end
    local function tick(n) for i=1,n do Game.update(1/60) end end
    tick(10)
    frame('spawn')
    tick(275)
    frame('walking')

    local function testDisciples(m)
        print("population",#m.list)
        assert(#m.list==15)
        local seen={}
        for i=1,1200 do
            m:update(P,.1)
            for j,a in ipairs(m.list) do
                seen[a.mode]=true
                assert(m.nav:open(math.floor(a.gridX+.5),math.floor(a.gridY+.5),a.elevation))
                assert((a.x-a.homeX)^2+(a.y-a.homeY)^2<=a.radius^2+1)
                assert(m:clear(a,a.x,a.y,35.999))
                if a.mode=="walk" then seen[j]=true end
            end
        end
        for i=1,15 do assert(seen[i]) end
        assert(seen.walk and seen.idle and seen.rest)
    end
    testDisciples(group)
    local saved=group
    local chunks=require('src.world.chunks')
    for _,seed in ipairs({1,123456,5555,781202}) do testDisciples(make(chunks.new(seed),P)) end

    -- The closest disciple should look at the player and resume its activity.
    local a=saved.list[1]
    a.cooldown=0
    for i=1,1500 do saved:update({x=a.x+15,y=a.y+5},.1);if a.mode=='observe' then break end end
    print('attention',a.mode,a.facing)
    assert(a.mode=='observe' and a.facing=='right')
    local previous=a.resume
    local hold=a.timer
    assert(hold>=2 and hold<=3)
    for i=1,31 do saved:update({x=a.x+15,y=a.y+5},.1); if a.mode~='observe' then break end end
    assert(a.mode==previous)
    print('resumed',previous)

    -- Walk through both gates and check that overworld simulation pauses.
    tick(20)
    frame('later')
    local x,y=P.x,P.y
    Game.keypressed('y')
    tick(15)
    frame('gate')
    held.d=true
    for i=1,80 do tick(1);if R.active then break end end
    assert(R.active and R.entry)
    local ax,ay=a.x,a.y
    held={}
    tick(30)
    frame('entry')
    tick(65)
    frame('realm')
    assert(ax==a.x and ay==a.y)
    Game.keypressed('y')
    tick(15)
    held.w=true
    for i=1,85 do tick(1);if not R.active then break end end
    assert(R.fade and not R.active)
    held={}
    tick(25)
    frame('exit')
    tick(60)
    assert(P.x==x and P.y==y)
    frame('return')
    assert(Game.save())
    local restored=S.load()
    assert(restored.seed==74831 and restored.x==P.tileX and restored.y==P.tileY)

    -- Running, reset and debug death.
    held={d=true,lshift=true}
    tick(30)
    frame("running")
    held={}
    tick(1)
    assert(P.x>x)
    Game.keypressed("f6")
    tick(10)
    frame("reset")
    Game.keypressed("f1")
    Game.keypressed("f7")
    Game.keypressed("f1")
    tick(45)
    assert(P.dead)
    frame("death")
    Game.keypressed("f6")
    tick(1)
    assert(not P.dead)
    print("save/load, run, death, reset OK")
    print('PASS')
    return function()return 0 end
end

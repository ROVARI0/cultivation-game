local function check()
    local Config = require("src.world.config")
    local Game = require("src.game")
    local Player = require("src.player")
    local Renderer = require("src.render.world_renderer")
    local Save = require("src.save")
    local Terrain = require("src.world.terrain")

    Game.load()
    Game.update(1 / 60)
    Game.draw()

    local spawnX, spawnY = Player.tileX, Player.tileY
    local keys = {}
    love.keyboard.isDown = function(...)
        for index = 1, select("#", ...) do
            if keys[select(index, ...)] then return true end
        end
        return false
    end

    local readMove = Player.move
    local observedX, observedY
    Player.move = function(chunks, dx, dy, jumping)
        observedX, observedY = dx, dy
        return readMove(chunks, dx, dy, jumping)
    end
    local bindings = {
        {{"a"}, -1, 1}, {{"left"}, -1, 1},
        {{"d"}, 1, -1}, {{"right"}, 1, -1},
        {{"w"}, -1, -1}, {{"up"}, -1, -1},
        {{"s"}, 1, 1}, {{"down"}, 1, 1},
        {{"w", "d"}, 0, -1}, {{"w", "a"}, -1, 0},
        {{"s", "d"}, 1, 0}, {{"s", "a"}, 0, 1},
        {{"a", "right"}, nil, nil},
        {{"a", "right", "w"}, -1, -1},
        {{"w", "down", "a", "right"}, nil, nil},
    }
    for _, binding in ipairs(bindings) do
        keys = {}
        for _, key in ipairs(binding[1]) do keys[key] = true end
        observedX, observedY = nil, nil
        Game.update(0)
        assert(observedX == binding[2] and observedY == binding[3], table.concat(binding[1], "+"))
    end
    keys = {}
    Player.move = readMove
    Player.stopWalk()

    local function grass(height)
        return {material = "grass", height = height}
    end
    local corner = {
        ["0,0"] = grass(1), ["1,1"] = grass(1), ["1,0"] = grass(1),
        ["0,1"] = {material = "water", height = 0},
    }
    local function grid(cells)
        return {get = function(_, x, y) return cells[x .. "," .. y] end}
    end
    local cornerChunks = grid(corner)
    assert(not Terrain.canStep(cornerChunks, 0, 0, 1, 1))
    corner["0,1"] = grass(1)
    assert(Terrain.canStep(cornerChunks, 0, 0, 1, 1))

    for _, rise in ipairs({1, 2}) do
        local lower, higher = grass(1), grass(1 + rise)
        local chunks = grid({["0,0"] = lower, ["1,0"] = higher})
        Player.load(0, 0, lower)
        for _, dest in ipairs({1, 0}) do
            local moved, reason = Player.startStep(chunks, dest, 0, false)
            assert(not moved and reason == "ledge")
            assert(Player.startStep(chunks, dest, 0, true))
            for _ = 1, 60 do Player.update(1 / 60) end
            assert(Player.tileX == dest and not Player.step)
            assert(Player.elevation == (dest == 1 and higher.height or lower.height))
        end
    end

    Player.load(spawnX, spawnY, grass(1))
    -- Supply tile coordinates at the picking boundary. Route planning and following remain real.
    local pick = Renderer.pick
    local destination = {x = spawnX - 3, y = spawnY}
    Renderer.pick = function(self)
        local cell = assert(self.cells[destination.x .. "," .. destination.y])
        return cell.x, cell.y, cell.tile
    end
    Game.mousepressed(0, 0, 1)
    Game.update(1 / 60)
    assert(Player.step and Player.step.tx == spawnX - 1)
    destination = {x = spawnX, y = spawnY - 1}
    Game.mousepressed(0, 0, 1)
    Renderer.pick = pick
    for _ = 1, 90 do Game.update(1 / 60) end
    assert(Player.tileX == destination.x and Player.tileY == destination.y and not Player.step)

    Game.keypressed("space")
    Game.update(1 / 60)
    assert(Player.step and Player.step.jumping, "Space should start a jump")
    for _ = 1, 60 do Game.update(1 / 60) end
    assert(Player.tileX == destination.x and Player.tileY == destination.y and not Player.step)

    assert(Save.write(Config.seed, spawnX, spawnY, {["3,4"] = true}))
    assert(Save.write(Config.seed, spawnX - 1, spawnY, {}))
    assert(Save.load().x == spawnX - 1)
    assert(love.filesystem.write("terrain-world-0.txt", "corrupt"))
    local recovered = Save.load()
    assert(recovered.x == spawnX and recovered.y == spawnY and recovered.removed["3,4"])
    print("PASS: controls, blocked diagonal, one- and two-block jumps, click retargeting, save recovery, and rendering")
end

function love.load()
    local ok, message = xpcall(check, debug.traceback)
    if not ok then io.stderr:write(message .. "\n") end
    love.event.quit(ok and 0 or 1)
end
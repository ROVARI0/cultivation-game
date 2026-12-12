local function checkGroves(config, terrain, save, game, player)
    local generator = require("src.world.generator")

    local function tile(x, y)
        return generator.sample(config.seed, x, y)
    end

    local world = {
        get = function(_, x, y)
            return tile(x, y)
        end,
    }

    -- Follow the actual starter route across the first ledge and to the pond.
    for x = config.spawnX, 31 do
        assert(terrain.canStep(world, x, 25, x + 1, 25), "Starter jump route blocked")
    end

    local reachedWater = false
    for y = 25, 16, -1 do
        if tile(32, y - 1).material == "water" then
            reachedWater = true
            break
        end
        assert(terrain.canStep(world, 32, y, 32, y - 1), "Pond approach blocked")
    end
    assert(reachedWater, "Pond approach missed the bank")

    local directions = {{0, -1}, {1, 0}, {0, 1}, {-1, 0}}
    local kinds, snapshot = {}, {}
    local restoreX, restoreY, hasPair

    -- Cross chunk boundaries and include both positive and negative coordinates.
    for y = -32, 48 do
        for x = -32, 48 do
            local t = tile(x, y)
            snapshot[#snapshot + 1] = t.tree or false

            if t.tree then
                kinds[t.tree] = true
                assert(t.material == "grass" and not terrain.walkable(t))

                local exits = 0
                for _, d in ipairs(directions) do
                    local n = tile(x + d[1], y + d[2])
                    if n.tree then hasPair = true end
                    if terrain.walkable(n) and n.height == t.height then
                        exits = exits + 1
                    end
                end

                assert(exits >= 2, "Trunk has too few level exits")
                restoreX, restoreY = x, y
            end
        end
    end
    assert(kinds.pine and kinds.green and kinds.gold and kinds.red and hasPair, "Missing grove variety")

    local index = #snapshot
    for y = 48, -32, -1 do
        for x = 48, -32, -1 do
            assert((tile(x, y).tree or false) == snapshot[index], "Tree changed on revisit")
            index = index - 1
        end
    end

    -- Simulate an older save whose player position now contains a tree.
    assert(save.write(config.seed, restoreX, restoreY, {}))
    game.load()
    assert(math.abs(player.tileX - restoreX) + math.abs(player.tileY - restoreY) == 1)
    assert(terrain.walkable(tile(player.tileX, player.tileY)))
    assert(player.elevation == tile(restoreX, restoreY).height)

    game.update(1 / 60)
    game.draw()
end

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
        assert(observedX == binding[2] and observedY == binding[3],
            table.concat(binding[1], "+"))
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
        return {
            get = function(_, x, y)
                return cells[x .. "," .. y]
            end,
        }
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

    checkGroves(Config, Terrain, Save, Game, Player)
    print("PASS: groves, starter routes, spawn recovery, controls, blocked diagonal, one- and two-block jumps, click retargeting, save recovery, and rendering")
end

function love.load()
    local ok, message = xpcall(check, debug.traceback)
    if not ok then io.stderr:write(message .. "\n") end
    love.event.quit(ok and 0 or 1)
end
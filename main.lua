-- Resolve game modules from this distribution even if LÖVE was started
-- inside another checkout. User saves still use the original identity.
local fs = love.filesystem
fs.setIdentity("cultivation-project3-world-v5", true)
local source = fs.getSource()
local function gameModule(name)
    if not name:match("^src%.") then return end
    local path = name:gsub("%.", "/") .. ".lua"
    if fs.getRealDirectory(path) ~= source then
        error("Missing local game module " .. path .. " in " .. source)
    end
    return assert(fs.load(path))
end
table.insert(package.loaders or package.searchers, 2, gameModule)
local Game = require("src.core.game")

function love.load()
    Game.load()
end

function love.update(dt)
    Game.update(dt)
end

function love.draw()
    Game.draw()
end

function love.keypressed(key, scancode, isrepeat)
    if not isrepeat then Game.keypressed(key) end
end

function love.quit()
    Game.save()
end

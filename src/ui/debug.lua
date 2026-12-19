local Debug = {}

function Debug.controls()
    love.graphics.setColor(0.09, 0.13, 0.10, 0.86)
    local controls = "WASD / Arrows   Shift Run   Y Portal   F5 Save   F1 Debug"
    love.graphics.rectangle("fill", 12, 12, love.graphics.getFont():getWidth(controls) + 18, 28, 4, 4)
    love.graphics.setColor(0.96, 0.95, 0.86, 1)
    love.graphics.print(controls, 21, 18)

    love.graphics.setColor(1, 1, 1, 1)
end

function Debug.stats(player, chunks, state)
    love.graphics.setColor(0, 0, 0, 0.78)
    love.graphics.rectangle("fill", 12, 68, 610, 49, 4, 4)
    love.graphics.setColor(1,1,1,1)
    love.graphics.printf("Source " .. love.filesystem.getSource(),21,94,590)
    love.graphics.print(("Seed %d   Tile %d, %d   Height %.1f   Chunks %d   Queued %d   FPS %d"):format(
            state.seed, player.tileX, player.tileY, player.elevation, chunks.count,
            #chunks.requests, love.timer.getFPS()
        ), 21, 73)
    love.graphics.setColor(1, 1, 1, 1)
end

return Debug

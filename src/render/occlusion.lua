local View = require("src.config.render")
local Occlusion = {}
local bias = View.depthBias
local treeOpacity, treeFadeIn = View.treeOpacity, View.treeFadeIn
local treeHold, treeFadeOut = View.treeHold, View.treeFadeOut

-- Read the atlas once so transparent corners of a canopy never trigger a fade.
function Occlusion.buildTreeMasks(atlas, sprites)
    local masks = {}
    local data = atlas:newImageData()
    for name, sprite in pairs(sprites) do
        if sprite.stele or name:sub(1, #"trees/tree-") == "trees/tree-" then
            local x, y, width, height = sprite.quad:getViewport()
            local mask = {width = width, height = height, rows = {}}
            for row = 0, height - 1 do
                local pixels = {}
                for column = 0, width - 1 do
                    local _, _, _, alpha = data:getPixel(x + column, y + row)
                    pixels[column + 1] = alpha >= 0.35 and "1" or "0"
                end
                mask.rows[row + 1] = table.concat(pixels)
            end
            masks[sprite] = mask
        end
    end
    data:release()
    return masks
end

-- Cache samples from the opaque pixels of each directional animation frame.
-- The samples select blocks. They never crop the visible fade.
function Occlusion.bodyPoints(self, p)
    local clip, frame = p.animationFrame()
    local frames = self.silhouettes[clip]
    local scale = clip.scale

    if not frames then
        frames = {}
        local data = love.image.newImageData(clip.path)
        for n, quad in ipairs(clip.frames) do
            local ox, oy, w, h = quad:getViewport()
            local points = {}
            for y = 0, math.floor(h * scale)-1, 2 do
                for x = 0, math.floor(w * scale)-1, 2 do
                    local _, _, _, alpha = data:getPixel(
                        ox+math.floor(x/scale), oy+math.floor(y/scale)
                    )
                    if alpha >= 0.4 then
                        points[#points+1] = {x-clip.footX*scale, y-clip.footY*scale}
                    end
                end
            end
            -- Include the head and torso, excluding stray hair and foot contact.
            local body = {}
            local top = points[1] and points[1][2] or 0
            for _, point in ipairs(points) do
                if point[2] >= top * 0.93 and point[2] <= -3
                    and math.abs(point[1]) <= -top * 0.17 then
                    body[#body + 1] = point
                end
            end
            points.body = body
            frames[n] = points
        end
        data:release()
        self.silhouettes[clip] = frames
    end

    return frames[frame]
end

local function treeOverlapsCharacter(cell, sprite, mask, points, x, y)
    local left = cell.sx - sprite.originX * sprite.scale
    local top = cell.sy - sprite.originY * sprite.scale
    local right = left + mask.width * sprite.scale
    local bottom = top + mask.height * sprite.scale
    if x + 36 < left or x - 36 >= right or y + 6 < top or y - 78 >= bottom then
        return false
    end

    -- Require a few overlapping body pixels so touching one stray leaf
    -- or an antialiased outline doesn't reset the fade timer.
    local hits = 0
    for _, point in ipairs(points) do
        local column = math.floor((x + point[1] - left) / sprite.scale)
        local row = math.floor((y + point[2] - top) / sprite.scale)
        if column >= 0 and column < mask.width and row >= 0 and row < mask.height
            and mask.rows[row + 1]:sub(column + 1, column + 1) == "1" then
            hits = hits + 1
            if hits >= 4 then return true end
        end
    end
    return false
end

function Occlusion.update(self, p, depth, points, dt)
    for _, state in pairs(self.treeFades) do
        state.covering = false
    end

    local footY = p.y
    for _, cell in ipairs(self.nearby) do
        local sprite = cell.treeSprite or cell.fadeSprite
        local mask = sprite and self.treeMasks[sprite]
        if mask and cell.detailDepth > depth + bias
            and treeOverlapsCharacter(cell, sprite, mask, points, p.x, footY) then
            local state = self.treeFades[cell.id] or {progress = 0}
            state.covering, state.wait = true, treeHold
            self.treeFades[cell.id] = state
        end
    end

    for id, state in pairs(self.treeFades) do
        local cell = self.cells[id]
        local sprite = cell and (cell.treeSprite or cell.fadeSprite)
        if not sprite then
            self.treeFades[id] = nil
        else
            if state.covering then
                state.progress = math.min(1, state.progress + dt / treeFadeIn)
            else
                local held = math.min(dt, state.wait)
                state.wait = state.wait - held
                state.progress = math.max(0, state.progress - (dt-held) / treeFadeOut)
            end
            local t = state.progress
            state.alpha = 1 - (1-treeOpacity)*t*t*(3-2*t)

            -- Both the world pass and the character's foreground pass use
            -- this same batch entry, so the tree is faded consistently.
            self.batch:setColor(1, 1, 1, state.alpha)
            self.batch:set(cell.prop, sprite.quad, cell.sx, cell.sy, 0,
                sprite.scale, sprite.scale, sprite.originX, sprite.originY)
            if state.alpha >= 1 then self.treeFades[id] = nil end
        end
    end
    self.batch:setColor(1, 1, 1, 1)
end

return Occlusion

local Directions = {}
-- Direction, planted foot center and baseline for the new 256px cells.
Directions.poses = {
    up = {"north", 128, 248},
    down = {"south", 128, 248},
    left = {"west", 119, 248},
    right = {"east", 137, 248},
    ["top-left"] = {"north-west", 123, 247},
    ["top-right"] = {"north-east", 133, 247},
    ["bottom-left"] = {"south-west", 122, 248},
    ["bottom-right"] = {"south-east", 134, 248},
}

function Directions.facing(dx, dy)
    if math.abs(dx) <= math.abs(dy) * 0.4142 then
        return dy < 0 and "up" or "down"
    end

    if math.abs(dy) <= math.abs(dx) * 0.4142 then
        return dx < 0 and "left" or "right"
    end

    local vertical = dy < 0 and "top-" or "bottom-"
    local horizontal = dx < 0 and "left" or "right"
    return vertical .. horizontal
end

return Directions

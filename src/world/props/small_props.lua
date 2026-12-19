local Config = require("src.config.world")
local Props = {}

local tileAngle = math.atan(Config.tileHeight / Config.tileWidth)
local downKey, upKey = "mushroom-log-down-right", "mushroom-log-up-right"
local logRotation = {[downKey]=0,[upKey]=0}

-- Scale each sprite to its intended in-world height when building the atlas.
Props.sprites = {
    -- Use the same atlas dimensions for both stone variants.
    {key="moss-rocks", file="moss-rocks", width=38, height=27, x=0,y=0,w=137,h=99, groundOrigin=0.8},
    {key="moss-pair", file="moss-pair", width=38, height=27, x=0,y=0,w=126,h=86, groundOrigin=0.82},
    {key="oak-stump", file="oak-stump", height=40, x=0,y=0,w=120,h=79, groundOrigin=0.8},
    {key="flower-cluster", file="flower-cluster", groundOrigin=.85, height=33, x=0,y=0,w=105,h=90},
    {
        key = "mushrooms",
        file = "red-golden-mushrooms",
        x=0,y=0,w=56,h=51,
        height=41, groundOrigin=.82,
    },
    {
        key = "spirit-crystal",
        file = "red-violet-spirit-crystal",
        downloadFilename = "exec-e608bd44-304c-452b-b7eb-cf6202b32496.png",
        height=65,
        hover = true,
    },
    {
        key = downKey,
        file = "mushroom-log-down-right",
        height=70, groundOrigin=.81, shadowAngle = tileAngle,
        atlasAngle = logRotation[downKey],
        x=0,y=0,w=117,h=87, optional = true, edgeBoost = 0.94,
    },
    {
        key = upKey,
        file = "mushroom-log-up-right",
        height=70, groundOrigin=.81, shadowAngle = -tileAngle,
        atlasAngle = logRotation[upKey],
        x=0,y=0,w=117,h=87, optional = true, edgeBoost = 0.94,
    },
}

require("src.world.props.steles").register(Props.sprites)

return Props

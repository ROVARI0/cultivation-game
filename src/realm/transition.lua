local g = love.graphics
local Transition = {}
local shader
local source=[[
        extern vec2 viewport;
        extern float progress;
        extern bool exiting;
        vec4 effect(vec4 color, Image tex, vec2 uv, vec2 px) {
            float stepSize = max(6.,floor(min(viewport.x,viewport.y)/64.));
            vec2 id=floor((px-viewport*.5)/stepSize+.5);
            float dist=length(id)*stepSize/(.5*length(viewport));
            float seed=fract(52.982*fract(dot(id,vec2(.06711,.00584))));
            float arrival=dist+.14*seed;
            float age=progress*1.22-arrival;
            if (age<=0.) return vec4(0.,0.,0.,1.);
            float flash=1.-smoothstep(0.,.052,age);
            if (exiting) {
                return vec4(mix(vec3(.035,.20,.52),vec3(.30,.84,1.),seed),
                            flash*(.24+.64*seed));
            }
            vec3 blue=mix(vec3(.012,.052,.17),vec3(.04,.30,.86),seed);
            return vec4(mix(blue,vec3(.13,.76,1.),smoothstep(.7,1.,seed)),
                        flash*(.24+.64*seed));
        }
    ]]

function Transition.load()
    shader = g.newShader(source)
end

function Transition.draw(progress, exiting)
    local w, h = g.getDimensions()
    g.push("all")
    shader:send("progress", progress)
    shader:send("exiting", exiting == true)
    shader:send("viewport", {w, h})
    g.setShader(shader)
    g.setColor(1, 1, 1, 1)
    g.rectangle("fill", 0, 0, w, h)
    g.pop()
end

return Transition

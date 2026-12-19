local Paths = require("src.config.assets")
local g=love.graphics
local M={}
local rng=love.math.newRandomGenerator(os.time())
local E={
{622,103,175,-.08,.96},{35,64,307,.47,.98},{1250,176,304,-.48,1},{847,51,167,-.59,.95},
{305,136,168,.68,.95},{348,4,102,-.18,.87},{505,76,78,.37,.78},{1042,120,119,-.38,.96},{1145,306,123,.23,.88},{93,255,179,-.32,.93},
{186,166,58,.31,.82},{274,296,89,-.34,.94},{366,362,50,.2,.79},{481,217,82,-.27,.86},{793,229,60,.16,.85},{573,12,66,.26,.71},{963,257,119,.15,.91},{1153,16,122,.29,.95},{889,365,63,-.28,.81},{129,391,58,.3,.83},{405,182,45,.14,.79},{1090,398,48,-.32,.76},
{60,354,39,.3,.82},{348,230,40,-.45,.75},{456,335,30,.34,.88},{761,17,51,-.12,.65},{916,157,64,-.02,.90},{1220,377,36,-.4,.61},{860,289,33,.48,.72},{202,16,58,.6,.78},{1050,207,32,.07,.75},{413,305,45,.35,.79},{535,384,36,-.20,.81},{755,369,44,.22,.84},{819,405,29,-.31,.85},{982,341,49,-.21,.94},{315,401,38,.18,.88}}
local sky
local tile,shader,background
function M.load()
 local data=love.image.newImageData(1,1);data:setPixel(0,0,1,1,1,1);tile=g.newImage(data)
 sky=g.newImage(Paths.sky)
 background=g.newShader([[
 extern vec2 drift;

 vec4 effect(vec4 c,Image img,vec2 uv,vec2 px){
 vec2 p=floor((uv*vec2(1280.,720.)-drift)/2.)*2.;
 vec2 v=(p+vec2(70.,32.))/vec2(1420.,534.);
 vec3 rgb=Texel(img,v).rgb;
 float mist=1.-smoothstep(480.,640.,p.y);
 vec3 col=mix(vec3(.012,.018,.041),rgb*vec3(.75,.92,1.1),mist);

 return vec4(col,1.);
 }]])
 shader=g.newShader([[
 extern vec4 shape;
 extern vec4 look;
 vec4 effect(vec4 c,Image texture,vec2 uv,vec2 px){
 float s=shape.x,rot=shape.y,op=shape.z,seed=shape.w;
 vec2 q=(floor(uv*vec2(3.,2.)*s)+.5)/s-vec2(1.5,1.);
 vec2 p=mat2(cos(rot),-sin(rot),sin(rot),cos(rot))*q;
 float x=p.x,y=p.y+.035*sin(3.*x+seed);
 float a=abs(x);
 float arc=max(0.,1.-pow(a,1.86));
 float upper=arc*(.085-(.54+.09*sin(seed))*op), lower=arc*(.085+.39*op);
 float d=max(upper-y,y-lower)+max(a-1.,0.);
 vec3 ink=vec3(.012,.014,.055);
 if(d>0. || op<.025 || a>=1.){
 float f=d+.016*sin(x*12.+seed)+.008*sin(x*25.);
 float ridge=.5+.5*cos(64.*f+seed*.3);
 float depth=(1.-smoothstep(.02,.42,f))*(1.-smoothstep(.76,1.32,a));
 float value=floor(6.*depth*(.34+.66*ridge))/6.;
 vec3 lid=mix(vec3(.01,.048,.068),vec3(.055,.32,.29),value);
 if(d<.060)lid=ink;
 if(d<.022 && y>lower && op>.12)lid=vec3(.42,.10,.25);
 return vec4(lid*look.z,1.-smoothstep(.06,.45,d));
 }
 vec2 v=vec2(x,y)-look.xy;
 float r=length(v);
 float h=floor(5.*clamp(.49+y*.95+.34*arc-.27*a,0.,1.))*.2;
 vec3 col=mix(vec3(.20,.053,.23),vec3(.97,.63,.81),h);
 if(a>.43 && abs(y-.085*sin(17.*x+seed)-.12*sin(7.*x))<.019) col*=vec3(.84,.48,.65);
 if(r<.355){
 float ray=floor(atan(v.y,v.x)*5.);
 float light=floor(5.*clamp(.56+v.y+.17*sin(ray*13.+seed),0.,1.))*.2;
 col=mix(vec3(.41,.016,.235),vec3(1.,.23,.60),light);
 if(r>.302) col=vec3(.53,.07,.31);
 if(r<.222)col=vec3(.92,.245,.58);
 if(abs(v.x+.16*v.y)<(.085+.06*look.w)*sqrt(max(0.,1.-pow(abs(v.y)/.225,2.))))col=vec3(.006,.032,.066);
 if(length(v-vec2(-.21,.093))<.053)col=vec3(1.,.92,.89);
 if(length(v-vec2(.15,.112))<.031)col=vec3(1.,.63,.7);
 }
 if(y<upper+.075)col*=vec3(.64,.38,.67);
 return vec4(col*look.z,1.);
 }]])
end

local function drift(cam)
 return (1280-cam.x)*.059,(720-cam.y)*.032
end

-- All blink times are in seconds.
local blink = require("src.config.realm").blink
local CLOSE, HOLD, OPEN = blink.close, blink.hold, blink.open
local TOTAL = CLOSE + HOLD + OPEN
local function nextWait()
 return blink.minWait + rng:random() * (blink.maxWait - blink.minWait)
end

local function ease(t)
 return t*t*(3-2*t)
end

function M.reset()
 for _,e in ipairs(E) do
  e.wait=nextWait()
  e.x,e.y,e.open=0,.07,1
 end
end

function M.update(cam,px,py,dt)
 local dx,dy=drift(cam)
 for i,e in ipairs(E) do
  e.wait=e.wait-dt
  while e.wait <= -TOTAL do
   e.wait=e.wait+TOTAL+nextWait()
  end
  local age=-e.wait
  if age <= 0 then
   e.open=1
  elseif age < CLOSE then
   e.open=1-ease(age/CLOSE)
  elseif age < CLOSE+HOLD then
   e.open=0
  else
   e.open=ease((age-CLOSE-HOLD)/OPEN)
  end
  local a,b=px-e[1]-dx,py-32-e[2]*.765-dy
  local l=math.sqrt(a*a+b*b)+52
  local k=1-math.exp(-dt*(3+i%7))
  local cos,sin=math.cos(e[4]),math.sin(e[4])
  e.x=e.x+(.22*(a*cos+b*sin)/l-e.x)*k
  e.y=e.y+(.127*(b*cos-a*sin)/l-e.y)*k
 end
end

-- Clouds are drawn exactly once, behind all opaque eye interiors.
function M.draw(cam)
 g.push("all")
 local dx,dy=drift(cam)
 background:send("drift",{dx,dy})
 g.setShader(background)
 g.draw(sky,0,0,0,1280/sky:getWidth(),720/sky:getHeight())
 g.setShader(shader)
 for i,e in ipairs(E) do
  local x,y,w=e[1]+dx,e[2]*.765+dy,e[3]
  local block=w>=210 and 3 or 2
  local s=math.floor(w/(2*block)+.5)
  shader:send("shape",{s,e[4],e.open,i*1.9})
  shader:send("look",{e.x,e.y,e[5],i%3})
  g.draw(tile,math.floor(x-1.5*s*block),math.floor(y-s*block),0,s*3*block,s*2*block)
 end
 g.pop()
end
return M

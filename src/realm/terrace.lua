local g=love.graphics
local T={}
function T.load()
 T.shader=g.newShader([[
 extern vec2 pan;
 extern vec2 viewport;
 float hash(vec2 p){
  vec3 q=fract(vec3(p.xyx)*vec3(.1031,.1030,.0973));
  q+=dot(q,q.yzx+33.33);
  return fract((q.x+q.y)*q.z);
 }
 float n(vec2 p){
 vec2 i=floor(p), f=fract(p);
 f=f*f*(3.-2.*f);
 return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y);
 }
 float ridge(float x,float l){
 float j=x/72.+l*55.;
 return n(vec2(j,2.))*.68+n(vec2(j*3.,2.))*.23+n(vec2(j*11.,1.))*.09;
 }
 float band(float d,float w,float aa){
 return (1.-smoothstep(w-aa,w+aa,d))*min(1.,w/aa);
 }
 vec4 effect(vec4 c, Image img,vec2 uv,vec2 px){
 vec2 p=floor(px/viewport*vec2(640.,360.))*2.;
 float X=p.x-640.;
 float side=pow(abs(X)/640.,1.6);
 float y=p.y-412.;
 if(y<0.){
 vec4 a=vec4(0.);
 for(int i=0;i<3;i++){
 float k=float(i);
 float r=ridge(p.x+pan.x*(.2+k*.14),k);
 float height=(r*r*146.+28.)*(.25+side*1.1)*(1.-.16*k)-k*10.;
 if(y> -height) a=vec4(mix(vec3(.047,.335,.302),vec3(.008,.041,.068),k*.5)+vec3(.03,.09,.07)*smoothstep(-40.,0.,y),.7+k*.15);
 }
 return a;
 }
 // Keep the grain pixelated, but evaluate edges at real pixel centers.
 vec2 stepSize=vec2(1280.,720.)/viewport;
 vec2 screen=px*stepSize;
 float z=(screen.y-358.)/210.;
 float u=(screen.x-640.)/z;
 vec2 v=vec2(u,560.*(1.-1./z))+pan;
 // World-space footprint of a screen pixel, including perspective shear.
 vec2 span=vec2(stepSize.x/z+abs(u)*stepSize.y/(210.*z),
                560.*stepSize.y/(210.*z*z));
 float visibility=smoothstep(3.,20.,105./span.y);
 float r=length(v);
 vec2 b=v/vec2(136.,105.);
 b.x+=.5*mod(floor(b.y),2.);
 vec2 f=fract(b);
 float grainZ=(y+55.)/210.;
 vec2 samplePos=vec2((X+1.)/grainZ,560.*(1.-1./grainZ))+pan;
 float grit=mix(.5,n(floor(samplePos/vec2(10.,14.))*.6)*.5+n(samplePos*.009)*.5,visibility);
 float shade=mix(.33,floor((grit*.5+hash(floor(b))*.3)*7.)/7.,visibility);
 vec3 color=mix(vec3(.017,.033,.073),vec3(.092,.208,.221),shade);
 vec2 gap=min(f,1.-f)*vec2(136.,105.);
 // Blend across a pixel instead of switching an entire row on or off.
 vec2 halfWidth=max(vec2(2.1),.8*span);
 vec2 seam=1.-smoothstep(halfWidth-.65*span,halfWidth+.65*span,gap);
 float line=max(seam.x,seam.y);
 vec2 bevel=1.-smoothstep(vec2(5.,7.7)-.6*span,vec2(5.,7.7)+.6*span,f*vec2(136.,105.));
 color*=1.-.56*line*visibility;
 color+=vec3(.027,.054,.052)*grit*max(bevel.x,bevel.y)*(1.-line)*visibility;
 float aa=max(.1,.6*dot(abs(v)/max(r,.001),span));
 if(r<144.+aa){
 vec3 stone=mix(vec3(.03,.06,.103),vec3(.11,.225,.23),grit);
 float cuts=abs(sin(atan(v.y,v.x)*8.));
 float rings=min(abs(r-94.),min(abs(r-142.),abs(r-123.)));
 float dark=band(rings,2.,aa);
 float angular=min(1.,4.*length(span)/max(r,1.));
 float spoke=band(cuts,.025,angular)*smoothstep(93.-aa,93.+aa,r);
 stone*=1.-.68*max(dark,spoke);
 float bright=max(band(abs(r-136.),1.8,aa),band(abs(r-86.),1.6,aa));
 bright=max(bright,band(abs(r-110.),3.,aa)*band(cuts,.62,angular));
 stone+=vec3(.09,.16,.13)*bright;
 color=mix(color,stone,(1.-smoothstep(144.-aa,144.+aa,r))*visibility);
 }
 float fog=exp(-y*.024);
 color=mix(color,vec3(.07,.30,.30),fog*.8);
 color*=1.-.45*side;
 color+=vec3(.07,.22,.14)*exp(-y*.016-X*X/63000.);
 color*=1.-.54*smoothstep(160.,350.,y);
 return vec4(color,1.);
 }
 ]])
end
-- Inverse of the perspective mapping in the floor shader.
function T.project(cam,x,y)
 local denom=1-(y-cam.y)*.51/560
 if denom<.45 then return 0,10000,0 end
 local z=1/denom
 return 640+(x-cam.x)*z,358+210*z,z
end

function T.draw(cam,w,h)
 T.shader:send("pan",{cam.x-1280,(cam.y-720)*.51})
 T.shader:send("viewport",{w,h})
 g.setShader(T.shader)
 g.rectangle("fill",0,210,1280,510)
 g.setShader()
end
return T

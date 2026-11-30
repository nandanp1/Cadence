#include <metal_stdlib>
using namespace metal;

struct FrameUniform {
    float4 canvas;   // width, height, audio-lyric pulse, playback seconds
    float4 edge;     // intensity, thickness, movement, background opacity
    float4 base, light, secondary;
    float4 notch;    // half-width, height, enabled, background style
};
struct Mark {
    float4 box;      // center, bounds in composition coordinates
    float4 ink;
    float4 shape;    // kind, radius, rotation, lens curvature
    float4 motion;   // arch, slant, directional sample, repeatable character motion
    float4 finish;   // material, phase, reveal, glow radius
    float4 optics;   // circle-of-confusion radius in source mask texels
};
struct Raster { float4 position [[position]]; float2 uv; };
float2 tileCorner(uint i) {
    constexpr float2 corners[] = {{0,0},{1,0},{0,1},{0,1},{1,0},{1,1}};
    return corners[i % 6];
}
vertex Raster stageVertex(uint id [[vertex_id]]) {
    float2 uv = tileCorner(id);
    return {float4(uv.x*2-1,1-2*uv.y,0,1),uv};
}
float hash21(float2 p) { return fract(sin(dot(p,float2(12.9898,78.233))) * 43758.545); }
float boxSDF(float2 p, float2 halfSize, float radius) {
    float2 d = abs(p) - halfSize + radius;
    return length(max(d,0.0)) + min(max(d.x,d.y),0.0) - radius;
}
fragment float4 stageFragment(Raster r [[stage_in]], constant FrameUniform &f [[buffer(0)]]) {
    float2 uv=r.uv, dims=f.canvas.xy, pos=(uv-.5)*dims;
    float t=f.canvas.w*f.edge.z;
    float d=abs(boxSDF(pos,dims*.5-1.5,12.0));
    if(f.notch.z>.5) {
        float nd=boxSDF(pos-float2(0,-dims.y*.5),float2(f.notch.x,f.notch.y),7);
        if(pos.y < -dims.y*.5+f.notch.y+24 && abs(pos.x)<f.notch.x+24) {
            d=nd<0 ? 200.0 : min(d,nd);
        }
    }
    float a=atan2(pos.y/dims.y,pos.x/dims.x);
    float run=.3+.7*pow(.5+.5*cos(a*2.0-t*.76),2.0);
    float edgeStrength=f.edge.x*run*(.78+.22*f.canvas.z);
    float core=exp(-d/max(.42,f.edge.y*.42));
    float fog=exp(-d/max(1.,f.edge.y*3.8));
    float halo=exp(-d/max(1.,f.edge.y*12.));
    float3 edgeColor=mix(f.light.rgb,f.secondary.rgb,.5+.5*sin(a*1.8-t*.5));
    float opacity=clamp((core+.25*fog+.09*halo)*edgeStrength,0.,1.);
    float3 base=f.base.rgb;
    float grain=hash21(floor(r.position.xy))-.5;
    float ambient=exp(-5.*dot(uv-float2(.52,.50),uv-float2(.52,.50)));
    base+=float3(.012,.003,.009)*ambient+.006*grain;
    if(f.notch.w>.5) {
        float2 n=(uv-.5)*float2(dims.x/dims.y,1.);
        float band=exp(-8.*abs(n.y+.28*n.x+.04*sin(n.x*8.+t*.1)));
        float cloud=.45+.3*sin(n.x*19.+n.y*13.+.17*t)+.19*sin(n.y*41.-n.x*31.);
        base+=float3(.047,.075,.14)*band*cloud;
    }
    float alpha=f.edge.w+(1.-f.edge.w)*opacity;
    float3 color=base*f.edge.w*(1.-opacity)+(edgeColor*(.8+.35*core))*opacity;
    return float4(color,alpha);
}
vertex Raster markVertex(uint id [[vertex_id]], constant FrameUniform &f [[buffer(0)]],
                         constant Mark &m [[buffer(1)]]) {
    bool mesh=m.shape.x<.5;  // tessellate ink only
    float2 uv = tileCorner(id);
    if(mesh) {
        uint cell=id/6;
        uv=(uv+float2(cell%24,cell/24))/float2(24,8);
    }
    float2 p=uv-.5;
    float x=p.x*2., y=p.y*2.;
    float lens=m.shape.w;
    p.x+=x*(1.-x*x)*lens*.095;
    p.y*=1.+lens*.21*(1.-x*x);
    p.y+=m.motion.x*(x*x-.35)*.22;
    p.x+=m.motion.y*y*.085;
    p.y+=m.motion.w*sin(x*7.+m.finish.y)*.048;
    p*=m.box.zw;
    float s=sin(m.shape.z),c=cos(m.shape.z);
    float2 loc=m.box.xy+float2(c*p.x-s*p.y,s*p.x+c*p.y);
    return {float4(loc.x*2/f.canvas.x,-loc.y*2/f.canvas.y,0,1),uv};
}
fragment float4 markFragment(Raster r [[stage_in]], constant Mark &m [[buffer(1)]],
                            texture2d<float> mask [[texture(0)]]) {
    constexpr sampler sampleMask(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=r.uv, local=(uv-.5)*m.box.zw;
    float alpha;
    if(m.shape.x<.5) {
        alpha=mask.sample(sampleMask,uv).r;
        if(m.optics.x>.03) {
            float2 disk=m.optics.x/float2(mask.get_width(),mask.get_height());
            float defocus=0.;
            for(uint tap=0;tap<6;tap++) {
                float theta=float(tap)*1.0472;
                defocus+=mask.sample(sampleMask,uv+disk*float2(cos(theta),sin(theta))).r;
            }
            alpha=.28*alpha+.12*defocus;
        }
        float blur=abs(m.motion.z);
        if(blur>.001) {
            float2 step=float2(blur*.09,blur)*.38;
            alpha=.58*alpha+.24*mask.sample(sampleMask,uv-step).r+
                  .12*mask.sample(sampleMask,uv-step*2.).r+.06*mask.sample(sampleMask,uv-step*3.).r;
        }
        if(m.finish.w>.002) {
            float2 step=float2(m.finish.w*.005);
            float halo=mask.sample(sampleMask,uv+step).r+mask.sample(sampleMask,uv-step).r+
                       mask.sample(sampleMask,uv+float2(step.x,-step.y)).r+mask.sample(sampleMask,uv+float2(-step.x,step.y)).r;
            alpha=max(alpha,halo*.055*m.finish.w);
        }
    } else {
        float dist;
        if(m.shape.x>2.5) {
            float2 p=local;
            if(m.shape.x>3.5) p.x=-p.x;
            float2 halfSize=m.box.zw*.5;
            float tail=min(m.shape.y*.36,halfSize.x*.12);
            float radius=min(m.shape.y,min(halfSize.x-tail*.5,halfSize.y));
            dist=boxSDF(p-float2(tail*.5,0),halfSize-float2(tail*.5,0),radius);
            float depth=halfSize.y-p.y;
            float f=clamp(depth/radius,0.,1.);
            float left=-halfSize.x+tail*(1.-pow(1.-f,3.));
            float low=halfSize.y-1.-.23*(p.x+halfSize.x);
            float tailShape=max(max(left-p.x,p.x+halfSize.x-tail-radius*.84),
                                max(p.y-low,depth-radius));
            dist=min(dist,tailShape);
        } else if (m.shape.x>1.5) {
            dist=(length((uv-.5)*2.)-1.)*min(m.box.z,m.box.w)*.5;
        } else {
            dist=boxSDF(local,m.box.zw*.5,min(m.shape.y,min(m.box.z,m.box.w)*.5));
        }
        float aa=max(.5*fwidth(dist),.125);
        alpha=1.-smoothstep(-aa,aa,dist);
    }
    alpha*=1.-smoothstep(m.finish.z,m.finish.z+.018,uv.x);
    float3 rgb=m.ink.rgb;
    const float material=m.finish.x;
    if(material>.5 && material<2.5) {
        // Estimate a bevel from the shaped alpha field at two distances. Offsets are specified
        // in composition pixels so a narrow letter and a wide word share the same rim softness.
        float2 px=1.0/max(m.box.zw,float2(1.0));
        float2 bevel=px*3.6;
        float left=mask.sample(sampleMask,uv-float2(bevel.x,0)).r;
        float right=mask.sample(sampleMask,uv+float2(bevel.x,0)).r;
        float up=mask.sample(sampleMask,uv-float2(0,bevel.y)).r;
        float down=mask.sample(sampleMask,uv+float2(0,bevel.y)).r;
        float2 normal=float2(right-left,down-up);
        float rim=saturate(length(normal));
        float phase=m.finish.y;
        if(material<1.5) {
            float band=uv.y+.12*sin(uv.x*5.7+phase*.61)+.07*cos(uv.x*13.4-phase*.52);
            band+=dot(normal,float2(-.16,.22));
            float horizon=.54+.055*sin(phase*.38);
            float3 sky=mix(float3(.23,.29,.40),float3(.98,.99,1.),smoothstep(-.20,horizon,band));
            float3 ground=mix(float3(.055,.061,.087),float3(.66,.60,.63),smoothstep(horizon,.99,band));
            rgb=mix(sky,ground,smoothstep(horizon-.018,horizon+.022,band));
            rgb+=float3(.62,.28,.17)*exp(-19.0*abs(band-.91));
            rgb+=float3(.65,.72,.80)*pow(saturate(dot(normal,normalize(float2(-.63,-.75)))),3.);
        } else {
            float ray=sin((uv.x+.12*normal.x)*9.0+(uv.y+.23*normal.y)*10.0-phase*.40);
            float caustic=smoothstep(.39,1.,ray);
            float3 interior=mix(float3(.14,.26,.34),m.ink.rgb*.78,caustic*.83);
            float shine=pow(saturate(dot(normal,normalize(float2(.42,.91)))),2.3);
            rgb=interior+rim*float3(.16,.29,.35)+shine*float3(.83,.81,.77);
            alpha*=.70+.30*rim;
        }
    } else if(material>2.5 && material<3.5) {
        float grain=hash21(floor(r.position.xy*.72));
        rgb*=.93+.14*grain;
        float edge=min(min(uv.x,1.-uv.x)*m.box.z,min(uv.y,1.-uv.y)*m.box.w);
        alpha*=smoothstep(.0,1.5,edge-(grain*.9+.6*sin(uv.x*69.)));
    } else if(material>3.5 && material<4.5) {
        float2 dots=fract((local+float2(local.y*.20,0.))/5.4)-.5;
        float density=.11+.17*smoothstep(-.47,.49,uv.x-uv.y);
        float stipple=1.-smoothstep(density-.035,density+.035,length(dots));
        rgb*=1.-stipple*.30;
    } else if(material>4.5) {
        float beam=smoothstep(.1,.80,.5+.5*cos(uv.x*3.-m.finish.y*.16));
        rgb*=.80+.20*beam;
    }
    alpha*=m.ink.a;
    return float4(rgb*alpha,alpha);
}

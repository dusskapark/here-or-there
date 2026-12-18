#include <metal_stdlib>
using namespace metal;

struct Vertex {
    float3 position;
    float3 normal;
    float4 color;
};
struct Frame {
    float4x4 camera;
    float4x4 shadow;
    float4 right;  // w = horizontal span
    float4 up;     // w = vertical span
    float4 eye;    // w = depth range
    float4 light;  // w = shadow map world span
    float4 center; // w = shadow catcher elevation
    float4 pixel;  // xy = inverse resolution, z = outline width, w = interaction flag
};
struct Object {
    float4x4 model;
    float4x4 normal;
    float4 accent; // rgb = ink, w = selected
    float4 finish; // x = generated floor
};
struct Varying {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float4 color;
};
struct Surfaces {
    float4 color [[color(0)]];
    float4 geometry [[color(1)]];
};

vertex float4 studioShadow(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]],
                           constant Frame &f [[buffer(1)]], constant Object &obj [[buffer(2)]]) {
    return f.shadow * obj.model * float4(vertices[id].position, 1);
}

vertex Varying studioVertex(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]],
                            constant Frame &f [[buffer(1)]], constant Object &obj [[buffer(2)]]) {
    const Vertex v = vertices[id];
    float4 world = obj.model * float4(v.position, 1);
    return {f.camera * world, world.xyz, (obj.normal * float4(v.normal, 0)).xyz, v.color};
}

constant float2 taps[12] = {
    float2(.12,.11), float2(-.26,.08), float2(.03,-.38), float2(.27,.39),
    float2(-.52,-.15), float2(.56,-.32), float2(-.28,.62), float2(-.24,-.74),
    float2(.78,.36), float2(-.86,.24), float2(.43,-.85), float2(.21,.92)
};

float shadowAt(depth2d<float> map, constant Frame &f, float3 world, float3 normal, float radius, float bias) {
    float3 p = (f.shadow * float4(world, 1)).xyz;
    float2 uv = float2(.5, -.5) * p.xy + .5;
    if (any(uv <= 0) || any(uv >= 1) || p.z <= 0 || p.z >= 1) return 1;
    constexpr sampler pcf(coord::normalized, address::clamp_to_edge, filter::linear,
                          compare_func::less_equal);
    // Search for blockers and widen the light footprint with separation.
    // Project each tap back onto the receiver plane to avoid self-shadow.
    constexpr sampler nearest(coord::normalized, address::clamp_to_edge, filter::nearest);
    float3 side = normalize(cross(float3(0,1,0), f.light.xyz));
    float3 up = cross(f.light.xyz, side);
    float2 slope = float2(dot(side,normal), -dot(up,normal)) / max(.2, 2*dot(f.light.xyz, normal));
    float separation = 0;
    for (int i = 0; i < 6; ++i) {
        float2 d = taps[i*2] * .12 / f.light.w;
        float gap = p.z + dot(d,slope) - map.sample(nearest, uv + d);
        separation += saturate((gap - bias) * 2*f.light.w);
    }
    radius += .119 * smoothstep(0.0, 3.3, separation);
    float lit = 0;
    for (int i = 0; i < 12; ++i) {
        float2 d = taps[i] * radius / f.light.w;
        lit += map.sample_compare(pcf, uv + d, p.z + dot(d,slope) - bias);
        lit += map.sample_compare(pcf, uv - d, p.z - dot(d,slope) - bias);
    }
    return lit / 24;
}

// In generated rooms only, subtle staggered oak boards give a sense of scale.
// Widths are filtered in world units to avoid aliasing at overview zoom.
float timber(float2 metres) {
    float row = floor(metres.y / .16);
    float2 p = metres + float2(row * .516, 0);
    float2 plank = floor(p / float2(1.37,.16));
    float variation = fract(sin(dot(plank, float2(25.67, 51.44))) * 570.635);
    float2 edge = abs(fract(p / float2(1.37,.16) + .5) - .5) * float2(1.37,.16);
    float2 footprint = max(fwidth(metres), .001);
    float2 seam = 1 - smoothstep(float2(0), footprint, edge);
    float joints = max(seam.x / footprint.x, seam.y / footprint.y) * .0008;
    float grain = sin(740*metres.y + 3*sin(6*p.x + row) + variation*32);
    return .926 + .105*variation + .023*grain*(1-smoothstep(.002,.006,footprint.y)) - min(joints,.18);
}

fragment Surfaces studioShade(Varying v [[stage_in]], constant Frame &f [[buffer(1)]],
                               constant Object &obj [[buffer(2)]], depth2d<float> map [[texture(0)]]) {
    float3 n = normalize(v.normal);
    if (dot(n,f.eye.xyz) < 0) n = -n;
    const float3 sun = f.light.xyz;
    const float diffuse = saturate(dot(n, sun));
    const float vis = diffuse > 0 ? shadowAt(map, f, v.world + n * .004, n, .012,
                               (.003 + .008 * (1 - diffuse)) / f.light.w) : 1;
    float3 sky = mix(float3(.38,.34,.31), float3(.75,.778,.819), .5 + .5*n.y);
    float bounce = saturate(dot(n, normalize(float3(-.67,.2,.72))));
    float3 irradiance = sky + bounce * float3(.17,.16,.15) + diffuse * vis * float3(.525,.467,.394);
    float sheen = pow(saturate(dot(n, normalize(sun + f.eye.xyz))), 24.0) * .045 * vis;
    float3 color = max(v.color.rgb, 0.0) * irradiance + sheen;
    if (obj.finish.x > 1.5 && n.y > .95) {
        float wave = v.world.z + .004*sin(v.world.x * 12 + v.world.z * 17);
        float grain = sin(wave * 310) * .037 + cos(wave * 173) * .032;
        color *= .99 + grain * (1 - smoothstep(.004, .012, fwidth(v.world.z)));
    } else if (obj.finish.x > .5 && n.y > .98) {
        color *= timber(v.world.xz);
    }
    color = mix(color, obj.accent.rgb, obj.accent.w * .105);
    return {float4(color, v.color.a),
            float4(dot(n,f.right.xyz), dot(n,f.up.xyz), (v.position.z-.5)*f.eye.w, obj.accent.w)};
}

vertex float4 studioScreen(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
}

// Camera-space horizon sampling. Orthographic depth is linear and the pixel radius
// is specified in metres, so zooming in doesn't detach the contact shadow.
float contact(texture2d<float> geometry, float2 uv, float4 g, constant Frame &f) {
    constexpr sampler point(coord::normalized, address::clamp_to_edge, filter::nearest);
    const float3 n = float3(g.xy, sqrt(saturate(1 - dot(g.xy,g.xy))));
    const float2 scale = float2(f.right.w, f.up.w);
    const float2 pixelSize = scale * f.pixel.xy;
    float sum = 0;
    const int count = f.pixel.w > .5 ? 10 : 24;
    for (int k = 0; k < count; ++k) {
        float r = float(k + 1) / count;
        float angle = k * 2.39996323;
        float2 delta = float2(cos(angle), sin(angle)) * (.008 + .28*r*r);
        delta = round(delta / pixelSize) * pixelSize;
        float other = geometry.sample(point, uv + delta/scale).z;
        float3 v = float3(delta.x, -delta.y, g.z - other);
        float d2 = dot(v,v);
        sum += max(0.0, (dot(v,n) - .004) * rsqrt(d2 + .00005) - .055) * saturate(1 - d2*7);
    }
    return 1 - min(.47, sum * 2.02 / count);
}

fragment float4 studioComposite(float4 p [[position]], constant Frame &f [[buffer(1)]],
                                texture2d<float> albedo [[texture(0)]], texture2d<float> geometry [[texture(1)]],
                                depth2d<float> map [[texture(2)]], constant float4 &ink [[buffer(3)]],
                                constant uint &backdrop [[buffer(4)]]) {
    constexpr sampler point(coord::normalized, address::clamp_to_edge, filter::nearest);
    float2 uv = p.xy * f.pixel.xy;
    float4 pixel = albedo.sample(point, uv);
    float4 g = geometry.sample(point, uv);
    float3 base = pixel.rgb;
    if (backdrop == 2) {
        if (pixel.a <= 0) return float4(0);
        base /= pixel.a;
    } else if (pixel.a < 1) {
        float3 world = f.center.xyz + f.right.xyz * ((uv.x-.5) * f.right.w)
                                   + f.up.xyz * ((.5-uv.y) * f.up.w);
        world += f.eye.xyz * ((f.center.w - world.y) / f.eye.y);
        float shade = shadowAt(map, f, world, float3(0,1,0), backdrop == 1 ? .165 : .055, .0004);
        float3 paper;
        if (backdrop == 3) {
            // A neutral studio sweep gives dark and light pieces a readable silhouette.
            float glow = 1 - smoothstep(.08, .72, length(uv - float2(.5,.56)));
            paper = mix(float3(.056,.062,.076),float3(.23,.24,.26),glow);
            paper *= .58 + .42*shade;
        } else if (backdrop == 1) {
            // Graphite (#26252a in sRGB) with a warm pool of studio light.
            float glow = 1 - smoothstep(.10, .70, length(uv - float2(.53,.52)));
            float grain = fract(52.982 * fract(dot(p.xy,float2(.06711,.00584)))) - .5;
            paper = float3(.01938,.0185,.02315) + float3(.023,.019,.017)*glow;
            paper *= (.42 + .58*shade) * (1 + .047*grain);
        } else {
            paper = mix(float3(.938,.945,.954), float3(.735,.759,.798), uv.y);
            paper *= (.855 + .145*shade) * (1 - .105 * length(uv-.5));
        }
        base += paper * (1-pixel.a);
    }
    if (pixel.a > .94 && g.z < 999) base *= contact(geometry, uv, g, f);
    // Compress only the bright shoulder. The sRGB target handles display encoding.
    float3 excess = max(base - .77, 0.0);
    base = min(base, .77) + .23*excess / (.23 + excess);
    if (ink.w > 0) {
        float edge = 0;
        for (int i = 0; i < 8; ++i) {
            float a = i*.78539816;
            float2 d = float2(cos(a), sin(a))*f.pixel.xy*f.pixel.z;
            edge = max(edge, abs(g.w - geometry.sample(point, uv+d).w));
        }
        base = mix(base, ink.xyz, saturate(edge * 1.35));
    }
    if (backdrop == 2 && pixel.a < 1) {
        // The AppKit bitmap expects premultiplied sRGB bytes. The render
        // target itself encodes linear to sRGB, so premultiply in display space.
        float3 rgb = select(1.055 * pow(base, float3(1.0/2.4)) - .055, 12.92 * base, base < .0031308);
        rgb *= pixel.a;
        base = select(pow((rgb+.055)/1.055, float3(2.4)), rgb/12.92, rgb < .04045);
        return float4(base, pixel.a);
    }
    return float4(base,1);
}

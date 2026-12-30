/// Metal source, compiled when the renderer starts, so the app needs no separate shader library.
enum Shaders {
    static let source = """
#include <metal_stdlib>
using namespace metal;

struct Frame {
    float4x4 viewProjection;
    float4x4 mirrorViewProjection;
    float4x4 lightViewProjection;
    float4 camera;          // xyz eye, w time
    float4 light;           // xyz direction to the light, w shadow taps
    float4 viewport;        // width, height, reflection strength, board style
    float4 backdropInner;   // rgb, w 1 for the light look
    float4 backdropOuter;
    float4 options;         // x coordinates on, y black at the bottom, z shadow map size, w glow strength
    float4 accents[6];      // selected, move, capture, last, check, hint
    uint4 marks[16];        // one flag word per square
};

struct Instance {
    float4x4 model;
    float4 info;            // x material, y accent material, z alpha, w glow
    float4 tint;
};

struct VertexIn { float4 position; float4 normal; };

struct PieceOut {
    float4 position [[position]];
    float3 world;
    float3 local;
    float3 normal;
    float accent;
    float4 info [[flat]];
    float4 tint [[flat]];
};

// MARK: Noise

typedef texture3d<float> Volume;

static float hash31(float3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}

// Smooth noise read from a small repeating volume of random values, which is far cheaper than hashing eight corners.
static float noise3(Volume volume, float3 p) {
    constexpr sampler wrap(coord::normalized, filter::linear, address::repeat);
    float3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return volume.sample(wrap, (i + f + 0.5) / 64.0).r;
}

static float fbm(Volume volume, float3 p, int octaves) {
    float sum = 0.0, scale = 0.5;
    for (int i = 0; i < octaves; i++) {
        sum += noise3(volume, p) * scale;
        p = p * 2.03 + 17.1;
        scale *= 0.5;
    }
    return sum;
}

// Wood with growth rings along z and fine pores. The result runs from 0 (pale) to 1 (dark line).
static float wood(Volume volume, float3 p, float rings) {
    float warp = fbm(volume, p * float3(1.6, 1.6, 0.35), 3) * 1.5;
    float ring = fract((p.x * 0.9 + p.y * 0.55 + warp) * rings);
    ring = smoothstep(0.0, 0.7, ring) * (1.0 - smoothstep(0.82, 1.0, ring));
    float pores = noise3(volume, p * float3(70.0, 70.0, 5.0));
    return saturate(ring * 0.65 + pores * 0.22 + fbm(volume, p * float3(5.0, 5.0, 0.8), 2) * 0.3);
}

// MARK: Lighting

struct Surface {
    float3 albedo;
    float roughness;
    float metal;
    float clear;            // crystal
    float warmth;           // soft light carried through ivory
};

static float3 filmic(float3 x) {
    // ACES fit by Narkowicz.
    return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
}

// A photo studio: gradient walls, a big overhead soft box, two strip lights and a warm floor bounce.
static float3 studio(float3 d, float roughness, float bright) {
    float up = d.y * 0.5 + 0.5;
    float3 walls = mix(float3(0.085, 0.075, 0.07), float3(0.20, 0.235, 0.30), smoothstep(0.1, 0.95, up)) * mix(1.0, 1.75, bright);
    float soft = 0.04 + roughness * 0.55;
    float3 result = walls;
    float3 key = normalize(float3(-0.42, 0.80, 0.42));
    float3 u = normalize(cross(key, float3(0, 1, 0))), v = cross(key, u);
    float facing = dot(d, key);
    float2 q = float2(dot(d, u), dot(d, v)) / max(facing, 0.05);
    float box = smoothstep(0.42 + soft, 0.42 - soft, abs(q.x)) * smoothstep(0.30 + soft, 0.30 - soft, abs(q.y)) * step(0.0, facing);
    result += float3(1.0, 0.95, 0.87) * box * 3.1 / (1.0 + roughness * 2.6);
    float left = smoothstep(0.10 + soft, 0.10 - soft * 0.5, abs(d.z + 0.45)) * smoothstep(-0.05, 0.3, d.x) * smoothstep(-0.15, 0.25, d.y) * smoothstep(1.0, 0.65, d.y);
    result += float3(0.55, 0.74, 1.0) * left * 1.15 / (1.0 + roughness * 2.0);
    float back = smoothstep(0.55 - soft, 0.75 + soft, -d.z) * smoothstep(-0.05, 0.15, d.y) * smoothstep(0.7, 0.35, d.y);
    result += float3(0.80, 0.88, 1.0) * back * 0.75 / (1.0 + roughness * 1.5);
    return result;
}

static float3 brdf(Surface s, float3 n, float3 v, float3 l, float3 f0) {
    float3 h = normalize(v + l);
    float nl = saturate(dot(n, l)), nv = max(dot(n, v), 0.001), nh = saturate(dot(n, h)), vh = saturate(dot(v, h));
    float a = max(s.roughness * s.roughness, 0.02), a2 = a * a;
    float d = nh * nh * (a2 - 1.0) + 1.0;
    float ggx = a2 / (M_PI_F * d * d);
    float k = (s.roughness + 1.0) * (s.roughness + 1.0) / 8.0;
    float geometry = 1.0 / ((nl * (1.0 - k) + k) * (nv * (1.0 - k) + k) * 4.0);
    float3 fresnel = f0 + (1.0 - f0) * pow(1.0 - vh, 5.0);
    float3 diffuse = s.albedo * (1.0 - s.metal) * (1.0 - fresnel) / M_PI_F;
    float wrapped = saturate((dot(n, l) + s.warmth * 0.35) / (1.0 + s.warmth * 0.35));
    return diffuse * mix(float3(nl), float3(wrapped), s.warmth) + fresnel * min(ggx * geometry, 12.0) * nl;
}

static float shadowAt(constant Frame &frame, depth2d<float> map, float3 world, float3 n, float2 pixel, float share) {
    constexpr sampler compare(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
    constexpr sampler plain(coord::normalized, filter::nearest, address::clamp_to_edge);
    float facing = dot(n, frame.light.xyz);
    if (facing < -0.35) return 0.0;
    float slope = 1.0 - saturate(facing);
    float4 p = frame.lightViewProjection * float4(world + n * (0.012 + 0.022 * slope), 1);
    float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
    if (any(uv < 0.0) || any(uv > 1.0)) return 1.0;
    int taps = int(frame.light.w * share);
    float turn = 6.2832 * fract(52.9829189 * fract(dot(floor(pixel), float2(0.06711056, 0.00583715))));
    // Look for what blocks the light, then blur more the further away it is.
    float blockers = 0.0, depth = 0.0;
    int looks = share < 1.0 ? 6 : 8;
    for (int i = 0; i < looks; i++) {
        float r = sqrt((float(i) + 0.5) / float(looks)) * 0.016, a = float(i) * 2.399963 + turn;
        float z = map.sample(plain, uv + float2(cos(a), sin(a)) * r);
        if (z < p.z - 0.0008) { blockers += 1.0; depth += z; }
    }
    if (blockers < 0.5) return 1.0;
    if (blockers > float(looks) - 0.5) return 0.0;
    float gap = max(p.z - depth / blockers, 0.0);
    float radius = clamp(0.0011 + gap * 0.085, 0.0014, 0.0125);
    float lit = 0.0;
    for (int i = 0; i < taps; i++) {
        float r = sqrt((float(i) + 0.5) / float(taps)) * radius, a = float(i) * 2.399963 + turn;
        lit += map.sample_compare(compare, uv + float2(cos(a), sin(a)) * r, p.z - 0.0006);
    }
    return lit / float(taps);
}

static float3 shade(constant Frame &frame, Surface s, float3 n, float3 v, float shadow, float ambient, float reflectance) {
    float bright = frame.backdropInner.w;
    float3 f0 = mix(float3(0.045), s.albedo, s.metal);
    float nv = saturate(dot(n, v));
    float3 color = brdf(s, n, v, frame.light.xyz, f0) * float3(1.0, 0.93, 0.83) * 2.35 * shadow;
    color += brdf(s, n, v, normalize(float3(0.75, 0.45, 0.35)), f0) * float3(0.55, 0.70, 1.0) * 0.42 * ambient;
    color += brdf(s, n, v, normalize(float3(0.15, 0.35, -1.0)), f0) * float3(0.75, 0.85, 1.0) * 0.80 * ambient * reflectance;
    float3 sky = mix(float3(0.115, 0.095, 0.080), float3(0.215, 0.235, 0.275), n.y * 0.5 + 0.5) * mix(1.0, 1.45, bright);
    color += s.albedo * (1.0 - s.metal) * sky * ambient;
    float3 edge = f0 + (max(float3(1.0 - s.roughness), f0) - f0) * pow(1.0 - nv, 5.0);
    color += studio(reflect(-v, n), s.roughness, bright) * edge * ambient * (1.0 - s.roughness * 0.45) * reflectance;
    return color;
}

// MARK: Pieces

static Surface material(Volume volume, int id, float3 local, float side) {
    Surface s;
    s.metal = 0.0; s.clear = 0.0; s.warmth = 0.0;
    switch (id) {
    case 0: {                                   // ivory
        float grain = fbm(volume, local * float3(9.0, 2.2, 9.0) + 3.0, 3);
        s.albedo = mix(float3(0.63, 0.525, 0.365), float3(0.755, 0.665, 0.505), grain);
        s.roughness = 0.27; s.warmth = 1.0;
        break;
    }
    case 1: {                                   // obsidian
        float vein = smoothstep(0.56, 0.72, fbm(volume, local * 5.0 + 8.0, 3) * 1.07);
        s.albedo = mix(float3(0.022, 0.021, 0.024), float3(0.075, 0.056, 0.042), vein);
        s.roughness = 0.20;
        break;
    }
    case 2:                                     // brass
        s.albedo = float3(0.86, 0.62, 0.30); s.roughness = 0.24; s.metal = 1.0;
        break;
    case 3:                                     // clear crystal
        s.albedo = float3(0.80, 0.90, 0.97); s.roughness = 0.05; s.clear = 1.0;
        break;
    case 4:                                     // smoked crystal
        s.albedo = float3(0.10, 0.16, 0.30); s.roughness = 0.05; s.clear = 1.0;
        break;
    case 5: {                                   // boxwood
        float g = wood(volume, local * float3(2.2, 2.2, 1.0).xzy + side * 3.0, 3.4);
        s.albedo = mix(float3(0.80, 0.58, 0.32), float3(0.55, 0.335, 0.14), g);
        s.roughness = 0.34;
        break;
    }
    case 6: {                                   // rosewood
        float g = wood(volume, local * float3(2.2, 2.2, 1.0).xzy + side * 3.0, 4.0);
        s.albedo = mix(float3(0.20, 0.072, 0.034), float3(0.055, 0.020, 0.012), g);
        s.roughness = 0.29;
        break;
    }
    case 7:                                     // silver
        s.albedo = float3(0.86, 0.87, 0.89); s.roughness = 0.22; s.metal = 1.0;
        break;
    case 8:                                     // warm gold on ivory
        s.albedo = float3(0.83, 0.52, 0.17); s.roughness = 0.30; s.metal = 1.0;
        break;
    case 9: {                                   // explorer light amber enamel
        float n = fbm(volume, local * 2.2 + side * 4.0, 3);
        s.albedo = mix(float3(0.88, 0.70, 0.36), float3(0.70, 0.49, 0.19), n);
        s.roughness = 0.22;
        break;
    }
    case 10: {                                  // explorer deep jade enamel
        float n = fbm(volume, local * 2.4 + side * 5.0, 3);
        s.albedo = mix(float3(0.09, 0.31, 0.25), float3(0.032, 0.145, 0.115), n);
        s.roughness = 0.20;
        break;
    }
    default:                                    // glowing marker
        s.albedo = float3(1.0); s.roughness = 0.5;
        break;
    }
    return s;
}

vertex PieceOut pieceVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device VertexIn *vertices [[buffer(0)]],
                            constant Frame &frame [[buffer(1)]], constant Instance *instances [[buffer(2)]], constant uint &mirrored [[buffer(3)]]) {
    VertexIn in = vertices[vid];
    constant Instance &item = instances[iid];
    float4 world = item.model * float4(in.position.xyz, 1);
    PieceOut out;
    out.position = (mirrored ? frame.mirrorViewProjection : frame.viewProjection) * world;
    out.world = world.xyz;
    out.local = in.position.xyz;
    out.normal = (item.model * float4(in.normal.xyz, 0)).xyz;
    out.accent = in.position.w;
    out.info = item.info;
    out.tint = item.tint;
    return out;
}

fragment float4 pieceFragment(PieceOut in [[stage_in]], constant Frame &frame [[buffer(1)]], constant uint &mirrored [[buffer(3)]],
                              depth2d<float> shadowMap [[texture(0)]], Volume volume [[texture(4)]]) {
    int id = int((in.accent > 0.5 ? in.info.y : in.info.x) + 0.5);
    if (id >= 20) return float4(in.tint.rgb * in.info.z, in.info.z);
    float3 n = normalize(in.normal);
    float3 eye = frame.camera.xyz;
    if (mirrored) eye.y = -eye.y;
    float3 v = normalize(eye - in.world);
    if (dot(n, v) < 0.0) n = normalize(n - v * dot(n, v) * 1.02);
    Surface s = material(volume, id, in.local, in.info.w);
    // Close to the board less light arrives from below.
    float ambient = mix(0.42, 1.0, smoothstep(-0.02, 0.42, in.world.y + max(n.y, 0.0) * 0.12));
    float shadow = shadowAt(frame, shadowMap, in.world, n, in.position.xy, 0.6);   // curved surfaces hide the coarser blur
    float3 color = shade(frame, s, n, v, shadow, ambient, 1.0);
    float alpha = in.info.z;
    if (s.clear > 0.5) {
        float bright = frame.backdropInner.w;
        float nv = saturate(dot(n, v));
        float rim = pow(1.0 - nv, 3.0);
        float3 bent = refract(-v, n, 1.0 / 1.5);
        float3 through = studio(bent, 0.10, bright) * s.albedo * 1.15 + studio(reflect(bent, -n), 0.05, bright) * s.albedo * 0.45;
        color = through * mix(0.55, 1.0, shadow) + studio(reflect(-v, n), 0.03, bright) * (0.05 + 0.95 * rim) + s.albedo * 0.10;
        float3 h = normalize(v + frame.light.xyz);
        color += pow(saturate(dot(n, h)), 340.0) * 7.0 * shadow;
        alpha *= mix(0.80, 0.98, rim);
    }
    float3 mapped = filmic(color);
    return float4(mapped * alpha, alpha);
}

// MARK: Marks behind pieces

struct HiddenOut { float4 position [[position]]; float2 local; float capture [[flat]]; };

vertex HiddenOut hiddenMarkVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4 *squares [[buffer(0)]], constant Frame &frame [[buffer(1)]]) {
    HiddenOut out;
    out.local = float2(vid & 1 ? 0.5 : -0.5, vid & 2 ? 0.5 : -0.5);
    out.position = frame.viewProjection * float4(squares[iid].x + out.local.x, 0.006, squares[iid].z + out.local.y, 1);
    out.capture = squares[iid].w;
    return out;
}

fragment float4 hiddenMarkFragment(HiddenOut in [[stage_in]], constant Frame &frame [[buffer(1)]]) {
    float r = length(in.local), px = max(fwidth(r), 0.0008);
    if (in.capture > 0.5) {
        float ring = 1.0 - smoothstep(0.028 - px, 0.028 + px, abs(r - 0.430));
        float a = ring * 0.26;
        return float4(frame.accents[2].rgb * a, a);
    }
    float dot = 1.0 - smoothstep(0.135 - px, 0.135 + px, r), halo = 1.0 - smoothstep(0.014 - px, 0.014 + px, abs(r - 0.190));
    float a = max(dot * 0.62, halo * 0.85);
    return float4(mix(frame.accents[1].rgb, float3(0.75, 0.93, 1.0), halo) * a, a);
}

// MARK: Shadow map

vertex float4 shadowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device VertexIn *vertices [[buffer(0)]],
                           constant Frame &frame [[buffer(1)]], constant Instance *instances [[buffer(2)]]) {
    return frame.lightViewProjection * (instances[iid].model * float4(vertices[vid].position.xyz, 1));
}

// MARK: Backdrop and table

struct ScreenOut { float4 position [[position]]; float2 uv; };

vertex ScreenOut backdropVertex(uint vid [[vertex_id]]) {
    float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
    ScreenOut out;
    out.position = float4(p, 1.0, 1.0);
    out.uv = p;
    return out;
}

static float3 backdrop(constant Frame &frame, float2 pixel) {
    float2 uv = pixel / frame.viewport.xy * 2.0 - 1.0;
    uv.x *= min(frame.viewport.x / frame.viewport.y, 1.8) * 0.62;
    float t = smoothstep(0.05, 1.35, length(uv - float2(0.0, -0.12)));
    float3 color = mix(frame.backdropInner.rgb, frame.backdropOuter.rgb, t);
    // A little noise keeps the gradient free of bands.
    return color + (hash31(float3(pixel, 1.0)) - 0.5) / 255.0;
}

fragment float4 backdropFragment(ScreenOut in [[stage_in]], constant Frame &frame [[buffer(1)]]) {
    return float4(backdrop(frame, in.position.xy), 1.0);
}

struct TableOut { float4 position [[position]]; float3 world; };

vertex TableOut tableVertex(uint vid [[vertex_id]], constant Frame &frame [[buffer(1)]]) {
    float2 p = float2(vid & 1 ? 1.0 : -1.0, vid & 2 ? 1.0 : -1.0) * 16.0;
    TableOut out;
    out.world = float3(p.x, -0.46, p.y);
    out.position = frame.viewProjection * float4(out.world, 1);
    return out;
}

fragment float4 tableFragment(TableOut in [[stage_in]], constant Frame &frame [[buffer(1)]]) {
    float bright = frame.backdropInner.w;
    // A wide soft shadow away from the light, and a tight dark line where the board touches the table.
    float2 q = abs(in.world.xz - float2(0.34, -0.22)) - 4.50, c = abs(in.world.xz) - 4.66;
    float wide = max(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0), 0.0), close = max(length(max(c, 0.0)) + min(max(c.x, c.y), 0.0), 0.0);
    float light = (1.0 - exp(-wide * 1.15) * mix(0.72, 0.46, bright)) * (1.0 - exp(-close * 6.5) * mix(0.80, 0.55, bright));
    // The lamp lights a pool on the table that ends long before the table does.
    float far = length(in.world.xz - float2(-1.2, 0.8)) / 15.0;
    float pool = pow(saturate(1.0 - far * far), 2.0) * mix(0.60, 0.35, bright);
    float3 table = mix(float3(0.030, 0.042, 0.070), float3(0.86, 0.89, 0.94), bright);
    return float4(table * pool * light, 1.0 - light * (1.0 - pool));
}

// MARK: Board

struct BoardOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
};

vertex BoardOut boardVertex(uint vid [[vertex_id]], const device VertexIn *vertices [[buffer(0)]], constant Frame &frame [[buffer(1)]]) {
    BoardOut out;
    out.world = vertices[vid].position.xyz;
    out.normal = vertices[vid].normal.xyz;
    out.position = frame.viewProjection * float4(out.world, 1);
    return out;
}

static float band(float d, float width, float pixel) { return 1.0 - smoothstep(width - pixel, width + pixel, d); }

fragment float4 boardFragment(BoardOut in [[stage_in]], constant Frame &frame [[buffer(1)]], depth2d<float> shadowMap [[texture(0)]],
                              texture2d<float> mirror [[texture(1)]], texture2d<float> glyphs [[texture(2)]], Volume volume [[texture(4)]]) {
    float3 p = in.world;
    float3 n = normalize(in.normal);
    float3 v = normalize(frame.camera.xyz - p);
    int style = int(frame.viewport.w + 0.5);
    float px = max(length(fwidth(p.xz)) * 0.75, 0.0008);
    float edge = max(abs(p.x), abs(p.z));
    bool playing = edge < 4.0 && n.y > 0.9;

    Surface s;
    s.metal = 0.0; s.clear = 0.0; s.warmth = 0.0;
    float polish = 1.0;
    float3 glow = float3(0.0);
    float cover = 0.0;
    float contact = 1.0;

    // Frame wood runs along each side, with mitred corners.
    bool along = abs(p.x) > abs(p.z);
    float3 grain = along ? float3(p.x, p.y, p.z) : float3(p.z + 9.0, p.y, p.x);
    float3 frameLight, frameDark, squareLight, squareDark;
    float w = playing ? 0.0 : wood(volume, grain * float3(1.7, 1.7, 0.55), 2.1);
    if (style == 0) { frameLight = float3(0.36, 0.185, 0.095); frameDark = float3(0.155, 0.070, 0.036); }
    else if (style == 1) { frameLight = float3(0.060, 0.064, 0.078); frameDark = float3(0.030, 0.032, 0.040); }
    else if (style == 2) { frameLight = float3(0.27, 0.130, 0.062); frameDark = float3(0.105, 0.046, 0.024); }
    else { frameLight = float3(0.075, 0.175, 0.145); frameDark = float3(0.030, 0.085, 0.070); }
    s.albedo = mix(frameLight, frameDark, w);
    s.roughness = style == 1 ? 0.24 : 0.33 + w * 0.12;

    if (playing) {
        float2 cell = clamp(floor(p.xz + 4.0), 0.0, 7.0);
        float2 local = fract(p.xz + 4.0) - 0.5;
        int column = int(cell.x), row = 7 - int(cell.y);
        bool light = ((column + row) & 1) == 1;
        float seed = hash31(float3(cell, 4.0));
        // Each square is its own piece of veneer or stone.
        float3 q = float3(p.x + seed * 21.0, seed * 13.0, p.z + seed * 7.0);
        if (style == 1) {
            float vein = fbm(volume, q * 1.6, 4), thin = 1.0 - smoothstep(0.0, 0.035, abs(fbm(volume, q * 0.9 + 5.0, 4) - 0.48));
            squareLight = mix(float3(0.42, 0.45, 0.50), float3(0.56, 0.59, 0.63), vein) + thin * 0.06;
            squareDark = mix(float3(0.020, 0.024, 0.036), float3(0.050, 0.058, 0.080), vein) + thin * float3(0.05, 0.06, 0.09);
            s.roughness = 0.17; polish = 1.35;
        } else {
            float g = wood(volume, float3(q.z * 0.9, q.y, q.x * 0.5), 1.5);
            if (style == 0) {
                squareLight = mix(float3(0.70, 0.52, 0.335), float3(0.51, 0.345, 0.195), g);
                float slate = fbm(volume, q * float3(2.4, 2.0, 7.0), 4);
                squareDark = mix(float3(0.070, 0.090, 0.128), float3(0.145, 0.172, 0.222), slate);
                s.roughness = light ? 0.29 : 0.34;
            } else if (style == 2) {
                squareLight = mix(float3(0.80, 0.635, 0.43), float3(0.655, 0.475, 0.28), g);
                squareDark = mix(float3(0.285, 0.138, 0.066), float3(0.125, 0.055, 0.028), wood(volume, float3(q.z, q.y, q.x * 0.5), 2.2));
                s.roughness = 0.29;
            } else {
                float stone = fbm(volume, q * 1.8, 4);
                squareLight = mix(float3(0.80, 0.75, 0.58), float3(0.70, 0.64, 0.48), stone);
                squareDark = mix(float3(0.085, 0.245, 0.195), float3(0.045, 0.155, 0.125), stone);
                s.roughness = 0.25;
            }
        }
        // Neighbouring squares blend within one pixel, and the joint between them is a fine dark line that fades with distance.
        float seam = 0.5 - max(abs(local.x), abs(local.y));
        float2 step2 = max(fwidth(p.xz), 0.0006);
        float joint = min((0.5 - abs(local.x)) / step2.x, (0.5 - abs(local.y)) / step2.y);
        float own = 0.5 + 0.5 * saturate(joint);
        float fine = seam / max(joint, 0.001);
        s.albedo = mix(light ? squareDark : squareLight, light ? squareLight : squareDark, own) * (0.94 + seed * 0.12);
        s.albedo *= 1.0 - 0.55 * saturate(0.010 / fine) * (1.0 - smoothstep(0.003, 0.009 + fine, seam));

        int square = row * 8 + column;
        uint flags = frame.marks[square >> 2][square & 3];
        if (flags != 0u) {
            float r = length(local), strong = frame.options.w;
            if (flags & 256u) contact = 1.0 - 0.62 * exp(-max(r - 0.30, 0.0) * 13.0);   // a piece stands here
            float insideSquare = smoothstep(0.0, 0.02 + px, seam - 0.006);
            if (flags & 8u) {               // last move
                float3 c = frame.accents[3].rgb;
                float rim = 1.0 - smoothstep(0.0, 0.17, seam);
                cover = max(cover, 0.0);
                s.albedo = mix(s.albedo, c, (0.20 + rim * 0.42) * insideSquare);
                glow += c * (0.05 + rim * 0.13) * insideSquare;
            }
            if (flags & 16u) {              // king in check
                float3 c = frame.accents[4].rgb;
                float body = exp(-r * r * 5.0);
                s.albedo = mix(s.albedo, c, 0.75 * body);
                glow += c * body * 0.75 * strong;
            }
            if (flags & 1u) {               // selected piece
                float3 c = frame.accents[0].rgb;
                float ring = band(abs(r - 0.425), 0.020, px);
                glow += c * (ring * 1.0 + exp(-abs(r - 0.425) * 17.0) * 0.42) * strong;
                cover = max(cover, ring * 0.9);
                s.albedo = mix(s.albedo, c, 0.14 * insideSquare);
            }
            if (flags & 2u) {               // quiet move
                float3 c = frame.accents[1].rgb;
                float dot = band(r, 0.125, px);
                float halo = band(abs(r - 0.185), 0.009, px);
                glow += c * (dot * 0.92 + halo * 0.55 + exp(-max(r - 0.125, 0.0) * 14.0) * 0.24) * strong;
                cover = max(cover, dot * 0.9);
            }
            if (flags & 4u) {               // capture
                float3 c = frame.accents[2].rgb;
                float ring = band(abs(r - 0.430), 0.030, px);
                glow += c * (ring * 1.05 + exp(-abs(r - 0.430) * 14.0) * 0.46) * strong;
                cover = max(cover, ring * 0.92);
            }
            if (flags & 32u) {              // hint squares
                float3 c = frame.accents[5].rgb;
                float ring = band(abs(r - 0.455), 0.017, px);
                glow += c * (ring * 1.0 + exp(-abs(r - 0.455) * 18.0) * 0.30) * strong;
                cover = max(cover, ring * 0.9);
            }
            if (flags & 64u) {              // pointer
                float line = smoothstep(0.045, 0.030, seam) * insideSquare;
                glow += float3(0.75, 0.85, 1.0) * line * 0.38 * strong;
            }
            if (flags & 512u) {             // coach suggested square (green ring)
                float ring = exp(-pow((r - 0.38) * 18.0, 2.0));
                float3 gc = float3(0.22, 0.85, 0.48);
                s.albedo = mix(s.albedo, gc, ring * 0.55 * insideSquare);
                glow += gc * ring * 0.45 * strong * insideSquare;
            }
            if (flags & 1024u) {            // coach risky square (coral ring)
                float ring = exp(-pow((r - 0.38) * 18.0, 2.0));
                float3 rc = float3(1.0, 0.34, 0.26);
                s.albedo = mix(s.albedo, rc, ring * 0.55 * insideSquare);
                glow += rc * ring * 0.45 * strong * insideSquare;
            }
            if (flags & 128u) {             // keyboard cursor
                float line = band(abs(seam - 0.045), 0.022, px) * step(0.22, min(abs(local.x), abs(local.y)));
                glow += float3(1.0, 0.93, 0.70) * line * 1.1;
                cover = max(cover, line);
            }
        }
    } else if (n.y > 0.5) {
        // Metal inlay around the playing field.
        float inlay = band(abs(edge - 4.055), 0.021, max((along ? fwidth(p.x) : fwidth(p.z)) * 0.75, 0.0008));
        float3 metal = style == 1 ? float3(0.72, 0.76, 0.82) : float3(0.84, 0.62, 0.32);
        s.albedo = mix(s.albedo * mix(0.35, 1.0, smoothstep(4.0, 4.03, edge)), metal, inlay);
        s.metal = inlay; s.roughness = mix(s.roughness, 0.28, inlay);

        if (frame.options.x > 0.5) {
            // Files on the near and far sides, ranks on the left and right, all upright for whoever looks at the board.
            constexpr sampler smooth(coord::normalized, filter::linear, mip_filter::linear, address::clamp_to_zero);
            bool files = abs(p.z) > abs(p.x);
            float2 at = files ? float2(p.x, p.z) : float2(p.z, p.x);
            float index = floor(at.x + 4.0);
            if (index >= 0.0 && index < 8.0 && abs(at.y) > 4.10) {
                float2 g = float2(fract(at.x + 4.0) - 0.5, abs(at.y) - 4.365);
                float2 uv;
                int glyph;
                bool flip;
                if (files) {
                    glyph = int(index);
                    flip = frame.camera.z < 0.0;
                    uv = float2(g.x, p.z > 0.0 ? g.y : -g.y);
                } else {
                    glyph = 8 + 7 - int(index);
                    flip = frame.camera.z < 0.0;
                    uv = float2(p.x > 0.0 ? g.y : -g.y, g.x);
                }
                if (flip) uv = -uv;
                uv = uv / 0.42 + 0.5;
                if (all(uv > 0.0) && all(uv < 1.0)) {
                    float2 grad = float2(1.0 / 16.0, 1.0) / 0.42;
                    float2 dx = float2(length(dfdx(p.xz)), 0.0), dy = float2(0.0, length(dfdy(p.xz)));
                    float ink = glyphs.sample(smooth, float2((float(glyph) + uv.x) / 16.0, uv.y), gradient2d(dx * grad * 0.7, dy * grad * 0.7)).r;
                    float3 paint = style == 1 ? float3(0.74, 0.79, 0.86) : float3(0.90, 0.76, 0.54);
                    s.albedo = mix(s.albedo, paint, ink * 0.92);
                    s.roughness = mix(s.roughness, 0.5, ink);
                }
            }
        }
    }

    float shadow = shadowAt(frame, shadowMap, p, n, in.position.xy, 1.0);
    // At low angles a polished board would show only glare, so its reflections fade and the squares stay readable.
    float graze = 1.0 - saturate(dot(n, v));
    float ambient = n.y > 0.5 ? contact : mix(0.30, 1.0, smoothstep(-0.46, -0.10, p.y));
    float3 color = shade(frame, s, n, v, shadow, ambient, n.y > 0.9 ? 0.42 * mix(1.0, 0.07, pow(graze, 2.0)) : 0.8);
    color *= mix(1.0, contact, 0.45);
    if (n.y > 0.9) {
        // Mirror image of the pieces, slightly blurred and stronger at low angles.
        constexpr sampler smooth(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 uv = in.position.xy / frame.viewport.xy;
        float2 blur = float2(1.6, 2.6) / frame.viewport.xy * (1.0 + s.roughness * 5.0) * (frame.viewport.y / 900.0);
        float4 image = mirror.sample(smooth, uv) * 0.28;
        image += mirror.sample(smooth, uv + blur * float2(1.0, 0.5)) * 0.18 + mirror.sample(smooth, uv - blur * float2(1.0, 0.5)) * 0.18;
        image += mirror.sample(smooth, uv + blur * float2(-0.6, 1.2)) * 0.18 + mirror.sample(smooth, uv - blur * float2(-0.6, 1.2)) * 0.18;
        float fresnel = 0.13 + 0.26 * pow(graze, 4.0);
        float amount = saturate(fresnel * polish) * frame.viewport.z * (1.0 - cover);
        float3 sky = studio(reflect(-v, n), s.roughness, frame.backdropInner.w) * 0.25;
        color = mix(color, color * (1.0 - image.a * amount) + image.rgb * amount * 1.05, 1.0) - sky * amount * image.a * 0.3;
        color = max(color, 0.0);
    }
    color = color * (1.0 - cover * 0.8) + glow;
    return float4(filmic(color), 1.0);
}
"""
}

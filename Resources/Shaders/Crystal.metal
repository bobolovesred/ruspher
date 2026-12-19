// CrystalizedBall — native Metal port for Ruspher.
//
// Derived from the React Bits "CrystalizedBall" WebGL component
// (© David Haz, MIT + Commons Clause). See Resources/ThirdParty/REACT_BITS_LICENSE.md.
//
// Passes:
//   1. field      — additive 2D electric rim, halo and arc filaments into an RGBA16F target
//   2. dust       — additive point-sprite particles into the same target
//   3. composite  — HDR soften + premultiplied alpha to the drawable
//
// The shaders are compiled at runtime because the project only requires
// Command Line Tools (which do not ship the offline `metal` compiler).

#include <metal_stdlib>
using namespace metal;

// MARK: - Shared types

struct CrystalFieldUniforms {
    float2 center;
    float2 viewport;
    float2 drawable;
    float radius;
    float dpr;
    float line;
    float time;
    float frame;
    float bins;
    float strands;
    float crackle;
    float flares;
    float glow;
    float haze;
    float fill;
    float presence;
    float unfold;
    float bloom;
    float inside;
    float encode;
    float3 rim;
    float3 rimHot;
    float3 rimMid;
    float3 rimDeep;
    float3 spark;
    float3 sparkGlow;
    float3 hazeColor;
    float3 edgeColor;
    float4 heat;
};

struct CrystalDustParticle {
    float4 home;
    float4 seed;
};

struct CrystalDustUniforms {
    float dustTime;
    float2 turn;
    float motion;
    float fill;
    float radius;
    float dpr;
    float depth;
    float twinkle;
    float pointScale;
    float reveal;
    float encode;
    float shape;
    float2 viewport;
    float3 rimTone;
};

struct CrystalCompositeUniforms {
    float light;
    float decode;
};

struct FSOut {
    float4 position [[position]];
    float2 uv;
};

struct DustVertexOut {
    float4 position [[position]];
    float3 color;
    float size [[flat]];
    float pointSize [[point_size]];
};

struct DustFragmentIn {
    float3 color;
    float size [[flat]];
};

// MARK: - Hashing (mirrors the WebGL hashChunk exactly)

uint scramble(uint v) {
    v = v * 747796405u + 2891336453u;
    uint w = ((v >> ((v >> 28u) + 4u)) ^ v) * 277803737u;
    return (w >> 22u) ^ w;
}

float random(uint v) {
    return float(scramble(v)) * (1.0 / 4294967295.0);
}

// MARK: - Fullscreen pass

vertex FSOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));
    FSOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = p;
    return out;
}

// MARK: - Field pass

constant float PI = 3.14159265;
constant float TAU = 6.28318531;
constant float4 AMPS = float4(0.35, 0.3, 0.22, 0.13);

float bell(float d, float w) {
    float x = d / w;
    return exp(-x * x);
}

float pool(float2 q, float fill) {
    float t = length(q - float2(0.0, mix(-1.0, -0.66, fill))) / mix(0.8, 1.35, fill);
    return t < 0.6 ? mix(0.5, 0.22, t / 0.6)
                   : mix(0.22, 0.0, clamp((t - 0.6) / 0.4, 0.0, 1.0));
}

fragment float4 fieldFragment(
    FSOut in [[stage_in]],
    constant CrystalFieldUniforms &u [[buffer(0)]],
    constant float4 *harmonics [[buffer(1)]],
    constant float4 *rates [[buffer(2)]],
    constant float4 *phases [[buffer(3)]],
    constant float4 *flareHarmonics [[buffer(4)]],
    constant float4 *flareRates [[buffer(5)]],
    constant float4 *flarePhases [[buffer(6)]],
    constant float4 *arcs [[buffer(7)]]
) {
    // WebGL's gl_FragCoord has a bottom-left origin; Metal's position is
    // top-left. Flip, then work in CSS points exactly like the original.
    float2 frag = float2(in.position.x, u.drawable.y - in.position.y) / u.dpr;
    float2 p = frag - u.center;

    float r = length(p);
    float R = u.radius;
    float theta = atan2(p.y, p.x);
    float lift = p.y / max(r, 1e-3);
    float topDim = 1.0 - 0.35 * pow(max(lift, 0.0), 1.5);
    float3 col = float3(0.0);
    float hot = 0.0;
    uint frame = uint(u.frame);

    if (r < R) {
        float2 q = p / R;
        float chord = sqrt(max(1.0 - dot(q, q), 0.0));
        float haze = pool(q, u.fill) * (0.55 + 0.45 * chord);
        col += u.hazeColor * haze * u.haze * u.inside;
        float e = length(q - float2(0.0, 0.2)) / 1.2;
        float edge = 0.5 * pow(smoothstep(0.62, 1.0, e), 1.4);
        col += u.edgeColor * edge * u.inside * (0.5 + 0.5 * u.haze);
    }

    float dr = r - R;
    float halo = 1.0 - smoothstep(R * 0.035, R * 0.078, abs(dr - R * 0.0213));
    col += u.rimDeep * 0.26 * halo * topDim * u.glow * u.bloom;
    col += u.rim * 0.16 * bell(dr + R * 0.0383, R * 0.026) * u.glow * u.bloom;
    col += u.rim * 0.32 * bell(dr, max(R * 0.0117, u.line)) * u.presence * u.unfold;

    float d0 = theta - u.heat.x + PI;
    d0 -= TAU * floor(d0 / TAU);
    float delta = d0 - PI;
    float heat = u.heat.z * u.heat.y * exp(-delta * delta / 0.3);
    float crackle = u.crackle + heat * 0.9;
    float amp = R * (0.012 + 0.036 * crackle) * u.unfold;
    float jitterAmp = R * (0.004 + 0.009 * u.crackle) * u.unfold * (1.0 + heat * 0.3);
    float flareAmp = R * (0.030 + 0.052 * crackle) * u.flares * 1.35 * u.unfold;

    if (abs(dr) < amp * 2.0 + flareAmp + R * 0.3) {
        float binStep = TAU / u.bins;
        float binPos = (theta + PI) / binStep;
        float bin0 = floor(binPos);
        float binF = binPos - bin0;
        float th0 = bin0 * binStep - PI;
        float th1 = th0 + binStep;
        uint b0 = uint(fmod(bin0, u.bins));
        uint b1 = uint(fmod(bin0 + 1.0, u.bins));
        float gain = min(1.0, 2.4 / max(u.strands, 1.0));

        for (uint k = 0; k < 8u; ++k) {
            if (float(k) >= u.strands) break;

            float4 m = harmonics[k];
            float4 lead = rates[k] * u.time + phases[k];
            float wave0 = dot(AMPS, sin(m * th0 + lead));
            float wave1 = dot(AMPS, sin(m * th1 + lead));
            uint salt = k * 1013u + frame * 7919u;
            float4 shape = flareHarmonics[k];
            float4 look = flareRates[k];
            float4 toneParams = flarePhases[k];

            float a = amp * shape.w;
            float off0 = a * wave0 + jitterAmp * (random(b0 + salt) - 0.5);
            float off1 = a * wave1 + jitterAmp * (random(b1 + salt) - 0.5);
            float rc = R + mix(off0, off1, binF);
            float grade = (off1 - off0) / (binStep * max(r, 1.0));
            float d = abs(r - rc) * rsqrt(1.0 + grade * grade);

            float swell = 0.8 + 0.4 * (0.5 + 0.5 * sin(3.0 * theta + u.time * 0.7 + toneParams.x * 1.7));
            float width = u.line * look.w * swell * (1.0 + heat * 0.25);
            float core = exp(-d * d / (width * width));
            float sheath = exp(-d * d / (width * width * 3.0));
            float bright = toneParams.w * (1.0 + heat * 0.45) * u.presence;
            col += (u.rimHot * core * 0.8 + u.rim * sheath * 0.32) * bright;
            hot += core * bright;

            float3 fargs = shape.xyz * theta + look.xyz * u.time + toneParams.xyz;
            float flare = max(0.0, (sin(fargs.x) + sin(fargs.y) + sin(fargs.z)) / 3.0);
            flare = (flare * flare + heat * 0.35) * flareAmp;

            float dw = abs(r - rc - flare);
            float dm = abs(r - rc - flare * 0.6);
            float dn = abs(r - rc - flare * 0.25);
            float3 glow = u.rimDeep * (0.05 * bell(dw, R * 0.066) + 0.19 * bell(dw, R * 0.04));
            glow += u.rimMid * 0.35 * bell(dm, R * 0.023) + u.rim * 0.48 * bell(dn, R * 0.011);
            col += glow * gain * topDim * u.glow * u.bloom * (1.0 + heat * 1.4);
        }
    }

    for (uint i = 0; i < 4u; ++i) {
        float4 arc = arcs[i];
        if (arc.w <= 0.002) continue;

        float mid = arc.x + arc.y * 0.5;
        float2 arcCenter = R * 0.93 * float2(cos(mid), sin(mid));
        if (length(p - arcCenter) > R * (abs(arc.y) * 0.6 + 0.1) + 12.0) continue;

        float ar = R * 0.955;
        float2 a0 = ar * float2(cos(arc.x), sin(arc.x));
        float2 a2 = ar * float2(cos(arc.x + arc.y), sin(arc.x + arc.y));
        float2 a1 = R * (0.955 - arc.z) * float2(cos(mid), sin(mid));
        float dmin = 1e5;
        float along = 0.0;
        float2 prev = a0;

        for (int s = 1; s <= 10; ++s) {
            float uu = float(s) / 10.0;
            float2 b = mix(mix(a0, a1, uu), mix(a1, a2, uu), uu);
            float2 pa = p - prev;
            float2 ba = b - prev;
            float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-5), 0.0, 1.0);
            float dist = length(pa - ba * h);
            if (dist < dmin) {
                dmin = dist;
                along = (float(s) - 1.0 + h) / 10.0;
            }
            prev = b;
        }

        float taper = sqrt(max(sin(PI * along), 0.0));
        float arcWidth = u.line * (0.55 + 0.6 * taper);
        float arcCore = exp(-dmin * dmin / (arcWidth * arcWidth));
        float arcGlow = exp(-dmin * dmin / (arcWidth * arcWidth * 12.0));
        col += (u.spark * 0.95 * arcCore + u.sparkGlow * 0.4 * arcGlow) * arc.w * taper;
        hot += arcCore * arc.w * taper * 0.6;
    }

    return float4(col, hot) * u.encode;
}

// MARK: - Dust simulation (CPU-generated home/seed, GPU drift)

struct SettleResult {
    float3 p;
    float spread;
};

SettleResult settle(float3 p, float fill) {
    float bend = exp2((0.5 - fill) * 1.8);
    float h = clamp((p.y + 1.0) * 0.5, 0.0, 1.0);
    float y = 2.0 * pow(h, bend) - 1.0;
    float from = sqrt(max(1.0 - p.y * p.y, 1e-4));
    float to = sqrt(max(1.0 - y * y, 0.0));
    float spread = clamp(bend * pow(max(h, 1e-3), bend - 1.0) * to / from, 0.25, 1.0);
    return { float3(p.x * (to / from), y, p.z * (to / from)), spread };
}

struct DriftResult {
    float3 p;
    float life;
    float spread;
};

DriftResult drift(float4 home, float4 seed, uint id,
                  float dustTime, float2 turn, float motion, float fill) {
    SettleResult s = settle(home.xyz, fill);
    float3 p = s.p;
    float t = dustTime;
    float u = fract(t / seed.z + seed.y);
    float life = sin(PI * u);
    float travel = seed.w;

    if (motion < 0.5) {
        p.y += travel * (u - 0.5);
    } else if (motion < 1.5) {
        p.y -= travel * (u - 0.5);
    } else if (motion < 2.5) {
        p += 0.045 * float3(
            sin(t * 0.37 + seed.y * 17.0) + 0.5 * sin(t * 0.83 + seed.z * 5.0),
            sin(t * 0.29 + seed.z * 11.0) + 0.5 * sin(t * 0.61 + seed.w * 7.0),
            sin(t * 0.33 + seed.w * 23.0)
        );
    } else {
        float loop = t * (0.6 + 0.9 * random(id * 7u + 3u)) * (random(id * 7u + 10u) < 0.5 ? -1.0 : 1.0) + seed.y * TAU;
        p.xy += (0.025 + 0.05 * random(id * 7u + 16u)) * float2(cos(loop), sin(loop));
    }

    float wobble = 0.002 + 0.006 * random(id * 7u + 1u);
    float w1 = 0.8 + 2.4 * random(id * 7u + 2u);
    float w2 = 0.8 + 2.4 * random(id * 7u + 4u);
    p += wobble * float3(
        sin(t * w1 + seed.y * 40.0),
        cos(t * w2 + seed.z * 30.0),
        sin(t * (w1 + w2) * 0.5 + seed.w * 20.0)
    );

    float cy = cos(turn.x);
    float sy = sin(turn.x);
    float x1 = cy * p.x + sy * p.z;
    float z1 = -sy * p.x + cy * p.z;
    p.x = x1;
    p.z = z1;

    float cx = cos(turn.y);
    float sx = sin(turn.y);
    float y1 = cx * p.y + sx * p.z;
    float z2 = -sx * p.y + cx * p.z;
    p.y = y1;
    p.z = z2;

    return { p, life, s.spread };
}

vertex DustVertexOut dustVertex(
    uint vid [[vertex_id]],
    constant CrystalDustUniforms &u [[buffer(0)]],
    constant CrystalDustParticle *particles [[buffer(1)]],
    constant float4 *tones [[buffer(2)]]
) {
    uint id = vid;
    float4 home = particles[vid].home;
    float4 seed = particles[vid].seed;

    DriftResult d = drift(home, seed, id, u.dustTime, u.turn, u.motion, u.fill);
    float3 p = d.p;
    float len = length(p);
    float inside = 1.0 - smoothstep(0.955, 0.985, length(p.xy));
    if (len > 0.975) p *= 0.975 / len;

    float front = p.z * 0.5 + 0.5;
    float depthSize = mix(1.0, 0.7 + 0.6 * front, u.depth);
    float depthLight = mix(1.0, 0.35 + 0.8 * front, u.depth);
    float blink = sin(u.dustTime * (2.0 + 6.0 * random(id * 7u + 5u)) + random(id * 7u + 6u) * TAU);
    float twinkle = mix(1.0, smoothstep(-0.9, -0.6, blink), u.twinkle);
    float fade = smoothstep(0.04, 0.12, d.life);
    float order = (home.y + 1.0) * 0.5 * 0.55 + random(id * 7u + 8u) * 0.25;
    float reveal = smoothstep(order, order + 0.2, u.reveal);
    float alpha = random(id * 7u + 9u) < 0.5 || home.w > 3.5 ? 1.0 : 0.6;

    float size = seed.x * u.pointScale * (0.35 + 0.95 * d.life) * depthSize * mix(0.5, 1.0, reveal);
    float2 screen = u.viewport * 0.5 + p.xy * u.radius;
    float4 position = float4(screen / u.viewport * 2.0 - 1.0, 0.0, 1.0);

    float px = size * u.dpr;

    uint tone = uint(home.w + 0.5);
    float rimLit = smoothstep(0.8, 0.97, length(p.xy));
    float3 color = tones[tone].xyz + u.rimTone * rimLit * rimLit * 0.12;
    float3 finalColor = color * alpha * fade * twinkle * depthLight * reveal * inside * sqrt(d.spread) * u.encode;

    DustVertexOut out;
    out.position = position;
    out.color = finalColor;
    out.size = px;
    out.pointSize = px + 2.0;
    return out;
}

fragment float4 dustFragment(
    DustFragmentIn in [[stage_in]],
    float2 pointCoord [[point_coord]],
    constant CrystalDustUniforms &u [[buffer(0)]]
) {
    float2 q = (pointCoord - 0.5) * (in.size + 2.0);
    float halfSize = max(in.size * 0.5, 0.5);
    float cover;
    if (u.shape < 0.5) {
        float2 c = clamp(halfSize - abs(q) + 0.5, float2(0.0), float2(1.0));
        cover = c.x * c.y;
    } else {
        float dist = length(q) / (halfSize + 0.55);
        float core = clamp(1.0 - dist, 0.0, 1.0);
        cover = pow(core, 1.35);
    }
    if (cover <= 0.0) {
        discard_fragment();
    }
    return float4(in.color * cover, 0.0);
}

// MARK: - Composite pass

float3 soften(float3 x) {
    float3 over = max(x - 0.68, float3(0.0));
    return min(x, float3(0.68)) + 0.32 * (1.0 - exp(-over / 0.45));
}

fragment float4 compositeFragment(
    FSOut in [[stage_in]],
    constant CrystalCompositeUniforms &u [[buffer(0)]],
    texture2d<float> tScene [[texture(0)]]
) {
    constexpr sampler smp(coord::normalized, filter::nearest, address::clamp_to_edge);
    // tScene stores a bottom-left-origin scene; flip v for Metal's top-left textures.
    float2 uv = float2(in.uv.x, 1.0 - in.uv.y);
    float4 scene = tScene.sample(smp, uv) * u.decode;
    float3 light = max(scene.rgb, float3(0.0));
    float peak = max(light.r, max(light.g, light.b));

    if (u.light > 0.5) {
        float3 hue = light / max(peak, 1e-4);
        float cover = 1.0 - exp(-peak * 2.4);
        float3 ink = hue * mix(0.92, 0.72, cover);
        float core = clamp(scene.a * 0.7, 0.0, 1.0) * cover;
        float3 tint = mix(float3(1.0), hue, 0.22);
        return float4(tint * core + ink * cover * (1.0 - core), core + cover * (1.0 - core));
    }

    light += float3(max(peak - 2.2, 0.0) * 0.09);
    float3 shown = soften(light);
    return float4(shown, max(shown.r, max(shown.g, shown.b)));
}

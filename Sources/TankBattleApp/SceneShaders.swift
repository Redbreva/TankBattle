import Foundation

let tankShadersMSL = """
#include <metal_stdlib>
using namespace metal;

struct FrameUniforms {
    float4x4 viewProj;
    float4x4 nearLightVP;
    float4x4 farLightVP;
    float4 cameraPos;      // xyz, w = time
    float4 sunDir;         // xyz (towards sun), w = flashIntensity
    float4 sunColor;       // rgb, w = fogDensity
    float4 flashPos;       // xyz, w = explosionIntensity
    float4 explosionPos;   // xyz, w = aspect
    float4 cameraRight;    // xyz, w = hitFlash
    float4 cameraUp;       // xyz, w = crackLevel (0..3)
    float4 cameraForward;  // xyz, w = pitchRock
};

struct InstanceData {
    float4x4 model;
    float4 tint;       // rgb multiplier (or base color for procedural), a = roughness override (<0 = use mat)
    float4 flags;      // x = metallic override (<0 = use mat), y = emissive boost, z = detailKind (0=steel,1=stone,2=ground,3=volcano,4=glow), w = useAssetMat (1=yes,0=no)
};

struct AssetMaterial {
    float4 colorRough; // rgb, a = roughness
    float4 metalEmit;  // x = metallic, y = emissive
};

// Matches AssetVertex (SIMD3<Float> pads to 16 bytes each).
struct AssetVertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    uint   matIndex [[attribute(2)]];
    float  ao       [[attribute(3)]];
};

struct SimpleVertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
};

struct Varyings {
    float4 position [[position]];
    float3 worldPos;
    float3 worldNormal;
    float4 nearShadowPos;
    float4 farShadowPos;
    float4 baseColor;    // rgb, a = roughness
    float4 matFlags;     // x = metallic, y = emissive, z = detailKind, w = ao
};

struct ShadowVaryings {
    float4 position [[position]];
};

// MARK: - Procedural Noise & BRDF

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1));
    float d = hash21(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float fbm(float2 p) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        v += vnoise(p) * amp;
        p = p * 2.03 + float2(13.7, 7.1);
        amp *= 0.5;
    }
    return v;
}

static float3 acesFilm(float3 x) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

static float distributionGGX(float NdotH, float rough) {
    float a = rough * rough;
    float a2 = a * a;
    float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
    return a2 / max(M_PI_F * denom * denom, 0.0001);
}

static float geometrySmith(float NdotV, float NdotL, float rough) {
    float k = (rough + 1.0) * (rough + 1.0) * 0.125;
    return (NdotV / (NdotV * (1.0 - k) + k)) * (NdotL / (NdotL * (1.0 - k) + k));
}

static float3 fresnelSchlick(float cosTheta, float3 F0) {
    return F0 + (1.0 - F0) * pow(clamp(1.0 - cosTheta, 0.0, 1.0), 5.0);
}

// MARK: - Sky Dome (HDR Golden-Dusk Volcanic Basin)

struct SkyOut {
    float4 position [[position]];
    float2 uv;
};

vertex SkyOut sky_vs(uint vid [[vertex_id]]) {
    float2 pos[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    SkyOut o;
    o.position = float4(pos[vid], 0.9999, 1.0);
    o.uv = pos[vid] * 0.5 + 0.5;
    return o;
}

fragment float4 sky_fs(SkyOut in [[stage_in]], constant FrameUniforms &f [[buffer(0)]]) {
    float2 ndc = in.uv * 2.0 - 1.0;
    float tanHalfY = 0.54;
    float3 dir = normalize(f.cameraForward.xyz
                           + f.cameraRight.xyz * (ndc.x * tanHalfY * f.explosionPos.w)
                           + f.cameraUp.xyz * (ndc.y * tanHalfY));
    float elev = clamp(dir.y, -0.15, 1.0);
    float h = pow(1.0 - clamp(elev, 0.0, 1.0), 3.6);

    float3 zenith = float3(0.032, 0.058, 0.165);
    float3 midSky = float3(0.20, 0.11, 0.16);
    float3 horizon = float3(0.96, 0.38, 0.14);
    float3 col = mix(zenith, midSky, pow(1.0 - clamp(elev, 0.0, 1.0), 1.35));
    col = mix(col, horizon, h);

    // Layered sunlit dusk cloud deck.
    if (dir.y > 0.025) {
        float2 cuv = dir.xz / (dir.y + 0.16) * 1.45 + float2(f.cameraPos.w * 0.011, f.cameraPos.w * 0.004);
        float c1 = fbm(cuv);
        float c2 = smoothstep(0.45, 0.78, c1);
        float sunWrap = max(dot(dir, normalize(f.sunDir.xyz)), 0.0);
        float3 cloudCol = mix(float3(0.14, 0.09, 0.13), float3(1.55, 0.68, 0.28), pow(sunWrap, 2.0) * 0.85 + 0.15);
        col = mix(col, cloudCol, c2 * smoothstep(0.025, 0.22, dir.y) * 0.62);
    }

    // HDR sun disc (triggers silky bloom!).
    float sunDot = max(dot(dir, normalize(f.sunDir.xyz)), 0.0);
    col += float3(1.35, 0.62, 0.24) * pow(sunDot, 14.0) * 0.60;
    col += float3(3.4, 1.9, 0.95) * pow(sunDot, 240.0) * 1.3;
    col += float3(7.5, 4.8, 2.6) * smoothstep(0.9985, 0.9994, sunDot);

    // Glowing volcanic ash plume above caldera (~0.32 rad).
    float3 volDir = normalize(float3(sin(0.32), 0.19, cos(0.32)));
    float vDot = max(dot(dir, volDir), 0.0);
    col += float3(1.45, 0.30, 0.06) * pow(vDot, 26.0) * 0.62;

    return float4(col, 1.0);
}

// MARK: - Dual Shadow Cascade Vertex Shaders

vertex ShadowVaryings shadow_asset_vs(
    AssetVertexIn in [[stage_in]],
    constant float4x4 &lightVP [[buffer(1)]],
    constant InstanceData *instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    InstanceData inst = instances[iid];
    float4 wp = inst.model * float4(in.position, 1.0);
    ShadowVaryings o;
    o.position = lightVP * wp;
    return o;
}

vertex ShadowVaryings shadow_simple_vs(
    SimpleVertexIn in [[stage_in]],
    constant float4x4 &lightVP [[buffer(1)]],
    constant InstanceData *instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    InstanceData inst = instances[iid];
    float4 wp = inst.model * float4(in.position, 1.0);
    ShadowVaryings o;
    o.position = lightVP * wp;
    return o;
}

// MARK: - PBR Vertex Shaders (AO-Baked Blender Assets + Procedural World)

vertex Varyings pbr_asset_vs(
    AssetVertexIn in [[stage_in]],
    constant FrameUniforms &f [[buffer(1)]],
    constant InstanceData *instances [[buffer(2)]],
    constant AssetMaterial *materials [[buffer(3)]],
    uint iid [[instance_id]]
) {
    InstanceData inst = instances[iid];
    AssetMaterial mat = materials[in.matIndex];
    float4 wp = inst.model * float4(in.position, 1.0);
    float3x3 nmat = float3x3(inst.model[0].xyz, inst.model[1].xyz, inst.model[2].xyz);
    Varyings o;
    o.position = f.viewProj * wp;
    o.worldPos = wp.xyz;
    o.worldNormal = normalize(nmat * in.normal);
    o.nearShadowPos = f.nearLightVP * wp;
    o.farShadowPos = f.farLightVP * wp;
    float3 col = mat.colorRough.rgb * inst.tint.rgb;
    float rough = inst.tint.a >= 0.0 ? inst.tint.a : mat.colorRough.a;
    float metal = inst.flags.x >= 0.0 ? inst.flags.x : mat.metalEmit.x;
    float emit = mat.metalEmit.y + (mat.metalEmit.y > 0.1 ? inst.flags.y : 0.0);
    o.baseColor = float4(col, rough);
    o.matFlags = float4(metal, emit, inst.flags.z, in.ao);
    return o;
}

vertex Varyings pbr_simple_vs(
    SimpleVertexIn in [[stage_in]],
    constant FrameUniforms &f [[buffer(1)]],
    constant InstanceData *instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    InstanceData inst = instances[iid];
    float4 wp = inst.model * float4(in.position, 1.0);
    float3x3 nmat = float3x3(inst.model[0].xyz, inst.model[1].xyz, inst.model[2].xyz);
    Varyings o;
    o.position = f.viewProj * wp;
    o.worldPos = wp.xyz;
    o.worldNormal = normalize(nmat * in.normal);
    o.nearShadowPos = f.nearLightVP * wp;
    o.farShadowPos = f.farLightVP * wp;
    o.baseColor = inst.tint;
    o.matFlags = float4(max(0.0, inst.flags.x), inst.flags.y, inst.flags.z, 1.0);
    return o;
}

static float samplePCF(float4 shadowPos, depth2d<float> map, sampler s, float bias) {
    float3 proj = shadowPos.xyz / max(shadowPos.w, 0.0001);
    float2 uv = proj.xy * 0.5 + 0.5;
    uv.y = 1.0 - uv.y;
    if (uv.x < 0.01 || uv.x > 0.99 || uv.y < 0.01 || uv.y > 0.99 || proj.z > 1.0) return -1.0;
    float2 texel = float2(1.0 / 2048.0);
    float sum = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            float d = map.sample(s, uv + float2(dx, dy) * texel);
            sum += (proj.z - bias <= d) ? 1.0 : 0.0;
        }
    }
    return sum / 9.0;
}

fragment float4 pbr_fs(
    Varyings in [[stage_in]],
    constant FrameUniforms &f [[buffer(0)]],
    depth2d<float> nearMap [[texture(0)]],
    depth2d<float> farMap  [[texture(1)]],
    sampler shadowSamp [[sampler(0)]]
) {
    float3 N = normalize(in.worldNormal);
    float3 V = normalize(f.cameraPos.xyz - in.worldPos);
    float3 L = normalize(f.sunDir.xyz);
    float3 H = normalize(V + L);

    float3 albedo = in.baseColor.rgb;
    float rough = clamp(in.baseColor.a, 0.08, 0.98);
    float metallic = clamp(in.matFlags.x, 0.0, 1.0);
    float emissive = in.matFlags.y;
    int detail = int(in.matFlags.z + 0.5);
    float ao = clamp(in.matFlags.w, 0.18, 1.0);

    if (detail == 2) {
        // Desert alkali floor + sharp wind ripples + pebble grit.
        float macro = fbm(in.worldPos.xz * 0.025);
        float ripple = sin(in.worldPos.z * 0.95 + fbm(in.worldPos.xz * 0.14) * 5.2) * 0.5 + 0.5;
        float grit = fbm(in.worldPos.xz * 2.25);
        albedo *= mix(0.60, 1.24, macro * 0.55 + ripple * 0.25 + grit * 0.20);
        albedo = mix(albedo, albedo * float3(0.68, 0.52, 0.40), smoothstep(0.60, 0.92, grit));
        rough = clamp(rough + (grit - 0.5) * 0.22, 0.65, 0.98);
        float nx = (vnoise(in.worldPos.xz * 2.0 + float2(0.16, 0)) - vnoise(in.worldPos.xz * 2.0 - float2(0.16, 0))) * 0.44;
        float nz = (vnoise(in.worldPos.xz * 2.0 + float2(0, 0.16)) - vnoise(in.worldPos.xz * 2.0 - float2(0, 0.16))) * 0.44;
        N = normalize(N + float3(nx, 0.0, nz));
        float rad = length(in.worldPos.xz);
        float ring = smoothstep(0.55, 0.0, abs(fmod(rad, 60.0) - 30.0));
        albedo = mix(albedo, albedo * 1.14, ring * 0.16 * (1.0 - smoothstep(115.0, 190.0, rad)));
    } else if (detail == 1) {
        // Sandstone / concrete / basalt strata & weathering.
        float strata = sin(in.worldPos.y * 2.1 + fbm(in.worldPos.xz * 0.35) * 3.0) * 0.5 + 0.5;
        float pit = fbm(in.worldPos.xz * 0.55 + in.worldPos.y * 0.40);
        albedo *= mix(0.66, 1.18, strata * 0.42 + pit * 0.58);
        rough = clamp(rough + (pit - 0.5) * 0.22, 0.45, 0.96);
    } else if (detail == 0 && emissive < 0.2) {
        // Rolled armor wear + fine sand dusting on horizontal plates.
        float wear = fbm(in.worldPos.xz * 2.1 + in.worldPos.y * 2.5);
        float dust = smoothstep(0.58, 0.95, N.y) * 0.20 * (1.0 - metallic * 0.5);
        albedo = mix(albedo * mix(0.84, 1.14, wear), float3(0.46, 0.35, 0.25), dust);
        rough = clamp(rough + dust * 0.32 + (wear - 0.5) * 0.10, 0.16, 0.92);
    } else if (detail == 3) {
        // Volcanic ridge with incandescent magma crater glow.
        float ridge = fbm(in.worldPos.xz * 0.018);
        albedo *= mix(0.62, 1.28, ridge);
        float topGlow = smoothstep(56.0, 92.0, in.worldPos.y);
        emissive += topGlow * 1.65 * smoothstep(0.32, 0.78, ridge);
    }

    float NdotL = max(dot(N, L), 0.0);
    float NdotV = max(dot(N, V), 0.001);
    float NdotH = max(dot(N, H), 0.0);
    float HdotV = max(dot(H, V), 0.0);

    float3 F0 = mix(float3(0.04), albedo, metallic);
    float D = distributionGGX(NdotH, rough);
    float G = geometrySmith(NdotV, NdotL, rough);
    float3 F = fresnelSchlick(HdotV, F0);
    float3 spec = (D * G * F) / max(4.0 * NdotV * NdotL, 0.001);
    float3 kD = (1.0 - F) * (1.0 - metallic);

    // Dual-cascade shadow lookup: prefer crisp near cascade, fall back to wide far cascade.
    float shadow = 1.0;
    if (detail != 3) {
        float ns = samplePCF(in.nearShadowPos, nearMap, shadowSamp, 0.0014);
        if (ns >= 0.0) {
            shadow = ns;
        } else {
            float fs = samplePCF(in.farShadowPos, farMap, shadowSamp, 0.0022);
            shadow = fs >= 0.0 ? fs : 1.0;
        }
    }

    float3 direct = (kD * albedo / M_PI_F + spec) * f.sunColor.rgb * NdotL * (0.10 + 0.90 * shadow);

    // Hemisphere ambient modulated by Blender-baked ray-traced AO!
    float up = N.y * 0.5 + 0.5;
    float3 ambientColor = mix(float3(0.18, 0.10, 0.08), float3(0.14, 0.21, 0.36), up);
    float3 ambient = ambientColor * albedo * ao * (1.0 - metallic * 0.38) * 0.72;

    // Subtle specular Fresnel rim light.
    float rim = pow(1.0 - NdotV, 3.4) * ao;
    float3 rimLight = float3(1.05, 0.54, 0.26) * rim * (0.12 + 0.28 * (1.0 - rough)) * max(dot(-L, V) * 0.5 + 0.5, 0.18);

    // Dynamic point lights: muzzle flash & explosion fireball.
    float3 dynamicLight = float3(0.0);
    if (f.sunDir.w > 0.01) {
        float3 dvec = f.flashPos.xyz - in.worldPos;
        float dist2 = max(dot(dvec, dvec), 1.0);
        dynamicLight += albedo * float3(2.1, 1.05, 0.38) * (f.sunDir.w * 95.0 / dist2) * max(dot(N, normalize(dvec)), 0.2);
    }
    if (f.flashPos.w > 0.01) {
        float3 evec = f.explosionPos.xyz - in.worldPos;
        float dist2 = max(dot(evec, evec), 1.5);
        dynamicLight += albedo * float3(2.2, 0.75, 0.22) * (f.flashPos.w * 210.0 / dist2) * max(dot(N, normalize(evec)), 0.15);
    }

    float3 emitColor = (detail == 3) ? float3(1.6, 0.34, 0.07) * emissive : albedo * emissive;
    float3 lit = direct + ambient + rimLight + dynamicLight + emitColor;

    // Atmospheric distance fog.
    float dist = length(in.worldPos - f.cameraPos.xyz);
    float fogFactor = 1.0 - exp(-pow(dist * f.sunColor.w, 1.45));
    float3 fogColor = mix(float3(0.58, 0.28, 0.19), float3(0.96, 0.44, 0.19), pow(max(dot(-V, L), 0.0), 3.0));
    lit = mix(lit, fogColor, clamp(fogFactor, 0.0, detail == 3 ? 0.36 : 0.90));

    return float4(lit, 1.0);
}

// MARK: - HDR Billboard Particles (Fire, Smoke, Dust)

struct ParticleInst {
    float4 posSize;
    float4 color;
};

struct PartOut {
    float4 position [[position]];
    float2 quad;
    float4 color;
};

vertex PartOut particle_vs(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    constant FrameUniforms &f [[buffer(1)]],
    constant ParticleInst *parts [[buffer(2)]]
) {
    float2 corners[6] = {
        float2(-1,-1), float2(1,-1), float2(1,1),
        float2(-1,-1), float2(1,1), float2(-1,1)
    };
    float2 q = corners[vid];
    ParticleInst p = parts[iid];
    float3 wp = p.posSize.xyz + (f.cameraRight.xyz * q.x + f.cameraUp.xyz * q.y) * p.posSize.w;
    PartOut o;
    o.position = f.viewProj * float4(wp, 1.0);
    o.quad = q;
    o.color = p.color;
    return o;
}

fragment float4 particle_fs(PartOut in [[stage_in]]) {
    float r = length(in.quad);
    if (r > 1.0) discard_fragment();
    float soft = pow(1.0 - r, 1.55);
    return float4(in.color.rgb, in.color.a * soft);
}

// MARK: - Bloom & ACES Filmic Tonemap Post-FX (with Cracked Ballistic Glass)

struct PostOut {
    float4 position [[position]];
    float2 uv;
};

vertex PostOut post_vs(uint vid [[vertex_id]]) {
    float2 pos[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    PostOut o;
    o.position = float4(pos[vid], 0.0, 1.0);
    o.uv = float2(pos[vid].x * 0.5 + 0.5, 0.5 - pos[vid].y * 0.5);
    return o;
}

fragment float4 bloom_extract_fs(PostOut in [[stage_in]], texture2d<float> hdr [[texture(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float3 c = hdr.sample(s, in.uv).rgb;
    float lum = dot(c, float3(0.2126, 0.7152, 0.0722));
    float soft = smoothstep(0.95, 2.2, lum);
    return float4(c * soft * 0.55, 1.0);
}

fragment float4 bloom_blur_fs(
    PostOut in [[stage_in]],
    texture2d<float> tex [[texture(0)]],
    constant float2 &dir [[buffer(0)]]
) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    const float w[5] = { 0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216 };
    float3 sum = tex.sample(s, in.uv).rgb * w[0];
    for (int i = 1; i < 5; i++) {
        float2 off = dir * float(i);
        sum += tex.sample(s, in.uv + off).rgb * w[i];
        sum += tex.sample(s, in.uv - off).rgb * w[i];
    }
    return float4(sum, 1.0);
}

static float segDist(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 0.0001), 0.0, 1.0);
    return length(pa - ba * h);
}

fragment float4 tonemap_fs(
    PostOut in [[stage_in]],
    texture2d<float> hdr [[texture(0)]],
    texture2d<float> bloom [[texture(1)]],
    constant FrameUniforms &f [[buffer(0)]]
) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = in.uv;
    float crackLvl = f.cameraUp.w;
    float crackGlint = 0.0;

    // Subtle refracted ballistic glass cracks on viewport corners when damaged (never blocks sight!).
    if (crackLvl >= 1.0) {
        float d1 = min(segDist(uv, float2(0.0, 0.02), float2(0.11, 0.14)),
                   min(segDist(uv, float2(0.11, 0.14), float2(0.19, 0.11)),
                       segDist(uv, float2(0.11, 0.14), float2(0.09, 0.25))));
        crackGlint = max(crackGlint, smoothstep(0.0022, 0.0004, d1));
        if (crackLvl >= 2.0) {
            float d2 = min(segDist(uv, float2(1.0, 0.06), float2(0.87, 0.18)),
                       min(segDist(uv, float2(0.87, 0.18), float2(0.80, 0.15)),
                           segDist(uv, float2(0.87, 0.18), float2(0.90, 0.30))));
            crackGlint = max(crackGlint, smoothstep(0.0022, 0.0004, d2));
        }
        uv += float2(crackGlint * 0.008, -crackGlint * 0.005);
    }

    float3 col = hdr.sample(s, uv).rgb + bloom.sample(s, uv).rgb * 0.72;
    col = acesFilm(col * 1.04);

    // Subtle armored viewport vignette.
    float2 vig = in.uv * 2.0 - 1.0;
    float vFactor = 1.0 - dot(vig, vig) * 0.14;
    col *= clamp(vFactor, 0.76, 1.0);

    // Delicate glinting crack edge highlight.
    col += float3(0.85, 0.90, 0.98) * crackGlint * 0.28;

    return float4(col, 1.0);
}
"""

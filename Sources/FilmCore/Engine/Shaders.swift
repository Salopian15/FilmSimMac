// Metal source, compiled at runtime so the package needs no Metal build step.
// Struct layouts here must match the Swift structs in GPUTypes.swift.

let filmShaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct LayerParams {
    float4 gain;          // per-layer exposure gain (exposure, grey card, reciprocity)
    uint4  counts;        // x = spectral samples, y = upsampler resolution
    float4 mc[9];         // metamerism correction: 9 features -> log-H delta per layer
    float4 mcLo, mcHi;    // training range of the centred log exposure
};

struct DevelopParams {
    float4 inter0, inter1, inter2;   // interimage matrix rows (log exposure)
    float4 out0, out1, out2;         // XYZ -> linear RGB rows
    float4 amin, amax;               // dye amount range per layer
    float4 grainAmp;
    float4 lut;                      // x logMin, y logMax, z size
    float4 halation;                 // x strength, y green share, z enabled
    float4 mtf;                      // xyz per-layer weight of blur 1, w enabled
    float4 adjacency;                // xyz per-layer strength, w enabled
    float4 scanGain;                 // rgb gains, w = flare
    float4 white;                    // white XYZ
    uint4  counts;                   // x = spectral samples
    float4 mode;                     // x = 1 printed, y = grain shape (0 binomial, 1 flat, 2 sqrt), z = 1 monochrome
    float4 paperLut;                 // x logMin, y logMax, z size
};

struct ScopeParams {
    float4 view;           // xy centre (uv), z field width µm, w field height µm
    float4 frame;          // xy frame size µm
    float4 radius, cell, perCell, norm;
    uint4  seed;
};

// ---------------------------------------------------------------- helpers

static inline uint hash1(uint x) {
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16; return x;
}
static inline float u01(uint h) { return (float(h >> 8) + 0.5f) / 16777216.0f; }
static inline float invSmooth(float s) { return 0.5f - sin(asin(1.0f - 2.0f * clamp(s, 0.0f, 1.0f)) / 3.0f); }
static inline float sigmoidS(float x) { return 0.5f + x / (2.0f * sqrt(1.0f + x * x)); }

// Per-layer dye amount for a log exposure (LUT built from the Status-A curves).
static inline float3 dyeCurve(float3 logE, constant float4* lut, float4 lp) {
    float n = lp.z;
    float3 t = clamp((logE - lp.x) / (lp.y - lp.x), 0.0f, 1.0f) * (n - 1.0f);
    float3 r;
    for (int c = 0; c < 3; c++) {
        int i0 = int(floor(t[c]));
        int i1 = min(i0 + 1, int(n) - 1);
        r[c] = mix(lut[i0][c], lut[i1][c], t[c] - float(i0));
    }
    return r;
}

static inline float3 developDyes(float3 H, constant DevelopParams& p, constant float4* lut) {
    float3 l = log10(max(H, float3(1e-6f)));
    float3 li = float3(dot(p.inter0.xyz, l), dot(p.inter1.xyz, l), dot(p.inter2.xyz, l));
    return dyeCurve(li, lut, p.lut);
}

// Spectral layout per wavelength k: spec[5k] film dyes (c,m,y) + base density (w), spec[5k+1] observer,
// spec[5k+2] film layer exposure weights, spec[5k+3] printer-lamp x paper-sensitivity weights, spec[5k+4] paper dyes.
#define SP 5u

static inline float3 toRGB(float3 xyz, constant DevelopParams& p) {
    xyz += p.white.xyz * p.scanGain.w;
    float3 rgb = float3(dot(p.out0.xyz, xyz), dot(p.out1.xyz, xyz), dot(p.out2.xyz, xyz));
    return rgb * p.scanGain.xyz;
}

// The film itself, seen in transmission under the viewing light (slides; the microscope).
static inline float3 viewFilm(float3 a, constant DevelopParams& p, constant float4* spec) {
    float3 xyz = float3(0);
    uint n = p.counts.x;
    for (uint k = 0; k < n; k++) {
        float4 d = spec[SP * k];
        xyz += spec[SP * k + 1].xyz * exp2(-3.32192809f * (dot(a, d.xyz) + d.w));
    }
    return toRGB(xyz, p);
}

// A negative printed on paper: transmittance x printer lamp x paper sensitivity -> paper exposure ->
// paper characteristic curves -> paper dyes -> reflectance under the viewing light.
static inline float3 viewPrint(float3 a, constant DevelopParams& p, constant float4* spec, constant float4* plut) {
    uint n = p.counts.x;
    float3 hp = float3(0);
    for (uint k = 0; k < n; k++) {
        float4 d = spec[SP * k];
        hp += exp2(-3.32192809f * (dot(a, d.xyz) + d.w)) * spec[SP * k + 3].xyz;
    }
    float3 ap = dyeCurve(log10(max(hp, float3(1e-12f))), plut, p.paperLut);
    float3 xyz = float3(0);
    for (uint k = 0; k < n; k++) {
        xyz += spec[SP * k + 1].xyz * exp2(-3.32192809f * dot(ap, spec[SP * k + 4].xyz));
    }
    return toRGB(xyz, p);
}

// ---------------------------------------------------------------- kernels

// RGB -> Jakob–Hanika reflectance spectrum -> exposure of each layer through its published sensitivity.
kernel void toLayers(texture2d<float, access::read>  src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     texture3d<float, access::sample> co0 [[texture(2)]],
                     texture3d<float, access::sample> co1 [[texture(3)]],
                     texture3d<float, access::sample> co2 [[texture(4)]],
                     constant LayerParams& p [[buffer(0)]],
                     constant float4* spec [[buffer(1)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float3 rgb = max(src.read(gid).rgb, float3(0));
    float m = max(rgb.r, max(rgb.g, rgb.b));
    float3 H = float3(0);
    if (m > 1e-8f) {
        float scale = max(m, 1.0f);
        float3 t = rgb / scale;
        int face = (rgb.r >= rgb.g && rgb.r >= rgb.b) ? 0 : (rgb.g >= rgb.b ? 1 : 2);
        float z = t[face];
        float x = t[(face + 1) % 3] / z, y = t[(face + 2) % 3] / z;
        float res = float(p.counts.y);
        float3 coord = (float3(x, y, invSmooth(invSmooth(z))) * (res - 1.0f) + 0.5f) / res;
        float3 c = (face == 0 ? co0.sample(lin, coord) : (face == 1 ? co1.sample(lin, coord) : co2.sample(lin, coord))).xyz;
        uint n = p.counts.x;
        for (uint k = 0; k < n; k++) {
            float l = float(k) / float(n - 1);
            float s = sigmoidS((c.x * l + c.y) * l + c.z);
            H += s * spec[SP * k + 2].xyz;
        }
        // Learned metamerism correction (real reflectances vs smooth reconstruction), neutral-preserving.
        float3 l = log10(max(H, float3(1e-6f)));
        float3 q = clamp(l - (l.x + l.y + l.z) / 3.0f, p.mcLo.xyz, p.mcHi.xyz);
        float f[9] = { q.x, q.y, q.z, q.x * q.x, q.y * q.y, q.z * q.z, q.x * q.y, q.y * q.z, q.x * q.z };
        float3 d = float3(0);
        for (int i = 0; i < 9; i++) d += f[i] * p.mc[i].xyz;
        H *= exp10(d);
        H *= scale;
    }
    dst.write(float4(max(H * p.gain.xyz, float3(1e-6f)), 1), gid);
}

// Three independent unit-variance Gaussian fields, one per layer.
kernel void grainNoise(texture2d<float, access::write> dst [[texture(0)]],
                       constant uint4& seed [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    uint2 pos = gid + seed.yz;     // crops of the same frame get the same grain
    uint h = hash1(pos.x * 0x9E3779B1u ^ hash1(pos.y * 0x85EBCA77u ^ seed.x));
    float u1 = u01(hash1(h ^ 0xA511E9B3u)), u2 = u01(hash1(h + 0x63D83595u));
    float u3 = u01(hash1(h ^ 0x2545F491u)), u4 = u01(hash1(h + 0x9E3779B9u));
    float r1 = sqrt(-2.0f * log(u1)), r2 = sqrt(-2.0f * log(u3));
    float tau = 6.28318531f;
    dst.write(float4(r1 * cos(tau * u2), r1 * sin(tau * u2), r2 * cos(tau * u4), 0), gid);
}

// Exposure (after optical MTF + halation) -> dye amounts per layer.
kernel void developDyes(texture2d<float, access::read>   expo [[texture(0)]],
                        texture2d<float, access::read>   b1   [[texture(1)]],
                        texture2d<float, access::read>   b2   [[texture(2)]],
                        texture2d<float, access::sample> halo [[texture(3)]],
                        texture2d<float, access::write>  dst  [[texture(4)]],
                        constant DevelopParams& p [[buffer(0)]],
                        constant float4* lut [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint w = dst.get_width(), h = dst.get_height();
    if (gid.x >= w || gid.y >= h) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float3 H = p.mtf.w > 0.5f ? mix(b2.read(gid).rgb, b1.read(gid).rgb, p.mtf.xyz) : expo.read(gid).rgb;
    if (p.halation.z > 0.5f) {
        float2 uv = (float2(gid) + 0.5f) / float2(w, h);
        float bounced = halo.sample(lin, uv).r;      // red light that reached the base
        H.r += p.halation.x * bounced;
        H.g += p.halation.x * p.halation.y * bounced;
    }
    dst.write(float4(developDyes(H, p, lut), 1), gid);
}

// Adjacency effect + grain + spectral scan.
kernel void scanFilm(texture2d<float, access::read>  dyes  [[texture(0)]],
                     texture2d<float, access::read>  dblur [[texture(1)]],
                     texture2d<float, access::read>  noise [[texture(2)]],
                     texture2d<float, access::write> dst   [[texture(3)]],
                     constant DevelopParams& p [[buffer(0)]],
                     constant float4* spec [[buffer(1)]],
                     constant float4& noiseScale [[buffer(2)]],
                     constant float4* plut [[buffer(3)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float3 a = dyes.read(gid).rgb;
    // Developer exhaustion / inhibitor diffusion: dense areas develop less next to light areas and
    // vice versa — the edge enhancement that lifts the published MTF above 100%.
    if (p.adjacency.w > 0.5f) a += p.adjacency.xyz * (a - dblur.read(gid).rgb);
    // Development noise per layer. Reversal: binomial, variance ∝ f(1-f) of the developed fraction.
    // Negative: published σ_D is roughly flat with exposure.
    float3 f = clamp((a - p.amin.xyz) / (p.amax.xyz - p.amin.xyz), 0.0f, 1.0f);
    float3 shape = p.mode.y > 1.5f ? sqrt(max(a - p.amin.xyz, float3(0)))      // silver: √net density
                 : (p.mode.y > 0.5f ? float3(1) : sqrt(f * (1.0f - f)));
    float3 nz = noise.read(gid).rgb;
    if (p.mode.z > 0.5f) nz = nz.rrr;              // one silver image: the same grain in every channel
    a += nz * noiseScale.x * p.grainAmp.xyz * shape;
    a = max(a, float3(0));
    float3 rgb = p.mode.x > 0.5f ? viewPrint(a, p, spec, plut) : viewFilm(a, p, spec);
    dst.write(float4(rgb, 1), gid);
}

// Grain microscope: a few tens of microns of film, crystal by crystal.
kernel void microscope(texture2d<float, access::sample> expo [[texture(0)]],
                       texture2d<float, access::sample> halo [[texture(1)]],
                       texture2d<float, access::write>  dst  [[texture(2)]],
                       constant DevelopParams& p [[buffer(0)]],
                       constant float4* lut [[buffer(1)]],
                       constant float4* spec [[buffer(2)]],
                       constant ScopeParams& s [[buffer(3)]],
                       uint2 gid [[thread_position_in_grid]]) {
    uint w = dst.get_width(), h = dst.get_height();
    if (gid.x >= w || gid.y >= h) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);

    float2 o = (float2(gid) + 0.5f) / float2(w, h) - 0.5f;
    float2 pos = s.view.xy * s.frame.xy + o * s.view.zw;      // µm on the film

    float3 amount = float3(0);
    for (int L = 0; L < 3; L++) {
        float cs = s.cell[L];
        float r0 = s.radius[L];
        int count = int(ceil(s.perCell[L]));
        float frac = s.perCell[L] - floor(s.perCell[L]);
        int2 c0 = int2(floor(pos / cs));
        float sum = 0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                int2 c = c0 + int2(dx, dy);
                uint ch = hash1(uint(c.x) * 0x8DA6B343u ^ hash1(uint(c.y) * 0xD8163841u ^ (s.seed.x + uint(L) * 0x632BE5ABu)));
                for (int i = 0; i < count; i++) {
                    uint g = hash1(ch + uint(i) * 0x9E3779B9u);
                    if (i == count - 1 && frac > 0.0f && u01(hash1(g ^ 0x1234567u)) > frac) continue;
                    float2 cp = (float2(c) + float2(u01(hash1(g ^ 0xB5297A4Du)), u01(hash1(g ^ 0x68E31DA4u)))) * cs;
                    float z = sqrt(-2.0f * log(u01(hash1(g ^ 0x1B56C4E9u)))) * cos(6.2831853f * u01(hash1(g ^ 0x7F4A7C15u)));
                    float r = min(r0 * exp(0.3f * z), 2.0f * r0);
                    // In reversal processing a crystal yields dye only if the first developer did NOT
                    // develop it; that probability is the layer's local dye fraction, evaluated where
                    // the crystal sits so clouds are never cut.
                    float2 cuv = cp / s.frame.xy;
                    float3 H = expo.sample(lin, cuv).rgb;
                    if (p.halation.z > 0.5f) {
                        float b = halo.sample(lin, cuv).r;
                        H.r += p.halation.x * b;
                        H.g += p.halation.x * p.halation.y * b;
                    }
                    float a = developDyes(H, p, lut)[L];
                    float prob = clamp((a - p.amin[L]) / (p.amax[L] - p.amin[L]), 0.0f, 1.0f);
                    if (u01(hash1(g ^ 0x2C1B3C6Du)) > prob) continue;
                    float sg = 0.6f * r;
                    float2 d = pos - cp;
                    sum += exp(-dot(d, d) / (2.0f * sg * sg));
                }
            }
        }
        amount[L] = p.amin[L] + (p.amax[L] - p.amin[L]) * sum * s.norm[L];
    }
    dst.write(float4(viewFilm(amount, p, spec), 1), gid);
}
"""#

// Every built-in scene is one fragment function in this file. The app compiles
// the file when it starts, so building it does not need Xcode's Metal compiler.
//
// To add a scene: write a fragment function here, then add a case with the same
// name to `Scene` in Wallpaper.swift.

#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 size;  // drawable size in pixels
    float time;   // seconds
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;  // (0,0) bottom left, (1,1) top right
};

vertex VertexOut fullscreen(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return { float4(p * 2 - 1, 0, 1), p };
}

// MARK: - Helpers

// Centred coordinates: y runs from -0.5 to 0.5, x is wider by the aspect ratio.
static float2 centred(VertexOut in, constant Uniforms &u) {
    return (in.uv - 0.5) * float2(u.size.x / u.size.y, 1);
}

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

// A 256x256 grid of random values made by the app. Reading four neighbours in one
// go is several times cheaper than calculating them for every pixel.
using Grid = texture2d<float>;

static float noise(Grid grid, float2 p) {
    constexpr sampler nearest(address::repeat, filter::nearest);
    float2 i = floor(p), f = p - i;
    f = f * f * f * (f * (f * 6 - 15) + 10);
    float4 v = grid.gather(nearest, (i + 1) / 256);
    return mix(mix(v.w, v.z, f.x), mix(v.x, v.y, f.x), f.y);
}

static float fbm(Grid grid, float2 p, int octaves) {
    const float2x2 turn = float2x2(float2(0.8, 0.6), float2(-0.6, 0.8));
    float sum = 0, amplitude = 0.5;
    for (int i = 0; i < octaves; i++) {
        sum += amplitude * noise(grid, p);
        p = turn * p * 2.03 + 11.7;
        amplitude *= 0.5;
    }
    return sum;
}

static float stars(float2 p, float cells, float t) {
    float2 g = p * cells, id = floor(g), f = fract(g) - 0.5;
    float r = hash(id);
    if (r < 0.72) return 0;
    float2 offset = (float2(hash(id + 17.3), hash(id + 41.7)) - 0.5) * 0.7;
    float bright = pow(hash(id + 7.1), 4.0);
    float radius = mix(0.05, 0.12, bright);
    float twinkle = 0.75 + 0.25 * sin(t * mix(0.4, 1.8, hash(id + 3.3)) + r * 100);
    return smoothstep(radius, 0.0, length(f - offset)) * mix(0.35, 1.0, bright) * twinkle;
}

// Dark gradients show bands in 8-bit colour; a little noise hides them.
static float4 finish(float3 colour, VertexOut in) {
    float dither = (hash(in.position.xy) - 0.5) / 255.0;
    return float4(saturate(colour) + dither, 1);
}

// MARK: - Aurora

static float3 curtain(Grid grid, float2 p, float t, float seed, float base, float strength) {
    float x = p.x + seed * 7.3;
    float sway = fbm(grid, float2(x * 1.1 + t * 0.025, t * 0.035 + seed), 3);
    float h = p.y - base - (sway - 0.45) * 0.55;
    if (h < -0.025) return 0;
    float rays = noise(grid, float2(x * 13 + sway * 9, t * 0.22 + seed));
    rays = 0.35 + 0.65 * rays * (0.6 + 0.4 * noise(grid, float2(x * 48 + sway * 20, t * 0.4)));
    float reach = mix(0.09, 0.30, noise(grid, float2(x * 1.9 - t * 0.05, seed + t * 0.03)));
    float body = smoothstep(-0.025, 0.02, h) * exp(-max(h, 0.0) / reach);
    float patchy = mix(0.25, 1.0, smoothstep(0.15, 0.7, noise(grid, float2(x * 1.2 + t * 0.04, seed * 3 - t * 0.02))));
    float3 low = float3(0.10, 0.95, 0.55), high = float3(0.45, 0.20, 0.95);
    float3 tint = mix(low, high, smoothstep(0.0, 1.0, h / (reach * 2.2)));
    return tint * body * rays * patchy * strength;
}

static float3 auroraSky(Grid grid, float2 p, float t) {
    float3 colour = mix(float3(0.030, 0.120, 0.165), float3(0.010, 0.018, 0.065),
                        smoothstep(-0.3, 0.45, p.y));
    colour += stars(p, 55, t) * 0.9 + stars(p + 3.1, 95, t) * 0.4;
    colour += curtain(grid, p, t, 1.0, 0.00, 1.50);
    colour += curtain(grid, p, t * 0.8, 2.0, 0.13, 0.95);
    colour += curtain(grid, p, t * 1.2, 3.0, -0.10, 0.85);
    return colour;
}

fragment float4 aurora(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                       Grid grid [[texture(0)]]) {
    float2 p = centred(in, u);
    float t = u.time;
    const float shore = -0.22;

    // Below the shore the lake shows the same view upside down, with ripples.
    bool lake = p.y < shore;
    float depth = shore - p.y;
    float2 view = p;
    if (lake) {
        float ripple = noise(grid, float2(p.x * 9, depth * 90 / (0.3 + depth * 4) - t * 0.5)) - 0.5;
        view = float2(p.x + ripple * 0.012, shore + depth * 1.25 + ripple * (0.012 + depth * 0.10));
    }

    // Hills are only near the shore, and the sky behind them never needs drawing.
    float far = -1, near = -1;
    if (view.y < shore + 0.19) {
        far = shore + 0.02 + 0.17 * fbm(grid, float2(view.x * 1.9 + 4.0, 1.5), 5);
        near = shore - 0.025 + 0.13 * fbm(grid, float2(view.x * 2.6 + 9.0, 7.5), 5);
    }
    float edge = 1.5 / u.size.y;

    float3 colour = 0;
    if (view.y > max(far, near) - edge) colour = auroraSky(grid, view, t);
    colour = mix(colour, float3(0.020, 0.062, 0.088), smoothstep(edge, -edge, view.y - far));
    colour = mix(colour, float3(0.007, 0.022, 0.034), smoothstep(edge, -edge, view.y - near));
    if (lake) {
        colour = colour * mix(0.75, 0.50, saturate(depth / 0.28)) + float3(0.002, 0.010, 0.017);
    }
    return finish(colour, in);
}

// MARK: - Silk

fragment float4 silk(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                       Grid grid [[texture(0)]]) {
    float2 p = centred(in, u) * 2.1;
    float t = u.time * 0.09;
    float2 q = p;
    for (int i = 1; i < 6; i++) {
        float n = float(i);
        q.x += 0.55 / n * cos(n * 1.7 * q.y + t * 1.3 + n * 1.1);
        q.y += 0.50 / n * cos(n * 1.4 * q.x - t + n * 2.3);
    }
    float fold = 0.5 + 0.5 * sin(q.x * 1.6 + q.y * 1.9 + t);
    float sheen = pow(0.5 + 0.5 * sin(q.x * 3.1 - q.y * 1.3 - t * 1.5), 5.0);

    float3 colour = mix(float3(0.035, 0.020, 0.120), float3(0.300, 0.060, 0.420), smoothstep(0.0, 0.5, fold));
    colour = mix(colour, float3(0.900, 0.250, 0.400), smoothstep(0.42, 0.86, fold));
    colour = mix(colour, float3(1.000, 0.640, 0.420), smoothstep(0.80, 1.0, fold));
    colour += float3(0.20, 0.24, 0.55) * sheen * 0.45;
    colour *= 1.0 - 0.32 * dot(p, p) * 0.35;
    return finish(colour, in);
}

// MARK: - Deep Space

fragment float4 deepSpace(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                       Grid grid [[texture(0)]]) {
    float2 p = centred(in, u);
    float t = u.time;

    float2 n = p * 1.7 + float2(t * 0.006, -t * 0.004);
    float2 warp = float2(fbm(grid, n + 2.0, 3), fbm(grid, n + float2(5.2, 1.3) + t * 0.008, 3));
    float cloud = fbm(grid, n + warp * 1.9, 5);
    float dust = fbm(grid, n * 2.2 - warp * 1.2 + 8.0, 4);

    float3 colour = float3(0.008, 0.009, 0.026);
    colour += float3(0.10, 0.17, 0.52) * pow(smoothstep(0.18, 0.72, cloud), 1.3);
    colour += float3(0.75, 0.16, 0.42) * pow(smoothstep(0.34, 0.74, cloud * (0.7 + warp.x * 0.65)), 1.5) * 1.1;
    colour += float3(1.00, 0.62, 0.32) * pow(smoothstep(0.54, 0.80, cloud), 2.0) * 0.8;
    colour *= mix(0.38, 1.25, smoothstep(0.26, 0.58, dust));
    colour = 0.85 * (1.0 - exp(-colour * 1.05));  // keeps the brightest clouds from washing out

    // Star layers grow slowly past the viewer, fading in and out as they loop.
    for (int i = 0; i < 6; i++) {
        float phase = fract(float(i) / 6.0 + t * 0.006);
        float cells = mix(75.0, 9.0, phase);
        float fade = smoothstep(0.0, 0.25, phase) * smoothstep(1.0, 0.75, phase);
        float star = stars(p + float(i) * 3.7, cells, t);
        float3 tint = mix(float3(0.70, 0.82, 1.0), float3(1.0, 0.86, 0.72), hash(float2(i, 4)));
        colour += tint * star * fade * mix(0.9, 0.55, phase);
    }
    return finish(colour, in);
}

// MARK: - Horizon

fragment float4 horizon(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                       Grid grid [[texture(0)]]) {
    float2 p = centred(in, u);
    float t = u.time;
    const float line = -0.10;
    float edge = 1.5 / u.size.y;
    float3 colour;

    if (p.y > line) {
        float up = p.y - line;
        colour = mix(float3(0.56, 0.11, 0.42), float3(0.035, 0.015, 0.110), smoothstep(0.0, 0.42, up));
        colour += stars(p, 60, t) * smoothstep(0.12, 0.45, up) * 0.8;

        float2 s = p - float2(0, 0.10);
        float d = length(s);
        const float radius = 0.215;
        colour += float3(1.0, 0.25, 0.45) * exp(-max(d - radius, 0.0) * 8.0) * 0.38;
        float disc = smoothstep(edge, -edge, d - radius);
        // Gaps in the sun drift down and widen towards the bottom.
        float low = saturate((0.05 - s.y) / 0.26);
        float band = abs(fract(s.y * 26 + t * 0.12) - 0.5) * 2;
        float gap = smoothstep(0.06, -0.06, band - low * 0.75) * step(0.001, low);
        float3 sun = mix(float3(1.0, 0.16, 0.46), float3(1.0, 0.84, 0.36), smoothstep(-0.20, 0.19, s.y));
        colour = mix(colour, sun, disc * (1 - gap));

        // Lower in the middle, so the hills frame the sun.
        float ridge = 0.015 + 0.17 * fbm(grid, float2(p.x * 3.2 + 6.0, 2.0), 5) * smoothstep(0.05, 0.75, abs(p.x));
        colour = mix(colour, float3(0.050, 0.014, 0.100), smoothstep(edge, -edge, up - ridge));
    } else {
        float down = line - p.y;
        float z = 0.16 / (down + 0.004);
        float2 g = float2(p.x * z * 5.5, z * 2.2 + t * 0.35);
        float2 width = fwidth(g);
        float2 dist = abs(fract(g - 0.5) - 0.5);
        float2 thin = smoothstep(width * 1.6, float2(0), dist);
        float2 glow = exp(-dist * 13.0) * 0.30;
        // Fade lines out where they are too close together to draw.
        float2 keep = saturate(1.0 - width * 1.6);
        float grid = max(thin.x * keep.x, thin.y * keep.y) + max(glow.x * keep.x, glow.y * keep.y);

        colour = mix(float3(0.200, 0.035, 0.230), float3(0.018, 0.008, 0.055), smoothstep(0.0, 0.22, down));
        colour += float3(1.0, 0.30, 0.46) * exp(-abs(p.x) * 5.0) * exp(-down * 9.0) * 0.40;
        colour += mix(float3(1.0, 0.30, 0.75), float3(0.25, 0.65, 1.0), saturate(down * 2.6)) * grid * 0.85;
    }
    colour += float3(1.0, 0.42, 0.62) * exp(-abs(p.y - line) * 85.0) * 0.55;
    return finish(colour, in);
}

// MARK: - Snowfall

// How much of this pixel a row of pine trees covers. y is measured from the ground.
static float pines(float2 p, float cells, float height, float seed, float edge) {
    float g = p.x * cells, cover = 0;
    for (int k = -1; k <= 1; k++) {
        float id = floor(g) + k;
        float r = hash(float2(id, seed)), s = hash(float2(id, seed + 5.7));
        float tall = height * mix(0.55, 1.0, s);
        float y = (tall - p.y) / tall;  // 0 at the tip, 1 at the ground
        if (y <= 0) continue;
        float tier = fract(y * mix(6.0, 9.0, r));
        float half_ = (0.05 + 0.62 * y) * (0.62 + 0.38 * tier) * tall * cells * 0.36;
        float dx = abs(g - (id + 0.5 + (r - 0.5) * 0.7));
        cover = max(cover, smoothstep(-edge * cells, edge * cells, half_ - dx));
    }
    return cover;
}

fragment float4 snowfall(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                       Grid grid [[texture(0)]]) {
    float2 p = centred(in, u);
    float t = u.time;
    float edge = 1.0 / u.size.y;

    float3 colour = mix(float3(0.235, 0.330, 0.450), float3(0.030, 0.055, 0.125), smoothstep(-0.35, 0.45, p.y));
    if (p.y > 0.05) colour += stars(p, 60, t) * smoothstep(0.05, 0.4, p.y) * 0.55;

    float2 m = p - float2(0.42, 0.25);
    float moon = length(m);
    colour += float3(0.55, 0.66, 0.85) * (exp(-moon * 9.0) * 0.45 + exp(-moon * 2.6) * 0.16);
    float craters = moon < 0.06 ? 0.86 + 0.14 * fbm(grid, m * 34 + 3.0, 4) : 1;
    colour = mix(colour, float3(0.96, 0.97, 0.93) * craters, smoothstep(edge * 1.5, -edge * 1.5, moon - 0.052));

    // Rows of trees from far to near, each darker and less hidden by mist.
    for (int i = 0; i < 4; i++) {
        float n = float(i);
        float ground = -0.17 - n * 0.095 + 0.055 * (noise(grid, float2(p.x * 1.6 + n * 5.3, n)) - 0.5);
        float2 q = float2(p.x + n * 0.37, p.y - ground);
        float tallest = mix(0.10, 0.34, n / 3);
        if (q.y > tallest) continue;
        float cover = max(pines(q, mix(26.0, 6.5, n / 3), tallest, n + 1, edge),
                          smoothstep(edge, -edge, q.y));
        float3 tree = mix(float3(0.150, 0.225, 0.325), float3(0.012, 0.024, 0.050), n / 3);
        float mist = exp(-max(q.y, 0.0) * mix(20.0, 9.0, n / 3)) * mix(0.55, 0.16, n / 3);
        mist *= 0.7 + 0.6 * noise(grid, float2(p.x * 2.4 - t * 0.03 * (n + 1), n * 3 + t * 0.02));
        colour = mix(colour, mix(tree, float3(0.330, 0.430, 0.550), saturate(mist)), cover);
    }

    // Flakes from far (small and slow) to near (large and fast).
    for (int i = 0; i < 9; i++) {
        float n = float(i) / 8.0;
        float cells = mix(34.0, 5.0, n);
        float2 q = p * cells;
        q.y += t * mix(1.5, 0.75, n);
        q.x += t * 0.16 + sin(t * 0.25 + n * 9.0 + p.y * 2.5) * 0.45 + n * 31.0;
        float2 id = floor(q), f = fract(q) - 0.5;
        float r = hash(id + float(i) * 13.1);
        if (r < 0.45) continue;
        float2 offset = (float2(hash(id + 5.5), hash(id + 9.9)) - 0.5) * 0.6;
        offset.x += 0.10 * sin(t * mix(0.6, 1.4, r) + r * 50);
        float radius = mix(0.045, 0.080, hash(id + 2.2));
        float soft = mix(0.35, 0.05, n);  // near flakes are out of focus
        float flake = smoothstep(radius, radius * soft, length(f - offset));
        colour += float3(0.86, 0.92, 1.0) * flake * mix(0.55, 0.38, n);
    }
    return finish(colour, in);
}

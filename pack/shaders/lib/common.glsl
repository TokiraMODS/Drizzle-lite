// ---------------- Drizzle Lite shared helpers ----------------
// Pure functions only (no uniforms) so every program can include this file.

float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return fract(p);
}

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float hash13(vec3 p3) {
    p3 = fract(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

vec3 toLinear(vec3 c) {
    return pow(c, vec3(2.2));
}

// ACES (Narkowicz fit) + gamma. Lighting is done in linear space, the
// result is stored in the 8-bit buffer already tone mapped.
vec3 toneMap(vec3 c) {
    c *= 0.9 * EXPOSURE;
    vec3 a = c * (2.51 * c + 0.03);
    vec3 b = c * (2.43 * c + 0.59) + 0.14;
    return clamp(a / b, 0.0, 1.0);
}

vec3 finish(vec3 linearColor) {
    return pow(toneMap(linearColor), vec3(1.0 / 2.2));
}

// Narrow specular lobes without pow(). Intel/AMD iGPUs are slow at pow() and
// these exponents are what the highlights actually use, so do it by squaring.
float pow32(float x) {
    float x2 = x * x;
    float x4 = x2 * x2;
    float x8 = x4 * x4;
    float x16 = x8 * x8;
    return x16 * x16;
}

float pow256(float x) {
    float p = pow32(x);
    p = p * p;
    p = p * p;
    return p * p;
}

float pow512(float x) {
    float p = pow32(x);
    p = p * p;
    p = p * p;
    return p * p * p;
}

// sunUp = dot(sunDirection, upDirection)  (-1 .. 1)
void lightColors(float sunUp, float rain, vec3 skyLin, out vec3 direct, out vec3 ambient) {
    float sunAmt  = smoothstep(0.0, 0.15, sunUp);
    float moonAmt = smoothstep(0.0, 0.20, -sunUp);
    float dayAmt  = smoothstep(-0.15, 0.20, sunUp);
    float lowSun  = 1.0 - smoothstep(0.05, 0.50, sunUp);

    vec3 sunCol  = mix(vec3(1.0, 0.96, 0.88) * 2.0, vec3(1.0, 0.52, 0.22) * 1.5, lowSun);
    vec3 moonCol = vec3(0.30, 0.40, 0.70) * 0.55;
    vec3 dir = sunCol * sunAmt + moonCol * moonAmt;

    vec3 ambDay = skyLin * 0.35 + vec3(0.42, 0.45, 0.50);
    ambDay = mix(ambDay, ambDay * vec3(1.10, 0.85, 0.75), lowSun * 0.6);
    vec3 ambNight = vec3(0.045, 0.060, 0.120);
    vec3 amb = mix(ambNight, ambDay, dayAmt);

    // Overcast: sun disappears, light becomes soft, grey and slightly cold.
    float lum = dot(amb, vec3(0.333));
    amb = mix(amb, vec3(lum) * vec3(0.95, 1.0, 1.08), rain * 0.65);
    amb *= mix(1.0, 1.45, rain);
    dir *= mix(1.0, 0.08, rain);

    direct = dir;
    ambient = amb;
}

// ---------------- End detection ----------------
// Getting this wrong is the whole reason the End sky used to do nothing, so the
// gate stacks two independent signals instead of trusting one:
//
//  1. `endFlag`, the custom uniform in shaders.properties (biome based).
//  2. `shadowLightPosition` being the zero vector. Both loaders document that
//     this uniform carries the *ender dragon flash* direction in the End, and
//     `endFlash = true` in shaders.properties is what makes Iris actually use
//     that path. Everywhere else it is the sun or the moon: always unit length.
//     So a near-zero shadowLightPosition essentially cannot happen outside the
//     End, which is what makes this safe to use as a hard signal.
//
// The two are OR-ed, so the End still works on a loader that cannot evaluate the
// custom uniform, and the overworld can never accidentally get an End sky.
float endDetect(float endFlag, vec3 shadowDir) {
    if (endFlag > 0.5) return 1.0;
    return 1.0 - smoothstep(0.06, 0.28, length(shadowDir));
}

// Fog colour. The End sends pure black, which makes the void read as a missing
// texture rather than a place; it gets the ring's own palette instead - cold
// cyan gas, violet above it, a thread of amber light along the horizon band.
// `elev` is the elevation of the fogged fragment.
vec3 worldHaze(vec3 baseFog, float endGate, float elev) {
    if (endGate < 0.5) return baseFog;
    float down = clamp(-elev, 0.0, 1.0);           // looking into the void
    float band = exp(-abs(elev - 0.05) * 4.0);     // where the ring crosses
    return vec3(0.018, 0.046, 0.056) * (1.0 - down * 0.6)
         + vec3(0.050, 0.030, 0.092) * band * 0.85
         + vec3(0.070, 0.044, 0.018) * band * band * 0.55;
}

// Light for the End. There is no sun and no moon there, and the loaders send
// shadowLightPosition = 0 (it carries the ender dragon flash instead), so both
// the colour and the direction are replaced: cold starlight plus the aurora's
// own green glow. Runs per vertex, so the extra mood costs nothing.
void endLight(out vec3 direct, out vec3 ambient) {
    direct = vec3(0.26, 0.34, 0.44);          // key light from the ring's bright side
    ambient = vec3(0.20, 0.26, 0.40);         // violet fill with the ring's cyan in it
}

// Picks the dimension's light and returns the (world space) direction it comes
// from. endGate comes from endDetect() and is 0.0 anywhere but the End, so the
// overworld path is unchanged.
void sceneLight(float endGate, float sunUp, float rain, vec3 skyLin,
                mat3 viewToWorld, vec3 shadowDirEye,
                out vec3 lightDir, out vec3 direct, out vec3 ambient) {
    if (endGate > 0.5) {
        lightDir = vec3(0.30, 0.90, 0.32);   // already unit length
        endLight(direct, ambient);
        return;
    }
    // Guard the normalise: a zero vector here would poison every downstream term.
    float dl = max(length(shadowDirEye), 0.0001);
    lightDir = viewToWorld * (shadowDirEye / dl);
    lightColors(sunUp, rain, skyLin, direct, ambient);
}

float fogAmount(float dist, float farPlane, float rain, int eyeWater) {
    if (eyeWater == 1) return 1.0 - exp(-dist * 0.10);
    if (eyeWater == 2) return 1.0 - exp(-dist * 0.45);
    float edge = smoothstep(farPlane * 0.55, farPlane * 0.98, dist);
    float k = 0.0008;
    #ifdef RAIN_FOG
    k += rain * 0.010;
    #endif
    float haze = 1.0 - exp(-dist * k);
    return 1.0 - (1.0 - edge) * (1.0 - haze);
}

vec3 skyReflect(float y, vec3 horizon, vec3 zenith) {
    return mix(horizon, zenith, sqrt(clamp(y, 0.0, 1.0)));
}

// Reflections in the End: the void, and the ring of gas crossing the sky. The ring
// is tilted, so it cannot be placed exactly from the reflection height alone -
// this is a wide, soft approximation of it. Noise free on purpose: it runs per
// water pixel and a few exponentials are all it needs.
vec3 skyReflectEnd(float y) {
    float e = clamp(y, 0.0, 1.0);
    float d = abs(e - 0.38);
    vec3 c = mix(vec3(0.006, 0.010, 0.020), vec3(0.022, 0.026, 0.058), sqrt(e));
    c += vec3(0.06, 0.26, 0.32) * exp(-d * 4.5);            // cyan gas
    c += vec3(0.30, 0.17, 0.06) * exp(-d * d * 26.0) * 0.8; // amber thread
    return c;
}

// Expanding raindrop rings. Returns a horizontal normal offset (xz).
vec2 rippleNormal(vec2 p, float t, float density) {
    vec2 n = vec2(0.0);
    for (int i = 0; i < 2; i++) {
        float fi = float(i);
        vec2 q = p * (1.2 + fi * 0.9) + fi * 31.7;
        vec2 id = floor(q);
        vec2 f = fract(q) - 0.5;
        vec2 h = hash22(id);
        float on = step(hash12(id + 7.7), density);
        float phase = fract(t * (0.8 + h.x * 0.5) + h.y);
        vec2 d = f - (h - 0.5) * 0.45;
        float r = length(d) + 0.0001;
        float w = r - phase * 0.40;
        float fade = (1.0 - phase) * (1.0 - phase);
        float env = exp(-w * w * 300.0) * fade * on;
        n += (d / r) * sin(w * 46.0) * env;
    }
    return n * 0.6;
}

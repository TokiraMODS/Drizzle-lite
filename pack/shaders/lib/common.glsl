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

// One-dimensional value noise. Two hashes instead of four, and hash11 is cheaper than
// hash12 to begin with, so this is about a third of the cost of vnoise() - which matters
// when it runs on every pixel of a night sky. It exists because several of the aurora's
// taps were vnoise() with a near-constant second coordinate: paying for a 2D gradient
// lookup to describe something that only varies along the azimuth was waste, not detail.
float vnoise1(float x) {
    float i = floor(x);
    float f = x - i;
    f = f * f * (3.0 - 2.0 * f);
    return mix(hash11(i), hash11(i + 1.0), f);
}

vec3 toLinear(vec3 c) {
    return pow(c, vec3(2.2));
}

// The same curve without pow(). pow() on a vec3 is three scalar powers, each one a
// log2/exp2 pair plus the mantissa correction, and on Iris Xe that is the most expensive
// thing a material shader can do per pixel - this pack had two of them in every terrain,
// water and entity pixel (one decoding the albedo, one re-encoding the lit result).
//
// c^2.2 = c^2 * c^0.2, and c^0.2 is close enough to sqrt(sqrt(c)) - which is two cheap
// roots - that a linear correction in c finishes the job: c2 * sqrt(sqrt(c)) *
// (1.0678 - 0.0693c). Fitted, then measured against the real curve: the worst error over
// the whole 0-1 range is 0.67 of an 8-bit display code, which is to say it cannot be seen
// on screen or in a screenshot. tools/verify_dither.py checks it.
//
// The *encode* direction (x^(1/2.2)) was fitted the same way and rejected at 2.85 codes
// of error, so finish() still uses pow(). An optimisation that moves every pixel in the
// frame by three codes is not an optimisation.
vec3 toLinearFast(vec3 c) {
    vec3 r = sqrt(sqrt(c));
    return c * c * r * vec3(1.0678) - c * c * r * c * vec3(0.0693);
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

// ---------------- Scene variation (the Bliss habit of a different day) ----
// Bliss's most-quoted trait is that two days rarely look alike: its weather profiles
// change cloud coverage, haze and fog per in-game day. All of that is a handful of
// numbers driving the lighting the pack already does, so it costs a hash per vertex -
// it is the rare Bliss behaviour that is genuinely free on an iGPU.
//
// Returns (cloud cover, air haze, sun temperature, night clarity), all centred on 1.0.
// Two randoms, not four: cover, haze and clarity are all facets of one dryness value,
// because a day that is simultaneously the cloudiest and the clearest is what you get
// from rolling each channel separately, and it reads as a bug rather than as weather.
// Temperature stays independent - a dry day can be either golden or cool.
vec4 dayMood(float day) {
    #ifdef DAY_VARIATION
    float dry = hash11(day * 1.137 + 0.713);
    float temp = hash11(day * 2.719 + 3.117);
    float a = mix(0.5, dry, DAY_VARIATION_STRENGTH);
    float b = mix(0.5, temp, DAY_VARIATION_STRENGTH);
    // Every pair straddles 1.0, because strength 0 must put the pack back exactly
    // where it was. The first version used (1.78, 0.44) for haze and (0.52, 1.32)
    // for clarity, whose midpoints are 1.11 and 0.92 - so with the feature switched
    // off the world was still 11% foggier and every night dimmer than before it
    // existed, which is the sort of bias that survives review forever because no
    // single frame looks wrong.
    return vec4(mix(1.42, 0.58, a),      // cover: a dry sky holds fewer clouds
                mix(1.56, 0.44, a),      // haze: damp air scatters, dry air does not
                mix(1.26, 0.74, b),      // temperature, independent
                mix(1.32, 0.68, a));     // clarity: how many stars a night shows
    #else
    return vec4(1.0);
    #endif
}

// Morning mist and evening haze, from (worldTime mod 24000) / 24000: 0 dawn, 0.25
// noon, 0.5 dusk, 0.75 midnight. Two smoothstep windows rather than the gaussian
// exp() you normally reach for, because exp is a transcendental and this runs on
// every pixel of the world.
vec2 todVeil(float tod) {
    #ifdef TOD_MIST
    float m = smoothstep(0.006, 0.055, tod) * (1.0 - smoothstep(0.075, 0.185, tod));
    float e = smoothstep(0.395, 0.468, tod) * (1.0 - smoothstep(0.492, 0.562, tod));
    return vec2(m, e) * MIST_STRENGTH;
    #else
    return vec2(0.0);
    #endif
}

// The veil colour for a given fog colour and time of day. Kept as a multiplier on the
// scene's own fog colour - an absolute colour here would be wrong at night, which is
// the mistake the water reflections made on the first attempt.
vec3 mistTint(vec3 fogCol, vec2 veil) {
    vec3 c = fogCol;
    c *= mix(vec3(1.0), vec3(0.86, 0.97, 1.22), clamp(veil.x, 0.0, 1.0));   // cold, pale
    c *= mix(vec3(1.0), vec3(1.26, 0.94, 0.66), clamp(veil.y, 0.0, 1.0));   // amber
    return c + vec3(0.012, 0.014, 0.020) * (veil.x + veil.y * 0.6);
}

// sunUp = dot(sunDirection, upDirection)  (-1 .. 1)
void lightColors(float sunUp, float rain, vec3 skyLin, float warmBias, float cover,
                 out vec3 direct, out vec3 ambient) {
    float sunAmt  = smoothstep(0.0, 0.15, sunUp);
    float moonAmt = smoothstep(0.0, 0.20, -sunUp);
    float dayAmt  = smoothstep(-0.15, 0.20, sunUp);
    float lowSun  = 1.0 - smoothstep(0.05, 0.50, sunUp);

    vec3 sunCol  = mix(vec3(1.0, 0.96, 0.88) * 2.0, vec3(1.0, 0.52, 0.22) * 1.5, lowSun);
    // The per-day temperature bias. Clamped so an extreme day cannot turn the world
    // magenta, and applied to the sun only - the ambient is already the sky's colour.
    sunCol *= clamp(vec3(warmBias, 1.0, 2.0 - warmBias), vec3(0.82), vec3(1.22));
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

    // Overcast without rain: a cloudy day is the same physics turned down a notch -
    // the sun becomes a soft fill, the ambient gains because the whole sky is a
    // light source, and the colour flattens toward grey. Reuses the rain path rather
    // than inventing a second one, so cloudy and rainy days agree with each other.
    float overcast = clamp((cover - 1.0) * 0.85, 0.0, 0.55) * (1.0 - rain);
    if (overcast > 0.002) {
        float ol = dot(amb, vec3(0.3333));
        amb = mix(amb, vec3(ol) * vec3(0.96, 1.0, 1.07), overcast * 0.8);
        amb *= 1.0 + overcast * 0.34;
        dir *= 1.0 - overcast * 0.62;
    }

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
void sceneLight(float endGate, float sunUp, float rain, vec3 skyLin, float day,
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
    vec4 mood = dayMood(day);
    lightColors(sunUp, rain, skyLin, mood.z, mood.x, direct, ambient);
}

float fogAmount(float dist, float farPlane, float rain, int eyeWater, float hazeBias) {
    if (eyeWater == 1) return 1.0 - exp(-dist * 0.10);
    if (eyeWater == 2) return 1.0 - exp(-dist * 0.45);
    float edge = smoothstep(farPlane * 0.55, farPlane * 0.98, dist);
    float k = 0.0008 * hazeBias;    // the day's own air, from dayMood()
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

// How much of a fine procedural surface field should still be drawn, given how far
// away it is, how obliquely the eye meets it, and how big a pixel is on this screen.
//
// A sine that falls below about one pixel per cycle does not blur - it aliases. That
// is what the rain ripples were doing on the open ocean: rippleNormal() carries a
// sin(w * 46) ring inside a 13 cm envelope, so the finest structure in the field is
// ~14 cm, and past a few metres every pixel sampled a different part of a cycle. The
// sea turned into a net of moire rings out to the horizon - the user's screenshot
// measured a 1.0 px median extremum spacing across the whole water surface, which is
// aliasing, not waves.
//
// The cutoff therefore has to be in *pixels*, because it has to survive a change of
// resolution, of render scale, and of FOV. A grazing view also compresses every metre
// on the water into a fraction of a pixel, which is why the rings reached the horizon
// and not just 20 m; that is the abs(viewUp) term.
//
// Faded rather than cut: smoothstep(3, 12) leaves the field unresolvable-but-gone well
// before Nyquist, because a normal field that is merely *at* Nyquist still crawls and
// flickers as you move, and rain rings are meant to be a near-field detail anyway.
float detailVisibility(float dist, float viewUp, float period, float pxAng) {
    float px = period * abs(viewUp) / max(dist * pxAng, 1e-6);
    return smoothstep(3.0, 12.0, px);
}

// Radians per pixel, vertically, from things every program already has: the window
// height and the vertical term of the inverse projection (= tan(fovY/2)).
float pixelAngle(float viewHeight, float projInvYY) {
    return 2.0 * projInvYY / max(viewHeight, 1.0);
}

// One cell of the expanding-ring field: the drop centre, its own phase and speed, and
// the ring travelling outward. Two transcendentals (exp, sin) - which is why the damp
// ground outside a pool asks for one layer of this rather than the whole field, and why
// the layers are a function of their own instead of a branch inside one.
vec2 rippleLayer(vec2 q, float t, float density) {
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
    return (d / r) * sin(w * 46.0) * env;
}

// Expanding raindrop rings. Returns a horizontal normal offset (xz). Two scales of drop:
// ~0.83 m apart and ~0.48 m apart, the second one being what makes the field look like
// weather instead of a lattice.
vec2 rippleNormal(vec2 p, float t, float density) {
    return (rippleLayer(p * 1.2, t, density)
          + rippleLayer(p * 2.1 + 31.7, t, density)) * 0.6;
}

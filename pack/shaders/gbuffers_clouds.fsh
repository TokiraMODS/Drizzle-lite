#version 120
// Drizzle Lite - clouds
//
// Vanilla gives clouds as one flat alpha plate at y=96: no shape, no lighting, no
// weather. This treats that plate as a mask and grows the cloud field out of it -
// three octaves of noise that actually drift with the wind, edges that fade
// instead of ending on a quad boundary, and lighting taken from how much gas sits
// between a point and the sun. That last part is what makes them read as volume,
// and it costs one extra noise triple, only on cloud pixels.
//
// Still one texture fetch. No depth, no buffer, no extra pass.

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

uniform sampler2D texture;
uniform vec3 cameraPosition;
uniform vec3 fogColor;
uniform vec3 skyColor;
uniform float far;
uniform float rainStrength;
uniform int worldDay;
uniform float frameTimeCounter;

varying vec2 texcoord;
varying vec4 glcolor;
varying float dist;
varying vec3 worldPos;
varying vec3 sunWorld;
varying vec3 moonWorld;
varying float moonUpF;

uniform float moonPhase;

/* DRAWBUFFERS:0 */

// Amount of cloud at a world xz position. `plate` is the vanilla silhouette, which
// keeps the cloud layer anchored to whatever the world generator decided.
//
// Two octaves, not three. The third used to carry 15% of the weight at a 32 m period,
// which is a wisp of a wisp - but it cost four more hash lookups on every cloud pixel,
// and this function is called twice per pixel (once here, once shifted towards the sun
// for the self-shadow), so it was twelve hashes of which four were barely visible. The
// weights were re-balanced to keep the same mean density and the same lumpy outline.
// `octaves` lets the shifted sample ask for one: a gradient over a 9 m step cannot
// resolve detail at 11 m anyway, so the neighbour only needs the broad shape.
float cloudDensity(vec2 p, float plate) {
    float detail = vnoise(p * 0.0035) * 0.66 + vnoise(p * 0.0110 + 23.0) * 0.34;
    return clamp(plate * (0.22 + 1.60 * detail) + detail * 0.20, 0.0, 1.0);
}

// The single-octave form, as its own function rather than a parameter: a branch on a
// function argument is exactly the kind of thing a driver is allowed to predicate both
// sides of, which would save nothing. This one is written so the saving is guaranteed.
float cloudShape(vec2 p, float plate) {
    float detail = vnoise(p * 0.0035) * 0.92;
    return clamp(plate * (0.22 + 1.60 * detail) + detail * 0.20, 0.0, 1.0);
}

void main() {
    vec4 c = texture2D(texture, texcoord) * glcolor;

    float t = frameTimeCounter;
    // The sample point moves, not the texture: clouds blow across the sky.
    vec2 p = worldPos.xz + vec2(t * 0.55, t * 0.19);

    #ifdef CIRRUS
    // A higher, thinner layer on top of the main one. Deliberately not gated on
    // the vanilla plate - that would just be more detail on the clouds that are
    // already there instead of a second layer - and sheared the other way, so the
    // two never look like the same noise at two scales.
    float cir = vnoise(p * 0.00150 + vec2(t * 0.26, -t * 0.05)) * 0.62
              + vnoise(p * 0.00620 - vec2(t * 0.09,  t * 0.31)) * 0.38;
    cir = clamp((cir - 0.545) * 3.1, 0.0, 1.0) * (1.0 - rainStrength * 0.6);
    #else
    float cir = 0.0;
    #endif

    if (c.a < 0.01 && cir < 0.02) discard;
    float dens = cloudDensity(p, c.a);
    // A dry day holds fewer, thinner clouds and a wet one closes up. Scaled on
    // density rather than coverage so the shapes stay the ones the wind is carrying.
    dens *= mix(1.0, dayMood(float(worldDay)).x, 1.0 - rainStrength * 0.6);

    // Whichever body is actually up does the lighting. The sun sets; the layer does not.
    float dayF = 1.0 - smoothstep(0.05, -0.15, sunWorld.y);
    vec3 keyWorld = dayF > 0.5 ? sunWorld : moonWorld;

    #ifdef FLUFFY_CLOUDS
    // Compare against the volume shifted towards the light. Where the neighbour is
    // thinner, this edge is catching light; where it is thicker, this is inside the
    // cloud and belongs in shadow. Same result as a scatter step, for three taps.
    vec2 sd = keyWorld.xz;
    float sdl = max(length(sd), 0.0001);
    // cloudShape(), not cloudDensity(): this sample only ever becomes a difference
    // against `dens` over a 9 m step, and a step that coarse cannot see the octave
    // that it drops.
    float ahead = cloudShape(p - (sd / sdl) * 9.0, c.a);
    float rim = clamp((dens - ahead) * 3.2, -1.0, 1.0);
    #else
    float rim = 0.0;
    #endif

    // Direction to this cloud fragment, for the silver lining near the sun.
    vec3 dirW = worldPos - cameraPosition;
    float dl = max(length(dirW), 0.0001);
    float toSun = max(dot(dirW / dl, sunWorld), 0.0);
    float t2 = toSun * toSun;
    float lining = t2 * t2 * t2 * t2;          // toSun^8 without pow()

    float sunLow = 1.0 - smoothstep(0.02, 0.50, sunWorld.y);
    float night = 1.0 - dayF;

    // Cool shadowed body, warm sunlit top; both go grey-blue and heavy in rain.
    vec3 shadowCol = mix(vec3(0.38, 0.45, 0.62), vec3(0.22, 0.25, 0.33), rainStrength);
    vec3 litCol = mix(vec3(1.00, 0.98, 0.95), vec3(1.00, 0.68, 0.38), sunLow * 0.75);
    litCol = mix(litCol, vec3(0.62, 0.66, 0.74), rainStrength * 0.8);

    float lit = clamp(dens * 0.60 + max(rim, 0.0) * 1.10 + lining * 0.65 + min(rim, 0.0) * 0.45, 0.0, 1.0);
    // Cirrus is thin, so almost all of it catches the sun.
    lit = mix(lit, clamp(0.50 + 0.62 * lining + 0.22 * toSun, 0.0, 1.0), cir);
    vec3 col = mix(shadowCol, litCol, lit);

    // A thin cloud against a low sun glows; the underside of a thick one stays cold.
    col += vec3(1.0, 0.55, 0.24) * lining * (1.0 - dens) * sunLow * 0.55 * (1.0 - rainStrength);

    // ---- night: moonlight, not "daytime but dimmer" ---------------------------------
    // The old line here scaled the whole daytime colour by 0.18 after dusk. That is the
    // bug: the clear night sky in this pack lands around 0.02-0.08, so an 18% cloud sits
    // exactly at sky level and reads as nothing at all - "no clouds". For a night layer to
    // show, it has to land slightly *above* the sky, be blue-white rather than warm-grey,
    // and be brightest where it is thickest, because that is where the most gas is
    // intercepting the moon. All three are free: no taps, no buffers.
    // Moon phase only nudges this: the loader's convention for that uniform is not
    // something this pack can verify offline, and it is the moon's height that decides
    // whether the layer catches light at all. Keeping the phase term shallow means a
    // wrong reading of it costs a few percent instead of turning a full moon dark.
    float phaseF = mix(0.75, 1.0, clamp(moonPhase, 0.0, 1.0));
    float moonGlow = clamp(moonUpF, 0.0, 1.0) * phaseF;
    float toMoon = max(dot(dirW / dl, normalize(moonWorld)), 0.0);
    vec3 moonTint = vec3(0.60, 0.74, 1.02);
    vec3 nightCol = moonTint * (0.020 + 0.030 * moonGlow)          // ambient starlight
                  + moonTint * (0.050 + 0.080 * moonGlow) * lit;   // the moonlit body
    // A brightening toward the moon, so the layer is anchored to it instead of floating.
    // toMoon^12 by squaring: pow() with a vector-free argument is still a pair of
    // transcendentals on Xe, and four multiplies do the same job exactly.
    float tm2 = toMoon * toMoon;
    float tm4 = tm2 * tm2;
    nightCol += moonTint * (tm4 * tm4 * tm4) * 0.07 * moonGlow;
    col = mix(col, nightCol, night);

    // Soft edges: the plate's hard quad boundary becomes a fade.
    float alpha = max(smoothstep(0.10, 0.55, dens) * (1.0 - rainStrength * 0.25), cir * 0.30);

    // And they must not float above the haze line.
    float f = smoothstep(far * 0.40, far * 1.15, dist);
    vec3 haze = mix(fogColor, skyColor, 0.35);
    col = mix(col, haze, f * 0.85);
    alpha *= 1.0 - f * 0.55;

    gl_FragData[0] = vec4(col, alpha);
}

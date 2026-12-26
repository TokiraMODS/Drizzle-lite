#version 120
// Drizzle Lite - sky (fragment)
// Overworld: gradient between vanilla fog colour (horizon) and sky colour
// (zenith) + sunset glow + twinkling stars + auroras at night.
// End: starlit void with a slow, tilted accretion ring (see lib/aurora.glsl).
// Everything expensive is behind a branch, so the plain sky stays one mix().

#include "/lib/settings.glsl"
#include "/lib/common.glsl"
#include "/lib/aurora.glsl"

uniform float viewWidth;
uniform float viewHeight;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform vec3 fogColor;
uniform vec3 skyColor;
uniform float rainStrength;
uniform float frameTimeCounter;
uniform vec3 shadowLightPosition;
// Custom uniform from shaders.properties: 1.0 while the player stands in an
// End biome. Stays 0.0 if the loader cannot evaluate it, in which case the
// dragon-flash test in endDetect() still recognises the End.
uniform float endFlag;
uniform int worldDay;
uniform int worldTime;

varying vec4 starData;
varying vec3 eyeUp;
varying vec3 eyeSun;

/* DRAWBUFFERS:0 */

void main() {
    vec3 col;

    if (starData.a > 0.5) {
        // Vanilla star quads (overworld stars and the End's star field both
        // come through here). A slow per-star twinkle keeps the sky alive.
        float seed = floor(starData.r * 63.0);
        float tw = 0.78 + 0.22 * sin(frameTimeCounter * 1.9 + seed * 1.7);
        col = vec3(0.85, 0.90, 1.0) * (0.6 + 0.4 * starData.r) * tw;
        // A hazy day takes the stars with it. The End has no day cycle to obey,
        // and its star field arrives through this same branch, so it is excluded.
        if (endFlag < 0.5) col *= clamp(dayMood(float(worldDay)).w, 0.42, 1.38);
    } else {
        vec4 p = gbufferProjectionInverse * vec4(gl_FragCoord.xy / vec2(viewWidth, viewHeight) * 2.0 - 1.0, 1.0, 1.0);
        vec3 dir = normalize(p.xyz / p.w);
        float up = dot(dir, eyeUp);
        float h = clamp(up, 0.0, 1.0);
        float sunUp = dot(eyeSun, eyeUp);

        // The sky is drawn for the whole screen in the End, including the rays
        // that point down at the void plane, so the elevation stays signed and
        // auroraCurtains() mirrors it (see the note in lib/aurora.glsl).
        float endGate = 0.0;
        #ifdef END_SKY
        endGate = endDetect(endFlag, shadowLightPosition);
        #endif

        // The auroras stay in the overworld: the End has a sky of its own and
        // stacking both reads as noise. Clear, dark nights only - no aurora over
        // a sunset or under the rain.
        // Only used on the overworld paths; computed once here so every branch
        // below agrees about what kind of day it is.
        vec4 mood = dayMood(float(worldDay));
        vec2 veil = todVeil(mod(float(worldTime), 24000.0) / 24000.0);

        float auroraAmt = 0.0;
        #ifdef NIGHT_AURORA
        if (endGate < 0.5) {
            float night = 1.0 - smoothstep(-0.22, 0.02, sunUp);
            auroraAmt = night * (1.0 - rainStrength) * AURORA_STRENGTH * clamp(mood.w, 0.42, 1.38);
        }
        #endif

        // One matrix multiply per pixel, and only when something actually needs
        // a world-locked direction.
        bool endDim = endGate > 0.5;
        bool showAurora = auroraAmt > 0.001;
        vec3 wd = vec3(0.0);
        if (endDim || showAurora) wd = mat3(gbufferModelViewInverse) * dir;

        if (endDim) {
            // ---- the End ----
            col = endVoidSky(wd, frameTimeCounter);
        } else {
            // ---- overworld / everything else ----
            float alt = sqrt(h);
            col = mix(fogColor, skyColor, alt);
            // Vanilla's sky colour fades to black at night; keep a little depth.
            col = max(col, vec3(0.012, 0.018, 0.040) * alt);

            // ---- the night dome is not a dark day dome --------------------------------
            // A biome's fog colour is a *daytime* pigment. Vanilla hands it over already
            // faded, but a swamp's green still owns the whole sky at midnight, so night
            // looked like a lit room seen through a green bulb - the single most obviously
            // wrong thing in the screenshot. Skies lose colour as they lose light: water
            // vapour stops scattering, and the eye's own response shifts blue. Keep the
            // luminance the game chose and take the pigment out of it, toward blue-black.
            // Nothing here is an absolute colour, so a sky that is black stays black.
            float nightF = smoothstep(0.12, -0.20, sunUp);
            float skyLum = dot(col, vec3(0.299, 0.587, 0.114));
            col = mix(col, skyLum * vec3(0.66, 0.84, 1.20), nightF * 0.62);

            // An overcast night is BRIGHTER than a clear one: the base of the cloud layer
            // reflects the moon and the ground back down. Only rain used to lift the night
            // dome, so a cloudy but dry night went to black. Purely multiplicative, and
            // weighted to the zenith where the layer is thickest along the line of sight.
            float over = clamp((mood.x - 1.0) * 1.4, 0.0, 1.0);
            col *= 1.0 + nightF * max(over, rainStrength) * (0.30 + 0.70 * h) * 0.55;

            // Humid days lift the whole dome toward the horizon colour, and mist does
            // it near the ground specifically. Both are weights on colours the game
            // already sent rather than a colour of their own - laying an absolute
            // value over the sky is the mistake that once made the night glow.
            float milk = clamp((mood.y - 1.0) * 0.40, 0.0, 0.32) * (1.0 - h * 0.55)
                       + (veil.x + veil.y * 0.65) * (1.0 - h) * (1.0 - h) * 0.90;
            col = mix(col, mistTint(col, veil), milk);

            // Sunset / sunrise glow + soft daytime halo around the sun
            float sd = max(dot(dir, eyeSun), 0.0);
            float warm = (1.0 - smoothstep(0.0, 0.40, sunUp)) * smoothstep(-0.20, -0.02, sunUp);
            float horizonBand = (1.0 - h) * (1.0 - h);
            float calm = 1.0 - rainStrength * 0.85;
            float dayGlow = 0.30 + 0.70 * smoothstep(-0.10, 0.40, sunUp);
            col += vec3(1.0, 0.45, 0.15) * (sd * sd * sd) * (sd * sd * sd) * horizonBand * warm * 0.85 * calm;
            // Atmospheric glow around the sun: sd^4, so it hugs the sun instead of
            // washing out half the sky (sd^2 is still 0.5 at 60 degrees away, which
            // is what made the whole frame go milky). One multiply more, no taps.
            float sd2 = sd * sd;
            float glow = sd2 * sd2 * (0.40 + 0.60 * warm);
            col += mix(vec3(1.0, 0.85, 0.55), vec3(1.0, 0.50, 0.20), warm) * glow * 0.42 * calm * dayGlow;
            col += vec3(1.0, 0.90, 0.70) * pow32(sd) * smoothstep(0.0, 0.3, sunUp) * 0.30 * calm;

            // ---- rainbow ----------------------------------------------------
            // The bow hangs on the antisolar point, so it is a circle of constant
            // angle (about 42 degrees) around -sun. Red is the outer, larger radius
            // and violet the inner, which is the whole trick: three offset bands of
            // the same angular test. Only evaluated while it is raining and the sun
            // is low enough for the arc to clear the horizon, and both of those are
            // uniforms, so the branch is coherent and the cost on a normal frame is
            // a compare. No taps, no buffers.
            #ifdef RAINBOWS
            if (rainStrength > 0.05 && sunUp < 0.73) {
                float cosA = clamp(dot(dir, -eyeSun), -1.0, 1.0);
                float ang = acos(cosA);
                float bR = 1.0 - smoothstep(0.008, 0.030, abs(ang - 0.7435));
                float bG = 1.0 - smoothstep(0.008, 0.026, abs(ang - 0.7260));
                float bB = 1.0 - smoothstep(0.008, 0.024, abs(ang - 0.7090));
                // Secondary bow: one and a half degrees wider, colours reversed,
                // about a third as bright. Cheap, and it is what sells the thing.
                float nR = 1.0 - smoothstep(0.010, 0.045, abs(ang - 0.9014));
                float nB = 1.0 - smoothstep(0.010, 0.040, abs(ang - 0.9290));
                float bow = max(bR, max(bG, bB)) + max(nR, nB) * 0.4;
                if (bow > 0.002) {
                    vec3 arc = vec3(bR * 1.00 + nB * 0.30,
                                    bG * 0.86 + (nR * 0.30 + nB * 0.30) * 0.5,
                                    bB * 0.95 + nR * 0.34);
                    // Fades out with how hard it is raining (a downpour washes the
                    // bow out), with the sun height, and towards the horizon where
                    // the rain is not in front of you.
                    float amt = smoothstep(0.05, 0.45, rainStrength)
                              * (1.0 - smoothstep(0.30, 0.73, sunUp))
                              * smoothstep(0.0, 0.14, up)
                              * (0.55 + 0.45 * (1.0 - rainStrength));
                    col += arc * amt * 0.42;
                }
            }
            #endif
        }

        if (showAurora) {
            col += auroraCurtains(wd.xz, up, frameTimeCounter, auroraAmt);
        }
    }

    gl_FragData[0] = vec4(col, 1.0);
}

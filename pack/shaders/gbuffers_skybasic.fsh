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
        float auroraAmt = 0.0;
        #ifdef NIGHT_AURORA
        if (endGate < 0.5) {
            float night = 1.0 - smoothstep(-0.22, 0.02, sunUp);
            auroraAmt = night * (1.0 - rainStrength) * AURORA_STRENGTH;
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
            col = mix(fogColor, skyColor, sqrt(h));
            // Vanilla's sky colour fades to black at night; keep a little depth.
            col = max(col, vec3(0.012, 0.018, 0.040) * sqrt(h));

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
        }

        if (showAurora) {
            col += auroraCurtains(wd.xz, up, frameTimeCounter, auroraAmt);
        }
    }

    gl_FragData[0] = vec4(col, 1.0);
}

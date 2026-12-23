#version 120
// Drizzle Lite - sky (fragment)
// Overworld: gradient between vanilla fog colour (horizon) and sky colour
// (zenith) + sunset glow + twinkling stars.
// End: starlit void with animated aurora curtains.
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
// Custom uniform from shaders.properties: 1.0 while the player stands in an
// End biome. Stays 0.0 if the loader cannot evaluate it, which only means the
// End falls back to the plain sky - nothing else changes.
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

        float endGate = 0.0;
        #ifdef END_SKY
        endGate = endFlag;
        #endif

        float auroraAmt = endGate * AURORA_STRENGTH;
        #ifdef NIGHT_AURORA
        // Clear, dark nights only - no aurora over a sunset or under the rain.
        float night = 1.0 - smoothstep(-0.22, 0.02, sunUp);
        // A pitch black sky that cannot be raining is the End's signature too, so
        // even if the custom uniform is unavailable the curtains still appear
        // (worst case that is the overworld at night, which shows them anyway).
        float luma = max(dot(fogColor, vec3(0.333)), dot(skyColor, vec3(0.333)));
        float dark = 1.0 - smoothstep(0.0, 0.02, luma);
        auroraAmt = max(auroraAmt, max(night, dark) * (1.0 - rainStrength) * 0.55 * AURORA_STRENGTH);
        #endif

        // One matrix multiply per pixel, and only when something actually needs
        // a world-locked direction.
        bool endDim = endGate > 0.5;
        bool showAurora = auroraAmt > 0.001 && h > 0.0;
        vec3 wd = vec3(0.0);
        if (endDim || showAurora) wd = mat3(gbufferModelViewInverse) * dir;

        if (endDim) {
            // ---- the End ----
            col = endVoidSky(h, wd.xz, frameTimeCounter);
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
            col += vec3(1.0, 0.45, 0.15) * (sd * sd * sd) * (sd * sd * sd) * horizonBand * warm * 0.85 * calm;
            col += vec3(1.0, 0.90, 0.70) * pow32(sd) * smoothstep(0.0, 0.3, sunUp) * 0.30 * calm;
        }

        if (showAurora) {
            col += auroraCurtains(wd.xz, h, frameTimeCounter, auroraAmt);
        }
    }

    gl_FragData[0] = vec4(col, 1.0);
}

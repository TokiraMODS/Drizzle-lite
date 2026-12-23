#version 120
// Drizzle Lite - final pass
//
// Colour grading (saturation, warm/cool split tone, soft contrast, vignette)
// plus the one effect that needs the whole screen: crepuscular godrays.
//
// Still no composite pass, no shadow map and no depth read: the rays are built
// from the finished image by marching a handful of taps back towards the sun.
// Everything ray-related sits behind `if`, and those conditions are uniform
// (sun up, sun on screen, not raining), so on a night/rainy frame this file is
// exactly one texture fetch and some ALU, same as before.

#include "/lib/settings.glsl"

uniform sampler2D colortex0;
uniform float rainStrength;
uniform float wetness;
uniform float frameTimeCounter;
uniform float viewWidth;
uniform float viewHeight;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;
uniform vec3 sunPosition;

varying vec2 texcoord;

/* DRAWBUFFERS:0 */

void main() {
    vec3 col = texture2D(colortex0, texcoord).rgb;

    #ifdef GODRAYS
    // ---- godrays ----
    // Project the sun into screen space once per pixel from uniforms only. It is
    // a few matrix multiplies of a constant, and the branch that follows is
    // coherent across the whole frame, so the cost is paid only when the sun is
    // actually in view.
    vec3 sunView = mat3(gbufferModelView) * normalize(sunPosition);
    float sunUp = sunView.y;
    float clear = 1.0 - max(rainStrength, wetness * 0.6);

    if (sunUp > -0.02 && clear > 0.05) {
        vec4 clip = gbufferProjection * vec4(sunView, 1.0);
        vec2 sunUv = clip.w > 0.0001 ? (clip.xy / clip.w) * 0.5 + 0.5 : vec2(-9.0);

        // March back towards the sun and collect anything bright along the way.
        // Squaring the excess keeps terrain out (it is dim) and lets the sky and
        // the sun disc through, so the rays always start at the sun.
        vec2 delta = texcoord - sunUv;
        float dist = length(delta);
        if (dist > 0.0005 && dist < 1.6) {
            vec2 stepv = (delta / dist) * dist * 0.16;
            float bright = 0.0;
            for (int i = 1; i <= 4; i++) {
                vec3 s = texture2D(colortex0, texcoord - stepv * float(i)).rgb;
                bright += max(dot(s, vec3(0.299, 0.587, 0.114)) - 0.30, 0.0);
            }
            bright *= 0.25;

            if (bright > 0.002) {
                // Rays fan out from the sun; two detuned sines of the angle keep
                // them irregular without a noise tap, and the whole thing drifts
                // slowly so it never looks like a static pinwheel.
                float ang = atan(delta.y, delta.x);
                float fan = sin(ang * 15.0 + sin(ang * 4.0 - 1.2) * 2.6 + frameTimeCounter * 0.05);
                // Two incommensurate low-frequency wobbles make the rays uneven in
                // width and brightness, which is what stops it looking like a pinwheel.
                float wob = 0.55 + 0.45 * sin(ang * 5.3 + 1.7) * sin(ang * 2.1 - 0.6);
                float streak = (0.55 + 0.45 * fan) * wob;

                float fade = exp(-dist * 1.35);                 // strongest at the sun
                float edge = 1.0 - smoothstep(0.75, 1.25, dist);
                float amt = bright * streak * fade * edge * clear * GODRAY_STRENGTH;

                col += vec3(1.0, 0.66, 0.32) * amt * 0.85;
                col += vec3(1.0, 0.92, 0.72) * amt * bright * 0.45;   // core bloom
            }
        }
    }
    #endif

    // ---- grading ----
    float l = dot(col, vec3(0.299, 0.587, 0.114));
    col = mix(vec3(l), col, SATURATION);
    col = mix(col, vec3(l), max(rainStrength, wetness * 0.5) * 0.12);

    // Warm highlights / cool shadows. This split is a big part of why Bliss
    // reads as "pretty" and it costs four multiplies.
    float split = smoothstep(0.22, 0.72, l);
    col *= mix(vec3(0.94, 0.98, 1.10), vec3(1.07, 1.00, 0.90), split);

    // Soft filmic contrast, then a hair of lift so the blacks stay open.
    col = mix(col, col * col * (3.0 - 2.0 * col), 0.18);
    col = col * (1.0 - 0.020) + vec3(0.012, 0.013, 0.018);

    vec2 v = texcoord - 0.5;
    col *= 1.0 - dot(v, v) * 0.45;

    gl_FragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

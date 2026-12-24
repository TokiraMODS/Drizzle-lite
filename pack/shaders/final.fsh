#version 120
// Drizzle Lite - final pass
//
// Colour grading (saturation, warm/cool split tone, soft contrast, vignette)
// plus the one effect that needs the whole screen: crepuscular godrays.
//
// Still no composite pass, no shadow map and no depth read: the rays are built
// from the finished image by marching a handful of taps back towards the sun.
// Everything ray-related sits behind `if`, and those conditions are uniform
// (sun in frame, not raining), so on a night or rainy frame this file is exactly
// one texture fetch and some ALU.

#include "/lib/settings.glsl"
#include "/lib/agx.glsl"

uniform sampler2D colortex0;
uniform float rainStrength;
uniform float wetness;
uniform float frameTimeCounter;
uniform mat4 gbufferProjection;
uniform vec3 sunPosition;
uniform float viewWidth;
uniform float viewHeight;

varying vec2 texcoord;

/* DRAWBUFFERS:0 */

const vec3 LUMA = vec3(0.299, 0.587, 0.114);

// Bright-pass gather for the bloom below: the part of a pixel that is over the
// threshold, in the same call as the fetch so it stays one read per tap.
vec3 brightPass(vec2 uv) {
    vec3 s = texture2D(colortex0, uv).rgb;
    return s * max(dot(s, LUMA) - 0.60, 0.0);
}

void main() {
    vec3 col = texture2D(colortex0, texcoord).rgb;

    #ifdef GODRAYS
    // ---- godrays ----
    // NOTE: sunPosition arrives in VIEW space already - the loaders build it from
    // gbufferModelView (Iris: CelestialUniforms.getCelestialPosition). Do not
    // multiply it by the view matrix again; that was the old bug and it made the
    // rays pivot around the wrong point and slide across the screen as you turned.
    vec3 sunView = normalize(sunPosition);

    // Rays only make sense with the sun in the upper part of the frame, and they
    // need the sky to be clear: wet, misty air scatters the whole sun into a sheet
    // and that reads as a blob rather than rays.
    float clear = 1.0 - max(rainStrength, wetness * 0.7);
    float inFrame = smoothstep(-0.10, 0.30, sunView.y);

    if (inFrame * clear > 0.01) {
        vec4 clip = gbufferProjection * vec4(sunView, 1.0);
        vec2 sunUv = clip.w > 0.0001 ? (clip.xy / clip.w) * 0.5 + 0.5 : vec2(-9.0);

        vec2 delta = texcoord - sunUv;
        float dist = length(delta);

        if (dist > 0.0008 && dist < 0.85) {
            // March back towards the sun. The threshold is deliberately high: only
            // the sun disc and its immediate halo may feed the rays. Feeding on the
            // general brightness of the sky is what used to wash out half the screen.
            vec2 stepv = (delta / dist) * dist * 0.14;
            float bright = 0.0;
            for (int i = 1; i <= 4; i++) {
                vec3 s = texture2D(colortex0, texcoord - stepv * float(i)).rgb;
                bright += max(dot(s, LUMA) - 0.58, 0.0);
            }
            bright *= 0.25;

            if (bright > 0.004) {
                // Rays fan out from the sun; two detuned sines of the angle keep
                // them irregular without a noise tap, drifting slowly so the
                // pattern never looks like a fixed pinwheel.
                float ang = atan(delta.y, delta.x);
                float fan = sin(ang * 15.0 + sin(ang * 4.0 - 1.2) * 2.6 + frameTimeCounter * 0.05);
                float wob = 0.55 + 0.45 * sin(ang * 5.3 + 1.7) * sin(ang * 2.1 - 0.6);
                float streak = (0.35 + 0.65 * (0.5 + 0.5 * fan)) * wob;

                // Starts just outside the sun disc and dies out over the frame, so
                // the rays have room to read as beams instead of a ball of paint.
                float fade = exp(-dist * 2.6) * smoothstep(0.0, 0.10, dist);

                float amt = bright * bright * streak * fade * clear * inFrame * GODRAY_STRENGTH * 7.0;
                amt = min(amt, 0.42);         // hard ceiling: no way to blow a hole

                // Screen blend rather than an add: the brightening is proportional to
                // how much headroom the pixel has left, so the rays still read across
                // the sky, but a pixel that is already near white cannot be pushed past
                // it. Adding to bright fog is what used to clip into a white blob.
                vec3 ray = min(vec3(1.0, 0.80, 0.55) * amt, 0.90);
                col = 1.0 - (1.0 - col) * (1.0 - ray);
            }
        }
    }
    #endif

    #ifdef BLOOM
    // ---- bloom -------------------------------------------------------------
    // The one thing every heavy pack has and a cheap pack usually skips. Done
    // properly it is a downsample chain over three or four extra passes; here it
    // is eight taps of the image this pass is already holding, two rings so the
    // footprint is round rather than a box of ghosts. No extra pass, no extra
    // buffer, and it is the last thing in the pipeline that costs fetches, so the
    // cost is eight reads and some ALU per pixel - toggleable if that matters.
    if (BLOOM_STRENGTH > 0.001) {
        vec2 texel = 1.0 / vec2(viewWidth, viewHeight);
        vec2 ri = texel * 5.5;
        vec2 ro = texel * 13.0;

        vec3 g = brightPass(texcoord + vec2(-ri.x, -ri.y))
               + brightPass(texcoord + vec2( ri.x, -ri.y))
               + brightPass(texcoord + vec2(-ri.x,  ri.y))
               + brightPass(texcoord + vec2( ri.x,  ri.y));
        g += (brightPass(texcoord + vec2(-ro.x, 0.0))
            + brightPass(texcoord + vec2( ro.x, 0.0))
            + brightPass(texcoord + vec2(0.0, -ro.y))
            + brightPass(texcoord + vec2(0.0,  ro.y))) * 0.85;

        // Warm, and screened in rather than added: like the godrays, this cannot
        // push an already bright pixel past white, which is what makes bloom read
        // as light instead of as a grey haze laid over the frame.
        g = g * (vec3(1.10, 0.97, 0.82) * BLOOM_STRENGTH * 0.34);
        col = 1.0 - (1.0 - col) * (1.0 - min(g, vec3(0.50)));
    }
    #endif

    // ---- grading ----
    // sunPosition is view space, so its y component says whether the sun is up:
    // the only time-of-day information this pass is allowed to need.
    float night = smoothstep(0.10, -0.20, normalize(sunPosition).y);

    #if TONE_MAP == 0
    float l = dot(col, LUMA);
    col = mix(vec3(l), col, SATURATION);
    col = mix(col, vec3(l), max(rainStrength, wetness * 0.5) * 0.12);

    // Warm highlights / cool shadows. This split is a big part of why Bliss
    // reads as "pretty" and it costs four multiplies.
    float split = smoothstep(0.22, 0.72, l);
    col *= mix(vec3(0.94, 0.98, 1.10), vec3(1.07, 1.00, 0.90), split);

    // Soft filmic contrast, then a hair of lift so the blacks stay open.
    col = mix(col, col * col * (3.0 - 2.0 * col), 0.18);
    col = col * 0.98 + vec3(0.012, 0.013, 0.018);

    #else
    // AgX. Everything above - the contrast curve, the lift, the desaturation in
    // rain - is inside this one response, so it is replaced rather than stacked:
    // running a filmic curve on top of a filmic curve is how grades end up muddy.
    //
    // Cost: three multiplies, one 3x3 matrix, three log2, one fitted polynomial,
    // one luma mix. No pow anywhere, and no extra tap. That is the whole reason a
    // pack this small can carry a grade like this at all.
    col = agxGrade(col, TONE_MAP == 2 ? 1.0 : 0.0);

    float l = dot(col, LUMA);
    // AgX already pulls chroma out of highlights, so the slider has less to do
    // here than it does on the old curve; scaling it keeps one value meaningful
    // across both modes instead of forcing a re-tune on switching.
    col = mix(vec3(l), col, 1.0 + (SATURATION - 1.0) * 0.70);
    col = mix(col, vec3(l), max(rainStrength, wetness * 0.5) * 0.12);

    // Keep the warm-highlight / cool-shadow split, but gentler: AgX shifts hue
    // towards warm on its own as a highlight rises, and doubling that reads orange.
    float split = smoothstep(0.22, 0.72, l);
    col *= mix(vec3(0.97, 0.99, 1.05), vec3(1.04, 1.00, 0.95), split);
    #endif

    #ifdef PURKINJE
    col = purkinje(col, PURKINJE_STRENGTH, night);
    #endif

    vec2 v = texcoord - 0.5;
    col *= 1.0 - dot(v, v) * 0.45;

    gl_FragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

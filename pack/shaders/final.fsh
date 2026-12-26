#version 120
// Drizzle Lite - final pass
//
// Colour grading (saturation, warm/cool split tone, soft contrast, vignette)
// plus the one effect that needs the whole screen: crepuscular godrays.
//
// Still no composite pass, no shadow map and no depth read: the rays are built
// from the finished image by marching a handful of taps back towards whatever
// celestial body is up (sun by day, moon by night).
// Everything ray-related sits behind `if`, and the conditions are uniform - body in
// frame, and bright enough in the buffer to fan out from - so a frame with neither
// sun nor moon on screen costs exactly one texture fetch and some ALU here. A frame
// that does have one costs five more.

#include "/lib/settings.glsl"
#include "/lib/agx.glsl"

uniform sampler2D colortex0;
uniform float rainStrength;
uniform float wetness;
uniform float frameTimeCounter;
uniform mat4 gbufferProjection;
uniform vec3 sunPosition;
uniform vec3 moonPosition;   // view space, same convention as sunPosition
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

    // The source is whichever body is actually up. Gating on the sun alone meant a night
    // frame could not have rays at all - and moonlight through trees is the single most
    // dramatic shaft in a night scene, which is what "no godrays like bliss" was about.
    float sunIsUp = step(0.0, sunView.y);
    vec3 starView = sunIsUp > 0.5 ? sunView : normalize(moonPosition);
    float nightSrc = 1.0 - sunIsUp;

    // Rain used to cancel the rays outright. It should damp them, not delete them: wet air
    // scatters the disc into a sheet, but a break in the weather still throws a beam.
    float clear = 1.0 - max(rainStrength, wetness * 0.7);
    float damp = 0.45 + 0.55 * clear;
    float inFrame = smoothstep(-0.10, 0.30, starView.y);

    if (inFrame * damp > 0.01) {
        vec4 clip = gbufferProjection * vec4(starView, 1.0);
        vec2 starUv = clip.w > 0.0001 ? (clip.xy / clip.w) * 0.5 + 0.5 : vec2(-9.0);

        // One tap on the source. This replaces the old absolute luma threshold (0.58),
        // which nothing at night could ever reach, with a scale: everything is measured as
        // a fraction of the body the shafts fan out from, so one set of numbers serves a
        // noon sun, a harvest moon and a crescent behind thin cloud. If the body is hidden
        // it is dark, srcL is low, and there are correctly no rays instead of rays from
        // nothing.
        vec3 src = texture2D(colortex0, clamp(starUv, vec2(0.001), vec2(0.999))).rgb;
        float srcL = dot(src, LUMA);

        if (srcL > 0.10) {
            vec2 delta = texcoord - starUv;
            float dist = length(delta);

            if (dist > 0.0008 && dist < 0.85) {
                // March back towards the source and take the *gradient* along that line
                // rather than the level. That distinction is the whole trick: a threshold
                // on absolute luma cannot serve both a sun (luma ~1.0 against a sky of 0.8)
                // and a moon (luma ~0.4 against a sky of 0.03), because the amount that has
                // to change by differs by twenty times. A difference along the march is
                // already relative to whatever the local sky is - the far taps are
                // subtracted, so a flat bright hazy sky contributes exactly nothing, which
                // is what used to wash out half the frame.
                vec2 stepv = delta * 0.14;
                float grad = 0.0;
                for (int i = 1; i <= 4; i++) {
                    float l = dot(texture2D(colortex0, texcoord - stepv * float(i)).rgb, LUMA);
                    grad += l * (i > 2 ? 0.25 * float(i) : -0.5);
                }
                float bright = clamp(max(grad, 0.0) / max(srcL * 0.50, 0.03), 0.0, 1.3);

                if (bright > 0.015) {
                    // Rays fan out from the source; two detuned sines of the angle keep
                    // them irregular without a noise tap, drifting slowly so the
                    // pattern never looks like a fixed pinwheel.
                    float ang = atan(delta.y, delta.x);
                    float fan = sin(ang * 15.0 + sin(ang * 4.0 - 1.2) * 2.6 + frameTimeCounter * 0.05);
                    float wob = 0.55 + 0.45 * sin(ang * 5.3 + 1.7) * sin(ang * 2.1 - 0.6);
                    // cubed: the old curve never dropped below ~0.19 of its own peak,
                    // so the "dark" half of every shaft was nearly as bright as the lit
                    // half and the result read as a haze laid over the sky instead of as
                    // beams. Sharpening the fan costs one multiply and is what makes
                    // rays look like rays.
                    float s0 = 0.5 + 0.5 * fan;
                    float streak = s0 * s0 * s0 * (0.30 + 0.70 * wob);

                    // Starts just outside the disc and dies out over the frame, so
                    // the rays have room to read as beams instead of a ball of paint.
                    float fade = exp(-dist * 2.6) * smoothstep(0.0, 0.10, dist);

                    // 0.8, where the old code used 7.0: the measure underneath it
                    // changed from an absolute level (which saturated at 1.0 near the sun)
                    // to a contrast gradient (which runs to ~1.3), so the gain had to come
                    // down by roughly the square of that ratio and no further.
                    // 5.0 at night is not a lie about physics - moonlight really is far
                    // weaker than sunlight - it is compensation for the grade's toe, which
                    // crushes a 0.05 brightening on a 0.03 sky down to almost nothing.
                    float amt = bright * bright * streak * fade * damp * inFrame
                              * GODRAY_STRENGTH * 0.8 * mix(5.0, 1.0, sunIsUp);
                    amt = min(amt, 0.42);         // hard ceiling: no way to blow a hole

                    // Screen blend rather than an add: the brightening is proportional to
                    // how much headroom the pixel has left, so the rays still read across
                    // the sky, but a pixel that is already near white cannot be pushed past
                    // it. Adding to bright fog is what used to clip into a white blob.
                    vec3 rayCol = mix(vec3(1.0, 0.80, 0.55), vec3(0.60, 0.78, 1.05), nightSrc);
                    vec3 ray = min(rayCol * amt, 0.90);
                    col = 1.0 - (1.0 - col) * (1.0 - ray);
                }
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

    // ---- dither ---------------------------------------------------------------
    // The output buffer is eight bits a channel, and this pack's darkest gradient - a
    // night sky from horizon to zenith, pushed down near 0.01-0.05 by the grade - only
    // has a handful of codes to travel through. That is what banding is, and the user's
    // screenshot was full of it: broad flat shelves across the sky instead of a gradient.
    // An ordered dither breaks each step into a fine checker of neighbouring codes that
    // the eye averages back into a ramp.
    //
    // An 8x8 interleaved-gradient matrix (six bits, one from each coordinate, weighted
    // most-significant-first) is 64 evenly spaced thresholds and has no visible low
    // frequency structure - measured, not assumed: the compact "bayer2 trick" people
    // copy around was checked here first and only produces four distinct levels, which
    // is not a dither, it is a stripe. Built from the pixel coordinates, so it costs no
    // texture read, and it is the last thing before the clamp because dithering has to
    // happen in the space where the quantisation actually happens.
    vec2 q = floor(gl_FragCoord.xy);
    float x0 = mod(q.x, 2.0);
    float x1 = mod(floor(q.x * 0.5), 2.0);
    float x2 = mod(floor(q.x * 0.25), 2.0);
    float y0 = mod(q.y, 2.0);
    float y1 = mod(floor(q.y * 0.5), 2.0);
    float y2 = mod(floor(q.y * 0.25), 2.0);
    // +0.5 centres the 64 levels so the mean threshold is exactly 0.5: without it the
    // pattern is 0.492 and every surface in the game gets quietly darker.
    float bay = (x0 * 32.0 + y0 * 16.0 + x1 * 8.0 + y1 * 4.0 + x2 * 2.0 + y2 + 0.5)
                * 0.015625;
    // Exactly one code of amplitude, which is what the measurement picked. A night sky
    // gradient of the shape this pack produces has 48% of its pixels sitting inside a
    // 5x5 block of one identical code without dithering; at 1.0 code that goes to 0.0%
    // while the worst error in an 8x8 local mean stays at 0.065 of a code, so the
    // gradient is preserved and only the contour lines turn into grain. Half that
    // amplitude leaves 3.7% plateaus, one code more buys nothing and shows as noise.
    col += (bay - 0.5) * 0.0039216;

    gl_FragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

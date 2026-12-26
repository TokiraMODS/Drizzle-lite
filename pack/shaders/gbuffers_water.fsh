#version 120
// Drizzle Lite - water & translucents (fragment)
//
// Three bands of waves with a distance-dependent frequency, a Fresnel that leaves
// a third of the pixel to the body, the sky *and the clouds* mirrored along the
// reflection ray, sun glitter that survives when the mirror line is off screen,
// a caustic web over the shallows, crest foam, and depth-tinted absorption.
//
// Cost is unchanged in kind: no SSR, no refraction, no depth read, one texture
// fetch, analytic noise only. Everything here is per water pixel, and the two
// most expensive terms (the cloud mirror, the rain ripples) are behind branches
// that most of the frame does not take.

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

uniform sampler2D texture;
uniform vec3 cameraPosition;
uniform vec3 fogColor;
uniform vec3 skyColor;
uniform float far;
uniform float rainStrength;
uniform int worldDay;
uniform int worldTime;
uniform float frameTimeCounter;
uniform int isEyeInWater;
uniform float viewHeight;
uniform mat4 gbufferProjectionInverse;

varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying vec3 worldNormal;
varying vec3 relPos;
varying vec3 directCol;
varying vec3 ambientCol;
varying vec3 lightDirW;
varying vec3 skyLinV;
varying vec3 horLinV;
varying float pxAngV;
varying float isWater;
varying float endGate;

/* DRAWBUFFERS:0 */

void main() {
    vec4 tex = texture2D(texture, texcoord);
    vec2 lm = clamp((lmcoord - 0.03125) * 1.0667, 0.0, 1.0);
    float dist = length(relPos);
    vec3 N = normalize(worldNormal);
    vec3 V = relPos / max(dist, 0.0001);

    float exposed = smoothstep(0.88, 0.98, lm.y);
    float skyL = lm.y * lm.y;
    float bl = lm.x * lm.x * lm.x;
    float sunMask = smoothstep(0.90, 0.99, lm.y);
    vec3 blockCol = vec3(1.0, 0.58, 0.27) * (bl * 2.4);

    vec3 col;
    float alpha;

    if (isWater > 0.5) {
        vec3 wp = relPos + cameraPosition;
        vec2 uv = wp.xz;
        float t = frameTimeCounter;

        // ---- surface: four fixed bands, each alive only where it resolves --------
        //   swell  ~25-50 m  -> tilts the mirror; too big to ever run out of pixels
        //   chop   ~5-10 m   -> the band you read as water from a bank
        //   cap    ~2 m      -> the sparkle, the glitter and the crest foam ride on it
        //   fine   ~0.85 m   -> the new band: what the surface looks like at your feet
        //
        // The previous version stretched the sample coordinate by a distance-dependent
        // factor instead (finer near the eye, coarser far away). That has a cost nobody
        // priced: a sum of cosines is not phase-continuous under a spatially varying
        // warp, so every crest bends into an arc around the camera and the whole sea
        // becomes contour rings centred on the player, which slide as the player moves.
        // That is exactly what the user's screenshot showed. Real LOD does not warp
        // space, it drops octaves - so each band keeps one fixed world period and fades
        // out through detailVisibility() once that period stops spanning pixels. The
        // trade is four smoothsteps (~20 ALU, no taps) for a field that is stationary in
        // the world and correct at any resolution, render scale or FOV.
        float chopAmp = 1.0 - smoothstep(10.0, 55.0, dist);
        float capAmp = 1.0 - smoothstep(3.0, 16.0, dist);
        float pxAng = pxAngV;
        float lodB = detailVisibility(dist, V.y, 5.50, pxAng);
        float lodC = detailVisibility(dist, V.y, 2.10, pxAng);
        float lodF = detailVisibility(dist, V.y, 0.85, pxAng);
        float chop = 1.0 + rainStrength * 1.3;
        float w = WAVE_STRENGTH * chop;

        vec2 g = vec2(
            cos(uv.x * 0.13 + uv.y * 0.05 + t * 0.30)
          + cos(uv.y * 0.10 - uv.x * 0.07 - t * 0.24) * 0.80,
            cos(uv.y * 0.15 - uv.x * 0.06 - t * 0.27)
          + cos(uv.x * 0.11 + uv.y * 0.09 + t * 0.21) * 0.80
        ) * 0.125 * w;

        if (lodB > 0.004) {
            g += vec2(
                cos(uv.x * 0.62 + uv.y * 0.24 - t * 0.85)
              + cos(uv.x * 1.15 - uv.y * 0.55 + t * 1.45) * 0.70,
                cos(uv.y * 0.70 - uv.x * 0.30 + t * 0.90)
              + cos(uv.y * 1.25 + uv.x * 0.45 - t * 1.30) * 0.70
            ) * 0.165 * w * lodB;
        }

        if (lodC > 0.004) {
            g += vec2(
                cos(uv.x * 2.90 + uv.y * 1.60 + t * 2.30),
                cos(uv.y * 3.10 - uv.x * 1.40 - t * 2.05)
            ) * 0.115 * w * lodC;
        }

        // The fine band is deliberately the gentlest: it exists so a shoreline 2 m away
        // has texture instead of reading as polished glass, not so the lake looks like a
        // washing machine. Its amplitude also carries the cap fade, because a wave this
        // short only ever belongs in the near field anyway.
        if (lodF > 0.004) {
            // Two cosines, not four. The band exists to add a skin of texture at arm's
            // length; a second direction per axis was 0.65-weight detail on the
            // smallest, least readable wave in the pack, and each cos() is a
            // quarter-rate instruction on Xe.
            // Rain roughens the skin of the water as well as ringing it: drops landing
            // keep the near surface alive, and this band is the one the eye is actually
            // resolving at that distance. One multiply, no new taps.
            g += vec2(
                cos(uv.x * 7.40 - uv.y * 2.10 + t * 4.10),
                cos(uv.y * 7.10 + uv.x * 1.90 - t * 3.90)
            ) * 0.055 * w * lodF * (0.35 + 0.65 * capAmp) * (1.0 + 0.90 * rainStrength);
        }

        // Irregularity. Without this the sum of cosines tiles like a texture;
        // two taps of value noise at two offsets steer both axes independently.
        //
        // Eight hash lookups, and they only exist to break up the chop and cap bands -
        // so on water past the point where both have faded out of resolution there is
        // nothing here for them to break up. Compute them where they are used, and hand
        // the caustics a zeroed dn where they are not (which is also where the caustic
        // term itself has already faded, see below).
        vec2 dn = vec2(0.0);
        if (lodB > 0.004 || lodC > 0.004) {
            vec2 nq = uv * 1.10;
            dn = vec2(vnoise(nq + vec2(t * 0.26, -t * 0.15)),
                      vnoise(nq + vec2(-t * 0.20, t * 0.30) + 17.0)) - 0.5;
            g += dn * (0.150 * lodB + 0.190 * lodC) * w;
        }

        #ifdef RIPPLES
        if (rainStrength > 0.05 && exposed > 0.01) {
            // (amplitude and density are scaled by rainStrength below: at the 1.5
            // settings a full downpour left the rings no stronger than a light
            // drizzle, which is why rain on water read as a faint pattern rather
            // than as weather.)
            // The rings die out over the range where they stop being resolvable.
            // They were full strength to the horizon, which is what turned the sea
            // into a wire mesh; the swell and chop already faded, this was the one
            // band that did not. 0.25 m sits between the 14 cm carrier inside
            // rippleNormal and the ~0.5 m spacing between drop centres, because the
            // centre spacing is what reads as "rain" and the carrier is what aliases.
            float vis = detailVisibility(dist, V.y, 0.25, pxAng);
            if (vis > 0.004) {
                vec2 rn = rippleNormal(uv, t, min(1.0, rainStrength * 0.95));
                g += rn * (0.75 + 0.55 * rainStrength) * exposed * vis;
            }
        }
        #endif

        g *= smoothstep(0.25, 0.85, N.y);   // near-vertical faces stay flat
        vec3 Nw = normalize(N + vec3(g.x, 0.0, g.y));
        float slope = length(g);

        // ---- reflection ---------------------------------------------------
        // F0 0.02 with a quartic ramp instead of the old 0.045/quintic: the
        // old curve was above 0.9 everywhere a river is ever looked at, so the
        // body, the bed and the caustics below were all multiplied by ~0.07 and
        // the water could only ever be a grey mirror.
        float cosT = clamp(dot(-V, Nw), 0.0, 1.0);
        float u = 1.0 - cosT;
        float u2 = u * u;
        // The clamp is the important part. A river is looked *along*, not down
        // on, so an honest Schlick curve saturates above 0.9 for the median
        // pixel and the body, the caustics and the facet shading are all
        // multiplied into nothing - a grey mirror, which is what this was.
        // 0.66 keeps the mirror dominant where it should be and leaves a third
        // of the water to be water.
        float fres = clamp((0.02 + 0.98 * u2 * u2) * WATER_REFLECT, 0.0, 0.66);
        if (isEyeInWater == 1) fres = 0.0;

        vec3 R = reflect(V, Nw);
        vec3 refl;
        if (endGate > 0.5) {
            refl = skyReflectEnd(R.y) * 2.2;
        } else {
            refl = skyReflect(R.y, horLinV, skyLinV) * 1.4;

            // The sun path: a gloss wide enough to always exist, broken up by
            // the facet field that steers R (same noise, same coordinates) so
            // the bright dots sit on crests instead of sliding over them, plus
            // a hot core that only survives where the caps survive.
            float rSun = max(dot(R, lightDirW), 0.0);
            float s2 = rSun * rSun;
            float s4 = s2 * s2;
            float s8 = s4 * s4;
            float s16 = s8 * s8;
            float shimmer = 0.45 + 0.90 * vnoise(uv * 3.60 + vec2(t * 0.85, -t * 0.62));
            // The sky being mirrored is not uniform: it is far brighter around
            // the sun than away from it. Scaling the mirror by that difference is
            // what turns each facet tilt into a visible light/dark change - the
            // single term that makes the surface read as moving water when the
            // sun's mirror line is not even in frame (which is most of the time).
            refl *= 0.80 + 0.45 * rSun;
            // A sixth-power glint over the whole sunward hemisphere: wide enough
            // to be everywhere the sky is bright, tight enough that the caps flash.
            float gl = 0.5 + 0.5 * rSun;
            float gl2 = gl * gl;
            float gl6 = gl2 * gl2 * gl2;
            refl += directCol * (s16 * (0.05 + 0.22 * shimmer)
                               + gl6 * (0.030 + 0.055 * shimmer));
            // The hot core, only where the cap waves survive.
            refl += vec3(1.0, 0.95, 0.86) * pow256(rSun) * shimmer * shimmer
                  * (0.40 + 0.90 * capAmp);
            // Dusk: the low sky towards the sun is warm, so the mirror is warm.
            // Gated on the light actually being warm - the same term with the moon
            // as the light source painted the night water brown, because the moon
            // sits low and this only looked at the reflection height.
            float rLow = 1.0 - smoothstep(0.0, 0.35, R.y);
            float warm = clamp(directCol.r - directCol.b, 0.0, 1.0);
            refl += vec3(1.0, 0.42, 0.14) * rSun * rLow * 0.40 * warm;

            // Clouds in the mirror. This is the single biggest reason the old
            // version read as glass: what it reflected was a smooth vertical
            // gradient, so a twenty degree facet tilt changed the colour by a
            // percent and the surface had no way to show its own shape. Clouds
            // are the high-contrast thing in the sky, so the water is given the
            // same field the cloud pass grows - same wind vector, same cell
            // sizes - projected along the reflection ray. Two noise taps, and
            // skipped outright where the Fresnel says this pixel is body, not
            // mirror (looking down at your own feet, and underwater).
            if (fres > 0.05 && R.y > 0.02) {
                vec2 cld = (R.xz / max(R.y, 0.25)) * 70.0 + vec2(t * 0.55, t * 0.19);
                float cm = vnoise(cld * 0.0100) * 0.65 + vnoise(cld * 0.0310 - 11.0) * 0.35;
                float cover = mix(smoothstep(0.50, 0.72, cm), 1.0, rainStrength);
                // Multiplicative, not an absolute grey-white: clouds are the sky
                // with something in front of it, so this stays correct at night
                // (where it must not glow) and at dusk (where it must go warm),
                // and it cannot push the mirror above the sky it is mirroring.
                vec3 skyHere = skyReflect(R.y, horLinV, skyLinV);
                vec3 cldCol = skyHere * mix(vec3(0.34, 0.36, 0.44),
                                           vec3(1.30, 1.28, 1.24),
                                           clamp(0.30 + 0.70 * rSun, 0.0, 1.0));
                refl = mix(refl, cldCol, cover * 0.82);
            }
            // Then break the clouds back up. Without this the cloud masses are the
            // only thing moving in the mirror and the surface looks like oil on
            // water; this rides on the facet noise, so the sparkle sits on the caps.
            refl *= 1.0 + (shimmer - 0.9) * 0.42;
        }
        refl *= 1.0 - rainStrength * 0.40;

        // ---- body ---------------------------------------------------------
        // Depth tints the body from shallow cyan to deep teal, and block light
        // only dims it, so water under a canopy stays water instead of going
        // black. The vanilla texture is kept at 5% for a hint of its pattern
        // only - at any real weight that noisy light blue reads as mud.
        float depthAmt = clamp(dist / 12.0, 0.0, 1.0);
        float lightMask = smoothstep(0.30, 0.92, lm.y);
        vec3 body = mix(vec3(0.040, 0.205, 0.230), vec3(0.008, 0.040, 0.070), depthAmt);
        body += toLinearFast(tex.rgb) * 0.05;
        body *= (0.40 + 0.60 * lightMask) * glcolor.r;

        vec3 ambient = ambientCol * (0.55 + 0.45 * lightMask) + vec3(0.010, 0.014, 0.020);
        float NdotL = max(dot(Nw, lightDirW), 0.0);
        // Half-Lambert: water is transparent, so its shaded side is lit by what
        // comes through it, not by nothing.
        float hl = NdotL * 0.6 + 0.4;
        // Facet lighting over the whole 0-1 range rather than the half-Lambert
        // only: this is the term that gives the surface its light/dark texture
        // when there is no sun glitter to be seen (overcast, night, dusk).
        float facet = clamp(NdotL * 1.35, 0.0, 1.0);
        float ff = facet * facet;
        vec3 lit = body * (ambient * (1.05 + 1.30 * facet)
                         + directCol * (0.16 + 0.85 * ff) * lightMask)
                 + blockCol * 0.5;

        // Caustics: two crossing cosines folded into filaments, jittered by the
        // noise taps already in hand. They only appear where the bed can be seen
        // through the water at all (fres low, shallow, sunlit).
        // Where two wave grids cancel is where the light focuses, so the web is
        // the zero set of their sum - not the peak, which is what I had, and
        // which pow256 then strangled into invisibility.
        // The fade added in 1.5 had a flaw worth naming: cw was the sum of the two
        // cosines *scaled by* lodK, so as the fade closed, cw went to zero - and zero is
        // the value that makes cv *one*, because the web is defined as the zero set of
        // the sum. Fading the caustics out by scaling the input faded them IN at the far
        // end, painting a flat teal wash on open water between roughly 20 and 55 m in a
        // low view. The fade belongs on the result, and the whole term is now skipped
        // when it has nothing to do.
        float lodK = detailVisibility(dist, V.y, 1.05, pxAng);
        float caust = 0.0;
        if (lodK > 0.004 && lightMask > 0.01) {
            float cw = cos((uv.x + uv.y * 0.60) * 5.80 + t * 1.90)
                     + cos((uv.x * 0.70 - uv.y) * 7.00 - t * 2.30) * 0.85;
            float cv = clamp(1.0 - abs(cw) * 0.52 - 0.75 * length(dn), 0.0, 1.0) * lodK;
            float c2 = cv * cv;
            caust = c2 * c2 * cv;
        }
        lit += vec3(0.16, 0.30, 0.26) * caust * directCol * lightMask
             * (1.0 - fres) * hl * 0.85;

        // Light through the crests toward the eye - the turquoise glow.
        float toSun = max(dot(V, lightDirW), 0.0);
        float toSun3 = toSun * toSun * toSun;
        lit += vec3(0.03, 0.30, 0.28) * toSun3 * hl * directCol * 1.1
             * (1.0 - rainStrength * 0.7);

        col = mix(lit, refl, fres);

        // Foam along the steepest wave faces: cheap, and it is what makes the
        // surface look like moving liquid rather than a painted ripple map.
        // The foam along a wave face. During a downpour the whole surface is steepest
        // at the ring fronts, so this is what a rain-slammed river looks like from a
        // bank - white specks rather than a dim grey mirror. Tied to rainStrength
        // because at 0.15 it was only ever a shading accent.
        col += vec3(0.72, 0.86, 0.90) * smoothstep(0.20, 0.42, slope)
             * (0.15 + 0.28 * rainStrength) * (1.0 - fres * 0.6);

        // Not 0.34 at the near end. Water that pale over a sandy bed reads as
        // milk, and milk does not move; the surface detail is only legible if
        // the body keeps the majority of the pixel.
        alpha = clamp(0.56 + depthAmt * 0.28 + fres * 0.16, 0.54, 0.90);
    } else {
        if (tex.a < 0.01) discard;
        vec3 albedo = toLinearFast(tex.rgb * glcolor.rgb);
        float NdotL = max(dot(N, lightDirW), 0.0);
        vec3 ambient = ambientCol * (0.62 + 0.38 * N.y) * skyL + vec3(0.012, 0.013, 0.016);
        col = albedo * (directCol * NdotL * sunMask + ambient + blockCol);
        alpha = tex.a;
    }

    vec3 outCol = finish(col);
    // The day's own air, and whatever mist this hour is holding. Both come from
    // cheap hashes of uniforms that tick once a game tick, so this is a handful of
    // multiplies per pixel - and the day bias is applied to fog density rather than
    // as a colour laid over the frame, so a hazy day still has correct distance.
    vec4 mood = dayMood(float(worldDay));
    vec2 veil = todVeil(mod(float(worldTime), 24000.0) / 24000.0);
    float fog = fogAmount(dist, far, rainStrength, isEyeInWater, mood.y);
    float mist = clamp((veil.x + veil.y) * (0.25 + 0.75 * fog), 0.0, 0.62);
    vec3 fogCol = mistTint(worldHaze(fogColor, endGate, relPos.y / max(dist, 0.0001)), veil);
    outCol = mix(outCol, fogCol, max(fog, mist));

    gl_FragData[0] = vec4(outCol, alpha);
}

#version 120
// Drizzle Lite - terrain (fragment): forward lighting, wet ground, puddles, ripples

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
uniform float wetness;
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
varying float matId;
varying float leafFlag;
varying float endGate;

/* DRAWBUFFERS:0 */

void main() {
    vec4 tex = texture2D(texture, texcoord);
    if (tex.a < 0.1) discard;

    vec3 tint = glcolor.rgb;
    float ao = glcolor.a;
    vec3 albedo = toLinearFast(tex.rgb * tint);

    float dist = length(relPos);
    vec3 N = normalize(worldNormal);
    vec3 V = relPos / max(dist, 0.0001);
    vec2 lm = clamp((lmcoord - 0.03125) * 1.0667, 0.0, 1.0);
    float exposed = smoothstep(0.88, 0.98, lm.y);

    float wet = 0.0;
    float damp = 0.0;
    float upMask = 0.0;
    float puddle = 0.0;
    float pdepth = 0.0;
    float ripl = 0.0;
    vec3 Nr = N;
    // interpolated constants, converted once per vertex instead of once per pixel
    vec3 skyLin = skyLinV;
    vec3 horLin = horLinV;

    #ifdef WET_GROUND
    wet = wetness * exposed;
    if (wet > 0.01) {
        vec3 wp = relPos + cameraPosition;
        upMask = smoothstep(0.55, 0.92, N.y);
        // The film, as distinct from the pools. A wall or a steep slope does get wet
        // while it is actually raining, it just drains faster, so it gets a third of the
        // weight a flat face gets instead of zero. There was no such term before: every
        // pixel of the world that was not nearly horizontal stayed bone dry however
        // hard it poured, which is most of what a player sees when looking at a build.
        damp = wet * (0.34 + 0.66 * upMask);

        // Biome-tinted blocks (grass, leaves) collect water too, just less than
        // stone and dirt. Excluding them entirely was why puddles looked scarce; the
        // 35% penalty that replaced the exclusion was still too harsh on a swamp floor,
        // which is nearly all tinted grass, so it is 22% now.
        float sat = max(max(tint.r, tint.g), tint.b) - min(min(tint.r, tint.g), tint.b);
        float plain = (1.0 - smoothstep(0.10, 0.55, sat) * 0.22) * (1.0 - matId * 0.85);

        #ifdef PUDDLES
        // Broad blobs plus a higher octave so the outlines stay lumpy instead of
        // circular. Lower threshold = more puddles; PUDDLE_AMOUNT pushes it further.
        // The threshold moved with it and the ramp widened, because a puddle with a
        // one-code edge is a decal and one with a soft edge is water.
        vec2 pp = wp.xz * 0.26;
        float thr = 0.69 - 0.15 * wet - 0.10 * (PUDDLE_AMOUNT - 1.0);
        // Coarse octave first, and the fine one only where it can still change the
        // answer: the second octave is worth 0.38 of the sum, so a pixel whose broad
        // shape is more than 0.38 below the puddle threshold cannot become a puddle no
        // matter what it says. On a lightly wet day that rejects most of the world
        // before spending four more hash lookups on it.
        float pc = vnoise(pp) * 0.62;
        float pn = pc + (pc + 0.38 > thr ? vnoise(pp * 3.30 + 13.0) * 0.38 : 0.0);
        puddle = smoothstep(thr, thr + 0.100, pn) * upMask * plain;
        pdepth = smoothstep(thr, thr + 0.300, pn) * upMask * plain;
        #endif

        // Darkening is driven by the film, not by wetness itself, so a vertical face
        // loses some of its colour to water as well. Flat ground ends up where it was.
        albedo *= mix(1.0, 0.60, damp);
        albedo *= 1.0 - (0.14 + 0.30 * pdepth) * puddle;

        #ifdef RIPPLES
        if (rainStrength > 0.05) {
            // Wet stone carries the same ring field, so it needs the same cutoff:
            // a puddle 40 m away cannot resolve a drop ring either, and the cutoff
            // has to be in pixels for the same reason the water one is.
            float pd = length(relPos);
            float pxAng = pxAngV;
            float rvis = detailVisibility(pd, relPos.y / max(pd, 0.0001), 0.25, pxAng);
            if (rvis > 0.004) {
                // Two layers of rings where there is standing water, one where there is
                // only a film. That is not just the cost saving (the second layer is
                // another exp and sin, and the field covers every wet pixel in view now
                // rather than the 46% that happened to fall inside a puddle): a film
                // stretched over stone cannot hold a small ring the way a pool can, so
                // the damp ground *should* show fewer, wider rings.
                if (puddle > 0.02) {
                    vec2 rn = rippleNormal(wp.xz, frameTimeCounter, rainStrength * 0.85) * rvis;
                    Nr = normalize(N + vec3(rn.x, 0.0, rn.y) * 0.9);
                    ripl = length(rn) * puddle;
                } else {
                    vec2 rn = rippleLayer(wp.xz * 1.2, frameTimeCounter, rainStrength * 0.7)
                              * rvis * 0.6;
                    Nr = normalize(N + vec3(rn.x, 0.0, rn.y) * (0.26 + 0.50 * damp));
                    ripl = length(rn) * damp;
                }
            }
        }
        #endif
    }
    #endif

    // ---- lighting (no shadow map: skylight stands in for shadows) ----
    float NdotL = max(dot(N, lightDirW), 0.0);
    float sunMask = smoothstep(0.90, 0.99, lm.y);
    float skyL = lm.y * lm.y;
    float bl = lm.x * lm.x * lm.x;

    vec3 ambient = ambientCol * (0.62 + 0.38 * N.y) * skyL + vec3(0.012, 0.013, 0.016);
    float dayAmt = clamp(dot(directCol, vec3(0.3)), 0.0, 1.0);
    vec3 blockCol = vec3(1.0, 0.58, 0.27) * (bl * 2.4) * (1.0 - 0.45 * sunMask * dayAmt);

    vec3 col = albedo * (directCol * NdotL * sunMask + (ambient + blockCol) * ao);

    // ---- sunlight through leaves (the SEUS canopy glow) --------------------
    // Foliage is not opaque. Light enters the far face of a leaf and leaves the
    // near one, so a canopy lit from behind lights up from the inside - and that
    // is precisely the moment a flat diffuse model draws it black, because the
    // face normal points away from the sun. Modelled with no taps and no buffers:
    // it peaks looking into the sun on faces that are in shadow.
    #ifdef LEAF_GLOW
    if (leafFlag > 0.5 && dayAmt > 0.02) {
        float dl = max(length(relPos), 0.0001);
        float through = max(dot(-lightDirW, -relPos / dl), 0.0);
        float t4 = through * through; t4 = t4 * t4;
        float sss = t4 * (1.0 - NdotL) * sunMask;
        if (sss > 0.002) {
            col += albedo * sss * directCol
                 * mix(vec3(0.52, 0.86, 0.38), vec3(1.00, 0.70, 0.34), 1.0 - dayAmt)
                 * 0.9;
        }
    }
    #endif

    // ---- wet reflections ----
    #ifdef WET_GROUND
    if (wet > 0.01) {
        float cosT = clamp(dot(-V, Nr), 0.0, 1.0);
        float u = 1.0 - cosT;
        float u2 = u * u;
        float fres = 0.02 + 0.98 * u2 * u2 * u;          // u^5, cheaper than pow()
        vec3 R = reflect(V, Nr);
        vec3 refl = skyReflect(R.y, horLin, skyLin) * 1.6 * exposed;
        float rSun = max(dot(R, lightDirW), 0.0);

        #ifdef PUDDLES
        // A pool mirroring a smooth vertical gradient is a black hole: twenty degrees
        // of facet tilt changes the colour by a percent, so the pool has no way to show
        // its own shape and reads as a stain. Clouds are the high-contrast thing in the
        // sky, so pools are given the same field the sea mirror grows - same wind, same
        // projection - from one noise tap instead of the water shader's two, and only
        // where there is a pool and a sky above it to see. Multiplicative, so it stays
        // dark at night and warm at dusk like everything else that mirrors the sky.
        if (puddle > 0.02 && R.y > 0.02) {
            vec2 cld = (R.xz / max(R.y, 0.25)) * 70.0
                     + vec2(frameTimeCounter * 0.55, frameTimeCounter * 0.19);
            float cm = vnoise(cld * 0.0130);
            float cover = mix(smoothstep(0.48, 0.72, cm), 1.0, rainStrength);
            vec3 cldCol = refl * mix(vec3(0.36, 0.38, 0.46), vec3(1.32, 1.30, 1.26),
                                     clamp(0.32 + 0.68 * rSun, 0.0, 1.0));
            refl = mix(refl, cldCol, cover * 0.80);
        }
        #endif

        // A smooth water interface really does return about two percent of the sky at
        // normal incidence, and that is exactly what the old term paid out: 1.2% of the
        // sky at 2 m, 5.1% at 4 m, which is nothing, which is why the ground looked dry
        // right where the player was standing and wet only on the far bank. Damp stone
        // is not a smooth interface - the film fills the pores and the surface tilts a
        // hundred ways at once, so the pixel returns a *blurred* image of the sky: the
        // same energy spread over a wide lobe. Modelled as a floor under the Fresnel,
        // 0.11 at full wetness, roughly what a lobe a few degrees wide integrates to.
        // Pools keep the honest curve, because a pool is a smooth interface.
        float film = max(fres, 0.11 * damp);
        float amt = puddle * (0.22 + 0.78 * fres) * (0.75 + 0.25 * pdepth)
                  + damp * film * 1.30;
        col = mix(col, refl, clamp(amt, 0.0, 1.0));

        // Glitter. pow256 for the pools: tight, hot, sits on the ripple crests. A
        // sixteenth power for the film: the wide band of light a damp path throws toward
        // the sun, which is the single cue that says wet from across a room. Moonlight is
        // an order of magnitude dimmer than sunlight and a wet night street is the
        // situation where the glint matters most, so it gets some of that back - keyed on
        // the colour of the light rather than its strength, because rain dims the sun by
        // the same factor and must not be read as night.
        float s2 = rSun * rSun;
        float s16 = s2 * s2 * s2 * s2;
        float nightG = mix(1.0, 2.4, clamp((directCol.b - directCol.r) * 4.5, 0.0, 1.0));
        col += directCol * nightG * (pow256(rSun) * puddle * (0.3 + fres) * 3.0
                                   + s16 * damp * 0.55);
        // The ring fronts. A ring is a facet tilt, so what it can add is bounded by how
        // mirror-like the pixel already is - a crest at normal incidence on a film changes
        // almost nothing, a crest at a grazing angle flashes. Without the fres factor this
        // term could put a pool's ring crest above the brightness of the sky it is
        // mirroring (measured: p99.9 reached 1.7x), which reads as white polka dots on the
        // ground instead of rain.
        col += refl * ripl * (0.40 + 0.60 * rainStrength) * (0.35 + 0.65 * fres);
    }
    #endif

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

    gl_FragData[0] = vec4(outCol, tex.a);
}

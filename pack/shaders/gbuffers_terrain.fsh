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

        // Biome-tinted blocks (grass, leaves) collect water too, just less than
        // stone and dirt. Excluding them entirely was why puddles looked scarce.
        float sat = max(max(tint.r, tint.g), tint.b) - min(min(tint.r, tint.g), tint.b);
        float plain = (1.0 - smoothstep(0.10, 0.55, sat) * 0.35) * (1.0 - matId * 0.85);

        #ifdef PUDDLES
        // Broad blobs plus a higher octave so the outlines stay lumpy instead of
        // circular. Lower threshold = more puddles; PUDDLE_AMOUNT pushes it further.
        vec2 pp = wp.xz * 0.26;
        float thr = 0.72 - 0.16 * wet - 0.085 * (PUDDLE_AMOUNT - 1.0);
        // Coarse octave first, and the fine one only where it can still change the
        // answer: the second octave is worth 0.38 of the sum, so a pixel whose broad
        // shape is more than 0.38 below the puddle threshold cannot become a puddle no
        // matter what it says. On a lightly wet day that rejects most of the world
        // before spending four more hash lookups on it.
        float pc = vnoise(pp) * 0.62;
        float pn = pc + (pc + 0.38 > thr ? vnoise(pp * 3.30 + 13.0) * 0.38 : 0.0);
        puddle = smoothstep(thr, thr + 0.075, pn) * upMask * plain;
        pdepth = smoothstep(thr, thr + 0.26, pn) * upMask * plain;
        #endif

        albedo *= mix(1.0, 0.60, wet * (0.6 + 0.4 * upMask));
        albedo *= 1.0 - (0.14 + 0.30 * pdepth) * puddle;

        #ifdef RIPPLES
        if (puddle > 0.02 && rainStrength > 0.05) {
            // Wet stone carries the same ring field, so it needs the same cutoff:
            // a puddle 40 m away cannot resolve a drop ring either, and the cutoff
            // has to be in pixels for the same reason the water one is.
            float pd = length(relPos);
            float pxAng = pxAngV;
            float rvis = detailVisibility(pd, relPos.y / max(pd, 0.0001), 0.25, pxAng);
            vec2 rn = rippleNormal(wp.xz, frameTimeCounter, rainStrength * 0.85) * rvis;
            Nr = normalize(N + vec3(rn.x, 0.0, rn.y) * 0.9);
            ripl = length(rn) * puddle;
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
        float amt = puddle * (0.20 + 0.80 * fres) * (0.75 + 0.25 * pdepth)
                  + wet * upMask * fres * 0.45;
        col = mix(col, refl, clamp(amt, 0.0, 1.0));
        float glint = pow256(max(dot(R, lightDirW), 0.0));
        col += directCol * glint * puddle * (0.3 + fres) * 3.0;
        col += refl * ripl * 0.5;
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

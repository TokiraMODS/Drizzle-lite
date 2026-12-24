#version 120
// Drizzle Lite - water & translucents (fragment)
// Waves + sky reflection + subsurface glow + sun glitter + rain ripples.
// No SSR, no refraction, no depth read.

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

uniform sampler2D texture;
uniform vec3 cameraPosition;
uniform vec3 fogColor;
uniform vec3 skyColor;
uniform float far;
uniform float rainStrength;
uniform float frameTimeCounter;
uniform int isEyeInWater;


varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying vec3 worldNormal;
varying vec3 relPos;
varying vec3 directCol;
varying vec3 ambientCol;
varying vec3 lightDirW;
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

        // Four scales of water: a slow swell that rolls the whole surface, two
        // wave trains crossing at an angle, and a fine chop. All of it analytic -
        // the derivative of a cosine is its slope, so the normals cost multiplies
        // and no taps. The fine terms fade out with distance, which is what stops
        // distant water shimmering like static.
        float near = 1.0 - smoothstep(7.0, 26.0, dist);
        vec2 g = vec2(
            cos(uv.x * 0.34 + uv.y * 0.17 + t * 0.45) * 1.10
          + cos(uv.x * 1.6 + t * 1.2)
          + cos((uv.x + uv.y) * 2.9 - t * 1.7) * 0.6
          + (cos(uv.x * 5.3 + uv.y * 3.1 + t * 2.3) * 0.34 + cos(uv.x * 9.7 - uv.y * 7.3 + t * 3.4) * 0.13) * near,
            cos(uv.y * 0.41 - uv.x * 0.15 - t * 0.38) * 1.10
          + cos(uv.y * 1.3 + t * 1.0)
          + cos((uv.x + uv.y) * 2.9 - t * 1.7) * 0.6
          + (cos(uv.y * 4.7 - uv.x * 2.9 - t * 2.1) * 0.34 + cos(uv.y * 8.9 + uv.x * 6.1 - t * 3.1) * 0.13) * near
        ) * 0.030 * WAVE_STRENGTH;
        g *= smoothstep(0.35, 0.9, N.y);

        #ifdef RIPPLES
        if (rainStrength > 0.05 && exposed > 0.01) {
            vec2 rn = rippleNormal(uv, t, rainStrength * 0.85);
            g += rn * 0.8 * exposed;
        }
        #endif

        vec3 Nw = normalize(N + vec3(g.x, 0.0, g.y));

        float cosT = clamp(dot(-V, Nw), 0.0, 1.0);
        float u = 1.0 - cosT;
        float u2 = u * u;
        float fres = 0.02 + 0.98 * u2 * u2;                // u^4, cheaper than pow()
        if (isEyeInWater == 1) fres = 0.0;

        vec3 R = reflect(V, Nw);
        vec3 refl;
        if (endGate > 0.5) {
            // End: reflect the void and the ring of gas instead of the sky colours
            // (which are meaningless there, and cost 6 pow() to linearise).
            refl = skyReflectEnd(R.y) * 2.2;
        } else {
            vec3 skyLin = toLinear(skyColor);
            vec3 horLin = toLinear(fogColor);
            float skyVis = smoothstep(0.3, 0.95, lm.y);
            refl = skyReflect(R.y, horLin, skyLin) * 1.5 * mix(0.15, 1.0, skyVis);
            // A real sky is not vertically uniform: warm light pools around the sun
            // and along the horizon, so the reflection has to know where it is
            // looking. Without this the water mirrors a flat blue slab.
            float rSun = max(dot(R, lightDirW), 0.0);
            float rSun3 = rSun * rSun * rSun;
            float rLow = 1.0 - smoothstep(0.0, 0.42, R.y);
            refl += mix(vec3(1.0, 0.82, 0.52), vec3(1.0, 0.42, 0.14), rLow)
                  * rSun3 * rLow * sunMask * 0.55 * (1.0 - rainStrength * 0.85);
        }

        vec3 base = mix(toLinear(tex.rgb * glcolor.rgb), toLinear(glcolor.rgb) * 0.4, 0.5);
        float NdotL = max(dot(Nw, lightDirW), 0.0);
        vec3 ambient = ambientCol * skyL + vec3(0.012, 0.013, 0.016);
        vec3 lit = base * (ambient + directCol * 0.35 * NdotL * sunMask + blockCol);
        // Water is not grey at a distance: it absorbs red and keeps teal, so the
        // body colour has to drift that way the further the eye travels through it.
        lit = mix(lit, lit * vec3(0.42, 0.78, 0.86) + vec3(0.000, 0.014, 0.026),
                  smoothstep(2.0, 16.0, dist) * 0.75);

        col = mix(lit, refl, fres);

        // Subsurface scatter: sunlight coming through the crests towards the eye.
        // Strong looking down the sun, gone at grazing angles (where the surface is
        // a mirror anyway), and mostly gone in rain. This glow is the single
        // biggest thing Bliss-style water has that plain water does not.
        float toSun = max(dot(V, lightDirW), 0.0);
        float toSun3 = toSun * toSun * toSun;
        float crest = clamp(NdotL * 1.45 - 0.12, 0.0, 1.0);
        col += vec3(0.05, 0.40, 0.34) * toSun3 * crest * (1.0 - fres) * directCol
             * 1.15 * (1.0 - rainStrength * 0.7) * sunMask;

        float s = max(dot(R, lightDirW), 0.0);
        float glint = pow512(s) * 8.0 + pow32(s) * 0.22;
        // Break the mirror streak into sparkles: modulate the lobe by one noise tap
        // riding on the fine chop, which is exactly what a real sun glitter is.
        glint *= 0.55 + 0.85 * vnoise(uv * 0.9 + vec2(t * 0.35, -t * 0.22));
        col += directCol * glint * sunMask * (1.0 - fres * 0.5);

        alpha = mix(0.62, 0.96, fres);
    } else {
        if (tex.a < 0.01) discard;
        vec3 albedo = toLinear(tex.rgb * glcolor.rgb);
        float NdotL = max(dot(N, lightDirW), 0.0);
        vec3 ambient = ambientCol * (0.62 + 0.38 * N.y) * skyL + vec3(0.012, 0.013, 0.016);
        col = albedo * (directCol * NdotL * sunMask + ambient + blockCol);
        alpha = tex.a;
    }

    vec3 outCol = finish(col);
    float fog = fogAmount(dist, far, rainStrength, isEyeInWater);
    outCol = mix(outCol, worldHaze(fogColor, endGate, relPos.y / max(dist, 0.0001)), fog);

    gl_FragData[0] = vec4(outCol, alpha);
}

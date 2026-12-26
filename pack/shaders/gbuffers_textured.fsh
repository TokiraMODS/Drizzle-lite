#version 120
// Drizzle Lite - entities, hand, particles (fragment)

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

uniform sampler2D texture;
uniform vec3 fogColor;
uniform float far;
uniform float rainStrength;
uniform int worldDay;
uniform int worldTime;
uniform int isEyeInWater;
uniform vec4 entityColor;

varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying vec3 worldNormal;
varying vec3 relPos;
varying vec3 directCol;
varying vec3 ambientCol;
varying vec3 lightDirW;
varying float endGate;

/* DRAWBUFFERS:0 */

void main() {
    vec4 tex = texture2D(texture, texcoord) * vec4(glcolor.rgb, 1.0);
    float alpha = tex.a * glcolor.a;
    if (alpha < 0.05) discard;

    vec3 albedo = toLinearFast(tex.rgb);
    vec3 N = normalize(worldNormal);
    vec2 lm = clamp((lmcoord - 0.03125) * 1.0667, 0.0, 1.0);

    // Soft half-lambert so entities don't get harsh black sides.
    float NdotL = max(dot(N, lightDirW) * 0.7 + 0.3, 0.0);
    float sunMask = smoothstep(0.90, 0.99, lm.y);
    float skyL = lm.y * lm.y;
    float bl = lm.x * lm.x * lm.x;

    vec3 ambient = ambientCol * (0.70 + 0.30 * N.y) * skyL + vec3(0.012, 0.013, 0.016);
    vec3 blockCol = vec3(1.0, 0.58, 0.27) * (bl * 2.4);

    vec3 col = albedo * (directCol * NdotL * sunMask + ambient + blockCol);
    vec3 outCol = finish(col);

    // damage flash / creeper flash
    outCol = mix(outCol, entityColor.rgb, entityColor.a);

    float d = max(length(relPos), 0.0001);
    // The day's own air, and whatever mist this hour is holding. Both come from
    // cheap hashes of uniforms that tick once a game tick, so this is a handful of
    // multiplies per pixel - and the day bias is applied to fog density rather than
    // as a colour laid over the frame, so a hazy day still has correct distance.
    vec4 mood = dayMood(float(worldDay));
    vec2 veil = todVeil(mod(float(worldTime), 24000.0) / 24000.0);
    float fog = fogAmount(d, far, rainStrength, isEyeInWater, mood.y);
    float mist = clamp((veil.x + veil.y) * (0.25 + 0.75 * fog), 0.0, 0.62);
    vec3 fogCol = mistTint(worldHaze(fogColor, endGate, relPos.y / d), veil);
    outCol = mix(outCol, fogCol, max(fog, mist));

    gl_FragData[0] = vec4(outCol, alpha);
}

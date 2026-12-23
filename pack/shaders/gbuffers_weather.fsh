#version 120
// Drizzle Lite - rain / snow (fragment)
// Thin, cool, translucent streaks that pick up the sky tint and glow near warm lights.

uniform sampler2D texture;
uniform vec3 fogColor;

varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying float dayAmt;

/* DRAWBUFFERS:0 */

void main() {
    vec4 t = texture2D(texture, texcoord);
    if (t.a < 0.02) discard;

    vec2 lm = clamp((lmcoord - 0.03125) * 1.0667, 0.0, 1.0);

    float dayL = mix(0.14, 1.0, dayAmt) * (0.35 + 0.65 * lm.y);
    vec3 col = vec3(0.80, 0.86, 0.96) * dayL;
    col = mix(col, fogColor * 1.1, 0.30);
    col += vec3(1.0, 0.65, 0.35) * (lm.x * lm.x) * 0.45;

    float a = t.a * glcolor.a * 0.8;
    gl_FragData[0] = vec4(col, a);
}

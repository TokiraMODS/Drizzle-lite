#version 120
// Drizzle Lite - clouds (fragment): grey-blue and heavier in rain, fade into the haze

uniform sampler2D texture;
uniform vec3 fogColor;
uniform float far;
uniform float rainStrength;

varying vec2 texcoord;
varying vec4 glcolor;
varying float dist;

/* DRAWBUFFERS:0 */

void main() {
    vec4 c = texture2D(texture, texcoord) * glcolor;
    if (c.a < 0.01) discard;

    vec3 col = c.rgb;
    col = mix(col, col * vec3(0.55, 0.60, 0.70), rainStrength);

    float f = smoothstep(far * 0.35, far * 1.2, dist);
    col = mix(col, fogColor, f * 0.8);

    gl_FragData[0] = vec4(col, c.a * (1.0 - f * 0.7));
}

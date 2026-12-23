#version 120
// Drizzle Lite - sun & moon (fragment): unlit, slightly boosted

uniform sampler2D texture;

varying vec2 texcoord;
varying vec4 glcolor;

/* DRAWBUFFERS:0 */

void main() {
    vec4 c = texture2D(texture, texcoord) * glcolor;
    c.rgb *= 1.15;
    gl_FragData[0] = c;
}

#version 120
// Drizzle Lite - final pass
// Colour grading only: saturation, a touch of rain desaturation, soft contrast
// and a light vignette. One texture fetch per pixel.
//
// v1.1: the camera raindrops are gone. They were the most expensive thing in
// the pack per pixel - two screen-space drop fields plus a second textured
// fetch - and they were the most complained about, so the final pass is now
// essentially free.

#include "/lib/settings.glsl"

uniform sampler2D colortex0;
uniform float rainStrength;

varying vec2 texcoord;

void main() {
    vec3 col = texture2D(colortex0, texcoord).rgb;

    // grading
    float l = dot(col, vec3(0.299, 0.587, 0.114));
    col = mix(vec3(l), col, SATURATION);
    col = mix(col, vec3(l), rainStrength * 0.12);
    col = mix(col, col * col * (3.0 - 2.0 * col), 0.18);

    vec2 v = texcoord - 0.5;
    col *= 1.0 - dot(v, v) * 0.45;

    gl_FragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

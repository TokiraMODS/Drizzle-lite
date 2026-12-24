#version 120
// Drizzle Lite - clouds (vertex)
// The fragment pass lights the sheet against the sun, so it needs the cloud
// fragment's world position and the sun in world space. Both are per-vertex
// constant-ish work that would otherwise be three matrix multiplies per pixel.

#include "/lib/settings.glsl"

uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform vec3 sunPosition;

varying vec2 texcoord;
varying vec4 glcolor;
varying float dist;
varying vec3 worldPos;
varying vec3 sunWorld;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    glcolor = gl_Color;

    vec4 vp = gl_ModelViewMatrix * gl_Vertex;
    dist = length(vp.xyz);

    vec4 wp = gbufferModelViewInverse * vp;
    worldPos = wp.xyz + cameraPosition;

    float sl = max(length(sunPosition), 0.0001);
    sunWorld = mat3(gbufferModelViewInverse) * (sunPosition / sl);

    gl_Position = gl_ProjectionMatrix * vp;
}

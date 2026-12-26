#version 120
// Drizzle Lite - clouds (vertex)
// The fragment pass lights the sheet against the sun, so it needs the cloud
// fragment's world position and the sun in world space. Both are per-vertex
// constant-ish work that would otherwise be three matrix multiplies per pixel.

#include "/lib/settings.glsl"

uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform vec3 sunPosition;
uniform vec3 moonPosition;
uniform vec3 upPosition;

varying vec2 texcoord;
varying vec4 glcolor;
varying float dist;
varying vec3 worldPos;
varying vec3 sunWorld;
varying vec3 moonWorld;
varying float moonUpF;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    glcolor = gl_Color;

    vec4 vp = gl_ModelViewMatrix * gl_Vertex;
    dist = length(vp.xyz);

    vec4 wp = gbufferModelViewInverse * vp;
    worldPos = wp.xyz + cameraPosition;

    float sl = max(length(sunPosition), 0.0001);
    sunWorld = mat3(gbufferModelViewInverse) * (sunPosition / sl);

    // The moon has to be tracked too, or the cloud layer has nothing to be lit by after
    // dusk. Both are view-space from the loader, hence the same un-rotate.
    float ml = max(length(moonPosition), 0.0001);
    moonWorld = mat3(gbufferModelViewInverse) * (moonPosition / ml);
    moonUpF = dot(normalize(moonPosition), normalize(upPosition));

    gl_Position = gl_ProjectionMatrix * vp;
}

#version 120
// Drizzle Lite - entities, hand, particles (vertex)
// Also the fallback for entities / hand / block entities-in-hand.

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform vec3 sunPosition;
uniform vec3 upPosition;
uniform vec3 shadowLightPosition;
uniform vec3 skyColor;
uniform float rainStrength;
uniform int worldDay;
uniform float endFlag;

varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying vec3 worldNormal;
varying vec3 relPos;
varying vec3 directCol;
varying vec3 ambientCol;
varying vec3 lightDirW;
varying float endGate;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    lmcoord  = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    glcolor  = gl_Color;

    vec4 pos = gbufferModelViewInverse * (gl_ModelViewMatrix * gl_Vertex);
    relPos = pos.xyz;
    gl_Position = gl_ProjectionMatrix * (gbufferModelView * pos);

    // Particles may have no usable normal: fall back to "up".
    vec3 n = gl_NormalMatrix * gl_Normal;
    float nl = length(n);
    worldNormal = (nl > 0.01) ? mat3(gbufferModelViewInverse) * (n / nl) : vec3(0.0, 1.0, 0.0);

    float ul = max(length(upPosition), 0.0001);
    float sl = max(length(sunPosition), 0.0001);
    float sunUp = dot(sunPosition / sl, upPosition / ul);
    vec3 dc;
    vec3 ac;
    // Computed once per vertex: the same gate drives the lighting, the
    // water reflection and the End haze, and it is cheap enough to not
    // want to be repeated on every pixel.
    endGate = endDetect(endFlag, shadowLightPosition);
    sceneLight(endGate, sunUp, rainStrength, toLinear(skyColor), float(worldDay),
               mat3(gbufferModelViewInverse), shadowLightPosition,
               lightDirW, dc, ac);
    directCol = dc;
    ambientCol = ac;
}

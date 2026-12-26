#version 120
// Drizzle Lite - water & translucents (vertex)

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

attribute vec4 mc_Entity;

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform vec3 sunPosition;
uniform vec3 upPosition;
uniform vec3 shadowLightPosition;
uniform vec3 skyColor;
uniform vec3 fogColor;
uniform float viewHeight;
uniform mat4 gbufferProjectionInverse;
uniform float rainStrength;
uniform int worldDay;
uniform float frameTimeCounter;
uniform float endFlag;

varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying vec3 worldNormal;
varying vec3 relPos;
varying vec3 directCol;
varying vec3 ambientCol;
varying vec3 lightDirW;
// skyColor and fogColor are uniforms: identical for every pixel in the frame. They
// used to be converted with toLinear() - three pow(), i.e. six quarter-rate
// transcendentals on Iris Xe - inside the fragment shader, which meant every single
// water pixel paid twelve of them for a constant. They are now converted once per
// vertex and interpolated as a constant. Bit-identical result, nothing to tune.
varying vec3 skyLinV;
varying vec3 horLinV;
varying float pxAngV;
varying float isWater;
varying float endGate;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    lmcoord  = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    glcolor  = gl_Color;

    int id = int(mc_Entity.x + 0.5);
    isWater = (id == 10001) ? 1.0 : 0.0;

    vec4 pos = gbufferModelViewInverse * (gl_ModelViewMatrix * gl_Vertex);

    vec3 n = normalize(gl_NormalMatrix * gl_Normal);
    vec3 nw = mat3(gbufferModelViewInverse) * n;
    worldNormal = nw;

    if (id == 10001) {
        vec3 wp = pos.xyz + cameraPosition;
        float t = frameTimeCounter;
        float topFace = step(0.9, nw.y);
        float wave = sin(wp.x * 1.3 + t * 1.4) * 0.5 + sin(wp.z * 1.7 - t * 1.1) * 0.5;
        pos.y += topFace * wave * 0.03 * WAVE_STRENGTH;
    }

    relPos = pos.xyz;
    gl_Position = gl_ProjectionMatrix * (gbufferModelView * pos);

    float ul = max(length(upPosition), 0.0001);
    float sl = max(length(sunPosition), 0.0001);
    float sunUp = dot(sunPosition / sl, upPosition / ul);
    vec3 dc;
    vec3 ac;
    // Computed once per vertex: the same gate drives the lighting, the
    // water reflection and the End haze, and it is cheap enough to not
    // want to be repeated on every pixel.
    endGate = endDetect(endFlag, shadowLightPosition);
    skyLinV = toLinear(skyColor);
    horLinV = toLinear(fogColor);
    pxAngV = pixelAngle(viewHeight, gbufferProjectionInverse[1][1]);
    sceneLight(endGate, sunUp, rainStrength, skyLinV, float(worldDay),
               mat3(gbufferModelViewInverse), shadowLightPosition,
               lightDirW, dc, ac);
    directCol = dc;
    ambientCol = ac;
}

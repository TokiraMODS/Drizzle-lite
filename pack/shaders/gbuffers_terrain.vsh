#version 120
// Drizzle Lite - terrain (vertex): plant sway, per-vertex light colours

#include "/lib/settings.glsl"
#include "/lib/common.glsl"

attribute vec4 mc_Entity;
attribute vec4 mc_midTexCoord;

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
// See gbuffers_water.vsh: the sky and fog colours are uniforms, so their pow()
// conversion belongs here, not on every wet pixel of every block in the world.
varying vec3 skyLinV;
varying vec3 horLinV;
varying float pxAngV;
varying float matId;
varying float leafFlag;
varying float endGate;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    lmcoord  = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    glcolor  = gl_Color;

    int id = int(mc_Entity.x + 0.5);
    bool isPlant = (id == 10002);
    bool isLeaf  = (id == 10003);
    matId = isPlant ? 1.0 : 0.0;
    leafFlag = (isPlant || isLeaf) ? 1.0 : 0.0;

    vec4 pos = gbufferModelViewInverse * (gl_ModelViewMatrix * gl_Vertex);

    #ifdef WAVING_PLANTS
    if (isPlant || isLeaf) {
        vec3 wp = pos.xyz + cameraPosition;
        float t = frameTimeCounter;
        float top = step(gl_MultiTexCoord0.t, mc_midTexCoord.t);
        float amp = isPlant ? 0.07 * top : 0.025;
        float wind = 1.0 + rainStrength * 1.2;
        pos.x += (sin(t * 1.8 + wp.x * 0.9 + wp.z * 0.7) + 0.4 * sin(t * 3.1 + wp.z * 1.7)) * amp * wind;
        pos.z += cos(t * 1.5 + wp.x * 0.6 + wp.z * 1.1) * amp * 0.6 * wind;
    }
    #endif

    relPos = pos.xyz;
    gl_Position = gl_ProjectionMatrix * (gbufferModelView * pos);

    vec3 n = normalize(gl_NormalMatrix * gl_Normal);
    vec3 nw = mat3(gbufferModelViewInverse) * n;
    worldNormal = isPlant ? vec3(0.0, 1.0, 0.0) : nw;

    // Dimension-aware light (sun & moon outside, aurora glow in the End). This
    // also avoids normalising shadowLightPosition, which is 0 in the End.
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

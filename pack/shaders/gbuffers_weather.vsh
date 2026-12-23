#version 120
// Drizzle Lite - rain / snow (vertex)
// Wind shear makes the streaks lean, like real wind-driven rain.

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform vec3 sunPosition;
uniform vec3 upPosition;

varying vec2 texcoord;
varying vec2 lmcoord;
varying vec4 glcolor;
varying float dayAmt;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    lmcoord  = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    glcolor  = gl_Color;

    vec4 pos = gbufferModelViewInverse * (gl_ModelViewMatrix * gl_Vertex);
    pos.xz += vec2(0.14, 0.05) * pos.y;
    gl_Position = gl_ProjectionMatrix * (gbufferModelView * pos);

    float sunUp = dot(normalize(sunPosition), normalize(upPosition));
    dayAmt = smoothstep(-0.15, 0.25, sunUp);
}

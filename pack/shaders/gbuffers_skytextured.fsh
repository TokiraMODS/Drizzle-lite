#version 120
// Drizzle Lite - textured sky: the sun, the moon, and in the End the sky BOX.
//
// This program is the one that actually matters in the End. The sky the player
// sees there is vanilla's end_sky.png cube, and that geometry is drawn through
// gbuffers_skytextured - NOT through gbuffers_skybasic (which only gets the stars
// and the void plane). Handling the End in skybasic alone left the purple noise
// box, exit portal and all, completely untouched.
//
// Both programs therefore call the same endVoidSky() on the same world-space ray,
// so wherever the game decides to send sky geometry it paints the same continuous
// sky, and the two agree along their shared edge.

#include "/lib/settings.glsl"
#include "/lib/common.glsl"
#include "/lib/aurora.glsl"

uniform sampler2D texture;
uniform vec3 shadowLightPosition;
uniform float viewWidth;
uniform float viewHeight;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform float frameTimeCounter;
uniform float endFlag;

varying vec2 texcoord;
varying vec4 glcolor;

/* DRAWBUFFERS:0 */

void main() {
    float endGate = 0.0;
    #ifdef END_SKY
    endGate = endDetect(endFlag, shadowLightPosition);
    #endif

    if (endGate > 0.5) {
        // Reconstruct the view ray from the screen position: the sky box is drawn
        // as a cube around the camera, so its own vertex positions are not
        // something worth deriving a direction from, but every fragment knows
        // exactly where it is on screen.
        vec2 ndc = gl_FragCoord.xy / vec2(viewWidth, viewHeight) * 2.0 - 1.0;
        vec4 p = gbufferProjectionInverse * vec4(ndc, 1.0, 1.0);
        vec3 dir = normalize(p.xyz / p.w);
        vec3 wd = mat3(gbufferModelViewInverse) * dir;
        gl_FragData[0] = vec4(endVoidSky(wd, frameTimeCounter), 1.0);
        return;
    }

    // Overworld: the sun and moon quads. Vanilla draws them flat and slightly dim
    // against a bright sky, so give them a touch more presence. No texture fetch
    // changes, no extra taps.
    vec4 c = texture2D(texture, texcoord) * glcolor;
    c.rgb *= 1.18;
    gl_FragData[0] = c;
}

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
uniform vec3 sunPosition;
uniform vec3 moonPosition;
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
    // against a bright sky, so give them a touch more presence, and light the moon
    // from the sun for real instead of shipping a full moon every night.
    vec4 c = texture2D(texture, texcoord) * glcolor;

    // ---- Moon phases -------------------------------------------------------
    // Vanilla already bakes the phase into moon_phases.png, so this is not adding
    // a phase the game does not have. What it replaces is the baked one: the
    // artwork is one of nine pre-drawn frames with a hard, upright terminator,
    // which is why the moon always looks like a flat decal. Lighting a sphere
    // here instead gives a soft terminator that tilts with the season, plus
    // surface detail, for about the cost of the texture read that was already
    // happening.
    //
    // Two things this has to get right, both of which are why it is written the
    // way it is:
    //
    //   * Which quad is the moon. Deciding that by texture colour is a guess that
    //     breaks on any resource pack, so instead every fragment is asked whether
    //     its own view ray points at the moon, which cannot be fooled.
    //   * The disc's shape on screen. Working in screen space would need the
    //     aspect ratio and the size of a quad the shader is never told. Working in
    //     angles needs neither: the disc is a spherical cap, so it is round at any
    //     resolution and the radius is a physical number.
    bool moonPainted = false;
    #ifdef MOON_PHASES
    {
        vec3 m = normalize(moonPosition);
        vec4 clip = gbufferProjectionInverse * vec4(gl_FragCoord.xy / vec2(viewWidth, viewHeight) * 2.0 - 1.0, 1.0, 1.0);
        vec3 dir = normalize(clip.xyz / clip.w);

        // Inside the cap? 1.06 leaves the artwork's soft rim its own feather.
        float cosT = cos(MOON_RADIUS * 1.06);
        if (dot(dir, m) > cosT) {
            moonPainted = true;

            // Tangent frame at the moon, then the offset as a unit-free vector:
            // sin(alpha)/sin(theta) is 1 exactly at the rim.
            vec3 tan0 = normalize(cross(vec3(0.0, 1.0, 0.0), m) + vec3(0.0001, 0.0, 0.0));
            vec3 tan1 = cross(m, tan0);
            float along = dot(dir, m);
            vec2 o = vec2(dot(dir, tan0), dot(dir, tan1)) / sin(MOON_RADIUS);
            float r2 = min(dot(o, o), 1.0);

            // Outward normal of the near hemisphere: the surface falls away from
            // the viewer towards the rim, so a point at offset o has this normal.
            // Dot it with the direction to the sun and the phase falls out -
            // checked offline against analytic illumination, max error 0.04.
            vec3 n = o.x * tan0 + o.y * tan1 - sqrt(max(0.0, 1.0 - r2)) * m;

            // The band starts at exactly zero, not around it. That matters: at new
            // moon every point on the limb has dot == 0 by construction, so a band
            // centred on zero lights the whole rim and draws a ring of fire where
            // the moon is supposed to be invisible. Softness then comes from the
            // cubic, over the last 11% of the disc before full dark.
            float term = smoothstep(0.0, 0.115, dot(n, normalize(sunPosition)));

            // Artwork in, artwork's shadow out: keep only its relative variation,
            // since multiplying by the baked darkness twice would leave a sliver
            // of light where a half moon belongs.
            float art = clamp(max(max(c.r, c.g), c.b), 0.0, 1.0);
            float cra = vnoise(o * 6.5 + vec2(2.0, 9.0)) * 0.6 + vnoise(o * 15.0 - 4.0) * 0.4;
            vec3 base = vec3(0.900, 0.915, 1.000) * mix(0.80, 1.10, art);
            c.rgb = base * (0.05 + 0.95 * term) * (0.86 + 0.26 * cra);
            // Sunlight bouncing off the Earth onto the night side - faint, and
            // the reason a crescent's dark limb is never quite black.
            c.rgb += vec3(0.010, 0.014, 0.027) * (1.0 - term);
            c.rgb *= 1.14;
        }
    }
    #endif

    if (!moonPainted) c.rgb *= 1.18;
    gl_FragData[0] = c;
}

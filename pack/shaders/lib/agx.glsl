#ifndef DRIZZLE_AGX_GLSL
#define DRIZZLE_AGX_GLSL
// Drizzle Lite - an AgX-flavoured grade that works on a display-referred buffer.
//
// WHY THIS FILE EXISTS
// Bliss's default grade is AgX (its settings.glsl opens on
// "#define TONE_MAP ToneMap_AgX_minimal"), and it is a large part of what makes
// Bliss look like Bliss: hot colours do not clip to white, they roll into their own
// hue - lava goes from orange to white-hot orange, a red lamp glows rather than
// turning pink. AgX itself is not proprietary: the matrices below are from Google
// Filament (Apache-2.0) and the reference config by Troy Sobotka / Stephen
// Fitzpatrick. The ARR licence on the pack around them does not cover the curve.
//
// WHY IT IS NOT LITERAL AGX
// AgX expects scene-linear values with headroom above 1.0. This pack's gbuffer
// programs already tonemap and then write pow(x, 1/2.2), so by the time final.fsh
// runs, the framebuffer holds a display-referred byte in [0,1]. Running the real
// AgX on that is what the first attempt here did, and the render was unmistakable:
// mid-grey 0.5 came out at 0.75 and the frame went milky, because AgX was reading a
// value that had already been lifted and lifting it again. Measured against exact
// AgX the port had been *accurate* - mean error 0.0156 - and the picture was still
// wrong, which is the difference between checking a formula and checking a design.
//
// So the response is split in two:
//   * kept, and done exactly: the inset matrix. AgX's highlight behaviour comes from
//     mixing channels in the LINEAR domain before the curve, which lifts a suppressed
//     channel instead of driving the whole pixel to white. No neutral curve can
//     imitate that, and a log-space shortcut cannot do it either (tried: pure red was
//     off by 0.44), so it stays a real matrix - nine multiplies.
//   * replaced: the neutral response. Anchored to identity through the mids, with a
//     small toe, because this pipeline has already done its filmic work upstream.
// The reference used to fit is AgX warped so its own greys become the identity
// (tools/fit_agx.py), which isolates the part of the look that survives the change.
// Fitted result: mean 0.036 against that reference over 12k colours, greys 0.004,
// and a guaranteed-monotone curve (a response curve that dips inverts contours, which
// reads as bands in a sky).
//
// COST: three multiplies, one 3x3 matrix, three log2, one Horner polynomial, one
// luma mix. No pow, no sqrt, no extra tap. An earlier version needed the encode to be
// folded in too, and the curve was fitted to absorb it; with the neutral response
// anchored to identity there is nothing left to undo, so the same trick is not needed.

const mat3 AGX_INSET = mat3(
    0.856627153315983, 0.137318972929847, 0.11189821299995,
    0.0951212405381588, 0.761241990602591, 0.0767994186031903,
    0.0482516061458583, 0.101439036467562, 0.811302368396859);

// Rec.709, because that is what AgX measures with. Deliberately not the
// 0.299/0.587/0.114 used elsewhere in the pack: matching the reference matters more
// here than matching the local helper, and the two are not interchangeable.
const vec3 AGX_LUMA = vec3(0.2126, 0.7152, 0.0722);

const float AGX_MIN_EV = -12.47393;
const float AGX_INV_SPAN = 0.06060606;      // 1 / (4.026069 - -12.47393)

vec3 agxNeutralCurve(vec3 t) {
    // Order 7, fitted against the anchored AgX response, forced monotone by
    // re-fitting to a pooled-adjacent-violators target.
    vec3 y;
    y = vec3(-14.4404657);
    y = y * t + vec3(49.8382588);
    y = y * t + vec3(-56.1041061);
    y = y * t + vec3(30.7647478);
    y = y * t + vec3(-7.06651707);
    y = y * t + vec3(0.840374775);
    y = y * t + vec3(0.111755459);
    y = y * t + vec3(0.0283090452);
    return y;
}

// Punch stands in for AgX's "Punchy" look, which the reference implements as a
// power and a saturation bump applied inside the curve. A pow() would undo the
// reason this file avoids them, so it is contrast plus chroma afterwards instead.
vec3 agxGrade(vec3 encoded, float punch) {
    vec3 lin = max(encoded, vec3(0.0015));
    lin = lin * lin;                                  // gamma-2 stand-in for 2.2

    vec3 v = AGX_INSET * lin;                         // the part that is real AgX
    v = clamp((log2(max(v, vec3(1e-10))) - AGX_MIN_EV) * AGX_INV_SPAN, 0.0, 1.0);

    vec3 col = agxNeutralCurve(v);

    // Chroma restore, in place of the outset matrix. 0.30 was searched, not chosen:
    // lower leaves the grade flat, higher overshoots into posterised skies.
    float l = dot(col, AGX_LUMA);
    col = col + (col - vec3(l)) * 0.30;

    if (punch > 0.001) {
        float l2 = dot(col, AGX_LUMA);
        col = col * col * (3.0 - 2.0 * col);          // gentle S, no transcendental
        col = mix(vec3(l2), col, 1.0 + 0.42 * punch);
        col = col * (1.0 + 0.04 * punch) - vec3(0.012 * punch);
    }
    return clamp(col, 0.0, 1.0);
}

// The Purkinje shift: as light fails, blues advance and reds recede. Bliss ships it
// on by default (Purkinje_strength 1.0, tint 0.4/0.7/1.0) and it is most of why a
// Bliss night reads blue-green rather than merely dark. Pure ALU, weighted by how
// dark the pixel is, so the sun, lava and torchlight keep their colour - and by
// nightfall, so it is nowhere in the middle of the day.
vec3 purkinje(vec3 col, float strength, float night) {
    if (strength <= 0.001 || night <= 0.001) return col;
    float l = dot(col, AGX_LUMA);
    float t = clamp((l - 0.02) / 0.32, 0.0, 1.0);
    float dark = (1.0 - t * t * (3.0 - 2.0 * t)) * night;
    if (dark <= 0.001) return col;
    vec3 shift = vec3(0.86, 0.98, 1.22);
    return mix(col, col * shift, dark * strength);
}
#endif

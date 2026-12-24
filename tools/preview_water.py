#!/usr/bin/env python3
"""Offline look-check for the water in pack/shaders/gbuffers_water.fsh.

Water is the one part of the pack where "it compiles" tells you nothing: the
result is a balance between a mirror, a tinted body, a bed seen through both and
a moving normal field, and that balance can only be judged as an image. This
ports the water branch of the shader - same three-band wave field, same Fresnel,
same body/reflection mix, same alpha, same tonemap and grade - onto a synthetic
river so the look can be tuned without launching the game.

Keep the two in sync: every constant here exists in the shader and nowhere else.

Not a renderer: there is no scene, just a plane, a procedural bed and the sky
colours the loaders would hand the shader for a given time of day.

    /path/to/python tools/preview_water.py [outdir]

Environment:
    WATER_PITCH   camera pitch in degrees (default 22 - eye level on a bank)
    WATER_WAVE    WAVE_STRENGTH  (default 1.0)
    WATER_REFLECT WATER_REFLECT  (default 1.25)
"""
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from preview_aurora import vnoise, smoothstep  # same ports of lib/common.glsl

F = np.float32
LUMA = np.array([0.299, 0.587, 0.114], dtype=F)
PITCH_DEG = float(os.environ.get("WATER_PITCH", "22"))
WAVE = F(os.environ.get("WATER_WAVE", "1.0"))
REFLECT = F(os.environ.get("WATER_REFLECT", "1.25"))


def to_linear(c):
    return np.power(np.asarray(c, dtype=F), F(2.2))


def tone_map(c, exposure=F(1.0)):
    c = c * (F(0.9) * exposure)
    num = c * (F(2.51) * c + F(0.03))
    den = c * (F(2.43) * c + F(0.59)) + F(0.14)
    return np.clip(num / den, 0.0, 1.0)


def finish(c, exposure=F(1.0)):
    return np.power(tone_map(c, exposure), F(1.0 / 2.2))


def grade(col, saturation=F(1.12)):
    """final.fsh: saturation, split tone, soft contrast, lift, vignette."""
    h, w, _ = col.shape
    u = np.broadcast_to(((np.arange(w, dtype=F) + 0.5) / w)[None, :], (h, w))
    v = np.broadcast_to(((np.arange(h, dtype=F) + 0.5) / h)[:, None], (h, w))
    l = (col * LUMA).sum(-1)
    col = col * saturation + l[..., None] * (1.0 - saturation)
    split = smoothstep(F(0.22), F(0.72), l)
    cool = np.array([0.94, 0.98, 1.10], dtype=F)
    warm = np.array([1.07, 1.00, 0.90], dtype=F)
    col *= (1.0 - split)[..., None] * cool + split[..., None] * warm
    col = col * col * (3.0 - 2.0 * col) * 0.18 + col * 0.82
    col = col * 0.98 + np.array([0.012, 0.013, 0.018], dtype=F)
    x, y = u - 0.5, v - 0.5
    col *= (1.0 - (x * x + y * y) * 0.45)[..., None]
    return np.clip(col, 0.0, 1.0)


def sky_reflect(y, hor, zen):
    y = np.clip(y, 0.0, 1.0)
    s = np.sqrt(y)[..., None]
    return (1.0 - s) * np.asarray(hor, dtype=F) + s * np.asarray(zen, dtype=F)


def pow32(x):
    x2 = x * x
    x4 = x2 * x2
    x8 = x4 * x4
    x16 = x8 * x8
    return x16 * x16


def pow256(x):
    p = pow32(x)
    p = p * p
    p = p * p
    return p * p


def fog_amount(dist, rain, far=192.0):
    """lib/common.glsl fogAmount: distance haze plus the far-plane edge."""
    edge = smoothstep(F(far * 0.55), F(far * 0.98), dist)
    k = F(0.0008) + rain * F(0.010)
    haze = 1.0 - np.exp(-dist * k)
    return 1.0 - (1.0 - edge) * (1.0 - haze)


def high_pass(l, k=5):
    """Local structure: what is left after a box blur. The number that separates
    "sheet of glass" from "moving water" at a distance."""
    pad = k // 2
    p = np.pad(l, pad, mode="reflect")
    a = np.cumsum(np.cumsum(p.astype(np.float64), axis=0), axis=1)
    c = np.zeros((a.shape[0] + 1, a.shape[1] + 1), dtype=np.float64)
    c[1:, 1:] = a
    blur = (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / float(k * k)
    assert blur.shape == l.shape, (blur.shape, l.shape)
    return l - blur.astype(F)


# --- the light setup for each time of day. Values are what lightColors() in
# --- lib/common.glsl produces, so the preview stays honest about brightness.
CASES = {
    "day": dict(sun=(0.35, 0.62, -0.70), direct=(1.95, 1.87, 1.72), ambient=(0.42, 0.46, 0.52),
                sky=(0.30, 0.52, 0.86), fog=(0.62, 0.72, 0.84), rain=0.0, lm=0.95),
    "golden": dict(sun=(0.80, 0.24, -0.55), direct=(1.50, 0.78, 0.33), ambient=(0.46, 0.40, 0.42),
                   sky=(0.28, 0.40, 0.66), fog=(0.86, 0.58, 0.40), rain=0.0, lm=0.95),
    "overcast": dict(sun=(0.15, 0.45, -0.88), direct=(0.05, 0.05, 0.06), ambient=(0.30, 0.33, 0.38),
                     sky=(0.34, 0.38, 0.44), fog=(0.48, 0.52, 0.56), rain=0.85, lm=0.90),
    "night": dict(sun=(0.20, 0.45, -0.87), direct=(0.16, 0.21, 0.38), ambient=(0.045, 0.060, 0.120),
                  sky=(0.02, 0.03, 0.06), fog=(0.03, 0.04, 0.07), rain=0.0, lm=0.75),
}


def render(case, w=720, h=405, t=F(30.0)):
    sun = np.array(case["sun"], dtype=F)
    sun = sun / np.linalg.norm(sun)
    direct = np.array(case["direct"], dtype=F)
    ambient = np.array(case["ambient"], dtype=F)
    sky = to_linear(case["sky"])
    fog = to_linear(case["fog"])
    rain = F(case["rain"])
    lm = F(case["lm"])

    # camera 1.6 m above the surface, pitched down. Sign matters: with the -Z
    # convention a ray straight ahead is (0,0,-1), so pitching DOWN needs
    # d.y = -sin(pitch) -> +sin in [1,2] and -sin in [2,1].
    U, Vv = np.meshgrid((np.arange(w, dtype=F) + 0.5) / w - 0.5,
                        ((np.arange(h, dtype=F) + 0.5) / h - 0.5)[::-1])
    fov = np.tan(np.deg2rad(F(35.0)))
    d_view = np.stack([U * fov * (w / h), Vv * fov, -np.ones_like(U)], axis=-1).astype(F)
    p = np.deg2rad(F(PITCH_DEG))
    rot = np.array([[1, 0, 0], [0, np.cos(p), np.sin(p)], [0, -np.sin(p), np.cos(p)]], dtype=F)
    d = d_view @ rot.T                      # world direction, camera looks towards -z
    origin = np.array([0, 1.6, 0], dtype=F)

    hit = d[..., 1] < -0.001
    tt = np.where(hit, -origin[1] / np.where(hit, d[..., 1], -1), 1e9)
    wp = origin[None, None, :] + d * tt[..., None]
    dist = np.clip(tt, 0, 400)
    uv = wp[..., [0, 2]]
    V3 = -d                                 # surface -> eye
    water = hit & (dist > 0.35) & (dist < 160.0)

    # ---- wave field: swell / chop / cap, plus two noise taps ---------------
    chopAmp = 1.0 - smoothstep(F(10.0), F(55.0), dist)
    capAmp = 1.0 - smoothstep(F(3.0), F(16.0), dist)
    wv = WAVE * (1.0 + rain * 1.3)
    ux, uy = uv[..., 0], uv[..., 1]
    dsc = F(1.0) + F(2.20) * capAmp + F(0.85) * chopAmp
    qx, qy = ux * dsc, uy * dsc
    swellA, chopA, capA = F(0.125) * wv, F(0.165) * wv * chopAmp, F(0.115) * wv * capAmp
    gx = ((np.cos(qx * 0.13 + qy * 0.05 * 0 + ux * 0.0 + t * 0.30) * 0)
          + (np.cos(ux * 0.13 + uy * 0.05 + t * 0.30)
             + np.cos(uy * 0.10 - ux * 0.07 - t * 0.24) * 0.80) * swellA
          + (np.cos(qx * 0.62 + qy * 0.24 - t * 0.85)
             + np.cos(qx * 1.15 - qy * 0.55 + t * 1.45) * 0.70) * chopA
          + np.cos(qx * 2.90 + qy * 1.60 + t * 2.30) * capA)
    gy = ((np.cos(uy * 0.15 - ux * 0.06 - t * 0.27)
           + np.cos(ux * 0.11 + uy * 0.09 + t * 0.21) * 0.80) * swellA
          + (np.cos(qy * 0.70 - qx * 0.30 + t * 0.90)
             + np.cos(qy * 1.25 + qx * 0.45 - t * 1.30) * 0.70) * chopA
          + np.cos(qy * 3.10 - qx * 1.40 - t * 2.05) * capA)
    nq = uv * dsc[..., None] * F(0.45)
    dn = np.stack([vnoise(nq + np.array([t * 0.26, -t * 0.15], dtype=F)),
                   vnoise(nq + np.array([-t * 0.20, t * 0.30], dtype=F) + 17.0)],
                  axis=-1) - 0.5
    g = np.stack([gx, gy], axis=-1) + dn * ((F(0.150) * chopAmp + F(0.190) * capAmp) * wv)[..., None]
    quv = uv * dsc[..., None]
    # near-vertical faces stay flat; here every face is horizontal
    slope = np.linalg.norm(g, axis=-1)
    dnLen = np.linalg.norm(dn, axis=-1)   # the shader jitters caustics with raw |dn|
    N = np.stack([g[..., 0], np.ones_like(slope), g[..., 1]], axis=-1)
    N = N / np.linalg.norm(N, axis=-1, keepdims=True)

    # ---- Fresnel ----------------------------------------------------------
    cosT = np.clip(-(V3 * N).sum(-1), 0, 1)
    uu = 1.0 - cosT
    uu2 = uu * uu
    fres = np.clip((F(0.02) + F(0.98) * uu2 * uu2) * REFLECT, 0.0, 0.66)

    R = 2.0 * (V3 * N).sum(-1, keepdims=True) * N - V3
    refl = sky_reflect(R[..., 1], fog, sky) * 1.4
    rSun = np.clip((R * sun).sum(-1), 0, 1)
    shimmer = F(0.45) + F(0.90) * vnoise(quv * 1.20 + np.array([t * 0.85, -t * 0.62], dtype=F))
    s16 = (rSun ** 8) ** 2
    refl = refl * (F(0.80) + F(0.45) * rSun)[..., None]
    gl = F(0.5) + F(0.5) * rSun
    refl = refl + direct * (s16 * (F(0.05) + F(0.22) * shimmer)
             + gl ** 6 * (F(0.030) + F(0.055) * shimmer))[..., None]
    refl = refl + (pow256(rSun) * shimmer * shimmer
              * (F(0.40) + F(0.90) * capAmp))[..., None] * np.array([1.0, 0.95, 0.86], dtype=F)
    rLow = 1.0 - smoothstep(F(0.0), F(0.35), R[..., 1])
    warm = np.clip(direct[0] - direct[2], 0.0, 1.0)
    refl = refl + (rSun * rLow * F(0.40) * warm)[..., None] * np.array([1.0, 0.42, 0.14], dtype=F)
    keep = (fres > 0.05) & (R[..., 1] > 0.02)
    cld = (R[..., [0, 2]] / np.maximum(R[..., 1:2], 0.25)) * 70.0 \
        + np.array([t * 0.55, t * 0.19], dtype=F)
    cm = vnoise(cld * 0.0100) * 0.65 + vnoise(cld * 0.0310 - 11.0) * 0.35
    cover = smoothstep(F(0.50), F(0.72), cm) * (1.0 - rain) + rain
    rs = np.clip(F(0.30) + F(0.70) * rSun, 0, 1)[..., None]
    skyHere = sky_reflect(R[..., 1], fog, sky)
    cldCol = skyHere * ((1.0 - rs) * np.array([0.34, 0.36, 0.44], dtype=F)
                        + rs * np.array([1.45, 1.42, 1.36], dtype=F))
    wmix = (cover * 0.82)[..., None] * keep[..., None]
    refl = (1.0 - wmix) * refl + wmix * cldCol
    refl = refl * (1.0 + (shimmer - F(0.9)) * F(0.42))[..., None]
    refl = refl * (1.0 - rain * 0.40)

    # ---- body, caustics, crest foam --------------------------------------
    depthAmt = np.clip(dist / 12.0, 0, 1)
    lightMask = smoothstep(F(0.30), F(0.92), lm)
    body = (1.0 - depthAmt)[..., None] * np.array([0.040, 0.205, 0.230], dtype=F) \
        + depthAmt[..., None] * np.array([0.008, 0.040, 0.070], dtype=F)
    body = body * (0.40 + 0.60 * lightMask)
    NdotL = np.clip((N * sun).sum(-1), 0, 1)
    hl = NdotL * F(0.6) + F(0.4)
    facet = np.clip(NdotL * F(1.35), 0, 1)
    amb = ambient * (0.55 + 0.45 * lightMask) + np.array([0.010, 0.014, 0.020], dtype=F)
    lit = body * (amb * (1.05 + 1.30 * facet)[..., None]
                  + direct * ((F(0.16) + F(0.85) * facet * facet) * lightMask)[..., None])
    qx2, qy2 = quv[..., 0], quv[..., 1]
    cw = np.cos((qx2 + qy2 * 0.60) * 1.45 + t * 1.90) + np.cos((qx2 * 0.70 - qy2) * 1.75 - t * 2.30)
    cv = np.clip(1.0 - np.abs(cw) * 0.52 - 0.75 * dnLen, 0, 1)
    caust = cv ** 6
    lit = lit + (caust * lightMask * chopAmp * (1.0 - fres) * hl * F(0.85))[..., None] \
        * direct * np.array([0.16, 0.30, 0.26], dtype=F)
    toSun = np.clip((V3 * sun).sum(-1), 0, 1)
    lit = lit + (toSun ** 3 * hl * (1.0 - rain * 0.7))[..., None] * direct \
        * np.array([0.03, 0.30, 0.28], dtype=F) * 1.1

    col = (1.0 - fres[..., None]) * lit + fres[..., None] * refl
    col = col + (smoothstep(F(0.20), F(0.42), slope) * F(0.15) * (1.0 - fres * 0.6))[..., None] \
        * np.array([0.72, 0.86, 0.90], dtype=F)
    alpha = np.clip(0.56 + depthAmt * 0.28 + fres * 0.16, 0.54, 0.90)

    # procedural river bed, so the transparent parts show something believable:
    # sand near the bank, darker gravel in the middle, boulders scattered.
    bedN = vnoise(uv * 0.35) * 0.6 + vnoise(uv * 1.6 + 5.0) * 0.4
    bed = (1.0 - bedN[..., None]) * np.array([0.34, 0.30, 0.20], dtype=F) \
        + bedN[..., None] * np.array([0.46, 0.42, 0.30], dtype=F)
    # the bed is terrain: it is lit by the same sky the water is, so it has to go
    # dark at night or the preview shows glowing sand under black water
    bedLight = np.clip((direct * F(0.5) + ambient * F(2.0)).mean() * F(1.1), F(0.02), F(1.0))
    bed *= bedLight * F(1.0)

    out = np.where(water[..., None], (1.0 - alpha[..., None]) * bed + alpha[..., None] * col,
                   np.zeros_like(col))
    out = finish(out)

    sky_col = np.array(case["sky"], dtype=F) * 1.05
    out = np.where(water[..., None], out, sky_col)
    # the far bank: a strip of land so the horizon reads
    bank = d[..., 1] > -0.012
    out = np.where(bank[..., None], np.array([0.16, 0.26, 0.10], dtype=F), out)
    fg = fog_amount(dist, rain)
    out = np.clip((1.0 - fg[..., None]) * out + fg[..., None] * np.array(case["fog"], dtype=F), 0, 1)
    return np.clip(grade(out), 0, 1), dict(slope=slope, fres=fres, caust=caust, alpha=alpha,
                                           water=water, dist=dist)


def report(name, img, m):
    wat = m["water"]
    l = (img * LUMA).sum(-1)
    ls = l[wat]
    sl = m["slope"][wat]
    scales = " ".join("%dpx %.4f" % (k, float(high_pass(l, k)[wat].std())) for k in (5, 15, 45))
    print("%-9s mean %.3f | luma p5..p95 %.3f-%.3f | structure: %s "
          "| slope p50 %.3f p95 %.3f | fres p50 %.2f | caustic p95 %.3f | wet %.0f%%"
          % (name, float(ls.mean()), float(np.quantile(ls, 0.05)), float(np.quantile(ls, 0.95)),
             scales, float(np.quantile(sl, 0.5)), float(np.quantile(sl, 0.95)),
             float(np.quantile(m["fres"][wat], 0.5)), float(np.quantile(m["caust"][wat], 0.95)),
             float(wat.mean() * 100)))


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    frames = []
    print("pitch %g deg, WAVE_STRENGTH %s, WATER_REFLECT %s" % (PITCH_DEG, WAVE, REFLECT))
    for name, case in CASES.items():
        img, m = render(case)
        Image.fromarray((img * 255).astype(np.uint8)).save(
            os.path.join(out_dir, "water_%s.png" % name))
        report(name, img, m)
        frames.append(img)
    strip = Image.new("RGB", (720, 405 * len(frames)))
    for i, im in enumerate(frames):
        strip.paste(Image.fromarray((im * 255).astype(np.uint8)), (0, i * 405))
    strip.save(os.path.join(out_dir, "water_all.png"))
    print("wrote", os.path.join(out_dir, "water_all.png"))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/tmp/water_preview")

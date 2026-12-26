#!/usr/bin/env python3
"""Scratch measurement for the wetness pass (v2.1).

Answers three questions with numbers rather than opinions:

  1. how much of a wet, flat, stone-ish surface actually becomes puddle, as a
     function of the shader's own threshold (this is the "puddles looked scarce"
     measure, and it is what a PUDDLE_AMOUNT change has to be justified against);
  2. how much sky a *damp but not puddled* pixel reflects at the angles a player
     actually looks at the ground - the sheen measure;
  3. how much of the wet ground the rain ring field touches at all.

Run:  python3 tools/measure_wet.py
"""
import math
import numpy as np


def fract(x):
    return x - np.floor(x)


def hash12(p):
    x, y = p[..., 0], p[..., 1]
    p3 = np.stack([fract(x * 0.1031), fract(y * 0.1031), fract(x * 0.1031)], axis=-1)
    d = p3[..., 0] * (p3[..., 1] + 33.33) + p3[..., 1] * (p3[..., 2] + 33.33) \
        + p3[..., 2] * (p3[..., 0] + 33.33)
    p3 = p3 + d[..., None]
    return fract((p3[..., 0] + p3[..., 1]) * p3[..., 2])


def smoothstep(a, b, x):
    if b <= a:
        return np.where(x <= a, 0.0, 1.0)
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def vnoise(p):
    """The GLSL vnoise: bilinear over a hash lattice with the classic smoothstep."""
    i = np.floor(p)
    f = p - i
    s = f * f * (3.0 - 2.0 * f)

    def h(dx, dy):
        return hash12(i + np.array([dx, dy]))

    a, b, c, d = h(0, 0), h(1, 0), h(0, 1), h(1, 1)
    return (a + (b - a) * s[..., 0]) + ((c + (d - c) * s[..., 0]) - (a + (b - a) * s[..., 0])) * s[..., 1]


# ---------------------------------------------------------------- 1. puddle field
def puddle_coverage(wet, amount, thr0=0.72, slope=0.16, amt_scale=0.085, ramp=0.075,
                     plain=1.0, up=1.0, n=140, seed=0):
    """Fraction of an n x n metre patch of flat ground that ends up inside a puddle."""
    rng = np.random.default_rng(seed)
    xy = rng.uniform(-30.0, 30.0, size=(n * n, 2))
    pp = xy * 0.26
    thr = thr0 - slope * wet - amt_scale * (amount - 1.0)
    pc = vnoise(pp) * 0.62
    pn = pc + np.where(pc + 0.38 > thr, vnoise(pp * 3.30 + 13.0) * 0.38, 0.0)
    cov = smoothstep(thr, thr + ramp, pn) * up * plain
    return float(cov.mean()), float((cov > 0.5).mean())


print("PUDDLE COVERAGE  (mean puddle value / fraction of ground >50% puddle)")
print("  wet  amount   current               thr 0.66 ramp 0.10")
for wet in (0.4, 0.7, 1.0):
    for amount in (1.0, 2.0, 3.0):
        cur = puddle_coverage(wet, amount)
        new = puddle_coverage(wet, amount, thr0=0.66, slope=0.13, amt_scale=0.10, ramp=0.10)
        print("  %.1f   %.1f      %.3f / %.3f        %.3f / %.3f"
              % (wet, amount, cur[0], cur[1], new[0], new[1]))
print("  ... on grass (the shader's own 'plain' weight):",
      "%.3f -> %.3f mean puddle"
      % (puddle_coverage(1.0, 1.0, plain=0.65)[0], puddle_coverage(1.0, 1.0, plain=0.80, thr0=0.66, slope=0.13, amt_scale=0.10, ramp=0.10)[0]))

# ------------------------------------------------------------- 2. sheen at real angles
print("\nSHEEN  (how much of the sky a wet pixel reflects back, at standing height)")
print("  eye 1.62 m above the ground, looking at a point d metres away")
print("   dist   cosT   fresnel   current amt:  damp*0.45   puddle*(0.20+0.80f)")
for d in (1.0, 2.0, 4.0, 8.0, 16.0):
    # vector from eye to the point, then back to the eye
    L = math.hypot(d, 1.62)
    cosT = 1.62 / L                      # (-V) . N on a flat floor
    u = 1.0 - cosT
    fres = 0.02 + 0.98 * u ** 4 * u      # the shader's u^5 form
    print("   %4.0f m  %.3f   %.3f       %.3f              %.3f"
          % (d, cosT, fres, fres * 0.45, 0.20 + 0.80 * fres))

# ------------------------------------------------------- 3. who gets any ripples
print("\nRINGS  (fraction of wet ground the drop-ring field is applied to)")
rng = np.random.default_rng(1)
xy = rng.uniform(-20.0, 20.0, size=(20000, 2))
pp = xy * 0.26
pc = vnoise(pp) * 0.62
pn = pc + vnoise(pp * 3.30 + 13.0) * 0.38
thr = 0.72 - 0.16
puddle = smoothstep(thr, thr + 0.075, pn)
print("   puddle > 0.02 on flat stone at full wetness: %.3f" % (puddle > 0.02).mean())
print("   ... and the shader applies rings ONLY there, so the other %.0f%% of wet"
      % (100 * (1 - (puddle > 0.02).mean())))
print("   ground shows no rain impact at all.")

#!/usr/bin/env python3
"""Check lib/agx.glsl against AgX, using the shader's own numbers.

The water rewrite taught the lesson: a numpy port that disagrees with the shader is
worse than no port, because it renders attractive pictures of the wrong maths. So
nothing here restates the curve - the coefficients, the matrix, the push and the
Purkinje tint are parsed out of lib/agx.glsl, and if a constant is edited into a
shape this file cannot parse it fails loudly instead of drawing something plausible.

The reference is imported from tools/fit_agx.py so that the fit and the check cannot
drift apart. "anchored_agx" is exact AgX warped so its own greys become the identity:
that is what the grade is trying to reproduce, because the real AgX neutral response
lifts mid-grey by 0.25 and this pack's buffer has already been tonemapped once.

    /path/to/python tools/verify_agx.py [outdir]
"""
import os
import re
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import fit_agx as R                                  # noqa: E402  the shared reference

F = np.float32
AGX = os.path.join(HERE, "..", "pack", "shaders", "lib", "agx.glsl")
LUMA709 = np.array([0.2126, 0.7152, 0.0722], dtype=F)
LUMA601 = np.array([0.299, 0.587, 0.114], dtype=F)


def parse_shader():
    src = open(AGX).read()
    m = re.search(r"const\s+mat3\s+AGX_INSET\s*=\s*mat3\(([^)]*)\)", src, re.S)
    if not m:
        raise SystemExit("AGX_INSET not found as a plain mat3(...) literal")
    vals = [float(x) for x in re.findall(r"-?\d+\.\d+(?:e-?\d+)?", m.group(1))]
    if len(vals) != 9:
        raise SystemExit("AGX_INSET has %d components, expected 9" % len(vals))
    inset = np.array([[vals[c * 3 + r] for c in range(3)] for r in range(3)], dtype=F)

    body = re.search(r"vec3 agxNeutralCurve\(vec3 t\)\s*\{(.*?)\n\}", src, re.S)
    if not body:
        raise SystemExit("agxNeutralCurve not found - did it get renamed?")
    seed = re.search(r"y\s*=\s*vec3\(\s*(-?\d+\.\d+)\s*\)\s*;", body.group(1))
    if not seed:
        raise SystemExit("agxNeutralCurve does not seed with 'y = vec3(k);'")
    # The seed and the added terms are separate statements. One regex over both
    # counts the leading coefficient twice, raises the polynomial's degree, and made
    # every pixel clip to white the first time that happened here.
    terms = re.findall(r"y\s*=\s*y\s*\*\s*t\s*\+\s*vec3\(\s*(-?\d+\.\d+)\s*\)", body.group(1))
    coeffs = np.array([float(seed.group(1))] + [float(x) for x in terms], dtype=F)
    if len(coeffs) - 1 not in (5, 6, 7, 8):
        raise SystemExit("agxNeutralCurve has %d coefficients, expected 6-9" % len(coeffs))

    push = re.search(r"\(col - vec3\(l\)\)\s*\*\s*(-?\d+\.\d+)", src)
    ming = re.search(r"AGX_MIN_EV\s*=\s*(-?\d+\.\d+)", src)
    span = re.search(r"AGX_INV_SPAN\s*=\s*(\d+\.\d+)", src)
    flo = re.search(r"max\(encoded,\s*vec3\((\d+\.\d+)\)\)", src)
    pur = re.search(r"vec3 shift = vec3\(([^)]*)\)", src)
    return dict(inset=inset, coeffs=coeffs, push=F(float(push.group(1))),
                min_ev=F(float(ming.group(1))), inv_span=F(float(span.group(1))),
                floor=F(float(flo.group(1))),
                pur=np.array([float(x) for x in pur.group(1).split(",")], dtype=F))


def shader_grade(enc, S, punch=0.0):
    """lib/agx.glsl, evaluated from the constants it declares."""
    lin = np.maximum(enc, S["floor"]) ** 2.0
    v = lin @ S["inset"].T
    t = np.clip((np.log2(np.maximum(v, 1e-10)) - S["min_ev"]) * S["inv_span"], 0, 1)
    col = np.polyval(S["coeffs"], t)
    l = col @ LUMA709
    col = col + (col - l[..., None]) * S["push"]
    if punch > 0:
        l2 = col @ LUMA709
        col = col * col * (3 - 2 * col)
        col = l2[..., None] + (col - l2[..., None]) * (1 + 0.42 * punch)
        col = col * (1 + 0.04 * punch) - 0.012 * punch
    return np.clip(col, 0, 1)


def shader_purkinje(col, strength, night, S):
    l = col @ LUMA709
    t = np.clip((l - 0.02) / 0.32, 0, 1)
    dark = (1 - t * t * (3 - 2 * t)) * night
    return col + (col * S["pur"] - col) * np.clip(dark * strength, 0, 1)[..., None]


def legacy(enc, sat=1.12, rain=0.0):
    """The grade Drizzle shipped with, for the before half of the picture."""
    c = enc.copy()
    l = c @ LUMA601
    c = l[..., None] + (c - l[..., None]) * sat
    c = c + (l[..., None] - c) * rain * 0.12
    s = np.clip((l - 0.22) / 0.50, 0, 1)
    s = s * s * (3 - 2 * s)
    c = c * (np.array([0.94, 0.98, 1.10]) * (1 - s)[..., None]
             + np.array([1.07, 1.00, 0.90]) * s[..., None])
    c = c + 0.18 * (c * c * (3 - 2 * c) - c)
    return np.clip(c * 0.98 + np.array([0.012, 0.013, 0.018]), 0, 1)


def frame(w=760, h=300, night=False):
    """A synthetic scene whose pixel values land where Minecraft's do after the
    gbuffer tonemap: mid-tones, a hot light, saturated sky, and a dark corner."""
    u = (np.arange(w, dtype=F) + 0.5) / w
    v = ((np.arange(h, dtype=F) + 0.5) / h)[::-1]
    uu, vv = np.meshgrid(u, v)
    horizon = 0.44
    sky = np.stack([
        np.clip(0.05 + (0.30 if not night else 0.10) * (vv - horizon) / (1 - horizon), 0, 1),
        np.clip(0.09 + (0.42 if not night else 0.16) * (vv - horizon) / (1 - horizon), 0, 1),
        np.clip(0.30 + (0.60 if not night else 0.34) * (vv - horizon) / (1 - horizon), 0, 1)], -1).astype(F)
    if not night:
        sun = np.exp(-(((uu - 0.30) * 7.0) ** 2 + ((vv - 0.82) * 7.0) ** 2) * 2.0)
        sky += sun[..., None] * np.array([1.30, 0.85, 0.40], F)
    else:
        moon = np.exp(-(((uu - 0.72) * 22.0) ** 2 + ((vv - 0.78) * 22.0) ** 2))
        sky += moon[..., None] * np.array([0.55, 0.62, 0.90], F)

    g = np.zeros((h, w, 3), dtype=F)
    g += np.clip(0.16 + 0.62 * uu, 0, 1)[..., None] * np.array([0.34, 0.66, 0.24], F)
    g = np.where((uu < 0.34)[..., None], np.array([0.52, 0.36, 0.20], F) * 0.8, g)
    g = np.where(((uu > 0.62) & (uu < 0.74))[..., None], np.array([0.10, 0.42, 0.86], F) * 0.7, g)
    torch = np.exp(-(((uu - 0.50) * 16.0) ** 2 + ((vv - 0.22) * 16.0) ** 2))
    g += torch[..., None] * np.array([1.15, 0.62, 0.16], F) * (0.55 if night else 1.0)
    lava = np.zeros((h, w), F)
    lava[int(h * 0.04):int(h * 0.20), int(w * 0.80):int(w * 0.95)] = 1.0
    g += lava[..., None] * np.array([1.75, 0.45, 0.06], F)
    shadow = np.zeros((h, w), F)
    shadow[int(h * 0.05):int(h * 0.30), int(w * 0.02):int(w * 0.12)] = 1.0
    g = np.where(shadow[..., None] > 0, g * 0.10, g)
    img = np.where((vv < horizon)[..., None], g, sky)
    if night:
        # A "night" frame that is still at day luminance cannot show a shift that
        # only acts on dark pixels - the first version of this scene was lit like
        # dusk and the third column looked inert for that reason alone.
        img = img * 0.30 + np.array([0.012, 0.016, 0.030], F)
    lin = np.clip(img / 1.25, 0, 4)
    return (lin / (1 + lin)) ** (1 / R.GAMMA)          # what the framebuffer holds


def main(out):
    os.makedirs(out, exist_ok=True)
    S = parse_shader()
    print("parsed lib/agx.glsl: %d coefficients, push %.2f, floor %.4f"
          % (len(S["coeffs"]), S["push"], S["floor"]))
    rs = S["inset"].sum(1)
    print("   inset row sums %s  (must be 1 or a neutral input will not stay neutral)"
          % np.round(rs, 4))
    if not np.allclose(rs, 1.0, atol=2e-3):
        raise SystemExit("AGX_INSET rows do not sum to 1")

    rng = np.random.default_rng(21)
    cols = np.clip(rng.random((30000, 3)) ** 1.7, 2e-3, 1.0)
    ref = R.anchored_agx(cols)
    got = shader_grade(cols, S)
    d = np.abs(ref - got).max(1)
    print("\n== shader path vs anchored AgX, 30k colours ==")
    print("   mean %.4f   p95 %.4f   p99 %.4f   worst %.4f   over 0.15: %.2f%%"
          % (d.mean(), np.quantile(d, .95), np.quantile(d, .99), d.max(),
             100.0 * float((d > 0.15).mean())))
    blue = (cols[:, 2] - cols[:, 0]) > 0.15
    print("   saturated blues (sky/water, the hard case): mean %.4f  p95 %.4f"
          % (d[blue].mean(), np.quantile(d[blue], .95)))

    e = np.linspace(0.003, 1.0, 400, dtype=F)
    greys = np.stack([e, e, e], -1)
    dev = np.abs(shader_grade(greys, S)[:, 0] - e)
    step = np.diff(shader_grade(greys, S)[:, 0])
    print("   neutral: max |out - in| %.4f (grade must leave greys alone)  monotone %s"
          % (dev.max(), "yes" if step.min() > -2e-3 else "NO"))
    for x in (0.03, 0.18, 0.5, 0.85, 1.0):
        print("      grey %.2f -> %.3f" % (x, float(shader_grade(np.array([[x, x, x]], F), S)[0, 0])))

    print("\n   what it does to hot colours (the reason to want this at all):")
    for name, c in (("lava     ", [1.0, .35, .05]), ("deep red ", [.85, .05, .05]),
                    ("pumpkin  ", [1.0, .55, .05]), ("white-hot", [1.0, 1.0, 1.0]),
                    ("grass    ", [.35, .72, .25]), ("sky      ", [.45, .62, .95]),
                    ("water    ", [.10, .45, .90]), ("shadowed ", [.05, .05, .07])):
        v = np.array(c, F)[None, :]
        a, b = R.anchored_agx(v)[0], shader_grade(v, S)[0]
        lg = legacy(v)[0]
        print("   %-9s in(%.2f,%.2f,%.2f)  old(%.3f,%.3f,%.3f)  new(%.3f,%.3f,%.3f)  agx(%.3f,%.3f,%.3f)"
              % (name, v[0, 0], v[0, 1], v[0, 2], lg[0], lg[1], lg[2],
                 b[0], b[1], b[2], a[0], a[1], a[2]))

    panels = []
    for night in (False, True):
        img = frame(night=night)
        a = legacy(img)
        b = shader_grade(img, S)
        c = shader_purkinje(b, 0.75, 1.0 if night else 0.0, S)
        panels.append(np.concatenate([a, np.ones((img.shape[0], 5, 3)), b,
                                      np.ones((img.shape[0], 5, 3)), c], 1))
    strip = np.concatenate([panels[0], np.ones((6, panels[0].shape[1], 3)), panels[1]], 0)
    Image.fromarray((np.clip(strip, 0, 1) * 255).astype(np.uint8)).save(
        os.path.join(out, "grade-compare.png"))
    print("\nwrote %s/grade-compare.png - rows day/night, columns old grade | agx grade | agx+purkinje"
          % out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "previews")

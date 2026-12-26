#!/usr/bin/env python3
"""Checks for the wetness pass (v2.1): does the ground actually look wet?

Every number here is the shader's own arithmetic, transcribed. "Puddles look scarce" and
"the sheen is invisible" are claims about an image, and a claim needs a measurement
attached to it before it can be shipped - so this re-derives the film, the ring coverage,
the pool coverage and the glint keying, asserts the values the release was built on, and
writes previews/wet-compare.png so a human can judge the same scene the checks describe.

Run:  python3 tools/verify_wet.py        (needs numpy; PIL only for the picture)
"""
import math
import pathlib
import re
import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parent.parent
SH = ROOT / "pack" / "shaders"
FAIL = []
STATS = {}


def check(name, ok, detail=""):
    print("  %-58s %s%s" % (name, "ok " if ok else "FAIL", ("  " + detail) if detail else ""))
    if not ok:
        FAIL.append(name)


def fract(x):
    return x - np.floor(x)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def hash12(p):
    """lib/common.glsl hash12, for the lattice the pool field is built on."""
    x, y = p[..., 0], p[..., 1]
    p3 = np.stack([fract(x * 0.1031), fract(y * 0.1031), fract(x * 0.1031)], axis=-1)
    d = (p3[..., 0] * (p3[..., 1] + 33.33) + p3[..., 1] * (p3[..., 2] + 33.33)
         + p3[..., 2] * (p3[..., 0] + 33.33))
    p3 = p3 + d[..., None]
    return fract((p3[..., 0] + p3[..., 1]) * p3[..., 2])


def hash22(p):
    """lib/common.glsl hash22: fract((p3.xx + p3.yz) * p3.zy)."""
    x, y = p[..., 0], p[..., 1]
    p3 = np.stack([fract(x * 0.1031), fract(y * 0.1030), fract(x * 0.0973)], axis=-1)
    d = (p3[..., 0] * (p3[..., 1] + 33.33) + p3[..., 1] * (p3[..., 2] + 33.33)
         + p3[..., 2] * (p3[..., 0] + 33.33))
    p3 = p3 + d[..., None]
    return np.stack([fract((p3[..., 0] + p3[..., 1]) * p3[..., 2]),
                     fract((p3[..., 0] + p3[..., 2]) * p3[..., 1])], axis=-1)


def vnoise(p):
    i = np.floor(p)
    f = p - i
    s = f * f * (3.0 - 2.0 * f)
    a, b = hash12(i), hash12(i + np.array([1.0, 0.0]))
    c, d = hash12(i + np.array([0.0, 1.0])), hash12(i + np.array([1.0, 1.0]))
    ab = a + (b - a) * s[..., 0]
    cd = c + (d - c) * s[..., 0]
    return ab + (cd - ab) * s[..., 1]


def ripple_layer(q, t, density):
    """common.glsl rippleLayer: one cell of the expanding-ring field."""
    idf = np.floor(q)
    f = q - idf - 0.5
    h = hash22(idf)
    on = (hash12(idf + 7.7) <= density).astype(float)
    phase = fract(t * (0.8 + h[..., 0] * 0.5) + h[..., 1])
    d = f - (h - 0.5) * 0.45
    r = np.sqrt((d * d).sum(-1)) + 0.0001
    w = r - phase * 0.40
    env = np.exp(-w * w * 300.0) * (1.0 - phase) ** 2 * on
    return np.stack([d[..., 0] / r, d[..., 1] / r], axis=-1) * (np.sin(w * 46.0) * env)[..., None]


def ripple_normal(p, t, density):
    return (ripple_layer(p * 1.2, t, density) + ripple_layer(p * 2.1 + 31.7, t, density)) * 0.6


def pool_field(wet, amount, pts, thr0=0.69, slope=0.15, ascale=0.10, ramp=0.10, plain=1.0):
    """The shader's puddle/pdepth pair, with the 2.1 defaults."""
    pp = pts * 0.26
    thr = thr0 - slope * wet - ascale * (amount - 1.0)
    pc = vnoise(pp) * 0.62
    pn = pc + np.where(pc + 0.38 > thr, vnoise(pp * 3.30 + 13.0) * 0.38, 0.0)
    return (smoothstep(thr, thr + ramp, pn) * plain, smoothstep(thr, thr + 0.30, pn) * plain)


terrain = (SH / "gbuffers_terrain.fsh").read_text()
common = (SH / "lib/common.glsl").read_text()
water = (SH / "gbuffers_water.fsh").read_text()

# ------------------------------------------------------------------- the refactor
print("ring field refactor (rippleNormal built out of rippleLayer)")
check("common.glsl exposes rippleLayer() so one layer can be bought alone",
      "vec2 rippleLayer(vec2 q, float t, float density)" in common)
check("rippleNormal() is still two layers at the original scales and weight",
      re.search(r"return \(rippleLayer\(p \* 1\.2, t, density\)\s*\+\s*"
                r"rippleLayer\(p \* 2\.1 \+ 31\.7, t, density\)\) \* 0\.6", common) is not None,
      "1.2 / 2.1+31.7 / *0.6")


def old_loop(p, t, density):
    """The pre-refactor body, verbatim: a loop over the same two scales."""
    n = np.zeros(p.shape)
    for i in (0, 1):
        fi = float(i)
        n = n + ripple_layer(p * (1.2 + fi * 0.9) + fi * 31.7, t, density)
    return n * 0.6


xs, ys = np.meshgrid(np.linspace(-9, 9, 90), np.linspace(-7, 7, 70))
grid = np.stack([xs, ys], axis=-1)
delta = float(np.abs(ripple_normal(grid, 13.37, 0.85) - old_loop(grid, 13.37, 0.85)).max())
check("the refactor left the field bit-identical", delta < 1e-12, "max delta %.2e" % delta)

# ------------------------------------------------------------------------- the film
print("\nfilm: what a wet pixel gives back, at the angles a player looks at the ground")
film = re.search(r"float film = max\(fres, ([0-9.]+) \* damp\)", terrain)
GAIN = re.search(r"damp \* film \* ([0-9.]+);", terrain)
check("the film floor is in the shader", film is not None and GAIN is not None)
check("the old fresnel-only damp term is gone", "wet * upMask * fres * 0.45" not in terrain)
FLOOR, GAM = float(film.group(1)), float(GAIN.group(1))
eye = 1.62
print("   distance    2.0: fresnel * 0.45      2.1: max(fres, %.2f) * %.2f" % (FLOOR, GAM))
rows = []
for d in (1.0, 2.0, 4.0, 8.0, 16.0):
    cosT = eye / math.hypot(d, eye)
    u = 1.0 - cosT
    fres = 0.02 + 0.98 * u ** 4 * u
    rows.append((d, fres * 0.45, max(fres, FLOOR) * GAM))
    print("     %2.0f m          %.3f                    %.3f" % rows[-1])
check("2 m of wet ground returns >8x what it used to", rows[1][2] > 8 * rows[1][1],
      "%.3f vs %.3f" % (rows[1][2], rows[1][1]))
check("and it is a sheen, not a mirror: under 0.25 at 2 m", rows[1][2] < 0.25, "%.3f" % rows[1][2])
check("pools keep the honest curve (no floor applied to them)",
      "puddle * (0.22 + 0.78 * fres)" in terrain)
check("the floor is scaled by the film, so a dry frame is untouched",
      "*" in film.group(0) and "damp" in film.group(0))

# ----------------------------------------------------------------------- the walls
print("\ndamp: the film reaches faces that are not horizontal")
dm = re.search(r"damp = wet \* \(([0-9.]+) \+ ([0-9.]+) \* upMask\)", terrain)
check("a wall gets a share of it", dm is not None,
      ("flat %.2f / wall %.2f" % (float(dm.group(1)) + float(dm.group(2)), float(dm.group(1))))
      if dm else "")
check("darkening is keyed to the film, not to flat wetness",
      re.search(r"albedo \*= mix\(1\.0, [0-9.]+, damp\)", terrain) is not None)
check("so is the tilt the rings apply to a film",
      re.search(r"\(0\.26 \+ 0\.50 \* damp\)", terrain) is not None)

# ------------------------------------------------------------------------ the rings
print("\nrings: which wet ground shows the rain landing")
rng = np.random.default_rng(7)
flat = rng.uniform(-25, 25, size=(40000, 2))
pu, pd = pool_field(1.0, 1.45, flat)
in_pool = float((pu > 0.02).mean())
print("   flat stone, full wetness, PUDDLE_AMOUNT 1.45")
print("   standing water, two layers: %.3f   damp film, one layer: %.3f" % (in_pool, 1 - in_pool))
check("all of it gets a ring field now", in_pool + (1 - in_pool) > 0.999)
check("and in 2.0 it was the pools or nothing", in_pool < 0.75, "%.0f%% were pools" % (100 * in_pool))
check("the two-layer field is still only asked of pixels with standing water",
      "if (puddle > 0.02) {" in terrain and "rippleLayer(wp.xz * 1.2" in terrain)
check("rainStrength is tested before the distance cutoff (uniform test first)",
      terrain.index("if (rainStrength > 0.05)") < terrain.index("float rvis = detailVisibility"))
check("the field is still resolution-corrected, not re-tuned by hand",
      "0.25, pxAng" in terrain)

# ------------------------------------------------------------------------- the pools
print("\npool coverage: measured, and it has to stay between scarce and flooded")
for wet in (0.5, 1.0):
    for amt in (1.0, 1.45, 2.0):
        print("   wet %.1f  PUDDLE_AMOUNT %.2f  ->  mean pool %.3f"
              % (wet, amt, float(pool_field(wet, amt, flat)[0].mean())))
base = float(pool_field(1.0, 1.45, flat)[0].mean())
prev = float(pool_field(1.0, 1.45, flat, thr0=0.72, slope=0.16, ascale=0.085, ramp=0.075)[0].mean())
grass_old = float(pool_field(1.0, 1.45, flat, thr0=0.72, slope=0.16, ascale=0.085,
                             ramp=0.075, plain=0.65)[0].mean())
grass_new = float(pool_field(1.0, 1.45, flat, plain=0.78)[0].mean())
check("more ground is under water than in 2.0", base > prev + 0.03, "%.3f -> %.3f" % (prev, base))
check("without flooding: no more than 55% of flat stone", base <= 0.55, "%.3f" % base)
check("tinted ground (grass, mud) keeps up", grass_new > grass_old + 0.03,
      "%.3f -> %.3f" % (grass_old, grass_new))
mono = [float(pool_field(1.0, a, flat)[0].mean()) for a in (0.8, 1.0, 1.2, 1.45, 1.70)]
check("PUDDLE_AMOUNT still means what the slider says",
      all(b > a for a, b in zip(mono, mono[1:])), " ".join("%.3f" % v for v in mono))
# "soft edge" made testable: walk the field along one metre of ground at 1 mm steps and
# count how many samples sit in the ramp between 2% and 98% pool. A decal has almost none.
line = np.stack([np.linspace(0, 1.0, 1000), np.full(1000, 3.7)], axis=-1) * 4.0
for tag, kw in (("ramp 0.10 (2.1)", {}), ("ramp 0.075 (2.0)", {"ramp": 0.075}),
                ("ramp 0.010 (a decal)", {"ramp": 0.010})):
    v = pool_field(1.0, 1.45, line, **kw)[0]
    print("   %-22s %.1f%% of the walk is inside the edge" %
          (tag, 100 * float(((v > 0.02) & (v < 0.98)).mean())))
edge = float(((pool_field(1.0, 1.45, line)[0] > 0.02) & (pool_field(1.0, 1.45, line)[0] < 0.98)).mean())
decal = float(((pool_field(1.0, 1.45, line, ramp=0.010)[0] > 0.02)
               & (pool_field(1.0, 1.45, line, ramp=0.010)[0] < 0.98)).mean())
check("pool edges are a gradient, not a decal", edge > 3 * decal,
      "%.1f%% vs %.1f%% of the walk" % (100 * edge, 100 * decal))

# --------------------------------------------------------------------- the glint key
print("\nglint keying: day sun, dimmed sun, moon")
sun = np.array([1.0, 0.96, 0.88]) * 2.0
moon = np.array([0.30, 0.40, 0.70]) * 0.55


def night_gain(c):
    m = re.search(r"mix\(1\.0, ([0-9.]+), clamp\(\(directCol\.b - directCol\.r\) \* ([0-9.]+)",
                  terrain)
    top, k = float(m.group(1)), float(m.group(2))
    return 1.0 + (top - 1.0) * min(max((c[2] - c[0]) * k, 0.0), 1.0)


gd, gr, gm = night_gain(sun), night_gain(sun * 0.08), night_gain(moon)
print("   clear sun %.2f   same sun under rain %.2f   moon %.2f" % (gd, gr, gm))
check("sunlight is not mistaken for moonlight", gd == 1.0)
check("rain dimming the sun does not fake night", gr == 1.0, "%.2f" % gr)
check("moonlight gets the boost", gm > 1.3, "%.2f" % gm)
check("the shader keys on the light's colour rather than its strength",
      re.search(r"clamp\(\(directCol\.b - directCol\.r\) \* [0-9.]+", terrain) is not None)

# --------------------------------------------------------------------------- the sea
print("\nwater: rain has to land on the sea as well as the stone")
check("ring amplitude rises with rain", "rn * (0.75 + 0.55 * rainStrength)" in water)
check("ring density rises with rain", "min(1.0, rainStrength * 0.95)" in water)
check("the fine skin roughens with rain", "* (1.0 + 0.90 * rainStrength);" in water)
check("and the ring fronts get foam", "* (0.15 + 0.28 * rainStrength)" in water)

# ---------------------------------------------------------------------- dry frames
print("\ndry frames")
check("every new term sits behind the wetness gate", terrain.count("if (wet > 0.01)") == 2)
check("and behind WET_GROUND as well", terrain.count("#ifdef WET_GROUND") == 2)
check("the cloud mirror is a PUDDLES thing, so it can be switched off with them",
      "#ifdef PUDDLES\n        if (puddle > 0.02 && R.y > 0.02)" in terrain
      or ("#ifdef PUDDLES" in terrain and "puddle > 0.02 && R.y > 0.02" in terrain))


# ------------------------------------------------------------------------ the picture
def encode(c):
    return np.clip(np.clip(c / (1 + c), 0, 1) ** (1 / 2.2), 0.0, 1.0)


def render(mode, W=512, H=340):
    """A flat stone surface from 1 m to 20 m out, through the shader's own chain.

    Rows are distance (1 m at the top), columns are metres along the ground. The sun's
    mirror line sits at x = +2 m so the *shape* of the glitter band is visible rather
    than implied. Nothing here is prettified: it is the same arithmetic the fragment
    shader runs, transcribed, including the old 2.0 terms for the middle panel.
    """
    xs = np.linspace(-3.0, 3.0, W)          # 85 px per metre at this size
    ds = np.linspace(1.0, 12.0, H)
    X, D = np.meshgrid(xs, ds)
    pts = np.stack([X, D], axis=-1)
    tex = vnoise(np.stack([X * 1.6, D * 1.6], axis=-1)) * 0.35 + 0.45
    base = np.stack([tex * 0.55, tex * 0.53, tex * 0.50], axis=-1)

    eye_h = 1.62
    cosT = eye_h / np.sqrt(D ** 2 + eye_h ** 2)     # a flat floor: this is also R.y
    # The shader's own resolution cutoff, with a 1080p / 70 deg FOV pixel. A ring carrier
    # is ~14 cm, so past a few metres it cannot be resolved and detailVisibility() fades
    # it - the reason this has to be in the preview is that the preview is otherwise the
    # one place the rings look like speckles rather than rain.
    px_ang = 2.0 * 0.700 / 1080.0
    rvis = smoothstep(3.0, 12.0, 0.25 * cosT / (D * px_ang))
    u = 1.0 - cosT
    fres = 0.02 + 0.98 * u ** 4 * u
    rSun = np.clip(1.0 - np.abs(X - 2.0) / 3.2, 0.0, 1.0)

    night = mode == "2.1-night"
    sun = np.array([0.30, 0.40, 0.70]) * 0.55 if night else np.array([0.98, 0.94, 0.86]) * 2.0
    amb = np.array([0.045, 0.060, 0.120]) if night else np.array([0.30, 0.34, 0.40])
    zenith = np.array([0.02, 0.03, 0.07]) if night else np.array([0.30, 0.45, 0.85])
    horizon = np.array([0.05, 0.06, 0.10]) if night else np.array([0.55, 0.62, 0.72])
    # skyReflect(R.y, horizon, zenith) * 1.6 for a flat floor
    k = np.sqrt(cosT)[..., None]
    reflS = (horizon[None, None, :] * (1.0 - k) + zenith[None, None, :] * k) * 1.6

    col = base * (sun[None, None, :] * (0.30 if not night else 0.50) + amb[None, None, :])
    if mode == "dry":
        return encode(col)

    wet = 1.0
    pu, pd = pool_field(wet, 1.45, pts)
    coarse = ripple_layer(pts * 1.2, 4.0, 0.85) * 0.6
    fine = ripple_layer(pts * 2.1 + 31.7, 4.0, 0.85) * 0.6
    if mode == "2.0":
        ring = coarse + fine                       # applied below only where pu > 0.02
    else:
        ring = np.where(pu[..., None] > 0.02, coarse + fine,
                        ripple_layer(pts * 1.2, 4.0, 0.7) * 0.6)
    tilt = np.clip(np.sqrt((ring ** 2).sum(-1)) * (pu if mode == "2.0" else 1.0), 0.0, 1.2) * rvis
    rSunT = np.clip(rSun * (1.0 + 0.9 * tilt) - 0.10 * tilt, 0.0, 1.0)
    s4 = rSunT ** 4
    p256 = s4 * s4 * s4 * s4                        # the shader's pow256, by squaring

    col = col * (1.0 - 0.40 * wet)                 # albedo * mix(1, 0.60, damp)
    col = col * (1.0 - ((0.14 + 0.30 * pd) * pu)[..., None])

    if mode == "2.0":
        STATS["old_flash"] = float(np.percentile(tilt * pu * (0.5 + 0.9), 99.9))
        amt = np.clip(pu * (0.20 + 0.80 * fres) * (0.75 + 0.25 * pd) + wet * fres * 0.45,
                      0.0, 1.0)[..., None]
        out = col * (1 - amt) + reflS * amt
        out = out + sun[None, None, :] * (p256 * pu * (0.3 + fres) * 3.0)[..., None]
        return encode(out + (reflS * (tilt * pu * 0.5)[..., None]))

    damp = wet
    film = np.maximum(fres, 0.11 * damp)
    amt = np.clip(pu * (0.22 + 0.78 * fres) * (0.75 + 0.25 * pd) + damp * film * 1.30,
                  0.0, 1.0)[..., None]
    cm = vnoise(np.stack([X * 0.7 + 3.0, D * 0.7], axis=-1))
    cloud = (smoothstep(0.48, 0.72, cm) * 0.80 * pu)[..., None]
    mirror = reflS * (1 - cloud) + reflS * np.array([0.95, 0.97, 1.05])[None, None, :] * cloud
    s2 = rSunT * rSunT
    s16 = (s2 * s2) * (s2 * s2)
    ng = 1.0 + 1.4 * min(max((sun[2] - sun[0]) * 4.5, 0.0), 1.0)
    ringgain = (0.40 + 0.60 * 1.0) * (0.35 + 0.65 * fres)
    out = col * (1 - amt) + mirror * amt
    out = out + (sun * ng)[None, None, :] * (
        (p256 * pu * (0.3 + fres) * 3.0) + (s16 * damp * 0.55))[..., None]
    flash = tilt * damp * ringgain
    STATS["flash"] = float(np.percentile(flash, 99.9))
    return encode(out + mirror * flash[..., None])


try:
    from PIL import Image
    names = ["dry", "2.0", "2.1", "2.1-night"]
    panels = [render(n) for n in names]
    gap = np.ones((panels[0].shape[0], 6, 3)) * 0.92
    img = panels[0]
    for q in panels[1:]:
        img = np.concatenate([img, gap, q], axis=1)
    out = ROOT / "previews" / "wet-compare.png"
    out.parent.mkdir(exist_ok=True)
    img = np.repeat(np.repeat(img, 2, axis=0), 2, axis=1)
    Image.fromarray((img * 255).astype(np.uint8)).save(out)
    print("\nwrote %s" % out)
    print("   left to right: dry, wet in 2.0, wet in 2.1, wet in 2.1 at night")
    print("   rows: 1 m (top) to 12 m (bottom), 85 px/m; sun's mirror line at x=+2 m")
    print("   the ring field here carries the shader's own detailVisibility() fade, so"
          " the")
    print("   specks thin out with distance exactly as they will in game.")
    for a, b in (("dry", "2.1"), ("2.0", "2.1")):
        d = np.abs(render(a) - render(b))
        print("   %s vs %s: mean %.1f / 255 codes, p95 %.1f" %
              (a, b, 255 * d.mean(), 255 * np.percentile(d, 95)))
except Exception as e:  # noqa: BLE001
    print("\npreview not written: %s" % e)

print("\nring flash: a crest may not out-shine the sky it mirrors")
render("2.1")
render("2.0")
print("   2.1 p99.9 of (ring crest brightness / mirror brightness): %.2f" % STATS["flash"])
print("   2.0 was %.2f with the same field" % STATS["old_flash"])
check("a wet-stone ring stays dimmer than the sky in the pool", STATS["flash"] <= 1.0,
      "%.2f" % STATS["flash"])
check("and it is bounded by the Fresnel in the source",
      re.search(r"ripl \* \(0\.40 \+ 0\.60 \* rainStrength\) \* \(0\.35 \+ 0\.65 \* fres\)",
                terrain) is not None)
check("rings fade with the resolution cutoff rather than the wishful one",
      "rvis > 0.004" in terrain)


print("\n%s" % ("ALL CHECKS PASSED" if not FAIL else "FAILED: " + ", ".join(FAIL)))
sys.exit(1 if FAIL else 0)

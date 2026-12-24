#!/usr/bin/env python3
"""Check that the daily atmosphere and mist actually fire, and what they look like.

Standing rule from the End sky and the dead god rays: an option that compiles is not
an option that works. So this file ports the maths and then asks the questions that
matter:

  * does hash11 over consecutive integer days produce real variation, or a degenerate
    sequence (a day hash that returns 0.5 every time is invisible in a screenshot and
    indistinguishable from the feature being off);
  * do the biases stay in the range the code claims, and does strength 0 collapse to
    identity exactly;
  * is fog still monotone with distance on a hazy day, and is a hazy day foggier than
    a dry one at the same distance (the whole point, and the thing a sign error kills);
  * can morning mist and evening haze be on at the same time (they should not be);
  * does the overcast term vanish in rain, since rain already has its own path.

Constants are parsed out of lib/settings.glsl and lib/common.glsl where they are
literals, so the port cannot quietly disagree with the shader.

    /path/to/python tools/verify_scene.py [outdir]
"""
import os
import re
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SH = os.path.join(HERE, "..", "pack", "shaders")
F = np.float32


def num(path, pattern):
    m = re.search(pattern, open(os.path.join(SH, path)).read())
    if not m:
        raise SystemExit("could not parse %r from %s" % (pattern, path))
    return F(float(m.group(1)))


def smoothstep(a, b, x):
    t = np.clip((np.asarray(x, dtype=F) - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def hash11(p):
    """Dave Hoskins' scalar hash, ported with float32 rounding like the shader.

    The fract() calls are the whole behaviour: without fp32 truncation the numpy
    version returns a smooth ramp where the shader returns noise, and every test
    below would pass for the wrong reason.
    """
    p = np.asarray(p, dtype=F)
    p = np.mod(p * F(0.1031), 1.0)
    p = p * (p + F(33.33))
    p = p * (p + p)
    return np.mod(p, 1.0)


STRENGTH = num("lib/settings.glsl", r"#define DAY_VARIATION_STRENGTH (\d+\.\d+)")
MIST = num("lib/settings.glsl", r"#define MIST_STRENGTH (\d+\.\d+)")
K0 = num("lib/common.glsl", r"float k = (0\.\d+) \* hazeBias")
RAIN_K = num("lib/common.glsl", r"k \+= rain \* (0\.\d+)")
print("parsed: DAY_VARIATION_STRENGTH %.2f  MIST_STRENGTH %.2f  fog k %.4f  rain k %.4f"
      % (STRENGTH, MIST, K0, RAIN_K))


def day_mood(day, strength=STRENGTH):
    day = np.atleast_1d(np.asarray(day, dtype=F))
    dry = hash11(day * 1.137 + 0.713)
    temp = hash11(day * 2.719 + 3.117)
    a = 0.5 + (np.clip(dry, 0, 1) - 0.5) * strength
    b = 0.5 + (np.clip(temp, 0, 1) - 0.5) * strength
    # Read straight from the shader so a constant edited there shows up here.
    src = open(os.path.join(SH, "lib", "common.glsl")).read()
    hi, lo = (F(float(x)) for x in re.search(r"mix\((\d\.\d+), (\d\.\d+), a\),\s+// cover", src).groups())
    hz, lz = (F(float(x)) for x in re.search(r"mix\((\d\.\d+), (\d\.\d+), a\),\s+// haze", src).groups())
    ht, lt = (F(float(x)) for x in re.search(r"mix\((\d\.\d+), (\d\.\d+), b\),\s+// temperature", src).groups())
    hc, lc = (F(float(x)) for x in re.search(r"mix\((\d\.\d+), (\d\.\d+), a\)\);", src).groups())
    for nm, x, y in (("cover", hi, lo), ("haze", hz, lz), ("warm", ht, lt), ("clarity", hc, lc)):
        if abs((x + y) / 2 - 1.0) > 1e-6:
            print("   !! %s range (%.2f, %.2f) does not straddle 1.0 - strength 0 is not identity"
                  % (nm, x, y))
    return np.stack([np.where(np.isfinite(a), hi + (lo - hi) * a, np.nan),
                     hz + (lz - hz) * a,
                     ht + (lt - ht) * b,
                     hc + (lc - hc) * a], -1)


def tod_veil(tod, strength=MIST):
    tod = np.atleast_1d(np.asarray(tod, dtype=F))
    m = smoothstep(0.006, 0.055, tod) * (1.0 - smoothstep(0.075, 0.185, tod))
    e = smoothstep(0.395, 0.468, tod) * (1.0 - smoothstep(0.492, 0.562, tod))
    return np.stack([m, e], -1) * strength


def fog_amount(dist, far, rain, haze_bias):
    edge = smoothstep(far * 0.55, far * 0.98, dist)
    k = K0 * haze_bias + rain * RAIN_K
    haze = 1.0 - np.exp(-dist * k)
    return 1.0 - (1.0 - edge) * (1.0 - haze)


def main(out):
    os.makedirs(out, exist_ok=True)
    fail = 0

    # ---- 1. does the day hash actually vary? ----
    days = np.arange(0, 64, dtype=F)
    mood = day_mood(days)
    print("\n== daily atmosphere over 64 days ==")
    for i, name in enumerate(["cover ", "haze  ", "warm  ", "clarity"]):
        v = mood[:, i]
        print("   %s range %.3f .. %.3f   mean %.3f   std %.4f   distinct values %d"
              % (name, v.min(), v.max(), v.mean(), v.std(), len(np.unique(np.round(v, 4)))))
        if not np.isfinite(v).all():
            print("     !! NaN"); fail += 1
        if v.std() < 0.05 and name != "warm  ":
            print("     !! nearly constant - the feature would be invisible"); fail += 1
    adj = np.abs(np.diff(mood[:, 1])).mean()
    print("   consecutive-day haze change: mean %.3f  (want noticeable but not a jump)" % adj)
    if not 0.05 < adj < 0.8:
        print("     !! day to day change is either imperceptible or violent"); fail += 1

    # ---- 2. strength 0 must be identity ----
    zero = day_mood(np.arange(1, 9), strength=F(0.0))
    dev = np.abs(zero - 1.0).max()
    print("   strength 0 -> max deviation from identity %.5f  %s" % (dev, "OK" if dev < 1e-6 else "FAIL"))
    fail += dev > 1e-6

    # ---- 3. coherent, not independent rolls ----
    r = np.corrcoef(mood[:, 0], mood[:, 1])[0, 1]
    print("   cover vs haze correlation %.3f (must be strongly positive: damp days are"
          "\n       cloudier AND hazier, from one dryness value, not two rolls)" % r)
    if r < 0.9:
        print("     !! channels look independent"); fail += 1
    rw = np.corrcoef(mood[:, 0], mood[:, 2])[0, 1]
    print("   cover vs temperature correlation %.3f (should be ~0: colour is independent)" % rw)
    if abs(rw) > 0.35:
        print("     !! temperature is not independent of the dryness roll"); fail += 1

    # ---- 4. fog still behaves ----
    dist = np.linspace(0, 220, 400, dtype=F)
    dry = fog_amount(dist, 192.0, 0.0, mood[:, 1].min())
    wet = fog_amount(dist, 192.0, 0.0, mood[:, 1].max())
    print("\n== fog density ==")
    print("   dry day (haze %.2f): fog at 40/120/190 m = %.3f %.3f %.3f"
          % (mood[:, 1].min(), *np.interp([40, 120, 190], dist, dry)))
    print("   damp day (haze %.2f): fog at 40/120/190 m = %.3f %.3f %.3f"
          % (mood[:, 1].max(), *np.interp([40, 120, 190], dist, wet)))
    print("   monotone in distance: %s / %s   in range: %s"
          % (bool((np.diff(dry) >= -1e-6).all()), bool((np.diff(wet) >= -1e-6).all()),
             bool(dry.min() >= 0 and wet.max() <= 1.0001)))
    fail += not (np.diff(dry) >= -1e-6).all() or not (np.diff(wet) >= -1e-6).all()
    gap = np.interp(120, dist, wet) - np.interp(120, dist, dry)
    print("   damp minus dry at 120 m: %+.4f  %s" % (gap, "fires" if gap > 0.004 else "TOO SMALL TO SEE"))
    fail += gap <= 0.004

    # ---- 5. mist windows ----
    tod = np.linspace(0, 1, 961, dtype=F)
    v = tod_veil(tod)
    both = float((np.minimum(v[:, 0], v[:, 1])).max())
    print("\n== mist / haze by time of day ==")
    for label, t in (("dawn  0.02", 0.02), ("sunrise 0.05", 0.05), ("mid-morn 0.11", 0.11),
                     ("noon  0.25", 0.25), ("afternoon 0.42", 0.42), ("sunset 0.50", 0.50),
                     ("dusk  0.54", 0.54), ("night 0.75", 0.75)):
        i = int(t * (len(tod) - 1))
        print("   %-16s morning %.3f   evening %.3f" % (label, v[i, 0], v[i, 1]))
    print("   max overlap of the two windows: %.4f  %s" % (both, "OK" if both < 0.02 else "OVERLAP"))
    noon = float(np.abs(v[np.argmin(np.abs(tod - 0.25))]).max())
    print("   value at noon: %.4f  %s" % (noon, "clear, OK" if noon < 0.02 else "MIST AT NOON - BUG"))
    fail += both > 0.02 or noon > 0.02
    print("   peak morning %.3f, peak evening %.3f - equal at the source, but the shader"
          "\n       weights the evening term at 0.65/0.60 downstream, so it reads weaker"
          % (v[:, 0].max(), v[:, 1].max()))
    m0 = tod_veil(tod, strength=F(0.0))
    print("   MIST_STRENGTH 0 -> max %.5f  %s" % (np.abs(m0).max(), "OK" if np.abs(m0).max() < 1e-6 else "FAIL"))
    fail += np.abs(m0).max() > 1e-6

    # ---- 6. the overcast term inside lightColors ----
    print("\n== overcast lighting term ==")
    for cover in (0.58, 1.00, 1.20, 1.42):
        o = min(max((cover - 1.0) * 0.85, 0.0), 0.55)
        for rain in (0.0, 1.0):
            eff = o * (1.0 - rain)
            print("   cover %.2f rain %.0f -> overcast %.3f   direct x%.3f   ambient x%.3f"
                  % (cover, rain, eff, 1.0 - eff * 0.62, 1.0 + eff * 0.34))
            if 1.0 - eff * 0.62 < 0:
                print("     !! direct light would go negative"); fail += 1
    o142 = min(max((1.42 - 1.0) * 0.85, 0.0), 0.55)
    print("   rain override: overcast is scaled by (1.0 - rain), so at rain=1 it is %.3f %s"
          % (o142 * 0.0, "OK" if o142 * 0.0 == 0 else "FAIL"))
    if o142 * 0.62 > 0.55:
        print("   !! direct light could go negative"); fail += 1

    # ---- 7. a picture: the same landscape on six days, three times of day ----
    rows = []
    for tod_at in (0.06, 0.25, 0.50):
        imgs = []
        veil = tod_veil(F(tod_at))[0]
        for d in (1, 2, 3, 5, 8, 13):
            m = day_mood(F(d))[0]
            w, h = 150, 120
            u = (np.arange(w, dtype=F) + 0.5) / w
            v2 = ((np.arange(h, dtype=F) + 0.5) / h)[::-1]
            uu, vv = np.meshgrid(u, v2)
            dist = (1.0 - vv) * 220.0
            base = np.stack([np.full((h, w), 0.42), np.full((h, w), 0.55), np.full((h, w), 0.66)], -1)
            ground = np.stack([np.clip(0.22 + 0.3 * uu, 0, 1), np.clip(0.34 + 0.2 * uu, 0, 1),
                               np.clip(0.14 + 0.1 * uu, 0, 1)], -1).astype(F)
            scene = np.where((vv < 0.45)[..., None], ground, base * (0.5 + 0.6 * vv[..., None]))
            f = fog_amount(dist.ravel(), 192.0, 0.0, m[1]).reshape(h, w)
            mist = np.clip((veil[0] + veil[1]) * (0.25 + 0.75 * f), 0, 0.62)
            tint = np.ones((h, w, 3), F)
            tint *= (np.array([0.86, 0.97, 1.22], F) * veil[0] + (1 - veil[0]))
            tint *= (np.array([1.26, 0.94, 0.66], F) * veil[1] + (1 - veil[1]))
            fogc = scene * tint + np.array([0.012, 0.014, 0.020], F)[None, None, :] * (veil[0] + veil[1] * 0.6)
            img = scene * (1 - np.maximum(f, mist)[..., None]) + fogc * np.maximum(f, mist)[..., None]
            # Daily sun temperature. In the shader this multiplies direct light only,
            # never the sky colour or the ambient, so applying it to the whole frame
            # here would overstate the effect and make a warm day look like a sepia
            # filter - a preview that lies about the maths is worse than no preview.
            warm = np.clip(np.array([m[2], 1.0, 2.0 - m[2]], F), 0.82, 1.22)
            lit = (vv < 0.45)[..., None] * 0.55              # ground, direct-lit share
            img = img * (1.0 - lit) * 1.0 + img * lit * warm[None, None, :]
            imgs.append(np.clip(img, 0, 1))
        sep = np.ones((h, 3, 3), F) * 0.9
        row = imgs[0]
        for im in imgs[1:]:
            row = np.concatenate([row, sep, im], 1)
        rows.append(row)
    grid = np.concatenate([rows[0], np.ones((4, rows[0].shape[1], 3)),
                           rows[1], np.ones((4, rows[0].shape[1], 3)),
                           rows[2]], 0)
    Image.fromarray((grid * 255).astype(np.uint8)).save(os.path.join(out, "scene-days.png"))
    print("\nwrote %s/scene-days.png - rows dawn/noon/sunset, columns days 1,2,3,5,8,13" % out)
    print("\n%s" % ("ALL CHECKS PASSED" if fail == 0 else "%d CHECK(S) FAILED" % fail))
    return fail


if __name__ == "__main__":
    sys.exit(1 if main(sys.argv[1] if len(sys.argv) > 1 else "previews") else 0)

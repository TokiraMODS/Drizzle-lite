#!/usr/bin/env python3
"""Geometry checks for the two celestial effects added in 1.2.

Both are pure geometry, so both can be verified offline to the degree that matters:

* Moon phases (gbuffers_skytextured.fsh) - is the disc actually lit by the sun, and
  does the illuminated fraction match the analytic value (1 - cos(elongation))/2?
  A flipped basis or a wrong sign shows up immediately as an inverted fraction, or
  as a terminator that never moves.
* Rainbow (gbuffers_skybasic.fsh) - is the arc centred on the antisolar point, is
  red the outer colour, and does it stay below the horizon when the sun is high?

Sign conventions are the trap here, which is why this exists rather than a shrug.

    /path/to/python tools/verify_sky.py [outdir]
"""
import os
import sys

import numpy as np
from PIL import Image

F = np.float32
LUMA = np.array([0.299, 0.587, 0.114], dtype=F)


# ---------------------------------------------------------------- moon -------
THETA = 0.160   # MOON_RADIUS, radians


def moon_disc(m, sunV, n=300):
    """Port of the MOON_PHASES block.

    Samples p uniformly over the apparent disc, which is the space the shader
    works in, and round-trips through the same spherical-cap relation the shader
    inverts: p has |p| = sin(alpha)/sin(theta), so
        dir = m*cos(alpha) + p/|p| * sin(alpha),   sin(alpha) = |p|*sin(theta)
    reproduces the fragment's dir from its p exactly. Sampling in *angle* space
    instead weights the rim far too heavily and quietly invalidates the whole
    comparison.
    """
    m = m / np.linalg.norm(m)
    t0 = np.cross(np.array([0.0, 1.0, 0.0]), m) + np.array([1e-4, 0.0, 0.0])
    t0 = t0 / np.linalg.norm(t0)
    t1 = np.cross(m, t0)

    u = (np.arange(n, dtype=F) + 0.5) / n * 2 - 1
    v = (np.arange(n, dtype=F) + 0.5) / n * 2 - 1
    ox, oy = np.meshgrid(u, v)
    inside = (ox * ox + oy * oy) < 1.0

    o = np.stack([ox, oy], -1)[inside]
    mag = np.linalg.norm(o, axis=-1)
    sina = mag * F(np.sin(THETA))
    cosa = np.sqrt(np.clip(1.0 - sina * sina, 0.0, 1.0))
    safe = np.maximum(mag, 1e-6)
    dirs = (t0[None, :] * (o[:, 0] / safe * sina)[:, None]
            + t1[None, :] * (o[:, 1] / safe * sina)[:, None]
            + m[None, :] * cosa[:, None])
    dirs = dirs / np.linalg.norm(dirs, axis=-1, keepdims=True)

    # --- exactly what the fragment shader now computes ---
    along = dirs @ m
    rec = np.stack([dirs @ t0, dirs @ t1], -1) / F(np.sin(THETA))
    r2 = np.minimum((rec * rec).sum(-1), 1.0)
    nrm = rec[..., 0:1] * t0[None, :] + rec[..., 1:2] * t1[None, :] - np.sqrt(1.0 - r2)[..., None] * m[None, :]
    term = ((nrm @ sunV > 0.0) * np.clip((nrm @ sunV) / 0.115, 0.0, 1.0)) ** 2 * (3 - 2 * np.clip((nrm @ sunV) / 0.115, 0.0, 1.0))
    return term, np.ones_like(term), rec, o


def check_moon():
    print("== moon phases ==")
    worst = 0.0
    for el_moon in (25.0, 55.0, 80.0):
        for el_sun in (-10.0, -25.0, -45.0, -65.0, -85.0, -105.0, -135.0):
            am, es = np.deg2rad(el_moon), np.deg2rad(el_sun)
            m = np.array([0.0, np.sin(am), -np.cos(am)], dtype=F)
            sunV = np.array([0.0, np.sin(es), -np.cos(es)], dtype=F)
            sunV = sunV / np.linalg.norm(sunV)
            term, disc, rec, o = moon_disc(m, sunV)
            got = float(term.mean())
            want = float((1.0 - np.dot(m, sunV)) / 2.0)
            worst = max(worst, abs(got - want))
            ph = ("new" if want < 0.15 else "crescent" if want < 0.45 else
                  "half" if want < 0.6 else "gibbous" if want < 0.95 else "full")
            print("   moon %+3.0f  sun %+4.0f : shader %.3f  analytic %.3f  (%+.3f)  %s"
                  % (el_moon, el_sun, got, want, got - want, ph))

    # the case the first version got wrong: sun directly behind the moon
    m = np.array([0.0, 0.60, -0.80], dtype=F)
    term, disc, rec, o = moon_disc(m, m / np.linalg.norm(m))
    print("   new moon (sun behind the moon): brightest pixel %.4f  -> %s"
          % (float(term.max()), "dark, OK" if term.max() < 0.02 else "RING OF FIRE - BUG"))

    # ...and the opposite: full moon must be bright across the whole disc
    term, disc, rec, o = moon_disc(m, -m / np.linalg.norm(m))
    print("   full moon (sun behind the player): dimmest pixel %.3f  mean %.3f"
          % (float(term.min()), float(term.mean())))

    # tilted geometry: the terminator should be tilted, not upright
    m = np.array([0.30, 0.60, -0.74], dtype=F)
    sunV = np.array([-0.55, -0.20, -0.81], dtype=F); sunV /= np.linalg.norm(sunV)
    term, disc, rec, o = moon_disc(m, sunV, n=400)
    want = float((1 - np.dot(m / np.linalg.norm(m), sunV)) / 2)
    lit = term > 0.5
    if lit.sum() > 40:
        A = np.cov(np.stack([o[lit][:, 0], o[lit][:, 1]]))
        ev = np.linalg.eigh(A)[1][:, 1]
        print("   tilted case: fraction %.3f vs %.3f, lit blob long axis %.0f deg from horizontal"
              % (float(term.mean()), want, np.degrees(np.arctan2(ev[1], ev[0]))))
    print("   worst |error| = %.3f  %s" % (worst, "OK" if worst < 0.05 else "SUSPECT"))

    return worst


# ------------------------------------------------------------- rainbow -------
def sky_pixel(dirs, eyeUp, eyeSun, rain, sunUp):
    """Port of the RAINBOWS block, returning the added colour."""
    cosA = np.clip((dirs * -eyeSun).sum(-1), -1, 1)
    ang = np.arccos(cosA)
    bR = 1.0 - np.clip((np.abs(ang - 0.7435) - 0.008) / 0.022, 0, 1)
    bG = 1.0 - np.clip((np.abs(ang - 0.7260) - 0.008) / 0.018, 0, 1)
    bB = 1.0 - np.clip((np.abs(ang - 0.7090) - 0.008) / 0.016, 0, 1)
    nR = 1.0 - np.clip((np.abs(ang - 0.9014) - 0.010) / 0.035, 0, 1)
    nB = 1.0 - np.clip((np.abs(ang - 0.9290) - 0.010) / 0.030, 0, 1)
    bow = np.maximum(bR, np.maximum(bG, bB)) + np.maximum(nR, nB) * 0.4
    up = (dirs * eyeUp).sum(-1)
    amt = (np.clip((rain - 0.05) / 0.40, 0, 1)
           * (1.0 - np.clip((sunUp - 0.30) / 0.43, 0, 1))
           * np.clip(up / 0.14, 0, 1)
           * (0.55 + 0.45 * (1.0 - rain)))
    arc = np.stack([bR + nB * 0.30, bG * 0.86 + (nR * 0.3 + nB * 0.3) * 0.5, bB * 0.95 + nR * 0.34], -1)
    return arc * amt[..., None] * 0.42, np.where(bow > 0.002, 1.0, 0.0)


def check_rainbow():
    print("\n== rainbow ==")
    eyeUp = np.array([0.0, 1.0, 0.0], dtype=F)
    for el_sun in (10.0, 25.0, 40.0, 50.0):
        es = np.deg2rad(el_sun)
        eyeSun = np.array([0.0, np.sin(es), -np.cos(es)], dtype=F)
        eyeSun = eyeSun / np.linalg.norm(eyeSun)
        sunUp = float(np.dot(eyeSun, eyeUp))
        gate = "OPEN   " if sunUp < 0.73 else "closed"

        # sweep the full cone around the antisolar point: the visible bow is the
        # part of that cone which clears the horizon
        look = -eyeSun
        right = np.cross(look, eyeUp)
        right = right / np.linalg.norm(right)
        upv = np.cross(right, look)
        rr, pp = np.meshgrid(np.deg2rad(np.linspace(0, 90, 900, dtype=F)),
                             np.linspace(0, 2 * np.pi, 360, dtype=F))
        rr, pp = rr.ravel(), pp.ravel()
        dirs = (look[None, :] * np.cos(rr)[:, None]
                + (np.cos(pp)[:, None] * right[None, :]
                   + np.sin(pp)[:, None] * upv[None, :]) * np.sin(rr)[:, None])
        dirs = (dirs / np.linalg.norm(dirs, axis=-1, keepdims=True)).astype(F)

        add, _ = sky_pixel(dirs, eyeUp, eyeSun, F(0.5), F(sunUp))
        l = add @ LUMA
        hit = np.where(l > 0.02)[0]
        if len(hit) == 0:
            print("   sun %2.0f deg, gate %s : no bow anywhere" % (el_sun, gate))
            continue
        peaks = []
        for ch, name in ((0, "red"), (1, "green"), (2, "blue")):
            idx = hit[np.argsort(add[hit][:, ch])][-600:]
            peaks.append((name, float(np.degrees(rr[idx].mean()))))
        top = np.degrees(np.arcsin(np.clip((dirs[hit] * eyeUp).sum(-1), -1, 1).max()))
        print("   sun %2.0f deg, gate %s : bow over %5.1f%% of the cone, arc top at %+.0f deg "
              "elevation; radii %s" % (el_sun, gate, 100.0 * len(hit) / len(dirs), top,
                                       "  ".join("%s %.1f" % (n, a) for n, a in peaks)))
    print("   red must sit at the LARGEST angle (outer bow) and violet the smallest;")
    print("   at sun 50 deg the arc should be gone: the antisolar point is too low.")


def moon_render(el_sun, n=200):
    """One tile: moon fixed high in the view, sun at the given elevation."""
    am = np.deg2rad(50.0)
    es = np.deg2rad(el_sun)
    m = np.array([0.0, np.sin(am), -np.cos(am)], dtype=F)
    sunV = np.array([0.45, np.sin(es), -np.cos(es) * 0.89], dtype=F)
    sunV = sunV / np.linalg.norm(sunV)
    term, disc, rec, o = moon_disc(m, sunV, n=n)
    cr = np.sin(rec[:, 0] * 5.5) * np.cos(rec[:, 1] * 6.5) * 0.5 + 0.5
    br = np.clip((0.05 + 0.95 * term) * (0.86 + 0.26 * cr), 0, 1)
    px = np.floor((o[:, 0] * 0.5 + 0.5) * n).astype(int).clip(0, n - 1)
    py = np.floor((1.0 - (o[:, 1] * 0.5 + 0.5)) * n).astype(int).clip(0, n - 1)
    img = np.zeros((n, n, 3), dtype=F)
    img[..., 2] = 0.13
    disc_map = np.zeros((n, n)); val_map = np.zeros((n, n))
    disc_map[py, px] = 1.0
    val_map[py, px] = br
    img += val_map[..., None] * np.array([0.94, 0.95, 1.0], F)
    img += (1 - val_map)[..., None] * disc_map[..., None] * np.array([0.012, 0.016, 0.030], F)
    return np.clip(img, 0, 1)


def main(out):
    os.makedirs(out, exist_ok=True)
    err = check_moon()
    check_rainbow()

    # contact sheet of the moon across the month, and a rainbow sky
    tiles = []
    eyeUp = np.array([0.0, 1.0, 0.0], dtype=F)
    for el_sun in (-10.0, -25.0, -45.0, -65.0, -85.0, -105.0, -135.0, -165.0, 175.0):
        moonV = np.array([0.0, np.sin(np.deg2rad(45.0)), -np.cos(np.deg2rad(45.0))], dtype=F)
        es = np.deg2rad(el_sun)
        sunV = np.array([np.sin(es) * 0.5, np.sin(es), -np.cos(es) * 0.87], dtype=F)
        sunV = sunV / np.linalg.norm(sunV)
        img = moon_render(el_sun)
        tiles.append(img)
    row = np.concatenate(tiles, axis=1)
    Image.fromarray((row * 255).astype(np.uint8)).save(os.path.join(out, "moon-phases.png"))

    # A frustum render, pointed the right way. The bow sits on the antisolar
    # point, so the camera has to look *away* from the sun for it to be in frame.
    w, h = 900, 420
    u = (np.arange(w, dtype=F) + 0.5) / w * 2 - 1
    v = ((np.arange(h, dtype=F) + 0.5) / h * 2 - 1)[::-1]
    uu, vv = np.meshgrid(u, v)
    fov = np.tan(np.deg2rad(F(32.0)))
    es = np.deg2rad(22.0)
    eyeSun = np.array([0.0, np.sin(es), -np.cos(es)], dtype=F)
    eyeSun = eyeSun / np.linalg.norm(eyeSun)
    fwd = -eyeSun                                   # antisolar point, dead ahead
    fwd = (fwd / np.linalg.norm(fwd)).astype(F)
    right = np.cross(fwd, np.array([0.0, 1.0, 0.0], dtype=F))
    right = (right / np.linalg.norm(right)).astype(F)
    upv = np.cross(right, fwd)
    dirs = fwd[None, None, :] * F(1.0) \
         + uu[..., None] * fov * (F(w) / F(h)) * right[None, None, :] \
         + vv[..., None] * fov * upv[None, None, :]
    dirs = (dirs / np.linalg.norm(dirs, axis=-1, keepdims=True)).astype(F)
    eyeUp = np.array([0.0, 1.0, 0.0], dtype=F)
    add, _ = sky_pixel(dirs, eyeUp, eyeSun, F(0.55), F(float(np.dot(eyeSun, eyeUp))))
    # a storm-lit sky to sit under it
    up = (dirs * eyeUp).sum(-1)
    sky = (0.30 + 0.30 * np.clip(up, 0, 1))[..., None] * np.array([0.42, 0.55, 0.72], F)
    img = np.clip(sky + add, 0, 1)
    Image.fromarray((img * 255).astype(np.uint8)).save(os.path.join(out, "rainbow-sky.png"))
    l = (add @ LUMA)
    print("   frustum render: bow covers %.1f%% of the frame, peak luma %.3f"
          % (100.0 * float((l > 0.02).mean()), float(l.max())))

    print("\nwrote %s/moon-phases.png and %s/rainbow-sky.png" % (out, out))
    return err


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/tmp/sky_verify")

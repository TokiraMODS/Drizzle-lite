#!/usr/bin/env python3
"""Render a still of the Drizzle Lite sky so the aurora can be tuned without
launching Minecraft. This is a faithful float32 port of lib/common.glsl +
lib/aurora.glsl (hash12, vnoise, auroraCurtains, endVoidSky) plus the final
pass' colour grading.

    python3 tools/preview_aurora.py out_dir

Writes sky_end_<t>.png (looking at the horizon) and sky_dome_<t>.png
(unwrapped dome, azimuth x elevation) for a few times, so you can see the motion.
Needs numpy + pillow.
"""

import os
import sys

import numpy as np
from PIL import Image

F = np.float32


def fract(x):
    return x - np.floor(x)


def hash12(p):
    p3 = fract(np.stack([p[..., 0], p[..., 1], p[..., 0]], axis=-1) * F(0.1031))
    q = np.roll(p3, -1, axis=-1)[..., [1, 2, 0]] + F(33.33)
    d = (p3 * q).sum(axis=-1)
    p3 = p3 + d[..., None]
    return fract((p3[..., 0] + p3[..., 1]) * p3[..., 2])


def vnoise(p):
    i = np.floor(p)
    f = fract(p)
    f = f * f * (F(3.0) - 2.0 * f)
    a = hash12(i)
    b = hash12(i + np.array([1.0, 0.0], dtype=F))
    c = hash12(i + np.array([0.0, 1.0], dtype=F))
    d = hash12(i + np.array([1.0, 1.0], dtype=F))
    return (1.0 - f[..., 0]) * ((1.0 - f[..., 1]) * a + f[..., 1] * c) \
        + f[..., 0] * ((1.0 - f[..., 1]) * b + f[..., 1] * d)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def aurora_curtains(ring, elev, t, strength):
    # mirrors pack/shaders/lib/aurora.glsl: the elevation is folded with abs(),
    # because in the End most of the sky geometry the game draws is the void
    # plane, whose rays point downwards.
    t = F(t)
    elev = np.abs(elev)
    rl = np.maximum(np.linalg.norm(ring, axis=-1), F(0.35))
    a = ring / rl[..., None] * F(6.0)
    drift = t * F(0.05)
    s1 = a[..., 0] + a[..., 1] * F(0.45) + drift
    s2 = a[..., 0] * F(0.55) - a[..., 1] - drift * F(1.6) + F(31.0)

    edge = F(0.05) + F(0.17) * vnoise(np.stack([s1 * F(0.75), np.full_like(s1, 4.0) - drift * F(0.15)], axis=-1))
    tall = F(0.40) + F(0.55) * vnoise(np.stack([s2 * F(0.65), np.full_like(s2, 11.0) + drift * F(0.10)], axis=-1))
    rays = vnoise(np.stack([s1 * F(2.2) + edge * F(1.5), elev * F(0.10) - drift * F(0.30)], axis=-1))
    fine = vnoise(np.stack([s2 * F(3.0), elev * F(0.18) + drift * F(0.55)], axis=-1))

    up = np.clip((elev - edge) / np.maximum(tall, F(0.05)), 0.0, 1.0)
    vert = smoothstep(F(0.0), F(0.20), elev - edge) * (1.0 - up * up * F(0.90))
    rays01 = np.clip(rays * F(1.15) + fine * F(0.45) - F(0.15), 0.0, 1.0)
    rayBright = F(0.30) + (F(1.0) - F(0.30)) * rays01 * rays01
    breathe = F(0.78) + F(0.22) * np.sin(t * F(0.29) + s1 * F(0.7) + F(4.0))
    amt = vert * rayBright * breathe * (F(0.80) + F(0.20) * np.sin(s1 * F(4.5) + t * F(0.40)))
    haze = np.exp(-up * F(2.2)) * F(0.20) * (F(0.5) + F(0.5) * fine)

    m1 = smoothstep(F(0.02), F(0.40), up)
    col = (1.0 - m1)[..., None] * np.array([0.20, 1.00, 0.45], dtype=F) + m1[..., None] * np.array([0.14, 0.72, 0.88], dtype=F)
    m2 = smoothstep(F(0.45), F(0.95), up) * F(0.90)
    col = (1.0 - m2[..., None]) * col + m2[..., None] * np.array([0.65, 0.25, 0.95], dtype=F)

    foot = np.exp(-np.abs(elev - edge) * 9.0) * F(0.16)
    out = (col * (amt + haze)[..., None] + np.array([0.25, 0.90, 0.50], dtype=F) * (foot * (F(0.20) + F(0.80) * rays))[..., None]) * strength
    return out.astype(F)


def end_void_sky(elev, ring, t):
    below = np.clip(-elev, 0.0, 1.0)
    e = np.clip(np.abs(elev), 0.0, 1.0)
    c = (1.0 - np.sqrt(e))[..., None] * np.array([0.012, 0.016, 0.030], dtype=F) \
        + np.sqrt(e)[..., None] * np.array([0.030, 0.034, 0.078], dtype=F)
    n = np.clip(vnoise(ring * F(2.6) + np.array([3.0, -1.5], dtype=F)
                       + np.array([F(t) * F(0.003), 0.0], dtype=F)), 0.0, 1.0)
    c = c + (n * n * n * (F(0.35) + F(0.65) * e))[..., None] * np.array([0.080, 0.045, 0.120], dtype=F)
    c = c + (np.exp(-np.abs(elev - 0.02) * 9.0) * (1.0 - below * 0.7))[..., None] * np.array([0.05, 0.12, 0.13], dtype=F)
    return c * (1.0 - below * 0.45)[..., None]


def grade(col, saturation=F(1.12), vignette=F(0.45)):
    """final.fsh: saturation, soft contrast, vignette."""
    u, v = np.meshgrid(np.linspace(0, 1, col.shape[1], dtype=F),
                       np.linspace(0, 1, col.shape[0], dtype=F))
    l = (col * np.array([0.299, 0.587, 0.114], dtype=F)).sum(-1)
    col = col * saturation + l[..., None] * (1.0 - saturation)
    col = col * col * (3.0 - 2.0 * col) * 0.18 + col * 0.82
    x, y = u - 0.5, v - 0.5
    col = col * (1.0 - (x * x + y * y) * vignette)[..., None]
    return np.clip(col, 0.0, 1.0)


def save(path, col):
    img = Image.fromarray((np.clip(col, 0, 1) * 255.0).astype(np.uint8))
    img.save(path)
    print("wrote", path)


def sky_views(out_dir, times=(12.0, 46.0, 91.0)):
    w, h = 640, 360
    # Camera: 70 degree vertical FOV. Row 0 = looking at the horizon (curtains),
    # row 1 = pitched up 45 degrees.
    for ti, t in enumerate(times):
        for pitch_name, pitch_deg in (("horizon", 8.0), ("up", 48.0)):
            u = (np.arange(w, dtype=F) / (w - 1) - 0.5) * 2.0
            v = (np.arange(h, dtype=F) / (h - 1) - 0.5) * -2.0
            U, V = np.meshgrid(u, v)
            fov = np.tan(np.deg2rad(F(35.0)))
            xd = (U * fov * F(w / h)).astype(F)
            yd = (V * fov).astype(F)
            zd = np.ones_like(xd)
            dir_e = np.stack([xd, yd, zd], axis=-1)
            dir_e = dir_e / np.linalg.norm(dir_e, axis=-1, keepdims=True)
            p = np.deg2rad(F(pitch_deg))
            # positive pitch = looking up (this was inverted once and hid the zenith)
            rot = np.array([[1, 0, 0], [0, np.cos(p), np.sin(p)], [0, -np.sin(p), np.cos(p)]], dtype=F)
            wd = dir_e @ rot.T
            elev = wd[..., 1]
            ring = wd[..., [0, 2]]
            col = end_void_sky(elev, ring, t) + aurora_curtains(ring, elev, t, F(1.0))
            save(os.path.join(out_dir, "sky_end_%s_t%03d.png" % (pitch_name, int(t))), grade(col))

        # Unwrapped dome: x = azimuth 0..2pi, y = elevation +1 (zenith) .. -1 (nadir).
        # The middle row is the horizon; the bottom half is the void plane the game
        # draws in the End, so the curtains have to survive being mirrored there.
        dw, dh = 720, 240
        az = (np.arange(dw, dtype=F) / dw) * 2 * np.pi
        el = (np.arange(dh, dtype=F) / (dh - 1))[::-1] * 2.0 - 1.0
        A, E = np.meshgrid(az, el)
        ring = np.stack([np.sin(E) * np.cos(A), np.sin(E) * np.sin(A)], axis=-1)
        col = end_void_sky(E, ring, t) + aurora_curtains(ring, E, t, F(1.0))
        save(os.path.join(out_dir, "sky_dome_t%03d.png" % int(t)), grade(col))


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "/tmp/aurora_preview"
    os.makedirs(out, exist_ok=True)
    sky_views(out)

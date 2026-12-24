#!/usr/bin/env python3
"""Offline check for pack/shaders/final.fsh.

The godray block is the only part of the pack that cannot be reasoned about from
a single pixel - it marches over the image - and the failure mode is a washed out
screen, which is exactly what a compile check cannot see. So: build a synthetic
colortex0 (pale hazy sky, bright sun, dark terrain), run the same maths on it and
look at the result. The misty frame is deliberately the worst case.

Keep this in lockstep with pack/shaders/final.fsh, the same way
tools/preview_aurora.py is kept in lockstep with lib/aurora.glsl.

    /tmp/.venv-cmake/bin/python tools/preview_godrays.py [outdir]
"""
import os
import sys

import numpy as np
from PIL import Image

F = np.float32
LUMA = np.array([0.299, 0.587, 0.114], dtype=F)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def scene(w, h, sun_uv, haze, overcast):
    """A fake colortex0: already tone mapped, roughly what the pack outputs."""
    u = np.broadcast_to(((np.arange(w, dtype=F) + 0.5) / w)[None, :], (h, w))
    v = np.broadcast_to(((np.arange(h, dtype=F) + 0.5) / h)[:, None], (h, w))

    sky = np.zeros((h, w, 3), dtype=F)
    sky[..., 0] = 0.55 + 0.30 * haze
    sky[..., 1] = 0.66 + 0.24 * haze
    sky[..., 2] = 0.80 + 0.15 * haze
    # a paler band at the horizon, like vanilla fog
    band = np.exp(-((v - 0.58) * 5.0) ** 2)[..., None]
    sky += band * np.array([0.18, 0.14, 0.08], dtype=F) * (0.4 + 0.6 * haze)

    d = np.sqrt((u - sun_uv[0]) ** 2 + (v - sun_uv[1]) ** 2)
    glow = np.exp(-d * (7.0 - 4.0 * overcast)) * (0.9 - 0.35 * overcast)
    disc = np.exp(-d * 70.0) * 1.6
    sky += (glow + disc)[..., None] * np.array([1.0, 0.95, 0.82], dtype=F)

    # terrain: a lumpy silhouette with a couple of lit faces
    profile = 0.58 + 0.05 * np.sin(u * 11.0) + 0.03 * np.sin(u * 29.0 + 1.3)
    ground = (v > profile)[..., None]
    turf = np.array([0.24, 0.36, 0.18], dtype=F) * (1.0 - 0.45 * overcast)
    shade = (0.85 + 0.35 * np.clip((v - profile) * 6.0, 0.0, 1.0))[..., None]
    turf = turf * shade
    img = sky * (1.0 - ground) + turf * ground
    # houses
    for cx, cw in ((0.66, 0.05), (0.72, 0.03)):
        col_mask = (np.abs(u - cx) < cw) & (v > profile - 0.10 * np.exp(-((u - cx) / cw) ** 2 * 1.5))
        img[col_mask] = np.array([0.30, 0.22, 0.17], dtype=F)
    return np.clip(img, 0.0, 1.0).astype(F), u, v


def godrays(col, u, v, sun_uv, strength, rain, wetness, t, sun_view_y):
    """1:1 port of the block in final.fsh."""
    out = col.copy()
    clear = 1.0 - np.maximum(rain, wetness * 0.7)
    in_frame = float(smoothstep(-0.10, 0.30, F(sun_view_y)))
    if in_frame * clear <= 0.01:
        return out, 0.0

    delta = np.stack([u - sun_uv[0], v - sun_uv[1]], -1)
    dist = np.sqrt((delta ** 2).sum(-1)) + 1e-6
    ok = (dist > 0.0008) & (dist < 0.85)

    stepv = delta / dist[..., None] * dist[..., None] * 0.14
    h, w = dist.shape
    bright = np.zeros((h, w), dtype=F)
    for i in (1, 2, 3, 4):
        su = np.clip(u - stepv[..., 0] * i, 0, 1)
        sv = np.clip(v - stepv[..., 1] * i, 0, 1)
        ix = np.clip((su * (w - 1)).astype(np.int32), 0, w - 1)
        iy = np.clip((sv * (h - 1)).astype(np.int32), 0, h - 1)
        s = out[iy, ix]
        bright += np.maximum((s * LUMA).sum(-1) - 0.58, 0.0)
    bright = (bright * 0.25).astype(F)

    ang = np.arctan2(delta[..., 1], delta[..., 0])
    fan = np.sin(ang * 15.0 + np.sin(ang * 4.0 - 1.2) * 2.6 + t * 0.05)
    wob = 0.55 + 0.45 * np.sin(ang * 5.3 + 1.7) * np.sin(ang * 2.1 - 0.6)
    streak = (0.35 + 0.65 * (0.5 + 0.5 * fan)) * wob
    fade = np.exp(-dist * 2.6) * smoothstep(0.0, 0.10, dist)

    amt = bright * bright * streak * fade * clear * in_frame * F(strength) * F(7.0)
    amt = np.minimum(amt * ok, F(0.42))
    ray = np.minimum(np.array([1.0, 0.80, 0.55], dtype=F) * amt[..., None], 0.90)
    out = 1.0 - (1.0 - out) * (1.0 - ray)
    return np.clip(out, 0, 1).astype(F), float(amt.max())


def grade(col, saturation=F(1.12)):
    h, w, _ = col.shape
    u = np.broadcast_to(((np.arange(w, dtype=F) + 0.5) / w)[None, :], (h, w))
    v = np.broadcast_to(((np.arange(h, dtype=F) + 0.5) / h)[:, None], (h, w))
    l = (col * LUMA).sum(-1)
    col = col * saturation + l[..., None] * (1.0 - saturation)
    split = smoothstep(0.22, 0.72, l)
    warm = np.array([1.07, 1.00, 0.90], dtype=F)
    cool = np.array([0.94, 0.98, 1.10], dtype=F)
    col *= (1.0 - split)[..., None] * cool + split[..., None] * warm
    col = col * col * (3.0 - 2.0 * col) * 0.18 + col * 0.82
    col = col * 0.98 + np.array([0.012, 0.013, 0.018], dtype=F)
    x, y = u - 0.5, v - 0.5
    col *= (1.0 - (x * x + y * y) * 0.45)[..., None]
    return np.clip(col, 0.0, 1.0)


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    w, h = 640, 360
    cases = [
        # name,                          sun_uv,      haze, overcast, strength, rain, wet, view_y
        ("clear",            (0.62, 0.30), 0.0, 0.0, 0.55, 0.0, 0.0, 0.55),
        ("golden-low-sun",   (0.50, 0.52), 0.3, 0.1, 0.55, 0.0, 0.0, 0.12),
        ("misty",            (0.55, 0.34), 0.7, 0.5, 0.55, 0.0, 0.6, 0.40),
        ("raining",          (0.55, 0.34), 0.8, 0.9, 0.55, 1.0, 1.0, 0.40),
        ("max-strength",     (0.62, 0.30), 0.0, 0.0, 1.20, 0.0, 0.0, 0.55),
    ]
    rows = []
    for name, sun_uv, haze, overcast, gs, rain, wet, vy in cases:
        col, u, v = scene(w, h, sun_uv, haze, overcast)
        out, peak = godrays(col, u, v, sun_uv, gs, rain, wet, 30.0, vy)
        img = Image.fromarray((grade(out) * 255).astype(np.uint8))
        path = os.path.join(out_dir, "godrays_%s.png" % name)
        img.save(path)
        before = float(((col * LUMA).sum(-1) > 0.985).mean())
        after = float(((out * LUMA).sum(-1) > 0.985).mean())
        print("%-16s peak add %.3f   blown pixels %.2f%% -> %.2f%%   %s"
              % (name, peak, 100 * before, 100 * after, path))
        rows.append(img)

    strip = Image.new("RGB", (w, h * len(rows)))
    for i, im in enumerate(rows):
        strip.paste(im, (0, i * h))
    strip.save(os.path.join(out_dir, "godrays_all.png"))
    print("stacked:", os.path.join(out_dir, "godrays_all.png"))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/tmp/godrays_preview")

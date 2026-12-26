#!/usr/bin/env python3
"""Checks for the two 2.0 changes that are invisible if they are right.

Both are finishing-stage maths that no screenshot of a well-lit scene can show, so they
are checked numerically here instead:

  1. the 8x8 ordered dither. It has to have 64 distinct levels, sit at an exact mean of
     0.5 (otherwise it shifts the brightness of every surface), and it has to actually
     break banding in a dark gradient - which is the whole reason it exists. The pack's
     night sky spans a handful of output codes, and the user's screenshot showed the
     steps.
  2. toLinearFast(). Replacing a pow() with two sqrts and a fitted correction is only
     allowed to be invisible, so the worst case over the entire 0-1 range must stay under
     one eight-bit code. The encode direction was fitted too and rejected at 2.85 codes,
     which is why finish() still uses pow() - that rejection is checked here as well, so
     nobody "optimises" it back in later.

    python3 tools/verify_dither.py
"""
import math
import pathlib
import re
import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[1]
FAIL = []


def check(cond, label, detail=""):
    print("  %-58s %s%s" % (label, "ok" if cond else "FAIL", ("  " + detail) if detail else ""))
    if not cond:
        FAIL.append(label)


def bayer8(px, py):
    """The exact expression from final.fsh, in float, so a typo cannot hide."""
    x0 = math.fmod(math.floor(px), 2.0)
    x1 = math.fmod(math.floor(math.floor(px) * 0.5), 2.0)
    x2 = math.fmod(math.floor(math.floor(px) * 0.25), 2.0)
    y0 = math.fmod(math.floor(py), 2.0)
    y1 = math.fmod(math.floor(math.floor(py) * 0.5), 2.0)
    y2 = math.fmod(math.floor(math.floor(py) * 0.25), 2.0)
    return (x0 * 32.0 + y0 * 16.0 + x1 * 8.0 + y1 * 4.0 + x2 * 2.0 + y2 + 0.5) * 0.015625


def main():
    shader = (ROOT / "pack/shaders/final.fsh").read_text()
    lib = (ROOT / "pack/shaders/lib/common.glsl").read_text()

    print("dither expression")
    # read the weights straight out of the shader so this cannot drift from it
    m = "x0 * 32.0 + y0 * 16.0 + x1 * 8.0 + y1 * 4.0 + x2 * 2.0 + y2 + 0.5"
    check(m in shader, "final.fsh uses the interleaved bit weights this tool models")
    check("gl_FragCoord" in shader, "threshold comes from pixel coordinates (no extra tap)")

    grid = np.array([[bayer8(x, y) for x in range(8)] for y in range(8)])
    levels = len(np.unique(np.round(grid, 6)))
    check(levels == 64, "64 distinct thresholds in an 8x8 tile", "got %d" % levels)
    check(abs(float(grid.mean()) - 0.5) < 1e-9, "mean exactly 0.5 (no brightness shift)",
          "%.6f" % float(grid.mean()))
    # every 2x2 sub-block must disagree, or the pattern is stripes
    worst = min(len(np.unique(grid[i:i + 2, j:j + 2])) for i in range(7) for j in range(7))
    check(worst == 4, "no 2x2 window repeats a level", "min distinct %d" % worst)

    print("banding")
    # A 256x256 night sky: 0.010 -> 0.055 linear, the range this pack actually outputs
    # after the grade. Banding is not "error", quantisation error is bounded by half a
    # code either way - banding is the error being *correlated with the signal*, which is
    # what makes a plateau of one code wide enough to see. So measure the plateaus.
    H = W = 256
    yy = np.linspace(0.0, 1.0, H)[:, None]
    ramp = 0.010 + 0.045 * yy ** 0.7
    enc = np.broadcast_to((ramp ** (1.0 / 2.2)) * 255.0, (H, W))
    bay = np.array([[bayer8(x, y) for x in range(W)] for y in range(H)])

    def plateaus(v, n=5):
        flat = np.ones((H, W), bool)
        for dy in range(n):
            for dx in range(n):
                flat &= (np.roll(np.roll(v, -dy, 0), -dx, 1) == v)
        return float(flat.mean())

    def local_mean_error(v, ref, n=8):
        sw = np.lib.stride_tricks.sliding_window_view
        return float(np.abs(sw(v, (n, n)).mean((-1, -2))
                             - sw(ref, (n, n)).mean((-1, -2))).max())

    q = np.round(enc)
    d = np.round(enc + (bay - 0.5) * 1.0)          # the shader's exact amplitude
    bare, dith = 100 * plateaus(q), 100 * plateaus(d)
    print("    pixels inside a 5x5 single-code plateau: %.1f%% -> %.1f%%" % (bare, dith))
    print("    worst error of an 8x8 local mean: %.3f codes (gradient preserved)"
          % local_mean_error(d, enc))
    check(bare > 20.0, "the test scene really does band without a dither", "%.1f%%" % bare)
    check(dith < 2.0, "the dither removes the banding", "%.1f%%" % dith)
    check(local_mean_error(d, enc) < 0.15,
          "at the cost of under 0.15 codes of local brightness")
    check(abs(float(bay.mean()) - 0.5) < 1e-9, "dither mean exactly 0.5 (no darkening)",
          "%.6f" % float(bay.mean()))
    amp = re.search(r"\(bay - 0\.5\) \* ([0-9.]+)", shader)
    check(amp is not None and abs(float(amp.group(1)) * 255.0 - 1.0) < 0.1,
          "final.fsh uses the measured 1.0-code amplitude",
          "" if amp else "no amplitude found")

    print("gamma")
    c = np.linspace(0.0, 1.0, 20001)
    fast = c * c * np.sqrt(np.sqrt(c)) * 1.0678 - c * c * np.sqrt(np.sqrt(c)) * c * 0.0693
    codes = np.abs(fast ** (1.0 / 2.2) - c) * 255.0
    check(codes.max() <= 1.0, "toLinearFast: worst case under one display code",
          "%.2f codes" % codes.max())
    check("toLinearFast" in lib and "1.0678" in lib,
          "common.glsl carries the fitted constants the check models")
    x = np.linspace(1e-4, 1.0, 20001)
    A = np.stack([np.sqrt(x), x * np.sqrt(x), x * x * np.sqrt(x)], 1)
    coef, *_ = np.linalg.lstsq(A, x ** (1.0 / 2.2), rcond=None)
    enc_codes = float((np.abs(A @ coef - x ** (1.0 / 2.2))).max() * 255.0)
    print("    encode direction, same fit re-derived here: %.2f codes -> rejected"
          % enc_codes)
    check(enc_codes > 1.0, "the encode fit really is no good (so pow stays)",
          "%.2f codes" % enc_codes)
    check("pow(toneMap(linearColor), vec3(1.0 / 2.2))" in lib,
          "finish() still encodes with pow() (2.85 codes was not good enough)")

    # A picture, because "0.0% plateaus" is not something a person can judge. Two panels
    # of the same night-sky gradient: left is what eight bits do to it, right is the
    # shipped dither. Same numbers, no amplification, no touching up.
    try:
        from PIL import Image
        tint = np.array([0.62, 0.78, 1.05])
        left = (np.clip(np.round(enc), 0, 255) / 255.0)[..., None] * tint
        right = (np.clip(np.round(enc + (bay - 0.5) * 1.0), 0, 255) / 255.0)[..., None] * tint
        img = np.concatenate([left, right], axis=1)
        img = np.repeat(np.repeat(img, 2, axis=0), 2, axis=1)     # 512 x 1024
        out = ROOT / "previews" / "dither-compare.png"
        out.parent.mkdir(exist_ok=True)
        Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)).save(out)
        print("\nwrote %s - left undithered, right dithered, same gradient" % out)
    except Exception as e:                                          # noqa: BLE001
        print("\npreview not written: %s" % e)

    print("\n%s" % ("ALL CHECKS PASSED" if not FAIL else "FAILED: " + ", ".join(FAIL)))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())

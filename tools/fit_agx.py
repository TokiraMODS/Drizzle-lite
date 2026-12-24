#!/usr/bin/env python3
"""Fit AgX's response as a polynomial in log2 of the *framebuffer* value.

Why: AgX is defined on linear scene values and its own implementation is
  inset matrix -> log2 -> normalise -> sigmoid polynomial -> outset matrix
Drizzle's gbuffer programs end with pow(toneMap(lin), 1/2.2), so what the final
pass holds is an encoded, already-compressed byte. Running AgX faithfully on that
means pow() to decode, the matrices, and pow() to re-encode: six transcendentals
per channel-ish per pixel. On an Intel Iris Xe that is a noticeable toggle.

But the final pass only ever needs a *function*: for a grey input e, what comes
out? That function is smooth and one-dimensional, so it can be fitted once,
offline, against the exact chain, and the shader then evaluates one log2 plus a
Horner polynomial per channel. Chroma still needs the channel mixing, which the
shader approximates in log space by pulling toward the grey line (that is what
the inset matrix does: gamut compression), and this file reports the error that
shortcut leaves behind rather than hiding it.

Prints the coefficients to paste into lib/agx.glsl.
"""
import numpy as np

F = np.float32
GAMMA = F(2.2)

AGX_INSET = np.array([
    [0.856627153315983, 0.0951212405381588, 0.0482516061458583],
    [0.137318972929847, 0.761241990602591, 0.101439036467562],
    [0.11189821299995, 0.0767994186031903, 0.811302368396859],
], dtype=F)
AGX_OUTSET_INV = np.array([
    [0.899796955911611, 0.0871996192028351, 0.013003424885555],
    [0.11142098895748, 0.875575586156966, 0.0130034248855548],
    [0.11142098895748, 0.0871996192028349, 0.801379391839686],
], dtype=F)
AGX_OUTSET = np.linalg.inv(AGX_OUTSET_INV).astype(F)
MIN_EV, MAX_EV = F(-12.47393), F(4.026069)
LUMA = np.array([0.2126, 0.7152, 0.0722], dtype=F)


def sigmoid(x):
    x2 = x * x
    x4 = x2 * x2
    x6 = x4 * x2
    return (-17.86 * x6 * x + 78.01 * x6 - 126.7 * x4 * x + 92.06 * x4
            - 28.72 * x2 * x + 4.361 * x2 - 0.1718 * x + 0.002857)


def agx_exact(lin):
    # Row-stochastic in the published layout, so the product is M @ v: a neutral
    # input must come out neutral. Getting this backwards (v @ M) tints every grey
    # and quietly wrecks any fit measured against it - caught because the "exact"
    # reference would not reproduce grey for grey.
    v = lin @ AGX_INSET.T
    v = np.log2(np.maximum(v, 1e-10))
    v = np.clip((v - MIN_EV) / (MAX_EV - MIN_EV), 0.0, 1.0)
    return np.clip(sigmoid(v) @ AGX_OUTSET.T, 0.0, 1.0)


def reference(rgb):
    """Exact chain on an encoded framebuffer value, returning an encoded value."""
    return (agx_exact(np.maximum(rgb, 1e-4) ** GAMMA) ** (1.0 / GAMMA))


def logu(e):
    return np.clip(np.log2(np.maximum(e, 2.0 ** -10)) * (-1.0 / 10.0), 0.0, 1.0)


def fit(order, hue_weight=1.0, pull=0.16, push=0.14):
    e = np.unique(np.clip(np.concatenate([
        np.linspace(0.0015, 1.0, 6000), np.logspace(-4, 0, 6000)]), 1e-4, 1.0))
    grey = reference(np.stack([e, e, e], -1))[:, 0]
    u = logu(e)

    # weight: the eye judges midtones and the highlight shoulder, not the toe
    w = np.exp(-0.5 * ((u - 0.70) / 0.28) ** 2) + 0.25
    c = np.polyfit(u, grey, order, w=w)
    return c, e, u, grey, w


def shader_path(rgb, c, pull, push):
    lg = np.clip(np.log2(np.maximum(rgb, 2.0 ** -10)) * (-1.0 / 10.0), 0, 1)
    lum = lg @ LUMA
    lg = lg + (lum[..., None] - lg) * pull
    s = np.polyval(c, lg)
    l2 = s @ LUMA
    s = s + (s - l2[..., None]) * push
    return np.clip(s, 0, 1)


def report(c, pull, push):
    e = np.linspace(0.004, 1.0, 512, dtype=F)
    grey = np.stack([e, e, e], -1)
    ref = reference(grey)[:, 0]
    got = shader_path(grey, c, pull, push)[:, 0]
    d = np.abs(ref - got)
    print("grey ramp    : mean %.4f  max %.4f   (0.03 -> %.3f/%.3f   0.5 -> %.3f/%.3f   1.0 -> %.3f/%.3f)"
          % (d.mean(), d.max(), got[1], ref[1], got[256], ref[256], got[-1], ref[-1]))
    step = np.diff(got)
    print("             : monotonic %s (min step %.5f)" % ("yes" if step.min() > -1e-4 else "NO", step.min()))

    rng = np.random.default_rng(11)
    errs, sats = [], []
    for _ in range(20000):
        c3 = rng.random(3)
        c3 = np.clip(c3 ** (1.0 + rng.random() * 2.0), 1e-3, 1.0)
        a = reference(c3[None, :])[0]
        b = shader_path(c3[None, :], c, pull, push)[0]
        errs.append(np.abs(a - b).max())
        sats.append(abs((a.max() - a.min()) - (b.max() - b.min())))
    errs = np.array(errs); sats = np.array(sats)
    print("20k hues     : max-channel |diff| mean %.4f  p95 %.4f  worst %.4f" % (errs.mean(), np.quantile(errs, .95), errs.max()))
    print("             : chroma error mean %.4f  p95 %.4f" % (sats.mean(), np.quantile(sats, .95)))
    print("\n  named colours (ref -> fast, encoded):")
    for name, col in (("grey   ", [.5, .5, .5]), ("sky    ", [.45, .62, .95]),
                      ("lava   ", [1.0, .35, .05]), ("grass  ", [.35, .72, .25]),
                      ("torch  ", [1.0, .78, .40]), ("deep red", [.85, .05, .05])):
        v = np.array(col, F)[None, :]
        a, b = reference(v)[0], shader_path(v, c, pull, push)[0]
        print("    %-9s ref(%.3f,%.3f,%.3f)  fast(%.3f,%.3f,%.3f)  dE %.3f"
              % (name, a[0], a[1], a[2], b[0], b[1], b[2], np.abs(a - b).max()))
    return d.mean()


def pava(y, w):
    """Pool-adjacent-violators: the nearest monotone-increasing sequence."""
    y = list(map(float, y)); w = list(map(float, w))
    val, wt, cnt = [], [], []
    for yi, wi in zip(y, w):
        val.append(yi); wt.append(wi); cnt.append(1)
        while len(val) > 1 and val[-2] > val[-1]:
            v2, w2, c2 = val.pop(), wt.pop(), cnt.pop()
            v1, w1, c1 = val.pop(), wt.pop(), cnt.pop()
            v = (v1 * w1 + v2 * w2) / (w1 + w2)
            val.append(v); wt.append(w1 + w2); cnt.append(c1 + c2)
    out = []
    for v, c in zip(val, cnt):
        out.extend([v] * c)
    return np.array(out)


def monotone_fit(u, y, w, order, rounds=6):
    """Least-squares polynomial, forced monotone by re-fitting to a pooled target.

    A response curve that is not monotone inverts contours in smooth gradients -
    the sky goes in bands near the horizon - so the shape is enforced rather than
    hoped for.
    """
    c = np.polyfit(u, y, order, w=w)
    for _ in range(rounds):
        f = np.polyval(c, u)
        m = pava(f, w)
        if np.abs(m - f).max() < 1e-5:
            break
        c = np.polyfit(u, m, order, w=w)
    return c


def logu(enc):
    """u: 0 at 10 stops below white, 1 at white. Same expression the shader runs."""
    return np.clip(1.0 + np.log2(np.maximum(enc, 2.0 ** -10)) * 0.1, 0.0, 1.0)


def shader_path2(rgb, c, pmin, pmax, lift):
    """The shader's path: log-space, brightness-weighted grey-line pull."""
    lg = logu(rgb)
    lum = lg @ LUMA
    pull = np.clip(pmin + (pmax - pmin) * np.clip((lum + lift) / (1.0 + lift), 0, 1), 0, 1)
    lg = lg + (lum[..., None] - lg) * pull[..., None]
    s = np.polyval(c, lg)
    return np.clip(s, 0, 1)


def main():
    u = np.linspace(0.0, 1.0, 1400)
    e = 2.0 ** (10.0 * (u - 1.0))           # inverse of logu(): u=1 is white
    rgb = np.stack([e, e, e], -1)
    y = reference(np.maximum(rgb, 1e-6))[:, 0]
    y = np.maximum.accumulate(y)            # the exact chain, cleaned
    w = np.exp(-0.5 * ((u - 0.68) / 0.30) ** 2) + 0.30
    c = monotone_fit(u, y, w, 6, rounds=14)
    f = np.polyval(c, u)
    print("grey curve: order 6, max |fit-exact| %.4f, min step %.6f  (monotone %s)"
          % (np.abs(f - y).max(), np.diff(f).min(), "yes" if np.diff(f).min() > -1e-5 else "NO"))
    print("   anchors u=0/0.25/0.5/0.75/1.0 -> fit %s / exact %s"
          % (np.round(np.polyval(c, [0, .25, .5, .75, 1]), 3), np.round(np.interp([0,.25,.5,.75,1], u, y), 3)))

    # the pull is what carries saturated colours, and it only matters near the
    # shoulder - so weight the search there, or it converges on "do nothing"
    rng = np.random.default_rng(5)
    sat = np.clip(rng.random((6000, 3)) ** 1.5, 0.02, 1.0)
    mx = sat.max(1, keepdims=True)
    sat = np.where(mx < 0.55, sat * (0.55 / np.maximum(mx, 1e-3)), sat)  # keep them bright
    ref = reference(sat)
    best = None
    for pmin in (0.02, 0.05, 0.09, 0.14):
        for pmax in (0.20, 0.35, 0.50, 0.65, 0.80):
            for lift in (-0.15, 0.0, 0.15, 0.30):
                got = shader_path2(sat, c, pmin, pmax, lift)
                err = np.abs(ref - got).mean()
                if best is None or err < best[0]:
                    best = (err, pmin, pmax, lift)
    err, pmin, pmax, lift = best
    print("pull: min %.2f  max %.2f  lift %.2f   -> mean |diff| on bright saturated hues %.4f"
          % (pmin, pmax, lift, err))

    print("\nnamed colours (exact -> fit):")
    for name, col in (("grey    ", [.5, .5, .5]), ("sky     ", [.45, .62, .95]),
                      ("lava    ", [1.0, .35, .05]), ("grass   ", [.35, .72, .25]),
                      ("torch   ", [1.0, .78, .40]), ("deep red", [.85, .05, .05]),
                      ("pumpkin ", [1.0, .55, .05]), ("water   ", [.10, .45, .90])):
        v = np.array(col, F)[None, :]
        a = reference(v)[0]
        b = shader_path2(v, c, pmin, pmax, lift)[0]
        print("   %-9s exact(%.3f,%.3f,%.3f)  fit(%.3f,%.3f,%.3f)  dE %.3f"
              % (name, a[0], a[1], a[2], b[0], b[1], b[2], np.abs(a - b).max()))

    allc = np.clip(rng.random((20000, 3)), 1e-3, 1.0)
    a2 = reference(allc); b2 = shader_path2(allc, c, pmin, pmax, lift)
    d = np.abs(a2 - b2).max(1)
    print("\n20k random colours: mean %.4f  p95 %.4f  worst %.4f"
          % (d.mean(), np.quantile(d, .95), d.max()))
    print("\nGLSL Horner (highest power first):")
    for i, x in enumerate(c):
        print("   AGX_C%d = %.9g" % (i, x))
    print("   AGX_PULL_MIN = %.3f   AGX_PULL_MAX = %.3f   AGX_LIFT = %.3f" % (pmin, pmax, lift))
    fit_anchored(6)
    fit_anchored(7)



def encode_poly(order=6):
    """Fit pow(x, 1/2.2) on [0,1] so the re-encode is a polynomial, not a pow()."""
    x = np.linspace(0.0, 1.0, 2000)[1:]
    y = x ** (1.0 / GAMMA)
    c = np.polyfit(x, y, order)
    err = np.abs(np.polyval(c, x) - y)
    return c, err.max()


def variant_matrix(enc_rgb, cin, cout, curve_c, enc_c):
    """The candidate shader path: gamma-2 decode, real AgX, polynomial encode."""
    lin = np.maximum(enc_rgb, 1e-3) ** 2.0            # 3 mul, no pow
    v = lin @ cin.T
    v = np.log2(np.maximum(v, 1e-10))
    v = np.clip((v - MIN_EV) / (MAX_EV - MIN_EV), 0, 1)
    w = np.polyval(curve_c, v)
    o = np.clip(w @ cout.T, 0.0, 1.0)
    return np.clip(np.polyval(enc_c, o), 0, 1)


def chain(enc_rgb, poly_c, push, luma_ref=True):
    """Cheapest faithful shape: real inset, curve fitted to absorb both AgX's
    sigmoid and the display encode, then a chroma restore standing in for the
    outset matrix. Three log2 per pixel, no pow, no sqrt."""
    lin = np.maximum(enc_rgb, 1e-3) ** 2.0
    v = lin @ AGX_INSET.T
    t = np.clip((np.log2(np.maximum(v, 1e-10)) - MIN_EV) / (MAX_EV - MIN_EV), 0, 1)
    out = np.polyval(poly_c, t)
    if push:
        lum = out @ LUMA
        out = out + (out - lum[..., None]) * push
    return np.clip(out, 0, 1)


def N(e, toe=0.030, shd=0.085, knee=0.66):
    """The neutral response this pack should actually use.

    Anchored: greys stay roughly where the gbuffer pass put them, because the pack
    has already tonemapped once. What is kept from AgX is the *shape* - a toe that
    lifts instead of crushing, and a shoulder above the knee that rolls off instead
    of clipping - and the channel mixing, which comes from the inset matrix and is
    the part no neutral curve can stand in for.
    """
    e = np.asarray(e, dtype=F)
    t = np.clip(e / knee, 0, 1)
    toe_term = toe * (1 - t * t * (3 - 2 * t)) * (e < knee)
    hi = np.clip((e - knee) / (1.0 - knee), 0, 1)
    shoulder = shd * hi * hi
    return np.clip(e + toe_term - shoulder, 0.0, 1.0)


def anchored_agx(rgb):
    """Exact AgX, then warped so that its own neutral curve becomes the identity.

    This is the reference for the chroma behaviour: it says what AgX does to a
    colour *relative to what it does to a grey of the same brightness*, which is the
    only part that survives being applied to a display-referred buffer.
    """
    e = np.linspace(0.0015, 1.0, 3000)
    grey = np.stack([e, e, e], -1)
    y = reference(grey)[:, 0]
    y = np.maximum.accumulate(y)
    out = reference(np.maximum(rgb, 1e-4))
    return np.stack([np.interp(out[:, i], y, e) for i in range(3)], -1)


def fit_anchored(order=6, toese=(0.0, 0.02, 0.035), shds=(0.0, 0.04, 0.08), knees=(0.55, 0.70), pushes=(0.10, 0.16, 0.22, 0.30, 0.40)):
    rng = np.random.default_rng(17)
    cols = np.clip(rng.random((12000, 3)) ** 1.7, 2e-3, 1.0)
    ref = anchored_agx(cols)
    best = None
    for toe in toese:
        for shd in shds:
            for knee in knees:
              for push in pushes:
                e = np.linspace(0.0015, 1.0, 1200)
                y = N(e, toe, shd, knee)
                lin = np.maximum(e, 1e-4) ** 2.0
                v = np.stack([lin, lin, lin], -1) @ AGX_INSET.T
                t = np.clip((np.log2(np.maximum(v, 1e-10)) - MIN_EV) / (MAX_EV - MIN_EV), 0, 1)[:, 0]
                c = monotone_fit(t, y, np.exp(-0.5 * ((t - 0.6) / 0.32) ** 2) + 0.3, order)
                got = chain(cols, c, push)
                d = np.abs(ref - got).max(1)
                gd = np.abs(np.polyval(c, t) - y).max()
                # blues are the hard case and the most visible one (sky, water), so
                # score the blue-leaning samples separately instead of letting the
                # average hide them
                blue = ((cols[:, 2] - cols[:, 0]) > 0.15)
                bd = d[blue].mean() if blue.any() else 0.0
                score = d.mean() + 0.6 * np.quantile(d, 0.95) + 0.4 * gd + 0.8 * bd
                if best is None or score < best[0]:
                    best = (score, toe, shd, knee, push, c, d, gd, t, y)
    score, toe, shd, knee, push, c, d, gd, t, y = best
    print("\n== anchored grade: AgX's channel mixing, a neutral curve this buffer can use ==")
    print("   toe %.3f  shoulder %.3f  knee %.2f  push %.2f  order %d" % (toe, shd, knee, push, order))
    print("   neutral fit max err %.4f (monotone min step %+.6f)" % (gd, np.diff(np.polyval(c, np.linspace(t.min(), t.max(), 4000))).min()))
    print("   chroma vs anchored AgX over 12k colours: mean %.4f  p95 %.4f  worst %.4f"
          % (d.mean(), np.quantile(d, .95), d.max()))
    print("   named colours      anchored-AgX            shader")
    for name, col in (("grey     ", [.5, .5, .5]), ("sky      ", [.45, .62, .95]),
                      ("lava     ", [1.0, .35, .05]), ("deep red ", [.85, .05, .05]),
                      ("pumpkin  ", [1.0, .55, .05]), ("grass    ", [.35, .72, .25]),
                      ("water    ", [.10, .45, .90]), ("dark     ", [.06, .06, .08])):
        v = np.array(col, F)[None, :]
        a, b = anchored_agx(v)[0], chain(v, c, 0.20)[0]
        print("   %-9s (%.3f,%.3f,%.3f)  (%.3f,%.3f,%.3f)  dE %.3f"
              % (name, a[0], a[1], a[2], b[0], b[1], b[2], np.abs(a - b).max()))
    print("   grey in->out: " + "  ".join("%.2f->%.3f" % (x, np.interp(x, 2 ** (10 * (t - t.min())) / (t.max()-t.min()) if False else [0], [0])) for x in []))
    print("   Horner (high first): " + ", ".join("%.9g" % x for x in c))
    print("   AGX_TOE %.4f  AGX_SHOULDER %.4f  AGX_KNEE %.3f  AGX_PUSH %.3f" % (toe, shd, knee, push))
    return c, (toe, shd, knee)


def neutral_curve(e, ev):
    """Exact AgX fed the framebuffer value scaled by 2^ev, encoded back out.

    The ev term is the whole point. AgX is calibrated for scene-linear input where
    0.18 is middle grey, and Drizzle's gbuffer programs have already tonemapped and
    gamma-encoded before the final pass ever runs. Feed that straight in and AgX
    reads a display-referred 0.5 as if it were a very bright linear value and lifts
    it to 0.75 - the grade goes milky, which is exactly what the first render showed.
    Searching ev is how the curve gets anchored to this pipeline instead.
    """
    e = np.asarray(e, dtype=F)
    grey = e.ndim == 1
    rgb = np.stack([e, e, e], -1) if grey else e
    lin = (np.maximum(rgb, 1e-4) ** 2.0) * (2.0 ** ev)
    v = lin @ AGX_INSET.T
    v = np.log2(np.maximum(v, 1e-10))
    t = np.clip((v - MIN_EV) / (MAX_EV - MIN_EV), 0, 1)
    o = np.clip(sigmoid(t) @ AGX_OUTSET.T, 0, 1)
    y = o ** (1.0 / GAMMA)
    return (y[:, 0] if grey else y), t[:, 0] if grey else t


def find_ev():
    """Pick the exposure offset that keeps the anchors a display-referred grade needs."""
    e = np.linspace(0.002, 1.0, 800)
    best = None
    for ev in np.arange(-8.0, 0.5, 0.1):
        y, _ = neutral_curve(e, ev)
        g = np.interp([0.5, 0.85, 1.0, 0.03], e, y)
        # mids must not move, highlights must roll off, blacks must stay down
        cost = (g[0] - 0.52) ** 2 * 6.0 + max(0.0, g[1] - 0.80) ** 2 * 8.0 \
             + max(0.0, g[2] - 0.99) ** 2 * 8.0 + max(0.0, 0.95 - g[2]) ** 2 * 2.0 \
             + max(0.0, g[3] - 0.06) ** 2 * 10.0 + max(0.0, 0.30 - g[1]) ** 2 * 3.0
        if best is None or cost < best[0]:
            best = (cost, float(ev), g)
    cost, ev, g = best
    print("anchor search: ev %.1f stops -> 0.03->%.3f  0.5->%.3f  0.85->%.3f  1.0->%.3f"
          % (ev, g[3], g[0], g[1], g[2]))
    return ev


def fit_chain_anchored(order=6):
    ev = find_ev()
    e = np.linspace(0.002, 1.0, 1600)
    y, t = neutral_curve(e, ev)
    y = np.maximum.accumulate(y)
    w = np.exp(-0.5 * ((t - 0.62) / 0.34) ** 2) + 0.30
    c = monotone_fit(t, y, w, order)
    f = np.polyval(c, t)
    print("anchored fit: order %d  max |fit-exact| %.4f  min step %+.6f"
          % (order, np.abs(f - y).max(), np.diff(f).min()))
    print("   anchors in: 0.03 -> %.3f   0.25 -> %.3f   0.5 -> %.3f   0.85 -> %.3f   1.0 -> %.3f"
          % tuple(np.interp([0.03, 0.25, 0.5, 0.85, 1.0], e, f)))
    print("   AGX_EV_OFFSET = %.3f" % ev)
    print("   Horner (high first): " + ", ".join("%.9g" % x for x in c))
    return c, ev


def fit_chain(order=7):
    """Fit the curve against the exact chain on neutrals, then tune the push."""
    e = np.linspace(0.0015, 1.0, 1500)
    neutral = np.stack([e, e, e], -1)
    target = reference(neutral)[:, 0]
    lin = np.maximum(e, 1e-3) ** 2.0
    t = np.clip((np.log2(np.maximum(lin, 1e-10)) - MIN_EV) / (MAX_EV - MIN_EV), 0, 1)
    c = np.polyfit(t, target, order)
    for _ in range(10):
        f = np.polyval(c, t)
        c = np.polyfit(t, pava(f, np.ones_like(f)), order)
    step = np.diff(np.polyval(c, np.linspace(t.min(), t.max(), 4000)))
    rng = np.random.default_rng(9)
    cols = np.clip(rng.random((20000, 3)) ** 1.6, 1e-3, 1.0)
    ref = reference(cols)
    best = None
    for push in (0.0, 0.1, 0.2, 0.3, 0.45, 0.6, 0.8):
        d = np.abs(ref - chain(cols, c, push)).max(1)
        score = d.mean() + 0.5 * np.quantile(d, 0.95)
        if best is None or score < best[0]:
            best = (score, push, d.mean(), np.quantile(d, .95), d.max())
    sc, push, m, p95, mx = best
    print("\n== curve absorbs the sigmoid *and* the encode: 3 log2/pixel, no pow ==")
    print("   order %d  grey fit max err vs exact chain: %.4f   monotone min step %.5f"
          % (order, np.abs(np.polyval(c, t) - target).max(), step.min()))
    print("   chroma restore push %.2f -> 20k colours: mean %.4f  p95 %.4f  worst %.4f" % (push, m, p95, mx))
    for name, col in (("grey    ", [.5, .5, .5]), ("sky     ", [.45, .62, .95]),
                      ("lava    ", [1.0, .35, .05]), ("deep red", [.85, .05, .05]),
                      ("pumpkin ", [1.0, .55, .05]), ("water   ", [.10, .45, .90]),
                      ("grass   ", [.35, .72, .25]), ("dim blue", [.10, .12, .35])):
        v = np.array(col, F)[None, :]
        a, b = reference(v)[0], chain(v, c, push)[0]
        print("   %-9s exact(%.3f,%.3f,%.3f)  shader(%.3f,%.3f,%.3f)  dE %.3f"
              % (name, a[0], a[1], a[2], b[0], b[1], b[2], np.abs(a - b).max()))
    print("\n   GLSL Horner (high first):")
    for i, x in enumerate(c):
        print("      AGX_C%d = %.9g" % (i, x))
    print("      AGX_PUSH = %.2f" % push)
    return c, push


def compare_variants(c):
    rng = np.random.default_rng(9)
    cols = np.clip(rng.random((20000, 3)) ** 1.6, 1e-3, 1.0)
    ref = reference(cols)
    enc_c, eerr = encode_poly()
    print("\n== variant: gamma-2 decode + real AgX matrices + polynomial encode ==")
    print("   encode poly max err vs pow(1/2.2): %.5f" % eerr)
    got = variant_matrix(cols, AGX_INSET, AGX_OUTSET, c, enc_c)
    d = np.abs(ref - got).max(1)
    print("   20k colours: mean %.4f  p95 %.4f  worst %.4f" % (d.mean(), np.quantile(d, .95), d.max()))
    for name, col in (("grey    ", [.5, .5, .5]), ("sky     ", [.45, .62, .95]),
                      ("lava    ", [1.0, .35, .05]), ("deep red", [.85, .05, .05]),
                      ("pumpkin ", [1.0, .55, .05]), ("water   ", [.10, .45, .90])):
        v = np.array(col, F)[None, :]
        a, b = reference(v)[0], variant_matrix(v, AGX_INSET, AGX_OUTSET, c, enc_c)[0]
        print("   %-9s exact(%.3f,%.3f,%.3f)  variant(%.3f,%.3f,%.3f)  dE %.3f"
              % (name, a[0], a[1], a[2], b[0], b[1], b[2], np.abs(a - b).max()))
    print("\n   encode polynomial (Horner, high first):", ", ".join("%.9g" % x for x in enc_c))
    # how much does the gamma-2 shortcut for 2.2 actually cost the look?
    lin_exact = np.maximum(cols, 1e-3) ** GAMMA
    v = lin_exact @ AGX_INSET.T
    v = np.clip((np.log2(np.maximum(v, 1e-10)) - MIN_EV) / (MAX_EV - MIN_EV), 0, 1)
    o = np.clip(np.polyval(c, v) @ AGX_OUTSET.T, 0, 1) ** (1.0 / GAMMA)
    print("   cost of approximating pow(2.2) with squaring: mean %.4f max %.4f"
          % (np.abs(o - variant_matrix(cols, AGX_INSET, AGX_OUTSET, c, np.polyfit(np.linspace(0,1,999)[1:], np.linspace(0,1,999)[1:] ** (1/GAMMA), 6))).mean(),
             np.abs(o - variant_matrix(cols, AGX_INSET, AGX_OUTSET, c, enc_c)).max()))


if __name__ == "__main__":
    main()

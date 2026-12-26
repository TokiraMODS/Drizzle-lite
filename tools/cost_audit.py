#!/usr/bin/env python3
"""Static per-pixel cost audit for pack/shaders.

On an Intel Iris Xe this pack is bound by ALU in the fragment shaders and by
bandwidth in the final pass - not by draw calls, since there is no shadow map to
render. The number that matters is therefore: how many expensive operations does
one pixel of a program run, in the worst case and in the always-taken case.

"Expensive" means anything that is not one instruction on Xe:

  trans   sin cos tan asin acos atan exp log exp2 log2 pow sqrt inversesqrt.
          Quarter-rate on Intel. A fragment shader full of these is the classic
          iGPU frame-killer, and `pow()` in particular is a *pair* of them.
  mul     the multiply/mad count of a transcendental-free ALU chain, counted here as
          lines with an arithmetic operator (a proxy - it is a proxy, and it is
          labelled as one).
  fetch   texture2D: bandwidth, the other thing an iGPU runs out of.

The audit expands this pack's own functions (vnoise -> 4 x hash12, fbm -> 4 x
vnoise, rippleNormal -> 2 cells x hash22, agx -> 7 muls, ...) and multiplies by loop
bounds, so the numbers are per pixel rather than per source line.

Two figures per program:
  worst   every call site in main(), including inside `if` blocks - what a night
          full of auroras, or a storm over open water, actually pays
  steady  only code outside any braced block - what a plain clear-day pixel pays

    python3 tools/cost_audit.py [--root pack/shaders] [--verbose]
"""
import argparse
import pathlib
import re
import sys

# Two tiers, because on Intel they are not the same price. sin/cos/exp/log/pow go through
# the SFU at quarter rate and pow() is a log2/exp2 pair with mantissa correction; sqrt and
# inversesqrt are a single fast instruction. Counting them alike is what made an early
# version of this audit report a sqrt-based gamma as *more* expensive than the pow it
# replaced, which is the opposite of the truth on the hardware this pack targets.
SLOW = ("sin cos tan asin acos atan sinh cosh tanh exp log exp2 log2 pow").split()
FAST = ["sqrt", "inversesqrt"]
TRANS = SLOW + FAST
FETCH = ("texture2D texture2DLod texture2DProj textureCube").split()

RE_DEF = re.compile(r"^\s*(?:const\s+)?(?:lowp |mediump |highp )?"
                    r"(?:void|float|vec2|vec3|vec4|mat2|mat3|mat4|bool|int)\s+"
                    r"([A-Za-z_]\w*)\s*\(([^)]*)\)\s*\{", re.M)
RE_LOOP = re.compile(r"for\s*\(\s*int\s+(\w+)\s*=\s*(\d+)\s*;\s*\w+\s*<\s*(\d+)\s*;", re.S)
IDENT = r"[A-Za-z_]\w*"


def decomment(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", " ", text)
    return re.sub(r"^[ \t]*#.*$", " ", text, flags=re.M)


def defs_of(text):
    """name -> (params, body) for each function defined in this source."""
    out = {}
    for m in RE_DEF.finditer(text):
        name, params, start = m.group(1), m.group(2), m.end() - 1
        depth, j = 0, start
        while j < len(text):
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        out[name] = (params, text[start + 1:j])
    return out


def local_names(params):
    """Parameter names of a function: they shadow any global of the same name."""
    names = set()
    for part in params.split(","):
        part = part.strip()
        if part:
            names.add(part.split()[-1])
    return names


def cost(body, funcs, shadowed, depth=0):
    """(trans, mul, fetch) for one body, with calls expanded."""
    if depth > 10:
        return (0, 0, 0)
    t = m = f = 0
    for name in TRANS:
        # A component-wise call is not one instruction: pow(vec3, vec3) is three of
        # them, and this pack uses pow almost always on a colour. Counting the source
        # call as one unit hid the single biggest transcendental cost in the pack.
        for mm in re.finditer(r"(?<![\w.])%s\s*\(" % name, body):
            open_at = mm.end() - 1
            depth, j = 0, open_at
            while j < len(body):
                if body[j] == "(":
                    depth += 1
                elif body[j] == ")":
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            argtext = body[open_at:j + 1]
            if name in FAST:
                t += 1                       # one lane-wide fast op, vector or not
            else:
                t += 3 if re.search(r"\bvec[234]\b", argtext) else 1
    for name in FETCH:
        f += len(re.findall(r"(?<![\w.])%s\s*\(" % name, body))
    seen = set()
    for name in funcs:
        if name in shadowed or name in seen:
            continue
        hits = len(re.findall(r"(?<![\w.])%s\s*\(" % re.escape(name), body))
        if not hits:
            continue
        seen.add(name)
        sub = cost(funcs[name][1], funcs, local_names(funcs[name][0]) | shadowed,
                   depth + 1)
        # a loop around the call multiplies it by the trip count
        mult = hits
        for lm in RE_LOOP.finditer(body):
            hi = body.find("}", body.find("{", lm.start()))
            span = body[lm.start():hi if hi > 0 else len(body)]
            if re.search(r"(?<![\w.])%s\s*\(" % re.escape(name), span):
                mult = max(mult, hits * max(1, int(lm.group(3)) - int(lm.group(2))))
        t += sub[0] * mult
        m += sub[1] * mult
        f += sub[2] * mult
    # everything left is ordinary ALU: count arithmetic-bearing statements
    for line in body.replace(";", ";\n").split("\n"):
        s = line.strip()
        if not s or s.startswith("//"):
            continue
        if not re.search(r"[-+*/]=?|[<>]", s):
            continue
        # do not double count what the expanded calls already charged for
        stripped = s
        for name in funcs:
            stripped = re.sub(r"(?<![\w.])%s\s*\(" % re.escape(name), "(", stripped)
        for name in TRANS:
            stripped = re.sub(r"(?<![\w.])%s\s*\(" % re.escape(name), "(", stripped)
        if re.search(r"[-+*/]=?|[<>]", stripped):
            m += 1
    return (t, m, f)


def split_main(text):
    """(whole, steady) where steady has every braced block body removed."""
    m = RE_DEF.search(text)
    while m:
        if m.group(1) == "main":
            start = m.end() - 1
            depth, j = 0, start
            while j < len(text):
                if text[j] == "{":
                    depth += 1
                elif text[j] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            whole = text[start + 1:j]
            # Strip every braced body, at any depth. A single regex pass only reaches two
            # levels, which quietly starts counting a `if (raining) { if (near) { ... } }`
            # block as unconditional code - it showed up as a 48-ALU jump in terrain's
            # "steady" cost the day the wetness code grew a third level of nesting. Loop
            # to a fixed point instead, so depth cannot change the meaning of the column.
            # \S in the pattern is load-bearing: matching an empty body would rewrite
            # "{ }" to "{  }" forever.
            steady = whole
            while True:
                gone = re.sub(r"\{[^{}]*\S[^{}]*\}", " { } ", steady, flags=re.S)
                if gone == steady:
                    break
                steady = gone
            return whole, steady
        m = RE_DEF.search(text, m.end())
    return "", ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="pack/shaders")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()
    root = pathlib.Path(args.root)

    lib = {}
    for f in sorted((root / "lib").glob("*.glsl")):
        lib.update(defs_of(decomment(f.read_text())))

    rows, tot_worst, tot_steady = [], [0, 0, 0], [0, 0, 0]
    for ext, stage in ((".fsh", "frag"), (".vsh", "vert")):
        for path in sorted(root.glob("*" + ext)):
            text = decomment(path.read_text())
            funcs = dict(lib)
            funcs.update(defs_of(text))
            whole, steady = split_main(text)
            if not whole:
                continue
            sh = local_names(funcs["main"][0]) if "main" in funcs else set()
            w = cost(whole, funcs, sh)
            s = cost(steady, funcs, sh)
            rows.append((path.name, stage, w, s))
            if stage == "frag":
                tot_worst = [a + b for a, b in zip(tot_worst, w)]
                tot_steady = [a + b for a, b in zip(tot_steady, s)]

    print("%-25s %-5s %-20s %-20s" % ("program", "stage", "worst / pixel", "steady / pixel"))
    print("-" * 74)
    for name, stage, w, s in rows:
        fmt = lambda c: "%2d tr %3d alu %d tx" % c
        print("%-25s %-5s %-20s %-20s" % (name, stage, fmt(w), fmt(s)))
    print("-" * 74)
    print("fragment totals: worst %d tr / %d alu / %d tx   steady %d tr / %d alu / %d tx"
          % (*tot_worst, *tot_steady))
    if args.verbose:
        print("\nALU counts are a statement-level proxy; trans and tx are exact.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Drizzle Lite - offline shader checker.

A shader pack cannot be rendered in a sandbox, but most of the ways it breaks
are visible without a GPU. This checks:

  1. every #include resolves, using the loader's rules ("/lib/x" is relative to
     shaders/, anything else to the including file)
  2. every option used in a preprocessor conditional exists in lib/settings.glsl
  3. every option is reachable in the shader menu (shaders.properties screen,
     and sliders= for the value options) and has a label in lang/en_us.lang
  4. no stale references to options that were deleted
  5. with glslangValidator on PATH (or --glslang <path>): every program is
     really compiled, once with all boolean options on and once with them off

Usage:  python3 tools/check_glsl.py [--glslang /path/to/glslangValidator]
"""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHADERS = os.path.join(ROOT, "pack", "shaders")

PREPROC_IF = re.compile(r"^\s*#(?:if|ifdef|ifndef|elif)\b(.*)$", re.M)
INCLUDE = re.compile(r'^\s*#include\s+"([^"]+)"', re.M)
DEFINE = re.compile(r"^\s*#define\s+([A-Za-z_][A-Za-z0-9_]*)(.*)$")
IDENT = re.compile(r"\b([A-Za-z_][A-Za-z0-9_]*)\b")
NON_OPTIONS = {"MC_VERSION", "GL_SPIRV", "IS_IRIS", "IRIS_VERSION", "defined"}
# "#ifndef X" on one line with "#define X" on the next is an include guard, not an
# option: lib/agx.glsl uses one because final.fsh and a future pass could both pull
# it in. Treated structurally rather than by name so it cannot mask a real typo -
# an option is never both the guard and the thing a program is compiled with.
GUARD = re.compile(r"^\s*#ifndef\s+([A-Za-z_]\w*)\s*$\n\s*#define\s+\1\s*$", re.M)

PROGRAMS = [
    ("gbuffers_skybasic", "vert"), ("gbuffers_skybasic", "frag"),
    ("gbuffers_skytextured", "vert"), ("gbuffers_skytextured", "frag"),
    ("gbuffers_terrain", "vert"), ("gbuffers_terrain", "frag"),
    ("gbuffers_water", "vert"), ("gbuffers_water", "frag"),
    ("gbuffers_textured", "vert"), ("gbuffers_textured", "frag"),
    ("gbuffers_clouds", "vert"), ("gbuffers_clouds", "frag"),
    ("gbuffers_weather", "vert"), ("gbuffers_weather", "frag"),
    ("final", "vert"), ("final", "frag"),
]

# Removed features must not linger anywhere in the code.
DEAD_OPTIONS = ["LENS_DROPS"]


def resolve(current_dir, spec):
    if spec.startswith("/"):
        return os.path.normpath(os.path.join(SHADERS, spec[1:]))
    return os.path.normpath(os.path.join(current_dir, spec))


def flatten(path, depth=0):
    """Inline #include the way Iris/OptiFine do."""
    if depth > 10:
        raise RuntimeError("include depth > 10 at %s" % path)
    src = open(path).read()

    def sub(m):
        target = resolve(os.path.dirname(path), m.group(1))
        if not os.path.exists(target):
            raise RuntimeError("missing include '%s' (from %s)"
                               % (m.group(1), os.path.basename(path)))
        return flatten(target, depth + 1)

    return INCLUDE.sub(sub, src)


def strip_comments(src):
    src = re.sub(r"/\*.*?\*/", " ", src, flags=re.S)
    return re.sub(r"//.*", "", src)   # "." never crosses a line, so this is per-line


def settings_options():
    """Bare '#define NAME' is a boolean, '#define NAME value //[..]' is a slider."""
    flags, sliders = [], []
    src = open(os.path.join(SHADERS, "lib", "settings.glsl")).read()
    for line in src.splitlines():
        m = DEFINE.match(line)
        if not m:
            continue
        name, rest = m.group(1), m.group(2)
        code = re.sub(r"//.*", "", rest).strip()
        if not code:
            flags.append(name)
        elif "[" in rest:
            sliders.append(name)
    return flags, sliders


def compile_with(glslang, source, stage, suffix):
    with tempfile.NamedTemporaryFile("w", suffix=suffix, delete=False) as fh:
        fh.write(source)
        tmp = fh.name
    try:
        # No -G / -V: parse and semantic-check the AST only. SPIR-V needs 130+,
        # and these programs are the legacy #version 120 dialect.
        p = subprocess.run([glslang, "-S", stage, tmp],
                           capture_output=True, text=True, timeout=180)
        if p.returncode != 0:
            return (p.stdout + p.stderr).replace(tmp, "<shader>").strip()
        return None
    except Exception as e:                                  # noqa: BLE001
        return "glslang could not run: %s" % e
    finally:
        os.unlink(tmp)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--glslang", default=shutil.which("glslangValidator") or shutil.which("glslang"))
    args = ap.parse_args()

    problems = []
    flags, sliders = settings_options()
    known = set(flags) | set(sliders)

    props = open(os.path.join(SHADERS, "shaders.properties")).read()
    lang = open(os.path.join(SHADERS, "lang", "en_us.lang")).read()

    on_screens = set()
    for line in re.findall(r"^\s*screen[.A-Za-z]*=(.*)$", props, re.M):
        on_screens.update(line.split())
    slider_lines = re.findall(r"^sliders=(.*)$", props, re.M)
    slider_list = slider_lines[0].split() if slider_lines else []

    for opt in flags + sliders:
        if opt not in on_screens:
            problems.append("%s: not reachable from any shaders.properties screen" % opt)
        if "option.%s=" % opt not in lang:
            problems.append("%s: no label in lang/en_us.lang" % opt)
    for opt in sliders:
        if opt not in slider_list:
            problems.append("%s: has a [..] value list but is missing from sliders=" % opt)

    compiled = 0
    for prog, stage in PROGRAMS:
        ext = ".vsh" if stage == "vert" else ".fsh"
        path = os.path.join(SHADERS, prog + ext)
        if not os.path.exists(path):
            problems.append("missing program file %s%s" % (prog, ext))
            continue
        try:
            src = flatten(path)
        except RuntimeError as e:
            problems.append(str(e))
            continue

        bare = strip_comments(src)
        guards = set(GUARD.findall(bare))

        for name in DEAD_OPTIONS:
            if name in bare:
                problems.append("%s%s still references deleted option %s" % (prog, ext, name))

        for cond in PREPROC_IF.findall(bare):
            for tok in IDENT.findall(cond):
                if tok in known or tok in NON_OPTIONS or tok in guards:
                    continue
                problems.append("%s%s: conditional on unknown option '%s'" % (prog, ext, tok))

        if args.glslang:
            for state in ("all_on", "all_off"):
                test = src
                if state == "all_off":
                    for opt in flags:
                        test = re.sub(r"^(\s*)#define\s+%s\b" % opt,
                                      r"\1// disabled: " + opt, test, flags=re.M)
                err = compile_with(args.glslang, test, stage,
                                   ".vert" if stage == "vert" else ".frag")
                compiled += 1
                if err:
                    problems.append("COMPILE FAILED %s%s [%s]:\n%s" % (prog, ext, state, err))

    if not args.glslang:
        print("NOTE  glslangValidator not found - structural checks only")
    if problems:
        print("\n\n".join(problems))
        print("\n%d problem(s)" % len(problems))
        return 1
    print("OK: %d programs, %d compiles, options: %s"
          % (len(PROGRAMS), compiled, ", ".join(flags + sliders)))
    return 0


if __name__ == "__main__":
    sys.exit(main())

# Drizzle Lite

A lightweight rain-focused shader pack for Minecraft Java (Iris / OptiFine), built
for weak GPUs - no shadow map, no SSAO, no SSR, no bloom, no volumetrics, no
composite passes. One forward pass per program plus a trivial final pass.

## Layout

```
pack/                  the shader pack itself; zipped verbatim into a release
  README.txt           in-game readme, ships inside the pack
  shaders/             programs, lib/, lang/, shaders.properties
Drizzle-Lite-vX.Y.zip  built packs - these are what goes into .minecraft/shaderpacks/
build.sh               checks the pack, then builds the zip
tools/check_glsl.py    offline validation (includes, options, menu, compiles)
tools/preview_aurora.py renders the End sky so the aurora can be tuned without the game
```

`pack/` is the source of truth. The committed zips are build output; do not edit
them, edit `pack/` and run `./build.sh <version>`.

## Working on it

```sh
./build.sh 1.1                      # -> Drizzle-Lite-v1.1.zip
python3 tools/check_glsl.py         # structural checks (+ compiles if glslang is found)
python3 tools/preview_aurora.py /tmp/sky   # PNGs of the End sky (needs numpy + pillow)
```

`check_glsl.py` compiles the programs with
[glslang](https://github.com/KhronosGroup/glslang) (`-S vert|frag`, no SPIR-V, since
these are legacy `#version 120` sources) with every boolean option both on and off.
Point it at a binary with `--glslang` / `GLSLANG=...`.

## Notes for contributors

- **No `shaders/worldN` folders on purpose.** A dimension folder replaces the whole
  program set (nothing is merged from the base folder), so it would mean shipping
  every program three times. The End is detected with a custom uniform instead:
  `uniform.float.endFlag = if(in(biome_category, CAT_THE_END), 1.0, 0.0)` in
  `shaders/shaders.properties`, read as `uniform float endFlag` in the shaders.
- Every new option needs three places: `pack/shaders/lib/settings.glsl`,
  `shaders.properties` (`screen.*` and, for value options, `sliders=`) and
  `lang/en_us.lang`. `check_glsl.py` fails the build if one is missing.
- Keep the hot paths honest: no `pow()` where a multiply will do, nothing
  per-pixel that can be moved to a vertex shader, and every effect that only runs
  while raining behind an early `if`.

## Releases

- `v1.0` - initial pack: forward lighting, rain, wet ground, puddles, ripples,
  lens raindrops.
- `v1.1` - animated auroras and a real sky/light for the End, lens raindrops
  removed, many more puddles, and a pile of small speed-ups.

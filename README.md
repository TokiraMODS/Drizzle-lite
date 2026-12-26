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
tools/check_glsl.py      offline validation (includes, options, menu, compiles)
tools/cost_audit.py      prices every program per pixel: trans / ALU / texture fetches
tools/verify_agx.py      the tone curve against its reference, as an image and as numbers
tools/verify_sky.py      moon phases and rainbow geometry, numerically
tools/verify_scene.py    option identities - what a switched-off effect must not do
tools/verify_dither.py   dither and gamma error budgets (+ previews/dither-compare.png)
tools/verify_wet.py      wet film, ring coverage, pool coverage (+ previews/wet-compare.png)
tools/preview_aurora.py  renders the End sky, so the aurora can be tuned without the game
tools/preview_godrays.py runs the final pass over a synthetic frame (clear / misty / rain)
previews/                committed output of those tools
```

`pack/` is the source of truth. The committed zips are build output; do not edit
them, edit `pack/` and run `./build.sh <version>`.

## Working on it

```sh
./build.sh 2.0                      # -> Drizzle-Lite-v2.0.zip
python3 tools/cost_audit.py         # per-pixel trans / ALU / fetch cost of every program
python3 tools/check_glsl.py         # structural checks (+ compiles if glslang is found)
python3 tools/verify_dither.py      # dither and gamma error budgets (+ previews/dither-compare.png)
python3 tools/verify_wet.py         # wet film, ring coverage, pool coverage (+ previews/wet-compare.png)
python3 tools/measure_wet.py        # the scratch measurements behind the wetness pass
python3 tools/preview_aurora.py /tmp/sky      # PNGs of the End sky (needs numpy + pillow)
python3 tools/preview_godrays.py /tmp/rays    # PNGs + blown-pixel stats for the godrays
```

`check_glsl.py` compiles the programs with
[glslang](https://github.com/KhronosGroup/glslang) (`-S vert|frag`, no SPIR-V, since
these are legacy `#version 120` sources) with every boolean option both on and off.
Point it at a binary with `--glslang` / `GLSLANG=...`.

## Notes for contributors

- **No `shaders/worldN` folders on purpose.** A dimension folder replaces the whole
  program set (nothing is merged from the base folder), so it would mean shipping
  every program three times. The End is detected in `endDetect()`
  (`pack/shaders/lib/common.glsl`) from two independent signals, OR-ed:
  1. `uniform.float.endFlag = if(in(biome_category, CAT_THE_END), 1.0, 0.0)` in
     `shaders/shaders.properties` (Iris expands `CAT_THE_END` from the environment
     defines before parsing the expression); and
  2. `shadowLightPosition` being the zero vector - both loaders document it as
     carrying the ender dragon flash in the End, and outside the End it is the sun
     or the moon, i.e. always unit length. `endFlash=true` is what makes Iris take
     that path.

  Signal 2 exists because a loader that cannot evaluate the custom uniform used to
  leave the End completely untouched.
- **The End's sky box does NOT come through `gbuffers_skybasic`.** Vanilla renders
  the End's skybox (`end_sky.png`, the purple field with the exit portal baked in) as
  textured geometry, which arrives at `gbuffers_skytextured`; `gbuffers_skybasic` only
  gets the stars and the void plane. Writing the End sky in one program and not the
  other is why an End sky can compile, run and still change nothing on screen. Both
  programs call the same `endVoidSky(wd, t)` on the same reconstructed ray.
- **The End sky is written on the signed view direction, and its filaments wind
  through `cos`/`sin`.** Feeding the winding angle straight into the noise looks
  identical in a still frame but tears along one meridian of the sky, because value
  noise is not periodic in phi. `tools/preview_aurora.py` renders an unwrapped dome
  and reports the left-vs-right column delta for exactly this reason.
- **The final pass is the only screen-space effect and it must stay uniform-
  branchable.** `final.fsh` projects the sun, and if it is night, raining or off
  screen the godray block never executes, so the pass degrades to one fetch.
- Every new option needs three places: `pack/shaders/lib/settings.glsl`,
  `shaders.properties` (`screen.*` and, for value options, `sliders=`) and
  `lang/en_us.lang`. `check_glsl.py` fails the build if one is missing.
- Keep the hot paths honest: no `pow()` where a multiply will do, nothing
  per-pixel that can be moved to a vertex shader, and every effect that only runs
  while raining behind an early `if`.

## Releases

- `v1.0` - initial pack: forward lighting, rain, wet ground, puddles, ripples,
  lens raindrops.
- `v2.1` - the rain release, measured the same way. The wet sheen had been the Fresnel of a
  *smooth* water interface and nothing else: 1.2% of the sky back at 2 m, 5.1% at 4 m, which
  is right for a mirror and wrong for wet stone. There is a film term now (a floor under the
  Fresnel plus a wide sun glitter), so the same pixel returns 14.3%. `upMask` began at
  N.y = 0.55, so vertical faces had no wetness at all in any weather; they get a third of a
  flat face's now. The rain ring field only ran inside puddles, covering 46% of the wet
  world - it runs wherever the surface is wet, two layers in standing water and one on a
  film, which is also what each of those surfaces can physically hold. Pools mirror the
  cloud field instead of a smooth gradient, because a pool that cannot show its own shape is
  a stain. Clear-day cost is unchanged to the statement (30 trans / 349 ALU per unconditional
  fragment); the worst case went up by 6 transcendentals and 64 ALU, which is what a raining
  frame costs and is paid for out of 2.0's savings. `tools/verify_wet.py` checks all of it and
  writes `previews/wet-compare.png`.
- `v2.0` - measured performance: a new `tools/cost_audit.py` expands the pack's own noise and
  colour functions and prices every program per pixel, and the numbers it produced were then
  removed. Per-frame constants (`skyColor`, `fogColor`) stopped being `pow()`-converted on
  every pixel; the albedo decode became a fitted `c*c*sqrt(sqrt(c))` curve at 0.67 of a code
  of error; faded wave bands stopped computing noise they cannot show; clouds dropped an
  octave nobody could resolve at the distance it was sampled. Worst-case transcendentals per
  fragment 124 to 98, clear-day ALU 413 to 349. Plus two quality changes paid for by that:
  an 8x8 ordered dither (48.4% of a night-sky gradient sits in single-code plateaus without
  it, 0.0% with it) and a night dome that loses its biome pigment as it loses its light.
  `bloom` was *not* cut to four taps - that was measured too, and it is a different effect
  rather than a cheaper one.
- `v1.5` - the first release driven by a player's own screenshot instead of by my previews,
  and it found four things that no preview could show: the rain-ripple field was aliasing
  into a moire net across the whole ocean (measured 1.0 px between extrema), the wave
  sample coordinate was *warped* by distance so every crest bent into a camera-centred arc,
  night clouds were the daytime colour scaled by 0.18 which is exactly sky level and so
  invisible, and god rays were gated on an absolute luma of 0.58 that nothing after sunset
  can reach. The fixes are shared rather than local: one resolution-aware detail cutoff in
  `lib/common.glsl` that is keyed on pixels instead of metres, a fixed-frequency octave
  pyramid in place of the warp, moonlit night cloud, and rays measured as a *contrast
  gradient* from whichever celestial body is up. See `pack/README.txt`.
- `v1.4` - Bliss's scene variation: a per-day atmosphere hash (cloud cover, air
  haze, sun temperature and night clarity driven from one dryness value so the weather
  coheres) plus morning mist and evening haze on the horizon. A hash per vertex and a
  mix per pixel - no pass, no tap. `DAY_VARIATION_STRENGTH 0` restores 1.3 exactly,
  which is now enforced by `tools/verify_scene.py` rather than asserted.
- `v1.3` - AgX-flavoured grading and the Purkinje night shift, the colour half of
  Bliss at three `log2` per pixel and no extra pass. Deliberately *not* literal AgX: run
  against this pack's already-tonemapped, already-encoded buffer, the real curve matches
  its reference beautifully and renders milky, because it expects scene-linear values.
  `docs/bliss-on-iris-xe.md` covers tuning Bliss itself.
- `v1.2` - rainbows on the antisolar point, geometry-lit moon phases, a second
  cloud layer, an eight-tap bloom in the existing final pass, and sunlight through
  leaves. All five are reimplementations of behaviour from Eclipse / SEUS Renewed,
  not ports: Eclipse is *"All rights reserved"* and SEUS ships no source, and the
  multi-pass half of their look (GTAO, SSR, bokeh, raymarched clouds) costs about
  fifteen full-res passes, which is the whole reason this pack exists.
- `v1.1` - a ring-of-gas End sky with its own lighting and haze, overworld night
  auroras, god rays and Bliss-style split-tone grading, lens raindrops removed,
  many more puddles, and a pile of small speed-ups.

- `tools/preview_water.py` - ports the `gbuffers_water.fsh` water branch onto a
  synthetic river and renders day / golden hour / storm / moonlight, so the surface
  can be judged as an image instead of as reasoning. Prints per-case statistics:
  mean, luma range, local structure at 5/15/45 px (the number that separates "sheet
  of glass" from moving water), slope distribution and Fresnel. `WATER_PITCH`,
  `WAVE_STRENGTH` and `WATER_REFLECT` come from the environment. Any constant that
  changes in the shader has to change here too.

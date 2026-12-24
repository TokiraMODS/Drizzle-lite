# Bliss on Intel Iris Xe

Everything here is about Bliss's own settings menu. It is not a fork, not a merge, and
nothing from Bliss's source is in this repository — the pack's `LICENSE.md` is one line,
`© 2020 Chocapic13. All rights reserved.`, which grants no redistribution. It stays
someone else's pack on your machine. This is just: which of its switches cost the most on
an integrated GPU, and what you lose by turning them off.

Option names and default values below were read from `X0nk/Bliss-Shader` (branch
`Stable`) — `shaders/lib/settings.glsl`, `shaders/shaders.properties`. The **frame rate
consequences are not measured**: there is no GPU here. They are the standard cost of each
technique, ordered so the top of each list buys more frames than the bottom. Take the
numbers as a search order, not a prediction.

## Why it is slow on an iGPU in the first place

Two structural things, both visible in the pack's own file list:

1. **Eighteen full-screen programs per frame.** `composite` through `composite13`, plus
   `deferred`, `deferred1`, `deferred2`, plus `final`. Each one reads and writes the whole
   screen. Drizzle Lite has one. Integrated GPUs are starved for memory bandwidth long
   before they run out of shader maths, so the cost of a pass is mostly the *reading and
   writing*, not what it computes — which is exactly the resource an iGPU shares with the
   CPU and with the game's own textures.
2. **It targets discrete cards.** Bliss's own README says: *"Apple Devices or Intel
   Integrated Graphics are low priority. USE IRIS FOR BEST RESULTS."* That is the author
   telling you where the tuning effort went. (Its "Iris" means the Iris shader-loader mod,
   not Intel Iris Xe silicon — the two share a name and nothing else.)

## The kill list

Work down it, checking frames after each line. Do not do all of it at once — you will
not know what you actually needed.

### Tier 1 — biggest frames, least visible on a laptop screen

| Setting (Bliss menu) | Default | Set to | What you give up |
|---|---|---|---|
| `Direct Light > Shadows` → **`shadowMapResolution`** | high | 1024 or 512 | Soft, slightly blurry shadow edges at distance. On a 1080p laptop, invisible beyond a few blocks. |
| `Direct Light > Shadows` → **`shadowDistance`** | 128 | 64 | Distant shadows. Nothing within render view of your feet changes. |
| `Shadows > Filtering` (`Filtering`) → **`SHADOW_FILTER_SAMPLE_COUNT`** | 13 | 5–7 | Noisier penumbrae in motion. |
| `Shadows > Filtering` (`Filtering`) → **`Variable_Penumbra_Shadows`** | on | off | Softer shadows far from the caster; this is per-fragment ray work, so it pays. |
| `Shadows` → **`SCREENSPACE_CONTACT_SHADOWS`** | on | off | Thin contact darkening under overhangs and small props. |
| `Resource Pack Support > Reflections` → **`Screen_Space_Reflections`** | on, `reflection_quality 30` | off | Reflections in wet stone, metal and water. This is a per-pixel march of up to 30 steps — the second biggest single item here after shadows. |
| `Water` → **`WATER_REFLECTIONS`**, **`Refraction`** | on | off | The mirror of the sky on water; refraction distortion through it. |

### Tier 2 — costs that scale with geometry, so render distance multiplies them

| Setting | Default | Set to | What you give up |
|---|---|---|---|
| **Render distance** (Sodium/vanilla, not Bliss) | 12+ | 6–8 | Nothing visually except the world ending sooner. On an iGPU this is the cheapest frame source there is, because the shadow pass redraws every visible entity within `shadowDistance`. |
| `Ambient Light > LPV` → **`LPV_ENABLED`**, **`LPV_SIZE` 7**, **`RAY_COUNT` 4**, **`STEPS` 8** | on | off, or `LPV_SIZE` 3–4 | Coloured light bleeding from torches and the sky into corners. Lovely, and voxel flood-fill work every frame. This is one of Bliss's signature features, so it is the first real loss on this list. |
| `Post Processing > DepthOfField` → **`DOF_QUALITY`**, `focal`, `fstop` | `-1` (auto) | off | Background blur. Almost nobody notices it gone on a laptop panel. |
| `Resource Pack Support > POM` → **`POM`**, `MAX_ITERATIONS 35` | on | off | Parallax depth on resource-pack textures with `heightmaps`. Requires a LabPBR pack to matter at all. |
| `Post Processing` → **`BLOOM_STRENGTH`** | 1.0 | 0.5 | Glow around the sun, lava, fire. |
| `Post Processing > GAMEPLAY_EFFECTS` → **`MOTION_AMOUNT`**, water-on-camera, damage effects | on | 0 | Screen-space blur on movement. Frequently turned off for PvP anyway. |

### Tier 3 — the sky

`World > Clouds`: **`VOLUMETRIC_CLOUDS`** is raymarched (`rayMarchSampleCount 2`,
`minRayMarchSteps 15`/`maxRayMarchSteps 15`, and a third layer at 2000 m). On an iGPU the
honest trade is:

- `CLOUDS_SHADOWS` / `VL_CLOUDS_SHADOWS` → **off** (a second raymarch, projected onto the
  ground),
- **`CloudLayer2`** → off (the 2000 m layer; it is nearly invisible at the horizon),
- **`CLOUDS_QUALITY`** and **`cloud_LevelOfDetail`** → down,
- `Fog` → **`VL_RENDER_RESOLUTION`** low, **`VL_SAMPLES`** 4.

Keeping `VOLUMETRIC_CLOUDS` on with those reduced is usually the last thing to give up,
because the clouds are a lot of what Bliss *is*.

### Leave alone — these are nearly free

`TONEMAP` (AgX), `Purkinje_strength`, `SATURATION`, the `COLOR_GRADING` shadow/mid/highlight
tints, `WAVY_PLANTS`, `Seasons`, `Daily_Weather`, and the whole `Sun_and_Moon_Colors`
screen. They are per-pixel arithmetic with no extra pass, which is the only kind of effect
an integrated GPU can afford. If you take nothing else from this file: **Bliss's look is
cheap, Bliss's geometry is expensive.** That is also why the colour half of it is portable
into Drizzle and the rest is not.

## What to expect

Not "Drizzle frames". Even stripped this far, Bliss still runs a shadow map and a dozen
passes, and that is a floor Drizzle does not have — Drizzle's entire lighting model avoids
them on purpose. What you can realistically reach is *playable*, and the settings above get
you most of the appearance.

To find out what any of it actually cost you, measure rather than guess: F3 for the frame
time, and Intel Graphics Software's in-game overlay (or MangoHud on Linux) for GPU time
versus frame time. If GPU time is at ceiling and frame time keeps rising, you are bandwidth
bound and removing passes helps more than removing maths.

## The other option

Drizzle Lite v1.3 ships the parts of the Bliss look that cost no extra pass — the AgX-flavoured
grade, the Purkinje night shift, rainbows, geometry-lit moon phases, a second cloud layer,
bloom in the existing final pass, and light through leaves. It will never look exactly like
Bliss, because it has no shadows. But it is the same *colour*, and it holds the frame rate
this whole exercise was about.

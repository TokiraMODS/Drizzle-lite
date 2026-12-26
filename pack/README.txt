DRIZZLE LITE - lightweight shader pack for Minecraft Java (Iris / OptiFine)
Version 2.1

INSTALL (Iris, recommended for Intel Iris Xe)
  1. Install Fabric + Iris (https://irisshaders.dev) for your Minecraft version.
  2. Put the ZIP (do NOT unzip it) into  .minecraft/shaderpacks/
  3. In game: Options > Video Settings > Shader Packs > select "Drizzle-Lite".

WHAT'S IN IT
  - Forward lighting with warm sunsets, cool moonlight, coloured block light
  - Soft ACES tone mapping, light saturation + vignette
  - Gradient sky with a wide sun glow, twinkling stars, fog that thickens in rain
  - God rays from the sun by day and the moon by night (no shadow map, no
    extra passes)
  - THE END: a tilted ring of luminous gas wrapped around the sky, spiral
    filaments, jets along its axis, nebula and its own light (see "End sky" below)
  - AURORAS: green to violet curtains across a clear overworld night sky
  - Clouds: wind-driven, broken-up edges, lit by the sun with a warm lining by
    day and by the moon at night
  - Water: four wave bands, sky + cloud reflection, subsurface glow, sun
    glitter, caustic web in the shallows, teal absorption with distance
  - Waving grass / flowers / crops / leaves (stronger wind in rain)
  - RAIN: slanted thin streaks, overcast lighting, rain mist, darker clouds
  - Wet blocks (dry slowly after rain), lots of reflective puddles
  - Raindrop ripples on puddles and water

WHAT CHANGED IN 2.1
  The rain release. 2.0 made the pack cheaper; this spends part of that on the complaint
  that survived the screenshots: the world did not look wet. Measured again, because
  "puddles look scarce" is a claim about an image and therefore checkable.

  WHY THE GROUND LOOKED DRY. The wet sheen was the Fresnel term of a *smooth* water
  interface and nothing else: through the shader's own curve, a wet pixel 2 m from the eye
  returned 1.2% of the sky, 4 m returned 5.1%. That number is right for a mirror-flat
  surface and wrong for wet stone, whose film fills the pores and tilts a hundred ways per
  pixel, so it returns a *blurred* image of the sky - the same energy spread over a wide
  lobe rather than concentrated in the mirror direction. There is now a floor under the
  Fresnel (0.11 at full wetness) and a sixteenth-power sun glitter across the whole film,
  not just the pools. A wet pixel at 2 m gives back 14.3% of the sky; a pool there gives
  22%, so pools still read as pools. previews/wet-compare.png has both.

  THERE WAS NO FILM AT ALL ON VERTICAL FACES. upMask starts at N.y = 0.55, so every wall,
  cliff face and block side stayed exactly as dry in a downpour as at noon. They get a
  third of a flat face's wetness now (damp = 0.34 + 0.66 * upMask), which is the term that
  darkens, sheens and rings them - and it is the difference between a build looking like a
  build in the rain and looking like a build with a grey filter over it.

  RINGS LANDED ON 46% OF THE WET WORLD. The ring field only ran where a puddle existed, so
  most wet ground showed no sign of rain hitting it. It now runs wherever the surface is
  wet: two layers where there is standing water, one where there is only a film. That is
  not merely a saving (the second layer is another exp and sin, and the field went from
  half the world to all of it) - a film stretched over stone cannot hold a small ring the
  way a pool can, so damp ground shows fewer, wider rings, which is what it does.

  POOLS MIRROR THE CLOUDS. A pool reflecting a smooth vertical gradient is a black hole:
  twenty degrees of facet tilt moves the colour by a percent, so the pool has no way to
  show its own shape and reads as a stain. Pools get the same cloud field the sea mirror
  grows - same wind, same projection - from one noise tap instead of the water shader's
  two, and only where there is a pool with sky above it to see. Multiplicative, so it stays
  dark at night and warm at dusk, like everything else that mirrors the sky.

  ALSO. Pool threshold 0.72 -> 0.69 with a wider edge ramp: at the default PUDDLE_AMOUNT
  1.45, flat stone is 51.6% under water rather than 48.3%, and 30.7% of a walk across the
  field lands in the soft edge instead of the 1.6% a decal line gives you. The 35% penalty
  on biome-tinted blocks is 22%, because a swamp floor is nearly all tinted grass. Ring
  flash is bounded by the Fresnel, so a ring crest cannot come out brighter than the sky
  it mirrors (that was 1.7x at p99.9; it is 0.12x). Rain on open water is stronger:
  amplitude up by a third, denser drops, the fine skin roughens, and foam rides the ring
  fronts. The moon's glitter on a wet street is boosted 2.4x, keyed on the *colour* of the
  light rather than its strength, because rain dims the sun by a factor of twelve and must
  not be read as night.

  COST: identical on a clear day, deliberately. 30 transcendentals and 349 ALU per
  unconditional fragment before and after - every line of this sits behind wet > 0.01 or
  rainStrength > 0.05. Worst case rose 98 -> 104 trans and 1074 -> 1138 ALU, which is the
  price of a raining frame, paid out of the 26 transcendentals 2.0 took back. rippleNormal
  was split into rippleLayer so a single layer of the field can be bought on its own.

  tools/verify_wet.py is new, and build.sh runs it when numpy is present: it re-derives the
  film term at the angles a standing player looks at the ground, prices a ring crest against
  the sky it mirrors, checks PUDDLE_AMOUNT is still monotone and the pool edge still graded,
  confirms the ripple refactor left the field bit-identical (max delta 0.00e+00), and writes
  the preview above.

  A CORRECTION TO THE 2.0 ENTRY. Its "unconditional" figures (42 -> 35 trans, 494 -> 415
  ALU) were measured with a brace-nesting bug in the audit that counted some branch bodies
  as unconditional code. The tool now strips blocks to a fixed point and the real figures
  are the ones above. The worst-case numbers were never affected.
WHAT CHANGED IN 2.0
  A performance release, measured. tools/cost_audit.py is new: it expands this pack's own
  functions (vnoise into its four hash12, loops by trip count, a pow() on a vec3 as three
  powers), then reports per pixel for all 16 programs how many transcendentals, how much
  ALU and how many texture fetches a pixel costs - both the worst case (everything behind
  an `if` included) and the unconditional path (what a plain clear-day pixel pays). Two
  tiers for the instruction classes, because on Intel sqrt() is one fast op and pow() is a
  log2/exp2 pair at quarter rate; counting them alike once told me that a sqrt-based gamma
  was *more* expensive than the pow it replaced, which is the opposite of the truth.

  Worst-case transcendentals per fragment, 1.5 -> 2.0:  124 -> 98   (-21%)
  Worst-case ALU per fragment:                          1126 -> 1074  (-5%)
  Unconditional (clear day) ALU:                         413 -> 349  (-15%)
  Unconditional (clear day) transcendentals:              31 -> 30   (-3%)
     water    48 -> 32 trans worst,   87 -> 66 alu unconditional
     terrain  19 -> 12 trans worst
     clouds    1 -> 0 trans,   177 -> 125 alu/pixel
     night sky 21 -> 20 trans, 256 -> 246 alu
  Read those two columns apart, they mean different weather. The unconditional path is a
  clear day with nothing raining: it barely moved in transcendental count, because almost
  everything removed in 2.0 was behind a gate that a clear day never enters. The worst
  column is what a pixel costs when the effect does run - a wet slope, a lake surface, a
  night sky - and that is where the 21% went.

  THE BIG ONE: the pack was converting per-frame constants on every single pixel.
  skyColor and fogColor are uniforms - identical for the whole frame - and toLinear() is a
  pow(vec3, 2.2), i.e. three quarter-rate powers. The water shader called it four times per
  water pixel (two sites, two colours each) and the wet terrain path twice more, every wet
  block pixel in the world paying twelve transcendentals to derive a number that never
  changes. They are now converted once per vertex and interpolated as varyings. Bit
  identical output; nothing to tune; it was the largest cut in the release.

  THE SECOND: pow(c, 2.2) for the albedo decode is now c*c*sqrt(sqrt(c))*(1.0678 - 0.0693c)
  - a fitted curve, measured against the real one at a worst case of 0.67 of an eight-bit
  code over the whole range, which is not something anyone can see. The same fit was tried
  for the *encode* direction (x^(1/2.2)) and came out at 2.85 codes, so finish() still uses
  pow(). That rejection is asserted by tools/verify_dither.py now, so nobody puts the
  cheaper-looking version back in without the number arguing against it.

  THE THIRD: bands that were being computed for nothing.
  - Clouds: two octaves for the density and one for the sunward neighbour sample, since a
    sample taken nine metres away cannot resolve the octave it was comparing against. Two
    separate functions rather than a parameter, because a branch on an argument is exactly
    what a driver is free to predicate both sides of. The one pow() in the file became four
    multiplies. 177 -> 125 ALU per cloud pixel.
  - Water: the two irregularity noise taps only exist to break up the chop and cap bands,
    so they are only computed where those bands are still in resolution - previously eight
    hash lookups per pixel on open ocean where they could not be seen. Caustics are skipped
    outright once faded or where the bed is not visible. The fine band is two cosines
    instead of four.
  - Night sky: two of the four aurora taps were vnoise() with a near-constant second
    coordinate - a two-dimensional lookup doing a one-dimensional job. New vnoise1().
  - Puddles: the coarse octave runs first, and the fine one only where it can still cross
    the threshold. 16% of fully soaked pixels and 47% of lightly damp ones now skip four
    hash lookups.

  FIXED along the way: the 1.5 caustic fade inverted its own term. Scaling the sum of the
  two cosines toward zero as the distance grows drives cv to *one*, because the web is
  defined as the zero set of that sum - so fading the caustics out faded them fully IN, and
  painted a flat teal sheet on open water between about 20 and 55 m in a low view. The fade
  now lands on the result. Caught by reading the maths, not by running it.

  TWO QUALITY CHANGES, both cheap enough to afford.
  - An 8x8 ordered dither at the very end of the final pass. A night sky gradient of the
    shape this pack outputs has 48.4% of its pixels sitting inside a 5x5 block of one
    identical code - that is what banding is, and the 1.5 screenshot was full of it. With
    the dither that is 0.0%, while the worst error in an 8x8 local mean is 0.065 of a code:
    the ramp survives, only the contour lines turn into grain. Amplitude is exactly one
    code because the measurement picked it (0.8 leaves 3.7% plateaus, 1.5 buys nothing and
    reads as noise), and the +0.5 centring is load-bearing - without it the mean threshold
    is 0.492 and every surface in the game gets quietly darker. No texture read: the
    threshold comes from the pixel's own coordinates. previews/dither-compare.png.
  - The night dome stopped being a dark day dome. A biome's fog colour is a daytime
    pigment: vanilla hands it over faded, but a swamp's green still owns the sky at
    midnight, which is why the sky in that screenshot glowed like a lit room through a
    green bulb. The gradient now keeps the luminance the game chose and takes the chroma
    out of it toward blue-black as the sun goes down, and an overcast night sky is brighter
    than a clear one, because the base of the cloud layer throws the moon back down. Both
    multiplicative: a sky that is black stays black.

  WHAT WAS NOT DONE, AND WHY. Bloom's eight full-screen taps are the next item on the list.
  Fitting them down to four was measured against the current kernel on a synthetic frame
  with emissive blobs, and the best four-tap candidate was off by 14.7/255 on average and
  483/255 at the p99 near the bright cores - a different bloom, not a cheaper one. So it
  stays eight taps and stays a switch. Same reasoning for the sRGB encode above.

  Unchanged: no shadow map, no depth read, no composite pass, no extra render target, and
  no new option to configure. 27 files, 64K.
WHAT CHANGED IN 1.5
  First release fixed against a real in-world screenshot instead of against my own
  renders, and it found four bugs that every preview of mine had been hiding.

  FIXED: the sea was a wire mesh. The rain-ripple field is a sin() with a 14 cm period
  inside a 13 cm envelope, and nothing about it was fading with distance - swell, chop
  and caps all faded, this one band did not. Past about 20 m the projected period falls
  below one pixel, and a sine that undersamples does not blur, it aliases: the whole
  ocean turned into a net of moire rings out to the horizon. Measured on the screenshot:
  1.0 px median spacing between extrema across the water, peak-peak 0.34-0.49.
  The cutoff is now in PIXELS rather than in metres, from lib/common.glsl's new
  detailVisibility(): a band survives while its period spans at least ~3-12 pixels,
  given the distance, how obliquely the eye meets the surface, the window height and
  the vertical field of view. So it is correct at 720p and 4K, at any render distance,
  any FOV, and at a reduced render scale - which a distance-based fade cannot be.

  FIXED: camera-centred contour rings on the water. The wave field used to sample its
  coordinate stretched by a distance-dependent factor - finer detail near the eye,
  coarser far away. That reads as a sensible LOD but it is not one: a sum of cosines is
  not phase-continuous under a spatially varying warp, so every crest bends into an arc
  around the camera and the rings slide as the player moves. That is the other half of
  the mesh in the screenshot. The bands now each keep ONE fixed world period and are
  dropped by pixel size instead of warped, and a fourth band (~0.85 m) was added to keep
  the near shore from reading as polished glass, which was the thing the warp was
  invented to fix. Caustics and the glitter breakup were re-tuned to the un-warped
  coordinate so their apparent scale at your feet is unchanged.
  Cost: four smoothsteps per water pixel (~20 ALU), no taps, no buffers, no passes.

  FIXED: no clouds at night. The cloud layer's night lighting was the daytime colour
  scaled by 0.18 - and the clear night sky in this pack sits around 0.02-0.08, so the
  layer landed exactly at sky level and read as nothing. Night cloud is now lit by the
  moon: it sits slightly above the sky, it is blue-white instead of warm-grey, it is
  brightest where it is thickest, and it brightens toward the moon so the layer is
  anchored to something instead of floating. A new moon still shows a faint layer; a
  moonless horizon does not. (Reminder: the layer is drawn by the cloud pass, so it
  needs Minecraft's Clouds setting on - Fast is enough. A shader pack cannot draw the
  vanilla cloud plate if the game never issues that draw call.)

  FIXED: no god rays except at clear noon. Rays were gated on the sun being up and on
  the pixel being brighter than an absolute luma of 0.58, so a night frame, a rainy frame,
  or any frame with a dim moon could not produce a single ray. Now:
  - The source is whichever body is actually up. Moonlight through trees is the most
    dramatic shaft in a night scene, and the pack was refusing to draw it.
  - The ray signal is the *gradient along the march line* instead of a brightness level,
    measured as a fraction of the source's own tap. That is the only formulation that can
    serve both a sun (luma ~1.0 against a sky of 0.8) and a moon (luma ~0.4 against a sky
    of 0.03): the amount that has to change by differs twenty-fold between the two, so any
    fixed threshold was bound to work for one and be dead for the other. A flat bright
    hazy sky now contributes exactly nothing, which is also what stopped the wash.
  - The shaft profile is cubed. The old fan never dropped below ~0.19 of its own peak, so
    the dark half of every shaft was nearly as bright as the lit half and the result read
    as a haze laid over the sky rather than as beams. One multiply, and they are beams.
  - Rain damps the rays instead of deleting them, and night rays are cool white at
    compensating strength (the grade's toe crushes a 0.05 brightening on a 0.03 sky).
  - If the body is hidden by a hill, the source tap is dark and there are no rays - rays
    from nothing was the other way this could have failed, and it is checked.
  Cost: five taps on a frame with a body in frame, one on a frame without. Still no
  composite pass, no shadow map and no depth read.
  tools/preview_godrays.py was updated with it and given night cases plus an OLD_RAY=1
  switch that runs the previous algorithm on the same synthetic frames, so the change is a
  measurement and not an anecdote: coverage of visible shafts went from 19.4%/4.6% strong
  and 0.0% blown (clear day) to 37.1%/11.7%/0.1%, and from *nothing at all* to
  15.3%/1.2%/0.0% on a full-moon night. Renders are in previews/godrays_*.png.

  Also: the tooling that ships this pack is now part of the pack's own guarantees -
  tools/check_glsl.py compiles all 16 programs twice, once with every option on and
  once with every option off, so a feature cannot ship broken in the state most people
  will run it in.

WHAT CHANGED IN 1.4
  SCENE VARIATION - the Bliss habit of a different day, for a hash per vertex.
  - DAILY ATMOSPHERE (Rain > Daily Atmosphere): one value hashed from the day number
    drives cloud cover, air haze, sun temperature and night clarity TOGETHER, so a
    damp day is cloudier AND hazier AND worse for stars, the way weather actually
    coheres. Rolling those four independently gives you a day that is simultaneously
    the cloudiest and the clearest, which reads as a bug rather than as weather.
    It changes the lighting the pack already does rather than adding any: fog density,
    cloud density, star and aurora strength, and the sun's colour.
    An overcast day now behaves like rain without the wet ground - direct sun softens
    to about 78%, the ambient lifts and flattens toward grey, using the same branch as
    the overcast-rain path so the two agree. Costs nothing per pixel beyond the mix.
  - MORNING MIST & EVENING HAZE (Rain > Morning Mist & Evening Haze): a veil that
    pools in the first hour after sunrise and again before sunset, strongest at
    distance and barely there at your feet, cool and pale in the morning, amber in the
    evening. Clear by noon, independent of rain, and expressed as a weight on the
    scene's own fog colour - never an absolute colour, because an absolute veil glows
    at night.
  Both default on, both fully reversible: DAY_VARIATION_STRENGTH 0 and MIST_STRENGTH 0
  return the pack to exactly its 1.3 appearance. That is a promise, not a vibe - the
  first version's haze and clarity ranges straddled 1.11 and 0.92, so switching the
  feature OFF still left the world 11% foggier and every night dimmer than 1.3. Fixed,
  and tools/verify_scene.py now refuses to pass if any range stops straddling 1.0.
  tools/verify_scene.py also checks what cannot be seen in a single frame: that the day
  hash produces 64 distinct values across 64 days rather than a degenerate ramp, that
  fog stays monotone with distance on both a dry and a damp day, that damp is foggier
  than dry by a visible margin at 120 m (+0.062), that the mist windows never overlap,
  that the veil is exactly 0 at noon, and that direct light cannot go negative.
  Renders the same landscape across six days at three times of day in
  previews/scene-days.png.
  NOT done, on purpose: per-biome atmosphere (Bliss's PER_BIOME_ENVIRONMENT, swamp and
  jungle fog). It needs biome_category values that current Minecraft versions may no
  longer report, and this pack has already been bitten by shipping a gate that never
  fires. It goes in when the category list is verified, not before.

WHAT CHANGED IN 1.3
  THE COLOUR, NOT THE GEOMETRY. Bliss's own settings file opens on
  "#define TONE_MAP ToneMap_AgX_minimal": what makes Bliss read as Bliss, before any
  of its lighting, is AgX - a filmic response where a hot colour rolls into its own hue
  instead of clipping to white. That curve is not proprietary (AgX is published by Troy
  Sobotka / Stephen Fitzpatrick; the matrices here are from Google Filament, Apache-2.0),
  and it is pure per-pixel arithmetic, which makes it one of the few parts of Bliss an
  integrated GPU can actually afford. Added:
  - TONE_MAP (Look & Color > Tone Response): Off keeps Drizzle's curve; AgX is the
    anchored grade; AgX Punchy adds contrast and chroma on top. Costs three log2, one 3x3
    matrix and one fitted polynomial per pixel. No pow, no sqrt, no extra tap.
    What it visibly does, measured against AgX: a lava pixel (1.00, 0.35, 0.05) comes out
    (1.00, 0.46, 0.30) instead of the old (1.00, 0.32, 0.01) - the suppressed channels
    rise, so the core goes white-hot orange rather than deepening into red. Greys stay
    within 0.025 of where they were, and the curve is forced monotone.
  - PURKINJE (Look & Color > Purkinje Shift): Bliss ships it on, and it is most of why a
    Bliss night reads blue-green rather than merely dark. Blues advance and reds recede as
    a pixel gets dark, weighted so the sun, lava and torchlight keep their colour, and
    gated on the sun actually being down - it is nowhere at noon.
  One thing this deliberately is NOT: literal AgX. The first version did the textbook
  thing - pow() the framebuffer back to linear, run the real AgX, pow() it back - and it
  matched the reference to a mean 0.0156, and the render was still wrong: milky, washed
  out, mid-grey lifted from 0.5 to 0.75. AgX expects scene-linear values with headroom
  above 1.0; this pack's gbuffer programs already tonemap and gamma-encode before the final
  pass sees them, so a second filmic curve just lifts everything twice. What is shipped
  instead keeps the part of AgX that no neutral curve can imitate - the inset matrix, which
  mixes channels in the linear domain - and anchors the neutral response to this pipeline.
  Verified against AgX warped so its own greys become the identity (tools/verify_agx.py,
  which parses the coefficients out of lib/agx.glsl so the check cannot drift from the
  shader): mean 0.036 over 30k colours, worst 0.145. The residual sits on saturated blues -
  sky and water come out a shade less vivid than the reference; Saturation recovers it.
  - docs/bliss-on-iris-xe.md: how to make Bliss itself survivable on Intel graphics, from
    its own option names and defaults. Not a port and not a fork - Bliss is "© 2020
    Chocapic13. All rights reserved." and nothing of it is in this repository.

WHAT CHANGED IN 1.2
  Five looks that belong to the heavier packs (Eclipse / SEUS Renewed) rebuilt at
  Drizzle's frame budget - no shadow map, no composite passes, and every one of
  them behind its own toggle. They cannot be taken from those packs: Eclipse ships
  "© 2020 Chocapic13. All rights reserved." and SEUS Renewed has no source in its
  ZIP at all, so what is implemented here is the behaviour, from scratch, at the
  cost Drizzle can actually pay. What that costs in look: their depth comes from
  ~15 full-resolution passes (GTAO, SSR, bokeh, volumetric clouds), and the parts
  that need a buffer or a depth read are not here. What is:
  - RAINBOWS: an arc on the antisolar point while it rains, red outer, with a
    faint reversed secondary outside it. Zero texture taps - it is three band
    tests against the angle between the pixel and the antisolar direction, and it
    is switched off entirely unless it is raining and the sun is under ~42 deg.
    Checked offline: red peaks at 42.6 deg from the antisolar point, blue at 40.6.
  - MOON PHASES: the moon is lit by the sun instead of by whichever of nine
    pre-drawn frames the game picks. The disc is treated as a spherical cap, so
    the terminator is round at any resolution, needs no aspect ratio, and tilts
    with the season. Earthshine keeps the night limb faintly visible. Craters and
    surface detail are two noise taps on the few hundred pixels the moon covers.
    Verified against analytic illumination (max error 0.037) - which also caught a
    ring of fire around a new moon in the first version.
  - HIGH CLOUD LAYER (CIRRUS): a thin streaky layer above the main one, sheared
    the other way so the two never read as the same noise at two scales, lit the
    way thin gas is lit - almost all of it catches the sun. Two noise taps, on
    cloud pixels only.
  - BLOOM: the sun, lava and fire bleed into their surroundings. Eight taps of the
    finished image in the final pass this pack already had - two rings so the
    footprint is round rather than a box of ghosts - screened in rather than added,
    so it cannot push an already-bright pixel past white. No extra pass, no extra
    buffer, but it is the most expensive toggle in the pack; turn it off first if
    you need the frames.
  - LEAF TRANSLUCENCY: a canopy lit from behind glows instead of going black. This
    is the SEUS look people notice without being able to name - leaves are thin,
    light enters the far face and leaves the near one, and a flat diffuse model
    draws exactly that moment as a silhouette. No taps; it peaks on faces the sun
    mask has already put in shadow, looking towards the sun.
  - New toggles: Sky > Rainbows, Sky > High Cloud Layer, Sky > Moon Phases (with a
    disc-size slider, since the shader is never told how big the moon quad is),
    Look & Color > Bloom (+ strength slider), Look & Color > Leaf Translucency.
  - The End is untouched by any of this and keeps its own sky.

WHAT CHANGED IN 1.1
  - GOD RAYS: crepuscular sun rays fanning from the sun, with warm highlights and
    cool shadows in the grade. Still no shadow map and no composite pass - the
    rays march 4 taps back towards the sun through the finished image, and the
    whole block sits behind uniform branches, so at night, in rain, or with the
    sun off screen it costs nothing. Toggle: Look & Color > God Rays.
  - AURORAS (overworld): the green -> teal -> violet curtains now belong to a
    clear overworld night sky, which is where they read best.
  - CLOUDS rewritten: the vanilla layer is a flat alpha plate. It is now used as a
    mask and the weather is grown out of it - three octaves that actually drift with
    the wind, edges that fade instead of ending on a quad boundary, shading from how
    much gas sits between a point and the sun, a warm lining near the sun, night
    darkening and a proper fade into the haze. One texture fetch, three extra noise
    taps, only on cloud pixels. Toggle: Volumetric Clouds.
  - WATER rewritten. What was wrong with it: one wave scale that faded to perfectly
    smooth past 24 m, and a Fresnel curve that sat above 0.9 for every angle a river
    is ever looked at - so the body, the bed and the caustics were all multiplied
    away and the result was a grey mirror with a sheet-of-glass tilt of about two
    degrees. It now has:
      * three wave bands (swell ~25-50 m, chop ~2.5-10 m, cap ~0.5-2 m) whose
        frequency is stretched near the eye, so close ripples are actually
        resolvable instead of being one soft blob across sixty pixels;
      * the clouds mirrored in the water, sampled along the reflection ray from the
        same field the cloud pass grows (this is what gives the mirror enough
        contrast for a facet tilt to read at all);
      * a Fresnel that leaves a third of the pixel to the body, so depth, the bed
        and the caustic web survive;
      * sun glitter on a wide lobe, so the water is still lit when the sun's mirror
        line is off screen (which is most of the time), plus a hot core up close;
      * crest foam, teal absorption, and the dusk warm tint gated on the light
        actually being warm - the moon used to turn night water brown.
    New slider: Water > Reflection Strength.
  - New End sky: its own thing, not an aurora. A wide ring of gas tilted across the
    whole sky - amber on the side that catches the light, ionised cyan on the other,
    fraying into violet - wound with logarithmic spiral filaments that crawl along
    it, a dust lane across it, two faint jets along its axis and a dark enclosed
    disc, so it reads as an object in space rather than a stripe on the sky. Behind
    it, a nebula so no part of the void is flat. Plus an End haze instead of dead
    black fog, End-specific light, and water that reflects the ring.
      * The ring is built from the world-space view direction and the filaments wind
        through cos/sin, so the pattern closes on itself: no tear anywhere on the
        sphere, and it stays pinned in the sky while you turn.
      * The End has no sun and the loaders send shadowLightPosition = 0 there, so
        the old shader was normalising a zero vector. End lighting was broken,
        not just ugly. It now uses cool starlight from the ring's bright side.
      * Dimension detection stacks two signals (see lib/common.glsl): the
        endFlag custom uniform, and shadowLightPosition being the zero vector -
        both loaders document it as carrying the ender dragon flash in the End,
        and it can never be zero outside it. Either one alone is enough, so the
        End works even on a loader that cannot evaluate custom uniforms, and the
        overworld can never accidentally trigger it.
      * The sky is evaluated on the signed view direction, because much of what the
        game draws as "sky" in the End is the void plane below the horizon. A ring
        tilted across the sphere shows up there too, which a horizon band could not.
      * The sky the player actually sees in the End is vanilla's skybox, and that
        geometry comes through gbuffers_skytextured, not gbuffers_skybasic - so the
        End sky is implemented in both, on the same ray, and they agree.
      * No shaders/world1 folder: a dimension folder replaces the whole program
        set, so it would mean shipping every program twice more.
  - REMOVED: raindrops on the camera lens. They were the most expensive per
    pixel code in the pack; the final pass is now a texture fetch plus the rays.
  - Many more puddles: grass and biome-tinted ground now collect water (it used
    to be excluded completely, which is why puddles were rare), the threshold is
    lower, and there is a Puddle Amount slider (default 1.45) to push it
    further. Puddles have a darker centre and a soft edge now.
  - Warm/cool split toning, slightly open blacks, and a tighter sun glow in the sky.
  - Faster: sky vectors normalised per vertex instead of per pixel, toLinear()
    of the sky/fog colours hoisted out of the dry terrain path (6 pow() per
    pixel, only needed while wet), specular lobes by repeated squaring instead
    of pow(), shared length()/normalize() of the view vector, sqrt() instead of
    pow(x, 0.5), the dimension gate computed once per vertex instead of per
    pixel.
  - More plants sway: dripleaves, pitcher plants, torchflowers, dry grass,
    seagrass/kelp, End chorus, pale oak leaves.

TIPS FOR INTEL IRIS XE
  - Use dual-channel RAM if you can (biggest iGPU win)
  - Render distance 8-10, Graphics: Fast, Clouds: Fast (or Fancy).
    Clouds: OFF does turn the cloud pass off, and with it every cloud this
    pack draws - the layer, its night lighting, and the weather deck.
  - If you still need more FPS, the final pass is where the bandwidth is, and in
    this order: Bloom first (it is eight full-screen texture reads per pixel, the
    most expensive single thing in the pack), then God Rays (five reads, and only
    on frames with the sun or moon in view), then Puddles and Night Auroras, then
    the render distance. Water and clouds cost per-pixel maths rather than reads,
    so they help less per pixel given up than they used to.

Shader options live in the Iris shader menu: Rain & Weather / Sky & End (Ring
Intensity, Night Auroras, Aurora Strength) / Look & Color.

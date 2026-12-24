DRIZZLE LITE - lightweight shader pack for Minecraft Java (Iris / OptiFine)
Version 1.4

INSTALL (Iris, recommended for Intel Iris Xe)
  1. Install Fabric + Iris (https://irisshaders.dev) for your Minecraft version.
  2. Put the ZIP (do NOT unzip it) into  .minecraft/shaderpacks/
  3. In game: Options > Video Settings > Shader Packs > select "Drizzle-Lite".

WHAT'S IN IT
  - Forward lighting with warm sunsets, cool moonlight, coloured block light
  - Soft ACES tone mapping, light saturation + vignette
  - Gradient sky with a wide sun glow, twinkling stars, fog that thickens in rain
  - God rays from the sun (no shadow map, no extra passes)
  - THE END: a tilted ring of luminous gas wrapped around the sky, spiral
    filaments, jets along its axis, nebula and its own light (see "End sky" below)
  - AURORAS: green to violet curtains across a clear overworld night sky
  - Clouds: wind-driven, broken-up edges, lit against the sun with a warm lining
  - Water: three wave bands, sky + cloud reflection, subsurface glow, sun
    glitter, caustic web in the shallows, teal absorption with distance
  - Waving grass / flowers / crops / leaves (stronger wind in rain)
  - RAIN: slanted thin streaks, overcast lighting, rain mist, darker clouds
  - Wet blocks (dry slowly after rain), lots of reflective puddles
  - Raindrop ripples on puddles and water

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
  - Render distance 8-10, Graphics: Fast, Clouds: Fast
  - If you still need more FPS: turn off God Rays first (it is the only part of
    the final pass that samples more than once), then Puddles and Night Auroras,
    then lower the render distance.

Shader options live in the Iris shader menu: Rain & Weather / Sky & End (Ring
Intensity, Night Auroras, Aurora Strength) / Look & Color.

DRIZZLE LITE - lightweight shader pack for Minecraft Java (Iris / OptiFine)
Version 1.1

INSTALL (Iris, recommended for Intel Iris Xe)
  1. Install Fabric + Iris (https://irisshaders.dev) for your Minecraft version.
  2. Put the ZIP (do NOT unzip it) into  .minecraft/shaderpacks/
  3. In game: Options > Video Settings > Shader Packs > select "Drizzle-Lite".

WHAT'S IN IT
  - Forward lighting with warm sunsets, cool moonlight, coloured block light
  - Soft ACES tone mapping, light saturation + vignette
  - Gradient sky with a wide sun glow, twinkling stars, fog that thickens in rain
  - God rays from the sun (no shadow map, no extra passes)
  - THE END: dark indigo void, nebula, animated aurora curtains and its own
    cool light (see "End sky" below)
  - Waving grass / flowers / crops / leaves (stronger wind in rain)
  - Water: animated waves, sky reflections, sun glint
  - RAIN: slanted thin streaks, overcast lighting, rain mist, darker clouds
  - Wet blocks (dry slowly after rain), lots of reflective puddles
  - Raindrop ripples on puddles and water

WHAT CHANGED IN 1.1
  - GOD RAYS: crepuscular sun rays fanning from the sun, with warm highlights and
    cool shadows in the grade. Still no shadow map and no composite pass - the
    rays march 4 taps back towards the sun through the finished image, and the
    whole block sits behind uniform branches, so at night, in rain, or with the
    sun off screen it costs nothing. Toggle: Look & Color > God Rays.
  - New End sky: animated auroras (curtains that drift, shear and glow onto the
    horizon), a nebula, an End void haze instead of dead black fog, and
    End-specific lighting.
      * The End has no sun and the loaders send shadowLightPosition = 0 there, so
        the old shader was normalising a zero vector. End lighting was broken,
        not just ugly. It now uses cool starlight + aurora green.
      * Dimension detection stacks two signals (see lib/common.glsl): the
        endFlag custom uniform, and shadowLightPosition being the zero vector -
        both loaders document it as carrying the ender dragon flash in the End,
        and it can never be zero outside it. Either one alone is enough, so the
        End works even on a loader that cannot evaluate custom uniforms, and the
        overworld can never accidentally trigger it.
      * The curtains also work on downward rays, because most of what the game
        draws as "sky" in the End is the void plane below the horizon.
      * No shaders/world1 folder: a dimension folder replaces the whole program
        set, so it would mean shipping every program twice more.
  - REMOVED: raindrops on the camera lens. They were the most expensive per
    pixel code in the pack; the final pass is now a texture fetch plus the rays.
  - Many more puddles: grass and biome-tinted ground now collect water (it used
    to be excluded completely, which is why puddles were rare), the threshold is
    lower, and there is a Puddle Amount slider (default 1.45) to push it
    further. Puddles have a darker centre and a soft edge now.
  - Bigger, hazier sun glow in the sky; warm/cool split toning and slightly
    open blacks.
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

Shader options live in the Iris shader menu: Rain & Weather / Sky & End /
Look & Color.

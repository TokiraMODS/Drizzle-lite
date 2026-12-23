DRIZZLE LITE - lightweight shader pack for Minecraft Java (Iris / OptiFine)
Version 1.1

INSTALL (Iris, recommended for Intel Iris Xe)
  1. Install Fabric + Iris (https://irisshaders.dev) for your Minecraft version.
  2. Put the ZIP (do NOT unzip it) into  .minecraft/shaderpacks/
  3. In game: Options > Video Settings > Shader Packs > select "Drizzle-Lite".

WHAT'S IN IT
  - Forward lighting with warm sunsets, cool moonlight, coloured block light
  - Soft ACES tone mapping, light saturation + vignette
  - Gradient sky with sunset glow, twinkling stars, fog that thickens in rain
  - THE END: dark indigo void, nebula, animated aurora curtains and its own
    cool light (see "End sky" below)
  - Waving grass / flowers / crops / leaves (stronger wind in rain)
  - Water: animated waves, sky reflections, sun glint
  - RAIN: slanted thin streaks, overcast lighting, rain mist, darker clouds
  - Wet blocks (dry slowly after rain), lots of reflective puddles
  - Raindrop ripples on puddles and water

WHAT CHANGED IN 1.1
  - New End sky: animated auroras (curtains that drift, shear and glow onto the
    horizon), a nebula, and End-specific lighting.
      * The End has no sun and the loaders send shadowLightPosition = 0 there,
        so the old shader was normalising a zero vector. End lighting was broken,
        not just ugly. It now uses cool starlight + aurora green.
      * Puddle-free note: rain never happens in the End, so the rain paths stay
        switched off there automatically.
      * Detection is a custom uniform (biome category THE_END), so no
        shaders/world1 folder and no duplicated programs.
  - REMOVED: raindrops on the camera lens. They were the most expensive per
    pixel code in the pack; the final pass is now a single texture fetch.
  - Many more puddles: grass and biome-tinted ground now collect water (it used
    to be excluded completely, which is why puddles were rare), the threshold is
    lower, and there is a Puddle Amount slider (default 1.45) to push it
    further. Puddles have a darker centre and a soft edge now.
  - Faster: sky vectors normalised per vertex instead of per pixel, toLinear()
    of the sky/fog colours hoisted out of the dry terrain path (6 pow() per
    pixel, only needed while wet), specular lobes by repeated squaring instead
    of pow(), shared length()/normalize() of the view vector, sqrt() instead of
    pow(x, 0.5).
  - More plants sway: dripleaves, pitcher plants, torchflowers, dry grass,
    seagrass/kelp, End chorus, pale oak leaves.

TIPS FOR INTEL IRIS XE
  - Use dual-channel RAM if you can (biggest iGPU win)
  - Render distance 8-10, Graphics: Fast, Clouds: Fast
  - If you still need more FPS: turn off Puddles, Night Auroras and lower the
    render distance before touching anything else.

Shader options live in the Iris shader menu: Rain & Weather / Sky & End /
Look & Color.

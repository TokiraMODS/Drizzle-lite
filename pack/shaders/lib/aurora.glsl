// ---------------- Drizzle Lite: auroras ----------------
// Pure functions (no uniforms), like the rest of lib/. The caller passes the
// world-space view direction so the curtains stay pinned to the sky instead of
// sliding across the screen when you turn the camera.

// Animated aurora curtains. Four value-noise taps, one sine.
//   ring : horizontal part of the world-space view direction (wd.xz). Its length
//          is sin(elevation), so walking around the circle means walking around
//          the azimuth: the pattern wraps the whole sky with no seam, and the
//          curtains pinch together overhead the way a real corona does.
//   elev : elevation above the horizon, -1 .. 1 (signed on purpose, see below)
//   t    : frameTimeCounter in seconds
//
// The elevation is folded with abs() rather than rejected when negative. In the
// End the sky the game actually hands us is mostly the void *plane*, whose rays
// point downwards, so an early-out on elev <= 0 used to throw the entire aurora
// away. The End has no ground, so mirroring the curtains below the horizon is
// both correct there and free everywhere else, where terrain covers it.
vec3 auroraCurtains(vec2 ring, float elevIn, float t, float strength) {
    if (strength <= 0.0) return vec3(0.0);
    float elev = abs(elevIn);

    // Curtains are vertical planes, so their layout has to depend on the azimuth
    // only - using ring directly would stretch the cells with elevation and turn
    // everything into concentric arcs. The clamp makes the pattern broaden calmly
    // at the zenith instead of swirling there.
    vec2 a = (ring / max(length(ring), 0.35)) * 6.0;
    float drift = t * 0.05;
    // Two sheared projections of the azimuth circle: features built from s1 and
    // from s2 mirror about different axes, so nothing looks symmetric.
    float s1 = a.x + a.y * 0.45 + drift;
    float s2 = a.x * 0.55 - a.y - drift * 1.6 + 31.0;

    // Where the foot of the band sits, and how tall the curtain hangs. Both of these
    // were vnoise() calls whose second coordinate was a slow scalar drift - a 2D lookup
    // doing a 1D job. Same shape, same range, a third of the cost, and about eight fewer
    // hash lines per night-sky pixel, which is the whole of what this function costs.
    float edge = 0.05 + 0.17 * vnoise1(s1 * 0.75 + 4.0 - drift * 0.15);
    float tall = 0.40 + 0.55 * vnoise1(s2 * 0.65 + 11.0 + drift * 0.10);

    // Vertical striations: high frequency along the azimuth, nearly none along
    // the elevation - that is what makes them read as rays instead of clouds.
    float rays = vnoise(vec2(s1 * 2.2 + edge * 1.5, elev * 0.10 - drift * 0.30));
    float fine = vnoise(vec2(s2 * 3.0, elev * 0.18 + drift * 0.55));

    float up = clamp((elev - edge) / max(tall, 0.05), 0.0, 1.0);
    // Wide rise at the foot: a hard lower line reads as a painted stripe.
    float vert = smoothstep(0.0, 0.20, elev - edge) * (1.0 - up * up * 0.90);
    float rays01 = clamp(rays * 1.15 + fine * 0.45 - 0.15, 0.0, 1.0);
    float rayBright = mix(0.30, 1.0, rays01 * rays01);          // never fully black gaps
    float breathe = 0.78 + 0.22 * sin(t * 0.29 + s1 * 0.7 + 4.0);
    float amt = vert * rayBright * breathe * (0.80 + 0.20 * sin(s1 * 4.5 + t * 0.40));
    // Diffuse glow between the rays, strongest at the foot.
    float haze = exp(-up * 2.2) * 0.20 * (0.5 + 0.5 * fine);

    // Bright green foot -> teal body -> violet where the curtain thins out.
    vec3 col = mix(vec3(0.20, 1.00, 0.45), vec3(0.14, 0.72, 0.88), smoothstep(0.02, 0.40, up));
    col = mix(col, vec3(0.65, 0.25, 0.95), smoothstep(0.45, 0.95, up) * 0.90);

    // Glow bleeding down onto the horizon, kept ray-shaped so it does not read
    // as a second, smoother band under the first.
    float foot = exp(-abs(elev - edge) * 9.0) * 0.16;
    return (col * (amt + haze) + vec3(0.25, 0.90, 0.50) * foot * (0.20 + 0.80 * rays)) * strength;
}

// ---------------- the End sky: a slow accretion ring ----------------
// The auroras live in the overworld night sky now. The End gets something that
// could not exist anywhere else: a tilted ring of luminous gas wrapped around a
// dark core, with spiral filaments crawling along it and a faint nebula behind.
//
// Everything is built from the *world-space* view direction, so the ring stays
// pinned in the sky, has no seam, and looks the same whether the ray comes from
// the dome above the horizon or from the void plane below it - which matters,
// because the sky the game actually draws in the End is mostly that plane.
//
//   AXIS is the ring's normal. It is deliberately not vertical: a ring around the
//   zenith would be a ceiling, a tilted one is a horizon you can get lost in.
const vec3 END_AXIS = vec3(0.24, 0.86, -0.45);
const float ZA0 = 0.30;                       // the ring's distance along the axis
const float RR0 = 0.954;                      // sqrt(1 - ZA0*ZA0), its radius

vec3 endVoidSky(vec3 wd, float t) {
    // Coordinates in the ring's frame: za is height along the axis, rr is distance
    // from it, phi is the angle around it.
    float za = dot(wd, END_AXIS);
    vec3 rp = wd - END_AXIS * za;
    float rr = length(rp);
    float phi = atan(rp.z, rp.x);

    // Distance to the ring's circle on the sky sphere. band is the ring, halo is
    // light scattered by the gas around it.
    float dring = length(vec2(rr - RR0, za - ZA0));
    float band = exp(-dring * dring * 12.0);
    float halo = exp(-dring * 1.9);

    // The sky enclosed by the ring (looking "through" the disk, near the axis).
    // Keeping it darker than its surroundings is what makes the ring read as a
    // ring in space rather than as a stripe painted on the sky.
    float enclosed = 1.0 - smoothstep(ZA0 - 0.02, ZA0 + 0.62, za);

    // Filaments: the gas winds along the ring on a logarithmic spiral and the
    // spiral rotates with time, so it crawls instead of sliding.
    //
    // The winding angle is fed to the noise through cos/sin, NOT directly. Feeding
    // phi straight in looks the same in a still render but tears along one
    // meridian of the sky, because the noise is not periodic in phi. Wrapping it on
    // a circle makes the pattern close on itself, which is the only reason the ring
    // is seamless where it comes back around.
    float wind = phi * 3.0 + log(max(dring + 0.10, 0.10)) * 1.1 - t * 0.05;
    vec2 wc = vec2(cos(wind), sin(wind));
    float fil = vnoise(wc * 3.4 + vec2(dring * 1.3, -dring * 0.7));
    float turb = vnoise(vec2(rp.x, rp.z) * 3.2 + vec2(t * 0.012, za * 1.4));
    float fine = vnoise(wc * 6.5 - vec2(turb * 1.6, dring * 2.2));
    // The strands compress towards the core of the ring; fading the finest tap
    // out there stops them aliasing into a woven crosshatch pattern.
    fine *= smoothstep(0.0, 0.14, dring);
    float rays = clamp(fil * 1.20 + fine * 0.40 + turb * 0.45 - 0.30, 0.0, 1.0);
    rays = rays * rays * (0.55 + 0.45 * rays) + 0.10;   // strands that group into clumps                     // contrast: filaments, not mush
    // A dust lane across the ring, breaking it up the way a real disk is broken.
    float dustT = (dring - 0.10) * 9.0;
    float dust = 1.0 - 0.50 * exp(-dustT * dustT) * (0.35 + 0.65 * turb);

    // A wide soft nebula behind everything so the rest of the sky is never flat.
    float neb = clamp(vnoise(vec2(rp.x, rp.z) * 1.9 + vec2(t * 0.004, -za * 1.1)), 0.0, 1.0);

    float pulse = 0.86 + 0.14 * sin(t * 0.19 + phi * 2.0);

    // Base void: indigo, lifted in broad patches by the nebula.
    vec3 c = vec3(0.013, 0.016, 0.032) + vec3(0.022, 0.018, 0.050) * za * za;
    c += vec3(0.060, 0.090, 0.115) * neb * neb * 0.85;
    // Cold gas pools on the far side of the axis, so no part of the sky is dead.
    c += vec3(0.030, 0.070, 0.085) * (0.5 - 0.5 * za) * (0.4 + 0.6 * neb);

    // One side of the disk catches the light (amber), the other stays ionised
    // cyan, and both fray out into violet away from the ring.
    float side = 0.5 + 0.5 * sin(phi + 1.1);
    vec3 gas = mix(vec3(0.30, 0.92, 0.99), vec3(1.00, 0.66, 0.24), side);
    gas = mix(gas, vec3(0.58, 0.36, 0.96), smoothstep(0.05, 0.50, dring));

    c += gas * (band * 1.10 + halo * 0.34) * dust * (0.30 + 0.95 * rays) * pulse * VORTEX_STRENGTH;
    c += vec3(1.0, 0.94, 0.82) * exp(-dring * dring * 70.0) * 0.30 * pulse * VORTEX_STRENGTH;

    // The jet: two faint cones along the axis. Cheap (one exponential) and it is
    // what sells the ring as a real object rather than a decoration.
    float along = 1.0 - abs(za);
    c += mix(vec3(0.30, 0.55, 0.95), vec3(0.75, 0.35, 0.85), step(0.0, za))
         * exp(-along * 22.0) * 0.30 * VORTEX_STRENGTH;

    c *= 1.0 - enclosed * 0.42;

    // Stars, procedurally. The End's own star field is part of the sky box texture
    // this program replaces, so without them the sky would lose every point of
    // light it had. A 3D grid over the view direction: unlike projecting through
    // atan() it has no seam, and it costs two hashes and an exponential.
    vec3 g = wd * 150.0;
    vec3 cell = floor(g);
    vec3 fo = fract(g) - 0.5;
    float r = hash13(cell);
    float on = step(0.9915, r);
    float d2 = dot(fo, fo);
    float tw = 0.65 + 0.35 * sin(t * (0.8 + r * 2.4) + r * 90.0);
    c += on * exp(-d2 * 16.0) * tw * (0.35 + 0.65 * hash13(cell + 41.0))
       * mix(vec3(0.80, 0.88, 1.00), vec3(1.00, 0.85, 0.66), r) * 0.9;

    return c;
}

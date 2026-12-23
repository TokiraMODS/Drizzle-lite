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

    // Where the foot of the band sits, and how tall the curtain hangs.
    float edge = 0.05 + 0.17 * vnoise(vec2(s1 * 0.75, 4.0 - drift * 0.15));
    float tall = 0.40 + 0.55 * vnoise(vec2(s2 * 0.65, 11.0 + drift * 0.10));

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

// The End's sky: near-black indigo, a faint nebula and a teal rim where the void
// meets the horizon. One noise tap, and it works on the signed elevation so the
// void below the horizon is not a flat dead black either.
vec3 endVoidSky(float elev, vec2 ring, float t) {
    float e = clamp(abs(elev), 0.0, 1.0);
    float below = clamp(-elev, 0.0, 1.0);
    vec3 c = mix(vec3(0.012, 0.016, 0.030), vec3(0.030, 0.034, 0.078), sqrt(e));

    float n = clamp(vnoise(ring * 2.6 + vec2(3.0, -1.5) + vec2(t * 0.003, 0.0)), 0.0, 1.0);
    c += vec3(0.080, 0.045, 0.120) * n * n * n * (0.35 + 0.65 * e);

    // Teal rim on both sides of the horizon line; the void swallows the light
    // the deeper down the ray goes.
    c += vec3(0.05, 0.12, 0.13) * exp(-abs(elev - 0.02) * 9.0) * (1.0 - below * 0.7);
    c *= 1.0 - below * 0.45;
    return c;
}

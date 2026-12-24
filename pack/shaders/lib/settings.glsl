// ---------------- Drizzle Lite settings ----------------
#define WAVING_PLANTS            // Waving plants and leaves
#define WAVE_STRENGTH 1.0 //[0.0 0.5 1.0 1.5 2.0]
#define WET_GROUND               // Wet surfaces while raining
#define PUDDLES                  // Puddles on flat ground
#define PUDDLE_AMOUNT 1.45 //[0.80 1.00 1.20 1.45 1.70]
#define RIPPLES                  // Raindrop ripples
#define WATER_REFLECT 1.25 //[0.50 0.85 1.25 1.70 2.20]
#define FLUFFY_CLOUDS            // Lit, wind-driven volumetric-ish clouds
#define RAIN_FOG                 // Extra mist in rain
#define END_SKY                  // End: starlit void with the accretion ring
#define NIGHT_AURORA             // Aurora curtains in the overworld night sky
#define AURORA_STRENGTH 1.20 //[0.40 0.80 1.20 1.60 2.00]
#define VORTEX_STRENGTH 1.00 //[0.40 0.70 1.00 1.40 1.80]
#define RAINBOWS               // Rainbow across the sky while it rains (sun low)
#define MOON_PHASES            // Moon lit by geometry: crescent to full, + craters
// The moon's apparent radius in RADIANS, not pixels: atan(16/100) is
// vanilla's own geometry, which is why the default is 0.160 (~9 deg).
#define MOON_RADIUS 0.160 //[0.080 0.115 0.160 0.210 0.280]
#define CIRRUS                 // High wispy cloud layer above the main one
#define BLOOM                  // Light bleeds out of the brightest surfaces
#define BLOOM_STRENGTH 0.55 //[0.00 0.25 0.55 0.85 1.20]
#define LEAF_GLOW              // Sunlight through leaves and plants
#define GODRAYS                // Crepuscular rays from the sun
#define GODRAY_STRENGTH 0.55 //[0.00 0.25 0.55 0.85 1.20]
// 0 = Drizzle's own curve, 1 = AgX (the grade Bliss defaults to), 2 = AgX Punchy.
// AgX is the filmic response that rolls highlights into their own hue instead of
// clipping to white - it is why Bliss skies and lava look the way they do.
#define TONE_MAP 1 //[0 1 2]
// Blues advance and reds recede as light fails. On by default in Bliss.
#define PURKINJE
#define PURKINJE_STRENGTH 0.75 //[0.00 0.35 0.75 1.00]
// Bliss's habit of a different day: one hash of worldDay drives cloud cover, air
// haze, sun temperature and night clarity together, so a damp day is cloudier AND
// hazier AND worse for stars, instead of four independent rolls.
#define DAY_VARIATION
#define DAY_VARIATION_STRENGTH 0.70 //[0.00 0.35 0.70 1.00]
// Morning mist and evening haze, by the time of day rather than the weather.
#define TOD_MIST
#define MIST_STRENGTH 0.60 //[0.00 0.30 0.60 0.85 1.10]
#define SATURATION 1.12 //[0.80 0.90 1.00 1.12 1.25 1.40]
#define EXPOSURE 1.00 //[0.70 0.85 1.00 1.15 1.30]

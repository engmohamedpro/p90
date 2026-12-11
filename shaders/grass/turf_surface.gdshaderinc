// P90 turf surface: the vertex() / fragment() pair used by turf_high, turf_medium and turf_low.
// Each variant switches features on with #define before including this file:
//   TURF_NORMALS      blade-scale normal detail + mowing nap in the normal (2 reads)
//   TURF_IRREGULAR    low-frequency ground undulation in the normal (2 extra reads)
//   TURF_DETAIL       blade grain, mowing streaks and the coarse cut-leaf texture (3 reads)
//   TURF_LEAVES       fine cut-leaf texture for close-ups (1 read)
//   TURF_DRIFT2       second, rotated macro colour layer that breaks up tiling (1 read)
//   TURF_CLEATS       stud scuffs (ALU only, fades out with distance)
//   TURF_WOBBLE       mown band edges that drift off straight (1 read, shared with wear)
//   TURF_SPECULAR     floodlight specular (off on the low tier: render_mode specular_disabled)
// Every high-frequency layer fades towards its average once a pixel covers it, so the
// broadcast camera sees a calm surface instead of shimmer or moire.

#include "res://shaders/grass/turf_common.gdshaderinc"

varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 field = v_world.xz;
	float px = max(fwidth(field.x), fwidth(field.y));       // metres per pixel
	vec3 camera_world = INV_VIEW_MATRIX[3].xyz;
	vec3 view_world = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
	float grazing = 1.0 - clamp(view_world.y, 0.0, 1.0);

	// --- noise layers (all positions rotated / offset so no two layers share a grid) ---
	float drift = texture(noise, field * 0.03 + vec2(0.21, 0.63)).g;                 // ~2.7 m .. 30 m
	float clumps = texture(noise, ROT_A * field * 0.15 + vec2(0.31, 0.77)).b;        // ~30 cm clumps
#ifdef TURF_WOBBLE
	float patches = texture(noise, ROT_B * field * 0.06 + vec2(0.57, 0.19)).g;         // ~3 m patches, band wobble
#else
	float patches = 0.5;
#endif
#ifdef TURF_DRIFT2
	float drift2 = texture(noise, ROT_C * field * 0.011 + vec2(0.66, 0.08)).g;       // ~80 m, breaks the 33 m tile
#else
	float drift2 = 0.5;
#endif
#ifdef TURF_DETAIL
	float grain = texture(noise, ROT_B * field * 1.9).r;                             // blade grain
	float streaks = texture(noise, field * vec2(0.55, 0.11) + vec2(0.53, 0.12)).b;    // streaks along the mow (z)
	float detail_fade = 1.0 - smoothstep(0.006, 0.03, px);
	float streak_fade = 1.0 - smoothstep(0.05, 0.25, px);
	// Cut-blade texture: white noise stretched about 10x along the mowing direction, so single
	// texels read as leaves and the gaps between them, not as round mottling. Coarse layer:
	// ~1.2 x 12 cm tufts for mid range; fine layer (high tier): ~3 mm x 3 cm leaves for close-ups.
	float leaves_coarse = texture(noise, ROT_C * (field * vec2(0.16, 0.016)) + vec2(0.17, 0.83)).r;
	float coarse_fade = 1.0 - smoothstep(0.012, 0.06, px);
#ifdef TURF_LEAVES
	float leaves_fine = texture(noise, ROT_C * (field * vec2(0.65, 0.065)) + vec2(0.61, 0.27)).r;
	float fine_fade = 1.0 - smoothstep(0.003, 0.012, px);
#else
	float leaves_fine = 0.5;
	float fine_fade = 0.0;
#endif
#else
	float grain = 0.5;
	float streaks = 0.5;
	float detail_fade = 0.0;
	float streak_fade = 0.0;
	float leaves_coarse = 0.5;
	float coarse_fade = 0.0;
	float leaves_fine = 0.5;
	float fine_fade = 0.0;
#endif

	// --- paint ---
	float line = pitch_line_cover(pitch_line_distance(field), px);

	// --- mowing stripes ---
	vec2 lean = mow_lean(field, px, patches);
	float stripe = mow_stripe(lean, field, camera_world, grazing);
	// Mower pressure varies along a band, and each band was cut on a slightly different pass.
	float band_id = floor(abs(field.x) / stripe_width + 0.5);
	float band_tone = (turf_hash12(vec2(band_id, 3.7)) - 0.5) * 0.04;

	// --- base colour ---
	vec3 turf = mix(grass_dark, grass_light, stripe);
	turf = turf_hue(turf, drift, drift2);
	float shade = 1.0 + band_tone
		+ (clumps - 0.5) * 0.12
		+ (streaks - 0.5) * 0.10 * streak_fade
		+ (grain - 0.5) * 0.10 * detail_fade
		+ (drift - 0.5) * 0.06;
	// Leaf shadows darken more than leaf tops brighten (the sward is self-shadowing).
	float leaf = (leaves_coarse - 0.5) * coarse_fade * 0.75 + (leaves_fine - 0.5) * fine_fade;
	shade *= 1.0 + leaf * mix(0.30, 0.20, step(0.0, leaf));
	turf *= shade;

	// Density variation: thin areas show a little dry thatch, never bare soil.
	float thin = smoothstep(0.58, 0.85, clumps * 0.55 + patches * 0.45) * density_variation;
	turf = mix(turf, grass_dry * shade, thin * 0.35);

	// Wear where play concentrates, broken up by noise so it never reads as a stamped shape.
	float traffic = pitch_traffic(field);
	float wear = clamp(traffic * (0.55 + 0.9 * patches) * surface_wear * 2.2, 0.0, 0.6);
	wear = max(wear, smoothstep(0.62, 0.9, patches) * surface_wear * 0.9);
	vec3 worn = mix(grass_worn, soil_color, 0.2 + 0.25 * wear);
	turf = mix(turf, worn * shade, wear);

#ifdef TURF_CLEATS
	float scuff = cleat_marks(field, traffic, px) * (1.0 - line);
	// Torn blades show their paler undersides and a touch of thatch.
	turf = mix(turf, mix(grass_dry, worn, 0.4) * 1.12, scuff * 0.7);
#else
	float scuff = 0.0;
#endif

	// --- paint sits on the blades, with a little turf showing through ---
	vec3 paint = line_color * (0.95 + 0.08 * grain);
	vec3 surface = mix(turf, paint, line * 0.94);

	// --- walkway outside the boards ---
	float on_turf = turf_inside(field);
	vec3 walkway = walkway_color * (0.8 + 0.4 * clumps);
	vec3 base = mix(walkway, surface, on_turf);
	ALBEDO = base * (1.0 - flat_light * on_turf);
	EMISSION = base * flat_light * on_turf;

	// --- normal: nap lean + blade detail + ground undulation, built in world space ---
#ifdef TURF_NORMALS
	vec2 slope = lean * 0.07 * (1.0 - line * 0.85);    // mowing nap: about 4 degrees
	float micro_fade = 1.0 - smoothstep(0.004, 0.02, px);
	vec2 micro = vec2(texture(noise, field * 4.2 + vec2(0.13, 0.41)).r, texture(noise, ROT_A * field * 4.2 + vec2(0.71, 0.29)).r) - 0.5;
	slope += micro * 0.45 * micro_fade;
#ifdef TURF_IRREGULAR
	vec2 q = field * 0.045 + vec2(0.37, 0.52);
	float h0 = texture(noise, q).g;
	float hx = texture(noise, q + vec2(0.004, 0.0)).g;
	float hz = texture(noise, q + vec2(0.0, 0.004)).g;
	slope += vec2(hx - h0, hz - h0) * 0.4;      // well under 1 degree typical: a laser-levelled pitch
#endif
	slope += (vec2(turf_hash12(floor(field * 40.0)), turf_hash12(floor(field * 40.0) + 7.0)) - 0.5) * scuff * 0.6;
	vec3 n_world = normalize(vec3(-slope.x, 1.0, -slope.y));
	n_world = normalize(mix(vec3(0.0, 1.0, 0.0), n_world, on_turf));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
#endif

	// --- roughness / specular: grass is rough; a wet evening only takes the edge off ---
	float dew = clamp(moisture * 0.9 + 0.04, 0.0, 1.0);
	float rough = mix(0.86, 0.72, dew) + (clumps - 0.5) * 0.08 + thin * 0.05 + wear * 0.06 + scuff * 0.05;
	rough = mix(rough, 0.78, line);
	ROUGHNESS = mix(0.92, clamp(rough, 0.68, 0.97), on_turf);
#ifdef TURF_SPECULAR
	SPECULAR = mix(0.15, 0.22 + dew * 0.22 - wear * 0.06, on_turf);
#endif
}

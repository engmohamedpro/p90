// Broadcast turf for a 105 x 68 m pitch, in one draw call (the plane's x/z are metres).
//  - mown stripes with soft overlap edges; far stripes show more contrast than near ones,
//    because turf seen at a low angle shows the lean of the blades (as on TV);
//  - four scales of grass detail: blade grain, 30 cm clumps, mowing streaks, 10 m tonal drift;
//  - worn goalmouths and kick-off spot, painted lines with a little turf showing through;
//  - a dark walkway outside the advertising boards instead of grass running under the stands.
shader_type spatial;

// R = white noise (blade grain), G = broad smooth noise, B = fine smooth noise. Built in stadium.gd.
uniform sampler2D noise : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 grass_light : source_color = vec3(0.39, 0.46, 0.21);    // warm olive-sage light band
uniform vec3 grass_dark : source_color = vec3(0.33, 0.39, 0.17);     // deeper moss-olive dark band
uniform vec3 grass_worn : source_color = vec3(0.35, 0.37, 0.19);     // subtle olive-brown goalmouth wear
uniform vec3 line_color : source_color = vec3(0.92, 0.93, 0.90);
uniform vec3 walkway_color : source_color = vec3(0.065, 0.072, 0.082);
uniform float stripe_width = 5.5;                  // 3 stripes per 16.5 m penalty box
uniform vec2 turf_min = vec2(-55.7, -37.2);        // matches the perimeter LED ad boards
uniform vec2 turf_max = vec2(55.7, 37.2);
uniform float surface_wear : hint_range(0.0, 1.0) = 0.18;
uniform float moisture : hint_range(0.0, 1.0) = 0.08;
// Bounce fill floor so unlit areas never crush to pure black, while keeping floodlights & shadows dominant.
uniform float flat_light : hint_range(0.0, 1.0) = 0.14;

varying vec2 field;

void vertex() {
	field = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

float segment(float distance_to_line, float inside) {
	return mix(1e3, abs(distance_to_line), inside);
}

void fragment() {
	vec2 a = abs(field);
	float d = segment(a.y - 34.0, step(a.x, 52.56));            // touchlines
	d = min(d, segment(a.x - 52.5, step(a.y, 34.06)));          // goal lines
	d = min(d, segment(field.x, step(a.y, 34.0)));              // halfway
	d = min(d, abs(length(field) - 9.15));                      // centre circle
	d = min(d, segment(a.x - 36.0, step(a.y, 20.22)));          // penalty area
	d = min(d, segment(a.y - 20.16, step(36.0, a.x) * step(a.x, 52.5)));
	d = min(d, segment(a.x - 47.0, step(a.y, 9.22)));           // goal area
	d = min(d, segment(a.y - 9.16, step(47.0, a.x) * step(a.x, 52.5)));
	vec2 spot = a - vec2(41.5, 0.0);
	d = min(d, segment(length(spot) - 9.15, step(a.x, 36.0)));  // penalty arc
	d = min(d, segment(length(a - vec2(52.5, 34.0)) - 1.0, step(a.x, 52.5) * step(a.y, 34.0)));   // corner arcs, 1 m radius
	d = min(d, max(length(spot) - 0.05, 0.0));                  // penalty spot, 22 cm across with the line width
	d = min(d, max(length(field) - 0.05, 0.0));                 // centre mark

	float px = max(fwidth(field.x), fwidth(field.y));
	float line = 1.0 - smoothstep(0.06 - px * 0.5, 0.06 + px * 0.5, d);

	// 0 = looking straight down at the turf, 1 = along the horizon.
	vec3 view_world = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
	float grazing = 1.0 - clamp(view_world.y, 0.0, 1.0);

	// Mown bands: primary transverse (~5.5 m, 3 per penalty box) + subtle longitudinal checkerboard pass.
	float u = a.x / stripe_width + 0.5;
	float band = floor(u);
	float within = fract(u);
	float edge_distance = min(within, 1.0 - within);
	float lit_band = 1.0 - mod(band, 2.0);
	float overlap = 0.5 * (1.0 - smoothstep(0.0, max(fwidth(u) * 1.5, 0.03), edge_distance));
	float stripe_x = mix(lit_band, 1.0 - lit_band, overlap);

	float v = a.y / 6.75 + 0.5;
	float band_z = floor(v);
	float within_z = fract(v);
	float edge_z = min(within_z, 1.0 - within_z);
	float lit_z = 1.0 - mod(band_z, 2.0);
	float overlap_z = 0.5 * (1.0 - smoothstep(0.0, max(fwidth(v) * 1.5, 0.03), edge_z));
	float stripe_z = mix(lit_z, 1.0 - lit_z, overlap_z);

	float stripe = clamp(mix(stripe_x, (stripe_x * 0.68 + stripe_z * 0.32), 0.72), 0.0, 1.0);
	float stripe_mix = mix(0.5, stripe, mix(0.85, 1.0, grazing));

	float grain = texture(noise, field * 1.9).r;
	float micro_blade = texture(noise, field * 4.5 + vec2(0.17, 0.43)).r;
	float clumps = texture(noise, field * 0.45 + vec2(0.31, 0.77)).r;
	float streaks = texture(noise, field * vec2(0.65, 0.12) + vec2(0.53, 0.12)).b;
	float drift = texture(noise, field * 0.03 + vec2(0.21, 0.63)).g;
	float wear_noise = texture(noise, field * 0.06 + vec2(0.57, 0.19)).g;

	float shade = 1.0 + (grain - 0.5) * 0.10 + (micro_blade - 0.5) * 0.08 + (clumps - 0.5) * 0.10 + (streaks - 0.5) * 0.08 + (drift - 0.5) * 0.09;
	vec3 turf = mix(grass_dark, grass_light, stripe_mix) * shade;

	// Subtle wear inside the 6-yard goalmouth, around penalty spots, and kick-off spot.
	float goalmouth = smoothstep(45.5, 48.0, a.x) * (1.0 - smoothstep(6.0, 10.5, a.y));
	float pen_spot = 1.0 - smoothstep(0.5, 2.2, length(spot));
	float kickoff = 1.0 - smoothstep(1.2, 4.5, length(field));
	float wear = clamp((goalmouth * 0.85 + pen_spot * 0.55 + kickoff * 0.35 + smoothstep(0.52, 0.85, wear_noise) * 0.45) * surface_wear, 0.0, 1.0);
	turf = mix(turf, grass_worn * shade, wear * 0.75);

	// Paint sits on top of the blades, with a little turf showing through.
	vec3 paint = line_color * (0.95 + 0.08 * grain);
	vec3 surface = mix(turf, paint, line * 0.94);

	// Concrete walkway outside the perimeter boards.
	vec2 beyond = max(field - turf_max, turf_min - field);
	float on_turf = 1.0 - smoothstep(0.0, 0.25, max(beyond.x, beyond.y));
	vec3 walkway = walkway_color * (0.8 + 0.4 * grain + 0.3 * (clumps - 0.5));
	vec3 base = mix(walkway, surface, on_turf);
	ALBEDO = base * (1.0 - flat_light * on_turf);
	EMISSION = base * flat_light * on_turf;

	// Blade-scale normals plus subtle directional nap bias between opposite mowing passes.
	vec2 micro = vec2(texture(noise, field * 4.2 + vec2(0.13, 0.41)).r, texture(noise, field * 4.2 + vec2(0.71, 0.29)).r);
	float nap_lean = (stripe_mix - 0.5) * 0.14 * (1.0 - line * 0.85);
	NORMAL_MAP = vec3(clamp(micro.x + nap_lean, 0.0, 1.0), micro.y, 1.0);
	NORMAL_MAP_DEPTH = 0.65 * on_turf;

	float dew = clamp(moisture * 0.9 + 0.04, 0.0, 1.0);
	ROUGHNESS = mix(0.9, mix(0.84, 0.58, dew) + line * 0.08, on_turf);
	SPECULAR = mix(0.15, 0.24 + dew * 0.28, on_turf);
}

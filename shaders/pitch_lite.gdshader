// Cheap broadcast turf for low-end phones. Same pitch, same uniforms as pitch.gdshader (so the
// material parameters carry over), but built for a weak GPU that fills the whole screen with it:
//  - 2 texture reads instead of 8, and no anisotropic filtering;
//  - no normal map and no specular (that also removes the per-light specular maths for the
//    floodlights, which every pixel of the pitch loops over);
//  - Lambert diffuse, no checkerboard mowing pass, no per-blade micro detail.
// The lines, the mown stripes, the goalmouth and spot wear and the dark walkway are kept.
shader_type spatial;
render_mode specular_disabled, diffuse_lambert;

uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
uniform vec3 grass_light : source_color = vec3(0.39, 0.46, 0.21);
uniform vec3 grass_dark : source_color = vec3(0.33, 0.39, 0.17);
uniform vec3 grass_worn : source_color = vec3(0.35, 0.37, 0.19);
uniform vec3 line_color : source_color = vec3(0.92, 0.93, 0.90);
uniform vec3 walkway_color : source_color = vec3(0.065, 0.072, 0.082);
uniform float stripe_width = 5.5;
uniform vec2 turf_min = vec2(-55.7, -37.2);
uniform vec2 turf_max = vec2(55.7, 37.2);
uniform float surface_wear : hint_range(0.0, 1.0) = 0.18;
uniform float moisture : hint_range(0.0, 1.0) = 0.08;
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
	d = min(d, segment(length(a - vec2(52.5, 34.0)) - 1.0, step(a.x, 52.5) * step(a.y, 34.0)));   // corner arcs
	d = min(d, max(length(spot) - 0.05, 0.0));                  // penalty spot
	d = min(d, max(length(field) - 0.05, 0.0));                 // centre mark

	float px = max(fwidth(field.x), fwidth(field.y));
	float line = 1.0 - smoothstep(0.06 - px * 0.5, 0.06 + px * 0.5, d);

	// Mown bands across the pitch, with the soft overlap at their edges.
	float u = a.x / stripe_width + 0.5;
	float band = floor(u);
	float within = fract(u);
	float edge_distance = min(within, 1.0 - within);
	float lit_band = 1.0 - mod(band, 2.0);
	float overlap = 0.5 * (1.0 - smoothstep(0.0, max(fwidth(u) * 1.5, 0.03), edge_distance));
	float stripe = mix(lit_band, 1.0 - lit_band, overlap);

	// Two reads: 30 cm clumps (R) and the broad 10 m drift (G).
	float clumps = texture(noise, field * 0.45 + vec2(0.31, 0.77)).r;
	float drift = texture(noise, field * 0.03 + vec2(0.21, 0.63)).g;
	float shade = 1.0 + (clumps - 0.5) * 0.18 + (drift - 0.5) * 0.09;
	vec3 turf = mix(grass_dark, grass_light, stripe) * shade;

	float goalmouth = smoothstep(45.5, 48.0, a.x) * (1.0 - smoothstep(6.0, 10.5, a.y));
	float pen_spot = 1.0 - smoothstep(0.5, 2.2, length(spot));
	float kickoff = 1.0 - smoothstep(1.2, 4.5, length(field));
	float wear = clamp((goalmouth * 0.85 + pen_spot * 0.55 + kickoff * 0.35) * surface_wear, 0.0, 1.0);
	turf = mix(turf, grass_worn * shade, wear * 0.75);

	vec3 surface = mix(turf, line_color * 0.97, line * 0.94);

	vec2 beyond = max(field - turf_max, turf_min - field);
	float on_turf = 1.0 - smoothstep(0.0, 0.25, max(beyond.x, beyond.y));
	vec3 walkway = walkway_color * (0.8 + 0.4 * clumps);
	vec3 base = mix(walkway, surface, on_turf);
	ALBEDO = base * (1.0 - flat_light * on_turf);
	EMISSION = base * flat_light * on_turf;
	ROUGHNESS = 0.85;
}

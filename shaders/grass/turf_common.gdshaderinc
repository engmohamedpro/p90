// P90 turf: uniforms and functions shared by the pitch surface shaders (turf_*.gdshader)
// and the 3D grass blades (grass_blade.gdshader), so a blade always matches the turf under it:
// same stripes, same lines, same wear, same colour drift.
//
// Units: world x/z are metres. The pitch is 105 x 68 m centred on the origin
// (goal lines at x = +-52.5, touchlines at z = +-34).
//
// Noise texture channels (built by scripts/grass/turf_noise.gd, seamless, 512 px):
//   R = white noise (blade grain), G = broad smooth fBm, B = finer smooth fBm.

uniform sampler2D noise : filter_linear_mipmap_anisotropic, repeat_enable;

// Colours: a natural, moderately saturated match-day green (as broadcast from top stadiums).
// grass_light / grass_dark are the two ends of the mowing stripe (the names match the
// legacy pitch.gdshader so the same material parameters carry over).
uniform vec3 grass_light : source_color = vec3(0.32, 0.47, 0.22);
uniform vec3 grass_dark : source_color = vec3(0.25, 0.39, 0.17);
uniform vec3 grass_worn : source_color = vec3(0.34, 0.40, 0.19);
uniform vec3 grass_dry : source_color = vec3(0.38, 0.45, 0.22);      // thin turf: paler green, not straw
uniform vec3 soil_color : source_color = vec3(0.30, 0.26, 0.17);     // only ever a hint, never mud
uniform vec3 line_color : source_color = vec3(0.92, 0.93, 0.90);
uniform vec3 walkway_color : source_color = vec3(0.065, 0.072, 0.082);

// Mowing. Primary bands run across the pitch (the mower drives along z), alternating direction,
// so the bands read as light / dark depending on which way the blades lean relative to the camera.
uniform float stripe_width = 5.5;                                   // 3 bands per 16.5 m penalty box
uniform float stripe_strength : hint_range(0.0, 1.0) = 1.0;
uniform float cross_cut : hint_range(0.0, 1.0) = 0.3;               // second, perpendicular pass (checkerboard)
uniform float cross_cut_width = 6.8;
uniform float mower_overlap = 0.04;                                 // metres of blend each side of a band edge (crisp, still anti-aliased)
uniform float mower_wobble = 0.0;                                   // metres a band edge drifts off straight (0: laser-guided, as at pro stadiums)

uniform vec2 turf_min = vec2(-55.7, -37.2);                         // matches the perimeter LED boards
uniform vec2 turf_max = vec2(55.7, 37.2);

// Condition of the surface.
uniform float surface_wear : hint_range(0.0, 1.0) = 0.18;
uniform float moisture : hint_range(0.0, 1.0) = 0.08;
uniform float density_variation : hint_range(0.0, 1.0) = 0.35;
uniform float cleat_density : hint_range(0.0, 1.0) = 0.22;
uniform float colour_variation : hint_range(0.0, 1.0) = 0.45;

// Bounce-light floor so unlit areas never crush to black (same meaning as in the legacy shader).
uniform float flat_light : hint_range(0.0, 1.0) = 0.14;

// Fixed rotations so the noise layers never line up with each other or with the pitch axes.
const mat2 ROT_A = mat2(vec2(0.8253, 0.5646), vec2(-0.5646, 0.8253));   // 34.4 deg
const mat2 ROT_B = mat2(vec2(0.3624, -0.9320), vec2(0.9320, 0.3624));   // -68.8 deg
const mat2 ROT_C = mat2(vec2(0.9553, 0.2955), vec2(-0.2955, 0.9553));   // 17.2 deg

// Sin-free hash (Dave Hoskins), stable on mobile GPUs.
vec2 turf_hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float turf_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float pitch_segment(float distance_to_line, float inside) {
	return mix(1e3, abs(distance_to_line), inside);
}

// Distance in metres to the nearest painted line (laws of the game, 12 cm lines).
float pitch_line_distance(vec2 field) {
	vec2 a = abs(field);
	float d = pitch_segment(a.y - 34.0, step(a.x, 52.56));            // touchlines
	d = min(d, pitch_segment(a.x - 52.5, step(a.y, 34.06)));          // goal lines
	d = min(d, pitch_segment(field.x, step(a.y, 34.0)));              // halfway
	d = min(d, abs(length(field) - 9.15));                            // centre circle
	d = min(d, pitch_segment(a.x - 36.0, step(a.y, 20.22)));          // penalty area
	d = min(d, pitch_segment(a.y - 20.16, step(36.0, a.x) * step(a.x, 52.5)));
	d = min(d, pitch_segment(a.x - 47.0, step(a.y, 9.22)));           // goal area
	d = min(d, pitch_segment(a.y - 9.16, step(47.0, a.x) * step(a.x, 52.5)));
	vec2 spot = a - vec2(41.5, 0.0);
	d = min(d, pitch_segment(length(spot) - 9.15, step(a.x, 36.0)));  // penalty arc
	d = min(d, pitch_segment(length(a - vec2(52.5, 34.0)) - 1.0, step(a.x, 52.5) * step(a.y, 34.0)));   // corner arcs
	d = min(d, max(length(spot) - 0.05, 0.0));                        // penalty spot
	d = min(d, max(length(field) - 0.05, 0.0));                       // centre mark
	return d;
}

// 0..1 paint coverage. px = metres per pixel (0 for a hard edge, e.g. per blade).
float pitch_line_cover(float d, float px) {
	return 1.0 - smoothstep(0.06 - px * 0.5, 0.06 + px * 0.5 + 0.002, d);
}

// 1 on the grass, 0 on the walkway outside the boards.
float turf_inside(vec2 field) {
	vec2 beyond = max(field - turf_max, turf_min - field);
	return 1.0 - smoothstep(0.0, 0.25, max(beyond.x, beyond.y));
}

// Which way the blades lean after mowing, in world x/z, length <= 1 (shorter near band edges,
// where two passes overlap). wobble_noise is any 0..1 smooth noise that varies along a band.
vec2 mow_lean(vec2 field, float px, float wobble_noise) {
	float x = abs(field.x) + (wobble_noise - 0.5) * 2.0 * mower_wobble;
	float u = x / stripe_width + 0.5;
	float band = floor(u);
	float edge = min(fract(u), 1.0 - fract(u)) * stripe_width;       // metres to the band edge
	float soft = smoothstep(0.0, max(mower_overlap, px * 1.5), edge);
	float primary = (1.0 - 2.0 * mod(band, 2.0)) * soft;             // +1 / -1 along z

	float v = abs(field.y) / cross_cut_width + 0.5;
	float band_z = floor(v);
	float edge_z = min(fract(v), 1.0 - fract(v)) * cross_cut_width;
	float soft_z = smoothstep(0.0, max(mower_overlap, px * 1.5), edge_z);
	float secondary = (1.0 - 2.0 * mod(band_z, 2.0)) * soft_z * cross_cut;   // +1 / -1 along x
	return vec2(secondary, primary) * vec2(1.0, 1.0 - cross_cut * 0.35);
}

// 0 = dark band, 1 = light band. Blades leaning away from the camera show their lit flanks
// (light band); leaning towards it they show shaded tips (dark band). So, as on TV, the stripes
// swap when the camera moves to the other end, and they fade when looking straight down.
float mow_stripe(vec2 lean, vec2 field, vec3 camera_world, float grazing) {
	vec2 away = field - camera_world.xz;
	away /= max(length(away), 1e-3);
	float facing = dot(lean, away);
	float amount = mix(0.55, 1.0, grazing) * stripe_strength;
	return clamp(0.5 + 0.5 * facing * amount, 0.0, 1.0);
}

// 0..1 how much play an area sees: goalmouths, penalty spots, kick-off, the keeper's line and
// the assistant referees' running strips just outside the touchlines.
float pitch_traffic(vec2 field) {
	vec2 a = abs(field);
	vec2 spot = a - vec2(41.5, 0.0);
	float goalmouth = smoothstep(45.0, 48.5, a.x) * (1.0 - smoothstep(5.5, 11.0, a.y)) * step(a.x, 53.5);
	float keeper_line = smoothstep(50.0, 52.0, a.x) * (1.0 - smoothstep(2.5, 4.5, a.y)) * step(a.x, 53.0);
	float pen_spot = 1.0 - smoothstep(0.4, 2.0, length(spot));
	float kickoff = 1.0 - smoothstep(1.0, 4.0, length(field));
	float centre_lane = (1.0 - smoothstep(6.0, 18.0, a.y)) * (1.0 - smoothstep(10.0, 40.0, a.x)) * 0.35;
	// Assistants run the right-hand half of each touchline, from the far and near sides.
	float ar_strip = smoothstep(34.3, 34.9, a.y) * (1.0 - smoothstep(35.8, 36.6, a.y))
		* step(0.0, field.x * sign(field.y + 1e-4)) * (1.0 - smoothstep(50.0, 53.0, a.x)) * 0.6;
	return clamp(max(max(goalmouth, keeper_line * 1.2), max(max(pen_spot * 0.8, kickoff * 0.55), max(centre_lane, ar_strip))), 0.0, 1.0);
}

// One elongated stud scuff per 55 cm cell at most, likelier where play is heavy.
// Returns 0..1 coverage; fades out once a pixel is bigger than a mark.
float cleat_marks(vec2 field, float traffic, float px) {
	float visible = 1.0 - smoothstep(0.012, 0.035, px);
	vec2 p = ROT_C * field * (1.0 / 0.55);
	vec2 cell = floor(p);
	vec2 h = turf_hash22(cell);
	float chance = cleat_density * (0.15 + 0.85 * traffic);
	if (visible <= 0.0 || h.x > chance) {
		return 0.0;
	}
	vec2 h2 = turf_hash22(cell + vec2(17.3, 41.9));
	vec2 centre = 0.25 + 0.5 * h2;
	float angle = h.y * 6.2832;
	vec2 dir = vec2(cos(angle), sin(angle));
	vec2 d = (fract(p) - centre) * 0.55;
	float along = dot(d, dir) / mix(0.06, 0.14, h2.x);
	float across = dot(d, vec2(-dir.y, dir.x)) / mix(0.018, 0.04, h2.y);
	return (1.0 - smoothstep(0.55, 1.0, length(vec2(along, across)))) * visible;
}

// Natural hue drift: slightly yellow-green in places, slightly blue-green in others.
vec3 turf_hue(vec3 colour, float drift, float drift2) {
	vec3 warm = colour * vec3(1.03, 1.02, 0.93);
	vec3 cool = colour * vec3(0.94, 1.0, 1.05);
	vec3 tinted = mix(warm, cool, smoothstep(0.25, 0.75, drift));
	return mix(colour, tinted, colour_variation) * (1.0 + (drift2 - 0.5) * 0.10 * colour_variation);
}

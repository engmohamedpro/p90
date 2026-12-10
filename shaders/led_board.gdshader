// A perimeter LED advertising board. Every 8 m panel plays its own slot in a rotation of
// sponsors: it holds one ad, then rolls, wipes, dissolves or fades to the next. The change
// ripples along the board panel by panel, like the real thing. Ads can also scroll as a ticker,
// shine or pulse. The picture is quantised to the LED grid and drawn as round dots, which
// melt into a flat colour when the dots get smaller than a screen pixel (no moire at TV distance).
shader_type spatial;
render_mode cull_back, specular_disabled;

const int MAX_ADS = 16;

uniform sampler2DArray ads : source_color, filter_nearest, repeat_enable;
uniform sampler2DArray ads_smooth : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 ad_params[MAX_ADS];      // x scroll m/s, y shine, z pulse
uniform int ad_count = 8;
uniform float board_length = 100.0;   // metres
uniform float board_height = 0.95;
uniform float ring_offset = 0.0;      // where this board starts along the whole ring, in metres
uniform float cell_width = 8.0;       // metres of board per ad panel
uniform vec2 led_res = vec2(384.0, 48.0);   // LEDs per panel (columns, rows)
uniform float hold = 9.0;             // seconds an ad stays up
uniform float transition = 0.9;       // seconds to change
uniform float stagger = 0.30;         // seconds of delay between neighbouring panels
uniform float glow = 2.0;
uniform float excite : hint_range(0.0, 1.0) = 0.0;   // goal: the whole ring strobes
uniform float clock_override = -1.0;  // >= 0 pins the board clock (tests and screenshots); normally the engine clock

float board_clock() { return clock_override >= 0.0 ? clock_override : TIME; }

float hash1(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
float hash2(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

// One LED's colour for ad `idx`. `led` is the integer LED column/row inside the panel,
// `fine` the same position unsnapped (used when the dots are too small to see).
vec3 ad_pixel(int idx, vec2 led, vec2 fine, float cid, float lod) {
	vec4 prm = ad_params[idx];
	float shift = floor(board_clock() * prm.x * led_res.x / cell_width);
	float shift_f = board_clock() * prm.x * led_res.x / cell_width;
	vec3 sharp = texture(ads, vec3((vec2(led.x + shift, led.y) + 0.5) / led_res, float(idx))).rgb;
	vec3 soft = texture(ads_smooth, vec3((vec2(fine.x + shift_f, fine.y)) / led_res, float(idx))).rgb;
	vec3 c = mix(sharp, soft, lod);
	float x_m = (fine.x / led_res.x + cid) * cell_width;
	// A soft diagonal band of light sweeping along the board.
	float band = fract(x_m * 0.035 - board_clock() * 0.45 + fine.y / led_res.y * 0.35);
	float shine = exp(-pow((band - 0.5) * 16.0, 2.0));
	c += (c * 0.9 + 0.12) * shine * prm.y;
	c *= 1.0 + prm.z * (0.28 * sin(board_clock() * 4.0 + cid * 1.7) + 0.12 * sin(board_clock() * 11.0));
	return c;
}

void fragment() {
	vec2 m = vec2(UV.x * board_length + ring_offset, UV.y * board_height);
	float cw = m.x / cell_width;
	float cid = floor(cw);
	float lu = fract(cw);

	// LED grid in the panel's own coordinates.
	vec2 fine = vec2(lu * led_res.x, UV.y * led_res.y);
	vec2 led = floor(fine);
	vec2 grid = fine - led - 0.5;
	// How many LEDs fit in one screen pixel: above ~0.6 the dot pattern cannot be resolved.
	float per_px = max(length(dFdx(fine)), length(dFdy(fine)));
	float lod = smoothstep(0.35, 0.9, per_px);
	float dots = smoothstep(0.56, 0.30, length(grid));
	float mask = mix(mix(0.06, 1.0, dots), 0.62, lod);

	// What this panel plays now, and next.
	float t = board_clock() + cid * stagger;
	float period = hold + transition;
	float cyc = floor(t / period);
	float p = clamp((t - cyc * period - hold) / transition, 0.0, 1.0);
	int n = max(ad_count, 1);
	int cur = int(mod(cid + cyc, float(n)));
	int nxt = int(mod(cid + cyc + 1.0, float(n)));
	int kind = int(floor(hash1(cyc * 3.7) * 4.0));

	vec3 col;
	if (p <= 0.0) {
		col = ad_pixel(cur, led, fine, cid, lod);
	} else if (kind == 0) {
		// Roll: the old ad slides up and out, the new one follows it in from below.
		float rows = floor(p * led_res.y);
		float sy = led.y + rows;
		if (sy < led_res.y) {
			col = ad_pixel(cur, vec2(led.x, sy), fine + vec2(0.0, p * led_res.y), cid, lod);
		} else {
			col = ad_pixel(nxt, vec2(led.x, sy - led_res.y), fine + vec2(0.0, p * led_res.y - led_res.y), cid, lod);
		}
	} else if (kind == 1) {
		// Wipe: a bright edge sweeps across the panel, revealing the new ad.
		float edge = p * (led_res.x + 16.0) - 8.0;
		if (led.x < edge) {
			col = ad_pixel(nxt, led, fine, cid, lod);
		} else {
			col = ad_pixel(cur, led, fine, cid, lod);
		}
		col += vec3(1.0) * smoothstep(5.0, 0.0, abs(led.x - edge));
	} else if (kind == 2) {
		// Dissolve: LEDs flip one by one in random order.
		if (hash2(led + cid * 17.0 + cyc) < p) {
			col = ad_pixel(nxt, led, fine, cid, lod);
		} else {
			col = ad_pixel(cur, led, fine, cid, lod);
		}
	} else {
		// Fade through black.
		if (p < 0.5) {
			col = ad_pixel(cur, led, fine, cid, lod) * (1.0 - 2.0 * p);
		} else {
			col = ad_pixel(nxt, led, fine, cid, lod) * (2.0 * p - 1.0);
		}
	}

	// A goal: the boards strobe white.
	float strobe = excite * step(0.5, fract(board_clock() * 3.0));
	col = mix(col, vec3(1.0, 0.97, 0.9), 0.55 * strobe);

	ALBEDO = vec3(0.01);
	ROUGHNESS = 0.6;
	EMISSION = col * mask * glow;
}

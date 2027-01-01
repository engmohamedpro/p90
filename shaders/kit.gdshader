shader_type spatial;
render_mode cull_disabled;

// Football kit shader. Patterns are drawn in BODY space: UV2 holds each vertex's bind-pose (x, y)
// in metres (see models/player/tooling/make_player_glb.py), so stripes and hoops stay put while
// the skeleton animates. COLOR carries per-vertex garment flags:
//   shirt : r = sleeve (0..1), g = collar (0..1)
//   shorts: g = outer-leg side (-1 inner .. +1 outer)
// Boot studs are marked with UV2.y < -5.
// Detail layers on top of the colour scheme (see detail_* functions below): knitted fabric and a tonal
// diamond jacquard, perforated side panels, a ribbed collar, a club crest and a sponsor line on the chest,
// the player's name and number on the back, a small number on the shorts, ribbed socks. Text comes from
// textures/kit_glyphs.png (tools/kit_assets/make_kit_assets.py), indexed 0-9, A-Z, then . - ' and blank.

uniform sampler2D kit_tex : filter_linear_mipmap, repeat_enable;
uniform int garment = 0;            // 0 shirt, 1 shorts, 2 socks, 3 boots
uniform int pattern = 0;            // shirt: 0 solid 1 stripes 2 hoops 3 halves 4 sash 5 pinstripe 6 centre band 7 chest band
uniform vec3 color_a : source_color = vec3(0.8, 0.05, 0.1);
uniform vec3 color_b : source_color = vec3(0.05, 0.1, 0.5);
uniform vec3 sleeve_color : source_color = vec3(0.8, 0.05, 0.1);
uniform vec3 collar_color : source_color = vec3(1.0);
uniform vec3 cuff_color : source_color = vec3(1.0);
uniform vec3 number_color : source_color = vec3(1.0);
uniform vec3 trim_color : source_color = vec3(1.0);   // shorts side panel / sock ring / boot sole
uniform vec3 band_color : source_color = vec3(1.0);   // waistband / sock top
uniform float stripe_width = 0.062;
uniform float band_width = 0.05;
uniform float hem_y = 0.66;
uniform float sock_top = 0.48;
uniform float roughness_value = 0.82;
uniform float far_lod = 0.0;        // 1 when the player is small on screen: skip fabric grain, perforations and all text/crest work

uniform sampler2D glyph_tex : filter_linear_mipmap, repeat_disable;
uniform int jersey_number = -1;
uniform int name_chars[12];
uniform int name_len = 0;
uniform int sponsor_chars[14];
uniform int sponsor_len = 0;
uniform int crest_chars[3];
uniform int crest_len = 0;
uniform vec3 crest_color_a : source_color = vec3(0.1, 0.1, 0.4);
uniform vec3 crest_color_b : source_color = vec3(1.0);
uniform vec3 sponsor_color : source_color = vec3(1.0);

varying vec2 pat;
varying vec4 flags;
varying vec3 onrm;

// Cloth: the loose hem of the shirt and the shorts trail behind the body (cloth_push, a world-space
// displacement driven by the player's velocity and acceleration on a spring) and ripple while it moves.
uniform vec3 cloth_push = vec3(0.0);
uniform float cloth_flutter = 0.0;
uniform float cloth_time = 0.0;
uniform float cloth_phase = 0.0;

void vertex() {
	pat = UV2;
	flags = COLOR;
	onrm = NORMAL;
	float w = 0.0;
	if (garment == 0) {
		w = smoothstep(1.28, 0.90, UV2.y) * (1.0 - COLOR.r);
	} else if (garment == 1) {
		w = smoothstep(1.10, 0.55, UV2.y);
	}
	if (w > 0.0) {
		w *= w * (3.0 - 2.0 * w) * 0.5 + w * 0.5;
		float rip = sin(cloth_time * 12.0 + UV2.x * 24.0 + UV2.y * 9.0 + cloth_phase)
				+ 0.5 * sin(cloth_time * 19.0 - UV2.x * 15.0 + UV2.y * 13.0);
		vec3 world_push = cloth_push * w;
		vec3 local_push = (inverse(MODEL_MATRIX) * vec4(world_push, 0.0)).xyz;
		VERTEX += local_push + NORMAL * rip * cloth_flutter * 0.011 * w;
	}
}

float aa_step(float edge, float v, float aa) {
	return smoothstep(edge - aa, edge + aa, v);
}

// 1 on every other band of width 1 along v, antialiased
float bands(float v) {
	float aa = fwidth(v) * 0.75 + 0.0001;
	float tri = abs(fract(v * 0.5) - 0.5) * 2.0;   // 1 at v = 0, 0 at v = 1, period 2
	return aa_step(0.5, tri, aa);
}

// ---------------------------------------------------------------------------------------- text
const vec2 CELLS = vec2(8.0, 5.0);

// One glyph of the atlas; q is the position inside the cell (0..1), dq its screen derivatives.
float glyph(int c, vec2 q, vec2 dqx, vec2 dqy) {
	if (c < 0 || c > 38) return 0.0;
	vec2 inside = step(vec2(0.0), q) * step(q, vec2(1.0));
	vec2 cell = vec2(float(c % 8), float(c / 8));
	vec2 qq = clamp(q, vec2(0.0), vec2(1.0));
	vec2 uv = (cell + vec2(qq.x, 1.0 - qq.y)) / CELLS;
	return textureGrad(glyph_tex, uv, dqx / CELLS, dqy / CELLS).r * inside.x * inside.y;
}

// A run of characters centred on `at`, `h` tall, laid out along `dir` (+1 reads along +x, -1 along -x).
// width/height of a glyph cell is 0.75.
float text_run(int which, int n, vec2 p, vec2 at, float h, float dir) {
	float cw = h * 0.75 * 0.86;
	float t = (dir * (p.x - at.x)) / cw + float(n) * 0.5;
	float v = (p.y - at.y) / h + 0.5;
	int i = int(floor(t));
	if (n <= 0 || i < 0 || i >= n) return 0.0;
	int c = which == 0 ? name_chars[i] : (which == 1 ? sponsor_chars[i] : crest_chars[i]);
	vec2 q = vec2(fract(t), v);
	vec2 dqx = vec2(dFdx(t), dFdx(v));
	vec2 dqy = vec2(dFdy(t), dFdy(v));
	return glyph(c, q, dqx, dqy);
}

// The jersey number: one or two digits, `h` tall, centred on `at`.
float number_run(int num, vec2 p, vec2 at, float h, float dir) {
	if (num < 0) return 0.0;
	int n = num > 9 ? 2 : 1;
	float cw = h * 0.75 * 0.9;
	float t = (dir * (p.x - at.x)) / cw + float(n) * 0.5;
	float v = (p.y - at.y) / h + 0.5;
	int i = int(floor(t));
	if (i < 0 || i >= n) return 0.0;
	int d = (n == 2 && i == 0) ? num / 10 : num % 10;
	vec2 q = vec2(fract(t), v);
	return glyph(d, q, vec2(dFdx(t), dFdx(v)), vec2(dFdy(t), dFdy(v)));
}

// ------------------------------------------------------------------------------------- fabric
// Diamond jacquard, tonal (about 4 percent), plus a knit that only resolves close up.
float fabric_tone(vec2 p, float rib_dir) {
	float fw = max(fwidth(p.x), fwidth(p.y));
	vec2 g = abs(fract(p * 17.0) - 0.5);
	float diamond = smoothstep(0.30, 0.34, g.x + g.y) - 0.5;
	float knit = sin(p.x * 1500.0) * sin(p.y * 1800.0 + p.x * 300.0);
	float near = 1.0 - smoothstep(0.0007, 0.0024, fw);
	float mid = 1.0 - smoothstep(0.004, 0.02, fw);
	return diamond * 0.032 * mid + knit * 0.035 * near;
}

// A shield, 0 outside, 1 inside; p in metres from the centre, r the half width.
float shield(vec2 p, float r, float aa) {
	vec2 q = vec2(abs(p.x) / r, p.y / r);
	float top = step(q.y, 0.75);
	float edge = 1.0 - smoothstep(0.0, aa / r, max(q.x - 1.0, q.y - 0.8));
	// lower half narrows to a point
	float lower = 1.0 - smoothstep(0.0, aa / r, q.x - (1.0 + q.y * 1.15) * 0.97 - 0.0);
	float body = q.y > 0.0 ? edge : lower;
	return clamp(body * step(-1.25, q.y), 0.0, 1.0);
}

// Three slanted bars: the maker's mark. Generic, not any real brand.
float maker_mark(vec2 p, float s, float aa) {
	vec2 q = p / s;
	float slant = q.x * 0.9 + q.y;
	float bars = abs(fract(slant * 1.7 + 0.5) - 0.5);
	float inside = step(abs(q.x), 1.0) * step(abs(q.y), 0.7);
	return (1.0 - smoothstep(0.17 - aa, 0.17 + aa, bars)) * inside * step(-0.3, slant) * step(slant, 1.2);
}

void fragment() {
	float lum = dot(texture(kit_tex, UV).rgb, vec3(0.299, 0.587, 0.114));
	vec3 col = color_a;
	float rough = roughness_value;
	float metal = 0.0;
	float x = pat.x;
	float y = pat.y;
	float front = step(0.0, onrm.x);
	float dir = front > 0.5 ? 1.0 : -1.0;          // text reads along +x seen from the front, -x from behind
	float px = max(fwidth(x), 0.0004);

	if (garment == 0) {
		float aa = fwidth(x) * 0.75 + 0.0001;
		if (pattern == 1) {
			col = mix(color_b, color_a, bands(x / stripe_width));
		} else if (pattern == 2) {
			col = mix(color_b, color_a, bands((y - 1.2) / stripe_width));
		} else if (pattern == 3) {
			col = mix(color_b, color_a, aa_step(0.0, x, aa));
		} else if (pattern == 4) {
			float d = abs(x + (y - 1.3) * 0.85);
			col = mix(color_a, color_b, 1.0 - aa_step(band_width, d, aa * 1.3));
		} else if (pattern == 5) {
			float v = x / 0.032;
			float line = aa_step(0.9, abs(fract(v) - 0.5) * 2.0, fwidth(v) * 0.75 + 0.0001);
			col = mix(color_a, color_b, line);
		} else if (pattern == 6) {
			col = mix(color_a, color_b, 1.0 - aa_step(band_width, abs(x), aa));
		} else if (pattern == 7) {
			float h = 1.0 - aa_step(band_width, abs(y - 1.27), fwidth(y) * 0.75 + 0.0001);
			col = mix(color_a, color_b, h);
		}
		float sleeve = smoothstep(0.35, 0.65, flags.r);
		col = mix(col, sleeve_color, sleeve);
		// two cuff bands
		float cuff_edge = abs(x);
		float cuff1 = sleeve * aa_step(0.335, cuff_edge, aa) * (1.0 - aa_step(0.352, cuff_edge, aa));
		float cuff2 = sleeve * aa_step(0.362, cuff_edge, aa);
		col = mix(col, number_color, cuff1);
		col = mix(col, cuff_color, cuff2);
		// ribbed collar with a thin inner line
		float collar = smoothstep(0.5, 0.75, flags.g);
		col = mix(col, collar_color, collar);
		col *= 1.0 - 0.10 * smoothstep(0.30, 0.45, flags.g) * (1.0 - smoothstep(0.5, 0.62, flags.g));
		// side panels: mesh with perforations, under the arm down to the hem
		float torso = 1.0 - sleeve;
		float panel = aa_step(0.145, abs(x), px * 1.5) * (1.0 - aa_step(0.215, abs(x), px * 1.5)) * (1.0 - aa_step(1.285, y, px * 1.5));
		vec2 dots = fract(vec2(x, y) * 135.0) - 0.5;
		float hole = 1.0 - smoothstep(0.20, 0.30, length(dots));
		float dots_vis = 1.0 - smoothstep(0.0012, 0.004, max(fwidth(x), fwidth(y)));
		col *= 1.0 - panel * (0.07 + 0.30 * hole * dots_vis * (1.0 - far_lod)) * torso;
		float seam = (1.0 - smoothstep(0.0, 0.003 + px, abs(abs(x) - 0.145))) + (1.0 - smoothstep(0.0, 0.003 + px, abs(abs(x) - 0.215)));
		col *= 1.0 - 0.12 * seam * torso * (1.0 - aa_step(1.285, y, px));
		// hem band
		col *= 1.0 - 0.10 * (1.0 - smoothstep(0.0, 0.004 + px, abs(y - 0.925)));
		if (far_lod < 0.5) {
			col += fabric_tone(vec2(x, y), 0.0) * col;
		}
		// front: crest on the left chest (wearer's left is +x), maker's mark on the right, sponsor across the chest
		float on_chest = torso * (1.0 - collar) * step(abs(x), 0.15);
		if (far_lod > 0.5) {
			// small on screen: the crest and text are a few pixels
		} else if (front > 0.5) {
			vec2 c1 = vec2(x - 0.083, y - 1.272);
			float sh = shield(c1, 0.037, px) * on_chest;
			float ring = shield(c1, 0.0305, px);
			col = mix(col, crest_color_b, sh);
			col = mix(col, crest_color_a, ring * sh);
			float initials = text_run(2, crest_len, vec2(x, y), vec2(0.083, 1.287), 0.024, 1.0);
			col = mix(col, crest_color_b, initials * sh);
			float mark = maker_mark(vec2(x + 0.085, y - 1.28), 0.034, px) * on_chest;
			col = mix(col, number_color, mark);
			float sp = text_run(1, sponsor_len, vec2(x, y), vec2(0.0, 1.16), 0.044, 1.0) * torso * (1.0 - collar) * step(abs(x), 0.2);
			col = mix(col, sponsor_color, sp);
		} else {
			// back: NAME above the number, both across the shoulder blades
			float on_back = torso * step(abs(x), 0.16);
			float nm = text_run(0, name_len, vec2(x, y), vec2(0.0, 1.345), 0.045, -1.0) * on_back;
			float num = number_run(jersey_number, vec2(x, y), vec2(0.0, 1.17), 0.21, -1.0) * on_back;
			col = mix(col, number_color, max(nm, num));
		}
		rough = 0.72 + 0.12 * hole * panel * dots_vis;
	} else if (garment == 1) {
		float side = smoothstep(0.55, 0.75, flags.g) * step(0.0, 1.085 - y);
		col = mix(color_a, trim_color, side);
		// two thin pin stripes just inside the side panel
		float pin = (1.0 - smoothstep(0.0, 0.0025 + px, abs(abs(x) - 0.205))) * step(y, 1.0) * step(0.7, y);
		col = mix(col, trim_color, pin * (1.0 - side) * 0.9);
		float waist = aa_step(1.085 - 0.045, y, px * 0.75);
		col = mix(col, band_color, waist);
		col *= 1.0 - 0.10 * (1.0 - smoothstep(0.0, 0.003 + px, abs(y - (1.085 - 0.045))));
		float hem = 1.0 - aa_step(hem_y + 0.022, y, px * 0.75);
		col = mix(col, trim_color, hem * 0.9);
		if (far_lod < 0.5) {
			col += fabric_tone(vec2(x, y), 0.0) * col;
		}
		if (far_lod < 0.5 && front > 0.5) {
			// drawstring: two cords and a knot at the centre of the waistband
			float cord = (1.0 - smoothstep(0.0, 0.0022 + px, abs(abs(x) - 0.012))) * aa_step(1.04, y, px) * (1.0 - aa_step(1.075, y, px));
			float knot = 1.0 - smoothstep(0.006, 0.0085 + px, length(vec2(x, y - 1.04)));
			col = mix(col, vec3(0.93), max(cord, knot) * 0.95);
			// number on the wearer's left thigh, maker's mark on the right
			float sn = number_run(jersey_number, vec2(x, y), vec2(0.115, 0.88), 0.075, 1.0) * (1.0 - side);
			col = mix(col, number_color, sn);
			float mk = maker_mark(vec2(x + 0.115, y - 0.90), 0.018, px) * (1.0 - side);
			col = mix(col, number_color, mk);
		}
		rough = 0.78;
	} else if (garment == 2) {
		float top = aa_step(sock_top - 0.055, y, px * 0.75);
		float ring = aa_step(sock_top - 0.095, y, 0.002) * (1.0 - aa_step(sock_top - 0.078, y, 0.002));
		col = mix(color_a, trim_color, ring);
		col = mix(col, band_color, top);
		// vertical ribs, a touch darker over the calf, and a folded cuff line
		float rib = sin(x * 900.0) * (1.0 - smoothstep(0.0015, 0.005, fwidth(x)));
		col *= 1.0 + 0.045 * rib;
		col *= 1.0 - 0.10 * smoothstep(0.30, 0.14, y);
		col *= 1.0 - 0.14 * (1.0 - smoothstep(0.0, 0.003 + px, abs(y - (sock_top - 0.055))));
		rough = 0.9;
	} else {
		bool stud = y < -5.0;
		float upper = clamp(lum / 0.16, 0.8, 1.2);
		float z = flags.r;
		float plate = 1.0 - aa_step(-0.004, y, 0.003);
		float line = aa_step(-0.004, y, 0.002) * (1.0 - aa_step(0.004, y, 0.002));
		float heel = (1.0 - aa_step(-0.018, z, 0.006)) * aa_step(0.03, y, 0.004);
		col = color_a;
		col = mix(col, trim_color, max(plate, heel * 0.9));
		col = mix(col, trim_color * 0.55, line * 0.7);
		// a speckled knit upper and a darker toe cap
		float speck = sin(x * 700.0) * sin(y * 700.0) * (1.0 - smoothstep(0.0015, 0.005, fwidth(y)));
		col *= 1.0 + 0.05 * speck * (1.0 - plate);
		if (stud) {
			col = trim_color * 0.8;
			metal = 0.35;
			rough = 0.4;
		} else {
			rough = 0.42;
		}
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.4;
	RIM = 0.28;
	RIM_TINT = 0.7;
}

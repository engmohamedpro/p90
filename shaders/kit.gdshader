shader_type spatial;
render_mode cull_disabled;

// Football kit shader. Patterns are drawn in BODY space: UV2 holds each vertex's bind-pose (x, y)
// in metres (see models/P90_Character/Tooling/football_kit.py), so stripes and hoops stay put while
// the skeleton animates. COLOR carries per-vertex garment flags:
//   shirt : r = sleeve (0..1), g = collar (0..1)
//   shorts: g = outer-leg side (-1 inner .. +1 outer)
// Boot studs are marked with UV2.y < -5.
// The baked texture is only used for details the artwork already has: the shirt number, the dark
// sole/stripe of the boots, and to hide the shirt's buttons.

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

varying vec2 pat;
varying vec4 flags;

// Cloth: the loose hem of the shirt and the shorts trail behind the body (cloth_push, a world-space
// displacement driven by the player's velocity and acceleration on a spring) and ripple while it moves.
uniform vec3 cloth_push = vec3(0.0);
uniform float cloth_flutter = 0.0;
uniform float cloth_time = 0.0;
uniform float cloth_phase = 0.0;

void vertex() {
	pat = UV2;
	flags = COLOR;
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

void fragment() {
	vec4 tex = texture(kit_tex, UV);
	float lum = dot(tex.rgb, vec3(0.299, 0.587, 0.114));
	float mx = max(tex.r, max(tex.g, tex.b));
	float mn = min(tex.r, min(tex.g, tex.b));
	float trim_mask = smoothstep(0.30, 0.42, (mx - mn) / max(mx, 0.001)) * step(0.5, tex.a);
	vec3 col = color_a;
	float rough = roughness_value;
	float metal = 0.0;
	float x = pat.x;
	float y = pat.y;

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
		float cuff = sleeve * aa_step(0.345, abs(x), aa);
		col = mix(col, cuff_color, cuff);
		col = mix(col, collar_color, smoothstep(0.55, 0.8, flags.g));
		// the printed number: the artwork's trim colour on the torso only
		float number = trim_mask * (1.0 - sleeve) * (1.0 - smoothstep(0.2, 0.5, flags.g)) * step(y, 1.5);
		col = mix(col, number_color, number);
		rough = 0.78;
	} else if (garment == 1) {
		float side = smoothstep(0.78, 0.84, flags.g) * step(0.0, 1.085 - y);
		col = mix(color_a, trim_color, side);
		float waist = aa_step(1.085, y, fwidth(y) * 0.75 + 0.0001);
		col = mix(col, band_color, waist);
		float hem = 1.0 - aa_step(hem_y + 0.022, y, fwidth(y) * 0.75 + 0.0001);
		col = mix(col, trim_color, hem * 0.9);
		rough = 0.8;
	} else if (garment == 2) {
		float top = aa_step(sock_top - 0.055, y, fwidth(y) * 0.75 + 0.0001);
		float ring = aa_step(sock_top - 0.095, y, 0.002) * (1.0 - aa_step(sock_top - 0.078, y, 0.002));
		col = mix(color_a, trim_color, ring);
		col = mix(col, band_color, top);
		rough = 0.9;
	} else {
		bool stud = y < -5.0;
		float upper = clamp(lum / 0.16, 0.8, 1.2);
		float z = flags.r;
		// sole plate (everything near the bottom), a thin line above it, and a heel tab
		float plate = 1.0 - aa_step(-0.004, y, 0.003);
		float line = aa_step(-0.004, y, 0.002) * (1.0 - aa_step(0.004, y, 0.002));
		float heel = (1.0 - aa_step(-0.018, z, 0.006)) * aa_step(0.03, y, 0.004);
		col = color_a * upper;
		col = mix(col, trim_color, max(plate, heel * 0.9));
		col = mix(col, trim_color * 0.55, line * 0.7);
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
	SPECULAR = 0.35;
	RIM = 0.2;
	RIM_TINT = 0.6;
}

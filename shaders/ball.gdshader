// A 32-panel match ball drawn analytically on a sphere: 12 pentagons and 20
// hexagons of a truncated icosahedron, with sewn seams, dimpled leather and an
// original navy and orange print. No texture, so it stays sharp at any zoom.
shader_type spatial;

uniform vec3 shell : source_color = vec3(0.92, 0.85, 0.16);
uniform vec3 navy : source_color = vec3(0.06, 0.10, 0.28);
uniform vec3 accent : source_color = vec3(0.88, 0.18, 0.28);
uniform vec3 stitch : source_color = vec3(0.36, 0.37, 0.32);

const float PHI = 1.6180339887;
const float INV = 0.6180339887;
// Distance from the centre to a pentagon and to a hexagon face (edge = 1).
const float PENT = 2.327;
const float HEX = 2.267;

varying vec3 local;

void vertex() {
	local = VERTEX;
}

// Keeps the two nearest faces: first and second are directions divided by height.
void face(vec3 n, vec3 c, float h, bool pent, inout float best, inout float next,
		inout vec3 first, inout vec3 second, inout float is_pent, inout vec3 five, inout float near) {
	vec3 axis = normalize(c);
	float f = dot(n, axis) / h;
	if (pent && dot(n, axis) > near) {
		near = dot(n, axis);
		five = axis;
	}
	if (f > best) {
		next = best;
		second = first;
		best = f;
		first = axis / h;
		is_pent = pent ? 1.0 : 0.0;
	} else if (f > next) {
		next = f;
		second = axis / h;
	}
}

void fragment() {
	vec3 n = normalize(local);
	float best = -10.0;
	float next = -10.0;
	float near = -10.0;
	float is_pent = 0.0;
	vec3 first = vec3(0.0);
	vec3 second = vec3(0.0);
	vec3 five = vec3(0.0, 1.0, 0.0);
	for (int i = 0; i < 4; i++) {
		float a = (i & 1) == 0 ? -1.0 : 1.0;
		float b = (i & 2) == 0 ? -1.0 : 1.0;
		face(n, vec3(0.0, a, b * PHI), PENT, true, best, next, first, second, is_pent, five, near);
		face(n, vec3(a, b * PHI, 0.0), PENT, true, best, next, first, second, is_pent, five, near);
		face(n, vec3(b * PHI, 0.0, a), PENT, true, best, next, first, second, is_pent, five, near);
		face(n, vec3(a * INV, 0.0, b * PHI), HEX, false, best, next, first, second, is_pent, five, near);
		face(n, vec3(b * PHI, a * INV, 0.0), HEX, false, best, next, first, second, is_pent, five, near);
		face(n, vec3(0.0, b * PHI, a * INV), HEX, false, best, next, first, second, is_pent, five, near);
	}
	for (int i = 0; i < 8; i++) {
		vec3 c = vec3((i & 1) == 0 ? -1.0 : 1.0, (i & 2) == 0 ? -1.0 : 1.0, (i & 4) == 0 ? -1.0 : 1.0);
		face(n, c, HEX, false, best, next, first, second, is_pent, five, near);
	}
	vec3 inward = first - second;
	float seam = (best - next) / max(length(inward), 1e-5);   // radians to the seam
	inward = normalize(inward - n * dot(inward, n));
	float pixel = clamp(fwidth(seam), 0.002, 0.05);

	// Print: a five-bladed swirl round every pentagon.
	vec3 helper = abs(five.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 u = normalize(cross(helper, five));
	vec3 v = cross(five, u);
	float radius = acos(clamp(dot(n, five), -1.0, 1.0));
	float around = atan(dot(n, v), dot(n, u)) / TAU * 5.0;
	float blade = fract(around - radius * 3.4);
	float band = smoothstep(0.34, 0.34 + pixel, radius) * (1.0 - smoothstep(0.58 - blade * 0.16, 0.58 - blade * 0.16 + pixel, radius));
	vec3 colour = mix(shell, mix(accent, navy, step(0.62, blade)), band * step(0.28, blade));
	colour = mix(colour, navy, is_pent);

	float line = 1.0 - smoothstep(0.011 - pixel * 0.5, 0.011 + pixel, seam);
	colour = mix(colour, stitch, line * 0.85);
	ALBEDO = colour;

	// Relief: each panel rounds off into its seams, over a fine grain.
	float slope = (1.0 - smoothstep(0.004, 0.075, seam)) * smoothstep(0.0, 0.012, seam) * 0.75;
	float fine = clamp(1.0 - length(fwidth(n)) * 45.0, 0.0, 1.0);
	vec3 grain = vec3(sin(n.y * 190.0 + n.z * 40.0), sin(n.z * 190.0 + n.x * 40.0), sin(n.x * 190.0 + n.y * 40.0)) * 0.04 * fine;
	vec3 tilt = mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * (grain - inward * slope));
	NORMAL = normalize(NORMAL + tilt / max(length(mat3(MODEL_MATRIX) * n), 1e-5));
	ROUGHNESS = mix(0.3, 0.75, line);
	SPECULAR = 0.55;
	AO = 1.0 - line * 0.35;
}

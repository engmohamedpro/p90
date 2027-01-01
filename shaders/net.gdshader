// Lit procedural square-mesh goal net: gives where the ball hits it and swings back.
// COLOR.r holds how free a vertex is (0 where tied to the frame/ground, 1 in the middle).
// UV carries physical metres along the panel so the square cord grid stays uniform and anti-aliased.
shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_never;

uniform vec4 cord : source_color = vec4(0.95, 0.96, 0.97, 0.78);
uniform vec3 hit_at = vec3(0.0);
uniform float push = 0.0;       // metres of displacement at the point of impact
uniform float hit_time = 0.0;   // seconds since impact; drives the travelling net wave
uniform vec3 contact_at = vec3(0.0);       // the ball pressing into the net
uniform vec3 contact_normal = vec3(1.0, 0.0, 0.0);
uniform float contact_push = 0.0;         // metres the cords are stretched
uniform float mesh_scale = 10.5; // square cells per metre

void vertex() {
	float d = distance(VERTEX, hit_at);
	float free_edge = COLOR.r;
	float local_cup = exp(-d * d / 0.42);
	float wave_front = d - hit_time * 3.15;
	float travelling_wave = exp(-abs(wave_front) * 2.8) * sin(wave_front * 8.0 - hit_time * 7.5);
	float settling_wave = exp(-d * 1.15) * sin(hit_time * 10.5 - d * 3.2);
	float displacement = push * (local_cup * exp(-hit_time * 2.0) + travelling_wave * 0.22 + settling_wave * 0.08);
	float cd = distance(VERTEX, contact_at);
	// A deep pocket round the ball that drags the cords about it, only on the panel it hits.
	float facing = max(0.0, dot(NORMAL, contact_normal));
	float pocket = contact_push * (0.7 * exp(-cd * cd / 0.12) + 0.3 * exp(-cd * cd / 1.4));
	// A hanging net sags a little under its own weight.
	float sag = 0.05 * free_edge;
	VERTEX += NORMAL * (displacement + pocket * facing) * min(1.0, free_edge * 1.6);
	VERTEX.y -= sag * max(0.0, NORMAL.y);
}

void fragment() {
	vec2 p = UV * mesh_scale;
	vec2 f = abs(fract(p) - 0.5);
	float dist_to_cord = min(0.5 - f.x, 0.5 - f.y);
	float px = max(fwidth(p.x), fwidth(p.y));
	float thickness = 0.072;
	float net_alpha = 1.0 - smoothstep(thickness - px * 0.6, thickness + px * 0.85, dist_to_cord);
	float cord_highlight = 1.0 - smoothstep(thickness * 0.35, thickness * 1.35, dist_to_cord);
	ALBEDO = cord.rgb * (0.88 + cord_highlight * 0.12);
	ROUGHNESS = 0.5;
	SPECULAR = 0.42;
	ALPHA = net_alpha * cord.a;
}

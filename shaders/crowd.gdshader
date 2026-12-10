// Instanced spectators. One draw call for every fan: the colour of the shirt comes
// from the instance, the head is the top of the mesh, and the sway, the jumping and
// the camera flashes are computed here from a per-fan phase, so the CPU does nothing per frame.
shader_type spatial;
// The fans are a few pixels tall, so per-pixel lighting from up to eight floodlights plus a shadow
// lookup per fragment was pure waste: light them per vertex, with no shadow or specular work.
render_mode cull_back, vertex_lighting, shadows_disabled, specular_disabled, diffuse_lambert;

uniform float excite : hint_range(0.0, 1.0) = 0.0;   // 0 calm, 1 goal celebration
uniform float sway_speed = 1.6;
uniform float brightness : hint_range(0.0, 2.0) = 0.4;   // stands are lit by the floodlights; keep the crowd darker than the pitch
uniform float flashes : hint_range(0.0, 4.0) = 0.0;      // 0 = no camera flashes
uniform vec3 skin_a : source_color = vec3(0.60, 0.45, 0.36);
uniform vec3 skin_b : source_color = vec3(0.43, 0.31, 0.24);
uniform vec3 skin_c : source_color = vec3(0.74, 0.59, 0.49);

varying vec3 shirt;
varying float head;
varying float tone;
varying float fan_phase;

void vertex() {
	float phase = INSTANCE_CUSTOM.x * 6.2831853;
	float jumper = INSTANCE_CUSTOM.y;                    // 0..1, how keen this fan is
	tone = INSTANCE_CUSTOM.z;
	fan_phase = INSTANCE_CUSTOM.x;
	shirt = COLOR.rgb;
	head = step(0.71, VERTEX.y);
	float calm = 0.015 + 0.01 * sin(TIME * 0.7 + phase);
	float lively = excite * (0.05 + 0.06 * jumper);
	VERTEX.x += sin(TIME * sway_speed + phase) * (calm + lively) * max(VERTEX.y, 0.0);
	float hop = max(0.0, sin(TIME * (4.0 + 3.0 * jumper) + phase));
	VERTEX.y += excite * jumper * hop * 0.28;
}

void fragment() {
	vec3 skin = tone < 0.34 ? skin_a : (tone < 0.67 ? skin_b : skin_c);
	ALBEDO = mix(shirt, skin, head) * brightness;
	ROUGHNESS = 1.0;
	// Phone and camera flashes: each fan gets a chance every fifth of a second, a few fans
	// at a time when calm and a lot of them right after a goal. The flash fades inside its slot.
	// Skipped entirely (no sin/fract per fragment) while the flashes are switched off.
	if (flashes > 0.0) {
		float clock = TIME * 5.0 + fan_phase * 97.0;
		float slot = floor(clock);
		float chance = fract(sin(slot * 12.9898 + fan_phase * 78.233) * 43758.5453);
		float rate = (0.004 + 0.05 * excite) * flashes;
		float flash = step(1.0 - rate, chance) * (1.0 - fract(clock)) * head;
		EMISSION = vec3(flash * 9.0);
	}
}

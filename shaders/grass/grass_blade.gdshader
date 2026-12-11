// P90 3D grass blades, drawn by MultiMeshInstance3D chunks (scripts/grass/grass_lod_controller.gd).
//
// The tuft mesh (scripts/grass/grass_blade_mesh.gd) holds several blade shapes; UV.y runs 0 at the
// root to 1 at the tip, COLOR.r is a per-blade tint. Every chunk shares one MultiMesh, so all the
// per-instance variety comes from a hash of the instance's world position:
//   - an extra random yaw, height and tint;
//   - the lean of the mown band it stands in (same mow_lean() as the turf, so stripes agree);
//   - thinning with distance: an instance survives while its hash is below the density at its
//     distance, and shrinks to nothing just before it goes, so nothing pops;
//   - fewer, shorter blades on worn or thin turf, none outside the boards.
// Colour is the turf colour under the blade (turf_common.gdshaderinc), so blades sit in the
// surface instead of floating on it. Opaque, no alpha test, no shadow casting: cheap on tile GPUs.
shader_type spatial;
render_mode cull_disabled, world_vertex_coords, diffuse_lambert_wrap;

#include "res://shaders/grass/turf_common.gdshaderinc"

uniform float blade_height_scale = 1.0;     // 1.0 = mesh height (about 30-45 mm, a match-day cut)
uniform float lean_strength = 0.55;         // how far a tip leans along the mowing direction, x height
uniform float wind_strength = 0.12;         // tip sway, x height
uniform float wind_speed = 1.3;
uniform float fade_start = 3.0;             // metres from the camera where thinning begins (set by the LOD controller)
uniform float fade_end = 9.0;               // metres where the last blade is gone
uniform float lod_switch = 4.0;             // metres where LOD0 chunks become LOD1 chunks
uniform float lod_keep = 0.4;               // LOD1 instance count / LOD0 instance count
uniform float instance_total = 450.0;       // LOD0 instance count
uniform float root_shade = 0.62;            // self-shadowing at the base of the sward
uniform float soften_normals : hint_range(0.0, 1.0) = 0.62;   // bend normals up so blades light like the turf

varying vec3 v_colour;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 field = origin.xz;
	vec2 h = turf_hash22(field * 7.31 + vec2(3.1, 1.7));
	vec3 camera_world = INV_VIEW_MATRIX[3].xyz;
	float distance_to_camera = length(camera_world - origin);

	// Thinning with distance, wear and density variation.
	float clumps = textureLod(noise, ROT_A * field * 0.15 + vec2(0.31, 0.77), 0.0).b;
	float patches = textureLod(noise, ROT_B * field * 0.06 + vec2(0.57, 0.19), 0.0).g;
	float drift = textureLod(noise, field * 0.03 + vec2(0.21, 0.63), 0.0).g;
	float thin = smoothstep(0.58, 0.85, clumps * 0.55 + patches * 0.45) * density_variation;
	float traffic = pitch_traffic(field);
	float wear = clamp(traffic * (0.55 + 0.9 * patches) * surface_wear * 2.2, 0.0, 0.6);
	float survive = 1.0 - smoothstep(fade_start, fade_end, distance_to_camera);
	survive *= (1.0 - thin * 0.6) * (1.0 - wear * 0.7) * turf_inside(field);
	float grow = clamp((survive - h.x) * 8.0, 0.0, 1.0);        // 0 = gone, ramps up as it appears

	// LOD0 -> LOD1 hand-over. LOD1 chunks hold the first lod_keep of LOD0's instances and the first
	// blades of each tuft, so just before the switch distance the instances and blades LOD1 lacks
	// shrink away, and the switch itself changes nothing visible.
	float switch_fade = smoothstep(lod_switch * 0.7, lod_switch, distance_to_camera);
	float rank = float(INSTANCE_ID) / max(instance_total, 1.0);
	float lod_grow = rank < lod_keep ? 1.0 : 1.0 - switch_fade;
	grow *= lod_grow * (1.0 - COLOR.b * switch_fade);

	// Local offset from the instance origin, with an extra random yaw.
	vec3 local = VERTEX - origin;
	float angle = h.y * 6.2832;
	float c = cos(angle);
	float s = sin(angle);
	local.xz = vec2(c * local.x - s * local.z, s * local.x + c * local.z);
	vec3 n = NORMAL;
	n.xz = vec2(c * n.x - s * n.z, s * n.x + c * n.z);

	float t = UV.y;
	float height_mul = blade_height_scale * mix(0.8, 1.2, fract(h.x * 13.7 + h.y * 7.1)) * (1.0 - wear * 0.4) * grow;
	local.y *= height_mul;
	local.xz *= mix(0.6, 1.0, grow);
	float blade_height = local.y / max(t, 0.05);

	// Mowing lean, plus a slow sway.
	vec2 lean = mow_lean(field, 0.0, patches);
	float bend = t * t * blade_height;
	vec2 sway = vec2(sin(TIME * wind_speed + dot(field, vec2(0.61, 0.37)) * 1.7),
		sin(TIME * wind_speed * 0.83 + dot(field, vec2(-0.29, 0.71)) * 1.3));
	local.xz += (lean * lean_strength + sway * wind_strength) * bend;
	VERTEX = origin + local;
	NORMAL = normalize(mix(normalize(n), vec3(0.0, 1.0, 0.0), soften_normals));

	// Colour: the turf under this blade, as the camera sees it, then per-blade tint.
	vec3 view_dir = normalize(origin - camera_world);
	float grazing = 1.0 - clamp(-view_dir.y, 0.0, 1.0);
	float stripe = mow_stripe(lean, field, camera_world, grazing);
	vec3 turf = turf_hue(mix(grass_dark, grass_light, stripe), drift, 0.5);
	turf *= 1.0 + (clumps - 0.5) * 0.12;
	turf = mix(turf, grass_dry, thin * 0.3);
	turf = mix(turf, grass_worn, wear * 0.6);
	float line = pitch_line_cover(pitch_line_distance(field), 0.0);
	turf = mix(turf, line_color * 0.96, line * 0.92);
	v_colour = turf * mix(0.9, 1.1, COLOR.r);
}

void fragment() {
	float t = UV.y;
	// Godot flips the normal of back faces when culling is off; the blade normals are already bent
	// up towards the sky, so undo that, or the back of every blade would face the ground and go black.
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	// Darker in the sward, a touch lighter and warmer at the cut tips.
	vec3 colour = v_colour * mix(root_shade, 1.12, smoothstep(0.0, 0.85, t));
	colour = mix(colour, colour * vec3(1.07, 1.05, 0.86), smoothstep(0.7, 1.0, t) * 0.45);
	ALBEDO = colour * (1.0 - flat_light);
	EMISSION = colour * flat_light;
	float dew = clamp(moisture * 0.9 + 0.04, 0.0, 1.0);
	ROUGHNESS = mix(0.7, 0.55, dew);
	SPECULAR = 0.28 + dew * 0.15;
}

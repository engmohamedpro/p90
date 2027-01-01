shader_type spatial;
render_mode unshaded, cull_disabled;

// Static crowd photo, repeated. Near the joins it fades into a second, shifted and mirrored
// copy (which has no joins), so there is no seam and no butterfly pattern.
// UV counts photos: one unit is one whole copy in each direction.
uniform sampler2D photo : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 crop;
uniform float tint = 1.0;

void fragment() {
	vec2 dx = dFdx(UV) * crop.zw;
	vec2 dy = dFdy(UV) * crop.zw;
	vec2 plain = fract(UV);
	vec2 other = vec2(1.0) - abs(mod(UV + vec2(0.47, 0.41), vec2(2.0)) - vec2(1.0));
	vec2 inside = smoothstep(vec2(0.0), vec2(0.12), min(plain, vec2(1.0) - plain));
	vec3 a = textureGrad(photo, crop.xy + plain * crop.zw, dx, dy).rgb;
	vec3 b = textureGrad(photo, crop.xy + other * crop.zw, dx, dy).rgb;
	ALBEDO = mix(b, a, inside.x * inside.y) * tint;
}

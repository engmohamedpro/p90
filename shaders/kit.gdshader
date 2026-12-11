shader_type spatial;
render_mode cull_disabled;

// Recolours the baked P90 kit textures (charcoal base + gold trim) per team.
// The artwork is split by saturation: the grey-ish base becomes `base_color`, the
// saturated gold trim and the printed number become `trim_color`. The source
// luminance is kept, so seams, hems and fabric shading survive the recolour.
// The texture is sampled raw (sRGB-encoded) on purpose: the split and the luminance
// ratios are calibrated in that space; only the final colours are linear.

uniform sampler2D kit_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 base_color : source_color = vec3(0.02);
uniform vec3 trim_color : source_color = vec3(0.8);
uniform float base_ref = 0.16;   // sRGB luminance of the original base colour
uniform float trim_ref = 0.64;   // sRGB luminance of the original trim colour
uniform float roughness_value = 0.84;
uniform float rim_amount = 0.28;

void fragment() {
	vec4 tex = texture(kit_tex, UV);
	// Stretched geometry can land on the transparent padding between UV islands: treat it as plain base cloth.
	vec3 t = mix(vec3(0.15, 0.157, 0.18), tex.rgb, step(0.5, tex.a));
	float mx = max(t.r, max(t.g, t.b));
	float mn = min(t.r, min(t.g, t.b));
	float sat = (mx - mn) / max(mx, 0.001);
	float trim_mask = smoothstep(0.30, 0.42, sat);
	float lum = dot(t, vec3(0.299, 0.587, 0.114));
	vec3 base = base_color * clamp(lum / base_ref, 0.55, 1.6);
	vec3 trim = trim_color * clamp(lum / trim_ref, 0.7, 1.25);
	ALBEDO = mix(base, trim, trim_mask);
	ROUGHNESS = roughness_value;
	SPECULAR = 0.3;
	RIM = rim_amount;
	RIM_TINT = 0.65;
}

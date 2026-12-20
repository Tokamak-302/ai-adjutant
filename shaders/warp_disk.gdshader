shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform vec4 tint : source_color = vec4(0.25, 0.78, 1.0, 1.0);
uniform float progress = 0.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float disc = 1.0 - smoothstep(0.93, 1.0, r);
	float ring1 = 1.0 - smoothstep(0.0, 0.036, abs(r - 0.82));
	float ring2 = 1.0 - smoothstep(0.0, 0.028, abs(r - 0.64));
	float ring3 = 1.0 - smoothstep(0.0, 0.020, abs(r - 0.40));
	float spokes = step(0.72, fract(a / 6.2831853 * 12.0 + TIME * 0.32 + r * 1.5));
	spokes *= smoothstep(0.30, 0.50, r) * (1.0 - smoothstep(0.84, 0.96, r));
	float pulse = 0.65 + 0.35 * sin(TIME * 5.0 + r * 14.0);
	float core = (1.0 - smoothstep(0.0, 0.52, r)) * 0.18;
	float alpha = (ring1 * 0.9 + ring2 * 0.55 + ring3 * 0.42 + spokes * 0.30 + core) * disc * pulse;
	alpha *= 0.32 + 0.68 * progress;
	ALBEDO = tint.rgb * (1.15 + 1.3 * progress);
	EMISSION = tint.rgb * 2.0 * alpha;
	ALPHA = alpha;
}

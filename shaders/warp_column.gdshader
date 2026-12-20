shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform vec4 tint : source_color = vec4(0.30, 0.82, 1.0, 1.0);
uniform float progress = 0.0;

void fragment() {
	float v = UV.y;
	float around = UV.x * 6.2831853;
	float bands = pow(max(0.0, sin(around * 6.0 + TIME * 2.4 + v * 8.0)), 6.0);
	float streaks = smoothstep(0.72, 1.0, fract(v * 4.0 - TIME * 1.8 + sin(around * 3.0) * 0.25));
	float bottom = smoothstep(0.0, 0.12, v);
	float top = 1.0 - smoothstep(0.70, 1.0, v);
	float alpha = (bands * 0.50 + streaks * 0.36) * bottom * top;
	alpha *= 0.20 + 0.80 * progress;
	ALBEDO = tint.rgb;
	EMISSION = tint.rgb * 2.2;
	ALPHA = alpha;
}

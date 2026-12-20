shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D fog_grid : filter_linear, repeat_disable;
uniform float grid_span : hint_range(0.1, 1.0) = 1.0;
uniform vec3 fog_color : source_color = vec3(0.012, 0.018, 0.03);
uniform float explored_alpha : hint_range(0.0, 1.0) = 0.58;
uniform float unexplored_alpha : hint_range(0.0, 1.0) = 0.96;

void fragment() {
	vec2 grid_uv = (UV - 0.5) * grid_span + 0.5;
	vec4 data = texture(fog_grid, grid_uv);
	float visible = data.r;
	float explored = data.g;
	float alpha = mix(unexplored_alpha, explored_alpha, explored);
	alpha = mix(alpha, 0.0, visible);
	ALBEDO = fog_color;
	ALPHA = alpha;
}

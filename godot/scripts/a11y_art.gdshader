shader_type canvas_item;

uniform vec4 shadow : source_color;
uniform vec4 body : source_color;
uniform vec4 highlight : source_color;
uniform float shadow_sample;
uniform float body_sample;
uniform float highlight_sample;
uniform bool draw_outline;
varying vec4 modulation;

void vertex() {
	modulation = COLOR;
}

void fragment() {
	vec4 art = texture(TEXTURE, UV);
	float tone = dot(art.rgb, vec3(0.2126, 0.7152, 0.0722));
	vec3 painted = mix(shadow.rgb, body.rgb, smoothstep(shadow_sample, body_sample, tone));
	painted = mix(painted, highlight.rgb, smoothstep(body_sample, highlight_sample, tone));
	if (draw_outline && art.a > 0.0) {
		vec2 edge = 2.0 * TEXTURE_PIXEL_SIZE;
		float inside = min(
			min(texture(TEXTURE, UV - vec2(edge.x, 0.0)).a, texture(TEXTURE, UV + vec2(edge.x, 0.0)).a),
			min(texture(TEXTURE, UV - vec2(0.0, edge.y)).a, texture(TEXTURE, UV + vec2(0.0, edge.y)).a)
		);
		painted = mix(shadow.rgb, painted, smoothstep(0.1, 0.8, inside));
	}
	COLOR = vec4(painted, art.a) * modulation;
}

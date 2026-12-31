shader_type canvas_item;
render_mode unshaded, blend_add;

uniform float radius_pixels : hint_range(1.0, 24.0) = 8.0;
uniform float intensity : hint_range(0.0, 1.0) = 0.42;

void fragment() {
	vec2 d = TEXTURE_PIXEL_SIZE * radius_pixels;
	vec4 c0 = texture(TEXTURE, UV);
	vec4 c1 = texture(TEXTURE, UV + vec2(d.x, 0.0));
	vec4 c2 = texture(TEXTURE, UV - vec2(d.x, 0.0));
	vec4 c3 = texture(TEXTURE, UV + vec2(0.0, d.y));
	vec4 c4 = texture(TEXTURE, UV - vec2(0.0, d.y));
	vec4 c5 = texture(TEXTURE, UV + d);
	vec4 c6 = texture(TEXTURE, UV - d);
	vec4 c7 = texture(TEXTURE, UV + vec2(d.x, -d.y));
	vec4 c8 = texture(TEXTURE, UV + vec2(-d.x, d.y));
	float m0 = smoothstep(0.12, 0.58, c0.r - c0.b * 1.15)
		* smoothstep(0.40, 0.78, c0.r) * smoothstep(0.28, 0.70, c0.g) * c0.a;
	float m1 = smoothstep(0.12, 0.58, c1.r - c1.b * 1.15)
		* smoothstep(0.40, 0.78, c1.r) * smoothstep(0.28, 0.70, c1.g) * c1.a;
	float m2 = smoothstep(0.12, 0.58, c2.r - c2.b * 1.15)
		* smoothstep(0.40, 0.78, c2.r) * smoothstep(0.28, 0.70, c2.g) * c2.a;
	float m3 = smoothstep(0.12, 0.58, c3.r - c3.b * 1.15)
		* smoothstep(0.40, 0.78, c3.r) * smoothstep(0.28, 0.70, c3.g) * c3.a;
	float m4 = smoothstep(0.12, 0.58, c4.r - c4.b * 1.15)
		* smoothstep(0.40, 0.78, c4.r) * smoothstep(0.28, 0.70, c4.g) * c4.a;
	float m5 = smoothstep(0.12, 0.58, c5.r - c5.b * 1.15)
		* smoothstep(0.40, 0.78, c5.r) * smoothstep(0.28, 0.70, c5.g) * c5.a;
	float m6 = smoothstep(0.12, 0.58, c6.r - c6.b * 1.15)
		* smoothstep(0.40, 0.78, c6.r) * smoothstep(0.28, 0.70, c6.g) * c6.a;
	float m7 = smoothstep(0.12, 0.58, c7.r - c7.b * 1.15)
		* smoothstep(0.40, 0.78, c7.r) * smoothstep(0.28, 0.70, c7.g) * c7.a;
	float m8 = smoothstep(0.12, 0.58, c8.r - c8.b * 1.15)
		* smoothstep(0.40, 0.78, c8.r) * smoothstep(0.28, 0.70, c8.g) * c8.a;
	float glow = m0 * 0.28 + (m1 + m2 + m3 + m4) * 0.10
		+ (m5 + m6 + m7 + m8) * 0.08;
	float a = clamp(glow * intensity, 0.0, 0.45);
	COLOR = vec4(vec3(1.0, 0.67, 0.34), a);
}

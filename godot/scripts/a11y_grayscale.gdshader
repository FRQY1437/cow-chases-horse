shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_nearest;

void fragment() {
	vec3 rgb = texture(screen, SCREEN_UV).rgb;
	vec3 linear_rgb = mix(rgb / 12.92, pow((rgb + 0.055) / 1.055, vec3(2.4)),
		step(vec3(0.04045), rgb));
	float y = dot(linear_rgb, vec3(0.2126, 0.7152, 0.0722));
	float gray = y <= 0.0031308 ? y * 12.92 : 1.055 * pow(y, 1.0 / 2.4) - 0.055;
	COLOR = vec4(vec3(gray), 1.0);
}

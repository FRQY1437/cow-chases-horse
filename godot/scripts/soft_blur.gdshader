shader_type canvas_item;

uniform float radius_pixels : hint_range(0.0, 72.0) = 1.0;
uniform float grade_strength = 0.0;
uniform vec4 grade_dark : source_color;
uniform vec4 grade_light : source_color;
varying vec4 modulation_color;

void vertex() {
	modulation_color = COLOR;
}

void fragment() {
	// Radial zoom blur: samples run along the ray through the texture center,
	// producing the streaked, defocused foreground look rather than a box blur.
	vec2 ray = (UV - vec2(0.5)) * TEXTURE_PIXEL_SIZE * radius_pixels;
	vec4 accum = vec4(0.0);
	float weight_sum = 0.0;
	for (int i = 0; i < 17; i++) {
		float t = float(i) / 8.0 - 1.0;
		float weight = 1.0 - abs(t) * 0.55;
		vec2 sample_uv = clamp(UV + ray * t, vec2(0.0), vec2(1.0));
		accum += texture(TEXTURE, sample_uv) * weight;
		weight_sum += weight;
	}
	vec4 blurred = accum / weight_sum;
	if (grade_strength > 0.0) {
		float tone = dot(blurred.rgb, vec3(0.2126, 0.7152, 0.0722));
		blurred.rgb = mix(blurred.rgb, mix(grade_dark.rgb, grade_light.rgb, tone), grade_strength);
	}
	COLOR = blurred * modulation_color;
}

shader_type canvas_item;
render_mode unshaded;

// Экранная пост-обработка для 2D-мира.
// Рисуется на ColorRect внутри CanvasLayer ПОВЕРХ мира (layer < 100),
// поэтому интерфейс (HUD) остаётся нетронутым.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;

// Свечение (bloom)
uniform float bloom_strength : hint_range(0.0, 2.0) = 0.50;
uniform float bloom_threshold : hint_range(0.0, 1.0) = 0.66;
uniform float bloom_softness : hint_range(0.01, 1.0) = 0.30;
uniform float bloom_radius : hint_range(0.0, 12.0) = 3.5;
// Количество выборок bloom: 4 на среднем качестве, 8 на высоком.
uniform int bloom_taps : hint_range(1, 8) = 8;

// Объектив и виньетка
uniform float vignette_strength : hint_range(0.0, 1.5) = 0.62;
uniform float vignette_start : hint_range(0.0, 1.5) = 0.40;
uniform float aberration : hint_range(0.0, 4.0) = 0.30;

// Цветокоррекция
uniform float saturation : hint_range(0.0, 2.0) = 0.78;
uniform float contrast : hint_range(0.5, 1.5) = 1.06;
uniform float brightness : hint_range(0.5, 1.5) = 1.0;
uniform vec3 color_tint : source_color = vec3(0.95, 0.99, 1.06);
uniform vec3 shadow_tint : source_color = vec3(0.15, 0.23, 0.46);
uniform float shadow_lift : hint_range(0.0, 1.0) = 0.20;

// Зерно плёнки
uniform float grain_strength : hint_range(0.0, 0.15) = 0.012;

float rand(vec2 co) {
	return fract(sin(dot(co, vec2(12.9898, 78.233))) * 43758.5453123);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 centered = uv - 0.5;
	float aspect = px.y / px.x;

	// Хроматическая аберрация, сильнее к краям экрана.
	vec2 ca = centered * px * aberration * (0.25 + length(centered));
	vec3 col;
	col.r = texture(screen_tex, uv + ca).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - ca).b;

	// Дешёвый bloom на 8 выборок (работает в GL Compatibility).
	// Направления распределены равномерно, радиус чередуется — визуально
	// почти не отличается от 12 выборок, но заметно легче для GPU.
	vec3 bloom = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		if (i >= bloom_taps) {
			break;
		}
		float a = float(i) * 0.7853982; // 45 градусов
		float r = 1.0 + mod(float(i), 2.0) * 1.4;
		vec2 off = vec2(cos(a), sin(a)) * px * bloom_radius * r;
		vec3 s = texture(screen_tex, uv + off).rgb;
		float lum = dot(s, vec3(0.2126, 0.7152, 0.0722));
		s *= smoothstep(bloom_threshold, bloom_threshold + bloom_softness, lum);
		bloom += s;
	}
	bloom /= max(float(bloom_taps), 1.0);
	col += bloom * bloom_strength;

	// Виньетка с поправкой на соотношение сторон.
	float d = length(centered * vec2(aspect, 1.0));
	float vig = smoothstep(vignette_start, 1.0, d);
	col *= 1.0 - vig * vignette_strength;

	// Цветокоррекция.
	float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
	col = mix(vec3(luma), col, saturation);
	col = (col - 0.5) * contrast + 0.5;
	col += shadow_tint * (1.0 - smoothstep(0.0, 0.5, luma)) * shadow_lift;
	col *= color_tint * brightness;

	// Зерно плёнки.
	float n = rand(uv * vec2(1920.0, 1080.0) + fract(TIME) * 37.0) - 0.5;
	col += n * grain_strength;

	COLOR = vec4(clamp(col, vec3(0.0), vec3(1.0)), 1.0);
}

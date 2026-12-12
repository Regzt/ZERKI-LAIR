shader_type canvas_item;

// Линия воды в мировых координатах (по Y). Всё, что ниже неё,
// не рисуется: тело игрока «уходит» под воду бассейна.
uniform float water_level_y = 1e20;
// Лёгкая рябь, чтобы кромка воды не выглядела идеально ровной.
uniform float wave_amplitude : hint_range(0.0, 6.0) = 2.2;
uniform float wave_speed : hint_range(0.0, 8.0) = 2.0;
// Ширина мокрой кромки над водой, в мировых пикселях.
uniform float wet_rim : hint_range(0.0, 12.0) = 4.5;

varying vec2 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	// Две волны разной частоты: медленная «зыбь» плюс мелкая рябь.
	float wave = sin(world_pos.x * 0.11 + TIME * wave_speed) * 0.6
		+ sin(world_pos.x * 0.37 - TIME * wave_speed * 1.7) * 0.4;
	float surface = water_level_y + wave * wave_amplitude;

	if (world_pos.y > surface) {
		discard;
	}

	// Узкая тёмная полоса у самой воды: мокрый край тела.
	float rim = 1.0 - smoothstep(0.0, wet_rim, surface - world_pos.y);
	COLOR.rgb *= mix(vec3(1.0), vec3(0.60, 0.74, 0.55), rim * 0.8);
}

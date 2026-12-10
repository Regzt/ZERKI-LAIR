shader_type canvas_item;

// Линия воды в мировых координатах (по Y). Всё, что ниже неё,
// не рисуется: тело игрока «уходит» под воду бассейна.
uniform float water_level_y = 1e20;

varying vec2 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	if (world_pos.y > water_level_y) {
		discard;
	}
}

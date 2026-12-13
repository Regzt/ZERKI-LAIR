shader_type canvas_item;

// Мировая Y поверхности кислоты. Ниже этой линии тело плавно исчезает:
// его закрывает непрозрачная вода омута, поэтому персонаж выглядит реально
// погружённым, без «зелёного оттенка» на теле.
uniform float water_level_y = 1e20;
// Мягкий переход у самой поверхности, в мировых пикселях.
uniform float surface_softness : hint_range(0.0, 24.0) = 12.0;

// Полигон зелёной кислоты в мировых координатах. Вода закрывает только ту
// часть тела, которая действительно находится в луже: нога на борту
// остаётся обычной, без «остатков воды».
uniform vec2 zone_points[20];
uniform int zone_count = 0;

varying vec2 world_pos;

bool point_in_zone(vec2 p) {
	if (zone_count <= 0) {
		return true;
	}
	bool inside = false;
	for (int i = 0; i < 20; i++) {
		if (i >= zone_count) {
			break;
		}
		int j = (i == 0) ? zone_count - 1 : i - 1;
		vec2 a = zone_points[i];
		vec2 b = zone_points[j];
		if (((a.y > p.y) != (b.y > p.y)) &&
			(p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x)) {
			inside = !inside;
		}
	}
	return inside;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float half_soft = surface_softness * 0.5;
	float depth = world_pos.y - water_level_y;
	float in_zone = point_in_zone(world_pos) ? 1.0 : 0.0;
	float submerged = smoothstep(-half_soft, half_soft, depth) * in_zone;

	// Под водой тело просто перестаёт рисоваться — на его месте видна
	// настоящая вода омута. Выше линии персонаж остаётся как обычно.
	COLOR.a *= 1.0 - submerged;
}

shader_type canvas_item;

// Кислота в омуте чуть просвечивает: делаем её немного прозрачнее, не трогая
// каменный борт и клыки. Цвет воды в текстуре pull.png — ровный #476F2D.
uniform vec4 water_color : source_color = vec4(0.278, 0.435, 0.176, 1.0);
// Насколько вода прозрачна: 1 — как в текстуре, меньше — сквозь неё видно дно.
uniform float water_alpha : hint_range(0.0, 1.0) = 0.9;
// Допуск по цвету, чтобы задеть только чистые пиксели воды.
uniform float color_tolerance : hint_range(0.0, 0.3) = 0.02;

void fragment() {
	if (distance(COLOR.rgb, water_color.rgb) < color_tolerance) {
		COLOR.a *= water_alpha;
	}
}

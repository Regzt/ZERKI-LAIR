extends Node2D

## Пузырь над головой. Ширина ограничена, а высота растёт под текст:
## длинные сообщения переносятся на новые строки, а не обрезаются.

@export var max_width: float = 200.0
@export var min_width: float = 70.0
@export var min_height: float = 40.0

const PAD_X := 28.0 # поля панели (8+8) + отступы Label (6+6)
const PAD_Y := 24.0 # 6+6 сверху и снизу

@onready var panel: Panel = $Panel
@onready var label: Label = $Panel/TextLabel
var hide_timer: float = 0.0

func _ready() -> void:
	panel.hide() # Изначально пузырь скрыт

# Показать статус "Печатает..."
func show_typing() -> void:
	label.text = "..."
	label.modulate = Color(0.7, 0.7, 0.7) # Делаем текст серым
	_fit_to_text()
	panel.show()
	hide_timer = 0.0 # Сбрасываем таймер скрытия

# Показать само сообщение
func show_message(text: String) -> void:
	label.text = text
	label.modulate = Color(0.826, 0.826, 0.826, 1.0) # текст
	_fit_to_text()
	panel.show()
	# Длинные сообщения висят чуть дольше, чтобы их успели прочитать.
	hide_timer = clampf(4.0 + text.length() * 0.04, 4.0, 10.0)

## Подгоняет панель под текст: ширина в пределах max_width, высота — по факту.
func _fit_to_text() -> void:
	var font := label.get_theme_font("font")
	var font_size := label.get_theme_font_size("font_size")
	if font == null:
		return

	var content_max := maxf(max_width - PAD_X, 1.0)
	var brk := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	var measured := font.get_multiline_string_size(
		label.text, HORIZONTAL_ALIGNMENT_LEFT, content_max, font_size, -1, brk
	)

	var panel_w := clampf(measured.x + PAD_X, min_width, max_width)
	var wrapped := font.get_multiline_string_size(
		label.text, HORIZONTAL_ALIGNMENT_LEFT, panel_w - PAD_X, font_size, -1, brk
	)
	var panel_h := maxf(wrapped.y + PAD_Y, min_height)

	# Растим вверх и в стороны от прежнего низа пузыря.
	var center_x := (panel.offset_left + panel.offset_right) * 0.5
	panel.offset_left = center_x - panel_w * 0.5
	panel.offset_right = center_x + panel_w * 0.5
	panel.offset_top = panel.offset_bottom - panel_h

	# Label привязан к панели, но пересчитываем и его размер, чтобы текст
	# не обрезался в том же кадре.
	label.offset_left = 6.0
	label.offset_top = 6.0
	label.offset_right = -6.0
	label.offset_bottom = -6.0

func _process(delta: float) -> void:
	# таймер на пузырь
	if panel.visible and hide_timer > 0.0:
		hide_timer -= delta
		if hide_timer <= 0.0:
			panel.hide()

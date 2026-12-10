extends Control
## Виртуальный джойстик для телефона: рисуется кодом, поддержка мультитача.
## Отдаёт вектор в диапазоне [-1..1] через сигнал vector_changed.

signal vector_changed(value: Vector2)

const MAX_RADIUS := 72.0
const KNOB_RADIUS := 30.0
const DEAD_ZONE := 0.10

var _touch_index := -1
var _value := Vector2.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2.ZERO
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _touch_index == -1:
			_touch_index = touch.index
			_update_value(touch.position)
		elif not touch.pressed and touch.index == _touch_index:
			_touch_index = -1
			_set_value(Vector2.ZERO)
		accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _touch_index:
			_update_value(drag.position)
			accept_event()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		# Запасной путь для запуска на ПК с ZERKI_TOUCH=1.
		if event.pressed and _touch_index == -1:
			_touch_index = 0
			_update_value(event.position)
		elif not event.pressed and _touch_index == 0:
			_touch_index = -1
			_set_value(Vector2.ZERO)
	elif event is InputEventMouseMotion and _touch_index == 0:
		_update_value(event.position)


func _update_value(local_pos: Vector2) -> void:
	var center := size * 0.5
	var delta := local_pos - center
	if delta.length() > MAX_RADIUS:
		delta = delta.normalized() * MAX_RADIUS
	_set_value(delta / MAX_RADIUS)


func _set_value(v: Vector2) -> void:
	if v.length() < DEAD_ZONE:
		v = Vector2.ZERO
	if v.is_equal_approx(_value):
		return
	_value = v
	vector_changed.emit(_value)
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	draw_circle(center, MAX_RADIUS + 8.0, Color(0.04, 0.03, 0.08, 0.34))
	draw_arc(center, MAX_RADIUS, 0.0, TAU, 48, Color(0.82, 0.66, 1.0, 0.42), 2.0, true)
	draw_circle(center, 9.0, Color(0.82, 0.66, 1.0, 0.18))
	draw_circle(center + _value * MAX_RADIUS, KNOB_RADIUS, Color(0.82, 0.66, 1.0, 0.58))
	draw_arc(center + _value * MAX_RADIUS, KNOB_RADIUS, 0.0, TAU, 32,
		Color(1, 1, 1, 0.55), 2.0, true)

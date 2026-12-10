extends CanvasLayer
## Экранное управление для телефона: джойстик движения и кнопки.
##
## Включается только на мобильных устройствах (или при ZERKI_TOUCH=1 для
## теста на ПК). Движение подаётся как силы действий, кнопки — как
## InputEventAction, поэтому весь существующий код игры работает без правок.
##
## Положение джойстика и кнопок хранится в GameSettings.touch_layout
## в долях экрана и меняется перетаскиванием в режиме настройки.

const ACCENT := Color(0.82, 0.66, 1.0, 1.0)
const BUTTON_BG := Color(0.09, 0.07, 0.14, 0.72)
const BUTTON_BG_PRESSED := Color(0.32, 0.22, 0.48, 0.88)
const BUTTON_BORDER := Color(0.72, 0.54, 1.0, 0.55)

const DESIGN_WIDTH := 1280.0
const JOYSTICK_DESIGN_SIZE := 180.0
const COMBAT_BUTTONS: Array[String] = ["fire", "dash", "parry"]

var _root: Control
var _joystick: Control
var _joy_vector := Vector2.ZERO
var _buttons: Array[Button] = []
var _hold_actions: Dictionary = {}
var _enabled := false

## id -> Control, id -> размер в единицах макета 1280x720.
var _controls: Dictionary = {}
var _design_sizes: Dictionary = {}
var _base_fonts: Dictionary = {}

var _edit_mode := false
var _edit_overlay: Control
var _drag_id := ""
var _drag_source := ""
var _drag_offset := Vector2.ZERO

var _chatroot: Control
var _chatbg: ColorRect
var _chatlog: Control
var _chatinput: LineEdit
var _chat_open := false
var _chat_peek_timer := 0.0
var _chat_poll_accum := 0.0
var _chat_retry := 0.0
var _status_accum := 0.0
var _last_chat_len := 0


func _ready() -> void:
	layer = 210
	process_mode = Node.PROCESS_MODE_ALWAYS
	_enabled = _should_enable()
	if not _enabled:
		queue_free()
		return
	_build_ui()
	if not GameSettings.touch_layout_changed.is_connected(_layout_controls):
		GameSettings.touch_layout_changed.connect(_layout_controls)
	get_viewport().size_changed.connect(_on_viewport_resized)
	call_deferred("_setup_mobile_chat")
	set_process(true)


func _should_enable() -> bool:
	if OS.get_environment("ZERKI_TOUCH") == "1":
		return true
	if OS.has_feature("mobile") or OS.has_feature("android"):
		return true
	return DisplayServer.is_touchscreen_available()


# ==========================================
# ПОСТРОЕНИЕ UI
# ==========================================
func _build_ui() -> void:
	_root = Control.new()
	_root.name = "TouchRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_joystick = preload("res://autoload/TouchJoystick.gd").new()
	_joystick.name = "Joystick"
	_joystick.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_joystick.vector_changed.connect(_on_joystick_changed)
	_root.add_child(_joystick)
	_controls["joystick"] = _joystick
	_design_sizes["joystick"] = JOYSTICK_DESIGN_SIZE
	_base_fonts["joystick"] = 0

	# Стрельба — самая крупная кнопка, всегда под большим пальцем.
	_add_button("fire", "Огонь", 104, _on_fire_pressed, null)
	# Вход в лобби / взаимодействие — доступен всегда.
	_add_button("interact", "E", 80, _tap_action.bind("interact"), null)
	# Боевые кнопки: видны только в мини-игре с РПГ.
	_add_button("dash", "Рывок", 80, _tap_action.bind("dash"), null)
	_add_button("parry", "Парир.", 76, _tap_action.bind("parry"), null)

	# Чат и зум.
	_add_button("chat", "Чат", 58, _toggle_chat, null)
	# Выход из пещеры-мини-игры: виден только внутри неё,
	# слева вверху — под кнопкой «Настройки» и «Выйти в меню».
	_add_button("cave_exit", "Выйти", 64, _on_cave_exit_pressed, null)
	_add_button("zoom_in", "+", 50, Callable(), "zoom_in")
	_add_button("zoom_out", "−", 50, Callable(), "zoom_out")

	_apply_sizes()
	_layout_controls()


func _add_button(
	id: String,
	label: String,
	design_size: float,
	on_press: Callable,
	hold_action: Variant
) -> Button:
	var btn := Button.new()
	btn.name = id.capitalize()
	btn.text = label
	btn.focus_mode = Control.FOCUS_NONE
	btn.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	btn.set_anchors_preset(Control.PRESET_TOP_LEFT)
	btn.add_theme_color_override("font_color", Color(0.96, 0.93, 1.0, 1.0))

	var normal := StyleBoxFlat.new()
	normal.bg_color = BUTTON_BG
	normal.border_color = BUTTON_BORDER
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(int(design_size * 0.5))
	normal.shadow_color = Color(0, 0, 0, 0.35)
	normal.shadow_size = 6
	btn.add_theme_stylebox_override("normal", normal)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = BUTTON_BG_PRESSED
	pressed.border_color = ACCENT
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("hover", normal)

	if on_press.is_valid():
		btn.pressed.connect(on_press)
	if hold_action != null:
		var action := str(hold_action)
		_hold_actions[action] = btn
		btn.button_down.connect(_hold_start.bind(action))
		btn.button_up.connect(_hold_stop.bind(action))

	_root.add_child(btn)
	_buttons.append(btn)
	_controls[id] = btn
	_design_sizes[id] = design_size
	_base_fonts[id] = 18 if label.length() > 2 else 24
	return btn


# ==========================================
# РАСКЛАДКА
# ==========================================
func _ui_scale() -> float:
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0.0:
		return 1.0
	return clampf(vp.x / DESIGN_WIDTH, 0.55, 1.5)


func _apply_sizes() -> void:
	var s := _ui_scale()
	for id in _controls.keys():
		var ctrl: Control = _controls[id]
		var design: float = float(_design_sizes[id])
		ctrl.size = Vector2(design, design) * s
		if ctrl is Button:
			var base: int = int(_base_fonts[id])
			(ctrl as Button).add_theme_font_size_override(
				"font_size", maxi(12, int(round(base * s)))
			)


func _layout_controls() -> void:
	if _controls.is_empty():
		return
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	for id in _controls.keys():
		var ctrl: Control = _controls[id]
		var half := ctrl.size * 0.5
		var center: Vector2 = GameSettings.get_touch_pos(str(id)) * vp
		center.x = clampf(center.x, half.x + 6.0, vp.x - half.x - 6.0)
		center.y = clampf(center.y, half.y + 6.0, vp.y - half.y - 6.0)
		ctrl.position = center - half


func _on_viewport_resized() -> void:
	_apply_sizes()
	_layout_controls()


# ==========================================
# РЕЖИМ НАСТРОЙКИ РАСКЛАДКИ
# ==========================================
func open_layout_editor() -> void:
	if not _enabled:
		return
	if SettingsMenu.is_open():
		SettingsMenu.close()
	_close_chat()
	_edit_mode = true
	_joy_vector = Vector2.ZERO
	_release_all()
	_ensure_edit_ui()
	_root.visible = true
	for id in _controls.keys():
		(_controls[id] as Control).visible = true
	_edit_overlay.visible = true
	_apply_sizes()
	_layout_controls()


func close_layout_editor() -> void:
	_edit_mode = false
	_drag_id = ""
	_drag_source = ""
	if _edit_overlay != null:
		_edit_overlay.visible = false
	GameSettings.save_touch_layout()
	_layout_controls()


func _ensure_edit_ui() -> void:
	if _edit_overlay != null:
		return

	_edit_overlay = Control.new()
	_edit_overlay.name = "LayoutEditor"
	_edit_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_edit_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_edit_overlay.gui_input.connect(_on_edit_gui_input)
	_edit_overlay.visible = false
	_root.add_child(_edit_overlay)

	var dim := ColorRect.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.03, 0.02, 0.06, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_edit_overlay.add_child(dim)

	var bar := PanelContainer.new()
	bar.name = "Bar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	bar.offset_left = 14.0
	bar.offset_top = 10.0
	bar.offset_right = -14.0
	bar.offset_bottom = 108.0
	var bar_style := StyleBoxFlat.new()
	bar_style.bg_color = Color(0.08, 0.06, 0.13, 0.92)
	bar_style.set_corner_radius_all(14)
	bar.add_theme_stylebox_override("panel", bar_style)
	_edit_overlay.add_child(bar)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	bar.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)

	var hint := Label.new()
	hint.text = "Перетащите джойстик и кнопки. Огонь, рывок и парирование видны только в мини-игре с РПГ."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 17)
	hint.add_theme_color_override("font_color", Color(0.92, 0.89, 1.0, 1.0))
	column.add_child(hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)

	var reset := Button.new()
	reset.text = "Сброс"
	reset.custom_minimum_size = Vector2(150, 38)
	reset.focus_mode = Control.FOCUS_NONE
	reset.pressed.connect(_on_edit_reset)
	row.add_child(reset)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	var done := Button.new()
	done.text = "Готово"
	done.custom_minimum_size = Vector2(170, 38)
	done.focus_mode = Control.FOCUS_NONE
	done.add_theme_color_override("font_color", Color(0.88, 1.0, 0.90, 1.0))
	done.pressed.connect(close_layout_editor)
	row.add_child(done)


func _on_edit_reset() -> void:
	GameSettings.reset_touch_layout()
	_apply_sizes()
	_layout_controls()


func _on_edit_gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_start_drag(touch.position, "touch")
		elif _drag_source == "touch":
			_end_drag()
		_edit_overlay.accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if _drag_source == "touch" and drag.index == 0:
			_drag_to(drag.position)
			_edit_overlay.accept_event()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_start_drag(mb.position, "mouse")
		elif _drag_source == "mouse":
			_end_drag()
		_edit_overlay.accept_event()
	elif event is InputEventMouseMotion and _drag_source == "mouse":
		_drag_to((event as InputEventMouseMotion).position)
		_edit_overlay.accept_event()


func _start_drag(pos: Vector2, source: String) -> void:
	if _drag_id != "":
		return
	var best_id := ""
	var best_area := INF
	for id in _controls.keys():
		var ctrl: Control = _controls[id]
		if not ctrl.visible:
			continue
		var rect := Rect2(ctrl.position, ctrl.size).grow(10.0)
		if not rect.has_point(pos):
			continue
		var area := ctrl.size.x * ctrl.size.y
		if area < best_area:
			best_area = area
			best_id = str(id)
	if best_id == "":
		return
	_drag_id = best_id
	_drag_source = source
	_drag_offset = (_controls[best_id] as Control).position - pos


func _drag_to(pos: Vector2) -> void:
	if _drag_id == "":
		return
	var ctrl: Control = _controls[_drag_id]
	var vp := get_viewport().get_visible_rect().size
	var new_pos := pos + _drag_offset
	var half := ctrl.size * 0.5
	new_pos.x = clampf(new_pos.x, 6.0, vp.x - ctrl.size.x - 6.0)
	new_pos.y = clampf(new_pos.y, 6.0, vp.y - ctrl.size.y - 6.0)
	ctrl.position = new_pos


func _end_drag() -> void:
	if _drag_id == "":
		_drag_source = ""
		return
	var ctrl: Control = _controls[_drag_id]
	var vp := get_viewport().get_visible_rect().size
	var center := ctrl.position + ctrl.size * 0.5
	GameSettings.set_touch_pos(_drag_id, center / vp)
	_drag_id = ""
	_drag_source = ""


# ==========================================
# ОБНОВЛЕНИЕ
# ==========================================
func _process(delta: float) -> void:
	if _root == null:
		return

	if _edit_mode:
		_release_all()
		return

	# После смены сцены (меню → мир) чат нужно найти заново.
	if _chatroot == null or not is_instance_valid(_chatroot):
		if _chat_open:
			_close_chat()
		_chatroot = null
		_chatlog = null
		_chatbg = null
		_chatinput = null
		_chat_retry -= delta
		if _chat_retry <= 0.0:
			_chat_retry = 0.5
			_setup_mobile_chat()

	# Видимость кнопок и режим РПГ проверяем 10 раз в секунду, а не каждый кадр.
	_status_accum += delta
	var refresh_status := _status_accum >= 0.1
	if refresh_status:
		_status_accum = 0.0
		var has_player := get_tree().get_first_node_in_group("local_player") != null
		_root.visible = has_player and not SettingsMenu.is_open()
	if not _root.visible or _chat_open:
		_release_all()
		return

	if refresh_status:
		_update_combat_buttons()
		_update_cave_exit_button()
	_apply_move()
	_poll_chat_peek(delta)


func _update_combat_buttons() -> void:
	var active := _is_rpg_active()
	for id in COMBAT_BUTTONS:
		var ctrl: Control = _controls.get(id)
		if ctrl != null:
			ctrl.visible = active


func _is_rpg_active() -> bool:
	var p := get_tree().get_first_node_in_group("local_player")
	if p == null or not is_instance_valid(p):
		return false
	return bool(p.get("_rpg_visible"))


## Кнопка «Выйти» нужна только внутри пещеры-мини-игры.
func _update_cave_exit_button() -> void:
	var ctrl: Control = _controls.get("cave_exit")
	if ctrl != null:
		ctrl.visible = _is_in_cave()


func _is_in_cave() -> bool:
	var scene := get_tree().current_scene
	if scene == null:
		return false
	var cave := scene.get_node_or_null("CaveMinigame")
	return cave != null and cave.has_method("is_local_in_cave") and bool(cave.is_local_in_cave())


func _on_cave_exit_pressed() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var cave := scene.get_node_or_null("CaveMinigame")
	if cave != null and cave.has_method("request_force_exit"):
		cave.request_force_exit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_release_all()
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _chat_open:
		_close_chat()


## Тап мимо окна чата закрывает его: иначе после сворачивания клавиатуры
## кнопки остаются спрятанными и персонаж не может двигаться.
func _input(event: InputEvent) -> void:
	if not _chat_open:
		return
	var pos := Vector2.ZERO
	var pressed := false
	if event is InputEventScreenTouch and event.pressed:
		pressed = true
		pos = event.position
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		pressed = true
		pos = event.position
	if not pressed:
		return
	if _chatroot != null and is_instance_valid(_chatroot):
		if not _chatroot.get_global_rect().has_point(pos):
			_close_chat()


# ==========================================
# ДВИЖЕНИЕ
# ==========================================
func _on_joystick_changed(value: Vector2) -> void:
	_joy_vector = value


func _apply_move() -> void:
	var v := _joy_vector
	_apply_axis(v.x, "move_left", "move_right")
	_apply_axis(v.y, "move_up", "move_down")


func _apply_axis(value: float, negative: String, positive: String) -> void:
	if value < -0.05:
		Input.action_press(negative, -value)
		Input.action_release(positive)
	elif value > 0.05:
		Input.action_press(positive, value)
		Input.action_release(negative)
	else:
		Input.action_release(negative)
		Input.action_release(positive)


func _release_move() -> void:
	for action in ["move_left", "move_right", "move_up", "move_down"]:
		Input.action_release(action)


func _release_all() -> void:
	_release_move()
	for action in _hold_actions.keys():
		Input.action_release(str(action))


# ==========================================
# КНОПКИ
# ==========================================
func _tap_action(action: String) -> void:
	_send_action(action, true)
	_send_action(action, false)


func _send_action(action: String, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	event.strength = 1.0 if pressed else 0.0
	Input.parse_input_event(event)


func _hold_start(action: String) -> void:
	Input.action_press(action)


func _hold_stop(action: String) -> void:
	Input.action_release(action)


func _on_fire_pressed() -> void:
	# На телефоне нет курсора: целимся в ближайшего противника,
	# иначе — в сторону последнего движения.
	var p := get_tree().get_first_node_in_group("local_player")
	if p == null or not is_instance_valid(p) or not p.has_method("fire_at"):
		return

	var best_dist := INF
	var target := Vector2.ZERO
	for node in get_tree().get_nodes_in_group("players"):
		if node == p or not is_instance_valid(node):
			continue
		if bool(node.get("is_dead")):
			continue
		var d: float = p.global_position.distance_squared_to(node.global_position)
		if d < best_dist and d < 1600.0 * 1600.0:
			best_dist = d
			target = node.global_position

	if best_dist == INF:
		var dir: Vector2 = p.get("_last_move_dir")
		if dir == Vector2.ZERO:
			dir = Vector2.RIGHT
		target = p.global_position + dir.normalized() * 800.0

	p.fire_at(target)


# ==========================================
# ЧАТ НА ТЕЛЕФОНЕ
# ==========================================
func _setup_mobile_chat() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	_chatroot = scene.get_node_or_null("CanvasLayer/UIRoot/Chatroot")
	if _chatroot == null:
		return

	_chat_open = false
	_joy_vector = Vector2.ZERO
	if _joystick != null:
		_joystick.visible = true
	for btn in _buttons:
		btn.visible = true
	_update_combat_buttons()
	_update_cave_exit_button()

	_chatlog = _chatroot.get_node_or_null("ChatLog")
	_chatbg = _chatroot.get_node_or_null("ColorRect") as ColorRect
	_chatinput = _chatroot.get_node_or_null("ChatInput") as LineEdit
	if _chatinput == null:
		return

	# На телефоне постоянный лог и поле ввода закрывали бы джойстик.
	# Показываем их только по кнопке «Чат» или при новом сообщении.
	if _chatbg != null:
		_chatbg.visible = false
	_chatlog.visible = false
	_chatinput.visible = false
	_last_chat_len = _chat_text_length()
	_chatinput.text_submitted.connect(_on_chat_submitted)
	_chatinput.focus_exited.connect(_on_chat_focus_exited)


func _toggle_chat() -> void:
	if _chatinput == null or not is_instance_valid(_chatinput):
		return
	if _chat_open:
		_close_chat()
		return
	_chat_open = true
	_chat_peek_timer = 0.0
	_joy_vector = Vector2.ZERO
	_release_move()
	if _chatbg != null and is_instance_valid(_chatbg):
		_chatbg.visible = true
	if _chatlog != null and is_instance_valid(_chatlog):
		_chatlog.visible = true
	_chatinput.visible = true
	_joystick.visible = false
	for btn in _buttons:
		btn.visible = false
	_chatinput.grab_focus()


func _close_chat() -> void:
	_chat_open = false
	_chat_peek_timer = 0.0
	if _chatinput != null and is_instance_valid(_chatinput):
		_chatinput.visible = false
		_chatinput.release_focus()
	if _chatlog != null and is_instance_valid(_chatlog):
		_chatlog.visible = false
	if _chatbg != null and is_instance_valid(_chatbg):
		_chatbg.visible = false
	if _joystick != null:
		_joystick.visible = true
	for btn in _buttons:
		btn.visible = true
	_update_combat_buttons()
	_update_cave_exit_button()
	_release_move()


func _on_chat_submitted(_text: String) -> void:
	_close_chat()


func _on_chat_focus_exited() -> void:
	if _chat_open:
		# Небольшая задержка: клавиатура может сложиться раньше отправки.
		await get_tree().create_timer(0.15).timeout
		if _chat_open and _chatinput != null and not _chatinput.has_focus():
			_close_chat()


func _poll_chat_peek(delta: float) -> void:
	if _chatlog == null or not is_instance_valid(_chatlog):
		return
	_chat_poll_accum += delta
	if _chat_poll_accum < 0.5:
		if _chat_peek_timer > 0.0:
			_chat_peek_timer -= delta
			if _chat_peek_timer <= 0.0:
				_chatlog.visible = false
		return
	_chat_poll_accum = 0.0

	var length := _chat_text_length()
	if length > _last_chat_len and _chat_peek_timer <= 0.0 and not _chatlog.visible:
		if _chatbg != null and is_instance_valid(_chatbg):
			_chatbg.visible = true
		_chatlog.visible = true
		_chat_peek_timer = 6.0
	elif _chat_peek_timer > 0.0:
		_chat_peek_timer -= 0.5
		if _chat_peek_timer <= 0.0:
			if _chatbg != null and is_instance_valid(_chatbg):
				_chatbg.visible = false
			_chatlog.visible = false
	_last_chat_len = length


func _chat_text_length() -> int:
	if _chatlog == null or not is_instance_valid(_chatlog) or not (_chatlog is RichTextLabel):
		return 0
	return (_chatlog as RichTextLabel).get_paragraph_count()

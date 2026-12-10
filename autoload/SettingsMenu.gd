extends CanvasLayer
## Меню настроек, доступное и из главного меню, и прямо в игре.
##
## Строится кодом, чтобы не менять .tscn. Вкладки:
##   Экран — режим окна, разрешение, VSync, качество, лимит FPS;
##   Звук  — общая громкость, музыка, эффекты;
##   Управление — чувствительность мыши, геймпад и переназначение клавиш.

const OVERLAY_COLOR := Color(0.02, 0.02, 0.05, 0.72)
const PANEL_COLOR := Color(0.10, 0.09, 0.14, 0.98)
const ACCENT := Color(0.82, 0.66, 1.0, 1.0)
const MUTED := Color(0.72, 0.70, 0.80, 1.0)

## Диагностика производительности: в счётчик FPS добавляются время кадра,
## количество вызовов отрисовки и узлов. Для релиза выключить.
const PERF_DEBUG := false

## Варианты масштаба рендера для телефона (доля от физического разрешения).
## Ниже 0.75 интерфейс уже не помещается на телефоне с экраном 720p по высоте.
const RENDER_SCALES: Array[float] = [0.75, 0.85, 1.0]

var _root: Control
var _panel: PanelContainer
var _tabs: TabContainer
var _close_button: Button
var _fps_label: Label
var _fps_layer: CanvasLayer
var _fps_accum := 0.0

var _mode_option: Button
var _res_option: Button
var _vsync_check: CheckButton
var _quality_option: Button
var _quality_hint: Label
var _fps_option: Button
var _show_fps_check: CheckButton

var _master_slider: HSlider
var _master_value: Label
var _music_slider: HSlider
var _music_value: Label
var _sfx_slider: HSlider
var _sfx_value: Label

var _scheme_option: Button
var _gamepad_label: Label
var _sensitivity_slider: HSlider
var _sensitivity_value: Label
var _rebind_buttons: Dictionary = {}

var _capture_action := ""
var _capture_button: Button
var _syncing := false


func _ready() -> void:
	layer = 250
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build_ui()
	GameSettings.controls_changed.connect(_refresh_controls)
	GameSettings.display_changed.connect(_refresh_display)
	GameSettings.quality_applied.connect(_on_quality_applied)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_fit_panel):
		vp.size_changed.connect(_fit_panel)


## Подгоняет панель под текущий кадр: при мобильном рендер-скейле логический
## размер экрана меняется, и жёсткая высота панели вылезала за края.
func _fit_panel() -> void:
	if _panel == null:
		return
	var vp := get_viewport()
	if vp == null:
		return
	var view := vp.get_visible_rect().size
	_panel.custom_minimum_size = Vector2(
		minf(920.0, maxf(560.0, view.x - 60.0)),
		minf(640.0, maxf(300.0, view.y - 60.0))
	)


func _process(delta: float) -> void:
	if _fps_label == null:
		return
	_fps_label.visible = GameSettings.show_fps or PERF_DEBUG
	if not _fps_label.visible:
		return
	_fps_accum += delta
	if _fps_accum >= 0.25:
		_fps_accum = 0.0
		if PERF_DEBUG:
			var extra := ""
			var floor_node := get_tree().get_first_node_in_group("floor_streamer")
			if floor_node != null and floor_node.has_method("debug_stats"):
				extra = " | " + str(floor_node.call("debug_stats"))
			_fps_label.text = "FPS %d | CPU %.1f мс | физ %.1f | draw %d | prim %d | узлов %d | %dx%d%s" % [
				Engine.get_frames_per_second(),
				float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0,
				float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0,
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
				int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
				int(get_viewport().get_visible_rect().size.x),
				int(get_viewport().get_visible_rect().size.y),
				extra,
			]
		else:
			_fps_label.text = "FPS: %d" % Engine.get_frames_per_second()


func open() -> void:
	visible = true
	_fit_panel()
	_refresh_all()
	if _close_button != null:
		_close_button.grab_focus()


func close() -> void:
	_cancel_capture()
	visible = false
	GameSettings.save_settings()


func is_open() -> bool:
	return visible


# ==========================================
# ВВОД (ESC и переназначение клавиш)
# ==========================================
func _input(event: InputEvent) -> void:
	if not visible:
		return

	if _capture_action != "":
		if event is InputEventKey and event.pressed and not event.echo:
			var key_event := event as InputEventKey
			var code := key_event.physical_keycode
			if code == 0:
				code = key_event.keycode
			if code == KEY_ESCAPE:
				_cancel_capture()
			elif code > 0:
				GameSettings.rebind_action(_capture_action, code)
				_cancel_capture()
			get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


# ==========================================
# ПОСТРОЕНИЕ UI
# ==========================================
func _build_ui() -> void:
	_root = Control.new()
	_root.name = "SettingsRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = OVERLAY_COLOR
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(920, 640)
	_fit_panel()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.set_corner_radius_all(14)
	style.shadow_color = Color(0, 0, 0, 0.55)
	style.shadow_size = 18
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_bottom", 18)
	_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)

	# Заголовок
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	vbox.add_child(header)

	var title := Label.new()
	title.text = "НАСТРОЙКИ"
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", ACCENT)
	header.add_child(title)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	_close_button = Button.new()
	_close_button.text = "✕"
	_close_button.custom_minimum_size = Vector2(44, 38)
	_close_button.tooltip_text = "Закрыть (Esc)"
	_close_button.pressed.connect(close)
	header.add_child(_close_button)

	# Вкладки
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_tabs)

	_build_display_tab()
	_build_audio_tab()
	_build_controls_tab()

	# Нижняя панель
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	vbox.add_child(footer)

	var reset_all := Button.new()
	reset_all.text = "Сбросить всё"
	reset_all.custom_minimum_size = Vector2(170, 42)
	reset_all.pressed.connect(_on_reset_all_pressed)
	footer.add_child(reset_all)

	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)

	var done := Button.new()
	done.text = "Готово"
	done.custom_minimum_size = Vector2(170, 42)
	done.pressed.connect(close)
	footer.add_child(done)

	# Счётчик FPS поверх игры. Отдельный CanvasLayer, чтобы он был виден
	# и при закрытом меню настроек.
	_fps_label = Label.new()
	_fps_label.name = "FpsCounter"
	_fps_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_fps_label.offset_top = 6.0
	_fps_label.offset_bottom = 40.0
	_fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_fps_label.add_theme_font_size_override("font_size", 18)
	_fps_label.add_theme_color_override("font_color", Color(0.70, 1.0, 0.78, 1.0))
	_fps_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_fps_label.add_theme_constant_override("outline_size", 5)
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.visible = false
	_fps_layer = CanvasLayer.new()
	_fps_layer.name = "FpsLayer"
	_fps_layer.layer = 255
	_fps_layer.add_child(_fps_label)
	get_tree().root.add_child.call_deferred(_fps_layer)


func _make_tab(title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Без этого на телефоне содержимое вкладки нельзя прокрутить пальцем.
	scroll.scroll_deadzone = 18
	scroll.follow_focus = true
	_tabs.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	scroll.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)
	return box


func _add_row(box: VBoxContainer, label_text: String, control: Control, hint: String = "") -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	box.add_child(row)

	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = 220
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)

	if not hint.is_empty():
		var hint_label := Label.new()
		hint_label.text = hint
		hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint_label.add_theme_color_override("font_color", MUTED)
		hint_label.add_theme_font_size_override("font_size", 13)
		box.add_child(hint_label)


## Кнопка-переключатель вместо выпадающего списка: на телефоне
## OptionButton не открывается по тапу, а такая кнопка работает везде.
func _add_choice_row(
	box: VBoxContainer,
	label_text: String,
	labels: Array[String],
	selected: int,
	on_change: Callable,
	hint: String = ""
) -> Button:
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_ALL
	btn.custom_minimum_size = Vector2(260, 40)
	btn.add_theme_font_size_override("font_size", 16)
	btn.set_meta("choice_labels", labels)
	btn.set_meta("choice_index", clampi(selected, 0, maxi(0, labels.size() - 1)))
	_update_choice_text(btn)
	btn.pressed.connect(func() -> void:
		var count: int = (btn.get_meta("choice_labels") as Array).size()
		if count <= 0:
			return
		var idx: int = (int(btn.get_meta("choice_index")) + 1) % count
		btn.set_meta("choice_index", idx)
		_update_choice_text(btn)
		if not _syncing:
			on_change.call(idx)
	)
	_add_row(box, label_text, btn, hint)
	return btn


func _set_choice(btn: Button, index: int) -> void:
	if btn == null:
		return
	var labels: Array = btn.get_meta("choice_labels")
	btn.set_meta("choice_index", clampi(index, 0, maxi(0, labels.size() - 1)))
	_update_choice_text(btn)


func _update_choice_text(btn: Button) -> void:
	var labels: Array = btn.get_meta("choice_labels")
	var idx: int = int(btn.get_meta("choice_index"))
	if idx < 0 or idx >= labels.size():
		return
	btn.text = "‹ %s ›" % str(labels[idx])


func _add_slider_row(
	box: VBoxContainer,
	label_text: String,
	min_value: float,
	max_value: float,
	step: float,
	value: float,
	callback: Callable
) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)

	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = 220
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size.x = 300
	row.add_child(slider)

	var value_label := Label.new()
	value_label.custom_minimum_size.x = 64
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)

	var update_label := func(v: float) -> void:
		value_label.text = "%d%%" % int(round(v))
	update_label.call(slider.value)
	slider.value_changed.connect(func(v: float) -> void:
		update_label.call(v)
		if not _syncing:
			callback.call(v)
	)
	return [slider, value_label]


func _build_display_tab() -> void:
	var box := _make_tab("Экран")

	if GameSettings.is_mobile():
		var mobile_note := Label.new()
		mobile_note.text = "На телефоне игра всегда занимает весь экран. Разрешение и оконный режим меняются только на компьютере."
		mobile_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		mobile_note.add_theme_color_override("font_color", MUTED)
		mobile_note.add_theme_font_size_override("font_size", 14)
		box.add_child(mobile_note)

		var scale_labels: Array[String] = []
		var closest := 0
		for i in RENDER_SCALES.size():
			scale_labels.append("%d %%" % int(round(RENDER_SCALES[i] * 100.0)))
			if absf(RENDER_SCALES[i] - GameSettings.render_scale) < absf(RENDER_SCALES[closest] - GameSettings.render_scale):
				closest = i
		_add_choice_row(box, "Масштаб рендера", scale_labels, closest,
			func(idx: int) -> void: GameSettings.set_render_scale(RENDER_SCALES[idx]),
			"Главный рычаг FPS на телефоне: мир рисуется в уменьшенном кадре и растягивается на экран. 75 % — хороший баланс, 100 % — максимальная чёткость.")
	else:
		_mode_option = _add_choice_row(box, "Режим окна",
			["Оконный", "Полный экран", "Полный экран (эксклюзивный)"],
			GameSettings.display_mode, _on_mode_selected)

		_res_option = _add_choice_row(box, "Разрешение",
			GameSettings.RESOLUTION_LABELS, GameSettings.resolution_index,
			_on_resolution_selected,
			"Действует в оконном режиме. В полноэкранном используется разрешение монитора.")

	_vsync_check = CheckButton.new()
	_vsync_check.text = "Включена"
	_vsync_check.toggled.connect(_on_vsync_toggled)
	_add_row(box, "Вертикальная синхронизация", _vsync_check)

	_quality_option = _add_choice_row(box, "Качество графики",
		GameSettings.QUALITY_LABELS, maxi(0, GameSettings.QUALITY_LEVELS.find(GameSettings.quality)),
		_on_quality_selected)

	_quality_hint = Label.new()
	_quality_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_quality_hint.add_theme_color_override("font_color", MUTED)
	_quality_hint.add_theme_font_size_override("font_size", 13)
	box.add_child(_quality_hint)

	_fps_option = _add_choice_row(box, "Лимит FPS",
		GameSettings.FPS_LABELS, maxi(0, GameSettings.FPS_LIMITS.find(GameSettings.fps_limit)),
		_on_fps_selected,
		"Для слабых ноутбуков хватит 30–60 FPS: игра станет заметно холоднее и тише.")

	_show_fps_check = CheckButton.new()
	_show_fps_check.text = "Показывать счётчик"
	_show_fps_check.toggled.connect(_on_show_fps_toggled)
	_add_row(box, "Счётчик FPS", _show_fps_check)


func _build_audio_tab() -> void:
	var box := _make_tab("Звук")

	var info := Label.new()
	info.text = "Громкость применяется сразу. Музыка и эффекты вынесены на отдельные шины — их можно будет подключить без правки кода."
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_theme_color_override("font_color", MUTED)
	box.add_child(info)

	var master := _add_slider_row(box, "Общая громкость", 0.0, 100.0, 1.0, GameSettings.master_volume,
		func(v: float) -> void: GameSettings.set_volume("master", v))
	_master_slider = master[0]
	_master_value = master[1]

	var music := _add_slider_row(box, "Музыка", 0.0, 100.0, 1.0, GameSettings.music_volume,
		func(v: float) -> void: GameSettings.set_volume("music", v))
	_music_slider = music[0]
	_music_value = music[1]

	var sfx := _add_slider_row(box, "Эффекты", 0.0, 100.0, 1.0, GameSettings.sfx_volume,
		func(v: float) -> void: GameSettings.set_volume("sfx", v))
	_sfx_slider = sfx[0]
	_sfx_value = sfx[1]

	var hint := Label.new()
	hint.text = "Совет: если игра тормозит, сначала выключите пост-обработку и тени на вкладке «Экран» — звук на FPS не влияет."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", MUTED)
	hint.add_theme_font_size_override("font_size", 13)
	box.add_child(hint)


func _build_controls_tab() -> void:
	var box := _make_tab("Управление")

	_scheme_option = _add_choice_row(box, "Устройство ввода",
		GameSettings.INPUT_SCHEME_LABELS,
		maxi(0, GameSettings.INPUT_SCHEMES.find(GameSettings.input_scheme)),
		_on_scheme_selected,
		"«Геймпад» отключает клавиатуру для игровых действий, «Оба» разрешает всё сразу.")

	_gamepad_label = Label.new()
	_gamepad_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gamepad_label.add_theme_color_override("font_color", Color(0.70, 0.92, 0.74, 1.0))
	box.add_child(_gamepad_label)

	# Сенсорная раскладка: перетаскивание джойстика и кнопок.
	if GameSettings.is_mobile() or DisplayServer.is_touchscreen_available() or OS.get_environment("ZERKI_TOUCH") == "1":
		var touch_btn := Button.new()
		touch_btn.text = "Настроить раскладку"
		touch_btn.custom_minimum_size = Vector2(240, 40)
		touch_btn.pressed.connect(_on_touch_layout_pressed)
		_add_row(box, "Джойстик и кнопки", touch_btn,
			"Откроется экран, где элементы можно перетащить. Кнопки огня, рывка и парирования появляются только в мини-игре с РПГ.")

	var sens := _add_slider_row(box, "Чувствительность мыши", 20.0, 300.0, 5.0,
		GameSettings.mouse_sensitivity * 100.0,
		func(v: float) -> void: GameSettings.set_mouse_sensitivity(v / 100.0))
	_sensitivity_slider = sens[0]
	_sensitivity_value = sens[1]

	var keys_title := Label.new()
	keys_title.text = "Клавиши"
	keys_title.add_theme_font_size_override("font_size", 18)
	keys_title.add_theme_color_override("font_color", ACCENT)
	box.add_child(keys_title)

	var keys_hint := Label.new()
	keys_hint.text = "Нажмите на кнопку и введите новую клавишу. Esc отменяет переназначение. Геймпад использует стандартную раскладку."
	keys_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys_hint.add_theme_color_override("font_color", MUTED)
	keys_hint.add_theme_font_size_override("font_size", 13)
	box.add_child(keys_hint)

	for action in GameSettings.ACTIONS.keys():
		var action_name := str(action)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 16)
		box.add_child(row)

		var label := Label.new()
		label.text = str(GameSettings.ACTIONS[action]["label"])
		label.custom_minimum_size.x = 220
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(label)

		var button := Button.new()
		button.text = GameSettings.get_key_label(action_name)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 36)
		button.pressed.connect(_on_rebind_pressed.bind(action_name, button))
		row.add_child(button)
		_rebind_buttons[action_name] = button

	var reset_controls := Button.new()
	reset_controls.text = "Сбросить управление"
	reset_controls.custom_minimum_size = Vector2(220, 40)
	reset_controls.pressed.connect(_on_reset_controls_pressed)
	box.add_child(reset_controls)


# ==========================================
# ОБНОВЛЕНИЕ UI
# ==========================================
func _refresh_all() -> void:
	_refresh_display()
	_refresh_audio()
	_refresh_controls()
	_refresh_quality_hint()


func _refresh_display() -> void:
	if _quality_option == null:
		return
	_syncing = true
	if _mode_option != null:
		_set_choice(_mode_option, GameSettings.display_mode)
	if _res_option != null:
		_set_choice(_res_option, GameSettings.resolution_index)
	_vsync_check.button_pressed = GameSettings.vsync
	var qidx := GameSettings.QUALITY_LEVELS.find(GameSettings.quality)
	_set_choice(_quality_option, maxi(0, qidx))
	var fidx := GameSettings.FPS_LIMITS.find(GameSettings.fps_limit)
	_set_choice(_fps_option, maxi(0, fidx))
	_show_fps_check.button_pressed = GameSettings.show_fps
	_syncing = false
	_refresh_quality_hint()


func _refresh_audio() -> void:
	if _master_slider == null:
		return
	_syncing = true
	_master_slider.value = GameSettings.master_volume
	_music_slider.value = GameSettings.music_volume
	_sfx_slider.value = GameSettings.sfx_volume
	_master_value.text = "%d%%" % int(round(GameSettings.master_volume))
	_music_value.text = "%d%%" % int(round(GameSettings.music_volume))
	_sfx_value.text = "%d%%" % int(round(GameSettings.sfx_volume))
	_syncing = false


func _refresh_controls() -> void:
	if _scheme_option == null:
		return
	_syncing = true
	var idx := GameSettings.INPUT_SCHEMES.find(GameSettings.input_scheme)
	_set_choice(_scheme_option, maxi(0, idx))
	_sensitivity_slider.value = GameSettings.mouse_sensitivity * 100.0
	_sensitivity_value.text = "%d%%" % int(round(GameSettings.mouse_sensitivity * 100.0))
	for action in _rebind_buttons.keys():
		_rebind_buttons[action].text = GameSettings.get_key_label(str(action))
	_gamepad_label.text = GameSettings.get_gamepad_status()
	_syncing = false


func _refresh_quality_hint() -> void:
	if _quality_hint == null:
		return
	var effective := GameSettings.get_effective_quality()
	var descriptions := {
		"low": "Низкое: без теней, пост-обработки и снега. Самый высокий FPS.",
		"medium": "Среднее: мягкие тени фонаря, снег и пост-обработка без тяжёлых ламповых теней.",
		"high": "Высокое: все тени, снег и полная пост-обработка.",
	}
	var prefix := ""
	if GameSettings.quality == "auto":
		prefix = "Авто выбрало «%s». " % GameSettings.QUALITY_LABELS[
			GameSettings.QUALITY_LEVELS.find(effective)
		]
	_quality_hint.text = prefix + str(descriptions.get(effective, ""))


# ==========================================
# ОБРАБОТЧИКИ
# ==========================================
func _on_mode_selected(index: int) -> void:
	if _syncing:
		return
	GameSettings.set_display_mode(index)
	_refresh_display()


func _on_resolution_selected(index: int) -> void:
	if _syncing:
		return
	GameSettings.set_resolution_index(index)
	_refresh_display()


func _on_vsync_toggled(pressed: bool) -> void:
	if _syncing:
		return
	GameSettings.set_vsync(pressed)


func _on_quality_selected(index: int) -> void:
	if _syncing:
		return
	GameSettings.set_quality(GameSettings.QUALITY_LEVELS[clampi(index, 0, 3)])
	_refresh_display()


func _on_fps_selected(index: int) -> void:
	if _syncing:
		return
	GameSettings.set_fps_limit(GameSettings.FPS_LIMITS[clampi(index, 0, 3)])


func _on_show_fps_toggled(pressed: bool) -> void:
	if _syncing:
		return
	GameSettings.set_show_fps(pressed)


func _on_scheme_selected(index: int) -> void:
	if _syncing:
		return
	GameSettings.set_input_scheme(GameSettings.INPUT_SCHEMES[clampi(index, 0, 2)])
	_refresh_controls()


func _on_rebind_pressed(action: String, button: Button) -> void:
	if _capture_action != "":
		_cancel_capture()
	_capture_action = action
	_capture_button = button
	button.text = "Нажмите клавишу…"


func _cancel_capture() -> void:
	if _capture_button != null and _capture_action != "":
		_capture_button.text = GameSettings.get_key_label(_capture_action)
	_capture_action = ""
	_capture_button = null


func _on_reset_controls_pressed() -> void:
	GameSettings.reset_controls()
	_refresh_controls()


func _on_touch_layout_pressed() -> void:
	var tc := get_tree().root.get_node_or_null("TouchControls")
	if tc == null or not tc.has_method("open_layout_editor"):
		return
	close()
	tc.open_layout_editor()


func _on_reset_all_pressed() -> void:
	GameSettings.reset_all()
	_refresh_all()


func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	if _gamepad_label != null:
		_gamepad_label.text = GameSettings.get_gamepad_status()


func _on_quality_applied(_level: String) -> void:
	_refresh_quality_hint()

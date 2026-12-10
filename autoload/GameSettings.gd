extends Node
## Общие настройки игры: экран, качество графики, звук и управление.
##
## Файл настроек лежит в user://settings.cfg и переживает перезапуск.
## Качество графики применяется к освещению, пещере и частицам через
## сигнал quality_applied.

signal display_changed
signal audio_changed
signal controls_changed
signal quality_applied(level: String)
signal touch_layout_changed

const SETTINGS_PATH := "user://settings.cfg"

const QUALITY_LEVELS: Array[String] = ["auto", "low", "medium", "high"]
const QUALITY_LABELS: Array[String] = ["Авто", "Низкое", "Среднее", "Высокое"]
const INPUT_SCHEMES: Array[String] = ["keyboard", "gamepad", "both"]
const INPUT_SCHEME_LABELS: Array[String] = ["Клавиатура + мышь", "Геймпад", "Оба"]
const FPS_LIMITS: Array[int] = [30, 60, 120, 0]
const FPS_LABELS: Array[String] = ["30", "60", "120", "Без ограничения"]

## Индексы разрешений окна. 0x0 = текущее разрешение экрана.
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1280, 720),
	Vector2i(1366, 768),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
	Vector2i(2560, 1440),
	Vector2i(0, 0),
]
const RESOLUTION_LABELS: Array[String] = [
	"1280 × 720",
	"1366 × 768",
	"1600 × 900",
	"1920 × 1080",
	"2560 × 1440",
	"Как на экране",
]

## Раскладка сенсорного управления: центр каждого элемента в долях экрана.
## Значения можно менять перетаскиванием в настройках — они сохраняются.
const TOUCH_DEFAULTS: Dictionary = {
	"joystick": Vector2(0.070, 0.845),
	"fire": Vector2(0.900, 0.880),
	"interact": Vector2(0.830, 0.872),
	"dash": Vector2(0.830, 0.730),
	"parry": Vector2(0.750, 0.795),
	"chat": Vector2(0.735, 0.915),
	"cave_exit": Vector2(0.045, 0.245),
	"zoom_in": Vector2(0.750, 0.675),
	"zoom_out": Vector2(0.750, 0.585),
}

## Действия, которые можно переназначить. Клавиши по умолчанию совпадают
## с прежним управлением, чтобы ничего не сломать у старых игроков.
const ACTIONS: Dictionary = {
	"move_left": {"label": "Влево", "key": KEY_A},
	"move_right": {"label": "Вправо", "key": KEY_D},
	"move_up": {"label": "Вверх", "key": KEY_W},
	"move_down": {"label": "Вниз", "key": KEY_S},
	"dash": {"label": "Рывок", "key": KEY_SPACE},
	"parry": {"label": "Парирование", "key": KEY_E},
	"interact": {"label": "Взаимодействие (E)", "key": KEY_E},
	"fire": {"label": "Стрельба из РПГ", "key": KEY_F},
	"sleep": {"label": "Сон", "key": KEY_Z},
	"happy": {"label": "Радость", "key": KEY_X},
	"zoom_in": {"label": "Приблизить", "key": KEY_EQUAL},
	"zoom_out": {"label": "Отдалить", "key": KEY_MINUS},
	"chat": {"label": "Чат", "key": KEY_ENTER},
}

# --- Экран ---
var display_mode: int = 0          # 0 окно, 1 полный экран, 2 эксклюзивный
var resolution_index: int = 0
var vsync: bool = true
var fps_limit: int = 60
var quality: String = "auto"
var show_fps: bool = false
## На телефоне мир рисуется в уменьшенном кадре и растягивается на экран.
## Это главный рычаг FPS: заливка пикселей на слабых GPU стоит очень дорого.
var render_scale: float = 0.75

# --- Звук (0..100) ---
var master_volume: float = 100.0
var music_volume: float = 100.0
var sfx_volume: float = 100.0

# --- Управление ---
var mouse_sensitivity: float = 1.0
var input_scheme: String = "both"
var touch_layout: Dictionary = {}
var _bindings: Dictionary = {}

# --- Служебное ---
var _auto_quality: String = "medium"
var _effective_quality: String = "medium"
var _ready_done := false
var _is_mobile := false


func _ready() -> void:
	_is_mobile = OS.has_feature("mobile") or OS.has_feature("android")
	_auto_quality = _detect_auto_quality()
	_reset_bindings_to_defaults()
	_reset_touch_layout_defaults()
	load_settings()
	_effective_quality = _resolve_quality()
	apply_all()
	var win := get_window()
	if win != null and not win.size_changed.is_connected(_on_window_size_changed):
		win.size_changed.connect(_on_window_size_changed)
	# Полноэкранный режим на Android применяется не мгновенно — пересчитываем
	# размер кадра, когда окно реально получит финальные размеры.
	_apply_mobile_stretch.call_deferred()
	_ready_done = true


func _on_window_size_changed() -> void:
	_apply_mobile_stretch.call_deferred()


# ==========================================
# ЗАГРУЗКА / СОХРАНЕНИЕ
# ==========================================
func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return

	display_mode = clampi(int(cfg.get_value("display", "mode", display_mode)), 0, 2)
	resolution_index = clampi(int(cfg.get_value("display", "resolution_index", resolution_index)), 0, RESOLUTIONS.size() - 1)
	vsync = bool(cfg.get_value("display", "vsync", vsync))
	fps_limit = int(cfg.get_value("display", "fps_limit", fps_limit))
	if not FPS_LIMITS.has(fps_limit):
		fps_limit = 60
	quality = str(cfg.get_value("display", "quality", quality))
	if not QUALITY_LEVELS.has(quality):
		quality = "auto"
	show_fps = bool(cfg.get_value("display", "show_fps", show_fps))
	render_scale = clampf(float(cfg.get_value("display", "render_scale", render_scale)), 0.5, 1.0)

	master_volume = clampf(float(cfg.get_value("audio", "master", master_volume)), 0.0, 100.0)
	music_volume = clampf(float(cfg.get_value("audio", "music", music_volume)), 0.0, 100.0)
	sfx_volume = clampf(float(cfg.get_value("audio", "sfx", sfx_volume)), 0.0, 100.0)

	mouse_sensitivity = clampf(float(cfg.get_value("controls", "mouse_sensitivity", mouse_sensitivity)), 0.2, 3.0)
	input_scheme = str(cfg.get_value("controls", "input_scheme", input_scheme))
	if not INPUT_SCHEMES.has(input_scheme):
		input_scheme = "both"

	var saved_bindings = cfg.get_value("controls", "bindings", {})
	if saved_bindings is Dictionary:
		for action in saved_bindings.keys():
			var key := str(action)
			if _bindings.has(key):
				var code := int(saved_bindings[action])
				if code > 0:
					_bindings[key] = code

	for key in TOUCH_DEFAULTS.keys():
		var pos = cfg.get_value("touch", str(key), TOUCH_DEFAULTS[key])
		if pos is Vector2:
			# Старое место кнопки выхода из пещеры (рядом с чатом) больше
			# не используется — переносим её в левый верхний угол.
			if str(key) == "cave_exit" and pos.distance_to(Vector2(0.665, 0.915)) < 0.001:
				pos = TOUCH_DEFAULTS[key]
			touch_layout[str(key)] = _clamp_touch_pos(pos)


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("display", "mode", display_mode)
	cfg.set_value("display", "resolution_index", resolution_index)
	cfg.set_value("display", "vsync", vsync)
	cfg.set_value("display", "fps_limit", fps_limit)
	cfg.set_value("display", "quality", quality)
	cfg.set_value("display", "show_fps", show_fps)
	cfg.set_value("display", "render_scale", render_scale)

	cfg.set_value("audio", "master", master_volume)
	cfg.set_value("audio", "music", music_volume)
	cfg.set_value("audio", "sfx", sfx_volume)

	cfg.set_value("controls", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("controls", "input_scheme", input_scheme)
	var save_bindings := {}
	for action in _bindings.keys():
		save_bindings[str(action)] = int(_bindings[action])
	cfg.set_value("controls", "bindings", save_bindings)

	for key in TOUCH_DEFAULTS.keys():
		cfg.set_value("touch", str(key), touch_layout.get(str(key), TOUCH_DEFAULTS[key]))

	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		push_warning("GameSettings: не удалось сохранить настройки (%d)." % err)


# ==========================================
# ПРИМЕНЕНИЕ
# ==========================================
func apply_all() -> void:
	apply_display()
	apply_audio()
	apply_input()
	_emit_quality()


func apply_display() -> void:
	# В headless-режиме окна нет — не трогаем DisplayServer.
	if DisplayServer.get_name() == "headless":
		Engine.max_fps = fps_limit
		return

	var win := get_window()
	if win == null:
		return

	# На телефоне оконный режим и выбор разрешения бессмысленны: игра всегда
	# занимает весь экран. Иначе статус-бар и чёрные полосы обрезают интерфейс.
	if _is_mobile:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		# Телефон не должен гасить экран во время игры (и во время тестов).
		DisplayServer.screen_set_keep_on(true)
	else:
		match display_mode:
			0:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
				var res := _selected_resolution()
				if res != Vector2i.ZERO:
					DisplayServer.window_set_size(res)
					win.move_to_center()
			1:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
			2:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)

	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED
	)
	Engine.max_fps = fps_limit
	_apply_mobile_stretch()
	display_changed.emit()


## Пониженное разрешение кадра на телефоне.
##
## На слабом GPU пол и свет заливают весь экран пикселями, и каждый лишний
## мегапиксель стоит несколько миллисекунд. Режим VIEWPORT рисует кадр
## меньше экрана, а растягивает его композитор — это почти бесплатно.
## Интерфейс при этом остаётся адаптивным (anchors), просто чуть крупнее.
func _apply_mobile_stretch() -> void:
	if not _is_mobile:
		return
	var win := get_window()
	if win == null:
		return
	var real := DisplayServer.window_get_size()
	if real.x < 100 or real.y < 100:
		real = win.size
	if real.x < 100 or real.y < 100:
		return
	var s := clampf(render_scale, 0.5, 1.0)
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	win.content_scale_size = Vector2i(roundi(real.x * s), roundi(real.y * s))


func get_render_scale() -> float:
	return render_scale if _is_mobile else 1.0


func set_render_scale(value: float) -> void:
	render_scale = clampf(value, 0.5, 1.0)
	_apply_mobile_stretch()
	display_changed.emit()
	save_settings()


func apply_audio() -> void:
	_set_bus_volume(0, master_volume)  # Master
	var music := _ensure_bus("Music", "Master")
	var sfx := _ensure_bus("SFX", "Master")
	_set_bus_volume(music, music_volume)
	_set_bus_volume(sfx, sfx_volume)
	audio_changed.emit()


func apply_input() -> void:
	for action in ACTIONS.keys():
		var action_name := str(action)
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name, 0.2)
		InputMap.action_erase_events(action_name)
		InputMap.action_set_deadzone(action_name, 0.2)

		var keycode := int(_bindings.get(action_name, ACTIONS[action]["key"]))
		if input_scheme != "gamepad" and keycode > 0:
			var key_event := InputEventKey.new()
			key_event.physical_keycode = keycode
			InputMap.action_add_event(action_name, key_event)

		if input_scheme != "keyboard":
			for event in _joy_events_for(action_name):
				InputMap.action_add_event(action_name, event)

	# Мышь стреляет правой кнопкой в любом режиме, кроме чистого геймпада.
	if input_scheme != "gamepad":
		var mouse_event := InputEventMouseButton.new()
		mouse_event.button_index = MOUSE_BUTTON_RIGHT
		InputMap.action_add_event("fire", mouse_event)

	_apply_ui_gamepad_events()
	controls_changed.emit()


func _apply_ui_gamepad_events() -> void:
	# Меню должны листаться геймпадом даже в режиме «клавиатура».
	var dirs := {
		"ui_left": [_joy_axis(JOY_AXIS_LEFT_X, -1.0), _joy_button(JOY_BUTTON_DPAD_LEFT)],
		"ui_right": [_joy_axis(JOY_AXIS_LEFT_X, 1.0), _joy_button(JOY_BUTTON_DPAD_RIGHT)],
		"ui_up": [_joy_axis(JOY_AXIS_LEFT_Y, -1.0), _joy_button(JOY_BUTTON_DPAD_UP)],
		"ui_down": [_joy_axis(JOY_AXIS_LEFT_Y, 1.0), _joy_button(JOY_BUTTON_DPAD_DOWN)],
		"ui_accept": [_joy_button(JOY_BUTTON_A)],
		"ui_cancel": [_joy_button(JOY_BUTTON_B)],
	}
	for action in dirs.keys():
		if not InputMap.has_action(action):
			continue
		for event in dirs[action]:
			if not InputMap.action_has_event(action, event):
				InputMap.action_add_event(action, event)


func _joy_events_for(action: String) -> Array:
	match action:
		"move_left":
			return [_joy_axis(JOY_AXIS_LEFT_X, -1.0), _joy_button(JOY_BUTTON_DPAD_LEFT)]
		"move_right":
			return [_joy_axis(JOY_AXIS_LEFT_X, 1.0), _joy_button(JOY_BUTTON_DPAD_RIGHT)]
		"move_up":
			return [_joy_axis(JOY_AXIS_LEFT_Y, -1.0), _joy_button(JOY_BUTTON_DPAD_UP)]
		"move_down":
			return [_joy_axis(JOY_AXIS_LEFT_Y, 1.0), _joy_button(JOY_BUTTON_DPAD_DOWN)]
		"dash":
			return [_joy_button(JOY_BUTTON_A)]
		"parry":
			return [_joy_button(JOY_BUTTON_X)]
		"interact":
			return [_joy_button(JOY_BUTTON_Y)]
		"fire":
			return [_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0), _joy_button(JOY_BUTTON_RIGHT_SHOULDER)]
		"sleep":
			return [_joy_button(JOY_BUTTON_LEFT_STICK)]
		"happy":
			return [_joy_button(JOY_BUTTON_RIGHT_STICK)]
		"zoom_in":
			return [_joy_button(JOY_BUTTON_RIGHT_SHOULDER)]
		"zoom_out":
			return [_joy_button(JOY_BUTTON_LEFT_SHOULDER)]
		"chat":
			return [_joy_button(JOY_BUTTON_BACK)]
	return []


func _joy_button(button: JoyButton) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	return event


func _joy_axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	return event


func _ensure_bus(bus_name: String, send_to: String) -> int:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx != -1:
		return idx
	idx = AudioServer.bus_count
	AudioServer.add_bus(idx)
	AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, send_to)
	return idx


func _set_bus_volume(idx: int, value: float) -> void:
	var linear := clampf(value / 100.0, 0.0, 1.0)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.0001)))
	AudioServer.set_bus_mute(idx, linear <= 0.001)


# ==========================================
# НАСТРОЙКИ ЭКРАНА
# ==========================================
func set_display_mode(mode: int) -> void:
	display_mode = clampi(mode, 0, 2)
	apply_display()
	save_settings()


func set_resolution_index(index: int) -> void:
	resolution_index = clampi(index, 0, RESOLUTIONS.size() - 1)
	apply_display()
	save_settings()


func set_vsync(enabled: bool) -> void:
	vsync = enabled
	apply_display()
	save_settings()


func set_fps_limit(limit: int) -> void:
	fps_limit = limit if FPS_LIMITS.has(limit) else 60
	apply_display()
	save_settings()


func set_show_fps(enabled: bool) -> void:
	show_fps = enabled
	save_settings()
	display_changed.emit()


func is_mobile() -> bool:
	return _is_mobile


# ==========================================
# СЕНСОРНАЯ РАСКЛАДКА
# ==========================================
func get_touch_pos(id: String) -> Vector2:
	return touch_layout.get(id, TOUCH_DEFAULTS.get(id, Vector2(0.5, 0.5)))


func set_touch_pos(id: String, pos: Vector2) -> void:
	if not TOUCH_DEFAULTS.has(id):
		return
	touch_layout[id] = _clamp_touch_pos(pos)
	touch_layout_changed.emit()


func reset_touch_layout() -> void:
	_reset_touch_layout_defaults()
	touch_layout_changed.emit()
	save_settings()


func save_touch_layout() -> void:
	save_settings()


func _reset_touch_layout_defaults() -> void:
	touch_layout.clear()
	for key in TOUCH_DEFAULTS.keys():
		touch_layout[str(key)] = TOUCH_DEFAULTS[key]


func _clamp_touch_pos(pos: Vector2) -> Vector2:
	return Vector2(clampf(pos.x, 0.03, 0.97), clampf(pos.y, 0.04, 0.96))


func set_quality(value: String) -> void:
	if not QUALITY_LEVELS.has(value):
		return
	quality = value
	var new_effective := _resolve_quality()
	var changed := new_effective != _effective_quality
	_effective_quality = new_effective
	save_settings()
	if changed:
		quality_applied.emit(_effective_quality)


func get_effective_quality() -> String:
	return _effective_quality


func get_particle_scale() -> float:
	match _effective_quality:
		"low":
			return 0.45
		"medium":
			return 0.75
	return 1.0


func is_low_end() -> bool:
	return _effective_quality == "low"


func _selected_resolution() -> Vector2i:
	if resolution_index < 0 or resolution_index >= RESOLUTIONS.size():
		return Vector2i(1280, 720)
	return RESOLUTIONS[resolution_index]


func _resolve_quality() -> String:
	if quality == "auto":
		return _auto_quality
	return quality


func _detect_auto_quality() -> String:
	# Телефон почти всегда слабее ноутбука: сразу низкий пресет.
	if _is_mobile:
		return "low"
	var gpu := ""
	if RenderingServer.get_video_adapter_name() != "":
		gpu = RenderingServer.get_video_adapter_name()
	if RenderingServer.get_video_adapter_vendor() != "":
		gpu += " " + RenderingServer.get_video_adapter_vendor()
	gpu = gpu.to_lower()
	var cores := OS.get_processor_count()

	# Слабое встроенное видео или совсем немного ядер — сразу низкий пресет.
	if gpu.contains("intel") or gpu.contains("uhd") or gpu.contains("iris") \
		or gpu.contains("vega") or gpu.contains("microsoft basic") \
		or gpu.contains("llvmpipe") or cores <= 4:
		return "low"

	# Заведомо быстрая дискретная карта — можно включить все эффекты.
	if gpu.contains("rtx") or gpu.contains("geforce") or gpu.contains("radeon rx") \
		or gpu.contains("quadro") or gpu.contains("arc a") or gpu.contains("arc b"):
		return "high"

	return "medium"


func _emit_quality() -> void:
	quality_applied.emit(_effective_quality)


# ==========================================
# НАСТРОЙКИ ЗВУКА
# ==========================================
func set_volume(channel: String, value: float) -> void:
	var v := clampf(value, 0.0, 100.0)
	match channel:
		"master":
			master_volume = v
		"music":
			music_volume = v
		"sfx":
			sfx_volume = v
		_:
			return
	apply_audio()
	save_settings()


# ==========================================
# НАСТРОЙКИ УПРАВЛЕНИЯ
# ==========================================
func set_mouse_sensitivity(value: float) -> void:
	mouse_sensitivity = clampf(value, 0.2, 3.0)
	controls_changed.emit()
	save_settings()


func set_input_scheme(scheme: String) -> void:
	if not INPUT_SCHEMES.has(scheme):
		return
	input_scheme = scheme
	apply_input()
	save_settings()


func rebind_action(action: String, keycode: int) -> void:
	if not _bindings.has(action) or keycode <= 0:
		return
	_bindings[action] = keycode
	apply_input()
	save_settings()


func get_keycode(action: String) -> int:
	return int(_bindings.get(action, 0))


func get_key_label(action: String) -> String:
	var code := get_keycode(action)
	if code <= 0:
		return "—"
	return OS.get_keycode_string(code)


func reset_controls() -> void:
	_reset_bindings_to_defaults()
	mouse_sensitivity = 1.0
	input_scheme = "both"
	apply_input()
	save_settings()


func reset_all() -> void:
	display_mode = 0
	resolution_index = 0
	vsync = true
	fps_limit = 60
	quality = "auto"
	show_fps = false
	render_scale = 0.75 if _is_mobile else 1.0
	master_volume = 100.0
	music_volume = 100.0
	sfx_volume = 100.0
	_reset_bindings_to_defaults()
	mouse_sensitivity = 1.0
	input_scheme = "both"
	_reset_touch_layout_defaults()
	_effective_quality = _resolve_quality()
	apply_all()
	save_settings()


func _reset_bindings_to_defaults() -> void:
	_bindings.clear()
	for action in ACTIONS.keys():
		_bindings[str(action)] = int(ACTIONS[action]["key"])


func get_gamepad_status() -> String:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		return "Геймпад не подключён"
	var names: Array[String] = []
	for id in pads:
		names.append("%s (ID %d)" % [Input.get_joy_name(id), id])
	return "Подключено: " + ", ".join(PackedStringArray(names))

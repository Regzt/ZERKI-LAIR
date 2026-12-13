extends Node2D
## Слот-автомат на карте города.
##
## Всё строится в рантайме, чтобы не трогать World.tscn:
##   - сам автомат стоит рядом со спавном игроков;
##   - подойти и нажать E — открывается окно с тремя барабанами;
##   - одна крутка стоит SPIN_COST монет;
##   - при выигрыше над автоматом всплывает «вы выйграли N монет».
##
## Все проценты и суммы вынесены в блок настроек ниже — их можно менять
## без правки остального кода. Сумма шансов не обязана быть ровно 100:
## код сам нормализует их по общему весу.

# ============================================================
#                        НАСТРОЙКИ
# ============================================================
## Сколько монет стоит одна крутка.
const SPIN_COST := 10

## Шансы в процентах (можно ставить любые числа).
const CHANCE_NOTHING := 90.0   # ничего не выпало
const CHANCE_REFUND := 9.0     # вернулась ставка
const CHANCE_BIG := 1.999        # большой выигрыш
const CHANCE_JACKPOT := 0.001    # джекпот

## Сколько монет начисляется при выигрыше (сверх списанной ставки).
const PAYOUT_REFUND := 10      # возврат ставки
const PAYOUT_BIG := 100        # большой выигрыш
const PAYOUT_JACKPOT := 1000   # джекпот

## Где на карте стоит автомат и с какого расстояния с ним можно играть.
const MACHINE_POS := Vector2(240.0, -40.0)
const INTERACT_RADIUS := 130.0

# Пиксельная текстура корпуса в мире (как у остальных объектов).
const CABINET_TEX := "res://assets/world/slot_machine/slot_machine.png"
const CABINET_REGION := Rect2(7, 1, 19, 28)
const CABINET_SCALE := 4.0
const CABINET_ORIGIN := Vector2(-38.0, -118.0)

## Символы на барабанах.
const REEL_SYMBOLS: Array[String] = ["7", "★", "◆", "$", "♦"]
## Барабаны останавливаются по очереди: сначала левый, потом средний, потом правый.
const REEL_STOP_TIMES: Array[float] = [0.72, 0.98, 1.24]
## Ширина барабана, высота одной ячейки ленты и высота видимого окна.
## Окно выше ячейки: сверху и снизу видны части соседних символов —
## это и даёт эффект объёмного вращающегося барабана.
const REEL_W := 100.0
const REEL_CELL_H := 100.0
const REEL_VIEW_H := 250.0
## Смещение ленты, при котором центральная ячейка стоит ровно в центре окна.
const REEL_CENTER_OFFSET := (REEL_VIEW_H - REEL_CELL_H) * 0.5
## Длина ленты: 8 повторов символов + 1 ячейка для стыка.
const REEL_STRIP_LABELS := 41
## Период бесшовной прокрутки: 5 символов × 5 повторов = 25 ячеек.
const REEL_WRAP_H := REEL_CELL_H * 25.0
## Изометрия барабанов: сила сжатия и затемнения символов у краёв окна.
const ISO_SQUASH := 0.80
const ISO_DIM := 0.61
## Звуки автомата.
const LEVER_SFX_PATH := "res://assets/sfx/lever_pull.wav"
const SPIN_SFX_PATH := "res://assets/sfx/spin_loop.wav"
const REEL_SFX_PATH := "res://assets/sfx/reel_loop.wav"
const LEVER_SFX_DB := -2.0
const SPIN_SFX_DB := -7.0
const REEL_SFX_DB := -16.0
const WIN_SFX_PATH := "res://assets/sfx/win_coins.wav"
const JACKPOT_SFX_PATH := "res://assets/sfx/jackpot_coins.wav"
const WIN_SFX_DB := -4.0
const JACKPOT_SFX_DB := -2.5
## Три барабана звучат чуть по-разному, чтобы не сливаться в один тон.
const REEL_SFX_PITCH: Array[float] = [0.92, 1.0, 1.08]
## Музыка крутки вступает только после того, как отзвучит рычаг (0.66 с).
const SPIN_MUSIC_DELAY := 0.72
## Лёгкий откат барабанов перед стартом (anticipation).
const ANTICIPATION := 0.14
## Время разгона барабанов до полной скорости.
const ACCEL_TIME := 0.30
## Сколько секунд третий барабан держит интригу, если первые два совпали.
const INTRIGUE_HOLD := 2.0
# ============================================================

const GOLD := Color(1.0, 0.80, 0.30)
const GOLD_DARK := Color(0.42, 0.28, 0.08)
const TEXT_MAIN := Color(1.0, 0.96, 0.86)
const TEXT_MUTED := Color(0.72, 0.70, 0.80)
const WIN_COLOR := Color(1.0, 0.88, 0.35)
const LOSE_COLOR := Color(0.72, 0.72, 0.80)
const JACKPOT_COLOR := Color(1.0, 0.45, 0.95)
const BULB_COLORS: Array[Color] = [
	Color(1.0, 0.24, 0.36),
	Color(1.0, 0.82, 0.22),
	Color(0.30, 0.78, 1.0),
	Color(0.45, 1.0, 0.55),
	Color(0.90, 0.40, 1.0),
]

var _rng := RandomNumberGenerator.new()

# --- Визуал автомата ---
var _hint_label: Label = null
var _cabinet_sprite: Sprite2D = null
var _spark_tex: Texture2D = null
var _coin_tex: Texture2D = null
var _star_tex: Texture2D = null
var _light_time := 0.0
var _fx_accum := 0.0
var _icons_dirty := true
var _win_flash := 0.0
var _strobe := 0.0
var _win_line := 0.0
var _dim := 0.0

# --- UI ---
var _ui_root: Control = null
var _panel: Panel = null
var _panel_flash: ColorRect = null
var _balance_label: Label = null
var _result_label: Label = null
var _strip_views: Array[Control] = []
var _strips: Array[VBoxContainer] = []
## Символы каждой ленты: у всех барабанов свой порядок, поэтому две
## выигрышные ленты с одинаковой фигурой не выглядят копиями друг друга.
var _strip_cells: Array = []
var _reel_mode: Array[String] = []
var _reel_speed: Array[float] = []
var _frame_styles: Array[StyleBoxFlat] = []
var _reel_frames: Array[Panel] = []
var _reel_glasses: Array[Control] = []
var _cabinet_fx = null
var _lever = null
var _reels_row: HBoxContainer = null
var _sfx_lever: AudioStreamPlayer = null
var _sfx_spin: AudioStreamPlayer = null
var _sfx_reels: Array[AudioStreamPlayer] = []
var _sfx_win: AudioStreamPlayer = null
var _win_stream: AudioStream = null
var _jackpot_stream: AudioStream = null
var _spin_fade: Tween = null
var _reel_in_fade: Tween = null
var _reel_fades: Array = [null, null, null]
var _spin_elapsed := 0.0
var _intrigue := false

# --- Состояние ---
var _player_near := false
var _spinning := false

func _ready() -> void:
	_rng.randomize()
	position = MACHINE_POS
	_spark_tex = _make_spark_texture()
	_coin_tex = _make_coin_texture()
	_star_tex = _make_star_texture()
	_build_machine_visual()
	_build_collision()
	_build_ui()
	_setup_sfx()
	if not GameState.coins_changed.is_connected(_on_coins_changed):
		GameState.coins_changed.connect(_on_coins_changed)
	_update_money_ui()
	set_process(true)

# ============================================================
#                       ТЕКСТУРЫ-ЭФФЕКТЫ
# ============================================================
func _make_spark_texture() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 32
	tex.height = 32
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	return tex

## Монетка для фонтана частиц — рисуется попиксельно в маленькую текстуру.
func _make_coin_texture() -> Texture2D:
	var n := 32
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(n * 0.5, n * 0.5)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			var col := Color(0, 0, 0, 0)
			if d <= 15.5:
				col = Color(0.50, 0.29, 0.03, 1.0)
			if d <= 14.0:
				var t := clampf(1.0 - d / 14.0, 0.0, 1.0)
				col = Color(0.95, 0.64, 0.10).lerp(Color(1.0, 0.97, 0.62), t)
			if d <= 9.5 and d >= 7.5:
				col = Color(0.70, 0.43, 0.05, 1.0)
			if d <= 2.6:
				col = Color(1.0, 0.93, 0.58, 1.0)
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

## Звёздочка для фонтана частиц.
func _make_star_texture() -> Texture2D:
	var n := 32
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(n * 0.5, n * 0.5)
	var pts := PackedVector2Array()
	for i in 10:
		var ang := -PI * 0.5 + float(i) * PI / 5.0
		var r := 14.0 if i % 2 == 0 else 6.0
		pts.append(c + Vector2(cos(ang), sin(ang)) * r)
	for y in n:
		for x in n:
			var pt := Vector2(x + 0.5, y + 0.5)
			if Geometry2D.is_point_in_polygon(pt, pts):
				var t := clampf(float(y) / float(n), 0.0, 1.0)
				img.set_pixel(x, y, Color(1.0, 0.88, 0.30).lerp(Color(1.0, 0.52, 0.08), t))
	return ImageTexture.create_from_image(img)

# ============================================================
#                     ВИЗУАЛ АВТОМАТА
# ============================================================
func _draw() -> void:
	# Мягкая тень на земле под пиксельным корпусом.
	draw_set_transform(Vector2(0, -2), 0.0, Vector2(1.0, 0.32))
	draw_circle(Vector2.ZERO, 42.0, Color(0, 0, 0, 0.32))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _build_machine_visual() -> void:
	# Корпус автомата — готовая пиксельная текстура, как у остальных объектов мира.
	_cabinet_sprite = Sprite2D.new()
	_cabinet_sprite.name = "Cabinet"
	_cabinet_sprite.texture = load(CABINET_TEX)
	_cabinet_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_cabinet_sprite.region_enabled = true
	_cabinet_sprite.region_rect = CABINET_REGION
	_cabinet_sprite.centered = false
	_cabinet_sprite.position = CABINET_ORIGIN
	_cabinet_sprite.scale = Vector2(CABINET_SCALE, CABINET_SCALE)
	add_child(_cabinet_sprite)

	# Подсказка «E — играть» появляется рядом с автоматом.
	_hint_label = _make_world_label(Rect2(-110, -178, 220, 32), "E — играть", 16, WIN_COLOR)
	_hint_label.visible = false
	_hint_label.z_index = 5

func _make_world_label(rect: Rect2, text: String, font_size: int, color: Color) -> Label:
	var lbl := Label.new()
	lbl.position = rect.position
	lbl.size = rect.size
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0.02, 0.01, 0.04, 1))
	lbl.add_theme_constant_override("outline_size", 5)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(lbl)
	return lbl

func _build_collision() -> void:
	var body := StaticBody2D.new()
	body.name = "Body"
	body.collision_layer = 1
	body.collision_mask = 0
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(76, 112)
	cs.shape = shape
	cs.position = Vector2(0, -62)
	body.add_child(cs)
	add_child(body)

# ============================================================
#                        ИНТЕРФЕЙС
# ============================================================
func _build_ui() -> void:
	var parent := get_parent()
	if parent == null:
		return
	_ui_root = parent.get_node_or_null("CanvasLayer/UIRoot") as Control
	if _ui_root == null:
		return

	_build_panel()

## Загружает звуки рычага и прокрутки. Если файлов нет — игра просто молчит.
func _setup_sfx() -> void:
	var bus := "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"

	_sfx_lever = AudioStreamPlayer.new()
	_sfx_lever.name = "LeverSfx"
	_sfx_lever.stream = load(LEVER_SFX_PATH) if ResourceLoader.exists(LEVER_SFX_PATH) else null
	_sfx_lever.bus = bus
	_sfx_lever.volume_db = LEVER_SFX_DB
	add_child(_sfx_lever)

	var spin_stream: AudioStream = null
	if ResourceLoader.exists(SPIN_SFX_PATH):
		spin_stream = load(SPIN_SFX_PATH)
		if spin_stream is AudioStreamWAV:
			var wav := spin_stream as AudioStreamWAV
			var frames := int(round(wav.get_length() * wav.mix_rate))
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_begin = 0
			wav.loop_end = maxi(frames, 1)
	_sfx_spin = AudioStreamPlayer.new()
	_sfx_spin.name = "SpinSfx"
	_sfx_spin.stream = spin_stream
	_sfx_spin.bus = bus
	_sfx_spin.volume_db = SPIN_SFX_DB
	add_child(_sfx_spin)

	var reel_stream: AudioStream = null
	if ResourceLoader.exists(REEL_SFX_PATH):
		reel_stream = load(REEL_SFX_PATH)
		if reel_stream is AudioStreamWAV:
			var rwav := reel_stream as AudioStreamWAV
			var rframes := int(round(rwav.get_length() * rwav.mix_rate))
			rwav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			rwav.loop_begin = 0
			rwav.loop_end = maxi(rframes, 1)
	if ResourceLoader.exists(WIN_SFX_PATH):
		_win_stream = load(WIN_SFX_PATH)
	if ResourceLoader.exists(JACKPOT_SFX_PATH):
		_jackpot_stream = load(JACKPOT_SFX_PATH)
	_sfx_win = AudioStreamPlayer.new()
	_sfx_win.name = "WinSfx"
	_sfx_win.bus = bus
	_sfx_win.volume_db = WIN_SFX_DB
	add_child(_sfx_win)

	for i in 3:
		var rp := AudioStreamPlayer.new()
		rp.name = "ReelSfx%d" % i
		rp.stream = reel_stream
		rp.bus = bus
		rp.volume_db = REEL_SFX_DB
		rp.pitch_scale = REEL_SFX_PITCH[i]
		add_child(rp)
		_sfx_reels.append(rp)

## Звон монет при выигрыше: для джекпота — отдельная, более крупная версия.
func _play_win_sfx(jackpot: bool) -> void:
	if _sfx_win == null:
		return
	var stream: AudioStream = _jackpot_stream if jackpot else _win_stream
	if stream == null:
		return
	_sfx_win.stop()
	_sfx_win.stream = stream
	_sfx_win.volume_db = JACKPOT_SFX_DB if jackpot else WIN_SFX_DB
	_sfx_win.play()

func _play_lever_sfx() -> void:
	if _sfx_lever != null and _sfx_lever.stream != null:
		_sfx_lever.play()

func _start_spin_sfx() -> void:
	_start_reel_sfx()
	if _sfx_spin == null or _sfx_spin.stream == null:
		return
	if _spin_fade != null and _spin_fade.is_valid():
		_spin_fade.kill()
	# Музыка молчит, пока звучит рычаг, и вступает с началом лупа.
	_sfx_spin.stop()
	_sfx_spin.volume_db = -30.0
	_spin_fade = create_tween()
	_spin_fade.tween_interval(SPIN_MUSIC_DELAY)
	_spin_fade.tween_callback(func() -> void:
		_sfx_spin.play()
	)
	_spin_fade.tween_property(_sfx_spin, "volume_db", SPIN_SFX_DB, 0.25)

func _start_reel_sfx() -> void:
	if _reel_in_fade != null and _reel_in_fade.is_valid():
		_reel_in_fade.kill()
	for i in _sfx_reels.size():
		var p := _sfx_reels[i]
		if p.stream == null:
			continue
		if i < _reel_fades.size():
			var old: Tween = _reel_fades[i]
			if old != null and old.is_valid():
				old.kill()
		p.stop()
		p.volume_db = -34.0
	# Барабаны вступают чуть позже рычага, чтобы не перекрывать его щелчок.
	_reel_in_fade = create_tween()
	_reel_in_fade.tween_interval(0.20)
	_reel_in_fade.tween_callback(func() -> void:
		for p in _sfx_reels:
			if p.stream != null:
				p.play()
	)
	for p in _sfx_reels:
		_reel_in_fade.parallel().tween_property(p, "volume_db", REEL_SFX_DB, 0.18)

func _stop_reel_audio(index: int, fade: float = 0.08) -> void:
	if index < 0 or index >= _sfx_reels.size():
		return
	if index < _reel_fades.size():
		var old: Tween = _reel_fades[index]
		if old != null and old.is_valid():
			old.kill()
	var p := _sfx_reels[index]
	if not p.playing:
		return
	var tw := create_tween()
	if index < _reel_fades.size():
		_reel_fades[index] = tw
	tw.tween_property(p, "volume_db", -45.0, fade)
	tw.tween_callback(func() -> void:
		p.stop()
		p.volume_db = REEL_SFX_DB
	)

func _stop_spin_sfx() -> void:
	if _spin_fade != null and _spin_fade.is_valid():
		_spin_fade.kill()
	if _reel_in_fade != null and _reel_in_fade.is_valid():
		_reel_in_fade.kill()
	for i in _sfx_reels.size():
		_stop_reel_audio(i, 0.22)
	if _sfx_spin == null or not _sfx_spin.playing:
		return
	var player := _sfx_spin
	_spin_fade = create_tween()
	_spin_fade.tween_property(player, "volume_db", -40.0, 0.22)
	_spin_fade.tween_callback(func() -> void:
		player.stop()
		player.volume_db = SPIN_SFX_DB
	)

func _build_panel() -> void:
	_panel = Panel.new()
	_panel.name = "SlotMachinePanel"
	_panel.visible = false
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_panel.offset_left = -210.0
	_panel.offset_top = -243.0
	_panel.offset_right = 210.0
	_panel.offset_bottom = 243.0

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.06, 0.14, 0.98)
	style.border_color = Color(0.92, 0.68, 0.25)
	style.set_border_width_all(4)
	style.set_corner_radius_all(16)
	style.set_content_margin_all(10)
	style.shadow_color = Color(0, 0, 0, 0.5)
	style.shadow_size = 10
	_panel.add_theme_stylebox_override("panel", style)
	_ui_root.add_child(_panel)

	# Задник корпуса: объёмная рамка, вывеска и бегущие лампочки.
	_cabinet_fx = CabinetFX.new()
	_cabinet_fx.name = "CabinetFX"
	_cabinet_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cabinet_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_cabinet_fx)

	var box := VBoxContainer.new()
	box.name = "VBox"
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 22.0
	box.offset_top = 16.0
	box.offset_right = -22.0
	box.offset_bottom = -16.0
	box.add_theme_constant_override("separation", 9)
	_panel.add_child(box)

	var title := Label.new()
	title.text = "★ ZERKI SLOTS ★"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 25)
	title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.55))
	title.add_theme_color_override("font_outline_color", Color(0.30, 0.05, 0.10, 1))
	title.add_theme_constant_override("outline_size", 7)
	box.add_child(title)

	var balance_panel := PanelContainer.new()
	var balance_style := StyleBoxFlat.new()
	balance_style.bg_color = Color(0.22, 0.13, 0.05, 0.95)
	balance_style.border_color = Color(0.95, 0.72, 0.28)
	balance_style.set_border_width_all(2)
	balance_style.set_corner_radius_all(9)
	balance_style.set_content_margin_all(7)
	balance_panel.add_theme_stylebox_override("panel", balance_style)
	box.add_child(balance_panel)

	_balance_label = Label.new()
	_balance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_balance_label.add_theme_font_size_override("font_size", 21)
	_balance_label.add_theme_color_override("font_color", Color(1.0, 0.90, 0.45))
	_balance_label.add_theme_color_override("font_outline_color", Color(0.14, 0.05, 0.02, 1))
	_balance_label.add_theme_constant_override("outline_size", 4)
	balance_panel.add_child(_balance_label)

	var reels := HBoxContainer.new()
	_reels_row = reels
	reels.alignment = BoxContainer.ALIGNMENT_CENTER
	reels.add_theme_constant_override("separation", 8)
	box.add_child(reels)

	# Свой порядок символов на каждом барабане: даже если выигрышные фигуры
	# совпали, символы сверху и снизу на лентах будут разными.
	var reel_orders: Array = []
	for i in 3:
		var order := _make_reel_order(reel_orders)
		reel_orders.append(order)
		var cells := PackedStringArray()
		for k in REEL_STRIP_LABELS:
			cells.append(order[k % order.size()])
		_strip_cells.append(cells)

		var frame := Panel.new()
		frame.custom_minimum_size = Vector2(REEL_W, REEL_VIEW_H)
		frame.clip_contents = true
		var frame_style := StyleBoxFlat.new()
		frame_style.bg_color = Color(0.03, 0.02, 0.06)
		frame_style.border_color = Color(0.72, 0.52, 0.18)
		frame_style.set_border_width_all(3)
		frame_style.set_corner_radius_all(9)
		frame_style.shadow_color = Color(0, 0, 0, 0.55)
		frame_style.shadow_size = 4
		frame.add_theme_stylebox_override("panel", frame_style)
		_frame_styles.append(frame_style)
		_reel_frames.append(frame)
		reels.add_child(frame)

		# Окно барабана: внутри него вертикально прокручивается лента символов.
		var view := Control.new()
		view.name = "ReelView"
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		view.clip_contents = true
		view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		view.pivot_offset = Vector2(REEL_W * 0.5, REEL_VIEW_H * 0.5)
		frame.add_child(view)
		_strip_views.append(view)

		var strip := VBoxContainer.new()
		strip.name = "ReelStrip"
		strip.add_theme_constant_override("separation", 0)
		# Разные стартовые символы, чтобы до первой прокрутки не светилось 7-7-7.
		strip.position = Vector2(0.0, REEL_CENTER_OFFSET - REEL_CELL_H * float((i * 2 + 1) % REEL_SYMBOLS.size()))
		strip.size = Vector2(REEL_W, REEL_CELL_H * float(REEL_STRIP_LABELS))
		view.add_child(strip)
		_strips.append(strip)

		for k in REEL_STRIP_LABELS:
			var icon := SymbolIcon.new()
			icon.custom_minimum_size = Vector2(REEL_W, REEL_CELL_H)
			icon.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			icon.set_kind(cells[k])
			strip.add_child(icon)

		# Выпуклое стекло, тени сверху/снизу и подсветка линии выигрыша.
		var glass := ReelGlass.new()
		glass.name = "ReelGlass"
		glass.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		glass.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.add_child(glass)
		_reel_glasses.append(glass)

		_reel_mode.append("idle")
		_reel_speed.append(0.0)

	# Рычаг будет отдельно закреплён на правой кромке корпуса.

	# Распорка: подпись выигрыша прижата к нижнему лотку автомата.
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 4)
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(spacer)

	_result_label = Label.new()
	_result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_result_label.custom_minimum_size = Vector2(0, 38)
	_result_label.add_theme_font_size_override("font_size", 20)
	_result_label.add_theme_color_override("font_color", WIN_COLOR)
	_result_label.add_theme_color_override("font_outline_color", Color(0.03, 0.02, 0.05, 1))
	_result_label.add_theme_constant_override("outline_size", 4)
	box.add_child(_result_label)



	# Вспышка поверх окна при выигрыше.
	_panel_flash = ColorRect.new()
	_panel_flash.name = "WinFlash"
	_panel_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel_flash.color = Color(1.0, 0.86, 0.42, 0.0)
	_panel_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_panel_flash)

	# Рычаг вынесен на правую кромку корпуса, как у настоящего автомата:
	# он выступает за панель и физически оттягивается вниз.
	_lever = LeverWidget.new()
	_lever.name = "Lever"
	_lever.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_lever.offset_left = -46.0
	_lever.offset_top = 88.0
	_lever.offset_right = 30.0
	_lever.offset_bottom = 205.0
	_lever.pulled.connect(_on_lever_pulled)
	_panel.add_child(_lever)

	# На телефоне Esc нет — показываем отдельный крестик в углу окна.
	if GameSettings.is_mobile():
		var close_x := Button.new()
		close_x.name = "CloseX"
		close_x.text = "✕"
		close_x.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		close_x.offset_left = -58.0
		close_x.offset_top = 12.0
		close_x.offset_right = -14.0
		close_x.offset_bottom = 56.0
		close_x.add_theme_font_size_override("font_size", 24)
		close_x.add_theme_color_override("font_color", Color(1.0, 0.90, 0.90))
		_style_button(close_x, Color(0.52, 0.12, 0.16))
		close_x.pressed.connect(_close_ui)
		_panel.add_child(close_x)

func _style_button(btn: Button, base: Color) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = base
	normal.border_color = Color(1.0, 0.86, 0.40)
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(11)
	normal.shadow_color = Color(0, 0, 0, 0.45)
	normal.shadow_size = 5
	normal.content_margin_left = 10
	normal.content_margin_right = 10
	normal.content_margin_top = 6
	normal.content_margin_bottom = 6

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = base.lightened(0.14)
	hover.border_color = Color(1.0, 0.94, 0.62)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = base.darkened(0.18)
	pressed.border_color = Color(1.0, 0.96, 0.72)

	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = base.darkened(0.42)
	disabled.border_color = Color(0.55, 0.48, 0.40, 0.85)
	disabled.shadow_size = 2

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("disabled", disabled)
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())

func _on_lever_pulled() -> void:
	if _spinning:
		return
	_do_spin()

func _update_money_ui() -> void:
	var coins := GameState.get_coins()
	if _balance_label != null:
		_balance_label.text = "БАЛАНС: %d  ·  КРУТКА: %d" % [coins, SPIN_COST]

func _on_coins_changed(_coins: int) -> void:
	_update_money_ui()

# ============================================================
#                       ЛОГИКА ИГРЫ
# ============================================================
func _on_spin_pressed() -> void:
	_do_spin()

func _do_spin() -> void:
	if _spinning:
		return
	if GameState.get_coins() < SPIN_COST:
		_float_text("Нужно %d монет" % SPIN_COST, LOSE_COLOR)
		return

	if not GameState.spend_coins(SPIN_COST):
		return

	# Новый запуск обрывает звон монет от прошлого выигрыша, чтобы звуки не липли.
	if _sfx_win != null:
		_sfx_win.stop()

	_spinning = true
	_result_label.text = ""
	_update_money_ui()
	_play_lever_sfx()
	if _lever != null:
		_lever.pull()

	var outcome := _roll_outcome()
	var final_symbols: Array = outcome["symbols"]
	var suspense := str(final_symbols[0]) == str(final_symbols[1])

	_start_spin_sfx()
	_start_reels()
	_intrigue = false
	var elapsed := 0.0
	for i in 3:
		var extra := 0.0
		if i == 2 and suspense:
			# Первые два совпали — третий барабан держит паузу ровно INTRIGUE_HOLD секунд.
			extra = maxf(0.0, INTRIGUE_HOLD - (REEL_STOP_TIMES[2] - REEL_STOP_TIMES[1]))
			_intrigue = true
		var stop_at: float = ANTICIPATION + REEL_STOP_TIMES[i] + extra
		var wait_time := stop_at - elapsed
		if wait_time > 0.0:
			await get_tree().create_timer(wait_time).timeout
			if not is_inside_tree():
				return
			elapsed = stop_at
		_land_reel(i, str(final_symbols[i]))
		_punch_frame(i)
	_intrigue = false

	# Даём последнему барабану докувыркаться и «упасть» на символ.
	await get_tree().create_timer(0.80).timeout
	if not is_inside_tree():
		return
	_stop_spin_sfx()

	var payout: int = int(outcome["payout"])
	if payout > 0:
		GameState.add_coins(payout)
		var jackpot := payout >= PAYOUT_JACKPOT
		_play_win_sfx(jackpot)
		var line := ("ДЖЕКПОТ: %d" % payout) if jackpot else ("ВЫИГРЫШ: %d" % payout)
		_result_label.text = line
		var col := JACKPOT_COLOR if jackpot else WIN_COLOR
		_result_label.add_theme_color_override("font_color", col)
		_float_text("+%d монет" % payout, col)
		_celebrate(col, jackpot)
	else:
		# Нижняя подпись показывает только выигрыш — при проигрыше она пустая.
		_result_label.text = ""
		_lose_puff()

	_spinning = false
	_update_money_ui()

func _roll_outcome() -> Dictionary:
	var w_nothing := maxf(CHANCE_NOTHING, 0.0)
	var w_refund := maxf(CHANCE_REFUND, 0.0)
	var w_big := maxf(CHANCE_BIG, 0.0)
	var w_jackpot := maxf(CHANCE_JACKPOT, 0.0)
	var total := w_nothing + w_refund + w_big + w_jackpot
	if total <= 0.0:
		return {"payout": 0, "symbols": _random_symbols()}

	var roll := _rng.randf() * total
	if roll < w_nothing:
		return {"payout": 0, "symbols": _random_symbols()}
	roll -= w_nothing
	if roll < w_refund:
		return {"payout": PAYOUT_REFUND, "symbols": ["$", "$", "$"]}
	roll -= w_refund
	if roll < w_big:
		return {"payout": PAYOUT_BIG, "symbols": ["★", "★", "★"]}
	return {"payout": PAYOUT_JACKPOT, "symbols": ["7", "7", "7"]}

func _random_symbols() -> Array:
	var result: Array = []
	for i in 3:
		result.append(REEL_SYMBOLS[_rng.randi_range(0, REEL_SYMBOLS.size() - 1)])
	# При «пустом» результате не показываем три одинаковых символа,
	# чтобы игрок не думал, что выиграл. Замена обязана отличаться от
	# выпавшего символа, иначе трипс иногда оставался и не оплачивался.
	if result[0] == result[1] and result[1] == result[2]:
		var idx := _rng.randi_range(0, 2)
		var base := REEL_SYMBOLS.find(str(result[idx]))
		var offset := _rng.randi_range(1, REEL_SYMBOLS.size() - 1)
		result[idx] = REEL_SYMBOLS[(maxi(base, 0) + offset) % REEL_SYMBOLS.size()]
	return result

## Готовит уникальный порядок символов для очередного барабана. Стараемся
## избежать ситуации, когда у двух лент вокруг одного и того же символа стоят
## одинаковые соседи — иначе при выигрыше барабаны выглядят абсолютно
## одинаковыми сверху донизу.
func _make_reel_order(used_orders: Array) -> Array:
	var order: Array = REEL_SYMBOLS.duplicate()
	var fallback: Array = order.duplicate()
	for _attempt in 200:
		_shuffle_array(order)
		var clash := false
		for used in used_orders:
			if _share_neighborhood(order, used):
				clash = true
				break
		if not clash:
			return order
		fallback = order.duplicate()
	return fallback

func _shuffle_array(arr: Array) -> void:
	for idx in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, idx)
		var tmp = arr[idx]
		arr[idx] = arr[j]
		arr[j] = tmp

## Есть ли символ, вокруг которого у двух порядков стоят одинаковые соседи.
func _share_neighborhood(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for idx in a.size():
		var s: String = a[idx]
		var bidx := b.find(s)
		if bidx < 0:
			continue
		var a_prev: String = a[(idx - 1 + a.size()) % a.size()]
		var a_next: String = a[(idx + 1) % a.size()]
		var b_prev: String = b[(bidx - 1 + b.size()) % b.size()]
		var b_next: String = b[(bidx + 1) % b.size()]
		if a_prev == b_prev and a_next == b_next:
			return true
	return false

## Запуск прокрутки всех трёх лент с лёгким откатом перед разгоном.
func _start_reels() -> void:
	_spin_elapsed = 0.0
	for i in _strips.size():
		_reel_mode[i] = "anticipate"
		_reel_speed[i] = _rng.randf_range(1700.0, 2200.0)
		var strip := _strips[i]
		while strip.position.y <= -REEL_WRAP_H:
			strip.position.y += REEL_WRAP_H
		while strip.position.y > 0.0:
			strip.position.y -= REEL_WRAP_H
		var target_y := strip.position.y - 20.0
		var t := create_tween()
		t.tween_property(strip, "position:y", target_y, ANTICIPATION * 0.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		t.tween_callback(func() -> void:
			_reel_mode[i] = "spin"
		)

## Прокрутка ленты на dist пикселей с бесшовным зацикливанием.
func _scroll_strip(index: int, dist: float) -> void:
	if index < 0 or index >= _strips.size():
		return
	var strip := _strips[index]
	strip.position.y -= dist
	while strip.position.y <= -REEL_WRAP_H:
		strip.position.y += REEL_WRAP_H

## Плавная остановка барабана: торможение под текущую скорость + отскок.
func _land_reel(index: int, symbol: String) -> void:
	if index < 0 or index >= _strips.size():
		return
	var strip := _strips[index]
	# Нормализуем ленту в один период.
	while strip.position.y <= -REEL_WRAP_H:
		strip.position.y += REEL_WRAP_H
	var cur := (REEL_CENTER_OFFSET - strip.position.y) / REEL_CELL_H
	var cells: PackedStringArray = _strip_cells[index]
	var target_cell := int(ceil(cur))
	var guard := 0
	while cells[target_cell % cells.size()] != symbol and guard < cells.size():
		target_cell += 1
		guard += 1
	# Не останавливаемся почти сразу — даём ленте прокрутиться вперёд.
	if float(target_cell) - cur < 0.6:
		target_cell += REEL_SYMBOLS.size()
	var target_y := REEL_CENTER_OFFSET - float(target_cell) * REEL_CELL_H
	var distance := (float(target_cell) - cur) * REEL_CELL_H
	# Небольшой заброс за символ, из которого барабан «упадёт» на место.
	var overshoot := REEL_CELL_H * 0.18
	# Кубическое торможение начинается со скорости 3*d/t, поэтому t = 3*d/v:
	# так лента не ускоряется и не дёргается в момент начала остановки.
	# Границы растут слева направо, чтобы барабаны точно вставали по очереди.
	var travel := distance + overshoot
	var speed := maxf(_reel_speed[index] if index < _reel_speed.size() else 2000.0, 1.0)
	var min_dur := 0.20 + 0.06 * float(index)
	var max_dur := 0.42 + 0.08 * float(index)
	var duration := clampf(3.0 * travel / speed, min_dur, max_dur)
	_reel_mode[index] = "stopping"
	var t := create_tween()
	t.tween_property(strip, "position:y", target_y - overshoot, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(strip, "position:y", target_y, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.finished.connect(func() -> void:
		_reel_mode[index] = "idle"
		_stop_reel_audio(index)
	)

## Лёгкий «удар» рамки при остановке барабана.
func _punch_frame(index: int) -> void:
	if index < 0 or index >= _reel_frames.size():
		return
	var frame := _reel_frames[index]
	frame.pivot_offset = frame.size * 0.5
	var t := create_tween()
	t.tween_property(frame, "scale", Vector2(1.06, 1.06), 0.07).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(frame, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

# ============================================================
#                    ЭФФЕКТЫ ВЫИГРЫША
# ============================================================
func _celebrate(color: Color, jackpot: bool) -> void:
	_win_flash = 1.2
	_strobe = 1.0
	_win_line = 1.0
	_burst_particles(color, 40 if not jackpot else 80)
	_emit_burst(_coin_tex, 20 if not jackpot else 44, self, Vector2(0, -72), Color(1, 1, 1, 1), 330.0)
	_emit_burst(_star_tex, 12 if not jackpot else 26, self, Vector2(0, -86), Color(1, 1, 1, 1), 260.0)
	if _ui_root != null and _panel != null:
		_emit_burst(_coin_tex, 12 if not jackpot else 26, _ui_root, _panel.position + _panel.size * 0.5, Color(1, 1, 1, 1), 280.0)
	_shake_panel(10.0 if not jackpot else 16.0, 8)
	_shake_machine(6.0 if not jackpot else 10.0, 8)
	_pulse_win_frames(jackpot)
	_flash_panel()

func _burst_particles(color: Color, amount: int) -> void:
	_emit_burst(_spark_tex, amount, self, Vector2(0, -72), color, 300.0)

## Универсальный фонтан частиц (искры, монеты, звёзды).
func _emit_burst(texture: Texture2D, amount: int, parent: Node, pos: Vector2, color: Color, speed: float) -> void:
	var p := CPUParticles2D.new()
	p.position = pos
	p.amount = amount
	p.lifetime = 1.5
	p.one_shot = true
	p.explosiveness = 0.92
	p.direction = Vector2(0, -1)
	p.spread = 60.0
	p.gravity = Vector2(0, 720)
	p.initial_velocity_min = speed * 0.55
	p.initial_velocity_max = speed * 1.5
	p.angular_velocity_min = -480.0
	p.angular_velocity_max = 480.0
	p.scale_amount_min = 0.55
	p.scale_amount_max = 1.2
	p.color = color
	p.texture = texture
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	p.emission_rect_extents = Vector2(46, 6)
	p.z_index = 60
	parent.add_child(p)
	p.emitting = true
	get_tree().create_timer(1.9).timeout.connect(p.queue_free)

## Короткий визуальный «пшик» при проигрыше.
func _lose_puff() -> void:
	_dim = 1.0
	_emit_burst(_spark_tex, 14, self, Vector2(0, -80), Color(0.62, 0.62, 0.72, 0.55), 120.0)

## Пульсация барабанов с выигрышными символами.
func _pulse_win_frames(jackpot: bool) -> void:
	var amount := 1.14 if jackpot else 1.07
	for i in _reel_frames.size():
		var frame := _reel_frames[i]
		frame.pivot_offset = frame.size * 0.5
		var t := create_tween()
		t.tween_interval(0.06 * float(i))
		for k in 2:
			t.tween_property(frame, "scale", Vector2(amount, amount), 0.12).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
			t.tween_property(frame, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		if i < _strips.size():
			var strip := _strips[i]
			var glow_t := create_tween()
			glow_t.tween_property(strip, "modulate", Color(1.35, 1.32, 1.12), 0.12)
			glow_t.tween_property(strip, "modulate", Color(1, 1, 1), 0.45)

func _flash_panel() -> void:
	if _panel_flash == null:
		return
	_panel_flash.color = Color(1.0, 0.86, 0.42, 0.0)
	var t := create_tween()
	t.tween_property(_panel_flash, "color:a", 0.55, 0.05)
	t.tween_property(_panel_flash, "color:a", 0.0, 0.35)

func _shake_panel(strength: float, steps: int) -> void:
	if _panel == null:
		return
	var base := _panel.position
	var t := create_tween()
	for i in steps:
		var off := Vector2(_rng.randf_range(-strength, strength), _rng.randf_range(-strength, strength))
		t.tween_property(_panel, "position", base + off, 0.04)
	t.tween_property(_panel, "position", base, 0.08)

## Лёгкая тряска самого автомата в мире.
func _shake_machine(strength: float, steps: int) -> void:
	var base := MACHINE_POS
	var t := create_tween()
	for i in steps:
		var off := Vector2(_rng.randf_range(-strength, strength), _rng.randf_range(-strength, strength))
		t.tween_property(self, "position", base + off, 0.04)
	t.tween_property(self, "position", base, 0.08)

## Всплывающая надпись над автоматом.
func _float_text(text: String, color: Color) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 24)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0.02, 0.01, 0.03, 1))
	lbl.add_theme_constant_override("outline_size", 7)
	lbl.position = Vector2(-160, -198)
	lbl.size = Vector2(320, 44)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.z_index = 50
	add_child(lbl)

	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(lbl, "position:y", lbl.position.y - 70.0, 1.1)
	t.tween_property(lbl, "modulate:a", 0.0, 0.9).set_delay(0.35)
	t.chain().tween_callback(lbl.queue_free)

# ============================================================
#                     ВЗАИМОДЕЙСТВИЕ
# ============================================================
func _open_ui() -> void:
	if _panel == null:
		return
	_panel.visible = true
	_icons_dirty = true
	_hint_label.visible = false
	_result_label.text = ""
	_update_money_ui()

func _close_ui() -> void:
	_stop_spin_sfx()
	if _panel != null:
		_panel.visible = false
	if _hint_label != null:
		_hint_label.visible = _player_near

func _is_typing() -> bool:
	var focus := get_viewport().gui_get_focus_owner()
	return focus is LineEdit or focus is TextEdit

func _unhandled_input(event: InputEvent) -> void:
	if SettingsMenu.is_open():
		return

	# Клик по корпусу или рычагу автомата в мире — открыть окно.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not _is_typing():
		var local := to_local(get_global_mouse_position())
		var on_body := Rect2(-44, -124, 88, 124).has_point(local)
		var on_lever := local.distance_to(Vector2(30, -90)) <= 24.0
		if _player_near and (on_body or on_lever) and (_panel == null or not _panel.visible):
			_open_ui()
			get_viewport().set_input_as_handled()
			return

	if event.is_action_pressed("ui_cancel") and _panel != null and _panel.visible:
		_close_ui()
		get_viewport().set_input_as_handled()
		return
	if not event.is_action_pressed("interact") or _is_typing():
		return
	if not _player_near:
		return
	if _panel != null and _panel.visible:
		_on_spin_pressed()
	else:
		_open_ui()
	get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	_light_time += delta

	# Держим рычаг по вертикали ровно на уровне ряда барабанов.
	if _lever != null and _reels_row != null and _panel != null:
		var row_top := _reels_row.global_position.y - _panel.global_position.y
		_lever.offset_top = row_top - 4.0
		_lever.offset_bottom = row_top + _reels_row.size.y + 10.0

	_win_flash = maxf(0.0, _win_flash - delta * 1.8)
	_strobe = maxf(0.0, _strobe - delta * 0.8)
	_win_line = maxf(0.0, _win_line - delta * 0.9)
	_dim = maxf(0.0, _dim - delta * 1.4)

	# Лёгкая вспышка при выигрыше и притухание при проигрыше.
	if _cabinet_sprite != null:
		var flash := clampf(_win_flash, 0.0, 1.0)
		var dim := clampf(_dim, 0.0, 1.0)
		var col := Color(1, 1, 1).lerp(Color(1.65, 1.50, 1.05), flash * 0.7)
		col = col.lerp(Color(0.55, 0.55, 0.62), dim * 0.75)
		_cabinet_sprite.modulate = col

	# Пульсация рамок барабанов.
	# Тень корпуса статична — перерисовывать её каждый кадр не нужно.

	var ramp := 0.0
	if _spinning:
		_spin_elapsed += delta
		ramp = clampf((_spin_elapsed - ANTICIPATION * 0.6) / ACCEL_TIME, 0.0, 1.0)
		ramp = ramp * ramp

	# Прокрутка лент барабанов.
	if _spinning:
		for i in _strips.size():
			if _reel_mode[i] == "spin":
				_scroll_strip(i, _reel_speed[i] * maxf(ramp, 0.08) * delta)
			var view := _strip_views[i]
			var target_scale_y := 1.0
			if _reel_mode[i] == "spin":
				target_scale_y = 1.0 + 0.05 * ramp
			view.scale.y = lerpf(view.scale.y, target_scale_y, minf(1.0, delta * 12.0))

	if _panel != null and _panel.visible:
		for i in _frame_styles.size():
			var s: StyleBoxFlat = _frame_styles[i]
			var new_col: Color
			if _intrigue and i == 2:
				var f := 0.5 + 0.5 * sin(_light_time * 18.0)
				new_col = Color(1.0, 0.22, 0.22).lerp(GOLD, f)
			elif _spinning:
				new_col = BULB_COLORS[(i + int(_light_time * 14.0)) % BULB_COLORS.size()]
			else:
				var idle_pulse := 0.5 + 0.5 * sin(_light_time * 3.0)
				new_col = Color(0.84, 0.60, 0.20).lerp(Color(1.0, 0.88, 0.46), idle_pulse)
			if s.border_color != new_col:
				s.border_color = new_col

		for i in _reel_glasses.size():
			var glass := _reel_glasses[i]
			var strip := _strips[i]
			# Когда барабаны стоят и выигрыш не светится, картинка не меняется.
			if not _spinning and _win_line <= 0.001 and _win_flash <= 0.001:
				continue
			glass.set("win_glow", _win_line)
			glass.set("blur", 1.0 if _reel_mode[i] == "spin" else 0.0)
			glass.set("phase", fposmod((REEL_CENTER_OFFSET - strip.position.y) / REEL_CELL_H, 1.0))
			glass.queue_redraw()

		# Изометрия: у краёв окна символы сплющиваются и чуть темнеют,
		# в центре — остаются нормальными. Так барабан читается как объёмный.
		if _spinning:
			_icons_dirty = true
		if _icons_dirty:
			for i in _strips.size():
				var view: Control = _strip_views[i]
				var strip: VBoxContainer = _strips[i]
				var half: float = maxf(view.size.y * 0.5, 1.0)
				var strip_y: float = strip.position.y
				for child in strip.get_children():
					var icon := child as SymbolIcon
					if icon == null:
						continue
					var cy: float = strip_y + icon.position.y + icon.size.y * 0.5
					if cy < -icon.size.y or cy > view.size.y + icon.size.y:
						continue
					var d: float = clampf((cy - half) / half, -1.3, 1.3)
					icon.squash = 1.0 - ISO_SQUASH * d * d
					var bright: float = clampf(1.0 - ISO_DIM * d * d, 0.20, 1.0)
					var tint := Color(bright, bright, bright, 1.0)
					if icon.modulate != tint:
						icon.modulate = tint
			if not _spinning:
				_icons_dirty = false

	if _cabinet_fx != null:
		# Неоновую подсветку корпуса достаточно обновлять 20 раз в секунду.
		_fx_accum += delta
		if _fx_accum >= 0.05:
			_fx_accum = 0.0
			_cabinet_fx.set("time", _light_time)
			_cabinet_fx.set("spin", _spinning)
			_cabinet_fx.set("win", _strobe)
			_cabinet_fx.set("dim", _dim)
			_cabinet_fx.queue_redraw()

	# Позиция игрока и окно.
	var p := get_tree().get_first_node_in_group("local_player")
	if p == null or not is_instance_valid(p):
		_player_near = false
		if _hint_label != null:
			_hint_label.visible = false
		return

	var dist: float = p.global_position.distance_to(global_position)
	_player_near = dist <= INTERACT_RADIUS

	if _panel != null and _panel.visible:
		_hint_label.visible = false
		# Если игрок отошёл или погиб — окно закрывается само.
		if dist > INTERACT_RADIUS + 80.0 or p.get("is_dead") == true:
			_close_ui()
	else:
		_hint_label.visible = _player_near

# ============================================================
#              ПРОЦЕДУРНЫЕ СИМВОЛЫ И ЭЛЕМЕНТЫ КОРПУСА
# ============================================================
## Яркий процедурный символ барабана с градиентом, обводкой и бликом.
class SymbolIcon extends Control:
	var kind := "7"
	## Вертикальное сжатие для изометрии: 1.0 в центре окна,
	## меньше — когда символ уходит к верхнему/нижнему краю.
	var squash: float = 1.0:
		set(value):
			var v := clampf(value, 0.05, 1.0)
			if absf(v - squash) < 0.005:
				return
			squash = v
			queue_redraw()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_kind(value: String) -> void:
		kind = value
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var s := minf(size.x, size.y) * 0.5
		if s <= 1.0:
			return
		# Сжимаем фигуру к её центру — получается перспектива барабана.
		draw_set_transform(c, 0.0, Vector2(1.0, squash))
		match kind:
			"7":
				_draw_seven(Vector2.ZERO, s)
			"★":
				_draw_star(Vector2.ZERO, s)
			"◆":
				_draw_gem(Vector2.ZERO, s)
			"$":
				_draw_coin(Vector2.ZERO, s)
			"♦":
				_draw_heart(Vector2.ZERO, s)
			_:
				_draw_seven(Vector2.ZERO, s)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	## Рисует фигуру с тенью, тёмной обводкой и вертикальным градиентом.
	func _draw_shape(points: PackedVector2Array, center: Vector2, top: Color, bottom: Color) -> void:
		var shadow := PackedVector2Array()
		for p in points:
			shadow.append(p + Vector2(0, 4))
		draw_colored_polygon(shadow, Color(0, 0, 0, 0.35))

		var outer := PackedVector2Array()
		for p in points:
			outer.append(center + (p - center) * 1.09)
		draw_colored_polygon(outer, Color(0.10, 0.05, 0.03, 1.0))

		var colors := PackedColorArray()
		var min_y := 1e20
		var max_y := -1e20
		for p in points:
			min_y = minf(min_y, p.y)
			max_y = maxf(max_y, p.y)
		var span := maxf(0.001, max_y - min_y)
		for p in points:
			colors.append(top.lerp(bottom, (p.y - min_y) / span))
		draw_polygon(points, colors)

	func _draw_seven(c: Vector2, s: float) -> void:
		var pts := PackedVector2Array([
			c + Vector2(-0.66, -0.74) * s,
			c + Vector2(0.66, -0.74) * s,
			c + Vector2(0.16, 0.76) * s,
			c + Vector2(-0.14, 0.76) * s,
			c + Vector2(0.30, -0.40) * s,
			c + Vector2(-0.52, -0.40) * s,
		])
		_draw_shape(pts, c, Color(1.0, 0.94, 0.38), Color(0.90, 0.46, 0.04))
		draw_line(c + Vector2(-0.46, -0.63) * s, c + Vector2(0.42, -0.63) * s, Color(1, 1, 0.92, 0.8), maxf(1.5, s * 0.07), true)

	func _draw_star(c: Vector2, s: float) -> void:
		var pts := PackedVector2Array()
		for i in 10:
			var ang := -PI * 0.5 + float(i) * PI / 5.0
			var r := (0.92 if i % 2 == 0 else 0.40) * s
			pts.append(c + Vector2(cos(ang), sin(ang)) * r)
		_draw_shape(pts, c, Color(1.0, 1.0, 0.58), Color(1.0, 0.60, 0.07))
		draw_circle(c + Vector2(0, -0.02) * s, s * 0.15, Color(1, 1, 0.92, 0.85))

	func _draw_gem(c: Vector2, s: float) -> void:
		var pts := PackedVector2Array([
			c + Vector2(0, -0.86) * s,
			c + Vector2(0.74, 0) * s,
			c + Vector2(0, 0.86) * s,
			c + Vector2(-0.74, 0) * s,
		])
		_draw_shape(pts, c, Color(0.58, 0.97, 1.0), Color(0.10, 0.42, 0.95))
		var facet := Color(0.85, 1.0, 1.0, 0.55)
		draw_line(c + Vector2(-0.44, -0.34) * s, c + Vector2(0.0, 0.38) * s, facet, maxf(1.0, s * 0.035), true)
		draw_line(c + Vector2(0.44, -0.34) * s, c + Vector2(0.0, 0.38) * s, facet, maxf(1.0, s * 0.035), true)
		draw_line(c + Vector2(-0.52, -0.20) * s, c + Vector2(0.52, -0.20) * s, Color(1, 1, 1, 0.45), maxf(1.0, s * 0.025), true)
		draw_circle(c + Vector2(-0.20, -0.38) * s, s * 0.10, Color(1, 1, 1, 0.8))

	func _draw_coin(c: Vector2, s: float) -> void:
		var r := s * 0.84
		draw_circle(c + Vector2(0, 4), r, Color(0, 0, 0, 0.35))
		draw_circle(c, r * 1.08, Color(0.35, 0.18, 0.03, 1.0))
		var steps := 14
		for i in steps:
			var t := float(i) / float(steps - 1)
			var rr := r * lerpf(1.02, 0.30, t)
			var col := Color(1.0, 0.97, 0.62).lerp(Color(0.92, 0.56, 0.07), t)
			draw_circle(c, rr, col)
		draw_arc(c, r * 0.78, 0.0, TAU, 40, Color(0.70, 0.42, 0.04, 1), maxf(1.0, s * 0.05), true)
		var dark := Color(0.42, 0.22, 0.02, 1.0)
		draw_rect(Rect2(c.x - s * 0.045, c.y - s * 0.34, s * 0.09, s * 0.68), dark)
		draw_arc(c + Vector2(0, -s * 0.15), s * 0.22, deg_to_rad(15), deg_to_rad(300), 24, dark, maxf(1.5, s * 0.09), true)
		draw_arc(c + Vector2(0, s * 0.15), s * 0.22, deg_to_rad(195), deg_to_rad(480), 24, dark, maxf(1.5, s * 0.09), true)
		draw_circle(c + Vector2(-s * 0.30, -s * 0.40), s * 0.10, Color(1, 1, 1, 0.75))

	func _draw_heart(c: Vector2, s: float) -> void:
		var pts := PackedVector2Array([
			c + Vector2(0, 0.82) * s,
			c + Vector2(-0.80, 0.04) * s,
			c + Vector2(-0.82, -0.30) * s,
			c + Vector2(-0.60, -0.62) * s,
			c + Vector2(-0.30, -0.72) * s,
			c + Vector2(0.0, -0.46) * s,
			c + Vector2(0.30, -0.72) * s,
			c + Vector2(0.60, -0.62) * s,
			c + Vector2(0.82, -0.30) * s,
			c + Vector2(0.80, 0.04) * s,
		])
		_draw_shape(pts, c, Color(1.0, 0.62, 0.72), Color(0.85, 0.08, 0.22))
		draw_circle(c + Vector2(-0.34, -0.34) * s, s * 0.12, Color(1, 1, 1, 0.65))

## Выпуклое стекло поверх барабана + тени и подсветка выигрышной линии.
class ReelGlass extends Control:
	var win_glow := 0.0
	## 0..1 — насколько сильно «смазывать» символы при прокрутке.
	var blur := 0.0
	## Фаза бегущих полос (0..1), чтобы смаз не стоял на месте.
	var phase := 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w < 4.0 or h < 4.0:
			return

		# Тени сверху и снизу — ощущение цилиндрической глубины.
		# Мягкая тень сверху и снизу: соседние символы уходят в глубину.
		var bands := 12
		var shade_h := h * 0.09
		for i in bands:
			var t := float(i) / float(bands - 1)
			var alpha := 0.30 * (1.0 - t)
			draw_rect(Rect2(0, t * shade_h, w, shade_h / float(bands) + 1.0), Color(0, 0, 0, alpha))
			draw_rect(Rect2(0, h - shade_h + t * shade_h, w, shade_h / float(bands) + 1.0), Color(0, 0, 0, alpha * 0.9))

		# Диагональный блик выпуклого стекла.
		var gloss := PackedVector2Array([
			Vector2(w * 0.06, 0),
			Vector2(w * 0.34, 0),
			Vector2(w * 0.10, h),
			Vector2(-w * 0.20, h),
		])
		draw_colored_polygon(gloss, Color(1, 1, 1, 0.15))
		draw_rect(Rect2(0, 0, w, h * 0.10), Color(1, 1, 1, 0.08))
		draw_rect(Rect2(0, 0, w, h), Color(0.95, 0.80, 0.42, 0.22), false, 1.0)

		# Бегущие полосы — имитация смаза на большой скорости.
		if blur > 0.01:
			for i in 4:
				var y := fposmod(phase + float(i) * 0.25, 1.0) * h
				draw_rect(Rect2(0, y, w, h * 0.075), Color(1, 1, 1, 0.05 * blur))
				draw_rect(Rect2(0, y + h * 0.075, w, 1.0), Color(1, 1, 1, 0.06 * blur))

		if win_glow > 0.01:
			draw_rect(Rect2(0, h * 0.5 - h * 0.18, w, h * 0.36), Color(1.0, 0.88, 0.35, 0.20 * win_glow))
			draw_rect(Rect2(0, h * 0.5 - 2.0, w, 4.0), Color(1.0, 0.96, 0.62, 0.9 * win_glow))

## Объёмный корпус автомата и бегущая гирлянда по периметру.
class CabinetFX extends Control:
	var time := 0.0
	var spin := false
	var win := 0.0
	var dim := 0.0
	var _bezel: StyleBoxFlat = null
	var _inner: StyleBoxFlat = null
	var _marquee: StyleBoxFlat = null
	var _tray: StyleBoxFlat = null

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_make_styles()

	func _make_styles() -> void:
		_bezel = StyleBoxFlat.new()
		_bezel.bg_color = Color(0.19, 0.12, 0.23)
		_bezel.border_color = Color(0.88, 0.64, 0.24)
		_bezel.set_border_width_all(4)
		_bezel.set_corner_radius_all(18)
		_bezel.shadow_color = Color(0, 0, 0, 0.45)
		_bezel.shadow_size = 8

		_inner = StyleBoxFlat.new()
		_inner.bg_color = Color(0.10, 0.06, 0.15)
		_inner.border_color = Color(0.42, 0.27, 0.10)
		_inner.set_border_width_all(2)
		_inner.set_corner_radius_all(14)

		_marquee = StyleBoxFlat.new()
		_marquee.bg_color = Color(0.36, 0.05, 0.14)
		_marquee.border_color = Color(0.98, 0.74, 0.26)
		_marquee.set_border_width_all(3)
		_marquee.set_corner_radius_all(12)

		_tray = StyleBoxFlat.new()
		_tray.bg_color = Color(0.06, 0.035, 0.09)
		_tray.border_color = Color(0.55, 0.38, 0.14)
		_tray.set_border_width_all(2)
		_tray.set_corner_radius_all(8)

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w < 20.0 or h < 20.0:
			return
		if _bezel == null:
			_make_styles()
		draw_style_box(_bezel, Rect2(3, 3, w - 6, h - 6))
		draw_style_box(_inner, Rect2(11, 11, w - 22, h - 22))
		draw_style_box(_marquee, Rect2(20, 14, w - 40, 42))
		draw_rect(Rect2(28, 18, w - 56, 7), Color(1, 1, 1, 0.10))
		draw_style_box(_tray, Rect2(28, h - 54, w - 56, 30))
		draw_rect(Rect2(36, h - 46, w - 72, 5), Color(0, 0, 0, 0.55))
		_draw_bulbs(w, h)
		var neon := Color(1.0, 0.62, 0.20).lerp(Color(0.4, 0.9, 1.0), 0.5 + 0.5 * sin(time * 2.0))
		draw_rect(Rect2(30, 58, w - 60, 2), Color(neon.r, neon.g, neon.b, 0.55))

	func _draw_bulbs(w: float, h: float) -> void:
		var pts: Array[Vector2] = []
		var x := 28.0
		while x <= w - 28.0:
			pts.append(Vector2(x, 9.0))
			pts.append(Vector2(x, h - 9.0))
			x += 18.0
		var y := 30.0
		while y <= h - 30.0:
			pts.append(Vector2(8.0, y))
			pts.append(Vector2(w - 8.0, y))
			y += 18.0
		var speed := 8.0 if spin else 2.2
		var hue := time * (0.85 if spin else 0.18)
		for i in pts.size():
			var pulse := 0.5 + 0.5 * sin(time * speed - float(i) * 0.55)
			var col := Color.from_hsv(fposmod(hue + float(i) * 0.035, 1.0), 0.72, 1.0)
			if win > 0.02:
				var strobe := 0.5 + 0.5 * sin(time * 26.0 + float(i) * 1.7)
				col = Color(1.0, 0.86, 0.42).lerp(Color(1, 1, 1), strobe * win)
			var bright := (0.5 + 0.5 * pulse) * (1.0 - 0.6 * dim)
			draw_circle(pts[i], 5.0, Color(col.r, col.g, col.b, 0.16 * bright))
			draw_circle(pts[i], 2.3, Color(col.r, col.g, col.b, 0.55 + 0.45 * bright))
			if pulse > 0.8:
				draw_circle(pts[i], 1.2, Color(1, 1, 1, 0.7 * bright))

## Интерактивный рычаг: его можно взять мышкой и физически потянуть вниз.
class LeverWidget extends Control:
	signal pulled

	const REST_ANGLE := 0.16
	const MAX_ANGLE := 1.05
	const PULL_THRESHOLD := 0.45

	var angle: float = REST_ANGLE:
		set(value):
			angle = clampf(value, REST_ANGLE, MAX_ANGLE)
			queue_redraw()
	var _busy := false
	var _dragging := false
	var _drag_moved := false
	var _press_pos := Vector2.ZERO
	var _hover := false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		set_process_input(true)
		mouse_entered.connect(func() -> void:
			_hover = true
			queue_redraw()
		)
		mouse_exited.connect(func() -> void:
			_hover = false
			queue_redraw()
		)

	func _pivot() -> Vector2:
		return Vector2(size.x * 0.5, size.y - 16.0)

	func _arm() -> float:
		# Длина штанги подстраивается под высоту рычага, чтобы шар был у верха.
		return maxf(44.0, size.y - 34.0)

	func _set_angle_from_point(point: Vector2) -> void:
		var p := _pivot()
		var dx := point.x - p.x
		var dy := point.y - p.y
		# Штанга смотрит вверх, поэтому угол считаем от вертикали.
		angle = clampf(atan2(dx, -dy), REST_ANGLE, MAX_ANGLE)

	## Программный рывок (клавиша E или обычный клик по рычагу).
	func pull() -> void:
		if _busy:
			return
		_busy = true
		var t := create_tween()
		t.tween_property(self, "angle", MAX_ANGLE, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_interval(0.10)
		t.tween_property(self, "angle", REST_ANGLE, 0.60).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		t.finished.connect(func() -> void:
			_busy = false
		)

	func _finish_drag() -> void:
		_dragging = false
		if angle >= PULL_THRESHOLD:
			# Дотянул до порога — доводим до упора и запускаем барабаны.
			_busy = true
			var t := create_tween()
			t.tween_property(self, "angle", MAX_ANGLE, 0.05).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			t.tween_property(self, "angle", REST_ANGLE, 0.60).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
			t.finished.connect(func() -> void:
				_busy = false
			)
			pulled.emit()
		elif not _drag_moved:
			# Простой клик без протяжки — тоже крутит.
			pull()
			pulled.emit()
		else:
			# Не дотянул — рычаг пружинно возвращается на место.
			var t := create_tween()
			t.tween_property(self, "angle", REST_ANGLE, 0.35).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)

	func _gui_input(event: InputEvent) -> void:
		if _busy:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_dragging = true
			_drag_moved = false
			_press_pos = event.position
			_set_angle_from_point(event.position)
			accept_event()

	func _input(event: InputEvent) -> void:
		if not _dragging:
			return
		if not is_visible_in_tree():
			_dragging = false
			return
		if event is InputEventMouseMotion:
			var local := get_global_mouse_position() - global_position
			if local.distance_to(_press_pos) > 5.0:
				_drag_moved = true
			_set_angle_from_point(local)
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_finish_drag()
			get_viewport().set_input_as_handled()

	func _draw() -> void:
		var pivot := _pivot()
		var arm := _arm()
		# Металлическое основание рычага.
		draw_circle(pivot, 15.0, Color(0.10, 0.07, 0.14))
		draw_circle(pivot, 12.0, Color(0.62, 0.48, 0.22))
		draw_circle(pivot, 11.0, Color(0.42, 0.30, 0.12))
		draw_circle(pivot, 6.0, Color(0.20, 0.14, 0.22))
		draw_set_transform(pivot, angle, Vector2.ONE)
		# Хромированная штанга и красный шар на конце.
		draw_line(Vector2(0, 0), Vector2(0, -arm), Color(0.66, 0.68, 0.78), 6.0)
		draw_line(Vector2(-1, -2), Vector2(-1, -arm + 2), Color(0.95, 0.96, 1.0), 1.8)
		var ball := Vector2(0, -arm - 2.0)
		if _hover or _dragging:
			draw_circle(ball, 17.0, Color(1.0, 0.86, 0.42, 0.25))
		draw_circle(ball, 12.0, Color(0.45, 0.04, 0.10))
		draw_circle(ball + Vector2(-1, -1), 9.5, Color(1.0, 0.22, 0.30))
		draw_circle(ball + Vector2(-4, -4), 3.8, Color(1.0, 0.86, 0.88))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

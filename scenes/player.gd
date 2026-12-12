extends CharacterBody2D

const SPEED = 300.0

const RPG_TEXTURE := "res://assets/weapons/rpg.png"
const FIRE_COOLDOWN := 1.0
const RESPAWN_TIME := 3.0
const CANNON_SCALE := 0.5

# --- Рывок и парирование ---
const DASH_SPEED := 1500.0
const DASH_TIME := 0.16
const DASH_COOLDOWN := 5.0
const PARRY_COOLDOWN := 1.6
## Слой стенок арены: призрак проходит сквозь всё, кроме них.
const ARENA_WALL_LAYER := 16

## Шейдер, который прячет тело ниже уровня воды (омут рождения).
const WATER_CLIP_SHADER := preload("res://shaders/water_clip.gdshader")
## Брызги и круги на воде: процедурный эффект без лишних ассетов.
const WATER_SPLASH_SCRIPT := preload("res://scenes/WaterSplash.gd")
## Через сколько мировых пикселей пути по воде появляется новый круг от шагов.
const WATER_STEP_DISTANCE := 34.0
## Срез держится в пределах ±8 мировых пикселей от центра тела.
## Так погружение всегда выглядит как треть–половина, независимо
## от размера чаши и того, где именно в ней стоит игрок.
const WATER_SINK_MAX_CUT := -8.0
const WATER_SINK_MIN_CUT := 8.0

@export var interact_distance: float = 100.0
var is_hovered: bool = false 

@onready var zzz_effect = $ZzzEffect
@onready var happy_eyes = $CharacterSprite/HappyEyes
@onready var closed_eyes = $CharacterSprite/ClosedEyes
@onready var hearts_effect = $HeartsEffect
@onready var gift_sprite = $GiftSprite
@onready var gift_sparkles = $GiftSparkles

const GIFT_ASSETS := {
	"flower": "res://assets/gifts/flower.png",
	"heart": "res://assets/gifts/heart.png",
	"star": "res://assets/gifts/star.png",
	"gingerbread": "res://assets/gifts/gingerbread.png",
}

# Эмоции для тёплых тел (оранжевый монстрик): глаз нарисован в самом теле.
const WARM_EYES_HAPPY := preload("res://assets/emotions/sprite/eyes_happy_warm.png")
const WARM_EYES_CLOSED := preload("res://assets/emotions/sprite/eyes_closed_warm.png")

var _gift_tween: Tween = null

var current_emotion: String = "" # Может быть "", "sleep", "happy"
var emotion_tween: Tween = null 
var pose_tween: Tween = null

@onready var anim_player = $CharacterSprite/AnimationPlayer
@onready var camera = $Camera2D
@onready var preview = $CharacterSprite
@onready var chat_bubble = find_child("ChatBubble", true, false)
@onready var name_label = $NameLabel
@onready var interact_area = $InteractArea 
@onready var collision_shape = $CollisionShape2D
@onready var _eye_left: Sprite2D = preview.get_node("EyeLeft")
@onready var _eye_right: Sprite2D = preview.get_node("EyeRight")

# --- РПГ ---
var is_dead: bool = false
var _cannon: Node2D = null
var _cannon_sprite: Sprite2D = null
var _muzzle: Marker2D = null
var _cannon_rest := Vector2(9, -5)
var _cannon_sprite_rest_x := 22.0
var _aim_angle: float = 0.0
var _next_fire_time: float = 0.0
var _aim_net_timer: float = 0.0
var _last_sent_aim: float = 0.0
var _spawn_position: Vector2 = Vector2.ZERO
var _respawn_pending: bool = false
var _shake_tween: Tween = null
var _rpg_visible: bool = false
var _rpg_check_timer: float = 0.0

# --- Призрак, рывок, парирование ---
var is_ghost: bool = false
var _dash_left: float = 0.0
var _dash_cd: float = 0.0
var _dash_dir: Vector2 = Vector2.RIGHT
var _last_move_dir: Vector2 = Vector2.RIGHT
var _parry_cd: float = 0.0
var _default_layer: int = 1
var _default_mask: int = 1

# --- Погружение в воду (омут рождения) ---
var _water_zones: Dictionary = {}
var _water_surface: float = INF
var _water_material: ShaderMaterial = null
## Мировая Y видимой кромки воды (после ограничения глубины погружения).
var _water_line_y: float = 0.0
## Дочерний узел с брызгами: круги и капли на поверхности воды.
var _water_splash: Node2D = null
## Накопленный путь для кругов от шагов и фаза покачивания на воде.
var _water_step_accum: float = 0.0
var _water_bob_time: float = 0.0
var _splash_last_world: Vector2 = Vector2.ZERO
var _splash_pos_ready: bool = false

# --- Настройки зума ---
var zoom_hold_speed: float = 2.0 
var target_zoom: Vector2 = Vector2(1.0, 1.0) 
var zoom_step: float = 0.1 
var zoom_speed: float = 6.0 
var min_zoom: float = 0.5
var max_zoom: float = 3.0

var player_id: int = 1
var is_local: bool = false
var my_skin: Dictionary = {}
var my_nick: String = ""

# Куда рисовать эмоции-глаза и на сколько сдвинуть их рисунок внутри текстуры.
var _eye_anchor: Vector2 = Vector2.ZERO
var _eye_anchor_ready: bool = false
var _happy_art_offset: Vector2 = Vector2.ZERO
# Позиция глаза на каждом кадре тела (для анимированных скинов).
var _body_eye_frames: PackedVector2Array = PackedVector2Array()
# Есть ли у тела глаза, на которые можно наложить эмоцию.
var _emotion_eyes_available: bool = false
var _body_has_eye_cluster: bool = false
# Тёплое тело (оранжевый монстрик) - для него свои накладки глаз.
var _body_has_warm_eye: bool = false
var _use_warm_eyes: bool = false
var _default_happy_eyes_tex: Texture2D = null
var _default_closed_eyes_tex: Texture2D = null

# Ходьба чужих игроков: анимируем по смещению от Synchronizer.
var _remote_last_pos: Vector2 = Vector2.ZERO
var _remote_pos_ready: bool = false
var _remote_walk_time: float = 0.0

func _ready() -> void:
	if name.is_valid_int():
		player_id = int(name)

	_default_layer = collision_layer
	_default_mask = collision_mask | ARENA_WALL_LAYER
	collision_layer = _default_layer
	collision_mask = _default_mask

	is_local = is_multiplayer_authority()
	_spawn_position = global_position
	_build_cannon()
	_save_default_eye_textures()
	
	if is_local:
		add_to_group("local_player")
		var cam = get_node_or_null("Camera2D")
		if cam:
			cam.make_current()
			
		my_skin = GameState.skin
		my_nick = GameState.nickname
		
		preview.apply_skin(my_skin)
		name_label.text = my_nick
		
		var world = get_tree().current_scene
		if world:
			if multiplayer.is_server():
				world.network_sync_info.rpc(my_nick, my_skin, player_id)
			else:
				world.network_sync_info.rpc_id(1, my_nick, my_skin, player_id)
	else:
		var cam = get_node_or_null("Camera2D")
		if cam: cam.queue_free()
		set_physics_process(false)
		
		if not my_skin.is_empty(): preview.apply_skin(my_skin)
		if not my_nick.is_empty(): name_label.text = my_nick

	# --- ПОДКЛЮЧАЕМ ЗОНУ ВЗАИМОДЕЙСТВИЯ ---
	if interact_area:
		interact_area.mouse_entered.connect(_on_mouse_entered)
		interact_area.mouse_exited.connect(_on_mouse_exited)
		interact_area.input_event.connect(_on_interact_area_input_event)

	_cache_emotion_visuals()
	_setup_water_splash()

## Игрок сейчас набирает сообщение в поле чата?
## Проверяем именно фокус ввода, а не видимость пузыря над головой.
func _is_typing_chat() -> bool:
	if not is_local:
		return false
	var focus := get_viewport().gui_get_focus_owner()
	return focus is LineEdit or focus is TextEdit

func _physics_process(delta: float) -> void:
	_dash_cd = maxf(0.0, _dash_cd - delta)
	_parry_cd = maxf(0.0, _parry_cd - delta)

	# Пока открыты настройки, персонаж не должен убегать от нажатий клавиш.
	if SettingsMenu.is_open():
		velocity = Vector2.ZERO
		return

	if is_dead and not is_ghost:
		velocity = Vector2.ZERO
		return

	# Пока печатаем в чате — не двигаемся, иначе WASD печатаются и в чат, и в шаги.
	# Пузырь с уже отправленным сообщением движение не блокирует.
	if _is_typing_chat():
		velocity = Vector2.ZERO
		return

	# Рывок: короткий мощный толчок в выбранном направлении.
	if _dash_left > 0.0:
		_dash_left -= delta
		velocity = _dash_dir * DASH_SPEED
		if anim_player and anim_player.current_animation != "walk":
			anim_player.play("walk")
		move_and_slide()
		return

	var direction = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if direction != Vector2.ZERO:
		_last_move_dir = direction.normalized()
	
	if direction != Vector2.ZERO and current_emotion == "sleep" and is_local:
		toggle_emotion("")
	
	if direction:
		velocity = direction * SPEED
	else:
		velocity = velocity.move_toward(Vector2.ZERO, SPEED)

	# --- ЛОГИКА РАЗВОРОТА ---
	if direction.x != 0:
		if direction.x > 0:
			preview.scale.x = -abs(preview.scale.x)
		else:
			preview.scale.x = abs(preview.scale.x)

	# --- ЧИСТАЯ АНИМАЦИЯ ХОДЬБЫ ---
	if velocity.length() > 0:
		if anim_player.current_animation != "walk":
			anim_player.play("walk")
	else:
		if anim_player.is_playing():
			anim_player.stop()
		
		for child in preview.get_children():
			if child is Sprite2D:
				child.frame = 0

	move_and_slide()

func _process(delta: float) -> void:
	_update_water_line()
	if not _water_zones.is_empty() and not is_dead:
		_update_water_motion(delta)

	if is_dead and not is_ghost:
		_stop_walk_animation()
		if name_label:
			name_label.visible = false
		if chat_bubble and chat_bubble.panel:
			chat_bubble.panel.visible = false
		return

	if SettingsMenu.is_open() and is_local:
		return

	# Удалённые игроки не считают ввод, поэтому их шаги анимируем по
	# фактическому смещению, которое приходит от Synchronizer.
	if not is_local:
		_update_remote_walk(delta)

	# 1. Прячем ник, когда печатаем в чате
	if chat_bubble and name_label:
		name_label.visible = not chat_bubble.panel.visible
		
	# 2. Настройка и плавность зума камеры
	# «+» приближает (камера крупнее), «−» отдаляет.
	var zoom_direction: float = 0.0
	if Input.is_action_pressed("zoom_in"):
		zoom_direction += 0.6
	if Input.is_action_pressed("zoom_out"):
		zoom_direction -= 0.6
		
	if zoom_direction != 0.0:
		target_zoom += Vector2(zoom_direction, zoom_direction) * zoom_hold_speed * delta
		target_zoom = target_zoom.clamp(Vector2(min_zoom, min_zoom), Vector2(max_zoom, max_zoom))
		
	if camera:
		camera.zoom = camera.zoom.lerp(target_zoom, delta * zoom_speed)

	# 2.1. Прицеливание РПГ по мыши (только свой игрок)
	if is_local and _rpg_visible:
		_update_aim(delta)

	# 2.2. РПГ доступна только внутри мини-игры — прячем пушку в мире.
	_rpg_check_timer -= delta
	if _rpg_check_timer <= 0.0:
		_rpg_check_timer = 0.2
		_refresh_rpg_visibility()

	# 3. Подсветка другого игрока при наведении
	if is_hovered and not is_local:
		check_distance_and_highlight()

	# 4. --- МАГИЯ ЭМОЦИЙ (Чтобы анимация ходьбы не перебивала глазки) ---
	if current_emotion == "happy":
		# Прячем обычные глаза и показываем счастливые
		_eye_left.visible = false
		_eye_right.visible = false
		if closed_eyes: closed_eyes.visible = false
		if happy_eyes: happy_eyes.visible = _emotion_eyes_available
		if _emotion_eyes_available:
			if _use_warm_eyes:
				# Накладка уже лежит на том же холсте 64x64, что и тело.
				happy_eyes.position = Vector2.ZERO
			else:
				happy_eyes.position = _emotion_eye_anchor() - _happy_art_offset * happy_eyes.scale
		
	elif current_emotion == "sleep":
		# Прячем обычные глаза и показываем закрытые
		_eye_left.visible = false
		_eye_right.visible = false
		if happy_eyes: happy_eyes.visible = false
		if closed_eyes: closed_eyes.visible = _emotion_eyes_available
		
	elif current_emotion == "":
		# Возвращаем всё на свои места
		_eye_left.visible = true
		_eye_right.visible = true
		if happy_eyes: happy_eyes.visible = false
		if closed_eyes: closed_eyes.visible = false

## Чужой игрок: включаем/выключаем шаги по фактическому смещению.
func _update_remote_walk(delta: float) -> void:
	if not _remote_pos_ready:
		_remote_last_pos = global_position
		_remote_pos_ready = true
		return

	var moved := global_position.distance_to(_remote_last_pos)
	_remote_last_pos = global_position
	if moved > 0.6:
		_remote_walk_time = 0.16
	else:
		_remote_walk_time = maxf(0.0, _remote_walk_time - delta)

	if _remote_walk_time > 0.0:
		if anim_player and anim_player.current_animation != "walk":
			anim_player.play("walk")
	else:
		_stop_walk_animation()

func _stop_walk_animation() -> void:
	if anim_player and anim_player.is_playing():
		anim_player.stop()
	var torso := preview.get_node_or_null("Torso") as Sprite2D
	if torso != null and torso.frame != 0:
		torso.frame = 0

func _unhandled_input(event: InputEvent) -> void:
	if SettingsMenu.is_open():
		return

	if event.is_action_pressed("chat"):
		var chat_input = get_tree().current_scene.find_child("ChatInput", true, false)
		if chat_input:
			chat_input.grab_focus()
			get_viewport().set_input_as_handled()
		return

	if not is_local:
		return

	# --- РЫВОК И ПАРИРОВАНИЕ ---
	if event.is_action_pressed("dash") and (not is_dead or is_ghost) and _rpg_visible:
		try_dash()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("parry") and not is_dead and _rpg_visible:
		# Не помечаем событие обработанным: E в хабе слушает пещера
		# (вход в лобби), а переназначенная клавиша парирования ей не мешает.
		try_parry()

	# --- СТРЕЛЬБА ИЗ РПГ ---
	if not is_dead and _rpg_visible and event.is_action_pressed("fire"):
		fire_at(_aim_target())
		get_viewport().set_input_as_handled()
		return

	# --- КЛАВИШИ ЭМОЦИЙ ---
	if event.is_action_pressed("sleep"):
		toggle_emotion("sleep")
	elif event.is_action_pressed("happy"):
		toggle_emotion("happy")

# --- СЕТЕВЫЕ ФУНКЦИИ ---
@rpc("any_peer", "call_local", "reliable")
func set_network_info(nick: String, new_skin: Dictionary) -> void:
	my_nick = nick
	my_skin = new_skin
	name_label.text = nick
	preview.apply_skin(new_skin)
	_cache_emotion_visuals()

@rpc("any_peer", "call_local", "reliable")
func network_show_bubble(text: String, is_typing: bool) -> void:
	if is_typing:
		chat_bubble.show_typing()
	else:
		chat_bubble.show_message(text)

func toggle_name_tag(show_tag: bool) -> void:
	name_label.visible = show_tag

# --- ВЗАИМОДЕЙСТВИЕ ---
func _on_mouse_entered() -> void:
	if is_local: return
	
	var ui = get_tree().current_scene.get_node_or_null("CanvasLayer")
	if ui:
		if ui.xo_active: return
		var invite_popup = ui.get_node_or_null("UIRoot/InvitePopup")
		if invite_popup and invite_popup.visible: return
		
	is_hovered = true
	check_distance_and_highlight()

func _on_mouse_exited() -> void:
	if is_local: return
	is_hovered = false
	preview.modulate = Color(1, 1, 1) 

func _on_interact_area_input_event(viewport: Node, event: InputEvent, shape_idx: int) -> void:
	if is_local: return 
	
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var ui = get_tree().current_scene.get_node_or_null("CanvasLayer")
		if ui:
			if ui.xo_active: return
			var invite_popup = ui.get_node_or_null("UIRoot/InvitePopup")
			if invite_popup and invite_popup.visible: return
		
		var my_player = get_tree().get_first_node_in_group("local_player")
		if my_player:
			var dist = global_position.distance_to(my_player.global_position)
			if dist <= interact_distance: 
				var world = get_tree().current_scene
				if world.has_method("open_player_menu"):
					world.open_player_menu(self)

func check_distance_and_highlight() -> void:
	if is_ghost:
		if preview:
			preview.modulate = Color(0.62, 0.82, 1.0, 0.42)
		return
	var ui = get_tree().current_scene.get_node_or_null("CanvasLayer")
	if ui:
		if ui.xo_active: 
			preview.modulate = Color(1, 1, 1)
			return
		var invite_popup = ui.get_node_or_null("UIRoot/InvitePopup")
		if invite_popup and invite_popup.visible:
			preview.modulate = Color(1, 1, 1)
			return
	
	var my_player = get_tree().get_first_node_in_group("local_player")
	if my_player:
		var dist = global_position.distance_to(my_player.global_position)
		if dist <= interact_distance:
			preview.modulate = Color(1.5, 1.5, 1.5)
		else:
			preview.modulate = Color(1, 1, 1)

# ==========================================
# СИСТЕМА ЭМОЦИЙ
# ==========================================
func toggle_emotion(emotion_name: String) -> void:
	if current_emotion == emotion_name:
		current_emotion = ""
	else:
		current_emotion = emotion_name
		
	if is_local:
		if multiplayer.has_multiplayer_peer():
			network_set_emotion.rpc(current_emotion)
		else:
			network_set_emotion(current_emotion)

@rpc("any_peer", "call_local", "reliable")
func network_set_emotion(emotion: String) -> void:
	current_emotion = emotion

	# 1. Сначала сбрасываем ВСЕ эффекты и возвращаем обычные глаза
	if emotion_tween:
		emotion_tween.kill()
		emotion_tween = null
	zzz_effect.visible = false
	happy_eyes.visible = false
	if closed_eyes:
		closed_eyes.visible = false
	if hearts_effect:
		hearts_effect.emitting = false

	preview.apply_skin(my_skin) # Возвращаем обычные глазки
	preview.get_node("EyeLeft").visible = true
	preview.get_node("EyeRight").visible = true
	_cache_emotion_visuals()
	# Сразу определяем, есть ли у тела глаза для наложения эмоции.
	_emotion_eye_anchor()

	# 2. Включаем нужную эмоцию
	match emotion:
		"sleep":
			if closed_eyes:
				closed_eyes.visible = _emotion_eyes_available
			preview.get_node("EyeLeft").visible = false
			preview.get_node("EyeRight").visible = false
			start_zzz_animation()
		"happy":
			happy_eyes.visible = _emotion_eyes_available
			# Появляется сразу в нужном масштабе - без "поп"-эффекта.
			happy_eyes.scale = Vector2.ONE
			happy_eyes.modulate = Color(1, 1, 1, 1)
			if _emotion_eyes_available:
				if _use_warm_eyes:
					happy_eyes.position = Vector2.ZERO
				else:
					happy_eyes.position = _emotion_eye_anchor() - _happy_art_offset * happy_eyes.scale
			preview.get_node("EyeLeft").visible = false
			preview.get_node("EyeRight").visible = false
			start_hearts_animation()

	# Лёгкая анимация самого тела: дыхание во сне и подпрыгивание от радости.
	_start_emotion_pose(emotion)

func _cache_emotion_visuals() -> void:
	_eye_anchor_ready = false
	_body_eye_frames = PackedVector2Array()
	_emotion_eyes_available = false
	_body_has_eye_cluster = false
	_body_has_warm_eye = false
	_use_warm_eyes = false
	_apply_eye_skin()

## Сохраняем исходные накладки глаз (фиолетовый монстрик).
func _save_default_eye_textures() -> void:
	if _default_happy_eyes_tex != null:
		return
	if happy_eyes:
		_default_happy_eyes_tex = happy_eyes.texture
	if closed_eyes:
		_default_closed_eyes_tex = closed_eyes.texture

## Переключаем текстуры эмоций: обычные или для тёплого тела.
func _apply_eye_skin() -> void:
	_save_default_eye_textures()
	if happy_eyes:
		happy_eyes.texture = WARM_EYES_HAPPY if _use_warm_eyes else _default_happy_eyes_tex
	if closed_eyes:
		closed_eyes.texture = WARM_EYES_CLOSED if _use_warm_eyes else _default_closed_eyes_tex
	_happy_art_offset = Vector2.ZERO if _use_warm_eyes else _texture_art_center_offset(happy_eyes)

## Центр, вокруг которого рисуется счастливый глаз (в координатах CharacterSprite).
func _emotion_eye_anchor() -> Vector2:
	if not _eye_anchor_ready:
		_eye_anchor = _resolve_emotion_eye_anchor()
		_eye_anchor_ready = true
	# Глаз нарисован в самом теле: арт эмоции лежит на том же холсте 64x64,
	# поэтому ставим его пиксель в пиксель по сетке тела - тогда фиолетовый
	# совпадает и стыка не видно. Кадры тела лишь чуть смещают глаз.
	if not _body_eye_frames.is_empty():
		var frame_shift := Vector2.ZERO
		if _body_eye_frames.size() > 1:
			var torso := preview.get_node_or_null("Torso") as Sprite2D
			if torso != null:
				var idx := clampi(torso.frame, 0, _body_eye_frames.size() - 1)
				frame_shift = _body_eye_frames[idx] - _body_eye_frames[0]
		return _happy_art_offset + frame_shift
	return _eye_anchor

func _resolve_emotion_eye_anchor() -> Vector2:
	var eye := preview.get_node_or_null("EyeLeft") as Sprite2D
	# Если у скина есть отдельный слой глаз - эмоция рисуется прямо на нём.
	if eye != null and eye.texture != null:
		_body_eye_frames = PackedVector2Array()
		_emotion_eyes_available = true
		return eye.position
	# Иначе глаз нарисован в спрайте тела: ищем светящийся зрачок зерга
	# или компактный тёмно-пурпурный глаз тёплого тела.
	_body_eye_frames = _body_eye_anchors()
	_use_warm_eyes = _body_has_warm_eye and not _body_has_eye_cluster
	_emotion_eyes_available = _body_has_eye_cluster or _body_has_warm_eye
	_apply_eye_skin()
	return _body_eye_frames[0]

## Координаты зрачка на каждом кадре тела (в координатах CharacterSprite).
func _body_eye_anchors() -> PackedVector2Array:
	var result := PackedVector2Array()
	_body_has_eye_cluster = false
	var eye := preview.get_node_or_null("EyeLeft") as Sprite2D
	var fallback: Vector2 = eye.position if eye != null else Vector2.ZERO
	var body := preview.get_node_or_null("Torso") as Sprite2D
	if body == null or body.texture == null:
		result.append(fallback)
		return result
	var image := body.texture.get_image()
	if image == null:
		result.append(fallback)
		return result
	if image.is_compressed():
		image.decompress()

	var frames := maxi(body.hframes, 1)
	var frame_width := int(image.get_width() / frames)
	var frame_height := image.get_height()
	_body_has_warm_eye = _find_warm_eye(image, frame_width, frame_height)
	for f in frames:
		var sum := Vector2.ZERO
		var count := 0
		for y in frame_height:
			for x in frame_width:
				var c := image.get_pixel(f * frame_width + x, y)
				# Глаз зерга - единственный ярко-красный кластер на спрайте.
				if c.a > 0.2 and c.r > 0.5 and c.g < 0.35 and c.b < 0.35 \
					and c.r > c.g * 2.2 and c.r > c.b * 1.8:
					sum += Vector2(x, y)
					count += 1
		if count < 4:
			# На этом кадре глаз не нашли - берём предыдущий кадр.
			result.append(result[result.size() - 1] if result.size() > 0 else fallback)
		else:
			_body_has_eye_cluster = true
			var frame_center := Vector2(frame_width, frame_height) * 0.5
			result.append(sum / float(count) - frame_center)
	return result

## Ищет компактный тёмно-пурпурный глаз, нарисованный в теле (оранжевый монстрик).
func _find_warm_eye(image: Image, frame_width: int, frame_height: int) -> bool:
	var count := 0
	var min_p := Vector2(1e9, 1e9)
	var max_p := Vector2(-1e9, -1e9)
	for y in frame_height:
		for x in frame_width:
			var c := image.get_pixel(x, y)
			if c.a > 0.2 and c.r > c.g + 0.078 and c.b > c.g + 0.047 \
				and c.get_luminance() < 0.5:
				count += 1
				min_p.x = minf(min_p.x, x)
				min_p.y = minf(min_p.y, y)
				max_p.x = maxf(max_p.x, x)
				max_p.y = maxf(max_p.y, y)
	if count < 2 or count > 16:
		return false
	return max_p.x - min_p.x <= 6.0 and max_p.y - min_p.y <= 6.0

## Центр рисунка внутри текстуры (арт эмоций нарисован не по центру).
func _texture_art_center_offset(sprite: Sprite2D) -> Vector2:
	if sprite == null or sprite.texture == null:
		return Vector2.ZERO
	var image := sprite.texture.get_image()
	if image == null:
		return Vector2.ZERO
	if image.is_compressed():
		image.decompress()

	var sum := Vector2.ZERO
	var total := 0.0
	for y in image.get_height():
		for x in image.get_width():
			var a := image.get_pixel(x, y).a
			if a > 0.5:
				sum += Vector2(x, y) * a
				total += a
	if total <= 0.0:
		return Vector2.ZERO
	return sum / total - Vector2(image.get_size()) * 0.5

# --- АНИМАЦИЯ Zzz (Сон) ---
func start_zzz_animation() -> void:
	zzz_effect.visible = true
	zzz_effect.position = Vector2(0, -40)
	zzz_effect.scale = Vector2(0.6, 0.6)
	zzz_effect.modulate.a = 0.0 
	
	emotion_tween = create_tween().set_loops()
	emotion_tween.tween_method(func(value: float):
		zzz_effect.modulate.a = min(1.0, value * 5.0)
		var sway = sin(value * PI * 4.0) * 15.0 
		zzz_effect.position.x = sway + (value * 40.0) 
		zzz_effect.position.y = -40.0 - (value * 60.0)
		zzz_effect.scale = Vector2(0.6, 0.6).lerp(Vector2(0.2, 0.2), value)
		if value > 0.6: zzz_effect.modulate.a = 1.0 - ((value - 0.6) / 0.4)
	, 0.0, 1.0, 2.5)
	emotion_tween.tween_interval(0.3)
	emotion_tween.tween_callback(func():
		zzz_effect.position = Vector2(0, -40)
		zzz_effect.scale = Vector2(0.6, 0.6)
		zzz_effect.modulate.a = 0.0
	)

# --- СЕРДЕЧКИ (Радость) ---
func start_hearts_animation() -> void:
	if hearts_effect == null:
		return
	# Перезапускаем эмиттер: сердечки вылетают облачком и плавно тают.
	hearts_effect.restart()
	hearts_effect.emitting = true

# --- АНИМАЦИЯ ТЕЛА ДЛЯ ЭМОЦИЙ ---
## Тело больше не подпрыгивает от радости и не «плавает» во сне:
## эмоция показывается только глазами, сердечками и Zzz.
func _start_emotion_pose(_emotion: String) -> void:
	_reset_pose()

func _reset_pose() -> void:
	if pose_tween != null and pose_tween.is_valid():
		pose_tween.kill()
	pose_tween = null
	if preview != null:
		preview.position.y = 0.0
		preview.rotation = 0.0
		preview.scale.y = 1.0

# ==========================================
# ПОДАРКИ
# ==========================================
## Показывает подарок над головой с искорками.
## Вызывается на всех клиентах через RPC, поэтому работает и для чужих скинов.
func show_gift(gift_id: String) -> void:
	if not GIFT_ASSETS.has(gift_id):
		return
	var texture: Texture2D = load(GIFT_ASSETS[gift_id])
	if texture == null:
		return
	if gift_sprite == null or gift_sparkles == null:
		return

	if _gift_tween != null and _gift_tween.is_valid():
		_gift_tween.kill()

	gift_sprite.texture = texture
	gift_sprite.visible = true
	gift_sprite.position = Vector2(0, -62)
	gift_sprite.scale = Vector2(0.15, 0.15)
	gift_sprite.modulate = Color(1, 1, 1, 0)
	gift_sparkles.position = Vector2(0, -62)
	gift_sparkles.restart()
	gift_sparkles.emitting = true

	var t := create_tween()
	_gift_tween = t
	t.set_parallel(true)
	t.tween_property(gift_sprite, "scale", Vector2(0.55, 0.55), 0.32) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(gift_sprite, "modulate:a", 1.0, 0.16)
	t.tween_property(gift_sprite, "position:y", -70.0, 1.8) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_callback(func(): gift_sparkles.emitting = false).set_delay(0.8)
	t.tween_property(gift_sprite, "modulate:a", 0.0, 0.35).set_delay(2.0)
	t.tween_property(gift_sprite, "scale", Vector2(0.4, 0.4), 0.35).set_delay(2.0)
	t.chain().tween_callback(func(): gift_sprite.visible = false)

# ==========================================
# РПГ
# ==========================================
func _build_cannon() -> void:
	_cannon = Node2D.new()
	_cannon.name = "Cannon"
	_cannon.position = _cannon_rest
	_cannon.z_index = 2
	add_child(_cannon)

	_cannon_sprite = Sprite2D.new()
	_cannon_sprite.name = "Body"
	_cannon_sprite.texture = load(RPG_TEXTURE)
	_cannon_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_cannon_sprite.scale = Vector2(CANNON_SCALE, CANNON_SCALE)
	_cannon_sprite.position = Vector2(_cannon_sprite_rest_x, 0)
	_cannon.add_child(_cannon_sprite)

	_muzzle = Marker2D.new()
	_muzzle.name = "Muzzle"
	# Дуло = правый край спрайта с учётом его масштаба.
	_muzzle.position = Vector2(_cannon_sprite_rest_x + 32.0 * CANNON_SCALE + 3.0, 0)
	_cannon.add_child(_muzzle)
	# По умолчанию РПГ спрятана: она доступна только в мини-игре.
	_cannon.visible = false

func _update_aim(delta: float) -> void:
	if _cannon == null or is_dead:
		return
	var gamepad_dir := _gamepad_aim_vector()
	var dir := gamepad_dir
	if dir == Vector2.ZERO:
		dir = get_global_mouse_position() - _cannon.global_position
	if dir.length() < 6.0:
		return

	_aim_angle = dir.angle()
	var aim_speed := 24.0 if gamepad_dir != Vector2.ZERO else 20.0 * GameSettings.mouse_sensitivity
	_cannon.rotation = lerp_angle(_cannon.rotation, _aim_angle, clampf(delta * aim_speed, 0.0, 1.0))
	if _cannon_sprite:
		_cannon_sprite.flip_v = absf(_cannon.rotation) > PI * 0.5

	# Не спамим сеть: шлём угол только когда он заметно изменился.
	_aim_net_timer -= delta
	if _aim_net_timer > 0.0:
		return
	_aim_net_timer = 0.1
	if absf(angle_difference(_last_sent_aim, _cannon.rotation)) <= 0.06:
		return
	_last_sent_aim = _cannon.rotation
	if multiplayer.has_multiplayer_peer():
		network_set_aim.rpc(_cannon.rotation)

## Куда стрелять: мышью или правым стиком геймпада.
func _aim_target() -> Vector2:
	var gamepad_dir := _gamepad_aim_vector()
	if gamepad_dir != Vector2.ZERO and _cannon != null:
		return _cannon.global_position + gamepad_dir * 1000.0
	return get_global_mouse_position()

## Направление правого стика (только если выбран геймпад или «Оба»).
func _gamepad_aim_vector() -> Vector2:
	if GameSettings.input_scheme == "keyboard":
		return Vector2.ZERO
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		return Vector2.ZERO
	var device: int = int(pads[0])
	var v := Vector2(
		Input.get_joy_axis(device, JOY_AXIS_RIGHT_X),
		Input.get_joy_axis(device, JOY_AXIS_RIGHT_Y)
	)
	if v.length() < 0.25:
		return Vector2.ZERO
	return v.normalized()

## Выстрел в мировую точку. Используется и мышью, и тестами.
func fire_at(target: Vector2) -> void:
	if is_dead or _cannon == null or not _rpg_visible:
		return

	var now := Time.get_ticks_msec() / 1000.0
	if now < _next_fire_time:
		return

	var dir := target - _cannon.global_position
	if dir.length() < 4.0:
		dir = Vector2.from_angle(_cannon.rotation)
	if dir.length() < 0.01:
		dir = Vector2.RIGHT

	var angle := dir.angle()
	_aim_angle = angle
	_cannon.rotation = angle
	if _cannon_sprite:
		_cannon_sprite.flip_v = absf(angle) > PI * 0.5

	_next_fire_time = now + FIRE_COOLDOWN
	var origin := _muzzle.global_position if _muzzle != null else _cannon.global_position
	var world := get_tree().current_scene
	if world != null and world.has_method("request_fire"):
		world.request_fire(origin, dir.normalized())
	if multiplayer.has_multiplayer_peer():
		network_set_aim.rpc(angle)

@rpc("any_peer", "call_remote", "unreliable_ordered")
func network_set_aim(angle: float) -> void:
	if _cannon == null:
		return
	_cannon.rotation = angle
	if _cannon_sprite:
		_cannon_sprite.flip_v = absf(angle) > PI * 0.5

func get_cooldown_ratio() -> float:
	var now := Time.get_ticks_msec() / 1000.0
	if now >= _next_fire_time:
		return 1.0
	return clampf(1.0 - (_next_fire_time - now) / FIRE_COOLDOWN, 0.0, 1.0)

## РПГ разрешена только в мини-игре: World решает это по состоянию матча.
func _refresh_rpg_visibility() -> void:
	var allowed := false
	var world := get_tree().current_scene
	if world != null and world.has_method("is_rpg_allowed"):
		allowed = world.is_rpg_allowed(player_id)
	_rpg_visible = allowed and not is_ghost
	if _cannon != null:
		_cannon.visible = _rpg_visible and not is_dead

func teleport_to(pos: Vector2) -> void:
	global_position = pos
	velocity = Vector2.ZERO
	if camera and is_instance_valid(camera):
		camera.reset_smoothing()

func set_respawn_point(pos: Vector2) -> void:
	_spawn_position = pos

func play_recoil() -> void:
	if _cannon_sprite == null:
		return
	var t := create_tween()
	t.tween_property(_cannon_sprite, "position:x", _cannon_sprite_rest_x - 5.0, 0.05)
	t.tween_property(_cannon_sprite, "position:x", _cannon_sprite_rest_x, 0.16) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## Рывок в сторону движения (если стоим — в последнюю сторону).
## Доступен только в РПГ-мини-игре, в обычном мире его нет.
func try_dash() -> void:
	if not _rpg_visible:
		return
	if _dash_cd > 0.0 or _dash_left > 0.0:
		return
	if is_dead and not is_ghost:
		return
	if _is_typing_chat():
		return
	var dir := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if dir == Vector2.ZERO:
		dir = _last_move_dir
	_dash_dir = dir.normalized()
	_dash_left = DASH_TIME
	_dash_cd = DASH_COOLDOWN
	velocity = _dash_dir * DASH_SPEED

## Парирование: сервер отобьёт ракету в сторону нашего движения.
func try_parry() -> void:
	if not is_local or is_dead or is_ghost or not _rpg_visible:
		return
	if _parry_cd > 0.0:
		return
	var dir := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if dir == Vector2.ZERO:
		dir = _last_move_dir
	_parry_cd = PARRY_COOLDOWN
	var world := get_tree().current_scene
	if world != null and world.has_method("request_parry"):
		world.request_parry(dir)

func get_dash_cooldown_left() -> float:
	return _dash_cd

func get_parry_cooldown_left() -> float:
	return _parry_cd

func is_dashing() -> bool:
	return _dash_left > 0.0

func is_alive() -> bool:
	return not is_dead

func die() -> void:
	if is_dead:
		return
	is_dead = true
	is_ghost = false
	_respawn_pending = false
	velocity = Vector2.ZERO
	_reset_pose()

	if _cannon:
		_cannon.visible = false
	if gift_sprite:
		gift_sprite.visible = false
	if gift_sparkles:
		gift_sparkles.emitting = false
	if preview:
		preview.visible = false
	if name_label:
		name_label.visible = false
	if chat_bubble and chat_bubble.panel:
		chat_bubble.panel.visible = false
	if collision_shape:
		collision_shape.set_deferred("disabled", true)
	if interact_area:
		interact_area.set_deferred("monitoring", false)
		interact_area.input_pickable = false

	var world := get_tree().current_scene
	if world != null and world.has_method("spawn_death_puff"):
		world.spawn_death_puff(global_position)

	# Респавн запускает только владелец игрока.
	if is_local:
		_respawn_pending = true
		await get_tree().create_timer(RESPAWN_TIME).timeout
		if not is_inside_tree() or not _respawn_pending:
			return
		_respawn_pending = false
		_respawn()

## Смерть в матче: игрок не возрождается, а становится призраком.
## Он прозрачный, проходит сквозь укрытия и других игроков,
## но не сквозь стены, ограничивающие арену.
func become_ghost() -> void:
	if is_ghost:
		return
	is_dead = true
	is_ghost = true
	_respawn_pending = false
	velocity = Vector2.ZERO
	_reset_pose()
	_dash_left = 0.0
	_rpg_visible = false
	if _cannon:
		_cannon.visible = false
	if gift_sprite:
		gift_sprite.visible = false
	if gift_sparkles:
		gift_sparkles.emitting = false
	if zzz_effect:
		zzz_effect.visible = false
	if hearts_effect:
		hearts_effect.emitting = false
	if preview:
		preview.visible = true
		preview.modulate = Color(0.62, 0.82, 1.0, 0.42)
	if name_label:
		name_label.visible = true
		name_label.modulate = Color(0.72, 0.88, 1.0, 0.55)
	if chat_bubble and chat_bubble.panel:
		chat_bubble.panel.visible = false
	if interact_area:
		interact_area.set_deferred("monitoring", false)
		interact_area.input_pickable = false
	collision_layer = 0
	collision_mask = ARENA_WALL_LAYER

	var world := get_tree().current_scene
	if world != null and world.has_method("spawn_death_puff"):
		world.spawn_death_puff(global_position)
	if is_local and camera:
		shake_camera(7.0, 0.35)

func revive() -> void:
	is_dead = false
	is_ghost = false
	_respawn_pending = false
	_dash_left = 0.0
	modulate = Color(1, 1, 1, 1)
	collision_layer = _default_layer
	collision_mask = _default_mask
	if preview:
		preview.modulate = Color(1, 1, 1, 1)
	if name_label:
		name_label.modulate = Color(1, 1, 1, 1)
	_restore_alive_visuals()

func _restore_alive_visuals() -> void:
	if _cannon:
		_cannon.visible = _rpg_visible
	if preview:
		preview.visible = true
		preview.apply_skin(my_skin)
	if name_label:
		name_label.visible = true
	if collision_shape:
		collision_shape.set_deferred("disabled", false)
	if interact_area:
		interact_area.set_deferred("monitoring", true)
		interact_area.input_pickable = true

	current_emotion = ""
	_reset_pose()
	if zzz_effect:
		zzz_effect.visible = false
	if hearts_effect:
		hearts_effect.emitting = false
	if happy_eyes:
		happy_eyes.visible = false
	if closed_eyes:
		closed_eyes.visible = false
	if preview:
		var left_eye := preview.get_node_or_null("EyeLeft")
		var right_eye := preview.get_node_or_null("EyeRight")
		if left_eye:
			left_eye.visible = true
		if right_eye:
			right_eye.visible = true

func _respawn() -> void:
	global_position = _spawn_position + Vector2(randf_range(-28.0, 28.0), randf_range(-20.0, 20.0))
	velocity = Vector2.ZERO
	if camera and is_instance_valid(camera):
		camera.reset_smoothing()
	revive()

	# Короткая вспышка после возрождения.
	modulate = Color(1.6, 1.6, 1.8, 1.0)
	var t := create_tween()
	t.tween_property(self, "modulate", Color(1, 1, 1, 1), 0.4)

	var world := get_tree().current_scene
	if world != null and world.has_method("request_revive"):
		world.request_revive()

func shake_camera(strength: float, duration: float) -> void:
	if camera == null or not is_instance_valid(camera):
		return
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()

	var t := create_tween()
	_shake_tween = t
	var steps := 8
	for i in steps:
		var falloff := 1.0 - float(i) / float(steps)
		var offset := Vector2(
			randf_range(-strength, strength),
			randf_range(-strength, strength)
		) * falloff
		t.tween_property(camera, "offset", offset, duration / float(steps))
	t.tween_property(camera, "offset", Vector2.ZERO, 0.06)

# ==========================================
# ВОДА (ОМУТ РОЖДЕНИЯ)
# ==========================================
## Брызги — дочерний узел игрока: так их масштаб и позиция совпадают с телом.
func _setup_water_splash() -> void:
	if _water_splash != null:
		return
	_water_splash = WATER_SPLASH_SCRIPT.new()
	_water_splash.name = "WaterSplash"
	# Брызги рисуем перед спрайтом персонажа: капли должны быть видны
	# на теле, а не прятаться за ним. Круги при этом рисуются только
	# передней половиной (см. _draw), поэтому грудь они не перечёркивают.
	# (узел добавлен последним — он и так поверх тела)
	add_child(_water_splash)
	# До первого всплеска рисовать нечего — не тратим кадры впустую.
	_water_splash.set_process(false)

## Бассейн сообщает игроку, что он стоит в воде, и где линия поверхности.
func set_water_level(zone: Node, level_y: float) -> void:
	var was_empty: bool = _water_zones.is_empty()
	_water_zones[zone] = level_y
	_refresh_water_level()
	if was_empty:
		_splash_pos_ready = false
		_water_step_accum = 0.0
		_water_bob_time = 0.0
		_emit_water_splash(1.0)

## Игрок вышел из воды — возвращаем обычный вид.
func clear_water_level(zone: Node) -> void:
	if not _water_zones.has(zone):
		return
	_water_zones.erase(zone)
	_refresh_water_level()
	if _water_zones.is_empty():
		# Небольшой всплеск на кромке, из которой игрок только что вышел.
		_emit_water_splash(0.5)
		_stop_water_bob()

func _refresh_water_level() -> void:
	if _water_zones.is_empty():
		_water_surface = INF
		_set_water_material(null)
		return
	_water_surface = INF
	for y in _water_zones.values():
		_water_surface = minf(_water_surface, float(y))
	if _water_material == null:
		_water_material = ShaderMaterial.new()
		_water_material.shader = WATER_CLIP_SHADER
	_set_water_material(_water_material)
	_update_water_line()

## Линия воды едет вместе с игроком, но погружение ограничено примерно
## третью–половиной тела, чтобы персонаж не исчезал целиком в глубокой чаше.
func _update_water_line() -> void:
	if _water_material == null or _water_zones.is_empty():
		return
	_water_line_y = clampf(
		_water_surface,
		global_position.y + WATER_SINK_MAX_CUT,
		global_position.y + WATER_SINK_MIN_CUT
	)
	_water_material.set_shader_parameter("water_level_y", _water_line_y)
	_update_splash_position()

## Брызги держим ровно на видимой кромке воды — там, где шейдер режет тело.
func _update_splash_position() -> void:
	if _water_splash == null:
		return
	var world_scale: float = maxf(absf(global_scale.y), 0.001)
	_water_splash.position.y = (_water_line_y - global_position.y) / world_scale

## Всплеск на текущей кромке воды.
func _emit_water_splash(strength: float) -> void:
	if _water_splash == null:
		return
	_update_splash_position()
	_water_splash.splash(strength)

## Лёгкое покачивание на воде и круги от шагов.
func _update_water_motion(delta: float) -> void:
	# Тело медленно приподнимается и опускается, как на волне.
	_water_bob_time += delta
	if preview != null:
		preview.position.y = (
			sin(_water_bob_time * 2.3) * 0.42
			+ sin(_water_bob_time * 3.7 + 1.3) * 0.12
		)

	# Круги считаем по пройденному пути, а не по скорости: так эффект
	# одинаково работает и для своего игрока, и для чужих (их двигает сеть).
	if not _splash_pos_ready:
		_splash_last_world = global_position
		_splash_pos_ready = true
		return
	var moved: float = global_position.distance_to(_splash_last_world)
	_splash_last_world = global_position
	# Резкий скачок — это телепорт/лаг сети, а не шаг по воде.
	if moved > 32.0:
		return
	_water_step_accum += moved
	if _water_step_accum < WATER_STEP_DISTANCE:
		return
	_water_step_accum = 0.0
	if _water_splash == null:
		return
	var strength: float = 0.35
	if is_local and _dash_left > 0.0:
		strength = 1.0
	_update_splash_position()
	_water_splash.step(strength)

## Возвращает тело в обычную позу при выходе из воды.
func _stop_water_bob() -> void:
	_water_bob_time = 0.0
	if preview != null:
		preview.position.y = 0.0

## Ставит/снимает шейдер на все спрайты тела (глаза, одежду, хвост и т.д.).
func _set_water_material(mat: Material) -> void:
	if preview == null:
		return
	for child in preview.get_children():
		if child is Sprite2D:
			child.material = mat

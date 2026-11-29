extends CharacterBody2D

const SPEED = 300.0

const RPG_TEXTURE := "res://assets/weapons/rpg.png"
const FIRE_COOLDOWN := 1.0
const RESPAWN_TIME := 3.0
const CANNON_SCALE := 0.5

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

var _gift_tween: Tween = null

var current_emotion: String = "" # Может быть "", "sleep", "happy"
var emotion_tween: Tween = null 

@onready var anim_player = $CharacterSprite/AnimationPlayer
@onready var camera = $Camera2D
@onready var preview = $CharacterSprite
@onready var chat_bubble = find_child("ChatBubble", true, false)
@onready var name_label = $NameLabel
@onready var interact_area = $InteractArea 
@onready var collision_shape = $CollisionShape2D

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

func _ready() -> void:
	if name.is_valid_int():
		player_id = int(name)
	
	is_local = is_multiplayer_authority()
	_spawn_position = global_position
	_build_cannon()
	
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

func _physics_process(delta: float) -> void:
	if is_dead:
		velocity = Vector2.ZERO
		return

	# Пока печатаем в чате — не двигаемся, иначе WASD печатаются и в чат, и в шаги.
	if chat_bubble and chat_bubble.panel and chat_bubble.panel.visible:
		velocity = Vector2.ZERO
		return

	var direction = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	
	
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
	if is_dead:
		if name_label:
			name_label.visible = false
		if chat_bubble and chat_bubble.panel:
			chat_bubble.panel.visible = false
		return

	# 1. Прячем ник, когда печатаем в чате
	if chat_bubble and name_label:
		name_label.visible = not chat_bubble.panel.visible
		
	# 2. Настройка и плавность зума камеры
	var zoom_direction: float = 0.0
	if Input.is_physical_key_pressed(KEY_EQUAL) or Input.is_physical_key_pressed(KEY_KP_ADD):
		zoom_direction -= 0.6 
	if Input.is_physical_key_pressed(KEY_MINUS) or Input.is_physical_key_pressed(KEY_KP_SUBTRACT):
		zoom_direction += 0.6 
		
	if zoom_direction != 0.0:
		target_zoom += Vector2(zoom_direction, zoom_direction) * zoom_hold_speed * delta
		target_zoom = target_zoom.clamp(Vector2(min_zoom, min_zoom), Vector2(max_zoom, max_zoom))
		
	if camera:
		camera.zoom = camera.zoom.lerp(target_zoom, delta * zoom_speed)

	# 2.1. Прицеливание РПГ по мыши (только свой игрок)
	if is_local:
		_update_aim(delta)

	# 3. Подсветка другого игрока при наведении
	if is_hovered and not is_local:
		check_distance_and_highlight()

	# 4. --- МАГИЯ ЭМОЦИЙ (Чтобы анимация ходьбы не перебивала глазки) ---
	var left_eye = preview.get_node("EyeLeft")
	var right_eye = preview.get_node("EyeRight")
	
	if current_emotion == "happy":
		# Прячем обычные глаза и показываем счастливые
		left_eye.visible = false
		right_eye.visible = false
		if closed_eyes: closed_eyes.visible = false
		happy_eyes.visible = true
		happy_eyes.position = _emotion_eye_anchor() - _happy_art_offset * happy_eyes.scale
		
	elif current_emotion == "sleep":
		# Прячем обычные глаза и показываем закрытые
		left_eye.visible = false
		right_eye.visible = false
		happy_eyes.visible = false
		if closed_eyes: closed_eyes.visible = true
		
	elif current_emotion == "":
		# Возвращаем всё на свои места
		left_eye.visible = true
		right_eye.visible = true
		happy_eyes.visible = false
		if closed_eyes: closed_eyes.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("chat"):
		var chat_input = get_tree().current_scene.find_child("ChatInput", true, false)
		if chat_input:
			chat_input.grab_focus()
			get_viewport().set_input_as_handled()
	
	# --- СТРЕЛЬБА ИЗ РПГ ---
	if is_local and not is_dead:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			fire_at(get_global_mouse_position())
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
			fire_at(get_global_mouse_position())
			get_viewport().set_input_as_handled()
			return
	
	# --- КЛАВИШИ ЭМОЦИЙ ---
	if event is InputEventKey and event.pressed and not event.echo:
		if is_local:
			if event.keycode == KEY_Z:
				toggle_emotion("sleep")
			elif event.keycode == KEY_X:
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
		network_set_emotion.rpc(current_emotion)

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

	# 2. Включаем нужную эмоцию
	match emotion:
		"sleep":
			if closed_eyes:
				closed_eyes.visible = true
			preview.get_node("EyeLeft").visible = false
			preview.get_node("EyeRight").visible = false
			start_zzz_animation()
		"happy":
			happy_eyes.visible = true
			# Появляется сразу в нужном масштабе - без "поп"-эффекта.
			happy_eyes.scale = Vector2.ONE
			happy_eyes.modulate = Color(1, 1, 1, 1)
			happy_eyes.position = _emotion_eye_anchor() - _happy_art_offset * happy_eyes.scale
			preview.get_node("EyeLeft").visible = false
			preview.get_node("EyeRight").visible = false
			start_hearts_animation()

func _cache_emotion_visuals() -> void:
	_eye_anchor_ready = false
	_body_eye_frames = PackedVector2Array()
	_happy_art_offset = _texture_art_center_offset(happy_eyes)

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
		return eye.position
	# Иначе глаз нарисован в спрайте тела: ищем светящийся зрачок зерга.
	_body_eye_frames = _body_eye_anchors()
	return _body_eye_frames[0]

## Координаты зрачка на каждом кадре тела (в координатах CharacterSprite).
func _body_eye_anchors() -> PackedVector2Array:
	var result := PackedVector2Array()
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
	for f in frames:
		var sum := Vector2.ZERO
		var count := 0
		for y in frame_height:
			for x in frame_width:
				var c := image.get_pixel(f * frame_width + x, y)
				# Глаз зерга - единственный ярко-красный кластер на спрайте.
				if c.a > 0.2 and c.r > 0.5 and c.r > c.g * 1.7 and c.r > c.b * 1.4:
					sum += Vector2(x, y)
					count += 1
		if count < 4:
			# На этом кадре глаз не нашли - берём предыдущий кадр.
			result.append(result[result.size() - 1] if result.size() > 0 else fallback)
		else:
			var frame_center := Vector2(frame_width, frame_height) * 0.5
			result.append(sum / float(count) - frame_center)
	return result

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

func _update_aim(delta: float) -> void:
	if _cannon == null or is_dead:
		return
	var dir := get_global_mouse_position() - _cannon.global_position
	if dir.length() < 6.0:
		return

	_aim_angle = dir.angle()
	_cannon.rotation = lerp_angle(_cannon.rotation, _aim_angle, clampf(delta * 20.0, 0.0, 1.0))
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

## Выстрел в мировую точку. Используется и мышью, и тестами.
func fire_at(target: Vector2) -> void:
	if is_dead or _cannon == null:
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

func play_recoil() -> void:
	if _cannon_sprite == null:
		return
	var t := create_tween()
	t.tween_property(_cannon_sprite, "position:x", _cannon_sprite_rest_x - 5.0, 0.05)
	t.tween_property(_cannon_sprite, "position:x", _cannon_sprite_rest_x, 0.16) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func is_alive() -> bool:
	return not is_dead

func die() -> void:
	if is_dead:
		return
	is_dead = true
	_respawn_pending = false
	velocity = Vector2.ZERO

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

func revive() -> void:
	is_dead = false
	_respawn_pending = false
	_restore_alive_visuals()

func _restore_alive_visuals() -> void:
	if _cannon:
		_cannon.visible = true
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

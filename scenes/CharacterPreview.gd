extends Control

const SpriteUtils = preload("res://scenes/sprite_utils.gd")

@onready var tail = $Tail
@onready var torso = $Torso
@onready var clothes = $Clothes
@onready var hats = $Hats
@onready var head = $Head
@onready var hair = $Hair
@onready var eye_left = $EyeLeft
@onready var eye_right = $EyeRight

var current_skin: Dictionary = {}

# Превью рисует текстуры 64x64 в прямоугольниках 512x512, то есть увеличивает их в 8 раз.
# В JSON (и в мире, в CharacterSprite) координаты хранятся в исходных пикселях спрайта.
# Поэтому при показе в превью смещения нужно умножать на этот коэффициент.
const PREVIEW_SCALE := 8.0

func _ready() -> void:
	add_to_group("character_preview")
	_setup_pivots()
	apply_skin(GameState.skin)

# Детали — это TextureRect 512x512. Масштабируем их вокруг центра,
# чтобы размер менялся так же, как у Sprite2D в мире.
func _setup_pivots() -> void:
	for part_name in ["Tail", "Torso", "Clothes", "Head", "Hair", "Hats", "EyeLeft", "EyeRight"]:
		var part = get_node_or_null(part_name)
		if part:
			var s: Vector2 = part.size
			if s.x <= 0.0 or s.y <= 0.0:
				s = part.custom_minimum_size
			part.pivot_offset = s / 2.0

func get_body_index() -> int:
	return int(current_skin.get("body_index", 0))

# Смещение детали в исходных пикселях спрайта (как в JSON и в мире).
func get_part_offset(part_name: String) -> Vector2:
	var part = find_child(part_name, true, false)
	if part == null:
		return Vector2.ZERO
	return part.position / PREVIEW_SCALE

# Задать смещение детали в исходных пикселях спрайта.
func set_part_offset(part_name: String, offset: Vector2) -> void:
	var part = find_child(part_name, true, false)
	if part == null:
		return

	part.position = offset * PREVIEW_SCALE

	# В скине глаза зеркалятся: EyeRight = (-x, y).
	if part_name == "EyeLeft":
		var right = find_child("EyeRight", true, false)
		if right:
			right.position = Vector2(-offset.x, offset.y) * PREVIEW_SCALE

# Размер детали (1.0 — исходный).
func get_part_scale(part_name: String) -> float:
	var part = find_child(part_name, true, false)
	if part == null:
		return 1.0
	return part.scale.x

func set_part_scale(part_name: String, value: float) -> void:
	var part = find_child(part_name, true, false)
	if part == null:
		return

	if part.pivot_offset == Vector2.ZERO:
		var s: Vector2 = part.size
		if s.x <= 0.0 or s.y <= 0.0:
			s = part.custom_minimum_size
		part.pivot_offset = s / 2.0

	part.scale = Vector2(value, value)

	if part_name == "EyeLeft":
		var right = find_child("EyeRight", true, false)
		if right:
			right.scale = Vector2(value, value)

# Поворот детали в градусах (0 — как в исходнике).
func get_part_rotation(part_name: String) -> float:
	var part = find_child(part_name, true, false)
	if part == null:
		return 0.0
	return rad_to_deg(part.rotation)

func set_part_rotation(part_name: String, degrees: float) -> void:
	var part = find_child(part_name, true, false)
	if part == null:
		return

	part.rotation = deg_to_rad(degrees)

	# Правый глаз — зеркальная копия, поэтому и поворот у него зеркальный.
	if part_name == "EyeLeft":
		var right = find_child("EyeRight", true, false)
		if right:
			right.rotation = -deg_to_rad(degrees)

func _get_texture(category: String, index: int):
	if not GameState.parts_db.has(category): return null
	var parts = GameState.parts_db[category]
	if index < 0 or index >= parts.size(): return null
	var path = parts[index]["path"]
	if path == "" or not ResourceLoader.exists(path): return null
	return load(path)

func apply_skin(skin: Dictionary) -> void:
	current_skin = skin

	var body_idx = skin.get("body_index", 0)
	var head_idx = skin.get("head_index", 0)
	var eyes_idx = skin.get("eyes_index", 0)
	var hair_idx = skin.get("hair_index", 0)
	var clothes_idx = skin.get("clothes_index", 0)
	var hats_idx = skin.get("hats_index", 0)
	var tail_idx = skin.get("tail_index", 0)

	var body_tex = _get_texture("body", body_idx)
	var head_tex = _get_texture("head", head_idx)
	var eyes_tex = _get_texture("eyes", eyes_idx)
	var hair_tex = _get_texture("hair", hair_idx)
	var clothes_tex = _get_texture("clothes", clothes_idx)
	var hats_tex = _get_texture("hats", hats_idx)
	var tail_tex = _get_texture("tail", tail_idx)

	# --- БЕРЕМ КООРДИНАТЫ И РАЗМЕРЫ ИЗ JSON ---
	var h_pos = [0, 0]
	var e_pos = [0, 0]
	var c_pos = [0, 0]
	var hair_p = [0, 0]
	var hats_p = [0, 0]
	var t_pos = [0, 0]

	var h_scale := 1.0
	var e_scale := 1.0
	var c_scale := 1.0
	var hair_scale := 1.0
	var hats_scale := 1.0
	var t_scale := 1.0

	var h_rot := 0.0
	var e_rot := 0.0
	var c_rot := 0.0
	var hair_rot := 0.0
	var hats_rot := 0.0
	var t_rot := 0.0

	if GameState.parts_db.has("body") and body_idx < GameState.parts_db["body"].size():
		var body_data = GameState.parts_db["body"][body_idx]
		h_pos = body_data.get("head_pos", [0, 0])
		e_pos = body_data.get("eyes_pos", [0, 0])
		c_pos = body_data.get("clothes_pos", [0, 0])
		hair_p = body_data.get("hair_pos", [0, 0])
		hats_p = body_data.get("hats_pos", [0, 0])
		t_pos = body_data.get("tail_pos", [0, 0])

		h_scale = float(body_data.get("head_scale", 1.0))
		e_scale = float(body_data.get("eyes_scale", 1.0))
		c_scale = float(body_data.get("clothes_scale", 1.0))
		hair_scale = float(body_data.get("hair_scale", 1.0))
		hats_scale = float(body_data.get("hats_scale", 1.0))
		t_scale = float(body_data.get("tail_scale", 1.0))

		h_rot = float(body_data.get("head_rot", 0.0))
		e_rot = float(body_data.get("eyes_rot", 0.0))
		c_rot = float(body_data.get("clothes_rot", 0.0))
		hair_rot = float(body_data.get("hair_rot", 0.0))
		hats_rot = float(body_data.get("hats_rot", 0.0))
		t_rot = float(body_data.get("tail_rot", 0.0))

	# ТЭЕКТСРУ
	
	# Тело может быть горизонтальным спрайт-листом (например, 320x64 = 5 кадров).
	# В редакторе показываем только первый кадр, иначе виден весь лист мелких кадров.
	if body_tex: torso.texture = SpriteUtils.first_frame(body_tex)
	else: torso.texture = null

	# Двигаем голову
	head.position = Vector2(h_pos[0], h_pos[1]) * PREVIEW_SCALE
	if head_tex: head.texture = head_tex
	else: head.texture = null

	# Двигаем одежду
	clothes.position = Vector2(c_pos[0], c_pos[1]) * PREVIEW_SCALE
	if clothes_tex: clothes.texture = clothes_tex
	else: clothes.texture = null

	# Двигаем шляпу
	hats.position = Vector2(hats_p[0], hats_p[1]) * PREVIEW_SCALE
	if hats_tex: hats.texture = hats_tex
	else: hats.texture = null

	# Двигаем волосы
	hair.position = Vector2(hair_p[0], hair_p[1]) * PREVIEW_SCALE
	if hair_tex: hair.texture = hair_tex
	else: hair.texture = null

	# Двигаем глаза
	eye_left.position = Vector2(e_pos[0], e_pos[1]) * PREVIEW_SCALE
	eye_right.position = Vector2(-e_pos[0], e_pos[1]) * PREVIEW_SCALE
	if eyes_tex: 
		eye_left.texture = eyes_tex
		eye_right.texture = eyes_tex
	else:
		eye_left.texture = null
		eye_right.texture = null

	# Двигаем хвост
	tail.position = Vector2(t_pos[0], t_pos[1]) * PREVIEW_SCALE
	if tail_tex:
		tail.texture = tail_tex
		tail.visible = true
	else:
		tail.visible = false

	# Размеры деталей (1.0 — исходный размер).
	set_part_scale("Head", h_scale)
	set_part_scale("Clothes", c_scale)
	set_part_scale("Hats", hats_scale)
	set_part_scale("Hair", hair_scale)
	set_part_scale("EyeLeft", e_scale)
	set_part_scale("Tail", t_scale)

	# Повороты деталей (в градусах).
	set_part_rotation("Head", h_rot)
	set_part_rotation("Clothes", c_rot)
	set_part_rotation("Hats", hats_rot)
	set_part_rotation("Hair", hair_rot)
	set_part_rotation("EyeLeft", e_rot)
	set_part_rotation("Tail", t_rot)

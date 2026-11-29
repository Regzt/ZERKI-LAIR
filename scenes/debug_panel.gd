extends Panel

## Панель отладки персонажа.
## Позволяет двигать детали (шляпу, голову, глаза, хвост, одежду, волосы)
## и сохранять их смещения в character_parts.json для выбранного тела.
## Работает и с CharacterPreview (Control + TextureRect), и с CharacterSprite (Node2D + Sprite2D).

const PART_KEYS = [
	"hats_pos", "head_pos", "eyes_pos", "tail_pos", "clothes_pos", "hair_pos"
]
const PART_NODE_NAMES = [
	"Hats", "Head", "EyeLeft", "Tail", "Clothes", "Hair"
]

@onready var part_selector: OptionButton = $VBoxContainer/PartSelector
@onready var spin_x: SpinBox = $VBoxContainer/SpinX
@onready var spin_y: SpinBox = $VBoxContainer/SpinY
@onready var save_button: Button = $VBoxContainer/SaveJsonButton
@onready var position_label: Label = get_node_or_null("VBoxContainer/PositionLabel") as Label

# Без строгой типизации: цель — это либо CharacterPreview (Control),
# либо CharacterSprite (Node2D), а у обоих есть .position, но нет общего базового класса с ним.
var current_target = null
var current_part = null

func _ready() -> void:
	_find_target()

	spin_x.value_changed.connect(_on_value_changed)
	spin_y.value_changed.connect(_on_value_changed)
	part_selector.item_selected.connect(_on_part_selected)
	save_button.pressed.connect(_on_save_pressed)

	_on_part_selected(part_selector.selected)

func _process(_delta: float) -> void:
	# Цель могла появиться позже (например, если сцена грузится асинхронно).
	if current_target == null or not is_instance_valid(current_target):
		_find_target()
		if current_target == null:
			return
		_on_part_selected(part_selector.selected)

	if current_part == null or not is_instance_valid(current_part):
		return

	# Живое отображение позиции: если деталь сдвинули снаружи
	# (смена тела, повторное применение скина), подтягиваем значения в SpinBox.
	var pos: Vector2 = _get_part_offset()
	if not is_equal_approx(spin_x.value, pos.x) or not is_equal_approx(spin_y.value, pos.y):
		spin_x.set_value_no_signal(pos.x)
		spin_y.set_value_no_signal(pos.y)
		_update_position_label()

func _find_target() -> void:
	current_target = get_tree().get_first_node_in_group("character_preview")
	if current_target == null:
		current_target = get_tree().get_first_node_in_group("local_player")

func _on_part_selected(index: int) -> void:
	if index < 0 or index >= PART_NODE_NAMES.size():
		return

	current_part = null
	if current_target != null and is_instance_valid(current_target):
		current_part = current_target.find_child(PART_NODE_NAMES[index], true, false)

	if current_part == null:
		spin_x.set_value_no_signal(0.0)
		spin_y.set_value_no_signal(0.0)
		_update_position_label()
		return

	var offset: Vector2 = _get_part_offset()
	spin_x.set_value_no_signal(offset.x)
	spin_y.set_value_no_signal(offset.y)
	_update_position_label()

func _on_value_changed(_value: float) -> void:
	if current_part == null or not is_instance_valid(current_part):
		return

	_set_part_offset(Vector2(spin_x.value, spin_y.value))
	_update_position_label()

# Координаты всегда в исходных пикселях спрайта (как в JSON и в мире).
# CharacterPreview рисует их увеличенными, поэтому спрашиваем у него пересчёт.
func _get_part_offset() -> Vector2:
	if current_part == null or not is_instance_valid(current_part):
		return Vector2.ZERO
	if current_target != null and current_target.has_method("get_part_offset"):
		return current_target.get_part_offset(String(current_part.name))
	return current_part.position

func _set_part_offset(offset: Vector2) -> void:
	if current_part == null or not is_instance_valid(current_part):
		return
	if current_target != null and current_target.has_method("set_part_offset"):
		current_target.set_part_offset(String(current_part.name), offset)
		return

	current_part.position = offset

	# В скине глаза зеркалятся: EyeRight = (-x, y).
	if current_part.name == "EyeLeft" and current_target != null:
		var eye_right = current_target.find_child("EyeRight", true, false)
		if eye_right:
			eye_right.position = Vector2(-offset.x, offset.y)

func _update_position_label() -> void:
	if position_label == null:
		return

	if current_part == null or not is_instance_valid(current_part):
		position_label.text = "Позиция: —"
		return

	var pos: Vector2 = _get_part_offset()
	position_label.text = "Позиция: (%d, %d)" % [roundi(pos.x), roundi(pos.y)]

func _get_body_index() -> int:
	if current_target != null and current_target.has_method("get_body_index"):
		return current_target.get_body_index()
	return int(GameState.skin.get("body_index", 0))

func _on_save_pressed() -> void:
	if current_part == null or part_selector.selected < 0:
		push_warning("DebugPanel: деталь не выбрана — сохранять нечего.")
		return

	var part_key: String = PART_KEYS[part_selector.selected]
	var body_idx := _get_body_index()
	var bodies: Array = GameState.parts_db.get("body", [])

	if body_idx < 0 or body_idx >= bodies.size():
		push_warning("DebugPanel: тело с индексом %d не найдено в JSON." % body_idx)
		return

	var x := roundi(spin_x.value)
	var y := roundi(spin_y.value)
	bodies[body_idx][part_key] = [x, y]
	GameState.parts_db["body"] = bodies

	var file := FileAccess.open(GameState.PARTS_CONFIG_PATH, FileAccess.WRITE)
	if file == null:
		push_error("DebugPanel: не удалось открыть %s для записи." % GameState.PARTS_CONFIG_PATH)
		return

	file.store_string(JSON.stringify(GameState.parts_db, "\t"))
	file.close()
	print("DebugPanel: сохранено ", part_key, " = [", x, ", ", y, "] для тела ", body_idx)

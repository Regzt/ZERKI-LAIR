extends Control

const SpriteUtils = preload("res://scenes/sprite_utils.gd")

@onready var character_preview = $Margin/VBox/Body/PreviewStage/CharacterPreview

# ССЫЛКИ НА СПИСКИ
@onready var body_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/BodyOption
@onready var head_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/HeadOption
@onready var eyes_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/EyesOption
@onready var hair_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/HairOption
@onready var clothes_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/ClothesOption
@onready var hats_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/HatsOption
@onready var tail_opt = $Margin/VBox/Body/Panel/ScrollContainer/OptionsVBox/TailOption

@onready var save_button = $Margin/VBox/Body/Panel/SaveButton
@onready var back_button = $Margin/VBox/Body/Panel/BackButton

# Какие детали регулируются: OptionButton -> узел превью -> ключи в character_parts.json.
const PART_DEFS = [
	{"option": "head_opt", "node": "Head", "pos_key": "head_pos", "scale_key": "head_scale", "rot_key": "head_rot"},
	{"option": "eyes_opt", "node": "EyeLeft", "pos_key": "eyes_pos", "scale_key": "eyes_scale", "rot_key": "eyes_rot"},
	{"option": "hair_opt", "node": "Hair", "pos_key": "hair_pos", "scale_key": "hair_scale", "rot_key": "hair_rot"},
	{"option": "clothes_opt", "node": "Clothes", "pos_key": "clothes_pos", "scale_key": "clothes_scale", "rot_key": "clothes_rot"},
	{"option": "tail_opt", "node": "Tail", "pos_key": "tail_pos", "scale_key": "tail_scale", "rot_key": "tail_rot"},
	{"option": "hats_opt", "node": "Hats", "pos_key": "hats_pos", "scale_key": "hats_scale", "rot_key": "hats_rot"},
]

const POSITION_MIN := -128.0
const POSITION_MAX := 128.0
const SCALE_MIN := 0.25
const SCALE_MAX := 3.0
const SCALE_STEP := 0.05
const ROTATION_MIN := 0.0
const ROTATION_MAX := 360.0
const ROTATION_STEP := 1.0

var _part_controls: Array = []
var _parts_backup: Dictionary = {}

func _ready() -> void:
	# Слайдеры меняют GameState.parts_db по ссылке. Сохраняем копию,
	# чтобы кнопка «Назад» откатила все правки геометрии.
	_parts_backup = GameState.parts_db.duplicate(true)
	_setup_options()

	# Восстанавливаем выбранные индексы
	body_opt.selected = GameState.skin.get("body_index", 0)
	head_opt.selected = GameState.skin.get("head_index", 0)
	eyes_opt.selected = GameState.skin.get("eyes_index", 0)
	hair_opt.selected = GameState.skin.get("hair_index", 0)
	clothes_opt.selected = GameState.skin.get("clothes_index", 0)
	hats_opt.selected = GameState.skin.get("hats_index", 0)
	tail_opt.selected = GameState.skin.get("tail_index", 0)

	_setup_part_controls()

	# Подключаем сигналы
	body_opt.item_selected.connect(_on_body_selected)
	head_opt.item_selected.connect(func(_i): _refresh_preview())
	eyes_opt.item_selected.connect(func(_i): _refresh_preview())
	hair_opt.item_selected.connect(func(_i): _refresh_preview())
	clothes_opt.item_selected.connect(func(_i): _refresh_preview())
	hats_opt.item_selected.connect(func(_i): _refresh_preview())
	tail_opt.item_selected.connect(func(_i): _refresh_preview())

	save_button.pressed.connect(_on_save)
	back_button.pressed.connect(_on_back)

	_refresh_preview()
	_refresh_part_controls()

func _setup_options() -> void:
	var setup_list = func(option_node: OptionButton, category_key: String):
		option_node.clear()
		if not GameState.parts_db.has(category_key):
			print("ОШИБКА: В JSON нет категории ", category_key)
			return
			
		var parts_array = GameState.parts_db[category_key]
		for i in range(parts_array.size()):
			var part = parts_array[i]
			var icon = null
			if part["path"] != "" and ResourceLoader.exists(part["path"]):
				icon = load(part["path"])
			
			if icon:
				# Для анимированного тела в списке показываем один кадр, а не весь лист.
				option_node.add_icon_item(SpriteUtils.first_frame(icon), part["name"], i)
			else:
				option_node.add_item(part["name"], i)
				
		print("Список [", category_key, "] заполнен. Элементов: ", option_node.item_count)

	# Применяем ко всем спискам
	setup_list.call(hats_opt, "hats")
	setup_list.call(body_opt, "body")
	setup_list.call(head_opt, "head")
	setup_list.call(eyes_opt, "eyes")
	setup_list.call(hair_opt, "hair")
	setup_list.call(clothes_opt, "clothes")
	setup_list.call(tail_opt, "tail")

# Под каждым списком детали создаём ползунки X, Y, размера, поворота и кнопку сброса.
func _setup_part_controls() -> void:
	var option_by_key := {
		"head_opt": head_opt,
		"eyes_opt": eyes_opt,
		"hair_opt": hair_opt,
		"clothes_opt": clothes_opt,
		"tail_opt": tail_opt,
		"hats_opt": hats_opt,
	}

	for def in PART_DEFS:
		var option: OptionButton = option_by_key[def["option"]]
		var parent := option.get_parent()

		# Группируем ползунки в рамку, чтобы было видно, к какому предмету они относятся.
		var group := PanelContainer.new()
		var container := VBoxContainer.new()
		container.add_theme_constant_override("separation", 4)
		group.add_child(container)
		parent.add_child(group)
		parent.move_child(group, option.get_index() + 1)

		var info := {
			"node": def["node"],
			"pos_key": def["pos_key"],
			"scale_key": def["scale_key"],
			"rot_key": def["rot_key"],
		}

		var x_row := _make_value_row("X", POSITION_MIN, POSITION_MAX, 1.0, _on_part_axis_changed.bind(info, "x"))
		var y_row := _make_value_row("Y", POSITION_MIN, POSITION_MAX, 1.0, _on_part_axis_changed.bind(info, "y"))
		var size_row := _make_value_row("Размер", SCALE_MIN, SCALE_MAX, SCALE_STEP, _on_part_scale_changed.bind(info))
		var rot_row := _make_value_row("Поворот", ROTATION_MIN, ROTATION_MAX, ROTATION_STEP, _on_part_rot_changed.bind(info))
		# В Godot 4.8 prefix/suffix у SpinBox устарели — используем format.
		rot_row["spin"].format = "%d°"

		container.add_child(x_row["row"])
		container.add_child(y_row["row"])
		container.add_child(size_row["row"])
		container.add_child(rot_row["row"])

		var reset_button := Button.new()
		reset_button.text = "Сброс"
		reset_button.pressed.connect(_on_reset_part.bind(info))
		container.add_child(reset_button)

		info["x"] = x_row
		info["y"] = y_row
		info["size"] = size_row
		info["rot"] = rot_row
		info["reset"] = reset_button
		_part_controls.append(info)

# Строка "подпись + ползунок + точное поле ввода".
func _make_value_row(title: String, min_v: float, max_v: float, step_v: float, on_change: Callable) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(80, 0)
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)

	var spin := SpinBox.new()
	spin.min_value = min_v
	spin.max_value = max_v
	spin.step = step_v
	spin.custom_minimum_size = Vector2(80, 0)
	row.add_child(spin)

	var state := {"updating": false}

	slider.value_changed.connect(func(v: float) -> void:
		if state["updating"]:
			return
		state["updating"] = true
		spin.set_value_no_signal(v)
		state["updating"] = false
		on_change.call(v)
	)
	spin.value_changed.connect(func(v: float) -> void:
		if state["updating"]:
			return
		state["updating"] = true
		slider.set_value_no_signal(v)
		state["updating"] = false
		on_change.call(v)
	)

	return {"row": row, "slider": slider, "spin": spin, "state": state}

func _set_row_value(row: Dictionary, value: float) -> void:
	row["state"]["updating"] = true
	row["slider"].set_value_no_signal(value)
	row["spin"].set_value_no_signal(value)
	row["state"]["updating"] = false

# Актуальный словарь тела из JSON (изменяется по ссылке).
func _get_body_data() -> Dictionary:
	var body_idx: int = body_opt.selected
	var bodies: Array = GameState.parts_db.get("body", [])
	if body_idx < 0 or body_idx >= bodies.size():
		return {}
	return bodies[body_idx]

func _on_body_selected(_index: int) -> void:
	_refresh_preview()
	_refresh_part_controls()

func _on_part_axis_changed(value: float, info: Dictionary, axis: String) -> void:
	var body := _get_body_data()
	if body.is_empty():
		return

	var pos: Array = body.get(info["pos_key"], [0.0, 0.0])
	if pos.size() < 2:
		pos = [0.0, 0.0]

	if axis == "x":
		pos[0] = value
	else:
		pos[1] = value

	body[info["pos_key"]] = pos
	character_preview.set_part_offset(info["node"], Vector2(pos[0], pos[1]))

func _on_part_scale_changed(value: float, info: Dictionary) -> void:
	var body := _get_body_data()
	if body.is_empty():
		return

	body[info["scale_key"]] = value
	character_preview.set_part_scale(info["node"], value)

func _on_part_rot_changed(value: float, info: Dictionary) -> void:
	var body := _get_body_data()
	if body.is_empty():
		return

	body[info["rot_key"]] = value
	character_preview.set_part_rotation(info["node"], value)

func _on_reset_part(info: Dictionary) -> void:
	_set_row_value(info["x"], 0.0)
	_set_row_value(info["y"], 0.0)
	_set_row_value(info["size"], 1.0)
	_set_row_value(info["rot"], 0.0)

	var body := _get_body_data()
	if not body.is_empty():
		body[info["pos_key"]] = [0.0, 0.0]
		body[info["scale_key"]] = 1.0
		body[info["rot_key"]] = 0.0

	character_preview.set_part_offset(info["node"], Vector2.ZERO)
	character_preview.set_part_scale(info["node"], 1.0)
	character_preview.set_part_rotation(info["node"], 0.0)

func _refresh_part_controls() -> void:
	var body := _get_body_data()
	if body.is_empty():
		return

	for info in _part_controls:
		var pos: Array = body.get(info["pos_key"], [0.0, 0.0])
		if pos.size() < 2:
			pos = [0.0, 0.0]
		var scale_v := float(body.get(info["scale_key"], 1.0))
		var rot_v := float(body.get(info["rot_key"], 0.0))

		_set_row_value(info["x"], float(pos[0]))
		_set_row_value(info["y"], float(pos[1]))
		_set_row_value(info["size"], scale_v)
		_set_row_value(info["rot"], rot_v)

func _current_skin() -> Dictionary:
	return {
		"body_index": body_opt.selected,
		"head_index": head_opt.selected,
		"eyes_index": eyes_opt.selected,
		"hair_index": hair_opt.selected,
		"clothes_index": clothes_opt.selected,
		"hats_index": hats_opt.selected,
		"tail_index": tail_opt.selected
	}

func _refresh_preview() -> void:
	character_preview.apply_skin(_current_skin())

func _on_save() -> void:
	GameState.skin = _current_skin()
	GameState.save_parts_config()
	GameState.save_profile()
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

func _on_back() -> void:
	if not _parts_backup.is_empty():
		GameState.parts_db = _parts_backup
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

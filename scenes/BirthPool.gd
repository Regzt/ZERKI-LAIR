extends StaticBody2D

## Омут рождения. Сцена не размещается на карте автоматически:
## её ставит дизайнер уровня. Твёрдые только основания двух клыков
## по бокам, а зелёная вода проходима — игрок входит в неё и
## визуально погружается примерно по пояс.

## Полигон зелёной кислоты в локальных координатах сцены.
## Обведён по фактической зелёной области текстуры pull.png,
## включая узкий «хвост» кислоты у правого клыка: так кислота
## в бассейне остаётся единой, без «кармана» у края, где игрок
## стоял на кислоте, но не погружался.
@export var water_zone := PackedVector2Array([
	Vector2(-13.5, -4.0),
	Vector2(-1.5, -4.0),
	Vector2(11.5, -3.0),
	Vector2(18.0, 1.5),
	Vector2(17.9, 4.0),
	Vector2(16.4, 5.5),
	Vector2(16.2, 8.3),
	Vector2(14.8, 9.9),
	Vector2(10.2, 10.8),
	Vector2(5.0, 12.5),
	Vector2(-4.5, 12.5),
	Vector2(-16.0, 11.1),
	Vector2(-20.0, 8.9),
	Vector2(-21.6, 6.9),
	Vector2(-21.6, 1.3),
	Vector2(-18.2, -2.3),
])

## Локальная высота поверхности воды: ниже этой линии тело игрока
## прячется, и он выглядит погружённым в воду.
@export var water_level_y: float = 4.0

## Локальная Y-линия, по которой верхняя часть омута (клыки и северный
## борт) сортируется с игроком. Игрок севернее линии рисуется за клыками,
## южнее — перед ними. Совпадает с основанием клыков.
const TOP_OVERLAY_SORT_LOCAL_Y := -9.75

## Нижняя кромка передней части правого клыка сортируется не по своему
## свисающему кончику, а по основанию клыка — как и верхний оверлей.
## Иначе отдельная передняя часть закрывает игрока, который стоит под клыком.
const CLAW_FRONT_SORT_LOCAL_Y := -9.75

var _inside: Dictionary = {}
var _check_accum := 0.0


func _ready() -> void:
	# Во время _ready родитель ещё занят добавлением детей, поэтому
	# reparent нельзя вызывать напрямую — переносим оверлеи следующим тиком.
	_setup_overlays.call_deferred()


## Godot сортирует по Y только прямых детей одного родителя, поэтому
## оверлеи омута недостаточно просто положить в сцену: переносим их
## в мир рядом с игроками и оставляем картинку на прежнем месте.
func _setup_overlays() -> void:
	_move_overlay_to_world("PoolTop", TOP_OVERLAY_SORT_LOCAL_Y)
	_move_overlay_to_world("ClawFront", CLAW_FRONT_SORT_LOCAL_Y)


func _move_overlay_to_world(node_name: String, sort_local_y: float) -> void:
	if not is_inside_tree():
		return
	var overlay := get_node_or_null(node_name) as Sprite2D
	if overlay == null or overlay.get_parent() != self:
		return
	var parent := get_parent()
	if parent == null:
		return

	var target_y: float = to_global(Vector2(0.0, sort_local_y)).y
	overlay.reparent(parent, true)
	var delta: float = target_y - overlay.global_position.y
	overlay.position.y += delta
	# Компенсируем сдвиг, чтобы текстура осталась пиксель-в-пиксель с базой.
	overlay.offset.y -= delta / maxf(overlay.global_scale.y, 0.001)

func _process(delta: float) -> void:
	# Проверка воды не требует 60 опросов в секунду: 10 Гц достаточно,
	# а на телефоне это заметная экономия.
	_check_accum += delta
	if _check_accum < 0.1:
		return
	_check_accum = 0.0

	# Подчищаем записи об игроках, которые успели выйти из игры.
	for p in _inside.keys():
		if not is_instance_valid(p):
			_inside.erase(p)

	for p in get_tree().get_nodes_in_group("players"):
		if not (p is Node2D):
			continue
		var in_water: bool = Geometry2D.is_point_in_polygon(to_local(p.global_position), water_zone)
		if in_water == bool(_inside.get(p, false)):
			continue
		_inside[p] = in_water
		if in_water:
			if p.has_method("set_water_level"):
				p.set_water_level(self, _surface_world_y())
		elif p.has_method("clear_water_level"):
			p.clear_water_level(self)

func _surface_world_y() -> float:
	return to_global(Vector2(0.0, water_level_y)).y

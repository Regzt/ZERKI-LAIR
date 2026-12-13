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

## Насколько глубоко игрок зашёл в кислоту (0 — у кромки, 1 — в глубине).
## Глубина растёт от края к центру омута, поэтому персонаж погружается
## постепенно, «по ступенькам», без отдельной анимации.
const WATER_EDGE_DEPTH := 130.0
## Мировая линия воды относительно origin игрока: у кромки она проходит
## на уровне ступней, в самом глубоком месте — почти на уровне глаз.
const WATER_LINE_EDGE := 42.0
const WATER_LINE_DEEP := -26.0

## Локальная Y-линия, по которой верхняя часть омута (клыки и северный
## борт) сортируется с игроком. Игрок севернее линии рисуется за клыками,
## южнее — перед ними. Совпадает с основанием клыков.
const TOP_OVERLAY_SORT_LOCAL_Y := -9.75

## Нижняя кромка передней части правого клыка сортируется не по своему
## свисающему кончику, а по основанию клыка — как и верхний оверлей.
## Иначе отдельная передняя часть закрывает игрока, который стоит под клыком.
const CLAW_FRONT_SORT_LOCAL_Y := -9.75

## Точка на теле игрока, по которой проверяется, стоит ли он в кислоте:
## чуть ниже центра спрайта (примерно колени), а не сам центр. Так вода
## включается, когда ноги уже реально стоят в зелёной жиже, но персонаж
## ещё не «проваливается» ногами в тёмный борт чаши.
const WATER_PROBE_OFFSET := Vector2(0.0, 24.0)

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
		var probe: Vector2 = p.global_position + WATER_PROBE_OFFSET
		var in_water: bool = Geometry2D.is_point_in_polygon(to_local(probe), water_zone)
		if in_water == bool(_inside.get(p, false)):
			continue
		_inside[p] = in_water
		if in_water:
			if p.has_method("set_water_level"):
				p.set_water_level(self)
		elif p.has_method("clear_water_level"):
			p.clear_water_level(self)

## Полигон кислоты в мировых координатах — чтобы шейдер игрока тонировал
## только ту часть тела, что реально находится над зелёной зоной омута.
func get_water_zone_world() -> Array:
	var points: Array = []
	for point in water_zone:
		points.append(to_global(point))
	return points

## Насколько глубоко игрок стоит в воде: 0 у кромки, 1 в самом глубоком месте.
## Считаем расстояние до ближайшего края зелёной зоны, поэтому спуск в омут
## с любой стороны плавный, как по ступенькам.
func water_depth(world_pos: Vector2) -> float:
	var local := to_local(world_pos)
	var nearest := INF
	var count := water_zone.size()
	for i in count:
		var a := water_zone[i]
		var b := water_zone[(i + 1) % count]
		nearest = minf(nearest, _segment_distance(local, a, b))
	var scale := maxf(absf(global_scale.x), absf(global_scale.y))
	return clampf(nearest * scale / WATER_EDGE_DEPTH, 0.0, 1.0)

## Y-линия воды относительно origin игрока (в мировых пикселях).
## У кромки — на уровне ступней, в глубине — почти на уровне глаз.
func water_line_offset(world_pos: Vector2) -> float:
	var depth := water_depth(world_pos)
	depth = depth * depth * (3.0 - 2.0 * depth)
	return lerpf(WATER_LINE_EDGE, WATER_LINE_DEEP, depth)

func _segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_squared := ab.length_squared()
	if len_squared <= 0.0001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len_squared, 0.0, 1.0)
	return p.distance_to(a + ab * t)

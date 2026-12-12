extends Node2D

## Брызги и круги на воде для омута рождения.
##
## Эффект полностью процедурный: никаких текстур и частиц-нод, только
## несколько расширяющихся эллипсов (кругов по воде) и капель. Это дёшево
## для телефона и не требует дополнительных ассетов. Узел ставится игроком
## на линию воды, поэтому координаты здесь локальные, в «пикселях» игрока.

## Цвета подобраны под кислоту омута (текстура pull.png, тон #476F2D),
## но чуть светлее — брызги должны читаться на тёмной воде.
const RIPPLE_COLOR := Color(0.56, 0.82, 0.36)
const DROP_COLOR := Color(0.72, 0.93, 0.48)

## Гравитация капель в локальных пикселях (узел масштабирован вместе с игроком).
const DROP_GRAVITY := 260.0

## Круги на воде: {t, life, r0, r1, width, alpha}.
var _rings: Array = []
## Капли: {pos, vel, t, life, r}.
var _drops: Array = []


## Всплеск при входе в воду / выходе из неё.
## strength: 1.0 — обычный вход, 0.5 — выход, 1.4 — рывок.
func splash(strength: float = 1.0) -> void:
	strength = clampf(strength, 0.2, 2.0)
	_add_ring(4.0 * strength, 21.0 * strength, 1.5, 0.55, 0.8)
	_add_ring(1.5 * strength, 12.0 * strength, 1.0, 0.42, 0.55)

	var count := int(5.0 + 7.0 * strength)
	for i in count:
		var side := -1.0 if (i % 2 == 0) else 1.0
		_drops.append({
			"pos": Vector2(randf_range(-2.0, 2.0), -0.5),
			"vel": Vector2(
				side * randf_range(4.0, 24.0) * strength,
				-randf_range(28.0, 66.0) * strength
			),
			"t": 0.0,
			"life": randf_range(0.35, 0.6),
			"r": randf_range(0.6, 1.2) * (0.8 + 0.25 * strength),
		})
	set_process(true)


## Маленький круг от шага в воде.
func step(strength: float = 0.35) -> void:
	strength = clampf(strength, 0.15, 1.5)
	_add_ring(2.0 * strength, 12.0 * strength, 0.9, 0.45, 0.42)
	set_process(true)


func _add_ring(r0: float, r1: float, width: float, life: float, alpha: float) -> void:
	_rings.append({
		"t": 0.0,
		"life": life,
		"r0": r0,
		"r1": r1,
		"width": width,
		"alpha": alpha,
	})


func _process(delta: float) -> void:
	var alive := false

	for i in range(_rings.size() - 1, -1, -1):
		var ring: Dictionary = _rings[i]
		ring["t"] += delta
		if ring["t"] >= ring["life"]:
			_rings.remove_at(i)
		else:
			alive = true

	for i in range(_drops.size() - 1, -1, -1):
		var drop: Dictionary = _drops[i]
		drop["t"] += delta
		var vel: Vector2 = drop["vel"]
		vel.y += DROP_GRAVITY * delta
		drop["vel"] = vel
		drop["pos"] = drop["pos"] + vel * delta
		# Капля «падает обратно» — чуть ниже линии воды её уже не видно.
		if drop["t"] >= drop["life"] or drop["pos"].y > 1.5:
			_drops.remove_at(i)
		else:
			alive = true

	queue_redraw()
	if not alive:
		set_process(false)


func _draw() -> void:
	# Круги по воде — сплюснутые эллипсы. Рисуем только переднюю половину:
	# дальняя дуга всё равно скрыта телом персонажа, а передняя читается
	# как вода прямо у его ног.
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.42))
	for ring in _rings:
		var k: float = clampf(ring["t"] / ring["life"], 0.0, 1.0)
		var radius: float = lerpf(ring["r0"], ring["r1"], ease(k, 0.35))
		var alpha: float = (1.0 - k) * ring["alpha"]
		draw_arc(
			Vector2.ZERO, radius, 0.0, PI, 20,
			Color(RIPPLE_COLOR, alpha), ring["width"], true
		)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Капли — короткие штрихи, вытянутые по направлению полёта.
	for drop in _drops:
		var k: float = clampf(drop["t"] / drop["life"], 0.0, 1.0)
		var alpha: float = 1.0 - k
		var tail: Vector2 = drop["vel"].normalized() * drop["r"] * 2.2
		draw_line(
			drop["pos"], drop["pos"] - tail,
			Color(DROP_COLOR, alpha), drop["r"], true
		)

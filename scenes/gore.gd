extends Node2D
## Кровавая смесь: игрока разрывает на куски, кровь брызгает и остаётся лужей.
## Чисто визуал — вызывается на всех клиентах в момент смерти.

const BLOOD_COLOR := Color(0.62, 0.03, 0.07, 1.0)
const BLOOD_DARK := Color(0.30, 0.01, 0.04, 1.0)

var _gibs: Array[Dictionary] = []
var _lifetime: float = 7.0
var _age: float = 0.0

func _ready() -> void:
	z_index = 3
	scale = Vector2(1.25, 1.25)
	var pscale := GameSettings.get_particle_scale()
	var blob := _make_blob(8, BLOOD_COLOR, BLOOD_DARK)
	var chunk := _make_gib(7)
	var soft := _make_soft_dot(64)

	# 1. Лужа крови: несколько неровных пятен, чтобы это была клякса, а не круг.
	for i in maxi(2, int(round(4.0 * pscale))):
		var pool := Sprite2D.new()
		pool.name = "Pool"
		pool.texture = blob
		pool.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		pool.z_index = -2
		pool.modulate = Color(1, 1, 1, randf_range(0.75, 0.95))
		pool.position = Vector2(randf_range(-12, 12), 14 + randf_range(-4, 6))
		pool.rotation = randf() * TAU
		var from_scale := randf_range(0.8, 1.4)
		pool.scale = Vector2(from_scale, from_scale * randf_range(0.6, 0.9))
		add_child(pool)
		var pt := create_tween()
		pt.tween_property(pool, "scale",
			Vector2(randf_range(2.0, 3.6), randf_range(1.4, 2.4)), 0.35) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	# 2. Брызги во все стороны.
	var spray := CPUParticles2D.new()
	spray.name = "Spray"
	spray.amount = maxi(12, int(round(48.0 * pscale)))
	spray.lifetime = 0.9
	spray.one_shot = true
	spray.explosiveness = 1.0
	spray.texture = blob
	spray.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	spray.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
	spray.emission_sphere_radius = 8.0
	spray.direction = Vector2(0, -1)
	spray.spread = 180.0
	spray.gravity = Vector2(0, 760.0)
	spray.initial_velocity_min = 130.0
	spray.initial_velocity_max = 430.0
	spray.scale_amount_min = 0.8
	spray.scale_amount_max = 2.0
	spray.angular_velocity_min = -260.0
	spray.angular_velocity_max = 260.0
	spray.color = BLOOD_COLOR
	spray.color_ramp = _blood_ramp()
	add_child(spray)

	# 3. Крупные куски разлетаются и падают на землю.
	for i in maxi(4, int(round(10.0 * pscale))):
		var gib := Sprite2D.new()
		gib.texture = chunk
		gib.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		gib.scale = Vector2.ONE * randf_range(1.4, 2.6)
		gib.position = Vector2(randf_range(-10, 10), randf_range(-12, 4))
		gib.rotation = randf() * TAU
		# Часть кусков — свежее мясо, часть — тёмные сгустки.
		var flesh := Color(0.80, 0.20, 0.24, 1.0)
		gib.modulate = BLOOD_COLOR.lerp(flesh, randf_range(0.0, 0.7)).lerp(BLOOD_DARK, randf_range(0.0, 0.35))
		add_child(gib)
		var dir := Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, -0.25)).normalized()
		_gibs.append({
			"node": gib,
			"vel": dir * randf_range(190.0, 420.0),
			"spin": randf_range(-9.0, 9.0),
			"ground": randf_range(8.0, 22.0),
		})

	# 4. Красная вспышка.
	var flash := Sprite2D.new()
	flash.name = "Flash"
	flash.texture = soft
	flash.material = _additive_material()
	flash.modulate = Color(1.0, 0.12, 0.16, 0.85)
	flash.scale = Vector2.ONE * 0.35
	add_child(flash)
	var ft := create_tween()
	ft.set_parallel(true)
	ft.tween_property(flash, "scale", Vector2.ONE * 1.5, 0.22) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	ft.tween_property(flash, "modulate:a", 0.0, 0.26)

	# 5. Медленно всё растворяется и убирается, чтобы не копить узлы.
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(self, "modulate:a", 0.0, 2.4).set_delay(_lifetime - 2.4)

	await get_tree().create_timer(_lifetime).timeout
	queue_free()

func _process(delta: float) -> void:
	_age += delta
	for g in _gibs:
		var node: Sprite2D = g["node"]
		if not is_instance_valid(node):
			continue
		var vel: Vector2 = g["vel"]
		if vel != Vector2.ZERO:
			vel.y += 1500.0 * delta
			node.position += vel * delta
			node.rotation += float(g["spin"]) * delta
			if node.position.y >= float(g["ground"]):
				node.position.y = float(g["ground"])
				node.rotation = 0.0
				vel = Vector2.ZERO
			g["vel"] = vel

func _make_blob(size: int, base: Color, edge: Color) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size * 0.5, size * 0.5)
	var r := size * 0.46
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			if d <= r - 0.7:
				img.set_pixel(x, y, base)
			elif d <= r:
				img.set_pixel(x, y, edge)
	return ImageTexture.create_from_image(img)

func _make_gib(size: int) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(size * 0.5, size * 0.5)
	for y in size:
		for x in size:
			var dx := absf(x + 0.5 - c.x) / c.x
			var dy := absf(y + 0.5 - c.y) / c.y
			# Неровный край: радиус «гуляет» от пикселя к пикселю.
			var wobble := 0.62 + 0.20 * float((x * 13 + y * 7) % 3) / 2.0
			if dx * dx + dy * dy > wobble:
				continue
			var noise := float((x * 7 + y * 11) % 5) / 5.0
			var col := BLOOD_COLOR.lerp(BLOOD_DARK, noise * 0.85)
			if dx + dy < 0.45:
				col = col.lightened(0.22)
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

func _make_soft_dot(size: int) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	gradient.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 1.0, 1.0, 0.45),
		Color(1.0, 1.0, 1.0, 0.0),
	])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = size
	texture.height = size
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	return texture

func _blood_ramp() -> Gradient:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.7, 1.0])
	gradient.colors = PackedColorArray([
		Color(0.75, 0.05, 0.09, 1.0),
		Color(0.42, 0.02, 0.05, 0.95),
		Color(0.22, 0.01, 0.03, 0.0),
	])
	return gradient

func _additive_material() -> CanvasItemMaterial:
	var material := CanvasItemMaterial.new()
	material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	return material

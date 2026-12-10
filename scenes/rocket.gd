extends Node2D
## Летящая ракета. Это только визуал: урон считает сервер в момент взрыва,
## а клиенты проигрывают одинаковый полёт и взрыв.

const ROCKET_TEXTURE := "res://assets/weapons/rocket.png"
const SPARK_TEXTURE := "res://assets/emotions/effect/spark.png"

var _from: Vector2 = Vector2.ZERO
var _to: Vector2 = Vector2.ZERO
var _travel: float = 0.3
var _radius: float = 150.0
var _finished: bool = false

func setup(from: Vector2, to: Vector2, travel: float, blast_radius: float) -> void:
	_from = from
	_to = to
	_travel = travel
	_radius = blast_radius

func _ready() -> void:
	z_index = 7
	var pscale := GameSettings.get_particle_scale()
	var low := GameSettings.is_low_end()
	global_position = _from
	rotation = (_to - _from).angle()

	var body := Sprite2D.new()
	body.name = "Body"
	body.texture = load(ROCKET_TEXTURE)
	body.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	body.scale = Vector2(2.4, 2.4)
	add_child(body)

	var glow := Sprite2D.new()
	glow.name = "Glow"
	glow.texture = _make_soft_dot(64)
	glow.material = _additive_material()
	glow.modulate = Color(1.0, 0.55, 0.35, 0.55)
	glow.scale = Vector2.ONE * 0.55
	glow.position = Vector2(10, 0)
	add_child(glow)

	var light := PointLight2D.new()
	light.name = "RocketLight"
	light.texture = _make_soft_dot(64)
	light.color = Color(1.0, 0.55, 0.32)
	light.energy = 0.85
	light.texture_scale = 0.55
	light.blend_mode = Light2D.BLEND_MODE_ADD
	light.shadow_enabled = false
	light.visible = not low
	add_child(light)

	var trail := CPUParticles2D.new()
	trail.name = "Trail"
	trail.texture = load(SPARK_TEXTURE)
	trail.material = _additive_material()
	trail.amount = maxi(6, int(round(18.0 * pscale)))
	trail.lifetime = 0.45
	trail.local_coords = false
	trail.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
	trail.emission_sphere_radius = 3.0
	trail.direction = Vector2(-1, 0)
	trail.spread = 22.0
	trail.gravity = Vector2.ZERO
	trail.initial_velocity_min = 12.0
	trail.initial_velocity_max = 45.0
	trail.scale_amount_min = 0.25
	trail.scale_amount_max = 0.6
	trail.color = Color(1.0, 0.66, 0.38, 0.9)
	trail.color_ramp = _trail_ramp()
	trail.position = Vector2(-14, 0)
	add_child(trail)

	var t := create_tween()
	t.tween_property(self, "global_position", _to, maxf(_travel, 0.04)) \
		.set_trans(Tween.TRANS_LINEAR)
	t.tween_callback(_explode)

func _explode() -> void:
	if _finished:
		return
	_finished = true
	var parent := get_parent()
	if parent != null:
		var blast: Node2D = load("res://scenes/explosion.gd").new()
		blast.radius = _radius
		blast.position = position
		parent.add_child(blast)
	queue_free()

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

func _trail_ramp() -> Gradient:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gradient.colors = PackedColorArray([
		Color(1.0, 0.95, 0.80, 1.0),
		Color(1.0, 0.55, 0.28, 0.85),
		Color(0.7, 0.25, 0.6, 0.0),
	])
	return gradient

func _additive_material() -> CanvasItemMaterial:
	var material := CanvasItemMaterial.new()
	material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	return material

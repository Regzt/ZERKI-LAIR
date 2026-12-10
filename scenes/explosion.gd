extends Node2D
## Взрыв ракеты: вспышка, кольцо, искры, дым и короткий динамический свет.

var radius: float = 150.0

func _ready() -> void:
	z_index = 8
	var pscale := GameSettings.get_particle_scale()
	var low := GameSettings.is_low_end()
	var soft := _make_soft_dot(128)
	var ring_texture := _make_ring(128)
	var base_scale := radius / 64.0

	var flash := Sprite2D.new()
	flash.name = "Flash"
	flash.texture = soft
	flash.material = _additive_material()
	flash.modulate = Color(1.0, 0.93, 0.82, 0.95)
	flash.scale = Vector2.ONE * base_scale * 0.35
	add_child(flash)

	var ring := Sprite2D.new()
	ring.name = "Ring"
	ring.texture = ring_texture
	ring.material = _additive_material()
	ring.modulate = Color(1.0, 0.70, 0.92, 0.9)
	ring.scale = Vector2.ONE * (radius / 128.0) * 0.25
	add_child(ring)

	var sparks := CPUParticles2D.new()
	sparks.name = "Sparks"
	sparks.amount = maxi(10, int(round(28.0 * pscale)))
	sparks.lifetime = 0.55
	sparks.one_shot = true
	sparks.explosiveness = 1.0
	sparks.texture = load("res://assets/emotions/effect/spark.png")
	sparks.material = _additive_material()
	sparks.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
	sparks.emission_sphere_radius = 6.0
	sparks.direction = Vector2(0, -1)
	sparks.spread = 180.0
	sparks.gravity = Vector2(0, 280.0)
	sparks.initial_velocity_min = 160.0
	sparks.initial_velocity_max = 430.0
	sparks.angular_velocity_min = -220.0
	sparks.angular_velocity_max = 220.0
	sparks.scale_amount_min = 0.45
	sparks.scale_amount_max = 1.15
	sparks.color = Color(1.0, 0.72, 0.42, 1.0)
	sparks.color_ramp = _spark_ramp()
	add_child(sparks)

	var smoke := CPUParticles2D.new()
	smoke.name = "Smoke"
	smoke.amount = maxi(4, int(round(10.0 * pscale)))
	smoke.lifetime = 0.9
	smoke.one_shot = true
	smoke.explosiveness = 1.0
	smoke.texture = soft
	smoke.material = _additive_material()
	smoke.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
	smoke.emission_sphere_radius = 10.0
	smoke.direction = Vector2(0, -1)
	smoke.spread = 180.0
	smoke.gravity = Vector2(0, -18.0)
	smoke.initial_velocity_min = 20.0
	smoke.initial_velocity_max = 95.0
	smoke.scale_amount_min = 0.5
	smoke.scale_amount_max = 1.15
	smoke.color = Color(0.72, 0.42, 0.95, 0.35)
	add_child(smoke)

	var light := PointLight2D.new()
	light.name = "FlashLight"
	light.texture = soft
	light.color = Color(1.0, 0.62, 0.48)
	light.energy = 2.2
	light.texture_scale = radius / 64.0
	light.blend_mode = Light2D.BLEND_MODE_ADD
	light.shadow_enabled = false
	light.visible = not low
	add_child(light)

	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(flash, "scale", Vector2.ONE * base_scale * 1.55, 0.28) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(flash, "modulate:a", 0.0, 0.30)
	t.tween_property(ring, "scale", Vector2.ONE * (radius / 128.0) * 1.15, 0.38) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(ring, "modulate:a", 0.0, 0.42)
	t.tween_property(light, "energy", 0.0, 0.35)

	await get_tree().create_timer(1.1).timeout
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

func _make_ring(size: int) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.55, 0.70, 0.80, 1.0])
	gradient.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 0.0),
		Color(1.0, 1.0, 1.0, 0.0),
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 1.0, 1.0, 0.55),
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

func _spark_ramp() -> Gradient:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	gradient.colors = PackedColorArray([
		Color(1.0, 1.0, 0.85, 1.0),
		Color(1.0, 0.55, 0.25, 0.95),
		Color(0.65, 0.20, 0.55, 0.0),
	])
	return gradient

func _additive_material() -> CanvasItemMaterial:
	var material := CanvasItemMaterial.new()
	material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	return material

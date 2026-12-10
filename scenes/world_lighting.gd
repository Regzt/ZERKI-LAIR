extends Node2D
## Освещение мира в рантайме (зимний вечер: холодный свет, снег, тени от щупалец).
##
## Всё строится в _ready(), чтобы сцена оставалась чистой:
##   - холодный синий ambient (CanvasModulate) + слабый лунный заполняющий свет
##   - мягкие мерцающие лампы сеткой по открытой комнате (никогда внутри стен)
##   - лёгкие морозные ореолы под кустами-щупальцами
##   - окклюдеры стен по силуэту рисунка: фонарь игрока отбрасывает тени от щупалец
##   - окклюдеры персонажей: лампы отбрасывают маленькие бегущие тени
##   - личный фонарь и медленно падающий снег для каждого игрока
##   - экранная пост-обработка (bloom, виньетка, цветокор, зерно)
##
## Параметры настраиваются в инспекторе узла "Lighting" в сцене World.

@export_group("General")
@export var enabled: bool = true:
	set(value):
		enabled = value
		if is_inside_tree():
			_rebuild()

@export_group("Ambient")
## Цвет неосвещённых участков мира.
@export var ambient_color: Color = Color(0.28, 0.36, 0.60)
## Мягкий холодный заполняющий свет, как лунный.
@export var moon_color: Color = Color(0.62, 0.80, 1.0)
@export_range(0.0, 3.0, 0.01) var moon_energy: float = 0.22

@export_group("Lamps")
@export var lamp_color: Color = Color(0.80, 0.90, 1.0)
@export_range(0.0, 6.0, 0.01) var lamp_energy: float = 1.10
## 0 = радиус подбирается автоматически по размеру комнаты.
@export_range(0.0, 3000.0, 1.0) var lamp_radius: float = 0.0
@export var lamp_shadows: bool = true
@export_range(1, 8, 1) var lamps_x: int = 2
@export_range(1, 8, 1) var lamps_y: int = 2
## Отступ ламп от краёв комнаты (0..0.5).
@export_range(0.05, 0.45, 0.01) var lamp_margin_x: float = 0.25
@export_range(0.05, 0.45, 0.01) var lamp_margin_y: float = 0.30
@export var lamp_flicker: bool = true
@export_range(0.0, 0.5, 0.005) var flicker_amount: float = 0.07

@export_group("Player lantern")
@export var player_lantern: bool = true
@export var lantern_color: Color = Color(0.82, 0.90, 1.0)
@export_range(0.0, 6.0, 0.01) var lantern_energy: float = 0.72
@export_range(0.0, 2000.0, 1.0) var lantern_radius: float = 320.0
@export var lantern_shadows: bool = true
## Персонажи отбрасывают тени от ламп.
@export var player_occluders: bool = true

@export_group("Post processing")
@export var enable_post_process: bool = true
@export_range(0.0, 2.0, 0.01) var bloom_strength: float = 0.50
@export_range(0.0, 1.0, 0.01) var bloom_threshold: float = 0.66
@export_range(0.0, 4.0, 0.01) var vignette_strength: float = 0.62
@export_range(0.0, 1.0, 0.01) var grain_strength: float = 0.012
@export_range(0.0, 2.0, 0.01) var saturation: float = 0.78
## Подкрашивает самые тёмные участки в холодный синий.
@export var shadow_tint: Color = Color(0.15, 0.23, 0.46)
@export_range(0.0, 1.0, 0.01) var shadow_lift: float = 0.20

@export_group("Atmosphere")
## Медленно падающий снег вокруг камеры.
@export var snow: bool = true
@export_range(0, 160, 1) var snow_amount: int = 70

@export_group("Nodes")
@export var walls_path: NodePath = ^"../Walls"

# 256 достаточно для мягкого радиального градиента, но заметно дешевле
# для заполнения экрана и теневых карт, чем 512.
const LIGHT_TEXTURE_SIZE := 256
const SHADOW_CULL_WALLS := 1
const SHADOW_CULL_CHARACTERS := 2

var _light_texture: GradientTexture2D
var _soft_dot: GradientTexture2D
var _lamps: Array[Dictionary] = []
var _snow_emitters: Array[Dictionary] = []
var _nodes: Array[Node] = []
var _ambient: CanvasModulate
var _post_layer: CanvasLayer
var _quality := "high"
var _occluders_enabled := true
var _bush_glow_step := 1
var _fx_accum := 0.0


func _ready() -> void:
	_light_texture = _make_light_texture(LIGHT_TEXTURE_SIZE)
	_soft_dot = _make_soft_dot(128)
	_quality = GameSettings.get_effective_quality()
	_apply_quality_settings()
	_build()
	get_tree().node_added.connect(_on_node_added)
	for player in get_tree().get_nodes_in_group("players"):
		_attach_to_player.call_deferred(player)
	if not GameSettings.quality_applied.is_connected(_on_quality_changed):
		GameSettings.quality_applied.connect(_on_quality_changed)


func _on_quality_changed(level: String) -> void:
	_quality = level
	_apply_quality_settings()
	_rebuild()


## Пресеты качества. Они переопределяют экспортированные настройки
## освещения, чтобы слабый ноутбук не тонул в тенях и пост-обработке.
func _apply_quality_settings() -> void:
	match _quality:
		"low":
			lamp_shadows = false
			lantern_shadows = false
			player_occluders = false
			enable_post_process = false
			snow = false
			lamp_flicker = false
			lamps_x = 1
			lamps_y = 1
			_occluders_enabled = false
			_bush_glow_step = 0
		"medium":
			lamp_shadows = false
			lantern_shadows = true
			player_occluders = true
			enable_post_process = true
			snow = true
			snow_amount = 35
			lamp_flicker = true
			lamps_x = 2
			lamps_y = 2
			_occluders_enabled = true
			_bush_glow_step = 2
		_:
			lamp_shadows = true
			lantern_shadows = true
			player_occluders = true
			enable_post_process = true
			snow = true
			snow_amount = 70
			lamp_flicker = true
			lamps_x = 2
			lamps_y = 2
			_occluders_enabled = true
			_bush_glow_step = 1


func _process(delta: float) -> void:
	# Мерцание ламп и пересчёт снега не нужно делать каждый кадр:
	# 12–15 обновлений в секунду выглядят так же, но экономят CPU.
	_fx_accum += delta
	if _fx_accum < 0.08:
		return
	_fx_accum = 0.0

	if lamp_flicker and not _lamps.is_empty():
		var t := Time.get_ticks_msec() / 1000.0
		for entry in _lamps:
			# Берём без строгой типизации: объект мог быть освобождён
			# (например, при пересборке освещения), и приведение типа
			# к Node падает ещё до проверки is_instance_valid().
			var light = entry.get("light")
			if not is_instance_valid(light):
				continue
			var phase: float = entry.phase
			var speed: float = entry.speed
			var f := sin(t * 6.3 * speed + phase) * 0.5 \
				+ sin(t * 11.7 * speed + phase * 1.7) * 0.3 \
				+ sin(t * 19.3 * speed + phase * 2.3) * 0.2
			light.energy = float(entry.base) * (1.0 + f * flicker_amount)
			var glow = entry.get("glow")
			if is_instance_valid(glow):
				glow.modulate.a = 0.10 + f * flicker_amount * 0.4

	# Держим снегопад на весь экран при любом зуме камеры.
	# Заодно выкидываем записи, чьи камера/частицы уже удалены:
	# у чужих игроков Camera2D освобождается, а снег мог успеть к ней прицепиться.
	if _snow_emitters.is_empty():
		return
	var alive_snow: Array[Dictionary] = []
	for entry in _snow_emitters:
		var particles = entry.get("particles")
		var camera = entry.get("camera")
		if not is_instance_valid(particles) or not is_instance_valid(camera):
			continue
		alive_snow.append(entry)
		var z := maxf(camera.zoom.x, 0.25)
		particles.emission_rect_extents = Vector2(760.0, 470.0) / z
	if alive_snow.size() != _snow_emitters.size():
		_snow_emitters = alive_snow


func _rebuild() -> void:
	_clear_build()
	if enabled and is_inside_tree():
		_build()


func _clear_build() -> void:
	_lamps.clear()
	_snow_emitters.clear()
	for node in _nodes:
		if is_instance_valid(node):
			node.queue_free()
	_nodes.clear()
	for player in get_tree().get_nodes_in_group("players"):
		for node_name in ["LanternLight", "BodyOccluder", "BackGlow"]:
			var attached := player.get_node_or_null(node_name)
			if attached != null:
				player.remove_child(attached)
				attached.queue_free()
		var camera := player.get_node_or_null("Camera2D")
		if camera != null:
			var snow_node := camera.get_node_or_null("Snow")
			if snow_node != null:
				camera.remove_child(snow_node)
				snow_node.queue_free()
	_ambient = null
	_post_layer = null


func _build() -> void:
	if not enabled:
		return
	_build_ambient()
	var walls := get_node_or_null(walls_path) as TileMapLayer
	if walls != null:
		_build_occluders(walls)
	_build_lamps()
	if player_lantern or player_occluders or snow:
		for player in get_tree().get_nodes_in_group("players"):
			_attach_to_player(player)
	if enable_post_process:
		_build_post_process()


# --------------------------------------------------------------------------
# Окружающий свет
# --------------------------------------------------------------------------
func _build_ambient() -> void:
	_ambient = CanvasModulate.new()
	_ambient.name = "Ambient"
	_ambient.color = ambient_color
	add_child(_ambient)
	_nodes.append(_ambient)

	var moon := DirectionalLight2D.new()
	moon.name = "Moonlight"
	moon.color = moon_color
	moon.energy = moon_energy
	moon.range_z_min = -2048
	moon.range_z_max = 2048
	moon.shadow_enabled = false
	add_child(moon)
	_nodes.append(moon)


# --------------------------------------------------------------------------
# Лампы
# --------------------------------------------------------------------------
func _build_lamps() -> void:
	var walls := get_node_or_null(walls_path) as TileMapLayer
	if walls == null or walls.tile_set == null:
		push_warning("WorldLighting: нет TileMapLayer по пути '%s', лампы пропущены." % walls_path)
		return
	var cells := walls.get_used_cells()
	if cells.is_empty():
		return

	var min_cell: Vector2i = cells[0]
	var max_cell: Vector2i = cells[0]
	for cell in cells:
		min_cell.x = mini(min_cell.x, cell.x)
		min_cell.y = mini(min_cell.y, cell.y)
		max_cell.x = maxi(max_cell.x, cell.x)
		max_cell.y = maxi(max_cell.y, cell.y)

	var cell_size := Vector2(walls.tile_set.tile_size) * walls.global_scale
	var top_left := walls.to_global(walls.map_to_local(min_cell)) - cell_size * 0.5
	var bottom_right := walls.to_global(walls.map_to_local(max_cell)) + cell_size * 0.5
	var room := Rect2(top_left, bottom_right - top_left)

	var radius := lamp_radius
	if radius <= 0.0:
		radius = clampf(minf(room.size.x, room.size.y) * 0.40, 450.0, 800.0)

	var count := 0
	for iy in range(lamps_y):
		for ix in range(lamps_x):
			var fx := 0.5 if lamps_x <= 1 else lerpf(lamp_margin_x, 1.0 - lamp_margin_x, float(ix) / float(lamps_x - 1))
			var fy := 0.5 if lamps_y <= 1 else lerpf(lamp_margin_y, 1.0 - lamp_margin_y, float(iy) / float(lamps_y - 1))
			var world_pos := _find_free_spot(walls, room.position + room.size * Vector2(fx, fy))
			_spawn_lamp(count, world_pos, radius)
			count += 1


func _spawn_lamp(index: int, world_pos: Vector2, radius: float) -> void:
	var light := PointLight2D.new()
	light.name = "Lamp%d" % index
	light.texture = _light_texture
	light.texture_scale = radius / (float(LIGHT_TEXTURE_SIZE) * 0.5)
	light.color = lamp_color
	light.energy = lamp_energy
	light.blend_mode = Light2D.BLEND_MODE_ADD
	light.shadow_enabled = lamp_shadows
	light.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
	light.shadow_filter = Light2D.SHADOW_FILTER_PCF5
	light.shadow_filter_smooth = 2.0
	light.shadow_item_cull_mask = SHADOW_CULL_CHARACTERS
	light.range_z_min = -2048
	light.range_z_max = 2048
	light.position = to_local(world_pos)
	add_child(light)
	_nodes.append(light)

	var glow := Sprite2D.new()
	glow.name = "Glow"
	glow.texture = _light_texture
	glow.material = _additive_material()
	glow.modulate = Color(lamp_color.r, lamp_color.g, lamp_color.b, 0.10)
	glow.scale = Vector2.ONE * (radius / (float(LIGHT_TEXTURE_SIZE) * 0.5)) * 0.9
	glow.z_index = -1
	light.add_child(glow)

	if lamp_flicker:
		_lamps.append({
			light = light,
			glow = glow,
			base = lamp_energy,
			phase = randf() * TAU,
			speed = randf_range(0.8, 1.2),
		})


## Ищет ближайший свободный центр клетки, чтобы лампа не оказалась внутри
## рисунка щупальца (иначе получаются странные световые конусы).
func _find_free_spot(walls: TileMapLayer, world_pos: Vector2) -> Vector2:
	var cell := walls.local_to_map(walls.to_local(world_pos))
	if _is_clear_cell(walls, cell, 1):
		return world_pos
	var best := cell
	var best_dist := 1 << 30
	for dy in range(-10, 11):
		for dx in range(-10, 11):
			var candidate := cell + Vector2i(dx, dy)
			if not _is_clear_cell(walls, candidate, 1):
				continue
			var dist := dx * dx + dy * dy
			if dist < best_dist:
				best_dist = dist
				best = candidate
	return walls.to_global(walls.map_to_local(best))


func _is_clear_cell(walls: TileMapLayer, cell: Vector2i, radius: int) -> bool:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if walls.get_cell_source_id(cell + Vector2i(dx, dy)) != -1:
				return false
	return true


# --------------------------------------------------------------------------
# Стены -> окклюдеры теней
# --------------------------------------------------------------------------
func _build_occluders(walls: TileMapLayer) -> void:
	if not _occluders_enabled:
		return
	for child in walls.get_children():
		if child is LightOccluder2D and str(child.name).begins_with("LightOccluder") and not child.is_queued_for_deletion():
			return

	var polygons := _tile_occluder_polygons(walls.tile_set)
	if polygons.is_empty():
		return

	var cells := walls.get_used_cells()
	for i in cells.size():
		var cell: Vector2i = cells[i]
		for polygon in polygons:
			var occluder := LightOccluder2D.new()
			occluder.name = "LightOccluder%d" % _nodes.size()
			occluder.occluder = polygon
			occluder.occluder_light_mask = SHADOW_CULL_WALLS
			occluder.position = walls.map_to_local(cell)
			walls.add_child(occluder)
			_nodes.append(occluder)
		if _bush_glow_step > 0 and i % _bush_glow_step == 0:
			_spawn_bush_glow(walls.to_global(walls.map_to_local(cell)))


## Строит окклюдеры по реальному силуэту тайла (по альфа-каналу), а не по
## прямоугольнику. Иначе фонарь игрока отбрасывает вокруг куста тёмный квадрат.
func _tile_occluder_polygons(tile_set: TileSet) -> Array[OccluderPolygon2D]:
	var result: Array[OccluderPolygon2D] = []
	if tile_set == null or tile_set.get_source_count() == 0:
		return result

	var source := tile_set.get_source(tile_set.get_source_id(0)) as TileSetAtlasSource
	if source == null or source.texture == null:
		return result

	var image := source.texture.get_image()
	if image == null:
		return result
	if image.is_compressed():
		image.decompress()

	var region := source.texture_region_size
	var bitmap := BitMap.new()
	bitmap.create_from_image_alpha(image, 0.35)
	var outlines := bitmap.opaque_to_polygons(Rect2i(Vector2i.ZERO, Vector2i(region)), 1.0)

	var offset := Vector2(region) * 0.5
	for outline in outlines:
		if outline.size() < 3:
			continue
		var local := PackedVector2Array()
		local.resize(outline.size())
		for i in outline.size():
			local[i] = outline[i] - offset
		if absf(_polygon_area(local)) < 80.0:
			continue
		var polygon := OccluderPolygon2D.new()
		polygon.closed = true
		polygon.polygon = local
		result.append(polygon)
	return result


func _polygon_area(points: PackedVector2Array) -> float:
	var area := 0.0
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		area += a.x * b.y - b.x * a.y
	return area * 0.5


## Лёгкий морозный ореол под кустом-щупальцем.
## Это аддитивный спрайт, а не настоящий свет, поэтому он почти ничего не стоит.
func _spawn_bush_glow(world_pos: Vector2) -> void:
	var glow := Sprite2D.new()
	glow.name = "BushGlow%d" % _nodes.size()
	glow.texture = _soft_dot
	glow.material = _additive_material()
	glow.z_index = -1
	glow.modulate = Color(0.55, 0.80, 1.0, 0.035)
	var s := randf_range(4.0, 6.5)
	glow.scale = Vector2(s, s)
	glow.position = world_pos
	add_child(glow)
	_nodes.append(glow)


# --------------------------------------------------------------------------
# Игроки
# --------------------------------------------------------------------------
func _on_node_added(node: Node) -> void:
	if node is Node2D and node.is_in_group("players"):
		_attach_to_player.call_deferred(node)


func _attach_to_player(player: Node2D) -> void:
	if not is_instance_valid(player):
		return
	if player_lantern and not player.has_node("LanternLight"):
		var light := PointLight2D.new()
		light.name = "LanternLight"
		light.texture = _light_texture
		# Сцена игрока отмасштабирована - компенсируем, чтобы радиус был в мировых пикселях.
		var node_scale := maxf(absf(player.global_scale.x), 0.001)
		light.texture_scale = lantern_radius / (float(LIGHT_TEXTURE_SIZE) * 0.5) / node_scale
		light.color = lantern_color
		light.energy = lantern_energy
		light.blend_mode = Light2D.BLEND_MODE_ADD
		# Тени рисует только свой фонарь: у чужих игроков они почти не видны,
		# зато каждый такой фонарь — отдельный проход по всем окклюдерам стен.
		light.shadow_enabled = lantern_shadows and player.is_multiplayer_authority()
		light.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
		light.shadow_filter = Light2D.SHADOW_FILTER_PCF5
		light.shadow_filter_smooth = 2.0
		# Фонарь затеняется только стенами: своё тело не должно его перекрывать.
		light.shadow_item_cull_mask = SHADOW_CULL_WALLS
		light.range_z_min = -2048
		light.range_z_max = 2048
		player.add_child(light)

	if snow and player.is_multiplayer_authority():
		# Снег нужен только вокруг своей камеры. У чужих игроков Camera2D
		# удаляется в player.gd, и привязывать к ней частицы нельзя.
		var camera := player.get_node_or_null("Camera2D") as Camera2D
		if camera != null and not camera.is_queued_for_deletion() and not camera.has_node("Snow"):
			_spawn_snow(camera, player)

	if player_lantern and not player.has_node("BackGlow"):
		# Мягкий холодный ореол, чтобы силуэт читался на фоне земли.
		var halo := Sprite2D.new()
		halo.name = "BackGlow"
		halo.texture = _soft_dot
		halo.material = _additive_material()
		halo.z_index = -1
		halo.modulate = Color(0.55, 0.78, 1.0, 0.10)
		var halo_scale := maxf(absf(player.global_scale.x), 0.001)
		halo.scale = Vector2.ONE * (110.0 / 64.0 / halo_scale)
		player.add_child(halo)

	if player_occluders and not player.has_node("BodyOccluder"):
		var polygon := OccluderPolygon2D.new()
		polygon.closed = true
		polygon.polygon = PackedVector2Array([
			Vector2(-12.0, -18.0),
			Vector2(6.0, -19.0),
			Vector2(15.0, -10.0),
			Vector2(17.0, 5.0),
			Vector2(9.0, 17.0),
			Vector2(-8.0, 17.0),
			Vector2(-16.0, 7.0),
			Vector2(-16.0, -8.0),
		])
		var occluder := LightOccluder2D.new()
		occluder.name = "BodyOccluder"
		occluder.occluder = polygon
		occluder.occluder_light_mask = SHADOW_CULL_CHARACTERS
		player.add_child(occluder)


func _spawn_snow(camera: Camera2D, player: Node2D) -> void:
	if snow_amount <= 0:
		return
	var particles := CPUParticles2D.new()
	particles.name = "Snow"
	particles.texture = _make_soft_dot(64)
	particles.amount = snow_amount
	particles.lifetime = 18.0
	particles.preprocess = 18.0
	particles.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	particles.emission_rect_extents = Vector2(1000.0, 600.0)
	particles.direction = Vector2(0.0, 1.0)
	particles.spread = 25.0
	particles.gravity = Vector2(3.0, 10.0)
	particles.initial_velocity_min = 5.0
	particles.initial_velocity_max = 16.0
	particles.scale_amount_min = 0.06
	particles.scale_amount_max = 0.15
	particles.color = Color(0.90, 0.95, 1.0, 0.60)
	particles.material = _additive_material()
	particles.z_index = 4
	# Сцена игрока отмасштабирована - компенсируем, чтобы снежинки не разрастались.
	var node_scale := maxf(absf(player.global_scale.x), 0.001)
	particles.scale = Vector2.ONE / node_scale
	camera.add_child(particles)
	_snow_emitters.append({particles = particles, camera = camera})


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


# --------------------------------------------------------------------------
# Пост-обработка
# --------------------------------------------------------------------------
func _build_post_process() -> void:
	if not enable_post_process:
		return
	var shader := load("res://shaders/post_process.gdshader") as Shader
	if shader == null:
		push_warning("WorldLighting: не найден post_process.gdshader, пост-обработка пропущена.")
		return

	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("bloom_strength", bloom_strength)
	material.set_shader_parameter("bloom_threshold", bloom_threshold)
	material.set_shader_parameter("vignette_strength", vignette_strength)
	material.set_shader_parameter("grain_strength", grain_strength)
	material.set_shader_parameter("saturation", saturation)
	material.set_shader_parameter("shadow_lift", shadow_lift)
	material.set_shader_parameter("shadow_tint", Vector3(shadow_tint.r, shadow_tint.g, shadow_tint.b))
	# На среднем качестве bloom дешевле: 4 выборки вместо 8.
	var high := _quality == "high"
	material.set_shader_parameter("bloom_taps", 8 if high else 4)
	material.set_shader_parameter("aberration", 0.30 if high else 0.15)

	_post_layer = CanvasLayer.new()
	_post_layer.name = "PostProcess"
	_post_layer.layer = 50
	add_child(_post_layer)
	_nodes.append(_post_layer)

	var copy := BackBufferCopy.new()
	copy.name = "BackBufferCopy"
	copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	_post_layer.add_child(copy)

	var rect := ColorRect.new()
	rect.name = "Screen"
	rect.material = material
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_post_layer.add_child(rect)


# --------------------------------------------------------------------------
# Хелперы
# --------------------------------------------------------------------------
## Текстура света: белый центр, плавно уходящий в полную прозрачность.
## Важно: альфа должна доходить до нуля, иначе PointLight2D рисует квадрат.
func _make_light_texture(size: int) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.10, 0.35, 0.62, 0.85, 1.0])
	gradient.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 1.0, 1.0, 0.80),
		Color(1.0, 1.0, 1.0, 0.42),
		Color(1.0, 1.0, 1.0, 0.12),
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


func _additive_material() -> CanvasItemMaterial:
	var material := CanvasItemMaterial.new()
	material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	return material

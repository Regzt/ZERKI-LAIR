extends Node2D
## Заменяет тайлмап пола на заранее нарисованные картинки-чанки.
##
## Godot на слабых телефонах при каждом движении камеры пересобирает все
## видимые тайлы (у нас карта ~71 000 клеток) — это давало 3 FPS. Готовые
## текстуры двигаются вместе с камерой почти бесплатно, а сами чанки
## создаются только вокруг игрока и удаляются, когда уходят далеко.

const CHUNK_PX := 512        ## Размер одного чанка в пикселях.
const CACHE_LIMIT := 32      ## Сколько чанков держать в памяти (32 МБ).
const PREFETCH := 1          ## На сколько чанков вперёд готовить пол.
const BAKES_PER_FRAME := 1   ## Сколько чанков печь за кадр (без рывков).
const REFRESH_TIME := 0.15   ## Как часто пересчитывать нужные чанки.

var _layer: TileMapLayer
var _tile := 32
var _cells_per := 1
var _chunks: Dictionary = {}
var _source_images: Dictionary = {}
var _tile_images: Dictionary = {}
var _queue: Array[Vector2i] = []
var _queued: Dictionary = {}
var _timer := 0.0
# --- Отладка (видна в оверлее производительности) ---
var _bakes_window := 0
var _bakes_per_sec := 0
var _debug_timer := 0.0


func debug_stats() -> String:
	return "чанки %d | очередь %d | печ/с %d" % [_chunks.size(), _queue.size(), _bakes_per_sec]


## Вызывать после add_child, когда узел уже в дереве.
func setup(layer: TileMapLayer) -> void:
	_layer = layer
	if _layer == null or _layer.tile_set == null:
		queue_free()
		return
	add_to_group("floor_streamer")
	_tile = maxi(1, int(_layer.tile_set.tile_size.x))
	_cells_per = maxi(1, CHUNK_PX / _tile)
	# Копируем трансформацию слоя, чтобы координаты клеток совпадали.
	global_transform = _layer.global_transform
	z_index = _layer.z_index
	_update_needed()
	# Пол под точкой спавна печём сразу, остальные чанки — по одному за кадр,
	# чтобы вход в мир не подвисал на телефоне.
	if not _queue.is_empty():
		var key: Vector2i = _queue.pop_front()
		_queued.erase(key)
		_make_chunk(key)


func _process(_delta: float) -> void:
	if _layer == null:
		return
	_debug_timer += _delta
	if _debug_timer >= 1.0:
		_debug_timer = 0.0
		_bakes_per_sec = _bakes_window
		_bakes_window = 0
	_timer += _delta
	if _timer >= REFRESH_TIME:
		_timer = 0.0
		_update_needed()

	if _queue.is_empty():
		return
	# Один чанк за кадр: так подгрузка пола не даёт заметных рывков.
	var budget := BAKES_PER_FRAME
	while budget > 0 and not _queue.is_empty():
		var key: Vector2i = _queue.pop_front()
		_queued.erase(key)
		if not _chunks.has(key):
			_make_chunk(key)
		budget -= 1


func _update_needed() -> void:
	var view := _visible_world_rect()
	var pad := float(PREFETCH * CHUNK_PX)
	view = view.grow(pad)

	var first := _world_to_chunk(view.position)
	var last := _world_to_chunk(view.position + view.size)

	var needed: Dictionary = {}
	for cy in range(first.y, last.y + 1):
		for cx in range(first.x, last.x + 1):
			needed[Vector2i(cx, cy)] = true

	# Удаляем чанки, которые далеко ушли за экран.
	var dead: Array = []
	for key in _chunks.keys():
		if not needed.has(key):
			dead.append(key)
	for key in dead:
		var spr: Node = _chunks[key]
		_chunks.erase(key)
		if is_instance_valid(spr):
			spr.queue_free()

	# Ставим в очередь недостающие чанки, ближние к центру — первыми.
	var center := (first + last) / 2
	var missing: Array = []
	for key in needed.keys():
		if _chunks.has(key) or _queued.has(key):
			continue
		missing.append(key)
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - center).length_squared() < (b - center).length_squared()
	)
	for key in missing:
		_queue.append(key)
		_queued[key] = true

	# Страховка от разбухания памяти.
	while _chunks.size() > CACHE_LIMIT:
		var oldest = _chunks.keys()[0]
		var spr: Node = _chunks[oldest]
		_chunks.erase(oldest)
		if is_instance_valid(spr):
			spr.queue_free()


func _visible_world_rect() -> Rect2:
	var inv := get_viewport().get_canvas_transform().affine_inverse()
	var vp := get_viewport().get_visible_rect()
	var top_left := inv * vp.position
	var bottom_right := inv * (vp.position + vp.size)
	var world := Rect2(top_left, bottom_right - top_left).abs()
	# Переводим в локальные координаты слоя.
	var local_inv := global_transform.affine_inverse()
	var a := local_inv * world.position
	var b := local_inv * (world.position + world.size)
	return Rect2(a, b - a).abs()


func _world_to_chunk(pos: Vector2) -> Vector2i:
	var cell := Vector2i(floori(pos.x / float(_tile)), floori(pos.y / float(_tile)))
	return Vector2i(floori(float(cell.x) / float(_cells_per)), floori(float(cell.y) / float(_cells_per)))


func _make_chunk(key: Vector2i) -> void:
	_bakes_window += 1
	var img := Image.create_empty(CHUNK_PX, CHUNK_PX, false, Image.FORMAT_RGBA8)
	var start := key * _cells_per
	for cy in _cells_per:
		for cx in _cells_per:
			var cell := start + Vector2i(cx, cy)
			var source_id := _layer.get_cell_source_id(cell)
			if source_id == -1:
				continue
			var source := _layer.tile_set.get_source(source_id) as TileSetAtlasSource
			if source == null:
				continue
			var tile_img := _tile_image(source_id, source, _layer.get_cell_atlas_coords(cell))
			if tile_img == null:
				continue
			img.blit_rect(tile_img, Rect2i(Vector2i.ZERO, tile_img.get_size()), Vector2i(cx * _tile, cy * _tile))

	var texture := ImageTexture.create_from_image(img)
	var sprite := Sprite2D.new()
	sprite.name = "Chunk_%d_%d" % [key.x, key.y]
	sprite.centered = false
	sprite.texture = texture
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.position = Vector2(key * CHUNK_PX)
	sprite.z_index = _layer.z_index
	add_child(sprite)
	_chunks[key] = sprite


## Тайл в атласе может быть больше клетки (у пола текстура 256x128, а клетка
## 32x32). TileMapLayer растягивает его в клетку, и мы обязаны сделать так же,
## иначе каждый тайл размазывается на 8x4 соседних клетки — и пол врёт,
## и запекание тормозит в десятки раз.
func _tile_image(source_id: int, source: TileSetAtlasSource, atlas: Vector2i) -> Image:
	var key := Vector3i(source_id, atlas.x, atlas.y)
	if _tile_images.has(key):
		return _tile_images[key]
	var atlas_image := _source_image(source_id, source)
	if atlas_image == null:
		return null
	var region := source.get_tile_texture_region(atlas)
	if region.size.x <= 0 or region.size.y <= 0:
		return null
	var tile_img := atlas_image.get_region(region)
	if tile_img == null:
		return null
	if tile_img.get_width() != _tile or tile_img.get_height() != _tile:
		tile_img.resize(_tile, _tile, Image.INTERPOLATE_NEAREST)
	_tile_images[key] = tile_img
	return tile_img


func _source_image(source_id: int, source: TileSetAtlasSource) -> Image:
	if _source_images.has(source_id):
		return _source_images[source_id]
	if source.texture == null:
		return null
	var img := source.texture.get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	_source_images[source_id] = img
	return img

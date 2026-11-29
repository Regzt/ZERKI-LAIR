extends RefCounted

## Утилиты для спрайтов персонажа.

# Если текстура — горизонтальный спрайт-лист (например, 320x64 = 5 кадров),
# возвращает AtlasTexture только с первым кадром. Иначе возвращает текстуру как есть.
static func first_frame(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null

	var frame_size: int = tex.get_height()
	if frame_size <= 0:
		return tex

	var frame_count: int = maxi(1, int(tex.get_width() / frame_size))
	if frame_count <= 1:
		return tex

	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(0, 0, frame_size, frame_size)
	# Чтобы при увеличении не подмешивались соседние кадры листа.
	atlas.filter_clip = true
	return atlas

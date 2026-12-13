extends Node2D

const WORLD := preload("res://scenes/World.tscn")

var player: Node2D
var pool: Node2D
var strip: Sprite2D
var cam: Camera2D
var world: Node2D

const KEYS := [-586.0, -500.0]
const POSITIONS := [Vector2(-546, -560), Vector2(-546, -470), Vector2(-430, -570)]

func _ready() -> void:
	world = WORLD.instantiate()
	add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame
	player = get_tree().get_first_node_in_group("players")
	player.set_physics_process(false)
	player.set_process(false)
	pool = world.get_node("BirthPool")
	strip = pool.get_node("PoolTop")
	cam = player.get_node("Camera2D")
	cam.position_smoothing_enabled = false
	cam.make_current()
	pool.set_process(false)
	pool.set_physics_process(false)
	for c in player.get_node("CharacterSprite").get_children():
		if c is Sprite2D:
			c.material = null

	# Переносим оверлей в мир, чтобы он сортировался с игроком.
	strip.reparent(world, true)
	print("reparented, global_pos=", strip.global_position, " scale=", strip.global_scale)

	for key in KEYS:
		_set_key(key)
		for pos in POSITIONS:
			player.global_position = pos
			for i in 8:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			img.save_png("C:/Users/user/AppData/Local/Temp/opencode/rp_%d_%d.png" % [int(key), int(pos.y)])
			print("rp key=", key, " pos=", pos, " strip_y=", strip.global_position.y)
	get_tree().quit()


func _set_key(key: float) -> void:
	var delta: float = key - strip.global_position.y
	strip.position.y += delta
	strip.offset.y -= delta / 8.0

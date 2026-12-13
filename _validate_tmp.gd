extends SceneTree

func _initialize() -> void:
	await process_frame
	var world = load("res://scenes/World.tscn").instantiate()
	root.add_child(world)
	for i in range(5):
		await process_frame

	var player = get_first_node_in_group("local_player")
	print("player: ", player, " pos=", player.global_position if player else "null")
	if player:
		print("is_alive=", player.is_alive(), " cooldown=", player.get_cooldown_ratio())

	# Выстрел.
	world.request_fire(player.global_position, Vector2.RIGHT)
	await process_frame
	var rockets := 0
	for c in world.get_children():
		if c.get_script() == load("res://scenes/rocket.gd"):
			rockets += 1
	print("rockets spawned: ", rockets)

	# Ждём полёт и взрыв.
	for i in range(240):
		await process_frame

	var rockets_after := 0
	for c in world.get_children():
		if c.get_script() == load("res://scenes/rocket.gd"):
			rockets_after += 1
	print("rockets after flight: ", rockets_after)

	# Смерть и возрождение.
	world.kill_player(1, 0)
	for i in range(30):
		await process_frame
	print("after kill: alive=", player.is_alive(), " dead_flag=", player.get("is_dead"))

	world.request_revive()
	for i in range(30):
		await process_frame
	print("after revive: alive=", player.is_alive(), " dead_flag=", player.get("is_dead"))

	quit()

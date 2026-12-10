extends Node

var machine: Node = null

func _ready() -> void:
	var layer := CanvasLayer.new()
	layer.name = "CanvasLayer"
	add_child(layer)
	var ui := Control.new()
	ui.name = "UIRoot"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(ui)

	machine = load("res://scenes/slot_machine.gd").new()
	machine.name = "SlotMachine"
	add_child(machine)

	var player := Node2D.new()
	player.name = "FakePlayer"
	player.add_to_group("local_player")
	player.position = machine.position
	add_child(player)

	await get_tree().create_timer(0.4).timeout
	machine._open_ui()
	for s in 2:
		machine._do_spin()
		var guard := 0
		while machine._spinning and guard < 2000:
			guard += 1
			await get_tree().process_frame
		var ok := true
		for i in 3:
			var strip = machine._strips[i]
			var cell := roundi(-strip.position.y / machine.REEL_ITEM_H)
			var shown: String = machine.REEL_SYMBOLS[cell % machine.REEL_SYMBOLS.size()]
			if shown != machine._machine_reels[i].text:
				ok = false
		print("SPIN %d aligned=%s coins=%d cabinet=%s" % [s + 1, str(ok), GameState.get_coins(), str(machine._cabinet_sprite.texture != null)])
	get_tree().quit()

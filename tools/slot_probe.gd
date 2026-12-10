extends Node

## Проверка слот-машины в headless: два прокрута, сверка остановки
## барабанов с фактически выпавшими символами и звукового/UI-состояния.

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
		var before := GameState.get_coins()
		machine._do_spin()
		var guard := 0
		while machine._spinning and guard < 2000:
			guard += 1
			await get_tree().process_frame
		var shown: Array[String] = []
		var snapped := true
		for i in 3:
			var strip: Control = machine._strips[i]
			var cells: PackedStringArray = machine._strip_cells[i]
			var center: float = machine.REEL_CENTER_OFFSET
			var cur: float = (center - strip.position.y) / machine.REEL_CELL_H
			if absf(cur - roundf(cur)) > 0.02:
				snapped = false
			var cell := roundi(cur) % cells.size()
			shown.append(str(cells[cell]))
		var label: String = machine._result_label.text
		var triple := shown[0] == shown[1] and shown[1] == shown[2]
		var win_ok := (label != "") == triple
		var gained := GameState.get_coins() - before
		print("SPIN %d symbols=%s snapped=%s triple=%s label=%s win_ok=%s gained=%d cabinet=%s sfx=%s" % [
			s + 1,
			"".join(shown),
			str(snapped),
			str(triple),
			label,
			str(win_ok),
			gained,
			str(machine._cabinet_sprite.texture != null),
			str(machine._sfx_reels.size()),
		])
	get_tree().quit()

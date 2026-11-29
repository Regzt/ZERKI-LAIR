extends CanvasLayer

func _ready() -> void:
	var input_node = $UIRoot/Chatroot/ChatInput
	if input_node:
		input_node.text_submitted.connect(_on_chat_submitted)
		input_node.focus_entered.connect(_on_chat_focus_entered)
		input_node.focus_exited.connect(_on_chat_focus_exited)
		
	var exit_btn = get_tree().current_scene.find_child("ExitButton", true, false)
	if exit_btn:
		exit_btn.pressed.connect(_on_exit_pressed)

# ЧАТ 
func _on_chat_focus_entered() -> void:
	var players = get_tree().get_nodes_in_group("local_player")
	if players.size() > 0: players[0].network_show_bubble.rpc("", true)

func _on_chat_focus_exited() -> void:
	var players = get_tree().get_nodes_in_group("local_player")
	if players.size() > 0:
		var bubble = players[0].find_child("ChatBubble", true, false)
		if bubble and bubble.label.text == "...": bubble.panel.hide()

func _on_chat_submitted(new_text: String) -> void:
	var text = new_text.strip_edges()
	if text == "": return
	receive_message.rpc(GameState.nickname, text)
	var players = get_tree().get_nodes_in_group("local_player")
	if players.size() > 0: players[0].network_show_bubble.rpc(text, false)
	$UIRoot/Chatroot/ChatInput.text = ""
	$UIRoot/Chatroot/ChatInput.release_focus()

@rpc("any_peer", "call_local", "reliable")
func receive_message(sender_name: String, text: String) -> void:
	$UIRoot/Chatroot/ChatLog.append_text("[" + sender_name + "]: " + text + "\n")

# ВЫХОД ИЗ МИРА 
func _on_exit_pressed() -> void:
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

# ==========================================
# КРЕСТИКИ-НОЛИКИ
# ==========================================
var xo_board = PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0]) 
var xo_p1_id: int = -1 
var xo_p2_id: int = -1 
var xo_turn: int = 1 
var xo_active: bool = false
var current_inviter_id: int = -1

# ПРИГЛАШЕНИЕ 
@rpc("any_peer", "reliable")
func receive_invite(inviter_id: int, inviter_name: String) -> void:
	
	# --- ПРОВЕРКА: ЕСЛИ МЫ УЖЕ ИГРАЕМ, АВТОМАТИЧЕСКИ ОТКАЗЫВАЕМ ---
	if xo_active:
		# Отправляем отправителю сообщение, что мы заняты
		rpc_id(inviter_id, "invite_busy_reply")
		return
		
	current_inviter_id = inviter_id
	
	var popup = $UIRoot/InvitePopup
	if popup:
		popup.visible = true
		popup.get_node("VBoxContainer/Label").text = inviter_name + " приглашает вас в XO!"
		
		# СООБЩЕНИЕ В ЧАТ О ПРИГЛАШЕНИИ
		$UIRoot/Chatroot/ChatLog.append_text("[Система]: " + inviter_name + " приглашает вас в XO! 🎮\n")
		
		var accept_btn = popup.get_node("VBoxContainer/HBoxContainer/AcceptBtn")
		var decline_btn = popup.get_node("VBoxContainer/HBoxContainer/DeclineBtn")
		
		if accept_btn.pressed.is_connected(_on_invite_accept): accept_btn.pressed.disconnect(_on_invite_accept)
		if decline_btn.pressed.is_connected(_on_invite_decline): decline_btn.pressed.disconnect(_on_invite_decline)
		
		accept_btn.pressed.connect(_on_invite_accept.bind(inviter_id))
		decline_btn.pressed.connect(_on_invite_decline.bind(inviter_id))

func _on_invite_accept(inviter_id: int) -> void:
	$UIRoot/InvitePopup.visible = false
	var my_id = multiplayer.get_unique_id()
	
	if multiplayer.is_server():
		server_start_xo(inviter_id, my_id)
	else:
		rpc_id(1, "server_start_xo", inviter_id, my_id)

func _on_invite_decline(inviter_id: int) -> void:
	$UIRoot/InvitePopup.visible = false
	if multiplayer.is_server():
		server_decline_xo(inviter_id)
	else:
		rpc_id(1, "server_decline_xo", inviter_id)

@rpc("any_peer", "reliable")
func invite_declined() -> void:
	$UIRoot/Chatroot/ChatLog.append_text("[Система]: Игрок отказался играть с вами. 😢\n")

# --- СЕРВЕРНЫЕ КОМАНДЫ ---
@rpc("any_peer", "reliable")
func server_decline_xo(inviter_id: int) -> void:
	if multiplayer.is_server():
		rpc_id(inviter_id, "invite_declined")

@rpc("any_peer", "reliable")
func server_start_xo(p1_id: int, p2_id: int) -> void:
	if not multiplayer.is_server(): return
	xo_p1_id = p1_id
	xo_p2_id = p2_id
	xo_board = PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
	xo_turn = 1
	xo_active = true
	start_xo_client.rpc(p1_id, p2_id)

# ОТКРЫТИЕ ЭКРАНА 
@rpc("any_peer", "call_local", "reliable")
func start_xo_client(p1_id: int, p2_id: int) -> void:
	var my_id = multiplayer.get_unique_id()
	var is_playing = (my_id == p1_id or my_id == p2_id)
	var is_server = multiplayer.is_server()
	
	# Если мы просто зритель (не играем и не сервер), мы вообще игнорируем эту игру
	if not is_playing and not is_server:
		return
		
	# Сервер и игроки запоминают данные игры
	xo_p1_id = p1_id
	xo_p2_id = p2_id
	xo_turn = 1
	xo_active = true
	xo_board = PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
	
	# Если мы не играем (то есть мы сервер, но зритель), панель не открываем
	if not is_playing:
		return
		
	var panel = get_node_or_null("UIRoot/XO_GamePanel")
	if not panel: return
	
	panel.visible = true
	update_board_ui()
		
	var grid = panel.find_child("BoardGrid", true, false)
	if grid:
		var buttons = []
		for child in grid.get_children():
			if child is Button:
				buttons.append(child)
				
		if buttons.size() >= 9:
			for i in range(9):
				var btn = buttons[i]
				btn.disabled = false
				for connection in btn.pressed.get_connections():
					btn.pressed.disconnect(connection.callable)
				btn.pressed.connect(_on_cell_pressed.bind(i))
	
	var close_btn = panel.find_child("CloseGameBtn", true, false)
	if close_btn:
		for connection in close_btn.pressed.get_connections():
			close_btn.pressed.disconnect(connection.callable)
		close_btn.pressed.connect(_on_close_xo)
# КЛИК ПО КЛЕТКЕ 
func _on_cell_pressed(index: int) -> void:
	var my_id = multiplayer.get_unique_id()
	
	if (xo_turn == 1 and my_id != xo_p1_id) or (xo_turn == 2 and my_id != xo_p2_id):
		return
	if xo_board[index] != 0:
		return
		
	if multiplayer.is_server():
		server_make_move(index)
	else:
		rpc_id(1, "server_make_move", index)

@rpc("any_peer", "call_local", "reliable") 
func server_make_move(index: int) -> void:
	if not multiplayer.is_server(): return
	
	xo_board[index] = xo_turn
	xo_turn = 2 if xo_turn == 1 else 1
	
	sync_board.rpc(xo_board, xo_turn)
	check_win()

@rpc("any_peer", "call_local", "reliable")
func sync_board(new_board: PackedInt32Array, next_turn: int) -> void:
	if not xo_active: return # Зрители игнорируют обновление
	
	xo_board = new_board
	xo_turn = next_turn
	update_board_ui()
# ОБНОВЛЕНИЕ UI 
func update_board_ui() -> void:
	var panel = get_node_or_null("UIRoot/XO_GamePanel")
	if not panel: return
	
	var grid = panel.find_child("BoardGrid", true, false)
	if not grid: return
	
	var buttons = []
	for child in grid.get_children():
		if child is Button:
			buttons.append(child)
			
	if buttons.size() >= 9:
		for i in range(9):
			if xo_board[i] == 1: 
				buttons[i].text = "X"
			elif xo_board[i] == 2: 
				buttons[i].text = "O"
			else: 
				buttons[i].text = ""
	
	var my_id = multiplayer.get_unique_id()
	var turn_label = panel.find_child("TurnLabel", true, false)
	if turn_label:
		if (xo_turn == 1 and my_id == xo_p1_id) or (xo_turn == 2 and my_id == xo_p2_id):
			turn_label.text = "Ваш ход!"
		else:
			turn_label.text = "Ход противника..."

# ПОБЕДА 
func check_win() -> void:
	var b = xo_board
	var win = 0
	if b[0] == b[1] and b[1] == b[2] and b[0] != 0: win = b[0]
	elif b[3] == b[4] and b[4] == b[5] and b[3] != 0: win = b[3]
	elif b[6] == b[7] and b[7] == b[8] and b[6] != 0: win = b[6]
	elif b[0] == b[3] and b[3] == b[6] and b[0] != 0: win = b[0]
	elif b[1] == b[4] and b[4] == b[7] and b[1] != 0: win = b[1]
	elif b[2] == b[5] and b[5] == b[8] and b[2] != 0: win = b[2]
	elif b[0] == b[4] and b[4] == b[8] and b[0] != 0: win = b[0]
	elif b[2] == b[4] and b[4] == b[6] and b[2] != 0: win = b[2]
	
	var draw = true
	for i in b:
		if i == 0: draw = false
	
	if win != 0: end_game.rpc(win)
	elif draw: end_game.rpc(0)

@rpc("any_peer", "call_local", "reliable")
func end_game(winner: int) -> void:
	if not xo_active: return # Зрители игнорируют
	xo_active = false
	
	var my_id = multiplayer.get_unique_id()
	var turn_label = $UIRoot/XO_GamePanel/VBoxContainer/TurnLabel
	
	if winner == 0: 
		turn_label.text = "Ничья! 🤝"
		$UIRoot/Chatroot/ChatLog.append_text("[Система]: Ничья\n")
	elif (winner == 1 and my_id == xo_p1_id) or (winner == 2 and my_id == xo_p2_id): 
		turn_label.text = "Вы победили! 🎉"
		$UIRoot/Chatroot/ChatLog.append_text("[Система]: Вы победили!\n")
	else: 
		turn_label.text = "Вы проиграли... 💀"
		$UIRoot/Chatroot/ChatLog.append_text("[Система]: Вы проиграли\n")
		
	await get_tree().create_timer(3.0).timeout
	$UIRoot/XO_GamePanel.visible = false
# ВЫХОД ИЗ ИГРЫ
func _on_close_xo() -> void:
	if multiplayer.is_server():
		cancel_xo_client.rpc()
	else:
		rpc_id(1, "server_cancel_xo")

@rpc("any_peer", "reliable")
func server_cancel_xo() -> void:
	if multiplayer.is_server():
		cancel_xo_client.rpc()

@rpc("any_peer", "call_local", "reliable")
func cancel_xo_client() -> void:
	if not xo_active: return # Зрители игнорируют
	
	xo_active = false
	$UIRoot/XO_GamePanel.visible = false
	$UIRoot/Chatroot/ChatLog.append_text("[Система]: Игра завершена\n")
# Вызывается, когда сервер сообщает, что кто-то отключился
func on_player_disconnected(id: int) -> void:
	# 1. Проверяем окно приглашения (если отключился тот, кто приглашал)
	if id == current_inviter_id and $UIRoot/InvitePopup.visible:
		$UIRoot/InvitePopup.visible = false
		$UIRoot/Chatroot/ChatLog.append_text("[Система]: Игрок, отправивший приглашение, отключился. 😢\n")
		current_inviter_id = -1

	# 2. Проверяем игру в XO (если отключился один из игроков в сессии)
	if xo_active and (id == xo_p1_id or id == xo_p2_id):
		xo_active = false
		$UIRoot/XO_GamePanel.visible = false
		$UIRoot/Chatroot/ChatLog.append_text("[Система]: Противник отключился. Игра в крестики-нолики завершена. 🏳️\n")
		xo_p1_id = -1
		xo_p2_id = -1

func _process(_delta: float) -> void:
	var my_player = get_tree().get_first_node_in_group("local_player")
	if not my_player: return
	var max_dist = 400.0 # Максимальное расстояние (можешь изменить по вкусу)
	
	# 1. Проверяем, не убежал ли тот, кто нас пригласил
	var popup = $UIRoot/InvitePopup
	if popup.visible and current_inviter_id != -1:
		var inviter = get_tree().current_scene.get_node_or_null(str(current_inviter_id))
		if inviter:
			var dist = my_player.global_position.distance_to(inviter.global_position)
			if dist > max_dist:
				popup.visible = false
				current_inviter_id = -1
				$UIRoot/Chatroot/ChatLog.append_text("[Система]: Приглашение отменено, так как игрок ушел слишком далеко.\n")
		else:
			# Если игрок вообще исчез
			popup.visible = false
			current_inviter_id = -1
			
	# 2. Проверяем, не разошлись ли игроки во время партии в XO
	if xo_active:
		var p1 = get_tree().current_scene.get_node_or_null(str(xo_p1_id))
		var p2 = get_tree().current_scene.get_node_or_null(str(xo_p2_id))
		if p1 and p2:
			var dist_game = p1.global_position.distance_to(p2.global_position)
			if dist_game > max_dist:
				# Если мы сервер, отменяем игру для всех
				if multiplayer.is_server():
					cancel_xo_client.rpc()
				else:
					rpc_id(1, "server_cancel_xo")
		elif not p1 or not p2:
			# Если один из игроков исчез, тоже закрываем
			if multiplayer.is_server():
				cancel_xo_client.rpc()
			else:
				rpc_id(1, "server_cancel_xo")
# Вызывается, если мы попытались пригласить игрока, который уже играет
@rpc("any_peer", "reliable")

func invite_busy_reply() -> void:
	$UIRoot/Chatroot/ChatLog.append_text("[Система]: Игрок занят другой игрой и не может принять приглашение. ⛔\n")

# ==========================================
# ПОДАРКИ
# ==========================================
const GIFT_NAMES := {
	"flower": "Цветок",
	"heart": "Сердечко",
	"star": "Звёздочка",
	"gingerbread": "Пряник",
}

## Локальный запрос на подарок: клиент отправляет его серверу,
## сервер рассылает всем уже готовое событие.
func request_gift(target_id: int, gift_id: String) -> void:
	if not GIFT_NAMES.has(gift_id):
		return
	if not multiplayer.has_multiplayer_peer():
		# Одиночная игра: сеть не нужна, показываем подарок сразу.
		_deliver_gift(multiplayer.get_unique_id(), target_id, gift_id)
	elif multiplayer.is_server():
		server_gift(target_id, gift_id)
	else:
		rpc_id(1, "server_gift", target_id, gift_id)

@rpc("any_peer", "call_local", "reliable")
func server_gift(target_id: int, gift_id: String) -> void:
	if not multiplayer.is_server():
		return
	if not GIFT_NAMES.has(gift_id):
		return

	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = multiplayer.get_unique_id()
	var world: Node = get_parent()
	if world == null:
		return
	var sender = world.get_node_or_null(str(sender_id))
	var target = world.get_node_or_null(str(target_id))
	if sender == null or target == null:
		return

	var sender_nick := str(sender.my_nick)
	if sender_nick.is_empty():
		sender_nick = str(sender_id)
	var target_nick := str(target.my_nick)
	if target_nick.is_empty():
		target_nick = str(target_id)

	# Остальным игрокам, а себе применяем напрямую (call_local не нужен).
	gift_received.rpc(sender_nick, target_nick, target_id, gift_id)
	_apply_gift(sender_nick, target_nick, target_id, gift_id)

## Готовит ники отправителя и получателя и передаёт событие всем.
func _deliver_gift(sender_id: int, target_id: int, gift_id: String) -> void:
	var world: Node = get_parent()
	if world == null:
		return
	var sender = world.get_node_or_null(str(sender_id))
	var target = world.get_node_or_null(str(target_id))
	if sender == null or target == null:
		return

	var sender_nick := str(sender.my_nick)
	if sender_nick.is_empty():
		sender_nick = str(sender_id)
	var target_nick := str(target.my_nick)
	if target_nick.is_empty():
		target_nick = str(target_id)

	_apply_gift(sender_nick, target_nick, target_id, gift_id)

@rpc("any_peer", "reliable")
func gift_received(sender_nick: String, target_nick: String, target_id: int, gift_id: String) -> void:
	_apply_gift(sender_nick, target_nick, target_id, gift_id)

## Показывает подарок над головой получателя и пишет строку в чат.
func _apply_gift(sender_nick: String, target_nick: String, target_id: int, gift_id: String) -> void:
	var item_name: String = GIFT_NAMES.get(gift_id, "Подарок")
	$UIRoot/Chatroot/ChatLog.append_text("[" + sender_nick + "] подарил [" + target_nick + "] (" + item_name + ")\n")

	var world: Node = get_parent()
	if world == null:
		return
	var target = world.get_node_or_null(str(target_id))
	if target != null and target.has_method("show_gift"):
		target.show_gift(gift_id)

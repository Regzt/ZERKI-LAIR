extends Node2D

@onready var spawner = $Spawner

# Переменные для меню
var menu_target_id: String = ""
var menu_target_node: Node = null 

# Подарки, которые можно отправить из меню взаимодействия.
const GIFTS := [
	{"id": "flower", "name": "Цветок", "path": "res://assets/gifts/flower.png"},
	{"id": "heart", "name": "Сердечко", "path": "res://assets/gifts/heart.png"},
	{"id": "star", "name": "Звёздочка", "path": "res://assets/gifts/star.png"},
	{"id": "gingerbread", "name": "Пряник", "path": "res://assets/gifts/gingerbread.png"},
]

var _gift_popup: Panel = null

func _ready() -> void:
	spawner.spawn_function = _custom_spawn
	print("--- ЗАГРУЗКА МИРА ---")
	_build_gift_popup()
	var gift_btn = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu/VBoxContainer/GiftButton")
	if gift_btn:
		gift_btn.pressed.connect(_on_gift_button_pressed)
	
	var sleep_btn = get_node_or_null("CanvasLayer/UIRoot/SleepButton")
	if sleep_btn:
		sleep_btn.pressed.connect(_on_sleep_button_pressed)
		
	# ПРИНУДИТЕЛЬНО ПРЯЧЕМ МЕНЮ ПРИ СТАРТЕ
	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	if menu:
		menu.visible = false
	
	# Запускаем сервер или подключаемся как клиент
	if multiplayer.is_server():
		spawn_player(1)
		multiplayer.peer_disconnected.connect(despawn_player)
	else:
		print("Я клиент. Отправляю серверу сигнал готовности...")
		rpc_id(1, "client_ready")

func spawn_player(id: int) -> void:
	spawner.spawn(id)

func _custom_spawn(id: int) -> Node:
	var player = load("res://scenes/player.tscn").instantiate()
	player.name = str(id)
	player.set_multiplayer_authority(id)
	
	if id == 1:
		player.position = Vector2(0, 0)
	else:
		player.position = Vector2(100, 0)
		
	return player

@rpc("any_peer", "reliable")
func client_ready() -> void:
	if multiplayer.is_server():
		var client_id = multiplayer.get_remote_sender_id()
		spawn_player(client_id)
		
		await get_tree().process_frame
		
		# Отправляем новому клиенту ники и скины всех игроков
		for p in get_tree().get_nodes_in_group("players"):
			if int(p.name) != client_id:
				network_sync_info.rpc_id(client_id, p.my_nick, p.my_skin, int(p.name))

# Синхронизация НИКА и СКИНА
@rpc("any_peer", "reliable") 
func network_sync_info(nick: String, skin_data: Dictionary, target_id: int) -> void:
	var sender = multiplayer.get_remote_sender_id()
	
	if multiplayer.is_server() and sender != 0:
		network_sync_info.rpc(nick, skin_data, target_id)
		
	var player_node = get_node_or_null(str(target_id))
	if player_node:
		player_node.set_network_info(nick, skin_data)

func despawn_player(id: int) -> void:
	var player = get_node_or_null(str(id))
	if player: 
		player.queue_free()
	
	# Если мы сервер, рассылаем всем клиентам инфу, что игрок отключился
	if multiplayer.is_server():
		notify_player_disconnected.rpc(id)

# Новая сетевая функция для уведомления
@rpc("any_peer", "call_local", "reliable")
func notify_player_disconnected(id: int) -> void:
	# Передаем ID в UI, чтобы он закрыл нужные окна
	var ui = get_node_or_null("CanvasLayer")
	if ui and ui.has_method("on_player_disconnected"):
		ui.on_player_disconnected(id)

func open_player_menu(target_player: Node) -> void:
	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	if not menu: return
	var ui = get_tree().current_scene.get_node_or_null("CanvasLayer")
	if ui:
		if ui.xo_active: return
		var invite_popup = ui.get_node_or_null("UIRoot/InvitePopup")
		if invite_popup and invite_popup.visible: return

	# --- МАГИЯ ПЕРЕКЛЮЧАТЕЛЯ ---
	# Если меню уже открыто И мы кликнули по тому же игроку
	if menu.visible and menu_target_node == target_player:
		menu.visible = false
		menu_target_node = null
		menu_target_id = ""
		_hide_gift_popup()
		print("Меню закрыто повторным кликом.")
		return # Выходим из функции, чтобы меню не открылось заново

	# --- ЕСЛИ МЕНЮ БЫЛО ЗАКРЫТО ИЛИ МЫ КЛИКНУЛИ НА ДРУГОГО ---
	menu_target_id = target_player.name 
	menu_target_node = target_player 
	
	menu.visible = true
	_hide_gift_popup()
	update_menu_position()
	
	# Прячем кнопку XO по умолчанию
	var xo_btn = menu.get_node_or_null("VBoxContainer/XOButton")
	if xo_btn: 
		xo_btn.visible = false
	
	# Подключаем кнопку закрытия "X" (безопасно)
	var close_btn = menu.get_node_or_null("CloseButton")
	if close_btn and not close_btn.pressed.is_connected(_on_close_menu_pressed):
		close_btn.pressed.connect(_on_close_menu_pressed)
		
	# Подключаем кнопку "Мини-игры" (безопасно)
	var mini_btn = menu.get_node_or_null("VBoxContainer/MiniGamesButton")
	if mini_btn and not mini_btn.pressed.is_connected(_on_mini_games_pressed):
		mini_btn.pressed.connect(_on_mini_games_pressed)

func _on_close_menu_pressed() -> void:
	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	if menu: 
		menu.visible = false
		_hide_gift_popup()
		print("Меню закрыто крестиком.")

# ==========================================
# ПОДАРКИ
# ==========================================
func _build_gift_popup() -> void:
	var ui_root := get_node_or_null("CanvasLayer/UIRoot")
	if ui_root == null:
		return

	var panel := Panel.new()
	panel.name = "GiftPopup"
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_STOP

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.08, 0.16, 0.96)
	style.border_color = Color(0.78, 0.50, 0.90, 1.0)
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(6)
	panel.add_theme_stylebox_override("panel", style)

	var box := HBoxContainer.new()
	box.name = "Items"
	box.add_theme_constant_override("separation", 6)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 6
	box.offset_top = 6
	box.offset_right = -6
	box.offset_bottom = -6
	panel.add_child(box)

	for gift in GIFTS:
		var btn := TextureButton.new()
		btn.name = "Gift_" + String(gift.id)
		btn.custom_minimum_size = Vector2(56, 56)
		btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		btn.texture_normal = load(gift.path)
		btn.ignore_texture_size = true
		btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		btn.tooltip_text = String(gift.name)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(_on_gift_selected.bind(String(gift.id)))
		btn.mouse_entered.connect(_on_gift_hover.bind(btn, true))
		btn.mouse_exited.connect(_on_gift_hover.bind(btn, false))
		box.add_child(btn)

	panel.size = Vector2(4 * 56 + 3 * 6 + 12, 56 + 12)
	ui_root.add_child(panel)
	_gift_popup = panel

func _on_gift_button_pressed() -> void:
	if _gift_popup == null or not is_instance_valid(menu_target_node):
		return
	_gift_popup.visible = not _gift_popup.visible
	if _gift_popup.visible:
		_place_gift_popup()

func _place_gift_popup() -> void:
	var menu := get_node_or_null("CanvasLayer/UIRoot/PlayerMenu") as Control
	if _gift_popup == null or menu == null:
		return
	# По умолчанию список висит под меню, но если там нет места —
	# показываем его над меню и не даём уехать за край экрана.
	var view := get_viewport().get_visible_rect()
	var pos := menu.global_position + Vector2(0, menu.size.y + 4)
	if pos.y + _gift_popup.size.y > view.size.y - 4:
		pos.y = menu.global_position.y - _gift_popup.size.y - 4
	pos.x = clampf(pos.x, 4, maxf(4, view.size.x - _gift_popup.size.x - 4))
	pos.y = clampf(pos.y, 4, maxf(4, view.size.y - _gift_popup.size.y - 4))
	_gift_popup.global_position = pos

func _on_gift_hover(btn: TextureButton, hovered: bool) -> void:
	if is_instance_valid(btn):
		btn.modulate = Color(1.25, 1.25, 1.25) if hovered else Color(1, 1, 1)

func _on_gift_selected(gift_id: String) -> void:
	_hide_gift_popup()
	if not is_instance_valid(menu_target_node):
		return
	var target_id := int(menu_target_node.name)
	var ui = get_node_or_null("CanvasLayer")
	if ui != null and ui.has_method("request_gift"):
		ui.request_gift(target_id, gift_id)

	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	if menu != null:
		menu.visible = false
	menu_target_node = null
	menu_target_id = ""

func _hide_gift_popup() -> void:
	if _gift_popup != null:
		_gift_popup.visible = false

func _on_mini_games_pressed() -> void:
	print("Нажата кнопка Мини-игры!")
	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	if menu:
		var xo_btn = menu.get_node_or_null("VBoxContainer/XOButton")
		if xo_btn:
			xo_btn.visible = true
			if not xo_btn.pressed.is_connected(_on_xo_pressed):
				xo_btn.pressed.connect(_on_xo_pressed)

func _on_xo_pressed() -> void:
	print("Отправляем приглашение игроку: ", menu_target_id)
	get_node("CanvasLayer/UIRoot/PlayerMenu").visible = false
	
	var target_player = get_node_or_null(menu_target_id)
	if target_player:
		# Вызываем функцию приглашения в скрипте canvas_layer.gd (интерфейсе)
		var ui = get_tree().current_scene.get_node_or_null("CanvasLayer")
		if ui:
			ui.receive_invite.rpc_id(int(menu_target_id), multiplayer.get_unique_id(), GameState.nickname)

# --- СЛЕЖЕНИЕ ЗА ИГРОКОМ ---
func _process(_delta: float) -> void:
	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	
	# Если меню открыто и игрок еще существует
	if menu and menu.visible and is_instance_valid(menu_target_node):
		update_menu_position()
		
		# Проверка дистанции
		var my_player = get_tree().get_first_node_in_group("local_player")
		if my_player:
			var dist = my_player.global_position.distance_to(menu_target_node.global_position)
			# ТЕПЕРЬ МЕНЮ БУДЕТ ЗАКРЫВАТЬСЯ ТОЛЬКО ЕСЛИ ВЫЙТИ ЗА ТВОЙ ЛИМИТ
			if dist > my_player.interact_distance: 
				menu.visible = false
				_hide_gift_popup()
				print("Меню закрыто: игрок ушел слишком далеко (дистанция: ", dist, ").")

func update_menu_position() -> void:
	var menu = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
	if menu and is_instance_valid(menu_target_node):
		# Переводим координаты из мира в координаты на экране
		var screen_pos = get_viewport().get_canvas_transform() * menu_target_node.global_position
		
		# Ставим меню ровно над головой, центрируя по ширине
		menu.global_position = screen_pos + Vector2(-menu.size.x / 2, -120)
		# Список подарков следует за меню.
		if _gift_popup != null and _gift_popup.visible:
			_place_gift_popup()
func _on_sleep_button_pressed() -> void:
	var my_player = get_tree().get_first_node_in_group("local_player")
	if my_player:
		my_player.toggle_sleep()

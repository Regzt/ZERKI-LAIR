extends Node2D

@onready var spawner = $Spawner
@onready var _player_menu: Control = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
@onready var _chat_log: RichTextLabel = get_node_or_null("CanvasLayer/UIRoot/Chatroot/ChatLog")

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

# --- РПГ ---
const RPG_RANGE := 1600.0
const RPG_SPEED := 900.0
const RPG_BLAST_RADIUS := 150.0
const RPG_COOLDOWN := 1.0
const RPG_RESPAWN_GRACE := 1.5
const RPG_PARRY_DAMAGE := 75
# Урон в матче пещеры — как от одного попадания РПГ (там HP 125 и -25 за взрыв).
const CHAT_BOOM_DAMAGE := 25
# «Буммм» срабатывает не сразу: через эту паузу происходит взрыв и смерть.
const CHAT_BOOM_DELAY := 0.5

var _rpg_last_shot: Dictionary = {}
var _rpg_dead: Dictionary = {}
var _rpg_grace: Dictionary = {}
var _chat_boom_pending: Dictionary = {}
var _rpg_hud: Panel = null
var _rpg_bar: ProgressBar = null
var _death_overlay: ColorRect = null
var _death_label: Label = null
var _death_tween: Tween = null
var _local_player: Node = null
var cave_minigame: Node = null
var slot_machine: Node = null
var _hud_accum := 0.0

func _ready() -> void:
	spawner.spawn_function = _custom_spawn
	print("--- ЗАГРУЗКА МИРА ---")
	_build_gift_popup()
	_build_rpg_hud()
	_build_cave_minigame()
	_build_slot_machine()
	var gift_btn = get_node_or_null("CanvasLayer/UIRoot/PlayerMenu/VBoxContainer/GiftButton")
	if gift_btn:
		gift_btn.pressed.connect(_on_gift_button_pressed)
	
	# ПРИНУДИТЕЛЬНО ПРЯЧЕМ МЕНЮ ПРИ СТАРТЕ
	if _player_menu:
		_player_menu.visible = false

	_setup_floor_streamer()
	
	# Запускаем сервер или подключаемся как клиент
	if multiplayer.is_server():
		spawn_player(1)
		multiplayer.peer_disconnected.connect(despawn_player)
	else:
		print("Я клиент. Отправляю серверу сигнал готовности...")
		if not multiplayer.server_disconnected.is_connected(_on_server_disconnected):
			multiplayer.server_disconnected.connect(_on_server_disconnected)
		rpc_id(1, "client_ready")

## Хост закрыл игру — клиенту нельзя оставаться в мёртвом мире без RPC.
func _on_server_disconnected() -> void:
	print("Сервер отключился — возвращаемся в главное меню.")
	multiplayer.multiplayer_peer = null
	var lan := get_node_or_null("/root/LanDiscovery")
	if lan != null and lan.has_method("stop_scan"):
		lan.stop_scan()
	get_tree().change_scene_to_file.call_deferred("res://scenes/MainMenu.tscn")

func spawn_player(id: int) -> void:
	spawner.spawn(id)


## На телефоне гигантский тайлмап пола пересобирается при каждом движении
## камеры и роняет FPS до 3. Подменяем его потоковыми картинками-чанками:
## физика и данные карты остаются на месте, а рисуются готовые текстуры.
func _setup_floor_streamer() -> void:
	if not GameSettings.is_mobile() and not OS.has_environment("ZERKI_STREAM_FLOOR"):
		return
	var floor_layer := get_node_or_null("TileMapLayer") as TileMapLayer
	if floor_layer == null:
		return
	var streamer: Node2D = load("res://scenes/floor_streamer.gd").new()
	streamer.name = "FloorStreamer"
	add_child(streamer)
	streamer.setup(floor_layer)
	# Оригинальный слой больше не рисуем, но оставляем как источник данных
	# и для коллизий.
	floor_layer.visible = false

func _custom_spawn(id: int) -> Node:
	var player = load("res://scenes/player.tscn").instantiate()
	player.name = str(id)
	player.set_multiplayer_authority(id)
	
	if id == 1:
		player.position = Vector2(0, 0)
	else:
		# Не спавним всех в одной точке: раскладываем по сетке 4xN.
		player.position = Vector2(100 + (id % 4) * 64, floori(id / 4.0) * 64)
		
	return player

# ==========================================
# ПЕЩЕРА-МИНИ-ИГРА
# ==========================================
func _build_cave_minigame() -> void:
	cave_minigame = load("res://scenes/cave_minigame.gd").new()
	cave_minigame.name = "CaveMinigame"
	# Ниже игроков, но выше земли: арки и камни пещеры не перекрывают персонажей.
	cave_minigame.z_index = -1
	add_child(cave_minigame)

func _build_slot_machine() -> void:
	slot_machine = load("res://scenes/slot_machine.gd").new()
	slot_machine.name = "SlotMachine"
	add_child(slot_machine)

func is_rpg_allowed(id: int) -> bool:
	if cave_minigame != null and cave_minigame.has_method("is_rpg_allowed"):
		return cave_minigame.is_rpg_allowed(id)
	return false

func broadcast_minigame_kill(victim_id: int, attacker_id: int) -> void:
	_broadcast_kill(victim_id, attacker_id, true)

func request_parry(dir: Vector2) -> void:
	if cave_minigame != null and cave_minigame.has_method("request_parry"):
		cave_minigame.request_parry(dir)

## Отражённая парированием ракета: летит от защитника и бьёт на 75 HP.
func reflect_rocket(parrier_id: int, from: Vector2, dir: Vector2) -> void:
	var to := from + dir.normalized() * RPG_RANGE
	var exclude: Array[RID] = []
	var parrier := get_node_or_null(str(parrier_id))
	if parrier != null:
		exclude.append(parrier.get_rid())
	# Слой 2 — игроки: сами они не сталкиваются, но ракета должна
	# взрываться о них, а не пролетать до дальней стены.
	var query := PhysicsRayQueryParameters2D.create(from, to, 1 | 16 | 2, exclude)
	query.collide_with_areas = false
	query.hit_from_inside = true
	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		to = hit.position
	var travel := clampf(from.distance_to(to) / RPG_SPEED, 0.05, 2.0)
	_broadcast_rocket(parrier_id, from, to, travel)
	_apply_parry_blast_after(parrier_id, to, travel)

func _apply_parry_blast_after(sender_id: int, impact: Vector2, travel: float) -> void:
	await get_tree().create_timer(travel).timeout
	if not is_inside_tree():
		return
	if cave_minigame != null and cave_minigame.has_method("handle_blast"):
		cave_minigame.handle_blast(sender_id, impact, RPG_PARRY_DAMAGE, false)

func revive_after_match(id: int) -> void:
	_rpg_dead.erase(id)
	_broadcast_revived(id)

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
		# Клиент вправе синхронизировать только собственные ник и скин.
		if sender != target_id:
			return
		nick = nick.substr(0, 32)
		network_sync_info.rpc(nick, skin_data, target_id)
	elif not multiplayer.is_server() and sender != 0 and sender != 1:
		# Остальные клиенты не могут подменять чужие данные.
		return
	
	var player_node = get_node_or_null(str(target_id))
	if player_node:
		player_node.set_network_info(nick, skin_data)

func despawn_player(id: int) -> void:
	var player = get_node_or_null(str(id))
	if player: 
		player.queue_free()

	_rpg_dead.erase(id)
	_rpg_grace.erase(id)
	_rpg_last_shot.erase(id)
	_chat_boom_pending.erase(id)
	if cave_minigame != null and cave_minigame.has_method("on_player_left"):
		cave_minigame.on_player_left(id)
	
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
	_hide_gift_popup()
	
	var target_player = get_node_or_null(menu_target_id)
	if target_player:
		# Вызываем функцию приглашения в скрипте canvas_layer.gd (интерфейсе)
		var ui = get_tree().current_scene.get_node_or_null("CanvasLayer")
		if ui:
			ui.receive_invite.rpc_id(int(menu_target_id), multiplayer.get_unique_id(), GameState.nickname)

# --- СЛЕЖЕНИЕ ЗА ИГРОКОМ ---
func _process(delta: float) -> void:
	# Полоска перезарядки не требует 60 обновлений в секунду.
	_hud_accum += delta
	if _hud_accum >= 0.1:
		_hud_accum = 0.0
		_update_rpg_hud()
	var menu := _player_menu
	
	# Цель меню исчезла (игрок вышел) — закрываем меню и список подарков.
	if menu != null and menu.visible and not is_instance_valid(menu_target_node):
		menu.visible = false
		_hide_gift_popup()
		menu_target_node = null
		menu_target_id = ""
	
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
	var menu := _player_menu
	if menu and is_instance_valid(menu_target_node):
		# Переводим координаты из мира в координаты на экране
		var screen_pos = get_viewport().get_canvas_transform() * menu_target_node.global_position
		
		# Ставим меню ровно над головой, центрируя по ширине
		menu.global_position = screen_pos + Vector2(-menu.size.x / 2, -120)
		# Список подарков следует за меню.
		if _gift_popup != null and _gift_popup.visible:
			_place_gift_popup()
# ==========================================
# РПГ: СТРЕЛЬБА, ВЗРЫВ, СМЕРТЬ И РЕСПАВН
# ==========================================
## Локальный запрос на выстрел: клиент отправляет его серверу,
## сервер решает, куда попала ракета и кого убило.
func request_fire(origin: Vector2, dir: Vector2) -> void:
	if not multiplayer.has_multiplayer_peer():
		_server_fire(1, origin, dir)
	elif multiplayer.is_server():
		_server_fire(multiplayer.get_unique_id(), origin, dir)
	else:
		rpc_id(1, "server_fire", origin, dir)

@rpc("any_peer", "reliable")
func server_fire(origin: Vector2, dir: Vector2) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = multiplayer.get_unique_id()
	_server_fire(sender_id, origin, dir)

func _server_fire(sender_id: int, origin: Vector2, dir: Vector2) -> void:
	if _rpg_dead.has(sender_id):
		return
	var shooter := get_node_or_null(str(sender_id))
	if shooter == null or not is_instance_valid(shooter):
		return
	if shooter.has_method("is_alive") and not shooter.is_alive():
		return
	# РПГ доступна только участникам идущего матча в пещере.
	if not is_rpg_allowed(sender_id):
		return

	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_rpg_last_shot.get(sender_id, -100.0)) < RPG_COOLDOWN:
		return
	# Защита от телепортированных выстрелов.
	if origin.distance_to(shooter.global_position) > 500.0:
		return

	var direction := dir.normalized()
	if direction == Vector2.ZERO:
		return
	_rpg_last_shot[sender_id] = now

	var from := origin
	var to := from + direction * RPG_RANGE
	# Слой 2 — игроки: ракета взрывается о чужой хитбокс, хотя игроки
	# больше не упираются друг в друга при ходьбе.
	var query := PhysicsRayQueryParameters2D.create(from, to, 1 | 16 | 2, [shooter.get_rid()])
	query.collide_with_areas = false
	# Если ствол уже внутри чужого хитбокса (враг вплотную), рейкаст должен это заметить.
	query.hit_from_inside = true
	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		to = hit.position

	var travel := clampf(from.distance_to(to) / RPG_SPEED, 0.05, 2.0)
	_broadcast_rocket(sender_id, from, to, travel)
	_apply_blast_after(sender_id, to, travel)

func _broadcast_rocket(sender_id: int, from: Vector2, to: Vector2, travel: float) -> void:
	if multiplayer.has_multiplayer_peer():
		rocket_fired.rpc(sender_id, from, to, travel)
	else:
		rocket_fired(sender_id, from, to, travel)

## Проигрывается на всех клиентах: ракета летит, затем взрывается.
@rpc("authority", "call_local", "reliable")
func rocket_fired(sender_id: int, from: Vector2, to: Vector2, travel: float) -> void:
	var rocket: Node2D = load("res://scenes/rocket.gd").new()
	rocket.setup(from, to, travel, RPG_BLAST_RADIUS)
	add_child(rocket)
	_spawn_muzzle_flash(from, to)

	var shooter := get_node_or_null(str(sender_id))
	if shooter != null:
		if shooter.has_method("network_set_aim"):
			shooter.network_set_aim((to - from).angle())
		if shooter.has_method("play_recoil"):
			shooter.play_recoil()

	_shake_after(travel, to)

func _spawn_muzzle_flash(from: Vector2, to: Vector2) -> void:
	var flash := Sprite2D.new()
	flash.z_index = 6
	flash.texture = load("res://assets/emotions/effect/spark.png")
	flash.material = _additive_material()
	flash.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	flash.rotation = (to - from).angle()
	flash.scale = Vector2(1.5, 1.5)
	flash.modulate = Color(1.0, 0.70, 0.40, 1.0)
	add_child(flash)
	flash.global_position = from
	var t := flash.create_tween()
	t.set_parallel(true)
	t.tween_property(flash, "scale", Vector2(2.8, 2.8), 0.12)
	t.tween_property(flash, "modulate:a", 0.0, 0.16)
	t.chain().tween_callback(flash.queue_free)

func _shake_after(travel: float, impact: Vector2) -> void:
	await get_tree().create_timer(travel).timeout
	if not is_inside_tree():
		return
	var p := get_tree().get_first_node_in_group("local_player")
	if p == null or not is_instance_valid(p):
		return
	var dist: float = p.global_position.distance_to(impact)
	if dist > 700.0:
		return
	var strength := clampf(1.0 - dist / 700.0, 0.0, 1.0) * 9.0
	if p.has_method("shake_camera"):
		p.shake_camera(strength, 0.3)

func _apply_blast_after(sender_id: int, impact: Vector2, travel: float) -> void:
	await get_tree().create_timer(travel).timeout
	if not is_inside_tree():
		return

	# В пещере взрыв снимает 25 HP, а не убивает сразу.
	if cave_minigame != null and cave_minigame.has_method("handle_blast"):
		if cave_minigame.handle_blast(sender_id, impact):
			return

	var now := Time.get_ticks_msec() / 1000.0
	var victims: Array[int] = []
	for p in get_tree().get_nodes_in_group("players"):
		if not is_instance_valid(p):
			continue
		if int(p.name) == sender_id:
			continue
		if p.get("is_dead") == true:
			continue
		if float(_rpg_grace.get(int(p.name), 0.0)) > now:
			continue
		if p.global_position.distance_to(impact) <= RPG_BLAST_RADIUS:
			victims.append(int(p.name))

	for victim_id in victims:
		_rpg_dead[victim_id] = true
		_broadcast_kill(victim_id, sender_id)

# ==========================================
# ЧАТ-ВЗРЫВ: «АЛЛАХ АКБАР»
# ==========================================
## Игрок пишет в чат «аллах акбар» или «аллах бабах» — через
## CHAT_BOOM_DELAY секунд он взрывается и умирает.
func request_chat_explode(text: String) -> void:
	if not is_chat_boom_text(text):
		return
	if not multiplayer.has_multiplayer_peer():
		_server_chat_explode(1)
	elif multiplayer.is_server():
		_server_chat_explode(multiplayer.get_unique_id())
	else:
		rpc_id(1, "server_chat_explode", text)

## Срабатывают только эти две фразы (регистр и знаки в конце не важны).
@export var boom_triggers: Array[String] = ["аллах акбар", "аллах бабах"]

func is_chat_boom_text(text: String) -> bool:
	var clean := text.strip_edges().to_lower().rstrip("!.,? ")
	if clean.is_empty():
		return false
	# Лишние пробелы внутри фразы не мешают: «аллах   акбар» тоже сработает.
	clean = " ".join(clean.split(" ", false))
	return clean in boom_triggers

@rpc("any_peer", "reliable")
func server_chat_explode(text: String) -> void:
	if not multiplayer.is_server():
		return
	if not is_chat_boom_text(text):
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = multiplayer.get_unique_id()
	_server_chat_explode(sender_id)

func _server_chat_explode(victim_id: int) -> void:
	var victim := get_node_or_null(str(victim_id))
	if victim == null or not is_instance_valid(victim):
		return
	if _rpg_dead.has(victim_id):
		return
	if _chat_boom_pending.has(victim_id):
		return
	if victim.get("is_dead") == true:
		return
	if float(_rpg_grace.get(victim_id, 0.0)) > Time.get_ticks_msec() / 1000.0:
		return

	# Фитиль: «буммм» сначала висит в чате, взрыв и смерть — через паузу.
	_chat_boom_pending[victim_id] = true
	await get_tree().create_timer(CHAT_BOOM_DELAY).timeout
	_chat_boom_pending.erase(victim_id)
	if not is_inside_tree():
		return
	victim = get_node_or_null(str(victim_id))
	if victim == null or not is_instance_valid(victim):
		return
	if victim.get("is_dead") == true:
		return

	var impact: Vector2 = victim.global_position + Vector2(0.0, -24.0)
	_broadcast_chat_boom(impact)
	_apply_chat_blast(victim_id, impact)

## Взрыв сразу на месте игрока: ракета не летит, виден только взрыв и тряска.
func _broadcast_chat_boom(impact: Vector2) -> void:
	if multiplayer.has_multiplayer_peer():
		chat_boom_fx.rpc(impact)
	else:
		chat_boom_fx(impact)

@rpc("authority", "call_local", "reliable")
func chat_boom_fx(impact: Vector2) -> void:
	var blast: Node2D = load("res://scenes/explosion.gd").new()
	blast.radius = RPG_BLAST_RADIUS
	blast.position = impact
	add_child(blast)
	_shake_after(0.0, impact)

func _apply_chat_blast(victim_id: int, impact: Vector2) -> void:
	var victim := get_node_or_null(str(victim_id))
	if victim == null or not is_instance_valid(victim):
		return

	# В идущем матче пещеры — обычный урон РПГ; -1 значит «без стрелка»,
	# чтобы убийство не засчиталось никому.
	if is_rpg_allowed(victim_id):
		if cave_minigame != null and cave_minigame.has_method("handle_blast"):
			cave_minigame.handle_blast(-1, impact, CHAT_BOOM_DAMAGE, false)
			return

	if victim.get("is_dead") == true:
		return
	# «Аллах акбар» убивает сразу вместе со взрывом, без дополнительной задержки.
	_rpg_dead[victim_id] = true
	_broadcast_kill(victim_id, victim_id, false, false)

func _broadcast_kill(victim_id: int, attacker_id: int, ghost: bool = false, show_death_screen: bool = true) -> void:
	if multiplayer.has_multiplayer_peer():
		kill_player.rpc(victim_id, attacker_id, ghost, show_death_screen)
	else:
		kill_player(victim_id, attacker_id, ghost, show_death_screen)

@rpc("authority", "call_local", "reliable")
func kill_player(victim_id: int, attacker_id: int, ghost: bool = false, show_death_screen: bool = true) -> void:
	var victim := get_node_or_null(str(victim_id))
	if victim == null:
		return
	var attacker := get_node_or_null(str(attacker_id))

	var victim_nick := str(victim_id)
	var nick := str(victim.get("my_nick"))
	if not nick.is_empty():
		victim_nick = nick
	var attacker_nick := str(attacker_id)
	if attacker != null:
		var nick2 := str(attacker.get("my_nick"))
		if not nick2.is_empty():
			attacker_nick = nick2

	var chat_log := get_node_or_null("CanvasLayer/UIRoot/Chatroot/ChatLog")
	if chat_log:
		if attacker_id < 0 or attacker_id == victim_id:
			chat_log.append_text("[Система]: " + victim_nick + " разнёс сам себя в кровавую смесь 💥\n")
		else:
			chat_log.append_text("[Система]: " + attacker_nick + " разнёс " + victim_nick + " в кровавую смесь 🩸\n")
		chat_log.scroll_to_line(maxi(0, chat_log.get_line_count() - 1))

	if victim.has_method("become_ghost") and ghost:
		victim.become_ghost()
	elif victim.has_method("die"):
		victim.die()

	if victim_id == multiplayer.get_unique_id():
		var menu := get_node_or_null("CanvasLayer/UIRoot/PlayerMenu")
		if ghost:
			# Призрак продолжает наблюдать за ареной.
			if menu:
				menu.visible = false
		else:
			if victim.has_method("shake_camera"):
				victim.shake_camera(11.0, 0.45)
			# Взрыв от сообщения в чате не показывает надпись про РПГ —
			# игрока просто разносит.
			if show_death_screen:
				_show_death_overlay()
			if menu:
				menu.visible = false
			_hide_gift_popup()

func request_revive() -> void:
	if not multiplayer.has_multiplayer_peer():
		_rpg_dead.erase(1)
		player_revived(1)
	elif multiplayer.is_server():
		server_revive()
	else:
		rpc_id(1, "server_revive")

@rpc("any_peer", "reliable")
func server_revive() -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = multiplayer.get_unique_id()
	_rpg_dead.erase(sender_id)
	_rpg_grace[sender_id] = Time.get_ticks_msec() / 1000.0 + RPG_RESPAWN_GRACE
	_broadcast_revived(sender_id)

func _broadcast_revived(id: int) -> void:
	if multiplayer.has_multiplayer_peer():
		player_revived.rpc(id)
	else:
		player_revived(id)

@rpc("authority", "call_local", "reliable")
func player_revived(id: int) -> void:
	var player := get_node_or_null(str(id))
	if player != null and player.has_method("revive"):
		player.revive()
	if cave_minigame != null and cave_minigame.has_method("on_player_revived"):
		cave_minigame.on_player_revived(id)
	if id == multiplayer.get_unique_id():
		_hide_death_overlay()

func spawn_death_puff(pos: Vector2) -> void:
	# Игрока разрывает в кровавую смесь: брызги, куски, лужа и вспышка.
	var gore: Node2D = load("res://scenes/gore.gd").new()
	gore.name = "Gore"
	gore.position = pos
	add_child(gore)

func _additive_material() -> CanvasItemMaterial:
	var material := CanvasItemMaterial.new()
	material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	return material

# ==========================================
# HUD РПГ И ЭКРАН СМЕРТИ
# ==========================================
func _build_rpg_hud() -> void:
	var ui_root := get_node_or_null("CanvasLayer/UIRoot")
	if ui_root == null:
		return

	_death_overlay = ColorRect.new()
	_death_overlay.name = "DeathOverlay"
	_death_overlay.color = Color(0.55, 0.02, 0.10, 0.0)
	_death_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui_root.add_child(_death_overlay)

	_death_label = Label.new()
	_death_label.name = "DeathLabel"
	_death_label.text = "ВАС РАЗНЕСЛО ИЗ РПГ"
	_death_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_death_label.add_theme_font_size_override("font_size", 34)
	_death_label.add_theme_color_override("font_color", Color(1, 1, 1, 1))
	_death_label.add_theme_color_override("font_outline_color", Color(0.15, 0.02, 0.04, 1))
	_death_label.add_theme_constant_override("outline_size", 8)
	_death_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_death_label.offset_left = -320.0
	_death_label.offset_top = -40.0
	_death_label.offset_right = 320.0
	_death_label.offset_bottom = 40.0
	_death_label.modulate.a = 0.0
	ui_root.add_child(_death_label)

	var panel := Panel.new()
	panel.name = "RPGHud"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.offset_left = -224.0
	panel.offset_top = -84.0
	panel.offset_right = -14.0
	panel.offset_bottom = -14.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.08, 0.16, 0.82)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(6)
	panel.add_theme_stylebox_override("panel", style)
	ui_root.add_child(panel)

	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.texture = load("res://assets/weapons/rpg.png")
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.position = Vector2(8, 7)
	icon.size = Vector2(112, 56)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(icon)

	var label := Label.new()
	label.name = "Hint"
	label.text = "РПГ\nПКМ / F"
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", Color(1, 1, 1, 1))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	label.add_theme_constant_override("outline_size", 3)
	label.position = Vector2(124, 7)
	label.size = Vector2(82, 42)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)

	_rpg_bar = ProgressBar.new()
	_rpg_bar.name = "Cooldown"
	_rpg_bar.show_percentage = false
	_rpg_bar.max_value = 1.0
	_rpg_bar.value = 1.0
	_rpg_bar.position = Vector2(124, 52)
	_rpg_bar.size = Vector2(82, 6)
	_rpg_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.05, 0.04, 0.08, 0.9)
	bg.set_corner_radius_all(3)
	_rpg_bar.add_theme_stylebox_override("background", bg)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.85, 0.35, 0.55, 1.0)
	fill.set_corner_radius_all(3)
	_rpg_bar.add_theme_stylebox_override("fill", fill)
	panel.add_child(_rpg_bar)
	_rpg_hud = panel

func _update_rpg_hud() -> void:
	if _rpg_bar == null:
		return
	if _local_player == null or not is_instance_valid(_local_player):
		_local_player = get_tree().get_first_node_in_group("local_player")
	if _local_player != null and _local_player.has_method("get_cooldown_ratio"):
		_rpg_bar.value = _local_player.get_cooldown_ratio()
	if _rpg_hud != null:
		var allowed := false
		if _local_player != null and _local_player.name.is_valid_int():
			allowed = is_rpg_allowed(int(_local_player.name))
		_rpg_hud.visible = allowed

func _show_death_overlay() -> void:
	if _death_label == null or _death_overlay == null:
		return
	if _death_tween != null and _death_tween.is_valid():
		_death_tween.kill()
	_death_label.modulate.a = 0.0
	_death_overlay.color.a = 0.0

	var t := create_tween()
	_death_tween = t
	t.tween_property(_death_label, "modulate:a", 1.0, 0.15)
	t.parallel().tween_property(_death_overlay, "color:a", 0.28, 0.15)
	t.tween_interval(1.7)
	t.tween_property(_death_label, "modulate:a", 0.0, 0.45)
	t.parallel().tween_property(_death_overlay, "color:a", 0.0, 0.45)

func _hide_death_overlay() -> void:
	if _death_tween != null and _death_tween.is_valid():
		_death_tween.kill()
	if _death_label != null:
		_death_label.modulate.a = 0.0
	if _death_overlay != null:
		_death_overlay.color.a = 0.0

func _exit_tree() -> void:
	# Хост мог выйти из мира — выключаем UDP-ответчик, чтобы не держать порт.
	LanDiscovery.stop_host()

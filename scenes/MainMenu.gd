extends Control

@onready var char_preview = $Margin/MainVBox/Body/LeftPanel/PreviewBox/CharacterPreview
@onready var nickname_edit: LineEdit = $Margin/MainVBox/Body/LeftPanel/NicknameEdit
@onready var char_button: Button    = $Margin/MainVBox/Body/LeftPanel/CharButton
@onready var host_button: Button    = $Margin/MainVBox/Body/RightPanel/HostButton
@onready var ip_edit: LineEdit      = $Margin/MainVBox/Body/RightPanel/IPEdit
@onready var join_button: Button    = $Margin/MainVBox/Body/RightPanel/JoinButton
@onready var exit_button: Button    = $Margin/MainVBox/Body/RightPanel/ExitButton
@onready var recent_label: Label    = $Margin/MainVBox/Body/RightPanel/RecentLabel
@onready var recent_scroll: ScrollContainer = $Margin/MainVBox/Body/RightPanel/RecentScroll
@onready var recent_list: VBoxContainer = $Margin/MainVBox/Body/RightPanel/RecentScroll/RecentList
@onready var right_spacer: Control  = $Margin/MainVBox/Body/RightPanel/Spacer
@onready var status_label: Label    = $Margin/MainVBox/StatusLabel

func _ready() -> void:
	char_button.pressed.connect(_on_char_pressed)
	host_button.pressed.connect(_on_host_pressed)
	join_button.pressed.connect(_on_join_pressed)
	exit_button.pressed.connect(_on_exit_pressed)
	nickname_edit.text_submitted.connect(_on_nick_submitted)

	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_disconnected)

	nickname_edit.text = GameState.nickname
	if char_preview:
		char_preview.apply_skin(GameState.skin)
		print("Превью в меню принудительно обновлено!")
	else:
		print("ОШИБКА: Нода CharacterPreview не найдена в меню!")

	_refresh_recent_list()

func _validate_nickname() -> bool:
	var nick := nickname_edit.text.strip_edges()
	if nick.length() < 2:
		status_label.text = "Ник минимум 2 символа"
		nickname_edit.grab_focus()
		return false
	GameState.nickname = nick
	return true

func _on_nick_submitted(_t: String) -> void:
	_validate_nickname()

func _on_char_pressed() -> void:
	_validate_nickname()
	get_tree().change_scene_to_file("res://scenes/CharacterCreator.tscn")

func _on_host_pressed() -> void:
	if not _validate_nickname():
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(GameState.PORT, 8)
	if err != OK:
		status_label.text = "Не удалось поднять сервер: %d" % err
		return
	multiplayer.multiplayer_peer = peer
	get_tree().change_scene_to_file("res://scenes/World.tscn")

func _on_join_pressed() -> void:
	if not _validate_nickname():
		return
	var ip := ip_edit.text.strip_edges()
	if ip.is_empty():
		status_label.text = "Введи IP хоста"
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, GameState.PORT)
	if err != OK:
		status_label.text = "Ошибка: %d" % err
		return
	multiplayer.multiplayer_peer = peer
	status_label.text = "Подключаемся к %s..." % ip

	# Запоминаем IP в истории недавних подключений.
	GameState.add_recent_ip(ip)
	_refresh_recent_list()

func _on_exit_pressed() -> void:
	get_tree().quit()

func _on_connected() -> void:
	get_tree().change_scene_to_file("res://scenes/World.tscn")

func _on_connection_failed() -> void:
	status_label.text = "Не удалось подключиться. Проверь IP и что хост запущен."
	multiplayer.multiplayer_peer = null

func _on_disconnected() -> void:
	status_label.text = "Соединение потеряно"
	multiplayer.multiplayer_peer = null

# --- СПИСОК НЕДАВНИХ IP ---

func _refresh_recent_list() -> void:
	for child in recent_list.get_children():
		recent_list.remove_child(child)
		child.queue_free()

	var entries := GameState.get_recent_ips_sorted()
	var has_entries := not entries.is_empty()

	recent_label.visible = has_entries
	recent_scroll.visible = has_entries
	# Когда список показан, он сам занимает свободное место; иначе его занимает Spacer.
	right_spacer.size_flags_vertical = 0 if has_entries else Control.SIZE_EXPAND_FILL
	if not has_entries:
		return

	for entry in entries:
		var ip := String(entry.get("ip", ""))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)

		var ip_button := Button.new()
		ip_button.text = ip
		ip_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		ip_button.clip_text = true
		ip_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ip_button.tooltip_text = "Подключиться к " + ip
		ip_button.pressed.connect(_on_recent_ip_pressed.bind(ip))
		row.add_child(ip_button)

		var fav := CheckBox.new()
		fav.button_pressed = bool(entry.get("favorite", false))
		fav.tooltip_text = "В избранное"
		fav.toggled.connect(_on_recent_favorite_toggled.bind(ip))
		row.add_child(fav)

		var del := Button.new()
		del.text = "×"
		del.tooltip_text = "Удалить из списка"
		del.pressed.connect(_on_recent_remove.bind(ip))
		row.add_child(del)

		recent_list.add_child(row)

func _on_recent_ip_pressed(ip: String) -> void:
	ip_edit.text = ip
	_on_join_pressed()

func _on_recent_favorite_toggled(pressed: bool, ip: String) -> void:
	GameState.set_favorite_ip(ip, pressed)
	# Список пересобирается после сигнала, чтобы не удалить нажатую кнопку изнутри обработчика.
	_refresh_recent_list.call_deferred()

func _on_recent_remove(ip: String) -> void:
	GameState.remove_recent_ip(ip)
	_refresh_recent_list.call_deferred()

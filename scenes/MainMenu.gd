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

# Автопоиск по локальной сети (создаётся кодом, чтобы не трогать .tscn).
var _lan_button: Button
var _lan_popup: PopupPanel
var _lan_popup_ip: Label
var _lan_status: Label
var _lan_scroll: ScrollContainer
var _lan_list: VBoxContainer
var _lan_scanning := false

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
	_build_lan_ui()
	_build_settings_button()
	status_label.text = _local_ip_text()
	call_deferred("_auto_scan_lan")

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

	# Включаем UDP-ответчик, чтобы вторая машина нашла комнату по кабелю.
	LanDiscovery.stop_scan()
	if not LanDiscovery.start_host(GameState.PORT, GameState.nickname):
		status_label.text = "Сервер запущен, но автопоиск не включился (порт 8912 занят)."

	get_tree().change_scene_to_file("res://scenes/World.tscn")

func _on_join_pressed() -> void:
	if not _validate_nickname():
		return
	var ip := ip_edit.text.strip_edges()
	if ip.is_empty():
		status_label.text = "Введи IP хоста"
		return
	_join_game(ip, GameState.PORT)

func _join_game(ip: String, port: int) -> void:
	LanDiscovery.stop_scan()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, port)
	if err != OK:
		status_label.text = "Ошибка: %d" % err
		return
	multiplayer.multiplayer_peer = peer
	status_label.text = "Подключаемся к %s:%d..." % [ip, port]

	# Запоминаем IP в истории недавних подключений.
	GameState.add_recent_ip(ip)
	_refresh_recent_list()

func _on_exit_pressed() -> void:
	LanDiscovery.stop_host()
	LanDiscovery.stop_scan()
	get_tree().quit()

func _on_connected() -> void:
	get_tree().change_scene_to_file("res://scenes/World.tscn")

func _on_connection_failed() -> void:
	status_label.text = "Не удалось подключиться. Проверь IP, кабель и разреши игру в брандмауэре Windows (частная сеть)."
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

# --- АВТОПОИСК В ЛОКАЛЬНОЙ СЕТИ ---

func _build_lan_ui() -> void:
	var panel := $Margin/MainVBox/Body/RightPanel
	panel.add_theme_constant_override("separation", 8)
	var join_index := join_button.get_index()

	# В панель добавляем только кнопку — список хостов живёт в попапе,
	# чтобы не переполнять правую колонку на 720p.
	_lan_button = Button.new()
	_lan_button.text = "Найти игру в локальной сети"
	_lan_button.custom_minimum_size = Vector2(0, 40)
	_lan_button.tooltip_text = "Поиск хоста по кабелю/Wi-Fi без Radmin VPN"
	_lan_button.pressed.connect(_on_lan_scan_pressed)
	panel.add_child(_lan_button)
	panel.move_child(_lan_button, join_index + 1)

	_lan_popup = PopupPanel.new()
	_lan_popup.name = "LanPopup"
	_lan_popup.exclusive = true
	add_child(_lan_popup)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_bottom", 14)
	_lan_popup.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "Игры в локальной сети"
	title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(title)

	_lan_popup_ip = Label.new()
	_lan_popup_ip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lan_popup_ip.add_theme_color_override("font_color", Color(0.72, 0.90, 0.72))
	_lan_popup_ip.text = _local_ip_text()
	vbox.add_child(_lan_popup_ip)

	_lan_status = Label.new()
	_lan_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lan_status.add_theme_color_override("font_color", Color(0.70, 0.85, 1.0))
	vbox.add_child(_lan_status)

	_lan_scroll = ScrollContainer.new()
	_lan_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_lan_scroll.custom_minimum_size = Vector2(0, 170)
	_lan_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_lan_scroll)

	_lan_list = VBoxContainer.new()
	_lan_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lan_list.add_theme_constant_override("separation", 4)
	_lan_scroll.add_child(_lan_list)

	var close := Button.new()
	close.text = "Закрыть"
	close.custom_minimum_size = Vector2(0, 40)
	close.pressed.connect(func() -> void: _lan_popup.hide())
	vbox.add_child(close)

func _build_settings_button() -> void:
	var panel := $Margin/MainVBox/Body/RightPanel
	var settings := Button.new()
	settings.name = "SettingsButton"
	settings.text = "Настройки"
	settings.custom_minimum_size = Vector2(0, 44)
	settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings.tooltip_text = "Разрешение, звук, чувствительность мыши и клавиши"
	settings.pressed.connect(func() -> void:
		if SettingsMenu.has_method("open"):
			SettingsMenu.open()
	)

	# «Настройки» и «Выход» ставим в один ряд. Две отдельные кнопки
	# выталкивали нижнюю часть меню за экран на невысоких окнах.
	var bottom_row := HBoxContainer.new()
	bottom_row.name = "BottomRow"
	bottom_row.add_theme_constant_override("separation", 8)
	bottom_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(bottom_row)

	bottom_row.add_child(settings)
	panel.remove_child(exit_button)
	exit_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom_row.add_child(exit_button)

func _local_ip_text() -> String:
	var addresses := GameState.get_local_ipv4_addresses()
	if addresses.is_empty():
		return "Мой IP: не найден — проверь кабель/адаптер"

	var parts: Array[String] = []
	for ip in addresses:
		if ip.begins_with("26."):
			parts.append(ip + " (Radmin)")
		elif ip.begins_with("169.254."):
			parts.append(ip + " (link-local)")
		else:
			parts.append(ip)
	return "Мой IP для игры: %s  •  порт %d" % [", ".join(PackedStringArray(parts)), GameState.PORT]

func _auto_scan_lan() -> void:
	# Тихий фоновый поиск при открытии меню: попап не открываем,
	# только показываем число найденных комнат на кнопке.
	await get_tree().create_timer(0.4).timeout
	if not is_inside_tree() or _lan_scanning or LanDiscovery.is_hosting():
		return
	_scan_lan(false)

func _on_lan_scan_pressed() -> void:
	if _lan_scanning:
		return
	_scan_lan(true)

func _scan_lan(open_popup: bool = true) -> void:
	if _lan_scanning:
		return
	_lan_scanning = true
	_lan_button.disabled = true
	_lan_status.text = "Ищу хосты в локальной сети..."
	_lan_popup_ip.text = _local_ip_text()
	_clear_lan_list()
	if open_popup:
		_lan_popup.popup_centered(Vector2i(580, 380))

	var hosts: Array = await LanDiscovery.scan()

	_lan_scanning = false
	if not is_inside_tree():
		return
	_lan_button.disabled = false
	if hosts.is_empty():
		_lan_button.text = "Найти игру в локальной сети"
	else:
		_lan_button.text = "Найти игру в локальной сети (%d)" % hosts.size()

	if open_popup:
		_show_lan_hosts(hosts)

func _show_lan_hosts(hosts: Array) -> void:
	_clear_lan_list()
	if hosts.is_empty():
		_lan_status.text = "Хосты не найдены. Введи IP вручную или проверь брандмауэр Windows."
		return

	_lan_status.text = "Найдено: %d. Нажми на комнату, чтобы подключиться." % hosts.size()
	for host in hosts:
		var address := String(host.get("address", ""))
		var port := int(host.get("port", GameState.PORT))
		var nick := String(host.get("nickname", "host"))
		if address.is_empty():
			continue
		var row := Button.new()
		row.text = "%s — %s:%d" % [nick, address, port]
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.clip_text = true
		row.custom_minimum_size = Vector2(0, 40)
		row.tooltip_text = "Подключиться к %s:%d" % [address, port]
		row.pressed.connect(_on_lan_host_pressed.bind(address, port))
		_lan_list.add_child(row)

func _clear_lan_list() -> void:
	if _lan_list == null:
		return
	for child in _lan_list.get_children():
		_lan_list.remove_child(child)
		child.queue_free()

func _on_lan_host_pressed(address: String, port: int) -> void:
	if not _validate_nickname():
		return
	ip_edit.text = address
	_join_game(address, port)

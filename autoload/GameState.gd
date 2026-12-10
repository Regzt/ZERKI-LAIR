extends Node

signal coins_changed(coins: int)

#   ДАННЫЕ ИГРОКА  
var nickname: String = ""
var shake_strength: float = 6.0

# --- ДЕНЬГИ ---
## Стартовый баланс нового игрока. Можно менять здесь.
const STARTING_COINS := 100
## Сохранять ли баланс монет в профиль.
## Пока выключено: деньги живут только в текущей сессии.
## Для будущих версий достаточно поставить true.
const SAVE_COINS := false
var coins: int = STARTING_COINS

# Индексы выбранных деталей (по умолчанию 0)
var skin: Dictionary = {
	"body_index": 0,
	"head_index": 0,
	"eyes_index": 0,
	"hair_index": 0,
	"clothes_index": 0,
	"hats_index": 0,
	"tail_index": 0
}

# НАСТРОЙКИ СЕТИ
const PORT := 8910
# UDP-порт автопоиска хостов в локальной сети (не занят игровым ENet).
const DISCOVERY_PORT := 8912

# IPv4-адреса этой машины, которые можно показать второму игроку.
# Сначала обычные LAN-адреса, затем link-local (169.254.x.x) и Radmin VPN.
func get_local_ipv4_addresses() -> Array[String]:
	var result: Array[String] = []
	for raw in IP.get_local_addresses():
		var ip := String(raw)
		if ip.is_empty() or ip.contains(":") or ip == "0.0.0.0" or ip.begins_with("127."):
			continue
		if not result.has(ip):
			result.append(ip)
	result.sort_custom(func(a: String, b: String) -> bool:
		return _ipv4_rank(a) < _ipv4_rank(b)
	)
	return result

func _ipv4_rank(ip: String) -> int:
	if ip.begins_with("192.168."):
		return 0
	if ip.begins_with("10."):
		return 1
	if ip.begins_with("172."):
		var parts := ip.split(".")
		if parts.size() == 4:
			var second := int(parts[1])
			if second >= 16 and second <= 31:
				return 2
	if ip.begins_with("169.254."):
		return 3
	if ip.begins_with("26."):
		return 9
	return 5

# Первый адрес, который с большой вероятностью виден второй машине по кабелю.
func get_primary_lan_ip() -> String:
	var addresses := get_local_ipv4_addresses()
	for ip in addresses:
		if not ip.begins_with("26.") and not ip.begins_with("169.254."):
			return ip
	return addresses[0] if not addresses.is_empty() else ""

# ПУТИ К ФАЙЛАМ
# res:// доступен только для чтения в собранной игре, поэтому изменения
# конфигурации деталей сохраняются в user://, а в редакторе — обратно в проект.
const DEFAULT_PARTS_CONFIG_PATH := "res://data/character_parts.json"
const USER_PARTS_CONFIG_PATH := "user://character_parts.json"
const SAVE_PATH := "user://character_save.json"
const RECENT_IPS_PATH := "user://recent_ips.json"

# Сколько последних IP хранить (избранные не удаляются).
const RECENT_IPS_MAX := 15

# БАЗА ДАННЫХ ДЕТАЛЕЙ
var parts_db: Dictionary = {}

# НЕДАВНИЕ IP-АДРЕСА
# Формат записи: {"ip": "192.168.1.5", "favorite": false, "last_used": 1700000000}
var recent_ips: Array = []

func _ready() -> void:
	load_parts_config()
	load_profile()
	load_recent_ips()

# ЗАГРУЗКА КОНФИГУРАЦИИ ДЕТАЛЕЙ
func load_parts_config() -> void:
	var path := _parts_config_read_path()
	if not _load_parts_file(path) and path != DEFAULT_PARTS_CONFIG_PATH:
		push_warning("GameState: не удалось прочитать %s, берём стандартный конфиг." % path)
		_load_parts_file(DEFAULT_PARTS_CONFIG_PATH)

func _parts_config_read_path() -> String:
	if not OS.has_feature("editor") and FileAccess.file_exists(USER_PARTS_CONFIG_PATH):
		return USER_PARTS_CONFIG_PATH
	return DEFAULT_PARTS_CONFIG_PATH

func _parts_config_write_path() -> String:
	# В редакторе сохраняем прямо в проект, в собранной игре — в user://.
	return DEFAULT_PARTS_CONFIG_PATH if OS.has_feature("editor") else USER_PARTS_CONFIG_PATH

func _load_parts_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		push_warning("GameState: файл конфигурации не найден: " + path)
		return false

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("GameState: не удалось открыть файл конфигурации: " + path)
		return false

	var json_string := file.get_as_text()
	file.close()

	var json := JSON.new()
	var error := json.parse(json_string)
	if error != OK:
		push_warning("GameState: ошибка JSON в %s: %s (строка %d)" % [
			path, json.get_error_message(), json.get_error_line()
		])
		return false
	if not json.data is Dictionary:
		push_warning("GameState: ожидался объект JSON в " + path)
		return false

	parts_db = json.data
	return true

# СОХРАНЕНИЕ КОНФИГУРАЦИИ ДЕТАЛЕЙ (позиции, размеры и повороты)
func save_parts_config() -> void:
	var path := _parts_config_write_path()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("GameState: не удалось открыть файл конфигурации для записи: " + path)
		return

	file.store_string(JSON.stringify(parts_db, "\t"))
	file.close()
	print("Позиции, размеры и повороты деталей сохранены в ", path)

# --- НЕДАВНИЕ IP-АДРЕСА ---

func load_recent_ips() -> void:
	recent_ips = []
	if not FileAccess.file_exists(RECENT_IPS_PATH):
		return

	var file = FileAccess.open(RECENT_IPS_PATH, FileAccess.READ)
	if file == null:
		return

	var text := file.get_as_text()
	file.close()

	var data = JSON.parse_string(text)
	if data is Array:
		for item in data:
			if item is Dictionary and String(item.get("ip", "")) != "":
				recent_ips.append({
					"ip": String(item.get("ip", "")),
					"favorite": bool(item.get("favorite", false)),
					"last_used": int(item.get("last_used", 0)),
				})

func save_recent_ips() -> void:
	var file = FileAccess.open(RECENT_IPS_PATH, FileAccess.WRITE)
	if file == null:
		push_error("ОШИБКА: Не удалось сохранить список IP: " + RECENT_IPS_PATH)
		return
	file.store_string(JSON.stringify(recent_ips, "\t"))
	file.close()

# Запомнить IP (обновляет время последнего использования).
func add_recent_ip(ip: String) -> void:
	ip = ip.strip_edges()
	if ip.is_empty():
		return

	var now := int(Time.get_unix_time_from_system() * 1000.0)
	for entry in recent_ips:
		if String(entry.get("ip", "")) == ip:
			entry["last_used"] = now
			save_recent_ips()
			return

	recent_ips.append({"ip": ip, "favorite": false, "last_used": now})
	_trim_recent_ips()
	save_recent_ips()

func remove_recent_ip(ip: String) -> void:
	for i in range(recent_ips.size() - 1, -1, -1):
		if String(recent_ips[i].get("ip", "")) == ip:
			recent_ips.remove_at(i)
	save_recent_ips()

func set_favorite_ip(ip: String, favorite: bool) -> void:
	for entry in recent_ips:
		if String(entry.get("ip", "")) == ip:
			entry["favorite"] = favorite
			break
	save_recent_ips()

# Сначала избранные, затем по времени последнего подключения.
func get_recent_ips_sorted() -> Array:
	var list := recent_ips.duplicate(true)
	list.sort_custom(func(a, b) -> bool:
		var af := bool(a.get("favorite", false))
		var bf := bool(b.get("favorite", false))
		if af != bf:
			return af
		return int(a.get("last_used", 0)) > int(b.get("last_used", 0))
	)
	return list

# Ограничиваем историю, но избранные записи не удаляем.
func _trim_recent_ips() -> void:
	if recent_ips.size() <= RECENT_IPS_MAX:
		return

	recent_ips.sort_custom(func(a, b) -> bool:
		return int(a.get("last_used", 0)) > int(b.get("last_used", 0))
	)

	while recent_ips.size() > RECENT_IPS_MAX:
		var removed := false
		for i in range(recent_ips.size() - 1, -1, -1):
			if not bool(recent_ips[i].get("favorite", false)):
				recent_ips.remove_at(i)
				removed = true
				break
		if not removed:
			break

# --- ДЕНЬГИ ---
func add_coins(amount: int) -> void:
	if amount == 0:
		return
	coins = maxi(0, coins + amount)
	coins_changed.emit(coins)
	if SAVE_COINS:
		save_profile()

func spend_coins(amount: int) -> bool:
	if amount <= 0:
		return true
	if coins < amount:
		return false
	coins -= amount
	coins_changed.emit(coins)
	if SAVE_COINS:
		save_profile()
	return true

func get_coins() -> int:
	return coins

# СБРОС ДАННЫХ
func reset() -> void:
	nickname = ""
	coins = STARTING_COINS
	coins_changed.emit(coins)
	skin = {
		"body_index": 0,
		"head_index": 0,
		"eyes_index": 0,
		"hair_index": 0,
		"clothes_index": 0,
		"hats_index": 0,
		"tail_index": 0
	}

# СОХРАНЕНИЕ ПРОФИЛЯ
func save_profile() -> void:
	var data = {
		"nickname": nickname,
		"skin": skin
	}
	# Монеты не пишем в профиль, пока сохранение денег отключено.
	if SAVE_COINS:
		data["coins"] = coins

	# Превращаем словарь в красивую JSON-строку
	var json_string = JSON.stringify(data, "\t")

	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file:
		file.store_string(json_string)
		file.close()
		print("Персонаж успешно сохранен в файл!")
	else:
		print("ОШИБКА: Не удалось сохранить персонажа.")

# ЗАГРУЗКА ПРОФИЛЯ
func load_profile() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		print("Сохранений не найдено, используем дефолтного персонажа.")
		return

	var file = FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file:
		var json_string = file.get_as_text()
		file.close()

		var json = JSON.new()
		if json.parse(json_string) == OK:
			var data = json.data
			if not data is Dictionary:
				push_warning("GameState: файл профиля повреждён — ожидался объект JSON.")
				return
			# Загружаем ник и скин. Деньги не трогаем, пока SAVE_COINS отключён.
			nickname = str(data.get("nickname", ""))
			var loaded_skin = data.get("skin", skin)
			if loaded_skin is Dictionary:
				skin = loaded_skin
			if SAVE_COINS:
				coins = maxi(0, int(data.get("coins", STARTING_COINS)))
			else:
				coins = STARTING_COINS
			print("Персонаж успешно загружен!")
	else:
		print("ОШИБКА: Не удалось открыть файл сохранения.")

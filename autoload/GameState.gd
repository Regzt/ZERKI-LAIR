extends Node

#   ДАННЫЕ ИГРОКА  
var nickname: String = ""
var shake_strength: float = 6.0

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

# ПУТИ К ФАЙЛАМ
const PARTS_CONFIG_PATH := "res://character_parts.json"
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
	# Проверяем, существует ли файл
	if not FileAccess.file_exists(PARTS_CONFIG_PATH):
		print("ОШИБКА: Файл конфигурации не найден по пути: ", PARTS_CONFIG_PATH)
		return

	# Открываем и читаем файл
	var file = FileAccess.open(PARTS_CONFIG_PATH, FileAccess.READ)
	if not file:
		print("ОШИБКА: Не удалось открыть файл конфигурации.")
		return

	var json_string = file.get_as_text()
	file.close() # Обязательно закрываем файл

	# Парсим JSON
	var json = JSON.new()
	var error = json.parse(json_string)

	if error == OK:
		parts_db = json.data
		print("УСПЕХ: Конфигурация деталей персонажа загружена. Доступные категории: ", parts_db.keys())
	else:
		print("ОШИБКА JSON: ", json.get_error_message(), " в строке ", json.get_error_line())

# СОХРАНЕНИЕ КОНФИГУРАЦИИ ДЕТАЛЕЙ (позиции, размеры и повороты)
func save_parts_config() -> void:
	var file = FileAccess.open(PARTS_CONFIG_PATH, FileAccess.WRITE)
	if file == null:
		push_error("ОШИБКА: Не удалось открыть файл конфигурации для записи: " + PARTS_CONFIG_PATH)
		return

	file.store_string(JSON.stringify(parts_db, "\t"))
	file.close()
	print("Позиции, размеры и повороты деталей сохранены в ", PARTS_CONFIG_PATH)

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

# СБРОС ДАННЫХ
func reset() -> void:
	nickname = ""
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
			# Загружаем ник и скин
			nickname = data.get("nickname", "")
			skin = data.get("skin", skin)
			print("Персонаж успешно загружен!")
	else:
		print("ОШИБКА: Не удалось открыть файл сохранения.")

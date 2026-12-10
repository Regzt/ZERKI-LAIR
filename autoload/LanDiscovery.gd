extends Node

# Автопоиск игры в локальной сети (патчкорд/LAN).
#
# Хост отвечает на UDP-запрос "ZERKI_DISCOVER_V1" своим игровым портом и ником.
# Клиент шлёт запрос на широковещательные адреса и собирает ответы. Это позволяет
# подключаться по кабелю, не зная IP-адрес второй машины и не используя Radmin VPN.

signal scan_finished(hosts: Array)
signal host_started(game_port: int)
signal host_stopped

const PROBE := "ZERKI_DISCOVER_V1"
const REPLY_PREFIX := "ZERKI_HOST_V1|"
const DEFAULT_SCAN_TIME := 2.5
const PROBE_INTERVAL_MS := 400

var _udp: PacketPeerUDP = null
var _is_host := false
var _host_port := 0
var _host_nick := ""
var _host_id := ""
var _scanning := false
var _scan_until := 0
var _scan_next_probe := 0
var _found: Dictionary = {}

func _ready() -> void:
	set_process(true)

func _process(_delta: float) -> void:
	if _udp == null:
		return
	_poll()
	if _scanning:
		var now := Time.get_ticks_msec()
		if now >= _scan_until:
			_scanning = false
			_close_socket_if_idle()
		elif now >= _scan_next_probe:
			_send_probes()

func _exit_tree() -> void:
	if _udp != null:
		_udp.close()
		_udp = null

# --- ХОСТ ---

func start_host(game_port: int, nick: String) -> bool:
	_host_port = game_port
	_host_nick = nick.replace("|", " ").replace("\n", " ").strip_edges()
	if _host_nick.is_empty():
		_host_nick = "host"
	if _host_id.is_empty():
		# Один и тот же хост виден с нескольких интерфейсов — по этому ID
		# клиент склеивает ответы в одну строку.
		_host_id = "%d-%d" % [int(Time.get_unix_time_from_system()), randi()]
	if not _ensure_socket(GameState.DISCOVERY_PORT):
		_is_host = false
		_host_port = 0
		_host_nick = ""
		push_warning("[LAN] Не удалось занять UDP-порт обнаружения %d" % GameState.DISCOVERY_PORT)
		return false
	_is_host = true
	print("[LAN] Обнаружение включено: UDP %d, игровой порт %d" % [GameState.DISCOVERY_PORT, game_port])
	host_started.emit(game_port)
	return true

func stop_host() -> void:
	if not _is_host:
		return
	_is_host = false
	_host_port = 0
	_host_nick = ""
	_host_id = ""
	_close_socket_if_idle()
	print("[LAN] Обнаружение выключено")
	host_stopped.emit()

func is_hosting() -> bool:
	return _is_host

# --- КЛИЕНТ ---

func scan(duration: float = DEFAULT_SCAN_TIME) -> Array:
	if _scanning:
		return []

	_found.clear()
	_scanning = true
	_scan_until = Time.get_ticks_msec() + int(duration * 1000.0)
	_scan_next_probe = 0

	if not _ensure_socket(GameState.DISCOVERY_PORT):
		# Порт 8912 уже занят (например, на этой же машине запущен хост) —
		# для сканирования достаточно любого свободного порта.
		if not _ensure_socket(0):
			_scanning = false
			push_warning("[LAN] Не удалось открыть UDP-сокет для поиска")
			return []

	print("[LAN] Ищу хосты в локальной сети...")
	_send_probes()
	while Time.get_ticks_msec() < _scan_until:
		await get_tree().create_timer(0.1).timeout
		if not is_inside_tree() or not _scanning:
			break
	_scanning = false
	_close_socket_if_idle()

	var hosts: Array = _found.values()
	hosts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("nickname", "")) < String(b.get("nickname", ""))
	)
	print("[LAN] Найдено хостов: %d" % hosts.size())
	scan_finished.emit(hosts)
	return hosts

func stop_scan() -> void:
	if not _scanning:
		return
	_scanning = false
	_close_socket_if_idle()

func is_scanning() -> bool:
	return _scanning

# --- ВНУТРЕННЕЕ ---

func _ensure_socket(bind_port: int) -> bool:
	if _udp != null:
		if bind_port == 0 or _udp.get_local_port() == bind_port:
			return true
		_udp.close()
		_udp = null

	var socket := PacketPeerUDP.new()
	socket.set_broadcast_enabled(true)
	# Явно IPv4: ENet-игра тоже работает по IPv4, а бродкаст нужен для поиска.
	var err := socket.bind(bind_port, "0.0.0.0")
	if err != OK:
		socket.close()
		return false
	socket.set_broadcast_enabled(true)
	_udp = socket
	return true

func _close_socket_if_idle() -> void:
	if _is_host or _scanning:
		return
	if _udp != null:
		_udp.close()
		_udp = null

func _poll() -> void:
	while _udp != null and _udp.get_available_packet_count() > 0:
		var packet := _udp.get_packet()
		var text := packet.get_string_from_utf8()
		var sender_ip := _udp.get_packet_ip()
		var sender_port := _udp.get_packet_port()

		if text == PROBE:
			if _is_host and _host_port > 0:
				var reply := REPLY_PREFIX + str(_host_port) + "|" + _host_id + "|" + _host_nick
				_udp.set_dest_address(sender_ip, sender_port)
				_udp.put_packet(reply.to_utf8_buffer())
		elif text.begins_with(REPLY_PREFIX):
			var rest := text.substr(REPLY_PREFIX.length())
			var parts := rest.split("|", false, 2)
			if parts.is_empty():
				continue
			var game_port := int(parts[0])
			if game_port < 1 or game_port > 65535:
				continue

			# Новый формат: порт|id|ник. Старый: порт|ник.
			var host_id := ""
			var nick := "host"
			if parts.size() >= 3:
				host_id = parts[1]
				nick = parts[2]
			elif parts.size() == 2:
				nick = parts[1]

			var key := host_id if not host_id.is_empty() else "%s|%d" % [nick, game_port]
			if not _found.has(key):
				_found[key] = {
					"address": sender_ip,
					"port": game_port,
					"nickname": nick,
				}
				print("[LAN] Найден хост: %s @ %s:%d" % [nick, sender_ip, game_port])
			else:
				# Тот же хост ответил с другого интерфейса. Оставляем адрес,
				# который с большей вероятностью доступен этому клиенту.
				var entry: Dictionary = _found[key]
				if _address_score(sender_ip) < _address_score(String(entry.get("address", ""))):
					entry["address"] = sender_ip

# Чем меньше число, тем вероятнее, что адрес доступен этому клиенту.
func _address_score(ip: String) -> int:
	if ip.is_empty():
		return 99
	if ip.begins_with("127."):
		return 50
	if ip.begins_with("26."):
		return 40

	var own_networks: Array[String] = []
	for own in GameState.get_local_ipv4_addresses():
		if own.begins_with("26.") or own.begins_with("169.254.") or own.begins_with("127."):
			continue
		own_networks.append(own)

	for own in own_networks:
		if _same_subnet(ip, own, 3):
			return 0
	for own in own_networks:
		if _same_subnet(ip, own, 2):
			return 5

	if ip.begins_with("169.254."):
		return 30
	return 10

func _same_subnet(a: String, b: String, octets: int) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	if pa.size() < 4 or pb.size() < 4:
		return false
	for i in range(octets):
		if pa[i] != pb[i]:
			return false
	return true

func _send_probes() -> void:
	if _udp == null:
		return

	var targets: Array[String] = ["255.255.255.255", "169.254.255.255", "127.0.0.1"]
	for addr in GameState.get_local_ipv4_addresses():
		var parts := addr.split(".")
		if parts.size() != 4:
			continue
		var bcast24 := "%s.%s.%s.255" % [parts[0], parts[1], parts[2]]
		var bcast16 := "%s.%s.255.255" % [parts[0], parts[1]]
		if not targets.has(bcast24):
			targets.append(bcast24)
		if not targets.has(bcast16):
			targets.append(bcast16)

	for target in targets:
		_udp.set_dest_address(target, GameState.DISCOVERY_PORT)
		_udp.put_packet(PROBE.to_utf8_buffer())

	_scan_next_probe = Time.get_ticks_msec() + PROBE_INTERVAL_MS

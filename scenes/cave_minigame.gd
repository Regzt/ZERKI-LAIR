extends Node2D
## Пещера-мини-игра: тёмный хаб с тремя лобби и РПГ-дезматч.
##
## Всё строится в рантайме, чтобы не трогать World.tscn:
##   - вход в пещеру у верхней стены арены;
##   - хаб с 3 арками-лобби и выходом;
##   - три арены (по одной на лобби);
##   - окно лобби (вход по E), отсчёт 15 секунд, HP 125, урон от РПГ 25;
##   - смерть превращает в призрака, парирование и рывок.

# --- Геометрия ---
const ENTRANCE_POS := Vector2(7620.0, -2000.0)
const RETURN_POS := Vector2(7620.0, -1700.0)
const HUB_ORIGIN := Vector2(0.0, 20000.0)
const HUB_HALF := Vector2(900.0, 540.0)
const HUB_ENTRY := Vector2(-430.0, 300.0)
const EXIT_LOCAL := Vector2(0.0, 430.0)
const GATE_OFFSETS: Array = [Vector2(-600.0, -120.0), Vector2(0.0, -205.0), Vector2(600.0, -120.0)]
const ENTER_RADIUS := 245.0
const ARENA_ORIGINS: Array = [Vector2(-4700.0, 29500.0), Vector2(0.0, 29500.0), Vector2(4700.0, 29500.0)]
const ARENA_HALF := Vector2(1700.0, 1100.0)

# --- Правила мини-игры ---
const LOBBY_COUNT := 3
const MAX_LOBBY := 10
## Мини-игру можно запустить и одному: в соло матч стартует сразу.
const MIN_PLAYERS := 1
const START_DELAY := 15.0
const MATCH_TIME := 300.0
const KILL_LIMIT := 10
const MAX_HP := 125
const HIT_DAMAGE := 25
const BLAST_RADIUS := 150.0
const PARRY_DAMAGE := 75
const PARRY_WINDOW := 0.7
const PARRY_COOLDOWN := 1.6
## Слой физики только для стенок арены: призрак проходит сквозь всё, кроме них.
const ARENA_WALL_LAYER := 16

const GATE_COLORS: Array = [
	Color(0.42, 1.0, 0.55),
	Color(0.42, 0.72, 1.0),
	Color(1.0, 0.42, 0.85),
]
const EXIT_COLOR := Color(0.62, 0.95, 0.72)

# --- Сетевое состояние (сервер) ---
var _state: Dictionary = {}
var _lobbies: Array = []
var _kills: Dictionary = {}
var _match_time: Array = [0.0, 0.0, 0.0]
var _parry_until: Dictionary = {}
var _parry_dir: Dictionary = {}
var _parry_ready_at: Dictionary = {}
var _mirror: Dictionary = {}
var _net_accum := 0.0
var _enter_cooldown: Dictionary = {}

# --- Текстуры ---
var _floor_tex: Texture2D
var _rock_tex: Texture2D
var _light_tex: Texture2D
var _cave_lights: Array[PointLight2D] = []

# --- UI ---
var _ui_root: Control = null
var _lobby_window: Panel = null
var _lobby_style: StyleBoxFlat = null
var _lobby_title: Label = null
var _lobby_info: Label = null
var _lobby_list: VBoxContainer = null
var _lobby_countdown: Label = null
var _join_btn: Button = null
var _leave_btn: Button = null
var _current_lobby: int = -1

var _match_hud: Panel = null
var _hp_label: Label = null
var _hp_bar: ProgressBar = null
var _match_info: Label = null
var _abilities_label: Label = null
var _parry_flash: ColorRect = null

var _scoreboard: Panel = null
var _score_list: VBoxContainer = null

var _announce_label: Label = null
var _announce_tween: Tween = null
var _hub_hint: Label = null
var _hub_status: Label = null
var _damage_flash: ColorRect = null
var _gate_labels: Array = []
var _gate_cd_labels: Array = []
var _hub: Node2D = null
var _flash_tween: Tween = null
var _ui_accum := 0.0

func _ready() -> void:
	_build_textures()
	_build_entrance()
	_build_hub()
	for i in LOBBY_COUNT:
		_build_arena(i)
	_build_ui()
	if _lobbies.is_empty():
		for i in LOBBY_COUNT:
			_lobbies.append({"members": [], "cd": START_DELAY, "match": false})
	_apply_quality()
	if not GameSettings.quality_applied.is_connected(_on_quality_changed):
		GameSettings.quality_applied.connect(_on_quality_changed)
	set_process(true)

func _on_quality_changed(_level: String) -> void:
	_apply_quality()

## На слабом железе убираем настоящие источники света: аддитивные орехи
## остаются, а лишние проходы освещения и теней — нет.
func _apply_quality() -> void:
	var low := GameSettings.get_effective_quality() == "low"
	for light in _cave_lights:
		if is_instance_valid(light):
			light.visible = not low

func _process(delta: float) -> void:
	# Без активного peer is_server() тоже true, и серверный тик начинал
	# спамить ошибками get_unique_id() после разрыва соединения.
	if _network_active() and multiplayer.is_server():
		_server_tick(delta)
	_ui_tick(delta)

func _network_active() -> bool:
	if not multiplayer.has_multiplayer_peer():
		return false
	var peer := multiplayer.multiplayer_peer
	return peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

## Клиентская мелочь: закрыть окно лобби, если отошёл от арки или нажал ESC.
func _ui_tick(delta: float) -> void:
	_ui_accum += delta
	if _ui_accum < 0.2:
		return
	_ui_accum = 0.0
	var p := get_tree().get_first_node_in_group("local_player")
	if p == null or not is_instance_valid(p):
		return
	if _lobby_window != null and _lobby_window.visible and _current_lobby >= 0:
		var gate_pos: Vector2 = HUB_ORIGIN + GATE_OFFSETS[_current_lobby]
		if p.global_position.distance_to(gate_pos) > 520.0:
			_close_lobby()
	_update_hub_hint(p)
	_update_abilities(p)

func _nearest_gate(pos: Vector2) -> int:
	var best := -1
	var best_d := ENTER_RADIUS
	for i in LOBBY_COUNT:
		var d := pos.distance_to(HUB_ORIGIN + GATE_OFFSETS[i])
		if d < best_d:
			best_d = d
			best = i
	return best

func _update_hub_hint(p: Node) -> void:
	if _hub_hint == null:
		return
	if _lobby_window != null and _lobby_window.visible:
		_hub_hint.text = "ESC — закрыть окно  ·  E — войти в лобби %d" % (_current_lobby + 1)
		return
	var near := _nearest_gate(p.global_position)
	if near >= 0:
		_hub_hint.text = "E — открыть окно лобби %d" % (near + 1)
	else:
		_hub_hint.text = "Подойди к арке лобби и нажми E"

func _update_abilities(p: Node) -> void:
	if _abilities_label == null:
		return
	var pd: Dictionary = _mirror.get("players", {}).get(str(_my_id()), {})
	if str(pd.get("loc", "world")) != "match":
		return
	if bool(pd.get("dead", false)):
		_abilities_label.text = "👻 ПРИЗРАК · наблюдай за матчем"
		return
	var dash_left := 0.0
	var parry_left := 0.0
	if p.has_method("get_dash_cooldown_left"):
		dash_left = float(p.get_dash_cooldown_left())
	if p.has_method("get_parry_cooldown_left"):
		parry_left = float(p.get_parry_cooldown_left())
	var dash_txt := "готов" if dash_left <= 0.05 else "%.1f c" % dash_left
	var parry_txt := "готово" if parry_left <= 0.05 else "%.1f c" % parry_left
	_abilities_label.text = "ПРОБЕЛ — рывок: %s   ·   E — парирование: %s" % [dash_txt, parry_txt]

func _unhandled_input(event: InputEvent) -> void:
	if SettingsMenu.is_open():
		return
	if _lobby_window != null and _lobby_window.visible and event.is_action_pressed("ui_cancel"):
		_close_lobby()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("interact"):
		var p := get_tree().get_first_node_in_group("local_player")
		if p == null or not is_instance_valid(p):
			return
		if _lobby_window != null and _lobby_window.visible:
			_close_lobby()
			get_viewport().set_input_as_handled()
			return
		var idx := _nearest_gate(p.global_position)
		if idx >= 0:
			_open_lobby(idx)
			get_viewport().set_input_as_handled()

# ==========================================
# СЕРВЕРНАЯ ЛОГИКА
# ==========================================
func _server_tick(delta: float) -> void:
	# Подхватываем всех появившихся игроков.
	for p in get_tree().get_nodes_in_group("players"):
		if not p.name.is_valid_int():
			continue
		var id := int(p.name)
		if not _state.has(id):
			_state[id] = {"loc": "world", "lobby": -1, "hp": MAX_HP, "dead": false}

	var dirty := false
	for i in LOBBY_COUNT:
		var l: Dictionary = _lobbies[i]
		if bool(l.match):
			_match_time[i] = maxf(0.0, float(_match_time[i]) - delta)
			if float(_match_time[i]) <= 0.0:
				_end_match(i, -1)
				dirty = true
			continue
		var n: int = l.members.size()
		if n >= MIN_PLAYERS:
			l.cd = maxf(0.0, float(l.cd) - delta)
			if float(l.cd) <= 0.0:
				_start_match(i)
				dirty = true
		else:
			l.cd = START_DELAY

	_net_accum += delta
	if _net_accum >= 0.35 or dirty:
		_net_accum = 0.0
		_broadcast_state()

func _make_payload() -> Dictionary:
	var players := {}
	for id in _state.keys():
		var d: Dictionary = _state[id]
		players[str(id)] = {
			"loc": str(d.loc),
			"lobby": int(d.lobby),
			"hp": int(d.hp),
			"dead": bool(d.dead),
			"name": _player_name(int(id)),
			"kills": int(_kills.get(id, 0)),
		}
	var lobbies := []
	for i in LOBBY_COUNT:
		var l: Dictionary = _lobbies[i]
		var names := []
		for mid in l.members:
			names.append(_player_name(int(mid)))
		lobbies.append({
			"members": l.members.duplicate(),
			"names": names,
			"cd": float(l.cd),
			"match": bool(l.match),
			"count": l.members.size(),
			"time": float(_match_time[i]),
		})
	return {"players": players, "lobbies": lobbies}

func _broadcast_state() -> void:
	if _lobbies.size() < LOBBY_COUNT:
		return
	var payload := _make_payload()
	if multiplayer.has_multiplayer_peer():
		_rpc_state.rpc(payload)
	else:
		_rpc_state(payload)

@rpc("authority", "call_local", "reliable")
func _rpc_state(payload: Dictionary) -> void:
	_mirror = payload
	_refresh_ui()

func _player_name(id: int) -> String:
	var p := _find_player(id)
	if p != null:
		var nick := str(p.get("my_nick"))
		if not nick.is_empty():
			return nick
	return str(id)

func _find_player(id: int) -> Node:
	var world := get_parent()
	if world == null:
		return null
	return world.get_node_or_null(str(id))

func _my_id() -> int:
	if multiplayer.has_multiplayer_peer():
		return multiplayer.get_unique_id()
	return 1

func _chat(line: String) -> void:
	var log_node := get_parent().get_node_or_null("CanvasLayer/UIRoot/Chatroot/ChatLog")
	if log_node != null:
		log_node.append_text(line + "\n")
		log_node.scroll_to_line(maxi(0, log_node.get_line_count() - 1))

@rpc("authority", "call_local", "reliable")
func _rpc_chat(line: String) -> void:
	_chat(line)

func _chat_all(line: String) -> void:
	if multiplayer.has_multiplayer_peer():
		_rpc_chat.rpc(line)
	else:
		_chat(line)

# ==========================================
# ТЕЛЕПОРТЫ И ПЕРЕХОДЫ
# ==========================================
func request_enter_cave() -> void:
	_send_teleport_request("hub")

func request_exit_cave() -> void:
	_send_teleport_request("exit")

## Принудительный выход из пещеры для кнопки «Выйти» на телефоне:
## не требует стоять у арки выхода и работает прямо из матча.
func request_force_exit() -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_force_exit.rpc_id(1)
	else:
		_server_force_exit(_my_id())

@rpc("any_peer", "reliable")
func _rpc_force_exit() -> void:
	if not multiplayer.is_server():
		return
	_server_force_exit(multiplayer.get_remote_sender_id())

func _server_force_exit(id: int) -> void:
	if not _state.has(id):
		return
	var d: Dictionary = _state[id]
	var old := int(d.lobby)
	var was_match := old >= 0 and bool(_lobbies[old].match)
	if old >= 0:
		_remove_from_lobby(id, old, true)
	d.loc = "world"
	d.lobby = -1
	d.hp = MAX_HP
	d.dead = false
	if was_match and _alive_count(old) <= 1:
		_end_match(old, _last_alive(old))
	_teleport_player(id, RETURN_POS)
	_broadcast_state()

func _send_teleport_request(kind: String) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_teleport_request.rpc_id(1, kind)
	else:
		_server_teleport_request(_my_id(), kind)

@rpc("any_peer", "reliable")
func _rpc_teleport_request(kind: String) -> void:
	if not multiplayer.is_server():
		return
	_server_teleport_request(multiplayer.get_remote_sender_id(), kind)

func _server_teleport_request(id: int, kind: String) -> void:
	if not _state.has(id):
		return
	var p := _find_player(id)
	if p == null:
		return
	var d: Dictionary = _state[id]
	if kind == "hub":
		if p.global_position.distance_to(ENTRANCE_POS) > 700.0:
			return
		d.loc = "hub"
		d.lobby = -1
		d.hp = MAX_HP
		d.dead = false
		_teleport_player(id, HUB_ORIGIN + HUB_ENTRY)
	elif kind == "exit":
		if p.global_position.distance_to(HUB_ORIGIN + EXIT_LOCAL) > 600.0:
			return
		var old := int(d.lobby)
		if old >= 0:
			_remove_from_lobby(id, old, true)
		d.loc = "world"
		d.lobby = -1
		d.hp = MAX_HP
		d.dead = false
		_teleport_player(id, RETURN_POS)
	else:
		return
	_broadcast_state()

func _teleport_player(id: int, pos: Vector2) -> void:
	if multiplayer.has_multiplayer_peer():
		_rpc_teleport.rpc(id, pos)
	else:
		_rpc_teleport(id, pos)

@rpc("authority", "call_local", "reliable")
func _rpc_teleport(id: int, pos: Vector2) -> void:
	var p := _find_player(id)
	if p == null:
		return
	if p.has_method("teleport_to"):
		p.teleport_to(pos)
	if p.has_method("set_respawn_point"):
		p.set_respawn_point(pos)

func _hub_spawn(index: int) -> Vector2:
	var col := (index % 5) - 2
	var row := index / 5
	return HUB_ORIGIN + HUB_ENTRY + Vector2(float(col) * 110.0, float(row) * 110.0 - 40.0)

func _arena_spawn(lobby: int, index: int) -> Vector2:
	var points := [
		Vector2(-1050, -760), Vector2(1050, -760),
		Vector2(-1050, -260), Vector2(1050, -260),
		Vector2(-1050, 260), Vector2(1050, 260),
		Vector2(-1050, 760), Vector2(1050, 760),
		Vector2(0, -900), Vector2(0, 900),
	]
	return ARENA_ORIGINS[lobby] + points[index % points.size()]

# ==========================================
# ЛОББИ
# ==========================================
func request_join(lobby: int) -> void:
	if lobby < 0 or lobby >= LOBBY_COUNT:
		return
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_join.rpc_id(1, lobby)
	else:
		_server_join(_my_id(), lobby)

@rpc("any_peer", "reliable")
func _rpc_join(lobby: int) -> void:
	if not multiplayer.is_server():
		return
	_server_join(multiplayer.get_remote_sender_id(), lobby)

func _server_join(id: int, lobby: int) -> void:
	if lobby < 0 or lobby >= LOBBY_COUNT or not _state.has(id):
		return
	var d: Dictionary = _state[id]
	if str(d.loc) == "match":
		return
	if str(d.loc) == "world":
		return
	var l: Dictionary = _lobbies[lobby]
	if bool(l.match):
		return
	if not l.members.has(id) and l.members.size() >= MAX_LOBBY:
		return
	var old := int(d.lobby)
	if old >= 0 and old != lobby:
		_remove_from_lobby(id, old, false)
	if not l.members.has(id):
		l.members.append(id)
	d.loc = "lobby"
	d.lobby = lobby
	d.hp = MAX_HP
	d.dead = false
	_broadcast_state()

func request_leave() -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_leave.rpc_id(1)
	else:
		_server_leave(_my_id())

@rpc("any_peer", "reliable")
func _rpc_leave() -> void:
	if not multiplayer.is_server():
		return
	_server_leave(multiplayer.get_remote_sender_id())

func _server_leave(id: int) -> void:
	if not _state.has(id):
		return
	var d: Dictionary = _state[id]
	var lobby := int(d.lobby)
	var was_match := str(d.loc) == "match"
	if lobby >= 0:
		_remove_from_lobby(id, lobby, true)
	d.loc = "hub"
	d.lobby = -1
	if was_match:
		_finish_if_one_alive(lobby)
	_broadcast_state()

func _remove_from_lobby(id: int, lobby: int, _announce: bool) -> void:
	if lobby < 0 or lobby >= LOBBY_COUNT:
		return
	var l: Dictionary = _lobbies[lobby]
	l.members.erase(id)
	if l.members.size() < MIN_PLAYERS:
		l.cd = START_DELAY

## Если в матче остался один живой участник — сразу завершаем матч,
## а не ждём таймер до конца раунда.
func _finish_if_one_alive(lobby: int) -> void:
	if lobby < 0 or lobby >= LOBBY_COUNT:
		return
	if not bool(_lobbies[lobby].match):
		return
	if _alive_count(lobby) <= 1:
		_end_match(lobby, _last_alive(lobby))

func on_player_left(id: int) -> void:
	if not multiplayer.is_server():
		return
	var d = _state.get(id)
	var lobby := -1
	if d != null:
		lobby = int(d.lobby)
		if lobby >= 0:
			_remove_from_lobby(id, lobby, true)
	_state.erase(id)
	_kills.erase(id)
	_enter_cooldown.erase(id)
	_parry_until.erase(id)
	_parry_dir.erase(id)
	_parry_ready_at.erase(id)
	_finish_if_one_alive(lobby)
	_broadcast_state()

# ==========================================
# ПАРИРОВАНИЕ
# ==========================================
func request_parry(dir: Vector2) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_parry.rpc_id(1, dir)
	else:
		_server_parry(_my_id(), dir)

@rpc("any_peer", "reliable")
func _rpc_parry(dir: Vector2) -> void:
	if not multiplayer.is_server():
		return
	_server_parry(multiplayer.get_remote_sender_id(), dir)

func _server_parry(id: int, dir: Vector2) -> void:
	var d = _state.get(id)
	if d == null or str(d.loc) != "match" or bool(d.dead):
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now < float(_parry_ready_at.get(id, 0.0)):
		return
	_parry_ready_at[id] = now + PARRY_COOLDOWN
	_parry_until[id] = now + PARRY_WINDOW
	_parry_dir[id] = dir.normalized()
	_fx_parry(id)

func _fx_parry(id: int) -> void:
	if multiplayer.has_multiplayer_peer():
		_rpc_parry_fx.rpc(id)
	else:
		_rpc_parry_fx(id)

@rpc("authority", "call_local", "reliable")
func _rpc_parry_fx(id: int) -> void:
	var p := _find_player(id)
	if p == null:
		return
	_parry_ring(p.global_position + Vector2(0.0, -40.0))
	_float_text(p.global_position + Vector2(0.0, -150.0), "ПАРИРОВАНИЕ", Color(0.55, 0.95, 1.0))
	if id == _my_id():
		_flash_parry()

func _parry_ring(pos: Vector2) -> void:
	var ring := Line2D.new()
	ring.width = 5.0
	ring.default_color = Color(0.6, 0.95, 1.0, 0.95)
	ring.closed = true
	var pts := PackedVector2Array()
	for i in 24:
		var a := TAU * float(i) / 24.0
		pts.append(Vector2(cos(a) * 60.0, sin(a) * 60.0))
	ring.points = pts
	ring.position = pos
	ring.z_index = 40
	add_child(ring)
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(ring, "scale", Vector2(1.7, 1.7), 0.35)
	t.tween_property(ring, "modulate:a", 0.0, 0.35)
	t.chain().tween_callback(ring.queue_free)

# ==========================================
# МАТЧ
# ==========================================
func _start_match(lobby: int) -> void:
	var l: Dictionary = _lobbies[lobby]
	if bool(l.match) or l.members.size() < MIN_PLAYERS:
		return
	l.match = true
	l.cd = 0.0
	_match_time[lobby] = MATCH_TIME
	var members: Array = l.members.duplicate()
	_parry_until.clear()
	_parry_dir.clear()
	_parry_ready_at.clear()
	for index in members.size():
		var id := int(members[index])
		if not _state.has(id):
			continue
		var d: Dictionary = _state[id]
		d.loc = "match"
		d.lobby = lobby
		d.hp = MAX_HP
		d.dead = false
		_kills[id] = 0
		_teleport_player(id, _arena_spawn(lobby, index))
	var msg := "МАТЧ " + str(lobby + 1) + " НАЧАЛСЯ! HP 125 · РПГ -25 · E — парирование · ПРОБЕЛ — рывок"
	_rpc_announce(msg)
	_broadcast_state()

func _end_match(lobby: int, winner: int) -> void:
	var l: Dictionary = _lobbies[lobby]
	if not bool(l.match):
		return
	l.match = false
	var members: Array = l.members.duplicate()
	l.members.clear()
	_match_time[lobby] = 0.0

	if winner < 0:
		var best := -1
		var best_kills := 0
		var tie := false
		for mid in members:
			var k := int(_kills.get(mid, 0))
			if k > best_kills:
				best = int(mid)
				best_kills = k
				tie = false
			elif k == best_kills and k > 0:
				tie = true
		if best > 0 and not tie:
			winner = best

	var msg := "МАТЧ " + str(lobby + 1) + " ОКОНЧЕН — ничья"
	if winner > 0:
		msg = "ПОБЕДА: " + _player_name(winner) + "! Убийств: " + str(int(_kills.get(winner, 0)))
	_rpc_announce(msg)

	for index in members.size():
		var id := int(members[index])
		_parry_until.erase(id)
		_parry_dir.erase(id)
		_parry_ready_at.erase(id)
		if not _state.has(id):
			continue
		var d: Dictionary = _state[id]
		var was_dead := bool(d.dead)
		d.loc = "hub"
		d.lobby = -1
		d.hp = MAX_HP
		d.dead = false
		_teleport_player(id, _hub_spawn(index))
		if was_dead:
			_revive_player(id)
		_kills[id] = 0
	_broadcast_state()

func _revive_player(id: int) -> void:
	var world := get_parent()
	if world != null and world.has_method("revive_after_match"):
		world.revive_after_match(id)

func _arena_at(pos: Vector2) -> int:
	for i in LOBBY_COUNT:
		var c: Vector2 = ARENA_ORIGINS[i]
		if absf(pos.x - c.x) <= ARENA_HALF.x + 400.0 and absf(pos.y - c.y) <= ARENA_HALF.y + 400.0:
			return i
	return -1

func is_rpg_allowed(id: int) -> bool:
	if multiplayer.is_server():
		var d = _state.get(id)
		return d != null and str(d.loc) == "match" and not bool(d.dead)
	var pd: Dictionary = _mirror.get("players", {}).get(str(id), {})
	return str(pd.get("loc", "world")) == "match"

## Локальный игрок находится в пещере (хаб, лобби или матч)?
## Нужно сенсорной кнопке «Выйти», чтобы не показываться в обычном мире.
func is_local_in_cave() -> bool:
	var me := str(_my_id())
	var pd: Dictionary = _mirror.get("players", {}).get(me, {})
	if pd.is_empty() and multiplayer.is_server():
		var d = _state.get(_my_id())
		if d is Dictionary:
			pd = d
	return str(pd.get("loc", "world")) != "world"

## Вызывается сервером из World._apply_blast_after и из отражённой ракеты.
## damage — сколько HP снимает взрыв, allow_parry — можно ли отбить его парированием.
func handle_blast(sender_id: int, impact: Vector2, damage: int = HIT_DAMAGE, allow_parry: bool = true) -> bool:
	if not multiplayer.is_server():
		return false
	var lobby := _arena_at(impact)
	if lobby < 0:
		return false
	if not bool(_lobbies[lobby].match):
		return false

	# Парирование: ближайший живой игрок в окне парирования отбивает ракету.
	if allow_parry:
		var now := Time.get_ticks_msec() / 1000.0
		var parrier := -1
		var parrier_dist := BLAST_RADIUS + 1.0
		for pid in _state.keys():
			var pid_i := int(pid)
			if pid_i == sender_id:
				continue
			var pd: Dictionary = _state[pid_i]
			if str(pd.loc) != "match" or int(pd.lobby) != lobby or bool(pd.dead):
				continue
			if float(_parry_until.get(pid_i, -1.0)) < now:
				continue
			var pp := _find_player(pid_i)
			if pp == null:
				continue
			var dist: float = pp.global_position.distance_to(impact)
			if dist <= BLAST_RADIUS and dist < parrier_dist:
				parrier_dist = dist
				parrier = pid_i
		if parrier >= 0:
			_reflect_blast(parrier, sender_id, impact)
			return true

	var victims: Array = []
	for pid in _state.keys():
		var id := int(pid)
		if id == sender_id:
			continue
		var d: Dictionary = _state[id]
		if str(d.loc) != "match" or int(d.lobby) != lobby or bool(d.dead):
			continue
		var p := _find_player(id)
		if p == null or bool(p.get("is_dead")):
			continue
		if p.global_position.distance_to(impact) <= BLAST_RADIUS:
			victims.append(id)
	for vid in victims:
		_damage(int(vid), sender_id, lobby, damage)
	return true

## Отражение: летит от парировавшего в его направлении движения и бьёт на 75 HP.
func _reflect_blast(parrier: int, attacker: int, impact: Vector2) -> void:
	_parry_until.erase(parrier)
	var pp := _find_player(parrier)
	var ap := _find_player(attacker)
	var dir: Vector2 = _parry_dir.get(parrier, Vector2.ZERO)
	if dir.length() < 0.01:
		if pp != null and ap != null:
			dir = (ap.global_position - pp.global_position).normalized()
		else:
			dir = Vector2.RIGHT
	var from := impact
	if pp != null:
		from = pp.global_position + Vector2(0.0, -30.0)
	var world := get_parent()
	if world != null and world.has_method("reflect_rocket"):
		world.reflect_rocket(parrier, from, dir)

func _alive_count(lobby: int) -> int:
	var n := 0
	for pid in _state.keys():
		var d: Dictionary = _state[pid]
		if str(d.loc) == "match" and int(d.lobby) == lobby and not bool(d.dead):
			n += 1
	return n

func _last_alive(lobby: int) -> int:
	for pid in _state.keys():
		var d: Dictionary = _state[pid]
		if str(d.loc) == "match" and int(d.lobby) == lobby and not bool(d.dead):
			return int(pid)
	return -1

func _damage(victim_id: int, attacker_id: int, lobby: int, amount: int = HIT_DAMAGE) -> void:
	if lobby < 0 or lobby >= LOBBY_COUNT or not bool(_lobbies[lobby].match):
		return
	if not _state.has(victim_id):
		return
	var d: Dictionary = _state[victim_id]
	if str(d.loc) != "match" or int(d.lobby) != lobby or bool(d.dead):
		return
	var hp: int = maxi(0, int(d.hp) - amount)
	d.hp = hp
	if hp <= 0:
		d.dead = true
		# attacker_id < 0 — «без стрелка» (например, взрыв из чата):
		# такое убийство никому не засчитываем.
		var kills := 0
		if attacker_id >= 0:
			kills = int(_kills.get(attacker_id, 0)) + 1
			_kills[attacker_id] = kills
		var world := get_parent()
		if world != null and world.has_method("broadcast_minigame_kill"):
			world.broadcast_minigame_kill(victim_id, attacker_id)
		_fx_kill(victim_id, attacker_id)
		# Последний живой забирает победу.
		if _alive_count(lobby) <= 1:
			_end_match(lobby, _last_alive(lobby))
			return
		if kills >= KILL_LIMIT:
			_end_match(lobby, attacker_id)
			return
	else:
		_fx_damage(victim_id, amount)
	_broadcast_state()

func _fx_damage(victim_id: int, amount: int) -> void:
	if multiplayer.has_multiplayer_peer():
		_rpc_damage_fx.rpc(victim_id, amount)
	else:
		_rpc_damage_fx(victim_id, amount)

@rpc("authority", "call_local", "unreliable")
func _rpc_damage_fx(victim_id: int, amount: int) -> void:
	var p := _find_player(victim_id)
	if p == null:
		return
	_float_text(p.global_position + Vector2(0.0, -110.0), "-" + str(amount), Color(1.0, 0.32, 0.28))
	if victim_id == _my_id():
		_flash_damage()

func _fx_kill(victim_id: int, attacker_id: int) -> void:
	if multiplayer.has_multiplayer_peer():
		_rpc_kill_fx.rpc(victim_id, attacker_id)
	else:
		_rpc_kill_fx(victim_id, attacker_id)

@rpc("authority", "call_local", "reliable")
func _rpc_kill_fx(victim_id: int, attacker_id: int) -> void:
	var v := _find_player(victim_id)
	if v != null:
		_float_text(v.global_position + Vector2(0.0, -140.0), "УБИТ", Color(1.0, 0.85, 0.35))

func on_player_revived(id: int) -> void:
	if not multiplayer.is_server():
		return
	var d = _state.get(id)
	if d == null:
		return
	d.dead = false
	d.hp = MAX_HP
	if str(d.loc) == "match":
		var lobby := int(d.lobby)
		if lobby >= 0 and lobby < LOBBY_COUNT:
			var index: int = _lobbies[lobby].members.find(id)
			_teleport_player(id, _arena_spawn(lobby, maxi(index, 0)))
	_broadcast_state()

## Хук для тестов: сервер сам сажает игрока в лобби.
func debug_join(id: int, lobby: int) -> void:
	if not multiplayer.is_server():
		return
	if not _state.has(id):
		_state[id] = {"loc": "hub", "lobby": -1, "hp": MAX_HP, "dead": false}
	_state[id].loc = "hub"
	_server_join(id, lobby)

func debug_set_countdown(lobby: int, seconds: float) -> void:
	if multiplayer.is_server() and lobby >= 0 and lobby < LOBBY_COUNT:
		_lobbies[lobby].cd = seconds

# ==========================================
# ТЕКСТУРЫ
# ==========================================
func _build_textures() -> void:
	_light_tex = _make_light_texture()
	_floor_tex = _make_floor_texture()
	_rock_tex = _make_rock_texture()

func _make_light_texture() -> Texture2D:
	var size := 256
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(float(x) - 128.0, float(y) - 128.0).length() / 128.0
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, pow(a, 2.0)))
	return ImageTexture.create_from_image(img)

func _make_floor_texture() -> Texture2D:
	var noise := FastNoiseLite.new()
	noise.seed = 1337
	noise.frequency = 0.028
	noise.fractal_octaves = 4
	var detail := FastNoiseLite.new()
	detail.seed = 99
	detail.frequency = 0.22
	var img := Image.create_empty(256, 256, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	for y in 256:
		for x in 256:
			var n := (noise.get_noise_2d(float(x), float(y)) + 1.0) * 0.5
			var d := (detail.get_noise_2d(float(x), float(y)) + 1.0) * 0.5
			var c := Color(0.34, 0.29, 0.44).lerp(Color(0.58, 0.48, 0.68), n)
			c = c.darkened(d * 0.22)
			if rng.randf() < 0.02:
				c = c.darkened(0.30)
			elif rng.randf() < 0.02:
				c = c.lightened(0.16)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _make_rock_texture() -> Texture2D:
	var w := 128
	var h := 112
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var radii: Array = []
	for i in 12:
		radii.append(rng.randf_range(0.80, 1.0))
	for y in h:
		for x in w:
			var nx := (float(x) - float(w) * 0.5) / (float(w) * 0.5)
			var ny := (float(y) - float(h) * 0.5) / (float(h) * 0.5)
			var ang := atan2(ny, nx)
			var idx := int(fposmod(ang, TAU) / TAU * 12.0) % 12
			var radius: float = radii[idx]
			var dist := sqrt(nx * nx + ny * ny)
			if dist <= radius:
				var shade := clampf(1.0 - ny * 0.40 - dist * 0.28, 0.0, 1.0)
				var c := Color(0.30, 0.26, 0.38).lerp(Color(0.62, 0.56, 0.74), shade)
				var edge := clampf((radius - dist) * 8.0, 0.0, 1.0)
				c = c.lerp(Color(0.14, 0.11, 0.19), 1.0 - edge)
				img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

# ==========================================
# ВИЗУАЛ: ОБЩИЕ ЭЛЕМЕНТЫ
# ==========================================
func _make_floor(parent: Node, center: Vector2, size: Vector2, tint: Color) -> void:
	var sp := Sprite2D.new()
	sp.texture = _floor_tex
	sp.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	sp.region_enabled = true
	sp.region_rect = Rect2(Vector2.ZERO, size)
	sp.centered = false
	sp.position = center - size * 0.5
	sp.z_index = -20
	sp.modulate = tint
	parent.add_child(sp)

func _make_rock(parent: Node, pos: Vector2, rock_scale: Vector2, rot: float, tint: Color, z: int = -5) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = _rock_tex
	sp.position = pos
	sp.rotation = rot
	sp.scale = rock_scale
	sp.modulate = tint
	sp.z_index = z
	parent.add_child(sp)
	return sp

func _make_light(parent: Node, pos: Vector2, color: Color, energy: float, light_scale: float, with_shadows: bool = false) -> PointLight2D:
	var light := PointLight2D.new()
	light.texture = _light_tex
	light.color = color
	light.energy = energy
	light.texture_scale = light_scale
	light.blend_mode = Light2D.BLEND_MODE_ADD
	light.shadow_enabled = with_shadows
	light.shadow_color = Color(0.0, 0.0, 0.0, 0.6)
	light.shadow_filter = Light2D.SHADOW_FILTER_PCF5
	light.shadow_filter_smooth = 2.0
	light.position = pos
	parent.add_child(light)
	_cave_lights.append(light)
	return light

## Мягкое аддитивное пятно: подсветка пола без настоящего источника света.
func _make_glow(parent: Node, pos: Vector2, color: Color, alpha: float, glow_scale: float, z: int = -18) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = _light_tex
	sp.position = pos
	sp.scale = Vector2.ONE * glow_scale
	sp.modulate = Color(color.r, color.g, color.b, alpha)
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	mat.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	sp.material = mat
	sp.z_index = z
	parent.add_child(sp)
	return sp

func _make_label(parent: Node, pos: Vector2, size: Vector2, text: String, font_size: int, color: Color = Color(1, 1, 1)) -> Label:
	var lbl := Label.new()
	lbl.position = pos
	lbl.size = size
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0.03, 0.02, 0.05, 1))
	lbl.add_theme_constant_override("outline_size", 8)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.z_index = 8
	parent.add_child(lbl)
	return lbl

func _add_box_collision(parent: Node, center: Vector2, size: Vector2, layer: int = 1) -> void:
	var body := StaticBody2D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.position = center
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	parent.add_child(body)

func _add_circle_collision(parent: Node, center: Vector2, radius: float) -> void:
	var body := StaticBody2D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = center
	var cs := CollisionShape2D.new()
	var shape := CircleShape2D.new()
	shape.radius = radius
	cs.shape = shape
	body.add_child(cs)
	parent.add_child(body)

func _arch_points(width: float, height: float, y_off: float, steps: int = 24) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in steps + 1:
		var a := PI + PI * float(i) / float(steps)
		pts.append(Vector2(cos(a) * width, sin(a) * height + y_off))
	return pts

# ==========================================
# ВХОД В ПЕЩЕРУ (В МИРЕ)
# ==========================================
func _build_entrance() -> void:
	var root := Node2D.new()
	root.name = "CaveEntrance"
	root.position = ENTRANCE_POS
	# Вход живёт прямо в мире: так y-sort корректно ставит игрока перед аркой.
	var host := get_parent()
	if host == null:
		host = self
	host.add_child(root)

	# Тёмное пятно под входом, чтобы арка читалась на фиолетовой земле.
	var halo := Sprite2D.new()
	halo.texture = _light_tex
	halo.position = Vector2(0, 40)
	halo.scale = Vector2(6.2, 5.2)
	halo.modulate = Color(0.30, 0.10, 0.52, 0.55)
	halo.z_index = -2
	root.add_child(halo)

	var glow := Polygon2D.new()
	glow.polygon = _arch_points(186.0, 224.0, 20.0)
	glow.color = Color(0.62, 0.28, 0.95, 0.30)
	glow.z_index = -3
	root.add_child(glow)

	var mouth := Polygon2D.new()
	mouth.polygon = _arch_points(158.0, 192.0, 20.0)
	mouth.color = Color(0.015, 0.008, 0.03, 1.0)
	root.add_child(mouth)

	var rocks := [
		[Vector2(-212, 40), Vector2(1.5, 1.7), -0.18],
		[Vector2(212, 40), Vector2(1.5, 1.7), 0.18],
		[Vector2(-196, -86), Vector2(1.35, 1.45), -0.45],
		[Vector2(196, -86), Vector2(1.35, 1.45), 0.45],
		[Vector2(-136, -190), Vector2(1.15, 1.25), -0.85],
		[Vector2(136, -190), Vector2(1.15, 1.25), 0.85],
		[Vector2(0, -244), Vector2(1.5, 1.1), 0.0],
	]
	for r in rocks:
		_make_rock(root, r[0], r[1], r[2], Color(1.25, 0.72, 1.15), 0)

	var rim := Line2D.new()
	rim.width = 14.0
	rim.default_color = Color(0.86, 0.48, 1.0, 1.0)
	rim.joint_mode = Line2D.LINE_JOINT_ROUND
	rim.points = _arch_points(172.0, 208.0, 20.0)
	root.add_child(rim)

	var rim_inner := Line2D.new()
	rim_inner.width = 5.0
	rim_inner.default_color = Color(1.0, 0.86, 1.0, 0.85)
	rim_inner.joint_mode = Line2D.LINE_JOINT_ROUND
	rim_inner.points = _arch_points(160.0, 194.0, 20.0)
	rim_inner.z_index = 0
	root.add_child(rim_inner)

	_make_light(root, Vector2(0, -20), Color(0.72, 0.38, 1.0), 1.5, 2.2)
	_make_glow(root, Vector2(0, -30), Color(0.66, 0.34, 1.0), 0.20, 2.2, -1)

	var title := _make_label(root, Vector2(-240, -364), Vector2(480, 64), "ПЕЩЕРА", 42, Color(0.94, 0.82, 1.0))
	title.add_theme_constant_override("outline_size", 14)
	_make_label(root, Vector2(-260, -306), Vector2(520, 36), "РПГ-ДЕЗМАТЧ · 3 ЛОББИ", 19, Color(0.86, 0.82, 0.98))

	var arrow := _make_label(root, Vector2(-40, -272), Vector2(80, 40), "▼", 34, Color(0.86, 0.62, 1.0))
	var tw := create_tween().set_loops()
	tw.tween_property(arrow, "position:y", -258.0, 0.8).set_trans(Tween.TRANS_SINE)
	tw.tween_property(arrow, "position:y", -276.0, 0.8).set_trans(Tween.TRANS_SINE)

	var blink := create_tween().set_loops()
	blink.tween_property(glow, "modulate:a", 0.45, 1.4)
	blink.tween_property(glow, "modulate:a", 1.0, 1.4)

	var area := Area2D.new()
	area.name = "EnterArea"
	area.collision_layer = 0
	area.collision_mask = 3
	var cs := CollisionShape2D.new()
	var circ := CircleShape2D.new()
	circ.radius = 155.0
	cs.shape = circ
	cs.position = Vector2(0, 0)
	area.add_child(cs)
	root.add_child(area)
	area.body_entered.connect(_on_entrance_body_entered)

func _on_entrance_body_entered(body: Node) -> void:
	if not body.is_in_group("local_player"):
		return
	var now := Time.get_ticks_msec() / 1000.0
	var id := _my_id()
	if float(_enter_cooldown.get(id, 0.0)) > now:
		return
	_enter_cooldown[id] = now + 2.0
	request_enter_cave()

# ==========================================
# ХАБ
# ==========================================
func _build_hub() -> void:
	var hub := Node2D.new()
	hub.name = "CaveHub"
	hub.position = HUB_ORIGIN
	add_child(hub)
	_hub = hub

	_make_floor(hub, Vector2.ZERO, (HUB_HALF + Vector2(420, 420)) * 2.0, Color(0.88, 0.82, 1.0))
	_make_glow(hub, Vector2(0, 120), Color(0.75, 0.62, 1.0), 0.16, 5.8)
	_make_glow(hub, Vector2(-600, -150), Color(0.55, 1.0, 0.65), 0.10, 2.8)
	_make_glow(hub, Vector2(600, -150), Color(1.0, 0.6, 0.9), 0.10, 2.8)

	# Каменная стена по эллипсу.
	var count := 46
	for i in count:
		var a := TAU * float(i) / float(count)
		var pos := Vector2(cos(a) * (HUB_HALF.x + 30.0), sin(a) * (HUB_HALF.y + 30.0))
		var sc := Vector2(randf_range(1.0, 1.45), randf_range(1.1, 1.7))
		_make_rock(hub, pos, sc, a + PI * 0.5 + randf_range(-0.2, 0.2),
			Color(1.15, 0.78, 1.15).darkened(randf_range(0.0, 0.3)))

	var body := StaticBody2D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var poly := CollisionPolygon2D.new()
	poly.build_mode = CollisionPolygon2D.BUILD_SEGMENTS
	var pts := PackedVector2Array()
	for i in 64:
		var a := TAU * float(i) / float(64)
		pts.append(Vector2(cos(a) * (HUB_HALF.x + 24.0), sin(a) * (HUB_HALF.y + 24.0)))
	poly.polygon = pts
	body.add_child(poly)
	hub.add_child(body)

	_make_light(hub, Vector2(0, 120), Color(0.88, 0.80, 1.0), 0.9, 4.2)
	_make_light(hub, Vector2(-560, -100), Color(0.5, 1.0, 0.6), 0.55, 2.4)
	_make_light(hub, Vector2(560, -100), Color(1.0, 0.55, 0.9), 0.55, 2.4)

	for i in LOBBY_COUNT:
		_build_gate(i)
	_build_exit_gate()

func _build_gate(idx: int) -> void:
	var color: Color = GATE_COLORS[idx]
	var gate := Node2D.new()
	gate.name = "Gate%d" % (idx + 1)
	gate.position = GATE_OFFSETS[idx]
	_hub.add_child(gate)

	var glow := Polygon2D.new()
	glow.polygon = _arch_points(74.0, 96.0, 10.0)
	glow.color = Color(color.r, color.g, color.b, 0.34)
	glow.z_index = -3
	gate.add_child(glow)

	# Тёмный проём: арка должна читаться как вход, а не как неоновый контур.
	var door := Polygon2D.new()
	door.polygon = _arch_points(62.0, 82.0, 10.0)
	door.color = Color(0.035, 0.025, 0.055, 1.0)
	gate.add_child(door)

	_make_rock(gate, Vector2(-92, 16), Vector2(0.8, 1.45), -0.12, Color(0.78, 0.74, 0.86), 0)
	_make_rock(gate, Vector2(92, 16), Vector2(0.8, 1.45), 0.12, Color(0.78, 0.74, 0.86), 0)

	var rim := Line2D.new()
	rim.width = 8.0
	rim.default_color = color
	rim.joint_mode = Line2D.LINE_JOINT_ROUND
	rim.points = _arch_points(82.0, 104.0, 10.0)
	rim.z_index = 1
	gate.add_child(rim)

	_make_light(gate, Vector2(0, 10), color, 1.5, 1.5)

	var lbl := _make_label(gate, Vector2(-140, -196), Vector2(280, 64),
		"ЛОББИ %d\n0/10" % (idx + 1), 24, color)
	_gate_labels.append(lbl)
	var cd := _make_label(gate, Vector2(-140, -130), Vector2(280, 30), "", 16, Color(1.0, 0.9, 0.6))
	_gate_cd_labels.append(cd)

	var tw := create_tween().set_loops()
	tw.tween_property(rim, "modulate:a", 0.45, 1.1)
	tw.tween_property(rim, "modulate:a", 1.0, 1.1)

func _build_exit_gate() -> void:
	var gate := Node2D.new()
	gate.name = "ExitGate"
	gate.position = EXIT_LOCAL
	_hub.add_child(gate)

	var glow := Polygon2D.new()
	glow.polygon = _arch_points(64.0, 78.0, 10.0)
	glow.color = Color(EXIT_COLOR.r, EXIT_COLOR.g, EXIT_COLOR.b, 0.24)
	glow.z_index = -3
	gate.add_child(glow)

	var door := Polygon2D.new()
	door.polygon = _arch_points(54.0, 66.0, 10.0)
	door.color = Color(0.05, 0.05, 0.04, 1.0)
	gate.add_child(door)

	_make_rock(gate, Vector2(-78, 12), Vector2(0.7, 1.2), -0.15, Color(0.72, 0.7, 0.74), 0)
	_make_rock(gate, Vector2(78, 12), Vector2(0.7, 1.2), 0.15, Color(0.72, 0.7, 0.74), 0)

	var rim := Line2D.new()
	rim.width = 6.0
	rim.default_color = EXIT_COLOR
	rim.joint_mode = Line2D.LINE_JOINT_ROUND
	rim.points = _arch_points(70.0, 84.0, 10.0)
	gate.add_child(rim)

	_make_light(gate, Vector2(0, 10), EXIT_COLOR, 0.65, 1.2)
	_make_label(gate, Vector2(-120, -130), Vector2(240, 40), "ВЫХОД В МИР", 20, EXIT_COLOR)

	var area := Area2D.new()
	area.collision_layer = 0
	area.collision_mask = 3
	var cs := CollisionShape2D.new()
	var circ := CircleShape2D.new()
	circ.radius = 92.0
	cs.shape = circ
	cs.position = Vector2(0, 16)
	area.add_child(cs)
	gate.add_child(area)
	area.body_entered.connect(_on_exit_body_entered)

func _on_exit_body_entered(body: Node) -> void:
	if not body.is_in_group("local_player"):
		return
	request_exit_cave()

# ==========================================
# АРЕНЫ
# ==========================================
func _build_arena(idx: int) -> void:
	var arena := Node2D.new()
	arena.name = "Arena%d" % (idx + 1)
	arena.position = ARENA_ORIGINS[idx]
	add_child(arena)

	_make_floor(arena, Vector2.ZERO, (ARENA_HALF + Vector2(220, 220)) * 2.0, Color(0.86, 0.78, 0.96))
	_make_glow(arena, Vector2.ZERO, Color(0.85, 0.7, 1.0), 0.14, 6.4)
	for gpos in [Vector2(-900, -520), Vector2(900, -520), Vector2(-900, 520), Vector2(900, 520)]:
		_make_glow(arena, gpos, Color(1.0, 0.72, 0.5), 0.10, 2.2)

	# Стены-камни по периметру.
	var per_x := int(ARENA_HALF.x * 2.0 / 150.0)
	for i in per_x + 1:
		var x := -ARENA_HALF.x + float(i) * 150.0
		_make_rock(arena, Vector2(x, -ARENA_HALF.y - 30.0), Vector2(1.2, 1.2), randf_range(-0.2, 0.2), Color(0.66, 0.58, 0.7))
		_make_rock(arena, Vector2(x, ARENA_HALF.y + 30.0), Vector2(1.2, 1.2), randf_range(-0.2, 0.2), Color(0.66, 0.58, 0.7))
	var per_y := int(ARENA_HALF.y * 2.0 / 150.0)
	for i in per_y + 1:
		var y := -ARENA_HALF.y + float(i) * 150.0
		_make_rock(arena, Vector2(-ARENA_HALF.x - 30.0, y), Vector2(1.2, 1.2), randf_range(-0.2, 0.2), Color(0.66, 0.58, 0.7))
		_make_rock(arena, Vector2(ARENA_HALF.x + 30.0, y), Vector2(1.2, 1.2), randf_range(-0.2, 0.2), Color(0.66, 0.58, 0.7))

	var thickness := 220.0
	_add_box_collision(arena, Vector2(0, -ARENA_HALF.y - thickness * 0.5), Vector2(ARENA_HALF.x * 2.0 + thickness * 2.0, thickness), ARENA_WALL_LAYER)
	_add_box_collision(arena, Vector2(0, ARENA_HALF.y + thickness * 0.5), Vector2(ARENA_HALF.x * 2.0 + thickness * 2.0, thickness), ARENA_WALL_LAYER)
	_add_box_collision(arena, Vector2(-ARENA_HALF.x - thickness * 0.5, 0), Vector2(thickness, ARENA_HALF.y * 2.0), ARENA_WALL_LAYER)
	_add_box_collision(arena, Vector2(ARENA_HALF.x + thickness * 0.5, 0), Vector2(thickness, ARENA_HALF.y * 2.0), ARENA_WALL_LAYER)

	# Укрытия.
	for off in [Vector2(-560, -380), Vector2(560, 380), Vector2(-560, 460), Vector2(560, -460)]:
		_make_rock(arena, off, Vector2(2.1, 1.8), randf_range(0.0, TAU), Color(0.58, 0.5, 0.62), 0)
		_add_circle_collision(arena, off, 105.0)
		_make_light(arena, off + Vector2(0, -40), Color(1.0, 0.55, 0.35), 0.55, 1.0)

	_make_light(arena, Vector2.ZERO, Color(0.9, 0.8, 1.0), 1.0, 4.6)
	_make_light(arena, Vector2(-ARENA_HALF.x + 260, -ARENA_HALF.y + 220), Color(0.75, 0.85, 1.0), 0.8, 2.4)
	_make_light(arena, Vector2(ARENA_HALF.x - 260, ARENA_HALF.y - 220), Color(1.0, 0.6, 0.7), 0.8, 2.4)

	var ring := Line2D.new()
	ring.width = 5.0
	ring.default_color = Color(0.8, 0.4, 1.0, 0.35)
	ring.closed = true
	var rp := PackedVector2Array()
	for i in 40:
		var a := TAU * float(i) / 40.0
		rp.append(Vector2(cos(a) * 240.0, sin(a) * 170.0))
	ring.points = rp
	ring.z_index = -10
	arena.add_child(ring)

	_make_label(arena, Vector2(-260, -ARENA_HALF.y + 60), Vector2(520, 70),
		"АРЕНА %d" % (idx + 1), 30, Color(0.92, 0.82, 1.0))

# ==========================================
# UI
# ==========================================
## Без неоновой обводки: только спокойная полупрозрачная подложка.
func _panel_style(_border: Color, bg: Color = Color(0.07, 0.05, 0.11, 0.94)) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(10)
	style.set_content_margin_all(8)
	return style

func _build_ui() -> void:
	var root := get_parent().get_node_or_null("CanvasLayer/UIRoot")
	if root == null:
		return
	_ui_root = root

	_damage_flash = ColorRect.new()
	_damage_flash.name = "CaveDamageFlash"
	_damage_flash.color = Color(0.75, 0.05, 0.12, 0.0)
	_damage_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_damage_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(_damage_flash)

	_parry_flash = ColorRect.new()
	_parry_flash.name = "CaveParryFlash"
	_parry_flash.color = Color(0.35, 0.85, 1.0, 0.0)
	_parry_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_parry_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(_parry_flash)

	_build_lobby_window(root)
	_build_match_hud(root)
	_build_scoreboard(root)
	_build_announce(root)

	_hub_hint = Label.new()
	_hub_hint.name = "CaveHubHint"
	_hub_hint.text = "Подойди к арке лобби и нажми E"
	_hub_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hub_hint.add_theme_font_size_override("font_size", 16)
	_hub_hint.add_theme_color_override("font_color", Color(0.85, 0.82, 0.95))
	_hub_hint.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_hub_hint.add_theme_constant_override("outline_size", 5)
	_hub_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hub_hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_hub_hint.offset_left = -400.0
	_hub_hint.offset_top = -100.0
	_hub_hint.offset_right = 400.0
	_hub_hint.offset_bottom = -66.0
	_hub_hint.visible = false
	root.add_child(_hub_hint)

	_hub_status = Label.new()
	_hub_status.name = "CaveHubStatus"
	_hub_status.text = ""
	_hub_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hub_status.add_theme_font_size_override("font_size", 19)
	_hub_status.add_theme_color_override("font_color", Color(1.0, 0.86, 0.55))
	_hub_status.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_hub_status.add_theme_constant_override("outline_size", 6)
	_hub_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hub_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_hub_status.offset_left = -400.0
	_hub_status.offset_top = -138.0
	_hub_status.offset_right = 400.0
	_hub_status.offset_bottom = -100.0
	_hub_status.visible = false
	root.add_child(_hub_status)

func _build_lobby_window(root: Control) -> void:
	_lobby_window = Panel.new()
	_lobby_window.name = "CaveLobbyWindow"
	_lobby_window.visible = false
	_lobby_window.mouse_filter = Control.MOUSE_FILTER_STOP
	_lobby_style = _panel_style(GATE_COLORS[0])
	_lobby_window.add_theme_stylebox_override("panel", _lobby_style)
	_lobby_window.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_lobby_window.offset_left = 40.0
	_lobby_window.offset_top = -236.0
	_lobby_window.offset_right = 464.0
	_lobby_window.offset_bottom = 236.0
	root.add_child(_lobby_window)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	_lobby_window.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	_lobby_title = Label.new()
	_lobby_title.text = "ЛОББИ 1"
	_lobby_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lobby_title.add_theme_font_size_override("font_size", 26)
	_lobby_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_lobby_title.add_theme_constant_override("outline_size", 6)
	box.add_child(_lobby_title)

	_lobby_info = Label.new()
	_lobby_info.text = "Игроки: 0 / 10"
	_lobby_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lobby_info.add_theme_font_size_override("font_size", 15)
	_lobby_info.add_theme_color_override("font_color", Color(0.8, 0.78, 0.9))
	box.add_child(_lobby_info)

	box.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 210)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)

	_lobby_list = VBoxContainer.new()
	_lobby_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lobby_list.add_theme_constant_override("separation", 4)
	scroll.add_child(_lobby_list)

	_lobby_countdown = Label.new()
	_lobby_countdown.text = "Ждём игроков"
	_lobby_countdown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lobby_countdown.add_theme_font_size_override("font_size", 17)
	_lobby_countdown.add_theme_color_override("font_color", Color(1.0, 0.88, 0.6))
	box.add_child(_lobby_countdown)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	box.add_child(buttons)

	_join_btn = Button.new()
	_join_btn.text = "ВОЙТИ"
	_join_btn.custom_minimum_size = Vector2(0, 36)
	_join_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_join_btn.pressed.connect(_on_join_pressed)
	buttons.add_child(_join_btn)

	_leave_btn = Button.new()
	_leave_btn.text = "ВЫЙТИ"
	_leave_btn.custom_minimum_size = Vector2(0, 36)
	_leave_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_leave_btn.pressed.connect(_on_leave_pressed)
	buttons.add_child(_leave_btn)

	var close_btn := Button.new()
	close_btn.text = "ЗАКРЫТЬ"
	close_btn.custom_minimum_size = Vector2(0, 36)
	close_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn.pressed.connect(_on_close_lobby_pressed)
	buttons.add_child(close_btn)

func _build_match_hud(root: Control) -> void:
	_match_hud = Panel.new()
	_match_hud.name = "CaveMatchHud"
	_match_hud.visible = false
	_match_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_match_hud.add_theme_stylebox_override("panel", _panel_style(Color(0.95, 0.32, 0.32)))
	_match_hud.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_match_hud.offset_left = -250.0
	_match_hud.offset_top = 12.0
	_match_hud.offset_right = 250.0
	_match_hud.offset_bottom = 144.0
	root.add_child(_match_hud)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	_match_hud.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)

	_hp_label = Label.new()
	_hp_label.text = "HP 125 / 125"
	_hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_label.add_theme_font_size_override("font_size", 20)
	_hp_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_hp_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_hp_label.add_theme_constant_override("outline_size", 5)
	box.add_child(_hp_label)

	_hp_bar = ProgressBar.new()
	_hp_bar.show_percentage = false
	_hp_bar.min_value = 0.0
	_hp_bar.max_value = float(MAX_HP)
	_hp_bar.value = float(MAX_HP)
	_hp_bar.custom_minimum_size = Vector2(0, 16)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.06, 0.04, 0.07, 0.95)
	bg.set_corner_radius_all(5)
	_hp_bar.add_theme_stylebox_override("background", bg)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.88, 0.16, 0.22, 1.0)
	fill.set_corner_radius_all(5)
	_hp_bar.add_theme_stylebox_override("fill", fill)
	box.add_child(_hp_bar)

	_match_info = Label.new()
	_match_info.text = "Убийств: 0 · Лобби 1 · 5:00"
	_match_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_match_info.add_theme_font_size_override("font_size", 14)
	_match_info.add_theme_color_override("font_color", Color(0.88, 0.85, 0.95))
	box.add_child(_match_info)

	_abilities_label = Label.new()
	_abilities_label.text = "ПРОБЕЛ — рывок: готов   ·   E — парирование: готово"
	_abilities_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_abilities_label.add_theme_font_size_override("font_size", 12)
	_abilities_label.add_theme_color_override("font_color", Color(0.72, 0.9, 1.0))
	_abilities_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_abilities_label.add_theme_constant_override("outline_size", 3)
	box.add_child(_abilities_label)

func _build_scoreboard(root: Control) -> void:
	_scoreboard = Panel.new()
	_scoreboard.name = "CaveScoreboard"
	_scoreboard.visible = false
	_scoreboard.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scoreboard.add_theme_stylebox_override("panel", _panel_style(Color(0.7, 0.5, 0.95), Color(0.07, 0.05, 0.11, 0.82)))
	_scoreboard.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_scoreboard.offset_left = -272.0
	_scoreboard.offset_top = 12.0
	_scoreboard.offset_right = -14.0
	_scoreboard.offset_bottom = 300.0
	root.add_child(_scoreboard)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	_scoreboard.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	margin.add_child(box)

	var title := Label.new()
	title.text = "СЧЁТ МАТЧА"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 17)
	title.add_theme_color_override("font_color", Color(0.9, 0.8, 1.0))
	box.add_child(title)

	_score_list = VBoxContainer.new()
	_score_list.add_theme_constant_override("separation", 2)
	_score_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_score_list)

func _build_announce(root: Control) -> void:
	_announce_label = Label.new()
	_announce_label.name = "CaveAnnounce"
	_announce_label.text = ""
	_announce_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_announce_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_announce_label.add_theme_font_size_override("font_size", 32)
	_announce_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_announce_label.add_theme_color_override("font_color", Color(1.0, 0.94, 0.75))
	_announce_label.add_theme_color_override("font_outline_color", Color(0.05, 0.02, 0.07, 1))
	_announce_label.add_theme_constant_override("outline_size", 14)
	_announce_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_announce_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_announce_label.offset_left = 130.0
	_announce_label.offset_top = 150.0
	_announce_label.offset_right = -130.0
	_announce_label.offset_bottom = -270.0
	_announce_label.modulate.a = 0.0
	root.add_child(_announce_label)

func _open_lobby(idx: int) -> void:
	_current_lobby = idx
	if _lobby_window != null:
		_lobby_window.visible = true
	_refresh_ui()

func _on_join_pressed() -> void:
	if _current_lobby >= 0:
		request_join(_current_lobby)

func _on_leave_pressed() -> void:
	request_leave()

func _on_close_lobby_pressed() -> void:
	_close_lobby()

func _close_lobby() -> void:
	if _lobby_window != null:
		_lobby_window.visible = false
	_current_lobby = -1

# ==========================================
# ОБНОВЛЕНИЕ UI
# ==========================================
func _fmt_time(seconds: float) -> String:
	var total := maxi(0, int(ceil(seconds)))
	return "%d:%02d" % [total / 60, total % 60]

func _clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()

func _refresh_ui() -> void:
	if _mirror.is_empty():
		return
	var me := str(_my_id())
	var players: Dictionary = _mirror.get("players", {})
	var lobbies: Array = _mirror.get("lobbies", [])
	var pd: Dictionary = players.get(me, {})
	var loc := str(pd.get("loc", "world"))
	var my_lobby := int(pd.get("lobby", -1))

	# Окно лобби закрываем, если матч начался или игрок ушёл из пещеры.
	if _lobby_window != null and _lobby_window.visible and (loc == "match" or loc == "world"):
		_lobby_window.visible = false
		_current_lobby = -1

	# --- HUD матча ---
	var in_match := loc == "match" and my_lobby >= 0 and my_lobby < LOBBY_COUNT
	if _match_hud != null:
		_match_hud.visible = in_match
	if _scoreboard != null:
		_scoreboard.visible = in_match
	if in_match:
		var hp := int(pd.get("hp", MAX_HP))
		var kills := int(pd.get("kills", 0))
		var dead := bool(pd.get("dead", false))
		var left := float(lobbies[my_lobby].get("time", 0.0)) if my_lobby < lobbies.size() else 0.0
		if _hp_label != null:
			_hp_label.text = "ПРИЗРАК 👻" if dead else "HP %d / %d" % [hp, MAX_HP]
		if _hp_bar != null:
			_hp_bar.value = float(hp)
		if _match_info != null:
			if dead:
				_match_info.text = "ПРИЗРАК · Лобби %d · %s" % [my_lobby + 1, _fmt_time(left)]
			else:
				_match_info.text = "Убийств: %d  ·  Лобби %d  ·  %s" % [kills, my_lobby + 1, _fmt_time(left)]
		_refresh_scoreboard(players, my_lobby, lobbies)

	# --- Окно лобби ---
	if _lobby_window != null and _lobby_window.visible and _current_lobby >= 0 and _current_lobby < lobbies.size():
		var lb: Dictionary = lobbies[_current_lobby]
		var count := int(lb.get("count", 0))
		var color: Color = GATE_COLORS[_current_lobby]
		if _lobby_title != null:
			_lobby_title.text = "ЛОББИ %d" % (_current_lobby + 1)
			_lobby_title.add_theme_color_override("font_color", color)
		if _lobby_info != null:
			_lobby_info.text = "Игроки: %d / %d" % [count, MAX_LOBBY]
		if _lobby_list != null:
			_clear_children(_lobby_list)
			var names: Array = lb.get("names", [])
			if names.is_empty():
				var empty := Label.new()
				empty.text = "Пока никого нет"
				empty.add_theme_font_size_override("font_size", 14)
				empty.add_theme_color_override("font_color", Color(0.6, 0.58, 0.7))
				_lobby_list.add_child(empty)
			else:
				for i in names.size():
					var line := Label.new()
					line.text = "%d. %s" % [i + 1, str(names[i])]
					line.add_theme_font_size_override("font_size", 15)
					line.add_theme_color_override("font_color", Color(1, 1, 1) if str(names[i]) != _player_name(_my_id()) else Color(0.6, 1.0, 0.65))
					_lobby_list.add_child(line)
		if _lobby_countdown != null:
			if bool(lb.get("match", false)):
				_lobby_countdown.text = "МАТЧ ИДЁТ"
				_lobby_countdown.add_theme_color_override("font_color", Color(1.0, 0.45, 0.45))
			elif count >= MIN_PLAYERS:
				_lobby_countdown.text = "Старт через %d c" % int(ceil(float(lb.get("cd", 0.0))))
				_lobby_countdown.add_theme_color_override("font_color", Color(1.0, 0.88, 0.6))
			else:
				_lobby_countdown.text = "Нажми «ВОЙТИ», чтобы начать"
				_lobby_countdown.add_theme_color_override("font_color", Color(0.75, 0.72, 0.85))
		var joined := my_lobby == _current_lobby and (loc == "lobby" or loc == "match")
		if _join_btn != null:
			_join_btn.disabled = joined or bool(lb.get("match", false)) or count >= MAX_LOBBY
			_join_btn.text = "ВЫ УЖЕ В ЛОББИ" if joined else "ВОЙТИ"
		if _leave_btn != null:
			_leave_btn.disabled = not joined

	# --- Таблички арок ---
	for i in mini(LOBBY_COUNT, lobbies.size()):
		var lb: Dictionary = lobbies[i]
		if i < _gate_labels.size():
			_gate_labels[i].text = "ЛОББИ %d\n%d/%d" % [i + 1, int(lb.get("count", 0)), MAX_LOBBY]
		if i < _gate_cd_labels.size():
			if bool(lb.get("match", false)):
				_gate_cd_labels[i].text = "МАТЧ ИДЁТ"
			elif int(lb.get("count", 0)) >= MIN_PLAYERS:
				_gate_cd_labels[i].text = "СТАРТ: %d" % int(ceil(float(lb.get("cd", 0.0))))
			else:
				_gate_cd_labels[i].text = "свободно"

	# --- Подсказки в хабе ---
	var in_hub := loc == "hub" or loc == "lobby"
	if _hub_hint != null:
		_hub_hint.visible = in_hub
	if _hub_status != null:
		_hub_status.visible = in_hub
		if loc == "lobby" and my_lobby >= 0 and my_lobby < lobbies.size():
			var lb: Dictionary = lobbies[my_lobby]
			if bool(lb.get("match", false)):
				_hub_status.text = "Лобби %d: матч идёт" % (my_lobby + 1)
			elif int(lb.get("count", 0)) >= MIN_PLAYERS:
				_hub_status.text = "Лобби %d: старт через %d c" % [my_lobby + 1, int(ceil(float(lb.get("cd", 0.0))))]
			else:
				_hub_status.text = "Лобби %d: готово к старту" % (my_lobby + 1)
		else:
			_hub_status.text = ""

func _refresh_scoreboard(players: Dictionary, lobby: int, lobbies: Array) -> void:
	if _score_list == null or lobby < 0 or lobby >= lobbies.size():
		return
	_clear_children(_score_list)
	var members: Array = lobbies[lobby].get("members", [])
	var rows: Array = []
	for mid in members:
		var pid := str(mid)
		var d: Dictionary = players.get(pid, {})
		rows.append({"name": str(d.get("name", pid)), "kills": int(d.get("kills", 0)), "me": pid == str(_my_id())})
	rows.sort_custom(func(a, b): return int(a.kills) > int(b.kills))
	for i in rows.size():
		var row: Dictionary = rows[i]
		var line := Label.new()
		line.text = "%d. %s — %d" % [i + 1, str(row.name), int(row.kills)]
		line.add_theme_font_size_override("font_size", 15)
		line.add_theme_color_override("font_color", Color(0.65, 1.0, 0.7) if bool(row.me) else Color(0.92, 0.9, 1.0))
		_score_list.add_child(line)

# ==========================================
# ЭФФЕКТЫ
# ==========================================
@rpc("authority", "call_local", "reliable")
func _rpc_announce(text: String) -> void:
	_announce(text)

func _announce(text: String) -> void:
	if _announce_label == null:
		return
	_announce_label.text = text
	_announce_label.modulate.a = 0.0
	if _announce_tween != null and _announce_tween.is_valid():
		_announce_tween.kill()
	var t := create_tween()
	_announce_tween = t
	t.tween_property(_announce_label, "modulate:a", 1.0, 0.2)
	t.tween_interval(2.4)
	t.tween_property(_announce_label, "modulate:a", 0.0, 0.55)

func _flash_damage() -> void:
	if _damage_flash == null:
		return
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_damage_flash.color.a = 0.30
	_flash_tween = create_tween()
	_flash_tween.tween_property(_damage_flash, "color:a", 0.0, 0.5)

func _flash_parry() -> void:
	if _parry_flash == null:
		return
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_parry_flash.color.a = 0.22
	_flash_tween = create_tween()
	_flash_tween.tween_property(_parry_flash, "color:a", 0.0, 0.35)

func _float_text(pos: Vector2, text: String, color: Color) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 30)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	lbl.add_theme_constant_override("outline_size", 8)
	lbl.position = pos - Vector2(90.0, 20.0)
	lbl.size = Vector2(180.0, 44.0)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.z_index = 60
	add_child(lbl)
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(lbl, "position:y", lbl.position.y - 90.0, 0.95)
	t.tween_property(lbl, "modulate:a", 0.0, 0.9).set_delay(0.25)
	t.chain().tween_callback(lbl.queue_free)


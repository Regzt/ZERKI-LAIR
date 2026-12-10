extends Node

## Звук фотозатвора. Скриншоты не сохраняются: игра только озвучивает
## снятие кадра. На ПК слушаем Print Screen и изменения картинки в буфере
## обмена (Win+Shift+S, «Ножницы» и т.п.), а звук слышат все игроки в сети.

const SHUTTER_STREAM := preload("res://assets/sfx/shutter.wav")
const CLIPBOARD_POLL := 1.0
const SOUND_COOLDOWN := 1.2

var _audio: AudioStreamPlayer
var _clip_accum := 0.0
var _clip_ready := false
var _last_clip_hash := 0
var _cooldown := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

	_audio = AudioStreamPlayer.new()
	_audio.name = "ShutterSound"
	_audio.stream = SHUTTER_STREAM
	_audio.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	_audio.volume_db = -3.0
	_audio.max_polyphony = 4
	add_child(_audio)

	# Запоминаем картинку, которая уже лежала в буфере до запуска игры,
	# чтобы не принять её за первый скриншот.
	if _watch_clipboard():
		var image := DisplayServer.clipboard_get_image()
		if image != null and not image.is_empty():
			_last_clip_hash = hash(image.get_data())
			_clip_ready = true


func _process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	if not _watch_clipboard():
		return

	# Пока игра не в фокусе, снимки нас не касаются: сбрасываем baseline,
	# чтобы после возврата в игру не прозвучал чужой скриншот.
	if not get_window().has_focus():
		_clip_ready = false
		return

	_clip_accum += delta
	if _clip_accum < CLIPBOARD_POLL:
		return
	_clip_accum = 0.0

	var image := DisplayServer.clipboard_get_image()
	if image == null or image.is_empty():
		return
	var signature := hash(image.get_data())
	if not _clip_ready:
		_clip_ready = true
		_last_clip_hash = signature
		return
	if signature == _last_clip_hash:
		return
	# Картинка в буфере сменилась. Хэш обновляем даже во время паузы,
	# иначе Print Screen + копирование в буфер дадут второй звук.
	_last_clip_hash = signature
	if _cooldown <= 0.0:
		trigger()


func _watch_clipboard() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("web"):
		return false
	return DisplayServer.get_name() != "headless"


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode != KEY_PRINT and key.physical_keycode != KEY_PRINT and key.keycode != KEY_SYSREQ:
		return
	trigger()


## Снимок сделан этим игроком: играем звук и сообщаем остальным.
func trigger() -> void:
	if _cooldown > 0.0:
		return
	_cooldown = SOUND_COOLDOWN

	if multiplayer.get_peers().is_empty():
		_play_local()
	elif multiplayer.is_server():
		play_shutter.rpc()
	else:
		request_shutter.rpc_id(1)


func _play_local() -> void:
	if _audio != null:
		_audio.play()


## Клиент просит сервер разослать звук всем (включая самого автора).
@rpc("any_peer", "reliable")
func request_shutter() -> void:
	if not multiplayer.is_server():
		return
	if multiplayer.get_remote_sender_id() == 0:
		return
	play_shutter.rpc()


## Сервер рассылает затвор всем; call_local играет и на сервере.
@rpc("authority", "call_local", "reliable")
func play_shutter() -> void:
	_play_local()

extends Node
## Фоновая музыка: жёсткий фонк-луп, играет по кругу.
##
## Громкость не хранится здесь: плеер идёт в шину "Music", а её уровень
## выставляет GameSettings вместе с настройками звука.

const TRACK_PATH := "res://assets/music/phonk_loop.wav"

var _player: AudioStreamPlayer

func _ready() -> void:
	# Музыка не должна замолкать, когда открыто меню настроек (пауза дерева).
	process_mode = Node.PROCESS_MODE_ALWAYS

	var stream: AudioStream = load(TRACK_PATH)
	if stream == null:
		push_warning("Music: не удалось загрузить %s" % TRACK_PATH)
		return

	_force_loop(stream)

	_player = AudioStreamPlayer.new()
	_player.name = "PhonkPlayer"
	_player.stream = stream
	_player.bus = "Music" if AudioServer.get_bus_index("Music") != -1 else "Master"
	_player.volume_db = -2.0
	add_child(_player)
	_player.play()


## WAV-импорт может прийти без зацикливания — включаем его кодом,
## чтобы трек гарантированно шёл бесконечно.
func _force_loop(stream: AudioStream) -> void:
	if stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		var frames := int(round(wav.get_length() * wav.mix_rate))
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = maxi(frames, 1)


func is_playing() -> bool:
	return _player != null and _player.playing


func stop() -> void:
	if _player != null:
		_player.stop()

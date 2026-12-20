extends Node
## Small procedural sound bank. All clips are synthesized at runtime so the demo
## ships without binary audio assets and works on every platform Godot supports.

var _players: Array[AudioStreamPlayer] = []
var _streams: Dictionary = {}
var _next_index: int = 0
var _last_played: Dictionary = {}
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_rng.seed = 20261221
	_streams["build"] = _make_build()
	_streams["build_done"] = _make_build_done()
	_streams["attack_melee"] = _make_melee_attack()
	_streams["attack_ranged"] = _make_ranged_attack()
	_streams["death"] = _make_death()
	for i in range(12):
		var p := AudioStreamPlayer.new()
		p.name = "SfxPlayer%d" % i
		add_child(p)
		_players.append(p)

func play(kind: String, volume_db: float = -4.0) -> void:
	if not _streams.has(kind) or _players.is_empty():
		return
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	var gap: float = 0.0
	match kind:
		"attack_melee", "attack_ranged":
			gap = 0.055
		"death":
			gap = 0.045
		"build":
			gap = 0.12
		_:
			gap = 0.08
	if now - float(_last_played.get(kind, -100.0)) < gap:
		return
	_last_played[kind] = now
	var player: AudioStreamPlayer = _players[_next_index]
	_next_index = (_next_index + 1) % _players.size()
	player.stream = _streams[kind]
	player.volume_db = volume_db
	player.pitch_scale = _rng.randf_range(0.94, 1.06)
	player.play()

func _encode(samples: PackedFloat32Array, rate: int) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in range(samples.size()):
		var v: int = int(clampf(samples[i], -1.0, 1.0) * 32767.0)
		var uv: int = v & 0xFFFF
		data[i * 2] = uv & 0xFF
		data[i * 2 + 1] = (uv >> 8) & 0xFF
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.stereo = false
	stream.data = data
	return stream

func _make_build() -> AudioStreamWAV:
	var rate: int = 22050
	var count: int = int(rate * 0.62)
	var samples := PackedFloat32Array()
	samples.resize(count)
	for i in range(count):
		var t: float = float(i) / float(rate)
		var pulse: float = 0.0
		for start in [0.0, 0.18, 0.36]:
			if t >= start:
				var dt: float = t - start
				pulse += sin(TAU * 95.0 * dt) * exp(-26.0 * dt) * 0.55
				pulse += sin(TAU * 220.0 * dt) * exp(-38.0 * dt) * 0.23
		var hum: float = sin(TAU * 55.0 * t) * 0.12 * exp(-1.4 * t)
		samples[i] = pulse + hum
	return _encode(samples, rate)

func _make_build_done() -> AudioStreamWAV:
	var rate: int = 22050
	var count: int = int(rate * 0.55)
	var samples := PackedFloat32Array()
	samples.resize(count)
	for i in range(count):
		var t: float = float(i) / float(rate)
		var value: float = 0.0
		var notes: Array[float] = [660.0, 880.0, 1320.0]
		for n in range(notes.size()):
			var start: float = float(n) * 0.09
			if t >= start:
				var dt: float = t - start
				value += sin(TAU * notes[n] * dt) * exp(-9.0 * dt) * 0.25
		samples[i] = value
	return _encode(samples, rate)

func _make_melee_attack() -> AudioStreamWAV:
	var rate: int = 22050
	var count: int = int(rate * 0.15)
	var samples := PackedFloat32Array()
	samples.resize(count)
	for i in range(count):
		var t: float = float(i) / float(rate)
		var noise: float = _noise(t * 7313.0) * exp(-42.0 * t) * 0.55
		var thud: float = sin(TAU * 120.0 * t) * exp(-30.0 * t) * 0.45
		samples[i] = noise + thud
	return _encode(samples, rate)

func _make_ranged_attack() -> AudioStreamWAV:
	var rate: int = 22050
	var count: int = int(rate * 0.16)
	var samples := PackedFloat32Array()
	samples.resize(count)
	for i in range(count):
		var t: float = float(i) / float(rate)
		var freq: float = lerpf(1500.0, 720.0, clampf(t / 0.16, 0.0, 1.0))
		var tone: float = sin(TAU * freq * t) * exp(-18.0 * t) * 0.42
		var click: float = _noise(t * 9121.0) * exp(-70.0 * t) * 0.22
		samples[i] = tone + click
	return _encode(samples, rate)

func _make_death() -> AudioStreamWAV:
	var rate: int = 22050
	var count: int = int(rate * 0.42)
	var samples := PackedFloat32Array()
	samples.resize(count)
	for i in range(count):
		var t: float = float(i) / float(rate)
		var freq: float = lerpf(210.0, 58.0, clampf(t / 0.42, 0.0, 1.0))
		var tone: float = sin(TAU * freq * t) * exp(-5.0 * t) * 0.35
		var noise: float = _noise(t * 5137.0) * exp(-12.0 * t) * 0.32
		samples[i] = tone + noise
	return _encode(samples, rate)

func _noise(x: float) -> float:
	var v: float = sin(x * 12.9898) * 43758.5453
	return (v - floor(v)) * 2.0 - 1.0
extends SceneTree
## Tests for compressed AI voice lines, per-team clips, +20% playback speed,
## the victory line and the heavy-loss announcement trigger.
## Usage: Godot --headless --path . --script tests/test_voice.gd

const VoiceLines = preload("res://scripts/voice_lines.gd")
const TEAMS: Array[int] = [0, 3]
const HEAVY_LOSS_EXPECTED: Array[String] = [
	"战局对我的战士们太不利了",
	"我的战士们坚持不住了",
	"我得重新集结部队",
]

var total: int = 0
var failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, text: String) -> void:
	total += 1
	if condition:
		print("PASS: ", text)
	else:
		failures += 1
		print("FAIL: ", text)

func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps

func _catalog_has_ui(ui_text: String) -> bool:
	for entry in VoiceLines.LINES:
		var row: Dictionary = entry
		if String(row["ui"]) == ui_text:
			return true
	return false

func _heavy_event_count(events: Array, lines: Array[String]) -> int:
	var count: int = 0
	for event in events:
		var row: Dictionary = event
		var payload: Dictionary = row.get("payload", {})
		if lines.has(String(payload.get("speech", ""))):
			count += 1
	return count

func _clip_ok(team_id: int, speech_text: String) -> bool:
	var path: String = "res://assets/voice/team%d/%s.mp3" % [team_id, speech_text.sha256_text().substr(0, 16)]
	if not FileAccess.file_exists(path):
		return false
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var size: int = file.get_length()
	file.close()
	return size > 1000

func _run() -> void:
	await process_frame

	# --- Catalog: every UI line maps to a short spoken line and has clips -----
	var rows: Array = VoiceLines.LINES
	_check(rows.size() >= 24, "voice catalog covers all UI announcements and heavy-loss lines")
	var mapping_errors: int = 0
	var clipped_lines: Array[String] = []
	for entry in rows:
		var row: Dictionary = entry
		var ui_text: String = String(row["ui"])
		var speech_text: String = String(row["speech"])
		if VoiceLines.speech_for(ui_text) != speech_text:
			mapping_errors += 1
		for team_id in TEAMS:
			if not _clip_ok(team_id, speech_text):
				mapping_errors += 1
				print("  missing clip team ", team_id, ": ", speech_text)
		if not clipped_lines.has(speech_text):
			clipped_lines.append(speech_text)
	_check(mapping_errors == 0, "every UI line maps to speech text and every speech line has a clip for team0 and team3")
	_check(VoiceLines.speech_for("收到，进攻编队开始进攻这里！") == "收到，开始进攻", "attack acceptance UI text is spoken shorter")
	_check(VoiceLines.speech_for("收到，准备往这里扩张。") == "我们正在扩张", "expansion acceptance is spoken as 我们正在扩张")
	_check(VoiceLines.speech_for("侦察确认敌方兵力不足，编队主动进攻！") == "战士们，现在出击", "automatic attack speaks 战士们，现在出击")
	_check(VoiceLines.speech_for("敌方总部全部被毁，我们赢了！") == "一场辉煌的胜利", "victory speech catalog mapping")
	var intro_ui: String = "AI 副官已就位。你只给意图，运营、造兵和微操交给我。"
	_check(_catalog_has_ui(intro_ui) and VoiceLines.speech_for(intro_ui) == "副官已就位", "intro UI line is in the catalog and spoken short")

	# Every literal _announce UI line in the commander source must be in the
	# catalog, otherwise it would silently fall back to speaking the full UI text.
	var source_file: FileAccess = FileAccess.open("res://scripts/ai_commander.gd", FileAccess.READ)
	var source_text: String = source_file.get_as_text() if source_file != null else ""
	var announce_regex := RegEx.new()
	announce_regex.compile("_announce\\(\"([^\"]+)\"")
	var unmapped_ui: Array[String] = []
	for found in announce_regex.search_all(source_text):
		var ui_text: String = found.get_string(1)
		if not _catalog_has_ui(ui_text):
			unmapped_ui.append(ui_text)
	_check(unmapped_ui.is_empty(), "every literal _announce UI line in ai_commander.gd is in the voice catalog")

	# --- Runtime: UI text vs spoken text for both friendly AI streams ---------
	var game := Game.new()
	root.add_child(game)
	game.start(4242, false, true)
	await process_frame
	game.running = false
	var ai0: AICommander = game.get_ai_for_team(0)
	var ai3: AICommander = game.get_ai_for_team(3)
	_check(ai0 != null and ai3 != null, "both friendly commanders exist")
	var hud := HUD.new()
	root.add_child(hud)
	await process_frame
	hud.bind_game(game)
	await process_frame
	await process_frame

	var events: Array = []
	ai3.ai_event.connect(func(kind: String, payload: Dictionary) -> void:
		events.append({"kind": kind, "payload": payload})
	)
	var ui_line: String = "基地遇袭，主力立刻回防！"
	var speech_line: String = VoiceLines.speech_for(ui_line)
	ai3._announce(ui_line, "warning", "speech")
	_check(not events.is_empty(), "team 3 announcement emits an ai_event")
	var payload: Dictionary = events[-1]["payload"]
	_check(String(payload.get("text", "")) == ui_line, "team 3 event keeps the full UI text")
	_check(String(payload.get("speech", "")) == speech_line, "team 3 event carries the short spoken text")
	_check(String(ai3.transcript[-1].get("text", "")) == ui_line, "team 3 transcript keeps the UI text")
	_check(String(ai3.transcript[-1].get("speech", "")) == speech_line, "team 3 transcript records the spoken text")
	_check(hud.subtitle_text.text == ui_line, "HUD subtitle still shows the full UI text")
	_check(hud._voice_text_for(payload) == speech_line, "HUD plays the compressed speech text from the event")
	_check(hud._voice_text_for({"text": ui_line}) == speech_line, "HUD falls back to the catalog when an event has no speech text")
	_check(hud._voice_clip_path(3, speech_line) != "" and _clip_ok(3, speech_line), "team 3 has a clip for the spoken line")
	_check(hud._voice_clip_path(1, speech_line) == "", "enemy team remains unmapped for voice clips")

	# --- +20% playback speed for every team/mood, distinct timbres preserved --
	_check(_approx(hud.VOICE_SPEED_MULTIPLIER, 1.2), "voice playback speed multiplier is 1.2")
	var speed_ok: bool = true
	for team_id in TEAMS:
		var base: float = 0.94 if team_id == 0 else 1.07
		for mood in ["neutral", "warning", "confident", "annoyed", "sad", "happy"]:
			var mood_factor: float = 0.98
			match mood:
				"warning":
					mood_factor = 1.07
				"confident":
					mood_factor = 1.01
				"annoyed":
					mood_factor = 1.10
				"sad":
					mood_factor = 0.92
				"happy":
					mood_factor = 1.03
			var expected: float = clampf(base * mood_factor * 1.2, 0.7, 1.7)
			if not _approx(hud._voice_pitch_for(team_id, mood), expected):
				speed_ok = false
				print("  wrong pitch team ", team_id, " mood ", mood, ": ", hud._voice_pitch_for(team_id, mood), " expected ", expected)
	_check(speed_ok, "every team/mood playback speed is exactly 20% faster than the previous base")
	var old_timbre_ratio: float = 1.07 / 0.94
	var new_timbre_ratio: float = hud._voice_pitch_for(3, "warning") / hud._voice_pitch_for(0, "warning")
	_check(_approx(new_timbre_ratio, old_timbre_ratio), "20% speed keeps the two allied timbres distinct")
	_check(hud._voice_pitch_for(0, "warning") > hud._voice_pitch_for(0, "sad"), "mood-based tone differences are preserved")

	# --- Victory line ---------------------------------------------------------
	var victory_ui: String = "敌方总部全部被毁，我们赢了！"
	ai0.on_game_over(true)
	_check(String(ai0.transcript[-1].get("text", "")) == victory_ui, "victory UI transcript stays unchanged")
	_check(String(ai0.transcript[-1].get("speech", "")) == "一场辉煌的胜利", "victory is spoken as 一场辉煌的胜利")
	_check(_clip_ok(0, "一场辉煌的胜利") and _clip_ok(3, "一场辉煌的胜利"), "victory clip exists for both allied teams")

	# --- Heavy-loss lines and trigger ----------------------------------------
	var heavy_lines: Array[String] = VoiceLines.heavy_loss_lines()
	_check(str(heavy_lines) == str(HEAVY_LOSS_EXPECTED), "heavy-loss catalog has the three required lines")
	ai3.squad_state = "attacking"
	var heavy_before: int = _heavy_event_count(events, heavy_lines)
	ai3._reset_squad_loss_tracking(8)
	ai3._check_heavy_loss(8)
	ai3._check_heavy_loss(5)
	_check(_heavy_event_count(events, heavy_lines) == heavy_before, "no heavy-loss line while survivors stay above half")
	ai3._check_heavy_loss(4)
	_check(_heavy_event_count(events, heavy_lines) == heavy_before + 1, "heavy-loss line triggers at 50% survivors of a peak-8 squad")
	var heavy_speech: String = String(ai3.transcript[-1].get("speech", ""))
	_check(heavy_lines.has(heavy_speech), "heavy-loss speech is one of the three required lines")
	_check(String(ai3.transcript[-1].get("text", "")) == heavy_speech, "heavy-loss UI transcript shows the new line")
	_check(hud._voice_text_for(events[-1]["payload"]) == heavy_speech, "heavy-loss speech is played from the event")
	ai3._check_heavy_loss(1)
	_check(_heavy_event_count(events, heavy_lines) == heavy_before + 1, "heavy-loss line fires only once per attack operation")
	ai3._reset_squad_loss_tracking(8)
	ai3._check_heavy_loss(4)
	_check(_heavy_event_count(events, heavy_lines) == heavy_before + 2, "a new attack operation can trigger the line again")
	ai3._reset_squad_loss_tracking(3)
	ai3._check_heavy_loss(1)
	_check(_heavy_event_count(events, heavy_lines) == heavy_before + 2, "squads with peak strength under 4 do not announce heavy losses")
	ai3._reset_squad_loss_tracking(10)
	ai3.squad_state = "retreating"
	ai3._check_heavy_loss(2)
	_check(_heavy_event_count(events, heavy_lines) == heavy_before + 2, "retreating squads do not announce heavy losses")
	ai3.squad_state = "attacking"
	var seen_heavy: Dictionary = {}
	for i in range(40):
		ai3._reset_squad_loss_tracking(8)
		ai3._check_heavy_loss(4)
		seen_heavy[String(ai3.transcript[-1].get("speech", ""))] = true
	_check(seen_heavy.size() == 3, "heavy-loss trigger randomly uses all three lines")

	print("voice end failures=%d total=%d" % [failures, total])
	hud.queue_free()
	game.queue_free()
	quit(1 if failures > 0 else 0)

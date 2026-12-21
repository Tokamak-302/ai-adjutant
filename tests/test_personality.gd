extends SceneTree
## Tests for AI personality parameterization, per-AI voice wiring and hidden enemy intent markers.
## Usage: Godot --headless --path . --script tests/test_personality.gd

const VoiceLines = preload("res://scripts/voice_lines.gd")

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

func _approx(a: float, b: float, eps: float = 0.002) -> bool:
	return absf(a - b) <= eps

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(4242, false, true)
	await process_frame
	var ai0: AICommander = game.get_ai_for_team(0)
	var ai1: AICommander = game.get_ai_for_team(1)
	var ai3: AICommander = game.get_ai_for_team(3)
	_check(ai0 != null and ai1 != null and ai3 != null, "three commanders exist")

	# Team 0 keeps the balanced baseline used by the existing single-AI tests.
	_check(_approx(float(ai0.personality["aggression"]), 50.0), "team 0 starts at aggression 50")
	_check(_approx(ai0._attack_ratio(), 1.2), "default attack ratio is 1.2")
	_check(ai0._attack_min() == 8, "default minimum attack force is 8")
	_check(ai0._doom_push_army() == 22, "default doom push army is 22")
	_check(_approx(ai0._retreat_ratio(), 0.8), "default retreat ratio is 0.8")
	_check(_approx(float(ai0.personality["expansion"]), 60.0), "team 0 starts at expansion 60")
	_check(ai0._expand_min() == 16, "default expansion threshold is 16")
	_check(ai0._max_hq_target() == 3, "default HQ target is 3")
	_check(ai0._unit_ratio("air") == 2.0 and ai0._unit_ratio("melee") == 3.0, "team 0 uses the baseline unit ratios")
	_check(_approx(float(ai0.personality["emergency_reserve"]), 0.0), "team 0 starts with no emergency reserve")
	_check(ai0.get_personality() == ai0.personality, "get_personality exposes the live dictionary")

	# Different AIs have different default personalities.
	_check(float(ai3.personality["aggression"]) != float(ai0.personality["aggression"]), "team 3 has a different aggression default")
	_check(float(ai3.personality["expansion"]) != float(ai0.personality["expansion"]), "team 3 has a different expansion default")
	_check(float(ai3.personality["emergency_reserve"]) > 0.0, "team 3 starts with an emergency reserve")
	_check(ai3._unit_ratio("ranged") != ai0._unit_ratio("ranged"), "team 3 fields a different unit mix")
	_check(ai1._is_friendly_commander() == false and ai0._is_friendly_commander() and ai3._is_friendly_commander(), "only teams 0 and 3 are friendly commanders")

	# Aggression edits take effect immediately.
	ai0.set_personality_value("aggression", 100.0)
	_check(_approx(ai0._attack_ratio(), 0.9), "full aggression lowers attack ratio to 0.9")
	_check(ai0._attack_min() == 4, "full aggression lowers minimum attack force to 4")
	_check(ai0._doom_push_army() == 16, "full aggression lowers doom push army to 16")
	_check(_approx(ai0._retreat_ratio(), 0.7), "full aggression delays retreat to 0.7")
	ai0.set_personality_value("aggression", 0.0)
	_check(_approx(ai0._attack_ratio(), 1.5), "zero aggression raises attack ratio to 1.5")
	_check(ai0._attack_min() == 12 and ai0._doom_push_army() == 28, "zero aggression needs a larger army")

	# Expansion edits change expansion timing and HQ cap.
	ai0.set_personality_value("expansion", 0.0)
	_check(ai0._expand_min() == 28 and ai0._max_hq_target() == 2, "low expansion shies away from extra HQs")
	ai0.set_personality_value("expansion", 100.0)
	_check(ai0._expand_min() == 8 and ai0._max_hq_target() == 3, "high expansion expands early and allows 3 HQs")

	# Unit ratio edits drive the production cycle.
	ai0.set_unit_ratio("air", 0.0)
	_check(ai0._cycle_target("air") == 0, "zero air ratio stops air production")
	ai0.set_unit_ratio("melee", 5.0)
	ai0.production_cycle = 2
	_check(ai0._cycle_target("melee") == 10, "melee ratio feeds the cycle target")
	ai0.production_cycle = 1

	# Emergency reserves are kept during normal play and released for emergencies.
	ai0.set_personality_value("emergency_reserve", 120.0)
	_check(_approx(ai0._emergency_reserve(), 120.0), "emergency reserve is reported normally")
	ai0.base_threat = true
	_check(_approx(ai0._emergency_reserve(), 0.0), "emergency reserve is released when the base is threatened")
	ai0.base_threat = false

	# The HUD can edit the live AI and shows its derived thresholds.
	var hud := HUD.new()
	root.add_child(hud)
	await process_frame
	hud.bind_game(game)
	await process_frame
	await process_frame
	_check(hud._bound_ai_connections.size() == 2, "HUD binds both friendly AI event streams")
	hud.open_personality_panel()
	await process_frame
	_check(hud.is_personality_open(), "personality panel opens")
	_check(hud.personality_tabs.has(0) and hud.personality_tabs.has(3), "personality panel has both allied AI tabs")
	_check(hud.personality_sliders.has("aggression") and hud.personality_sliders.has("expansion") and hud.personality_sliders.has("emergency_reserve"), "personality panel has the three decision sliders")
	_check(hud.personality_sliders.has("ratio:melee") and hud.personality_sliders.has("ratio:air"), "personality panel has unit ratio sliders")
	_check(hud.personality_summary_label.text.contains("进攻阈值"), "personality panel shows derived thresholds")
	hud._on_personality_slider_changed(77.0, "aggression")
	_check(_approx(float(ai0.personality["aggression"]), 77.0), "moving the aggression slider updates the commander live")
	hud._on_personality_slider_changed(4.0, "ratio:ranged")
	_check(_approx(ai0._unit_ratio("ranged"), 4.0), "moving a ratio slider updates production ratios live")
	hud._on_personality_tab_pressed(3)
	_check(hud.personality_team == 3, "personality tab switches to team 3")
	hud._on_personality_slider_changed(33.0, "expansion")
	_check(_approx(float(ai3.personality["expansion"]), 33.0), "team 3 personality can be edited independently")
	hud.close_personality_panel()
	_check(not hud.is_personality_open(), "personality panel closes")

	# Voice clips exist for both allied voices and are distinct streams.
	var ui_voice_text := "收到，进攻编队开始进攻这里！"
	var voice_text: String = VoiceLines.speech_for(ui_voice_text)
	_check(voice_text != ui_voice_text, "spoken text is shorter than the UI transcript")
	var path0: String = hud._voice_clip_path(0, voice_text)
	var path3: String = hud._voice_clip_path(3, voice_text)
	_check(path0 != "" and path3 != "" and path0 != path3, "allied teams map to different voice clip files")
	_check(FileAccess.file_exists(path0) and FileAccess.file_exists(path3), "voice clips exist for both allied teams")
	var stream0: AudioStream = hud._load_voice_clip(0, voice_text)
	var stream3: AudioStream = hud._load_voice_clip(3, voice_text)
	_check(stream0 != null and stream3 != null and stream0 != stream3, "both allied voice clips load as audio streams")
	_check(hud._voice_clip_path(1, voice_text) == "", "enemy team has no voice clip mapping")
	ai3._announce("收到，派斥候去侦察。", "neutral", "speech")
	await process_frame
	_check(hud.subtitle_speaker.text == "青岚城邦", "team 3 speech labels the subtitle with its own name")
	_check(hud.subtitle_panel.visible, "team 3 speech reaches the shared subtitle")
	hud.queue_free()

	# Enemy intent pings must not create visible world markers.
	game.visual_enabled = true
	var enemy_result: Dictionary = ai1.receive_ping("attack", game.get_primary_hq_position(0))
	_check(bool(enemy_result.get("ok", false)), "enemy commander accepts its own attack intent")
	var enemy_ping: Dictionary = ai1.pings_by_id.get(int(enemy_result.get("id", 0)), {})
	_check(not bool(enemy_ping.get("marker_visible", true)), "enemy intent ping is marked non-visible")
	_check(not game.ping_markers.has(int(enemy_result.get("id", 0))), "enemy intent ping creates no world marker")
	var friendly_result: Dictionary = ai0.receive_ping("rally", game.get_primary_hq_position(0))
	_check(bool(friendly_result.get("ok", false)), "friendly commander accepts a rally intent")
	_check(game.ping_markers.has(int(friendly_result.get("id", 0))), "friendly intent ping still creates a world marker")

	print("personality end failures=%d total=%d" % [failures, total])
	game.queue_free()
	quit(1 if failures > 0 else 0)

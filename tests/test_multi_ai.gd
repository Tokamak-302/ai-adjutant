extends SceneTree
## Vertical-slice test for the two-allied-AI versus one-enemy-commander mode.
## Usage: Godot --headless --path . --script tests/test_multi_ai.gd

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

func _find_ping(ai: AICommander, id: int) -> Dictionary:
	for ping_entry in ai.get_ping_list():
		var ping: Dictionary = ping_entry
		if int(ping.get("id", -1)) == id:
			return ping
	return {}

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(4242, false, true)
	await process_frame

	_check(game.multi_ai_mode, "multi-AI mode is enabled")
	_check(game.ais.size() == 4, "four AI commanders exist")
	_check(game.get_ai_for_team(0) != null and game.get_ai_for_team(3) != null and game.get_ai_for_team(1) != null and game.get_ai_for_team(4) != null, "all four commander slots are populated")
	_check(GameData.TEAM_ALLY_B == 3 and GameData.team_name(3) == "青岚城邦", "second ally uses team 3 and the 青岚城邦 name")
	_check(GameData.TEAM_ENEMY_B == 4 and GameData.team_name(4) == "紫星城邦", "second enemy uses team 4 and the 紫星城邦 name")
	_check(GameData.teams_allied(0, 3) and GameData.allied_teams(3).has(0), "team 3 and team 0 are allies")
	_check(GameData.enemy_teams(0) == [1, 4] and GameData.enemy_teams(3) == [1, 4], "allied commanders consider both enemy teams enemies")
	_check(GameData.enemy_teams(1).has(0) and GameData.enemy_teams(1).has(3), "first enemy commander considers both allies enemies")
	_check(GameData.enemy_teams(4).has(0) and GameData.enemy_teams(4).has(3), "second enemy commander considers both allies enemies")
	_check(game.team_resources.has(0) and game.team_resources.has(1) and game.team_resources.has(3) and game.team_resources.has(4), "resource table includes both enemy and ally teams")
	_check(not game.waves_enabled, "scripted waves are disabled in the vertical slice")

	var ai0: AICommander = game.get_ai_for_team(0)
	var ai1: AICommander = game.get_ai_for_team(1)
	var ai3: AICommander = game.get_ai_for_team(3)
	var ai4: AICommander = game.get_ai_for_team(4)
	_check(ai0.enemy_teams == [1, 4] and ai3.enemy_teams == [1, 4], "allied AIs target both enemy teams")
	_check(ai1.enemy_teams.has(0) and ai1.enemy_teams.has(3) and ai4.enemy_teams.has(0) and ai4.enemy_teams.has(3), "enemy AIs target both allied teams")

	_check(game.get_team_buildings(0).size() == 1 and game.get_team_buildings(1).size() == 1 and game.get_team_buildings(3).size() == 1 and game.get_team_buildings(4).size() == 1, "each of the four teams starts with exactly one HQ")
	var hq0: Vector3 = game.get_primary_hq_position(0)
	var hq1: Vector3 = game.get_primary_hq_position(1)
	var hq3: Vector3 = game.get_primary_hq_position(3)
	var hq4: Vector3 = game.get_primary_hq_position(4)
	_check(hq0.distance_to(hq3) > 30.0 and hq1.distance_to(hq0) > 30.0 and hq1.distance_to(hq3) > 20.0 and hq4.distance_to(hq0) > 30.0 and hq4.distance_to(hq1) > 30.0, "four HQ positions are distinct")

	# Fog uses the union of allied seers; two friendly HQs at start means two building seers.
	_check(game.get_vision_seers(0).size() >= 2, "fog vision seers include both allied teams")

	var target_pos: Vector3 = hq3 + Vector3(4.0, 0.0, 0.0)
	var picked: Dictionary = game.player_ping("rally", target_pos, 3)
	_check(bool(picked.get("ok", false)), "targeted ping is accepted")
	_check(ai3.get_ping_list().size() == 1 and ai0.get_ping_list().size() == 0, "team 3 receives a targeted ping without team 0 receiving it")

	var all_result: Dictionary = game.player_ping("defend", hq0 + Vector3(4.0, 0.0, 0.0), -1)
	_check(bool(all_result.get("ok", false)), "all-AI ping is accepted")
	_check(ai0.get_ping_list().size() == 1 and ai3.get_ping_list().size() == 2, "all-AI ping reaches both allied AIs")

	var first_id: int = int(ai3.get_ping_list()[0].get("id", -1))
	game.cancel_ping(first_id)
	var cancelled: Dictionary = _find_ping(ai3, first_id)
	_check(String(cancelled.get("status", "")) == "canceled", "cancel_ping reaches the targeted commander's ping")

	# Selector UI lives above the ping toolbar and highlights/moves the selected button.
	var hud := HUD.new()
	root.add_child(hud)
	await process_frame
	hud.bind_game(game)
	await process_frame
	await process_frame
	_check(hud.get_command_target_team() == -1, "command target defaults to all AIs")
	_check(hud.target_buttons.has(-1) and hud.target_buttons.has(0) and hud.target_buttons.has(3), "selector has all, team 0 and team 3 options")
	_check((hud.target_buttons[-1] as Button).text == "所有AI", "default selector label is 所有AI")
	var toolbar: Control = hud.ui_root.get_node_or_null("PingToolbar") as Control
	_check(toolbar != null and hud.target_panel.get_global_rect().end.y <= toolbar.get_global_rect().position.y + 0.5, "target selector sits above the ping toolbar")
	var selected_box: StyleBoxFlat = (hud.target_buttons[-1] as Button).get_theme_stylebox("normal") as StyleBoxFlat
	_check(selected_box != null and selected_box.border_width_left == 2, "selected target button has a thicker border")
	_check((hud.target_buttons[-1] as Button).position.y < (hud.target_buttons[0] as Button).position.y, "selected target button is raised")

	hud._on_command_target_pressed(3)
	await process_frame
	_check(hud.get_command_target_team() == 3, "pressing team 3 selects that AI")
	var third_box: StyleBoxFlat = (hud.target_buttons[3] as Button).get_theme_stylebox("normal") as StyleBoxFlat
	var all_box: StyleBoxFlat = (hud.target_buttons[-1] as Button).get_theme_stylebox("normal") as StyleBoxFlat
	_check((hud.target_buttons[3] as Button).position.y < (hud.target_buttons[-1] as Button).position.y, "newly selected target button moves up")
	_check(third_box != null and all_box != null and third_box.border_width_left == 2 and all_box.border_width_left == 1, "highlight border moves with the selection")
	_check(hud._active_ai() == ai3, "HUD sidebar switches to the selected AI")
	hud.queue_free()

	for step in range(900):
		game.step_sim(Game.FIXED_DT)
		if game.game_over:
			break
	_check(not game.game_over, "four commanders can simulate 90 seconds without ending the game")
	_check(game.get_team_unit_count(0) > 0 and game.get_team_unit_count(1) > 0 and game.get_team_unit_count(3) > 0 and game.get_team_unit_count(4) > 0, "all four AIs train at least one unit in the first 90 seconds")
	_check(not game.waves_enabled and game.wave_number == 0, "no scripted wave starts in multi-AI mode")

	print("multi_ai end failures=%d total=%d sim_time=%.1f" % [failures, total, game.sim_time])
	game.queue_free()
	quit(1 if failures > 0 else 0)

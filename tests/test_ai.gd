extends SceneTree
## Headless smoke test for the full game loop with the AI commander.
## Usage: Godot --headless --path . --script tests/test_ai.gd

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	await process_frame
	var total_steps: int = 6000
	var map_seed: int = 42
	var income_override: float = 0.0
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	if user_args.size() > 0:
		total_steps = int(user_args[0])
	if user_args.size() > 1:
		map_seed = int(user_args[1])
	if user_args.size() > 2:
		income_override = float(user_args[2])
	print("boot steps=%d seed=%d income=%.3f" % [total_steps, map_seed, income_override])
	var game := Game.new()
	root.add_child(game)
	var wall_start: int = Time.get_ticks_msec()
	game.start(map_seed, false)
	if income_override > 0.0:
		for node in game.resource_nodes:
			node.base_income = income_override
	var ai: AICommander = game.ai
	print("start ai=%s units=%d buildings=%d resources=%.0f" % [str(ai != null), game.get_team_unit_count(0), game.get_team_buildings(0).size(), game.team_resources[0]])
	for step in range(total_steps):
		game.step_sim(Game.FIXED_DT)
		if step % 300 == 0:
			print("t=%5.1f res=%4.0f ally_units=%2d ally_b=%2d enemy_units=%2d field=%4.0f enemy_est=%4.0f known=%s goal=%s cycle=%d note=%s wave=%d" % [
				game.sim_time,
				game.team_resources[0],
				game.get_team_unit_count(0),
				game.get_team_buildings(0).size(),
				game.get_team_unit_count(1),
				ai.field_power,
				ai.enemy_power_estimate,
				str(ai.enemy_power_known),
				ai.get_active_goal_label(),
				ai.production_cycle,
				ai.get_build_note(),
				game.wave_number,
			])
			print("   A=%s E=%s towers=%d hq_lv=%d wall_s=%.1f" % [_team_comp(game, 0), _team_comp(game, 1), ai._tower_count(), _max_hq_level(game, 0), float(Time.get_ticks_msec() - wall_start) / 1000.0])
		if game.game_over:
			print("GAME OVER at t=%.1f result=%s" % [game.sim_time, game.result])
			break
	print("end t=%.1f game_over=%s result=%s res=%.0f income=%.2f ally_units=%d enemy_units=%d hq=%d barracks=%d towers=%d ai_note=%s wall_s=%.1f" % [game.sim_time, str(game.game_over), game.result, game.team_resources[0], game.get_income_rate(0), game.get_team_unit_count(0), game.get_team_unit_count(1), game.get_team_hqs(0).size(), ai._own_barracks_total(), ai._tower_count(), ai.get_build_note(), float(Time.get_ticks_msec() - wall_start) / 1000.0])
	print("transcript: ", ai.transcript.slice(max(0, ai.transcript.size() - 5), ai.transcript.size()))
	print("pings: ", ai.get_ping_list().size())
	game.queue_free()
	quit()

func _team_comp(game: Game, team: int) -> String:
	var counts: Dictionary = {}
	for u in game.get_team_units(team):
		var unit: Unit = u
		counts[unit.unit_type] = int(counts.get(unit.unit_type, 0)) + 1
	var parts: PackedStringArray = []
	for t in GameData.UNIT_ORDER:
		if counts.has(t):
			parts.append("%s%d" % [String(t).substr(0, 2), int(counts[t])])
	return " ".join(parts)

func _max_hq_level(game: Game, team: int) -> int:
	var best: int = 0
	for hq in game.get_team_hqs(team):
		var b: Building = hq
		best = maxi(best, b.upgrade_level)
	return best

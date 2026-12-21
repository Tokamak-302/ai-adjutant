extends SceneTree
## No-pressure economy probe: no enemy waves, no creeps, no autonomous attacks.
## Usage: Godot --headless --path . --script tests/test_economy.gd -- <income> <steps> <seed>

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	await process_frame
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var income: float = float(args[0]) if args.size() > 0 else 2.25
	var steps: int = int(args[1]) if args.size() > 1 else 7200
	var map_seed: int = int(args[2]) if args.size() > 2 else 42
	var mode: String = args[3] if args.size() > 3 else ""
	print("econ start income=%.3f steps=%d seed=%d mode=%s" % [income, steps, map_seed, mode])
	var game := Game.new()
	root.add_child(game)
	game.start(map_seed, false)
	game.waves_enabled = false
	game.ai.auto_attack_enabled = false
	for entry in game.units.duplicate():
		var creep: Unit = entry
		if creep.team == 2:
			creep.take_damage(99999.0, game.get_primary_hq(0))
	for sp in game.special_points:
		sp.owner_team = 0
		sp.capture_progress = 0.0
		sp.contested = false
	for node in game.resource_nodes:
		node.base_income = income
	if mode == "expand":
		var site_center: Vector3 = game.map_data.cell_to_world(game.map_data.clusters[2]["center"], true)
		var ping_result: Dictionary = game.player_ping("expand", site_center)
		print("econ expand ping result=%s" % str(ping_result))
	var hq2_time: float = -1.0
	var pop60_time: float = -1.0
	var pop_cap_time: float = -1.0
	var peak_units: int = 0
	for step in range(steps):
		game.step_sim(Game.FIXED_DT)
		if game.game_over:
			print("econ game over at t=%.1f result=%s" % [game.sim_time, game.result])
			break
		var units_now: int = game.get_team_unit_count(0)
		peak_units = maxi(peak_units, units_now)
		if hq2_time < 0.0 and game.get_team_hqs(0).size() >= 2:
			hq2_time = game.sim_time
			print("econ second HQ placed at t=%.1f" % hq2_time)
		if pop60_time < 0.0 and units_now >= 60:
			pop60_time = game.sim_time
			print("econ pop 60 at t=%.1f" % pop60_time)
		if pop_cap_time < 0.0 and units_now >= GameData.UNIT_CAP:
			pop_cap_time = game.sim_time
			print("econ pop cap %d at t=%.1f" % [GameData.UNIT_CAP, pop_cap_time])
		if step % 600 == 0:
			print("econ t=%.1f units=%d peak=%d hqs=%d barracks=%d towers=%d res=%.0f income=%.2f" % [
				game.sim_time,
				units_now,
				peak_units,
				game.get_team_hqs(0).size(),
				game.ai._own_barracks_total(),
				game.ai._tower_count(),
				float(game.team_resources[0]),
				game.get_income_rate(0),
			])
	print("econ end t=%.1f hq2=%.1f pop60=%.1f popcap=%d@%.1f peak=%d final_units=%d hqs=%d barracks=%d towers=%d res=%.0f income=%.2f" % [
		game.sim_time,
		hq2_time,
		pop60_time,
		GameData.UNIT_CAP,
		pop_cap_time,
		peak_units,
		game.get_team_unit_count(0),
		game.get_team_hqs(0).size(),
		game.ai._own_barracks_total(),
		game.ai._tower_count(),
		float(game.team_resources[0]),
		game.get_income_rate(0),
	])
	game.queue_free()
	quit()

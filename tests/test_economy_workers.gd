extends SceneTree
## Focused tests for the economy/worker/vein slice:
## vein counts, income math, assignment bonus, one-worker-per-vein, HQ training,
## worker payback, AI auto-training/assignment, and worker selection HUD text.
## Usage: Godot --headless --path . --script tests/test_economy_workers.gd

var failures: int = 0
var checks: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(label: String, condition: bool, detail: String = "") -> void:
	checks += 1
	if condition:
		print("PASS: ", label)
	else:
		failures += 1
		print("FAIL: ", label, " ", detail)

func _run() -> void:
	await process_frame
	_test_veins()
	_test_math_assignment_training()
	_test_ai_workers()
	print("economy_workers end failures=%d total=%d" % [failures, checks])
	quit(0 if failures == 0 else 1)

func _test_veins() -> void:
	var seen_counts: Dictionary = {}
	var deterministic: bool = true
	for map_seed in [1, 2, 3, 4, 5, 42, 2026, 9999]:
		var md := MapData.new()
		md.setup(map_seed)
		var md_again := MapData.new()
		md_again.setup(map_seed)
		for ci in range(md.clusters.size()):
			var cells: Array = md.clusters[ci]["cells"]
			var cells_again: Array = md_again.clusters[ci]["cells"]
			if cells != cells_again:
				deterministic = false
			if int(md.clusters[ci].get("start_team", -1)) >= 0:
				_check("seed %d start cluster %d has 5 veins" % [map_seed, ci], cells.size() == 5, "count=%d" % cells.size())
			else:
				_check("seed %d neutral cluster %d has 2-4 veins" % [map_seed, ci], cells.size() >= MapData.NEUTRAL_VEIN_MIN and cells.size() <= MapData.NEUTRAL_VEIN_MAX, "count=%d" % cells.size())
				seen_counts[cells.size()] = true
	_check("neutral vein counts are deterministic from the map seed", deterministic)
	_check("neutral vein count sample includes 2, 3 and 4", seen_counts.has(2) and seen_counts.has(3) and seen_counts.has(4), str(seen_counts))
	_check("neutral vein limits are 2-4", MapData.NEUTRAL_VEIN_MIN == 2 and MapData.NEUTRAL_VEIN_MAX == 4)

func _test_math_assignment_training() -> void:
	# Income math and worker assignment on a live game with AI ticks removed.
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	game.set_process(false)
	game.waves_enabled = false
	game.ais.clear()
	game.ai = null
	var nodes: Array[ResourceNode] = game.get_team_resource_nodes(0)
	_check("start base owns 5 active veins", nodes.size() == 5, "nodes=%d" % nodes.size())
	_check("base vein income is 2.25 per second", is_equal_approx(GameData.RESOURCE_BASE_INCOME, 2.25))
	_check("opening HQ income stays 11.25/s", is_equal_approx(game.get_income_rate(0), 11.25), "income=%.4f" % game.get_income_rate(0))

	var combat_before: int = game.get_team_unit_count(0)
	var power_before: float = game.get_team_power(0)
	var worker_a: Unit = game.spawn_unit(0, GameData.WORKER_TYPE, nodes[0].get_horizontal_position() + Vector3(1.5, 0.0, 0.0))
	var worker_b: Unit = game.spawn_unit(0, GameData.WORKER_TYPE, nodes[1].get_horizontal_position() + Vector3(1.5, 0.0, 0.0))
	_check("HQ can spawn a visible Unit worker", worker_a != null and worker_b != null)
	_check("workers are not counted as combat units", game.get_team_unit_count(0) == combat_before)
	_check("workers add no combat power", is_equal_approx(game.get_team_power(0), power_before))

	_check("worker can be posted to a vein", game.assign_worker_to_node(worker_a, nodes[0]))
	var expected_income: float = 11.25 + GameData.RESOURCE_BASE_INCOME * GameData.RESOURCE_WORKER_BONUS
	_check("posted worker gives +25% on its vein", is_equal_approx(nodes[0].get_effective_income(), 2.25 * 1.25) and is_equal_approx(game.get_income_rate(0), expected_income), "income=%.4f expected=%.4f" % [game.get_income_rate(0), expected_income])
	_check("a second worker cannot take the same vein", not game.assign_worker_to_node(worker_b, nodes[0]) and nodes[0].assigned_worker == worker_a)
	_check("income is unchanged after rejected second assignment", is_equal_approx(game.get_income_rate(0), expected_income))
	_check("a different vein accepts the second worker", game.assign_worker_to_node(worker_b, nodes[1]))
	_check("two posted workers give two +25% bonuses", is_equal_approx(game.get_income_rate(0), 11.25 + 2.0 * 2.25 * 0.25))

	# Workers cannot seek targets themselves, but enemy combat units and towers must be able to acquire them.
	var melee: Unit = game.spawn_unit(0, "melee", nodes[2].get_horizontal_position() + Vector3(2.0, 0.0, 0.0))
	var enemy_worker: Unit = game.spawn_unit(1, GameData.WORKER_TYPE, nodes[2].get_horizontal_position() + Vector3(2.5, 0.0, 0.0))
	var acquired: Entity = game.find_nearest_enemy(melee, 4.0, false, false)
	_check("nearest-enemy acquisition can target workers", acquired == enemy_worker, str(acquired))
	_check("a worker does not acquire targets itself", enemy_worker.target == null, str(enemy_worker.target))

	# HQ worker queue and training time.
	var hq: Building = game.get_active_hqs(0)[0]
	_check("HQ accepts a worker order", game.queue_unit(hq, GameData.WORKER_TYPE))
	_check("HQ rejects combat training", not game.queue_unit(hq, "melee"))
	_check("HQ can queue two workers", game.queue_unit(hq, GameData.WORKER_TYPE) and hq.queue_units.size() == 2, "queue=%d" % hq.queue_units.size())
	var workers_before: int = game.get_team_workers(0).size()
	var steps_for_two: int = int(ceil(GameData.unit_stats(GameData.WORKER_TYPE)["train_time"] * 2.0 / Game.FIXED_DT)) + 5
	for step in range(steps_for_two):
		game.step_sim(Game.FIXED_DT)
	_check("HQ trains queued workers in sequence", game.get_team_workers(0).size() == workers_before + 2, "before=%d after=%d queue=%d" % [workers_before, game.get_team_workers(0).size(), hq.queue_units.size()])
	_check("worker train time is 12s", is_equal_approx(float(GameData.unit_stats(GameData.WORKER_TYPE)["train_time"]), 12.0))

	# Workers bypass the combat roster cap, but combat units still respect it.
	var fill_pos: Vector3 = nodes[2].get_horizontal_position()
	while game.get_team_unit_count(0) < GameData.UNIT_CAP and game.spawn_unit(0, "melee", fill_pos) != null:
		pass
	_check("combat roster reaches its cap", game.get_team_unit_count(0) == GameData.UNIT_CAP, "count=%d" % game.get_team_unit_count(0))
	var cap_worker: Unit = game.spawn_unit(0, GameData.WORKER_TYPE, fill_pos)
	_check("workers can still spawn at the combat cap", cap_worker != null)
	_check("combat cap still blocks combat units", game.spawn_unit(0, "melee", fill_pos) == null)

	# Pure payback = cost / extra income per second (no travel/training time).
	var expansion_income: float = 3.0 * GameData.RESOURCE_BASE_INCOME
	var expansion_payback: float = float(GameData.HQ["cost"]) / expansion_income
	var worker_bonus_income: float = GameData.RESOURCE_BASE_INCOME * GameData.RESOURCE_WORKER_BONUS
	var worker_payback: float = GameData.unit_cost(GameData.WORKER_TYPE) / worker_bonus_income
	_check("expansion pure payback is ~44.44s", is_equal_approx(expansion_payback, 400.0 / 9.0), "%.4f" % expansion_payback)
	_check("worker pure payback is ~66.67s", is_equal_approx(worker_payback, 200.0 / 3.0), "%.4f" % worker_payback)
	_check("worker payback is 50% slower than expansion", is_equal_approx(worker_payback / expansion_payback, 1.5), "ratio=%.4f" % (worker_payback / expansion_payback))
	_check("worker cost is 37.5", is_equal_approx(GameData.unit_cost(GameData.WORKER_TYPE), 37.5))

	# Selection HUD remains compatible and shows worker/vein worker info.
	var hud := HUD.new()
	root.add_child(hud)
	hud.bind_game(game)
	hud.set_selection([worker_a])
	_check("worker selection panel shows worker posting info", hud.selection_text.text.contains("经济单位") and hud.selection_text.text.contains("派驻"), hud.selection_text.text)
	hud.set_selection([nodes[0]])
	_check("vein selection panel shows worker bonus", hud.selection_text.text.contains("派驻工人") and hud.selection_text.text.contains("2.81"), hud.selection_text.text)
	hud.queue_free()
	hq.take_damage(99999.0)
	game.step_sim(Game.FIXED_DT)
	_check("worker is released when its owning HQ is lost", worker_a.assigned_node == null and nodes[0].assigned_worker == null, "worker=%s node=%s" % [str(worker_a.assigned_node), str(nodes[0].assigned_worker)])
	game.queue_free()

func _test_ai_workers() -> void:
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	game.set_process(false)
	game.waves_enabled = false
	game.ai.auto_attack_enabled = false
	var resources_ok: bool = true
	for step in range(900):
		game.step_sim(Game.FIXED_DT)
		if float(game.team_resources.get(0, 0.0)) < -0.001:
			resources_ok = false
		if game.game_over:
			break
	var workers: Array[Unit] = game.get_team_workers(0)
	var owned_nodes: Array[ResourceNode] = game.get_team_resource_nodes(0)
	var assigned: int = 0
	var max_per_node: int = 0
	for node in owned_nodes:
		var on_node: int = 0
		for worker in workers:
			if worker.assigned_node == node:
				on_node += 1
		max_per_node = maxi(max_per_node, on_node)
		assigned += on_node
	print("ai_workers workers=%d assigned=%d owned_nodes=%d at t=%.1f" % [workers.size(), assigned, owned_nodes.size(), game.sim_time])
	_check("AI trains workers at owned HQs", workers.size() > 0, "workers=%d" % workers.size())
	_check("AI posts idle workers to owned veins", assigned > 0, "assigned=%d workers=%d nodes=%d" % [assigned, workers.size(), owned_nodes.size()])
	_check("AI respects one worker per vein", max_per_node <= 1, "max_per_node=%d" % max_per_node)
	_check("AI worker count never exceeds owned vein count", workers.size() <= owned_nodes.size(), "workers=%d nodes=%d" % [workers.size(), owned_nodes.size()])
	_check("AI never drives team resources negative", resources_ok)
	_check("AI workers carry assigned_node references", assigned == workers.size(), "assigned=%d workers=%d" % [assigned, workers.size()])
	game.queue_free()

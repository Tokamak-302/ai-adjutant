extends SceneTree
## Headless checks for the scout's short threat reaction and detour behaviour.
## Usage: Godot --headless --path . --script tests/test_scout_avoidance.gd

var failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	if condition:
		print("PASS: ", message)
	else:
		failures += 1
		print("FAIL: ", message)

func _step(game: Game, seconds: float) -> void:
	var steps: int = int(round(seconds / Game.FIXED_DT))
	for i in range(steps):
		game.step_sim(Game.FIXED_DT)

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	await process_frame

	game.waves_enabled = false
	game.ai.auto_attack_enabled = false
	for ci in range(game.map_data.clusters.size()):
		game.ai.scouted_clusters[ci] = true
	for si in range(game.map_data.special_defs.size()):
		game.ai.scouted_specials[si] = true
	game.ai.enemy_recon_time = game.ai.sim_time + 100000.0
	game.ai._release_scout()
	for node in game.units.duplicate():
		var creep: Unit = node
		if creep.team == 2:
			creep.alive = false
			game.units.erase(creep)
			creep.queue_free()

	var map: MapData = game.map_data
	var start_cell: Vector2i = map.nearest_walkable(Vector2i(20, 20))
	var start_pos: Vector3 = map.cell_to_world(start_cell, true)
	var target_cell := Vector2i(-1, -1)
	for gy in range(MapData.SIZE):
		for gx in range(MapData.SIZE):
			var c: Vector2i = Vector2i(gx, gy)
			if not map.is_terrain_walkable(c) or map.occupied[map.idx(c)] != 0:
				continue
			var candidate_pos: Vector3 = map.cell_to_world(c, true)
			var distance: float = start_pos.distance_to(candidate_pos)
			if distance < 24.0 or distance > 34.0:
				continue
			if map.find_path(start_cell, c).is_empty():
				continue
			target_cell = c
			break
		if target_cell.x >= 0:
			break
	_check(target_cell.x >= 0, "test setup finds a walkable target 24-34m away")
	if target_cell.x < 0:
		game.queue_free()
		await process_frame
		quit(1)
		return
	var target_pos: Vector3 = map.cell_to_world(target_cell, true)
	var mid_cell: Vector2i = map.nearest_walkable(map.world_to_cell(start_pos.lerp(target_pos, 0.3)))
	var enemy_pos: Vector3 = map.cell_to_world(mid_cell, true)
	var scout: Unit = game.spawn_unit(0, "scout", start_pos)
	var enemy: Unit = game.spawn_unit(1, "melee", enemy_pos)
	_check(scout != null and enemy != null, "test scout and threat spawn")

	var assigned: Unit = game.ai._assign_scout(target_pos, "test", 0, -1)
	var scout_task: Dictionary = game.ai._scout_task_by_unit(scout.get_instance_id())
	_check(assigned == scout and not scout_task.is_empty(), "scout task assigns the scout")
	_check(game.ai._scout_threats(scout, target_pos).size() > 0, "threat on the scout route is detected")
	_step(game, 0.2)
	scout_task = game.ai._scout_task_by_unit(scout.get_instance_id())
	_check(not bool(scout_task.get("avoiding", false)), "scout keeps its approach during the reaction delay")
	_step(game, 0.5)
	scout_task = game.ai._scout_task_by_unit(scout.get_instance_id())
	_check(bool(scout_task.get("avoiding", false)), "scout starts avoiding after the reaction delay")
	_check(not scout.order_path.is_empty(), "avoiding scout receives an explicit detour order")
	_check(scout.order_mode == "scout", "detour keeps the scout order mode")

	enemy.alive = false
	game.units.erase(enemy)
	enemy.queue_free()
	_step(game, 0.6)
	scout_task = game.ai._scout_task_by_unit(scout.get_instance_id())
	_check(not bool(scout_task.get("avoiding", false)), "scout drops avoidance after the threat disappears")
	_check(scout.order_mode == "scout" and scout.order_path.is_empty(), "scout resumes its direct scouting order")

	print("scout avoidance end failures=%d" % failures)
	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)

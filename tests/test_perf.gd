extends SceneTree
## Quick performance probe: map pathfinding and unit movement costs.

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	var game: Game = Game.new()
	root.add_child(game)
	game.start(42, false)
	await process_frame
	var map: MapData = game.map_data
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	var pairs: Array = []
	for i in range(200):
		var a: Vector2i = map.nearest_walkable(Vector2i(rng.randi_range(0, 39), rng.randi_range(0, 39)), true)
		var b: Vector2i = map.nearest_walkable(Vector2i(rng.randi_range(0, 39), rng.randi_range(0, 39)), true)
		if a.x >= 0 and b.x >= 0:
			pairs.append([a, b])
	var t0: int = Time.get_ticks_usec()
	for pair in pairs:
		map.find_path(pair[0], pair[1])
	var t1: int = Time.get_ticks_usec()
	print("path calls=%d total_ms=%.1f avg_ms=%.2f" % [pairs.size(), float(t1 - t0) / 1000.0, float(t1 - t0) / 1000.0 / float(pairs.size())])

	# Spawn a squad with attack-move orders and run the base simulation without AI.
	game.ai = null
	for i in range(24):
		var unit: Unit = game.spawn_unit(0, ["melee", "ranged", "scout"][i % 3], game.get_primary_hq_position(0) + Vector3(4.0 + (i % 6) * 2.0, 0.0, 2.0 + (i / 6) * 2.0))
		if unit != null:
			unit.order_attack_move(game.get_primary_hq_position(1))
	t0 = Time.get_ticks_usec()
	for i in range(600):
		game.step_sim(Game.FIXED_DT)
	t1 = Time.get_ticks_usec()
	print("unit sim steps=600 ms=%.1f avg_ms=%.2f units=%d" % [float(t1 - t0) / 1000.0, float(t1 - t0) / 1000.0 / 600.0, game.get_team_unit_count(0)])

	var game2: Game = Game.new()
	root.add_child(game2)
	game2.start(42, false)
	await process_frame
	t0 = Time.get_ticks_usec()
	for i in range(600):
		game2.step_sim(Game.FIXED_DT)
	t1 = Time.get_ticks_usec()
	print("ai sim steps=600 ms=%.1f avg_ms=%.2f units=%d" % [float(t1 - t0) / 1000.0, float(t1 - t0) / 1000.0 / 600.0, game2.get_team_unit_count(0)])
	quit()

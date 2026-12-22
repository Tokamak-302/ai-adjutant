extends SceneTree
## Headless checks for the balance and bug-fix batch:
## TTK stats, transient cleanup, ranged acquisition, rotated minimap,
## and automatic retreat after canceling an under-strength attack.
## Usage: Godot --headless --path . --script tests/test_fixes.gd

var _failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	await process_frame
	_test_ttk_stats()
	_test_minimap_rotation()
	await _test_transient_cleanup()
	_test_ranged_acquisition()
	_test_auto_retreat(true)
	_test_auto_retreat(false)
	print("fixes end failures=%d" % _failures)
	quit(1 if _failures > 0 else 0)

func _test_ttk_stats() -> void:
	var expected := {
		"melee": 294.0,
		"ranged": 196.0,
		"siege": 182.0,
		"scout": 238.0,
		"support": 154.0,
		"air": 210.0,
	}
	for unit_type in expected.keys():
		var actual: float = float(GameData.UNITS[unit_type]["hp"])
		_check("TTK: %s hp is 70%%" % unit_type, is_equal_approx(actual, float(expected[unit_type])), "actual=%.1f expected=%.1f" % [actual, float(expected[unit_type])])
	_check("TTK: air hp is 210", is_equal_approx(float(GameData.UNITS["air"]["hp"]), 210.0), "actual=%.1f" % float(GameData.UNITS["air"]["hp"]))

func _test_minimap_rotation() -> void:
	var minimap := Minimap.new()
	root.add_child(minimap)
	minimap.size = Vector2(206.0, 206.0)
	minimap._update_map_rect()
	var center: Vector2 = minimap.map_rect.get_center()
	var forward_screen: Vector2 = minimap.world_to_screen(Vector3(40.0, 0.0, -40.0))
	var forward_delta: Vector2 = forward_screen - center
	_check("minimap: camera-forward ground axis points up", absf(forward_delta.x) < 0.2 and forward_delta.y < -10.0, "delta=%s" % str(forward_delta))
	var right_screen: Vector2 = minimap.world_to_screen(Vector3(40.0, 0.0, 40.0))
	var right_delta: Vector2 = right_screen - center
	_check("minimap: camera-right ground axis points right", right_delta.x > 10.0 and absf(right_delta.y) < 0.2, "delta=%s" % str(right_delta))
	var world_pos := Vector3(18.0, 0.0, -25.0)
	var roundtrip: Vector3 = minimap.screen_to_world(minimap.world_to_screen(world_pos))
	_check("minimap: rotated screen/world roundtrip", Vector2(roundtrip.x - world_pos.x, roundtrip.z - world_pos.z).length() < 0.05, "got=%s" % str(roundtrip))
	var half_world: float = Minimap.MAP_WORLD_SIZE * 0.5
	var top_vertex: Vector2 = minimap.world_to_screen(Vector3(half_world, 0.0, -half_world))
	var map_top_y: float = center.y - minimap.map_rect.size.x * 0.5
	_check("minimap: far corner maps to top vertex", absf(top_vertex.x - center.x) < 0.5 and absf(top_vertex.y - map_top_y) < 0.5, "top=%s expected_y=%.2f" % [str(top_vertex), map_top_y])
	minimap.queue_free()

func _test_transient_cleanup() -> void:
	var game: Game = _new_isolated_game()
	var expired: Node3D = Node3D.new()
	expired.set_meta("expire_at", 0.0)
	game.effects_root.add_child(expired)
	var live: Node3D = Node3D.new()
	live.set_meta("expire_at", game.sim_time + 100.0)
	game.effects_root.add_child(live)
	game._cleanup_transients()
	_check("cleanup: expired effect is queued for deletion", expired.is_queued_for_deletion(), "not queued")
	await process_frame
	await process_frame
	_check("cleanup: expired effect is freed", not is_instance_valid(expired), "still valid")
	_check("cleanup: live effect is kept", is_instance_valid(live), "freed early")
	live.queue_free()

	var fx: Node3D = Node3D.new()
	fx.set_meta("expire_at", game.sim_time + 100.0)
	game.effects_root.add_child(fx)
	game.projectiles.append({"dummy": true})
	for hq in game.get_team_hqs(1):
		var enemy_hq: Building = hq
		enemy_hq.alive = false
	game._check_game_over()
	_check("game over: victory is detected", game.game_over and game.result == "victory", "over=%s result=%s" % [str(game.game_over), str(game.result)])
	_check("game over: projectile list is cleared", game.projectiles.is_empty(), "projectiles=%d" % game.projectiles.size())
	await process_frame
	_check("game over: effects are freed", not is_instance_valid(fx), "effect still valid")
	game.queue_free()
	await process_frame

func _test_ranged_acquisition() -> void:
	var game: Game = _new_isolated_game()
	var pair: Array = _find_ranged_pair(game)
	if pair.size() < 2:
		_check("ranged: found a 9.5m test position", false, "no valid pair on map")
		game.queue_free()
		return
	var start_pos: Vector3 = pair[0]
	var target_pos: Vector3 = pair[1]
	var ally: Unit = game.spawn_unit(0, "ranged", start_pos)
	var enemy: Unit = game.spawn_unit(1, "melee", target_pos)
	_check("ranged: units spawned", ally != null and enemy != null, "ally=%s enemy=%s" % [str(ally), str(enemy)])
	var gap: float = Vector2(ally.get_horizontal_position().x - enemy.get_horizontal_position().x, ally.get_horizontal_position().z - enemy.get_horizontal_position().z).length()
	_check("ranged: starts beyond old aggro (9.0m) and inside new range (10.5m)", gap > 9.0 and gap <= 10.5, "gap=%.2f" % gap)
	for i in range(5):
		game.step_sim(Game.FIXED_DT)
		game.team_resources[0] = 0.0
	_check("ranged: acquires enemy beyond old scan radius", ally.target == enemy, "target=%s" % str(ally.target))
	game.queue_free()

func _test_auto_retreat(understrength: bool) -> void:
	var game: Game = _new_isolated_game()
	var stage: Vector3 = game.ai._staging_origin()
	var count: int = 2 if understrength else 22
	_spawn_units_around(game, stage, count, "ranged")
	_advance(game, 0.3)
	var sufficient: bool = game.ai._force_sufficient_for_attack()
	_check("auto-retreat: force check matches case (%s)" % ("weak" if understrength else "strong"), sufficient == not understrength, "count=%d sufficient=%s" % [count, str(sufficient)])
	var attack_result: Dictionary = game.player_ping("attack", game.get_primary_hq_position(1))
	_check("auto-retreat: attack ping submitted", bool(attack_result.get("ok", false)), str(attack_result))
	var ping_id: int = int(attack_result.get("id", 0))
	var attack_ping: Dictionary = _wait_ping(game, ping_id, ["accepted", "rejected"], 2.0)
	_check("auto-retreat: attack ping accepted", String(attack_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(attack_ping.get("status", "")), str(attack_ping.get("reason", ""))])
	game.cancel_ping(ping_id)
	var retreat: Dictionary = game.ai._accepted_ping("retreat")
	if understrength:
		_check("auto-retreat: weak force gets an automatic retreat", not retreat.is_empty() and bool(retreat.get("auto", false)), "retreat=%s" % str(retreat))
		_check("auto-retreat: weak squad is retreating", game.ai.squad_state == "retreating", "state=%s" % str(game.ai.squad_state))
	else:
		_check("auto-retreat: canceling attack sends strong force to rally", not retreat.is_empty() and bool(retreat.get("auto", false)), "retreat=%s" % str(retreat))
		_check("auto-retreat: strong squad is retreating", game.ai.squad_state == "retreating", "state=%s" % str(game.ai.squad_state))
	game.queue_free()

func _new_isolated_game() -> Game:
	var game: Game = Game.new()
	root.add_child(game)
	game.start(42, false)
	game.waves_enabled = false
	game.ai.auto_attack_enabled = false
	for ci in range(game.map_data.clusters.size()):
		game.ai.scouted_clusters[ci] = true
	for si in range(game.map_data.special_defs.size()):
		game.ai.scouted_specials[si] = true
	game.ai.enemy_recon_time = game.ai.sim_time + 100000.0
	game.ai._release_scout()
	game.team_resources[0] = 0.0
	for node in game.units.duplicate():
		var unit: Unit = node
		if unit.team == 2:
			unit.alive = false
			game.units.erase(unit)
			unit.queue_free()
	return game

func _spawn_units_around(game: Game, center: Vector3, count: int, unit_type: String) -> Array[Unit]:
	var result: Array[Unit] = []
	for i in range(count):
		var angle: float = TAU * float(i) / float(maxi(count, 1))
		var offset: Vector3 = Vector3(cos(angle), 0.0, sin(angle)) * (3.0 + 0.5 * float(i % 3))
		var pos: Vector3 = _walkable_near(game.map_data, center + offset)
		var unit: Unit = game.spawn_unit(0, unit_type, pos)
		if unit != null:
			result.append(unit)
	return result

func _find_ranged_pair(game: Game) -> Array:
	var map: MapData = game.map_data
	var origin: Vector2i = MapData.S_ALLY
	for dy in range(-9, 10):
		for dx in range(-9, 10):
			var cell: Vector2i = origin + Vector2i(dx, dy)
			if not map.in_bounds(cell):
				continue
			if not map.is_terrain_walkable(cell) or map.occupied[map.idx(cell)] != 0:
				continue
			var start_pos: Vector3 = map.cell_to_world(cell, true)
			for i in range(16):
				var angle: float = TAU * float(i) / 16.0
				var target_pos: Vector3 = start_pos + Vector3(cos(angle), 0.0, sin(angle)) * 9.5
				var target_cell: Vector2i = map.world_to_cell(target_pos)
				if not map.in_bounds(target_cell):
					continue
				if not map.is_terrain_walkable(target_cell) or map.occupied[map.idx(target_cell)] != 0:
					continue
				return [start_pos, target_pos]
	return []

func _walkable_near(map: MapData, pos: Vector3) -> Vector3:
	var cell: Vector2i = map.nearest_walkable(map.world_to_cell(pos), true)
	if cell.x < 0:
		return pos
	return map.cell_to_world(cell, true)

func _wait_ping(game: Game, ping_id: int, statuses: Array, max_seconds: float) -> Dictionary:
	var waited: float = 0.0
	while waited < max_seconds:
		_advance(game, 0.1)
		waited += 0.1
		var ping: Dictionary = game.ai.pings_by_id.get(ping_id, {})
		if statuses.has(String(ping.get("status", ""))):
			return ping
	return game.ai.pings_by_id.get(ping_id, {})

func _advance(game: Game, seconds: float) -> void:
	var elapsed: float = 0.0
	while elapsed < seconds and not game.game_over:
		game.step_sim(Game.FIXED_DT)
		elapsed += Game.FIXED_DT
		game.team_resources[0] = 0.0

func _check(label: String, condition: bool, detail: String) -> void:
	if condition:
		print("PASS: %s" % label)
	else:
		_failures += 1
		print("FAIL: %s (%s)" % [label, detail])

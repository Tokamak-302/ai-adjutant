extends SceneTree
## Checks for the current detail pass: unscouted expand ping / fast second HQ,
## unit collision separation, ranged scaling, and wave scaling.
## Usage: Godot --headless --path . --script tests/test_details.gd

var failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("PASS: ", label)
	else:
		failures += 1
		print("FAIL: ", label, " ", detail)

func _run() -> void:
	await process_frame

	# 1) An expand ping may target a visible but unscouted neutral cluster.
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	game.waves_enabled = false
	game.ai.auto_attack_enabled = false
	var center: Vector3 = game.map_data.cell_to_world(game.map_data.clusters[2]["center"], true)
	var ping_result: Dictionary = game.player_ping("expand", center)
	_check("unscouted expand ping is accepted", bool(ping_result.get("ok", false)), str(ping_result))
	var hq2_at: float = -1.0
	for i in range(600):
		game.step_sim(Game.FIXED_DT)
		if game.get_team_hqs(0).size() >= 2:
			hq2_at = game.sim_time
			break
	_check("naked double starts a second HQ within 60s", hq2_at > 0.0 and hq2_at < 60.0, "hq2_at=%.1f" % hq2_at)
	var ring_test_set := true
	var wave_totals: Array[int] = []
	for wave in range(1, 7):
		var comp: Dictionary = game._wave_composition(wave)
		var total: int = 0
		for t in comp.keys():
			total += int(comp[t])
		wave_totals.append(total)
		var expected: int = [0, 12, 17, 20, 23, 29, 32][wave]
		if total != expected:
			ring_test_set = false
	_check("wave compositions are scaled by 1.5", ring_test_set, "totals=%s" % str(wave_totals))
	game.queue_free()
	await process_frame

	# 2) Two units spawned on one spot must separate by their radii.
	var game2 := Game.new()
	root.add_child(game2)
	game2.start(42, false)
	game2.waves_enabled = false
	game2.ai.auto_attack_enabled = false
	var spawn_cell: Vector2i = game2._find_open_cell(MapData.S_ALLY + Vector2i(4, -4), 3, false)
	var spawn_pos: Vector3 = game2.map_data.cell_to_world(spawn_cell, true)
	var u1: Unit = game2.spawn_unit(0, "melee", spawn_pos)
	var u2: Unit = game2.spawn_unit(0, "melee", spawn_pos)
	for i in range(12):
		game2.step_sim(Game.FIXED_DT)
	var gap: float = Vector2(u1.global_position.x - u2.global_position.x, u1.global_position.z - u2.global_position.z).length()
	var min_gap: float = (u1.radius + u2.radius) * GameData.UNIT_COLLISION_FACTOR
	_check("overlapping units are separated", gap >= min_gap - 0.06, "gap=%.2f min=%.2f" % [gap, min_gap])
	game2.queue_free()
	await process_frame

	# 3) Static stat checks.
	_check("ranged range is +50%", is_equal_approx(float(GameData.UNITS["ranged"]["range"]), 10.5))
	_check("siege range is +50%", is_equal_approx(float(GameData.UNITS["siege"]["range"]), 18.0))
	_check("wave scale is 1.5", is_equal_approx(GameData.WAVE_SCALE, 1.5))
	_check("unit collision volume is +20%", is_equal_approx(GameData.UNIT_COLLISION_FACTOR, 1.2))
	_check("projectile speeds are slowed",
		float(GameData.PROJECTILE_SPEEDS.get("bullet", 0.0)) <= 45.0
		and float(GameData.PROJECTILE_SPEEDS.get("mortar", 0.0)) <= 20.0)
	_check("vein income is 60% of the old 3.75", is_equal_approx(ResourceNode.new().base_income, 2.25))
	_check("five start veins keep the old 11.25/s opening income", is_equal_approx(ResourceNode.new().base_income * 5.0, 11.25))

	# 4) Map geometry: bases start on single-ramp high ground and the direct
	# diagonal between the two bases crosses a cliff or an obstacle.
	for map_seed in [1, 42, 2026]:
		var md := MapData.new()
		md.setup(map_seed)
		var ally_high: bool = is_equal_approx(md.cell_height(md.S_ALLY), 1.0)
		var enemy_high: bool = is_equal_approx(md.cell_height(md.S_ENEMY), 1.0)
		_check("seed %d bases start on high ground" % map_seed, ally_high and enemy_high)
		_check("seed %d ally plateau has one ramp" % map_seed, _plateau_ramp_cells(md, md.S_ALLY) == 1)
		_check("seed %d enemy plateau has one ramp" % map_seed, _plateau_ramp_cells(md, md.S_ENEMY) == 1)
		_check("seed %d direct base-to-base line is blocked" % map_seed, _direct_line_blocked(md))
		_check("seed %d map has more high ground" % map_seed, md.high_cells.size() >= 200)

	print("details end failures=%d" % failures)
	quit(0 if failures == 0 else 1)

func _plateau_ramp_cells(map: MapData, base: Vector2i) -> int:
	var count: int = 0
	var r: int = map.BASE_PLATEAU_RADIUS
	for y in range(base.y - r, base.y + r + 1):
		for x in range(base.x - r, base.x + r + 1):
			var c := Vector2i(x, y)
			if not map.in_bounds(c):
				continue
			if (c - base).length_squared() > r * r:
				continue
			if map.cells[map.idx(c)] == map.RAMP:
				count += 1
	return count

func _direct_line_blocked(map: MapData) -> bool:
	var prev: Vector2i = map.S_ALLY
	var prev_h: float = map.cell_height(prev)
	for i in range(1, 201):
		var t: float = float(i) / 200.0
		var c := Vector2i(
			int(round(lerpf(float(map.S_ALLY.x), float(map.S_ENEMY.x), t))),
			int(round(lerpf(float(map.S_ALLY.y), float(map.S_ENEMY.y), t)))
		)
		if c == prev:
			continue
		if not map.is_walkable(c, true):
			return true
		var h: float = map.cell_height(c)
		if absf(h - prev_h) > 0.5:
			return true
		prev = c
		prev_h = h
	return false

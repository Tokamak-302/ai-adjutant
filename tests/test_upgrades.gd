extends SceneTree
## Regression checks for the build/combat refinements:
## construction HP growth + no refund, parallel construction, tower range,
## building size, AI production thresholds and procedural sound bank.
## Usage: Godot --headless --path . --script tests/test_upgrades.gd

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

	# Static design checks.
	var ranged_range: float = float(GameData.UNITS["ranged"]["range"])
	var siege_range: float = float(GameData.UNITS["siege"]["range"])
	var tower_range: float = float(GameData.TOWER["range"])
	_check("tower range is at least 30% beyond ranged range", tower_range >= ranged_range * 1.3, "tower=%.2f ranged=%.2f" % [tower_range, ranged_range])
	_check("tower range does not exceed siege range", tower_range <= siege_range, "tower=%.2f siege=%.2f" % [tower_range, siege_range])

	# Construction HP grows from 10% to full, building is smaller, no refund.
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	game.waves_enabled = false
	game.ai = null
	game.team_resources[0] = 1000.0
	var hq_pos: Vector3 = game.get_primary_hq_position(0)
	var site: Vector2i = game.find_build_site(0, "barracks", hq_pos, 8, 0.0, GameData.BASE_BUILD_RADIUS, true, Game.BUILDING_GAP_CELLS)
	_check("barracks site found", site.x >= 0, str(site))
	if site.x >= 0:
		var b: Building = game.place_building(0, "barracks", site, "ranged")
		_check("new building is constructing", b != null and b.constructing)
		if b != null:
			var initial_hp: float = b.hp
			var max_hp_value: float = b.max_hp
			_check("construction starts at 10% health", is_equal_approx(initial_hp, max_hp_value * 0.10), "hp=%.1f max=%.1f" % [initial_hp, max_hp_value])
			_check("building radius is reduced 10%", is_equal_approx(b.radius, float(GameData.BARRACKS["radius"]) * 0.9), "radius=%.2f" % b.radius)
			b._process_step(5.0)
			_check("construction health grows", b.hp > initial_hp and b.hp <= max_hp_value, "hp=%.1f initial=%.1f" % [b.hp, initial_hp])
			var resources_before: float = float(game.team_resources[0])
			b.take_damage(max_hp_value + 50.0, null)
			_check("destroyed construction does not refund resources", not b.alive and is_equal_approx(float(game.team_resources[0]), resources_before), "res_before=%.1f res_after=%.1f" % [resources_before, game.team_resources[0]])
	game.queue_free()
	await process_frame

	# Two buildings may be under construction at once, and the AI starts both.
	var game2 := Game.new()
	root.add_child(game2)
	game2.start(43, false)
	game2.waves_enabled = false
	game2.ai.auto_attack_enabled = false
	var max_constructing: int = 0
	for i in range(300):
		game2.step_sim(Game.FIXED_DT)
		var now: int = 0
		for b in game2.get_team_buildings(0):
			var building: Building = b
			if building.constructing:
				now += 1
		max_constructing = maxi(max_constructing, now)
	_check("AI can have multiple buildings under construction", max_constructing >= 2, "max=%d" % max_constructing)
	game2.ai.planned_army = 18
	_check("barracks target grows with army size", game2.ai._desired_barracks_count() >= 6, "desired=%d" % game2.ai._desired_barracks_count())
	game2.queue_free()
	await process_frame

	# Procedural sound bank.
	var sfx_script: Script = load("res://scripts/sfx_manager.gd")
	if sfx_script != null:
		var sfx: Node = sfx_script.new()
		root.add_child(sfx)
		await process_frame
		var keys: Array = sfx._streams.keys()
		_check("build/attack/death sounds exist", keys.has("build") and keys.has("build_done") and keys.has("attack_melee") and keys.has("attack_ranged") and keys.has("death"), str(keys))
		sfx.play("build")
		sfx.queue_free()
	else:
		_check("sound bank script loads", false)
	await process_frame

	print("upgrades end failures=%d" % failures)
	quit(1 if failures > 0 else 0)

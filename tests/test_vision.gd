extends SceneTree
## Headless checks for the shared vision redesign and HQ range/absorb tuning.
## Usage: Godot --headless --path . --script tests/test_vision.gd

var failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	if condition:
		print("PASS: ", message)
	else:
		failures += 1
		print("FAIL: ", message)

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	await process_frame

	var own_hq: Building = game.get_team_hqs(0)[0]
	_check(GameData.HQ_ABSORB_RADIUS == 18.0, "HQ absorb radius is 18")
	_check(is_equal_approx(float(GameData.HQ["range"]), GameData.HQ_ABSORB_RADIUS), "HQ attack range equals absorb radius")
	_check(own_hq.vision >= GameData.HQ_ABSORB_RADIUS, "HQ vision is at least the absorb radius")
	_check(is_equal_approx(own_hq.vision, GameData.HQ_VISION_RADIUS), "HQ uses the new HQ vision")
	_check(GameData.BUILDING_VISION_RADIUS <= GameData.HQ_VISION_RADIUS, "other buildings do not see farther than the HQ")
	_check(is_equal_approx(GameData.UNIT_VISION_BONUS, 1.5), "shared unit vision bonus is 1.5")
	_check(is_equal_approx(GameData.HQ_VISION_RADIUS, 20.0), "HQ vision is raised to 20")
	_check(is_equal_approx(GameData.BUILDING_VISION_RADIUS, 18.0), "other building vision is raised to 18")
	_check(is_equal_approx(float(GameData.UNITS["scout"]["vision"]), 23.0), "wolf rider vision is reduced to 23")
	_check(is_equal_approx(float(GameData.UNITS["air"]["vision"]), 21.0), "wyvern vision is reduced to 21")

	for unit_type in GameData.UNIT_ORDER:
		var stats: Dictionary = GameData.UNITS[unit_type]
		_check(float(stats["vision"]) > float(GameData.TOWER["range"]), "%s base vision is above tower range" % unit_type)
	_check(float(GameData.UNITS["scout"]["vision"]) > float(GameData.UNITS["air"]["vision"]), "scout has the highest base vision")
	_check(float(GameData.UNITS["air"]["vision"]) > float(GameData.UNITS["siege"]["vision"]), "air unit has high-altitude vision above ground units")

	var enemy_barracks: Building = null
	var enemy_tower: Building = null
	for node in game.get_team_buildings(1):
		var building: Building = node
		if building.building_kind == "barracks" and enemy_barracks == null:
			enemy_barracks = building
		if building.building_kind == "tower" and enemy_tower == null:
			enemy_tower = building
	_check(enemy_barracks != null and enemy_barracks.vision == GameData.BUILDING_VISION_RADIUS, "barracks uses the shared building vision")
	_check(enemy_tower != null and enemy_tower.vision == GameData.BUILDING_VISION_RADIUS, "tower uses the shared building vision")

	var base_pos: Vector3 = own_hq.get_horizontal_position()
	var enemy_pos: Vector3 = base_pos + Vector3(25.0, 0.0, 0.0)
	var enemy: Unit = game.spawn_unit(1, "melee", enemy_pos)
	game._update_visibility(0.0, true)
	_check(enemy != null and not game.is_entity_visible(enemy), "enemy 25m from the HQ is hidden without a scout")
	var scout_pos: Vector3 = base_pos + Vector3(12.0, 0.0, 0.0)
	var scout: Unit = game.spawn_unit(0, "scout", scout_pos)
	game._update_visibility(0.0, true)
	_check(scout != null and enemy != null and game.is_entity_visible(enemy), "scout vision reveals an enemy outside HQ vision")
	var scout_seer: Dictionary = {}
	for seer in game.get_vision_seers(0):
		if is_equal_approx(float(seer["vision"]), float(scout.vision) + GameData.UNIT_VISION_BONUS):
			scout_seer = seer
			break
	_check(not scout_seer.is_empty(), "get_vision_seers exposes the scout's effective vision")
	_check(scout_seer.is_empty() or scout_seer["pos"].distance_to(scout.get_horizontal_position()) < 0.01, "seer position matches the unit")

	print("vision end failures=%d" % failures)
	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)

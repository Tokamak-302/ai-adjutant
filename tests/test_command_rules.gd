extends SceneTree
## Headless checks for automatic preview pings, scout squad rules, and
## friendly-only collision. Run with:
##   Godot --headless --path . --script tests/test_command_rules.gd

var _failures: int = 0
var _game: Game = null
var _ai: AICommander = null

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	await process_frame
	_test_auto_attack_preview()
	_test_auto_scout_cancel()
	_test_auto_scout_continue()
	_test_manual_scout_queue()
	_test_friendly_only_collision()
	_test_air_collision_rules()
	_test_mortar_splash_skips_air()
	_test_barracks_production_groups()
	print("command rules end failures=%d" % _failures)
	quit(1 if _failures > 0 else 0)

func _new_game(game_seed: int) -> void:
	if _game != null:
		_game.queue_free()
	_game = Game.new()
	root.add_child(_game)
	_game.start(game_seed, false)
	_ai = _game.ai
	_ai.auto_attack_enabled = false

func _test_auto_attack_preview() -> void:
	_new_game(42)
	var map: MapData = _game.map_data
	for ci in range(map.clusters.size()):
		_ai.scouted_clusters[ci] = true
	for si in range(map.special_defs.size()):
		_ai.scouted_specials[si] = true
	_ai.enemy_recon_time = _ai.sim_time + 100000.0
	_ai._release_scout()
	var stage: Vector3 = _ai._staging_origin()
	_spawn_units_around(stage, 8, "ranged")
	_advance(0.3)
	var target: Vector3 = _game.get_primary_hq_position(1)
	var result: Dictionary = _ai._issue_auto_ping("attack", target)
	_check("auto attack preview is issued", bool(result.get("ok", false)), str(result))
	var id: int = int(result.get("id", 0))
	_advance(1.0)
	var ping: Dictionary = _ai.pings_by_id.get(id, {})
	_check("auto attack preview still pending before 3s", String(ping.get("status", "")) == "pending", "status=%s" % str(ping.get("status", "")))
	_check("auto attack preview has no squad yet", _ai.squad_state != "attacking", "state=%s" % str(_ai.squad_state))
	_advance(2.3)
	ping = _ai.pings_by_id.get(id, {})
	_check("auto attack preview accepted after delay", String(ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(ping.get("status", "")), str(ping.get("reason", ""))])
	_check("auto attack creates a non-manual squad", _ai.squad_state == "attacking" and not _ai.squad_manual and not _ai._squad_units().is_empty(), "state=%s manual=%s squad=%d" % [str(_ai.squad_state), str(_ai.squad_manual), _ai._squad_units().size()])
	_game.cancel_ping(id)
	_advance(0.3)
	ping = _ai.pings_by_id.get(id, {})
	_check("canceling accepted auto attack cancels the attacking squad", String(ping.get("status", "")) == "canceled" and _ai.squad_state != "attacking", "status=%s state=%s" % [str(ping.get("status", "")), str(_ai.squad_state)])

func _test_auto_scout_cancel() -> void:
	_new_game(43)
	var stage: Vector3 = _ai._staging_origin()
	_game.spawn_unit(0, "scout", _walkable_near(_game.map_data, stage))
	var waited: float = 0.0
	var ping: Dictionary = {}
	while waited < 2.0 and ping.is_empty():
		_advance(0.2)
		waited += 0.2
		ping = _find_auto_ping("scout", ["pending"])
	_check("automatic scout preview appears", not ping.is_empty(), "waited=%.1f" % waited)
	if ping.is_empty():
		return
	var id: int = int(ping.get("id", 0))
	_advance(1.0)
	ping = _ai.pings_by_id.get(id, {})
	_check("auto scout preview stays pending before 3s", String(ping.get("status", "")) == "pending", "status=%s" % str(ping.get("status", "")))
	_check("auto scout preview has no squad yet", _ai.scout_tasks.is_empty(), "tasks=%d" % _ai.scout_tasks.size())
	_game.cancel_ping(id)
	_advance(0.4)
	ping = _ai.pings_by_id.get(id, {})
	_check("canceling auto scout preview cancels it", String(ping.get("status", "")) == "canceled", "status=%s reason=%s" % [str(ping.get("status", "")), str(ping.get("reason", ""))])
	_check("canceled auto scout starts no task", _ai.scout_tasks.is_empty(), "tasks=%d" % _ai.scout_tasks.size())

func _test_auto_scout_continue() -> void:
	_new_game(44)
	var map: MapData = _game.map_data
	# Leave cluster 5 and special 1 unknown. On this seed cluster 5 is the
	# nearest unknown landmark and special 1 (the continuation target) is
	# about 47m from it, inside SCOUT_CONTINUE_RADIUS but outside a scout's vision.
	for ci in range(map.clusters.size()):
		if ci == 5:
			_ai.scouted_clusters.erase(ci)
		else:
			_ai.scouted_clusters[ci] = true
	for si in range(map.special_defs.size()):
		if si == 1:
			_ai.scouted_specials.erase(si)
		else:
			_ai.scouted_specials[si] = true
	var stage: Vector3 = _ai._staging_origin()
	_game.spawn_unit(0, "scout", _walkable_near(map, stage))
	var waited: float = 0.0
	var ping: Dictionary = {}
	while waited < 2.0 and ping.is_empty():
		_advance(0.2)
		waited += 0.2
		ping = _find_auto_ping("scout", ["pending"])
	_check("automatic scout preview appears for continuation test", not ping.is_empty(), "waited=%.1f" % waited)
	if ping.is_empty():
		return
	var old_id: int = int(ping.get("id", 0))
	waited = 0.0
	while waited < 4.0 and String(ping.get("status", "")) != "accepted":
		_advance(0.2)
		waited += 0.2
		ping = _ai.pings_by_id.get(old_id, {})
	_check("auto scout preview accepted for continuation test", String(ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(ping.get("status", "")), str(ping.get("reason", ""))])
	waited = 0.0
	while waited < 1.0 and _ai.scout_tasks.is_empty():
		_advance(0.2)
		waited += 0.2
	_check("auto scout preview becomes one task", _ai.scout_tasks.size() == 1, "tasks=%d" % _ai.scout_tasks.size())
	if _ai.scout_tasks.is_empty():
		return
	var task: Dictionary = _ai.scout_tasks[0]
	var unit: Unit = _ai._scout_task_unit(task)
	unit.global_position = _walkable_near(map, task["pos"])
	_advance(0.4)
	task = _ai.scout_tasks[0]
	_ai._complete_scout_task(task)
	_check("completed auto scout ping is finished", String(_ai.pings_by_id.get(old_id, {}).get("status", "")) == "completed", "status=%s" % str(_ai.pings_by_id.get(old_id, {}).get("status", "")))
	_check("completed auto scout starts the 60s auto-scout cooldown", _ai._auto_scout_ready_at > _ai.game.sim_time, "ready_at=%.1f now=%.1f" % [_ai._auto_scout_ready_at, _ai.game.sim_time])
	var follow_up: Dictionary = _find_auto_ping("scout", ["pending"])
	_check("auto-scout cooldown suppresses immediate chained scouting", follow_up.is_empty(), "follow_up=%s tasks=%d" % [str(follow_up.get("id", 0)), _ai.scout_tasks.size()])

func _test_manual_scout_queue() -> void:
	_new_game(45)
	var map: MapData = _game.map_data
	var center_a: Vector3 = map.cell_to_world(map.clusters[2]["center"], true)
	var center_b: Vector3 = map.cell_to_world(map.clusters[3]["center"], true)
	var center_c: Vector3 = map.cell_to_world(map.clusters[4]["center"], true)
	var first: Dictionary = _game.player_ping("scout", center_a)
	_advance(0.9)
	var first_ping: Dictionary = _ai.pings_by_id.get(int(first.get("id", 0)), {})
	_check("first scout ping is accepted without a unit", String(first_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(first_ping.get("status", "")), str(first_ping.get("reason", ""))])
	_check("accepted scout ping waits for a unit", _ai.scout_tasks.is_empty(), "tasks=%d" % _ai.scout_tasks.size())
	var stage: Vector3 = _ai._staging_origin()
	_game.spawn_unit(0, "scout", _walkable_near(map, stage + Vector3(-3.0, 0.0, 0.0)))
	_game.spawn_unit(0, "scout", _walkable_near(map, stage + Vector3(3.0, 0.0, 0.0)))
	_advance(0.5)
	_check("waiting scout order gets a unit", _ai.scout_tasks.size() == 1, "tasks=%d" % _ai.scout_tasks.size())
	var second: Dictionary = _game.player_ping("scout", center_b)
	_advance(1.0)
	var second_ping: Dictionary = _ai.pings_by_id.get(int(second.get("id", 0)), {})
	_check("second scout ping is accepted", String(second_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(second_ping.get("status", "")), str(second_ping.get("reason", ""))])
	_advance(0.4)
	_check("two scout squads are allowed", _ai.scout_tasks.size() == 2, "tasks=%d" % _ai.scout_tasks.size())
	var third: Dictionary = _game.player_ping("scout", center_c)
	_advance(1.0)
	var third_ping: Dictionary = _ai.pings_by_id.get(int(third.get("id", 0)), {})
	_check("third scout ping is rejected", String(third_ping.get("status", "")) == "rejected" and String(third_ping.get("reason", "")).contains("最多"), "status=%s reason=%s" % [str(third_ping.get("status", "")), str(third_ping.get("reason", ""))])

func _test_friendly_only_collision() -> void:
	_new_game(46)
	var map: MapData = _game.map_data
	var arena: Vector3 = _walkable_near(map, _ai._staging_origin() + Vector3(18.0, 0.0, 0.0))
	var friendly_a: Unit = _game.spawn_unit(0, "melee", arena)
	var friendly_b: Unit = _game.spawn_unit(3, "melee", arena)
	_game._resolve_unit_overlaps()
	_check("allied units push each other apart", _dist_xz(friendly_a.global_position, friendly_b.global_position) > 0.2, "dist=%.2f" % _dist_xz(friendly_a.global_position, friendly_b.global_position))
	var enemy_pos: Vector3 = _walkable_near(map, arena + Vector3(8.0, 0.0, 8.0))
	var non_allied_a: Unit = _game.spawn_unit(0, "melee", enemy_pos)
	var non_allied_b: Unit = _game.spawn_unit(1, "melee", enemy_pos)
	_game._resolve_unit_overlaps()
	_check("non-allied units are not pushed", _dist_xz(non_allied_a.global_position, non_allied_b.global_position) < 0.05, "dist=%.2f" % _dist_xz(non_allied_a.global_position, non_allied_b.global_position))

func _test_air_collision_rules() -> void:
	_new_game(46)
	var map: MapData = _game.map_data
	var arena: Vector3 = _walkable_near(map, _ai._staging_origin() + Vector3(18.0, 0.0, 0.0))
	var ground: Unit = _game.spawn_unit(0, "melee", arena)
	var air: Unit = _game.spawn_unit(0, "air", arena)
	_game._resolve_unit_overlaps()
	_check("air units do not collide with friendly ground units", _dist_xz(ground.global_position, air.global_position) < 0.05, "dist=%.2f" % _dist_xz(ground.global_position, air.global_position))
	var air_pos: Vector3 = _walkable_near(map, arena + Vector3(8.0, 0.0, 8.0))
	var air_a: Unit = _game.spawn_unit(0, "air", air_pos)
	var air_b: Unit = _game.spawn_unit(3, "air", air_pos)
	_game._resolve_unit_overlaps()
	_check("friendly air units still spread apart", _dist_xz(air_a.global_position, air_b.global_position) > 0.2, "dist=%.2f" % _dist_xz(air_a.global_position, air_b.global_position))

func _test_mortar_splash_skips_air() -> void:
	_new_game(47)
	var map: MapData = _game.map_data
	var arena: Vector3 = _walkable_near(map, _ai._staging_origin() + Vector3(18.0, 0.0, 0.0))
	var attacker: Unit = _game.spawn_unit(0, "siege", arena)
	var air: Unit = _game.spawn_unit(1, "air", arena)
	var ground: Unit = _game.spawn_unit(1, "ranged", _walkable_near(map, arena + Vector3(1.5, 0.0, 0.0)))
	var air_hp: float = air.hp
	var ground_hp: float = ground.hp
	_game._apply_attack_damage(attacker, air, air.get_horizontal_position(), 50.0, 3.0)
	_check("mortar splash does not hit air units", is_equal_approx(air.hp, air_hp), "air_hp=%.1f before=%.1f" % [air.hp, air_hp])
	_check("mortar splash still hits ground units", ground.hp < ground_hp, "ground_hp=%.1f before=%.1f" % [ground.hp, ground_hp])

func _test_barracks_production_groups() -> void:
	_new_game(48)
	_check("legacy unit id resolves to its shared group", GameData.barracks_group_for_value("ranged") == "infantry" and GameData.barracks_group_for_value("air") == "beast" and GameData.barracks_group_for_value("support") == "siege")
	_game.ai = null
	_game.team_resources[0] = 10000.0
	var hq_pos: Vector3 = _game.get_primary_hq_position(0)
	var groups: Array[String] = ["infantry", "beast", "siege"]
	for group_id in groups:
		var site: Vector2i = _game.find_build_site(0, "barracks", hq_pos, 10, 0.0, GameData.BASE_BUILD_RADIUS, true, Game.BUILDING_GAP_CELLS)
		var b: Building = _game.place_building(0, "barracks", site, group_id, true)
		_check("barracks %s uses shared label" % group_id, b != null and b.entity_label == GameData.barracks_group_name(group_id), str(b.entity_label) if b != null else "null")
		if b == null:
			continue
		b.finish_now()
		var units: Array = GameData.barracks_group_units(group_id)
		var accepted: bool = true
		for unit_type in units:
			accepted = accepted and b.add_train_order(String(unit_type))
		_check("%s barracks trains both group units" % group_id, accepted)
		var outsider: String = "support" if group_id == "infantry" else "melee"
		_check("%s barracks rejects other units" % group_id, not b.add_train_order(outsider))

func _spawn_units_around(center: Vector3, count: int, unit_type: String) -> Array[Unit]:
	var result: Array[Unit] = []
	for i in range(count):
		var angle: float = TAU * float(i) / float(max(count, 1))
		var offset: Vector3 = Vector3(cos(angle), 0.0, sin(angle)) * (3.0 + 0.5 * float(i % 3))
		var pos: Vector3 = _walkable_near(_game.map_data, center + offset)
		var unit: Unit = _game.spawn_unit(0, unit_type, pos)
		if unit != null:
			result.append(unit)
	return result

func _walkable_near(map: MapData, pos: Vector3) -> Vector3:
	var cell: Vector2i = map.nearest_walkable(map.world_to_cell(pos), true)
	if cell.x < 0:
		return pos
	return map.cell_to_world(cell, true)

func _find_auto_ping(type_name: String, statuses: Array) -> Dictionary:
	for id in _ai.pings_by_id.keys():
		var ping: Dictionary = _ai.pings_by_id[id]
		if String(ping.get("type", "")) == type_name and bool(ping.get("auto", false)) and statuses.has(String(ping.get("status", ""))):
			return ping
	return {}

func _advance(seconds: float) -> void:
	var elapsed: float = 0.0
	while elapsed < seconds and not _game.game_over:
		_game.step_sim(Game.FIXED_DT)
		_game.team_resources[0] = 0.0
		elapsed += Game.FIXED_DT

func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("PASS: %s" % label)
	else:
		_failures += 1
		print("FAIL: %s (%s)" % [label, detail])

func _dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

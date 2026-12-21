extends SceneTree
## Headless mechanics test for formation waves and the defend rules.
## Usage: Godot --headless --path . --script tests/test_formation.gd

var _failures: int = 0
var _game: Game = null
var _ai: AICommander = null

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	var game: Game = Game.new()
	root.add_child(game)
	game.start(42, false)
	_game = game
	_ai = game.ai

	# Isolate formation mechanics from normal production/scouting/auto attacks.
	for ci in range(game.map_data.clusters.size()):
		_ai.scouted_clusters[ci] = true
	for si in range(game.map_data.special_defs.size()):
		_ai.scouted_specials[si] = true
	_ai.enemy_recon_time = _ai.sim_time + 100000.0
	_ai._release_scout()
	_ai._attack_cooldown_until = 0.0
	game.team_resources[0] = 0.0

	var stage: Vector3 = _ai._staging_origin()
	var enemy_hq: Vector3 = game.get_primary_hq_position(1)
	var spawned: Array[Unit] = _spawn_units_around(stage, 8, "ranged")
	_advance(0.3, true)
	_check("eight units are staged", _ai._staging_units().size() >= 8, "staged=%d spawned=%d" % [_ai._staging_units().size(), spawned.size()])

	# --- Attack a point, keep reserves at staging, reinforce in a group of four. ---
	var attack_result: Dictionary = _ping("attack", enemy_hq)
	var attack_ping: Dictionary = _wait_ping(int(attack_result.get("id", 0)), ["accepted", "rejected"], 2.0)
	_check("attack accepted", String(attack_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(attack_ping.get("status", "")), str(attack_ping.get("reason", ""))])
	_check("attack forms a squad", _ai.squad_state == "attacking" and _ai._squad_units().size() >= 8, "state=%s squad=%d" % [str(_ai.squad_state), _ai._squad_units().size()])

	var wait_depart: float = 0.0
	while wait_depart < 15.0 and _ai._all_within(_ai._squad_units(), stage, 12.0):
		_advance(0.5, true)
		wait_depart += 0.5
	_check("squad leaves the staging point", not _ai._all_within(_ai._squad_units(), stage, 12.0), "waited=%.1f" % wait_depart)

	var first_reserve: Unit = _spawn_units_around(stage, 1, "ranged")[0]
	_advance(0.5, true)
	_check("one reserve is not merged", not _squad_has(first_reserve), "squad=%d" % _ai._squad_units().size())
	_check("reserve moves to staging", first_reserve.order_mode == "move", "mode=%s dest=%s" % [str(first_reserve.order_mode), str(first_reserve.order_dest)])

	var more_reserves: Array[Unit] = _spawn_units_around(stage, 3, "ranged")
	_advance(0.8, true)
	_check("four reserves merge into squad", _squad_has(first_reserve) and _squad_has(more_reserves[0]) and _squad_has(more_reserves[1]) and _squad_has(more_reserves[2]), "squad=%d" % _ai._squad_units().size())

	# --- All-in absorbs even a single new production unit. ---
	var all_in_result: Dictionary = _ping("all_in", enemy_hq)
	var all_in_ping: Dictionary = _wait_ping(int(all_in_result.get("id", 0)), ["accepted", "rejected"], 2.0)
	_check("all_in accepted", String(all_in_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(all_in_ping.get("status", "")), str(all_in_ping.get("reason", ""))])
	_check("all_in is active", bool(_ai.squad_all_in), "all_in=%s" % str(_ai.squad_all_in))
	_check("all_in cancels the previous attack ping", String(_ping_by_id(int(attack_result.get("id", 0))).get("status", "")) == "canceled", "status=%s" % str(_ping_by_id(int(attack_result.get("id", 0))).get("status", "")))
	var lone: Unit = _spawn_units_around(stage, 1, "ranged")[0]
	_advance(0.8, true)
	_check("all_in absorbs one new unit", _squad_has(lone), "squad=%d" % _ai._squad_units().size())

	# All-in deliberately skips the temporary regroup. Cancel it and issue a
	# regular attack again before checking the dispersion regroup behaviour.
	_game.cancel_ping(int(all_in_result.get("id", 0)))
	_advance(0.3, true)
	attack_result = _ping("attack", enemy_hq)
	var regroup_attack_ping: Dictionary = _wait_ping(int(attack_result.get("id", 0)), ["accepted", "rejected"], 2.0)
	_check("attack accepted after all_in cancellation", String(regroup_attack_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(regroup_attack_ping.get("status", "")), str(regroup_attack_ping.get("reason", ""))])
	_check("regular attack clears all_in", not _ai.squad_all_in, "all_in=%s" % str(_ai.squad_all_in))

	# --- Dispersion creates a temporary regrouping point on the way. ---
	var squad_for_regroup: Array[Unit] = _ai._squad_units()
	if squad_for_regroup.size() >= 2:
		var centroid: Vector3 = _ai._army_centroid(squad_for_regroup)
		var toward_target: Vector3 = _ai.squad_target - centroid
		toward_target.y = 0.0
		var side: Vector3 = Vector3(-toward_target.z, 0.0, toward_target.x)
		if side.length() > 0.1:
			side = side.normalized()
		squad_for_regroup[0].global_position = _walkable_near(game.map_data, centroid + side * 24.0)
		squad_for_regroup[0].order_attack_move(_ai.squad_target)
		_advance(0.5, true)
		_check("dispersion starts a regroup", _ai._regroup_until >= 0.0, "regroup_until=%.1f spread_point=%s" % [_ai._regroup_until, str(_ai._regroup_point)])

	# --- Retreat requires the whole squad; attack/all_in pings are canceled. ---
	var retreat_result: Dictionary = _ping("retreat", stage)
	var retreat_id: int = int(retreat_result.get("id", 0))
	var retreat_ping: Dictionary = _wait_ping(retreat_id, ["accepted", "rejected"], 2.0)
	_check("retreat accepted", String(retreat_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(retreat_ping.get("status", "")), str(retreat_ping.get("reason", ""))])
	_check("retreat state active", _ai.squad_state == "retreating", "state=%s" % str(_ai.squad_state))
	_check("retreat cancels attack", String(_ping_by_id(int(attack_result.get("id", 0))).get("status", "")) == "canceled", "status=%s" % str(_ping_by_id(int(attack_result.get("id", 0))).get("status", "")))
	_check("retreat cancels all_in", String(_ping_by_id(int(all_in_result.get("id", 0))).get("status", "")) == "canceled", "status=%s" % str(_ping_by_id(int(all_in_result.get("id", 0))).get("status", "")))
	_check("retreat clears all_in flag", not _ai.squad_all_in, "all_in=%s" % str(_ai.squad_all_in))

	var retreat_squad: Array[Unit] = _ai._squad_units()
	if retreat_squad.size() >= 2:
		var laggard: Unit = retreat_squad[0]
		var far_pos: Vector3 = _walkable_near(game.map_data, enemy_hq + Vector3(0.0, 0.0, 16.0))
		laggard.global_position = far_pos
		laggard.order_move_to(stage, "retreat", true)
		for i in range(1, retreat_squad.size()):
			var unit: Unit = retreat_squad[i]
			var angle: float = TAU * float(i) / float(max(retreat_squad.size(), 1))
			unit.global_position = _walkable_near(game.map_data, stage + Vector3(cos(angle), 0.0, sin(angle)) * 4.0)
			unit.order_move_to(stage, "retreat", true)
		_advance(2.6, true)
		_check("retreat waits for the laggard", String(_ping_by_id(retreat_id).get("status", "")) != "completed", "status=%s" % str(_ping_by_id(retreat_id).get("status", "")))
		laggard.global_position = _walkable_near(game.map_data, stage + Vector3(4.0, 0.0, 0.0))
		laggard.order_move_to(stage, "retreat", true)
		var wait_complete: float = 0.0
		while wait_complete < 6.0 and String(_ping_by_id(retreat_id).get("status", "")) != "completed":
			_advance(0.2, true)
			wait_complete += 0.2
		_check("retreat completes after everyone arrives", String(_ping_by_id(retreat_id).get("status", "")) == "completed", "status=%s" % str(_ping_by_id(retreat_id).get("status", "")))
		_check("retreat returns squad to idle", _ai.squad_state == "idle", "state=%s" % str(_ai.squad_state))
		_check("retreat completion sets a regroup cooldown", _ai._attack_cooldown_until > _ai.sim_time + 5.0, "cooldown_until=%.1f now=%.1f" % [_ai._attack_cooldown_until, _ai.sim_time])

	# --- Defend pings only request a tower. They never retask the attack squad or reserves. ---
	_ai._attack_cooldown_until = 1000000.0
	_gather_units_at_stage(_ai._field_units(), stage)
	_advance(0.4, true)
	_check("army restaged for defend tests", _ai._staging_units().size() >= 8, "staged=%d" % _ai._staging_units().size())
	var attack_two_result: Dictionary = _ping("attack", enemy_hq)
	var attack_two_id: int = int(attack_two_result.get("id", 0))
	var attack_two_ping: Dictionary = _wait_ping(attack_two_id, ["accepted", "rejected"], 2.0)
	_check("second attack accepted", String(attack_two_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(attack_two_ping.get("status", "")), str(attack_two_ping.get("reason", ""))])
	var reserve: Unit = _spawn_units_around(stage, 1, "ranged")[0]
	_advance(0.5, true)

	var ids_before: Array[int] = []
	for unit in _ai._squad_units():
		ids_before.append(unit.get_instance_id())
	var near_defend: Vector3 = _find_near_defend_point(stage)
	_check("near defend test point exists", near_defend != Vector3.ZERO, "stage=%s" % str(stage))
	_check("near defend is inside the build radius", _ai._within_build_range(near_defend), "pos=%s" % str(near_defend))
	var no_construction_before: bool = _ai._own_construction_count() == 0
	_check("no construction before the emergency tower", no_construction_before, "constructing=%d" % _ai._own_construction_count())
	var towers_before: int = _count_towers()
	var near_result: Dictionary = _ping("defend", near_defend)
	_advance(1.2, true)
	var near_ping: Dictionary = _ping_by_id(int(near_result.get("id", 0)))
	_check("near defend accepted", String(near_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(near_ping.get("status", "")), str(near_ping.get("reason", ""))])
	_check("near defend does not change the attacking squad", _ai.squad_state == "attacking" and _ai.squad_manual, "state=%s manual=%s" % [str(_ai.squad_state), str(_ai.squad_manual)])
	var same_squad: bool = ids_before.size() == _ai._squad_units().size()
	for unit in _ai._squad_units():
		if not ids_before.has(unit.get_instance_id()):
			same_squad = false
	_check("near defend leaves squad membership unchanged", same_squad, "before=%d after=%d" % [ids_before.size(), _ai._squad_units().size()])
	_check("near defend leaves the attack goal unchanged", String(_ai.current_goal.get("mode", "")) == "attack", "goal=%s label=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("label", ""))])
	var reserve_on_defend: bool = reserve.order_mode == "attack_move" and _dist_xz(reserve.order_dest, near_defend) <= 2.0
	_check("near defend leaves the reserve out of the defence", not reserve_on_defend, "mode=%s dest=%s near=%s" % [str(reserve.order_mode), str(reserve.order_dest), str(near_defend)])
	game.team_resources[0] = 320.0
	var waited_tower: float = 0.0
	while waited_tower < 3.0 and String(_ping_by_id(int(near_result.get("id", 0))).get("status", "")) == "accepted":
		_advance(0.2, false)
		waited_tower += 0.2
	_check("near defend builds a tower", _count_towers() > towers_before, "before=%d after=%d" % [towers_before, _count_towers()])
	_check("defend ping completes only after the tower is built", String(_ping_by_id(int(near_result.get("id", 0))).get("status", "")) == "completed", "status=%s" % str(_ping_by_id(int(near_result.get("id", 0))).get("status", "")))
	_check("defend acceptance says it will not move troops", _transcript_contains("不调动部队"), "transcript=%s" % str(_ai.transcript))
	game.cancel_ping(int(near_result.get("id", 0)))
	_advance(0.8, true)

	var squad_now: Array[Unit] = _ai._squad_units()
	var centroid_now: Vector3 = _ai._army_centroid(squad_now)
	var target_now: Vector3 = _ai.squad_target
	var target_distance: float = _dist_xz(centroid_now, target_now)
	var far_point: Vector3 = _find_far_defend_point(centroid_now, target_now)
	_check("a far defend test point exists", far_point != Vector3.ZERO, "centroid=%s target=%s" % [str(centroid_now), str(target_now)])
	if far_point != Vector3.ZERO:
		var far_result: Dictionary = _ping("defend", far_point)
		_advance(1.2, true)
		var far_ping: Dictionary = _ping_by_id(int(far_result.get("id", 0)))
		_check("far defend is rejected", String(far_ping.get("status", "")) == "rejected" and String(far_ping.get("reason", "")).contains("不在总部建造范围"), "status=%s reason=%s dist_to_defend=%.1f dist_to_attack=%.1f" % [str(far_ping.get("status", "")), str(far_ping.get("reason", "")), _dist_xz(centroid_now, far_point), target_distance])
		_check("far defend does not end the attack squad", _ai.squad_state == "attacking", "state=%s" % str(_ai.squad_state))
		_check("far defend does not cancel the attack ping", String(_ping_by_id(attack_two_id).get("status", "")) == "accepted", "status=%s" % str(_ping_by_id(attack_two_id).get("status", "")))

	# Even a point closer to the squad than the attack target must not cancel the
	# attack, because defence pings are now tower-only.
	var close_point: Vector3 = _find_close_defend_point(centroid_now, target_now)
	_check("a close defend test point exists", close_point != Vector3.ZERO, "centroid=%s target=%s" % [str(centroid_now), str(target_now)])
	if close_point != Vector3.ZERO:
		var close_result: Dictionary = _ping("defend", close_point)
		_advance(1.2, true)
		var close_ping: Dictionary = _ping_by_id(int(close_result.get("id", 0)))
		_check("outside-base defend is rejected even when close to the squad", String(close_ping.get("status", "")) == "rejected", "status=%s reason=%s" % [str(close_ping.get("status", "")), str(close_ping.get("reason", ""))])
		_check("close-base defend still leaves the attack squad attacking", _ai.squad_state == "attacking", "state=%s" % str(_ai.squad_state))

	print("end t=%.1f failures=%d" % [game.sim_time, _failures])
	game.queue_free()
	quit(1 if _failures > 0 else 0)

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

func _gather_units_at_stage(units: Array[Unit], stage: Vector3) -> void:
	for i in range(units.size()):
		var angle: float = TAU * float(i) / float(max(units.size(), 1))
		var pos: Vector3 = _walkable_near(_game.map_data, stage + Vector3(cos(angle), 0.0, sin(angle)) * (2.5 + 0.5 * float(i % 4)))
		units[i].global_position = pos
		units[i].order_move_to(stage, "move", false)

func _walkable_near(map: MapData, pos: Vector3) -> Vector3:
	var cell: Vector2i = map.nearest_walkable(map.world_to_cell(pos), true)
	if cell.x < 0:
		return pos
	return map.cell_to_world(cell, true)

func _find_near_defend_point(stage: Vector3) -> Vector3:
	var map: MapData = _game.map_data
	var hq: Vector3 = _game.get_primary_hq_position(0)
	var direction: Vector3 = hq - stage
	direction.y = 0.0
	if direction.length() < 0.1:
		direction = Vector3(0.0, 0.0, 1.0)
	direction = direction.normalized()
	var tower_radius: float = _ai._tower_spacing_radius()
	for distance in [12.0, 10.0, 14.0, 8.0]:
		var pos: Vector3 = _walkable_near(map, hq + direction * distance)
		if not _ai._within_build_range(pos):
			continue
		if _dist_xz(pos, stage) <= 16.0:
			continue
		if _ai._has_tower_near(pos, tower_radius):
			continue
		if _ai._find_tower_site(pos, tower_radius).x < 0:
			continue
		return pos
	return Vector3.ZERO

func _find_far_defend_point(centroid: Vector3, target: Vector3) -> Vector3:
	var map: MapData = _game.map_data
	var target_distance: float = _dist_xz(centroid, target)
	var corner_cells: Array[Vector2i] = [
		Vector2i(39, 0), Vector2i(38, 1), Vector2i(39, 39), Vector2i(38, 38),
		Vector2i(0, 0), Vector2i(1, 1), Vector2i(0, 39), Vector2i(1, 38),
		Vector2i(39, 20), Vector2i(20, 0), Vector2i(39, 30), Vector2i(30, 0),
	]
	for cell in corner_cells:
		var walkable: Vector2i = map.nearest_walkable(cell, true)
		if walkable.x < 0:
			continue
		var pos: Vector3 = map.cell_to_world(walkable, true)
		if _ai._within_build_range(pos):
			continue
		if _dist_xz(centroid, pos) <= target_distance + 2.0:
			continue
		if not _ai._can_reach(pos):
			continue
		return pos
	return Vector3.ZERO

func _find_close_defend_point(centroid: Vector3, target: Vector3) -> Vector3:
	var map: MapData = _game.map_data
	var target_distance: float = _dist_xz(centroid, target)
	for fraction in [0.5, 0.4, 0.35, 0.6, 0.3, 0.7]:
		var pos: Vector3 = _walkable_near(map, centroid.lerp(target, float(fraction)))
		if _ai._within_build_range(pos):
			continue
		if _dist_xz(centroid, pos) >= target_distance - 2.0:
			continue
		if not _ai._can_reach(pos):
			continue
		return pos
	return Vector3.ZERO

func _count_towers() -> int:
	var count: int = 0
	for b in _game.get_team_buildings(0):
		var building: Building = b
		if building.building_kind == "tower" and building.alive:
			count += 1
	return count

func _squad_has(unit: Unit) -> bool:
	return unit != null and unit.alive and _ai.squad_ids.has(unit.get_instance_id())

func _transcript_contains(needle: String) -> bool:
	for entry in _ai.transcript:
		if String(entry.get("text", "")).contains(needle):
			return true
	return false

func _ping(ping_type: String, pos: Vector3) -> Dictionary:
	var result: Dictionary = _game.player_ping(ping_type, pos)
	if not bool(result.get("ok", false)):
		_failures += 1
		print("FAIL: player_ping(%s) returned %s" % [ping_type, str(result)])
	return result

func _ping_by_id(value) -> Dictionary:
	var id: int = 0
	if value is Dictionary:
		id = int(value.get("id", 0))
	else:
		id = int(value)
	return _ai.pings_by_id.get(id, {})

func _wait_ping(ping_id: int, statuses: Array, max_seconds: float) -> Dictionary:
	var waited: float = 0.0
	while waited < max_seconds:
		_advance(0.1, true)
		waited += 0.1
		var ping: Dictionary = _ai.pings_by_id.get(ping_id, {})
		if statuses.has(String(ping.get("status", ""))):
			return ping
	return _ai.pings_by_id.get(ping_id, {})

func _advance(seconds: float, keep_zero: bool = true) -> void:
	var elapsed: float = 0.0
	while elapsed < seconds and not _game.game_over:
		_game.step_sim(Game.FIXED_DT)
		elapsed += Game.FIXED_DT
		if keep_zero:
			_game.team_resources[0] = 0.0

func _check(label: String, condition: bool, detail: String) -> void:
	if condition:
		print("PASS: %s" % label)
	else:
		_failures += 1
		print("FAIL: %s (%s)" % [label, detail])

func _dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

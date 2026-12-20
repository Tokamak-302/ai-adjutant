extends SceneTree
## Headless mechanics test for persistent rally orders, formation isolation and
## reserve defence priority when the base is attacked.
## Usage: Godot --headless --path . --script tests/test_rally.gd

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

	# Isolate orders from auto production, scouting, specials and automatic pushes.
	for ci in range(game.map_data.clusters.size()):
		_ai.scouted_clusters[ci] = true
	for si in range(game.map_data.special_defs.size()):
		_ai.scouted_specials[si] = true
	_ai.enemy_recon_time = _ai.sim_time + 100000.0
	_ai._release_scout()
	_ai._attack_cooldown_until = 1000000.0
	game.team_resources[0] = 0.0
	_advance(0.3, true)

	var map: MapData = game.map_data
	var stage: Vector3 = _ai._staging_origin()
	var enemy_hq: Vector3 = _ai.game.get_primary_hq_position(1)
	var direction: Vector3 = enemy_hq - stage
	direction.y = 0.0
	direction = direction.normalized()
	var initial_pos: Vector3 = _walkable_near(map, stage + direction * 18.0)
	var attack_target: Vector3 = _walkable_near(map, stage + direction * 48.0)
	_check("attack target differs from staging point", _dist_xz(attack_target, stage) > 30.0, "stage=%s target=%s" % [str(stage), str(attack_target)])

	var lead: Unit = _spawn_unit(initial_pos, "ranged")
	_advance(0.3, true)
	_check("lead unit starts outside the staging radius", not _ai._staging_units().has(lead), "staged=%d" % _ai._staging_units().size())

	# A single field unit outside the formation can still receive an attack order.
	var attack_result: Dictionary = _ping("attack", attack_target)
	var attack_ping: Dictionary = _wait_ping(int(attack_result.get("id", 0)), ["accepted", "rejected"], 2.0)
	_check("attack accepted with one non-staged unit", String(attack_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(attack_ping.get("status", "")), str(attack_ping.get("reason", ""))])
	_check("attack forms a one-unit squad", _ai.squad_state == "attacking" and _squad_has(lead) and _ai._squad_units().size() == 1, "state=%s squad=%d" % [str(_ai.squad_state), _ai._squad_units().size()])
	var squad_ids_before: Array[int] = [lead.get_instance_id()]
	var target_before: Vector3 = _ai.squad_target

	# A rally order is persistent and must not pull an already attacking squad.
	var rally_pos: Vector3 = _walkable_near(map, stage + Vector3(0.0, 0.0, 14.0))
	var rally_result: Dictionary = _ping("rally", rally_pos)
	var rally_ping: Dictionary = _wait_ping(int(rally_result.get("id", 0)), ["accepted", "rejected"], 2.0)
	_check("rally accepted", String(rally_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(rally_ping.get("status", "")), str(rally_ping.get("reason", ""))])
	var ids_after_rally: Array[int] = []
	for unit in _ai._squad_units():
		ids_after_rally.append(unit.get_instance_id())
	_check("rally leaves the attacking squad unchanged", _ai.squad_state == "attacking" and ids_after_rally == squad_ids_before and _ai.squad_target.distance_to(target_before) <= 0.1, "state=%s ids=%s target=%s" % [str(_ai.squad_state), str(ids_after_rally), str(_ai.squad_target)])

	# New troops go to the persistent rally point and are not merged into the attack.
	var fresh: Unit = _spawn_unit(stage, "ranged")
	_advance(1.2, true)
	_check("new unit stays out of the attacking squad", not _squad_has(fresh) and _ai._squad_units().size() == 1, "squad=%d" % _ai._squad_units().size())
	var fresh_heading_to_rally: bool = fresh.order_mode == "move" and _dist_xz(fresh.order_dest, rally_pos) <= 3.0
	_check("new unit is ordered to the persistent rally", fresh_heading_to_rally, "mode=%s dest=%s rally=%s" % [str(fresh.order_mode), str(fresh.order_dest), str(rally_pos)])

	# Simulate an attack on the base. Reserves must defend instead of sitting at
	# the rally, while the already-committed attack squad keeps attacking.
	var own_hq: Vector3 = _ai.game.get_primary_hq_position(0)
	_ai._inferred_threat_pos = own_hq
	_ai._inferred_threat_until = _ai.sim_time + 10.0
	_advance(1.5, true)
	_check("base threat is detected", _ai.base_threat, "threat=%s until=%.1f now=%.1f" % [str(_ai.base_threat), _ai._inferred_threat_until, _ai.sim_time])
	_check("reserve responds to the base attack", fresh.order_mode == "attack_move" and _dist_xz(fresh.order_dest, own_hq) <= 4.0, "mode=%s dest=%s hq=%s" % [str(fresh.order_mode), str(fresh.order_dest), str(own_hq)])
	_check("base attack keeps the committed squad attacking", _ai.squad_state == "attacking" and _squad_has(lead), "state=%s squad=%d" % [str(_ai.squad_state), _ai._squad_units().size()])
	_check("base attack marks a split defence", String(_ai.current_goal.get("mode", "")) == "split_defend", "goal=%s label=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("label", ""))])

	# The rally must still be live afterwards and pull the reserve back once the
	# base threat ends (the attack may finish independently; the rally may not).
	_ai._inferred_threat_until = -1.0
	_advance(2.0, true)
	_check("rally is still active after base defence", String(_ping_by_id(rally_result).get("status", "")) == "accepted" and _ai._accepted_ping("rally").size() > 0, "status=%s" % str(_ping_by_id(rally_result).get("status", "")))
	_check("reserve returns to the persistent rally", fresh.order_mode == "move" and _dist_xz(fresh.order_dest, rally_pos) <= 6.0, "mode=%s dest=%s rally=%s" % [str(fresh.order_mode), str(fresh.order_dest), str(rally_pos)])

	_advance(12.0, true)
	_check("rally persists while units stand on it", String(_ping_by_id(rally_result).get("status", "")) == "accepted" and _ai._accepted_ping("rally").size() > 0, "status=%s" % str(_ping_by_id(rally_result).get("status", "")))
	_check("rally unit arrives and stays at the rally point", _dist_xz(fresh.get_horizontal_position(), rally_pos) <= 4.0, "pos=%s rally=%s" % [str(fresh.get_horizontal_position()), str(rally_pos)])

	# Canceling the rally is the only normal way to remove it.
	_game.cancel_ping(int(rally_result.get("id", 0)))
	_advance(0.4, true)
	_check("canceling rally removes it", String(_ping_by_id(rally_result).get("status", "")) == "canceled" and _ai._accepted_ping("rally").is_empty(), "status=%s" % str(_ping_by_id(rally_result).get("status", "")))

	print("end t=%.1f failures=%d" % [_game.sim_time, _failures])
	_game.queue_free()
	quit(1 if _failures > 0 else 0)

func _spawn_unit(pos: Vector3, unit_type: String) -> Unit:
	var unit: Unit = _game.spawn_unit(0, unit_type, _walkable_near(_game.map_data, pos))
	if unit == null:
		_failures += 1
		print("FAIL: could not spawn %s at %s" % [unit_type, str(pos)])
	return unit

func _walkable_near(map: MapData, pos: Vector3) -> Vector3:
	var cell: Vector2i = map.nearest_walkable(map.world_to_cell(pos), true)
	if cell.x < 0:
		return pos
	return map.cell_to_world(cell, true)

func _squad_has(unit: Unit) -> bool:
	return unit != null and unit.alive and _ai.squad_ids.has(unit.get_instance_id())

func _ping(ping_type: String, pos: Vector3) -> Dictionary:
	var result: Dictionary = _game.player_ping(ping_type, pos)
	if not bool(result.get("ok", false)):
		_failures += 1
		print("FAIL: player_ping(%s) returned %s" % [ping_type, str(result)])
	return result

func _ping_by_id(result: Dictionary) -> Dictionary:
	return _ai.pings_by_id.get(int(result.get("id", 0)), {})

func _wait_ping(ping_id: int, statuses: Array, max_seconds: float) -> Dictionary:
	var waited: float = 0.0
	while waited < max_seconds:
		_advance(0.1, false)
		waited += 0.1
		var ping: Dictionary = _ai.pings_by_id.get(ping_id, {})
		if statuses.has(String(ping.get("status", ""))):
			return ping
	return _ai.pings_by_id.get(ping_id, {})

func _advance(seconds: float, keep_zero: bool) -> void:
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

extends SceneTree
## Headless acceptance test for the v0.1 command changes:
## grouped hotkeys, cancel-attack retreat, auto-completing production,
## all_defend, and harass retreat on >1/3 losses.
## Usage: Godot --headless --path . --script tests/test_new_commands.gd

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
	_advance(95.0)
	var ally_hq: Vector3 = game.get_primary_hq_position(0)
	var enemy_hq: Vector3 = game.get_primary_hq_position(1)
	var map: MapData = game.map_data

	# Static command-panel shape.
	var expected_order: Array = ["attack", "all_in", "defend", "all_defend", "expand", "production", "scout", "harass", "rally"]
	_check("PING_ORDER is the 9 grouped commands", GameData.PING_ORDER == expected_order, str(GameData.PING_ORDER))
	_check("retreat is no longer a player command", not GameData.PINGS.has("retreat") or not GameData.PING_ORDER.has("retreat"))
	var group_ok: bool = GameData.PING_GROUPS.size() == 5
	var flat: Array = []
	if group_ok:
		var expected_sizes: Array = [2, 2, 2, 2, 1]
		for i in GameData.PING_GROUPS.size():
			var group: Dictionary = GameData.PING_GROUPS[i]
			var types: Array = group.get("types", [])
			if types.size() != expected_sizes[i]:
				group_ok = false
			flat.append_array(types)
	_check("groups are 2/2/2/2/1 in panel order", group_ok and flat == expected_order, str(GameData.PING_GROUPS))
	_check("retreat is an internal-only command", GameData.PINGS.has("retreat") and not GameData.PING_ORDER.has("retreat"))
	var expected_hotkeys: Dictionary = {
		"attack": KEY_1, "all_in": KEY_Q, "defend": KEY_2, "all_defend": KEY_W,
		"expand": KEY_3, "production": KEY_E, "scout": KEY_4, "harass": KEY_R,
		"rally": KEY_F,
	}
	var hotkey_ok: bool = true
	var hotkey_debug: Dictionary = {}
	for ping_type in expected_order:
		hotkey_debug[ping_type] = [GameData.ping_hotkey_code(ping_type), GameData.ping_hotkey_label(ping_type)]
		if GameData.ping_hotkey_code(ping_type) != int(expected_hotkeys[ping_type]):
			hotkey_ok = false
		if GameData.ping_hotkey_label(ping_type) == "":
			hotkey_ok = false
	_check("hotkeys are left-hand 1/Q/2/W/3/E/4/R/F", hotkey_ok, str(hotkey_debug))

	# Rally point for retreats.
	var rally_pos: Vector3 = map.cell_to_world(map.S_ALLY + Vector2i(0, -6), true)
	var rally: Dictionary = _ping("rally", rally_pos)
	_advance(1.2)
	_check("rally accepted", String(_ping_by_id(rally).get("status", "")) == "accepted", str(_ping_by_id(rally).get("reason", "")))

	# Cancel the last attack -> retreat to the rally point.
	var attack: Dictionary = _ping("attack", enemy_hq)
	_advance(1.2)
	_check("attack accepted", String(_ping_by_id(attack).get("status", "")) == "accepted", str(_ping_by_id(attack).get("reason", "")))
	_game.cancel_ping(int(attack.get("id", 0)))
	_advance(1.2)
	var accepted_debug: Array = []
	for entry in _ai.pings_by_id.values():
		if String(entry.get("status", "")) == "accepted":
			accepted_debug.append("%d:%s(auto=%s)" % [int(entry.get("id", 0)), str(entry.get("type", "")), str(entry.get("auto", false))])
	_check("canceling the last attack publishes a retreat", String(_ai.current_goal.get("mode", "")) == "retreat" and String(_ai.current_goal.get("source", "")) == "ping", "goal=%s source=%s label=%s accepted=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("source", "")), str(_ai.current_goal.get("label", "")), str(accepted_debug)])
	var retreat_ping: Dictionary = _ai._accepted_ping("retreat")
	_check("retreat targets the rally point", not retreat_ping.is_empty() and _dist_xz(retreat_ping.get("pos", Vector3.ZERO), rally_pos) < 1.0, "retreat=%s rally=%s" % [str(retreat_ping.get("pos", Vector3.ZERO)), str(rally_pos)])
	if not retreat_ping.is_empty():
		_game.cancel_ping(int(retreat_ping.get("id", 0)))
	_advance(1.0)

	# All-defend: builds a tower and moves every available non-worker combat unit.
	var defend_point: Vector3 = _find_defend_point(ally_hq)
	if defend_point == Vector3.ZERO:
		_failures += 1
		print("FAIL: no valid all-defend point")
		return
	var all_defend: Dictionary = _ping("all_defend", defend_point)
	_advance(1.2)
	var all_defend_ping: Dictionary = _ping_by_id(all_defend)
	_check("all_defend accepted", String(all_defend_ping.get("status", "")) in ["accepted", "completed"], str(all_defend_ping.get("reason", "")))
	_check("all_defend becomes the troop goal", String(_ai.current_goal.get("mode", "")) == "all_defend" and String(_ai.current_goal.get("source", "")) == "ping", "goal=%s source=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("source", ""))])
	_advance(0.4)
	var moved: int = 0
	var expected: int = 0
	var working: bool = true
	var sample: Array = []
	for unit in game.get_team_units(0):
		if unit.is_worker():
			if String(unit.order_mode) == "attack_move" and _dist_xz(unit.order_dest, defend_point) < 2.0:
				working = false
			continue
		if _ai._is_active_scout(unit):
			continue
		expected += 1
		if String(unit.order_mode) == "attack_move" and _dist_xz(unit.order_dest, defend_point) < 2.0:
			moved += 1
		if sample.size() < 3:
			sample.append("%s/%s@%s" % [String(unit.order_mode), str(unit.order_dest), str(defend_point)])
	_check("all_defend moves all available troops", expected > 0 and moved == expected, "moved=%d expected=%d sample=%s" % [moved, expected, str(sample)])
	_check("all_defend leaves workers alone", working)
	_game.cancel_ping(int(all_defend.get("id", 0)))
	_advance(1.0)

	# Production auto-completes when the missing barracks is started.
	var production: Dictionary = _ping("production", ally_hq)
	_advance(1.2)
	var production_status: String = String(_ping_by_id(production).get("status", ""))
	var waited: float = 0.0
	while production_status == "accepted" and waited < 60.0:
		_advance(0.5)
		waited += 0.5
		production_status = String(_ping_by_id(production).get("status", ""))
	_check("production command auto-completes", production_status == "completed", "status=%s reason=%s waited=%.1f" % [production_status, str(_ping_by_id(production).get("reason", "")), waited])
	_check("production priority window closes", _ai.production_priority_until <= 0.0, "until=%.1f now=%.1f" % [_ai.production_priority_until, _ai.sim_time])

	# Harass: requires air/scout units; loses >1/3 -> retreat to rally.
	var base_exit: Vector3 = map.cell_to_world(map.S_ALLY + Vector2i(3, -3), true)
	for i in 3:
		game.spawn_unit(0, "air", base_exit + Vector3(float(i) * 2.0, 0.0, 0.0))
	for i in 3:
		game.spawn_unit(0, "scout", base_exit + Vector3(2.0, 0.0, float(i) * 2.0))
	_advance(0.2)
	var harass: Dictionary = _ping("harass", enemy_hq)
	_advance(1.2)
	var harass_ping: Dictionary = _ping_by_id(harass)
	_check("harass accepted", String(harass_ping.get("status", "")) == "accepted", str(harass_ping.get("reason", "")))
	_check("harass picked a valid kind", String(harass_ping.get("harass_kind", "")) in ["air", "scout"], str(harass_ping.get("harass_kind", "")))
	var task_ok: bool = not _ai.harass_task.is_empty() and int(_ai.harass_task.get("ping_id", 0)) == int(harass.get("id", 0))
	_check("harass task started", task_ok, str(_ai.harass_task.keys()))
	if task_ok:
		var ids: Array = _ai.harass_task.get("unit_ids", []).duplicate()
		var peak: int = int(_ai.harass_task.get("peak", ids.size()))
		var killed: int = 0
		while (peak - killed) * 3 >= peak * 2 and killed < ids.size():
			var victim: Unit = instance_from_id(int(ids[killed])) as Unit
			if victim != null:
				victim.take_damage(99999.0)
			killed += 1
		_advance(0.3)
		_check("loss over 1/3 switches harass to retreat", String(_ai.harass_task.get("state", "")) == "retreat", "state=%s peak=%d killed=%d" % [str(_ai.harass_task.get("state", "")), peak, killed])
		# Pull survivors to the rally point; the harassment ping must complete.
		for id_value in _ai.harass_task.get("unit_ids", []):
			var survivor: Unit = instance_from_id(int(id_value)) as Unit
			if survivor != null:
				survivor.global_position = Vector3(rally_pos.x, survivor.global_position.y, rally_pos.z)
		_advance(0.5)
		_check("harass completes after survivors reach rally", String(_ping_by_id(harass).get("status", "")) == "completed", "status=%s reason=%s" % [str(_ping_by_id(harass).get("status", "")), str(_ping_by_id(harass).get("reason", ""))])

	print("new_commands end t=%.1f failures=%d" % [_game.sim_time, _failures])
	_game.queue_free()
	quit(1 if _failures > 0 else 0)

func _ping(ping_type: String, pos: Vector3) -> Dictionary:
	var result: Dictionary = _game.player_ping(ping_type, pos)
	if not bool(result.get("ok", false)):
		_failures += 1
		print("FAIL: player_ping(%s) returned %s" % [ping_type, str(result)])
	return result

func _ping_by_id(result: Dictionary) -> Dictionary:
	return _ai.pings_by_id.get(int(result.get("id", 0)), {})

func _advance(seconds: float) -> void:
	var elapsed: float = 0.0
	while elapsed < seconds:
		_game.step_sim(Game.FIXED_DT)
		elapsed += Game.FIXED_DT
		if _game.game_over:
			break

func _dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _find_defend_point(center: Vector3) -> Vector3:
	var map: MapData = _game.map_data
	var tower_radius: float = _ai._tower_spacing_radius()
	for radius in [14.0, 16.0, 12.0, 10.0]:
		for k in range(12):
			var angle: float = TAU * float(k) / 12.0
			var pos: Vector3 = map.cell_to_world(map.nearest_walkable(map.world_to_cell(center + Vector3(cos(angle), 0.0, sin(angle)) * radius), true), true)
			if not _ai._within_build_range(pos):
				continue
			if _ai._has_tower_near(pos, tower_radius):
				continue
			if _ai._find_tower_site(pos, tower_radius).x < 0:
				continue
			return pos
	return Vector3.ZERO

func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("PASS: %s" % label)
	else:
		_failures += 1
		print("FAIL: %s (%s)" % [label, detail])

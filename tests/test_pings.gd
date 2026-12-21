extends SceneTree
## Headless acceptance test for the eight strategic ping types.
## Usage: Godot --headless --path . --script tests/test_pings.gd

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
	# Let the AI establish its first two barracks and a small squad.
	_advance(0.0, 95.0)
	print("setup t=%.1f units=%d buildings=%d" % [game.sim_time, game.get_team_unit_count(0), game.get_team_buildings(0).size()])

	var ally_hq: Vector3 = game.get_primary_hq_position(0)
	var enemy_hq: Vector3 = game.get_primary_hq_position(1)
	var map: MapData = game.map_data

	# 1. Production ping at the HQ. The AI must pick a missing barracks type.
	var production: Dictionary = _ping("production", ally_hq)
	_advance(1.2)
	var production_ping: Dictionary = _ping_by_id(production)
	_check("production accepted", String(production_ping.get("status", "")) == "accepted", "status=%s reason=%s type=%s" % [str(production_ping.get("status", "")), str(production_ping.get("reason", "")), str(production_ping.get("barracks_type", ""))])

	# 2. Defend ping parses as a tower request and must not become a troop goal.
	var goal_before_defend: String = String(_ai.current_goal.get("mode", ""))
	var defend_point: Vector3 = _find_defend_point(ally_hq)
	if defend_point == Vector3.ZERO:
		_failures += 1
		print("FAIL: no valid near-base defend point")
		return
	var defend_one: Dictionary = _ping("defend", defend_point)
	_advance(1.2)
	var defend_one_ping: Dictionary = _ping_by_id(defend_one)
	_check("defend accepted", String(defend_one_ping.get("status", "")) in ["accepted", "completed"], "status=%s reason=%s" % [str(defend_one_ping.get("status", "")), str(defend_one_ping.get("reason", ""))])
	_check("defend does not become the troop goal", String(_ai.current_goal.get("mode", "")) == goal_before_defend, "before=%s goal=%s source=%s" % [goal_before_defend, str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("source", ""))])
	_game.cancel_ping(int(defend_one.get("id", 0)))
	_advance(1.0)

	# 3. Rally ping.
	var rally: Dictionary = _ping("rally", map.cell_to_world(map.S_ALLY + Vector2i(0, -6), true))
	_advance(1.2)
	var rally_ping: Dictionary = _ping_by_id(rally)
	_check("rally accepted", String(rally_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(rally_ping.get("status", "")), str(rally_ping.get("reason", ""))])
	_check("rally drives the persistent gather goal", String(_ai.current_goal.get("mode", "")) == "gather" and String(_ai.current_goal.get("label", "")).contains("长期集结"), "goal=%s source=%s label=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("source", "")), str(_ai.current_goal.get("label", ""))])

	# 4. Retreat ping.
	var retreat: Dictionary = _ping("retreat", ally_hq)
	_advance(1.2)
	var retreat_ping: Dictionary = _ping_by_id(retreat)
	_check("retreat accepted", String(retreat_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(retreat_ping.get("status", "")), str(retreat_ping.get("reason", ""))])
	_check("retreat becomes current goal", String(_ai.current_goal.get("mode", "")) == "retreat" and String(_ai.current_goal.get("source", "")) == "ping", "goal=%s source=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("source", ""))])
	# Clear the retreat before testing the remaining ping types (a new attack ping
	# can now also supersede it, which is covered by the formation tests).
	_game.cancel_ping(int(retreat.get("id", 0)))
	_advance(1.0)

	# 5. Scout ping toward a still-neutral resource cluster. Wait for scouting to complete.
	var neutral_center: Vector3 = map.cell_to_world(map.clusters[2]["center"], true)
	var scout: Dictionary = _ping("scout", neutral_center)
	_advance(1.2)
	var scout_ping: Dictionary = _ping_by_id(scout)
	_check("scout accepted", String(scout_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(scout_ping.get("status", "")), str(scout_ping.get("reason", ""))])
	var waited: float = 0.0
	while waited < 80.0 and not String(_ping_by_id(scout).get("status", "")) in ["completed", "rejected", "canceled"]:
		_advance(0.2)
		waited += 0.2
	check_known_and_expand(neutral_center, "after scout")

	# 6. Expand ping near the scouted neutral cluster. First a point far from every
	# resource cluster is rejected.
	var far_point: Vector3 = _find_far_expand_point(map)
	var expand_far: Dictionary = _ping("expand", far_point)
	_advance(1.2)
	var expand_far_ping: Dictionary = _ping_by_id(expand_far)
	_check("far expand rejected", String(expand_far_ping.get("status", "")) == "rejected", "status=%s reason=%s" % [str(expand_far_ping.get("status", "")), str(expand_far_ping.get("reason", ""))])
	var expand_near: Dictionary = _ping("expand", neutral_center)
	_advance(1.2)
	var expand_near_ping: Dictionary = _ping_by_id(expand_near)
	_check("scouted expand accepted", String(expand_near_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(expand_near_ping.get("status", "")), str(expand_near_ping.get("reason", ""))])

	# 7. Attack ping at the enemy HQ. The order is accepted whenever any available
	# field unit (other than the active scout) can path to the target; it no longer
	# requires a full staging formation first.
	var attack: Dictionary = _ping("attack", enemy_hq)
	_advance(1.2)
	var attack_ping: Dictionary = _ping_by_id(attack)
	_check("attack accepted", String(attack_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(attack_ping.get("status", "")), str(attack_ping.get("reason", ""))])
	_check("attack forms a squad", String(_ai.squad_state) == "attacking" and not _ai._squad_units().is_empty(), "state=%s squad=%d" % [str(_ai.squad_state), _ai._squad_units().size()])
	_check("attack becomes current goal", String(_ai.current_goal.get("mode", "")) == "attack" and String(_ai.current_goal.get("source", "")) == "ping", "goal=%s source=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("source", ""))])
	var all_in: Dictionary = _ping("all_in", enemy_hq)
	_advance(1.2)
	var all_in_ping: Dictionary = _ping_by_id(all_in)
	_check("all_in accepted", String(all_in_ping.get("status", "")) == "accepted", "status=%s reason=%s" % [str(all_in_ping.get("status", "")), str(all_in_ping.get("reason", ""))])
	_check("all_in marks faction", bool(_ai.squad_all_in), "all_in=%s" % str(_ai.squad_all_in))
	_check("all_in becomes current goal", String(_ai.current_goal.get("mode", "")) == "attack" and String(_ai.current_goal.get("label", "")).contains("全员"), "goal=%s label=%s" % [str(_ai.current_goal.get("mode", "")), str(_ai.current_goal.get("label", ""))])

	# 8. Cancel a rally ping before it is accepted.
	var cancel_ping: Dictionary = _ping("rally", map.cell_to_world(map.S_ALLY + Vector2i(2, -6), true))
	game.cancel_ping(int(cancel_ping.get("id", 0)))
	_advance(0.3)
	_check("canceled ping status", String(_ping_by_id(cancel_ping).get("status", "")) == "canceled", "status=%s" % str(_ping_by_id(cancel_ping).get("status", "")))

	# Show the recent ping ledger and final state.
	print("ping ledger:")
	for entry in _ai.get_ping_list():
		var ping: Dictionary = entry
		print("  #%d %s %s %s" % [int(ping.get("id", 0)), str(ping.get("type", "")), str(ping.get("status", "")), str(ping.get("reason", ""))])
	print("end t=%.1f failures=%d goal=%s" % [game.sim_time, _failures, _ai.get_active_goal_label()])
	game.queue_free()
	quit(1 if _failures > 0 else 0)

func check_known_and_expand(neutral_center: Vector3, label: String) -> void:
	var known: bool = _ai.known_clusters.has(2)
	print("check(%s): known_cluster_2=%s known=%s" % [label, str(known), str(_ai.known_clusters.keys())])
	if not known:
		_failures += 1
		print("FAIL: cluster 2 was not scouted in time")

func _find_far_expand_point(map: MapData) -> Vector3:
	var best: Vector3 = Vector3.ZERO
	var best_distance: float = -1.0
	for y in range(0, MapData.SIZE, 2):
		for x in range(0, MapData.SIZE, 2):
			var pos: Vector3 = map.cell_to_world(Vector2i(x, y), true)
			var nearest: float = INF
			for cluster in map.clusters:
				nearest = minf(nearest, _dist_xz(pos, map.cell_to_world(cluster["center"], true)))
			if nearest > best_distance:
				best_distance = nearest
				best = pos
	return best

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

func _ping(ping_type: String, pos: Vector3) -> Dictionary:
	var result: Dictionary = _game.player_ping(ping_type, pos)
	if not bool(result.get("ok", false)):
		_failures += 1
		print("FAIL: player_ping(%s) returned %s" % [ping_type, str(result)])
	return result

func _ping_by_id(result: Dictionary) -> Dictionary:
	return _ai.pings_by_id.get(int(result.get("id", 0)), {})

func _advance(seconds: float, max_seconds: float = -1.0) -> void:
	var elapsed: float = 0.0
	var limit: float = seconds
	if max_seconds >= 0.0:
		elapsed = 0.0
		limit = max_seconds
	while elapsed < limit:
		_game.step_sim(Game.FIXED_DT)
		elapsed += Game.FIXED_DT
		if _game.game_over:
			break

func _check(label: String, condition: bool, detail: String) -> void:
	if condition:
		print("PASS: %s" % label)
	else:
		_failures += 1
		print("FAIL: %s (%s)" % [label, detail])

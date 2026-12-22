extends SceneTree
## Regression checks for the m10756 fixes: worker targetability, protected base
## exits, distinct minimap beacon shapes, auto-scout cadence and expansion rules.
## Usage: Godot --headless --path . --script tests/test_team_fixes.gd

var failures: int = 0
var checks: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(label: String, condition: bool, detail: String = "") -> void:
	checks += 1
	if condition:
		print("PASS: ", label)
	else:
		failures += 1
		print("FAIL: ", label, " ", detail)

func _find_quiet_position(game: Game, min_distance: float = 24.0) -> Vector3:
	var map: MapData = game.map_data
	for y in range(0, MapData.SIZE, 2):
		for x in range(0, MapData.SIZE, 2):
			var cell: Vector2i = Vector2i(x, y)
			if not map.is_walkable(cell, true):
				continue
			var pos: Vector3 = map.cell_to_world(cell, false)
			var quiet: bool = true
			for u in game.units:
				var unit: Unit = u
				if unit.alive and Vector2(unit.global_position.x - pos.x, unit.global_position.z - pos.z).length() < min_distance:
					quiet = false
					break
			if quiet:
				return pos
	return map.cell_to_world(game.map_data.clusters[2]["center"], true)

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(4242, false, true)
	await process_frame
	var map: MapData = game.map_data
	var ai0: AICommander = game.ais.get(0) as AICommander
	_check("ally commander exists", ai0 != null)
	if ai0 == null:
		quit(1)
		return
	ai0.sim_time = float(game.sim_time)

	# 1. Enemy units must be able to acquire workers as targets (and the old
	#    worker self-acquisition guard must remain harmless).
	var pos: Vector3 = _find_quiet_position(game)
	var worker: Unit = game.spawn_unit(0, "worker", pos)
	var raider: Unit = game.spawn_unit(1, "melee", pos + Vector3(3.0, 0.0, 0.0))
	_check("worker and enemy spawned", worker != null and raider != null)
	if worker != null and raider != null:
		var found: Entity = game.find_nearest_enemy(raider, 20.0, raider.can_attack_air, true)
		_check("find_nearest_enemy returns an enemy worker", found == worker)
		raider.target_scan_timer = 0.0
		raider._update_target(0.0)
		_check("idle combat unit auto-targets a worker", raider.target == worker)
		worker.target_scan_timer = 0.0
		worker._update_target(0.0)
		_check("worker itself still does not acquire a target", worker.target == null)
	else:
		_check("find_nearest_enemy returns an enemy worker", false, "spawn failed")
		_check("idle combat unit auto-targets a worker", false, "spawn failed")
		_check("worker itself still does not acquire a target", false, "spawn failed")

	# 2. All four base ramps and the cells around their exits are no-build, so a
	#    2x2 barracks cannot seal the only way out of a starting plateau.
	var ramps: Array[Vector2i] = [map.ally_ramp_cell, map.enemy_ramp_cell, map.ally_b_ramp_cell, map.enemy_b_ramp_cell]
	var exits: Array[Vector2i] = [map.ally_exit_cell, map.enemy_exit_cell, map.ally_b_exit_cell, map.enemy_b_exit_cell]
	for i in range(4):
		var err: String = ""
		if not map.in_bounds(ramps[i]) or not map.in_bounds(exits[i]):
			err = "missing ramp/exit cells"
		else:
			var dir: Vector2i = exits[i] - ramps[i]
			var lateral: Vector2i = Vector2i(-dir.y, dir.x)
			for step in range(0, 5):
				for side in range(-1, 2):
					var cell: Vector2i = ramps[i] + dir * step + lateral * side
					if map.in_bounds(cell) and map.no_build[map.idx(cell)] == 0:
						err = "cell %s is buildable" % str(cell)
						break
				if err != "":
					break
		_check("base %d exit corridor is no-build" % i, err == "", err)
		_check("base %d exit is registered" % i, map.in_bounds(ramps[i]) and map.in_bounds(exits[i]))

	# 3. Ping types map to distinct minimap shapes and the minimap implements the
	#    shape renderer.
	var shapes: Dictionary = {}
	for ping_type in GameData.PING_ORDER:
		var shape: String = String(GameData.PINGS[ping_type].get("shape", ""))
		shapes[shape] = true
	_check("all strategic ping types define distinct shapes", shapes.size() == GameData.PING_ORDER.size() and not shapes.has(""), "shapes=%s" % str(shapes.keys()))
	var mm: Minimap = Minimap.new()
	_check("minimap has a ping-shape renderer", mm.has_method("_draw_ping_shape_inner"))
	mm.free()

	# 4. An accepted automatic scout plan starts a 60s auto-scout cooldown, and
	#    the cooldown blocks both automatic scout entry points until it expires.
	ai0._cancel_pending_auto_pings("scout")
	ai0.sim_time = 10.0
	ai0._auto_scout_ready_at = 0.0
	var scout_pos: Vector3 = map.cell_to_world(map.clusters[2]["center"], true)
	var issued: Dictionary = ai0._issue_auto_ping("scout", scout_pos)
	_check("automatic scout plan is issued", bool(issued.get("ok", false)), str(issued))
	var ready_at: float = ai0._auto_scout_ready_at
	_check("auto scout sets a 60s ready time", ready_at >= ai0.sim_time + AICommander.AUTO_SCOUT_INTERVAL - 0.01, "ready_at=%.2f" % ready_at)
	ai0._cancel_pending_auto_pings("scout")
	ai0.sim_time = ready_at - 5.0
	_check("auto scout is blocked during the cooldown", not ai0._auto_ping_allowed("scout"))
	ai0.sim_time = ready_at + 0.1
	_check("auto scout is allowed after the cooldown", ai0._auto_ping_allowed("scout"))

	# 5. High-expansion commanders need fewer troops/barracks for their first
	#    expansion. Team 3 (青岚城邦) has expansion=80 at game start.
	ai0.personality["expansion"] = 80.0
	ai0.planned_army = 0
	_check("high-expansion commander has a 12-army expansion minimum", ai0._expand_min() == 12, "min=%d" % ai0._expand_min())
	_check("first expansion needs 10 army for expansion=80", ai0._expansion_army_need() == 10, "need=%d" % ai0._expansion_army_need())
	_check("first expansion needs 3 barracks for expansion=80", ai0._expansion_barracks_need() == 3, "barracks=%d" % ai0._expansion_barracks_need())

	# 6. Expansion pings are rejected on a cluster controlled by an ally/enemy
	#    while that owner still has an HQ beside it, and accepted after that HQ
	#    is destroyed. Start-cluster indices follow the randomized neutral
	#    cluster count, so find them by start_team instead of hard-coding them.
	var enemy_start_cluster: int = -1
	var ally_start_cluster: int = -1
	for ci in range(map.clusters.size()):
		var start_team: int = int(map.clusters[ci].get("start_team", -1))
		if start_team == int(GameData.TEAM_ENEMY):
			enemy_start_cluster = ci
		elif start_team == int(GameData.TEAM_ALLY_B):
			ally_start_cluster = ci
	_check("enemy start cluster found", enemy_start_cluster >= 0, "clusters=%d" % map.clusters.size())
	_check("ally start cluster found", ally_start_cluster >= 0, "clusters=%d" % map.clusters.size())
	var enemy_base_pos: Vector3 = map.cell_to_world(map.clusters[enemy_start_cluster]["center"], true)
	var ally_base_pos: Vector3 = map.cell_to_world(map.clusters[ally_start_cluster]["center"], true)
	var enemy_verdict: Dictionary = ai0._validate_ping({"type": "expand", "pos": enemy_base_pos, "auto": false})
	_check("enemy-owned cluster expansion is rejected", not bool(enemy_verdict.get("ok", true)), str(enemy_verdict))
	var ally_verdict: Dictionary = ai0._validate_ping({"type": "expand", "pos": ally_base_pos, "auto": false})
	_check("ally-owned cluster expansion is rejected", not bool(ally_verdict.get("ok", true)), str(ally_verdict))
	for hq in game.get_team_hqs(1):
		var b: Building = hq
		b.take_damage(1.0e9)
	enemy_verdict = ai0._validate_ping({"type": "expand", "pos": enemy_base_pos, "auto": false})
	_check("cluster can be expanded after enemy HQ is destroyed", bool(enemy_verdict.get("ok", false)), str(enemy_verdict))
	for hq in game.get_team_hqs(3):
		var b: Building = hq
		b.take_damage(1.0e9)
	ally_verdict = ai0._validate_ping({"type": "expand", "pos": ally_base_pos, "auto": false})
	_check("cluster can be expanded after ally HQ is destroyed", bool(ally_verdict.get("ok", false)), str(ally_verdict))
	# The economy pass must clear stale cluster ownership once no active HQ
	# absorbs the vein, otherwise a destroyed expansion leaves an “owned” scar.
	game._update_economy(0.0)
	var stale_owners_released: bool = true
	for ci in [enemy_start_cluster, ally_start_cluster]:
		for node in game.cluster_nodes.get(ci, []):
			var resource: ResourceNode = node
			if resource != null and resource.team != -1:
				stale_owners_released = false
	_check("destroyed HQ clusters release their mineral ownership", stale_owners_released)

	# 8. The expansion picker ignores clusters where a new HQ could absorb fewer
	#    than two mineral nodes.
	for k in range(3):
		var pick_before: int = ai0._pick_expansion_cluster()
		if pick_before < 0:
			break
		var pick_nodes: Array = game.cluster_nodes.get(pick_before, [])
		if pick_nodes.size() < 2:
			break
		for i in range(1, pick_nodes.size()):
			var node: ResourceNode = pick_nodes[i]
			node.alive = false
		var pick_after: int = ai0._pick_expansion_cluster()
		_check("expansion picker skips a cluster with fewer than two absorbable nodes", pick_after != pick_before, "picked=%d after=%d" % [pick_before, pick_after])
		break

	# 7. Back-to-back expansions: while a new HQ is still building the next one
	#    is blocked; once it completes, low army is blocked and a sufficient
	#    army is allowed.
	var second_site: Vector2i = game.find_build_site(0, "hq", game.get_primary_hq_position(0), 18, 6.0, 0.0, true, 0)
	_check("second own HQ site exists", second_site.x >= 0)
	if second_site.x >= 0:
		var second_hq: Building = game.place_starting_building(0, "hq", second_site, "")
		_check("second own HQ created", second_hq != null)
		if second_hq != null:
			ai0.planned_army = 0
			_check("expansion is blocked while own HQ constructs", ai0._expansion_vacuum_reason().contains("建造"), ai0._expansion_vacuum_reason())
			second_hq.finish_now()
			_check("low army blocks a consecutive expansion", ai0._expansion_vacuum_reason().contains("兵力"), ai0._expansion_vacuum_reason())
			ai0.planned_army = ai0._expansion_army_need()
			_check("sufficient army clears the consecutive-expansion block", ai0._expansion_vacuum_reason() == "", ai0._expansion_vacuum_reason())

	print("team_fixes end failures=%d checks=%d" % [failures, checks])
	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)

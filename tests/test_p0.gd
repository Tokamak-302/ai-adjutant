extends SceneTree
## Checks the P0 optimisation semantics: spatial target queries, index
## invalidation, failed support-search retry cooldowns and target FX.
## Usage: Godot --headless --path . --script tests/test_p0.gd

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

func _new_game(visual: bool = false) -> Game:
	var game := Game.new()
	root.add_child(game)
	game.start(4242, false, false)
	game.running = false
	for u in game.units.duplicate():
		var unit: Unit = u
		unit.alive = false
	game._cleanup_dead()
	if visual:
		game.visual_enabled = true
	return game

func _test_spatial_targets() -> void:
	var game: Game = _new_game()
	var p := Vector3.ZERO
	var attacker: Unit = game.spawn_unit(0, "melee", p)
	var air: Unit = game.spawn_unit(1, "air", p + Vector3(2.0, 0.0, 0.0))
	var worker: Unit = game.spawn_unit(1, "worker", p + Vector3(4.5, 0.0, 0.0))
	var melee: Unit = game.spawn_unit(1, "melee", p + Vector3(7.0, 0.0, 0.0))
	var ally: Unit = game.spawn_unit(3, "melee", p + Vector3(1.0, 0.0, 0.0))
	_check("spatial test units spawned", attacker != null and air != null and worker != null and melee != null and ally != null)
	var ground: Entity = game.find_nearest_enemy(attacker, 20.0, false, false)
	_check("spatial query picks nearest enemy ground unit", ground == worker, "got=%s" % str(ground))
	var with_air: Entity = game.find_nearest_enemy(attacker, 20.0, true, false)
	_check("air-capable spatial query picks nearest air unit", with_air == air, "got=%s" % str(with_air))
	_check("spatial query ignores allied team 3", ground != ally)

	# Worker units must remain valid targets and take priority over buildings.
	var enemy_hq: Building = game.get_primary_hq(1)
	var base_pos: Vector3 = enemy_hq.get_horizontal_position()
	var raider: Unit = game.spawn_unit(0, "melee", base_pos + Vector3(10.0, 0.0, 0.0))
	var enemy_worker: Unit = game.spawn_unit(1, "worker", base_pos + Vector3(2.0, 0.0, 0.0))
	var found_worker: Entity = game.find_nearest_enemy(raider, 40.0, false, true)
	_check("spatial query prefers an enemy worker over buildings", found_worker == enemy_worker, "got=%s" % str(found_worker))
	enemy_worker.alive = false
	game._cleanup_dead()
	var found_building: Entity = game.find_nearest_enemy(raider, 40.0, false, true)
	_check("spatial query falls back to an enemy building", found_building is Building and found_building.alive, "got=%s" % str(found_building))
	game.queue_free()

func _test_index_invalidation() -> void:
	var game: Game = _new_game()
	var p := Vector3.ZERO
	var attacker: Unit = game.spawn_unit(0, "melee", p)
	var e1: Unit = game.spawn_unit(1, "melee", p + Vector3(10.0, 0.0, 0.0))
	var first: Entity = game.find_nearest_enemy(attacker, 20.0, false, false)
	_check("index initial target is e1", first == e1, "got=%s" % str(first))
	var e2: Unit = game.spawn_unit(1, "melee", p + Vector3(2.0, 0.0, 0.0))
	var second: Entity = game.find_nearest_enemy(attacker, 20.0, false, false)
	_check("spawn invalidates the index for a closer unit", second == e2, "got=%s" % str(second))
	e2.global_position = p + Vector3(30.0, 0.0, 0.0)
	game.invalidate_unit_spatial_index()
	var third: Entity = game.find_nearest_enemy(attacker, 20.0, false, false)
	_check("manual invalidation picks up a teleported unit", third == e1, "got=%s" % str(third))
	# Direct array removal (used by tests) is caught by the size check.
	game.units.erase(e2)
	e2.queue_free()
	var fourth: Entity = game.find_nearest_enemy(attacker, 20.0, false, false)
	_check("direct units.erase still invalidates the index", fourth == e1, "got=%s" % str(fourth))
	game.queue_free()

func _test_support_targets() -> void:
	var game: Game = _new_game()
	var p := Vector3.ZERO
	var priest: Unit = game.spawn_unit(0, "support", p)
	var ally_a: Unit = game.spawn_unit(0, "melee", p + Vector3(3.0, 0.0, 0.0))
	var ally_b: Unit = game.spawn_unit(0, "ranged", p + Vector3(5.0, 0.0, 0.0))
	ally_a.hp = ally_a.max_hp * 0.8
	ally_b.hp = ally_b.max_hp * 0.35
	var allied_worker: Unit = game.spawn_unit(0, "worker", p + Vector3(2.0, 0.0, 0.0))
	allied_worker.hp = allied_worker.max_hp * 0.05
	var creep: Unit = game.spawn_unit(2, "melee", p + Vector3(1.0, 0.0, 0.0), true)
	creep.hp = creep.max_hp * 0.1
	_check("heal target is lowest-HP combat ally (workers/creeps/self skipped)", game.find_heal_target(priest, 20.0) == ally_b)
	var enemy_worker: Unit = game.spawn_unit(1, "worker", p + Vector3(2.5, 0.0, 0.0))
	var enemy_melee: Unit = game.spawn_unit(1, "melee", p + Vector3(6.0, 0.0, 0.0))
	var enemy_air: Unit = game.spawn_unit(1, "air", p + Vector3(8.0, 0.0, 0.0))
	_check("debuff target is nearest non-worker enemy", game.find_debuff_target(priest, 20.0) == enemy_melee)
	_check("debuff query ignores hostile workers", game.find_debuff_target(priest, 20.0) != enemy_worker)
	enemy_melee.alive = false
	game._cleanup_dead()
	_check("debuff query can target a distant air unit", game.find_debuff_target(priest, 20.0) == enemy_air)
	game.queue_free()

func _test_support_fx_and_retry() -> void:
	var game: Game = _new_game(true)
	var p := Vector3.ZERO
	var priest: Unit = game.spawn_unit(0, "support", p)
	var ally: Unit = game.spawn_unit(0, "melee", p + Vector3(4.0, 0.0, 0.0))
	ally.hp = ally.max_hp * 0.5
	var enemy: Unit = game.spawn_unit(1, "melee", p + Vector3(6.0, 0.0, 0.0))
	priest.heal_cd = 0.0
	priest.debuff_cd = 0.0
	priest._update_support(0.1)
	_check("successful heal starts normal cooldown", is_equal_approx(priest.heal_cd, priest.heal_cooldown), "cd=%.2f" % priest.heal_cd)
	_check("successful debuff starts normal cooldown", is_equal_approx(priest.debuff_cd, priest.debuff_cooldown), "cd=%.2f" % priest.debuff_cd)
	_check("heal FX attaches to target", ally.get_node_or_null("HealFx") != null)
	_check("debuff FX attaches to target", enemy.get_node_or_null("DebuffFx") != null)
	# Fail both searches: no injured ally for heal, no living enemy for debuff.
	ally.hp = ally.max_hp
	enemy.alive = false
	game._cleanup_dead()
	priest.heal_cd = 0.0
	priest.debuff_cd = 0.0
	priest._update_support(0.1)
	_check("failed heal search uses retry cooldown", is_equal_approx(priest.heal_cd, Unit.SUPPORT_RETRY_INTERVAL), "cd=%.2f" % priest.heal_cd)
	_check("failed debuff search uses retry cooldown", is_equal_approx(priest.debuff_cd, Unit.SUPPORT_RETRY_INTERVAL), "cd=%.2f" % priest.debuff_cd)
	game.queue_free()

func _run() -> void:
	await process_frame
	_test_spatial_targets()
	_test_index_invalidation()
	_test_support_targets()
	_test_support_fx_and_retry()
	print("p0 rules end failures=%d checks=%d" % [failures, checks])
	quit(1 if failures > 0 else 0)

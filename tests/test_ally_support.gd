extends SceneTree
## Checks the teammate-support rules: half-force vs main-force response,
## attack-squad-only field support, base support, and the own-base guard.
## Usage: Godot --headless --path . --script tests/test_ally_support.gd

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

func _add_units(game: Game, team: int, prefix_pos: Vector3, count: int, unit_type: String, step_x: float = 2.0) -> Array[Unit]:
	var out: Array[Unit] = []
	for i in range(count):
		var u: Unit = game.spawn_unit(team, unit_type, prefix_pos + Vector3(float(i) * step_x, 0.0, 0.0))
		if u != null:
			out.append(u)
	return out

func _set_squad(ai: AICommander, units: Array[Unit], target: Vector3) -> void:
	ai.squad_state = "attacking"
	ai.squad_ids.clear()
	for u in units:
		ai.squad_ids.append(u.get_instance_id())
	ai.squad_manual = true
	ai.squad_all_in = false
	ai.squad_target = target

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(4242, false, true)
	await process_frame

	var ai0: AICommander = game.ais.get(0) as AICommander
	var ai1: AICommander = game.ais.get(1) as AICommander
	var ai3: AICommander = game.ais.get(3) as AICommander
	var ai4: AICommander = game.ais.get(4) as AICommander
	_check("four commanders exist", ai0 != null and ai1 != null and ai3 != null and ai4 != null)
	if ai0 == null or ai1 == null or ai3 == null or ai4 == null:
		quit(1)
		return

	var base0: Vector3 = game.get_primary_hq_position(0)
	var base1: Vector3 = game.get_primary_hq_position(1)
	var base3: Vector3 = game.get_primary_hq_position(3)
	var base4: Vector3 = game.get_primary_hq_position(4)

	for ai in [ai0, ai1, ai3, ai4]:
		var commander: AICommander = ai
		commander.auto_attack_enabled = false
		commander.sim_time = float(game.sim_time)
		commander.current_goal = {"mode": "gather", "pos": commander.game.get_primary_hq_position(commander.team)}

	# Team 0 keeps four units in its attacking squad and two reserve units.
	var squad0: Array[Unit] = _add_units(game, 0, base0 + Vector3(10.0, 0.0, 8.0), 4, "melee")
	var reserve0: Array[Unit] = _add_units(game, 0, base0 + Vector3(10.0, 0.0, -8.0), 2, "ranged")
	_set_squad(ai0, squad0, base3)
	var base_candidates: Array[Unit] = ai0._ally_support_candidates("base")
	_check("base support candidates include squad and reserves", base_candidates.size() >= 6, "size=%d" % base_candidates.size())
	var field_candidates: Array[Unit] = ai0._ally_support_candidates("field")
	_check("field support candidates use only the attacking squad", field_candidates.size() == 4, "size=%d" % field_candidates.size())

	# Teammate team 3 has its base threatened. Add enemies until the local balance
	# enters the half-force band, then add more until the main-force band.
	ai3.base_threat = true
	ai3.threat_pos = base3
	ai0._clear_ally_support()
	var enemies: Array[Unit] = []
	var half_ready: bool = false
	for i in range(40):
		var balance: Dictionary = ai0._ally_support_balance(3, base3, 26.0)
		if bool(balance.get("ok", false)) and not bool(balance.get("main", false)):
			half_ready = true
			break
		if bool(balance.get("ok", false)) and bool(balance.get("main", false)):
			break
		enemies.append(game.spawn_unit(1, "melee", base3 + Vector3(8.0 + float(i) * 2.0, 0.0, 6.0)))
	var half_balance: Dictionary = ai0._ally_support_balance(3, base3, 26.0)
	_check("base threat reaches the half-force band", half_ready and bool(half_balance.get("ok", false)) and not bool(half_balance.get("main", false)), str(half_balance))
	ai0._update_ally_support()
	var half_count: int = maxi(1, base_candidates.size() / 2)
	_check("base support responds to team 3", ai0.ally_support_team == 3 and ai0.ally_support_mode == "base", "team=%d mode=%s" % [ai0.ally_support_team, ai0.ally_support_mode])
	_check("small disadvantage sends half the base-support force", ai0.ally_support_ids.size() == half_count, "ids=%d expected=%d" % [ai0.ally_support_ids.size(), half_count])
	var squad_ids0: Dictionary = {}
	for u in squad0:
		squad_ids0[u.get_instance_id()] = true
	var half_uses_squad: bool = false
	for id in ai0.ally_support_ids:
		if squad_ids0.has(id):
			half_uses_squad = true
	_check("half support draws from the attack squad", half_uses_squad)
	_check("support leaves the attacking squad membership intact", ai0.squad_state == "attacking" and ai0.squad_ids.size() == squad0.size())

	# Keep adding enemies to force a main-force response.
	var main_ready: bool = false
	var extra_index: int = enemies.size()
	for i in range(40):
		var balance: Dictionary = ai0._ally_support_balance(3, base3, 26.0)
		if bool(balance.get("ok", false)) and bool(balance.get("main", false)):
			main_ready = true
			break
		enemies.append(game.spawn_unit(1, "melee", base3 + Vector3(8.0 + float(extra_index + i) * 2.0, 0.0, 6.0)))
	var main_balance: Dictionary = ai0._ally_support_balance(3, base3, 26.0)
	_check("base threat reaches the main-force band", main_ready and bool(main_balance.get("main", false)), str(main_balance))
	ai0._update_ally_support()
	_check("large disadvantage sends the main force", ai0.ally_support_main and ai0.ally_support_ids.size() == base_candidates.size(), "ids=%d expected=%d main=%s" % [ai0.ally_support_ids.size(), base_candidates.size(), str(ai0.ally_support_main)])

	# Field support: an allied unit loses HP away from both bases.
	ai3.base_threat = false
	ai0._clear_ally_support()
	var field_pos: Vector3 = game.map_data.cell_to_world(game.map_data.clusters[2]["center"], true)
	var hurt: Unit = game.spawn_unit(3, "melee", field_pos)
	ai0._observe_ally_damage()
	hurt.hp -= 60.0
	ai0._observe_ally_damage()
	_check("field damage is marked for support", ai0._ally_damage_marks.has(hurt.get_instance_id()))
	# One enemy melee near one allied melee is an even fight (half force).
	var field_enemies: Array[Unit] = []
	field_enemies.append(game.spawn_unit(1, "melee", field_pos + Vector3(4.0, 0.0, 0.0)))
	ai0._update_ally_support()
	var field_half: int = maxi(1, field_candidates.size() / 2)
	_check("field damage triggers team 3 support", ai0.ally_support_team == 3 and ai0.ally_support_mode == "field", "team=%d mode=%s" % [ai0.ally_support_team, ai0.ally_support_mode])
	_check("field support sends half the attacking squad", ai0.ally_support_ids.size() == field_half, "ids=%d expected=%d" % [ai0.ally_support_ids.size(), field_half])
	var field_only_squad: bool = true
	for id in ai0.ally_support_ids:
		if not squad_ids0.has(id):
			field_only_squad = false
	_check("field support never pulls reserves away from the base", field_only_squad)

	# Heavy field disadvantage sends the whole attacking squad.
	for i in range(6):
		field_enemies.append(game.spawn_unit(1, "melee", field_pos + Vector3(4.0 + float(i) * 2.0, 0.0, 2.0)))
	var field_balance: Dictionary = ai0._ally_support_balance(3, field_pos, 22.0)
	ai0._update_ally_support()
	_check("heavy field disadvantage escalates to the main force", bool(field_balance.get("main", false)) and ai0.ally_support_ids.size() == field_candidates.size(), "balance=%s ids=%d expected=%d" % [str(field_balance), ai0.ally_support_ids.size(), field_candidates.size()])

	# A commander whose own base is threatened must not send support away.
	ai0._clear_ally_support()
	ai0.base_threat = true
	ai0._update_ally_support()
	_check("own base threat suppresses outgoing support", ai0.ally_support_ids.is_empty())
	ai0.base_threat = false

	# Both allied pairs use the same logic: team 4 supports team 1.
	var base_half: bool = false
	for i in range(40):
		var bal: Dictionary = ai4._ally_support_balance(1, base1, 26.0)
		if bool(bal.get("ok", false)) and not bool(bal.get("main", false)):
			base_half = true
			break
		if bool(bal.get("ok", false)) and bool(bal.get("main", false)):
			break
		game.spawn_unit(0, "melee", base1 + Vector3(8.0 + float(i) * 2.0, 0.0, 4.0))
	_check("enemy teammate can enter the half-force band", base_half, str(ai4._ally_support_balance(1, base1, 26.0)))
	var squad4: Array[Unit] = _add_units(game, 4, base4 + Vector3(10.0, 0.0, 8.0), 4, "melee")
	var reserve4: Array[Unit] = _add_units(game, 4, base4 + Vector3(10.0, 0.0, -8.0), 2, "ranged")
	_set_squad(ai4, squad4, base1)
	ai1.base_threat = true
	ai1.threat_pos = base1
	ai4._clear_ally_support()
	ai4._update_ally_support()
	var enemy_candidates: Array[Unit] = ai4._ally_support_candidates("base")
	_check("enemy commander supports its teammate", ai4.ally_support_team == 1 and ai4.ally_support_mode == "base", "team=%d mode=%s" % [ai4.ally_support_team, ai4.ally_support_mode])
	_check("enemy half-force response uses half the candidates", ai4.ally_support_ids.size() == maxi(1, enemy_candidates.size() / 2), "ids=%d candidates=%d" % [ai4.ally_support_ids.size(), enemy_candidates.size()])

	print("ally_support end failures=%d checks=%d" % [failures, checks])
	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)

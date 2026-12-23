class_name AICommander
extends RefCounted
const VoiceLines = preload("res://scripts/voice_lines.gd")
## The single balanced AI commander (team 0).
## It never receives direct unit control from the player: it only receives pings and decides
## everything else itself. All unit/building orders go through Game's public API. The class is
## split into four timers: a cheap knowledge tick, a 1 Hz strategy tick, a 0.3 s order tick and
## an event-driven ping handler. Enemy positions are remembered for a while (unit 25 s, building
## 45 s), just like a human would remember where the enemy was last seen.

signal ai_event(kind: String, payload: Dictionary)

const STRATEGY_INTERVAL := 1.0
const KNOWLEDGE_INTERVAL := 0.2
const ORDERS_INTERVAL := 0.3
const UNIT_MEMORY_TTL := 25.0
const BUILDING_MEMORY_TTL := 45.0
const PING_THINK_TIME := 0.6
const REJECT_MARKER_TIME := 6.0
const BASE_THREAT_RADIUS := 30.0
const BASE_THREAT_POWER := 80.0
const RECON_STANDOFF := 13.0
const RECON_INTERVAL := 45.0
const SCOUT_TASK_TIMEOUT := 65.0
const SCOUT_CONTINUE_RADIUS := 48.0
const SCOUT_AVOID_DELAY := 0.5
const SCOUT_AVOID_REPLAN_INTERVAL := 2.0
const SCOUT_AVOID_CELL_PENALTY := 35.0
const SCOUT_AVOID_UNIT_MARGIN := 10.0
const SCOUT_AVOID_TOWER_MARGIN := 12.0
const SCOUT_AVOID_DETECTION_BONUS := 3.0
const AUTO_PING_DELAY := 3.0
const AUTO_PING_COOLDOWN := 15.0
const AUTO_SCOUT_INTERVAL := 60.0
## Harass waves: all flying or all scout units raid enemy buildings and fall
## back to the rally point once more than one third of the force is lost.
const HARASS_THREAT_MEMORY_TIME := 20.0
const HARASS_AVOID_DELAY := 0.4
const HARASS_AVOID_REPLAN_INTERVAL := 1.8
const HARASS_MEMORY_DETECT_RADIUS := 26.0
const HARASS_ATTACK_MARGIN := 2.0
const HARASS_RETREAT_ARRIVE_RADIUS := 8.0
# Ally support: only step in when the teammate is at parity or behind in the
# fight; assist with at most half the available force for a small deficit and
# with the main force when the teammate is heavily outmatched.
const ALLY_SUPPORT_BASE_RADIUS := 26.0
const ALLY_SUPPORT_FIELD_RADIUS := 22.0
const ALLY_SUPPORT_PARITY_RATIO := 1.05
const ALLY_SUPPORT_MAIN_RATIO := 0.65
const ALLY_SUPPORT_MIN_ENEMY_POWER := 25.0
const ALLY_SUPPORT_HOLD_TIME := 3.0
const ALLY_SUPPORT_DAMAGE_WINDOW := 3.5
## After an accepted production ping the commander briefly puts new production
## capacity ahead of every other non-emergency build.
const PRODUCTION_PRIORITY_TIME := 30.0
const EXPAND_CLUSTER_RADIUS := 32.0
const TOWER_TARGET := 2
const MAX_BARRACKS := 10
const ATTACK_RATIO := 1.2
const RETREAT_RATIO := 0.8
const ATTACK_POWER_MIN := 8
const UPGRADE_POWER_MIN := 12
const EXPAND_POWER_MIN := 16
const ATTACK_RETRY_COOLDOWN := 15.0
const EXPAND_FOLLOWUP_BUFFER := 8.0
const DOOM_PUSH_ARMY := 22
const STAGING_RADIUS := 12.0
const REINFORCE_MIN := 4
const ATTACK_ARRIVE_RADIUS := 12.0
const RETREAT_ARRIVE_RADIUS := 10.0
const REGROUP_TRIGGER_DISTANCE := 18.0
const REGROUP_RADIUS := 12.0
const REGROUP_HOLD_TIME := 8.0
const REGROUP_COOLDOWN := 10.0
const SELF_MARKER_ID := 1000000
const TRANSCRIPT_MAX := 30
const PING_HISTORY_MAX := 40
## A committed attack squad announces a heavy-loss line once per operation when
## at least half of its peak strength is gone (and its peak reached 4 units).
const HEAVY_LOSS_SURVIVOR_RATIO := 0.5
const HEAVY_LOSS_MIN_PEAK := 4

# Production group ids, in build priority order. Each group hosts two units.
const BARRACK_BUILD_ORDER: Array[String] = ["infantry", "beast", "siege"]

var game: Node = null
var team: int = 0
var personality: Dictionary = {}
var enemy_team: int = 1
var enemy_teams: Array[int] = [1]
var map_data: MapData = null
var sim_time: float = 0.0

# --- Economy / production -------------------------------------------------
var production_cycle: int = 1
var reserve_for_build: float = 0.0
var production_priority_until: float = 0.0
## Test hooks: when false the commander never launches autonomous attacks.
var auto_attack_enabled: bool = true
var build_note: String = ""
var planned_army: int = 0
var spent_economy: float = 0.0
var spent_production: float = 0.0
var spent_army: float = 0.0
var spent_defense: float = 0.0
var rally_point: Vector3 = Vector3.ZERO

# --- Knowledge ------------------------------------------------------------
var memory: Dictionary = {}
var known_clusters: Dictionary = {}
var known_specials: Dictionary = {}
var scouted_clusters: Dictionary = {}
var scouted_specials: Dictionary = {}
var enemy_power_estimate: float = 0.0
var enemy_power_known: bool = false
var enemy_power_last_seen: float = -999.0
var field_power: float = 0.0
var army_power: float = 0.0
var army_count: int = 0
var known_enemy_unit_count: int = 0
var known_enemy_tower_count: int = 0
var known_enemy_building_count: int = 0
var base_threat: bool = false
var wave_defend_until: float = -1.0
var threat_pos: Vector3 = Vector3.ZERO
var _inferred_threat_pos: Vector3 = Vector3.ZERO
var _inferred_threat_until: float = -1.0
var _building_hp: Dictionary = {}
var _enemy_base_observed_at: float = -999.0

# --- Pings ----------------------------------------------------------------
var pings_by_id: Dictionary = {}
var active_pings: Dictionary = {}
var next_ping_id: int = 1

# --- Posture --------------------------------------------------------------
var current_goal: Dictionary = {"mode": "gather", "pos": Vector3.ZERO, "source": "auto", "label": "集结", "ping_id": 0}
var current_goal_key: String = ""
var _last_announce_mode: String = ""
var _last_announce_time: float = -100.0
var _last_attack_retreat_time: float = -100.0
var _attack_cooldown_until: float = 0.0
var _self_marker_id: int = 0
var _self_marker_key: String = ""

# --- Army orders ----------------------------------------------------------
var _unit_orders: Dictionary = {}
var _orders_dirty: bool = true

# Formation wave: the committed attacking/retreating group and the staging reserve.
var squad_state: String = "idle"
var squad_ids: Array[int] = []
var squad_target: Vector3 = Vector3.ZERO
var squad_manual: bool = false
var squad_all_in: bool = false
var squad_ping_id: int = 0
var _squad_departed: bool = false
var _squad_retreat_point: Vector3 = Vector3.ZERO
var _retreat_ping_id: int = 0
var _regroup_point: Vector3 = Vector3.ZERO
var _regroup_until: float = -1.0
var _regroup_cooldown_until: float = 0.0
var _squad_peak_size: int = 0
var _heavy_loss_spoken: bool = false
var _speech_rng: RandomNumberGenerator = RandomNumberGenerator.new()

# --- Scouting -------------------------------------------------------------
var scout_tasks: Array[Dictionary] = []
var active_scout_pings: Array[int] = []
var enemy_recon_time: float = -999.0
var _scout_retry_at: float = 0.0
var _auto_ping_cancel_until: Dictionary = {}
var _auto_scout_ready_at: float = 0.0

# --- Harass -----------------------------------------------------------------
var harass_task: Dictionary = {}

# --- Ally support ----------------------------------------------------------
var ally_support_team: int = -1
var ally_support_mode: String = ""
var ally_support_target: Vector3 = Vector3.ZERO
var ally_support_ids: Array[int] = []
var ally_support_main: bool = false
var _ally_support_hold_until: float = -1.0
var _ally_unit_hp: Dictionary = {}
var _ally_damage_marks: Dictionary = {}

# --- Special points -------------------------------------------------------
var special_target_index: int = -1
var special_target_since: float = 0.0
var _special_cooldown_until: float = 0.0

# --- Timers ---------------------------------------------------------------
var _strategy_timer: float = 0.0
var _knowledge_timer: float = 0.0
var _orders_timer: float = 0.0

# --- Misc -----------------------------------------------------------------
var transcript: Array[Dictionary] = []
var game_over: bool = false
var result: String = ""

# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

func setup(p_game: Node, p_team: int) -> void:
	game = p_game
	team = p_team
	enemy_teams = GameData.enemy_teams(team)
	enemy_team = enemy_teams[0] if not enemy_teams.is_empty() else -1
	next_ping_id = team * 100000 + 1
	map_data = game.map_data
	sim_time = float(game.sim_time)
	_init_personality()
	# Keep random voice-line choices deterministic per commander without
	# touching the game's map RNG.
	_speech_rng.seed = 20261222 + team * 7919

func _init_personality() -> void:
	var ratios: Dictionary = GameData.UNIT_RATIO.duplicate(true)
	var p: Dictionary = {
		"title": "稳健统筹",
		"aggression": 50.0,
		"expansion": 60.0,
		"emergency_reserve": 0.0,
		"unit_ratios": ratios,
	}
	if team == GameData.TEAM_ALLY_B:
		p["title"] = "锐意进取"
		p["aggression"] = 68.0
		p["expansion"] = 80.0
		p["emergency_reserve"] = 40.0
		p["unit_ratios"] = {"melee": 3.0, "ranged": 4.0, "siege": 1.0, "scout": 1.0, "support": 1.0, "air": 2.0}
	elif team == GameData.TEAM_ENEMY:
		p["title"] = "压迫推进"
		p["aggression"] = 62.0
		p["expansion"] = 50.0
		p["emergency_reserve"] = 20.0
		p["unit_ratios"] = {"melee": 4.0, "ranged": 3.0, "siege": 1.0, "scout": 1.0, "support": 1.0, "air": 2.0}
	elif team == GameData.TEAM_ENEMY_B:
		p["title"] = "重装压制"
		p["aggression"] = 70.0
		p["expansion"] = 55.0
		p["emergency_reserve"] = 30.0
		p["unit_ratios"] = {"melee": 4.0, "ranged": 3.0, "siege": 2.0, "scout": 1.0, "support": 1.0, "air": 2.0}
	personality = p

func _aggression_ratio() -> float:
	return clampf(float(personality.get("aggression", 50.0)) / 100.0, 0.0, 1.0)

func _attack_ratio() -> float:
	return lerpf(1.5, 0.9, _aggression_ratio())

func _attack_min() -> int:
	return int(round(lerpf(12.0, 4.0, _aggression_ratio())))

func _doom_push_army() -> int:
	return int(round(lerpf(28.0, 16.0, _aggression_ratio())))

func _retreat_ratio() -> float:
	return lerpf(0.9, 0.7, _aggression_ratio())

func _expand_min() -> int:
	return int(round(lerpf(28.0, 8.0, clampf(float(personality.get("expansion", 60.0)) / 100.0, 0.0, 1.0))))

func _expansion_army_need() -> int:
	var need: int = _expand_min()
	var hq_count: int = game.get_team_hqs(team).size()
	# Expansion-focused commanders take their second base earlier; after that a
	# buffer prevents spending the whole army on two expansions back-to-back.
	if hq_count <= 1 and float(personality.get("expansion", 60.0)) >= 70.0:
		need = maxi(4, need - 2)
	if hq_count >= 2:
		need += int(round(EXPAND_FOLLOWUP_BUFFER))
	return need

func _expansion_barracks_need() -> int:
	if game.get_team_hqs(team).size() <= 1 and float(personality.get("expansion", 60.0)) >= 70.0:
		return 3
	return 4

func _own_hq_constructing() -> bool:
	for hq in _own_hqs():
		if hq.constructing:
			return true
	return false

func _expansion_vacuum_reason() -> String:
	if _own_hq_constructing():
		return "上一座总部还在建造，暂缓连续扩张"
	var hq_count: int = game.get_team_hqs(team).size()
	if hq_count >= 2 and planned_army < _expansion_army_need():
		return "兵力不足，暂缓连续扩张"
	return ""

func _unit_ratio(unit_type: String) -> float:
	var ratios: Dictionary = personality.get("unit_ratios", GameData.UNIT_RATIO)
	return maxf(0.0, float(ratios.get(unit_type, GameData.UNIT_RATIO.get(unit_type, 0.0))))

func _emergency_reserve() -> float:
	if base_threat or not _accepted_ping("defend").is_empty() or not _accepted_ping("all_defend").is_empty() or squad_state == "retreating":
		return 0.0
	return maxf(0.0, float(personality.get("emergency_reserve", 0.0)))

func get_personality() -> Dictionary:
	return personality

func get_personality_title() -> String:
	return String(personality.get("title", ""))

func get_personality_summary() -> String:
	return "进攻阈值 ×%.2f · 撤退阈值 ×%.2f · 最少出击 %d · 强推线 %d · 扩张线 %d" % [
		_attack_ratio(), _retreat_ratio(), _attack_min(), _doom_push_army(), _expand_min()
	]

func set_personality_value(key: String, value: float) -> void:
	if key == "aggression":
		personality["aggression"] = clampf(value, 0.0, 100.0)
	elif key == "expansion":
		personality["expansion"] = clampf(value, 0.0, 100.0)
	elif key == "emergency_reserve":
		personality["emergency_reserve"] = clampf(value, 0.0, 300.0)
	_orders_dirty = true

func set_unit_ratio(unit_type: String, value: float) -> void:
	var ratios: Dictionary = personality.get("unit_ratios", {})
	ratios[unit_type] = clampf(value, 0.0, 6.0)
	personality["unit_ratios"] = ratios
	_orders_dirty = true

func _is_friendly_commander() -> bool:
	return GameData.is_allied_team(team)

func _is_enemy_team(team_id: int) -> bool:
	return enemy_teams.has(team_id)

func initialize() -> void:
	sim_time = float(game.sim_time)
	_init_knowledge()
	_default_rally()
	_update_rally()
	_update_knowledge()
	_choose_goal()
	_sync_self_marker()

func tick(dt: float) -> void:
	if game_over or game == null:
		return
	sim_time = float(game.sim_time)
	_strategy_timer += dt
	_knowledge_timer += dt
	_orders_timer += dt
	if _knowledge_timer >= KNOWLEDGE_INTERVAL:
		_knowledge_timer = 0.0
		_update_knowledge()
		_update_scout()
		_update_harass()
		_update_pings()
	if _strategy_timer >= STRATEGY_INTERVAL:
		_strategy_timer = 0.0
		_strategy_tick()
		_choose_goal()
		_sync_self_marker()
	if _orders_timer >= ORDERS_INTERVAL:
		_orders_timer = 0.0
		_update_orders()

func on_entity_died(entity: Entity, _source: Entity = null) -> void:
	if entity == null:
		return
	var key: String = _memory_key(entity)
	if memory.has(key):
		memory.erase(key)
	if not entity.is_building() and entity.team == team:
		_unit_orders.erase(entity.get_instance_id())
		for i in range(scout_tasks.size() - 1, -1, -1):
			if int(scout_tasks[i].get("unit_id", 0)) == entity.get_instance_id():
				scout_tasks.remove_at(i)

func on_building_complete(_building: Building) -> void:
	_orders_dirty = true

func on_hq_upgraded(hq: Building) -> void:
	if not GameData.teams_allied(hq.team, team):
		return
	game.add_log("%s总部升级到 Lv.%d" % [GameData.team_name(hq.team), hq.upgrade_level + 1])

func on_wave_started(wave_number: int, _spawned_units: Array) -> void:
	# Waves march toward our base. Hold the defensive line until they have broken
	# themselves on the towers; attacking out immediately trades away the tower advantage.
	wave_defend_until = sim_time + 70.0
	_announce("敌军下一波已经出动，预计一分多钟后到达。", "warning", "warning")

func on_game_over(victory: bool) -> void:
	game_over = true
	result = "victory" if victory else "defeat"
	_remove_self_marker()
	if victory:
		_announce("敌方总部全部被毁，我们赢了！", "confident", "speech")
	else:
		_announce("总部失守……下次我会守住。", "sad", "speech")

# ---------------------------------------------------------------------------
# Knowledge
# ---------------------------------------------------------------------------

func _init_knowledge() -> void:
	known_clusters.clear()
	known_specials.clear()
	scouted_clusters.clear()
	scouted_specials.clear()
	enemy_power_estimate = 0.0
	enemy_power_known = false
	enemy_power_last_seen = -999.0
	for ci in range(map_data.clusters.size()):
		var cluster: Dictionary = map_data.clusters[ci]
		var start_team: int = int(cluster.get("start_team", -1))
		if start_team < 0:
			continue
		known_clusters[ci] = {
			"index": ci,
			"center_cell": cluster["center"],
			"center": map_data.cell_to_world(cluster["center"], true),
			"owner": start_team,
			"start_team": start_team,
			"guarded": false,
			"guard_count": 0,
			"last_seen": sim_time,
		}
		scouted_clusters[ci] = true
	# Scout information starts from our own camp: the area around our HQ is already seen.
	scouted_specials.clear()
	# The enemy start corner is known in principle, but its current garrison is not.

func _update_knowledge() -> void:
	sim_time = float(game.sim_time)
	_update_power()
	# Share the exact sight list with the fog of war so the commander never knows
	# anything the player cannot see.
	var seers: Array[Dictionary] = game.get_vision_seers(team)
	_scan_enemy_units(seers)
	_scan_enemy_buildings(seers)
	_prune_memory()
	_update_enemy_estimates()
	_observe_landmarks(seers)
	_update_building_hp()
	_update_base_threat()
	_prune_orders()

func _scan_enemy_units(seers: Array[Dictionary]) -> void:
	for u in game.units:
		var unit: Unit = u
		if not unit.alive or not _is_enemy_team(unit.team) or unit.is_worker():
			continue
		if not _observed(seers, unit.get_horizontal_position(), unit.radius):
			continue
		var key: String = "u%d" % unit.get_instance_id()
		var stats: Dictionary = GameData.unit_stats(unit.unit_type)
		var entry: Dictionary = {
			"key": key,
			"kind": "unit",
			"team": unit.team,
			"type": unit.unit_type,
			"label": unit.entity_label,
			"pos": unit.get_horizontal_position(),
			"hp": unit.hp,
			"max_hp": unit.max_hp,
			"radius": unit.radius,
			"last_seen": sim_time,
			"is_building": false,
		}
		entry["power"] = _entry_power(unit.hp, unit.max_hp, float(stats.get("damage", 10.0)), float(stats.get("interval", 1.2)), float(stats.get("range", 1.2)), false)
		memory[key] = entry

func _scan_enemy_buildings(seers: Array[Dictionary]) -> void:
	for b in game.buildings:
		var building: Building = b
		if not building.alive or not _is_enemy_team(building.team):
			continue
		if not _observed(seers, building.global_position, building.radius):
			continue
		var key: String = "b%d" % building.get_instance_id()
		var is_tower: bool = building.building_kind == "tower"
		var power: float = 0.0
		if is_tower and not building.constructing:
			var stats: Dictionary = GameData.TOWER
			power = _entry_power(building.hp, building.max_hp, float(stats.get("damage", 22.0)), float(stats.get("interval", 1.2)), float(stats.get("range", 9.0)), false)
		var entry: Dictionary = {
			"key": key,
			"kind": "building",
			"team": building.team,
			"type": building.building_kind,
			"label": building.entity_label,
			"pos": building.global_position,
			"hp": building.hp,
			"max_hp": building.max_hp,
			"radius": building.radius,
			"last_seen": sim_time,
			"is_building": true,
			"power": power,
		}
		memory[key] = entry

func _observed(seers: Array[Dictionary], pos: Vector3, target_radius: float) -> bool:
	for s in seers:
		if _dist_xz(s["pos"], pos) <= float(s["vision"]) + target_radius:
			return true
	return false

func _prune_memory() -> void:
	for key in memory.keys():
		var entry: Dictionary = memory[key]
		var ttl: float = BUILDING_MEMORY_TTL if bool(entry.get("is_building", false)) else UNIT_MEMORY_TTL
		if sim_time - float(entry.get("last_seen", -999.0)) > ttl:
			memory.erase(key)

func _update_enemy_estimates() -> void:
	var total_power: float = 0.0
	var unit_count: int = 0
	var tower_count: int = 0
	var building_count: int = 0
	var last_seen: float = -999.0
	for key in memory.keys():
		var entry: Dictionary = memory[key]
		total_power += float(entry.get("power", 0.0))
		last_seen = maxf(last_seen, float(entry.get("last_seen", -999.0)))
		if not bool(entry.get("is_building", false)):
			unit_count += 1
		else:
			building_count += 1
			if String(entry.get("type", "")) == "tower":
				tower_count += 1
	enemy_power_estimate = total_power
	enemy_power_last_seen = last_seen
	enemy_power_known = memory.size() > 0
	known_enemy_unit_count = unit_count
	known_enemy_tower_count = tower_count
	known_enemy_building_count = building_count

func _update_power() -> void:
	field_power = 0.0
	army_count = 0
	var entries: Array[Dictionary] = []
	for u in game.get_team_units(team):
		var unit: Unit = u
		if not unit.alive or unit.is_creep:
			continue
		army_count += 1
		entries.append({
			"hp": unit.hp,
			"max_hp": unit.max_hp,
			"damage": unit.atk_damage,
			"interval": unit.atk_interval,
			"range": unit.atk_range,
			"is_support": unit.unit_type == "support",
		})
	var summary: Dictionary = GameData.power_entries(entries)
	army_power = float(summary.get("power", 0.0))
	field_power = army_power
	planned_army = army_count
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "tower" and not building.constructing:
			entries.clear()
			entries.append({
				"hp": building.hp,
				"max_hp": building.max_hp,
				"damage": building.atk_damage,
				"interval": building.atk_interval,
				"range": building.atk_range,
				"is_support": false,
			})
			field_power += float(GameData.power_entries(entries).get("power", 0.0))

func _entry_power(hp: float, max_hp: float, damage: float, interval: float, attack_range: float, is_support: bool) -> float:
	var entries: Array[Dictionary] = [{
		"hp": hp,
		"max_hp": max_hp,
		"damage": damage,
		"interval": interval,
		"range": attack_range,
		"is_support": is_support,
	}]
	return float(GameData.power_entries(entries).get("power", 0.0))

func _observe_landmarks(seers: Array[Dictionary]) -> void:
	for ci in range(map_data.clusters.size()):
		var cluster: Dictionary = map_data.clusters[ci]
		var center_cell: Vector2i = cluster["center"]
		var center: Vector3 = map_data.cell_to_world(center_cell, true)
		if not _observed(seers, center, 3.5):
			continue
		var start_team: int = int(cluster.get("start_team", -1))
		if _is_enemy_team(start_team):
			_enemy_base_observed_at = sim_time
			enemy_recon_time = sim_time
		scouted_clusters[ci] = true
		var owner: int = -1
		var nodes: Array = game.cluster_nodes.get(ci, [])
		for n in nodes:
			var node: ResourceNode = n
			if node.team >= 0 and node.team != GameData.TEAM_NEUTRAL:
				owner = node.team
				break
		var guard_count: int = 0
		for u in game.units:
			var unit: Unit = u
			if not unit.alive or unit.team != 2:
				continue
			if _dist_xz(unit.get_horizontal_position(), center) <= 14.0:
				guard_count += 1
		var old: Dictionary = known_clusters.get(ci, {})
		var old_owner: int = int(old.get("owner", -1))
		# A resource cluster does not change hands without an HQ; keep a known owner if it was
		# observed a moment ago and our own troops are not watching it right now.
		known_clusters[ci] = {
			"index": ci,
			"center_cell": center_cell,
			"center": center,
			"owner": owner,
			"start_team": start_team,
			"guarded": guard_count > 0,
			"guard_count": guard_count,
			"last_seen": sim_time,
		}
		if old_owner != -1 and owner == -1:
			known_clusters[ci]["owner"] = old_owner
	for si in range(game.special_points.size()):
		var sp: SpecialPoint = game.special_points[si]
		if not _observed(seers, sp.global_position, 2.0):
			continue
		scouted_specials[si] = true
		known_specials[si] = {
			"index": si,
			"type": sp.point_type,
			"pos": sp.global_position,
			"owner": sp.owner_team,
			"contested": sp.contested,
			"last_seen": sim_time,
		}

func _update_building_hp() -> void:
	var seen: Dictionary = {}
	for b in game.get_team_buildings(team):
		var building: Building = b
		if not building.alive:
			continue
		var id: int = building.get_instance_id()
		seen[id] = true
		if _building_hp.has(id):
			var previous: float = float(_building_hp[id])
			if building.hp < previous - 0.5:
				_inferred_threat_pos = building.global_position
				_inferred_threat_until = maxf(_inferred_threat_until, sim_time + 10.0)
		_building_hp[id] = building.hp
	for id in _building_hp.keys():
		if not seen.has(id):
			_building_hp.erase(id)

func _update_base_threat() -> void:
	base_threat = false
	threat_pos = Vector3.ZERO
	var own_buildings: Array[Building] = game.get_team_buildings(team)
	var near_power: float = 0.0
	var nearest_enemy: Dictionary = {}
	var nearest_distance: float = INF
	for key in memory.keys():
		var entry: Dictionary = memory[key]
		if bool(entry.get("is_building", false)):
			continue
		var pos: Vector3 = entry["pos"]
		var closest: float = INF
		for b in own_buildings:
			var building: Building = b
			if not building.alive:
				continue
			closest = minf(closest, _dist_xz(pos, building.global_position))
		if closest <= BASE_THREAT_RADIUS:
			near_power += float(entry.get("power", 0.0))
			if closest < nearest_distance:
				nearest_distance = closest
				nearest_enemy = entry
	if near_power >= BASE_THREAT_POWER and not nearest_enemy.is_empty():
		base_threat = true
		threat_pos = nearest_enemy["pos"]
	elif sim_time < _inferred_threat_until:
		base_threat = true
		threat_pos = _inferred_threat_pos

func _memory_key(entity: Entity) -> String:
	var prefix: String = "b" if entity.is_building() else "u"
	return "%s%d" % [prefix, entity.get_instance_id()]

func _prune_orders() -> void:
	var alive_ids: Dictionary = {}
	for u in game.get_team_units(team):
		alive_ids[u.get_instance_id()] = true
	for id in _unit_orders.keys():
		if not alive_ids.has(id):
			_unit_orders.erase(id)

func _enemy_intel_ready() -> bool:
	# Any fresh sighting counts, including enemy HQs/barracks. Non-combat buildings
	# contribute 0 combat power, but knowing they exist means the base is located
	# and the army is allowed to commit; requiring units/towers only deadlocks the
	# late game when the scout sees just the enemy HQ and the base towers are far.
	return enemy_power_known and (known_enemy_unit_count + known_enemy_building_count) > 0

# ---------------------------------------------------------------------------
# Economy and production
# ---------------------------------------------------------------------------

func _strategy_tick() -> void:
	_prune_orders()
	_advance_cycle()
	_assign_idle_workers()
	_queue_workers()
	_strategy_build()
	_queue_production()
	_update_rally()

func _own_hqs() -> Array[Building]:
	var result: Array[Building] = []
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "hq":
			result.append(building)
	return result

func _assign_idle_workers() -> void:
	var idle: Array[Unit] = []
	for u in game.get_team_workers(team):
		var worker: Unit = u
		if worker.alive and worker.assigned_node == null:
			idle.append(worker)
	if idle.is_empty():
		return
	for n in game.get_team_resource_nodes(team):
		var node: ResourceNode = n
		if node.has_assigned_worker():
			continue
		if idle.is_empty():
			break
		# Post the closest idle worker; this is deterministic and avoids long walks.
		var best_index: int = 0
		var best_distance: float = INF
		for i in idle.size():
			var d: float = _dist_xz(idle[i].get_horizontal_position(), node.get_horizontal_position())
			if d < best_distance:
				best_distance = d
				best_index = i
		var chosen: Unit = idle[best_index]
		idle.remove_at(best_index)
		game.assign_worker_to_node(chosen, node)

func _queue_workers() -> void:
	# Workers are an economic investment and are trained before optional building
	# savings, so a long expansion/upgrade reserve can never starve the worker
	# quota. One HQ trains at most one worker at a time; total workers never
	# exceed the number of owned, actively absorbed veins.
	var desired: int = game.get_team_resource_nodes(team).size()
	var total: int = game.count_team_workers_and_queued(team)
	if total >= desired:
		return
	var cost: float = GameData.unit_cost(GameData.WORKER_TYPE)
	var available: float = float(game.team_resources.get(team, 0.0))
	var floor: float = _emergency_reserve()
	if cost <= 0.0:
		return
	for hq in _own_hqs():
		if total >= desired or available - cost < floor:
			break
		if hq.constructing or not hq.queue_units.is_empty():
			continue
		if game.queue_unit(hq, GameData.WORKER_TYPE):
			available -= cost
			total += 1
			spent_economy += cost

func _own_construction_count() -> int:
	var count: int = 0
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.constructing:
			count += 1
	return count

func _own_barracks() -> Array[Building]:
	var result: Array[Building] = []
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "barracks":
			result.append(building)
	return result

func _own_barracks_total() -> int:
	return _own_barracks().size()

func _barracks_group_count(group_id: String) -> int:
	var count: int = 0
	for b in _own_barracks():
		if b.barracks_type == group_id:
			count += 1
	return count

func _active_barracks_group_count(group_id: String) -> int:
	var count: int = 0
	for b in _own_barracks():
		if b.barracks_type == group_id and not b.constructing:
			count += 1
	return count

func _barracks_group_for_unit(unit_type: String) -> String:
	return GameData.barracks_group_for_unit(unit_type)

func _tower_count() -> int:
	var count: int = 0
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "tower":
			count += 1
	return count

func _desired_barracks_count() -> int:
	var desired: int = 2
	# Production capacity (barracks) is the first thing surplus income should buy.
	# Lower thresholds than the first demo pass keep the AI from sitting on resources
	# while its army is still growing.
	if planned_army >= 6:
		desired = 3
	if planned_army >= 10:
		desired = 4
	if planned_army >= 14:
		desired = 5
	if planned_army >= 18:
		desired = 6
	var prod: Dictionary = _accepted_ping("production")
	if not prod.is_empty():
		desired = maxi(desired, _barracks_group_count(String(prod["barracks_type"])) + 1)
	if sim_time < production_priority_until:
		desired = maxi(desired, _own_barracks_total() + 1)
	return clampi(desired, 2, MAX_BARRACKS)

func _missing_desired_barracks_group() -> String:
	var total: int = _own_barracks_total()
	var desired: int = _desired_barracks_count()
	if total >= desired:
		return ""
	for group_id in BARRACK_BUILD_ORDER:
		if _barracks_group_count(group_id) == 0:
			return group_id
	# All three groups already exist: still add capacity while a production
	# priority window (or a production ping) asks for another barracks.
	return _first_missing_barracks_group()

func _cycle_target(unit_type: String) -> int:
	var ratio: float = _unit_ratio(unit_type)
	return int(ceili(ratio * float(production_cycle)))

func _advance_cycle() -> void:
	var all_met: bool = true
	for t in GameData.UNIT_ORDER:
		# A unit type cannot be produced before a barracks for its production
		# group exists. Do not let missing infrastructure freeze the production
		# cycle; the build order adds those barracks as the army grows, and the
		# ratio applies to all types that are available.
		if _barracks_group_count(_barracks_group_for_unit(t)) <= 0:
			continue
		if game.count_team_units_and_queued(team, t) < _cycle_target(t):
			all_met = false
			break
	if all_met and production_cycle < 6:
		production_cycle += 1

func _queued_units_total() -> int:
	var total: int = 0
	for b in _own_barracks():
		total += b.queue_units.size()
	return total

func _queue_production() -> void:
	var available: float = float(game.team_resources.get(team, 0.0))
	var occupied: int = game.get_team_unit_count(team) + _queued_units_total()
	if occupied >= GameData.UNIT_CAP:
		return
	var reserve_floor: float = reserve_for_build + _emergency_reserve()
	for t in GameData.UNIT_ORDER:
		var target: int = _cycle_target(t)
		var type_count: int = game.count_team_units_and_queued(team, t)
		if type_count >= target:
			continue
		var cost: float = GameData.unit_cost(t)
		for b in _own_barracks():
			if occupied >= GameData.UNIT_CAP or type_count >= target:
				break
			if b.constructing or not GameData.can_barracks_train(b.barracks_type, t) or not b.queue_units.is_empty():
				continue
			if available - cost < reserve_floor:
				continue
			if game.queue_unit(b, t):
				available -= cost
				type_count += 1
				occupied += 1
				spent_army += cost

func _strategy_build() -> void:
	reserve_for_build = 0.0
	build_note = ""
	var resources: float = float(game.team_resources.get(team, 0.0))
	var spendable: float = maxf(0.0, resources - _emergency_reserve())
	# Multiple buildings may be under construction at once. The old single-project
	# gate made the AI wait for each barracks to finish before starting the next,
	# which caused it to pile up resources whenever it also had a tactical ping or
	# was under attack.

	# Explicit "产能" ping: production capacity is the top building priority.
	var prod: Dictionary = _accepted_ping("production")
	if not prod.is_empty():
		var has_prod_building: bool = false
		var prod_bid: int = int(prod.get("building_id", 0))
		if prod_bid != 0:
			for b in game.get_team_buildings(team):
				var existing: Building = b
				if existing.get_instance_id() == prod_bid and existing.alive:
					has_prod_building = true
					break
		if not has_prod_building:
			var barracks_cost: float = game.building_cost("barracks")
			if spendable >= barracks_cost:
				var bt: String = String(prod["barracks_type"])
				var site: Vector2i = Vector2i(int(prod.get("site_x", -1)), int(prod.get("site_y", -1)))
				if site.x < 0:
					site = _find_production_site(prod["pos"])
				var built: Building = _place_barracks(bt, site, int(prod["id"]))
				if built == null:
					site = _find_production_site(prod["pos"])
					built = _place_barracks(bt, site, int(prod["id"]))
				if built == null:
					reserve_for_build = barracks_cost
					build_note = "产能扩建没有空位"
				return
			reserve_for_build = barracks_cost
			build_note = "按指令攒钱补兵营"
			return
	# A fresh production ping temporarily puts more capacity ahead of every
	# other non-emergency project, including extra barracks beyond the usual
	# planned-army targets.
	if sim_time < production_priority_until:
		var capacity_group: String = _missing_desired_barracks_group()
		if capacity_group != "":
			var cap_cost: float = game.building_cost("barracks")
			if spendable >= cap_cost:
				var cap_site: Vector2i = _find_barracks_site(capacity_group)
				if cap_site.x >= 0:
					if _place_barracks(capacity_group, cap_site, 0) != null:
						return
			reserve_for_build = cap_cost
			build_note = "产能优先：攒钱补%s" % GameData.barracks_group_name(capacity_group)
			return

	# Explicit "防守" ping: only add a defense tower near the marked point.
	# It never changes troop orders, formation state or attack plans.
	var defend_ping: Dictionary = _accepted_ping("defend")
	if defend_ping.is_empty():
		defend_ping = _accepted_ping("all_defend")
	if not defend_ping.is_empty() and not bool(defend_ping.get("tower_built", false)):
		var tower_cost: float = game.building_cost("tower")
		reserve_for_build = tower_cost
		if spendable >= tower_cost:
			var tower_site: Vector2i = Vector2i(int(defend_ping.get("site_x", -1)), int(defend_ping.get("site_y", -1)))
			var tower_near_radius: float = _tower_spacing_radius()
			if tower_site.x < 0:
				tower_site = _find_tower_site(defend_ping["pos"], tower_near_radius)
			var built_tower: Building = _place_tower(tower_site)
			if built_tower == null:
				tower_site = _find_tower_site(defend_ping["pos"], tower_near_radius)
				built_tower = _place_tower(tower_site)
			if built_tower != null:
				defend_ping["tower_built"] = true
				return
			build_note = "防御塔暂时没有空位"
			return
		build_note = "按指令攒钱补防御塔"
		return

	# Explicit "扩张" ping.
	var expand: Dictionary = _accepted_ping("expand")
	if not expand.is_empty():
		var hq_cost: float = game.building_cost("hq")
		if spendable >= hq_cost:
			var ci: int = int(expand.get("cluster_index", -1))
			var hq_site: Vector2i = _find_expansion_site(ci)
			var built_hq: Building = _place_hq(hq_site, int(expand["id"]))
			if built_hq == null:
				hq_site = _find_expansion_site(ci)
				built_hq = _place_hq(hq_site, int(expand["id"]))
			if built_hq == null:
				reserve_for_build = hq_cost
				build_note = "扩张点暂时没有空位"
			return
		reserve_for_build = hq_cost
		build_note = "按指令攒钱扩张"
		return

	# Only an attack on the base itself pauses normal construction. Attack/all-in/rally
	# pings can last for minutes; pausing production expansion for them starved the AI
	# of barracks and left it floating resources.
	if base_threat:
		build_note = "基地遇袭，优先出兵"
		return

	# A small army first; towers grow with the army so early income goes to units.
	var wanted_towers: int = 0
	if planned_army >= 2:
		wanted_towers = 1
	if planned_army >= 10:
		wanted_towers = 2

	var missing_group: String = _missing_desired_barracks_group()
	if missing_group != "":
		var barracks_cost: float = game.building_cost("barracks")
		if spendable >= barracks_cost:
			var site: Vector2i = _find_barracks_site(missing_group)
			if site.x >= 0:
				var barracks: Building = _place_barracks(missing_group, site, 0)
				if barracks != null:
					return
		reserve_for_build = barracks_cost
		build_note = "攒钱建%s" % GameData.barracks_group_name(missing_group)
		return

	if _tower_count() < wanted_towers:
		var tower_cost: float = game.building_cost("tower")
		if spendable >= tower_cost:
			var site: Vector2i = _find_tower_site(_base_front())
			if site.x >= 0:
				var tower: Building = _place_tower(site)
				if tower != null:
					return
		reserve_for_build = tower_cost
		build_note = "攒钱建防御塔"
		return

	if planned_army >= UPGRADE_POWER_MIN and _own_barracks_total() >= 3:
		var hq: Building = _pick_upgrade_hq()
		if hq != null:
			var upgrade_cost: float = hq.get_next_upgrade_cost()
			if upgrade_cost > 0.0:
				if spendable >= upgrade_cost:
					if game.start_hq_upgrade(hq):
						spent_economy += upgrade_cost
						build_note = "总部升级中"
						return
				else:
					reserve_for_build = upgrade_cost
					build_note = "攒钱升级总部"
					return

	if planned_army >= _expansion_army_need() and _own_barracks_total() >= _expansion_barracks_need() and _expansion_vacuum_reason() == "":
		var ci: int = _pick_expansion_cluster()
		if ci >= 0:
			var hq_cost: float = game.building_cost("hq")
			if spendable >= hq_cost:
				var site: Vector2i = _find_expansion_site(ci)
				if site.x >= 0:
					if _auto_ping_allowed("expand"):
						var center_cell: Vector2i = map_data.clusters[ci]["center"]
						_issue_auto_ping("expand", map_data.cell_to_world(center_cell, true))
					return
			else:
				reserve_for_build = hq_cost
				build_note = "攒钱扩张总部"
				return

func _has_tactical_ping() -> bool:
	for type in ["attack", "all_in", "retreat", "rally"]:
		if active_pings.has(type):
			return true
	return false

func _within_build_range(pos: Vector3) -> bool:
	for hq in game.get_active_hqs(team):
		var h: Building = hq
		if _dist_xz(h.global_position, pos) <= GameData.BASE_BUILD_RADIUS:
			return true
	return false

func _has_tower_near(pos: Vector3, radius: float) -> bool:
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "tower" and _dist_xz(building.global_position, pos) <= radius:
			return true
	return false

func _find_barracks_site(unit_type: String) -> Vector2i:
	var near: Vector3 = rally_point if rally_point != Vector3.ZERO else game.get_primary_hq_position(team)
	var site: Vector2i = game.find_build_site(team, "barracks", near, 10, 0.0, GameData.BASE_BUILD_RADIUS, false, Game.BUILDING_GAP_CELLS)
	if site.x < 0:
		site = game.find_build_site(team, "barracks", near, 10, 0.0, GameData.BASE_BUILD_RADIUS, true, Game.BUILDING_GAP_CELLS)
	if site.x < 0:
		site = game.find_build_site(team, "barracks", game.get_primary_hq_position(team), 10, 0.0, GameData.BASE_BUILD_RADIUS, false, Game.BUILDING_GAP_CELLS)
	if site.x < 0:
		site = game.find_build_site(team, "barracks", game.get_primary_hq_position(team), 10, 0.0, GameData.BASE_BUILD_RADIUS, true, Game.BUILDING_GAP_CELLS)
	return site

func _find_production_site(pos: Vector3) -> Vector2i:
	var site: Vector2i = game.find_build_site(team, "barracks", pos, 3, 0.0, GameData.BASE_BUILD_RADIUS, false, Game.BUILDING_GAP_CELLS)
	if site.x < 0:
		site = game.find_build_site(team, "barracks", pos, 5, 0.0, GameData.BASE_BUILD_RADIUS, true, Game.BUILDING_GAP_CELLS)
	return site

func _tower_spacing_radius() -> float:
	# Beacons and towers must stay within half a tower's attack range of each other.
	return float(GameData.TOWER.get("range", 0.0)) * 0.5

func _find_tower_site(near: Vector3, max_near_distance: float = -1.0) -> Vector2i:
	var spacing: float = _tower_spacing_radius()
	var scan_cells: int = 8
	if max_near_distance > 0.0:
		scan_cells = maxi(1, int(ceil(max_near_distance / MapData.CELL)))
	var center_cell: Vector2i = map_data.world_to_cell(near)
	var best: Vector2i = Vector2i(-1, -1)
	var best_score: float = INF
	for dy in range(-scan_cells, scan_cells + 1):
		for dx in range(-scan_cells, scan_cells + 1):
			var c: Vector2i = center_cell + Vector2i(dx, dy)
			if c.x < 1 or c.y < 1 or c.x >= MapData.SIZE - 1 or c.y >= MapData.SIZE - 1:
				continue
			if not game.map_data.can_place("tower", c):
				continue
			if not game._can_place_site(team, "tower", c, 0.0, GameData.BASE_BUILD_RADIUS, false, Game.BUILDING_GAP_CELLS):
				# Fall back to ignoring units when every free tile is crowded.
				if not game._can_place_site(team, "tower", c, 0.0, GameData.BASE_BUILD_RADIUS, true, Game.BUILDING_GAP_CELLS):
					continue
			var center: Vector3 = map_data.footprint_center("tower", c)
			var near_dist: float = _dist_xz(center, near)
			if max_near_distance > 0.0 and near_dist > max_near_distance:
				continue
			if _has_tower_near(center, spacing):
				continue
			if near_dist < best_score:
				best_score = near_dist
				best = c
	return best

func _find_expansion_site(ci: int) -> Vector2i:
	if ci < 0 or ci >= map_data.clusters.size():
		return Vector2i(-1, -1)
	var center: Vector3 = map_data.cell_to_world(map_data.clusters[ci]["center"], true)
	var site: Vector2i = game.find_build_site(team, "hq", center, 5, 6.0, 0.0, false, Game.BUILDING_GAP_CELLS)
	if site.x < 0:
		site = game.find_build_site(team, "hq", center, 5, 6.0, 0.0, true, Game.BUILDING_GAP_CELLS)
	return site

func _expansion_absorbable_node_count(ci: int) -> int:
	if ci < 0 or ci >= map_data.clusters.size():
		return 0
	var site: Vector2i = _find_expansion_site(ci)
	if site.x < 0:
		return 0
	var hq_pos: Vector3 = map_data.footprint_center("hq", site)
	var count: int = 0
	for n in game.cluster_nodes.get(ci, []):
		var node: ResourceNode = n
		if node != null and node.alive and _dist_xz(hq_pos, node.global_position) <= GameData.HQ_ABSORB_RADIUS:
			count += 1
	return count

func _pick_expansion_cluster() -> int:
	var own_base: Vector3 = game.get_primary_hq_position(team)
	var best_ci: int = -1
	var best_distance: float = INF
	for ci in known_clusters.keys():
		var index: int = int(ci)
		if index < 0 or index >= map_data.clusters.size():
			continue
		var cluster: Dictionary = known_clusters[index]
		var center: Vector3 = cluster["center"]
		if _own_hq_near(center, 24.0):
			continue
		var owner: int = _cluster_actual_owner(index)
		if owner >= 0 and _team_has_hq_near(owner, center, 24.0):
			# An ally/enemy base still stands here; only an abandoned cluster is
			# safe to take over. A stale team label without a nearby HQ does not
			# block reclaiming the cluster.
			continue
		if _expansion_absorbable_node_count(index) < 2:
			continue
		var distance: float = _dist_xz(own_base, center)
		if distance < best_distance:
			best_distance = distance
			best_ci = index
	return best_ci

func _cluster_actual_owner(ci: int) -> int:
	if ci < 0 or ci >= map_data.clusters.size():
		return -1
	for n in game.cluster_nodes.get(ci, []):
		var node: ResourceNode = n
		if node != null and node.team >= 0 and node.team != GameData.TEAM_NEUTRAL:
			return node.team
	return -1

func _team_has_hq_near(owner_team: int, pos: Vector3, radius: float) -> bool:
	if owner_team < 0:
		return false
	for b in game.get_team_hqs(owner_team):
		var building: Building = b
		if building.alive and _dist_xz(building.global_position, pos) <= radius:
			return true
	return false

func _own_hq_near(pos: Vector3, radius: float) -> bool:
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "hq" and _dist_xz(building.global_position, pos) <= radius:
			return true
	return false

func _pick_upgrade_hq() -> Building:
	var primary: Building = game.get_primary_hq(team)
	if primary != null and primary.alive and not primary.constructing and not primary.upgrading and primary.upgrade_level < 2:
		return primary
	for b in game.get_team_buildings(team):
		var building: Building = b
		if building.alive and building.building_kind == "hq" and not building.constructing and not building.upgrading and building.upgrade_level < 2:
			return building
	return null

func _place_barracks(group_id: String, site: Vector2i, ping_id: int) -> Building:
	if site.x < 0:
		return null
	var cost: float = game.building_cost("barracks")
	if float(game.team_resources.get(team, 0.0)) < cost:
		return null
	var built: Building = game.place_building(team, "barracks", site, group_id, false)
	if built == null:
		return null
	spent_production += cost
	game.add_log("%s开始建造%s" % [GameData.team_name(team), GameData.barracks_group_name(group_id)])
	if ping_id != 0 and pings_by_id.has(ping_id):
		var ping: Dictionary = pings_by_id[ping_id]
		ping["building_id"] = built.get_instance_id()
		ping["site_x"] = site.x
		ping["site_y"] = site.y
		if String(ping.get("type", "")) == "production":
			# The order is fulfilled the moment the new barracks is placed. Ending
			# the order here (and not on construction completion) stops the
			# production-priority window so the AI returns to training units.
			_finish_ping(ping, "completed", "产能已补充")
	return built

func _place_tower(site: Vector2i) -> Building:
	if site.x < 0:
		return null
	var cost: float = game.building_cost("tower")
	if float(game.team_resources.get(team, 0.0)) < cost:
		return null
	var built: Building = game.place_building(team, "tower", site, "", false)
	if built == null:
		return null
	spent_defense += cost
	game.add_log("%s开始建造防御塔" % GameData.team_name(team))
	return built

func _place_hq(site: Vector2i, ping_id: int) -> Building:
	if site.x < 0:
		return null
	var cost: float = game.building_cost("hq")
	if float(game.team_resources.get(team, 0.0)) < cost:
		return null
	var built: Building = game.place_building(team, "hq", site, "", false)
	if built == null:
		return null
	spent_economy += cost
	game.add_log("%s开始扩张新总部" % GameData.team_name(team))
	if ping_id != 0 and pings_by_id.has(ping_id):
		var ping: Dictionary = pings_by_id[ping_id]
		ping["building_id"] = built.get_instance_id()
		ping["site_x"] = site.x
		ping["site_y"] = site.y
	return built

func _default_rally_point() -> Vector3:
	var own_base: Vector3 = game.get_primary_hq_position(team)
	var enemy_base: Vector3 = _known_enemy_base()
	var direction: Vector3 = enemy_base - own_base
	direction.y = 0.0
	if direction.length() < 1.0:
		direction = Vector3(1.0, 0.0, 1.0)
	direction = direction.normalized()
	return _nearest_walkable_position(own_base + direction * 10.0)

func _default_rally() -> void:
	rally_point = _default_rally_point()

func get_rally_position() -> Vector3:
	return rally_point if rally_point != Vector3.ZERO else _default_rally_point()

func _update_rally() -> void:
	var desired: Vector3 = rally_point
	var rally_ping: Dictionary = _accepted_ping("rally")
	if not rally_ping.is_empty():
		desired = rally_ping["pos"]
	elif current_goal.get("mode", "") == "retreat":
		var own_base: Vector3 = game.get_primary_hq_position(team)
		var target: Vector3 = current_goal.get("pos", own_base)
		# Rally new troops to a safe anchor during a full retreat.
		if _dist_xz(target, own_base) > 20.0:
			desired = _default_rally_point()
	if desired.distance_to(rally_point) > 0.5:
		rally_point = desired
		_orders_dirty = true
	for b in _own_barracks():
		if b.rally_point == null or b.rally_point.distance_to(rally_point) > 0.6:
			b.set_rally(rally_point)
	# If a rally ping has no active ping anymore, drift back to the default rally on the next tick.

# ---------------------------------------------------------------------------
# Scouting
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Scouting
# ---------------------------------------------------------------------------

func _scout_task_by_unit(unit_id: int) -> Dictionary:
	for task in scout_tasks:
		if int(task.get("unit_id", 0)) == unit_id:
			return task
	return {}

func _scout_task_for_ping(ping_id: int) -> Dictionary:
	if ping_id <= 0:
		return {}
	for task in scout_tasks:
		if int(task.get("ping_id", 0)) == ping_id:
			return task
	return {}

func _scout_task_unit(task: Dictionary) -> Unit:
	if task.is_empty():
		return null
	var unit_id: int = int(task.get("unit_id", 0))
	if unit_id == 0:
		return null
	for u in game.get_team_units(team):
		var unit: Unit = u
		if unit.alive and unit.get_instance_id() == unit_id:
			return unit
	return null

func _is_active_scout(unit: Unit) -> bool:
	if unit == null:
		return false
	if not _scout_task_by_unit(unit.get_instance_id()).is_empty():
		return true
	return _is_harass_unit(unit)

func _harass_units(kind: String) -> Array[Unit]:
	var result: Array[Unit] = []
	for u in _field_units():
		var unit: Unit = u
		if unit.is_worker():
			continue
		if kind == "air":
			if unit.flying or String(unit.unit_type) == "air":
				result.append(unit)
		elif kind == "scout":
			if String(unit.unit_type) == "scout":
				result.append(unit)
	return result

func _is_harass_unit(unit: Unit) -> bool:
	if unit == null or harass_task.is_empty():
		return false
	for id_value in harass_task.get("unit_ids", []):
		if int(id_value) == unit.get_instance_id():
			return true
	return false

func _clear_harass_task() -> void:
	if harass_task.is_empty():
		return
	for id_value in harass_task.get("unit_ids", []):
		var id: int = int(id_value)
		var unit: Unit = instance_from_id(id) as Unit
		_unit_orders.erase(id)
		if unit != null and unit.alive:
			unit.order_hold_at(unit.get_horizontal_position())
	harass_task = {}
	_orders_dirty = true

func _cancel_harass(reason: String) -> void:
	if harass_task.is_empty():
		return
	var ping_id: int = int(harass_task.get("ping_id", 0))
	_clear_harass_task()
	if pings_by_id.has(ping_id):
		var ping: Dictionary = pings_by_id[ping_id]
		if String(ping.get("status", "")) in ["pending", "accepted"]:
			_finish_ping(ping, "canceled", reason)

func _cancel_scout_activity(reason: String) -> void:
	for ping_id in active_scout_pings.duplicate():
		if not pings_by_id.has(int(ping_id)):
			continue
		var ping: Dictionary = pings_by_id[int(ping_id)]
		if String(ping.get("status", "")) in ["pending", "accepted"]:
			_finish_ping(ping, "canceled", reason)
	_release_scout()

func _harass_retreat_destination() -> Vector3:
	var dest: Vector3 = rally_point
	var rally_ping: Dictionary = _accepted_ping("rally")
	if not rally_ping.is_empty():
		dest = rally_ping["pos"]
	if dest == Vector3.ZERO:
		dest = _default_rally_point()
	return _nearest_walkable_position(dest)

func _human_scout_pings() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id in pings_by_id.keys():
		var ping: Dictionary = pings_by_id[id]
		if String(ping.get("type", "")) != "scout" or bool(ping.get("auto", false)):
			continue
		if bool(ping.get("scout_complete", false)):
			continue
		if String(ping.get("status", "")) in ["pending", "accepted"]:
			result.append(ping)
	return result

func _has_unassigned_scout_ping() -> bool:
	for id in active_scout_pings:
		if not pings_by_id.has(int(id)):
			continue
		if String(pings_by_id[int(id)].get("status", "")) != "accepted":
			continue
		if _scout_task_for_ping(int(id)).is_empty():
			return true
	return false

func _send_scout_home(unit: Unit) -> void:
	if unit == null or not unit.alive:
		return
	var home: Vector3 = _nearest_walkable_position(rally_point)
	scout_tasks.append({
		"unit_id": unit.get_instance_id(),
		"kind": "return",
		"pos": home,
		"ping_id": 0,
		"index": -1,
		"arrived": false,
		"dwell": 0.0,
		"started_at": sim_time,
		"threat_since": -1.0,
		"avoiding": false,
		"next_avoid_plan": 0.0,
		"returning": true,
		"auto": false,
	})
	_unit_orders.erase(unit.get_instance_id())
	unit.order_move_to(home, "move", true)

func _release_scout() -> void:
	for task in scout_tasks:
		_unit_orders.erase(int(task.get("unit_id", 0)))
	scout_tasks.clear()
	active_scout_pings.clear()

func _update_scout() -> void:
	# Retire tasks whose unit died; the accepted ping stays alive and is
	# reassigned to the next free unit.
	for i in range(scout_tasks.size() - 1, -1, -1):
		if _scout_task_unit(scout_tasks[i]) == null:
			scout_tasks.remove_at(i)
	var unit_ids: Array[int] = []
	for task in scout_tasks:
		unit_ids.append(int(task.get("unit_id", 0)))
	for unit_id in unit_ids:
		var task: Dictionary = _scout_task_by_unit(unit_id)
		if task.is_empty():
			continue
		var unit: Unit = _scout_task_unit(task)
		if unit == null:
			continue
		if bool(task.get("returning", false)):
			var home: Vector3 = task["pos"]
			if _dist_xz(unit.get_horizontal_position(), home) <= 4.0:
				scout_tasks.erase(task)
				_unit_orders.erase(unit_id)
				_orders_dirty = true
				unit.order_hold_at(unit.get_horizontal_position())
			elif unit.order_mode != "move" or unit.order_dest.distance_to(home) > 4.0:
				unit.order_move_to(home, "move", true)
			continue
		var ping_id: int = int(task.get("ping_id", 0))
		if ping_id > 0:
			if not pings_by_id.has(ping_id) or String(pings_by_id[ping_id].get("status", "")) != "accepted":
				scout_tasks.erase(task)
				_unit_orders.erase(unit_id)
				_orders_dirty = true
				continue
		var target_pos: Vector3 = task["pos"]
		if not bool(task.get("arrived", false)):
			if _dist_xz(unit.get_horizontal_position(), target_pos) <= 3.0:
				task["arrived"] = true
				task["dwell"] = 0.0
				task["avoiding"] = false
				unit.order_hold_at(unit.get_horizontal_position())
			else:
				_update_scout_avoidance(unit, task, target_pos)
		else:
			task["dwell"] = float(task.get("dwell", 0.0)) + KNOWLEDGE_INTERVAL
			if float(task["dwell"]) >= 1.0:
				_complete_scout_task(task)
	# Assign accepted scout orders to free units; up to two squads.
	for ping_id in active_scout_pings.duplicate():
		if not pings_by_id.has(int(ping_id)):
			continue
		var ping: Dictionary = pings_by_id[int(ping_id)]
		if String(ping.get("status", "")) != "accepted":
			continue
		if not _scout_task_for_ping(int(ping_id)).is_empty():
			continue
		if scout_tasks.size() >= 2:
			break
		_assign_scout(ping["pos"], "ping", int(ping_id), -1, bool(ping.get("auto", false)))
	# Automatic scouting uses one squad only and never competes with human
	# scout orders. Its preview ping gives the player a 3 s cancel window.
	if _human_scout_pings().is_empty() and scout_tasks.is_empty() and not _has_open_auto_ping("scout") and _auto_ping_allowed("scout"):
		var target: Dictionary = _choose_scout_target()
		if not target.is_empty() and _pick_scout_unit(target["pos"]) != null:
			_issue_auto_ping("scout", target["pos"])

func _on_harass_ping_accepted(ping: Dictionary) -> void:
	var kind: String = String(ping.get("harass_kind", ""))
	if kind == "":
		kind = "air"
	var units: Array[Unit] = _harass_units(kind)
	if units.is_empty():
		_finish_ping(ping, "canceled", "没有可派出的侦察单位")
		return
	if not harass_task.is_empty():
		var old_id: int = int(harass_task.get("ping_id", 0))
		_clear_harass_task()
		if pings_by_id.has(old_id) and String(pings_by_id[old_id].get("status", "")) in ["pending", "accepted"]:
			_finish_ping(pings_by_id[old_id], "canceled", "被新的骚扰指令替换")
	var ids: Array[int] = []
	var states: Dictionary = {}
	for unit in units:
		var id: int = unit.get_instance_id()
		ids.append(id)
		states[id] = {"threat_since": -1.0, "avoiding": false, "next_avoid_plan": 0.0}
		for i in range(scout_tasks.size() - 1, -1, -1):
			if int(scout_tasks[i].get("unit_id", 0)) == id:
				scout_tasks.remove_at(i)
		squad_ids.erase(id)
		ally_support_ids.erase(id)
		_unit_orders.erase(id)
	harass_task = {
		"ping_id": int(ping["id"]),
		"kind": kind,
		"unit_ids": ids,
		"peak": units.size(),
		"state": "approach",
		"target_pos": ping["pos"],
		"building_id": 0,
		"dwell": 0.0,
		"states": states,
	}
	# If the whole attacking/retreating squad was pulled out for harassment,
	# end that squad so the remaining orders do not keep chasing an empty group.
	if (squad_state == "attacking" or squad_state == "retreating") and _squad_units().is_empty():
		for type in ["attack", "all_in"]:
			var squad_ping: Dictionary = _accepted_ping(type)
			if not squad_ping.is_empty():
				_finish_ping(squad_ping, "canceled", "部队被派去骚扰")
		if squad_state == "retreating":
			var retreat_ping: Dictionary = _accepted_ping("retreat")
			if not retreat_ping.is_empty():
				_finish_ping(retreat_ping, "canceled", "部队被派去骚扰")
		_end_squad()
	_orders_dirty = true

func _update_harass() -> void:
	if harass_task.is_empty() or game_over:
		return
	var ping_id: int = int(harass_task.get("ping_id", 0))
	if not pings_by_id.has(ping_id) or String(pings_by_id[ping_id].get("status", "")) != "accepted":
		_clear_harass_task()
		return
	var alive: Array[Unit] = []
	var alive_ids: Array[int] = []
	var states: Dictionary = harass_task.get("states", {})
	for id_value in harass_task.get("unit_ids", []):
		var id: int = int(id_value)
		var unit: Unit = instance_from_id(id) as Unit
		if unit != null and unit.alive:
			alive.append(unit)
			alive_ids.append(id)
		else:
			states.erase(id)
	harass_task["unit_ids"] = alive_ids
	if alive.is_empty():
		_finish_ping(pings_by_id[ping_id], "canceled", "骚扰小队全灭")
		_clear_harass_task()
		return
	var peak: int = maxi(int(harass_task.get("peak", alive.size())), alive.size())
	harass_task["peak"] = peak
	var state: String = String(harass_task.get("state", "approach"))
	# Strictly more than one third of the dispatched force lost.
	if state == "approach" and alive.size() * 3 < peak * 2:
		state = "retreat"
		harass_task["state"] = state
		_announce("骚扰小队损失超过三分之一，立即撤往集结点！", "warning", "speech")
	if state == "retreat":
		var dest: Vector3 = _harass_retreat_destination()
		var all_home: bool = true
		for unit in alive:
			if _dist_xz(unit.get_horizontal_position(), dest) > HARASS_RETREAT_ARRIVE_RADIUS:
				all_home = false
				break
		if all_home:
			_finish_ping(pings_by_id[ping_id], "completed", "骚扰小队已撤到集结点")
			_clear_harass_task()
			_announce("骚扰小队已撤回集结点。", "neutral", "speech")
			return
		for unit in alive:
			var retreat_state: Dictionary = _harass_unit_state(harass_task, unit.get_instance_id())
			_update_harass_avoidance(unit, retreat_state, dest, 0)
		return
	var building_id: int = int(harass_task.get("building_id", 0))
	var target_building: Building = null
	if building_id != 0:
		target_building = instance_from_id(building_id) as Building
		if target_building == null or not target_building.alive or not _is_enemy_team(target_building.team):
			target_building = null
			harass_task["building_id"] = 0
	if target_building == null:
		target_building = _harass_target_building(harass_task["target_pos"])
		if target_building != null:
			harass_task["building_id"] = target_building.get_instance_id()
	var focus: Vector3 = target_building.get_horizontal_position() if target_building != null else harass_task["target_pos"]
	if target_building == null:
		var all_near: bool = true
		for unit in alive:
			if _dist_xz(unit.get_horizontal_position(), harass_task["target_pos"]) > 6.0:
				all_near = false
				break
		if all_near:
			harass_task["dwell"] = float(harass_task.get("dwell", 0.0)) + KNOWLEDGE_INTERVAL
			if float(harass_task["dwell"]) >= 2.0:
				_finish_ping(pings_by_id[ping_id], "completed", "未发现敌方建筑，骚扰结束")
				_clear_harass_task()
				return
		else:
			harass_task["dwell"] = 0.0
	for unit in alive:
		var unit_state: Dictionary = _harass_unit_state(harass_task, unit.get_instance_id())
		if target_building != null:
			var building_pos: Vector3 = target_building.get_horizontal_position()
			var reach: float = unit.atk_range + target_building.radius + HARASS_ATTACK_MARGIN
			if _dist_xz(unit.get_horizontal_position(), building_pos) <= reach:
				unit_state["avoiding"] = false
				unit_state["threat_since"] = -1.0
				if unit.order_mode != "attack_target" or unit.order_target != target_building:
					unit.order_attack_target(target_building)
			else:
				_update_harass_avoidance(unit, unit_state, building_pos, target_building.get_instance_id())
		else:
			_update_harass_avoidance(unit, unit_state, focus, 0)

func _harass_unit_state(task: Dictionary, unit_id: int) -> Dictionary:
	var states: Dictionary = task.get("states", {})
	if not states.has(unit_id):
		states[unit_id] = {"threat_since": -1.0, "avoiding": false, "next_avoid_plan": 0.0}
		task["states"] = states
	return states[unit_id]

func _harass_target_building(origin: Vector3) -> Building:
	var best: Building = null
	var best_distance: float = INF
	var fallback: Building = null
	var fallback_distance: float = INF
	for key in memory.keys():
		var entry: Dictionary = memory[key]
		if String(entry.get("kind", "")) != "building":
			continue
		if not _is_enemy_team(int(entry.get("team", -1))):
			continue
		var key_text: String = String(entry.get("key", ""))
		if not key_text.begins_with("b"):
			continue
		var building: Building = instance_from_id(int(key_text.substr(1))) as Building
		if building == null or not building.alive or not _is_enemy_team(building.team):
			continue
		var distance: float = _dist_xz(building.global_position, origin)
		if building.building_kind != "tower" or building.constructing:
			if distance < best_distance:
				best_distance = distance
				best = building
		elif distance + 12.0 < fallback_distance:
			fallback_distance = distance + 12.0
			fallback = building
	if best != null:
		return best
	return fallback

func _harass_threats(unit: Unit, target_pos: Vector3, ignore_building_id: int) -> Array[Dictionary]:
	var threats: Array[Dictionary] = []
	var origin: Vector3 = unit.get_horizontal_position()
	var detect_radius: float = float(unit.vision) + GameData.UNIT_VISION_BONUS + 6.0
	for entry in game.units:
		var enemy: Unit = entry as Unit
		if enemy == null or not enemy.alive or not _is_enemy_team(enemy.team):
			continue
		if enemy.is_worker() or String(enemy.unit_type) == "scout":
			continue
		var enemy_pos: Vector3 = enemy.get_horizontal_position()
		if _dist_xz(origin, enemy_pos) > detect_radius + enemy.radius:
			continue
		if _dist_to_segment_xz(enemy_pos, origin, target_pos) > 7.0 + enemy.radius:
			continue
		threats.append({"pos": enemy_pos, "danger": 8.0 + enemy.radius})
	for entry in game.buildings:
		var building: Building = entry as Building
		if building == null or not building.alive or not _is_enemy_team(building.team):
			continue
		if building.get_instance_id() == ignore_building_id:
			continue
		if building.building_kind != "tower" or building.constructing:
			continue
		var tower_pos: Vector3 = building.get_horizontal_position()
		if _dist_xz(origin, tower_pos) > detect_radius + building.radius:
			continue
		if _dist_to_segment_xz(tower_pos, origin, target_pos) > 7.0 + building.radius:
			continue
		threats.append({"pos": tower_pos, "danger": float(building.atk_range) + 2.0})
	# Remembered enemies keep the raid steering clear even after they leave sight.
	for key in memory.keys():
		var mem: Dictionary = memory[key]
		if not _is_enemy_team(int(mem.get("team", -1))):
			continue
		if sim_time - float(mem.get("last_seen", -999.0)) > HARASS_THREAT_MEMORY_TIME:
			continue
		var mem_pos: Vector3 = mem["pos"]
		var mem_radius: float = float(mem.get("radius", 0.5))
		if _dist_to_segment_xz(mem_pos, origin, target_pos) > 8.0 + mem_radius:
			continue
		if bool(mem.get("is_building", false)):
			var mem_key: String = String(mem.get("key", ""))
			if mem_key.begins_with("b") and int(mem_key.substr(1)) == ignore_building_id:
				continue
			if String(mem.get("type", "")) != "tower":
				continue
			threats.append({"pos": mem_pos, "danger": float(GameData.TOWER.get("range", 9.0)) + 2.0})
		else:
			if String(mem.get("type", "")) == "scout":
				continue
			threats.append({"pos": mem_pos, "danger": 8.0 + mem_radius})
	return threats

func _update_harass_avoidance(unit: Unit, state: Dictionary, target_pos: Vector3, ignore_building_id: int) -> void:
	var threats: Array[Dictionary] = _harass_threats(unit, target_pos, ignore_building_id)
	var threat_since: float = float(state.get("threat_since", -1.0))
	var avoiding: bool = bool(state.get("avoiding", false))
	var need_move: bool = unit.order_mode != "scout" or unit.order_dest.distance_to(target_pos) > 3.0
	if threats.is_empty():
		state["threat_since"] = -1.0
		state["avoiding"] = false
		if avoiding or need_move:
			unit.order_move_to(target_pos, "scout", true)
		return
	if threat_since < 0.0:
		threat_since = sim_time
		state["threat_since"] = threat_since
	if sim_time - threat_since < HARASS_AVOID_DELAY:
		if not avoiding and need_move:
			unit.order_move_to(target_pos, "scout", true)
		return
	var next_plan_at: float = float(state.get("next_avoid_plan", 0.0))
	if avoiding and sim_time < next_plan_at and not unit.order_path.is_empty():
		return
	if _order_scout_detour(unit, target_pos, threats):
		state["avoiding"] = true
		state["next_avoid_plan"] = sim_time + HARASS_AVOID_REPLAN_INTERVAL
	else:
		state["avoiding"] = false
		unit.order_move_to(target_pos, "scout", true)

func _update_scout_avoidance(unit: Unit, task: Dictionary, target_pos: Vector3) -> void:
	var threats: Array[Dictionary] = _scout_threats(unit, target_pos)
	var threat_since: float = float(task.get("threat_since", -1.0))
	var avoiding: bool = bool(task.get("avoiding", false))
	if threats.is_empty():
		task["threat_since"] = -1.0
		task["avoiding"] = false
		if avoiding or unit.order_mode != "scout":
			unit.order_move_to(target_pos, "scout", true)
		return
	if threat_since < 0.0:
		threat_since = sim_time
		task["threat_since"] = threat_since
	if sim_time - threat_since < SCOUT_AVOID_DELAY:
		if not avoiding and unit.order_mode != "scout":
			unit.order_move_to(target_pos, "scout", true)
		return
	var next_plan_at: float = float(task.get("next_avoid_plan", 0.0))
	if avoiding and sim_time < next_plan_at and not unit.order_path.is_empty():
		return
	if _order_scout_detour(unit, target_pos, threats):
		task["avoiding"] = true
		task["next_avoid_plan"] = sim_time + SCOUT_AVOID_REPLAN_INTERVAL
	else:
		task["avoiding"] = false
		unit.order_move_to(target_pos, "scout", true)

func _order_scout_detour(unit: Unit, target_pos: Vector3, threats: Array[Dictionary]) -> bool:
	var m: MapData = game.map_data
	var avoid_cells: Dictionary = {}
	for threat in threats:
		var pos: Vector3 = threat["pos"]
		var danger: float = float(threat["danger"])
		var radius_cells: int = int(ceil(danger / MapData.CELL)) + 1
		var center_cell: Vector2i = m.world_to_cell(pos)
		for oz in range(-radius_cells, radius_cells + 1):
			for ox in range(-radius_cells, radius_cells + 1):
				var c: Vector2i = center_cell + Vector2i(ox, oz)
				if not m.in_bounds(c):
					continue
				if _dist_xz(m.cell_to_world(c, false), pos) <= danger:
					var ci: int = m.idx(c)
					avoid_cells[ci] = maxf(float(avoid_cells.get(ci, 0.0)), SCOUT_AVOID_CELL_PENALTY)
	var start: Vector2i = m.world_to_cell(unit.get_horizontal_position())
	var goal: Vector2i = m.world_to_cell(target_pos)
	var path: Array[Vector2i] = m.find_path(start, goal, false, false, avoid_cells)
	if path.is_empty():
		return false
	var points: Array[Vector3] = []
	for i in range(1, path.size()):
		points.append(m.cell_to_world(path[i], false))
	points.append(Vector3(target_pos.x, 0.0, target_pos.z))
	unit.order_move_along(points, "scout", true)
	return true

func _scout_threats(unit: Unit, target_pos: Vector3) -> Array[Dictionary]:
	var threats: Array[Dictionary] = []
	var scout_pos: Vector3 = unit.get_horizontal_position()
	var detect_radius: float = float(unit.vision) + GameData.UNIT_VISION_BONUS + SCOUT_AVOID_DETECTION_BONUS
	for entry in game.units:
		var enemy: Unit = entry as Unit
		if enemy == null or not enemy.alive or enemy.team == team or enemy.is_worker():
			continue
		var enemy_pos: Vector3 = enemy.get_horizontal_position()
		if _dist_xz(scout_pos, enemy_pos) > detect_radius + enemy.radius:
			continue
		if _dist_to_segment_xz(enemy_pos, scout_pos, target_pos) > SCOUT_AVOID_UNIT_MARGIN + enemy.radius:
			continue
		threats.append({"pos": enemy_pos, "danger": 5.0 + enemy.radius})
	for entry in game.buildings:
		var building: Building = entry as Building
		if building == null or not building.alive or building.team == team:
			continue
		if building.building_kind != "tower" or building.constructing:
			continue
		var tower_pos: Vector3 = building.get_horizontal_position()
		if _dist_xz(scout_pos, tower_pos) > detect_radius + building.radius:
			continue
		if _dist_to_segment_xz(tower_pos, scout_pos, target_pos) > SCOUT_AVOID_TOWER_MARGIN + building.radius:
			continue
		threats.append({"pos": tower_pos, "danger": float(building.atk_range) + 2.0})
	return threats

func _dist_to_segment_xz(point: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var ap := Vector2(point.x - a.x, point.z - a.z)
	var len_sq: float = ab.length_squared()
	if len_sq <= 0.0001:
		return ap.length()
	var t: float = clampf(ap.dot(ab) / len_sq, 0.0, 1.0)
	var closest: Vector2 = ab * t
	return (ap - closest).length()

func _assign_scout(pos: Vector3, kind: String, ping_id: int, index: int, auto: bool = false) -> Unit:
	if scout_tasks.size() >= 2:
		return null
	var unit: Unit = _pick_scout_unit(pos)
	if unit == null:
		_scout_retry_at = sim_time + 2.0
		return null
	var task: Dictionary = {
		"unit_id": unit.get_instance_id(),
		"kind": kind,
		"pos": pos,
		"ping_id": ping_id,
		"index": index,
		"arrived": false,
		"dwell": 0.0,
		"started_at": sim_time,
		"threat_since": -1.0,
		"avoiding": false,
		"next_avoid_plan": 0.0,
		"returning": false,
		"auto": auto,
	}
	scout_tasks.append(task)
	_unit_orders.erase(unit.get_instance_id())
	unit.order_move_to(pos, "scout", true)
	return unit

func _pick_scout_unit(pos: Vector3) -> Unit:
	# A unit can be walled in by its own base buildings. The fastest unit is not
	# useful if every path to the target is blocked, so skip unreachable candidates.
	var best: Unit = null
	var best_score: float = -INF
	for u in game.get_team_units(team):
		var unit: Unit = u
		if not unit.alive or unit.is_creep:
			continue
		if _is_active_scout(unit):
			continue
		if squad_state != "idle" and squad_ids.has(unit.get_instance_id()):
			continue
		var score: float = unit.speed
		if unit.unit_type == "scout":
			score += 100.0
		if unit.hp < unit.max_hp * 0.3:
			score -= 20.0
		if score <= best_score:
			continue
		if not _unit_can_reach(unit, pos):
			continue
		best_score = score
		best = unit
	return best

func _complete_scout_task(task: Dictionary) -> void:
	var kind: String = String(task.get("kind", ""))
	var index: int = int(task.get("index", -1))
	var ping_id: int = int(task.get("ping_id", 0))
	var unit: Unit = _scout_task_unit(task)
	if kind == "ping":
		if ping_id > 0 and pings_by_id.has(ping_id) and String(pings_by_id[ping_id].get("status", "")) == "accepted":
			pings_by_id[ping_id]["scout_complete"] = true
			# Finish now so the completed ping no longer counts as an open scout
			# order when we decide whether to launch a follow-up auto preview.
			_finish_ping(pings_by_id[ping_id], "completed", "已完成")
	elif kind == "cluster" and index >= 0:
		scouted_clusters[index] = true
	elif kind == "special" and index >= 0:
		scouted_specials[index] = true
	elif kind == "recon":
		enemy_recon_time = sim_time
	scout_tasks.erase(task)
	if unit == null:
		return
	_unit_orders.erase(unit.get_instance_id())
	# If another accepted scout order is still waiting for a unit, let this now
	# free unit pick it up in the assignment pass below.
	if _has_unassigned_scout_ping():
		return
	if _human_scout_pings().is_empty() and _auto_ping_allowed("scout") and scout_tasks.size() < 2:
		var nearby: Dictionary = _choose_scout_target_near(unit.get_horizontal_position(), SCOUT_CONTINUE_RADIUS)
		if not nearby.is_empty():
			var issued: Dictionary = _issue_auto_ping("scout", nearby["pos"])
			if not issued.is_empty():
				return
	_send_scout_home(unit)

func _choose_scout_target() -> Dictionary:
	return _choose_scout_target_from(game.get_primary_hq_position(team), INF, true)

func _choose_scout_target_near(origin: Vector3, max_distance: float) -> Dictionary:
	return _choose_scout_target_from(origin, max_distance, false)

func _choose_scout_target_from(origin: Vector3, max_distance: float, allow_recon: bool) -> Dictionary:
	var best_pos: Vector3 = Vector3.ZERO
	var best_kind: String = ""
	var best_index: int = -1
	var best_distance: float = INF
	for ci in range(map_data.clusters.size()):
		var scout_cluster: Dictionary = map_data.clusters[ci]
		if int(scout_cluster.get("start_team", -1)) >= 0 or scouted_clusters.has(ci):
			continue
		var center: Vector3 = map_data.cell_to_world(scout_cluster["center"], true)
		var distance: float = _dist_xz(origin, center)
		if distance > max_distance:
			continue
		if distance < best_distance:
			best_distance = distance
			best_pos = center
			best_kind = "cluster"
			best_index = ci
	for si in range(map_data.special_defs.size()):
		if scouted_specials.has(si):
			continue
		var cell: Vector2i = map_data.special_defs[si]["cell"]
		var pos: Vector3 = map_data.cell_to_world(cell, true)
		var distance: float = _dist_xz(origin, pos)
		if distance > max_distance:
			continue
		if distance < best_distance:
			best_distance = distance
			best_pos = pos
			best_kind = "special"
			best_index = si
	if best_kind != "":
		return {"kind": best_kind, "pos": best_pos, "index": best_index}
	if allow_recon and sim_time - enemy_recon_time >= RECON_INTERVAL:
		var own_base: Vector3 = game.get_primary_hq_position(team)
		var enemy_base: Vector3 = _known_enemy_base()
		var direction: Vector3 = own_base - enemy_base
		direction.y = 0.0
		if direction.length() < 1.0:
			direction = Vector3(0.0, 0.0, 1.0)
		direction = direction.normalized()
		return {"kind": "recon", "pos": _nearest_walkable_position(enemy_base + direction * RECON_STANDOFF), "index": -1}
	return {}

# ---------------------------------------------------------------------------
# Pings
# ---------------------------------------------------------------------------

func receive_ping(type: String, pos: Vector3, automatic: bool = false) -> Dictionary:
	if game_over:
		return {"ok": false, "reason": "战斗已经结束"}
	if not GameData.PINGS.has(type):
		return {"ok": false, "reason": "未知指令"}
	var is_preview: bool = automatic and _is_auto_preview_type(type)
	if is_preview and not _auto_ping_allowed(type):
		return {"ok": false, "reason": "同类自动计划尚未结束"}
	if not automatic:
		_cancel_pending_auto_pings(type)
	var id: int = next_ping_id
	next_ping_id += 1
	var think_delay: float = AUTO_PING_DELAY if is_preview else PING_THINK_TIME
	var ping: Dictionary = {
		"id": id,
		"type": type,
		"pos": pos,
		"status": "pending",
		"time": sim_time,
		"think_at": sim_time + think_delay,
		"accepted_at": -1.0,
		"completed_at": -1.0,
		"reason": "",
		"stable": 0.0,
		"marker": true,
		"marker_remove_at": -1.0,
		"marker_visible": true,
		"team": team,
		"barracks_type": "",
		"cluster_index": -1,
		"building_id": 0,
		"scout_complete": false,
		"harass_kind": "",
		"tower_built": false,
		"auto": automatic,
	}
	if type == "production":
		# Stores a production group id; the key keeps its historical name.
		ping["barracks_type"] = _first_missing_barracks_group()
	ping["marker_visible"] = game.visual_enabled and _is_friendly_commander()
	if _is_friendly_commander():
		var pending_color: Color = GameData.AI_PING_COLOR if is_preview else GameData.PING_PENDING_COLOR
		game.spawn_ping_marker(id, pos, pending_color, true, type)
	pings_by_id[id] = ping
	if automatic:
		game.add_log("AI 自动下令：%s" % GameData.ping_label(type))
	else:
		game.add_log("收到指令：%s" % GameData.ping_label(type))
	# Keep the new ping in history; the caller decides when to act on it.
	_trim_ping_history()
	return {"ok": true, "id": id}

func cancel_ping(id: int) -> void:
	if not pings_by_id.has(id):
		return
	var ping: Dictionary = pings_by_id[id]
	if String(ping.get("status", "")) in ["completed", "canceled", "rejected"]:
		return
	var was_active: bool = String(ping.get("status", "")) == "accepted"
	var canceled_type: String = String(ping["type"])
	_finish_ping(ping, "canceled", "已取消")
	game.add_log("指令已取消：%s" % GameData.ping_label(canceled_type))
	# Canceling an attack order is the player's retreat command: fall back to the
	# current rally point (or the default rally point when none is set).
	if was_active and canceled_type in ["attack", "all_in"]:
		if _accepted_ping("attack").is_empty() and _accepted_ping("all_in").is_empty():
			_retreat_to_rally()

func _force_sufficient_for_attack() -> bool:
	var units: Array[Unit] = _field_units()
	if units.size() < _attack_min():
		return false
	if _enemy_intel_ready():
		return army_power >= maxf(enemy_power_estimate, 1.0) * _attack_ratio()
	return units.size() >= _doom_push_army()

func _retreat_to_rally() -> void:
	if game_over:
		return
	if not _accepted_ping("retreat").is_empty() or squad_state == "retreating":
		return
	var dest: Vector3 = rally_point
	var rally_ping: Dictionary = _accepted_ping("rally")
	if not rally_ping.is_empty():
		dest = rally_ping["pos"]
	if dest == Vector3.ZERO:
		dest = _default_rally_point()
	dest = _nearest_walkable_position(dest)
	var units: Array[Unit] = _field_units()
	if units.is_empty():
		return
	var result: Dictionary = receive_ping("retreat", dest, true)
	if not bool(result.get("ok", false)):
		return
	var ping: Dictionary = pings_by_id.get(int(result.get("id", 0)), {})
	if ping.is_empty():
		return
	# This is the commander's own decision, so it does not wait for player input.
	_decide_ping(ping)

func _first_missing_barracks_group() -> String:
	var total: int = _own_barracks_total()
	var desired: int = _desired_barracks_count()
	if total < desired:
		for group_id in BARRACK_BUILD_ORDER:
			if _barracks_group_count(group_id) == 0:
				return group_id
	for group_id in BARRACK_BUILD_ORDER:
		if _barracks_group_count(group_id) == 0:
			return group_id
	# All groups exist: duplicate the least numerous group.
	var best: String = "infantry"
	var best_count: int = 999999
	for group_id in BARRACK_BUILD_ORDER:
		var count: int = _barracks_group_count(group_id)
		if count < best_count:
			best_count = count
			best = group_id
	return best

func _trim_ping_history() -> void:
	if pings_by_id.size() <= PING_HISTORY_MAX:
		return
	var ids: Array = pings_by_id.keys()
	ids.sort()
	for id in ids:
		if pings_by_id.size() <= PING_HISTORY_MAX:
			break
		var ping: Dictionary = pings_by_id[id]
		if String(ping.get("status", "")) in ["pending", "accepted"]:
			continue
		pings_by_id.erase(id)

func _accepted_ping(type: String) -> Dictionary:
	if type == "scout":
		for id in active_scout_pings:
			if pings_by_id.has(int(id)):
				return pings_by_id[int(id)]
		return {}
	if active_pings.has(type):
		var id: int = int(active_pings[type])
		if pings_by_id.has(id):
			return pings_by_id[id]
	return {}

func _accepted_manual_ping(type: String) -> Dictionary:
	var ping: Dictionary = _accepted_ping(type)
	if not ping.is_empty() and bool(ping.get("auto", false)):
		return {}
	return ping

func _is_auto_preview_type(type: String) -> bool:
	return type in ["scout", "attack", "expand"]

func _find_open_ping_of_type(type: String) -> Dictionary:
	for id in pings_by_id.keys():
		var ping: Dictionary = pings_by_id[id]
		if String(ping.get("type", "")) != type:
			continue
		if String(ping.get("status", "")) in ["pending", "accepted"]:
			return ping
	return {}

func _has_open_auto_ping(type: String) -> bool:
	for id in pings_by_id.keys():
		var ping: Dictionary = pings_by_id[id]
		if String(ping.get("type", "")) != type:
			continue
		if bool(ping.get("auto", false)) and String(ping.get("status", "")) in ["pending", "accepted"]:
			return true
	return false

func _auto_ping_allowed(type: String) -> bool:
	if sim_time < float(_auto_ping_cancel_until.get(type, -1.0)):
		return false
	if type == "scout" and sim_time < _auto_scout_ready_at:
		return false
	return _find_open_ping_of_type(type).is_empty()

func _issue_auto_ping(type: String, pos: Vector3) -> Dictionary:
	if not _is_auto_preview_type(type):
		return {}
	if not _auto_ping_allowed(type):
		return {}
	var issued: Dictionary = receive_ping(type, pos, true)
	if type == "scout" and bool(issued.get("ok", false)):
		_auto_scout_ready_at = sim_time + AUTO_SCOUT_INTERVAL
	return issued

func _cancel_pending_auto_pings(type: String) -> void:
	for id in pings_by_id.keys():
		var ping: Dictionary = pings_by_id[id]
		if String(ping.get("type", "")) != type or not bool(ping.get("auto", false)):
			continue
		if String(ping.get("status", "")) == "pending":
			_finish_ping(ping, "canceled", "玩家接管")
		elif type == "scout" and String(ping.get("status", "")) == "accepted":
			# A human scout order takes over the single automatic scout slot.
			_finish_ping(ping, "canceled", "玩家接管")

func _update_pings() -> void:
	# Validate pending pings after a short thinking delay.
	var ids: Array = active_pings.values()
	ids.append_array(active_scout_pings)
	for id in ids:
		if not pings_by_id.has(int(id)):
			continue
		var ping: Dictionary = pings_by_id[int(id)]
		if _ping_complete(ping):
			_finish_ping(ping, "completed", "已完成")
	for id in pings_by_id.keys():
		var ping: Dictionary = pings_by_id[id]
		var status: String = String(ping.get("status", ""))
		if status == "pending" and sim_time >= float(ping.get("think_at", 0.0)):
			_decide_ping(ping)
		elif status == "rejected" and bool(ping.get("marker", false)) and sim_time >= float(ping.get("marker_remove_at", 0.0)):
			_remove_ping_marker(ping)

func _decide_ping(ping: Dictionary) -> void:
	var type: String = String(ping["type"])
	var is_auto: bool = bool(ping.get("auto", false))
	var is_auto_preview: bool = is_auto and _is_auto_preview_type(type)
	var verdict: Dictionary = _validate_ping(ping)
	if not bool(verdict.get("ok", false)):
		if is_auto_preview:
			# Automatic plans fail silently; only player-issued orders are rejected
			# with the player-facing reason and tone.
			_finish_ping(ping, "canceled", "自动计划失效")
			return
		ping["status"] = "rejected"
		ping["reason"] = String(verdict.get("reason", "做不到"))
		ping["rejected_at"] = sim_time
		ping["marker_remove_at"] = sim_time + REJECT_MARKER_TIME
		game.set_ping_color(int(ping["id"]), GameData.PING_REJECTED_COLOR)
		game.add_log("拒绝指令：%s（%s）" % [GameData.ping_label(type), String(ping["reason"])])
		_announce("不行，这个指令现在执行不了。", "annoyed", "speech")
		return
	if type == "scout":
		active_scout_pings.append(int(ping["id"]))
	else:
		if active_pings.has(type):
			var old_id: int = int(active_pings[type])
			if old_id != int(ping["id"]) and pings_by_id.has(old_id):
				_finish_ping(pings_by_id[old_id], "replaced", "被新指令替换")
		active_pings[type] = int(ping["id"])
	ping["status"] = "accepted"
	ping["accepted_at"] = sim_time
	ping["reason"] = ""
	if type == "production":
		production_priority_until = maxf(production_priority_until, sim_time + PRODUCTION_PRIORITY_TIME)
	for key in verdict.keys():
		if key != "ok":
			ping[key] = verdict[key]
	if is_auto_preview:
		game.set_ping_color(int(ping["id"]), GameData.AI_PING_COLOR)
	else:
		game.set_ping_color(int(ping["id"]), GameData.PING_ACCEPTED_COLOR)
	if is_auto:
		game.add_log("AI 自动执行：%s" % GameData.ping_label(type))
	else:
		game.add_log("接受指令：%s" % GameData.ping_label(type))
	if type == "scout":
		# A scout order is valid even without an available unit. It stays accepted
		# and waits for the first suitable unit instead of being rejected.
		pass
	# Apply any formation state changes before the accept line is announced.
	if type == "attack" or type == "all_in":
		_on_attack_ping_accepted(ping)
	elif type == "retreat":
		_on_retreat_ping_accepted(ping)
	elif type == "all_defend":
		_on_all_defend_ping_accepted(ping)
	elif type == "harass":
		_on_harass_ping_accepted(ping)
	if is_auto_preview and String(ping.get("status", "")) != "accepted":
		return
	if not is_auto_preview:
		_announce_accept(ping)
	# Re-evaluate strategy promptly (within ~0.3 s) after a ping is accepted.
	_strategy_timer = maxf(_strategy_timer, STRATEGY_INTERVAL - 0.3)
	_orders_timer = minf(_orders_timer, 0.2)

func _validate_ping(ping: Dictionary) -> Dictionary:
	var type: String = String(ping["type"])
	var pos: Vector3 = ping["pos"]
	match type:
		"production":
			var bt: String = GameData.barracks_group_for_value(String(ping.get("barracks_type", "")))
			if bt == "":
				return {"ok": false, "reason": "没有可补的兵营类型"}
			if _active_barracks_group_count(bt) >= MAX_BARRACKS:
				return {"ok": false, "reason": "这种兵营已经够多了"}
			var site: Vector2i = _find_production_site(pos)
			if site.x < 0:
				return {"ok": false, "reason": "这里不在基地建造范围内，没法加建兵营"}
			return {"ok": true, "site_x": site.x, "site_y": site.y, "barracks_type": bt}
		"expand":
			# The human commander can see the whole battlefield, so an expand ping
			# may point at a resource cluster even before the AI has scouted it.
			# A scouted cluster still wins over the static map data.
			var known_ci: int = _nearest_known_cluster(pos)
			var known_here: bool = known_ci >= 0 and _dist_xz(known_clusters[known_ci]["center"], pos) <= EXPAND_CLUSTER_RADIUS
			var ci: int = known_ci if known_here else _nearest_cluster_any(pos)
			if ci < 0:
				return {"ok": false, "reason": "这附近没有资源点"}
			var center: Vector3 = known_clusters[ci]["center"] if known_here else map_data.cell_to_world(map_data.clusters[ci]["center"], true)
			if _dist_xz(center, pos) > EXPAND_CLUSTER_RADIUS:
				return {"ok": false, "reason": "离资源点太远，总部吸不到资源"}
			var owner_value: int = _cluster_actual_owner(ci)
			if _own_hq_near(center, 24.0):
				return {"ok": false, "reason": "那里已经是我们的地盘了"}
			if owner_value >= 0 and _team_has_hq_near(owner_value, center, 24.0):
				if GameData.teams_allied(owner_value, team):
					return {"ok": false, "reason": "友军总部还在附近，那里已由盟友经营"}
				return {"ok": false, "reason": "那里还在敌方控制下，先打下来再说"}
			if _find_expansion_site(ci).x < 0:
				return {"ok": false, "reason": "那里没有能放下总部的空地"}
			var vacuum: String = _expansion_vacuum_reason()
			if vacuum != "":
				return {"ok": false, "reason": vacuum}
			return {"ok": true, "cluster_index": ci}
		"defend":
			var half_range: float = _tower_spacing_radius()
			if _has_tower_near(pos, half_range):
				return {"ok": false, "reason": "附近已有防御塔，命令被取消"}
			var tower_site: Vector2i = _find_tower_site(pos, half_range)
			if tower_site.x < 0:
				if _own_hq_near(pos, GameData.BASE_BUILD_RADIUS):
					return {"ok": false, "reason": "附近已有防御塔，命令被取消"}
				return {"ok": false, "reason": "这里不在总部建造范围内，没法补防御塔"}
			return {"ok": true, "site_x": tower_site.x, "site_y": tower_site.y}
		"all_defend":
			if not _can_reach(pos):
				return {"ok": false, "reason": "太远了，部队到不了那里"}
			var all_units: Array[Unit] = []
			for u in _field_units():
				var guard: Unit = u
				if not guard.is_worker() and not _is_active_scout(guard):
					all_units.append(guard)
			if all_units.is_empty():
				return {"ok": false, "reason": "还没有可以调动的部队"}
			var all_half_range: float = _tower_spacing_radius()
			var all_site: Vector2i = Vector2i(-1, -1)
			var all_tower_done: bool = true
			if not _has_tower_near(pos, all_half_range):
				all_site = _find_tower_site(pos, all_half_range)
				if all_site.x < 0 and not _own_hq_near(pos, GameData.BASE_BUILD_RADIUS):
					return {"ok": false, "reason": "这里不在总部建造范围内，没法补防御塔"}
				all_tower_done = all_site.x < 0
				if not all_tower_done:
					return {"ok": true, "site_x": all_site.x, "site_y": all_site.y, "tower_built": false}
			return {"ok": true, "tower_built": all_tower_done}
		"harass":
			if not _can_reach(pos):
				return {"ok": false, "reason": "太远了，部队到不了那里"}
			var air_units: Array[Unit] = _harass_units("air")
			var scout_units: Array[Unit] = _harass_units("scout")
			if air_units.is_empty() and scout_units.is_empty():
				return {"ok": false, "reason": "还没有可派出的飞行或侦察单位"}
			var kinds: Array[String] = []
			if not air_units.is_empty():
				kinds.append("air")
			if not scout_units.is_empty():
				kinds.append("scout")
			var kind: String = String(ping.get("harass_kind", ""))
			if kind == "" or not kinds.has(kind):
				kind = kinds[_speech_rng.randi_range(0, kinds.size() - 1)]
			return {"ok": true, "harass_kind": kind}
		"attack", "all_in":
			# Automatic attack previews are only valid when the staging army can
			# actually launch the push. Human attack orders stay permissive.
			if bool(ping.get("auto", false)) and type == "attack":
				if _staging_units().size() < _attack_min():
					return {"ok": false, "reason": "集结点兵力不足，取消自动进攻"}
			# Be permissive: any available field unit (or the current attack squad)
			# can act on the order. Only reject when there is literally nobody to
			# send or nobody can path to the target.
			var candidates: Array[Unit] = []
			if squad_state == "attacking":
				candidates = _squad_units()
			if candidates.is_empty():
				for u in _field_units():
					var unit: Unit = u
					if not _is_active_scout(unit):
						candidates.append(unit)
			if candidates.is_empty():
				return {"ok": false, "reason": "还没有可以派出的部队"}
			var any_can_reach: bool = false
			for unit in candidates:
				if _unit_can_reach(unit, pos):
					any_can_reach = true
					break
			if not any_can_reach:
				return {"ok": false, "reason": "太远了，部队到不了那里"}
			return {"ok": true}
		"rally":
			if not _can_reach(pos):
				return {"ok": false, "reason": "太远了，部队到不了那里"}
			return {"ok": true}
		"scout":
			if not _can_reach(pos):
				return {"ok": false, "reason": "太远了，部队到不了那里"}
			# Wait for a suitable unit instead of rejecting the order. Only cap the
			# number of simultaneous scout squads (pending + accepted orders).
			var open_scouts: int = 0
			for other_id in pings_by_id.keys():
				if int(other_id) == int(ping.get("id", 0)):
					continue
				var other: Dictionary = pings_by_id[other_id]
				if String(other.get("type", "")) != "scout" or bool(other.get("scout_complete", false)):
					continue
				if String(other.get("status", "")) in ["pending", "accepted"]:
					open_scouts += 1
			if open_scouts >= 2:
				return {"ok": false, "reason": "最多只能同时派出两支侦察小队"}
			return {"ok": true}
		"retreat":
			if not _can_reach(pos):
				return {"ok": false, "reason": "太远了，部队到不了那里"}
			if _retreat_group().is_empty():
				return {"ok": false, "reason": "没有可撤退的部队"}
			return {"ok": true}
	return {"ok": false, "reason": "未知指令"}

func _nearest_cluster_any(pos: Vector3) -> int:
	var best: int = -1
	var best_distance: float = INF
	for ci in range(map_data.clusters.size()):
		var cluster: Dictionary = map_data.clusters[ci]
		var center: Vector3 = map_data.cell_to_world(cluster["center"], true)
		var distance: float = _dist_xz(center, pos)
		if distance < best_distance:
			best_distance = distance
			best = ci
	return best

func _nearest_known_cluster(pos: Vector3) -> int:
	var best: int = -1
	var best_distance: float = INF
	for ci in known_clusters.keys():
		var cluster: Dictionary = known_clusters[ci]
		var distance: float = _dist_xz(cluster["center"], pos)
		if distance < best_distance:
			best_distance = distance
			best = int(ci)
	return best

func _can_reach(pos: Vector3) -> bool:
	var start_cell: Vector2i = map_data.nearest_walkable(map_data.world_to_cell(game.get_primary_hq_position(team)), true)
	var goal_cell: Vector2i = map_data.nearest_walkable(map_data.world_to_cell(pos), true)
	if start_cell.x < 0 or goal_cell.x < 0:
		return false
	return not map_data.find_path(start_cell, goal_cell).is_empty()

func _unit_can_reach(unit: Unit, pos: Vector3) -> bool:
	var start_cell: Vector2i = map_data.world_to_cell(unit.get_horizontal_position())
	var goal_cell: Vector2i = map_data.world_to_cell(pos)
	return not map_data.find_path(start_cell, goal_cell).is_empty()

func _ping_complete(ping: Dictionary) -> bool:
	var type: String = String(ping["type"])
	var pos: Vector3 = ping["pos"]
	# Let pending/just accepted pings settle; they only complete after acceptance.
	if String(ping.get("status", "")) != "accepted":
		return false
	match type:
		"production":
			var building_id: int = int(ping.get("building_id", 0))
			if building_id != 0:
				for b in game.get_team_buildings(team):
					var building: Building = b
					if building.get_instance_id() == building_id:
						return building.alive and not building.constructing
			return false
		"expand":
			var ci: int = int(ping.get("cluster_index", -1))
			if ci >= 0 and known_clusters.has(ci):
				var cluster: Dictionary = known_clusters[ci]
				var center: Vector3 = cluster["center"]
				return int(cluster.get("owner", -1)) == team or _own_hq_near(center, 24.0)
			return false
		"scout":
			return bool(ping.get("scout_complete", false))
		"attack", "all_in":
			var attacking: Array[Unit] = _squad_units()
			if squad_state != "attacking" or attacking.is_empty():
				return false
			var attack_all_near: bool = true
			for unit in attacking:
				if _dist_xz(unit.get_horizontal_position(), pos) > ATTACK_ARRIVE_RADIUS:
					attack_all_near = false
					break
			if attack_all_near and _enemies_near(pos, ATTACK_ARRIVE_RADIUS + 6.0) == 0:
				ping["stable"] = float(ping.get("stable", 0.0)) + KNOWLEDGE_INTERVAL
				return float(ping["stable"]) >= 2.0
			ping["stable"] = 0.0
			return false
		"retreat":
			var retreating: Array[Unit] = _squad_units()
			if squad_state != "retreating" or retreating.is_empty():
				return false
			var retreat_all_near: bool = true
			for unit in retreating:
				if _dist_xz(unit.get_horizontal_position(), pos) > RETREAT_ARRIVE_RADIUS:
					retreat_all_near = false
					break
			if retreat_all_near:
				ping["stable"] = float(ping.get("stable", 0.0)) + KNOWLEDGE_INTERVAL
				return float(ping["stable"]) >= 2.0
			ping["stable"] = 0.0
			return false
		"defend":
			# A defend ping completes as soon as its requested tower has been placed.
			return bool(ping.get("tower_built", false))
		"all_defend", "harass":
			# all_defend stays active until canceled/replaced; harass manages its
			# own retreat and completion from _update_harass().
			return false
		"rally":
			# Rally is a persistent strategic directive; it stays active until the
			# player cancels it or replaces it with another rally ping.
			return false
	return false

func _finish_ping(ping: Dictionary, status: String, reason: String) -> void:
	ping["status"] = status
	ping["reason"] = reason
	if status == "completed":
		ping["completed_at"] = sim_time
	var type: String = String(ping["type"])
	if bool(ping.get("auto", false)) and status == "canceled" and reason != "玩家接管":
		# A canceled automatic plan should not be immediately re-issued on the
		# next strategy tick. The human's cancellation must have an effect.
		_auto_ping_cancel_until[type] = sim_time + AUTO_PING_COOLDOWN
	var was_active: bool = false
	if type == "scout":
		was_active = active_scout_pings.has(int(ping["id"]))
		if was_active:
			active_scout_pings.erase(int(ping["id"]))
	else:
		was_active = active_pings.has(type) and int(active_pings[type]) == int(ping["id"])
		if was_active:
			active_pings.erase(type)
	if type == "production" and was_active:
		# A finished/canceled production order must not keep the extra-capacity
		# priority window alive; otherwise the AI keeps building barracks forever.
		production_priority_until = 0.0
	if type == "harass" and not harass_task.is_empty() and int(harass_task.get("ping_id", 0)) == int(ping["id"]):
		_clear_harass_task()
	_remove_ping_marker(ping)
	if not was_active:
		return
	if type == "all_in":
		squad_all_in = false
	if type == "attack" or type == "all_in":
		if status in ["canceled", "completed"] and squad_state == "attacking":
			if _accepted_ping("attack").is_empty() and _accepted_ping("all_in").is_empty():
				_end_squad()
	elif type == "retreat":
		if status in ["completed", "canceled"] and squad_state == "retreating":
			_end_squad()
		if status == "completed":
			_attack_cooldown_until = maxf(_attack_cooldown_until, sim_time + ATTACK_RETRY_COOLDOWN)

func _remove_ping_marker(ping: Dictionary) -> void:
	if bool(ping.get("marker", false)):
		game.remove_ping_marker(int(ping["id"]))
		ping["marker"] = false

# ---------------------------------------------------------------------------
# Posture
# ---------------------------------------------------------------------------

func _choose_goal() -> void:
	var goal: Dictionary = {}
	var own_base: Vector3 = game.get_primary_hq_position(team)
	var rally_ping: Dictionary = _accepted_ping("rally")
	var retreat_ping: Dictionary = _accepted_ping("retreat")
	var all_defend_ping: Dictionary = _accepted_ping("all_defend")
	var attack_ping: Dictionary = _accepted_manual_ping("attack")
	var all_in_ping: Dictionary = _accepted_manual_ping("all_in")
	var manual_attack: Dictionary = attack_ping if not attack_ping.is_empty() else all_in_ping
	var squad_units: Array[Unit] = _squad_units()

	if not retreat_ping.is_empty():
		goal = _make_goal("retreat", retreat_ping["pos"], "ping", "按指令撤退", int(retreat_ping["id"]))
	elif not all_defend_ping.is_empty():
		goal = _make_goal("all_defend", all_defend_ping["pos"], "ping", "全员前往防御", int(all_defend_ping["id"]))
	elif base_threat:
		if squad_state == "attacking" and not squad_units.is_empty():
			# A committed squad — automatic or player-ordered — keeps pushing.
			# Newly produced units and all non-squad troops defend the base; the
			# enemy can only stop the push by destroying every allied HQ before
			# the squad finishes the enemy HQ. This avoids endless wave recalls.
			goal = _make_goal("split_defend", threat_pos, "auto", "基地遇袭，主力继续进攻，余部回防")
		elif not rally_ping.is_empty():
			# A live rally order must not make the reserves throw the base away.
			# Only an actual base attack overrides it and pulls them to defend.
			goal = _make_goal("defend", threat_pos, "auto", "基地遇袭，优先回防")
		else:
			goal = _auto_base_goal(own_base)
	elif not manual_attack.is_empty():
		var attack_label: String = "全员进攻" if not all_in_ping.is_empty() else "按指令进攻"
		var attack_id: int = int(all_in_ping["id"]) if not all_in_ping.is_empty() else int(attack_ping["id"])
		goal = _make_goal("attack", squad_target, "ping", attack_label, attack_id)
	else:
		goal = _normal_goal(own_base)
	_apply_goal(goal)

func _auto_base_goal(own_base: Vector3) -> Dictionary:
	var units: Array[Unit] = _field_units()
	var centroid: Vector3 = _army_centroid(units)
	var enemy_base: Vector3 = _known_enemy_base()
	var to_threat: float = _path_distance(centroid, threat_pos)
	var to_enemy: float = _path_distance(centroid, enemy_base)
	if units.size() > 0 and to_enemy + 8.0 < to_threat:
		return _make_goal("base_trade", enemy_base, "auto", "基地遇袭，主力换家")
	# If the main force is near the enemy base and the base is attacked, trade bases.
	if units.size() > 0 and _dist_xz(centroid, enemy_base) < _dist_xz(centroid, own_base):
		return _make_goal("base_trade", enemy_base, "auto", "基地遇袭，主力换家")
	return _make_goal("defend", threat_pos, "auto", "回防基地")

func _normal_goal(own_base: Vector3) -> Dictionary:
	var units: Array[Unit] = _field_units()
	var squad_units: Array[Unit] = _squad_units()
	var staging: Array[Unit] = _staging_units()
	var rally_active: bool = not _accepted_ping("rally").is_empty()
	if squad_state == "attacking" and not squad_manual and not squad_units.is_empty():
		var enemy_est: float = maxf(enemy_power_estimate, 1.0)
		if _enemy_intel_ready() and army_power < enemy_est * _retreat_ratio():
			_cancel_auto_squad("敌众我寡")
			_attack_cooldown_until = sim_time + ATTACK_RETRY_COOLDOWN
			_last_attack_retreat_time = sim_time
			return _make_goal("retreat", _retreat_point(units), "auto", "敌众我寡，全军撤退")
		# Keep an auto squad on the offensive through a wave spawn. Reserves and
		# towers cover the base; base_threat later decides between split defense
		# and recalling the squad. Canceling on every wave turned the AI into a
		# purely reactive defender that could never finish the enemy HQ.
		return _make_goal("attack", squad_target, "auto", "主动进攻敌方总部")
	# A standing rally order keeps the reserves at the rally point instead of
	# chasing special points or pre-wave timers. The AI may still launch an
	# automatic attack from the gathered troops; only an actual base attack
	# overrides the rally destination (handled by base_threat in _choose_goal).
	if rally_active:
		if auto_attack_enabled and sim_time >= _attack_cooldown_until and staging.size() >= _attack_min():
			var rally_enemy_est: float = maxf(enemy_power_estimate, 1.0)
			var rally_intel_ready: bool = _enemy_intel_ready()
			var rally_blind_push: bool = not rally_intel_ready and planned_army >= _doom_push_army()
			if (rally_intel_ready or rally_blind_push) and army_power >= rally_enemy_est * _attack_ratio():
				if _auto_ping_allowed("attack"):
					_issue_auto_ping("attack", _known_enemy_base())
		return _make_goal("gather", rally_point, "auto", "长期集结待命")
	# A freshly launched wave is coming to us. Stay behind the towers instead of
	# marching out to meet it in the open; the tower advantage is worth more than
	# the extra few seconds of travel.
	if sim_time < wave_defend_until:
		return _make_goal("gather", _retreat_point(units), "auto", "敌军来袭，依托防御塔防守")
	# Right before a wave, do not march out with a small army. A full doom push may
	# ignore the timer and race the next wave to the enemy headquarters.
	if (game.next_wave_time - sim_time) < 25.0 and units.size() < _doom_push_army():
		return _make_goal("gather", _retreat_point(units), "auto", "敌军来袭，依托防御塔防守")
	if _has_open_auto_ping("attack") and squad_state != "attacking":
		# An automatic attack order is waiting for its 3-second cancellation
		# window. Keep the staging army ready instead of marching it elsewhere.
		return _make_goal("gather", rally_point, "auto", "整军备战")
	var intel_ready: bool = _enemy_intel_ready()
	# A full army may commit even without fresh intel. Otherwise a stale scout
	# sighting can freeze the game at the unit cap while waves only grow stronger.
	var blind_push: bool = not intel_ready and planned_army >= _doom_push_army()
	if auto_attack_enabled and sim_time >= _attack_cooldown_until and staging.size() >= _attack_min() and (intel_ready or blind_push):
		var enemy_est: float = maxf(enemy_power_estimate, 1.0)
		if army_power >= enemy_est * _attack_ratio():
			if _auto_ping_allowed("attack"):
				_issue_auto_ping("attack", _known_enemy_base())
				return _make_goal("gather", rally_point, "auto", "整军备战")
	# Capture a neutral special point when we have a small army and no better target.
	var special_index: int = _special_goal_index()
	if special_index >= 0:
		var special_pos: Vector3 = game.special_points[special_index].global_position
		return _make_goal("capture_special", special_pos, "auto", "夺取特殊点")
	return _make_goal("gather", rally_point, "auto", "集结待命")

func _special_goal_index() -> int:
	if special_target_index >= 0:
		if not known_specials.has(special_target_index):
			special_target_index = -1
		else:
			var known: Dictionary = known_specials[special_target_index]
			if int(known.get("owner", -1)) == team:
				special_target_index = -1
			elif sim_time - special_target_since > 60.0:
				_special_cooldown_until = sim_time + 30.0
				special_target_index = -1
			else:
				return special_target_index
	if sim_time < _special_cooldown_until:
		return -1
	if planned_army < 4:
		return -1
	var best: int = -1
	var best_distance: float = INF
	var own_base: Vector3 = game.get_primary_hq_position(team)
	for si in known_specials.keys():
		var index: int = int(si)
		var known: Dictionary = known_specials[index]
		var special_owner: int = int(known.get("owner", -1))
		if _is_enemy_team(special_owner) or GameData.teams_allied(special_owner, team):
			continue
		var position: Vector3 = known["pos"]
		var distance: float = _dist_xz(own_base, position)
		if distance < best_distance:
			best_distance = distance
			best = index
	if best >= 0:
		special_target_index = best
		special_target_since = sim_time
	return best

func _retreat_point(units: Array[Unit]) -> Vector3:
	var centroid: Vector3 = _army_centroid(units)
	var best: Vector3 = Vector3.ZERO
	var best_distance: float = INF
	for b in game.get_team_buildings(team):
		var building: Building = b
		if not building.alive or building.building_kind != "tower" or building.constructing:
			continue
		var distance: float = _dist_xz(centroid, building.global_position)
		if distance < best_distance:
			best_distance = distance
			best = _nearest_walkable_position(building.global_position)
	if best != Vector3.ZERO:
		return best
	var fallback: Vector3 = rally_point
	for b in _own_barracks():
		if b.alive and b.rally_point != null:
			fallback = b.rally_point
			break
	if fallback == Vector3.ZERO:
		fallback = game.get_primary_hq_position(team)
	return _nearest_walkable_position(fallback)

func _make_goal(mode: String, pos: Vector3, source: String, label: String, ping_id: int = 0) -> Dictionary:
	return {"mode": mode, "pos": pos, "source": source, "label": label, "ping_id": ping_id}

func _goal_key(goal: Dictionary) -> String:
	var pos: Vector3 = goal["pos"]
	return "%s:%s:%d:%d:%d" % [String(goal["mode"]), String(goal["source"]), int(goal.get("ping_id", 0)), int(round(pos.x * 2.0)), int(round(pos.z * 2.0))]

func _apply_goal(goal: Dictionary) -> void:
	var key: String = _goal_key(goal)
	if key == current_goal_key:
		return
	var old_mode: String = String(current_goal.get("mode", ""))
	current_goal = goal
	current_goal_key = key
	_orders_dirty = true
	_announce_goal(goal, old_mode)

func _announce_goal(goal: Dictionary, old_mode: String) -> void:
	var mode: String = String(goal.get("mode", ""))
	var source: String = String(goal.get("source", "auto"))
	if mode == old_mode:
		return
	if source == "ping":
		return
	match mode:
		"attack":
			_announce("侦察确认敌方兵力不足，编队主动进攻！", "confident", "speech")
		"base_trade":
			_announce("基地遇袭，但主力离敌方总部更近，我们换家！", "confident", "speech")
		"defend":
			_announce("基地遇袭，主力立刻回防！", "warning", "speech")
		"split_defend":
			_announce("基地遇袭，主力继续进攻，其余部队回防！", "warning", "speech")
		"retreat":
			var retreat_ping: Dictionary = _accepted_ping("retreat")
			if not retreat_ping.is_empty() and bool(retreat_ping.get("auto", false)):
				_announce("进攻已取消，全军撤往集结点！", "warning", "speech")
			else:
				_announce("敌众我寡，全军撤退到集结点重整！", "warning", "speech")
		"capture_special":
			_announce("发现可占领的特殊点，部队前往夺取。", "neutral", "speech")
		"gather":
			pass

func _announce_accept(ping: Dictionary) -> void:
	var type: String = String(ping["type"])
	match type:
		"attack":
			_announce("收到，进攻编队开始进攻这里！", "confident", "speech")
		"defend":
			_announce("收到，在这里补一座防御塔，不调动部队。", "confident", "speech")
		"all_defend":
			_announce("收到，全员前往这里防御，并补一座防御塔！", "warning", "speech")
		"rally":
			_announce("收到，集结点已设在这里并持续保留，直到你取消；新兵会优先前往集结点。", "neutral", "speech")
		"retreat":
			if bool(ping.get("auto", false)):
				_announce("进攻已取消，全军撤往集结点！", "warning", "speech")
			else:
				_announce("收到，保存兵力，全军撤退！", "warning", "speech")
		"scout":
			_announce("收到，派斥候去侦察。", "neutral", "speech")
		"harass":
			_announce("收到，派出骚扰小队绕后攻击敌方建筑！", "confident", "speech")
		"expand":
			_announce("收到，准备往这里扩张。", "neutral", "speech")
		"production":
			_announce("收到，开始补建兵营。", "neutral", "speech")
		"all_in":
			_announce("收到，全员进攻这里！后续部队也会投入进攻。", "confident", "speech")

# ---------------------------------------------------------------------------
# Formation helpers
# ---------------------------------------------------------------------------

func _squad_units() -> Array[Unit]:
	var result: Array[Unit] = []
	for u in game.get_team_units(team):
		var unit: Unit = u
		if not unit.alive or unit.is_creep:
			continue
		if squad_ids.has(unit.get_instance_id()):
			result.append(unit)
	return result

func _reserve_units() -> Array[Unit]:
	var result: Array[Unit] = []
	for u in game.get_team_units(team):
		var unit: Unit = u
		if not unit.alive or unit.is_creep:
			continue
		if squad_ids.has(unit.get_instance_id()):
			continue
		if _is_active_scout(unit):
			continue
		result.append(unit)
	return result

func _staging_origin() -> Vector3:
	return rally_point if rally_point != Vector3.ZERO else game.get_primary_hq_position(team)

func _staging_units() -> Array[Unit]:
	var result: Array[Unit] = []
	var stage: Vector3 = _staging_origin()
	for unit in _reserve_units():
		if _dist_xz(unit.get_horizontal_position(), stage) <= STAGING_RADIUS:
			result.append(unit)
	return result

func _all_within(units: Array[Unit], pos: Vector3, radius: float) -> bool:
	if units.is_empty():
		return false
	for unit in units:
		if not unit.alive:
			return false
		if _dist_xz(unit.get_horizontal_position(), pos) > radius:
			return false
	return true

func _absorb_into_squad(units: Array[Unit]) -> void:
	for unit in units:
		if unit == null or not unit.alive or unit.is_creep:
			continue
		if _is_active_scout(unit):
			continue
		var id: int = unit.get_instance_id()
		if not squad_ids.has(id):
			squad_ids.append(id)

func _on_attack_ping_accepted(ping: Dictionary) -> void:
	var type: String = String(ping["type"])
	var pos: Vector3 = ping["pos"]
	if bool(ping.get("auto", false)):
		# Automatic attack previews commit an automatic (non-manual) squad from
		# the staging area. The squad remains cancellable from the normal ping UI.
		if not _begin_auto_attack(pos):
			_finish_ping(ping, "canceled", "自动进攻条件不足")
			return
		squad_ping_id = int(ping["id"])
		_regroup_until = -1.0
		return
	var all_defend_ping: Dictionary = _accepted_ping("all_defend")
	if not all_defend_ping.is_empty():
		_finish_ping(all_defend_ping, "canceled", "转入进攻")
	# "All in" supersedes any normal attack order. Cancel the old attack beacon
	# (but keep the squad: all-in is about to absorb every available soldier).
	if type == "all_in":
		var old_attack: Dictionary = _accepted_ping("attack")
		if not old_attack.is_empty():
			_finish_ping(old_attack, "canceled", "全员进攻替代")
	# A new attack order supersedes a retreat. Clear the retreat first so its
	# marker and voice line do not linger, then form the attacking squad from
	# whatever field units are currently available.
	var retreat_ping: Dictionary = _accepted_ping("retreat")
	if not retreat_ping.is_empty():
		_finish_ping(retreat_ping, "canceled", "转入进攻")
		_end_squad()
	var has_squad: bool = squad_state == "attacking" and not _squad_units().is_empty()
	if not has_squad:
		var formed: Array[Unit] = []
		for u in _field_units():
			var unit: Unit = u
			if not _is_active_scout(unit):
				formed.append(unit)
		squad_ids.clear()
		for unit in formed:
			squad_ids.append(unit.get_instance_id())
		squad_state = "attacking"
		squad_all_in = type == "all_in"
		_squad_departed = false
		_reset_squad_loss_tracking(squad_ids.size())
	else:
		if type == "all_in":
			squad_all_in = true
			# "All in" pulls the reserves that are already in the field. When a
			# rally order is active, future production still reaches the rally
			# point first and reinforces through the normal merge flow.
			_absorb_into_squad(_reserve_units())
	squad_manual = true
	squad_target = pos
	squad_ping_id = int(ping["id"])
	_regroup_until = -1.0
	for other_type in ["attack", "all_in"]:
		if other_type == type:
			continue
		var other: Dictionary = _accepted_ping(other_type)
		if other.is_empty():
			continue
		other["pos"] = pos
		if bool(other.get("marker", false)):
			game.remove_ping_marker(int(other["id"]))
		other["marker"] = _is_friendly_commander()
		if _is_friendly_commander():
			game.spawn_ping_marker(int(other["id"]), pos, GameData.PING_ACCEPTED_COLOR, true, other_type)

func _on_all_defend_ping_accepted(_ping: Dictionary) -> void:
	for type in ["attack", "all_in", "retreat"]:
		var old: Dictionary = _accepted_ping(type)
		if not old.is_empty():
			_finish_ping(old, "canceled", "转入全员防御")
	_cancel_scout_activity("转入全员防御")
	_cancel_harass("转入全员防御")
	if squad_state != "idle" or not squad_ids.is_empty():
		_end_squad()
	_clear_ally_support()
	_orders_dirty = true

func _on_retreat_ping_accepted(ping: Dictionary) -> void:
	var all_defend_ping: Dictionary = _accepted_ping("all_defend")
	if not all_defend_ping.is_empty():
		_finish_ping(all_defend_ping, "canceled", "转入撤退")
	_cancel_scout_activity("转入撤退")
	_cancel_harass("转入撤退")
	_clear_ally_support()
	var group: Array[Unit] = []
	if squad_state == "attacking" or squad_state == "retreating":
		group = _squad_units()
	if group.is_empty():
		for u in _field_units():
			var unit: Unit = u
			if not unit.is_worker():
				group.append(unit)
	squad_ids.clear()
	for unit in group:
		squad_ids.append(unit.get_instance_id())
	squad_state = "retreating" if not group.is_empty() else "idle"
	squad_manual = true
	squad_all_in = false
	_squad_departed = false
	_reset_squad_loss_tracking(0)
	_squad_retreat_point = ping["pos"]
	_retreat_ping_id = int(ping["id"])
	_regroup_until = -1.0
	# Reaching the retreat point should give the army a short regroup window before
	# the default commander is allowed to launch another automatic push.
	_attack_cooldown_until = maxf(_attack_cooldown_until, sim_time + ATTACK_RETRY_COOLDOWN)
	for other_type in ["attack", "all_in"]:
		var other: Dictionary = _accepted_ping(other_type)
		if not other.is_empty():
			_finish_ping(other, "canceled", "转入撤退")

func _end_squad() -> void:
	squad_state = "idle"
	squad_ids.clear()
	squad_target = Vector3.ZERO
	squad_manual = false
	squad_all_in = false
	squad_ping_id = 0
	_squad_departed = false
	_squad_retreat_point = Vector3.ZERO
	_retreat_ping_id = 0
	_regroup_until = -1.0
	_reset_squad_loss_tracking(0)

func _cancel_auto_squad(reason: String) -> void:
	if squad_state != "attacking" or squad_manual:
		return
	for type in ["attack", "all_in"]:
		var ping: Dictionary = _accepted_ping(type)
		if not ping.is_empty():
			_finish_ping(ping, "canceled", reason)
	_end_squad()

func _begin_auto_attack(target: Vector3) -> bool:
	var formed: Array[Unit] = _staging_units()
	if formed.size() < _attack_min():
		return false
	squad_ids.clear()
	for unit in formed:
		squad_ids.append(unit.get_instance_id())
	squad_state = "attacking"
	squad_manual = false
	squad_all_in = false
	squad_ping_id = 0
	squad_target = target
	_squad_departed = false
	_regroup_until = -1.0
	_reset_squad_loss_tracking(squad_ids.size())
	return true

func _reset_squad_loss_tracking(peak: int) -> void:
	_squad_peak_size = peak
	_heavy_loss_spoken = false

func _check_heavy_loss(alive_count: int) -> void:
	if squad_state != "attacking":
		return
	_squad_peak_size = maxi(_squad_peak_size, alive_count)
	if _heavy_loss_spoken or _squad_peak_size < HEAVY_LOSS_MIN_PEAK:
		return
	# Trigger when at least half of the operation's peak strength has been lost
	# while at least one attacker is still alive (a full wipe has its own line).
	if float(alive_count) > float(_squad_peak_size) * HEAVY_LOSS_SURVIVOR_RATIO:
		return
	_heavy_loss_spoken = true
	var lines: Array[String] = VoiceLines.heavy_loss_lines()
	if lines.is_empty():
		return
	var line: String = lines[_speech_rng.randi_range(0, lines.size() - 1)]
	_announce(line, "warning", "speech")

func _update_squad() -> void:
	if squad_state == "idle":
		if not squad_ids.is_empty():
			squad_ids.clear()
		return
	var alive: Array[Unit] = _squad_units()
	if alive.is_empty():
		if squad_state == "attacking":
			var was_manual: bool = squad_manual
			for type in ["attack", "all_in"]:
				var ping: Dictionary = _accepted_ping(type)
				if not ping.is_empty():
					_finish_ping(ping, "canceled", "进攻编队已损失")
			_end_squad()
			_attack_cooldown_until = sim_time + ATTACK_RETRY_COOLDOWN
			if was_manual:
				_announce("进攻编队已损失，剩余部队转入防守。", "warning", "speech")
		elif squad_state == "retreating":
			var retreat_ping: Dictionary = _accepted_ping("retreat")
			if not retreat_ping.is_empty():
				_finish_ping(retreat_ping, "canceled", "撤退部队已损失")
			_end_squad()
		else:
			_end_squad()
		return
	var alive_ids: Array[int] = []
	for unit in alive:
		alive_ids.append(unit.get_instance_id())
	squad_ids = alive_ids
	if squad_state != "attacking":
		return
	_check_heavy_loss(alive.size())
	var mode: String = String(current_goal.get("mode", ""))
	var defense_priority: bool = false
	if base_threat and squad_manual:
		defense_priority = true
	if mode == "defend" or mode == "split_defend":
		defense_priority = true
	if defense_priority:
		return
	# With a live rally ping, newly produced troops reach the rally point first.
	# Even "all in" reinforcements then join through the normal gather-and-merge
	# flow instead of running straight into the attack line. A base attack sets
	# defense_priority above and pulls reserves to defend first.
	if squad_all_in and _accepted_ping("rally").is_empty():
		_absorb_into_squad(_reserve_units())
	else:
		var staging: Array[Unit] = _staging_units()
		if _all_within(alive, _staging_origin(), STAGING_RADIUS):
			if _squad_departed:
				_absorb_into_squad(staging)
				_squad_departed = false
			elif staging.size() >= REINFORCE_MIN:
				_absorb_into_squad(staging)
		else:
			_squad_departed = true
			if staging.size() >= REINFORCE_MIN:
				_absorb_into_squad(staging)
	if not squad_all_in:
		_update_regroup(_squad_units())

func _update_regroup(units: Array[Unit]) -> void:
	if units.is_empty() or squad_target == Vector3.ZERO:
		return
	if _regroup_until >= 0.0:
		if sim_time >= _regroup_until or _all_within(units, _regroup_point, REGROUP_RADIUS):
			_regroup_until = -1.0
		return
	if sim_time < _regroup_cooldown_until:
		return
	var centroid: Vector3 = _army_centroid(units)
	var remaining: float = _dist_xz(centroid, squad_target)
	if remaining <= ATTACK_ARRIVE_RADIUS + 2.0:
		return
	var spread: float = 0.0
	for unit in units:
		spread = maxf(spread, _dist_xz(unit.get_horizontal_position(), centroid))
	if spread <= REGROUP_TRIGGER_DISTANCE:
		return
	var direction: Vector3 = squad_target - centroid
	direction.y = 0.0
	if direction.length() < 0.1:
		return
	direction = direction.normalized()
	_regroup_point = _nearest_walkable_position(centroid + direction * clampf(remaining * 0.35, 4.0, 12.0))
	_regroup_until = sim_time + REGROUP_HOLD_TIME
	_regroup_cooldown_until = sim_time + REGROUP_COOLDOWN

func _retreat_group() -> Array[Unit]:
	if squad_state == "attacking" or squad_state == "retreating":
		var existing: Array[Unit] = _squad_units()
		if not existing.is_empty():
			return existing
	var result: Array[Unit] = []
	for u in _field_units():
		var unit: Unit = u
		if not unit.is_worker():
			result.append(unit)
	return result

# ---------------------------------------------------------------------------
# Ally support
# ---------------------------------------------------------------------------

func _update_ally_support() -> void:
	# Both allied pairs use the same reinforcement logic, so an enemy commander
	# also comes to the aid of its teammate.
	if game == null or GameData.allied_teams(team).size() <= 1:
		_clear_ally_support()
		return
	_prune_ally_support_units()
	_observe_ally_damage()
	if not _ally_support_allowed():
		_clear_ally_support()
		return
	var need: Dictionary = _ally_support_need()
	if not need.is_empty():
		_apply_ally_support(need)
		_ally_support_hold_until = sim_time + ALLY_SUPPORT_HOLD_TIME
		return
	if ally_support_ids.is_empty():
		return
	if sim_time >= _ally_support_hold_until:
		_clear_ally_support()

func _ally_support_allowed() -> bool:
	if game_over or base_threat:
		return false
	if squad_state == "retreating":
		return false
	if String(current_goal.get("mode", "")) == "retreat":
		return false
	if not _accepted_ping("retreat").is_empty():
		return false
	return true

func _prune_ally_support_units() -> void:
	if ally_support_ids.is_empty():
		return
	var alive: Dictionary = {}
	for u in game.get_team_units(team):
		alive[u.get_instance_id()] = true
	for i in range(ally_support_ids.size() - 1, -1, -1):
		if not alive.has(ally_support_ids[i]):
			ally_support_ids.remove_at(i)
	if ally_support_ids.is_empty():
		_clear_ally_support()

func _observe_ally_damage() -> void:
	var seen: Dictionary = {}
	for ally_team in GameData.allied_teams(team):
		if ally_team == team:
			continue
		for u in game.get_team_units(ally_team):
			var id: int = u.get_instance_id()
			seen[id] = true
			var hp: float = u.hp
			if _ally_unit_hp.has(id) and hp < float(_ally_unit_hp[id]) - 0.5:
				_ally_damage_marks[id] = sim_time + ALLY_SUPPORT_DAMAGE_WINDOW
			_ally_unit_hp[id] = hp
	for id in _ally_unit_hp.keys():
		if not seen.has(id):
			_ally_unit_hp.erase(id)
	for id in _ally_damage_marks.keys():
		if not seen.has(id) or sim_time >= float(_ally_damage_marks[id]):
			_ally_damage_marks.erase(id)

func _ally_support_need() -> Dictionary:
	for ally_team in GameData.allied_teams(team):
		if ally_team == team:
			continue
		var ally_ai: AICommander = game.ais.get(ally_team) as AICommander
		if ally_ai == null:
			continue
		if ally_ai.base_threat and ally_ai.threat_pos != Vector3.ZERO and not _ally_support_candidates("base").is_empty():
			var base_balance: Dictionary = _ally_support_balance(ally_team, ally_ai.threat_pos, ALLY_SUPPORT_BASE_RADIUS)
			if bool(base_balance.get("ok", false)):
				return {
					"team": ally_team,
					"mode": "base",
					"target": ally_ai.threat_pos,
					"main": bool(base_balance.get("main", false)),
				}
		var field: Dictionary = _ally_field_threat_position(ally_team)
		if bool(field.get("ok", false)) and not _ally_support_candidates("field").is_empty():
			var field_pos: Vector3 = field["pos"]
			var field_balance: Dictionary = _ally_support_balance(ally_team, field_pos, ALLY_SUPPORT_FIELD_RADIUS)
			if bool(field_balance.get("ok", false)):
				return {
					"team": ally_team,
					"mode": "field",
					"target": field_pos,
					"main": bool(field_balance.get("main", false)),
				}
	return {}

func _ally_field_threat_position(ally_team: int) -> Dictionary:
	var sum: Vector3 = Vector3.ZERO
	var count: int = 0
	for u in game.get_team_units(ally_team):
		if not _ally_damage_marks.has(u.get_instance_id()):
			continue
		sum += u.get_horizontal_position()
		count += 1
	if count == 0:
		return {"ok": false, "pos": Vector3.ZERO}
	return {"ok": true, "pos": sum / float(count)}

func _ally_support_balance(ally_team: int, pos: Vector3, radius: float) -> Dictionary:
	var ally_power: float = _local_combat_power(ally_team, pos, radius)
	var enemy_power: float = 0.0
	for et in enemy_teams:
		enemy_power += _local_combat_power(et, pos, radius)
	if enemy_power < ALLY_SUPPORT_MIN_ENEMY_POWER:
		return {"ok": false}
	if ally_power >= enemy_power * ALLY_SUPPORT_PARITY_RATIO:
		return {"ok": false}
	return {"ok": true, "main": ally_power < enemy_power * ALLY_SUPPORT_MAIN_RATIO}

func _local_combat_power(team_id: int, pos: Vector3, radius: float) -> float:
	var power: float = 0.0
	for u in game.get_team_units(team_id):
		var unit: Unit = u
		if unit.alive and _dist_xz(unit.get_horizontal_position(), pos) <= radius:
			power += _entry_power(unit.hp, unit.max_hp, unit.atk_damage, unit.atk_interval, unit.atk_range, unit.unit_type == "support")
	for b in game.get_team_buildings(team_id):
		var building: Building = b
		if not building.alive or building.constructing:
			continue
		if building.building_kind != "hq" and building.building_kind != "tower":
			continue
		if _dist_xz(building.global_position, pos) > radius:
			continue
		power += _entry_power(building.hp, building.max_hp, building.atk_damage, building.atk_interval, building.atk_range, false)
	return power

func _ally_support_candidates(mode: String) -> Array[Unit]:
	var result: Array[Unit] = []
	var seen: Dictionary = {}
	if mode == "field":
		if squad_state != "attacking":
			return result
		for u in _squad_units():
			if _is_active_scout(u) or seen.has(u.get_instance_id()):
				continue
			seen[u.get_instance_id()] = true
			result.append(u)
		return result
	if mode != "base":
		return result
	if squad_state == "attacking":
		for u in _squad_units():
			if _is_active_scout(u) or seen.has(u.get_instance_id()):
				continue
			seen[u.get_instance_id()] = true
			result.append(u)
	for u in _reserve_units():
		if seen.has(u.get_instance_id()):
			continue
		seen[u.get_instance_id()] = true
		result.append(u)
	return result

func _apply_ally_support(need: Dictionary) -> void:
	var team_id: int = int(need["team"])
	var mode: String = String(need["mode"])
	var target: Vector3 = need["target"]
	var main: bool = bool(need["main"])
	var candidates: Array[Unit] = _ally_support_candidates(mode)
	if candidates.is_empty():
		_clear_ally_support()
		return
	var same: bool = ally_support_team == team_id and ally_support_mode == mode
	var existing: Array[int] = []
	if same:
		for id in ally_support_ids:
			for unit in candidates:
				if unit.get_instance_id() == id:
					existing.append(id)
					break
	var desired: int = candidates.size() if main else maxi(1, candidates.size() / 2)
	if same:
		desired = maxi(desired, existing.size())
	ally_support_team = team_id
	ally_support_mode = mode
	ally_support_target = target
	ally_support_main = (ally_support_main or main) if same else main
	ally_support_ids = _fill_ally_support_ids(candidates, desired, existing)

func _fill_ally_support_ids(candidates: Array[Unit], desired: int, existing: Array[int]) -> Array[int]:
	var result: Array[int] = []
	for id in existing:
		if result.size() >= desired:
			break
		for unit in candidates:
			if unit.get_instance_id() == id:
				result.append(id)
				break
	var pool: Array[Unit] = []
	for unit in candidates:
		if not result.has(unit.get_instance_id()):
			pool.append(unit)
	while result.size() < desired and not pool.is_empty():
		var best_index: int = 0
		var best_distance: float = INF
		for i in pool.size():
			var d: float = _dist_xz(pool[i].get_horizontal_position(), ally_support_target)
			if d < best_distance:
				best_distance = d
				best_index = i
		result.append(pool[best_index].get_instance_id())
		pool.remove_at(best_index)
	return result

func _clear_ally_support() -> void:
	ally_support_team = -1
	ally_support_mode = ""
	ally_support_target = Vector3.ZERO
	ally_support_ids.clear()
	ally_support_main = false
	_ally_support_hold_until = -1.0

# ---------------------------------------------------------------------------
# Orders
# ---------------------------------------------------------------------------

func _update_orders() -> void:
	if current_goal.is_empty():
		return
	_update_squad()
	_update_ally_support()
	var mode: String = String(current_goal.get("mode", "gather"))
	var pos: Vector3 = current_goal["pos"]
	var squad_set: Dictionary = {}
	for unit in _squad_units():
		squad_set[unit.get_instance_id()] = true
	var support_set: Dictionary = {}
	for id in ally_support_ids:
		support_set[id] = true
	for u in game.get_team_units(team):
		var unit: Unit = u
		if not unit.alive or unit.is_creep:
			continue
		if _is_active_scout(unit):
			continue
		if mode == "all_defend" and unit.is_worker():
			continue
		var id: int = unit.get_instance_id()
		var role: String = ""
		var target: Vector3 = Vector3.ZERO
		var order_kind: String = "move"
		if support_set.has(id):
			role = "ally_support"
			target = ally_support_target
			order_kind = "attack_move"
		elif squad_state == "attacking" and squad_set.has(id):
			role = "attack"
			target = _regroup_point if _regroup_until >= 0.0 else squad_target
			order_kind = "attack_move"
		elif squad_state == "retreating" and squad_set.has(id):
			role = "retreat"
			target = _squad_retreat_point
			order_kind = "retreat"
		else:
			if mode == "defend" or mode == "split_defend" or mode == "all_defend":
				role = "defend"
				target = pos
				order_kind = "attack_move"
			elif mode == "retreat":
				role = "retreat"
				target = pos
				order_kind = "retreat"
			elif mode == "attack" or mode == "all_in":
				role = "reserve"
				target = rally_point if rally_point != Vector3.ZERO else pos
				order_kind = "move"
			elif mode == "base_trade" or mode == "capture_special":
				role = "battle"
				target = pos
				order_kind = "attack_move"
			elif mode == "gather" or mode == "rally":
				role = "gather"
				target = pos
				order_kind = "move"
			else:
				role = "reserve"
				target = rally_point if rally_point != Vector3.ZERO else pos
				order_kind = "move"
		var key: String = "%s:%s:%d:%d" % [role, mode, int(round(target.x * 2.0)), int(round(target.z * 2.0))]
		if String(_unit_orders.get(id, "")) == key:
			continue
		match order_kind:
			"attack_move":
				unit.order_attack_move(target)
			"retreat":
				unit.order_move_to(target, "retreat", true)
			_:
				unit.order_move_to(target, "move", false)
		_unit_orders[id] = key
	_orders_dirty = false

func _field_units() -> Array[Unit]:
	var result: Array[Unit] = []
	for u in game.get_team_units(team):
		var unit: Unit = u
		if unit.alive and not unit.is_creep:
			result.append(unit)
	return result

func _army_centroid(units: Array[Unit]) -> Vector3:
	if units.is_empty():
		return game.get_primary_hq_position(team)
	var sum: Vector3 = Vector3.ZERO
	for u in units:
		sum += u.get_horizontal_position()
	sum /= float(units.size())
	return sum

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _path_distance(from: Vector3, to: Vector3) -> float:
	var start: Vector2i = map_data.nearest_walkable(map_data.world_to_cell(from), true)
	var goal: Vector2i = map_data.nearest_walkable(map_data.world_to_cell(to), true)
	if start.x < 0 or goal.x < 0:
		return INF
	var path: Array[Vector2i] = map_data.find_path(start, goal)
	if path.is_empty():
		return INF
	return map_data.path_length(path)

func _known_enemy_base() -> Vector3:
	var own_base: Vector3 = game.get_primary_hq_position(team)
	var best_pos: Vector3 = Vector3.ZERO
	var best_distance: float = INF
	for ci in known_clusters.keys():
		var info: Dictionary = known_clusters[ci]
		var start_team: int = int(info.get("start_team", -1))
		if not _is_enemy_team(start_team):
			continue
		if game.get_team_hqs(start_team).is_empty():
			continue
		var center: Vector3 = map_data.cell_to_world(info["center_cell"], true)
		var distance: float = _dist_xz(own_base, center)
		if distance < best_distance:
			best_distance = distance
			best_pos = center
	if best_distance < INF:
		return best_pos
	if GameData.is_enemy_team(team):
		return map_data.cell_to_world(map_data.S_ALLY, true)
	return map_data.cell_to_world(map_data.S_ENEMY, true)

func _base_front() -> Vector3:
	var own_base: Vector3 = game.get_primary_hq_position(team)
	var enemy_base: Vector3 = _known_enemy_base()
	var direction: Vector3 = enemy_base - own_base
	direction.y = 0.0
	if direction.length() < 1.0:
		return own_base
	return _nearest_walkable_position(own_base + direction.normalized() * 10.0)

func _nearest_walkable_position(pos: Vector3) -> Vector3:
	var cell: Vector2i = map_data.nearest_walkable(map_data.world_to_cell(pos), true)
	if cell.x < 0:
		return pos
	return map_data.cell_to_world(cell, true)

func _units_near(pos: Vector3, radius: float) -> int:
	var count: int = 0
	for u in game.get_team_units(team):
		var unit: Unit = u
		if unit.alive and not unit.is_creep and _dist_xz(unit.get_horizontal_position(), pos) <= radius:
			count += 1
	return count

func _enemies_near(pos: Vector3, radius: float) -> int:
	var count: int = 0
	for u in game.units:
		var unit: Unit = u
		if unit.alive and not unit.is_worker() and _is_enemy_team(unit.team) and _dist_xz(unit.get_horizontal_position(), pos) <= radius:
			count += 1
	for b in game.buildings:
		var building: Building = b
		if building.alive and _is_enemy_team(building.team) and _dist_xz(building.global_position, pos) <= radius + building.radius:
			count += 1
	return count

# --- Voice / transcript ----------------------------------------------------

func _announce(text: String, mood: String, kind: String, speech_text: String = "") -> void:
	if kind == "speech" and not game.visual_enabled:
		# Headless tests still get useful transcripts without spamming.
		pass
	# UI subtitles/transcripts keep the full sentence; the voice clips are keyed
	# by the shorter spoken sentence from the catalog unless explicitly overridden.
	var spoken: String = speech_text
	if spoken == "":
		spoken = VoiceLines.speech_for(text)
	var entry: Dictionary = {"time": sim_time, "text": text, "speech": spoken, "mood": mood, "kind": kind, "team": team}
	transcript.append(entry)
	if transcript.size() > TRANSCRIPT_MAX:
		transcript.pop_front()
	ai_event.emit(kind, {"text": text, "speech": spoken, "mood": mood, "time": sim_time, "team": team})
	if game != null:
		game.add_log(text)

func _record(text: String, mood: String = "neutral") -> void:
	transcript.append({"time": sim_time, "text": text, "mood": mood, "kind": "log"})
	if transcript.size() > TRANSCRIPT_MAX:
		transcript.pop_front()

# --- Self marker -----------------------------------------------------------

func _sync_self_marker() -> void:
	if game == null or game_over:
		return
	if not _is_friendly_commander():
		_remove_self_marker()
		return
	var mode: String = String(current_goal.get("mode", ""))
	var show: bool = mode in ["attack", "defend", "split_defend", "base_trade", "retreat", "capture_special"]
	if not show:
		_remove_self_marker()
		return
	if String(current_goal.get("source", "auto")) != "auto":
		_remove_self_marker()
		return
	var pos: Vector3 = current_goal["pos"]
	var key: String = "%s:%d:%d" % [mode, int(round(pos.x)), int(round(pos.z))]
	if _self_marker_id != 0 and _self_marker_key == key:
		return
	if _self_marker_id == 0:
		_self_marker_id = SELF_MARKER_ID + (team + 1) * 1000
	var marker_type: String = "attack"
	if mode == "defend" or mode == "split_defend":
		marker_type = "defend"
	elif mode == "retreat":
		marker_type = "retreat"
	elif mode == "capture_special":
		marker_type = "scout"
	game.spawn_ping_marker(_self_marker_id, pos, GameData.AI_PING_COLOR, true, marker_type)
	_self_marker_key = key

func _remove_self_marker() -> void:
	if _self_marker_id != 0:
		if game != null:
			game.remove_ping_marker(_self_marker_id)
		_self_marker_id = 0
		_self_marker_key = ""

# --- Public read-only summaries for UI -------------------------------------

func get_active_goal_label() -> String:
	if current_goal.is_empty():
		return ""
	return String(current_goal.get("label", ""))

func get_ping_list() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var ids: Array = pings_by_id.keys()
	ids.sort()
	for id in ids:
		result.append(pings_by_id[int(id)])
	return result

func get_build_note() -> String:
	if build_note != "":
		return build_note
	if not active_pings.is_empty():
		return "执行玩家指令中"
	return "按计划运营"

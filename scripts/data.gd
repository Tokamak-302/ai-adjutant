class_name GameData
extends RefCounted

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2
const TEAM_ALLY_B := 3
const TEAM_ENEMY_B := 4
const UNIT_COLLISION_FACTOR := 1.2

const UNIT_CAP := 100
const CELL_SIZE := 4.0
const MAP_SIZE := 56
const BASE_BUILD_RADIUS := 26.0
const HQ_ABSORB_RADIUS := 18.0
# Vision values are base radii. Game adds UNIT_VISION_BONUS to every unit's
# displayed vision so that both the shared fog of war and the AI's knowledge
# use exactly the same sight radius.
const UNIT_VISION_BONUS := 1.5
const HQ_VISION_RADIUS := 20.0
const BUILDING_VISION_RADIUS := 18.0
const START_RESOURCES := 400.0
# Vein economy: one worker on a vein raises that vein's absorption by 25%.
# A start HQ used to hold 3 veins at 3.75/s = 11.25/s. Start clusters now hold
# 5 veins, so each vein's base income is scaled to 60% (2.25/s) to keep the
# opening main income at exactly 11.25/s.
const RESOURCE_BASE_INCOME := 2.25
const RESOURCE_WORKER_BONUS := 0.25
const WORKER_TYPE := "worker"
const FIRST_WAVE_TIME := 180.0
const WAVE_INTERVAL := 120.0
const ATTACK_POWER_RATIO := 1.2
const RETREAT_POWER_RATIO := 0.8
const WAVE_SCALE := 1.5

# Projectiles travel over time. Values are world metres per second; they are
# deliberately slower than the old hitscan visuals so shots can be read.
const PROJECTILE_SPEEDS := {
	"bullet": 44.0,
	"mortar": 16.0,
	"holy": 28.0,
	"bolt": 30.0,
}
const START_ALLY_HQ_CELL := Vector2i(8, 47)
const START_ENEMY_HQ_CELL := Vector2i(47, 8)

const UNIT_ORDER: Array[String] = ["melee", "ranged", "siege", "scout", "support", "air"]

const UNIT_RATIO := {
	"melee": 3.0,
	"ranged": 3.0,
	"siege": 1.0,
	"scout": 1.0,
	"support": 1.0,
	"air": 2.0,
}

# The values follow docs/design-v1.md. They are intentionally data-driven so a
# future personality commander can start from the same roster with its own policy.
const UNITS := {
	"melee": {
		"name": "城邦步兵", "short": "步兵", "role": "近战前排",
		"hp": 294.0, "damage": 14.0, "interval": 1.2, "range": 1.2,
		"cost": 90.0, "train_time": 14.0, "speed": 3.6,
		"vision": 16.0, "aggro": 12.0, "radius": 1.05,
		"flying": false, "can_attack_air": false, "projectile": "", "splash": 0.0,
	},
	"ranged": {
		"name": "火铳手", "short": "火铳", "role": "远程持续输出",
		"hp": 196.0, "damage": 20.0, "interval": 1.5, "range": 10.5,
		"cost": 100.0, "train_time": 15.0, "speed": 3.4,
		"vision": 17.5, "aggro": 9.0, "radius": 1.0,
		"flying": false, "can_attack_air": true, "projectile": "bullet", "splash": 0.0,
	},
	"siege": {
		"name": "迫击炮组", "short": "迫击炮", "role": "长射程范围攻城",
		"hp": 182.0, "damage": 40.0, "interval": 3.0, "range": 18.0,
		"cost": 150.0, "train_time": 22.0, "speed": 2.8,
		"vision": 18.0, "aggro": 11.0, "radius": 1.2,
		"flying": false, "can_attack_air": false, "projectile": "mortar", "splash": 3.0,
	},
	"scout": {
		"name": "狼骑斥候", "short": "狼骑", "role": "高速侦察与骚扰",
		"hp": 238.0, "damage": 16.0, "interval": 1.3, "range": 1.2,
		"cost": 70.0, "train_time": 12.0, "speed": 5.6,
		"vision": 23.0, "aggro": 10.0, "radius": 1.0,
		"flying": false, "can_attack_air": false, "projectile": "", "splash": 0.0,
	},
	"support": {
		"name": "随军祭司", "short": "祭司", "role": "自动治疗与减益",
		"hp": 154.0, "damage": 8.0, "interval": 1.5, "range": 9.0,
		"cost": 110.0, "train_time": 16.0, "speed": 3.2,
		"vision": 16.5, "aggro": 8.0, "radius": 0.95,
		"flying": false, "can_attack_air": false, "projectile": "holy", "splash": 0.0,
		"heal": 55.0, "heal_range": 9.0, "heal_cooldown": 2.5,
		"debuff": 0.20, "debuff_range": 8.0, "debuff_cooldown": 5.0, "debuff_duration": 4.0,
	},
	"air": {
		"name": "双足飞龙", "short": "飞龙", "role": "空军",
		"hp": 210.0, "damage": 22.0, "interval": 1.6, "range": 6.0,
		"cost": 140.0, "train_time": 20.0, "speed": 4.8,
		"vision": 21.0, "aggro": 9.0, "radius": 1.15,
		"flying": true, "can_attack_air": true, "projectile": "bolt", "splash": 0.0,
	},
	# Non-combat economy unit. Kept out of UNIT_ORDER/UNIT_RATIO so army size,
	# power, squads and target selection never treat workers as combat forces.
	"worker": {
		"name": "矿脉工人", "short": "工人", "role": "派驻矿脉 · 吸收效率 +25%",
		"hp": 150.0, "damage": 0.0, "interval": 1.0, "range": 0.0,
		"cost": 37.5, "train_time": 12.0, "speed": 3.8,
		"vision": 15.0, "aggro": 0.0, "radius": 0.9,
		"flying": false, "can_attack_air": false, "projectile": "", "splash": 0.0,
		"worker": true,
	},
}

const TOWER := {
	"name": "防御塔", "hp": 650.0, "damage": 22.0, "interval": 1.2, "range": 14.0,
	"cost": 130.0, "build_time": 30.0, "radius": 1.7,
}

const HQ := {
	"name": "总部", "hp": 2000.0, "cost": 300.0, "build_time": 60.0, "radius": 3.4,
	"damage": 16.0, "interval": 1.4, "range": 18.0,
	"upgrade_costs": [150.0, 250.0, 400.0], "upgrade_time": 20.0,
}

const BARRACKS := {
	"name": "兵营", "hp": 800.0, "cost": 140.0, "build_time": 30.0, "radius": 3.0,
}

# Three production groups replace the old one-building-per-unit roster. A
# barracks is keyed by its group and can train either unit in that group.
const BARRACK_GROUPS := {
	"infantry": {"name": "步兵火枪兵营", "units": ["melee", "ranged"]},
	"beast": {"name": "狼骑飞龙兵营", "units": ["scout", "air"]},
	"siege": {"name": "火炮祭司兵营", "units": ["siege", "support"]},
}
const BARRACK_GROUP_ORDER: Array[String] = ["infantry", "beast", "siege"]

# Footprints are expressed as cell offsets from the building's top-left cell.
const FOOTPRINTS := {
	"hq": [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)],
	"barracks": [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)],
	"tower": [Vector2i(0, 0)],
}

# Player-command order. "retreat" stays in PINGS as an internal order
# (attack-cancel / understrength retreat) but is not a button.
const PING_ORDER: Array[String] = [
	"attack", "all_in",
	"defend", "all_defend",
	"expand", "production",
	"scout", "harass",
	"rally",
]
# Hotkeys sit under the left hand in a 1-Q-2-W-3-E-4-R-F row, following the
# button order above. W used to pan the camera; panning is now arrow keys and
# screen-edge scrolling so it no longer conflicts with 全员防御.
const PING_HOTKEYS := {
	"attack": {"code": KEY_1, "label": "1"},
	"all_in": {"code": KEY_Q, "label": "Q"},
	"defend": {"code": KEY_2, "label": "2"},
	"all_defend": {"code": KEY_W, "label": "W"},
	"expand": {"code": KEY_3, "label": "3"},
	"production": {"code": KEY_E, "label": "E"},
	"scout": {"code": KEY_4, "label": "4"},
	"harass": {"code": KEY_R, "label": "R"},
	"rally": {"code": KEY_F, "label": "F"},
}

static func ping_hotkey_code(ping_type: String) -> int:
	var entry: Dictionary = PING_HOTKEYS.get(ping_type, {})
	return int(entry.get("code", 0))

static func ping_hotkey_label(ping_type: String) -> String:
	var entry: Dictionary = PING_HOTKEYS.get(ping_type, {})
	return String(entry.get("label", ""))

const PING_GROUPS: Array[Dictionary] = [
	{"label": "进攻", "types": ["attack", "all_in"]},
	{"label": "防御", "types": ["defend", "all_defend"]},
	{"label": "建造", "types": ["expand", "production"]},
	{"label": "侦察", "types": ["scout", "harass"]},
	{"label": "集结", "types": ["rally"]},
]

const PINGS := {
	"attack": {"name": "进攻这里", "short": "进攻", "color": Color(1.0, 0.48, 0.22), "shape": "crosshair"},
	"all_in": {"name": "全员进攻这里", "short": "全员", "color": Color(1.0, 0.22, 0.10), "shape": "star"},
	"defend": {"name": "防守这里", "short": "防守", "color": Color(0.35, 0.78, 1.0), "shape": "shield"},
	"all_defend": {"name": "全员防御这里", "short": "全防", "color": Color(0.18, 0.62, 0.92), "shape": "chevron"},
	"rally": {"name": "到这里集结", "short": "集结", "color": Color(0.95, 0.88, 0.35), "shape": "flag"},
	"retreat": {"name": "撤退", "short": "撤退", "color": Color(1.0, 0.32, 0.55), "shape": "chevron"},
	"scout": {"name": "侦察这里", "short": "侦察", "color": Color(0.58, 0.95, 0.52), "shape": "eye"},
	"harass": {"name": "骚扰敌方建筑", "short": "骚扰", "color": Color(0.98, 0.42, 0.62), "shape": "bolt"},
	"expand": {"name": "到这里扩张", "short": "扩张", "color": Color(0.78, 0.55, 1.0), "shape": "diamond"},
	"production": {"name": "补充产能", "short": "产能", "color": Color(0.95, 0.62, 0.78), "shape": "gear"},
}

const PING_PENDING_COLOR := Color(1.0, 1.0, 1.0)
const PING_ACCEPTED_COLOR := Color(0.25, 1.0, 0.35)
const PING_REJECTED_COLOR := Color(1.0, 0.18, 0.18)
const AI_PING_COLOR := Color(0.10, 0.85, 1.0)

const TEAM_COLORS := {
	TEAM_ALLY: Color(0.22, 0.62, 1.0),
	TEAM_ENEMY: Color(1.0, 0.30, 0.24),
	TEAM_NEUTRAL: Color(0.62, 0.64, 0.58),
	TEAM_ALLY_B: Color(0.16, 0.86, 0.68),
	TEAM_ENEMY_B: Color(0.82, 0.40, 0.96),
}

const TEAM_NAMES := {
	TEAM_ALLY: "银溪城邦",
	TEAM_ENEMY: "黑棘城邦",
	TEAM_NEUTRAL: "中立",
	TEAM_ALLY_B: "青岚城邦",
	TEAM_ENEMY_B: "紫星城邦",
}

static func is_allied_team(team_id: int) -> bool:
	return team_id == TEAM_ALLY or team_id == TEAM_ALLY_B

static func is_enemy_team(team_id: int) -> bool:
	return team_id == TEAM_ENEMY or team_id == TEAM_ENEMY_B

static func teams_allied(a: int, b: int) -> bool:
	return a == b or (is_allied_team(a) and is_allied_team(b)) or (is_enemy_team(a) and is_enemy_team(b))

static func allied_teams(team_id: int) -> Array[int]:
	if is_allied_team(team_id):
		return [TEAM_ALLY, TEAM_ALLY_B]
	if is_enemy_team(team_id):
		return [TEAM_ENEMY, TEAM_ENEMY_B]
	return [team_id]

static func enemy_teams(team_id: int) -> Array[int]:
	if is_allied_team(team_id):
		return [TEAM_ENEMY, TEAM_ENEMY_B]
	if is_enemy_team(team_id):
		return [TEAM_ALLY, TEAM_ALLY_B]
	if team_id == TEAM_NEUTRAL:
		return [TEAM_ALLY, TEAM_ENEMY, TEAM_ALLY_B, TEAM_ENEMY_B]
	return []

const SPECIAL_HEAL := "heal"
const SPECIAL_DEFENSE := "defense"
const SPECIAL_NAMES := {
	SPECIAL_HEAL: "治疗圣泉",
	SPECIAL_DEFENSE: "防御圣坛",
}
const SPECIAL_RADIUS := 6.0
const SPECIAL_EFFECT_RADIUS := 12.0
const SPECIAL_CAPTURE_TIME := 5.0

static func unit_stats(unit_type: String) -> Dictionary:
	return UNITS.get(unit_type, {})

static func unit_cost(unit_type: String) -> float:
	return float(UNITS.get(unit_type, {}).get("cost", 0.0))

static func is_worker_type(unit_type: String) -> bool:
	return unit_type == WORKER_TYPE

static func barracks_group_for_unit(unit_type: String) -> String:
	for group_id in BARRACK_GROUP_ORDER:
		if unit_type in barracks_group_units(group_id):
			return group_id
	return ""

static func barracks_group_for_value(value: String) -> String:
	# Accept both a group id and a legacy unit id so old saves/callers still map
	# onto the shared production building.
	if BARRACK_GROUPS.has(value):
		return value
	return barracks_group_for_unit(value)

static func barracks_group_units(group_id: String) -> Array:
	var group: Dictionary = BARRACK_GROUPS.get(group_id, {})
	return group.get("units", [])

static func barracks_group_name(group_id: String) -> String:
	return String(BARRACK_GROUPS.get(group_id, {}).get("name", "兵营"))

static func can_barracks_train(group_id: String, unit_type: String) -> bool:
	return unit_type in barracks_group_units(group_id)

static func team_color(team: int) -> Color:
	return TEAM_COLORS.get(team, Color(0.8, 0.8, 0.8))

static func team_name(team: int) -> String:
	return TEAM_NAMES.get(team, "未知")

static func unit_label(unit_type: String) -> String:
	return String(UNITS.get(unit_type, {}).get("short", unit_type))

static func ping_label(ping_type: String) -> String:
	return String(PINGS.get(ping_type, {}).get("short", ping_type))

static func ping_name(ping_type: String) -> String:
	return String(PINGS.get(ping_type, {}).get("name", ping_type))

static func format_time(seconds: float) -> String:
	var s := int(max(0.0, seconds))
	return "%02d:%02d" % [s / 60, s % 60]

static func power_entries(entries: Array) -> Dictionary:
	# Each entry needs hp, damage, interval, range.
	var total_hp := 0.0
	var total_dps := 0.0
	var total_range := 0.0
	var count := 0
	for e in entries:
		var hp := float(e.get("hp", 0.0))
		if hp <= 0.0:
			continue
		var dmg := float(e.get("damage", 0.0))
		var interval := maxf(0.001, float(e.get("interval", 1.0)))
		var rng := float(e.get("range", 0.0))
		total_hp += hp
		total_dps += dmg / interval
		total_range += rng
		count += 1
	if count == 0 or total_dps <= 0.0 or total_hp <= 0.0:
		return {"hp": total_hp, "dps": total_dps, "avg_range": 0.0, "range_factor": 1.0, "power": 0.0}
	var avg_range := total_range / float(count)
	var factor := clampf(1.0 + 0.04 * (avg_range - 6.0), 0.8, 1.4)
	return {
		"hp": total_hp,
		"dps": total_dps,
		"avg_range": avg_range,
		"range_factor": factor,
		"power": sqrt(total_hp * total_dps) * factor,
	}

class_name Unit
extends Entity

const HOVER_HEIGHT := 2.4
const REPATH_INTERVAL := 2.0
const SCAN_INTERVAL := 0.25
# Failed support searches (no valid target) retry on this cadence instead of
# every simulation step. Successful casts still use heal_cooldown/debuff_cooldown.
const SUPPORT_RETRY_INTERVAL := 0.4

var unit_type: String = "melee"
var stats: Dictionary = {}
var speed: float = 3.0
var aggro: float = 8.0
var vision: float = 9.0
var atk_range: float = 1.2
var atk_damage: float = 10.0
var atk_interval: float = 1.2
var can_attack_air: bool = false
var flying: bool = false
var splash: float = 0.0
var projectile: String = ""

var heal_amount: float = 0.0
var heal_range: float = 0.0
var heal_cooldown: float = 0.0
var debuff_amount: float = 0.0
var debuff_range: float = 0.0
var debuff_cooldown: float = 0.0
var debuff_duration: float = 0.0

var order_mode: String = "idle"
var order_dest: Vector3 = Vector3.ZERO
var order_target: Entity = null
var home_pos: Vector3 = Vector3.ZERO
var is_creep: bool = false
var passive: bool = false
var leash_radius: float = 5.0

var target: Entity = null
var target_scan_timer: float = 0.0
var attack_cd: float = 0.0
var heal_cd: float = 0.0
var debuff_cd: float = 0.0
var debuff_timer: float = 0.0
var self_debuff_strength: float = 0.0

var path: Array[Vector3] = []
var path_index: int = 0
# Explicit path for special orders such as a scout's threat-avoidance detour.
# A* fallback paths still use `path`; normal group movement keeps using flow fields.
var order_path: Array[Vector3] = []
var order_path_index: int = 0
var path_goal: Vector3 = Vector3.ZERO
var repath_timer: float = 0.0
var has_path_goal: bool = false
var visual: Node3D = null
var attack_flash: MeshInstance3D = null
var attack_kick: float = 0.0
# Economy workers only. Kept untyped to avoid a Unit <-> ResourceNode class cycle.
var assigned_node = null

func is_worker() -> bool:
	return GameData.is_worker_type(unit_type)

func setup(p_game: Node, p_team: int, p_type: String, world_pos: Vector3, p_is_creep: bool = false) -> void:
	game = p_game
	team = p_team
	unit_type = p_type
	is_creep = p_is_creep
	stats = GameData.unit_stats(unit_type)
	max_hp = float(stats.get("hp", 100.0))
	hp = max_hp
	radius = float(stats.get("radius", 1.0))
	entity_type = unit_type
	entity_label = String(stats.get("name", unit_type))
	speed = float(stats.get("speed", 3.0))
	aggro = float(stats.get("aggro", 8.0))
	vision = float(stats.get("vision", 9.0))
	atk_range = float(stats.get("range", 1.2))
	atk_damage = float(stats.get("damage", 10.0))
	atk_interval = float(stats.get("interval", 1.2))
	can_attack_air = bool(stats.get("can_attack_air", false))
	flying = bool(stats.get("flying", false))
	is_air_unit = flying
	splash = float(stats.get("splash", 0.0))
	projectile = String(stats.get("projectile", ""))
	heal_amount = float(stats.get("heal", 0.0))
	heal_range = float(stats.get("heal_range", 0.0))
	heal_cooldown = float(stats.get("heal_cooldown", 0.0))
	debuff_amount = float(stats.get("debuff", 0.0))
	debuff_range = float(stats.get("debuff_range", 0.0))
	debuff_cooldown = float(stats.get("debuff_cooldown", 0.0))
	debuff_duration = float(stats.get("debuff_duration", 0.0))
	home_pos = Vector3(world_pos.x, 0.0, world_pos.z)
	name = "Unit_%s_%d_%d" % [unit_type, team, int(world_pos.x * 10.0)]
	cell = game.map_data.world_to_cell(world_pos)
	position = Vector3(world_pos.x, _desired_y(world_pos), world_pos.z)
	_build_visual()
	passive = false
	if is_creep:
		order_mode = "hold"
		# Neutral camps guard more ground than the original 5m leash allowed.
		aggro = maxf(aggro, 13.0)
		leash_radius = maxf(aggro + 4.0, 14.0)
	if is_worker():
		# Workers never acquire, chase or attack targets on their own.
		passive = true
		order_mode = "idle"

func _desired_y(pos: Vector3) -> float:
	var h: float = game.map_data.height_at_world(pos)
	if flying:
		return h + HOVER_HEIGHT
	return h

func _build_visual() -> void:
	if game != null and not game.visual_enabled:
		visual = null
		return
	visual = Node3D.new()
	visual.name = "Visual"
	visual.position.y = HOVER_HEIGHT if flying else 0.0
	add_child(visual)
	var col := GameData.team_color(team)
	if is_creep:
		col = Color(0.55, 0.62, 0.42)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.55
	var dark := StandardMaterial3D.new()
	dark.albedo_color = col.darkened(0.35)
	dark.roughness = 0.7
	var light := StandardMaterial3D.new()
	light.albedo_color = col.lightened(0.35)
	light.roughness = 0.5

	_add_ring(col)

	match unit_type:
		"melee":
			# 剑卫：盾墙 + 重剑 + 头盔羽饰
			_add_box(visual, Vector3(0.44, 0.9, 0.5), Vector3(-0.38, 0.45, 0.05), dark)
			_add_box(visual, Vector3(0.44, 0.9, 0.5), Vector3(0.38, 0.45, 0.05), dark)
			_add_box(visual, Vector3(1.5, 1.75, 1.2), Vector3(0, 1.15, 0), mat)
			_add_box(visual, Vector3(0.5, 0.28, 0.85), Vector3(-0.88, 1.78, 0), dark)
			_add_box(visual, Vector3(0.5, 0.28, 0.85), Vector3(0.88, 1.78, 0), dark)
			_add_sphere(visual, 0.5, Vector3(0, 2.32, 0), light)
			_add_box(visual, Vector3(0.2, 0.22, 0.62), Vector3(0, 2.62, -0.02), dark)
			_add_box(visual, Vector3(0.95, 0.2, 0.95), Vector3(0, 2.18, 0), dark)
			_add_box(visual, Vector3(0.36, 1.5, 1.45), Vector3(-0.98, 1.2, 0.16), dark)
			_add_sphere(visual, 0.25, Vector3(-1.2, 1.4, 0.46), light)
			_add_box(visual, Vector3(0.16, 1.85, 0.2), Vector3(1.02, 1.7, 0.46), light)
			_add_box(visual, Vector3(0.72, 0.15, 0.3), Vector3(1.02, 2.28, 0.46), dark)
			_add_box(visual, Vector3(0.16, 0.55, 0.16), Vector3(1.02, 1.04, 0.46), dark)
		"ranged":
			# 火铳手：兜帽、长铳、弹药背包
			_add_cylinder(visual, 0.6, 0.74, 1.8, Vector3(0, 0.95, 0), mat)
			_add_sphere(visual, 0.47, Vector3(0, 2.1, 0), light)
			var hood := _add_cylinder(visual, 0.0, 0.56, 0.62, Vector3(0, 2.55, -0.03), dark)
			hood.rotation_degrees = Vector3(0, 0, 0)
			_add_box(visual, Vector3(0.78, 0.85, 0.42), Vector3(0, 1.0, -0.52), dark)
			_add_box(visual, Vector3(0.16, 0.5, 0.16), Vector3(-0.9, 1.95, 0.1), dark)
			_add_box(visual, Vector3(0.26, 0.26, 0.9), Vector3(0.64, 1.34, 0.42), dark)
			_add_box(visual, Vector3(0.4, 0.42, 0.42), Vector3(0.64, 1.62, 0.92), dark)
			var barrel := _add_cylinder(visual, 0.085, 0.085, 1.5, Vector3(0.64, 1.46, 1.5), light)
			barrel.rotation_degrees = Vector3(90, 0, 0)
			_add_box(visual, Vector3(0.28, 0.18, 0.3), Vector3(0.64, 1.72, 1.28), dark)
		"siege":
			# 破城弩炮：履带、炮架、仰角炮管与配重
			_add_box(visual, Vector3(0.42, 0.6, 2.25), Vector3(-1.02, 0.36, 0), dark)
			_add_box(visual, Vector3(0.42, 0.6, 2.25), Vector3(1.02, 0.36, 0), dark)
			for wx in [-1.02, 1.02]:
				for wz in [-0.7, 0.7]:
					var wheel := _add_cylinder(visual, 0.3, 0.3, 0.22, Vector3(wx, 0.32, wz), light)
					wheel.rotation_degrees = Vector3(0, 0, 90)
			_add_box(visual, Vector3(1.7, 0.85, 1.8), Vector3(0, 0.8, 0), mat)
			_add_cylinder(visual, 0.5, 0.62, 0.72, Vector3(0, 1.5, -0.25), dark)
			_add_box(visual, Vector3(0.82, 0.48, 0.95), Vector3(0, 1.82, -0.05), dark)
			var tube := _add_cylinder(visual, 0.23, 0.27, 2.6, Vector3(0, 2.0, 0.8), light)
			tube.rotation_degrees = Vector3(-55, 0, 0)
			_add_sphere(visual, 0.38, Vector3(0, 2.0, -0.72), dark)
			_add_box(visual, Vector3(0.19, 1.15, 0.19), Vector3(-0.66, 1.15, 0.42), dark)
			_add_box(visual, Vector3(0.19, 1.15, 0.19), Vector3(0.66, 1.15, 0.42), dark)
		"scout":
			# 斥候：沿 +Z 朝前的轻骑，带鞍具、尾巴和队旗
			_add_box(visual, Vector3(0.25, 0.85, 0.3), Vector3(-0.34, 0.42, 0.78), dark)
			_add_box(visual, Vector3(0.25, 0.85, 0.3), Vector3(0.34, 0.42, 0.78), dark)
			_add_box(visual, Vector3(0.25, 0.85, 0.3), Vector3(-0.34, 0.42, -0.78), dark)
			_add_box(visual, Vector3(0.25, 0.85, 0.3), Vector3(0.34, 0.42, -0.78), dark)
			_add_box(visual, Vector3(0.9, 0.82, 2.1), Vector3(0, 1.15, 0), mat)
			_add_box(visual, Vector3(0.62, 0.8, 0.72), Vector3(0, 1.82, 1.0), light)
			_add_box(visual, Vector3(0.36, 0.34, 0.36), Vector3(0, 1.6, 1.44), dark)
			_add_sphere(visual, 0.2, Vector3(-0.24, 2.42, 0.76), dark)
			_add_sphere(visual, 0.2, Vector3(0.24, 2.42, 0.76), dark)
			_add_box(visual, Vector3(0.18, 0.55, 0.5), Vector3(0, 1.36, -1.16), dark)
			_add_box(visual, Vector3(0.7, 0.18, 0.8), Vector3(0, 1.62, 0.08), dark)
			_add_box(visual, Vector3(0.09, 1.5, 0.09), Vector3(-0.34, 2.05, -0.32), light)
			_add_box(visual, Vector3(0.08, 0.42, 0.62), Vector3(-0.34, 2.58, -0.58), light)
		"support":
			# 支援：长袍、法杖、圣环与经卷
			_add_box(visual, Vector3(0.5, 0.8, 0.5), Vector3(-0.38, 0.42, 0.0), dark)
			_add_box(visual, Vector3(0.5, 0.8, 0.5), Vector3(0.38, 0.42, 0.0), dark)
			_add_cylinder(visual, 0.42, 0.9, 1.95, Vector3(0, 1.16, 0), mat)
			_add_cylinder(visual, 0.56, 0.4, 0.32, Vector3(0, 2.14, 0), dark)
			_add_sphere(visual, 0.5, Vector3(0, 2.42, 0), light)
			_add_torus(visual, 0.42, 0.55, 0.06, Vector3(0, 2.95, 0), light)
			_add_box(visual, Vector3(0.14, 2.9, 0.14), Vector3(-0.92, 1.48, 0.12), dark)
			_add_sphere(visual, 0.34, Vector3(-0.92, 3.08, 0.12), light)
			var scroll := _add_box(visual, Vector3(0.5, 0.65, 0.09), Vector3(0.52, 1.62, 0.44), dark)
			scroll.rotation_degrees = Vector3(0, 0, 18)
		"air":
			# 飞龙：双翼、尾翼、座舱与双引擎
			_add_box(visual, Vector3(1.3, 0.68, 2.4), Vector3(0, 0.0, 0), mat)
			_add_box(visual, Vector3(0.8, 0.52, 0.85), Vector3(0, 0.45, 1.12), light)
			_add_sphere(visual, 0.34, Vector3(0, 0.84, 0.92), dark)
			var wing_l := _add_box(visual, Vector3(2.5, 0.12, 1.25), Vector3(-1.72, 0.15, -0.1), dark)
			wing_l.rotation_degrees = Vector3(0, 0, 18)
			var wing_r := _add_box(visual, Vector3(2.5, 0.12, 1.25), Vector3(1.72, 0.15, -0.1), dark)
			wing_r.rotation_degrees = Vector3(0, 0, -18)
			_add_box(visual, Vector3(1.15, 0.12, 0.78), Vector3(-1.3, 0.26, 0.38), light)
			_add_box(visual, Vector3(1.15, 0.12, 0.78), Vector3(1.3, 0.26, 0.38), light)
			_add_box(visual, Vector3(0.12, 0.85, 0.7), Vector3(0, 0.55, -1.28), dark)
			for ex in [-0.58, 0.58]:
				var engine := _add_cylinder(visual, 0.23, 0.28, 0.95, Vector3(ex, 0.25, -0.9), dark)
				engine.rotation_degrees = Vector3(90, 0, 0)
				_add_sphere(visual, 0.16, Vector3(ex, 0.25, -1.4), light)
		"worker":
			# 矿脉工人：矿镐、背篓与安全帽，体型明显小于战斗单位
			_add_cylinder(visual, 0.42, 0.54, 1.25, Vector3(0, 0.78, 0), mat)
			_add_sphere(visual, 0.38, Vector3(0, 1.72, 0), light)
			_add_box(visual, Vector3(0.72, 0.92, 0.48), Vector3(0, 1.05, -0.58), dark)
			_add_box(visual, Vector3(0.13, 1.5, 0.13), Vector3(-0.58, 1.25, 0.32), dark)
			_add_box(visual, Vector3(0.72, 0.17, 0.2), Vector3(-0.58, 2.0, 0.32), light)
			_add_box(visual, Vector3(0.8, 0.16, 0.55), Vector3(0, 2.08, 0), dark)
	_build_attack_flash()

func _build_attack_flash() -> void:
	var flash_pos := Vector3(0.0, 1.8, 1.0)
	var flash_radius: float = 0.24
	match unit_type:
		"melee":
			flash_pos = Vector3(1.02, 1.9, 0.72)
			flash_radius = 0.3
		"ranged":
			flash_pos = Vector3(0.64, 1.46, 2.42)
			flash_radius = 0.22
		"siege":
			flash_pos = Vector3(0.0, 2.46, 2.18)
			flash_radius = 0.38
		"scout":
			flash_pos = Vector3(0.0, 1.62, 1.66)
			flash_radius = 0.2
		"support":
			flash_pos = Vector3(0.0, 2.42, 0.86)
			flash_radius = 0.27
		"air":
			flash_pos = Vector3(0.0, 0.36, 1.86)
			flash_radius = 0.26
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_color = Color(1.0, 0.92, 0.62)
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.emission_enabled = true
	flash_mat.emission = Color(1.0, 0.78, 0.32) * 2.2
	attack_flash = _add_sphere(visual, flash_radius, flash_pos, flash_mat)
	attack_flash.name = "AttackFlash"
	attack_flash.visible = false

func _add_torus(parent: Node3D, inner_radius: float, outer_radius: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = inner_radius
	torus.outer_radius = outer_radius
	torus.rings = 28
	torus.ring_segments = 8
	m.mesh = torus
	m.position = pos
	m.scale.y = clampf(height / maxf(outer_radius - inner_radius, 0.01), 0.08, 1.0)
	m.material_override = mat
	parent.add_child(m)
	return m

func _add_ring(col: Color) -> void:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 1.15
	torus.outer_radius = 1.38
	torus.rings = 24
	torus.ring_segments = 6
	ring.mesh = torus
	ring.position.y = -HOVER_HEIGHT + 0.1 if flying else 0.1
	ring.scale = Vector3(1, 0.15, 1)
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = col.lightened(0.1)
	rmat.emission_enabled = true
	rmat.emission = col * 0.35
	ring.material_override = rmat
	visual.add_child(ring)

func _add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	m.mesh = mesh
	m.position = pos
	m.material_override = mat
	parent.add_child(m)
	return m

func _add_cylinder(parent: Node3D, top_r: float, bottom_r: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bottom_r
	mesh.height = height
	m.mesh = mesh
	m.position = pos
	m.material_override = mat
	parent.add_child(m)
	return m

func _add_sphere(parent: Node3D, r: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = r
	mesh.height = r * 2.0
	m.mesh = mesh
	m.position = pos
	m.material_override = mat
	parent.add_child(m)
	return m

func order_move_to(dest: Vector3, move_mode: String = "move", pass_enemies: bool = false) -> void:
	order_mode = move_mode
	order_dest = Vector3(dest.x, 0.0, dest.z)
	order_target = null
	passive = pass_enemies
	target = null
	clear_path()
	repath_timer = 0.0

func order_move_along(points: Array[Vector3], move_mode: String = "move", pass_enemies: bool = false) -> void:
	if points.is_empty():
		return
	order_mode = move_mode
	order_dest = Vector3(points[points.size() - 1].x, 0.0, points[points.size() - 1].z)
	order_target = null
	passive = pass_enemies
	target = null
	clear_path()
	order_path = points.duplicate()
	order_path_index = 0
	repath_timer = 0.0

func order_attack_move(dest: Vector3) -> void:
	order_move_to(dest, "attack_move", false)

func order_attack_target(enemy: Entity) -> void:
	if enemy == null or not enemy.alive:
		return
	order_mode = "attack_target"
	order_target = enemy
	passive = false
	target = enemy
	clear_path()
	repath_timer = 0.0

func order_hold_at(pos: Vector3) -> void:
	order_mode = "hold"
	order_dest = Vector3(pos.x, 0.0, pos.z)
	home_pos = order_dest
	order_target = null
	target = null
	passive = false
	clear_path()
	repath_timer = 0.0

func order_work_at(pos: Vector3) -> void:
	# Posted worker walks to its vein and stays there. The income bonus comes
	# from the assignment itself, so travel time never changes the math.
	order_mode = "work"
	order_dest = Vector3(pos.x, 0.0, pos.z)
	home_pos = order_dest
	order_target = null
	target = null
	passive = true
	clear_path()
	repath_timer = 0.0

func clear_path() -> void:
	path.clear()
	path_index = 0
	order_path.clear()
	order_path_index = 0
	has_path_goal = false

func _process_step(dt: float) -> void:
	if not alive:
		return
	attack_cd = maxf(0.0, attack_cd - dt)
	heal_cd = maxf(0.0, heal_cd - dt)
	debuff_cd = maxf(0.0, debuff_cd - dt)
	debuff_timer = maxf(0.0, debuff_timer - dt)
	if debuff_timer <= 0.0:
		self_debuff_strength = 0.0
	repath_timer = maxf(0.0, repath_timer - dt)
	attack_kick = maxf(0.0, attack_kick - dt * 1.7)
	_update_support(dt)
	_update_target(dt)
	_update_actions(dt)
	_update_attack_visual()

func _update_support(dt: float) -> void:
	if heal_amount > 0.0 and heal_cd <= 0.0:
		var ally: Unit = game.find_heal_target(self, heal_range)
		if ally != null:
			ally.hp = minf(ally.max_hp, ally.hp + heal_amount)
			heal_cd = heal_cooldown
			game.spawn_effect_line(global_position, ally.global_position, Color(0.3, 1.0, 0.55))
			game.spawn_support_target_effect(ally, "heal")
		else:
			heal_cd = SUPPORT_RETRY_INTERVAL
	if debuff_amount > 0.0 and debuff_cd <= 0.0:
		var enemy: Unit = game.find_debuff_target(self, debuff_range)
		if enemy != null:
			enemy.apply_debuff(debuff_duration, debuff_amount)
			debuff_cd = debuff_cooldown
			game.spawn_effect_line(global_position, enemy.global_position, Color(0.75, 0.4, 1.0))
			game.spawn_support_target_effect(enemy, "debuff")
		else:
			debuff_cd = SUPPORT_RETRY_INTERVAL

func apply_debuff(duration: float, amount: float) -> void:
	debuff_timer = maxf(debuff_timer, duration)
	self_debuff_strength = maxf(self_debuff_strength, amount)

func damage_factor() -> float:
	return 1.0 - self_debuff_strength

func _update_target(_dt: float) -> void:
	target_scan_timer -= _dt
	# No target acquisition for workers, even if something calls attack_target.
	if is_worker():
		target = null
		order_target = null
		return
	if passive:
		if order_mode != "attack_target":
			target = null
		return
	if target != null:
		if not is_instance_valid(target) or not target.alive:
			target = null
		elif is_creep and _horizontal_dist(target.get_horizontal_position()) > leash_radius:
			target = null
		elif target.is_air() and not can_attack_air:
			target = null
		elif order_mode != "attack_target" and _horizontal_dist(target.get_horizontal_position()) > maxf(aggro + 3.0, atk_range + 3.0):
			target = null
	if target == null and order_mode == "attack_target":
		if order_target != null and is_instance_valid(order_target) and order_target.alive:
			target = order_target
		else:
			order_target = null
			order_mode = "idle"
	if target == null and order_mode != "attack_target" and target_scan_timer <= 0.0:
		target_scan_timer = SCAN_INTERVAL
		target = game.find_nearest_enemy(self, maxf(aggro, atk_range + 2.0), can_attack_air, true)
		if target != null and target.is_air() and not can_attack_air:
			target = null
		if target != null and is_creep and _horizontal_dist(target.get_horizontal_position()) > leash_radius:
			target = null

func _update_actions(dt: float) -> void:
	if target != null and is_instance_valid(target) and target.alive and not passive:
		var d := _horizontal_dist(target.get_horizontal_position())
		if target.is_air() and not can_attack_air:
			target = null
		elif d <= atk_range + target.radius + 0.15:
			_face_point(target.get_horizontal_position())
			if attack_cd <= 0.0:
				_do_attack(target)
		else:
			_move_toward(target.get_horizontal_position(), dt, true)
		_update_vertical_position()
		return

	match order_mode:
		"hold":
			if _horizontal_dist(home_pos) > 1.2:
				_move_toward(home_pos, dt, false)
			_update_vertical_position()
		"work":
			if assigned_node == null or not is_instance_valid(assigned_node):
				# Lost its vein (released/captured/destroyed): wait for a new posting.
				order_mode = "hold"
				home_pos = get_horizontal_position()
			elif _horizontal_dist(home_pos) > 1.2:
				_move_toward(home_pos, dt, false)
			_update_vertical_position()
		"move", "attack_move", "scout", "retreat":
			var arrived := _horizontal_dist(order_dest) < 0.9
			if not arrived:
				_move_toward(order_dest, dt, false)
			else:
				order_mode = "hold" if is_creep else "idle"
				passive = false
			_update_vertical_position()
		"idle":
			if is_creep:
				order_mode = "hold"
			_update_vertical_position()
		"attack_target":
			_update_vertical_position()
		_:
			_update_vertical_position()

func _do_attack(enemy: Entity) -> void:
	attack_cd = atk_interval
	attack_kick = 0.24
	_face_point(enemy.get_horizontal_position())
	game.unit_perform_attack(self, enemy)

func _update_attack_visual() -> void:
	if visual == null:
		return
	var base_y: float = HOVER_HEIGHT if flying else 0.0
	visual.position = Vector3(0.0, base_y, -attack_kick)
	if attack_flash != null:
		attack_flash.visible = attack_cd > maxf(0.0, atk_interval - 0.28)

func _face_point(world_point: Vector3) -> void:
	if visual == null:
		return
	var dx: float = world_point.x - global_position.x
	var dz: float = world_point.z - global_position.z
	if absf(dx) + absf(dz) > 0.0001:
		visual.rotation.y = atan2(dx, dz)

func _move_toward(goal: Vector3, dt: float, chasing: bool) -> void:
	var goal_xz := Vector3(goal.x, 0.0, goal.z)
	# Special orders can attach an explicit detour (for example, a scout routing
	# around an enemy it spotted, or an air harass wave curving around the main
	# enemy army). Follow those waypoints for both ground and flying units before
	# falling back to straight-line / flow-field movement.
	if not chasing and not order_path.is_empty():
		var pos_detour: Vector3 = get_horizontal_position()
		while order_path_index < order_path.size():
			var waypoint: Vector3 = order_path[order_path_index]
			var to_waypoint: Vector3 = Vector3(waypoint.x - pos_detour.x, 0.0, waypoint.z - pos_detour.z)
			var waypoint_dist: float = to_waypoint.length()
			if waypoint_dist <= 0.1:
				order_path_index += 1
				continue
			var waypoint_step: Vector3 = to_waypoint / waypoint_dist * minf(speed * dt, waypoint_dist)
			global_position.x += waypoint_step.x
			global_position.z += waypoint_step.z
			_face_point(waypoint)
			if waypoint_step.length() >= waypoint_dist - 0.001:
				order_path_index += 1
			break
		if order_path_index >= order_path.size():
			order_path.clear()
			order_path_index = 0
		return

	if flying:
		var pos := get_horizontal_position()
		var to := goal_xz - pos
		var dist := to.length()
		if dist > 0.05:
			var step_len := minf(speed * dt, dist)
			var new_pos := pos + to / dist * step_len
			global_position.x = new_pos.x
			global_position.z = new_pos.z
			_face_point(goal_xz)
		return


	# Ground orders share a flow field with every other unit heading to the same
	# cell. This keeps a group on one corridor instead of letting each unit
	# weave around nearby allies with its own A* path.
	if not chasing:
		var m: MapData = game.map_data
		var current_cell: Vector2i = m.world_to_cell(global_position)
		var goal_cell: Vector2i = m.world_to_cell(goal_xz)
		var unit_pos: Vector3 = get_horizontal_position()
		if m.is_walkable(goal_cell) and current_cell == goal_cell:
			var to_goal := Vector3(goal_xz.x - unit_pos.x, 0.0, goal_xz.z - unit_pos.z)
			var goal_dist: float = to_goal.length()
			if goal_dist > 0.05:
				var step_goal := to_goal / goal_dist * minf(speed * dt, goal_dist)
				global_position.x += step_goal.x
				global_position.z += step_goal.z
				_face_point(goal_xz)
			return
		var next_cell: Vector2i = m.flow_next_cell(current_cell, goal_cell)
		if next_cell.x >= 0:
			var wp: Vector3 = m.cell_to_world(next_cell, false)
			var to_wp := Vector3(wp.x - unit_pos.x, 0.0, wp.z - unit_pos.z)
			var wp_dist: float = to_wp.length()
			if wp_dist > 0.01:
				var step: Vector3 = to_wp / wp_dist * minf(speed * dt, wp_dist)
				global_position.x += step.x
				global_position.z += step.z
				_face_point(wp)
				return
	# Fallback for targets that cannot be reached by the flow field (for example
	# an enemy building's occupied cell) and for chasing moving targets.
	if not has_path_goal or path_goal.distance_to(goal_xz) > 2.0 or repath_timer <= 0.0:
		_repath(goal_xz)
		if path.size() == 0:
			return
	if path_index >= path.size():
		if chasing:
			_repath(goal_xz)
		return
	var remaining := speed * dt
	while remaining > 0.0 and path_index < path.size():
		var wp := path[path_index]
		var pos := get_horizontal_position()
		var to_wp := Vector3(wp.x - pos.x, 0.0, wp.z - pos.z)
		var dist := to_wp.length()
		if dist <= 0.05:
			path_index += 1
			continue
		if dist <= remaining:
			global_position.x = wp.x
			global_position.z = wp.z
			remaining -= dist
			path_index += 1
		else:
			var step := to_wp / dist * remaining
			global_position.x += step.x
			global_position.z += step.z
			remaining = 0.0
	_face_point(goal_xz)

func _repath(goal_xz: Vector3) -> void:
	path.clear()
	path_index = 0
	path_goal = goal_xz
	has_path_goal = true
	repath_timer = REPATH_INTERVAL
	var m: MapData = game.map_data
	var start_cell := m.world_to_cell(global_position)
	var goal_cell := m.world_to_cell(goal_xz)
	var cells_path: Array[Vector2i] = m.find_path(start_cell, goal_cell, flying)
	if cells_path.size() == 0:
		return
	for c in cells_path:
		var w: Vector3 = m.cell_to_world(c, false)
		path.append(w)
	path_index = 1 if path.size() > 1 else 0

func _horizontal_dist(other: Vector3) -> float:
	var p := get_horizontal_position()
	return Vector2(p.x - other.x, p.z - other.z).length()

func _update_vertical_position() -> void:
	var p := global_position
	global_position.y = _desired_y(p)

func _on_death() -> void:
	pass

func take_damage(amount: float, source: Node = null) -> void:
	super.take_damage(amount, source)

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		pass

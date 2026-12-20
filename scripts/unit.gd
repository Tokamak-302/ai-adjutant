class_name Unit
extends Entity

const HOVER_HEIGHT := 2.4
const REPATH_INTERVAL := 2.0
const SCAN_INTERVAL := 0.25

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
var path_goal: Vector3 = Vector3.ZERO
var repath_timer: float = 0.0
var has_path_goal: bool = false
var visual: Node3D = null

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
			_add_box(visual, Vector3(1.5, 1.8, 1.2), Vector3(0, 0.95, 0), mat)
			_add_sphere(visual, 0.5, Vector3(0, 2.15, 0), light)
			_add_box(visual, Vector3(0.35, 1.5, 1.5), Vector3(-0.95, 1.0, 0.05), dark)
			_add_box(visual, Vector3(0.18, 2.3, 0.18), Vector3(0.95, 1.2, 0.3), light)
			_add_box(visual, Vector3(0.7, 0.16, 0.22), Vector3(0.95, 2.2, 0.3), light)
		"ranged":
			_add_cylinder(visual, 0.6, 0.72, 1.8, Vector3(0, 0.95, 0), mat)
			_add_sphere(visual, 0.48, Vector3(0, 2.08, 0), light)
			_add_box(visual, Vector3(0.22, 0.22, 1.7), Vector3(0.75, 1.35, 0.45), dark)
			_add_box(visual, Vector3(0.35, 0.4, 0.35), Vector3(0.75, 1.55, 1.25), dark)
		"siege":
			_add_box(visual, Vector3(2.0, 1.25, 1.9), Vector3(0, 0.62, 0), mat)
			_add_cylinder(visual, 0.4, 0.48, 2.2, Vector3(0.1, 1.65, -0.2), dark)
			var tube := _add_cylinder(visual, 0.22, 0.22, 2.4, Vector3(0.1, 1.9, 0.75), light)
			tube.rotation_degrees = Vector3(-55, 0, 0)
			_add_box(visual, Vector3(0.45, 0.45, 0.45), Vector3(-0.65, 1.4, 0), dark)
			_add_box(visual, Vector3(0.45, 0.45, 0.45), Vector3(0.65, 1.4, 0), dark)
		"scout":
			_add_box(visual, Vector3(2.1, 0.8, 0.9), Vector3(0, 1.1, 0), mat)
			_add_box(visual, Vector3(0.75, 0.75, 0.75), Vector3(1.05, 1.65, 0), light)
			var ear := _add_cylinder(visual, 0.0, 0.32, 0.7, Vector3(0.85, 2.25, 0.25), dark)
			ear.rotation_degrees = Vector3(0, 0, 0)
			var ear2 := _add_cylinder(visual, 0.0, 0.32, 0.7, Vector3(0.85, 2.25, -0.25), dark)
			ear2.rotation_degrees = Vector3(0, 0, 0)
			_add_box(visual, Vector3(0.2, 1.25, 0.2), Vector3(-0.75, 0.7, 0.4), dark)
			_add_box(visual, Vector3(0.2, 1.25, 0.2), Vector3(-0.75, 0.7, -0.4), dark)
			_add_box(visual, Vector3(1.0, 0.18, 0.18), Vector3(-1.2, 1.15, 0), light)
		"support":
			_add_cylinder(visual, 0.4, 0.85, 1.9, Vector3(0, 0.95, 0), mat)
			_add_sphere(visual, 0.52, Vector3(0, 2.15, 0), light)
			_add_box(visual, Vector3(0.14, 2.7, 0.14), Vector3(-0.9, 1.35, 0.1), dark)
			_add_sphere(visual, 0.3, Vector3(-0.9, 2.85, 0.1), light)
			_add_box(visual, Vector3(0.45, 0.8, 0.05), Vector3(0.1, 2.3, 0.45), dark)
		"air":
			_add_box(visual, Vector3(1.3, 0.7, 2.4), Vector3(0, 0.0, 0), mat)
			_add_box(visual, Vector3(0.8, 0.55, 0.85), Vector3(0, 0.45, 1.15), light)
			var wing_l := _add_box(visual, Vector3(2.3, 0.12, 1.2), Vector3(-1.6, 0.15, -0.1), dark)
			wing_l.rotation_degrees = Vector3(0, 0, 18)
			var wing_r := _add_box(visual, Vector3(2.3, 0.12, 1.2), Vector3(1.6, 0.15, -0.1), dark)
			wing_r.rotation_degrees = Vector3(0, 0, -18)
			_add_box(visual, Vector3(0.12, 0.12, 1.6), Vector3(0, 0.55, -1.3), dark)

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

func clear_path() -> void:
	path.clear()
	path_index = 0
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
	_update_support(dt)
	_update_target(dt)
	_update_actions(dt)

func _update_support(dt: float) -> void:
	if heal_amount > 0.0 and heal_cd <= 0.0:
		var ally: Unit = game.find_heal_target(self, heal_range)
		if ally != null:
			ally.hp = minf(ally.max_hp, ally.hp + heal_amount)
			heal_cd = heal_cooldown
			game.spawn_effect_line(global_position, ally.global_position, Color(0.3, 1.0, 0.55))
	if debuff_amount > 0.0 and debuff_cd <= 0.0:
		var enemy: Unit = game.find_debuff_target(self, debuff_range)
		if enemy != null:
			enemy.apply_debuff(debuff_duration, debuff_amount)
			debuff_cd = debuff_cooldown
			game.spawn_effect_line(global_position, enemy.global_position, Color(0.75, 0.4, 1.0))

func apply_debuff(duration: float, amount: float) -> void:
	debuff_timer = maxf(debuff_timer, duration)
	self_debuff_strength = maxf(self_debuff_strength, amount)

func damage_factor() -> float:
	return 1.0 - self_debuff_strength

func _update_target(_dt: float) -> void:
	target_scan_timer -= _dt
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
		elif order_mode != "attack_target" and _horizontal_dist(target.get_horizontal_position()) > maxf(aggro + 3.0, 10.0):
			target = null
	if target == null and order_mode == "attack_target":
		if order_target != null and is_instance_valid(order_target) and order_target.alive:
			target = order_target
		else:
			order_target = null
			order_mode = "idle"
	if target == null and order_mode != "attack_target" and target_scan_timer <= 0.0:
		target_scan_timer = SCAN_INTERVAL
		target = game.find_nearest_enemy(self, aggro, can_attack_air, true)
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
	game.unit_perform_attack(self, enemy)

func _move_toward(goal: Vector3, dt: float, chasing: bool) -> void:
	var goal_xz := Vector3(goal.x, 0.0, goal.z)
	if flying:
		var pos := get_horizontal_position()
		var to := goal_xz - pos
		var dist := to.length()
		if dist > 0.05:
			var step_len := minf(speed * dt, dist)
			var new_pos := pos + to / dist * step_len
			global_position.x = new_pos.x
			global_position.z = new_pos.z
		return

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

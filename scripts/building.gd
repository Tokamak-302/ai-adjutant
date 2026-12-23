class_name Building
extends Entity

var building_kind: String = "hq"
# Production group id for barracks (see GameData.BARRACK_GROUPS); not a unit id.
var barracks_type: String = ""
var top_left: Vector2i = Vector2i.ZERO
var constructing: bool = true
var build_progress: float = 0.0
var build_time: float = 30.0
var upgrade_level: int = 0
var upgrading: bool = false
var upgrade_timer: float = 0.0
var upgrade_total: float = 20.0
var queue_units: Array[String] = []
var train_progress: float = 0.0
var train_total: float = 0.0
var rally_point: Vector3 = Vector3.ZERO
var has_rally_point: bool = false
var attack_cd: float = 0.0
var target: Entity = null
var target_scan_timer: float = 0.0
var atk_damage: float = 0.0
var atk_range: float = 0.0
var atk_interval: float = 1.2
var vision: float = 0.0
var visual: Node3D = null
var status_light: MeshInstance3D = null
var build_ring: MeshInstance3D = null
var warp_root: Node3D = null
var warp_column: MeshInstance3D = null
var hq_cell: Vector2i = Vector2i.ZERO

const BUILD_START_HP_RATIO := 0.10
const BUILD_VISUAL_SCALE := 0.9
const WARP_DISK_SHADER := preload("res://shaders/warp_disk.gdshader")
const WARP_COLUMN_SHADER := preload("res://shaders/warp_column.gdshader")
var _warp_disk_mat: ShaderMaterial = null
var _warp_column_mat: ShaderMaterial = null
var _warp_materials: Array[StandardMaterial3D] = []
var _warp_orbit_rings: Array[MeshInstance3D] = []
var _warp_column_height: float = 0.0

func setup(p_game: Node, p_team: int, kind: String, p_top_left: Vector2i, p_barracks_type: String = "") -> void:
	game = p_game
	team = p_team
	building_kind = kind
	barracks_type = GameData.barracks_group_for_value(p_barracks_type) if kind == "barracks" else ""
	top_left = p_top_left
	cell = p_top_left
	is_building_entity = true
	entity_type = kind
	var center: Vector3 = game.map_data.footprint_center(kind, top_left)
	center.y = game.map_data.height_at_world(center)
	position = center
	name = "Building_%s_%d_%d_%d" % [kind, team, top_left.x, top_left.y]
	match kind:
		"hq":
			max_hp = float(GameData.HQ["hp"])
			radius = float(GameData.HQ["radius"])
			build_time = float(GameData.HQ["build_time"])
			entity_label = String(GameData.HQ["name"])
			hq_cell = top_left
			atk_damage = float(GameData.HQ["damage"])
			atk_range = float(GameData.HQ["range"])
			atk_interval = float(GameData.HQ["interval"])
			vision = GameData.HQ_VISION_RADIUS
		"barracks":
			max_hp = float(GameData.BARRACKS["hp"])
			radius = float(GameData.BARRACKS["radius"])
			build_time = float(GameData.BARRACKS["build_time"])
			entity_label = GameData.barracks_group_name(barracks_type)
			vision = GameData.BUILDING_VISION_RADIUS
		"tower":
			max_hp = float(GameData.TOWER["hp"])
			radius = float(GameData.TOWER["radius"])
			build_time = float(GameData.TOWER["build_time"])
			entity_label = String(GameData.TOWER["name"])
			atk_damage = float(GameData.TOWER["damage"])
			atk_range = float(GameData.TOWER["range"])
			atk_interval = float(GameData.TOWER["interval"])
			vision = GameData.BUILDING_VISION_RADIUS
	radius *= BUILD_VISUAL_SCALE
	if constructing:
		hp = max_hp * BUILD_START_HP_RATIO
	else:
		hp = max_hp
	_build_visual()
	game.map_data.set_footprint(kind, top_left, team + 1)

func _build_visual() -> void:
	if game != null and not game.visual_enabled:
		visual = null
		return
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	var col := GameData.team_color(team)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col.darkened(0.1)
	mat.roughness = 0.65
	var roof := StandardMaterial3D.new()
	roof.albedo_color = col.lightened(0.25)
	roof.roughness = 0.5
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.42, 0.43, 0.44)
	stone.roughness = 0.95
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(0.2, 0.2, 0.2)
	glow.emission_enabled = true
	glow.emission = Color(0, 0, 0)
	var beacon := StandardMaterial3D.new()
	beacon.albedo_color = col.lightened(0.32)
	beacon.emission_enabled = true
	beacon.emission = col * 1.6
	beacon.roughness = 0.4
	var gold := StandardMaterial3D.new()
	gold.albedo_color = Color(0.76, 0.62, 0.30)
	gold.metallic = 0.35
	gold.roughness = 0.45

	match building_kind:
		"hq":
			# Headquarters: round tiered citadel with a tall conical roof, spire,
			# corner pylons and team-colored beacon orbs. Its silhouette is tall
			# and vertical, unlike the long low barracks halls and slim towers.
			_add_cylinder(4.4, 4.8, 0.5, Vector3(0, 0.25, 0), stone)
			_add_cylinder(3.7, 4.1, 0.7, Vector3(0, 0.85, 0), mat)
			_add_cylinder(3.0, 3.4, 0.7, Vector3(0, 1.55, 0), roof)
			_add_cylinder(2.1, 2.5, 3.2, Vector3(0, 3.4, 0), mat)
			_add_cylinder(2.6, 2.6, 0.28, Vector3(0, 4.85, 0), gold)
			_add_cylinder(0.18, 3.1, 2.4, Vector3(0, 7.1, 0), roof)
			_add_cylinder(0.12, 0.12, 2.6, Vector3(0, 9.4, 0), gold)
			_add_sphere(0.42, Vector3(0, 10.95, 0), beacon)
			for px in [-2.85, 2.85]:
				for pz in [-2.85, 2.85]:
					_add_cylinder(0.32, 0.42, 1.9, Vector3(px, 1.45, pz), mat)
					_add_cylinder(0.46, 0.46, 0.22, Vector3(px, 2.5, pz), gold)
					_add_sphere(0.22, Vector3(px, 2.75, pz), beacon)
			# Hanging banners and a bright entrance core make the HQ read as the
			# main command building from any camera angle.
			_add_box(Vector3(0.16, 1.5, 0.8), Vector3(2.48, 3.4, 0), roof)
			_add_box(Vector3(0.16, 1.5, 0.8), Vector3(-2.48, 3.4, 0), roof)
			_add_box(Vector3(0.8, 1.5, 0.16), Vector3(0, 3.4, 2.48), roof)
			_add_box(Vector3(0.8, 1.5, 0.16), Vector3(0, 3.4, -2.48), roof)
			_add_box(Vector3(1.7, 2.3, 0.35), Vector3(0, 1.3, 2.55), stone)
			_add_box(Vector3(1.1, 1.8, 0.18), Vector3(0, 1.2, 2.78), roof)
			_add_sphere(0.34, Vector3(0, 3.15, 2.5), beacon)
		"barracks":
			# Barracks: long low gabled hall with a front awning, type-colored
			# circular emblem, side flag and training-yard silhouette.
			_add_box(Vector3(7.2, 0.5, 5.4), Vector3(0, 0.25, 0), stone)
			_add_box(Vector3(6.0, 2.3, 4.1), Vector3(0, 1.55, 0), mat)
			var roof_mesh := PrismMesh.new()
			roof_mesh.size = Vector3(6.6, 1.7, 4.7)
			roof_mesh.left_to_right = 0.5
			var roof_node := MeshInstance3D.new()
			roof_node.mesh = roof_mesh
			roof_node.position = Vector3(0, 3.55, 0)
			roof_node.material_override = roof
			visual.add_child(roof_node)
			_add_box(Vector3(2.6, 0.22, 1.2), Vector3(0, 2.85, 2.45), roof)
			_add_cylinder(0.13, 0.13, 2.4, Vector3(-0.95, 1.45, 2.75), stone)
			_add_cylinder(0.13, 0.13, 2.4, Vector3(0.95, 1.45, 2.75), stone)
			var group_units: Array = GameData.barracks_group_units(barracks_type)
			var first_unit: String = String(group_units[0]) if not group_units.is_empty() else ""
			var bcol := GameData.UNITS.get(first_unit, {}).get("color", col) as Color
			var bmat := StandardMaterial3D.new()
			bmat.albedo_color = bcol
			bmat.emission_enabled = true
			bmat.emission = bcol * 0.45
			_add_cylinder(0.5, 0.5, 0.32, Vector3(0, 1.55, 2.12), bmat)
			_add_cylinder(0.55, 0.55, 0.12, Vector3(0, 1.55, 2.1), gold)
			_add_cylinder(0.07, 0.07, 4.2, Vector3(-2.75, 2.6, -2.15), gold)
			_add_box(Vector3(0.08, 1.15, 1.7), Vector3(-2.75, 4.0, -3.0), roof)
			# Training yard dummies: small type-colored barrels at the front.
			for sx in [-2.25, 2.25]:
				_add_cylinder(0.3, 0.38, 0.8, Vector3(sx, 0.65, 2.35), bmat)
		"tower":
			_add_cylinder(2.0, 2.3, 1.0, Vector3(0, 0.5, 0), stone)
			_add_cylinder(1.15, 1.5, 3.4, Vector3(0, 2.6, 0), mat)
			_add_cylinder(1.6, 1.25, 0.9, Vector3(0, 4.7, 0), roof)
			_add_cylinder(0.5, 0.5, 1.0, Vector3(0, 5.6, 0), roof)

	status_light = MeshInstance3D.new()
	var light_mesh := SphereMesh.new()
	light_mesh.radius = 0.28
	light_mesh.height = 0.56
	status_light.mesh = light_mesh
	var light_height: float = 5.2
	if building_kind == "hq":
		light_height = 11.6
	elif building_kind == "barracks":
		light_height = 5.4
	status_light.position = Vector3(0, light_height, 0)
	status_light.material_override = glow
	visual.add_child(status_light)
	_update_status_light()
	if constructing:
		# Warp-in: the structure materializes from a bright energy column while
		# three rings orbit and a rune disk spins on the ground.
		visual.scale = Vector3(0.18, 0.06, 0.18) * BUILD_VISUAL_SCALE
		var ring_radius: float = 4.7
		if building_kind == "barracks":
			ring_radius = 4.2
		elif building_kind == "tower":
			ring_radius = 2.2
		_create_warp_effect(col, ring_radius, light_height)
		_collect_warp_materials()
		_set_warp_alpha(0.10)

func _add_box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	m.mesh = mesh
	m.position = pos
	m.material_override = mat
	visual.add_child(m)
	return m

func _add_cylinder(top_r: float, bottom_r: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bottom_r
	mesh.height = height
	m.mesh = mesh
	m.position = pos
	m.material_override = mat
	visual.add_child(m)
	return m

func _add_sphere(radius: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	m.mesh = mesh
	m.position = pos
	m.material_override = mat
	visual.add_child(m)
	return m

func _create_warp_effect(col: Color, ring_radius: float, light_height: float) -> void:
	warp_root = Node3D.new()
	warp_root.name = "WarpIn"
	add_child(warp_root)
	_warp_column_height = light_height + 2.2
	var tint: Color = Color(0.24, 0.76, 1.0).lerp(col.lightened(0.3), 0.35)

	# Rune disk projected on the ground.
	_warp_disk_mat = ShaderMaterial.new()
	_warp_disk_mat.shader = WARP_DISK_SHADER
	_warp_disk_mat.set_shader_parameter("tint", tint)
	_warp_disk_mat.set_shader_parameter("progress", 0.0)
	var disk := MeshInstance3D.new()
	disk.name = "WarpDisk"
	var disk_mesh := PlaneMesh.new()
	disk_mesh.size = Vector2(ring_radius * 3.3, ring_radius * 3.3)
	disk.mesh = disk_mesh
	disk.position = Vector3(0.0, 0.17, 0.0)
	disk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disk.material_override = _warp_disk_mat
	warp_root.add_child(disk)

	# Vertical warp column; it collapses as the building finishes materializing.
	_warp_column_mat = ShaderMaterial.new()
	_warp_column_mat.shader = WARP_COLUMN_SHADER
	_warp_column_mat.set_shader_parameter("tint", tint)
	_warp_column_mat.set_shader_parameter("progress", 0.0)
	var column_mesh := CylinderMesh.new()
	column_mesh.top_radius = ring_radius * 0.74
	column_mesh.bottom_radius = ring_radius * 0.94
	column_mesh.height = _warp_column_height
	column_mesh.radial_segments = 24
	column_mesh.rings = 4
	column_mesh.cap_top = false
	column_mesh.cap_bottom = false
	warp_column = MeshInstance3D.new()
	warp_column.name = "WarpColumn"
	warp_column.mesh = column_mesh
	warp_column.position = Vector3(0.0, _warp_column_height * 0.5 + 0.12, 0.0)
	warp_column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	warp_column.material_override = _warp_column_mat
	warp_root.add_child(warp_column)

	# Wide rotating ring plus two smaller orbital halos.
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = tint
	ring_mat.emission_enabled = true
	ring_mat.emission = tint * 2.2
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var ring_torus := TorusMesh.new()
	ring_torus.inner_radius = ring_radius * 0.86
	ring_torus.outer_radius = ring_radius
	ring_torus.rings = 28
	ring_torus.ring_segments = 8
	build_ring = MeshInstance3D.new()
	build_ring.name = "WarpRing"
	build_ring.mesh = ring_torus
	build_ring.position = Vector3(0.0, 0.23, 0.0)
	build_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	build_ring.material_override = ring_mat
	warp_root.add_child(build_ring)
	_warp_orbit_rings.clear()
	for i in range(2):
		var orbit_torus := TorusMesh.new()
		var orbit_radius: float = ring_radius * (0.58 - float(i) * 0.16)
		orbit_torus.inner_radius = orbit_radius * 0.93
		orbit_torus.outer_radius = orbit_radius
		orbit_torus.rings = 22
		orbit_torus.ring_segments = 6
		var orbit := MeshInstance3D.new()
		orbit.name = "WarpOrbit%d" % i
		orbit.mesh = orbit_torus
		orbit.position = Vector3(0.0, 1.1 + float(i) * 1.35, 0.0)
		orbit.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		orbit.material_override = ring_mat
		warp_root.add_child(orbit)
		_warp_orbit_rings.append(orbit)

func _collect_warp_materials() -> void:
	_warp_materials.clear()
	if visual == null:
		return
	var seen: Dictionary = {}
	_collect_warp_materials_recursive(visual, seen)

func _collect_warp_materials_recursive(node: Node, seen: Dictionary) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mat: Material = (child as MeshInstance3D).material_override
			if mat is StandardMaterial3D:
				var standard: StandardMaterial3D = mat as StandardMaterial3D
				var material_id: int = standard.get_instance_id()
				if not seen.has(material_id):
					seen[material_id] = true
					standard.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					_warp_materials.append(standard)
		_collect_warp_materials_recursive(child, seen)

func _set_warp_alpha(alpha: float) -> void:
	for mat in _warp_materials:
		if not is_instance_valid(mat):
			continue
		var color: Color = mat.albedo_color
		color.a = alpha
		mat.albedo_color = color

func _restore_warp_materials() -> void:
	for mat in _warp_materials:
		if not is_instance_valid(mat):
			continue
		var color: Color = mat.albedo_color
		color.a = 1.0
		mat.albedo_color = color
		mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	_warp_materials.clear()

func _update_warp_effect(progress: float, dt: float) -> void:
	if warp_root == null:
		return
	if _warp_disk_mat != null:
		_warp_disk_mat.set_shader_parameter("progress", progress)
	if _warp_column_mat != null:
		_warp_column_mat.set_shader_parameter("progress", progress)
	if warp_column != null:
		var height_scale: float = lerpf(0.16, 1.0, smoothstep(0.0, 1.0, progress))
		warp_column.scale = Vector3(1.0, height_scale, 1.0)
		warp_column.position.y = _warp_column_height * 0.5 * height_scale + 0.12
	if build_ring != null:
		build_ring.rotation.y += dt * (2.2 + progress * 2.5)
	for i in range(_warp_orbit_rings.size()):
		var orbit: MeshInstance3D = _warp_orbit_rings[i]
		if is_instance_valid(orbit):
			var direction: float = 1.0 if i == 0 else -1.0
			orbit.rotation.y += dt * direction * (1.6 + 0.8 * float(i))
			orbit.position.y = 1.1 + float(i) * 1.35 + sin(build_progress * 9.0 + float(i) * 2.0) * 0.25

func _finish_warp_visual() -> void:
	if visual != null:
		visual.scale = Vector3.ONE * BUILD_VISUAL_SCALE
	_restore_warp_materials()
	_warp_disk_mat = null
	_warp_column_mat = null
	warp_column = null
	_warp_orbit_rings.clear()
	build_ring = null
	if warp_root != null:
		warp_root.queue_free()
		warp_root = null

func _update_status_light() -> void:
	if status_light == null:
		return
	var mat := status_light.material_override as StandardMaterial3D
	if mat == null:
		return
	if constructing:
		mat.albedo_color = Color(1.0, 0.55, 0.15)
		mat.emission = Color(1.0, 0.45, 0.1) * 1.5
	elif upgrading:
		mat.albedo_color = Color(1.0, 0.85, 0.25)
		mat.emission = Color(1.0, 0.75, 0.2) * 1.5
	elif building_kind == "barracks" and queue_units.size() > 0:
		mat.albedo_color = Color(0.3, 1.0, 0.45)
		mat.emission = Color(0.2, 0.9, 0.35) * 1.4
	elif building_kind == "hq" and queue_units.size() > 0:
		# HQ is training workers.
		mat.albedo_color = Color(0.35, 0.85, 1.0)
		mat.emission = Color(0.2, 0.65, 1.0) * 1.4
	else:
		mat.albedo_color = Color(0.25, 0.26, 0.26)
		mat.emission = Color(0, 0, 0)

func is_active() -> bool:
	return alive and not constructing

func income_multiplier() -> float:
	return 1.0 + 0.25 * float(upgrade_level)

func get_next_upgrade_cost() -> float:
	if upgrade_level >= GameData.HQ["upgrade_costs"].size():
		return -1.0
	return float(GameData.HQ["upgrade_costs"][upgrade_level])

func get_barracks_group() -> String:
	return barracks_type

func add_train_order(unit_type: String) -> bool:
	if not GameData.UNITS.has(unit_type):
		return false
	var is_worker := GameData.is_worker_type(unit_type)
	if building_kind == "hq":
		# HQ only trains economy workers.
		if not is_worker:
			return false
	elif building_kind == "barracks":
		# Barracks keep the combat roster; workers are an HQ product. Each
		# barracks group may train only the two units assigned to it.
		if is_worker or not GameData.can_barracks_train(barracks_type, unit_type):
			return false
	else:
		return false
	queue_units.append(unit_type)
	if queue_units.size() == 1:
		train_total = float(GameData.unit_stats(unit_type).get("train_time", 15.0))
		train_progress = 0.0
	_update_status_light()
	return true

func _process_step(dt: float) -> void:
	if not alive:
		return
	if constructing:
		build_progress = minf(1.0, build_progress + dt / maxf(0.01, build_time))
		# Construction is a real vulnerable state: hit points grow from 10% to 100%.
		# Damage taken during construction is not undone by the growth.
		var build_hp_rate: float = max_hp * (1.0 - BUILD_START_HP_RATIO) / maxf(0.01, build_time)
		hp = minf(max_hp, hp + build_hp_rate * dt)
		if visual != null:
			var warp_t: float = smoothstep(0.0, 1.0, build_progress)
			var s: float = lerpf(0.18, 1.0, warp_t)
			var sy: float = lerpf(0.06, 1.0, warp_t)
			visual.scale = Vector3(s, sy, s) * BUILD_VISUAL_SCALE
			_set_warp_alpha(lerpf(0.10, 1.0, smoothstep(0.0, 0.86, build_progress)))
			_update_warp_effect(build_progress, dt)
		if build_progress >= 1.0:
			constructing = false
			_finish_warp_visual()
			_update_status_light()
			game.on_building_complete(self)
		return

	if hp < max_hp:
		hp = minf(max_hp, hp + maxf(1.5, max_hp * 0.0025) * dt)

	if upgrading:
		upgrade_timer -= dt
		if upgrade_timer <= 0.0:
			upgrading = false
			upgrade_level += 1
			upgrade_timer = 0.0
			_update_status_light()
			game.on_hq_upgraded(self)

	if building_kind == "barracks" or building_kind == "hq":
		_update_production(dt)
	if building_kind == "tower" or building_kind == "hq":
		_update_tower(dt)

func _update_production(dt: float) -> void:
	if queue_units.is_empty():
		return
	var next_unit: String = String(queue_units[0])
	var is_worker := GameData.is_worker_type(next_unit)
	if not is_worker and game.get_team_unit_count(team) >= GameData.UNIT_CAP:
		return
	train_total = float(GameData.unit_stats(next_unit).get("train_time", 15.0))
	train_progress += dt
	if train_progress >= train_total:
		var completed: String = String(queue_units.pop_front())
		train_progress = 0.0
		if is_worker:
			# HQ-born workers start idle; the AI/Game assignment step posts them.
			game.spawn_unit_from_hq(self, completed)
		else:
			game.spawn_unit_from_barracks(self, completed)
		if queue_units.size() > 0:
			train_total = float(GameData.unit_stats(queue_units[0]).get("train_time", 15.0))
		_update_status_light()

func _update_tower(dt: float) -> void:
	attack_cd = maxf(0.0, attack_cd - dt)
	target_scan_timer -= dt
	if target != null:
		if not is_instance_valid(target) or not target.alive or horizontal_distance_to(target) > atk_range + target.radius:
			target = null
	if target == null and target_scan_timer <= 0.0:
		target_scan_timer = 0.25
		target = game.find_nearest_enemy(self, atk_range, true, false)
	if target != null and horizontal_distance_to(target) <= atk_range + target.radius:
		if attack_cd <= 0.0:
			attack_cd = atk_interval
			game.building_perform_attack(self, target)

func finish_now() -> void:
	constructing = false
	build_progress = 1.0
	hp = max_hp
	_finish_warp_visual()
	_update_status_light()

func start_upgrade() -> bool:
	if building_kind != "hq" or constructing or upgrading:
		return false
	if upgrade_level >= GameData.HQ["upgrade_costs"].size():
		return false
	upgrading = true
	upgrade_total = float(GameData.HQ["upgrade_time"])
	upgrade_timer = upgrade_total
	_update_status_light()
	return true

func set_rally(pos: Vector3) -> void:
	rally_point = Vector3(pos.x, 0.0, pos.z)
	has_rally_point = true

func get_spawn_cell() -> Vector2i:
	return cell

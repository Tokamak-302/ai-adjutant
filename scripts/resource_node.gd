class_name ResourceNode
extends Node3D

var team: int = -1
var cell: Vector2i = Vector2i.ZERO
var game: Node = null
var base_income: float = GameData.RESOURCE_BASE_INCOME
var alive: bool = true
var radius: float = 2.2
var crystal: MeshInstance3D = null
var pad: MeshInstance3D = null
# At most one worker may be posted to a vein. The assignment is owned by Game
# (see assign_worker_to_node) so death/ownership changes can release it safely.
var assigned_worker = null

func has_assigned_worker() -> bool:
	if assigned_worker == null or not is_instance_valid(assigned_worker):
		return false
	if not bool(assigned_worker.alive):
		return false
	return assigned_worker.assigned_node == self

func is_worker_slot_free() -> bool:
	return not has_assigned_worker()

func get_effective_income() -> float:
	var bonus: float = GameData.RESOURCE_WORKER_BONUS if has_assigned_worker() else 0.0
	return base_income * (1.0 + bonus)

func get_horizontal_position() -> Vector3:
	return Vector3(global_position.x, 0.0, global_position.z)

func get_aim_position() -> Vector3:
	return global_position + Vector3(0.0, 1.5, 0.0)

func setup(node_cell: Vector2i, owner_team: int, world_pos: Vector3) -> void:
	cell = node_cell
	team = owner_team
	position = world_pos
	name = "Resource_%d_%d" % [cell.x, cell.y]
	_build_visual()

func _build_visual() -> void:
	if game != null and not game.visual_enabled:
		return
	pad = MeshInstance3D.new()
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 2.0
	pad_mesh.bottom_radius = 2.2
	pad_mesh.height = 0.25
	pad.mesh = pad_mesh
	pad.position.y = 0.08
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(0.28, 0.29, 0.30)
	pad_mat.roughness = 0.95
	pad.material_override = pad_mat
	add_child(pad)

	crystal = MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.left_to_right = 0.7
	prism.size = Vector3(1.5, 2.6, 1.5)
	crystal.mesh = prism
	crystal.position.y = 1.4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = _owner_color()
	mat.roughness = 0.35
	mat.emission_enabled = true
	mat.emission = _owner_color() * 0.5
	crystal.material_override = mat
	add_child(crystal)
	_update_visual()

func _owner_color() -> Color:
	if team == GameData.TEAM_ALLY:
		return Color(0.35, 0.72, 1.0)
	if team == GameData.TEAM_ENEMY:
		return Color(1.0, 0.42, 0.28)
	if team == GameData.TEAM_ALLY_B:
		return Color(0.24, 0.92, 0.72)
	if team == GameData.TEAM_ENEMY_B:
		return Color(0.82, 0.45, 0.96)
	return Color(0.78, 0.80, 0.68)

func set_team(new_team: int) -> void:
	if team == new_team:
		return
	team = new_team
	_update_visual()

func clear_assigned_worker() -> void:
	assigned_worker = null

func _update_visual() -> void:
	if crystal == null:
		return
	var mat := crystal.material_override as StandardMaterial3D
	if mat != null:
		mat.albedo_color = _owner_color()
		mat.emission = _owner_color() * 0.5

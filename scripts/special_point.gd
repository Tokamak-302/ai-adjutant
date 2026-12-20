class_name SpecialPoint
extends Node3D

var point_type: String = GameData.SPECIAL_HEAL
var cell: Vector2i = Vector2i.ZERO
var owner_team: int = -1
var capture_team: int = -1
var capture_progress: float = 0.0
var contested: bool = false
var alive: bool = true
var radius: float = 4.2
var game: Node = null
var ring: MeshInstance3D = null

func get_horizontal_position() -> Vector3:
	return Vector3(global_position.x, 0.0, global_position.z)

func get_aim_position() -> Vector3:
	return global_position + Vector3(0.0, 3.6, 0.0)
var pillar: MeshInstance3D = null
var orb: MeshInstance3D = null

func setup(sp_type: String, sp_cell: Vector2i, world_pos: Vector3) -> void:
	point_type = sp_type
	cell = sp_cell
	position = world_pos
	name = "Special_%s" % point_type
	_build_visual()

func _build_visual() -> void:
	if game != null and not game.visual_enabled:
		return
	ring = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 4.0
	torus.outer_radius = 4.35
	torus.rings = 48
	torus.ring_segments = 8
	ring.mesh = torus
	ring.position.y = 0.12
	ring.scale = Vector3(1.0, 0.15, 1.0)
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = _effect_color()
	ring_mat.emission_enabled = true
	ring_mat.emission = _effect_color() * 0.8
	ring.material_override = ring_mat
	add_child(ring)

	pillar = MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.55
	cyl.bottom_radius = 1.1
	cyl.height = 3.2
	pillar.mesh = cyl
	pillar.position.y = 1.6
	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.24, 0.25, 0.27)
	pillar_mat.roughness = 0.8
	pillar.material_override = pillar_mat
	add_child(pillar)

	orb = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.85
	sphere.height = 1.7
	orb.mesh = sphere
	orb.position.y = 3.6
	var orb_mat := StandardMaterial3D.new()
	orb_mat.albedo_color = _effect_color()
	orb_mat.emission_enabled = true
	orb_mat.emission = _effect_color() * 0.9
	orb.material_override = orb_mat
	add_child(orb)
	refresh_visual()

func _effect_color() -> Color:
	if point_type == GameData.SPECIAL_HEAL:
		return Color(0.28, 0.95, 0.62)
	return Color(0.70, 0.52, 1.0)

func _owner_color() -> Color:
	if owner_team == GameData.TEAM_ALLY:
		return GameData.TEAM_COLORS[GameData.TEAM_ALLY]
	if owner_team == GameData.TEAM_ENEMY:
		return GameData.TEAM_COLORS[GameData.TEAM_ENEMY]
	return _effect_color()

func refresh_visual() -> void:
	if orb == null:
		return
	var mat := orb.material_override as StandardMaterial3D
	if mat != null:
		var c := _owner_color()
		mat.albedo_color = c
		mat.emission = c * 0.9
	if ring != null:
		var rmat := ring.material_override as StandardMaterial3D
		if rmat != null:
			rmat.albedo_color = _effect_color()
			rmat.emission = _effect_color() * 0.8

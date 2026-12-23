class_name Game
extends Node3D

const FIXED_DT := 0.1
const AI_TEAM := 0
const ENEMY_TEAM := 1
const WAVE_BASE := 180.0
const WAVE_INTERVAL := 120.0
const BUILDING_GAP_CELLS := 1
const FOG_PLANE_HEIGHT := 1.07
const VISIBILITY_INTERVAL := 0.2
const SFX_FULL_VOLUME_RADIUS := 24.0
const SFX_MAX_HEARING_RADIUS := 120.0
const SFX_MAX_ATTENUATION_DB := 36.0
const SfxManagerScript := preload("res://scripts/sfx_manager.gd")
const FogOverlayScript := preload("res://scripts/fog_overlay.gd")
# Unit spatial index: 8m buckets keep target scans O(query area) instead of scanning
# every unit in the battle. Collision uses the same grid with a 3x3 neighborhood.
const SPATIAL_BUCKET_SIZE := 8.0
const SPATIAL_BUCKET_INV := 0.125
const SPATIAL_BUCKET_OFFSET := 64
const SPATIAL_BUCKET_STRIDE := 256

var visual_enabled: bool = true
var sfx_manager: Node = null
var map_data: MapData
var map_seed: int = 1
var map_variant: int = 0
var rng := RandomNumberGenerator.new()
var sim_time: float = 0.0
var speed: float = 1.0
var paused: bool = false
var running: bool = false
var game_over: bool = false
var result: String = ""
var result_detail: String = ""

var units: Array[Unit] = []
var buildings: Array[Building] = []
var resource_nodes: Array[ResourceNode] = []
var special_points: Array[SpecialPoint] = []
var cluster_nodes: Dictionary = {}
var team_resources: Dictionary = {0: 400.0, 1: 400.0}
var dead_queue: Array[Entity] = []
var ai: AICommander = null
var ai_team: int = AI_TEAM
var ais: Dictionary = {}
var multi_ai_mode: bool = false

var terrain_root: Node3D = null
var units_root: Node3D = null
var buildings_root: Node3D = null
var special_root: Node3D = null
var effects_root: Node3D = null

var wave_number: int = 0
var next_wave_time: float = WAVE_BASE
var wave_history: Array[Dictionary] = []
var kill_log: Array[Dictionary] = []
var battle_log: Array[Dictionary] = []
var last_attacked_ally_hqs: Dictionary = {}
var first_wave_spawned: bool = false
var income_total: Dictionary = {0: 0.0, 1: 0.0}
var ping_markers: Dictionary = {}
var projectiles: Array[Dictionary] = []
var waves_enabled: bool = true
var visible_cells: PackedByteArray = PackedByteArray()
var explored_cells: PackedByteArray = PackedByteArray()
var visibility_revision: int = 0
var fog_overlay: MeshInstance3D = null
var _visibility_timer: float = 0.0
var _tree_entries: Array[Dictionary] = []
var _step_count: int = 0
var _accumulator: float = 0.0
var _primary_hq_cache: Dictionary = {}
var _unit_grid: Dictionary = {}
var _unit_grid_dirty: bool = true
var _unit_grid_max_radius: float = 1.2
var _unit_grid_size: int = -1

func _process(delta: float) -> void:
	if not running or paused or game_over:
		return
	_accumulator += delta * speed
	var steps := 0
	while _accumulator >= FIXED_DT and steps < 30:
		step_sim(FIXED_DT)
		_accumulator -= FIXED_DT
		steps += 1
		if game_over:
			break

func start(p_seed: int, p_visual: bool = true, p_multi_ai: bool = false, p_map_variant: int = 0) -> void:
	visual_enabled = p_visual
	multi_ai_mode = p_multi_ai
	waves_enabled = not p_multi_ai
	map_seed = p_seed
	map_variant = clampi(p_map_variant, 0, MapData.MAP_COUNT - 1)
	rng.seed = p_seed
	map_data = MapData.new()
	map_data.setup(p_seed, map_variant)
	sim_time = 0.0
	speed = 1.0
	paused = false
	running = true
	game_over = false
	result = ""
	result_detail = ""
	units.clear()
	_unit_grid.clear()
	_unit_grid_dirty = true
	_unit_grid_max_radius = 1.2
	_unit_grid_size = -1
	buildings.clear()
	resource_nodes.clear()
	special_points.clear()
	cluster_nodes.clear()
	dead_queue.clear()
	# Seed resources for every registered start cluster, not a fixed team list.
	# This covers ally, ally B, enemy and enemy B (all four start bases).
	team_resources = {}
	income_total = {}
	for cluster_entry in map_data.clusters:
		var start_team := int(cluster_entry.get("start_team", -1))
		if start_team >= 0:
			team_resources[start_team] = GameData.START_RESOURCES
			income_total[start_team] = 0.0
	ais.clear()
	ai = null
	wave_number = 0
	next_wave_time = WAVE_BASE
	wave_history.clear()
	kill_log.clear()
	battle_log.clear()
	last_attacked_ally_hqs.clear()
	first_wave_spawned = false
	ping_markers.clear()
	projectiles.clear()
	_primary_hq_cache.clear()
	_tree_entries.clear()
	visible_cells = PackedByteArray()
	visible_cells.resize(MapData.N)
	visible_cells.fill(0)
	explored_cells = PackedByteArray()
	explored_cells.resize(MapData.N)
	explored_cells.fill(0)
	visibility_revision = 0
	_visibility_timer = 0.0
	fog_overlay = null

	terrain_root = Node3D.new()
	terrain_root.name = "Terrain"
	add_child(terrain_root)
	units_root = Node3D.new()
	units_root.name = "Units"
	add_child(units_root)
	buildings_root = Node3D.new()
	buildings_root.name = "Buildings"
	add_child(buildings_root)
	special_root = Node3D.new()
	special_root.name = "Special"
	add_child(special_root)
	effects_root = Node3D.new()
	effects_root.name = "Effects"
	add_child(effects_root)

	if visual_enabled:
		sfx_manager = SfxManagerScript.new()
		sfx_manager.name = "Sfx"
		add_child(sfx_manager)
		_build_terrain()
		_build_fog_overlay()
	_spawn_resource_nodes()
	_spawn_special_points()
	_spawn_starting_bases()
	_spawn_creeps()
	_spawn_commanders()
	_update_visibility(0.0, true)

func _build_fog_overlay() -> void:
	if not visual_enabled:
		return
	fog_overlay = FogOverlayScript.new()
	fog_overlay.name = "FogOfWar"
	add_child(fog_overlay)
	fog_overlay.call("setup", self)
	fog_overlay.call("update_grid", visible_cells, explored_cells)

func _build_terrain() -> void:
	var cell_size: float = MapData.CELL
	var map_side: float = float(MapData.SIZE) * cell_size
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(map_side, map_side)
	ground.mesh = plane
	ground.position.y = -0.04
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.18, 0.25, 0.17)
	gmat.roughness = 1.0
	ground.material_override = gmat
	terrain_root.add_child(ground)

	var high_mesh := BoxMesh.new()
	high_mesh.size = Vector3(cell_size, 1.0, cell_size)
	var high_mat := StandardMaterial3D.new()
	high_mat.albedo_color = Color(0.36, 0.33, 0.27)
	high_mat.roughness = 0.95
	high_mesh.material = high_mat
	for c in map_data.high_cells:
		var w: Vector3 = map_data.cell_to_world(c, false)
		var m := MeshInstance3D.new()
		m.mesh = high_mesh
		m.position = Vector3(w.x, 0.5, w.z)
		terrain_root.add_child(m)

	var ramp_mesh := BoxMesh.new()
	ramp_mesh.size = Vector3(cell_size, 0.5, cell_size)
	var ramp_mat := StandardMaterial3D.new()
	ramp_mat.albedo_color = Color(0.55, 0.47, 0.32)
	ramp_mat.roughness = 0.9
	ramp_mesh.material = ramp_mat
	for c in map_data.ramp_cells:
		var w: Vector3 = map_data.cell_to_world(c, false)
		var m := MeshInstance3D.new()
		m.mesh = ramp_mesh
		m.position = Vector3(w.x, 0.25, w.z)
		terrain_root.add_child(m)

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.3
	trunk_mesh.bottom_radius = 0.45
	trunk_mesh.height = 1.9
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.22, 0.15, 0.10)
	trunk_mat.roughness = 1.0
	trunk_mesh.material = trunk_mat
	var crown_mesh := SphereMesh.new()
	crown_mesh.radius = 1.3
	crown_mesh.height = 2.5
	var crown_mat := StandardMaterial3D.new()
	crown_mat.albedo_color = Color(0.12, 0.30, 0.14)
	crown_mat.roughness = 1.0
	crown_mesh.material = crown_mat

	var rock_mesh := SphereMesh.new()
	rock_mesh.radius = 1.05
	rock_mesh.height = 2.1
	rock_mesh.radial_segments = 7
	rock_mesh.rings = 4
	var rock_mat := StandardMaterial3D.new()
	rock_mat.albedo_color = Color(0.32, 0.31, 0.30)
	rock_mat.roughness = 0.98
	rock_mesh.material = rock_mat
	var rock_mesh_small := SphereMesh.new()
	rock_mesh_small.radius = 0.62
	rock_mesh_small.height = 1.25
	rock_mesh_small.radial_segments = 6
	rock_mesh_small.rings = 3
	rock_mesh_small.material = rock_mat

	var crystal_mesh := CylinderMesh.new()
	crystal_mesh.top_radius = 0.06
	crystal_mesh.bottom_radius = 0.46
	crystal_mesh.height = 2.7
	crystal_mesh.radial_segments = 6
	var crystal_mat := StandardMaterial3D.new()
	crystal_mat.albedo_color = Color(0.22, 0.62, 0.84)
	crystal_mat.roughness = 0.35
	crystal_mat.metallic = 0.25
	crystal_mat.emission_enabled = true
	crystal_mat.emission = Color(0.10, 0.42, 0.62)
	crystal_mat.emission_energy_multiplier = 0.55
	crystal_mesh.material = crystal_mat
	var crystal_small := CylinderMesh.new()
	crystal_small.top_radius = 0.04
	crystal_small.bottom_radius = 0.27
	crystal_small.height = 1.5
	crystal_small.radial_segments = 5
	crystal_small.material = crystal_mat

	var visual_rng := RandomNumberGenerator.new()
	visual_rng.seed = map_seed * 733 + map_variant * 97 + 11
	for c in range(MapData.N):
		var terrain_value: int = int(map_data.cells[c])
		if not map_data.is_obstacle_value(terrain_value):
			continue
		var cell := Vector2i(c % MapData.SIZE, c / MapData.SIZE)
		var w: Vector3 = map_data.cell_to_world(cell, false)
		var nodes: Array = []
		if terrain_value == MapData.ROCK:
			for i in range(2):
				var rock := MeshInstance3D.new()
				rock.mesh = rock_mesh_small if i == 1 else rock_mesh
				var rot: float = visual_rng.randf_range(0.0, TAU)
				var offset: Vector3 = Vector3(visual_rng.randf_range(-0.9, 0.9), 0.42 if i == 1 else 0.62, visual_rng.randf_range(-0.9, 0.9))
				rock.position = Vector3(w.x, 0.0, w.z) + offset
				rock.rotation = Vector3(0.0, rot, visual_rng.randf_range(-0.18, 0.18))
				rock.scale = Vector3(1.05, 0.82, 1.0) if i == 0 else Vector3(1.0, 0.8, 1.0)
				terrain_root.add_child(rock)
				nodes.append(rock)
		elif terrain_value == MapData.CRYSTAL:
			for i in range(3):
				var crystal := MeshInstance3D.new()
				crystal.mesh = crystal_small if i == 2 else crystal_mesh
				var glyph: float = visual_rng.randf_range(0.0, TAU)
				var radius: float = 0.0 if i == 0 else 0.85
				var offset: Vector3 = Vector3(cos(glyph) * radius, 0.0, sin(glyph) * radius)
				crystal.position = Vector3(w.x, 1.35 if i == 0 else 0.78, w.z) + offset
				crystal.rotation = Vector3(visual_rng.randf_range(-0.22, 0.22), glyph, visual_rng.randf_range(-0.22, 0.22))
				crystal.scale = Vector3(1.0, 1.0, 1.0) if i == 0 else Vector3(0.8, 0.85, 0.8)
				terrain_root.add_child(crystal)
				nodes.append(crystal)
		else:
			var trunk := MeshInstance3D.new()
			trunk.mesh = trunk_mesh
			trunk.position = Vector3(w.x, 0.95, w.z)
			terrain_root.add_child(trunk)
			var crown := MeshInstance3D.new()
			crown.mesh = crown_mesh
			crown.position = Vector3(w.x, 2.7, w.z)
			crown.scale = Vector3(1.0, 1.0, 1.0) * visual_rng.randf_range(0.88, 1.10)
			terrain_root.add_child(crown)
			nodes.append(trunk)
			nodes.append(crown)
		_tree_entries.append({"cell": cell, "nodes": nodes})
	_build_floor_decor()

func _build_floor_decor() -> void:
	# Purely visual, non-functional ground patches. They never affect navigation,
	# vision, building placement, income or combat.
	var tile_materials: Array[StandardMaterial3D] = []
	var colors: Array[Color] = [
		Color(0.28, 0.29, 0.27, 1.0),
		Color(0.16, 0.27, 0.20, 1.0),
		Color(0.11, 0.18, 0.24, 1.0),
		Color(0.27, 0.22, 0.16, 1.0),
	]
	for color in colors:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = 1.0
		tile_materials.append(mat)
	var rune_mat := StandardMaterial3D.new()
	rune_mat.albedo_color = Color(0.20, 0.42, 0.52, 1.0)
	rune_mat.emission_enabled = true
	rune_mat.emission = Color(0.10, 0.30, 0.38)
	rune_mat.emission_energy_multiplier = 0.35
	rune_mat.roughness = 0.8
	var rune_mesh := TorusMesh.new()
	rune_mesh.inner_radius = 0.45
	rune_mesh.outer_radius = 0.68
	rune_mesh.rings = 12
	rune_mesh.ring_segments = 4
	rune_mesh.material = rune_mat
	for decor in map_data.floor_decor:
		var cell: Vector2i = decor["cell"]
		var w: Vector3 = map_data.cell_to_world(cell, false)
		var kind: int = int(decor["kind"])
		var angle: float = float(int(decor["rotation"])) * TAU / 8.0
		if kind == 2:
			var rune := MeshInstance3D.new()
			rune.mesh = rune_mesh
			rune.position = Vector3(w.x, 0.012, w.z)
			rune.rotation = Vector3(PI * 0.5, angle, 0.0)
			rune.scale = Vector3.ONE * float(decor["scale"])
			terrain_root.add_child(rune)
		else:
			var patch := MeshInstance3D.new()
			var quad := PlaneMesh.new()
			quad.size = Vector2(MapData.CELL * (0.58 if kind == 0 else 0.44), MapData.CELL * (0.24 if kind == 0 else 0.32))
			quad.material = tile_materials[kind]
			patch.mesh = quad
			patch.position = Vector3(w.x, 0.010 + 0.002 * kind, w.z)
			patch.rotation = Vector3(0.0, angle, 0.0)
			patch.scale = Vector3.ONE * float(decor["scale"])
			terrain_root.add_child(patch)

func get_vision_seers(team: int) -> Array[Dictionary]:
	var seers: Array[Dictionary] = []
	var teams: Array[int] = GameData.allied_teams(team)
	for building_entry in buildings:
		var building: Building = building_entry
		if building.alive and teams.has(building.team):
			seers.append({"pos": building.get_horizontal_position(), "vision": float(building.vision)})
	for unit_entry in units:
		var unit: Unit = unit_entry
		if unit.alive and teams.has(unit.team):
			seers.append({"pos": unit.get_horizontal_position(), "vision": float(unit.vision) + GameData.UNIT_VISION_BONUS})
	return seers

func _update_visibility(dt: float, force: bool = false) -> void:
	if not force:
		_visibility_timer += dt
		if _visibility_timer < VISIBILITY_INTERVAL:
			return
		_visibility_timer = 0.0
	var fresh: PackedByteArray = PackedByteArray()
	fresh.resize(MapData.N)
	fresh.fill(0)
	# Only visit cells inside each seer's bounding square instead of testing every
	# map cell against every seer. With many units this is the hot path of fog.
	var half_cells: float = float(MapData.SIZE - 1) * 0.5
	for seer in get_vision_seers(AI_TEAM):
		var pos: Vector3 = seer["pos"]
		var radius: float = float(seer["vision"])
		var radius_sq: float = radius * radius
		var cell_fx: float = pos.x / MapData.CELL + half_cells
		var cell_fz: float = pos.z / MapData.CELL + half_cells
		var min_x: int = clampi(int(floor(cell_fx - radius / MapData.CELL)), 0, MapData.SIZE - 1)
		var max_x: int = clampi(int(floor(cell_fx + radius / MapData.CELL)), 0, MapData.SIZE - 1)
		var min_z: int = clampi(int(floor(cell_fz - radius / MapData.CELL)), 0, MapData.SIZE - 1)
		var max_z: int = clampi(int(floor(cell_fz + radius / MapData.CELL)), 0, MapData.SIZE - 1)
		for cz in range(min_z, max_z + 1):
			var wz: float = (float(cz) - half_cells) * MapData.CELL
			var dz: float = wz - pos.z
			var row_base: int = cz * MapData.SIZE
			for cx in range(min_x, max_x + 1):
				var wx: float = (float(cx) - half_cells) * MapData.CELL
				var dx: float = wx - pos.x
				if dx * dx + dz * dz <= radius_sq:
					fresh[row_base + cx] = 1
	var changed: bool = force
	if not changed:
		for index in range(MapData.N):
			if fresh[index] != visible_cells[index] or (fresh[index] != 0 and explored_cells[index] == 0):
				changed = true
				break
	if not changed:
		return
	visible_cells = fresh
	for index in range(MapData.N):
		if visible_cells[index] != 0:
			explored_cells[index] = 1
	visibility_revision += 1
	_apply_visibility()
	if fog_overlay != null:
		fog_overlay.call("update_grid", visible_cells, explored_cells)

func _apply_visibility() -> void:
	for unit_entry in units:
		var unit: Unit = unit_entry
		if is_instance_valid(unit) and unit.alive:
			unit.visible = is_entity_visible(unit)
	for building_entry in buildings:
		var building: Building = building_entry
		if is_instance_valid(building) and building.alive:
			building.visible = is_entity_visible(building)
	for node in resource_nodes:
		if is_instance_valid(node) and node.alive:
			node.visible = is_cell_explored(node.cell)
	for point in special_points:
		if is_instance_valid(point) and point.alive:
			point.visible = is_cell_explored(point.cell)
	for entry in _tree_entries:
		var cell: Vector2i = entry["cell"]
		var show_tree: bool = is_cell_explored(cell)
		for tree_node in entry["nodes"]:
			if is_instance_valid(tree_node):
				tree_node.visible = show_tree

func is_cell_visible(cell: Vector2i) -> bool:
	if not map_data.in_bounds(cell):
		return false
	return visible_cells[map_data.idx(cell)] != 0

func is_cell_explored(cell: Vector2i) -> bool:
	if not map_data.in_bounds(cell):
		return false
	return explored_cells[map_data.idx(cell)] != 0

func is_entity_visible(entity: Object) -> bool:
	if entity == null or not is_instance_valid(entity):
		return false
	if entity is Unit:
		var unit: Unit = entity as Unit
		if not unit.alive:
			return false
		if GameData.teams_allied(unit.team, AI_TEAM):
			return true
		return is_cell_visible(map_data.world_to_cell(unit.get_horizontal_position()))
	if entity is Building:
		var building: Building = entity as Building
		if not building.alive:
			return false
		if GameData.teams_allied(building.team, AI_TEAM):
			return true
		return is_cell_visible(map_data.world_to_cell(building.get_horizontal_position()))
	if entity is ResourceNode:
		return is_cell_explored((entity as ResourceNode).cell)
	if entity is SpecialPoint:
		return is_cell_explored((entity as SpecialPoint).cell)
	return false

func _spawn_resource_nodes() -> void:
	for ci in range(map_data.clusters.size()):
		var cluster: Dictionary = map_data.clusters[ci]
		var nodes: Array[ResourceNode] = []
		for c in cluster["cells"]:
			var cell: Vector2i = c
			if not map_data.in_bounds(cell):
				continue
			var node := ResourceNode.new()
			node.game = self
			var w: Vector3 = map_data.cell_to_world(cell, true)
			node.setup(cell, int(cluster["start_team"]), w)
			add_child(node)
			resource_nodes.append(node)
			nodes.append(node)
			map_data.no_build[map_data.idx(cell)] = 1
		cluster_nodes[ci] = nodes

func _spawn_special_points() -> void:
	for sd in map_data.special_defs:
		var cell: Vector2i = sd["cell"]
		var sp := SpecialPoint.new()
		sp.game = self
		var w: Vector3 = map_data.cell_to_world(cell, true)
		sp.setup(String(sd["type"]), cell, w)
		special_root.add_child(sp)
		special_points.append(sp)

func _spawn_starting_bases() -> void:
	var ally_hq := place_starting_building(0, "hq", MapData.S_ALLY, "")
	if ally_hq != null:
		ally_hq.finish_now()
	var enemy_hq := place_starting_building(1, "hq", MapData.S_ENEMY, "")
	if enemy_hq != null:
		enemy_hq.finish_now()
	if multi_ai_mode:
		var ally_b_hq := place_starting_building(GameData.TEAM_ALLY_B, "hq", MapData.S_ALLY_B, "")
		if ally_b_hq != null:
			ally_b_hq.finish_now()
		var enemy_b_hq := place_starting_building(GameData.TEAM_ENEMY_B, "hq", MapData.S_ENEMY_B, "")
		if enemy_b_hq != null:
			enemy_b_hq.finish_now()
		# Every commander starts from one HQ in the vertical slice.
		return
	# Legacy single-AI mode keeps the static enemy strongpoint and scripted waves.
	var enemy_hq_pos := get_primary_hq_position(1)
	place_starting_near(1, "tower", enemy_hq_pos + Vector3(-24.0, 0.0, 8.0), 8)
	place_starting_near(1, "tower", enemy_hq_pos + Vector3(-10.0, 0.0, 22.0), 8)
	place_starting_near(1, "barracks", enemy_hq_pos + Vector3(14.0, 0.0, 14.0), 8, "infantry")
	place_starting_near(1, "barracks", enemy_hq_pos + Vector3(-16.0, 0.0, -8.0), 8, "beast")

func _spawn_commanders() -> void:
	var teams: Array[int] = [GameData.TEAM_ALLY]
	if multi_ai_mode:
		teams = [GameData.TEAM_ALLY, GameData.TEAM_ALLY_B, GameData.TEAM_ENEMY, GameData.TEAM_ENEMY_B]
	for team_id in teams:
		var commander := AICommander.new()
		commander.setup(self, team_id)
		ais[team_id] = commander
		commander.initialize()
	ai = ais.get(GameData.TEAM_ALLY) as AICommander

func get_ai_for_team(team_id: int) -> AICommander:
	return ais.get(team_id) as AICommander

func get_friendly_ai_teams() -> Array[int]:
	if multi_ai_mode:
		return [GameData.TEAM_ALLY, GameData.TEAM_ALLY_B]
	return [GameData.TEAM_ALLY]

func get_friendly_pings() -> Array[Dictionary]:
	var pings: Array[Dictionary] = []
	for team_id in get_friendly_ai_teams():
		var c: AICommander = ais.get(team_id) as AICommander
		if c != null:
			pings.append_array(c.get_ping_list())
	return pings

func place_starting_near(team: int, kind: String, near_pos: Vector3, radius_cells: int, barracks_type: String = "") -> Building:
	var site := find_build_site(team, kind, near_pos, radius_cells, 0.0, GameData.BASE_BUILD_RADIUS, true)
	if site.x < 0:
		return null
	var b := place_building(team, kind, site, barracks_type, true)
	if b != null:
		b.finish_now()
	return b

func _spawn_creeps() -> void:
	var creep_rng := RandomNumberGenerator.new()
	creep_rng.seed = map_seed * 271 + map_variant * 1013 + 59
	for ci in range(map_data.clusters.size()):
		var cluster: Dictionary = map_data.clusters[ci]
		if not bool(cluster["guarded"]):
			continue
		var center_cell: Vector2i = cluster["center"]
		var guard_count: int = creep_rng.randi_range(2, 4)
		for i in range(guard_count):
			var angle: float = creep_rng.randf_range(0.0, TAU)
			var dist: float = creep_rng.randf_range(2.6, 4.6)
			var want := center_cell + Vector2i(roundi(cos(angle) * dist), roundi(sin(angle) * dist))
			var cell: Vector2i = _find_open_cell(want, 2, false)
			if cell.x >= 0:
				var unit_type: String = "ranged" if creep_rng.randf() < 0.42 else "melee"
				var u := spawn_unit(2, unit_type, map_data.cell_to_world(cell, true), true)
				if u != null:
					u.order_hold_at(map_data.cell_to_world(cell, false))
	for sp in special_points:
		var center: Vector2i = sp.cell
		var guard_count: int = creep_rng.randi_range(2, 4)
		for i in range(guard_count):
			var angle: float = creep_rng.randf_range(0.0, TAU)
			var dist: float = creep_rng.randf_range(3.0, 5.2)
			var want := center + Vector2i(roundi(cos(angle) * dist), roundi(sin(angle) * dist))
			var cell: Vector2i = _find_open_cell(want, 2, false)
			if cell.x >= 0:
				var unit_type: String = "ranged" if i == 0 else ("ranged" if creep_rng.randf() < 0.35 else "melee")
				var u := spawn_unit(2, unit_type, map_data.cell_to_world(cell, true), true)
				if u != null:
					u.order_hold_at(map_data.cell_to_world(cell, false))

func _find_open_cell(center: Vector2i, radius: int, for_building: bool) -> Vector2i:
	for r in range(0, radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := center + Vector2i(dx, dy)
				if not map_data.in_bounds(c):
					continue
				if map_data.is_obstacle_value(int(map_data.cells[map_data.idx(c)])):
					continue
				if map_data.occupied[map_data.idx(c)] != 0:
					continue
				if not for_building and map_data.no_build[map_data.idx(c)] != 0:
					continue
				return c
	return Vector2i(-1, -1)

func _spawn_hq_start() -> void:
	pass

func find_build_site(team: int, kind: String, near_pos: Vector3, scan_radius_cells: int = 8, min_hq_dist: float = 0.0, max_hq_dist: float = 18.0, ignore_units: bool = false, gap_cells: int = 0) -> Vector2i:
	var center_cell := map_data.world_to_cell(near_pos)
	var best := Vector2i(-1, -1)
	var best_score := 1e20
	for dy in range(-scan_radius_cells, scan_radius_cells + 1):
		for dx in range(-scan_radius_cells, scan_radius_cells + 1):
			var c := center_cell + Vector2i(dx, dy)
			if c.x < 1 or c.y < 1 or c.x >= MapData.SIZE - 1 or c.y >= MapData.SIZE - 1:
				continue
			if not _can_place_site(team, kind, c, min_hq_dist, max_hq_dist, ignore_units, gap_cells):
				continue
			var score := float(dx * dx + dy * dy)
			if score < best_score:
				best_score = score
				best = c
	return best

func _has_building_gap(kind: String, top_left: Vector2i, gap_cells: int) -> bool:
	if gap_cells <= 0:
		return true
	var fp: Array = GameData.FOOTPRINTS[kind]
	for off in fp:
		var c: Vector2i = top_left + off
		for dy in range(-gap_cells, gap_cells + 1):
			for dx in range(-gap_cells, gap_cells + 1):
				var n := c + Vector2i(dx, dy)
				if not map_data.in_bounds(n):
					continue
				if map_data.occupied[map_data.idx(n)] != 0:
					return false
	return true

func _can_place_site(team: int, kind: String, top_left: Vector2i, min_hq_dist: float, max_hq_dist: float, ignore_units: bool, gap_cells: int = 0) -> bool:
	if not map_data.can_place(kind, top_left):
		return false
	if not _has_building_gap(kind, top_left, gap_cells):
		return false
	var fp_center: Vector3 = map_data.footprint_center(kind, top_left)
	var ok_hq := false
	if kind == "hq":
		if min_hq_dist <= 0.0:
			ok_hq = true
		else:
			for b in buildings:
				if b.alive and b.building_kind == "hq" and b.team == team and not b.constructing:
					if _dist_xz(b.global_position, fp_center) >= min_hq_dist:
						ok_hq = true
						break
	else:
		for b in buildings:
			if b.alive and b.team == team and b.building_kind == "hq" and not b.constructing:
				var d := _dist_xz(b.global_position, fp_center)
				if d >= min_hq_dist and d <= max_hq_dist:
					ok_hq = true
					break
	if not ok_hq:
		return false
	if not ignore_units:
		for u in units:
			if not u.alive or u.team == 2:
				continue
			if _dist_xz(u.get_horizontal_position(), fp_center) < 4.8:
				return false
	return true

func place_building(team: int, kind: String, top_left: Vector2i, barracks_type: String = "", free: bool = false) -> Building:
	if not map_data.can_place(kind, top_left):
		return null
	if not free:
		var cost := building_cost(kind)
		if team_resources.get(team, 0.0) < cost:
			return null
		team_resources[team] = float(team_resources[team]) - cost
	if not free and kind != "hq":
		var fp_center: Vector3 = map_data.footprint_center(kind, top_left)
		var in_range := false
		for b in buildings:
			if b.alive and b.team == team and b.building_kind == "hq" and not b.constructing:
				if _dist_xz(b.global_position, fp_center) <= GameData.BASE_BUILD_RADIUS:
					in_range = true
					break
		if not in_range:
			if not free:
				team_resources[team] = float(team_resources[team]) + building_cost(kind)
			return null
	var b := Building.new()
	b.game = self
	b.setup(self, team, kind, top_left, barracks_type)
	buildings_root.add_child(b)
	buildings.append(b)
	if not free:
		play_sfx("build", -5.0, b)
	return b

func play_sfx(kind: String, volume_db: float = -4.0, source: Variant = null) -> void:
	if sfx_manager == null or not visual_enabled:
		return
	var gain_db: float = 0.0
	if source != null:
		gain_db = sfx_gain_db(source)
		if is_inf(gain_db):
			return
	sfx_manager.play(kind, volume_db + gain_db)

## Returns the extra gain for a sound source, or -INF when it must stay silent.
## Sources outside the camera view, hidden by fog, or farther than the hearing
## radius from the camera's ground focus produce no sound at all.
func sfx_gain_db(source: Variant) -> float:
	var source_pos: Vector3 = Vector3.INF
	if source is Vector3:
		source_pos = source
	elif source is Entity:
		var entity: Entity = source as Entity
		if not is_instance_valid(entity):
			return -INF
		if map_data != null and not GameData.teams_allied(entity.team, AI_TEAM):
			if not is_cell_visible(map_data.world_to_cell(entity.get_horizontal_position())):
				return -INF
		source_pos = entity.get_horizontal_position()
	else:
		return 0.0
	if not is_inside_tree():
		return 0.0
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return 0.0
	if not _sfx_in_camera_view(camera, source_pos):
		return -INF
	var focus: Vector3 = _sfx_camera_focus(camera)
	var distance: float = Vector2(source_pos.x - focus.x, source_pos.z - focus.z).length()
	return sfx_distance_gain_db(distance)

static func sfx_distance_gain_db(distance: float) -> float:
	if distance >= SFX_MAX_HEARING_RADIUS:
		return -INF
	if distance <= SFX_FULL_VOLUME_RADIUS:
		return 0.0
	var t: float = (distance - SFX_FULL_VOLUME_RADIUS) / (SFX_MAX_HEARING_RADIUS - SFX_FULL_VOLUME_RADIUS)
	return -SFX_MAX_ATTENUATION_DB * t * t

func _sfx_in_camera_view(camera: Camera3D, source_pos: Vector3) -> bool:
	if camera.is_position_behind(source_pos):
		return false
	var screen_pos: Vector2 = camera.unproject_position(source_pos)
	return get_viewport().get_visible_rect().has_point(screen_pos)

func _sfx_camera_focus(camera: Camera3D) -> Vector3:
	var forward: Vector3 = -camera.global_transform.basis.z
	if absf(forward.y) > 0.0001:
		var t: float = -camera.global_position.y / forward.y
		if t > 0.0:
			var hit: Vector3 = camera.global_position + forward * t
			return Vector3(hit.x, 0.0, hit.z)
	return Vector3(camera.global_position.x, 0.0, camera.global_position.z)

func place_starting_building(team: int, kind: String, top_left: Vector2i, barracks_type: String) -> Building:
	return place_building(team, kind, top_left, barracks_type, true)

func building_cost(kind: String) -> float:
	if kind == "hq":
		return float(GameData.HQ["cost"])
	if kind == "barracks":
		return float(GameData.BARRACKS["cost"])
	if kind == "tower":
		return float(GameData.TOWER["cost"])
	return 0.0

func _dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func queue_unit(producer: Building, unit_type: String) -> bool:
	if producer == null or not producer.alive or producer.constructing:
		return false
	if not GameData.UNITS.has(unit_type):
		return false
	var is_worker := GameData.is_worker_type(unit_type)
	if producer.building_kind == "hq":
		# Only HQ produces economy workers; only combat barracks train armies.
		if not is_worker:
			return false
	elif producer.building_kind == "barracks":
		if is_worker:
			return false
		if teammates_unit_count(producer.team) >= GameData.UNIT_CAP:
			return false
	else:
		return false
	var cost := GameData.unit_cost(unit_type)
	if team_resources.get(producer.team, 0.0) < cost:
		return false
	team_resources[producer.team] = float(team_resources[producer.team]) - cost
	if not producer.add_train_order(unit_type):
		team_resources[producer.team] = float(team_resources[producer.team]) + cost
		return false
	return true

func teammates_unit_count(team: int) -> int:
	return get_team_unit_count(team)

func start_hq_upgrade(hq: Building) -> bool:
	if hq == null or not hq.alive or hq.constructing or hq.upgrading:
		return false
	var cost := hq.get_next_upgrade_cost()
	if cost < 0.0:
		return false
	if team_resources.get(hq.team, 0.0) < cost:
		return false
	team_resources[hq.team] = float(team_resources[hq.team]) - cost
	if not hq.start_upgrade():
		team_resources[hq.team] = float(team_resources[hq.team]) + cost
		return false
	return true

func spawn_unit_from_barracks(barracks: Building, unit_type: String) -> Unit:
	var center: Vector2i = barracks.cell
	var cell := _find_open_cell(center, 5, false)
	if cell.x < 0:
		return null
	var w: Vector3 = map_data.cell_to_world(cell, true)
	var u := spawn_unit(barracks.team, unit_type, w, false)
	if u != null and barracks.has_rally_point:
		u.order_move_to(barracks.rally_point)
	return u

func spawn_unit_from_hq(hq: Building, unit_type: String) -> Unit:
	if hq == null or not hq.alive:
		return null
	var cell := _find_open_cell(hq.cell, 5, false)
	if cell.x < 0:
		return null
	var w: Vector3 = map_data.cell_to_world(cell, true)
	return spawn_unit(hq.team, unit_type, w, false)

func spawn_unit(team: int, unit_type: String, world_pos: Vector3, is_creep: bool = false) -> Unit:
	if not GameData.UNITS.has(unit_type):
		return null
	# Workers are economy units: they never consume a team's combat unit cap.
	if team != 2 and not is_creep and not GameData.is_worker_type(unit_type) and get_team_unit_count(team) >= GameData.UNIT_CAP:
		return null
	var u := Unit.new()
	u.game = self
	u.setup(self, team, unit_type, world_pos, is_creep)
	units_root.add_child(u)
	units.append(u)
	_unit_grid_dirty = true
	return u

func get_team_unit_count(team: int) -> int:
	# Combat headcount only: workers never consume army cap or AI army slots.
	var count := 0
	for u in units:
		if u.alive and u.team == team and not u.is_creep and not u.is_worker():
			count += 1
	return count

func get_team_units(team: int) -> Array[Unit]:
	return _team_units_filtered(team, false)

func get_team_workers(team: int) -> Array[Unit]:
	return _team_units_filtered(team, true)

func _team_units_filtered(team: int, want_worker: bool) -> Array[Unit]:
	var out: Array[Unit] = []
	for u in units:
		if u.alive and u.team == team and not u.is_creep and u.is_worker() == want_worker:
			out.append(u)
	return out

func get_team_buildings(team: int) -> Array[Building]:
	var out: Array[Building] = []
	for b in buildings:
		if b.alive and b.team == team:
			out.append(b)
	return out

func get_team_hqs(team: int) -> Array[Building]:
	var out: Array[Building] = []
	for b in buildings:
		if b.alive and b.team == team and b.building_kind == "hq":
			out.append(b)
	return out

func get_active_hqs(team: int) -> Array[Building]:
	var out: Array[Building] = []
	for b in buildings:
		if b.alive and b.team == team and b.building_kind == "hq" and not b.constructing:
			out.append(b)
	return out

func get_team_resource_nodes(team: int) -> Array[ResourceNode]:
	# Veins that are both owned and actively absorbed by a finished HQ. This is
	# the set the AI may post workers to and the set that contributes income.
	var out: Array[ResourceNode] = []
	var seen: Dictionary = {}
	for hq in get_active_hqs(team):
		for n in resource_nodes:
			if n.team != team:
				continue
			if _dist_xz(hq.global_position, n.global_position) > GameData.HQ_ABSORB_RADIUS:
				continue
			var node_id := n.get_instance_id()
			if seen.has(node_id):
				continue
			seen[node_id] = true
			out.append(n)
	return out

func _node_absorbed_by_team(node: ResourceNode, team: int) -> bool:
	for hq in get_active_hqs(team):
		if _dist_xz(hq.global_position, node.global_position) <= GameData.HQ_ABSORB_RADIUS:
			return true
	return false

func _release_inactive_worker_assignments() -> void:
	# A worker whose vein is no longer owned and absorbed (lost HQ, captured
	# vein) goes idle so the AI can post it again.
	for u in units:
		var worker := u as Unit
		if worker == null or not worker.alive or not worker.is_worker():
			continue
		var node = worker.assigned_node
		if node == null or not is_instance_valid(node) or not node.alive:
			release_worker(worker)
			continue
		if node.team != worker.team or not _node_absorbed_by_team(node, worker.team):
			release_worker(worker)

func assign_worker_to_node(worker: Unit, node: ResourceNode) -> bool:
	if worker == null or node == null:
		return false
	if not is_instance_valid(worker) or not is_instance_valid(node):
		return false
	if not worker.alive or not node.alive or not worker.is_worker():
		return false
	if node.team != worker.team:
		return false
	if node.has_assigned_worker():
		if node.assigned_worker == worker:
			return true
		return false
	# A stale reference (dead/freed worker) must not block the vein forever.
	if node.assigned_worker != null:
		node.clear_assigned_worker()
	if worker.assigned_node != null and is_instance_valid(worker.assigned_node) and worker.assigned_node != node:
		release_worker(worker)
	node.assigned_worker = worker
	worker.assigned_node = node
	worker.order_work_at(node.get_horizontal_position())
	return true

func release_worker(worker: Unit) -> void:
	if worker == null or not is_instance_valid(worker):
		return
	var node = worker.assigned_node
	if node != null and is_instance_valid(node) and node.assigned_worker == worker:
		node.clear_assigned_worker()
	worker.assigned_node = null

func count_team_workers_and_queued(team: int) -> int:
	var count := get_team_workers(team).size()
	for b in buildings:
		if not b.alive or b.team != team or b.building_kind != "hq":
			continue
		for q in b.queue_units:
			if GameData.is_worker_type(String(q)):
				count += 1
	return count

func get_primary_hq(team: int) -> Building:
	if _primary_hq_cache.has(team):
		var cached: Building = _primary_hq_cache[team]
		if is_instance_valid(cached) and cached.alive and cached.team == team and cached.building_kind == "hq":
			return cached
	var best: Building = null
	var best_dist := 1e20
	var anchor_cell: Vector2i = MapData.S_ALLY
	if team == GameData.TEAM_ENEMY:
		anchor_cell = MapData.S_ENEMY
	elif team == GameData.TEAM_ALLY_B:
		anchor_cell = MapData.S_ALLY_B
	elif team == GameData.TEAM_ENEMY_B:
		anchor_cell = MapData.S_ENEMY_B
	var anchor := map_data.footprint_center("hq", anchor_cell)
	for b in buildings:
		if b.alive and b.team == team and b.building_kind == "hq":
			var d := _dist_xz(b.global_position, anchor)
			if d < best_dist:
				best_dist = d
				best = b
	_primary_hq_cache[team] = best
	return best

func get_primary_hq_position(team: int) -> Vector3:
	var hq := get_primary_hq(team)
	if hq != null:
		return hq.global_position
	if team == GameData.TEAM_ENEMY:
		return map_data.footprint_center("hq", MapData.S_ENEMY)
	if team == GameData.TEAM_ALLY_B:
		return map_data.footprint_center("hq", MapData.S_ALLY_B)
	if team == GameData.TEAM_ENEMY_B:
		return map_data.footprint_center("hq", MapData.S_ENEMY_B)
	return map_data.footprint_center("hq", MapData.S_ALLY)

func get_income_rate(team: int) -> float:
	var rate := 0.0
	for hq in get_active_hqs(team):
		var nodes_income := 0.0
		for n in resource_nodes:
			if n.team == team and _dist_xz(hq.global_position, n.global_position) <= GameData.HQ_ABSORB_RADIUS:
				nodes_income += n.get_effective_income()
		rate += nodes_income * hq.income_multiplier()
	return rate

func get_team_power(team: int) -> float:
	var entries: Array = []
	for u in units:
		if u.alive and u.team == team and not u.is_creep and not u.is_worker():
			entries.append({"hp": u.hp, "damage": u.atk_damage, "interval": u.atk_interval, "range": u.atk_range})
	for b in buildings:
		if b.alive and b.team == team and b.building_kind == "tower" and not b.constructing:
			entries.append({"hp": b.hp, "damage": b.atk_damage, "interval": b.atk_interval, "range": b.atk_range})
	return float(GameData.power_entries(entries)["power"])

func count_team_units_and_queued(team: int, unit_type: String) -> int:
	var count := 0
	for u in units:
		if u.alive and u.team == team and not u.is_creep and u.unit_type == unit_type:
			count += 1
	var queue_kind := "hq" if GameData.is_worker_type(unit_type) else "barracks"
	for b in buildings:
		if b.alive and b.team == team and b.building_kind == queue_kind:
			for q in b.queue_units:
				if q == unit_type:
					count += 1
	return count

func count_team_barracks(team: int, include_constructing: bool = true) -> int:
	var count := 0
	for b in buildings:
		if b.alive and b.team == team and b.building_kind == "barracks":
			if include_constructing or not b.constructing:
				count += 1
	return count

func _unit_bucket_key(pos: Vector3) -> int:
	var bx: int = floori(pos.x * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var bz: int = floori(pos.z * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	return bx * SPATIAL_BUCKET_STRIDE + bz

func _fill_unit_grid(grid: Dictionary) -> float:
	grid.clear()
	var max_radius := 1.2
	for i in range(units.size()):
		var u: Unit = units[i]
		if not u.alive:
			continue
		if u.radius > max_radius:
			max_radius = u.radius
		var key: int = _unit_bucket_key(u.global_position)
		if grid.has(key):
			var bucket: Array = grid[key]
			bucket.append(i)
		else:
			grid[key] = [i]
	return max_radius

func _ensure_unit_spatial_index() -> void:
	# Tests may edit `units` directly. A size change still invalidates the index.
	if _unit_grid_size != units.size():
		_unit_grid_dirty = true
	if not _unit_grid_dirty:
		return
	_unit_grid_size = units.size()
	_unit_grid_max_radius = _fill_unit_grid(_unit_grid)
	_unit_grid_dirty = false

func invalidate_unit_spatial_index() -> void:
	_unit_grid_dirty = true
	_unit_grid_size = -1

func find_nearest_enemy(attacker: Entity, radius: float, can_attack_air: bool, include_buildings: bool = true) -> Entity:
	if attacker == null or not attacker.alive:
		return null
	_ensure_unit_spatial_index()
	var allows_buildings := include_buildings
	if attacker is Unit and (attacker as Unit).is_creep:
		allows_buildings = false
	var center: Vector3 = attacker.get_horizontal_position()
	var search_radius: float = radius + _unit_grid_max_radius
	var min_bx: int = floori((center.x - search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var max_bx: int = floori((center.x + search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var min_bz: int = floori((center.z - search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var max_bz: int = floori((center.z + search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var best: Entity = null
	var best_d2: float = INF
	var best_idx: int = 0x7fffffff
	var us: Array[Unit] = units
	for bz in range(min_bz, max_bz + 1):
		for bx in range(min_bx, max_bx + 1):
			var bucket: Variant = _unit_grid.get(bx * SPATIAL_BUCKET_STRIDE + bz)
			if bucket == null:
				continue
			for item in bucket:
				var idx: int = int(item)
				var u: Unit = us[idx]
				if not u.alive or GameData.teams_allied(u.team, attacker.team):
					continue
				if u.team == GameData.TEAM_NEUTRAL and attacker.team == GameData.TEAM_NEUTRAL:
					continue
				if u.is_air() and not can_attack_air:
					continue
				var dx: float = u.global_position.x - center.x
				var dz: float = u.global_position.z - center.z
				var reach: float = radius + u.radius
				var d2: float = dx * dx + dz * dz
				if d2 <= reach * reach and (d2 < best_d2 or (d2 == best_d2 and idx < best_idx)):
					best_d2 = d2
					best_idx = idx
					best = u
	if best != null:
		return best
	if not allows_buildings:
		return null
	var best_b: Entity = null
	var best_bd: float = 1e20
	for b in buildings:
		if not b.alive or GameData.teams_allied(b.team, attacker.team) or b.team == GameData.TEAM_NEUTRAL:
			continue
		var d: float = attacker.horizontal_distance_to(b)
		if d <= radius + b.radius and d < best_bd:
			best_bd = d
			best_b = b
	return best_b

func find_heal_target(unit: Unit, radius: float) -> Unit:
	if unit == null:
		return null
	_ensure_unit_spatial_index()
	var center: Vector3 = unit.get_horizontal_position()
	var search_radius: float = radius + _unit_grid_max_radius
	var min_bx: int = floori((center.x - search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var max_bx: int = floori((center.x + search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var min_bz: int = floori((center.z - search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var max_bz: int = floori((center.z + search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var best: Unit = null
	var best_ratio: float = 1.0
	var best_idx: int = 0x7fffffff
	var us: Array[Unit] = units
	for bz in range(min_bz, max_bz + 1):
		for bx in range(min_bx, max_bx + 1):
			var bucket: Variant = _unit_grid.get(bx * SPATIAL_BUCKET_STRIDE + bz)
			if bucket == null:
				continue
			for item in bucket:
				var idx: int = int(item)
				var u: Unit = us[idx]
				if not u.alive or u == unit or u.team != unit.team or u.is_creep or u.is_worker():
					continue
				if u.hp >= u.max_hp - 0.5:
					continue
				var dx: float = u.global_position.x - center.x
				var dz: float = u.global_position.z - center.z
				var reach: float = radius + u.radius
				if dx * dx + dz * dz > reach * reach:
					continue
				var ratio: float = u.hp / u.max_hp
				if ratio < best_ratio or (ratio == best_ratio and idx < best_idx):
					best_ratio = ratio
					best_idx = idx
					best = u
	return best

func find_debuff_target(unit: Unit, radius: float) -> Unit:
	if unit == null:
		return null
	_ensure_unit_spatial_index()
	var center: Vector3 = unit.get_horizontal_position()
	var search_radius: float = radius + _unit_grid_max_radius
	var min_bx: int = floori((center.x - search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var max_bx: int = floori((center.x + search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var min_bz: int = floori((center.z - search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var max_bz: int = floori((center.z + search_radius) * SPATIAL_BUCKET_INV) + SPATIAL_BUCKET_OFFSET
	var best: Unit = null
	var best_d2: float = INF
	var best_idx: int = 0x7fffffff
	var us: Array[Unit] = units
	for bz in range(min_bz, max_bz + 1):
		for bx in range(min_bx, max_bx + 1):
			var bucket: Variant = _unit_grid.get(bx * SPATIAL_BUCKET_STRIDE + bz)
			if bucket == null:
				continue
			for item in bucket:
				var idx: int = int(item)
				var u: Unit = us[idx]
				if not u.alive or GameData.teams_allied(u.team, unit.team) or u.is_creep or u.is_worker():
					continue
				var dx: float = u.global_position.x - center.x
				var dz: float = u.global_position.z - center.z
				var reach: float = radius + u.radius
				var d2: float = dx * dx + dz * dz
				if d2 <= reach * reach and (d2 < best_d2 or (d2 == best_d2 and idx < best_idx)):
					best_d2 = d2
					best_idx = idx
					best = u
	return best

func unit_perform_attack(attacker: Unit, target: Entity) -> void:
	if target == null or not target.alive:
		return
	play_sfx("attack_ranged" if attacker.projectile != "" else "attack_melee", -6.0, attacker)
	var dmg := attacker.atk_damage * attacker.damage_factor()
	dmg *= _special_damage_multiplier(attacker.team, attacker.get_horizontal_position())
	if attacker.projectile != "":
		_launch_projectile(attacker, target, dmg)
	else:
		_apply_attack_damage(attacker, target, target.get_horizontal_position(), dmg, attacker.splash)
		_spawn_attack_visual(attacker, target, attacker.projectile)

func _apply_attack_damage(attacker: Entity, target: Variant, center: Vector3, dmg: float, splash: float) -> void:
	var source: Node = attacker if is_instance_valid(attacker) else null
	if splash > 0.0:
		var victims: Array[Entity] = []
		for u in units:
			# Ground splash (the mortar) never reaches flying units; only a
			# direct air-capable attack may damage them.
			if u.alive and not u.is_air() and not GameData.teams_allied(u.team, attacker.team) and _dist_xz(u.get_horizontal_position(), center) <= splash + u.radius:
				victims.append(u)
		for b in buildings:
			if b.alive and not GameData.teams_allied(b.team, attacker.team) and _dist_xz(b.get_horizontal_position(), center) <= splash + b.radius:
				victims.append(b)
		for v in victims:
			v.take_damage(dmg, source)
	elif is_instance_valid(target) and target.alive:
		target.take_damage(dmg, source)

func _launch_projectile(attacker: Unit, target: Entity, dmg: float) -> void:
	var kind: String = attacker.projectile
	var start_pos: Vector3 = attacker.global_position + Vector3(0.0, 1.3 if not attacker.is_air() else 0.7, 0.0)
	var end_pos: Vector3 = target.get_aim_position() + Vector3(0.0, 0.8 if not target.is_building() else 1.0, 0.0)
	var dist: float = start_pos.distance_to(end_pos)
	var speed: float = float(GameData.PROJECTILE_SPEEDS.get(kind, 40.0))
	var duration: float = maxf(0.08, dist / speed)
	var node: MeshInstance3D = null
	if visual_enabled:
		node = _make_projectile_visual(kind)
		effects_root.add_child(node)
		node.global_position = start_pos
		node.set_meta("expire_at", sim_time + duration + 2.0)
	projectiles.append({
		"attacker": attacker,
		"target": target,
		"damage": dmg,
		"splash": attacker.splash,
		"kind": kind,
		"start": start_pos,
		"end": end_pos,
		"duration": duration,
		"remaining": duration,
		"node": node,
	})

func _make_projectile_visual(kind: String) -> MeshInstance3D:
	var colors := {
		"bullet": Color(1.0, 0.86, 0.35),
		"mortar": Color(1.0, 0.48, 0.2),
		"holy": Color(1.0, 0.95, 0.72),
		"bolt": Color(0.55, 0.9, 1.0),
	}
	var color: Color = colors.get(kind, Color(1.0, 0.9, 0.5))
	var m := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.24 if kind == "mortar" else 0.16
	sphere.height = sphere.radius * 2.0
	m.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color * 1.8
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	return m

func _update_projectiles(dt: float) -> void:
	if projectiles.is_empty():
		return
	var alive_list: Array[Dictionary] = []
	for proj in projectiles:
		proj["remaining"] = float(proj["remaining"]) - dt
		var target: Variant = proj.get("target")
		if is_instance_valid(target) and target.alive:
			proj["end"] = target.get_aim_position() + Vector3(0.0, 0.8 if not target.is_building() else 1.0, 0.0)
		var duration: float = maxf(0.001, float(proj["duration"]))
		if float(proj["remaining"]) <= 0.0:
			var attacker: Variant = proj.get("attacker")
			if is_instance_valid(attacker):
				var center: Vector3 = proj["end"]
				_apply_attack_damage(attacker, target, Vector3(center.x, 0.0, center.z), float(proj["damage"]), float(proj["splash"]))
				if float(proj["splash"]) > 0.0 and is_instance_valid(target):
					_spawn_impact_visual(center)
			var pnode: Variant = proj.get("node")
			if pnode != null and is_instance_valid(pnode):
				pnode.queue_free()
			continue
		var t: float = clampf(1.0 - float(proj["remaining"]) / duration, 0.0, 1.0)
		var start_pos: Vector3 = proj["start"]
		var end_pos: Vector3 = proj["end"]
		var pos: Vector3 = start_pos.lerp(end_pos, t)
		if String(proj["kind"]) == "mortar":
			pos.y += sin(PI * t) * 2.6
		var node: Variant = proj.get("node")
		if node != null and is_instance_valid(node):
			node.global_position = pos
		alive_list.append(proj)
	projectiles = alive_list

func _cleanup_transients() -> void:
	if effects_root == null:
		return
	for node in effects_root.get_children():
		var expire_at: Variant = node.get_meta("expire_at", -1.0)
		if float(expire_at) >= 0.0 and sim_time >= float(expire_at):
			node.queue_free()

func _clear_transients() -> void:
	projectiles.clear()
	if effects_root == null:
		return
	for node in effects_root.get_children():
		node.queue_free()

func _spawn_impact_visual(pos: Vector3) -> void:
	if not visual_enabled or effects_root == null:
		return
	var m := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 1.6
	sphere.height = 0.35
	m.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.45, 0.15)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.3, 0.1) * 1.5
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color.a = 0.55
	m.material_override = mat
	m.position = pos
	effects_root.add_child(m)
	m.set_meta("expire_at", sim_time + 1.2)
	var t := create_tween()
	t.tween_property(m, "scale", Vector3(1.8, 1.0, 1.8), 0.22)
	t.parallel().tween_property(mat, "albedo_color", Color(1.0, 0.45, 0.15, 0.0), 0.22)
	t.tween_callback(m.queue_free)

func building_perform_attack(attacker: Building, target: Entity) -> void:
	if target == null or not target.alive:
		return
	play_sfx("attack_ranged", -7.0, attacker)
	var dmg := attacker.atk_damage
	dmg *= _special_damage_multiplier(attacker.team, attacker.get_horizontal_position())
	target.take_damage(dmg, attacker)
	_spawn_attack_visual(attacker, target, "tower")

func _special_damage_multiplier(team: int, pos: Vector3) -> float:
	for sp in special_points:
		if GameData.teams_allied(sp.owner_team, team) and sp.point_type == GameData.SPECIAL_DEFENSE:
			if _dist_xz(sp.global_position, pos) <= GameData.SPECIAL_EFFECT_RADIUS:
				return 1.15
	return 1.0

func on_entity_damaged(entity: Entity, source: Node = null) -> void:
	if entity is Building:
		var building: Building = entity as Building
		if building.building_kind == "hq" and GameData.is_allied_team(building.team):
			last_attacked_ally_hqs[building.team] = {"building": building, "time": sim_time}

func get_last_attacked_ally_hq(target_team: int = -1, max_age: float = -1.0) -> Building:
	var best: Building = null
	var best_time: float = -1.0
	for key in last_attacked_ally_hqs.keys():
		var team_id: int = int(key)
		if target_team >= 0 and team_id != target_team:
			continue
		var entry: Dictionary = last_attacked_ally_hqs[key]
		var building: Building = entry.get("building") as Building
		if building == null or not is_instance_valid(building) or not building.alive:
			continue
		var attack_time: float = float(entry.get("time", -1.0))
		if max_age >= 0.0 and sim_time - attack_time > max_age:
			continue
		if attack_time > best_time:
			best_time = attack_time
			best = building
	return best

func on_entity_died(entity: Entity, source: Node = null) -> void:
	if entity == null:
		return
	if dead_queue.has(entity):
		return
	dead_queue.append(entity)
	var entry := {"time": sim_time, "label": entity.entity_label, "team": entity.team, "is_building": entity.is_building()}
	var source_label := ""
	if source != null and source is Entity:
		source_label = (source as Entity).entity_label
		entry["by"] = source_label
	if GameData.is_enemy_team(entity.team) and not entity.is_building():
		entry["event"] = "enemy_unit_killed"
	elif GameData.is_enemy_team(entity.team) and entity.is_building():
		entry["event"] = "enemy_building_killed"
	elif GameData.is_allied_team(entity.team):
		entry["event"] = "ally_lost"
	else:
		entry["event"] = "neutral_killed"
	kill_log.append(entry)
	if kill_log.size() > 80:
		kill_log.pop_front()
	if entity.is_building():
		battle_log.append({"time": sim_time, "text": "%s 摧毁了 %s 的 %s" % [source_label if source_label != "" else "战场", GameData.team_name(entity.team), entity.entity_label]})
	else:
		battle_log.append({"time": sim_time, "text": "%s 击杀了 %s" % [source_label if source_label != "" else "战场", entity.entity_label]})
	if battle_log.size() > 40:
		battle_log.pop_front()
	if entity is Unit and (entity as Unit).is_worker():
		release_worker(entity as Unit)
	if visual_enabled:
		_spawn_death_visual(entity)
	play_sfx("death", -3.0, entity)
	_notify_ai_entity_died(entity, source)

func _notify_ai_entity_died(entity: Entity, source: Node = null) -> void:
	for ai_entry in ais.values():
		var commander: AICommander = ai_entry
		if commander != null:
			commander.on_entity_died(entity, source as Entity)

func on_building_complete(building: Building) -> void:
	play_sfx("build_done", -4.0, building)
	for ai_entry in ais.values():
		var commander: AICommander = ai_entry
		if commander != null:
			commander.on_building_complete(building)

func on_hq_upgraded(hq: Building) -> void:
	for ai_entry in ais.values():
		var commander: AICommander = ai_entry
		if commander != null:
			commander.on_hq_upgraded(hq)

func _update_economy(dt: float) -> void:
	for n in resource_nodes:
		var nearest_hq: Building = null
		var nearest_d := 1e20
		for b in buildings:
			if not b.alive or b.building_kind != "hq" or b.constructing:
				continue
			var d := _dist_xz(b.global_position, n.global_position)
			if d <= GameData.HQ_ABSORB_RADIUS and d < nearest_d:
				nearest_d = d
				nearest_hq = b
		if nearest_hq != null:
			if n.team != nearest_hq.team:
				# A captured vein cannot keep serving the previous owner's worker.
				if n.assigned_worker != null and is_instance_valid(n.assigned_worker):
					var old_worker = n.assigned_worker
					if old_worker.team != nearest_hq.team:
						release_worker(old_worker)
				n.set_team(nearest_hq.team)
		elif n.team != -1:
			# No active HQ absorbs this vein anymore (for example, after an
			# expansion HQ is destroyed); clear its owner so it can be reclaimed.
			if n.assigned_worker != null and is_instance_valid(n.assigned_worker):
				release_worker(n.assigned_worker)
			n.set_team(-1)
	_release_inactive_worker_assignments()
	for b in buildings:
		if not b.alive or b.building_kind != "hq" or b.constructing:
			continue
		var base_income := 0.0
		for n in resource_nodes:
			if n.team == b.team and _dist_xz(b.global_position, n.global_position) <= GameData.HQ_ABSORB_RADIUS:
				base_income += n.get_effective_income()
		var gain := base_income * b.income_multiplier() * dt
		team_resources[b.team] = float(team_resources[b.team]) + gain
		income_total[b.team] = float(income_total.get(b.team, 0.0)) + gain

func _update_specials(dt: float) -> void:
	for sp in special_points:
		var counts: Dictionary = {0: 0, 1: 0, GameData.TEAM_ALLY_B: 0, GameData.TEAM_ENEMY_B: 0}
		for u in units:
			if not u.alive or u.team == GameData.TEAM_NEUTRAL:
				continue
			if _dist_xz(u.get_horizontal_position(), sp.global_position) <= GameData.SPECIAL_RADIUS:
				if counts.has(u.team):
					counts[u.team] = int(counts[u.team]) + 1
		var ally_count: int = int(counts[0]) + int(counts[GameData.TEAM_ALLY_B])
		var enemy_count: int = int(counts[1]) + int(counts[GameData.TEAM_ENEMY_B])
		sp.contested = ally_count > 0 and enemy_count > 0
		var capturing_team: int = -1
		var can_capture: bool = false
		if ally_count > 0 and enemy_count == 0:
			if not GameData.is_allied_team(sp.owner_team):
				capturing_team = GameData.TEAM_ALLY if int(counts[0]) > 0 else GameData.TEAM_ALLY_B
				can_capture = true
		elif enemy_count > 0 and ally_count == 0:
			if not GameData.is_enemy_team(sp.owner_team):
				capturing_team = GameData.TEAM_ENEMY if int(counts[1]) > 0 else GameData.TEAM_ENEMY_B
				can_capture = true
		if can_capture:
			if sp.capture_team != capturing_team:
				sp.capture_team = capturing_team
				sp.capture_progress = 0.0
			sp.capture_progress += dt
			if sp.capture_progress >= GameData.SPECIAL_CAPTURE_TIME:
				sp.owner_team = capturing_team
				sp.capture_progress = 0.0
				sp.capture_team = -1
				sp.refresh_visual()
				battle_log.append({"time": sim_time, "text": "%s占领了%s" % [GameData.team_name(capturing_team), GameData.SPECIAL_NAMES.get(sp.point_type, "")]})
				if battle_log.size() > 40:
					battle_log.pop_front()
		else:
			if sp.capture_progress > 0.0:
				sp.capture_progress = maxf(0.0, sp.capture_progress - dt * 0.5)
			if sp.capture_progress <= 0.0:
				sp.capture_team = -1
		# Healing effect for the owner and its allies.
		if sp.point_type == GameData.SPECIAL_HEAL and sp.owner_team >= 0:
			for u in units:
				if u.alive and not u.is_creep and GameData.teams_allied(u.team, sp.owner_team):
					if _dist_xz(u.get_horizontal_position(), sp.global_position) <= GameData.SPECIAL_EFFECT_RADIUS:
						u.hp = minf(u.max_hp, u.hp + u.max_hp * 0.02 * dt)

func _update_waves() -> void:
	if game_over or not waves_enabled:
		return
	if wave_number == 0 and sim_time >= next_wave_time:
		_spawn_wave()
		return
	if wave_number > 0 and sim_time >= next_wave_time:
		_spawn_wave()

func _wave_composition(n: int) -> Dictionary:
	var base: Dictionary
	if n <= 1:
		base = {"melee": 3, "ranged": 3, "scout": 1, "air": 1}
	elif n == 2:
		base = {"melee": 4, "ranged": 4, "support": 1, "air": 2}
	elif n == 3:
		base = {"melee": 4, "ranged": 4, "siege": 1, "scout": 1, "support": 1, "air": 2}
	elif n == 4:
		base = {"melee": 5, "ranged": 5, "siege": 1, "scout": 1, "support": 1, "air": 2}
	elif n == 5:
		base = {"melee": 6, "ranged": 6, "siege": 2, "scout": 1, "support": 1, "air": 3}
	else:
		base = {"melee": 7, "ranged": 7, "siege": 2, "scout": 1, "support": 1, "air": 3}
	# Difficulty compensation: scale the wave's total head-count by WAVE_SCALE
	# while keeping its unit-type identity intact.
	var base_total := 0
	for t in base.keys():
		base_total += int(base[t])
	var target_total := int(round(float(base_total) * GameData.WAVE_SCALE))
	var extra := maxi(0, target_total - base_total)
	var order: Array[String] = []
	for t in GameData.UNIT_ORDER:
		if base.has(t):
			order.append(t)
	var i := 0
	while extra > 0 and not order.is_empty():
		var t: String = order[i % order.size()]
		base[t] = int(base[t]) + 1
		extra -= 1
		i += 1
	return base

func _spawn_wave() -> void:
	wave_number += 1
	next_wave_time += WAVE_INTERVAL
	first_wave_spawned = true
	var comp := _wave_composition(wave_number)
	var hq := get_primary_hq(1)
	var base_pos := hq.global_position if hq != null else map_data.footprint_center("hq", MapData.S_ENEMY)
	var base_cell := map_data.world_to_cell(base_pos)
	var spawned: Array[Unit] = []
	var idx := 0
	for type in GameData.UNIT_ORDER:
		var count := int(comp.get(type, 0))
		for i in range(count):
			if get_team_unit_count(1) >= GameData.UNIT_CAP:
				break
			var angle := float(idx) * 0.9
			var ring := 5 + (idx % 3) * 2
			var cell := base_cell + Vector2i(roundi(cos(angle) * ring * 0.6), roundi(sin(angle) * ring * 0.6))
			cell = _find_open_cell(cell, 3, false)
			if cell.x < 0:
				continue
			var w: Vector3 = map_data.cell_to_world(cell, true)
			var u := spawn_unit(1, type, w, false)
			if u != null:
				spawned.append(u)
				idx += 1
	var target_hq := get_primary_hq(0)
	if target_hq != null:
		for u in spawned:
			u.order_attack_move(target_hq.global_position)
	wave_history.append({"wave": wave_number, "time": sim_time, "count": spawned.size(), "composition": comp})
	battle_log.append({"time": sim_time, "text": "第 %d 波敌军出动（%d 个单位）" % [wave_number, spawned.size()]})
	if battle_log.size() > 40:
		battle_log.pop_front()
	if ai != null:
		ai.on_wave_started(wave_number, spawned)

func _cleanup_dead() -> void:
	if dead_queue.is_empty():
		return
	var dead := dead_queue.duplicate()
	dead_queue.clear()
	for e in dead:
		if e is Building:
			var b := e as Building
			map_data.set_footprint(b.building_kind, b.top_left, 0)
			buildings.erase(b)
			if not b.alive:
				b.queue_free()
		elif e is Unit:
			var u := e as Unit
			if u.is_worker():
				release_worker(u)
			units.erase(u)
			u.queue_free()
	_unit_grid_dirty = true

func _check_game_over() -> void:
	if game_over:
		return
	var enemy_hqs: Array[Building] = get_team_hqs(GameData.TEAM_ENEMY)
	var ally_hqs: Array[Building] = get_team_hqs(GameData.TEAM_ALLY)
	if multi_ai_mode:
		enemy_hqs.append_array(get_team_hqs(GameData.TEAM_ENEMY_B))
		ally_hqs.append_array(get_team_hqs(GameData.TEAM_ALLY_B))
	var victory: bool = false
	var defeat: bool = false
	if enemy_hqs.is_empty():
		victory = true
	elif ally_hqs.is_empty():
		defeat = true
	if not victory and not defeat:
		return
	game_over = true
	running = false
	result = "victory" if victory else "defeat"
	if victory:
		result_detail = "黑棘城邦与紫星城邦的总部全部被摧毁。" if multi_ai_mode else "黑棘城邦的总部全部被摧毁。"
	else:
		result_detail = "银溪城邦和青岚城邦的总部全部被摧毁。"
	_clear_transients()
	for ai_entry in ais.values():
		var commander: AICommander = ai_entry
		if commander == null:
			continue
		var won: bool = GameData.is_allied_team(commander.team) if victory else GameData.is_enemy_team(commander.team)
		commander.on_game_over(won)

# ---------------------------------------------------------------------------
# Unit collision handling
# ---------------------------------------------------------------------------

## Units occupy their current grid cell as soft obstacles so fresh paths flow
## around a crowd. Flying units are not added: they pass over ground traffic.
func _update_unit_blockers() -> void:
	map_data.unit_blockers.clear()
	for entry in units:
		var u: Unit = entry
		if not u.alive or u.flying:
			continue
		var c: Vector2i = map_data.world_to_cell(u.global_position)
		if not map_data.in_bounds(c):
			continue
		var ci: int = map_data.idx(c)
		map_data.unit_blockers[ci] = int(map_data.unit_blockers.get(ci, 0)) + 1

## Push every overlapping pair apart. Ground units may only move onto a cell
## they could legally step to, so separation never shoves them through walls.
func _fill_collision_unit_grid(grid: Dictionary, keys: Array) -> void:
	grid.clear()
	keys.resize(units.size())
	for i in range(units.size()):
		var u: Unit = units[i]
		if not u.alive:
			keys[i] = -1
			continue
		var key: int = _unit_bucket_key(u.global_position)
		keys[i] = key
		if grid.has(key):
			var bucket: Array = grid[key]
			bucket.append(i)
		else:
			grid[key] = [i]

func _resolve_unit_overlaps() -> void:
	var grid: Dictionary = {}
	var keys: Array = []
	for _pass_index in range(3):
		# Rebuild each pass so separation applied in the previous pass is visible.
		_fill_collision_unit_grid(grid, keys)
		for i in range(units.size()):
			var a: Unit = units[i]
			if not a.alive:
				continue
			# Use the pass-start bucket of a. Other units move during the pass, but
			# every pair that was close at pass start is still visited; distances
			# below are always computed from the current positions.
			var a_key: int = int(keys[i])
			if a_key < 0:
				continue
			for oz in range(-1, 2):
				for ox in range(-1, 2):
					var bucket: Variant = grid.get(a_key + ox * SPATIAL_BUCKET_STRIDE + oz)
					if bucket == null:
						continue
					for item in bucket:
						var j: int = int(item)
						if j <= i:
							continue
						var b: Unit = units[j]
						if not b.alive:
							continue
						# Air units have no collision volume against ground traffic.
						# They only maintain soft spacing with friendly air units,
						# whether holding position, moving, or attacking.
						if a.flying != b.flying:
							continue
						# Units may only push friendly units aside; neutral and enemy
						# units stay put so the player's units cannot shove other armies.
						if not GameData.teams_allied(a.team, b.team):
							continue
						var pa: Vector3 = a.global_position
						var pb: Vector3 = b.global_position
						var dx: float = pb.x - pa.x
						var dz: float = pb.z - pa.z
						var min_dist: float = (a.radius + b.radius) * GameData.UNIT_COLLISION_FACTOR
						var dist2: float = dx * dx + dz * dz
						if dist2 >= min_dist * min_dist:
							continue
						var dist: float = sqrt(dist2)
						var dir_x: float
						var dir_z: float
						if dist > 0.001:
							dir_x = dx / dist
							dir_z = dz / dist
						else:
							# Deterministic fallback direction for perfectly stacked units.
							var ang: float = float((a.get_instance_id() + b.get_instance_id()) % 6283) * 0.001
							dir_x = cos(ang)
							dir_z = sin(ang)
						var push: float = (min_dist - dist) * 0.52
						_try_push_unit(a, Vector3(-dir_x * push, 0.0, -dir_z * push))
						_try_push_unit(b, Vector3(dir_x * push, 0.0, dir_z * push))
	# Units moved; the target/support index must be rebuilt on its next query.
	_unit_grid_dirty = true

func _try_push_unit(unit: Unit, delta: Vector3) -> void:
	if unit == null or not unit.alive:
		return
	var old_pos: Vector3 = unit.global_position
	var new_pos: Vector3 = Vector3(old_pos.x + delta.x, old_pos.y, old_pos.z + delta.z)
	if not unit.flying:
		var from_cell: Vector2i = map_data.world_to_cell(old_pos)
		var to_cell: Vector2i = map_data.world_to_cell(new_pos)
		if not map_data.can_step(from_cell, to_cell):
			return
	unit.global_position.x = new_pos.x
	unit.global_position.z = new_pos.z

func step_sim(dt: float) -> void:
	if game_over:
		return
	sim_time += dt
	_step_count += 1
	_update_economy(dt)
	_update_specials(dt)
	for b in buildings.duplicate():
		if b.alive:
			b._process_step(dt)
	for u in units.duplicate():
		if u.alive:
			u._process_step(dt)
	_resolve_unit_overlaps()
	_update_projectiles(dt)
	_cleanup_transients()
	_update_waves()
	for ai_entry in ais.values():
		var commander: AICommander = ai_entry
		if commander != null:
			commander.tick(dt)
	_update_visibility(dt)
	_cleanup_dead()
	_check_game_over()

func _spawn_attack_visual(attacker: Entity, target: Entity, kind: String) -> void:
	if not visual_enabled:
		return
	if kind == "mortar":
		spawn_effect_line(attacker.global_position + Vector3(0, 1.0, 0), target.global_position + Vector3(0, 0.6, 0), Color(1.0, 0.6, 0.2), 0.28)
	elif kind == "tower":
		spawn_effect_line(attacker.global_position + Vector3(0, 4.0, 0), target.global_position + Vector3(0, 0.8, 0), Color(0.55, 0.9, 1.0), 0.14)
	else:
		spawn_effect_line(attacker.global_position + Vector3(0, 1.1, 0), target.global_position + Vector3(0, 0.7, 0), Color(1.0, 0.9, 0.5), 0.12)

func spawn_effect_line(from: Vector3, to: Vector3, color: Color, duration: float = 0.15) -> void:
	if not visual_enabled:
		return
	var delta := to - from
	var length := delta.length()
	if length < 0.01:
		return
	var m := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.12, 0.12, length)
	m.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color * 1.2
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	m.position = (from + to) * 0.5
	var flat := Vector3(delta.x, 0.0, delta.z)
	if flat.length() > 0.01:
		var up := Vector3.UP
		var dir := flat.normalized()
		var right := dir.cross(up).normalized()
		var basis := Basis(right, up, dir)
		m.basis = basis
	effects_root.add_child(m)
	m.set_meta("expire_at", sim_time + duration + 1.0)
	var t := create_tween()
	t.tween_property(m, "scale", Vector3(0.01, 0.01, 1.0), duration)
	t.tween_callback(m.queue_free)

## A short, target-attached cue so support casts are legible in a crowded fight.
## Heal: green ring plus a cross. Debuff: violet ring plus a falling arrow.
## The caster-to-target line is still spawned separately.
func spawn_support_target_effect(target: Unit, kind: String) -> void:
	if not visual_enabled or target == null or not is_instance_valid(target) or not target.alive:
		return
	var is_heal: bool = kind == "heal"
	var col: Color = Color(0.3, 1.0, 0.55) if is_heal else Color(0.8, 0.42, 1.0)
	var root := Node3D.new()
	root.name = "HealFx" if is_heal else "DebuffFx"
	target.add_child(root)
	root.position = Vector3(0.0, 0.16, 0.0)
	root.scale = Vector3.ONE * 0.85
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(col.r, col.g, col.b, 0.95)
	mat.emission_enabled = true
	mat.emission = col * 1.4
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = target.radius * 0.62
	torus.outer_radius = target.radius * 0.86
	torus.rings = 24
	torus.ring_segments = 8
	ring.mesh = torus
	ring.material_override = mat
	ring.position.y = 0.05
	root.add_child(ring)
	var duration := 0.9
	if is_heal:
		for axis in [0, 1]:
			var bar := MeshInstance3D.new()
			var box := BoxMesh.new()
			if axis == 0:
				box.size = Vector3(target.radius * 0.95, 0.07, 0.17)
			else:
				box.size = Vector3(0.17, 0.07, target.radius * 0.95)
			bar.mesh = box
			bar.material_override = mat
			bar.position.y = 0.2
			root.add_child(bar)
	else:
		duration = 1.15
		var shaft := MeshInstance3D.new()
		var shaft_box := BoxMesh.new()
		shaft_box.size = Vector3(0.1, 0.5, 0.1)
		shaft.mesh = shaft_box
		shaft.material_override = mat
		shaft.position = Vector3(0.0, 3.05, 0.0)
		root.add_child(shaft)
		var head := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 0.26
		cone.height = 0.38
		cone.radial_segments = 8
		head.mesh = cone
		head.material_override = mat
		head.position = Vector3(0.0, 2.62, 0.0)
		head.rotation_degrees = Vector3(180.0, 0.0, 0.0)
		root.add_child(head)
	# Bind the tween to the effect root (a child of the target) so it is killed
	# automatically if the target dies before the fade finishes.
	var t: Tween = root.create_tween()
	t.tween_property(root, "scale", Vector3.ONE * 1.35, 0.3)
	t.parallel().tween_property(mat, "albedo_color", Color(col.r, col.g, col.b, 0.0), duration)
	t.tween_callback(root.queue_free)

func _spawn_death_visual(entity: Entity) -> void:
	if effects_root == null:
		return
	var m := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.8 if not entity.is_building() else 2.5
	sphere.height = 1.6 if not entity.is_building() else 5.0
	m.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.55, 0.2)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.35, 0.1) * 1.5
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	m.position = entity.global_position + Vector3(0, 1.0, 0)
	effects_root.add_child(m)
	m.set_meta("expire_at", sim_time + 1.2)
	var t := create_tween()
	t.tween_property(m, "scale", Vector3(3.0, 3.0, 3.0), 0.3)
	t.parallel().tween_property(m, "transparency", 1.0, 0.3)
	t.tween_callback(m.queue_free)

func _add_ping_bar(root: Node3D, mat: Material, a: Vector2, b: Vector2, thickness: float) -> void:
	var delta := b - a
	var length := delta.length()
	if length <= 0.001:
		return
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, 0.2, thickness)
	mi.mesh = box
	mi.material_override = mat
	mi.position = Vector3((a.x + b.x) * 0.5, 0.3, (a.y + b.y) * 0.5)
	mi.rotation.y = -atan2(delta.y, delta.x)
	root.add_child(mi)

func _add_ping_dot(root: Node3D, mat: Material, radius: float, pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	mi.mesh = sphere
	mi.material_override = mat
	mi.position = pos
	root.add_child(mi)

func _add_ping_ring(root: Node3D, mat: Material, inner: float, outer: float, pos: Vector3, scale_vec: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = inner
	torus.outer_radius = outer
	mi.mesh = torus
	mi.material_override = mat
	mi.position = pos
	mi.scale = scale_vec
	root.add_child(mi)

func _add_ping_shape(root: Node3D, mat: Material, shape: String) -> void:
	match shape:
		"star":
			for i in range(3):
				var angle := PI * float(i) / 3.0
				var v := Vector2(cos(angle), sin(angle)) * 3.8
				_add_ping_bar(root, mat, -v, v, 0.34)
			_add_ping_dot(root, mat, 0.62, Vector3(0, 0.45, 0))
		"shield":
			_add_ping_bar(root, mat, Vector2(-2.6, -2.7), Vector2(2.6, -2.7), 0.36)
			_add_ping_bar(root, mat, Vector2(-2.6, -2.7), Vector2(-2.6, 0.2), 0.36)
			_add_ping_bar(root, mat, Vector2(2.6, -2.7), Vector2(2.6, 0.2), 0.36)
			_add_ping_bar(root, mat, Vector2(-2.6, 0.2), Vector2(0, 3.0), 0.36)
			_add_ping_bar(root, mat, Vector2(2.6, 0.2), Vector2(0, 3.0), 0.36)
			_add_ping_dot(root, mat, 0.55, Vector3(0, 0.45, 0))
		"flag":
			_add_ping_bar(root, mat, Vector2(0, -3.2), Vector2(0, 3.2), 0.36)
			_add_ping_bar(root, mat, Vector2(0, -2.8), Vector2(2.7, -2.1), 0.34)
			_add_ping_bar(root, mat, Vector2(2.7, -2.1), Vector2(0, -1.3), 0.34)
		"chevron":
			_add_ping_bar(root, mat, Vector2(-2.9, -2.9), Vector2(0, -0.3), 0.38)
			_add_ping_bar(root, mat, Vector2(2.9, -2.9), Vector2(0, -0.3), 0.38)
			_add_ping_bar(root, mat, Vector2(-2.9, -0.5), Vector2(0, 2.1), 0.38)
			_add_ping_bar(root, mat, Vector2(2.9, -0.5), Vector2(0, 2.1), 0.38)
		"eye":
			_add_ping_ring(root, mat, 3.0, 3.4, Vector3(0, 0.15, 0), Vector3(1.0, 0.22, 0.55))
			_add_ping_dot(root, mat, 0.8, Vector3(0, 0.5, 0))
		"diamond":
			_add_ping_bar(root, mat, Vector2(0, -3.9), Vector2(3.1, 0), 0.36)
			_add_ping_bar(root, mat, Vector2(3.1, 0), Vector2(0, 3.9), 0.36)
			_add_ping_bar(root, mat, Vector2(0, 3.9), Vector2(-3.1, 0), 0.36)
			_add_ping_bar(root, mat, Vector2(-3.1, 0), Vector2(0, -3.9), 0.36)
			_add_ping_dot(root, mat, 0.58, Vector3(0, 0.45, 0))
		"bolt":
			_add_ping_bar(root, mat, Vector2(1.2, -3.8), Vector2(-2.4, -0.5), 0.38)
			_add_ping_bar(root, mat, Vector2(-2.4, -0.5), Vector2(0.4, -0.5), 0.38)
			_add_ping_bar(root, mat, Vector2(0.4, -0.5), Vector2(-1.2, 3.8), 0.38)
		"gear":
			_add_ping_ring(root, mat, 2.2, 2.55, Vector3(0, 0.15, 0), Vector3(1, 0.22, 1))
			for i in range(8):
				var angle := TAU * float(i) / 8.0
				var p := Vector3(cos(angle), 0.0, sin(angle)) * 3.1
				var mi := MeshInstance3D.new()
				var box := BoxMesh.new()
				box.size = Vector3(0.95, 0.2, 0.55)
				mi.mesh = box
				mi.material_override = mat
				mi.position = Vector3(p.x, 0.3, p.z)
				mi.rotation.y = -angle
				root.add_child(mi)
			_add_ping_dot(root, mat, 0.6, Vector3(0, 0.45, 0))
		_:
			_add_ping_bar(root, mat, Vector2(-4.0, 0), Vector2(4.0, 0), 0.34)
			_add_ping_bar(root, mat, Vector2(0, -4.0), Vector2(0, 4.0), 0.34)
			_add_ping_dot(root, mat, 0.62, Vector3(0, 0.45, 0))

func spawn_ping_marker(id: int, pos: Vector3, color: Color, is_beam: bool = true, ping_type: String = "attack") -> void:
	if not visual_enabled:
		return
	remove_ping_marker(id)
	var root := Node3D.new()
	root.position = Vector3(pos.x, map_data.height_at_world(pos) + 0.06, pos.z)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color * 1.5
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_add_ping_ring(root, mat, 4.35, 4.7, Vector3(0, 0.12, 0), Vector3(1, 0.2, 1))
	var shape := "crosshair"
	if GameData.PINGS.has(ping_type):
		shape = String(GameData.PINGS[ping_type].get("shape", "crosshair"))
	_add_ping_shape(root, mat, shape)
	if is_beam:
		var beam := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.12
		cyl.bottom_radius = 0.35
		cyl.height = 6.0
		beam.mesh = cyl
		beam.position.y = 3.1
		beam.material_override = mat
		root.add_child(beam)
	effects_root.add_child(root)
	ping_markers[id] = root

func remove_ping_marker(id: int) -> void:
	if ping_markers.has(id):
		var node = ping_markers[id]
		if is_instance_valid(node):
			node.queue_free()
		ping_markers.erase(id)

func set_ping_color(id: int, color: Color) -> void:
	if not ping_markers.has(id):
		return
	var root = ping_markers[id]
	if not is_instance_valid(root):
		return
	for child in root.get_children():
		if child is MeshInstance3D:
			var mat := (child as MeshInstance3D).material_override as StandardMaterial3D
			if mat != null:
				mat.albedo_color = color
				mat.emission = color * 1.5

func player_ping(type: String, pos: Vector3, target_team: int = -1) -> Dictionary:
	if game_over:
		return {"ok": false, "reason": "战斗已经结束"}
	var teams: Array[int] = []
	if multi_ai_mode:
		if target_team == -1:
			teams = get_friendly_ai_teams()
		elif GameData.is_allied_team(target_team):
			teams = [target_team]
	else:
		teams = [GameData.TEAM_ALLY]
	var results: Array[Dictionary] = []
	var accepted: bool = false
	for team_id in teams:
		var commander: AICommander = ais.get(team_id) as AICommander
		if commander == null:
			continue
		var result: Dictionary = commander.receive_ping(type, pos)
		results.append(result)
		if bool(result.get("ok", false)):
			accepted = true
	if not accepted:
		if results.size() == 1:
			return results[0]
		return {"ok": false, "reason": "没有可用的 AI 指挥官"}
	# 单个指挥官时保留旧接口形状（顶层包含 id/status），多 AI 扇出时返回聚合结果。
	if results.size() == 1:
		return results[0]
	return {"ok": true, "results": results}

func cancel_ping(id: int) -> void:
	for ai_entry in ais.values():
		var commander: AICommander = ai_entry
		if commander != null:
			commander.cancel_ping(id)

func toggle_pause() -> void:
	paused = not paused

func set_speed(value: float) -> void:
	speed = value
	paused = false

func add_log(text: String) -> void:
	battle_log.append({"time": sim_time, "text": text})
	if battle_log.size() > 40:
		battle_log.pop_front()

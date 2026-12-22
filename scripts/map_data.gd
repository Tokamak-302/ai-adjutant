class_name MapData
extends RefCounted

const SIZE := 56
const CELL := 4.0
const N := SIZE * SIZE
const CENTER_OFFSET := 27.5

const GROUND := 0
const HIGH := 1
const RAMP := 2
const OBSTACLE := 3
const ROCK := 4
const CRYSTAL := 5

const MAP_COUNT := 3
const MAP_NAMES: Array[String] = ["Concord LE", "Celestial Bastion", "Big Game Hunter"]
const MAP_DESCRIPTIONS: Array[String] = [
	"四角高地基地 · 中央密林与对称林地",
	"四角高地基地 · 中央星穹堡垒高地",
	"四角高地基地 · 中央猎场与更多扩张点",
]

const S_ALLY := Vector2i(8, 47)
const S_ENEMY := Vector2i(47, 8)
const S_ALLY_B := Vector2i(47, 47)
const S_ENEMY_B := Vector2i(8, 8)
const BASE_STARTS: Array[Vector2i] = [S_ALLY, S_ENEMY, S_ALLY_B, S_ENEMY_B]
# Every registered start cluster gets five veins. The offsets stay clear of the
# 2x2 HQ footprint.
const ALLY_START_OFFSETS: Array[Vector2i] = [
	Vector2i(-2, 0), Vector2i(2, -1), Vector2i(0, 2), Vector2i(-1, -2), Vector2i(1, 2),
]
const ENEMY_START_OFFSETS: Array[Vector2i] = [
	Vector2i(2, 0), Vector2i(-2, 1), Vector2i(0, -2), Vector2i(1, 2), Vector2i(-1, -2),
]
# Candidate cells for neutral expansion clusters. Each cluster deterministically
# picks 2-4 of these from the map seed.
const NEUTRAL_VEIN_OFFSETS: Array[Vector2i] = [
	Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1),
	Vector2i(0, 1), Vector2i(-2, 0), Vector2i(2, 0),
]
const NEUTRAL_VEIN_MIN := 2
const NEUTRAL_VEIN_MAX := 4
const BASE_PLATEAU_RADIUS := 7
# Fixed macro barriers along the two outer lanes. Without these, a start base
# could sometimes walk straight along the edge to the diagonally adjacent enemy
# base on seeds with a clear noise field.
const SIDE_BARRIER_CELLS: Array[Vector2i] = [
	Vector2i(8, 27), Vector2i(8, 28), Vector2i(47, 27), Vector2i(47, 28),
]

# Fixed macro layout: bases and base plateaus are identical every game.
# Details (neutral expansion centers, special points, veins, obstacles, creeps
# and decoration) are drawn from these pools with the per-game seed.
const CLUSTER_POOLS: Array = [
	[
		Vector2i(16, 16), Vector2i(40, 16), Vector2i(16, 40), Vector2i(40, 40),
		Vector2i(28, 18), Vector2i(28, 38), Vector2i(18, 28), Vector2i(38, 28),
		Vector2i(21, 21), Vector2i(35, 21), Vector2i(21, 35), Vector2i(35, 35),
	],
	[
		Vector2i(14, 20), Vector2i(42, 20), Vector2i(14, 36), Vector2i(42, 36),
		Vector2i(20, 14), Vector2i(36, 14), Vector2i(20, 42), Vector2i(36, 42),
		Vector2i(18, 28), Vector2i(38, 28), Vector2i(28, 18), Vector2i(28, 38),
	],
	[
		Vector2i(15, 15), Vector2i(41, 15), Vector2i(15, 41), Vector2i(41, 41),
		Vector2i(28, 15), Vector2i(28, 41), Vector2i(15, 28), Vector2i(41, 28),
		Vector2i(22, 23), Vector2i(34, 23), Vector2i(22, 33), Vector2i(34, 33),
		Vector2i(23, 18), Vector2i(33, 38),
	],
]

const SPECIAL_POOLS: Array = [
	[Vector2i(28, 22), Vector2i(28, 34), Vector2i(22, 28), Vector2i(34, 28)],
	[Vector2i(21, 28), Vector2i(35, 28), Vector2i(28, 21), Vector2i(28, 35)],
	[Vector2i(28, 20), Vector2i(28, 36), Vector2i(20, 28), Vector2i(36, 28)],
]

const FLOOR_DECOR_KINDS := 4
const FLOOR_DECOR_COUNT := 72

const DIRS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1),
]

var seed_value: int = 0
var variant: int = 0
var map_name: String = MAP_NAMES[0]
var rng := RandomNumberGenerator.new()
var cluster_centers: Array[Vector2i] = []
var special_centers: Array[Vector2i] = []
var guarded_indices: Dictionary = {}
var floor_decor: Array[Dictionary] = []
var cells: PackedByteArray = PackedByteArray()
var occupied: PackedByteArray = PackedByteArray()
var no_build: PackedByteArray = PackedByteArray()

var resource_cells: Array[Vector2i] = []
var clusters: Array = []
var special_defs: Array = []
var ramp_cells: Array[Vector2i] = []
var high_cells: Array[Vector2i] = []
# Cells occupied by units during the current simulation step. Paths avoid them
# where possible and fall back to unit-free terrain paths when crowded.
var unit_blockers: Dictionary = {}
var ally_ramp_cell: Vector2i = Vector2i(-1, -1)
var enemy_ramp_cell: Vector2i = Vector2i(-1, -1)
var ally_b_ramp_cell: Vector2i = Vector2i(-1, -1)
var enemy_b_ramp_cell: Vector2i = Vector2i(-1, -1)
var ally_exit_cell: Vector2i = Vector2i(-1, -1)
var enemy_exit_cell: Vector2i = Vector2i(-1, -1)
var ally_b_exit_cell: Vector2i = Vector2i(-1, -1)
var enemy_b_exit_cell: Vector2i = Vector2i(-1, -1)

# Precomputed terrain-only neighbour links. Building occupancy is checked live in
# find_path, so these links stay valid when buildings are placed or destroyed.
var _nbr_count: PackedByteArray = PackedByteArray()
var _nbr_idx: PackedInt32Array = PackedInt32Array()
var _nbr_mid1: PackedInt32Array = PackedInt32Array()
var _nbr_mid2: PackedInt32Array = PackedInt32Array()
var _nbr_cost: PackedFloat32Array = PackedFloat32Array()
# Shared Dijkstra distance fields for ground groups. All units heading toward
# the same destination sample the same field, so they pick the same corridor
# instead of each detouring around nearby friendly units.
const FLOW_CACHE_LIMIT := 48
var _flow_cache: Dictionary = {}
# _nearest_walkable is called by every path and flow-field query. Its BFS walks
# outward from the requested cell, so caching the answer saved per-unit per-step
# allocations while a squad is crossing the map. The occupancy cache is cleared
# whenever a building footprint changes.
var _nearest_cache: PackedInt32Array = PackedInt32Array()
var _nearest_ignore_cache: PackedInt32Array = PackedInt32Array()

func setup(map_seed: int, p_variant: int = 0) -> void:
	seed_value = map_seed
	variant = clampi(p_variant, 0, MAP_COUNT - 1)
	map_name = MAP_NAMES[variant]
	rng.seed = map_seed * 131 + variant * 7919 + 17
	_choose_layout()
	cells.resize(N)
	occupied.resize(N)
	no_build.resize(N)
	cells.fill(GROUND)
	occupied.fill(0)
	no_build.fill(0)
	_reset_nearest_caches()
	resource_cells.clear()
	clusters.clear()
	special_defs.clear()
	ramp_cells.clear()
	high_cells.clear()
	floor_decor.clear()
	unit_blockers.clear()
	ally_ramp_cell = Vector2i(-1, -1)
	enemy_ramp_cell = Vector2i(-1, -1)
	ally_b_ramp_cell = Vector2i(-1, -1)
	enemy_b_ramp_cell = Vector2i(-1, -1)
	ally_exit_cell = Vector2i(-1, -1)
	enemy_exit_cell = Vector2i(-1, -1)
	ally_b_exit_cell = Vector2i(-1, -1)
	enemy_b_exit_cell = Vector2i(-1, -1)
	_flow_cache.clear()

	_build_reservations()
	_place_base_plateaus()
	if variant == 1:
		_place_center_bastion()
	_place_plateaus()
	_place_obstacles()
	if variant != 1:
		_place_center_cover()
	_decorate_obstacles()
	_register_points()
	_ensure_connectivity()
	_place_side_barriers()
	_rebuild_terrain_lists()
	_register_no_build()
	_place_floor_decor()
	_build_nav_links()

func _choose_layout() -> void:
	cluster_centers.clear()
	special_centers.clear()
	guarded_indices.clear()
	var layout_rng := RandomNumberGenerator.new()
	layout_rng.seed = seed_value * 733 + variant * 1013 + 37
	var pool: Array = CLUSTER_POOLS[variant]
	var order: Array[int] = []
	for i in range(pool.size()):
		order.append(i)
	_shuffle_ints(order, layout_rng)
	var wanted: int = 6 if variant == 2 else layout_rng.randi_range(4, 6)
	for pool_index in order:
		var c: Vector2i = pool[pool_index]
		if not _layout_point_ok(c, 9, 9, false):
			continue
		if _near_any(c, cluster_centers, 7):
			continue
		cluster_centers.append(c)
		if cluster_centers.size() >= wanted:
			break
	if cluster_centers.size() < 4:
		for pool_index in order:
			var c: Vector2i = pool[pool_index]
			if _near_any(c, cluster_centers, 5) or _layout_point_ok(c, 7, 6, false) == false:
				continue
			cluster_centers.append(c)
			if cluster_centers.size() >= 4:
				break
	var special_pool: Array = SPECIAL_POOLS[variant]
	var special_order: Array[int] = []
	for i in range(special_pool.size()):
		special_order.append(i)
	_shuffle_ints(special_order, layout_rng)
	for pool_index in special_order:
		var c: Vector2i = special_pool[pool_index]
		if not _layout_point_ok(c, 8, 8, true):
			continue
		if _near_any(c, cluster_centers, 6) or _near_any(c, special_centers, 8):
			continue
		special_centers.append(c)
		if special_centers.size() >= 2:
			break
	if special_centers.size() < 2:
		for pool_index in special_order:
			var c: Vector2i = special_pool[pool_index]
			if _near_any(c, special_centers, 6) or _near_any(c, cluster_centers, 4):
				continue
			special_centers.append(c)
			if special_centers.size() >= 2:
				break
	# Two or three guarded neutral expansions per map; which ones are guarded is random.
	var neutral_indices: Array[int] = []
	for i in range(cluster_centers.size()):
		neutral_indices.append(i)
	_shuffle_ints(neutral_indices, layout_rng)
	var guarded_count: int = mini(layout_rng.randi_range(2, 3), neutral_indices.size())
	for i in range(guarded_count):
		guarded_indices[int(neutral_indices[i])] = true

func _layout_point_ok(c: Vector2i, base_min: int, center_min: int, allow_center_close: bool) -> bool:
	if not in_bounds(c):
		return false
	for base in BASE_STARTS:
		if (c - base).length_squared() < base_min * base_min:
			return false
	var center := Vector2i(SIZE / 2, SIZE / 2)
	var distance_to_center: int = (c - center).length_squared()
	if not allow_center_close and distance_to_center < center_min * center_min:
		return false
	if allow_center_close and distance_to_center < 4 * 4:
		return false
	return true

func _near_any(c: Vector2i, points: Array, minimum_distance: int) -> bool:
	for p in points:
		var v: Vector2i = p
		if (c - v).length_squared() < minimum_distance * minimum_distance:
			return true
	return false

func _shuffle_ints(values: Array[int], shuffle_rng: RandomNumberGenerator) -> void:
	for i in range(values.size() - 1, 0, -1):
		var j: int = shuffle_rng.randi_range(0, i)
		var tmp: int = values[i]
		values[i] = values[j]
		values[j] = tmp

func is_obstacle_value(value: int) -> bool:
	return value == OBSTACLE or value == ROCK or value == CRYSTAL

func is_obstacle_cell(cell: Vector2i) -> bool:
	return in_bounds(cell) and is_obstacle_value(int(cells[idx(cell)]))

func idx(cell: Vector2i) -> int:
	return cell.y * SIZE + cell.x

func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < SIZE and cell.y < SIZE

func cell_height(cell: Vector2i) -> float:
	if not in_bounds(cell):
		return 0.0
	var t := cells[idx(cell)]
	if t == HIGH:
		return 1.0
	if t == RAMP:
		return 0.5
	return 0.0

func height_at_world(pos: Vector3) -> float:
	return cell_height(world_to_cell(pos))

func is_terrain_walkable(cell: Vector2i) -> bool:
	if not in_bounds(cell):
		return false
	return not is_obstacle_value(int(cells[idx(cell)]))

func is_walkable(cell: Vector2i, ignore_occupied: bool = false) -> bool:
	if not is_terrain_walkable(cell):
		return false
	if not ignore_occupied and occupied[idx(cell)] != 0:
		return false
	return true

func can_step(a: Vector2i, b: Vector2i) -> bool:
	if not is_walkable(a) or not is_walkable(b):
		return false
	if absf(cell_height(a) - cell_height(b)) > 0.5:
		return false
	if a.x != b.x and a.y != b.y:
		var m1 := Vector2i(b.x, a.y)
		var m2 := Vector2i(a.x, b.y)
		if not is_walkable(m1) or not is_walkable(m2):
			return false
		if absf(cell_height(a) - cell_height(m1)) > 0.5 or absf(cell_height(b) - cell_height(m1)) > 0.5:
			return false
		if absf(cell_height(a) - cell_height(m2)) > 0.5 or absf(cell_height(b) - cell_height(m2)) > 0.5:
			return false
	return true

func can_place(kind: String, top_left: Vector2i) -> bool:
	var footprint: Array = GameData.FOOTPRINTS[kind]
	var base_height: float = cell_height(top_left)
	for off in footprint:
		var c: Vector2i = top_left + off
		if not in_bounds(c):
			return false
		var terrain: int = cells[idx(c)]
		if terrain != GROUND and terrain != HIGH:
			return false
		if absf(cell_height(c) - base_height) > 0.01:
			return false
		if occupied[idx(c)] != 0:
			return false
		if no_build[idx(c)] != 0:
			return false
	return true

func set_footprint(kind: String, top_left: Vector2i, value: int) -> void:
	for off in GameData.FOOTPRINTS[kind]:
		var c: Vector2i = top_left + off
		if in_bounds(c):
			occupied[idx(c)] = value
	_flow_cache.clear()
	_reset_nearest_caches()

func cell_to_world(cell: Vector2i, with_height: bool = true) -> Vector3:
	var x := (float(cell.x) - CENTER_OFFSET) * CELL
	var z := (float(cell.y) - CENTER_OFFSET) * CELL
	var y := cell_height(cell) if with_height else 0.0
	return Vector3(x, y, z)

func footprint_center(kind: String, top_left: Vector2i) -> Vector3:
	if kind == "tower":
		return cell_to_world(top_left)
	var c := Vector2(top_left.x + 0.5, top_left.y + 0.5)
	return Vector3((c.x - CENTER_OFFSET) * CELL, cell_height(top_left), (c.y - CENTER_OFFSET) * CELL)

func world_to_cell(pos: Vector3) -> Vector2i:
	var cx := clampi(int(round(pos.x / CELL + CENTER_OFFSET)), 0, SIZE - 1)
	var cz := clampi(int(round(pos.z / CELL + CENTER_OFFSET)), 0, SIZE - 1)
	return Vector2i(cx, cz)

func world_to_float_cell(pos: Vector3) -> Vector2:
	return Vector2(pos.x / CELL + CENTER_OFFSET, pos.z / CELL + CENTER_OFFSET)

func _reset_nearest_caches() -> void:
	_nearest_cache.resize(N)
	_nearest_cache.fill(-2)
	_nearest_ignore_cache.resize(N)
	_nearest_ignore_cache.fill(-2)

func _nearest_walkable(cell: Vector2i, ignore_occupied: bool = false) -> Vector2i:
	var start := Vector2i(clampi(cell.x, 0, SIZE - 1), clampi(cell.y, 0, SIZE - 1))
	var cache: PackedInt32Array = _nearest_ignore_cache if ignore_occupied else _nearest_cache
	if cache.size() != N:
		if ignore_occupied:
			_nearest_ignore_cache.resize(N)
			_nearest_ignore_cache.fill(-2)
			cache = _nearest_ignore_cache
		else:
			_nearest_cache.resize(N)
			_nearest_cache.fill(-2)
			cache = _nearest_cache
	var start_key: int = idx(start)
	if cache[start_key] != -2:
		var cached: int = cache[start_key]
		return Vector2i(cached % SIZE, cached / SIZE) if cached >= 0 else Vector2i(-1, -1)
	if is_walkable(start, ignore_occupied):
		cache[start_key] = start_key
		if ignore_occupied:
			_nearest_ignore_cache = cache
		else:
			_nearest_cache = cache
		return start
	var visited := PackedByteArray()
	visited.resize(N)
	visited.fill(0)
	var queue: Array[Vector2i] = [start]
	visited[start_key] = 1
	var head := 0
	var result := Vector2i(-1, -1)
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in DIRS:
			var n := c + d
			if not in_bounds(n):
				continue
			var ni := idx(n)
			if visited[ni] != 0:
				continue
			visited[ni] = 1
			if is_walkable(n, ignore_occupied):
				result = n
				head = queue.size()
				break
			queue.append(n)
	cache[start_key] = idx(result) if result.x >= 0 else -1
	if ignore_occupied:
		_nearest_ignore_cache = cache
	else:
		_nearest_cache = cache
	return result

func nearest_walkable(cell: Vector2i, ignore_occupied: bool = false) -> Vector2i:
	return _nearest_walkable(cell, ignore_occupied)

func find_path(start_cell: Vector2i, goal_cell: Vector2i, flying: bool = false, avoid_units: bool = true, avoid_cells: Dictionary = {}) -> Array[Vector2i]:
	# Individual A* is terrain/building aware only. Friendly units are handled by
	# local separation; putting them in the search grid makes groups splinter on
	# long detours and is the main reason units used to straggle behind.
	# avoid_cells adds a cost per cell without making it impassable; scouts use it
	# to take a detour around enemies and then rejoin their original route.
	return _find_path_core(start_cell, goal_cell, flying, false, avoid_cells)

func _build_flow_field(goal_cell: Vector2i) -> Dictionary:
	var goal: Vector2i = _nearest_walkable(goal_cell)
	if goal.x < 0:
		return {}
	var key: int = idx(goal)
	if _flow_cache.has(key):
		return _flow_cache[key] as Dictionary
	var dist: PackedFloat32Array = PackedFloat32Array()
	dist.resize(N)
	dist.fill(INF)
	var closed: PackedByteArray = PackedByteArray()
	closed.resize(N)
	closed.fill(0)
	var heap_idx: Array = []
	var heap_f: Array = []
	var start_idx: int = key
	dist[start_idx] = 0.0
	_heap_push(heap_idx, heap_f, start_idx, 0.0)
	while heap_idx.size() > 0:
		var cur_idx: int = _heap_pop(heap_idx, heap_f)
		if closed[cur_idx] != 0:
			continue
		closed[cur_idx] = 1
		var cur_g: float = dist[cur_idx]
		var link_base: int = cur_idx * 8
		var link_count: int = int(_nbr_count[cur_idx]) if _nbr_count.size() == N else 0
		for k in range(link_count):
			var ni: int = int(_nbr_idx[link_base + k])
			if ni < 0 or occupied[ni] != 0 or closed[ni] != 0:
				continue
			var mid: int = int(_nbr_mid1[link_base + k])
			if mid >= 0 and (occupied[mid] != 0 or occupied[int(_nbr_mid2[link_base + k])] != 0):
				continue
			var nd: float = cur_g + float(_nbr_cost[link_base + k])
			if nd < dist[ni]:
				dist[ni] = nd
				_heap_push(heap_idx, heap_f, ni, nd)
	var entry: Dictionary = {"goal": goal, "dist": dist}
	_flow_cache[key] = entry
	while _flow_cache.size() > FLOW_CACHE_LIMIT:
		_flow_cache.erase(_flow_cache.keys()[0])
	return entry

func flow_next_cell(from_cell: Vector2i, goal_cell: Vector2i) -> Vector2i:
	if not in_bounds(from_cell):
		return Vector2i(-1, -1)
	var field: Dictionary = _build_flow_field(goal_cell)
	if field.is_empty():
		return Vector2i(-1, -1)
	var dist: PackedFloat32Array = field["dist"]
	var cur_idx: int = idx(from_cell)
	if occupied[cur_idx] != 0:
		var nearest: Vector2i = _nearest_walkable(from_cell)
		if nearest.x < 0:
			return Vector2i(-1, -1)
		from_cell = nearest
		cur_idx = idx(from_cell)
	var best_idx: int = -1
	var best_dist: float = dist[cur_idx]
	if best_dist == INF:
		return Vector2i(-1, -1)
	var link_base: int = cur_idx * 8
	var link_count: int = int(_nbr_count[cur_idx]) if _nbr_count.size() == N else 0
	for k in range(link_count):
		var ni: int = int(_nbr_idx[link_base + k])
		if ni < 0 or occupied[ni] != 0:
			continue
		var mid: int = int(_nbr_mid1[link_base + k])
		if mid >= 0 and (occupied[mid] != 0 or occupied[int(_nbr_mid2[link_base + k])] != 0):
			continue
		if dist[ni] + 0.0001 < best_dist:
			best_dist = dist[ni]
			best_idx = ni
	if best_idx < 0:
		return Vector2i(-1, -1)
	return Vector2i(best_idx % SIZE, best_idx / SIZE)

func flow_goal_cell(goal_cell: Vector2i) -> Vector2i:
	return _nearest_walkable(goal_cell)

func clear_flow_cache() -> void:
	_flow_cache.clear()
	_reset_nearest_caches()

func _find_path_core(start_cell: Vector2i, goal_cell: Vector2i, flying: bool = false, avoid_units: bool = false, avoid_cells: Dictionary = {}) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var start := _nearest_walkable(start_cell)
	var goal := _nearest_walkable(goal_cell)
	if start.x < 0 or goal.x < 0:
		return out
	if start == goal:
		out.append(start)
		return out
	if flying:
		out.append(start)
		out.append(goal)
		return out
	var has_avoid: bool = not avoid_cells.is_empty()

	var g_score := PackedFloat32Array()
	g_score.resize(N)
	g_score.fill(INF)
	g_score[idx(start)] = 0.0
	var came := PackedInt32Array()
	came.resize(N)
	came.fill(-1)
	var closed := PackedByteArray()
	closed.resize(N)
	closed.fill(0)
	var heap_idx: Array = []
	var heap_f: Array = []
	var s_idx := idx(start)
	var g_idx := idx(goal)
	var use_links: bool = _nbr_count.size() == N
	_heap_push(heap_idx, heap_f, s_idx, _h(start, goal))

	while heap_idx.size() > 0:
		var cur_idx := _heap_pop(heap_idx, heap_f)
		if closed[cur_idx] != 0:
			continue
		closed[cur_idx] = 1
		if cur_idx == g_idx:
			break
		var cur := Vector2i(cur_idx % SIZE, cur_idx / SIZE)
		var cur_g := g_score[cur_idx]
		if use_links:
			var link_base := cur_idx * 8
			var link_count: int = _nbr_count[cur_idx]
			for k in range(link_count):
				var ni: int = _nbr_idx[link_base + k]
				if occupied[ni] != 0 or closed[ni] != 0:
					continue
				if avoid_units and _unit_blocks_cell(ni, s_idx, g_idx):
					continue
				var mid: int = _nbr_mid1[link_base + k]
				if mid >= 0 and (occupied[mid] != 0 or occupied[_nbr_mid2[link_base + k]] != 0):
					continue
				if avoid_units and mid >= 0 and (_unit_blocks_cell(mid, s_idx, g_idx) or _unit_blocks_cell(_nbr_mid2[link_base + k], s_idx, g_idx)):
					continue
				var link_penalty: float = 0.0
				if has_avoid:
					link_penalty = float(avoid_cells.get(ni, 0.0))
					if mid >= 0:
						link_penalty += float(avoid_cells.get(mid, 0.0)) + float(avoid_cells.get(_nbr_mid2[link_base + k], 0.0))
				var tentative_link: float = cur_g + _nbr_cost[link_base + k] + link_penalty
				if tentative_link < g_score[ni]:
					g_score[ni] = tentative_link
					came[ni] = cur_idx
					_heap_push(heap_idx, heap_f, ni, tentative_link + _h(Vector2i(ni % SIZE, ni / SIZE), goal))
		else:
			for d in DIRS:
				var n := cur + d
				if not in_bounds(n):
					continue
				if not can_step(cur, n):
					continue
				var ni := idx(n)
				if closed[ni] != 0:
					continue
				if avoid_units and _unit_blocks_cell(ni, s_idx, g_idx):
					continue
				if avoid_units and d.x != 0 and d.y != 0:
					var m1 := Vector2i(n.x, cur.y)
					var m2 := Vector2i(cur.x, n.y)
					if _unit_blocks_cell(idx(m1), s_idx, g_idx) or _unit_blocks_cell(idx(m2), s_idx, g_idx):
						continue
				var step_cost := 1.41421356 if (d.x != 0 and d.y != 0) else 1.0
				if has_avoid:
					step_cost += float(avoid_cells.get(ni, 0.0))
				var tentative := cur_g + step_cost
				if tentative < g_score[ni]:
					g_score[ni] = tentative
					came[ni] = cur_idx
					_heap_push(heap_idx, heap_f, ni, tentative + _h(n, goal))

	if came[g_idx] == -1 and s_idx != g_idx:
		return out
	var rev: Array[Vector2i] = []
	var cur_i := g_idx
	while cur_i != -1:
		rev.append(Vector2i(cur_i % SIZE, cur_i / SIZE))
		if cur_i == s_idx:
			break
		cur_i = came[cur_i]
	if rev.size() == 0 or rev[rev.size() - 1] != start:
		return out
	rev.reverse()
	return rev

func path_to_world(path: Array[Vector2i], flying: bool = false) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for c in path:
		var p := cell_to_world(c, not flying)
		if flying:
			p.y = 0.0
		out.append(p)
	return out

func path_length(path: Array[Vector2i]) -> float:
	if path.size() < 2:
		return 0.0
	var total := 0.0
	for i in range(1, path.size()):
		var a := cell_to_world(path[i - 1], false)
		var b := cell_to_world(path[i], false)
		total += a.distance_to(b)
	return total

func path_distance(start_cell: Vector2i, goal_cell: Vector2i) -> float:
	return path_length(find_path(start_cell, goal_cell))

func _unit_blocks_cell(cell_idx: int, s_idx: int, g_idx: int) -> bool:
	if cell_idx == s_idx or cell_idx == g_idx:
		return false
	return unit_blockers.has(cell_idx)

func _h(a: Vector2i, b: Vector2i) -> float:
	var dx := absi(a.x - b.x)
	var dy := absi(a.y - b.y)
	return float(maxi(dx, dy)) + 0.41421356 * float(mini(dx, dy))

func _build_nav_links() -> void:
	_nbr_count.resize(N)
	_nbr_count.fill(0)
	_nbr_idx.resize(N * 8)
	_nbr_idx.fill(-1)
	_nbr_mid1.resize(N * 8)
	_nbr_mid1.fill(-1)
	_nbr_mid2.resize(N * 8)
	_nbr_mid2.fill(-1)
	_nbr_cost.resize(N * 8)
	_nbr_cost.fill(0.0)
	for y in range(SIZE):
		for x in range(SIZE):
			var a := Vector2i(x, y)
			if not is_terrain_walkable(a):
				continue
			var base: int = idx(a) * 8
			var count: int = 0
			for d in DIRS:
				var b := a + d
				if not in_bounds(b) or not is_terrain_walkable(b):
					continue
				if absf(cell_height(a) - cell_height(b)) > 0.5:
					continue
				var mid1: int = -1
				var mid2: int = -1
				if d.x != 0 and d.y != 0:
					var m1 := Vector2i(b.x, a.y)
					var m2 := Vector2i(a.x, b.y)
					if not is_terrain_walkable(m1) or not is_terrain_walkable(m2):
						continue
					if absf(cell_height(a) - cell_height(m1)) > 0.5 or absf(cell_height(b) - cell_height(m1)) > 0.5:
						continue
					if absf(cell_height(a) - cell_height(m2)) > 0.5 or absf(cell_height(b) - cell_height(m2)) > 0.5:
						continue
					mid1 = idx(m1)
					mid2 = idx(m2)
				var slot: int = base + count
				_nbr_idx[slot] = idx(b)
				_nbr_cost[slot] = 1.41421356 if (d.x != 0 and d.y != 0) else 1.0
				_nbr_mid1[slot] = mid1
				_nbr_mid2[slot] = mid2
				count += 1
			_nbr_count[idx(a)] = count

func _heap_push(h_idx: Array, h_f: Array, value: int, f: float) -> void:
	h_idx.append(value)
	h_f.append(f)
	var i := h_idx.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if h_f[p] <= h_f[i]:
			break
		var ti = h_idx[p]
		h_idx[p] = h_idx[i]
		h_idx[i] = ti
		var tf = h_f[p]
		h_f[p] = h_f[i]
		h_f[i] = tf
		i = p

func _heap_pop(h_idx: Array, h_f: Array) -> int:
	var root = h_idx[0]
	var last_i = h_idx.pop_back()
	var last_f = h_f.pop_back()
	if h_idx.size() > 0:
		h_idx[0] = last_i
		h_f[0] = last_f
		var i := 0
		var n := h_idx.size()
		while true:
			var l := 2 * i + 1
			var r := l + 1
			var smallest := i
			if l < n and h_f[l] < h_f[smallest]:
				smallest = l
			if r < n and h_f[r] < h_f[smallest]:
				smallest = r
			if smallest == i:
				break
			var ti = h_idx[i]
			h_idx[i] = h_idx[smallest]
			h_idx[smallest] = ti
			var tf = h_f[i]
			h_f[i] = h_f[smallest]
			h_f[smallest] = tf
			i = smallest
	return root

func _build_reservations() -> void:
	# Clearings are kept as ground before any plateau/obstacle is placed.
	for base in BASE_STARTS:
		_clear_circle(base, 8, false)
	for c in cluster_centers:
		_clear_circle(c, 5, false)
	for c in special_centers:
		_clear_circle(c, 6, false)
	for base in BASE_STARTS:
		for off in _start_vein_offsets(base):
			var rc: Vector2i = base + off
			if in_bounds(rc):
				_clear_circle(rc, 1, false)
	for c in cluster_centers:
		for off in NEUTRAL_VEIN_OFFSETS:
			var rc: Vector2i = c + off
			if in_bounds(rc):
				_clear_circle(rc, 1, false)

func _start_vein_offsets(base: Vector2i) -> Array[Vector2i]:
	# Generic across BASE_STARTS: a new fourth base defaults to the five-vein
	# allied pattern without touching cluster registration order.
	return ENEMY_START_OFFSETS if base == S_ENEMY or base == S_ENEMY_B else ALLY_START_OFFSETS

func _clear_circle(center: Vector2i, radius: int, only_reserved: bool) -> void:
	for y in range(center.y - radius, center.y + radius + 1):
		for x in range(center.x - radius, center.x + radius + 1):
			var c := Vector2i(x, y)
			if not in_bounds(c):
				continue
			var dx := x - center.x
			var dy := y - center.y
			if dx * dx + dy * dy <= radius * radius:
				if only_reserved and cells[idx(c)] != GROUND:
					continue
				cells[idx(c)] = GROUND

func _is_terrain_reserved(c: Vector2i) -> bool:
	for base in BASE_STARTS:
		if (c - base).length_squared() <= 9 * 9:
			return true
	for cc in cluster_centers:
		if (c - cc).length_squared() <= 6 * 6:
			return true
	for sc in special_centers:
		if (c - sc).length_squared() <= 7 * 7:
			return true
	# Keep the central feature clear. Celestial Bastion needs a larger central
	# reservation for its high-ground fortress; the other maps reserve only a
	# small central cover area.
	var center := Vector2i(SIZE / 2, SIZE / 2)
	var center_radius: int = 8 if variant == 1 else 4
	if (c - center).length_squared() <= center_radius * center_radius:
		return true
	for barrier in SIDE_BARRIER_CELLS:
		if (c - barrier).length_squared() <= 3 * 3:
			return true
	return false

func _place_base_plateaus() -> void:
	# Each corner base sits on its own raised plateau with exactly one ramp.
	# The ramps face north/south rather than toward the opposite base, so the
	# straight line between the two bases always crosses a cliff.
	for base_var in BASE_STARTS:
		var base: Vector2i = base_var
		for y in range(base.y - BASE_PLATEAU_RADIUS, base.y + BASE_PLATEAU_RADIUS + 1):
			for x in range(base.x - BASE_PLATEAU_RADIUS, base.x + BASE_PLATEAU_RADIUS + 1):
				var c := Vector2i(x, y)
				if not in_bounds(c):
					continue
				if (c - base).length_squared() <= BASE_PLATEAU_RADIUS * BASE_PLATEAU_RADIUS:
					cells[idx(c)] = HIGH
		var dir: Vector2i = Vector2i(0, 1) if base == S_ENEMY or base == S_ENEMY_B else Vector2i(0, -1)
		var ramp: Vector2i = base + dir * BASE_PLATEAU_RADIUS
		var exit: Vector2i = ramp + dir
		if in_bounds(ramp) and cells[idx(ramp)] == HIGH:
			cells[idx(ramp)] = RAMP
		if base == S_ALLY:
			ally_ramp_cell = ramp
			ally_exit_cell = exit
		elif base == S_ENEMY:
			enemy_ramp_cell = ramp
			enemy_exit_cell = exit
		elif base == S_ENEMY_B:
			enemy_b_ramp_cell = ramp
			enemy_b_exit_cell = exit
		else:
			ally_b_ramp_cell = ramp
			ally_b_exit_cell = exit

func _is_base_plateau_cell(c: Vector2i) -> bool:
	for base in BASE_STARTS:
		if (c - base).length_squared() <= BASE_PLATEAU_RADIUS * BASE_PLATEAU_RADIUS:
			return true
	return false

func _place_plateaus() -> void:
	var placed := 0
	var attempts := 0
	var wanted: int = 6
	if variant == 1:
		wanted = 5
	elif variant == 2:
		wanted = 8
	while placed < wanted and attempts < 400:
		attempts += 1
		var w := rng.randi_range(4, 8)
		var h := rng.randi_range(3, 7)
		var x := rng.randi_range(2, SIZE - 2 - w)
		var y := rng.randi_range(2, SIZE - 2 - h)
		var ok := true
		for yy in range(y - 1, y + h + 1):
			for xx in range(x - 1, x + w + 1):
				var c := Vector2i(xx, yy)
				if not in_bounds(c) or _is_terrain_reserved(c):
					ok = false
					break
				if cells[idx(c)] == HIGH:
					ok = false
					break
				if xx >= x and xx < x + w and yy >= y and yy < y + h and is_obstacle_value(int(cells[idx(c)])):
					ok = false
					break
			if not ok:
				break
		if not ok:
			continue
		for yy in range(y, y + h):
			for xx in range(x, x + w):
				var c := Vector2i(xx, yy)
				cells[idx(c)] = HIGH
		var candidates: Array[Vector2i] = [
			Vector2i(x + w / 2, y + h),
			Vector2i(x + w / 2, y - 1),
			Vector2i(x - 1, y + h / 2),
			Vector2i(x + w, y + h / 2),
		]
		for i in range(candidates.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp := candidates[i]
			candidates[i] = candidates[j]
			candidates[j] = tmp
		var ramps := 0
		for rc in candidates:
			if not in_bounds(rc) or _is_terrain_reserved(rc):
				continue
			if cells[idx(rc)] == HIGH or is_obstacle_value(int(cells[idx(rc)])):
				continue
			cells[idx(rc)] = RAMP
			ramp_cells.append(rc)
			ramps += 1
			if ramps >= 2:
				break
		if ramps == 0:
			for yy in range(y, y + h):
				for xx in range(x, x + w):
					cells[idx(Vector2i(xx, yy))] = GROUND
		else:
			placed += 1

func _place_obstacles() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value + variant * 977
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.085 if variant == 1 else 0.078
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 2
	var obstacle_threshold: float = 0.20 if variant == 1 else 0.17
	for y in range(SIZE):
		for x in range(SIZE):
			var c := Vector2i(x, y)
			var i := idx(c)
			if x == 0 or y == 0 or x == SIZE - 1 or y == SIZE - 1:
				if cells[i] == GROUND or cells[i] == RAMP:
					cells[i] = OBSTACLE
				continue
			if _is_terrain_reserved(c):
				continue
			if cells[i] != GROUND:
				continue
			var n := noise.get_noise_2d(float(x), float(y))
			if n > obstacle_threshold:
				cells[i] = OBSTACLE

func _place_side_barriers() -> void:
	# The fixed outer-lane rocks keep direct vertical base-to-base lines closed.
	for cell in SIDE_BARRIER_CELLS:
		if in_bounds(cell):
			cells[idx(cell)] = ROCK


func _place_center_bastion() -> void:
	# Celestial Bastion: a central high-ground fortress connected by four ramps.
	var center := Vector2i(SIZE / 2, SIZE / 2)
	var radius := 5
	for y in range(center.y - radius, center.y + radius + 1):
		for x in range(center.x - radius, center.x + radius + 1):
			var c := Vector2i(x, y)
			if in_bounds(c) and (c - center).length_squared() <= radius * radius:
				cells[idx(c)] = HIGH
	for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var ramp: Vector2i = center + dir * radius
		if in_bounds(ramp) and cells[idx(ramp)] == HIGH:
			cells[idx(ramp)] = RAMP

func _place_center_cover() -> void:
	# Central terrain feature that blocks the direct base-to-base line. It is a
	# deliberate fixed macro element; its exact shape differs by map template.
	var center := Vector2i(SIZE / 2, SIZE / 2)
	var radius: int = 4 if variant == 2 else 3
	for y in range(center.y - radius, center.y + radius + 1):
		for x in range(center.x - radius, center.x + radius + 1):
			var c := Vector2i(x, y)
			if not in_bounds(c):
				continue
			var dx := absi(x - center.x)
			var dy := absi(y - center.y)
			if dx + dy <= radius and cells[idx(c)] == GROUND:
				cells[idx(c)] = OBSTACLE

func _decorate_obstacles() -> void:
	# Replace part of the forest with two additional obstacle visuals. ROCK and
	# CRYSTAL use the same navigation blocking rules as trees.
	var decor_rng := RandomNumberGenerator.new()
	decor_rng.seed = seed_value * 313 + variant * 911 + 29
	for y in range(SIZE):
		for x in range(SIZE):
			var c := Vector2i(x, y)
			var i := idx(c)
			if cells[i] != OBSTACLE:
				continue
			if _is_terrain_reserved(c):
				continue
			var roll: float = decor_rng.randf()
			if roll < 0.16:
				cells[i] = ROCK
			elif roll < 0.30 and variant == 2:
				cells[i] = CRYSTAL
			elif roll < 0.26:
				cells[i] = CRYSTAL

func _place_floor_decor() -> void:
	# Purely visual ground patches: no collision, no vision and no building rule.
	var decor_rng := RandomNumberGenerator.new()
	decor_rng.seed = seed_value * 503 + variant * 613 + 41
	var occupied_cells: Dictionary = {}
	for rc in resource_cells:
		occupied_cells[idx(rc)] = true
	var attempts := 0
	var count: int = FLOOR_DECOR_COUNT + (24 if variant == 2 else 0)
	while floor_decor.size() < count and attempts < 3000:
		attempts += 1
		var c := Vector2i(decor_rng.randi_range(1, SIZE - 2), decor_rng.randi_range(1, SIZE - 2))
		var i := idx(c)
		if cells[i] != GROUND or occupied_cells.has(i):
			continue
		if floor_decor.any(func(d): return int(d["cell_i"]) == i):
			continue
		floor_decor.append({
			"cell": c,
			"cell_i": i,
			"kind": decor_rng.randi_range(0, FLOOR_DECOR_KINDS - 1),
			"rotation": decor_rng.randi_range(0, 7),
			"scale": decor_rng.randf_range(0.7, 1.4),
		})

func _register_points() -> void:
	# Starting corner clusters. The second allied base is appended after the
	# neutral clusters so existing neutral cluster indices stay stable.
	_register_start_cluster(S_ALLY, int(GameData.TEAM_ALLY), ALLY_START_OFFSETS)
	_register_start_cluster(S_ENEMY, int(GameData.TEAM_ENEMY), ENEMY_START_OFFSETS)
	# Four neutral clusters; the two far-side clusters are guarded. Vein count
	# and cells are deterministic from the map seed and this cluster's index.
	for ci in range(cluster_centers.size()):
		var center: Vector2i = cluster_centers[ci]
		var offsets: Array = NEUTRAL_VEIN_OFFSETS.duplicate()
		var vein_rng := RandomNumberGenerator.new()
		vein_rng.seed = seed_value * 131 + variant * 7919 + 7919 * (ci + 1) + 104729
		var vein_count: int = vein_rng.randi_range(NEUTRAL_VEIN_MIN, NEUTRAL_VEIN_MAX)
		for i in range(offsets.size() - 1, 0, -1):
			var j: int = vein_rng.randi_range(0, i)
			var tmp: Vector2i = offsets[i]
			offsets[i] = offsets[j]
			offsets[j] = tmp
		var cells_list: Array[Vector2i] = []
		for k in range(vein_count):
			var off: Vector2i = offsets[k]
			var c: Vector2i = center + off
			cells_list.append(c)
			resource_cells.append(c)
		clusters.append({
			"center": center,
			"cells": cells_list,
			"guarded": guarded_indices.has(ci),
			"start_team": -1,
		})
	_register_start_cluster(S_ALLY_B, int(GameData.TEAM_ALLY_B), ALLY_START_OFFSETS)
	_register_start_cluster(S_ENEMY_B, int(GameData.TEAM_ENEMY_B), ENEMY_START_OFFSETS)
	# Two special points, positions random per game; heal/defense types are
	# shuffled so the pair does not always occur in the same order.
	var types := [GameData.SPECIAL_HEAL, GameData.SPECIAL_DEFENSE]
	if rng.randf() < 0.5:
		types.reverse()
	for si in range(special_centers.size()):
		special_defs.append({"cell": special_centers[si], "type": types[si]})

func _register_start_cluster(center: Vector2i, team_id: int, offsets: Array) -> void:
	var cells_list: Array[Vector2i] = []
	for off in offsets:
		var c: Vector2i = center + off
		cells_list.append(c)
		resource_cells.append(c)
	clusters.append({
		"center": center,
		"cells": cells_list,
		"guarded": false,
		"start_team": team_id,
	})

func _register_no_build() -> void:
	for c in resource_cells:
		if in_bounds(c):
			no_build[idx(c)] = 1
	for sd in special_defs:
		var center: Vector2i = sd["cell"]
		for y in range(center.y - 3, center.y + 4):
			for x in range(center.x - 3, center.x + 4):
				var c := Vector2i(x, y)
				if in_bounds(c) and (c - center).length_squared() <= 9:
					no_build[idx(c)] = 1
	_protect_base_exits()

func _protect_base_exits() -> void:
	# Every base has a single ramp. Reserve a 3-wide corridor from the plateau
	# interior through the ramp/exit and a few cells outside, so a 2x2 production
	# building can never wall in the starting force.
	var exits: Array[Vector2i] = [ally_ramp_cell, enemy_ramp_cell, ally_b_ramp_cell, enemy_b_ramp_cell]
	var exit_cells: Array[Vector2i] = [ally_exit_cell, enemy_exit_cell, ally_b_exit_cell, enemy_b_exit_cell]
	for i in range(exits.size()):
		var ramp: Vector2i = exits[i]
		var exit_cell: Vector2i = exit_cells[i]
		if not in_bounds(ramp) or not in_bounds(exit_cell):
			continue
		var dir: Vector2i = exit_cell - ramp
		if dir == Vector2i.ZERO:
			continue
		var lateral := Vector2i(-dir.y, dir.x)
		for step in range(-4, 5):
			var center: Vector2i = ramp + dir * step
			for side in range(-1, 2):
				var c: Vector2i = center + lateral * side
				if in_bounds(c):
					no_build[idx(c)] = 1

func _ensure_connectivity() -> void:
	var root := S_ALLY
	if in_bounds(ally_exit_cell) and is_walkable(ally_exit_cell, true):
		root = ally_exit_cell
	var targets: Array[Vector2i] = [S_ENEMY, S_ALLY_B, S_ENEMY_B]
	if in_bounds(enemy_exit_cell):
		targets.append(enemy_exit_cell)
	if in_bounds(ally_b_exit_cell):
		targets.append(ally_b_exit_cell)
	if in_bounds(enemy_b_exit_cell):
		targets.append(enemy_b_exit_cell)
	targets.append_array(cluster_centers)
	targets.append_array(special_centers)
	# Every generated vein (start and neutral) must be reachable, so new start
	# bases or random expansion vein counts need no hardcoded target list here.
	targets.append_array(resource_cells)
	targets.append_array(ramp_cells)
	for target in targets:
		if not in_bounds(target):
			continue
		if _reachable(S_ALLY, target):
			continue
		_carve_l_path(root, target)
	# High ground must be connected through its ramps.
	for hc in high_cells:
		if not in_bounds(hc):
			continue
		if _reachable(S_ALLY, hc):
			continue
		_carve_l_path(root, hc)
	# Final guarantee for all start points.
	for target in [S_ENEMY, S_ALLY_B, S_ENEMY_B] + cluster_centers + special_centers:
		if not _reachable(S_ALLY, target):
			_carve_l_path(root, target)
	if in_bounds(enemy_exit_cell) and not _reachable(S_ALLY, enemy_exit_cell):
		_carve_l_path(root, enemy_exit_cell)
	if in_bounds(ally_b_exit_cell) and not _reachable(S_ALLY, ally_b_exit_cell):
		_carve_l_path(root, ally_b_exit_cell)
	if in_bounds(enemy_b_exit_cell) and not _reachable(S_ALLY, enemy_b_exit_cell):
		_carve_l_path(root, enemy_b_exit_cell)

func _reachable(start: Vector2i, goal: Vector2i) -> bool:
	if start == goal:
		return is_walkable(start, true)
	if not is_walkable(start, true) or not is_walkable(goal, true):
		return false
	var visited := PackedByteArray()
	visited.resize(N)
	visited.fill(0)
	var queue: Array[Vector2i] = [start]
	visited[idx(start)] = 1
	var head := 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		if c == goal:
			return true
		for d in DIRS:
			var n := c + d
			if not in_bounds(n):
				continue
			var ni := idx(n)
			if visited[ni] != 0:
				continue
			if not can_step(c, n):
				continue
			visited[ni] = 1
			queue.append(n)
	return false

func _carve_l_path(a: Vector2i, b: Vector2i) -> void:
	var horizontal_first := rng.randf() < 0.5
	var cur := a
	var points: Array[Vector2i] = []
	if horizontal_first:
		var step_x := 1 if b.x >= a.x else -1
		for x in range(a.x, b.x + step_x, step_x):
			points.append(Vector2i(x, a.y))
		var step_y := 1 if b.y >= a.y else -1
		for y in range(a.y, b.y + step_y, step_y):
			points.append(Vector2i(b.x, y))
	else:
		var step_y := 1 if b.y >= a.y else -1
		for y in range(a.y, b.y + step_y, step_y):
			points.append(Vector2i(a.x, y))
		var step_x := 1 if b.x >= a.x else -1
		for x in range(a.x, b.x + step_x, step_x):
			points.append(Vector2i(x, b.y))
	for p in points:
		if not in_bounds(p) or _is_base_plateau_cell(p):
			continue
		var i := idx(p)
		if cells[i] == HIGH or cells[i] == RAMP or is_obstacle_value(int(cells[i])):
			cells[i] = GROUND
	# A one-cell corridor can be impossible for diagonal steps at corners; make
	# the cells on either side of each corridor cell passable as well.
	for p in points:
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = p + d
			if in_bounds(n) and is_obstacle_value(int(cells[idx(n)])):
				cells[idx(n)] = GROUND
func _rebuild_terrain_lists() -> void:
	high_cells.clear()
	ramp_cells.clear()
	for y in range(SIZE):
		for x in range(SIZE):
			var c := Vector2i(x, y)
			var t := cells[idx(c)]
			if t == HIGH:
				high_cells.append(c)
			elif t == RAMP:
				ramp_cells.append(c)

func reachable_cells_from(start: Vector2i) -> PackedByteArray:
	var visited := PackedByteArray()
	visited.resize(N)
	visited.fill(0)
	if not is_walkable(start, true):
		return visited
	var queue: Array[Vector2i] = [start]
	visited[idx(start)] = 1
	var head := 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in DIRS:
			var n := c + d
			if not in_bounds(n):
				continue
			var ni := idx(n)
			if visited[ni] != 0:
				continue
			if not can_step(c, n):
				continue
			visited[ni] = 1
			queue.append(n)
	return visited

func validate() -> bool:
	var seen := reachable_cells_from(S_ALLY)
	for target in [S_ENEMY, S_ALLY_B, S_ENEMY_B] + cluster_centers + special_centers:
		if seen[idx(target)] == 0:
			return false
	for rc in resource_cells:
		if seen[idx(rc)] == 0:
			return false
	return true

func terrain_counts() -> Dictionary:
	var counts := {GROUND: 0, HIGH: 0, RAMP: 0, OBSTACLE: 0, ROCK: 0, CRYSTAL: 0}
	for v in cells:
		counts[int(v)] = counts.get(int(v), 0) + 1
	return counts

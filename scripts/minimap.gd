class_name Minimap
extends Control
## A lightweight 2D minimap drawn from the same map data and live entity lists as the 3D game.

signal map_clicked(world_pos: Vector3)
signal map_dragged(world_pos: Vector3)
signal map_right_clicked(world_pos: Vector3)

const MAP_WORLD_SIZE := float(MapData.SIZE) * MapData.CELL
const MAP_ROTATION := -PI * 0.25
const DRAG_THRESHOLD := 4.0

var _left_down: bool = false
var _drag_start: Vector2 = Vector2.ZERO
var _drag_moved: bool = false

var game: Game = null
var terrain_texture: ImageTexture = null
var fog_texture: ImageTexture = null
var camera_polygon: PackedVector2Array = PackedVector2Array()
var map_rect: Rect2 = Rect2(0, 0, 100, 100)
var _refresh_timer: float = 0.0
var _fog_image: Image = null
var _fog_revision: int = -1

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_text = "小地图：左键拖动移动镜头；选择指令后左键落点；右键跳转镜头"
	set_process(true)

func bind_game(p_game: Game) -> void:
	game = p_game
	_fog_revision = -1
	fog_texture = null
	_bake_terrain()
	_refresh_fog()
	queue_redraw()

func _process(delta: float) -> void:
	if game == null:
		return
	if game.visibility_revision != _fog_revision:
		_refresh_fog()
	_refresh_timer -= delta
	if _refresh_timer <= 0.0:
		_refresh_timer = 0.15
		queue_redraw()

func _refresh_fog() -> void:
	if game == null:
		return
	if _fog_image == null or _fog_image.get_width() != MapData.SIZE or _fog_image.get_height() != MapData.SIZE:
		_fog_image = Image.create(MapData.SIZE, MapData.SIZE, false, Image.FORMAT_RGBA8)
	for y in range(MapData.SIZE):
		for x in range(MapData.SIZE):
			var index: int = y * MapData.SIZE + x
			var alpha: float = 0.95
			if game.explored_cells[index] != 0:
				alpha = 0.52
			if game.visible_cells[index] != 0:
				alpha = 0.0
			_fog_image.set_pixel(x, y, Color(0.01, 0.015, 0.025, alpha))
	if fog_texture == null:
		fog_texture = ImageTexture.create_from_image(_fog_image)
	else:
		fog_texture.update(_fog_image)
	_fog_revision = game.visibility_revision

func _update_map_rect() -> void:
	var side: float = maxf(10.0, minf(size.x, size.y) - 8.0)
	map_rect = Rect2((size - Vector2(side, side)) * 0.5, Vector2(side, side))

func _map_polygon() -> PackedVector2Array:
	var center: Vector2 = map_rect.get_center()
	var radius: float = map_rect.size.x * 0.5
	return PackedVector2Array([
		center + Vector2(0.0, -radius),
		center + Vector2(radius, 0.0),
		center + Vector2(0.0, radius),
		center + Vector2(-radius, 0.0),
	])

## The minimap is rotated 45 degrees so its "up" matches the isometric camera's forward direction.
func world_to_screen(world: Vector3) -> Vector2:
	var center: Vector2 = map_rect.get_center()
	var texture_side: float = map_rect.size.x / sqrt(2.0)
	var normalized := Vector2(
		clampf(world.x / MAP_WORLD_SIZE, -0.5, 0.5),
		clampf(world.z / MAP_WORLD_SIZE, -0.5, 0.5)
	)
	return center + normalized.rotated(MAP_ROTATION) * texture_side

func screen_to_world(screen: Vector2) -> Vector3:
	var center: Vector2 = map_rect.get_center()
	var texture_side: float = map_rect.size.x / sqrt(2.0)
	var normalized: Vector2 = (screen - center).rotated(-MAP_ROTATION) / texture_side
	return Vector3(
		clampf(normalized.x, -0.5, 0.5) * MAP_WORLD_SIZE,
		0.0,
		clampf(normalized.y, -0.5, 0.5) * MAP_WORLD_SIZE
	)

func _bake_terrain() -> void:
	terrain_texture = null
	if game == null or game.map_data == null:
		return
	var image: Image = Image.create(MapData.SIZE, MapData.SIZE, false, Image.FORMAT_RGBA8)
	for c in range(MapData.N):
		var cell: Vector2i = Vector2i(c % MapData.SIZE, c / MapData.SIZE)
		var kind: int = int(game.map_data.cells[c])
		var color: Color = Color(0.17, 0.25, 0.17)
		match kind:
			MapData.HIGH:
				color = Color(0.38, 0.33, 0.25)
			MapData.RAMP:
				color = Color(0.50, 0.42, 0.28)
			MapData.OBSTACLE:
				color = Color(0.075, 0.11, 0.085)
			MapData.ROCK:
				color = Color(0.20, 0.20, 0.19)
			MapData.CRYSTAL:
				color = Color(0.10, 0.28, 0.40)
		image.set_pixel(cell.x, cell.y, color)
	for node in game.resource_nodes:
		if is_instance_valid(node) and node.cell.x >= 0 and node.cell.x < MapData.SIZE and node.cell.y >= 0 and node.cell.y < MapData.SIZE:
			image.set_pixel(node.cell.x, node.cell.y, Color(0.92, 0.73, 0.24))
	terrain_texture = ImageTexture.create_from_image(image)

func _draw() -> void:
	_update_map_rect()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.035, 0.05, 0.07, 1.0), true)
	var outer: PackedVector2Array = _map_polygon()
	if game == null:
		draw_colored_polygon(outer, Color(0.05, 0.08, 0.11, 1.0))
		outer.append(outer[0])
		draw_polyline(outer, Color(0.25, 0.33, 0.42, 1.0), 1.0, true)
		return
	draw_colored_polygon(outer, Color(0.035, 0.05, 0.07, 1.0))
	if terrain_texture != null:
		var center: Vector2 = map_rect.get_center()
		var texture_side: float = map_rect.size.x / sqrt(2.0)
		draw_set_transform(center, MAP_ROTATION, Vector2.ONE)
		draw_texture_rect(terrain_texture, Rect2(Vector2(-texture_side, -texture_side) * 0.5, Vector2(texture_side, texture_side)), false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Resource nodes are gold pips; their ownership is visible in the 3D view.
	for node in game.resource_nodes:
		if not is_instance_valid(node) or not game.is_entity_visible(node):
			continue
		var node_pos: Vector2 = world_to_screen(node.global_position)
		draw_circle(node_pos, 2.5, Color(0.06, 0.05, 0.02, 0.85))
		draw_circle(node_pos, 1.7, Color(0.98, 0.80, 0.30))

	# Special points: diamond, colored by controlling team (gray when neutral).
	for special in game.special_points:
		if not is_instance_valid(special) or not game.is_entity_visible(special):
			continue
		var special_pos: Vector2 = world_to_screen(special.global_position)
		var owner_team: int = int(special.owner_team)
		var special_color: Color = Color(0.75, 0.77, 0.74)
		if owner_team >= 0:
			special_color = GameData.team_color(owner_team)
		var diamond: PackedVector2Array = PackedVector2Array([
			special_pos + Vector2(0.0, -3.4),
			special_pos + Vector2(3.4, 0.0),
			special_pos + Vector2(0.0, 3.4),
			special_pos + Vector2(-3.4, 0.0),
		])
		draw_colored_polygon(diamond, special_color)

	# Buildings: footprint-sized diamonds in team colors (following the rotated map).
	for building in game.buildings:
		if not is_instance_valid(building) or not building.alive or not game.is_entity_visible(building):
			continue
		var building_color: Color = GameData.team_color(building.team)
		if building.constructing:
			building_color.a = 0.55
		var extent: float = 2.0
		if building.building_kind != "tower":
			extent = 4.0
		var corners: PackedVector2Array = PackedVector2Array([
			world_to_screen(building.global_position + Vector3(-extent, 0.0, -extent)),
			world_to_screen(building.global_position + Vector3(extent, 0.0, -extent)),
			world_to_screen(building.global_position + Vector3(extent, 0.0, extent)),
			world_to_screen(building.global_position + Vector3(-extent, 0.0, extent)),
		])
		draw_colored_polygon(corners, building_color)
		var outline: PackedVector2Array = PackedVector2Array(corners)
		outline.append(corners[0])
		draw_polyline(outline, Color(0.02, 0.02, 0.02, 0.85), 1.0, true)
		if building.building_kind == "hq":
			draw_circle(world_to_screen(building.global_position), 2.2, Color(0.98, 0.96, 0.88, 0.85))

	# Units: small dots. Allies blue, enemies red, neutral gray.
	for unit in game.units:
		if not is_instance_valid(unit) or not unit.alive or not game.is_entity_visible(unit):
			continue
		var unit_color: Color = GameData.team_color(unit.team)
		if unit.is_creep:
			unit_color = Color(0.63, 0.64, 0.58)
		var unit_pos: Vector2 = world_to_screen(unit.global_position)
		var dot_radius: float = 1.7
		if unit.team != GameData.TEAM_NEUTRAL:
			dot_radius = 2.1
		draw_circle(unit_pos, dot_radius + 1.0, Color(0.02, 0.03, 0.04, 0.75))
		draw_circle(unit_pos, dot_radius, unit_color)

	# Fog of war uses the same shared visibility grid as the 3D world.
	if fog_texture != null:
		var fog_center: Vector2 = map_rect.get_center()
		var fog_side: float = map_rect.size.x / sqrt(2.0)
		draw_set_transform(fog_center, MAP_ROTATION, Vector2.ONE)
		draw_texture_rect(fog_texture, Rect2(Vector2(-fog_side, -fog_side) * 0.5, Vector2(fog_side, fog_side)), false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Ping rings from every friendly AI.
	for ping in game.get_friendly_pings():
		var ping_status: String = String(ping.get("status", ""))
		if ping_status != "pending" and ping_status != "accepted" and ping_status != "rejected":
			continue
		# A beacon disappears when its world marker has been removed, not only when
		# the command is cancelled. Pending markers are created with a ring, so a
		# missing marker means the beacon is already gone and should not linger.
		if not bool(ping.get("marker", false)):
			continue
		var ping_color: Color = Color(1.0, 1.0, 1.0, 0.95)
		if ping_status == "accepted":
			ping_color = Color(0.35, 1.0, 0.45, 0.95)
		elif ping_status == "rejected":
			ping_color = Color(1.0, 0.25, 0.22, 0.95)
		var ping_pos: Vector2 = world_to_screen(ping.get("pos", Vector3.ZERO))
		var ping_type: String = String(ping.get("type", ""))
		var ping_def: Dictionary = GameData.PINGS.get(ping_type, {})
		_draw_ping_shape(ping_pos, String(ping_def.get("shape", "ring")), ping_color)

	if camera_polygon.size() >= 3:
		var closed: PackedVector2Array = PackedVector2Array(camera_polygon)
		closed.append(camera_polygon[0])
		draw_polyline(closed, Color(1.0, 1.0, 1.0, 0.95), 1.5, true)

	var border: PackedVector2Array = PackedVector2Array(outer)
	border.append(outer[0])
	draw_polyline(border, Color(0.45, 0.58, 0.70, 0.9), 1.0, true)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event: InputEventMouseButton = event
		if mouse_event.button_index == MOUSE_BUTTON_LEFT:
			_update_map_rect()
			if mouse_event.pressed:
				if Geometry2D.is_point_in_polygon(mouse_event.position, _map_polygon()):
					_left_down = true
					_drag_start = mouse_event.position
					_drag_moved = false
					accept_event()
			elif _left_down:
				_left_down = false
				accept_event()
				if not _drag_moved and Geometry2D.is_point_in_polygon(mouse_event.position, _map_polygon()):
					map_clicked.emit(screen_to_world(mouse_event.position))
		elif mouse_event.button_index == MOUSE_BUTTON_RIGHT and mouse_event.pressed:
			_update_map_rect()
			if Geometry2D.is_point_in_polygon(mouse_event.position, _map_polygon()):
				map_right_clicked.emit(screen_to_world(mouse_event.position))
				accept_event()
	elif event is InputEventMouseMotion and _left_down:
		var motion: InputEventMouseMotion = event
		if motion.position.distance_to(_drag_start) >= DRAG_THRESHOLD:
			_drag_moved = true
		if _drag_moved:
			map_dragged.emit(screen_to_world(motion.position))
			accept_event()

func _draw_ping_shape(center: Vector2, shape: String, color: Color) -> void:
	# The minimap repeats each ping type's cursor silhouette so pending beacons are
	# recognizable without switching to the world view.
	_draw_ping_shape_inner(center + Vector2(0.0, 1.0), shape, Color(0.0, 0.0, 0.0, 0.7), 3.2)
	_draw_ping_shape_inner(center, shape, color, 1.5)
	draw_circle(center, 1.15, color)

func _draw_ping_shape_inner(pos: Vector2, shape: String, color: Color, width: float) -> void:
	match shape:
		"crosshair":
			draw_arc(pos, 4.4, 0.0, TAU, 20, color, width, true)
			for angle in [0.0, PI * 0.5, PI, PI * 1.5]:
				var dir: Vector2 = Vector2.RIGHT.rotated(angle)
				draw_line(pos + dir * 5.2, pos + dir * 7.4, color, width, true)
		"star":
			var star: PackedVector2Array = PackedVector2Array()
			for i in range(11):
				var angle: float = -PI * 0.5 + float(i) * PI / 5.0
				var radius: float = 6.8 if i % 2 == 0 else 3.0
				star.append(pos + Vector2.RIGHT.rotated(angle) * radius)
			draw_polyline(star, color, width, true)
		"shield":
			var shield: PackedVector2Array = PackedVector2Array([
				pos + Vector2(-3.2, -3.8), pos + Vector2(3.2, -3.8), pos + Vector2(3.7, 0.0),
				pos + Vector2(2.0, 2.9), pos + Vector2(0.0, 4.5), pos + Vector2(-2.0, 2.9),
				pos + Vector2(-3.7, 0.0), pos + Vector2(-3.2, -3.8),
			])
			draw_polyline(shield, color, width, true)
		"flag":
			draw_line(pos + Vector2(0.0, -7.0), pos + Vector2(0.0, 7.0), color, width, true)
			draw_polyline(PackedVector2Array([pos + Vector2(0.0, -6.5), pos + Vector2(5.2, -4.2), pos + Vector2(0.0, -1.9)]), color, width, true)
			draw_line(pos + Vector2(-1.9, 6.6), pos + Vector2(1.9, 6.6), color, width, true)
		"chevron":
			draw_polyline(PackedVector2Array([pos + Vector2(-5.2, -5.6), pos + Vector2(0.0, -0.4), pos + Vector2(5.2, -5.6)]), color, width, true)
			draw_polyline(PackedVector2Array([pos + Vector2(-5.2, 0.0), pos + Vector2(0.0, 5.2), pos + Vector2(5.2, 0.0)]), color, width, true)
		"eye":
			draw_arc(pos, 6.2, deg_to_rad(200.0), deg_to_rad(340.0), 14, color, width, true)
			draw_arc(pos, 6.2, deg_to_rad(20.0), deg_to_rad(160.0), 14, color, width, true)
			draw_arc(pos, 2.2, 0.0, TAU, 16, color, width, true)
		"diamond":
			var diamond: PackedVector2Array = PackedVector2Array([
				pos + Vector2(0.0, -6.6), pos + Vector2(5.8, 0.0),
				pos + Vector2(0.0, 6.6), pos + Vector2(-5.8, 0.0), pos + Vector2(0.0, -6.6),
			])
			draw_polyline(diamond, color, width, true)
		"bolt":
			draw_polyline(PackedVector2Array([
				pos + Vector2(2.6, -6.6), pos + Vector2(-4.6, -1.0),
				pos + Vector2(0.8, -1.0), pos + Vector2(-2.4, 6.6),
			]), color, width, true)
		"gear":
			draw_arc(pos, 4.2, 0.0, TAU, 20, color, width, true)
			draw_arc(pos, 1.8, 0.0, TAU, 12, color, width, true)
			for i in range(8):
				var dir: Vector2 = Vector2.RIGHT.rotated(float(i) * PI / 4.0)
				draw_line(pos + dir * 4.8, pos + dir * 7.1, color, width, true)
		_:
			draw_arc(pos, 5.5, 0.0, TAU, 20, color, width, true)

class_name Minimap
extends Control
## A lightweight 2D minimap drawn from the same map data and live entity lists as the 3D game.

signal map_clicked(world_pos: Vector3)

const MAP_WORLD_SIZE := 160.0
const HALF_WORLD := 80.0

var game: Game = null
var terrain_texture: ImageTexture = null
var camera_polygon: PackedVector2Array = PackedVector2Array()
var map_rect: Rect2 = Rect2(0, 0, 100, 100)
var _refresh_timer: float = 0.0

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_text = "小地图：左键移动镜头；选择指令后左键落点"
	set_process(true)

func bind_game(p_game: Game) -> void:
	game = p_game
	_bake_terrain()
	queue_redraw()

func _process(delta: float) -> void:
	if game == null:
		return
	_refresh_timer -= delta
	if _refresh_timer <= 0.0:
		_refresh_timer = 0.15
		queue_redraw()

func _update_map_rect() -> void:
	var side: float = maxf(10.0, minf(size.x, size.y) - 8.0)
	map_rect = Rect2((size - Vector2(side, side)) * 0.5, Vector2(side, side))

func world_to_screen(world: Vector3) -> Vector2:
	return map_rect.position + Vector2(
		clampf((world.x + HALF_WORLD) / MAP_WORLD_SIZE, 0.0, 1.0),
		clampf((world.z + HALF_WORLD) / MAP_WORLD_SIZE, 0.0, 1.0)
	) * map_rect.size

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
		image.set_pixel(cell.x, cell.y, color)
	for node in game.resource_nodes:
		if is_instance_valid(node) and node.cell.x >= 0 and node.cell.x < MapData.SIZE and node.cell.y >= 0 and node.cell.y < MapData.SIZE:
			image.set_pixel(node.cell.x, node.cell.y, Color(0.92, 0.73, 0.24))
	terrain_texture = ImageTexture.create_from_image(image)

func _draw() -> void:
	_update_map_rect()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.035, 0.05, 0.07, 1.0), true)
	if game == null:
		draw_rect(map_rect, Color(0.25, 0.33, 0.42, 1.0), false, 1.0)
		return
	if terrain_texture != null:
		draw_texture_rect(terrain_texture, map_rect, false)

	# Resource nodes are gold pips; their ownership is visible in the 3D view.
	for node in game.resource_nodes:
		if not is_instance_valid(node):
			continue
		var node_pos: Vector2 = world_to_screen(node.global_position)
		draw_circle(node_pos, 2.5, Color(0.06, 0.05, 0.02, 0.85))
		draw_circle(node_pos, 1.7, Color(0.98, 0.80, 0.30))

	# Special points: diamond, colored by controlling team (gray when neutral).
	for special in game.special_points:
		if not is_instance_valid(special):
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

	# Buildings: footprint-sized blocks in team colors.
	for building in game.buildings:
		if not is_instance_valid(building) or not building.alive:
			continue
		var building_color: Color = GameData.team_color(building.team)
		if building.constructing:
			building_color.a = 0.55
		var extent: float = 2.0
		if building.building_kind != "tower":
			extent = 4.0
		var top_left: Vector2 = world_to_screen(building.global_position + Vector3(-extent, 0.0, -extent))
		var bottom_right: Vector2 = world_to_screen(building.global_position + Vector3(extent, 0.0, extent))
		var rect: Rect2 = Rect2(top_left, bottom_right - top_left)
		draw_rect(rect, building_color, true)
		draw_rect(rect, Color(0.02, 0.02, 0.02, 0.85), false, 1.0)
		if building.building_kind == "hq":
			draw_circle(rect.get_center(), 2.2, Color(0.98, 0.96, 0.88, 0.85))

	# Units: small dots. Allies blue, enemies red, neutral gray.
	for unit in game.units:
		if not is_instance_valid(unit) or not unit.alive:
			continue
		var unit_color: Color = GameData.team_color(unit.team)
		if unit.is_creep:
			unit_color = Color(0.63, 0.64, 0.58)
		var unit_pos: Vector2 = world_to_screen(unit.global_position)
		var dot_radius: float = 1.7
		if unit.team == 0 or unit.team == 1:
			dot_radius = 2.1
		draw_circle(unit_pos, dot_radius + 1.0, Color(0.02, 0.03, 0.04, 0.75))
		draw_circle(unit_pos, dot_radius, unit_color)

	# Ping rings.
	if game.ai != null:
		var pings: Array[Dictionary] = game.ai.get_ping_list()
		for ping in pings:
			var ping_status: String = String(ping.get("status", ""))
			if ping_status != "pending" and ping_status != "accepted" and ping_status != "rejected":
				continue
			if ping_status == "rejected" and not bool(ping.get("marker_visible", true)):
				continue
			var ping_color: Color = Color(1.0, 1.0, 1.0, 0.95)
			if ping_status == "accepted":
				ping_color = Color(0.35, 1.0, 0.45, 0.95)
			elif ping_status == "rejected":
				ping_color = Color(1.0, 0.25, 0.22, 0.95)
			var ping_pos: Vector2 = world_to_screen(ping.get("pos", Vector3.ZERO))
			draw_arc(ping_pos, 5.5, 0.0, TAU, 20, ping_color, 1.6, true)
			draw_circle(ping_pos, 1.3, ping_color)

	if camera_polygon.size() >= 3:
		var closed: PackedVector2Array = PackedVector2Array(camera_polygon)
		closed.append(camera_polygon[0])
		draw_polyline(closed, Color(1.0, 0.98, 0.78, 0.9), 1.5, true)

	draw_rect(map_rect, Color(0.45, 0.58, 0.70, 0.9), false, 1.0)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event: InputEventMouseButton = event
		if mouse_event.button_index == MOUSE_BUTTON_LEFT and mouse_event.pressed:
			_update_map_rect()
			if map_rect.has_point(mouse_event.position):
				var normalized: Vector2 = (mouse_event.position - map_rect.position) / map_rect.size
				var world: Vector3 = Vector3(
					normalized.x * MAP_WORLD_SIZE - HALF_WORLD,
					0.0,
					normalized.y * MAP_WORLD_SIZE - HALF_WORLD
				)
				map_clicked.emit(world)
				accept_event()

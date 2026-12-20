extends MeshInstance3D
## Renders the shared fog-of-war grid as a transparent plane above the terrain.
## Texture channels: R = currently visible (to the ally AI), G = explored.

const FOG_SHADER := preload("res://shaders/fog_of_war.gdshader")
const FOG_MARGIN := 8.0

var game: Game = null
var fog_grid_texture: ImageTexture = null
var _image: Image = null
var _material: ShaderMaterial = null

func setup(p_game: Game) -> void:
	game = p_game
	var plane := PlaneMesh.new()
	var map_side: float = float(MapData.SIZE) * MapData.CELL
	var plane_side: float = map_side + FOG_MARGIN * 2.0
	plane.size = Vector2(plane_side, plane_side)
	mesh = plane
	position = Vector3(0.0, Game.FOG_PLANE_HEIGHT, 0.0)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material = ShaderMaterial.new()
	_material.shader = FOG_SHADER
	_material.set_shader_parameter("grid_span", map_side / plane_side)
	_image = Image.create(MapData.SIZE, MapData.SIZE, false, Image.FORMAT_RGBA8)
	_image.fill(Color(0.0, 0.0, 0.0, 1.0))
	fog_grid_texture = ImageTexture.create_from_image(_image)
	_material.set_shader_parameter("fog_grid", fog_grid_texture)
	material_override = _material

func update_grid(visible_cells: PackedByteArray, explored_cells: PackedByteArray) -> void:
	if _image == null:
		return
	for y in range(MapData.SIZE):
		for x in range(MapData.SIZE):
			var index: int = y * MapData.SIZE + x
			var value: Color = Color(0.0, 0.0, 0.0, 1.0)
			if visible_cells[index] != 0:
				value = Color(1.0, 0.0, 0.0, 1.0)
			elif explored_cells[index] != 0:
				value = Color(0.0, 1.0, 0.0, 1.0)
			_image.set_pixel(x, y, value)
	fog_grid_texture.update(_image)

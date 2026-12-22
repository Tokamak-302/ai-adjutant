class_name RTSOverlay
extends Control
## Screen-space overlay drawn above the HUD: the custom strategic-ping cursor and
## the drag-selection rectangle. It never consumes mouse input.

var cursor_type: String = ""
var cursor_color: Color = Color.WHITE
var selection_active: bool = false
var selection_start: Vector2 = Vector2.ZERO
var selection_end: Vector2 = Vector2.ZERO
var range_rings: Array = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process(false)

func set_ping_cursor(ping_type: String, color: Color) -> void:
	cursor_type = ping_type
	cursor_color = color
	set_process(cursor_type != "" or selection_active)
	queue_redraw()

func clear_ping_cursor() -> void:
	cursor_type = ""
	cursor_color = Color.WHITE
	set_process(selection_active)
	queue_redraw()

func set_selection_box(active: bool, start: Vector2, end: Vector2) -> void:
	selection_active = active
	selection_start = start
	selection_end = end
	set_process(active or cursor_type != "" or not range_rings.is_empty())
	queue_redraw()

func set_range_rings(rings: Array) -> void:
	range_rings = rings
	set_process(cursor_type != "" or selection_active or not range_rings.is_empty())
	queue_redraw()

func _process(_delta: float) -> void:
	queue_redraw()

func _draw() -> void:
	for ring in range_rings:
		if ring is Dictionary:
			var points: PackedVector2Array = ring.get("points", PackedVector2Array())
			var color: Color = ring.get("color", Color(1.0, 1.0, 1.0, 0.8))
			_draw_dashed_loop(points, color, 2.0, 9.0, 7.0)
	if selection_active:
		var rect: Rect2 = Rect2(selection_start, selection_end - selection_start).abs()
		draw_rect(rect, Color(0.35, 0.80, 1.0, 0.14), true)
		draw_rect(rect, Color(0.45, 0.88, 1.0, 0.95), false, 1.6)
		var corner: float = 12.0
		var corners: Array[Vector2] = [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
		for i in range(4):
			var p: Vector2 = corners[i]
			var dx: float = corner if (i == 0 or i == 3) else -corner
			var dy: float = corner if (i == 0 or i == 1) else -corner
			draw_line(p, p + Vector2(dx, 0.0), Color(0.70, 0.95, 1.0, 1.0), 2.4)
			draw_line(p, p + Vector2(0.0, dy), Color(0.70, 0.95, 1.0, 1.0), 2.4)
	if cursor_type != "":
		var pos: Vector2 = get_viewport().get_mouse_position()
		_draw_cursor(pos, cursor_type, cursor_color)

func _draw_dashed_loop(points: PackedVector2Array, color: Color, width: float, dash: float, gap: float) -> void:
	if points.size() < 3:
		return
	var cycle: float = dash + gap
	var phase: float = 0.0
	for i in range(points.size() - 1):
		var a: Vector2 = points[i]
		var b: Vector2 = points[i + 1]
		var seg: float = a.distance_to(b)
		if seg <= 0.001:
			continue
		var dir: Vector2 = (b - a) / seg
		var t: float = 0.0
		while t < seg:
			var in_cycle: float = fmod(phase + t, cycle)
			if in_cycle < dash:
				var draw_len: float = minf(dash - in_cycle, seg - t)
				if draw_len > 0.01:
					draw_line(a + dir * t, a + dir * (t + draw_len), color, width, true)
				t += maxf(draw_len, 0.01)
			else:
				t += maxf(minf(cycle - in_cycle, seg - t), 0.01)
		phase = fmod(phase + seg, cycle)

func _draw_cursor(pos: Vector2, shape: String, color: Color) -> void:
	var shadow: Color = Color(0.0, 0.0, 0.0, 0.62)
	_draw_shape_inner(pos + Vector2(0.0, 2.0), shape, shadow, 4.6)
	_draw_shape_inner(pos, shape, color, 2.3)
	draw_circle(pos, 2.0, Color(1.0, 1.0, 1.0, 0.95))

func _draw_shape_inner(pos: Vector2, shape: String, color: Color, width: float) -> void:
	match shape:
		"crosshair":
			draw_arc(pos, 10.0, 0.0, TAU, 40, color, width, true)
			for angle in [0.0, PI * 0.5, PI, PI * 1.5]:
				var dir: Vector2 = Vector2.RIGHT.rotated(angle)
				draw_line(pos + dir * 11.5, pos + dir * 18.0, color, width, true)
		"star":
			var points: PackedVector2Array = PackedVector2Array()
			for i in range(11):
				var angle: float = -PI * 0.5 + float(i) * PI / 5.0
				var radius: float = 13.0 if i % 2 == 0 else 5.8
				points.append(pos + Vector2.RIGHT.rotated(angle) * radius)
			draw_polyline(points, color, width, true)
		"shield":
			var shield: PackedVector2Array = PackedVector2Array([
				pos + Vector2(-9.5, -11.0), pos + Vector2(9.5, -11.0), pos + Vector2(10.5, 0.0),
				pos + Vector2(6.0, 8.5), pos + Vector2(0.0, 13.0), pos + Vector2(-6.0, 8.5), pos + Vector2(-10.5, 0.0),
				pos + Vector2(-9.5, -11.0),
			])
			draw_polyline(shield, color, width, true)
		"flag":
			draw_line(pos + Vector2(0.0, -13.0), pos + Vector2(0.0, 13.0), color, width, true)
			draw_polyline(PackedVector2Array([pos + Vector2(0.0, -12.0), pos + Vector2(10.5, -8.0), pos + Vector2(0.0, -3.5)]), color, width, true)
			draw_line(pos + Vector2(-3.5, 13.0), pos + Vector2(3.5, 13.0), color, width, true)
		"chevron":
			draw_polyline(PackedVector2Array([pos + Vector2(-10.0, -10.0), pos + Vector2(0.0, 0.0), pos + Vector2(10.0, -10.0)]), color, width, true)
			draw_polyline(PackedVector2Array([pos + Vector2(-10.0, 1.0), pos + Vector2(0.0, 11.0), pos + Vector2(10.0, 1.0)]), color, width, true)
		"eye":
			draw_arc(pos, 14.0, deg_to_rad(200.0), deg_to_rad(340.0), 18, color, width, true)
			draw_arc(pos, 14.0, deg_to_rad(20.0), deg_to_rad(160.0), 18, color, width, true)
			draw_arc(pos, 4.5, 0.0, TAU, 20, color, width, true)
		"diamond":
			draw_polyline(PackedVector2Array([pos + Vector2(0.0, -13.0), pos + Vector2(12.0, 0.0), pos + Vector2(0.0, 13.0), pos + Vector2(-12.0, 0.0), pos + Vector2(0.0, -13.0)]), color, width, true)
		"bolt":
			draw_polyline(PackedVector2Array([
				pos + Vector2(5.2, -13.0), pos + Vector2(-9.2, -2.0),
				pos + Vector2(1.6, -2.0), pos + Vector2(-4.8, 13.0),
			]), color, width, true)
		"gear":
			draw_arc(pos, 9.0, 0.0, TAU, 28, color, width, true)
			draw_arc(pos, 3.8, 0.0, TAU, 16, color, width, true)
			for i in range(8):
				var dir: Vector2 = Vector2.RIGHT.rotated(float(i) * PI / 4.0)
				draw_line(pos + dir * 10.0, pos + dir * 15.0, color, width, true)
		_:
			draw_arc(pos, 10.0, 0.0, TAU, 32, color, width, true)

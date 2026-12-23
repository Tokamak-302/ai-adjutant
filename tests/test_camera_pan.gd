extends SceneTree
## Headless checks for smooth, event-driven edge panning.
## Usage: Godot --headless --path . --script tests/test_camera_pan.gd

func _init() -> void:
	_run.call_deferred()

func _fail(message: String) -> void:
	print("FAIL: ", message)
	quit(1)

func _mouse(scene: Node, position: Vector2) -> void:
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = position
	scene._input(motion)

func _run() -> void:
	await process_frame
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	scene.hud.request_start()
	await process_frame
	await process_frame
	scene.set_process(false)
	scene._pan_velocity = Vector3.ZERO
	var view: Vector2 = scene.get_viewport().get_visible_rect().size
	if view.x <= 0.0 or view.y <= 0.0:
		_fail("viewport should have a positive size")
		return

	# Edge pan must use real pointer events, never the polled viewport position
	# (which can briefly report 0,0 on Web).
	scene._has_mouse_screen_pos = false
	if scene._edge_pan_direction() != Vector2.ZERO:
		_fail("edge pan must not start before the first mouse event")
		return
	print("PASS edge pan waits for a real mouse event")

	_mouse(scene, view * 0.5)
	if scene._edge_pan_direction() != Vector2.ZERO:
		_fail("center mouse position should not pan")
		return
	_mouse(scene, Vector2(view.x - scene.EDGE_PAN_MARGIN + 1.0, view.y * 0.5))
	var partial: Vector2 = scene._edge_pan_direction()
	if partial.x <= 0.0 or partial.x >= 0.05:
		_fail("cursor just inside the edge margin should pan slowly, got x=%s" % partial.x)
		return
	_mouse(scene, Vector2(view.x, view.y * 0.5))
	if not is_equal_approx(scene._edge_pan_direction().x, 1.0):
		_fail("cursor at the right edge should pan at full strength")
		return
	_mouse(scene, view * 0.5)
	if scene._edge_pan_direction() != Vector2.ZERO:
		_fail("moving back to the center should stop edge pan input")
		return
	print("PASS edge pan ramps with cursor proximity")

	# Velocity eases in, then reaches full pan speed without snapping.
	_mouse(scene, Vector2(view.x, view.y * 0.5))
	scene._pan_velocity = Vector3.ZERO
	var start: Vector3 = scene.camera_target
	scene._process_camera_pan(1.0 / 60.0)
	var first_step: float = absf(scene.camera_target.x - start.x)
	var full_step: float = scene.PAN_SPEED * (scene.camera.size / scene.CAMERA_DEFAULT_SIZE) / 60.0
	if first_step <= 0.0 or first_step >= full_step * 0.6:
		_fail("first pan frame should ease in, got %s vs full %s" % [first_step, full_step])
		return
	for i in 60:
		scene._process_camera_pan(1.0 / 60.0)
	if scene._pan_velocity.length() < full_step * 55.0:
		_fail("pan velocity should reach full speed after easing in")
		return
	_mouse(scene, view * 0.5)
	for i in 120:
		scene._process_camera_pan(1.0 / 60.0)
	if scene._pan_velocity != Vector3.ZERO:
		_fail("pan velocity should settle to rest after leaving the edge")
		return
	print("PASS pan velocity eases in and out")

	# A long frame must not teleport the camera.
	_mouse(scene, Vector2(view.x, view.y * 0.5))
	scene._pan_velocity = Vector3.ZERO
	start = scene.camera_target
	scene._process_camera_pan(5.0)
	var long_step: float = absf(scene.camera_target.x - start.x)
	if long_step <= 0.0 or long_step > 3.0:
		_fail("long frame should be clamped, got %s" % long_step)
		return
	print("PASS long frames are clamped")
	print("camera pan end failures=0 total=4")
	quit()
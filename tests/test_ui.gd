extends SceneTree
## Headless smoke test for the start menu, modal flow, selection info and ping-mode clearing.
## Usage: Godot --headless --path . --script tests/test_ui.gd

func _init() -> void:
	_run.call_deferred()

func _fail(message: String) -> void:
	print("FAIL: ", message)
	quit(1)

func _run() -> void:
	await process_frame
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	if not scene.hud.is_start_menu_open():
		_fail("start menu should be visible on launch")
		return
	if scene.game != null:
		_fail("game should not start before the player presses start")
		return
	print("PASS start menu waits for the player")

	scene.hud.request_start()
	await process_frame
	await process_frame
	if scene.game == null or scene.hud.is_start_menu_open():
		_fail("start request should create the game and close the menu")
		return
	print("PASS start button starts the game")

	var own_hq: Building = scene.game.get_team_hqs(0)[0]
	var enemy_hq: Building = scene.game.get_team_hqs(1)[0]
	if not scene.game.is_entity_visible(own_hq):
		_fail("own HQ must be visible in the shared fog of war")
		return
	if scene.game.is_entity_visible(enemy_hq):
		_fail("enemy HQ must start hidden by fog of war")
		return
	if scene._candidate_entities().has(enemy_hq):
		_fail("hidden enemy HQ must not be selectable")
		return
	if scene.hud.minimap.camera_polygon.size() < 3:
		_fail("minimap should draw the white camera-view polygon")
		return
	print("PASS fog hides enemy HQ and minimap shows the camera frame")

	scene.hud.show_help()
	if not scene.game.paused:
		_fail("help overlay should pause the running game")
		return
	scene.hud.close_help()
	if scene.game.paused:
		_fail("closing help should resume the game")
		return
	print("PASS help pauses and resumes the game")

	scene._run_fast_forward(150.0)
	if scene.game.get_team_unit_count(0) < 1:
		_fail("expected AI to have produced units by 150s")
		return
	var unit: Unit = scene.game.get_team_units(0)[0]
	var unit_screen: Vector2 = scene.camera.unproject_position(unit.get_aim_position())
	var picked: Node3D = scene._pick_entity_at(unit_screen)
	if picked == null:
		_fail("clicking a unit's screen position should pick an entity")
		return
	var boxed: Array = scene._entities_in_screen_rect(Rect2(Vector2.ZERO, scene.get_viewport().get_visible_rect().size))
	if boxed.is_empty():
		_fail("a full-screen drag selection should select visible entities")
		return
	# Reveal the map for this UI-only test so hidden enemy/neutral information
	# can be exercised; fog filtering itself is asserted above.
	scene.game.visible_cells.fill(1)
	scene.game.explored_cells.fill(1)
	scene.game.visibility_revision += 1
	scene.game._apply_visibility()
	var candidates: Array = scene._candidate_entities()
	var has_other_team: bool = false
	for candidate in candidates:
		if int(candidate.get("team")) != 0:
			has_other_team = true
			break
	if not has_other_team:
		_fail("revealed selection candidates should include enemy and neutral entities")
		return
	var inspect_target: Entity = null
	for building in scene.game.get_team_buildings(1):
		inspect_target = building
		break
	if inspect_target == null:
		for neutral_unit in scene.game.get_team_units(2):
			inspect_target = neutral_unit
			break
	if inspect_target == null:
		_fail("expected an enemy or neutral entity to inspect")
		return
	scene.hud.set_selection([inspect_target])
	await process_frame
	if not scene.hud.selection_panel.visible or not scene.hud.selection_text.text.contains("黑棘城邦"):
		_fail("enemy selection should show its detailed info panel")
		return
	scene.hud.clear_selection()
	print("PASS entity picking and drag-box collection; enemy/neutral selection allowed")

	scene._debug_select("multi")
	if not scene.hud.selection_panel.visible:
		_fail("selection panel should appear for a multi-selection")
		return
	var selected: Array = scene.hud.get_selection_entities()
	if selected.size() < 2:
		_fail("multi-selection should keep several entities")
		return
	if not scene.hud.selection_text.text.contains("已选中"):
		_fail("multi-selection text should show a group summary")
		return
	print("PASS selection info panel shows the group summary")

	var resource: ResourceNode = scene.game.resource_nodes[0]
	scene.hud.set_selection([resource])
	await process_frame
	if not scene.hud.selection_panel.visible or not scene.hud.selection_text.text.contains("晶矿资源点"):
		_fail("resource node selection should show its info panel")
		return
	scene.hud.set_selection([scene.game.special_points[0]])
	await process_frame
	if not scene.hud.selection_panel.visible or not scene.hud.selection_text.text.contains("特殊中立点"):
		_fail("special point selection should show its info panel")
		return
	scene.hud.clear_selection()
	print("PASS resource and special point selection info")

	scene.hud.select_ping_type("attack")
	if not scene.hud.get_selection_entities().is_empty() or scene.hud.selection_panel.visible:
		_fail("choosing a strategic ping should clear the unit selection")
		return
	if scene.hud.get_pending_ping_type() != "attack":
		_fail("ping mode should be active after selecting attack")
		return
	scene.hud.clear_pending_ping()
	if scene.hud.get_pending_ping_type() != "":
		_fail("clearing ping mode should reset the pending type")
		return
	print("PASS ping mode clears the selection and toggles off")

	var shapes: Dictionary = {}
	for ping_type in GameData.PING_ORDER:
		var ping_def: Dictionary = GameData.PINGS[ping_type]
		shapes[String(ping_def.get("shape", ""))] = true
	if shapes.size() != GameData.PING_ORDER.size():
		_fail("each strategic ping should map to its own cursor shape")
		return
	print("PASS all eight strategic pings have distinct cursor shapes")
	for ping_type in GameData.PING_ORDER:
		scene.hud.select_ping_type(ping_type)
		await process_frame
		var expected_shape: String = String(GameData.PINGS[ping_type].get("shape", ""))
		var actual_shape: String = String(scene.hud.overlay_canvas.get("cursor_type"))
		if actual_shape != expected_shape:
			_fail("cursor shape for %s was %s, expected %s" % [ping_type, actual_shape, expected_shape])
			return
	scene.hud.clear_pending_ping()
	print("PASS strategic ping modes draw their dedicated cursor shapes")

	print("UI test complete: all checks passed")
	quit(0)

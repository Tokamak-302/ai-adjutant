extends SceneTree
## Checks the selectable map UI, the expanded base build-radius rings, the
## population cap and the temporary production-priority window.

var failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("PASS: ", label)
	else:
		failures += 1
		print("FAIL: ", label, " ", detail)

func _run() -> void:
	await process_frame
	_check("population cap is 100", GameData.UNIT_CAP == 100)
	_check("base build radius expanded", GameData.BASE_BUILD_RADIUS > 18.0)
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	_check("start menu offers three maps", scene.hud.map_buttons.size() == MapData.MAP_COUNT, "buttons=%d" % scene.hud.map_buttons.size())
	scene.hud.select_map_variant(2)
	_check("map selector changes selection", scene.hud.get_selected_map_variant() == 2)
	_check("map description updates", scene.hud.map_desc_label.text == MapData.MAP_DESCRIPTIONS[2])
	scene.hud.request_start()
	await process_frame
	await process_frame
	_check("selected map is used when starting", scene.game != null and scene.game.map_variant == 2 and scene.game.map_data.map_name == MapData.MAP_NAMES[2])
	_check("started map has 56x56 map data", scene.game != null and scene.game.map_data.SIZE == MapData.SIZE and MapData.SIZE == 56)
	# Defend/production pings display the base build radius around friendly HQs.
	scene.hud.select_ping_type("defend")
	scene._update_range_rings()
	var defend_rings: Array = scene.hud.overlay_canvas.get("range_rings")
	_check("defend ping shows base build range", scene.hud.get_pending_ping_type() == "defend" and defend_rings.size() >= 2, "rings=%d" % defend_rings.size())
	scene.hud.select_ping_type("production")
	scene._update_range_rings()
	var production_rings: Array = scene.hud.overlay_canvas.get("range_rings")
	_check("production ping shows base build range", scene.hud.get_pending_ping_type() == "production" and production_rings.size() >= 2, "rings=%d" % production_rings.size())
	_check("build radius is 26m", is_equal_approx(GameData.BASE_BUILD_RADIUS, 26.0))
	scene.queue_free()
	await process_frame

	# An accepted production ping opens the temporary capacity-priority window.
	var game := Game.new()
	root.add_child(game)
	game.start(42, false, true, 1)
	var ai: AICommander = game.ais.get(0) as AICommander
	var hq: Building = game.get_team_hqs(0)[0]
	var result: Dictionary = game.player_ping("production", hq.get_horizontal_position(), 0)
	var ping_id: int = int(result.get("id", -1))
	_check("production ping queued", bool(result.get("ok", false)) and ping_id >= 0, str(result))
	for i in range(30):
		game.step_sim(Game.FIXED_DT)
	var ping: Dictionary = ai.pings_by_id.get(ping_id, {})
	_check("production ping completed once barracks started", String(ping.get("status", "")) == "completed", str(ping))
	_check("production priority window closes on completion", ai.production_priority_until <= game.sim_time, "until=%.1f now=%.1f" % [ai.production_priority_until, game.sim_time])
	game.queue_free()
	await process_frame
	print("map features end failures=%d" % failures)
	quit(0 if failures == 0 else 1)

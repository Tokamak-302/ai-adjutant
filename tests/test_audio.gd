extends SceneTree
## Regression checks for audio behavior:
## - distance attenuation curve and hearing cutoff
## - off-screen / behind-camera and fog-hidden sources are silent
## - sources outside hearing range stay silent even when visible
## - play_sfx forwards the attenuated volume and skips silent sources
## - voice clips load through the resource system (works in exported PCK)
## Usage: Godot --headless --path . --script tests/test_audio.gd

var failures: int = 0
var total: int = 0

class StubSfx extends Node:
	var calls: Array = []
	func play(kind: String, volume_db: float = -4.0) -> void:
		calls.append([kind, volume_db])

func _init() -> void:
	_run.call_deferred()

func _check(label: String, condition: bool, detail: String = "") -> void:
	total += 1
	if condition:
		print("PASS: ", label)
	else:
		failures += 1
		print("FAIL: ", label, " ", detail)

func _run() -> void:
	await process_frame

	# --- Distance attenuation curve -----------------------------------------
	_check("0m is full volume", is_equal_approx(Game.sfx_distance_gain_db(0.0), 0.0))
	_check("24m is still full volume", is_equal_approx(Game.sfx_distance_gain_db(Game.SFX_FULL_VOLUME_RADIUS), 0.0))
	var g30: float = Game.sfx_distance_gain_db(30.0)
	var g60: float = Game.sfx_distance_gain_db(60.0)
	var g72: float = Game.sfx_distance_gain_db(72.0)
	var g119: float = Game.sfx_distance_gain_db(119.0)
	_check("30m is attenuated", g30 < 0.0 and not is_inf(g30), "g30=%.3f" % g30)
	_check("attenuation is monotonic", g60 < g30 and g72 < g60 and g119 < g72, "g30=%.3f g60=%.3f g72=%.3f g119=%.3f" % [g30, g60, g72, g119])
	_check("72m is -9dB under quadratic curve", is_equal_approx(g72, -9.0), "g72=%.3f" % g72)
	_check("attenuation never exceeds -36dB inside range", g119 >= -Game.SFX_MAX_ATTENUATION_DB, "g119=%.3f" % g119)
	_check("120m cutoff is -INF", is_inf(Game.sfx_distance_gain_db(120.0)) and Game.sfx_distance_gain_db(120.0) < 0.0)
	_check("beyond 120m is -INF", is_inf(Game.sfx_distance_gain_db(500.0)) and Game.sfx_distance_gain_db(500.0) < 0.0)

	# --- Scene with an orthographic tactical camera --------------------------
	var game := Game.new()
	root.add_child(game)
	game.visual_enabled = true
	game.map_data = MapData.new()
	game.map_data.setup(42, 0)
	game.visible_cells.resize(MapData.N)
	game.visible_cells.fill(0)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 72.0
	cam.near = 0.5
	cam.far = 400.0
	root.add_child(cam)
	cam.position = Vector3(-34.0, 62.0, 34.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.current = true
	await process_frame
	_check("test camera is current", root.get_camera_3d() == cam)
	_check("source at camera focus is full volume", is_equal_approx(game.sfx_gain_db(Vector3.ZERO), 0.0))

	var right: Vector3 = cam.global_transform.basis.x
	cam.size = 30.0
	await process_frame
	_check("40m right is off-screen on a narrow camera", is_inf(game.sfx_gain_db(right * 40.0)))

	cam.size = 400.0
	await process_frame
	var g40: float = game.sfx_gain_db(right * 40.0)
	_check("40m right is attenuated when visible", g40 < 0.0 and not is_inf(g40), "g40=%.3f" % g40)
	_check("40m right is -1dB under the curve", is_equal_approx(g40, -1.0), "g40=%.3f" % g40)
	_check("150m right is silent even though visible", is_inf(game.sfx_gain_db(right * 150.0)))

	# --- Fog of war hides enemy sounds; allies are not fog-gated ------------
	var enemy := Entity.new()
	enemy.team = Game.ENEMY_TEAM
	game.add_child(enemy)
	enemy.global_position = Vector3.ZERO
	var ally := Entity.new()
	ally.team = Game.AI_TEAM
	game.add_child(ally)
	ally.global_position = Vector3.ZERO
	await process_frame
	_check("fog-hidden enemy is silent", is_inf(game.sfx_gain_db(enemy)))
	_check("ally is audible through fog", is_equal_approx(game.sfx_gain_db(ally), 0.0))
	var origin_cell: int = game.map_data.idx(game.map_data.world_to_cell(Vector3.ZERO))
	game.visible_cells[origin_cell] = 1
	_check("visible enemy is audible", is_equal_approx(game.sfx_gain_db(enemy), 0.0))
	game.visible_cells.fill(0)

	# --- play_sfx integration with a stub sound manager ----------------------
	var stub := StubSfx.new()
	root.add_child(stub)
	game.sfx_manager = stub
	game.play_sfx("death", -3.0, enemy)
	_check("play_sfx skips fog-hidden sources", stub.calls.is_empty(), str(stub.calls))
	game.visible_cells[origin_cell] = 1
	game.play_sfx("death", -3.0, enemy)
	_check("play_sfx plays visible near sources", stub.calls.size() == 1 and is_equal_approx(float(stub.calls[0][1]), -3.0), str(stub.calls))

	# Place an enemy at a visible, attenuated, in-range spot.
	stub.calls.clear()
	var far_enemy := Entity.new()
	far_enemy.team = Game.ENEMY_TEAM
	game.add_child(far_enemy)
	far_enemy.global_position = right * 40.0
	var far_cell: int = game.map_data.idx(game.map_data.world_to_cell(right * 40.0))
	game.visible_cells[far_cell] = 1
	await process_frame
	game.play_sfx("attack_melee", -6.0, far_enemy)
	_check("play_sfx applies distance attenuation", stub.calls.size() == 1 and is_equal_approx(float(stub.calls[0][1]), -7.0), str(stub.calls))
	stub.calls.clear()
	cam.size = 30.0
	await process_frame
	game.play_sfx("attack_melee", -6.0, far_enemy)
	_check("play_sfx skips off-screen sources", stub.calls.is_empty(), str(stub.calls))
	stub.calls.clear()
	cam.size = 400.0
	var out_of_range := Entity.new()
	out_of_range.team = Game.ENEMY_TEAM
	game.add_child(out_of_range)
	out_of_range.global_position = right * 150.0
	game.visible_cells[game.map_data.idx(game.map_data.world_to_cell(right * 150.0))] = 1
	await process_frame
	game.play_sfx("attack_melee", -6.0, out_of_range)
	_check("play_sfx skips sources beyond hearing range", stub.calls.is_empty(), str(stub.calls))
	stub.calls.clear()
	game.visual_enabled = false
	game.play_sfx("death", -3.0, enemy)
	_check("play_sfx respects visual_enabled", stub.calls.is_empty())

	# --- Voice clips load via ResourceLoader (exported PCK compatible) -------
	var hud: HUD = HUD.new()
	root.add_child(hud)
	await process_frame
	var clip: AudioStream = hud._load_voice_clip(0, "一场辉煌的胜利")
	_check("voice clip loads as AudioStream resource", clip != null and clip.get_length() > 0.0, str(clip))
	var cached: AudioStream = hud._load_voice_clip(0, "一场辉煌的胜利")
	_check("voice clip is cached", cached == clip)

	hud.queue_free()
	game.queue_free()
	await process_frame
	print("audio end failures=%d total=%d" % [failures, total])
	quit(1 if failures > 0 else 0)

extends Node3D
## Entry scene. Owns the world camera, the Game simulation node and the HUD.
## The human has no own units: every world click is either a ping request or a camera action.

const CAMERA_OFFSET := Vector3(-34.0, 62.0, 34.0)
const CAMERA_DEFAULT_SIZE := 72.0
const CAMERA_MIN_SIZE := 34.0
const CAMERA_MAX_SIZE := 132.0
const CAMERA_BOUND_MARGIN := 12.0
const PAN_SPEED := 42.0
const EDGE_PAN_MARGIN := 24.0
const PAN_SMOOTHING := 14.0
const MAX_PAN_DELTA := 0.05
const PAN_STOP_EPSILON := 0.05
const SELECT_DRAG_THRESHOLD := 6.0
const SELECT_SCREEN_PADDING := 6.0
const RECENT_ATTACK_FOCUS_WINDOW := 60.0

var game: Game = null
var camera: Camera3D = null
var hud: HUD = null
var camera_target: Vector3 = Vector3.ZERO

var _selecting: bool = false
var _select_start: Vector2 = Vector2.ZERO
var _select_end: Vector2 = Vector2.ZERO
var _middle_dragging: bool = false
var _middle_drag_mouse: Vector2 = Vector2.ZERO
var _middle_drag_target: Vector3 = Vector3.ZERO
var _pan_velocity: Vector3 = Vector3.ZERO
var _has_mouse_screen_pos: bool = false
var _mouse_screen_pos: Vector2 = Vector2.ZERO
var _shot_menu: bool = false

var _help_paused_game: bool = false
var _seed_arg: int = 0
var _map_arg: int = -1
var _screenshot_path: String = ""
var _screenshot_delay: float = 2.5
var _screenshot_timer: float = 0.0
var _screenshot_taken: bool = false
var _shot_show_help: bool = false
var _shot_show_dev: bool = false
var _shot_personality: bool = false
var _shot_ping_type: String = ""
var _shot_ping_issued: bool = false
var _shot_fast_forward: float = 0.0
var _shot_result: String = ""
var _shot_select: String = ""
var _shot_cursor: String = ""
var _shot_cursor_warped: bool = false

func _ready() -> void:
	randomize()
	_parse_command_line()
	_setup_environment()
	_setup_camera()
	hud = HUD.new()
	hud.name = "HUD"
	add_child(hud)
	hud.ping_mode_changed.connect(_on_ping_mode_changed)
	hud.start_requested.connect(_on_start_requested)
	hud.restart_requested.connect(_on_restart_requested)
	hud.quit_requested.connect(_on_quit_requested)
	hud.help_toggled.connect(_on_help_toggled)
	if _map_arg >= 0:
		hud.select_map_variant(_map_arg)
	if hud.minimap != null:
		hud.minimap.map_clicked.connect(_on_minimap_clicked)
		hud.minimap.map_dragged.connect(_on_minimap_dragged)
		hud.minimap.map_right_clicked.connect(_on_minimap_right_clicked)
	if _should_auto_start():
		_start_new_game(_seed_arg, _map_arg if _map_arg >= 0 else hud.get_selected_map_variant())
		if _shot_fast_forward > 0.0:
			_run_fast_forward(_shot_fast_forward)
		if _shot_result != "":
			hud.debug_preview_result(_shot_result == "win")
		if _shot_show_dev:
			hud.toggle_dev_panel()
		if _shot_show_help:
			hud.show_help()
		if _shot_personality:
			hud.open_personality_panel()
		if _shot_select != "":
			_debug_select(_shot_select)
		if _shot_cursor != "":
			hud.select_ping_type(_shot_cursor)

func _should_auto_start() -> bool:
	if _shot_menu:
		return false
	return _screenshot_path != "" or _shot_fast_forward > 0.0 or _shot_result != "" or _shot_show_help or _shot_show_dev or _shot_ping_type != "" or _shot_cursor != "" or _shot_personality

func _on_start_requested() -> void:
	if game == null:
		_start_new_game(_seed_arg, hud.get_selected_map_variant())

func _parse_command_line() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			_seed_arg = int(arg.trim_prefix("--seed="))
		elif arg.begins_with("--map="):
			_map_arg = int(arg.trim_prefix("--map="))
		elif arg.begins_with("--screenshot="):
			_screenshot_path = arg.trim_prefix("--screenshot=")
		elif arg.begins_with("--shot-delay="):
			_screenshot_delay = float(arg.trim_prefix("--shot-delay="))
		elif arg == "--shot-dev":
			_shot_show_dev = true
		elif arg == "--shot-menu":
			_shot_menu = true
		elif arg == "--shot-help":
			_shot_show_help = true
		elif arg == "--shot-personality":
			_shot_personality = true
		elif arg.begins_with("--shot-ping="):
			_shot_ping_type = arg.trim_prefix("--shot-ping=")
		elif arg.begins_with("--shot-fast-forward="):
			_shot_fast_forward = float(arg.trim_prefix("--shot-fast-forward="))
		elif arg.begins_with("--shot-result="):
			_shot_result = arg.trim_prefix("--shot-result=")
		elif arg.begins_with("--shot-select="):
			_shot_select = arg.trim_prefix("--shot-select=")
		elif arg.begins_with("--shot-cursor="):
			_shot_cursor = arg.trim_prefix("--shot-cursor=")

func _setup_environment() -> void:
	var environment: Environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.030, 0.042, 0.060)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.62, 0.72, 0.88)
	environment.ambient_light_energy = 0.62
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_environment: WorldEnvironment = WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)

	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-54.0, -38.0, 0.0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 240.0
	sun.shadow_bias = 0.08
	add_child(sun)

func _setup_camera() -> void:
	camera = Camera3D.new()
	camera.name = "RtsCamera"
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = CAMERA_DEFAULT_SIZE
	camera.near = 0.5
	camera.far = 360.0
	camera.current = true
	add_child(camera)

# ---------------------------------------------------------------------------
# Game lifecycle
# ---------------------------------------------------------------------------

func _pick_seed() -> int:
	if _seed_arg > 0:
		return _seed_arg
	return randi_range(1000, 999999)

func _start_new_game(seed_value: int = -1, map_variant: int = -1) -> void:
	if _selecting:
		_cancel_selection()
	var old_game: Game = game
	if old_game != null:
		old_game.running = false
		remove_child(old_game)
		old_game.queue_free()
	game = null
	var actual_seed: int = seed_value if seed_value > 0 else _pick_seed()
	var actual_variant: int = map_variant
	if actual_variant < 0:
		actual_variant = hud.get_selected_map_variant() if hud != null else 0
	var new_game: Game = Game.new()
	new_game.name = "Game"
	add_child(new_game)
	new_game.start(actual_seed, true, true, actual_variant)
	game = new_game
	_help_paused_game = false
	if hud != null:
		hud.select_map_variant(actual_variant)
	_reset_camera()
	if hud != null:
		hud.bind_game(game)
		_cancel_selection()
		_update_ping_cursor()
		print("AI Adjutant ready. seed=%d map=%s" % [actual_seed, game.map_data.map_name])

func _camera_bound() -> float:
	if game != null and game.map_data != null:
		return maxf(24.0, float(MapData.SIZE) * MapData.CELL * 0.5 - CAMERA_BOUND_MARGIN)
	return 100.0

func _reset_camera() -> void:
	if game == null or game.map_data == null:
		return
	var ally_hq: Vector3 = game.get_primary_hq_position(0)
	camera_target = Vector3(ally_hq.x * 0.75, 0.0, ally_hq.z * 0.75)
	camera.size = CAMERA_DEFAULT_SIZE
	_pan_velocity = Vector3.ZERO
	_apply_camera_transform()

## Debug-only fast-forward for screenshots; the normal game loop advances by delta.
func _run_fast_forward(seconds: float) -> void:
	if game == null:
		return
	var steps: int = int(ceil(seconds / Game.FIXED_DT))
	for i in steps:
		if game.game_over:
			break
		game.step_sim(Game.FIXED_DT)

func _apply_camera_transform() -> void:
	if camera == null:
		return
	camera.position = camera_target + CAMERA_OFFSET
	camera.look_at(Vector3(camera_target.x, 0.0, camera_target.z), Vector3.UP)

func _on_restart_requested() -> void:
	_start_new_game(-1, game.map_variant if game != null else _map_arg)

func _on_quit_requested() -> void:
	get_tree().quit()

# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if hud == null:
		return
	if event is InputEventKey:
		_handle_key(event as InputEventKey)
	elif event is InputEventMouseButton:
		_handle_mouse_button(event as InputEventMouseButton)

func _input(event: InputEvent) -> void:
	# Track the cursor from real input events. On the Web build the polled
	# viewport mouse position can briefly report (0, 0), which made edge panning
	# snap to the top-left corner and back.
	if event is InputEventMouseMotion:
		_mouse_screen_pos = (event as InputEventMouseMotion).position
		_has_mouse_screen_pos = true
	elif event is InputEventMouseButton:
		_mouse_screen_pos = (event as InputEventMouseButton).position
		_has_mouse_screen_pos = true
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_TAB:
			if hud != null and game != null and not hud.is_modal_open():
				hud.cycle_command_target(-1 if key_event.shift_pressed else 1)
				get_viewport().set_input_as_handled()
				return
	if _middle_dragging:
		if event is InputEventMouseMotion:
			_update_middle_drag((event as InputEventMouseMotion).position)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton:
			var middle_event: InputEventMouseButton = event as InputEventMouseButton
			if middle_event.button_index == MOUSE_BUTTON_MIDDLE and not middle_event.pressed:
				_middle_dragging = false
				get_viewport().set_input_as_handled()
				return
	if not _selecting:
		return
	if event is InputEventMouseMotion:
		_select_end = (event as InputEventMouseMotion).position
		var dragging: bool = _select_end.distance_to(_select_start) >= SELECT_DRAG_THRESHOLD
		hud.set_selection_box(dragging, _select_start, _select_end)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var button: InputEventMouseButton = event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
			_select_end = button.position
			_finish_selection(button.shift_pressed)
			get_viewport().set_input_as_handled()

func _handle_key(event: InputEventKey) -> void:
	if not event.pressed or event.echo:
		return
	var code: int = event.keycode
	if hud.is_help_open():
		if code == KEY_ESCAPE or code == KEY_ENTER or code == KEY_SPACE or code == KEY_F1:
			hud.close_help()
			get_viewport().set_input_as_handled()
		return
	if hud.is_start_menu_open():
		if code == KEY_ENTER or code == KEY_SPACE:
			hud.request_start()
			get_viewport().set_input_as_handled()
		elif code == KEY_F1:
			hud.show_help()
			get_viewport().set_input_as_handled()
		return
	if hud.is_personality_open():
		if code == KEY_ESCAPE:
			hud.close_personality_panel()
			get_viewport().set_input_as_handled()
		return
	if game == null:
		return
	if hud.is_result_open():
		if code == KEY_ENTER or code == KEY_R:
			_on_restart_requested()
			get_viewport().set_input_as_handled()
		return
	if code == KEY_F1:
		hud.toggle_dev_panel()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_SPACE:
		game.toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_ESCAPE:
		if hud.get_pending_ping_type() != "":
			hud.clear_pending_ping()
			get_viewport().set_input_as_handled()
		return
	if code == KEY_H:
		_focus_ally_base()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_X:
		_cancel_latest_accepted_ping()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_C:
		_focus_rally_point()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_Z:
		_focus_recent_attacked_base()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_BRACKETLEFT:
		hud.cycle_speed(-1)
		get_viewport().set_input_as_handled()
		return
	if code == KEY_BRACKETRIGHT:
		hud.cycle_speed(1)
		get_viewport().set_input_as_handled()
		return
	if code == KEY_V:
		hud.toggle_voice()
		get_viewport().set_input_as_handled()
		return
	for ping_type_value in GameData.PING_ORDER:
		var ping_type: String = String(ping_type_value)
		if code != GameData.ping_hotkey_code(ping_type):
			continue
		if hud.get_pending_ping_type() == ping_type:
			hud.clear_pending_ping()
		else:
			hud.select_ping_type(ping_type)
		get_viewport().set_input_as_handled()
		return

func _handle_mouse_button(event: InputEventMouseButton) -> void:
	if game == null or hud.is_modal_open():
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
		camera.size = clampf(camera.size * 0.90, CAMERA_MIN_SIZE, CAMERA_MAX_SIZE)
		get_viewport().set_input_as_handled()
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
		camera.size = clampf(camera.size * 1.10, CAMERA_MIN_SIZE, CAMERA_MAX_SIZE)
		get_viewport().set_input_as_handled()
		return
	if event.button_index == MOUSE_BUTTON_MIDDLE:
		if event.pressed:
			_middle_dragging = true
			_middle_drag_mouse = event.position
			_middle_drag_target = camera_target
			get_viewport().set_input_as_handled()
		return
	if not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if hud.get_pending_ping_type() != "":
			hud.clear_pending_ping()
			get_viewport().set_input_as_handled()
			return
		var ground: Vector3 = _screen_to_ground(event.position)
		if _try_cancel_ping_at(ground):
			get_viewport().set_input_as_handled()
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		var pending_type: String = hud.get_pending_ping_type()
		if pending_type != "":
			var ground_pos: Vector3 = _screen_to_ground(event.position)
			_place_player_ping(pending_type, ground_pos)
			get_viewport().set_input_as_handled()
			return
		_selecting = true
		_select_start = event.position
		_select_end = event.position
		get_viewport().set_input_as_handled()

func _screen_to_ground(screen_pos: Vector2) -> Vector3:
	if camera == null:
		return Vector3(1.0e9, 0.0, 1.0e9)
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var direction: Vector3 = camera.project_ray_normal(screen_pos)
	if absf(direction.y) < 0.00001:
		return Vector3(1.0e9, 0.0, 1.0e9)
	var t: float = -origin.y / direction.y
	if t <= 0.0:
		return Vector3(1.0e9, 0.0, 1.0e9)
	return origin + direction * t

func _place_player_ping(ping_type: String, requested_pos: Vector3) -> void:
	if game == null or game.map_data == null:
		return
	if requested_pos.x > 1.0e8:
		return
	var pos: Vector3 = requested_pos
	pos.y = game.map_data.height_at_world(pos)
	var cell: Vector2i = game.map_data.world_to_cell(pos)
	if not game.map_data.in_bounds(cell):
		hud.show_notice("目标点在战场地图之外", Color(1.0, 0.36, 0.32), 2.5)
		return
	var target_team: int = -1
	if hud != null:
		target_team = hud.get_command_target_team()
	var result: Dictionary = game.player_ping(ping_type, pos, target_team)
	if bool(result.get("ok", false)):
		hud.clear_pending_ping()
	else:
		hud.show_notice("指令发布失败，请稍后再试", Color(1.0, 0.36, 0.32), 2.5)

func _try_cancel_ping_at(ground_pos: Vector3) -> bool:
	if ground_pos.x > 1.0e8 or game == null:
		return false
	var best_id: int = 0
	var best_distance: float = 9.0 * (camera.size / CAMERA_DEFAULT_SIZE)
	for ping in game.get_friendly_pings():
		var status: String = String(ping.get("status", ""))
		if status != "pending" and status != "accepted":
			continue
		var ping_pos: Vector3 = ping.get("pos", Vector3.ZERO)
		var distance: float = Vector2(ping_pos.x - ground_pos.x, ping_pos.z - ground_pos.z).length()
		if distance < best_distance:
			best_distance = distance
			best_id = int(ping.get("id", 0))
	if best_id == 0:
		return false
	game.cancel_ping(best_id)
	hud.show_notice("已取消该指令", Color(0.62, 0.72, 0.83), 2.5)
	return true

func _focus_ally_base() -> void:
	if game == null:
		return
	var focus_team: int = GameData.TEAM_ALLY
	if hud != null and hud.get_command_target_team() >= 0:
		focus_team = hud.get_command_target_team()
	_set_camera_focus(game.get_primary_hq_position(focus_team))

func _set_camera_focus(pos: Vector3) -> void:
	camera_target = Vector3(clampf(pos.x, -_camera_bound(), _camera_bound()), 0.0, clampf(pos.z, -_camera_bound(), _camera_bound()))
	_pan_velocity = Vector3.ZERO
	_apply_camera_transform()

func _focus_rally_point() -> void:
	if game == null:
		return
	var commander: AICommander = null
	if hud != null and hud.get_command_target_team() >= 0:
		commander = game.get_ai_for_team(hud.get_command_target_team())
	if commander == null:
		commander = game.ai
	if commander == null:
		return
	_set_camera_focus(commander.get_rally_position())
	if hud != null:
		hud.show_notice("镜头：集结点", Color(0.62, 0.72, 0.83), 1.5)

func _focus_recent_attacked_base() -> void:
	if game == null:
		return
	var target_team: int = -1
	if hud != null:
		target_team = hud.get_command_target_team()
	var hq: Building = game.get_last_attacked_ally_hq(target_team, RECENT_ATTACK_FOCUS_WINDOW)
	if hq == null:
		_focus_ally_base()
		if hud != null:
			hud.show_notice("近期没有盟友基地遭受攻击", Color(0.62, 0.72, 0.83), 2.0)
		return
	_set_camera_focus(hq.global_position)
	if hud != null:
		hud.show_notice("镜头：%s 总部遇袭" % GameData.team_name(hq.team), Color(1.0, 0.62, 0.32), 2.0)

func _cancel_latest_accepted_ping() -> void:
	if game == null:
		return
	var target_team: int = -1
	if hud != null:
		target_team = hud.get_command_target_team()
	var teams: Array[int] = []
	if target_team >= 0:
		teams.append(target_team)
	else:
		teams = game.get_friendly_ai_teams()
	var best_id: int = 0
	var best_team: int = -1
	var best_type: String = ""
	var best_time: float = -1.0
	for team_id in teams:
		var commander: AICommander = game.get_ai_for_team(team_id)
		if commander == null:
			continue
		for key in commander.pings_by_id.keys():
			var ping: Dictionary = commander.pings_by_id[key]
			if bool(ping.get("auto", false)):
				continue
			if String(ping.get("status", "")) != "accepted":
				continue
			var accepted_at: float = float(ping.get("accepted_at", -1.0))
			if accepted_at <= 0.0:
				accepted_at = float(ping.get("time", 0.0))
			var ping_id: int = int(ping.get("id", 0))
			if accepted_at > best_time or (is_equal_approx(accepted_at, best_time) and ping_id > best_id):
				best_time = accepted_at
				best_id = ping_id
				best_team = team_id
				best_type = String(ping.get("type", ""))
	if best_id == 0:
		if hud != null:
			hud.show_notice("没有可取消的已接受指令", Color(0.62, 0.72, 0.83), 2.0)
		return
	var chosen: AICommander = game.get_ai_for_team(best_team)
	if chosen != null:
		chosen.cancel_ping(best_id)
	if hud != null:
		var suffix: String = "，部队将撤回集结点" if best_type in ["attack", "all_in"] else ""
		hud.show_notice("已取消最近指令：%s%s" % [GameData.ping_label(best_type), suffix], Color(0.62, 0.72, 0.83), 2.5)

func _on_ping_mode_changed(ping_type: String) -> void:
	if ping_type != "":
		if _selecting:
			_cancel_selection()
		hud.clear_selection()
	_update_ping_cursor()

func _update_ping_cursor() -> void:
	if hud == null:
		return
	var pending_type: String = hud.get_pending_ping_type()
	if pending_type != "" and not hud.is_modal_open():
		var ping_color: Color = Color(GameData.PINGS.get(pending_type, {}).get("color", Color.WHITE))
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)
		Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
		var ping_shape: String = String(GameData.PINGS.get(pending_type, {}).get("shape", "crosshair"))
		hud.set_ping_cursor(ping_shape, ping_color)
	else:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		hud.clear_ping_cursor()

func _on_help_toggled(open: bool) -> void:
	if open and _selecting:
		_cancel_selection()
	if game == null:
		_update_ping_cursor()
		return
	if game.game_over:
		_update_ping_cursor()
		return
	if open:
		_help_paused_game = not game.paused
		game.paused = true
	elif _help_paused_game:
		game.paused = false
		_help_paused_game = false
	_update_ping_cursor()

func _on_minimap_clicked(world_pos: Vector3) -> void:
	if hud == null or game == null or hud.is_modal_open():
		return
	var pending_type: String = hud.get_pending_ping_type()
	if pending_type != "":
		_place_player_ping(pending_type, world_pos)
		return
	_jump_camera_to_world(world_pos)

func _on_minimap_dragged(world_pos: Vector3) -> void:
	if hud == null or game == null or hud.is_modal_open():
		return
	_jump_camera_to_world(world_pos)

func _on_minimap_right_clicked(world_pos: Vector3) -> void:
	if hud == null or game == null or hud.is_modal_open():
		return
	# A minimap right-click always jumps the camera; it deliberately does not
	# cancel the currently selected ping.
	_jump_camera_to_world(world_pos)

func _jump_camera_to_world(world_pos: Vector3) -> void:
	camera_target = Vector3(clampf(world_pos.x, -_camera_bound(), _camera_bound()), 0.0, clampf(world_pos.z, -_camera_bound(), _camera_bound()))
	_pan_velocity = Vector3.ZERO
	_apply_camera_transform()

func _update_middle_drag(mouse_pos: Vector2) -> void:
	if camera == null:
		return
	var delta: Vector2 = mouse_pos - _middle_drag_mouse
	var view_height: float = maxf(get_viewport().get_visible_rect().size.y, 1.0)
	var units_per_pixel: float = camera.size / view_height
	var right: Vector3 = camera.global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	var screen_up: Vector3 = -camera.global_transform.basis.z
	screen_up.y = 0.0
	screen_up = screen_up.normalized()
	var target: Vector3 = _middle_drag_target + right * delta.x * units_per_pixel + screen_up * (-delta.y) * units_per_pixel
	camera_target = Vector3(clampf(target.x, -_camera_bound(), _camera_bound()), 0.0, clampf(target.z, -_camera_bound(), _camera_bound()))
	_apply_camera_transform()

# ---------------------------------------------------------------------------
# Unit and building selection (information only, never orders)
# ---------------------------------------------------------------------------

func _cancel_selection() -> void:
	_selecting = false
	if hud != null:
		hud.set_selection_box(false, Vector2.ZERO, Vector2.ZERO)

## Debug-only helper for screenshots of the information panel.
func _debug_select(mode: String) -> void:
	var units: Array = []
	var buildings: Array = []
	for entry in _candidate_entities():
		if entry is ResourceNode or entry is SpecialPoint:
			continue
		if entry.team != Game.AI_TEAM:
			continue
		if entry is Unit:
			units.append(entry)
		else:
			buildings.append(entry)
	var picked: Array = []
	match mode:
		"unit":
			if not units.is_empty():
				picked.append(units[0])
		"building":
			if not buildings.is_empty():
				picked.append(buildings[0])
		"multi":
			var count: int = mini(3, units.size())
			for i in range(count):
				picked.append(units[i])
			if not buildings.is_empty():
				picked.append(buildings[0])
		"resource":
			for entry in game.resource_nodes:
				if is_instance_valid(entry) and entry.team == Game.AI_TEAM and game.is_entity_visible(entry):
					picked.append(entry)
					break
		"special":
			for entry in game.special_points:
				if is_instance_valid(entry) and game.is_entity_visible(entry):
					picked.append(entry)
					break
		"neutral":
			for entry in _candidate_entities():
				if entry is Unit and entry.team == 2:
					picked.append(entry)
					break
			if picked.is_empty():
				for entry in game.special_points:
					if is_instance_valid(entry):
						picked.append(entry)
						break
		"enemy":
			for entry in _candidate_entities():
				if entry is Unit and entry.team == 1:
					picked.append(entry)
					break
			if picked.is_empty():
				for entry in _candidate_entities():
					if entry is Building and entry.team == 1:
						picked.append(entry)
						break
	if hud != null:
		hud.set_selection(picked)
	if not picked.is_empty():
		var focus: Vector3 = picked[0].get_horizontal_position()
		camera_target = Vector3(clampf(focus.x, -_camera_bound(), _camera_bound()), 0.0, clampf(focus.z, -_camera_bound(), _camera_bound()))
		_apply_camera_transform()

func _finish_selection(additive: bool) -> void:
	if not _selecting:
		return
	_selecting = false
	if hud == null:
		return
	hud.set_selection_box(false, Vector2.ZERO, Vector2.ZERO)
	var picked: Array = []
	if _select_end.distance_to(_select_start) >= SELECT_DRAG_THRESHOLD:
		var rect: Rect2 = Rect2(_select_start, _select_end - _select_start).abs()
		picked = _entities_in_screen_rect(rect)
	else:
		var entity: Node3D = _pick_entity_at(_select_end)
		if entity != null:
			picked.append(entity)
	if additive:
		var combined: Array = hud.get_selection_entities()
		for entry in picked:
			if not combined.has(entry):
				combined.append(entry)
		hud.set_selection(combined)
	else:
		hud.set_selection(picked)

func _candidate_entities() -> Array:
	var result: Array = []
	if game == null:
		return result
	for entry in game.units:
		var unit: Unit = entry
		if is_instance_valid(unit) and unit.alive and game.is_entity_visible(unit):
			result.append(unit)
	for entry in game.buildings:
		var building: Building = entry
		if is_instance_valid(building) and building.alive and game.is_entity_visible(building):
			result.append(building)
	for entry in game.resource_nodes:
		var node: ResourceNode = entry
		if is_instance_valid(node) and node.alive and game.is_entity_visible(node):
			result.append(node)
	for entry in game.special_points:
		var point: SpecialPoint = entry
		if is_instance_valid(point) and point.alive and game.is_entity_visible(point):
			result.append(point)
	return result

func _entity_screen_position(entity: Node3D) -> Vector2:
	return camera.unproject_position(entity.get_aim_position())

func _entity_screen_radius(entity: Node3D) -> float:
	if camera == null:
		return 12.0
	var viewport_height: float = get_viewport().get_visible_rect().size.y
	var pixels_per_unit: float = viewport_height / maxf(camera.size, 0.01)
	return maxf(10.0, float(entity.get("radius")) * pixels_per_unit)

func _pick_entity_at(screen_pos: Vector2) -> Node3D:
	if camera == null:
		return null
	var best: Node3D = null
	var best_score: float = INF
	for entry in _candidate_entities():
		var entity: Node3D = entry
		var distance: float = _entity_screen_position(entity).distance_to(screen_pos)
		var radius: float = _entity_screen_radius(entity)
		if distance <= radius + SELECT_SCREEN_PADDING:
			var score: float = distance - radius
			if score < best_score:
				best_score = score
				best = entity
	return best

func _entities_in_screen_rect(rect: Rect2) -> Array:
	var result: Array = []
	if camera == null:
		return result
	for entry in _candidate_entities():
		var entity: Node3D = entry
		var center: Vector2 = _entity_screen_position(entity)
		var radius: float = _entity_screen_radius(entity)
		if rect.grow(radius).has_point(center):
			result.append(entity)
	return result

# ---------------------------------------------------------------------------
# Per-frame camera and debug screenshot support
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _selecting and hud != null and hud.is_modal_open():
		_cancel_selection()
	if hud != null and not hud.is_modal_open() and camera != null:
		_process_camera_pan(delta)
	else:
		_pan_velocity = Vector3.ZERO
	_update_minimap_camera()
	_update_range_rings()
	if not _shot_ping_issued and _shot_ping_type != "" and game != null and game.sim_time >= 1.2:
		_shot_ping_issued = true
		_issue_debug_ping(_shot_ping_type)
	if _shot_cursor != "" and not _shot_cursor_warped and game != null:
		_shot_cursor_warped = true
		var view_size: Vector2 = get_viewport().get_visible_rect().size
		get_viewport().warp_mouse(Vector2(view_size.x * 0.5, view_size.y * 0.45))
	if _screenshot_path != "" and not _screenshot_taken:
		_screenshot_timer += delta
		if _screenshot_timer >= _screenshot_delay:
			_screenshot_taken = true
			_capture_screenshot()

# ---------------------------------------------------------------------------
# Dashed range indicators (attack range, HQ absorption radius, expand preview)
# ---------------------------------------------------------------------------

func _update_range_rings() -> void:
	if hud == null:
		return
	if game == null or camera == null or hud.is_modal_open():
		hud.set_range_rings([])
		return
	var rings: Array = []
	var selected: Array = hud.get_selection_entities()
	for entry in selected:
		if not is_instance_valid(entry):
			continue
		if entry is Unit:
			var unit: Unit = entry as Unit
			if unit.alive and unit.atk_range > 0.0:
				rings.append({"points": _world_ring_points(unit.get_horizontal_position(), unit.atk_range), "color": Color(1.0, 0.58, 0.25, 0.92)})
		elif entry is Building:
			var building: Building = entry as Building
			if not building.alive:
				continue
			if building.atk_range > 0.0:
				rings.append({"points": _world_ring_points(building.get_horizontal_position(), building.atk_range), "color": Color(1.0, 0.58, 0.25, 0.92)})
			if building.building_kind == "hq":
				rings.append({"points": _world_ring_points(building.get_horizontal_position(), GameData.HQ_ABSORB_RADIUS), "color": Color(0.42, 0.85, 1.0, 0.95)})
	var pending_type: String = hud.get_pending_ping_type()
	if pending_type == "expand":
		var ground: Vector3 = _screen_to_ground(get_viewport().get_mouse_position())
		if ground.x < 1.0e8:
			var expand_color: Color = Color(GameData.PINGS.get("expand", {}).get("color", Color(0.62, 0.78, 1.0)))
			expand_color.a = 0.95
			rings.append({"points": _world_ring_points(ground, GameData.HQ_ABSORB_RADIUS), "color": expand_color})
	if pending_type == "defend" or pending_type == "production":
		var target_team: int = hud.get_command_target_team()
		var teams: Array[int] = []
		if target_team >= 0:
			teams.append(target_team)
		else:
			teams = game.get_friendly_ai_teams()
		var build_color: Color = GameData.PINGS.get(pending_type, {}).get("color", Color(0.45, 0.9, 0.55))
		build_color.a = 0.85
		for team_id in teams:
			for hq_entry in game.get_team_hqs(team_id):
				var hq_building: Building = hq_entry
				if hq_building.alive and not hq_building.constructing:
					rings.append({"points": _world_ring_points(hq_building.get_horizontal_position(), GameData.BASE_BUILD_RADIUS), "color": build_color})
	hud.set_range_rings(rings)

func _world_ring_points(center: Vector3, radius: float) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	var segments: int = 64
	for i in range(segments + 1):
		var angle: float = TAU * float(i) / float(segments)
		var x: float = center.x + cos(angle) * radius
		var z: float = center.z + sin(angle) * radius
		var y: float = 0.0
		if game != null and game.map_data != null:
			y = game.map_data.height_at_world(Vector3(x, 0.0, z)) + 0.14
		pts.append(camera.unproject_position(Vector3(x, y, z)))
	return pts

func _update_minimap_camera() -> void:
	if hud == null or hud.minimap == null:
		return
	if camera == null or game == null or _shot_menu or hud.is_modal_open():
		hud.minimap.camera_polygon = PackedVector2Array()
		return
	var view_size: Vector2 = get_viewport().get_visible_rect().size
	var corners: Array[Vector2] = [Vector2.ZERO, Vector2(view_size.x, 0.0), view_size, Vector2(0.0, view_size.y)]
	var polygon: PackedVector2Array = PackedVector2Array()
	for corner in corners:
		var ground: Vector3 = _screen_to_ground(corner)
		if ground.x > 1.0e8:
			hud.minimap.camera_polygon = PackedVector2Array()
			return
		polygon.append(hud.minimap.world_to_screen(ground))
	hud.minimap.camera_polygon = polygon

func _process_camera_pan(delta: float) -> void:
	var input_dir: Vector2 = Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT):
		input_dir.x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT):
		input_dir.x += 1.0
	if Input.is_key_pressed(KEY_UP):
		input_dir.y -= 1.0
	if Input.is_key_pressed(KEY_DOWN):
		input_dir.y += 1.0
	if not _selecting and _screenshot_path == "":
		input_dir += _edge_pan_direction()
	input_dir = input_dir.limit_length(1.0)
	var right: Vector3 = camera.global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	var screen_up: Vector3 = -camera.global_transform.basis.z
	screen_up.y = 0.0
	screen_up = screen_up.normalized()
	var pan_speed: float = PAN_SPEED * (camera.size / CAMERA_DEFAULT_SIZE)
	var target_velocity: Vector3 = right * input_dir.x * pan_speed + screen_up * (-input_dir.y) * pan_speed
	# Clamp long frames (tab switches, shader/audio stalls) so the camera never
	# jumps, then ease the pan velocity in and out instead of snapping to full speed.
	var pan_delta: float = clampf(delta, 0.0, MAX_PAN_DELTA)
	if pan_delta <= 0.0:
		return
	var weight: float = 1.0 - exp(-PAN_SMOOTHING * pan_delta)
	_pan_velocity = _pan_velocity.lerp(target_velocity, weight)
	if target_velocity.length_squared() <= 0.0 and _pan_velocity.length() <= PAN_STOP_EPSILON:
		_pan_velocity = Vector3.ZERO
		return
	camera_target += _pan_velocity * pan_delta
	camera_target.x = clampf(camera_target.x, -_camera_bound(), _camera_bound())
	camera_target.z = clampf(camera_target.z, -_camera_bound(), _camera_bound())
	camera_target.y = 0.0
	_apply_camera_transform()

func _edge_pan_direction() -> Vector2:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0 or not _has_mouse_screen_pos:
		return Vector2.ZERO
	return Vector2(
		_edge_pan_axis(_mouse_screen_pos.x, viewport_size.x),
		_edge_pan_axis(_mouse_screen_pos.y, viewport_size.y)
	)

func _edge_pan_axis(position: float, extent: float) -> float:
	if extent <= 0.0:
		return 0.0
	var left_proximity: float = clampf(1.0 - position / EDGE_PAN_MARGIN, 0.0, 1.0)
	var right_proximity: float = clampf(1.0 - (extent - position) / EDGE_PAN_MARGIN, 0.0, 1.0)
	return smoothstep(0.0, 1.0, right_proximity) - smoothstep(0.0, 1.0, left_proximity)

func _issue_debug_ping(ping_type: String) -> void:
	if game == null or game.map_data == null:
		return
	var pos: Vector3 = game.get_primary_hq_position(0)
	match ping_type:
		"scout":
			pos = game.map_data.cell_to_world(Vector2i(20, 20), true)
		"attack":
			pos = game.get_primary_hq_position(1)
		"expand":
			if game.map_data.clusters.size() > 2:
				var cluster: Dictionary = game.map_data.clusters[2]
				var center_cell: Vector2i = cluster["center"]
				pos = game.map_data.cell_to_world(center_cell, true)
		"production":
			pos = game.get_primary_hq_position(0)
	_place_player_ping(ping_type, pos)

func _capture_screenshot() -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	var error: int = image.save_png(_screenshot_path)
	print("Screenshot saved: %s (error=%d)" % [_screenshot_path, error])
	get_tree().quit()

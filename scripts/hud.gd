class_name HUD
extends CanvasLayer
## All 2D interface: top status strip, minimap, ping toolbar, AI decision sidebar,
## optional developer panel, subtitles/voice, help and result overlays.

signal ping_mode_changed(ping_type: String)
signal start_requested
signal restart_requested
signal quit_requested
signal help_toggled(open: bool)
signal command_target_changed(target_team: int)

const FONT_PATH := "res://assets/fonts/NotoSansSC-Regular.otf"
const RTS_OVERLAY_SCRIPT := preload("res://scripts/rts_overlay.gd")
const VoiceLines = preload("res://scripts/voice_lines.gd")
## All AI voice clips play 20% faster than before via pitch_scale; team and mood
## factors still apply on top of this so timbres remain distinct.
const VOICE_SPEED_MULTIPLIER := 1.2

const C_BG := Color(0.055, 0.070, 0.095, 0.94)
const C_PANEL := Color(0.075, 0.100, 0.135, 0.93)
const C_PANEL_DEEP := Color(0.050, 0.068, 0.092, 0.97)
const C_CHIP := Color(0.095, 0.130, 0.175, 0.95)
const C_BORDER := Color(0.28, 0.40, 0.52, 0.70)
const C_LINE := Color(0.25, 0.34, 0.44, 0.55)
const C_ACCENT := Color(0.38, 0.80, 1.00)
const C_ACCENT_DARK := Color(0.12, 0.34, 0.48)
const C_GOLD := Color(0.96, 0.80, 0.44)
const C_TEXT := Color(0.90, 0.94, 0.98)
const C_DIM := Color(0.62, 0.72, 0.83)
const C_GREEN := Color(0.35, 0.95, 0.55)
const C_RED := Color(1.00, 0.36, 0.32)
const C_ALLY := Color(0.28, 0.64, 1.00)

const PING_DESCRIPTIONS := {
	"attack": "让当前可派出的部队组成进攻编队，攻向这里；后续新兵仍优先前往集结点。",
	"all_in": "让进攻编队全员压上；没有集结指令时，后续生产的部队也加入这次进攻。",
	"defend": "让 AI 在这里补一座防御塔；不会调动部队，也不会改变进攻或撤退计划。",
	"all_defend": "在这里补一座防御塔，并把所有部队调来防守；会取消当前的进攻、集结、侦察和骚扰行动。",
	"rally": "把集结点设在这里并长期保留，直到你取消；新兵优先前往这里，已出发的进攻编队不受影响。右键取消进攻指令时，撤退也会回到这里。",
	"retreat": "让当前进攻编队按波次撤到指定位置，全员到达才算完成。",
	"scout": "派狼骑斥候去这里侦察。",
	"harass": "随机派出所有飞行单位或所有侦察单位，绕开敌方主力、优先攻击敌方建筑；损失超过三分之一时自动撤往集结点。",
	"expand": "点击中立资源点附近，让 AI 新建一座总部。",
	"production": "点击己方基地附近，让 AI 补建一座缺编兵营；兵营开工后该指令自动结束。",
}

var game: Game = null
var ui_root: Control
var ui_theme: Theme
var minimap: Minimap = null

var _bound_ai: AICommander = null
var _voice_id: String = ""
var _voice_enabled: bool = true
var _voice_backend: String = "none"
var _voice_process_id: int = -1
var _utterance_id: int = 0
var _voice_probe_pending: bool = false
var _voice_probe_path: String = ""
var _voice_probe_start_ms: int = 0
var _voice_probe_timer: float = 0.0
var _voice_native_watch: bool = false
var _voice_native_watch_time: float = 0.0
var _voice_native_watch_text: String = ""
var _voice_native_watch_mood: String = "neutral"
var _voice_native_verified: bool = false
var _voice_native_failed: bool = false
var _voice_player: AudioStreamPlayer = null
var _voice_clip_cache: Dictionary = {}
var _voice_queue: Array[Dictionary] = []
var _voice_queue_playing: bool = false
var _bound_ai_connections: Array[Dictionary] = []
var personality_button: Button = null
var personality_tag_label: Label = null
var personality_overlay: Control = null
var personality_summary_label: Label = null
var personality_tabs: Dictionary = {}
var personality_tabs_row: HBoxContainer = null
var personality_sliders: Dictionary = {}
var personality_value_labels: Dictionary = {}
var personality_team: int = 0

var _pending_ping_type: String = ""
var _notice_text: String = ""
var _notice_color: Color = C_TEXT
var _notice_time_left: float = 0.0
var _subtitle_time_left: float = 0.0
var _result_shown: bool = false

var _ping_status_cache: Dictionary = {}
var _ping_chips_signature: String = "__unset__"
var _transcript_signature: String = ""
var _top_timer: float = 0.0
var _side_timer: float = 0.0
var _dev_timer: float = 0.0
var _selection_timer: float = 0.0
var _selection_entities: Array = []
var command_target_team: int = -1
var target_buttons: Dictionary = {}
var selected_map_variant: int = 0
var map_buttons: Array[Button] = []
var map_desc_label: Label = null

# Top strip
var top_bar: PanelContainer
var time_label: Label
var resource_label: Label
var army_label: Label
var power_label: Label
var wave_label: Label
var pause_button: Button
var speed_buttons: Dictionary = {}
var speed_group: ButtonGroup

# Bottom toolbar
var status_label: Label
var ping_buttons: Dictionary = {}
var target_panel: PanelContainer
var target_row: Control

# Sidebar
var sidebar_panel: PanelContainer
var sidebar_team_label: Label
var voice_button: Button
var goal_label: Label
var build_note_label: Label
var plan_label: Label
var comp_label: Label
var intel_label: Label
var ping_box: VBoxContainer
var transcript_box: VBoxContainer

# Developer panel
var dev_panel: PanelContainer
var dev_label: Label

# Subtitles
var subtitle_panel: PanelContainer
var subtitle_speaker: Label
var subtitle_text: Label

# Overlays
var help_overlay: Control
var result_overlay: Control
var start_overlay: Control
var result_title: Label
var result_reason: Label
var result_stats: Label
var result_ai_line: Label

# Selection info (read-only; never gives orders to the AI's units)
var selection_panel: PanelContainer
var selection_text: RichTextLabel
var overlay_canvas: Control = null

func _ready() -> void:
	layer = 10
	_build_theme()
	ui_root = Control.new()
	ui_root.name = "HUDRoot"
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_root.theme = ui_theme
	add_child(ui_root)
	ui_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_top_bar()
	_build_minimap_panel()
	_build_toolbar()
	_build_command_target_panel()
	_build_sidebar()
	_build_dev_panel()
	_build_subtitle()
	_build_help_overlay()
	_build_personality_overlay()
	_build_result_overlay()
	_build_start_overlay()
	_build_selection_panel()
	_build_overlay_canvas()
	_rebuild_command_target_buttons()
	_voice_id = "clips"
	_voice_backend = "clips"
	_voice_player = AudioStreamPlayer.new()
	_voice_player.name = "AIVoicePlayer"
	add_child(_voice_player)
	_voice_player.finished.connect(_on_voice_finished)
	_update_voice_button()
	_update_status_label()
	set_process(true)

func _build_theme() -> void:
	ui_theme = Theme.new()
	var loaded_font: Font = load(FONT_PATH) as Font
	if loaded_font == null:
		var system_font: SystemFont = SystemFont.new()
		system_font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC", "sans-serif"])
		system_font.allow_system_fallback = true
		loaded_font = system_font
	ui_theme.default_font = loaded_font
	ui_theme.default_font_size = 16

func _flat(bg: Color, border: Color = Color(0, 0, 0, 0), radius: int = 8, border_width: int = 1, pad_h: int = 12, pad_v: int = 8) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = float(pad_h)
	style.content_margin_right = float(pad_h)
	style.content_margin_top = float(pad_v)
	style.content_margin_bottom = float(pad_v)
	return style

func _apply_panel(panel: PanelContainer, bg: Color, border: Color, radius: int = 8, pad_h: int = 12, pad_v: int = 8) -> void:
	panel.add_theme_stylebox_override("panel", _flat(bg, border, radius, 1, pad_h, pad_v))
	panel.mouse_filter = Control.MOUSE_FILTER_STOP

func _label(text: String, font_size: int, color: Color, wrap: bool = false) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _button(text: String, minimum: Vector2, font_size: int = 13, bg: Color = Color(0.10, 0.14, 0.19, 0.97), border: Color = C_BORDER) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.custom_minimum_size = minimum
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", C_TEXT)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.add_theme_color_override("font_disabled_color", C_DIM)
	button.add_theme_stylebox_override("normal", _flat(bg, border, 7, 1, 9, 5))
	button.add_theme_stylebox_override("hover", _flat(bg.lightened(0.10), C_ACCENT, 7, 1, 9, 5))
	button.add_theme_stylebox_override("pressed", _flat(C_ACCENT_DARK, C_ACCENT, 7, 1, 9, 5))
	button.add_theme_stylebox_override("disabled", _flat(Color(0.09, 0.11, 0.14, 0.85), Color(0.23, 0.28, 0.34, 0.4), 7, 1, 9, 5))
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return button

func _full_rect(control: Control) -> void:
	control.anchor_left = 0.0
	control.anchor_top = 0.0
	control.anchor_right = 1.0
	control.anchor_bottom = 1.0
	control.offset_left = 0.0
	control.offset_top = 0.0
	control.offset_right = 0.0
	control.offset_bottom = 0.0

func _separator() -> ColorRect:
	var line: ColorRect = ColorRect.new()
	line.color = C_LINE
	line.custom_minimum_size = Vector2(0.0, 1.0)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return line

func _section_heading(text: String) -> Label:
	var heading: Label = _label(text, 13, C_ACCENT)
	heading.add_theme_color_override("font_color", C_ACCENT)
	return heading

# ---------------------------------------------------------------------------
# Top strip
# ---------------------------------------------------------------------------

func _build_top_bar() -> void:
	top_bar = PanelContainer.new()
	top_bar.name = "TopBar"
	top_bar.anchor_left = 0.0
	top_bar.anchor_top = 0.0
	top_bar.anchor_right = 1.0
	top_bar.anchor_bottom = 0.0
	top_bar.offset_left = 0.0
	top_bar.offset_top = 0.0
	top_bar.offset_right = 0.0
	top_bar.offset_bottom = 58.0
	_apply_panel(top_bar, C_PANEL_DEEP, C_BORDER, 0, 14, 8)
	ui_root.add_child(top_bar)

	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	top_bar.add_child(row)

	var title_box: VBoxContainer = VBoxContainer.new()
	title_box.custom_minimum_size = Vector2(250.0, 0.0)
	title_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_box.add_theme_constant_override("separation", 0)
	var title: Label = _label("AI 副官", 21, C_GOLD)
	var subtitle: Label = _label("你只下战略指令，不微操一兵一卒", 11, C_DIM)
	title_box.add_child(title)
	title_box.add_child(subtitle)
	row.add_child(title_box)

	time_label = _label("00:00", 15, C_DIM)
	time_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	time_label.custom_minimum_size = Vector2(52.0, 0.0)
	row.add_child(time_label)

	resource_label = _label("资源 0", 14, C_GOLD)
	resource_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	resource_label.custom_minimum_size = Vector2(142.0, 0.0)
	row.add_child(resource_label)

	army_label = _label("部队 0/%d" % GameData.UNIT_CAP, 14, C_TEXT)
	army_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	army_label.custom_minimum_size = Vector2(96.0, 0.0)
	row.add_child(army_label)

	power_label = _label("战力 0", 14, C_ALLY)
	power_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	power_label.custom_minimum_size = Vector2(90.0, 0.0)
	row.add_child(power_label)

	wave_label = _label("首波 03:00", 14, C_TEXT)
	wave_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wave_label.custom_minimum_size = Vector2(154.0, 0.0)
	row.add_child(wave_label)

	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	pause_button = _button("暂停", Vector2(62.0, 32.0), 13)
	pause_button.pressed.connect(_on_pause_pressed)
	row.add_child(pause_button)

	speed_group = ButtonGroup.new()
	speed_group.allow_unpress = false
	var speed_values: Array[float] = [1.0, 1.5, 2.0]
	var speed_labels: Array[String] = ["1×", "1.5×", "2×"]
	for i in range(speed_values.size()):
		var value: float = speed_values[i]
		var speed_button: Button = _button(speed_labels[i], Vector2(46.0, 32.0), 13)
		speed_button.toggle_mode = true
		speed_button.button_group = speed_group
		speed_button.pressed.connect(_on_speed_pressed.bind(value))
		speed_buttons[value] = speed_button
		row.add_child(speed_button)

	var new_button: Button = _button("新对局", Vector2(72.0, 32.0), 13, Color(0.15, 0.27, 0.36, 0.97), C_ACCENT)
	new_button.pressed.connect(_on_restart_pressed)
	row.add_child(new_button)

	var help_button: Button = _button("帮助", Vector2(56.0, 32.0), 13)
	help_button.pressed.connect(show_help)
	row.add_child(help_button)

# ---------------------------------------------------------------------------
# Minimap
# ---------------------------------------------------------------------------

func _build_minimap_panel() -> void:
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "MinimapPanel"
	panel.anchor_left = 0.0
	panel.anchor_top = 1.0
	panel.anchor_right = 0.0
	panel.anchor_bottom = 1.0
	panel.offset_left = 16.0
	panel.offset_top = -346.0
	panel.offset_right = 324.0
	panel.offset_bottom = -16.0
	_apply_panel(panel, C_PANEL, C_BORDER, 10, 10, 8)
	ui_root.add_child(panel)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	panel.add_child(column)
	var header: HBoxContainer = HBoxContainer.new()
	var title: Label = _label("战场小地图", 13, C_ACCENT)
	var hint: Label = _label("左键移动镜头", 11, C_DIM)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(title)
	header.add_child(hint)
	column.add_child(header)
	minimap = Minimap.new()
	minimap.custom_minimum_size = Vector2(288.0, 288.0)
	minimap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	minimap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	minimap.name = "Minimap"
	column.add_child(minimap)

# ---------------------------------------------------------------------------
# Ping toolbar
# ---------------------------------------------------------------------------

func _build_toolbar() -> void:
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "PingToolbar"
	panel.anchor_left = 0.5
	panel.anchor_top = 1.0
	panel.anchor_right = 0.5
	panel.anchor_bottom = 1.0
	panel.offset_left = -330.0
	panel.offset_top = -166.0
	panel.offset_right = 330.0
	panel.offset_bottom = -16.0
	_apply_panel(panel, C_PANEL_DEEP, C_BORDER, 10, 10, 8)
	ui_root.add_child(panel)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	status_label = _label("", 12, C_DIM, true)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.custom_minimum_size = Vector2(0.0, 20.0)
	column.add_child(status_label)

	var row: HBoxContainer = HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	column.add_child(row)
	for group in GameData.PING_GROUPS:
		var group_box: VBoxContainer = VBoxContainer.new()
		group_box.add_theme_constant_override("separation", 4)
		row.add_child(group_box)
		var group_label: Label = _label(String(group.get("label", "")), 11, C_DIM, true)
		group_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		group_box.add_child(group_label)
		for type_value in group.get("types", []):
			var ping_type: String = String(type_value)
			var ping_def: Dictionary = GameData.PINGS[ping_type]
			var ping_color: Color = Color(ping_def["color"])
			var hotkey: String = GameData.ping_hotkey_label(ping_type)
			var button: Button = _button("%s  %s" % [hotkey, String(ping_def["short"])], Vector2(104.0, 38.0), 13)
			button.toggle_mode = true
			button.tooltip_text = "%s\n%s\n快捷键：%s" % [String(ping_def["name"]), String(PING_DESCRIPTIONS.get(ping_type, "")), hotkey]
			button.add_theme_color_override("font_color", ping_color.lightened(0.18))
			button.add_theme_color_override("font_hover_color", Color.WHITE)
			button.add_theme_color_override("font_pressed_color", Color.WHITE)
			button.add_theme_stylebox_override("normal", _flat(Color(0.09, 0.12, 0.16, 0.97), ping_color.darkened(0.35), 7, 1, 9, 4))
			button.add_theme_stylebox_override("hover", _flat(ping_color.darkened(0.62), ping_color, 7, 1, 9, 4))
			button.add_theme_stylebox_override("pressed", _flat(ping_color.darkened(0.42), ping_color, 7, 2, 9, 4))
			button.toggled.connect(_on_ping_button_toggled.bind(ping_type))
			ping_buttons[ping_type] = button
			group_box.add_child(button)

# ---------------------------------------------------------------------------
# Command target selector (above the ping toolbar)
# ---------------------------------------------------------------------------

func _build_command_target_panel() -> void:
	target_panel = PanelContainer.new()
	target_panel.name = "CommandTargetPanel"
	target_panel.anchor_left = 0.5
	target_panel.anchor_top = 1.0
	target_panel.anchor_right = 0.5
	target_panel.anchor_bottom = 1.0
	target_panel.offset_left = -410.0
	target_panel.offset_top = -246.0
	target_panel.offset_right = 410.0
	target_panel.offset_bottom = -166.0
	_apply_panel(target_panel, C_PANEL, C_BORDER, 10, 10, 6)
	ui_root.add_child(target_panel)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 2)
	target_panel.add_child(column)
	var hint: Label = _label("指挥对象：选择哪个 AI 接收接下来的 Ping 指令", 11, C_DIM)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(hint)
	target_row = Control.new()
	target_row.custom_minimum_size = Vector2(412.0, 36.0)
	target_row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(target_row)

func _command_target_options() -> Array[int]:
	if game == null:
		return [-1]
	if not game.multi_ai_mode:
		return [-1, int(GameData.TEAM_ALLY)]
	return [-1, int(GameData.TEAM_ALLY), int(GameData.TEAM_ALLY_B)]

func _rebuild_command_target_buttons() -> void:
	if target_row == null:
		return
	for child in target_row.get_children():
		target_row.remove_child(child)
		child.queue_free()
	target_buttons.clear()
	var options: Array[int] = _command_target_options()
	if not options.has(command_target_team):
		command_target_team = -1
	var button_w: float = 132.0
	var gap: float = 8.0
	for i in range(options.size()):
		var team_id: int = options[i]
		var label_text: String = "所有AI" if team_id == -1 else GameData.team_name(team_id)
		var button: Button = _button(label_text, Vector2(button_w, 32.0), 13)
		button.name = "TargetAll" if team_id == -1 else "TargetTeam%d" % team_id
		button.tooltip_text = "把指令发送给所有友方 AI" if team_id == -1 else "把指令发送给%s" % GameData.team_name(team_id)
		button.pressed.connect(_on_command_target_pressed.bind(team_id))
		target_row.add_child(button)
		button.size = Vector2(button_w, 32.0)
		button.position = Vector2(float(i) * (button_w + gap), 4.0)
		target_buttons[team_id] = button
	target_row.custom_minimum_size = Vector2(maxf(0.0, float(options.size()) * (button_w + gap) - gap), 36.0)
	_update_command_target_buttons()

func _update_command_target_buttons() -> void:
	for team_key in target_buttons.keys():
		var team_id: int = int(team_key)
		var button: Button = target_buttons[team_key]
		var selected: bool = team_id == command_target_team
		var normal_bg: Color = C_ACCENT_DARK if selected else C_PANEL_DEEP
		var normal_border: Color = C_GOLD if selected else C_BORDER
		button.add_theme_stylebox_override("normal", _flat(normal_bg, normal_border, 7, 2 if selected else 1, 9, 5))
		button.add_theme_stylebox_override("hover", _flat(normal_bg.lightened(0.08), C_GOLD if selected else C_ACCENT, 7, 2 if selected else 1, 9, 5))
		button.add_theme_stylebox_override("pressed", _flat(C_ACCENT_DARK, C_GOLD, 7, 2, 9, 5))
		button.add_theme_color_override("font_color", Color.WHITE if selected else C_DIM)
		button.position.y = 0.0 if selected else 4.0

func _on_command_target_pressed(team_id: int) -> void:
	if command_target_team == team_id:
		return
	command_target_team = team_id
	_ping_chips_signature = "__unset__"
	_transcript_signature = "__unset__"
	_update_command_target_buttons()
	_refresh_side()
	_refresh_top()
	command_target_changed.emit(command_target_team)

func get_command_target_team() -> int:
	return command_target_team

func cycle_command_target(direction: int = 1) -> void:
	var options: Array[int] = _command_target_options()
	if options.is_empty():
		return
	var index: int = options.find(command_target_team)
	if index < 0:
		index = 0
	_on_command_target_pressed(options[posmod(index + direction, options.size())])
	var target_name: String = "所有AI" if command_target_team == -1 else GameData.team_name(command_target_team)
	show_notice("指挥对象：%s" % target_name, C_ACCENT, 1.5)

func _active_ai() -> AICommander:
	if game == null:
		return null
	if command_target_team >= 0:
		var selected: AICommander = game.get_ai_for_team(command_target_team)
		if selected != null:
			return selected
	return game.ai

func _command_ais() -> Array[AICommander]:
	var result: Array[AICommander] = []
	if game == null:
		return result
	if command_target_team >= 0:
		var selected: AICommander = game.get_ai_for_team(command_target_team)
		if selected != null:
			result.append(selected)
		return result
	for team_id in game.get_friendly_ai_teams():
		var commander: AICommander = game.get_ai_for_team(team_id)
		if commander != null:
			result.append(commander)
	return result

func _display_team_ids() -> Array[int]:
	var teams: Array[int] = []
	if game == null:
		return teams
	if command_target_team >= 0:
		teams.append(command_target_team)
	else:
		teams = game.get_friendly_ai_teams()
	return teams

# ---------------------------------------------------------------------------
# AI sidebar
# ---------------------------------------------------------------------------

func _build_sidebar() -> void:
	sidebar_panel = PanelContainer.new()
	sidebar_panel.name = "AISidebar"
	sidebar_panel.anchor_left = 1.0
	sidebar_panel.anchor_top = 0.0
	sidebar_panel.anchor_right = 1.0
	sidebar_panel.anchor_bottom = 1.0
	sidebar_panel.offset_left = -380.0
	sidebar_panel.offset_top = 72.0
	sidebar_panel.offset_right = -16.0
	sidebar_panel.offset_bottom = -16.0
	_apply_panel(sidebar_panel, C_PANEL, C_BORDER, 10, 14, 12)
	ui_root.add_child(sidebar_panel)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	sidebar_panel.add_child(column)

	var header: HBoxContainer = HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	var title: Label = _label("AI 指挥席", 20, C_TEXT)
	sidebar_team_label = _label("银溪城邦", 12, C_ACCENT)
	sidebar_team_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sidebar_team_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	personality_button = _button("性格", Vector2(56.0, 26.0), 12)
	personality_button.tooltip_text = "调整当前 AI 的性格参数（进攻、扩张、应急储备、出兵配比）"
	personality_button.pressed.connect(toggle_personality_panel)
	voice_button = _button("语音 开", Vector2(78.0, 26.0), 12)
	voice_button.toggle_mode = true
	voice_button.button_pressed = true
	voice_button.toggled.connect(_on_voice_toggled)
	header.add_child(title)
	header.add_child(sidebar_team_label)
	header.add_child(personality_button)
	header.add_child(voice_button)
	column.add_child(header)

	var tagline: Label = _label("你只给意图。运营、造兵、侦察、攻防与微操，我来。", 12, C_DIM, true)
	column.add_child(tagline)
	personality_tag_label = _label("", 11, C_DIM, true)
	column.add_child(personality_tag_label)

	var goal_heading: Label = _section_heading("当前目标")
	column.add_child(goal_heading)
	goal_label = _label("等待对局开始…", 19, C_GOLD, true)
	goal_label.custom_minimum_size = Vector2(0.0, 28.0)
	column.add_child(goal_label)
	build_note_label = _label("", 12, C_DIM, true)
	column.add_child(build_note_label)
	plan_label = _label("", 12, C_TEXT, true)
	column.add_child(plan_label)

	column.add_child(_separator())
	column.add_child(_section_heading("部队与敌情"))
	comp_label = _label("部队：—", 12, C_TEXT, true)
	column.add_child(comp_label)
	intel_label = _label("敌情：尚未侦察", 12, C_DIM, true)
	column.add_child(intel_label)

	column.add_child(_separator())
	column.add_child(_section_heading("玩家指令"))
	ping_box = VBoxContainer.new()
	ping_box.add_theme_constant_override("separation", 5)
	column.add_child(ping_box)

	column.add_child(_separator())
	column.add_child(_section_heading("AI 语音记录"))
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	column.add_child(scroll)
	var content: VBoxContainer = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 6)
	scroll.add_child(content)
	transcript_box = VBoxContainer.new()
	transcript_box.add_theme_constant_override("separation", 5)
	transcript_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(transcript_box)

# ---------------------------------------------------------------------------
# Developer panel
# ---------------------------------------------------------------------------

func _build_dev_panel() -> void:
	dev_panel = PanelContainer.new()
	dev_panel.name = "DeveloperPanel"
	dev_panel.anchor_left = 0.0
	dev_panel.anchor_top = 0.0
	dev_panel.anchor_right = 0.0
	dev_panel.anchor_bottom = 0.0
	dev_panel.offset_left = 16.0
	dev_panel.offset_top = 72.0
	dev_panel.offset_right = 366.0
	dev_panel.offset_bottom = 540.0
	_apply_panel(dev_panel, Color(0.035, 0.050, 0.070, 0.95), Color(0.42, 0.52, 0.64, 0.8), 10, 12, 10)
	dev_panel.visible = false
	ui_root.add_child(dev_panel)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	dev_panel.add_child(column)
	var title_row: HBoxContainer = HBoxContainer.new()
	var title: Label = _label("开发者面板", 15, C_GOLD)
	var hint: Label = _label("F1 关闭", 11, C_DIM)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title_row.add_child(title)
	title_row.add_child(hint)
	column.add_child(title_row)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	column.add_child(scroll)
	dev_label = _label("", 12, C_TEXT, true)
	dev_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dev_label.add_theme_color_override("font_color", Color(0.80, 0.87, 0.94))
	scroll.add_child(dev_label)

# ---------------------------------------------------------------------------
# Subtitles
# ---------------------------------------------------------------------------

func _build_subtitle() -> void:
	subtitle_panel = PanelContainer.new()
	subtitle_panel.name = "Subtitle"
	subtitle_panel.anchor_left = 0.5
	subtitle_panel.anchor_top = 0.0
	subtitle_panel.anchor_right = 0.5
	subtitle_panel.anchor_bottom = 0.0
	subtitle_panel.offset_left = -420.0
	subtitle_panel.offset_top = 72.0
	subtitle_panel.offset_right = 420.0
	subtitle_panel.offset_bottom = 142.0
	_apply_panel(subtitle_panel, Color(0.035, 0.050, 0.070, 0.94), C_ACCENT, 9, 14, 10)
	subtitle_panel.visible = false
	ui_root.add_child(subtitle_panel)
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	subtitle_panel.add_child(row)
	subtitle_speaker = _label("AI 副官", 13, C_ACCENT)
	subtitle_speaker.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(subtitle_speaker)
	subtitle_text = _label("", 16, C_TEXT, true)
	subtitle_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(subtitle_text)

# ---------------------------------------------------------------------------
# Help overlay
# ---------------------------------------------------------------------------

func _build_help_overlay() -> void:
	help_overlay = Control.new()
	help_overlay.name = "HelpOverlay"
	help_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	help_overlay.visible = false
	ui_root.add_child(help_overlay)
	_full_rect(help_overlay)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	help_overlay.add_child(dim)
	_full_rect(dim)
	var center: CenterContainer = CenterContainer.new()
	help_overlay.add_child(center)
	_full_rect(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(1000.0, 0.0)
	_apply_panel(panel, Color(0.055, 0.075, 0.100, 0.98), C_ACCENT, 12, 28, 24)
	center.add_child(panel)
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	panel.add_child(column)
	var title: Label = _label("如何指挥你的 AI 盟友", 28, C_GOLD)
	column.add_child(title)
	var body: RichTextLabel = RichTextLabel.new()
	body.bbcode_enabled = true
	body.fit_content = true
	body.scroll_active = false
	body.custom_minimum_size = Vector2(940.0, 0.0)
	body.add_theme_font_size_override("normal_font_size", 14)
	body.add_theme_font_size_override("bold_font_size", 14)
	body.add_theme_color_override("default_color", C_TEXT)
	body.text = "[color=#9fb3c8]你没有自己的部队，也不能直接微操。你是战略指挥官：AI 副官自己运营经济、造兵、侦察、攻防、回防和换家。[/color]\n\n[color=#f2cc70][font_size=17]下达指令[/font_size][/color]\n[color=#62ccff]1 / Q / 2 / W / 3 / E / 4 / R / F[/color] 选择指令，然后[color=#62ccff]左键点击地图[/color]落点；[color=#62ccff]右键[/color]取消；也能点击左下角小地图落点。指令面板上方或按 Tab / Shift+Tab 可切换指挥对象（所有AI / 单个盟友）；小地图可左键/中键拖动平移、右键跳转镜头。\n[color=#ffd27a]进攻[/color] 当前可用部队编成进攻编队　[color=#ff9a6a]全员[/color] 编队压上并持续增援　[color=#7fd6ff]防守[/color] 补防御塔，不调动部队　[color=#34a0e8]全防[/color] 补防御塔并调动所有部队回防\n[color=#c78cff]扩张[/color] 点资源点附近新建总部　[color=#f29ec7]产能[/color] 补建缺少的兵营，兵营开工后自动结束　[color=#94f285]侦察[/color] 派斥候去这里　[color=#ff7fa8]骚扰[/color] 随机派全部飞行或侦察单位绕后拆建筑，损失超三分之一自动撤往集结点\n[color=#ffe36a]集结[/color] 长期集结新兵，直到右键取消；右键取消进攻指令时，部队自动撤退到集结点\n\n[color=#f2cc70][font_size=17]编队与规则[/font_size][/color]\n进攻按[color=#62ccff]编队波次[/color]执行：进攻会调用当前可派出的部队，后续新兵优先前往集结点，数量达到 4 个后会增援进攻。取消进攻指令后，部队会撤往当前集结点。进攻途中如果队形分散，AI 会自动设置临时集结点。\n[color=#62ccff]集结指令会一直保留[/color]，直到你右键取消；新兵优先前往集结点，已经出发的进攻编队不受影响；但如果基地正在遭到攻击，部队会优先回防。\n[color=#62ccff]射程与范围[/color] 选中远程单位会显示攻击范围虚线，选中总部会显示资源汲取范围，选中扩张指令时鼠标处会显示新总部的预期汲取范围；选中防守、全防或产能指令时会显示己方总部的建造范围。
[color=#62ccff]经济与自动指令[/color] AI 自动训练农民派驻矿脉（每条 1 人、吸收 +25%，主基地 5 条矿脉）。自动侦察/进攻/扩张会先显示 Ping，3 秒后执行；取消该 Ping 即取消行动。\n[color=#f2cc70]AI 不一定会听[/color]\n它会评估可行性与战况，在右侧「玩家指令」里给出接受或拒绝的理由。进攻指令只在没有可用部队或无法抵达时拒绝；防守指令只在目标不在总部建造范围内、附近已有防御塔或没有合适建造位置时拒绝。AI 也会自主决定：主动进攻、依托防御塔防守、回防基地、主力换家、残血撤退、占领特殊点。\n\n[color=#f2cc70][font_size=17]镜头与其他[/font_size][/color]\n[color=#62ccff]地图[/color] 开始菜单三选一（Concord LE / Celestial Bastion / Big Game Hunter）：56×56，基地与出生高地固定，矿脉、障碍、中立生物和特殊点每局随机；人口上限 100。\n[color=#62ccff]方向键 / 鼠标贴屏幕边缘[/color] 平移镜头　[color=#62ccff]滚轮[/color] 缩放　[color=#62ccff]H[/color] 回到己方基地　[color=#62ccff]C[/color] 跳到集结点　[color=#62ccff]Z[/color] 跳到最近遇袭的盟友基地
[color=#62ccff]小地图[/color] 左键或按住中键拖动平移镜头，右键跳转镜头（不会取消已选指令）\n[color=#62ccff]左键点选 / 拖框[/color] 选择任意阵营的单位、建筑、资源点和特殊中立点查看信息（只读，不影响 AI）　[color=#62ccff]Shift[/color] 加选\n[color=#62ccff]空格[/color] 暂停　[color=#62ccff]Tab / Shift+Tab[/color] 切换指挥对象　[color=#62ccff]X[/color] 取消最近一条已接受指令　[color=#62ccff]左右方括号键[/color] 调节游戏速度　[color=#62ccff]V[/color] 开关 AI 语音　[color=#62ccff]F1[/color] 开发者面板　右上角也可切换 1 / 1.5 / 2 倍速\n[color=#ffd27a]性格[/color] 右上角「性格」按钮可实时调整盟友 AI 的进攻意愿、扩张意愿、应急资源和出兵配比（敌方不可调整）\n\n[color=#9fb3c8]胜利：摧毁敌方全部总部。失败：己方（含盟友）全部总部被毁。\n2 名 AI 盟友协同作战，对抗 2 名敌方 AI 指挥官。[/color]"
	column.add_child(body)
	var button_row: HBoxContainer = HBoxContainer.new()
	button_row.alignment = BoxContainer.ALIGNMENT_END
	var close_button: Button = _button("开始指挥", Vector2(140.0, 40.0), 15, C_ACCENT_DARK, C_ACCENT)
	close_button.pressed.connect(close_help)
	button_row.add_child(close_button)
	column.add_child(button_row)

# ---------------------------------------------------------------------------
# Result overlay
# ---------------------------------------------------------------------------

func _build_result_overlay() -> void:
	result_overlay = Control.new()
	result_overlay.name = "ResultOverlay"
	result_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	result_overlay.visible = false
	ui_root.add_child(result_overlay)
	_full_rect(result_overlay)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.01, 0.02, 0.03, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	result_overlay.add_child(dim)
	_full_rect(dim)
	var center: CenterContainer = CenterContainer.new()
	result_overlay.add_child(center)
	_full_rect(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(700.0, 0.0)
	_apply_panel(panel, Color(0.055, 0.075, 0.100, 0.98), C_BORDER, 12, 30, 26)
	center.add_child(panel)
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)
	result_title = _label("胜利", 52, C_GOLD)
	result_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(result_title)
	result_reason = _label("", 18, C_TEXT, true)
	result_reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(result_reason)
	result_stats = _label("", 14, C_DIM, true)
	result_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(result_stats)
	result_ai_line = _label("", 15, C_ACCENT, true)
	result_ai_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(result_ai_line)
	var button_row: HBoxContainer = HBoxContainer.new()
	button_row.alignment = BoxContainer.ALIGNMENT_CENTER
	button_row.add_theme_constant_override("separation", 14)
	var again_button: Button = _button("再战一局", Vector2(150.0, 42.0), 15, C_ACCENT_DARK, C_ACCENT)
	again_button.pressed.connect(_on_result_restart_pressed)
	var quit_button: Button = _button("退出演示", Vector2(130.0, 42.0), 15)
	quit_button.pressed.connect(_on_result_quit_pressed)
	button_row.add_child(again_button)
	button_row.add_child(quit_button)
	column.add_child(button_row)

# ---------------------------------------------------------------------------
# Start overlay
# ---------------------------------------------------------------------------

func _build_start_overlay() -> void:
	start_overlay = Control.new()
	start_overlay.name = "StartOverlay"
	start_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	start_overlay.visible = true
	ui_root.add_child(start_overlay)
	_full_rect(start_overlay)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.012, 0.020, 0.032, 0.94)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	start_overlay.add_child(dim)
	_full_rect(dim)
	var center: CenterContainer = CenterContainer.new()
	start_overlay.add_child(center)
	_full_rect(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(880.0, 0.0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_panel(panel, Color(0.045, 0.062, 0.086, 0.985), C_ACCENT, 14, 36, 30)
	center.add_child(panel)
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	panel.add_child(column)

	var version_text: String = str(ProjectSettings.get_setting("application/config/version", "v0.1"))
	var overline: Label = _label("%s  ·  2.5D RTS  ·  2 盟友 vs 2 敌方 AI 指挥官" % version_text, 13, C_ACCENT)
	column.add_child(overline)
	var title: Label = _label("AI 副官", 58, C_GOLD)
	column.add_child(title)
	var subtitle: Label = _label("你只给意图，运营、造兵与微操交给 AI", 20, C_TEXT)
	column.add_child(subtitle)

	var intro: RichTextLabel = RichTextLabel.new()
	intro.bbcode_enabled = true
	intro.fit_content = true
	intro.scroll_active = false
	intro.mouse_filter = Control.MOUSE_FILTER_IGNORE
	intro.add_theme_font_size_override("normal_font_size", 15)
	intro.add_theme_color_override("default_color", C_TEXT)
	intro.text = "[color=#9fb3c8]你没有自己的基地和部队，也不能直接微操。[/color]\n[color=#dce7f2]你是战略指挥官：用 9 种战略指令改变 AI 盟友的计划。它会自行运营、造兵、侦察、攻防、回防和换家，并在右侧告诉你为什么听、为什么拒绝。[/color]\n[color=#f2cc70]2 名 AI 盟友 vs 2 名敌方 AI 指挥官 · 在指令面板上方选择指挥对象 · 摧毁敌方全部总部获胜。[/color]"
	column.add_child(intro)

	var map_title: Label = _label("选择地图（宏观布局固定，矿脉、障碍、中立生物与特殊点每局随机） · 人口上限 100", 13, C_GOLD)
	column.add_child(map_title)
	var map_row: HBoxContainer = HBoxContainer.new()
	map_row.alignment = BoxContainer.ALIGNMENT_CENTER
	map_row.add_theme_constant_override("separation", 8)
	for i in range(MapData.MAP_COUNT):
		var map_button: Button = _button(MapData.MAP_NAMES[i], Vector2(252.0, 38.0), 14)
		map_button.toggle_mode = true
		map_button.button_pressed = i == selected_map_variant
		map_button.pressed.connect(_on_map_button_pressed.bind(i))
		map_buttons.append(map_button)
		map_row.add_child(map_button)
	column.add_child(map_row)
	map_desc_label = _label(MapData.MAP_DESCRIPTIONS[selected_map_variant], 12, C_DIM, true)
	map_desc_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(map_desc_label)

	var grid: GridContainer = GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	column.add_child(grid)
	var cards: Array[Array] = [
		["9 种战略指令", "在指令栏上方选择指挥对象（所有AI / 单个盟友）。\n1 进攻 · Q 全员 · 2 防守 · W 全防 · 3 扩张 · E 产能 · 4 侦察 · R 骚扰 · F 集结\n按对应键选择指令，左键地图落点，右键取消；指令会显示接受或拒绝理由。"],
		["编队波次", "进攻按已编队部队执行；右键取消进攻指令时部队自动撤往集结点。集结指令会保留到取消，新兵优先前往集结点，已出发的编队不受影响。"],
		["AI 自主运营", "经济、造兵、侦察、攻防、回防、换家与特殊点全部自行决策，人类不能直接微操。右上角「性格」可调整盟友 AI 的进攻、扩张、应急资源与出兵配比。"],
		["读图与选中", "左键点选或拖框查看任意阵营的单位、建筑、资源点和特殊点；选中时显示射程/汲取范围虚线，不影响 AI。方向键、屏幕边缘、滚轮可移动镜头。"],
	]
	for card_data in cards:
		var card: PanelContainer = PanelContainer.new()
		card.custom_minimum_size = Vector2(388.0, 0.0)
		_apply_panel(card, C_CHIP, C_LINE, 9, 16, 11)
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var card_column: VBoxContainer = VBoxContainer.new()
		card_column.add_theme_constant_override("separation", 3)
		card.add_child(card_column)
		var card_title: Label = _label(String(card_data[0]), 14, C_GOLD)
		card_column.add_child(card_title)
		var card_body: Label = _label(String(card_data[1]), 12, C_DIM, true)
		card_column.add_child(card_body)
		grid.add_child(card)
	column.add_child(_separator())

	var button_row: HBoxContainer = HBoxContainer.new()
	button_row.alignment = BoxContainer.ALIGNMENT_CENTER
	button_row.add_theme_constant_override("separation", 14)
	var start_button: Button = _button("开 始 指 挥", Vector2(220.0, 50.0), 19, C_ACCENT_DARK, C_ACCENT)
	start_button.pressed.connect(_on_start_pressed)
	var help_button: Button = _button("查看操作说明", Vector2(170.0, 50.0), 15)
	help_button.pressed.connect(show_help)
	button_row.add_child(start_button)
	button_row.add_child(help_button)
	column.add_child(button_row)
	var footer: Label = _label("按 Enter 或 空格 开始 · 你的点击只会成为战略指令，不会直接操纵 AI 的部队", 12, C_DIM)
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(footer)

# ---------------------------------------------------------------------------
# Selection panel and screen-space overlay
# ---------------------------------------------------------------------------

func _build_selection_panel() -> void:
	selection_panel = PanelContainer.new()
	selection_panel.name = "SelectionPanel"
	selection_panel.anchor_left = 0.5
	selection_panel.anchor_top = 1.0
	selection_panel.anchor_right = 0.5
	selection_panel.anchor_bottom = 1.0
	selection_panel.offset_left = -340.0
	selection_panel.offset_top = -356.0
	selection_panel.offset_right = 340.0
	selection_panel.offset_bottom = -232.0
	_apply_panel(selection_panel, C_PANEL_DEEP, C_ACCENT, 10, 14, 10)
	selection_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	selection_panel.visible = false
	ui_root.add_child(selection_panel)
	selection_text = RichTextLabel.new()
	selection_text.bbcode_enabled = true
	selection_text.fit_content = false
	selection_text.scroll_active = false
	selection_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	selection_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selection_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	selection_text.add_theme_font_size_override("normal_font_size", 13)
	selection_text.add_theme_font_size_override("bold_font_size", 13)
	selection_text.add_theme_color_override("default_color", C_TEXT)
	selection_panel.add_child(selection_text)

func _build_overlay_canvas() -> void:
	overlay_canvas = RTS_OVERLAY_SCRIPT.new()
	overlay_canvas.name = "RTSOverlay"
	ui_root.add_child(overlay_canvas)

func set_ping_cursor(ping_type: String, color: Color) -> void:
	if overlay_canvas != null:
		overlay_canvas.call("set_ping_cursor", ping_type, color)

func clear_ping_cursor() -> void:
	if overlay_canvas != null:
		overlay_canvas.call("clear_ping_cursor")

func set_selection_box(active: bool, start: Vector2, end: Vector2) -> void:
	if overlay_canvas != null:
		overlay_canvas.call("set_selection_box", active, start, end)

func set_range_rings(rings: Array) -> void:
	if overlay_canvas != null:
		overlay_canvas.call("set_range_rings", rings)

func set_selection(entities: Array) -> void:
	var valid: Array = []
	for entry in entities:
		if is_instance_valid(entry) and bool(entry.get("alive")):
			if game != null and not game.is_entity_visible(entry):
				continue
			valid.append(entry)
	_selection_entities = valid
	if selection_panel == null:
		return
	selection_panel.visible = not valid.is_empty()
	if valid.is_empty():
		selection_text.text = ""
		return
	selection_text.text = _selection_bbcode(valid)

func clear_selection() -> void:
	set_selection([])

func get_selection_entities() -> Array:
	return _selection_entities.duplicate()

func _refresh_selection() -> void:
	if _selection_entities.is_empty():
		return
	var valid: Array = []
	for entry in _selection_entities:
		if is_instance_valid(entry) and bool(entry.get("alive")):
			if game != null and not game.is_entity_visible(entry):
				continue
			valid.append(entry)
	if valid.size() != _selection_entities.size():
		set_selection(valid)
	elif selection_panel.visible:
		selection_text.text = _selection_bbcode(valid)

func _selection_bbcode(entities: Array) -> String:
	if entities.size() == 1:
		var single: Object = entities[0]
		if single is Unit:
			return _unit_bbcode(single as Unit)
		if single is Building:
			return _building_bbcode(single as Building)
		if single is ResourceNode:
			return _resource_bbcode(single as ResourceNode)
		if single is SpecialPoint:
			return _special_bbcode(single as SpecialPoint)
		return ""
	var unit_counts: Dictionary = {}
	var building_counts: Dictionary = {}
	var resource_count: int = 0
	var special_counts: Dictionary = {}
	var total_hp: float = 0.0
	var total_max_hp: float = 0.0
	var has_hp: bool = false
	for entry in entities:
		if entry is Unit:
			var unit: Unit = entry as Unit
			unit_counts[unit.entity_label] = int(unit_counts.get(unit.entity_label, 0)) + 1
			total_hp += unit.hp
			total_max_hp += unit.max_hp
			has_hp = true
		elif entry is Building:
			var building: Building = entry as Building
			var key: String = building.entity_label
			if building.building_kind == "hq" and building.upgrade_level > 0:
				key += " Lv.%d" % building.upgrade_level
			building_counts[key] = int(building_counts.get(key, 0)) + 1
			total_hp += building.hp
			total_max_hp += building.max_hp
			has_hp = true
		elif entry is ResourceNode:
			resource_count += 1
		elif entry is SpecialPoint:
			var point: SpecialPoint = entry as SpecialPoint
			var sp_name: String = String(GameData.SPECIAL_NAMES.get(point.point_type, "特殊点"))
			special_counts[sp_name] = int(special_counts.get(sp_name, 0)) + 1
	var lines: PackedStringArray = PackedStringArray()
	var header: String = "[font_size=15][b]已选中 %d 个目标[/b][/font_size]" % entities.size()
	if has_hp:
		header += "  [color=#9fb3c8]生命 %d/%d[/color]" % [int(total_hp), int(total_max_hp)]
	lines.append(header)
	if not unit_counts.is_empty():
		var unit_parts: PackedStringArray = PackedStringArray()
		for key in unit_counts.keys():
			unit_parts.append("%s ×%d" % [String(key), int(unit_counts[key])])
		lines.append("[color=#62ccff]部队[/color] " + "  ".join(unit_parts))
	if not building_counts.is_empty():
		var building_parts: PackedStringArray = PackedStringArray()
		for key in building_counts.keys():
			building_parts.append("%s ×%d" % [String(key), int(building_counts[key])])
		lines.append("[color=#62ccff]建筑[/color] " + "  ".join(building_parts))
	if resource_count > 0:
		lines.append("[color=#e8c97a]资源点[/color] 晶矿 ×%d" % resource_count)
	if not special_counts.is_empty():
		var special_parts: PackedStringArray = PackedStringArray()
		for key in special_counts.keys():
			special_parts.append("%s ×%d" % [String(key), int(special_counts[key])])
		lines.append("[color=#c9a7ff]特殊点[/color] " + "  ".join(special_parts))
	return "\n".join(lines)

func _resource_bbcode(node: ResourceNode) -> String:
	var owner_text: String = "未占领"
	if node.team >= 0:
		owner_text = GameData.team_name(node.team)
	var status_text: String = "未被接收入总部"
	if game != null:
		for b in game.buildings:
			if not b.alive or b.building_kind != "hq" or b.constructing or b.team != node.team:
				continue
			var d: float = Vector2(b.global_position.x - node.global_position.x, b.global_position.z - node.global_position.z).length()
			if d <= GameData.HQ_ABSORB_RADIUS:
				status_text = "已接入 %s 总部（收入 ×%.2f）" % [GameData.team_name(b.team), b.income_multiplier()]
				break
	var head: String = "[font_size=15][b]晶矿资源点[/b][/font_size]  [color=#9fb3c8]%s[/color]" % owner_text
	var stats_line: String = "[color=#9fb3c8]基础产出[/color] %.2f/秒   [color=#9fb3c8]总部吸取半径[/color] %.0f" % [node.base_income, GameData.HQ_ABSORB_RADIUS]
	var worker_text: String = "空置（派驻工人后吸收效率 +%d%%）" % int(round(GameData.RESOURCE_WORKER_BONUS * 100.0)) if not node.has_assigned_worker() else "已派驻 1 名工人（吸收效率 +%d%%）" % int(round(GameData.RESOURCE_WORKER_BONUS * 100.0))
	var income_text: String = "[color=#e8c97a]当前产出[/color] %.2f/秒（含派驻加成）" % node.get_effective_income()
	var state_line: String = "[color=#9fb3c8]状态[/color] " + status_text
	var worker_line: String = "[color=#9fb3c8]派驻工人[/color] " + worker_text
	return head + "\n" + stats_line + "\n" + income_text + "\n" + worker_line + "\n" + state_line

func _special_bbcode(point: SpecialPoint) -> String:
	var sp_name: String = String(GameData.SPECIAL_NAMES.get(point.point_type, "特殊点"))
	var owner_text: String = "无主"
	if point.owner_team >= 0:
		owner_text = GameData.team_name(point.owner_team)
	var state_parts: PackedStringArray = PackedStringArray()
	state_parts.append("归属 " + owner_text)
	if point.contested:
		state_parts.append("争夺中")
	elif point.capture_progress > 0.0:
		state_parts.append("占领进度 %d%%" % int(round(point.capture_progress / GameData.SPECIAL_CAPTURE_TIME * 100.0)))
	elif point.owner_team < 0:
		state_parts.append("可占领")
	var effect_text: String = "持续治疗效果：每秒恢复 2% 最大生命" if point.point_type == GameData.SPECIAL_HEAL else "防御增伤：范围内友军伤害 +15%"
	var head: String = "[font_size=15][b]%s[/b][/font_size]  [color=#9fb3c8]特殊中立点[/color]" % sp_name
	var stats_line: String = "[color=#9fb3c8]占领范围[/color] %.0f   [color=#9fb3c8]占领耗时[/color] %.0f 秒   [color=#9fb3c8]效果半径[/color] %.0f" % [GameData.SPECIAL_RADIUS, GameData.SPECIAL_CAPTURE_TIME, GameData.SPECIAL_EFFECT_RADIUS]
	var state_line: String = "[color=#9fb3c8]状态[/color] " + " · ".join(state_parts)
	return head + "\n" + stats_line + "\n" + state_line + "\n[color=#9fb3c8]" + effect_text + "[/color]"

func _unit_bbcode(unit: Unit) -> String:
	var role: String = String(unit.stats.get("role", ""))
	var head: String = "[font_size=15][b]%s[/b][/font_size]  [color=#9fb3c8]%s · %s[/color]" % [unit.entity_label, GameData.team_name(unit.team), role]
	if unit.is_worker():
		var worker_stats: String = "[color=#9fb3c8]生命[/color] %d/%d   [color=#9fb3c8]移速[/color] %.1f   [color=#9fb3c8]视野[/color] %.0f" % [int(unit.hp), int(unit.max_hp), unit.speed, unit.vision + GameData.UNIT_VISION_BONUS]
		var post_text: String = "待命中"
		if unit.assigned_node != null and is_instance_valid(unit.assigned_node) and unit.assigned_node.has_assigned_worker():
			post_text = "已派驻矿脉（该矿脉吸收效率 +%d%%）" % int(round(GameData.RESOURCE_WORKER_BONUS * 100.0))
		var worker_state: String = "[color=#9fb3c8]状态[/color] %s · 经济单位，不计入军队与编队" % post_text
		return head + "\n" + worker_stats + "\n" + worker_state
	var stats_line: String = "[color=#9fb3c8]生命[/color] %d/%d   [color=#9fb3c8]攻击[/color] %.0f / %.1fs   [color=#9fb3c8]射程[/color] %.1f   [color=#9fb3c8]移速[/color] %.1f   [color=#9fb3c8]视野[/color] %.0f" % [int(unit.hp), int(unit.max_hp), unit.atk_damage, unit.atk_interval, unit.atk_range, unit.speed, unit.vision + GameData.UNIT_VISION_BONUS]
	var state_parts: PackedStringArray = PackedStringArray()
	state_parts.append("状态：" + _unit_mode_label(unit.order_mode))
	state_parts.append("可对空" if unit.can_attack_air else "不可对空")
	if unit.flying:
		state_parts.append("空中单位")
	var unit_ai: AICommander = game.get_ai_for_team(unit.team) if game != null else null
	if unit_ai != null and GameData.is_allied_team(unit.team):
		if unit_ai.squad_ids.has(unit.get_instance_id()):
			state_parts.append("进攻编队")
		elif unit_ai.squad_state != "idle":
			state_parts.append("预备队")
	var state_line: String = "[color=#9fb3c8]" + " · ".join(state_parts) + "[/color]"
	var support_line: String = ""
	if unit.stats.has("heal"):
		support_line = "\n[color=#e8b4ff]自动治疗[/color] %.0f / 次（范围 %.1f）   [color=#e8b4ff]自动减益[/color] %.0f%%（范围 %.1f）" % [float(unit.stats.get("heal", 0.0)), float(unit.stats.get("heal_range", 0.0)), float(unit.stats.get("debuff", 0.0)) * 100.0, float(unit.stats.get("debuff_range", 0.0))]
	var result: String = head + "\n" + stats_line + "\n" + state_line
	if support_line != "":
		result += support_line
	return result

func _building_bbcode(building: Building) -> String:
	var kind_text: String = String({"hq": "总部", "barracks": "兵营", "tower": "防御塔"}.get(building.building_kind, building.building_kind))
	var head: String = "[font_size=15][b]%s[/b][/font_size]  [color=#9fb3c8]%s · %s[/color]" % [building.entity_label, GameData.team_name(building.team), kind_text]
	var stats_line: String = "[color=#9fb3c8]生命[/color] %d/%d   [color=#9fb3c8]视野[/color] %.0f" % [int(building.hp), int(building.max_hp), building.vision]
	if building.atk_damage > 0.0:
		stats_line += "   [color=#9fb3c8]攻击[/color] %.0f / %.1fs   [color=#9fb3c8]射程[/color] %.1f" % [building.atk_damage, building.atk_interval, building.atk_range]
	var state_parts: PackedStringArray = PackedStringArray()
	if building.constructing:
		state_parts.append("建造中 %d%%" % int(building.build_progress * 100.0))
	elif building.upgrading:
		state_parts.append("升级中")
	elif building.building_kind == "barracks" or building.building_kind == "hq":
		if building.queue_units.is_empty():
			state_parts.append("生产空闲" if building.building_kind == "barracks" else "工人训练空闲")
		else:
			var queue_parts: PackedStringArray = PackedStringArray()
			for queued in building.queue_units:
				queue_parts.append(GameData.unit_label(String(queued)))
			state_parts.append("%s %d（%s）" % ["生产队列" if building.building_kind == "barracks" else "工人队列", building.queue_units.size(), " → ".join(queue_parts)])
			if building.train_total > 0.0:
				state_parts.append("训练进度 %d%%" % int(clampf(building.train_progress / building.train_total, 0.0, 1.0) * 100.0))
	else:
		state_parts.append("运转中")
	if building.building_kind == "hq":
		state_parts.append("等级 Lv.%d" % building.upgrade_level)
	var state_line: String = "[color=#9fb3c8]" + " · ".join(state_parts) + "[/color]"
	return head + "\n" + stats_line + "\n" + state_line

func _unit_mode_label(mode: String) -> String:
	match mode:
		"idle":
			return "待命"
		"move":
			return "移动"
		"attack_move":
			return "攻击移动"
		"scout":
			return "侦察"
		"retreat":
			return "撤退"
		"hold":
			return "驻守"
		"attack_target":
			return "交战"
	return mode

# ---------------------------------------------------------------------------
# Binding and lifecycle
# ---------------------------------------------------------------------------

func bind_game(p_game: Game) -> void:
	for connection in _bound_ai_connections:
		var ai: AICommander = connection["ai"]
		var callback: Callable = connection["callable"]
		if is_instance_valid(ai) and ai.ai_event.is_connected(callback):
			ai.ai_event.disconnect(callback)
	_bound_ai_connections.clear()
	game = p_game
	_bound_ai = null
	command_target_team = -1
	if game != null and game.ai != null:
		_bound_ai = game.ai
		for team_id in game.get_friendly_ai_teams():
			var commander: AICommander = game.get_ai_for_team(team_id)
			if commander == null:
				continue
			var bound_callback: Callable = _on_ai_event.bind(team_id)
			commander.ai_event.connect(bound_callback)
			_bound_ai_connections.append({"ai": commander, "callable": bound_callback})
	_rebuild_command_target_buttons()
	_update_voice_button()
	if minimap != null:
		minimap.bind_game(game)
	_ping_status_cache.clear()
	_ping_chips_signature = "__unset__"
	_transcript_signature = "__unset__"
	_result_shown = false
	result_overlay.visible = false
	help_overlay.visible = false
	personality_overlay.visible = false
	start_overlay.visible = false
	clear_selection()
	_selection_timer = 0.25
	_notice_text = ""
	_notice_time_left = 0.0
	_subtitle_time_left = 0.0
	subtitle_panel.visible = false
	_set_pending_internal("", false)
	_stop_voice()
	_refresh_top()
	_refresh_side()
	call_deferred("_intro_dialogue")

func _intro_dialogue() -> void:
	if game == null or game.game_over:
		return
	if subtitle_speaker != null:
		subtitle_speaker.text = "AI 副官"
	var intro_ui: String = "AI 副官已就位。你只给意图，运营、造兵和微操交给我。"
	show_subtitle(intro_ui, "confident")
	_speak(VoiceLines.speech_for(intro_ui), "confident", 0)

func _process(delta: float) -> void:
	if _voice_probe_pending:
		_update_voice_probe(delta)
	if _voice_native_watch:
		_update_voice_watch(delta)
	if game == null:
		return
	_top_timer -= delta
	if _top_timer <= 0.0:
		_top_timer = 0.1
		_refresh_top()
	_side_timer -= delta
	if _side_timer <= 0.0:
		_side_timer = 0.2
		_refresh_side()
	if dev_panel.visible:
		_dev_timer -= delta
		if _dev_timer <= 0.0:
			_dev_timer = 0.25
			_refresh_dev()
	_notice_time_left = maxf(0.0, _notice_time_left - delta)
	if _notice_time_left <= 0.0 and _notice_text != "":
		_notice_text = ""
		_update_status_label()
	_selection_timer -= delta
	if _selection_timer <= 0.0:
		_selection_timer = 0.25
		if selection_panel.visible:
			_refresh_selection()
	if _subtitle_time_left > 0.0:
		_subtitle_time_left -= delta
		if _subtitle_time_left <= 0.0:
			subtitle_panel.visible = false

func _refresh_top() -> void:
	if game == null:
		return
	time_label.text = GameData.format_time(game.sim_time)
	var teams: Array[int] = _display_team_ids()
	var resources: float = 0.0
	var income: float = 0.0
	var unit_count: int = 0
	var power: float = 0.0
	for team_id in teams:
		resources += float(game.team_resources.get(team_id, 0.0))
		income += game.get_income_rate(team_id)
		unit_count += game.get_team_unit_count(team_id)
		power += game.get_team_power(team_id)
	resource_label.text = "资源 %d  +%.0f/秒" % [int(resources), income]
	army_label.text = "部队 %d/%d" % [unit_count, GameData.UNIT_CAP * maxi(1, teams.size())]
	power_label.text = "战力 %d" % int(power)
	if game.game_over:
		wave_label.text = "对局结束"
	elif game.multi_ai_mode:
		wave_label.text = "2 盟友 vs 2 敌方指挥官"
	else:
		var next_in: float = maxf(0.0, game.next_wave_time - game.sim_time)
		if game.wave_number <= 0:
			wave_label.text = "首波 %s" % GameData.format_time(next_in)
		else:
			wave_label.text = "第%d波 · 下一波 %s" % [game.wave_number, GameData.format_time(next_in)]
	pause_button.text = "继续" if game.paused else "暂停"
	for key in speed_buttons.keys():
		var speed_value: float = float(key)
		var speed_button: Button = speed_buttons[key]
		speed_button.set_pressed_no_signal(is_equal_approx(speed_value, game.speed))
	if game.game_over and not _result_shown:
		_show_result()

func _refresh_side() -> void:
	if game == null or game.ai == null:
		return
	var ai: AICommander = _active_ai()
	if ai == null:
		return
	if sidebar_team_label != null:
		sidebar_team_label.text = "所有AI" if game.multi_ai_mode and command_target_team == -1 else GameData.team_name(ai.team)
	var goal_text: String = ai.get_active_goal_label()
	if goal_text == "":
		goal_text = "正在判断局势…"
	goal_label.text = goal_text
	build_note_label.text = "建设：" + ai.get_build_note()
	plan_label.text = "计划兵力 %d · 生产周期 %d/6 · 工人 %d/%d · 储备 %d" % [ai.planned_army, ai.production_cycle, game.count_team_workers_and_queued(ai.team), game.get_team_resource_nodes(ai.team).size(), int(ai.reserve_for_build)]
	if personality_tag_label != null:
		var char_power = ai.get_personality()
		personality_tag_label.text = "性格 %s · 攻 %d 扩 %d 储 %d" % [
			ai.get_personality_title(),
			int(round(float(char_power.get("aggression", 0.0)))),
			int(round(float(char_power.get("expansion", 0.0)))),
			int(round(float(char_power.get("emergency_reserve", 0.0)))),
		]
	comp_label.text = "部队：" + _composition_text(_display_team_ids())
	if ai.enemy_power_known:
		intel_label.text = "敌情：已侦察 · 估算战力 %s · 单位 %d / 建筑 %d" % [
			_format_power(ai.enemy_power_estimate),
			ai.known_enemy_unit_count,
			ai.known_enemy_building_count,
		]
	else:
		intel_label.text = "敌情：尚未侦察 · 只知敌方基地方位"
	_update_ping_chips(ai)
	_update_transcript(ai)

func _composition_text(team_ids: Array[int] = []) -> String:
	var counts: Dictionary = {}
	for unit_type in GameData.UNIT_ORDER:
		counts[unit_type] = 0
	for unit in game.units:
		if not is_instance_valid(unit) or not unit.alive or unit.is_creep or not team_ids.has(unit.team):
			continue
		if counts.has(unit.unit_type):
			counts[unit.unit_type] = int(counts[unit.unit_type]) + 1
	var parts: PackedStringArray = PackedStringArray()
	var total: int = 0
	for unit_type in GameData.UNIT_ORDER:
		var count: int = int(counts[unit_type])
		total += count
		if count > 0:
			parts.append("%s %d" % [GameData.unit_label(unit_type), count])
	if total == 0:
		return "等待第一座兵营投产"
	return "  ".join(parts)

func _format_power(value: float) -> String:
	if value >= 1000.0:
		return "%.1fk" % (value / 1000.0)
	return "%d" % int(value)

# ---------------------------------------------------------------------------
# Ping chips and notices
# ---------------------------------------------------------------------------

func _is_recent_reject(ping: Dictionary) -> bool:
	if game == null:
		return false
	return game.sim_time < float(ping.get("marker_remove_at", 0.0))

func _update_ping_chips(_ai: AICommander = null) -> void:
	var all_pings: Array[Dictionary] = []
	for commander in _command_ais():
		all_pings.append_array(commander.get_ping_list())
	var display: Array[Dictionary] = []
	var signature_parts: PackedStringArray = PackedStringArray()
	for ping in all_pings:
		var ping_id: int = int(ping.get("id", 0))
		var ping_status: String = String(ping.get("status", ""))
		var previous_status: String = String(_ping_status_cache.get(ping_id, ""))
		if previous_status != ping_status:
			_ping_status_cache[ping_id] = ping_status
			if previous_status != "" or ping_status == "pending":
				_on_ping_status_changed(ping, ping_status)
		var show_ping: bool = ping_status == "pending" or ping_status == "accepted"
		if ping_status == "rejected" and _is_recent_reject(ping):
			show_ping = true
		if not show_ping:
			continue
		display.append(ping)
		signature_parts.append("%d:%s:%s" % [ping_id, ping_status, String(ping.get("reason", ""))])
	display.reverse()
	if display.size() > 8:
		display.resize(8)
	var signature: String = "|".join(signature_parts)
	if signature == _ping_chips_signature:
		return
	_ping_chips_signature = signature
	_rebuild_ping_chips(display)

func _on_ping_status_changed(ping: Dictionary, ping_status: String) -> void:
	var ping_type: String = String(ping.get("type", ""))
	var ping_name: String = GameData.ping_name(ping_type)
	if bool(ping.get("auto", false)):
		if ping_status == "accepted":
			show_notice("AI 自动下令：%s" % ping_name, C_ACCENT, 3.5)
		return
	match ping_status:
		"pending":
			show_notice("指令已发出，AI 正在评估：%s" % ping_name, C_TEXT, 3.0)
		"accepted":
			show_notice("AI 已接受指令：%s" % ping_name, C_GREEN, 3.5)
		"rejected":
			var reason: String = String(ping.get("reason", "无法执行"))
			show_notice("AI 拒绝指令：%s" % reason, C_RED, 5.0)
		"completed":
			show_notice("指令完成：%s" % ping_name, C_GREEN, 3.0)

func _rebuild_ping_chips(display: Array[Dictionary]) -> void:
	for child in ping_box.get_children():
		ping_box.remove_child(child)
		child.queue_free()
	if display.is_empty():
		var empty_label: Label = _label("没有玩家指令 · AI 正在自主运营", 12, C_DIM, true)
		ping_box.add_child(empty_label)
		return
	for ping in display:
		ping_box.add_child(_make_ping_chip(ping))

func _make_ping_chip(ping: Dictionary) -> PanelContainer:
	var ping_id: int = int(ping.get("id", 0))
	var ping_type: String = String(ping.get("type", ""))
	var ping_status: String = String(ping.get("status", ""))
	var status_color: Color = Color(1.0, 1.0, 1.0)
	var status_text: String = "评估中…"
	match ping_status:
		"accepted":
			status_color = C_GREEN
			status_text = "已接受 · 执行中"
		"rejected":
			status_color = C_RED
			status_text = "拒绝：" + String(ping.get("reason", "无法执行"))
		_:
			status_text = "评估中…"
	var chip: PanelContainer = PanelContainer.new()
	chip.add_theme_stylebox_override("panel", _flat(C_CHIP, status_color.darkened(0.45), 6, 1, 8, 6))
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 7)
	chip.add_child(row)
	var dot: ColorRect = ColorRect.new()
	dot.color = status_color
	dot.custom_minimum_size = Vector2(8.0, 8.0)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(dot)
	var text_column: VBoxContainer = VBoxContainer.new()
	text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_column.add_theme_constant_override("separation", 1)
	var team_tag: String = ""
	if game != null and game.multi_ai_mode and int(ping.get("team", -1)) >= 0:
		team_tag = GameData.team_name(int(ping.get("team", -1))) + " · "
	var title: Label = _label(("AI 自动 · " if bool(ping.get("auto", false)) else "") + team_tag + GameData.ping_name(ping_type), 12, C_TEXT)
	var detail: Label = _label(status_text, 11, status_color if ping_status == "rejected" else C_DIM, true)
	text_column.add_child(title)
	text_column.add_child(detail)
	row.add_child(text_column)
	if ping_status == "pending" or ping_status == "accepted":
		var cancel_button: Button = _button("取消", Vector2(44.0, 24.0), 11)
		cancel_button.tooltip_text = "撤销这条指令（也可以右键点击地图上的标记）"
		cancel_button.pressed.connect(_on_cancel_ping_pressed.bind(ping_id))
		cancel_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(cancel_button)
	return chip

func _on_cancel_ping_pressed(ping_id: int) -> void:
	if game != null:
		game.cancel_ping(ping_id)
		show_notice("已取消该指令", C_DIM, 2.5)

# ---------------------------------------------------------------------------
# Transcript
# ---------------------------------------------------------------------------

func _update_transcript(ai: AICommander) -> void:
	var entries: Array[Dictionary] = []
	for entry in ai.transcript:
		var kind: String = String(entry.get("kind", ""))
		if kind == "speech" or kind == "warning":
			entries.append(entry)
	var signature: String = str(entries.size())
	if not entries.is_empty():
		var last: Dictionary = entries[entries.size() - 1]
		signature += ":%s:%s" % [str(last.get("time", 0.0)), String(last.get("text", ""))]
	if signature == _transcript_signature:
		return
	_transcript_signature = signature
	for child in transcript_box.get_children():
		transcript_box.remove_child(child)
		child.queue_free()
	if entries.is_empty():
		var empty_label: Label = _label("还没有发言。下达指令或等待战况变化。", 12, C_DIM, true)
		transcript_box.add_child(empty_label)
		return
	var start_index: int = maxi(0, entries.size() - 4)
	for i in range(start_index, entries.size()):
		var entry: Dictionary = entries[i]
		var mood: String = String(entry.get("mood", "neutral"))
		var color: Color = _mood_color(mood)
		var label: Label = _label("[%s] %s" % [GameData.format_time(float(entry.get("time", 0.0))), String(entry.get("text", ""))], 12, color, true)
		transcript_box.add_child(label)

# ---------------------------------------------------------------------------
# Developer panel
# ---------------------------------------------------------------------------

func _refresh_dev() -> void:
	if game == null or game.ai == null:
		return
	var ai: AICommander = game.ai
	var goal_mode: String = String(ai.current_goal.get("mode", ""))
	var goal_source: String = String(ai.current_goal.get("source", "auto"))
	var goal_pos: Vector3 = ai.current_goal.get("pos", Vector3.ZERO)
	var target_parts: PackedStringArray = PackedStringArray()
	for unit_type in GameData.UNIT_ORDER:
		target_parts.append("%s %d" % [GameData.unit_label(unit_type), ai._cycle_target(unit_type)])
	var order_counts: Dictionary = {}
	for unit in game.units:
		if not is_instance_valid(unit) or not unit.alive or unit.is_creep or unit.team != 0:
			continue
		var mode: String = unit.order_mode
		order_counts[mode] = int(order_counts.get(mode, 0)) + 1
	var order_parts: PackedStringArray = PackedStringArray()
	for mode_key in order_counts.keys():
		order_parts.append("%s %d" % [String(mode_key), int(order_counts[mode_key])])
	var active_hqs: int = game.get_active_hqs(0).size()
	var barracks_count: int = game.count_team_barracks(0, true)
	var tower_count: int = 0
	for building in game.buildings:
		if is_instance_valid(building) and building.alive and building.team == 0 and building.building_kind == "tower":
			tower_count += 1
	var queue_count: int = 0
	var worker_queue_count: int = 0
	for building in game.buildings:
		if is_instance_valid(building) and building.alive and building.team == 0 and building.building_kind == "barracks":
			queue_count += building.queue_units.size()
		elif is_instance_valid(building) and building.alive and building.team == 0 and building.building_kind == "hq":
			for queued in building.queue_units:
				if GameData.is_worker_type(String(queued)):
					worker_queue_count += 1
	var assigned_workers: int = 0
	for worker in game.get_team_workers(0):
		if worker.assigned_node != null:
			assigned_workers += 1
	var lines: PackedStringArray = PackedStringArray()
	lines.append("种子 %d · 时间 %s · 倍速 %.1f%s" % [game.map_seed, GameData.format_time(game.sim_time), game.speed, " · 已暂停" if game.paused else ""])
	lines.append("目标 %s / 来源 %s / 位置 (%.0f, %.0f)" % [goal_mode, goal_source, goal_pos.x, goal_pos.z])
	lines.append("战力：场 %.0f / 军 %.0f / 敌估 %.0f（已知 %s）" % [ai.field_power, ai.army_power, ai.enemy_power_estimate, "是" if ai.enemy_power_known else "否"])
	lines.append("威胁：基地 %s / 波免直至 %.0f / 攻击冷却至 %.0f" % ["是" if ai.base_threat else "否", ai.wave_defend_until, ai._attack_cooldown_until])
	lines.append("经济：%.0f（+%.0f/秒） · 储备 %.0f · 计划兵力 %d" % [float(game.team_resources.get(0, 0.0)), game.get_income_rate(0), ai.reserve_for_build, ai.planned_army])
	lines.append("周期 %d/6 · 总部 %d（Lv.%d） · 兵营 %d · 塔 %d · 队列 %d" % [ai.production_cycle, active_hqs, _max_hq_level(), barracks_count, tower_count, queue_count])
	lines.append("工人 %d / 已拥有矿脉 %d · 已派驻 %d · 待命 %d · 训练队列 %d" % [game.get_team_workers(0).size(), game.get_team_resource_nodes(0).size(), assigned_workers, game.get_team_workers(0).size() - assigned_workers, worker_queue_count])
	lines.append("编制目标：" + " ".join(target_parts))
	lines.append("支出：经济 %.0f / 生产 %.0f / 军事 %.0f / 防御 %.0f" % [ai.spent_economy, ai.spent_production, ai.spent_army, ai.spent_defense])
	lines.append("记忆 %d · 已知资源点 %d · 已侦察资源点 %d · 玩家指令 %d" % [ai.memory.size(), ai.known_clusters.size(), ai.scouted_clusters.size(), ai.pings_by_id.size()])
	lines.append("单位状态：" + (" ".join(order_parts) if not order_parts.is_empty() else "无"))
	lines.append("FPS %d · 地图种子 %d" % [Engine.get_frames_per_second(), game.map_seed])
	dev_label.text = "\n".join(lines)

func _max_hq_level() -> int:
	var max_level: int = 0
	for building in game.buildings:
		if is_instance_valid(building) and building.alive and building.team == 0 and building.building_kind == "hq":
			max_level = maxi(max_level, building.upgrade_level)
	return max_level

# ---------------------------------------------------------------------------
# Subtitles and voice
# ---------------------------------------------------------------------------

func _mood_color(mood: String) -> Color:
	match mood:
		"warning":
			return C_GOLD
		"confident":
			return C_ACCENT
		"annoyed":
			return C_RED
		"sad":
			return Color(0.70, 0.76, 0.84)
		"happy":
			return C_GREEN
		_:
			return C_TEXT

func show_subtitle(text: String, mood: String = "neutral") -> void:
	if text == "":
		return
	subtitle_text.text = text
	subtitle_text.add_theme_color_override("font_color", _mood_color(mood))
	subtitle_panel.visible = true
	_subtitle_time_left = clampf(3.0 + float(text.length()) * 0.09, 3.5, 10.0)

func _on_ai_event(kind: String, payload: Dictionary, source_team: int) -> void:
	if kind != "speech" and kind != "warning":
		return
	var ui_text: String = String(payload.get("text", ""))
	var mood: String = String(payload.get("mood", "neutral"))
	if subtitle_speaker != null:
		subtitle_speaker.text = GameData.team_name(source_team)
	show_subtitle(ui_text, mood)
	_speak(_voice_text_for(payload), mood, source_team)

func _voice_text_for(payload: Dictionary) -> String:
	var ui_text: String = String(payload.get("text", ""))
	var speech_text: String = String(payload.get("speech", ""))
	if speech_text == "":
		# Older/plain events still speak the short catalog sentence when one
		# exists for the UI text.
		speech_text = VoiceLines.speech_for(ui_text)
	return speech_text

func _detect_voice() -> void:
	_voice_id = ""
	_voice_backend = "none"
	if OS.has_feature("web"):
		return
	if DisplayServer.get_name() == "headless":
		return
	# Godot's native TTS driver reads the installed Windows voices directly and
	# speaks through the OS audio stack. Prefer Simplified Chinese, then any zh voice.
	var voices: Array[Dictionary] = DisplayServer.tts_get_voices()
	var fallback_id: String = ""
	for voice in voices:
		var language: String = String(voice.get("language", "")).replace("-", "_").to_lower()
		var voice_name: String = String(voice.get("name", ""))
		if language.begins_with("zh_cn") or voice_name.contains("Huihui") or voice_name.contains("慧慧"):
			_voice_id = String(voice.get("id", ""))
			_voice_backend = "display"
			break
		if fallback_id == "" and (language.begins_with("zh") or voice_name.contains("Chinese") or voice_name.contains("中文")):
			fallback_id = String(voice.get("id", ""))
	if _voice_backend == "none" and fallback_id != "":
		_voice_id = fallback_id
		_voice_backend = "display"
	if _voice_backend == "none" and OS.get_name() == "Windows":
		# Fallback for machines whose native speech stack lists no voices.
		_voice_backend = "sapi"
		_start_sapi_probe()

func _start_sapi_probe() -> void:
	_voice_probe_pending = true
	_voice_probe_start_ms = Time.get_ticks_msec()
	_voice_probe_timer = 0.0
	_voice_probe_path = OS.get_user_data_dir().path_join("sapi_voice_probe.txt")
	if FileAccess.file_exists(_voice_probe_path):
		DirAccess.remove_absolute(_voice_probe_path)
	var escaped_path: String = _voice_probe_path.replace("'", "''")
	var probe_script: String = "Add-Type -AssemblyName System.Speech\n$s = New-Object System.Speech.Synthesis.SpeechSynthesizer\n$zh = $s.GetInstalledVoices() | Where-Object { $_.VoiceInfo.Culture.Name -like 'zh-*' } | Select-Object -First 1\n$p = '%s'\ntry { if (-not $zh) { Set-Content -Path $p -Value 'NO_ZH' -Encoding ASCII } else { $s.SelectVoice($zh.VoiceInfo.Name); Set-Content -Path $p -Value 'OK' -Encoding ASCII } } catch { Set-Content -Path $p -Value 'FAIL' -Encoding ASCII }" % escaped_path
	var encoded: String = Marshalls.raw_to_base64(probe_script.to_utf16_buffer())
	OS.create_process("powershell.exe", PackedStringArray(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand", encoded]))

func _update_voice_probe(delta: float) -> void:
	if not _voice_probe_pending:
		return
	_voice_probe_timer -= delta
	if _voice_probe_timer > 0.0:
		return
	_voice_probe_timer = 0.2
	var result: String = ""
	var done: bool = false
	if FileAccess.file_exists(_voice_probe_path):
		var file: FileAccess = FileAccess.open(_voice_probe_path, FileAccess.READ)
		if file != null:
			result = file.get_as_text().strip_edges()
			file.close()
		done = true
	elif Time.get_ticks_msec() - _voice_probe_start_ms > 15000:
		done = true
	if not done:
		return
	_voice_probe_pending = false
	if FileAccess.file_exists(_voice_probe_path):
		DirAccess.remove_absolute(_voice_probe_path)
	if result == "OK":
		_voice_backend = "sapi"
		_voice_id = "sapi"
		_voice_enabled = true
	else:
		_voice_backend = "none"
		_voice_id = ""
		_voice_enabled = false
	_update_voice_button()

func _update_voice_button() -> void:
	if voice_button == null:
		return
	voice_button.disabled = false
	voice_button.set_pressed_no_signal(_voice_enabled)
	voice_button.text = "语音 开" if _voice_enabled else "语音 关"
	voice_button.tooltip_text = "开/关 AI 语音（两名友方 AI 使用不同音色与语气；字幕始终显示）"

func _on_voice_toggled(pressed: bool) -> void:
	_voice_enabled = pressed
	if not _voice_enabled:
		_stop_voice()
	_update_voice_button()

func toggle_voice() -> void:
	_on_voice_toggled(not _voice_enabled)
	show_notice("AI 语音：%s" % ("开" if _voice_enabled else "关"), C_ACCENT, 1.5)

func _stop_voice() -> void:
	_voice_native_watch = false
	_voice_native_watch_time = 0.0
	_voice_queue.clear()
	_voice_queue_playing = false
	if _voice_player != null and _voice_player.playing:
		_voice_player.stop()

func _speak(text: String, mood: String = "neutral", team_id: int = 0) -> void:
	if not _voice_enabled or _voice_player == null:
		return
	if DisplayServer.get_name() == "headless":
		return
	if game != null and not game.visual_enabled:
		return
	var stream: AudioStream = _load_voice_clip(team_id, text)
	if stream == null:
		return
	_voice_queue.append({"stream": stream, "mood": mood, "team": team_id})
	if _voice_queue.size() > 8:
		_voice_queue.resize(8)
	_play_next_voice()

func _voice_clip_path(team_id: int, text: String) -> String:
	if team_id == 0:
		return "res://assets/voice/team0/%s.mp3" % text.sha256_text().substr(0, 16)
	if team_id == 3:
		return "res://assets/voice/team3/%s.mp3" % text.sha256_text().substr(0, 16)
	return ""

func _load_voice_clip(team_id: int, text: String) -> AudioStream:
	var path: String = _voice_clip_path(team_id, text)
	if path == "":
		return null
	if _voice_clip_cache.has(path):
		return _voice_clip_cache[path]
	# Exported builds pack the imported .mp3str resource, not the raw .mp3
	# source file, so read voice clips through the resource system. Opening
	# res://assets/voice/... directly fails on the Web export and silences voice.
	if not ResourceLoader.exists(path):
		_voice_clip_cache[path] = null
		return null
	var loaded: AudioStream = load(path) as AudioStream
	if loaded == null:
		_voice_clip_cache[path] = null
		return null
	_voice_clip_cache[path] = loaded
	return loaded

func _voice_pitch_for(team_id: int, mood: String) -> float:
	var base: float = 0.94 if team_id == 0 else 1.07
	var mood_factor: float = 0.98
	match mood:
		"warning":
			mood_factor = 1.07
		"confident":
			mood_factor = 1.01
		"annoyed":
			mood_factor = 1.10
		"sad":
			mood_factor = 0.92
		"happy":
			mood_factor = 1.03
	return clampf(base * mood_factor * VOICE_SPEED_MULTIPLIER, 0.7, 1.7)

func _play_next_voice() -> void:
	if _voice_queue_playing or _voice_queue.is_empty() or _voice_player == null:
		return
	var item: Dictionary = _voice_queue.pop_front()
	_voice_player.stream = item["stream"]
	_voice_player.pitch_scale = _voice_pitch_for(int(item["team"]), String(item["mood"]))
	_voice_player.play()
	_voice_queue_playing = true

func _on_voice_finished() -> void:
	_voice_queue_playing = false
	_play_next_voice()

func _update_voice_watch(delta: float) -> void:
	if not _voice_native_watch:
		return
	if DisplayServer.tts_is_speaking():
		# The native backend really started speaking. Remember that and stop
		# watching subsequent lines; a working TTS voice must not be interrupted
		# by the fallback.
		_voice_native_verified = true
		_voice_native_watch = false
		return
	_voice_native_watch_time -= delta
	if _voice_native_watch_time > 0.0:
		return
	# DisplayServer listed a voice and accepted tts_speak, but the engine never
	# started. This is the failure seen with the OneCore backend on some Windows
	# setups. Switch to the SAPI backup and replay the line that was lost.
	_voice_native_watch = false
	_voice_native_failed = true
	_voice_backend = "sapi"
	_voice_id = "sapi"
	_voice_enabled = true
	_update_voice_button()
	show_notice("系统原生语音未响应，已切换 SAPI 备用语音。", C_GOLD, 4.0)
	_speak_sapi(_voice_native_watch_text, _voice_native_watch_mood)

func _speak_sapi(text: String, mood: String) -> void:
	var sapi_rate: int = 0
	match mood:
		"warning":
			sapi_rate = 1
		"confident":
			sapi_rate = 0
		"annoyed":
			sapi_rate = 2
		"sad":
			sapi_rate = -1
	var safe_text: String = text.replace("'", "''")
	# Use the desktop SAPI object directly. System.Speech's SelectVoice fails on
	# machines where the desktop voice registry is unavailable, while SAPI.SpVoice
	# is the same engine the voice probe lists. If Windows speech access is blocked
	# this still fails, but that is a Windows policy/audio setting issue.
	var script: String = "$ErrorActionPreference='Stop'\ntry {\n  $v = New-Object -ComObject SAPI.SpVoice\n  $zh = $null\n  foreach ($t in $v.GetVoices()) {\n    $d = $t.GetDescription()\n    if ($d -match 'Huihui|Chinese|中文|慧慧') { $zh = $t; break }\n  }\n  if ($zh -ne $null) { $v.Voice = $zh }\n  $v.Rate = %d\n  $v.Volume = 90\n  [void]$v.Speak('%s')\n} catch { exit 1 }\n" % [sapi_rate, safe_text]
	var encoded: String = Marshalls.raw_to_base64(script.to_utf16_buffer())
	_stop_voice()
	_voice_process_id = OS.create_process("powershell.exe", PackedStringArray(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand", encoded]))

func _exit_tree() -> void:
	_stop_voice()

# ---------------------------------------------------------------------------
# Ping-mode selection
# ---------------------------------------------------------------------------

func _set_pending_internal(ping_type: String, emit_change: bool) -> void:
	_pending_ping_type = ping_type if ping_buttons.has(ping_type) else ""
	for key in ping_buttons.keys():
		var button: Button = ping_buttons[key]
		button.set_pressed_no_signal(String(key) == _pending_ping_type)
	_update_status_label()
	if emit_change:
		ping_mode_changed.emit(_pending_ping_type)

func get_pending_ping_type() -> String:
	return _pending_ping_type

func select_ping_type(ping_type: String) -> void:
	if game == null or game.game_over:
		return
	notice_clear()
	_set_pending_internal(ping_type, true)

func clear_pending_ping() -> void:
	_set_pending_internal("", true)

func _on_ping_button_toggled(pressed: bool, ping_type: String) -> void:
	if game == null or game.game_over:
		_set_pending_internal("", true)
		return
	if pressed:
		notice_clear()
		_set_pending_internal(ping_type, true)
	elif _pending_ping_type == ping_type:
		_set_pending_internal("", true)

func show_notice(text: String, color: Color = C_TEXT, duration: float = 4.0) -> void:
	_notice_text = text
	_notice_color = color
	_notice_time_left = duration
	_update_status_label()

func notice_clear() -> void:
	_notice_text = ""
	_notice_time_left = 0.0
	_update_status_label()

func _update_status_label() -> void:
	if status_label == null:
		return
	if _notice_time_left > 0.0 and _notice_text != "":
		status_label.text = _notice_text
		status_label.add_theme_color_override("font_color", _notice_color)
	elif _pending_ping_type != "":
		status_label.text = "当前指令：%s · 左键点击地图放置，右键取消" % GameData.ping_name(_pending_ping_type)
		status_label.add_theme_color_override("font_color", C_GOLD)
	else:
		status_label.text = "1/Q/2/W/3/E/4/R/F 选指令 · 左键地图落点 · 右键取消 · 右键取消进攻会自动撤退到集结点"
		status_label.add_theme_color_override("font_color", C_DIM)

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# AI personality editor
# ---------------------------------------------------------------------------

func _build_personality_overlay() -> void:
	personality_overlay = Control.new()
	personality_overlay.name = "PersonalityOverlay"
	personality_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	personality_overlay.visible = false
	ui_root.add_child(personality_overlay)
	_full_rect(personality_overlay)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.70)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	personality_overlay.add_child(dim)
	_full_rect(dim)
	var center: CenterContainer = CenterContainer.new()
	personality_overlay.add_child(center)
	_full_rect(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(760.0, 0.0)
	_apply_panel(panel, C_PANEL, C_ACCENT, 12, 22, 18)
	center.add_child(panel)
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	panel.add_child(column)
	column.add_child(_label("AI 性格参数", 25, C_GOLD, true))
	var hint: Label = _label("选择一名友方 AI，拖动滑杆即可在当前对局中实时调整它的决策。敌方 AI 的性格不可调整。", 13, C_DIM, true)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)
	personality_tabs_row = HBoxContainer.new()
	personality_tabs_row.name = "PersonalityTabs"
	personality_tabs_row.add_theme_constant_override("separation", 8)
	column.add_child(personality_tabs_row)
	personality_summary_label = _label("", 13, C_TEXT, true)
	personality_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(personality_summary_label)
	column.add_child(_separator())
	column.add_child(_section_heading("决策倾向"))
	_add_personality_slider(column, "aggression", "进攻意愿（越高越好战）", 0.0, 100.0, 1.0)
	_add_personality_slider(column, "expansion", "扩张意愿（越高越早扩张）", 0.0, 100.0, 1.0)
	_add_personality_slider(column, "emergency_reserve", "应急资源（保留资金）", 0.0, 300.0, 5.0)
	column.add_child(_section_heading("出兵配比（权重 0–6）"))
	for unit_type in GameData.UNIT_ORDER:
		_add_personality_slider(column, "ratio:" + String(unit_type), GameData.unit_label(String(unit_type)), 0.0, 6.0, 1.0)
	var footer: HBoxContainer = HBoxContainer.new()
	var tip: Label = _label("参数立即生效。按 Esc 或点击「关闭」返回战场。", 12, C_DIM, true)
	tip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(tip)
	var close_button: Button = _button("关闭", Vector2(100.0, 36.0), 14)
	close_button.pressed.connect(close_personality_panel)
	footer.add_child(close_button)
	column.add_child(footer)

func _add_personality_slider(parent: VBoxContainer, key: String, title: String, min_value: float, max_value: float, step: float) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var name_label: Label = _label(title, 14, C_TEXT, true)
	name_label.custom_minimum_size = Vector2(220.0, 24.0)
	row.add_child(name_label)
	var slider: HSlider = HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(300.0, 24.0)
	slider.value_changed.connect(_on_personality_slider_changed.bind(key))
	row.add_child(slider)
	var value_label: Label = _label("", 13, C_ACCENT, true)
	value_label.custom_minimum_size = Vector2(48.0, 24.0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	parent.add_child(row)
	personality_sliders[key] = slider
	personality_value_labels[key] = value_label

func _personality_tab_options() -> Array[int]:
	var result: Array[int] = []
	if game == null:
		return result
	for team_id in game.get_friendly_ai_teams():
		if game.get_ai_for_team(team_id) != null:
			result.append(team_id)
	return result

func _rebuild_personality_tabs() -> void:
	if personality_tabs_row == null:
		return
	for child in personality_tabs_row.get_children():
		personality_tabs_row.remove_child(child)
		child.queue_free()
	personality_tabs.clear()
	for team_id in _personality_tab_options():
		var tab: Button = _button(GameData.team_name(team_id), Vector2(160.0, 34.0), 14)
		tab.toggle_mode = true
		tab.pressed.connect(_on_personality_tab_pressed.bind(team_id))
		personality_tabs_row.add_child(tab)
		personality_tabs[team_id] = tab

func toggle_personality_panel() -> void:
	if is_personality_open():
		close_personality_panel()
	else:
		open_personality_panel()

func open_personality_panel() -> void:
	if game == null or personality_overlay == null:
		return
	var teams: Array[int] = _personality_tab_options()
	if teams.is_empty():
		return
	if not teams.has(personality_team):
		personality_team = teams[0]
	if teams.has(command_target_team):
		personality_team = command_target_team
	clear_selection()
	_rebuild_personality_tabs()
	_refresh_personality_panel()
	personality_overlay.visible = true
	personality_overlay.move_to_front()
	help_toggled.emit(true)

func close_personality_panel() -> void:
	if not is_personality_open():
		return
	personality_overlay.visible = false
	help_toggled.emit(false)

func is_personality_open() -> bool:
	return personality_overlay != null and personality_overlay.visible

func _on_personality_tab_pressed(team_id: int) -> void:
	personality_team = team_id
	_refresh_personality_panel()

func _refresh_personality_panel() -> void:
	if game == null:
		return
	var ai: AICommander = game.get_ai_for_team(personality_team)
	if ai == null:
		return
	var p: Dictionary = ai.get_personality()
	for key in personality_sliders.keys():
		var slider: HSlider = personality_sliders[key]
		var value_label: Label = personality_value_labels[key]
		var key_s: String = String(key)
		if key_s.begins_with("ratio:"):
			var ratio_value: float = ai._unit_ratio(key_s.substr(6))
			slider.set_value_no_signal(ratio_value)
			value_label.text = "%.1f" % ratio_value
		else:
			var raw_value: float = float(p.get(key_s, 0.0))
			slider.set_value_no_signal(raw_value)
			value_label.text = "%d" % int(round(raw_value))
	personality_summary_label.text = "性格风格：%s ｜ %s" % [ai.get_personality_title(), ai.get_personality_summary()]
	for team_key in personality_tabs.keys():
		var tab: Button = personality_tabs[team_key]
		var selected: bool = int(team_key) == personality_team
		tab.button_pressed = selected
		tab.add_theme_color_override("font_color", Color.WHITE if selected else C_DIM)

func _on_personality_slider_changed(value: float, key: String) -> void:
	if game == null:
		return
	var ai: AICommander = game.get_ai_for_team(personality_team)
	if ai == null:
		return
	var key_s: String = String(key)
	var value_label: Label = personality_value_labels[key]
	if key_s.begins_with("ratio:"):
		ai.set_unit_ratio(key_s.substr(6), value)
		value_label.text = "%.1f" % value
	else:
		ai.set_personality_value(key_s, value)
		value_label.text = "%d" % int(round(value))
	personality_summary_label.text = "性格风格：%s ｜ %s" % [ai.get_personality_title(), ai.get_personality_summary()]
	_refresh_side()

# ---------------------------------------------------------------------------
# Overlays and controls
# ---------------------------------------------------------------------------

func show_help() -> void:
	if help_overlay.visible:
		return
	if is_personality_open():
		close_personality_panel()
	if _pending_ping_type != "":
		_set_pending_internal("", true)
	help_overlay.visible = true
	help_overlay.move_to_front()
	help_toggled.emit(true)

func close_help() -> void:
	if not help_overlay.visible:
		return
	help_overlay.visible = false
	help_toggled.emit(false)

func toggle_dev_panel() -> void:
	dev_panel.visible = not dev_panel.visible
	if dev_panel.visible:
		_dev_timer = 0.0
		_refresh_dev()

func is_help_open() -> bool:
	return help_overlay != null and help_overlay.visible

func is_result_open() -> bool:
	return result_overlay != null and result_overlay.visible

func is_start_menu_open() -> bool:
	return start_overlay != null and start_overlay.visible

func get_selected_map_variant() -> int:
	return selected_map_variant

func select_map_variant(index: int) -> void:
	selected_map_variant = clampi(index, 0, MapData.MAP_COUNT - 1)
	for i in range(map_buttons.size()):
		map_buttons[i].button_pressed = i == selected_map_variant
	if map_desc_label != null and selected_map_variant < MapData.MAP_DESCRIPTIONS.size():
		map_desc_label.text = MapData.MAP_DESCRIPTIONS[selected_map_variant]

func _on_map_button_pressed(index: int) -> void:
	select_map_variant(index)

func request_start() -> void:
	if is_start_menu_open():
		_on_start_pressed()

func _on_start_pressed() -> void:
	if not is_start_menu_open():
		return
	start_overlay.visible = false
	start_requested.emit()

func is_modal_open() -> bool:
	return is_help_open() or is_personality_open() or is_result_open() or is_start_menu_open()

func _on_pause_pressed() -> void:
	if game != null:
		game.toggle_pause()
		_refresh_top()

func _on_speed_pressed(value: float) -> void:
	if game != null:
		game.set_speed(value)
		_refresh_top()

func cycle_speed(direction: int = 1) -> void:
	if game == null:
		return
	var speeds: Array[float] = [1.0, 1.5, 2.0]
	var index: int = 0
	for i in range(speeds.size()):
		if is_equal_approx(speeds[i], game.speed):
			index = i
			break
	var next_index: int = clampi(index + direction, 0, speeds.size() - 1)
	game.set_speed(speeds[next_index])
	_refresh_top()
	show_notice("游戏速度：%s×" % str(speeds[next_index]), C_ACCENT, 1.5)

func _on_restart_pressed() -> void:
	restart_requested.emit()

func _on_result_restart_pressed() -> void:
	restart_requested.emit()

func _on_result_quit_pressed() -> void:
	quit_requested.emit()

func _show_result() -> void:
	if game == null or _result_shown:
		return
	_result_shown = true
	var victory: bool = game.result == "victory"
	result_title.text = "胜利" if victory else "失败"
	result_title.add_theme_color_override("font_color", C_GOLD if victory else C_RED)
	if game.result_detail != "":
		result_reason.text = game.result_detail
	else:
		result_reason.text = "敌方全部总部被摧毁。" if victory else "我方总部全部失守。"
	var total_pings: int = 0
	var rejected_pings: int = 0
	for team_id in game.get_friendly_ai_teams():
		var commander: AICommander = game.get_ai_for_team(team_id)
		if commander == null:
			continue
		for key in commander.pings_by_id.keys():
			var ping: Dictionary = commander.pings_by_id[key]
			if bool(ping.get("auto", false)):
				continue
			total_pings += 1
			if String(ping.get("status", "")) == "rejected":
				rejected_pings += 1
	if game.multi_ai_mode:
		result_stats.text = "用时 %s · 2v1 指挥官战 · 玩家指令 %d 条（被拒绝 %d 条）" % [
			GameData.format_time(game.sim_time), total_pings, rejected_pings,
		]
	else:
		result_stats.text = "用时 %s · 敌军波次 %d · 玩家指令 %d 条（被拒绝 %d 条）" % [
			GameData.format_time(game.sim_time), game.wave_number, total_pings, rejected_pings,
		]
	var closing_line: String = ""
	if game.ai != null and not game.ai.transcript.is_empty():
		var last_entry: Dictionary = game.ai.transcript[game.ai.transcript.size() - 1]
		if String(last_entry.get("kind", "")) == "speech":
			closing_line = String(last_entry.get("text", ""))
	if closing_line != "":
		result_ai_line.text = "AI 副官：" + closing_line
	else:
		result_ai_line.text = ""
	if is_help_open():
		close_help()
	result_overlay.visible = true
	result_overlay.move_to_front()
	if _pending_ping_type != "":
		_set_pending_internal("", true)

## Developer helper used by the screenshot harness to verify the result layout
## without waiting for a full match to finish. Does not simulate a win/loss.
func debug_preview_result(victory: bool) -> void:
	if game == null:
		return
	_result_shown = false
	game.result = "victory" if victory else "defeat"
	game.result_detail = "（界面预览）敌方全部总部被摧毁。" if victory else "（界面预览）我方总部全部失守。"
	_show_result()

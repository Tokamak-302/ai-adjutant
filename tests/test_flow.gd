extends SceneTree
## Headless checks for the shared flow-field ground pathing.
## Usage: Godot --headless --path . --script tests/test_flow.gd

var failures: int = 0

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	if condition:
		print("PASS: ", message)
	else:
		failures += 1
		print("FAIL: ", message)

func _run() -> void:
	await process_frame
	var game := Game.new()
	root.add_child(game)
	game.start(42, false)
	await process_frame
	var map_data: MapData = game.map_data
	var start: Vector2i = map_data.ally_exit_cell
	var goal: Vector2i = map_data.enemy_exit_cell
	_check(start.x >= 0 and goal.x >= 0, "base exit cells exist")
	var current: Vector2i = start
	var steps: int = 0
	for i in range(400):
		if current == goal:
			break
		var next: Vector2i = map_data.flow_next_cell(current, goal)
		if next.x < 0 or next == current:
			break
		current = next
		steps += 1
	_check(current == goal, "flow field reaches the enemy exit")
	_check(steps > 0 and steps < 400, "flow path has a bounded number of steps")
	# Unit traffic must not make the shared field diverge: blockers are handled
	# by local separation, not by the grid search.
	map_data.unit_blockers[map_data.idx(start)] = 3
	var from_blocked: Vector2i = map_data.flow_next_cell(start, goal)
	_check(from_blocked.x >= 0 and from_blocked != start, "unit blockers do not break the shared flow field")
	var path: Array[Vector2i] = map_data.find_path(start, goal)
	_check(not path.is_empty(), "A* fallback still finds a route with unit blockers set")
	var field_before: Dictionary = map_data._build_flow_field(goal)
	_check(not field_before.is_empty(), "flow field is cached for sharing")
	map_data.clear_flow_cache()
	_check(map_data._flow_cache.is_empty(), "flow cache can be cleared")
	print("flow end failures=%d" % failures)
	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)

extends SceneTree
## Headless checks for the shared-vision fog of war.
## Usage: Godot --headless --path . --script tests/test_fog.gd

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
	var own_hq: Building = game.get_team_hqs(0)[0]
	var enemy_hq: Building = game.get_team_hqs(1)[0]
	var enemy_resource: ResourceNode = null
	for node in game.resource_nodes:
		if node.team == 1:
			enemy_resource = node
			break
	_check(game.is_entity_visible(own_hq), "own HQ starts visible")
	_check(not game.is_entity_visible(enemy_hq), "enemy HQ starts hidden")
	_check(enemy_resource != null and not game.is_entity_visible(enemy_resource), "enemy-side resource node starts hidden")
	_check(game.visible_cells.count(1) > 0 and game.visible_cells.count(1) < MapData.N, "vision starts as a limited patch")
	var explored_superset: bool = true
	for i in range(MapData.N):
		if game.visible_cells[i] != 0 and game.explored_cells[i] == 0:
			explored_superset = false
			break
	_check(explored_superset, "explored cells include every currently visible cell")
	game.visible_cells.fill(1)
	game.explored_cells.fill(1)
	game._apply_visibility()
	_check(game.is_entity_visible(enemy_hq), "revealed enemy HQ becomes visible")
	game.visible_cells.fill(0)
	game._apply_visibility()
	_check(game.is_entity_visible(enemy_hq) == false, "explored memory still hides a non-visible enemy HQ")
	_check(enemy_resource != null and game.is_entity_visible(enemy_resource), "explored static resource stays known")
	print("fog end failures=%d" % failures)
	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)

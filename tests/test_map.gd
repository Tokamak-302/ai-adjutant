extends SceneTree

func _init() -> void:
	var seeds := [1, 2, 3, 4, 5, 42, 2026, 9999]
	for s in seeds:
		var m := MapData.new()
		m.setup(s)
		var ok := m.validate()
		var counts := m.terrain_counts()
		var path_len := m.path_distance(MapData.S_ALLY, MapData.S_ENEMY)
		var ramps := m.ramp_cells.size()
		var highs := m.high_cells.size()
		print("seed=%d valid=%s ground=%d high=%d ramp=%d obstacle=%d high_list=%d ramp_list=%d path=%.1f" % [
			s, str(ok), counts[MapData.GROUND], counts[MapData.HIGH], counts[MapData.RAMP], counts[MapData.OBSTACLE],
			highs, ramps, path_len])
		if not ok:
			print("  INVALID MAP")
	quit()

extends SceneTree
## Checks the three selectable map templates across a handful of seeds.
## Fixed macro layout: 56x56, four corner high-ground bases with one ramp each,
## no straight enemy-base lane, and two special points. Random detail: neutral
## expansion clusters, veins, guarded sites, floor decoration and obstacle mix.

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
	_check("map count is three", MapData.MAP_COUNT == 3)
	_check("map names", MapData.MAP_NAMES == ["Concord LE", "Celestial Bastion", "Big Game Hunter"])
	_check("map is 56x56", MapData.SIZE == 56 and MapData.N == 56 * 56)
	_check("unit cap is 100", GameData.UNIT_CAP == 100)
	_check("build radius expanded", GameData.BASE_BUILD_RADIUS >= 26.0)
	var enemy_pairs := [
		[MapData.S_ALLY, MapData.S_ENEMY],
		[MapData.S_ALLY, MapData.S_ENEMY_B],
		[MapData.S_ALLY_B, MapData.S_ENEMY],
		[MapData.S_ALLY_B, MapData.S_ENEMY_B],
	]
	var seeds: Array[int] = [1, 2, 42, 2026, 9999, 31415]
	for variant in range(MapData.MAP_COUNT):
		var signatures: Dictionary = {}
		for map_seed in seeds:
			var map := MapData.new()
			map.setup(map_seed, variant)
			_check("v%d seed %d validates" % [variant, map_seed], map.validate())
			_check("v%d seed %d name" % [variant, map_seed], map.map_name == MapData.MAP_NAMES[variant])
			_check("v%d seed %d starts at four corner bases" % [variant, map_seed],
				map.cell_height(map.S_ALLY) == 1.0 and map.cell_height(map.S_ENEMY) == 1.0
				and map.cell_height(map.S_ALLY_B) == 1.0 and map.cell_height(map.S_ENEMY_B) == 1.0)
			var ramps_ok: bool = true
			for base in MapData.BASE_STARTS:
				if _plateau_ramps(map, base) != 1:
					ramps_ok = false
			_check("v%d seed %d each base has one ramp" % [variant, map_seed], ramps_ok)
			var blocked_ok: bool = true
			for pair in enemy_pairs:
				if not _direct_line_blocked(map, pair[0], pair[1]):
					blocked_ok = false
			_check("v%d seed %d no straight enemy-base lane" % [variant, map_seed], blocked_ok)
			var starts_ok: bool = true
			for ci in range(map.clusters.size()):
				var cluster: Dictionary = map.clusters[ci]
				var vein_count: int = (cluster["cells"] as Array).size()
				if int(cluster["start_team"]) >= 0:
					if vein_count != 5:
						starts_ok = false
				elif vein_count < MapData.NEUTRAL_VEIN_MIN or vein_count > MapData.NEUTRAL_VEIN_MAX:
					starts_ok = false
			_check("v%d seed %d start/neutral vein counts" % [variant, map_seed], starts_ok)
			var neutral_count: int = map.clusters.size() - 4
			_check("v%d seed %d four to six neutral clusters" % [variant, map_seed], neutral_count >= 4 and neutral_count <= 6)
			_check("v%d seed %d two specials" % [variant, map_seed], map.special_defs.size() == 2)
			var decor_ok: bool = map.floor_decor.size() >= 72
			for deco in map.floor_decor:
				if int(map.cells[int(deco["cell_i"])]) != MapData.GROUND:
					decor_ok = false
			_check("v%d seed %d floor decor is non-blocking" % [variant, map_seed], decor_ok)
			var centers := PackedInt32Array()
			for cc in map.cluster_centers:
				centers.append(cc.x * 100 + cc.y)
			for sc in map.special_centers:
				centers.append(sc.x * 100 + sc.y)
			signatures[str(centers)] = true
		_check("v%d layout details vary by seed" % variant, signatures.size() >= 2)
	_check("map variants don't overlap on the same seed", _variant_signature(42, 0) != _variant_signature(42, 1) and _variant_signature(42, 1) != _variant_signature(42, 2))
	print("map variants end failures=%d" % failures)
	quit(0 if failures == 0 else 1)

func _plateau_ramps(map: MapData, base: Vector2i) -> int:
	var count: int = 0
	var r: int = MapData.BASE_PLATEAU_RADIUS
	for y in range(base.y - r, base.y + r + 1):
		for x in range(base.x - r, base.x + r + 1):
			var c := Vector2i(x, y)
			if map.in_bounds(c) and (c - base).length_squared() <= r * r and map.cells[map.idx(c)] == MapData.RAMP:
				count += 1
	return count

func _direct_line_blocked(map: MapData, a: Vector2i, b: Vector2i) -> bool:
	var prev := a
	var prev_h := map.cell_height(a)
	for i in range(1, 401):
		var t := float(i) / 400.0
		var c := Vector2i(roundi(lerpf(float(a.x), float(b.x), t)), roundi(lerpf(float(a.y), float(b.y), t)))
		if c == prev:
			continue
		if not map.is_walkable(c, true):
			return true
		var h := map.cell_height(c)
		if absf(h - prev_h) > 0.5:
			return true
		prev = c
		prev_h = h
	return false

func _variant_signature(map_seed: int, variant: int) -> String:
	var map := MapData.new()
	map.setup(map_seed, variant)
	var parts: Array[String] = []
	for cc in map.cluster_centers:
		parts.append("%d,%d" % [cc.x, cc.y])
	for sc in map.special_centers:
		parts.append("%d,%d" % [sc.x, sc.y])
	return "|".join(parts)

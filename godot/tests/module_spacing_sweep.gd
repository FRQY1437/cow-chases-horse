extends Node
## Derives the REAL net-clearance requirement between adjacent hazards, per kind
## pair and per speed, by sweeping the gap and asking the real solver.
##
## WHY THIS EXISTS
## The 230 px rule is a stated floor, not a solvability proof. To design modules
## that are safe at every speed I need the actual curve, not an assumption. In
## particular I need to know whether "survivable" is MONOTONIC in the gap: if it
## is not, then no fixed pixel gap can be safe at all speeds, and the module set
## has to scale its spacing with speed.
##
## Read-only. Reports; does not assert.

const SPEEDS := [300.0, 400.0, 500.0, 600.0, 750.0, 900.0, 1050.0, 1200.0,
	1350.0, 1500.0]


func _ready() -> void:
	print("=== net-clearance requirement sweep (gap in NET px, edge to edge) ===")
	print("")
	# The monotonicity report below asks for the same minimum already derivable
	# from these bands. Cache the result instead of repeating all 5,040 walks.
	var bands_cache := {}
	for pair in [[0, 0], [1, 0], [0, 1], [1, 1]]:
		print("--- %s -> %s ---" % [_kn(pair[0]), _kn(pair[1])])
		print("  speed | min net | survivable bands (net px)")
		for spd in SPEEDS:
			var key := "%d:%d:%.0f" % [int(pair[0]), int(pair[1]), spd]
			var bands := _survivable_bands(pair[0], pair[1], spd)
			bands_cache[key] = bands
			var min_net := -1.0
			for b in bands:
				if min_net < 0.0 or float(b[0]) < min_net:
					min_net = float(b[0])
			var desc := ""
			for b in bands:
				desc += "[%.0f..%.0f]" % [float(b[0]), float(b[1])]
			print("  %5.0f | %7s | %s" % [spd,
				("%.0f" % min_net) if min_net >= 0.0 else "none", desc])

	print("")
	print("=== monotonicity: is a fixed gap ever safe at every speed? ===")
	for pair in [[0, 0], [1, 0], [0, 1], [1, 1]]:
		var per_speed := []
		for spd in SPEEDS:
			var key := "%d:%d:%.0f" % [int(pair[0]), int(pair[1]), spd]
			var bands: Array = bands_cache[key]
			var minimum := -1.0
			for band in bands:
				if minimum < 0.0 or float(band[0]) < minimum:
					minimum = float(band[0])
			per_speed.append(minimum)
		var worst := -1.0
		var worst_at := 0.0
		var any_none := false
		for i in per_speed.size():
			if float(per_speed[i]) < 0.0:
				any_none = true
				continue
			if float(per_speed[i]) > worst:
				worst = float(per_speed[i])
				worst_at = SPEEDS[i]
		if any_none:
			print("  %s -> %s: UNSOLVABLE at some speed" % [_kn(pair[0]), _kn(pair[1])])
		else:
			print("  %s -> %s: a fixed net gap of %.0f px covers every speed (worst at %.0f px/s)"
				% [_kn(pair[0]), _kn(pair[1]), worst, worst_at])

	print("")
	print("=== consecutive cactus chains: how many can share one jump? ===")
	for spd in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
		var top := RoadModules.real_cactus_top(55.0)
		var travel := RoadModules.clear_travel(spd, top)
		# Span available for the obstacle boxes once the horse's own box is paid.
		var span := travel - RoadModules.BODY_W
		var per := RoadModules.CACTUS_HIT_W + RoadModules.MIN_CLEAR
		var n := 0
		var used := 0.0
		while used + RoadModules.CACTUS_HIT_W <= span:
			used += RoadModules.CACTUS_HIT_W
			n += 1
			if used + per > span:
				break
			used += RoadModules.MIN_CLEAR
		print("  @%5.0f px/s: clear travel %.0f px -> at the 230 px floor, at most %d cactus(es) fit one jump"
			% [spd, travel, n])

	print("")
	print("=== the 'land between' requirement ===")
	print("  To touch down and re-launch between two hazards the gap must exceed")
	var airtime_frames := RoadModules.air_frames() + 1 # includes the ground-contact tick
	var airtime_seconds := float(airtime_frames) / 60.0
	print("  one full runtime airtime (%d frames = %.3f s)." % [
		airtime_frames, airtime_seconds])
	for spd in SPEEDS:
		var air_travel: float = airtime_seconds * spd
		print("  @%5.0f px/s: %.0f px of travel per airtime" % [spd, air_travel])
	get_tree().quit(0)


func _kn(k: int) -> String:
	return "cactus" if k == 0 else "flycow"


## Minimum NET clearance that is survivable, or -1.
func _min_net(k0: int, k1: int, spd: float) -> float:
	var bands := _survivable_bands(k0, k1, spd)
	if bands.is_empty():
		return -1.0
	var m := 1e9
	for b in bands:
		m = minf(m, float(b[0]))
	return m


## Every contiguous band of net clearances that is survivable, up to one module.
## Sampling every 10 px is plenty for a design constraint and keeps this fast.
func _survivable_bands(k0: int, k1: int, spd: float) -> Array:
	var bands := []
	var start := -1.0
	var last := -1.0
	var gap := 0.0
	while gap <= 1250.0:
		var ok := _pair_ok(k0, k1, gap, spd)
		if ok and start < 0.0:
			start = gap
		if not ok and start >= 0.0:
			bands.append([start, last])
			start = -1.0
		if ok:
			last = gap
		gap += 10.0
	if start >= 0.0:
		bands.append([start, last])
	return bands


func _pair_ok(k0: int, k1: int, net: float, spd: float) -> bool:
	var lead := 900.0
	var w0 := RoadModules.CACTUS_HIT_W if k0 == 0 else RoadModules.COW_W
	var w1 := RoadModules.CACTUS_HIT_W if k1 == 0 else RoadModules.COW_W
	# Hazard i's CENTRE, so that the net clearance between colliders is `net`.
	var c0 := lead
	var c1 := lead + w0 * 0.5 + net + w1 * 0.5
	var es := [_hz(k0, c0, 55.0), _hz(k1, c1, 55.0)]
	var score := 4000.0 if spd > 1300.0 else (2000.0 if spd > 1000.0 else 300.0)
	# No chaser: this isolates the hazard-pair requirement.
	var res := ModuleSolver.walk(es, ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, c1 + 460.0, spd, score, 20.0, false, false)
	return bool(res["ok"])


func _hz(k: int, world: float, vis: float) -> Dictionary:
	return {
		"kind": k,
		"world": world,
		"cactus_top": RoadModules.real_cactus_top(vis),
		"collider_w": RoadModules.real_cactus_w(vis) if k == 0 else RoadModules.COW_W,
	}

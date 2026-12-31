extends Node
## Derives the real SAFE GAP REGIONS for runs of 2 and 3 consecutive cacti.
##
## Read-only. The pair sweep showed only a narrow death band, so the section-3
## failures must come from RUNS of cacti rather than pairs. This measures the
## actual safe/unsafe gap regions so the modules can be spaced from evidence
## instead of from a guess about how a jump and a landing interact.

const SPEEDS := [300.0, 450.0, 600.0, 750.0, 900.0, 1050.0, 1200.0, 1350.0, 1500.0]


func _ready() -> void:
	for n in [2, 3]:
		print("")
		print("=== run of %d cacti: safe / unsafe NET gaps ===" % n)
		for spd in SPEEDS:
			var dead := _dead_net(n, spd, 52.0)
			var desc := "none (all gaps 0..700 safe)"
			if not dead.is_empty():
				desc = _ranges(dead)
			var top: float = RoadModules.real_cactus_top(52.0)
			print("  @%5.0f px/s clear_travel=%4.0f airtime_travel=%4.0f | dead: %s"
				% [spd, RoadModules.clear_travel(spd, top),
					RoadModules.air_frames() / 60.0 * spd, desc])

	print("")
	print("=== mixed heights (vis 52,55,58) run of 3 ===")
	for spd in SPEEDS:
		var dead := _dead_net(3, spd, 58.0)
		print("  @%5.0f px/s dead: %s" % [spd,
			"none" if dead.is_empty() else _ranges(dead)])

	print("")
	print("=== how big must a gap be to be LANDABLE at each speed? ===")
	# The smallest net gap at which a run of 3 cacti is survivable by landing
	# between them (rather than by spanning all three).
	for spd in SPEEDS:
		var g := 0.0
		var found := -1.0
		while g <= 1400.0:
			if _run_ok(3, g, spd, 52.0):
				found = g
				break
			g += 10.0
		print("  @%5.0f px/s : first survivable uniform net gap = %s"
			% [spd, ("%.0f px" % found) if found >= 0.0 else "NONE up to 1400"])
	get_tree().quit(0)


## Net gaps (multiples of 10 px) at which a uniform run of `n` cacti is NOT
## survivable.
func _dead_net(n: int, spd: float, vis: float) -> Array:
	var out := []
	var g := 0.0
	while g <= 700.0:
		if not _run_ok(n, g, spd, vis):
			out.append(g)
		g += 10.0
	return out


func _ranges(vals: Array) -> String:
	var s := ""
	var start: float = -1.0
	var prev: float = -1e9
	for v in vals:
		var f: float = float(v)
		if start < 0.0:
			start = f
		elif f - prev > 10.5:
			s += "%.0f..%.0f " % [start, prev]
			start = f
		prev = f
	if start >= 0.0:
		s += "%.0f..%.0f" % [start, prev]
	return s


func _run_ok(n: int, net: float, spd: float, vis: float) -> bool:
	var w: float = RoadModules.real_cactus_w(vis)
	var haz := []
	var x: float = RoadModules.PLAYER_X + spd * 1.4
	for i in n:
		haz.append({
			"kind": 0,
			"world": x + w * 0.5,
			"cactus_top": RoadModules.real_cactus_top(vis),
			"collider_w": w,
		})
		x += w + net
	var endw: float = x + 300.0
	var score := 300.0
	if spd >= 1000.0:
		score = 2000.0
	elif spd >= 600.0:
		score = 900.0
	var r := ModuleSolver.walk(haz, ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, endw, spd, score, 20.0, false, false)
	return bool(r["ok"])

extends Node
## Diagnostic for the open questions left by `module_acceptance.gd`.
##
## Read-only. Answers four things with numbers instead of assumptions:
##   1. Are the section-3 failures caused by the CHASER, or by the modules alone?
##   2. What is the REAL cactus->cactus death band, measured with the true
##      collider widths rather than a nominal one?
##   3. How many ordered module pairs are unsolvable at a given speed, i.e. how
##      much work does the seam filter actually have to do?
##   4. Is the chaser ever the deciding factor, and can the solver always jump it?

func _ready() -> void:
	_q1_without_chaser()
	_q2_death_band()
	_q3_pair_matrix()
	_q4_chaser()
	get_tree().quit(0)


func _score_for_speed(spd: float) -> float:
	if spd < 600.0:
		return 300.0
	if spd < 1000.0:
		return 900.0
	if spd < 1300.0:
		return 2000.0
	return 4000.0


func _hz(kind: int, world: float, vis: float) -> Dictionary:
	return {
		"kind": kind,
		"world": world,
		"cactus_top": RoadModules.real_cactus_top(vis),
		"collider_w": RoadModules.real_cactus_w(vis) if kind == 0 else RoadModules.COW_W,
	}


## Place a second cactus so the TRUE net clearance from the first is `net`.
func _pair_at_net(lead: float, vis0: float, vis1: float, net: float) -> Array:
	var w0 := RoadModules.real_cactus_w(vis0)
	var w1 := RoadModules.real_cactus_w(vis1)
	return [
		_hz(0, lead, vis0),
		_hz(0, lead + w0 * 0.5 + net + w1 * 0.5, vis1),
	]


# ------------------------------------------------------------------ 1
func _q1_without_chaser() -> void:
	print("=== Q1: module solvability WITHOUT the chaser ===")
	var speeds := [300.0, 450.0, 600.0, 800.0, 1000.0, 1200.0, 1350.0, 1500.0]
	var entries := [RoadModules.ENTRY_STANDING, RoadModules.ENTRY_JUMP_HELD,
		RoadModules.ENTRY_CROUCH_HELD]
	var bad := []
	var n := 0
	for m in RoadModules.catalog():
		for spd in speeds:
			for ent in entries:
				n += 1
				var lay := RoadModules.layout(m, 0.0, spd)
				var origin: float = RoadModules.PLAYER_X + spd * 1.4
				var hz := []
				for e in lay:
					hz.append(_hz(int(e["kind"]), origin + float(e["world"]),
						float(e["vis"])))
				var endw: float = origin + float(lay[-1]["world"]) + 300.0 \
					if not lay.is_empty() else origin + 300.0
				var r := ModuleSolver.walk(hz, ModuleSolver.seed_entry(ent),
					RoadModules.PLAYER_X, endw, spd, _score_for_speed(spd), 20.0,
					false, false)
				if not bool(r["ok"]):
					bad.append("%s @%.0f %s" % [String(m["name"]), spd, ent])
	print("  %d cases, %d UNSOLVABLE without the chaser" % [n, bad.size()])
	if not bad.is_empty():
		print("  %s" % str(bad.slice(0, 12)))

	# Now the same sweep WITH the chaser, at several phases, to see how much of
	# the remaining difficulty is the chaser's.
	print("")
	print("  with the chaser (phase = its x at the start):")
	for phase in [-50.0, 100.0, 250.0, 380.0, 600.0]:
		var badc := 0
		var totc := 0
		for m in RoadModules.catalog():
			for spd in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
				for ent in entries:
					totc += 1
					var lay := RoadModules.layout(m, 0.0, spd)
					var origin: float = RoadModules.PLAYER_X + spd * 1.4
					var hz := []
					for e in lay:
						hz.append(_hz(int(e["kind"]), origin + float(e["world"]),
							float(e["vis"])))
					var endw: float = origin + float(lay[-1]["world"]) + 300.0 \
						if not lay.is_empty() else origin + 300.0
					var r := ModuleSolver.walk(hz, ModuleSolver.seed_entry(ent),
						RoadModules.PLAYER_X, endw, spd, _score_for_speed(spd),
						12.0, false, true, ModuleSolver.SLACK_FRAMES,
						ModuleSolver.SLACK_Y, true, phase, 3000.0)
					if not bool(r["ok"]):
						badc += 1
		print("    chaser_x=%6.0f : %d/%d unsolvable (%.1f%%)"
			% [phase, badc, totc, 100.0 * badc / totc])


# ------------------------------------------------------------------ 2
func _q2_death_band() -> void:
	print("")
	print("=== Q2: the REAL cactus->cactus death band (true collider widths) ===")
	for spd in [300.0, 400.0, 500.0, 600.0, 900.0, 1200.0]:
		var dead := []
		var net := 0.0
		while net <= 400.0:
			var hz := _pair_at_net(900.0, 55.0, 55.0, net)
			var r := ModuleSolver.walk(hz, ModuleSolver.seed_standing(),
				RoadModules.PLAYER_X, 900.0 + 700.0, spd, _score_for_speed(spd),
				20.0, false, false)
			if not bool(r["ok"]):
				dead.append(net)
			net += 5.0
		var s := "none"
		if not dead.is_empty():
			s = "%.0f..%.0f px" % [dead[0], dead[dead.size() - 1]]
		print("  @%5.0f px/s : dead net range = %s  (%d/%d samples rejected)"
			% [spd, s, dead.size(), 81])
	print("  FLoor is %.0f px." % RoadModules.MIN_CLEAR)


# ------------------------------------------------------------------ 3
func _q3_pair_matrix() -> void:
	print("")
	print("=== Q3: how many ordered module pairs are unsolvable per speed ===")
	var cat := RoadModules.catalog()
	for spd in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
		var pairs := 0
		var bad := 0
		var bad_names := []
		for a in cat:
			for b in cat:
				if (a["obstacles"] as Array).is_empty() \
						or (b["obstacles"] as Array).is_empty():
					continue
				pairs += 1
				var prev_k := int(((a["obstacles"] as Array)[-1] as Dictionary)["k"])
				var next_k := int(((b["obstacles"] as Array)[0] as Dictionary)["k"])
				var origin: float = RoadModules.PLAYER_X + spd * 1.4
				var haz := []
				var la := RoadModules.layout(a, origin, spd)
				for e in la:
					haz.append(_hz(int(e["kind"]), float(e["world"]), float(e["vis"])))
				var right: float = float(la[-1]["right"])
				var lb := RoadModules.layout(b, right + RoadModules.net_clear(
					prev_k, next_k, spd, 0.0, 0.0, false), spd)
				for e in lb:
					haz.append(_hz(int(e["kind"]), float(e["world"]), float(e["vis"])))
				var endw: float = float(lb[-1]["world"]) + 320.0
				var r := ModuleSolver.walk(haz, ModuleSolver.seed_standing(),
					RoadModules.PLAYER_X, endw, spd, _score_for_speed(spd), 20.0,
					false, false)
				if not bool(r["ok"]):
					bad += 1
					if bad_names.size() < 5:
						bad_names.append("%s->%s" % [String(a["name"]),
							String(b["name"])])
		print("  @%5.0f px/s : %d/%d pairs unsolvable (%.1f%%)  %s"
			% [spd, bad, pairs, 100.0 * bad / maxf(pairs, 1), str(bad_names)])


# ------------------------------------------------------------------ 4
func _q4_chaser() -> void:
	print("")
	print("=== Q4: can the chaser always be jumped, and when does it decide? ===")
	# No hazards at all: the player only has to cope with the chaser sweeping.
	var survived := 0
	var total := 0
	for phase in [-50.0, 0.0, 100.0, 200.0, 300.0, 380.0, 500.0]:
		for spd in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
			for age in [0.0, 1000.0, 3000.0]:
				total += 1
				var r := ModuleSolver.walk([], ModuleSolver.seed_standing(),
					RoadModules.PLAYER_X, RoadModules.PLAYER_X + 2600.0, spd,
					_score_for_speed(spd), 5.4, false, true,
					ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y, true, phase, age)
				if bool(r["ok"]):
					survived += 1
	print("  chaser only, no hazards: %d/%d survive" % [survived, total])
	# With the chaser seeded exactly on the player.
	for phase in [340.0, 360.0, 380.0, 400.0]:
		var r := ModuleSolver.walk([], ModuleSolver.seed_standing(),
			RoadModules.PLAYER_X, RoadModules.PLAYER_X + 1500.0, 900.0, 3000.0,
			12.0, false, true, ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y,
			true, phase, 3000.0)
		print("  chaser parked at x=%.0f, no hazards: %s"
			% [phase, "survives" if bool(r["ok"]) else "DIES"])

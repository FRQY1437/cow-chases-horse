extends Node
## Counts WHY the director's seam filter rejects a module: budget vs solvability.
##
## Read-only. Needed because an 83% connector rate could come from either the
## pressure budget being too tight for multi-hazard modules, or from the reachability
## check failing at the current chaser phase. Those need opposite fixes.

func _ready() -> void:
	var d := SpawnDirector.new()
	d.configure(1000 + 7)
	d.reset(0.0, 300.0)
	d.set_elapsed(0.0)
	d.set_chaser_state(false, -50.0, 0.0)

	var budget_rej := 0
	var solve_rej := 0
	var accepted := 0
	var module_meta := []
	for m in RoadModules.catalog():
		var haz := d._build_hazards(m, 900.0, 300.0, 1.0)
		var cost := 0.0
		for h in haz:
			cost += float(h["cost"])
		module_meta.append({
			"name": String(m["name"]), "n": haz.size(), "cost": cost,
			"tail": float(m["tail"]),
		})
	print("=== module hazard counts and costs ===")
	for x in module_meta:
		print("  %-18s hazards=%d cost=%.1f tail=%.2fs" % [x["name"], int(x["n"]),
			float(x["cost"]), float(x["tail"])])

	# Drive a real run and classify each rejection.
	var dist := 0.0
	var spd := 300.0
	var score := 0.0
	var t := 0.0
	var steps := 0
	var chaser_on := false
	var chaser_ms := 0.0
	var chaser_x := -50.0
	var live_threats: Array = []
	# Re-implement `_place_one`'s decision loop so rejections can be classified.
	d._plan(0.0)
	while steps < 60 * 60:
		steps += 1
		t += 1.0 / 60.0
		spd = RoadModules.advance_speed(spd, score, 1.0 / 60.0)
		score += 1.0
		dist += spd / 60.0
		if t >= WorldScroller.COW_START_DELAY and not chaser_on:
			chaser_on = true
			chaser_ms = 0.0
			chaser_x = -50.0
		if chaser_on:
			chaser_ms += 1000.0 / 60.0
			chaser_x = RoadModules.chaser_step(chaser_x, spd, 1.0 / 60.0)
		d.set_context(spd, score)
		d.set_elapsed(t)
		d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
		SpawnSimHelpers.retire_expired(d, live_threats, dist)
		var event: Dictionary = d.poll(dist, spd, score)
		SpawnSimHelpers.track_emission(live_threats, event)
		# Classify every module the planner would consider at the next seam.
		if d._queue.size() < 4:
			continue
	for m in d.module_sequence:
		if bool(m["forced"]):
			continue

	# Direct classification on a fresh director, calling the same internals.
	var e := SpawnDirector.new()
	e.configure(1000 + 7)
	e.reset(0.0, 300.0)
	e.set_elapsed(12.0)
	e.set_context(900.0, 720.0)
	e.set_chaser_state(true, 200.0, 3000.0)
	e._distance_now = 4000.0
	e._cursor = 4000.0 + 900.0 * e.lead_time(900.0)
	var start := e._cursor
	for m in RoadModules.catalog():
		var haz := e._build_hazards(m, start, 900.0, 1.0)
		var cand := haz.duplicate()
		var over := e._over_budget(cand)
		var solv := e._verify_sequence(cand, 900.0, 720.0, e._entry_hint, false)
		if over:
			budget_rej += 1
		elif not solv:
			solve_rej += 1
		else:
			accepted += 1
	print("")
	print("=== first-module classification at 900 px/s, chaser live ===")
	print("  accepted            : %d" % accepted)
	print("  rejected by BUDGET  : %d" % budget_rej)
	print("  rejected by SOLVER  : %d" % solve_rej)
	get_tree().quit(0)

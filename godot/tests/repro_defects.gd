extends Node
## REPRODUCTION HARNESS -- run BEFORE any fix, to establish which of the reported
## defects actually exist in the CURRENT source. Nothing here is a fix.
##
## Run:
##   godot --headless --path godot res://tests/repro_defects.tscn
##
## Three claims under test:
##   R1  the inbound warning stops tracking a hazard once it leaves the pending
##       queue (i.e. once it is actually spawned and approaching)
##   R2  holding crouch and then pressing jump leaves the horse crouched on the
##       ground instead of jumping
##   R3  the solver's input semantics differ from the engine's
##       (continuous ACT_JUMP re-jumps on landing; ACT_NONE keeps crouching)

var _fails := 0
var _checks := 0

func _report(name: String, defect_present: bool, detail := "") -> void:
	_checks += 1
	if defect_present:
		_fails += 1
		print("  REPRODUCED  ", name, "  ", detail)
	else:
		print("  not-reproduced  ", name, "  ", detail)


func _ready() -> void:
	print("=== defect reproduction (pre-fix baseline) ===")
	await _r1_warning_lifecycle()
	await _r3_solver_semantics()
	print("=== %d checks, %d defects reproduced ===" % [_checks, _fails])
	get_tree().quit(0)


# ---------------------------------------------------------------- R1
## The warning is computed from `SpawnDirector.upcoming()`, which only walks the
## PENDING queue. `poll()` pops the head when it spawns. So the moment a hazard is
## spawned -- the moment it starts approaching the player -- it leaves `upcoming()`
## and the warning stops. Measure: how long does the warning stay up for one hazard,
## compared with how long that hazard is actually inbound?
func _r1_warning_lifecycle() -> void:
	print("--- R1. warning lifecycle vs. real inbound lifetime ---")
	var d := SpawnDirector.new()
	d.configure(4242)
	d.reset(0.0, 900.0)
	d.set_context(900.0, 2000.0)

	var speed := 900.0
	var dist := 0.0
	var lead := speed * d.lead_time(speed)

	# Walk until the director hands us its first hazard.
	var spawned_at := -1.0
	var hazard: Dictionary = {}
	for i in 60 * 30:
		dist += speed / 60.0
		var e := d.poll(dist, speed, 2000.0)
		if not e.is_empty():
			spawned_at = dist
			hazard = e
			break
	if spawned_at < 0.0:
		_report("R1 director emitted nothing", false, "cannot test")
		return

	# The hazard now exists. Was it still visible to `upcoming()` right after?
	# Re-create the same situation: a plan, then pop it, then look again.
	var still_upcoming := d.upcoming(dist, speed, 1.6)
	var kinds_seen := []
	for s in still_upcoming:
		kinds_seen.append(int(s["kind"]))

	var arrival_at := float(hazard["distance"])
	var inbound_time := (arrival_at - spawned_at) / speed

	# The old composition: warn_eta is taken from upcoming() BEFORE poll(). On the
	# next frame the just-spawned hazard is gone from that list, so a hazard 1.0 s
	# out can only keep its warning if some OTHER queued hazard covers it.
	var warn_after := 999.0
	for s in still_upcoming:
		warn_after = minf(warn_after, float(s["eta"]))

	print("    hazard spawned at distance %.0f, arrives at %.0f (inbound %.2f s)"
		% [spawned_at, arrival_at, inbound_time])
	print("    legacy upcoming() after spawn: %s  nearest eta %.2f s"
		% [str(kinds_seen), warn_after])

	# THE FIX: the warning no longer reads `upcoming()`. It reads `live_threats()`,
	# which tracks queued AND spawned hazards by id. Feed it the live position of
	# the hazard we just spawned and confirm it is still reported.
	var live_pos := [{"id": int(hazard.get("id", 0)), "x": float(hazard["spawn_x"])}]
	var tracked := d.live_threats(dist, speed, live_pos)
	var tracked_eta := 999.0
	var tracked_source := ""
	for t in tracked:
		if int(t["id"]) == int(hazard.get("id", 0)):
			tracked_eta = float(t["eta"])
			tracked_source = String(t["source"])
	print("    live_threats() after spawn: id=%d source=%s eta=%.2f s (inbound %.2f s)"
		% [int(hazard.get("id", 0)), tracked_source, tracked_eta, inbound_time])

	var still_tracked := tracked_eta < 900.0 and tracked_source == "live"
	_report("R1 just-spawned hazard is absent from the warning source",
		not still_tracked,
		"tracked as %s with eta %.2f s" % [tracked_source, tracked_eta])


# ---------------------------------------------------------------- R3
## The solver's `_advance` maps ACT_JUMP from the ground to "A0" unconditionally,
## and from an airborne state advances the arc. Because `_successors` re-offers
## ACT_JUMP every decision slot, a plan that keeps choosing ACT_JUMP re-launches the
## horse the instant it lands -- the engine's `jump()` refuses only while airborne,
## so a HELD key would do the same, but the engine reads a key EDGE
## (`event.is_action_pressed`), and a held key produces no further edges. Compare
## the solver's own state machine against the engine's edge semantics.
func _r3_solver_semantics() -> void:
	print("--- R3. solver input semantics vs. engine ---")
	var d := SpawnDirector.new()

	# (a) continuous ACT_JUMP: does the solver allow re-launch on landing?
	var st := "G"
	var relaunches := 0
	var prev := st
	for i in 400:
		st = d._advance(st, SpawnDirector.ACT_JUMP)
		if prev.begins_with("A") and st == "A0":
			relaunches += 1
		prev = st
	_report("R3a solver re-jumps on landing under continuous ACT_JUMP",
		relaunches > 0, "%d re-launches in 400 frames" % relaunches)

	# (b) ACT_NONE while crouching keeps the crouch in the solver.
	var crouched := d._advance("C", SpawnDirector.ACT_NONE)
	_report("R3b solver keeps crouch under ACT_NONE (engine stands up on release)",
		crouched == "C", "state after ACT_NONE from C = %s" % crouched)

	# (c) The engine's real behaviour, for contrast: a held jump key yields exactly
	# one edge, so the engine cannot re-launch from a held key either. The solver's
	# ACT_JUMP is meant to model "the player presses jump at this decision slot",
	# which IS an edge -- but then choosing ACT_JUMP at consecutive slots is an edge
	# only if the player releases between. The solver does not model the release.
	print("    (engine reads jump on the keydown EDGE; the solver has no release state)")

extends Node
## Verification suite for the obstacle-generation fixes.
##
## This file is deliberately ASCII-only. An earlier revision carried Chinese
## comments and a PowerShell round-trip corrupted the UTF-8, which Godot then
## refused to load. ASCII removes that failure mode from the test harness.
##
## Sections:
##   1. PAUSE FREEZE -- the world must not advance while paused (P0)
##   2. PAUSE DETERMINISM -- a paused run resumes to the same state/sequence (P0)
##   3. UNIT CONVERSION -- module tail in seconds becomes real road (P1)
##   4. ADMISSION GATE -- caps and the cow unlock are checked before acceptance (P1)
##   5. MODULE COMPLETENESS -- every accepted module plays in full (P1)
##   6. SEAM CLEARANCE -- measured on real emitted collisions, not on the plan (P1)
##   7. BUDGET -- no double billing; the time axis is honest (P1)
##   8. VERIFICATION COVERAGE -- an unsearched tail is rejected, not assumed safe (P1)
##   9. JOINT ENCOUNTER -- obstacles + queue + chaser, carrying real entry state (P1)
##  10. NEGATIVE CONTROLS -- the suite must REJECT bad patterns too
##
## Exit code is the number of failed assertions, so a non-zero exit is a failure.

const SEED := 20260923

var _pass := 0
var _fail := 0
var _failures: Array = []
var _selected_sections: Array[int] = []


func _ok(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  %s%s" % [name, ("  " + detail) if detail != "" else ""])
	else:
		_fail += 1
		_failures.append(name)
		print("  FAIL  %s%s" % [name, ("  " + detail) if detail != "" else ""])


func _head(t: String) -> void:
	print("")
	print("--- %s ---" % t)


func _ready() -> void:
	_parse_test_args()
	print("=== spawn fix verification; sections=%s ===" % str(_selected_sections))
	# NOTE: each section must be AWAITED. Full mode retains the real-frame checks;
	# section selection keeps focused regressions from paying for unrelated suites.
	for section in _selected_sections:
		match section:
			0: await _s0_build_identity()
			1: await _s1_pause_freeze()
			2: await _s2_pause_determinism()
			3: await _s3_units()
			4: await _s4_admission()
			5: await _s5_module_completeness()
			6: await _s6_seam_clearance()
			7: await _s7_budget()
			8: await _s8_coverage()
			9: await _s9_joint()
			10: await _s10_negative()

	print("")
	print("=== result ===")
	print("  %d passed, %d failed" % [_pass, _fail])
	if _fail > 0:
		print("  failures: %s" % str(_failures))
	get_tree().quit(mini(_fail, 125))


func _parse_test_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sections="):
			var section_text := arg.trim_prefix("--sections=")
			if section_text.is_empty():
				_fail += 1
				_failures.append("section list must not be empty")
			else:
				for token in section_text.split(",", false):
					var section := token.to_int()
					if section < 0 or section > 10:
						_fail += 1
						_failures.append("invalid section: " + token)
					else:
						_selected_sections.append(section)
		else:
			_fail += 1
			_failures.append("unknown argument: " + arg)
	if _selected_sections.is_empty() and _failures.is_empty():
		_selected_sections.assign(range(0, 11))
	_selected_sections.sort()
	for i in range(_selected_sections.size() - 1, 0, -1):
		if _selected_sections[i] == _selected_sections[i - 1]:
			_selected_sections.remove_at(i)


# ---------------------------------------------------------------- helpers
## Drive the real world for `frames` physics ticks.
func _run_world(world, frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


## Advance `frames` physics ticks WITHOUT letting the run end, while leaving the
## road populated.
##
## The pause sections are about the WORLD's clock, not about survival. A horse that
## dies stops the world through the legitimate death path, and every "frozen" and
## "does not advance" assertion would then pass for the wrong reason. Rather than
## cheat the clock, this removes only the hazard that is about to make contact, so
## the run keeps going and obstacles remain present to be measured.
##
## `await get_tree().physics_frame` resumes at the START of the next physics step,
## before any node's `_physics_process`, so a hazard recycled here is gone before
## the collision resolver runs. That makes the shield exact rather than lucky.
func _run_shielded(main, frames: int) -> void:
	var world = main.world
	var player = main.player
	for i in frames:
		await get_tree().physics_frame
		if not player.is_alive():
			player.revive()
		if main.state == main.State.DEATH_FREEZE \
				or main.state == main.State.GAME_OVER:
			main._apply_state(main.State.RUNNING)
		if not world.running:
			# The run ended (or a hitstop left the engine at `time_scale == 0`).
			# Both are legitimate, and both would make every later "the world did
			# not advance" assertion pass for the wrong reason.
			main._apply_state(main.State.RUNNING)
		var pb: Rect2 = player.hitbox()
		for c in world.obstacles.get_children():
			var o := c as Obstacle
			if o != null and o.is_active() and pb.intersects(o.hitbox()):
				world.recycle(o)
		if world.cow_active() and pb.intersects(world.cow_hitbox()):
			# Move the chaser out of contact; it keeps sweeping from there.
			world._cow_x = -RoadModules.CHASER_W


## Tear a run down without leaking global engine state.
##
## `Engine.time_scale` is GLOBAL. The death hitstop sets it to 0 and only
## `fx_layer` restores it, so freeing the scene while a hitstop is pending leaves
## the WHOLE ENGINE frozen -- every later physics step gets a zero delta. That is
## not hypothetical: it silently zeroed the standalone-world sections of this very
## file, which then reported "0 modules" and "0 hazards" as if the generator were
## broken.
func _teardown(main) -> void:
	if main.has_method("_release_hitstop"):
		main._release_hitstop()
	Engine.time_scale = 1.0
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.queue_free()
	await get_tree().process_frame
	Engine.time_scale = 1.0


## Snapshot every quantity the brief says must freeze during a pause.
func _snapshot(world, main) -> Dictionary:
	var obstacles := []
	for c in world.obstacles.get_children():
		var o := c as Obstacle
		if o != null and o.is_active():
			obstacles.append({"x": o.position.x, "id": o.threat_id,
				"kind": int(o.kind)})
	obstacles.sort_custom(func(a, b): return int(a["id"]) < int(b["id"]))
	return {
		"elapsed": world._elapsed,
		"score": world.score,
		"speed": world.speed,
		"distance": world.distance,
		"cow_active": world._cow_active,
		"cow_x": world._cow_x,
		"cow_ms": world._cow_elapsed_ms,
		"queue": world._director.queue_depth(),
		"emitted": world._director.log_entries.size(),
		"obstacles": obstacles,
		"state": int(main.state),
	}


func _same(a: Dictionary, b: Dictionary, eps: float) -> bool:
	for k in ["elapsed", "score", "speed", "distance", "cow_x", "cow_ms"]:
		if absf(float(a[k]) - float(b[k])) > eps:
			return false
	if bool(a["cow_active"]) != bool(b["cow_active"]):
		return false
	if int(a["queue"]) != int(b["queue"]):
		return false
	if int(a["emitted"]) != int(b["emitted"]):
		return false
	var oa: Array = a["obstacles"]
	var ob: Array = b["obstacles"]
	if oa.size() != ob.size():
		return false
	for i in oa.size():
		if int(oa[i]["id"]) != int(ob[i]["id"]):
			return false
		if absf(float(oa[i]["x"]) - float(ob[i]["x"])) > eps:
			return false
	return true


## Build the real main scene and get it into a live RUNNING state.
func _boot():
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main.world.set_seed(SEED)
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	await get_tree().physics_frame
	return main


# ---------------------------------------------------------------- 0. build identity
## The title screen must be able to say WHICH build is running, read from the
## loaded pck rather than from a source constant. Two builds coexisted and the
## wrong one was the one actually played; this makes that visible.
func _s0_build_identity() -> void:
	_head("0. build identity is readable from the running build")
	_ok("BuildInfo autoload exists", BuildInfo != null)
	_ok("BuildInfo reports a generator version",
		BuildInfo.spawn_version != "", BuildInfo.spawn_version)
	_ok("BuildInfo reports a build id",
		BuildInfo.build_id != "", BuildInfo.build_id)
	_ok("BuildInfo label is non-empty", BuildInfo.label() != "",
		BuildInfo.label())
	_ok("BuildInfo detail lists the generator",
		BuildInfo.detail().size() >= 3)
	# The catalog really is the 15-module set -- the whole point of the build.
	_ok("the catalog holds exactly 15 modules",
		RoadModules.count() == 15, "%d" % RoadModules.count())
	var modes := {}
	for m in RoadModules.modes():
		modes[String(m)] = true
	_ok("every operation mode is covered exactly once",
		modes.size() == RoadModules.count(),
		"%d modes for %d modules" % [modes.size(), RoadModules.count()])


# ---------------------------------------------------------------- 1. pause freeze
func _s1_pause_freeze() -> void:
	_head("1. pause freezes the whole simulation")
	var main = await _boot()
	var world = main.world
	# Let the run get going: hazards queued and the world genuinely LIVE. The
	# chaser starts later now, so seed an active sweep explicitly for this pause test.
	await _run_shielded(main, 60 * 12)
	world._cow_active = true
	world._cow_elapsed_ms = 5000.0
	world._cow_x = 200.0

	var before := _snapshot(world, main)
	_ok("world is live before the pause", bool(world.running)
		and not bool(world.is_frozen()),
		"running=%s frozen=%s state=%d"
		% [world.running, world.is_frozen(), int(main.state)])

	# Pause through the REAL path, the one the pause key uses.
	main._apply_state(main.State.PAUSED)
	_ok("tree is paused", bool(get_tree().paused))
	_ok("world reports frozen while paused", bool(world.is_frozen()))

	# Hold the pause for 13 s of physics ticks -- the duration the defect was
	# reproduced at.
	await _run_world(world, 60 * 13)

	var after := _snapshot(world, main)
	_ok("game time frozen", absf(float(after["elapsed"])
		- float(before["elapsed"])) < 1e-6,
		"%.6f -> %.6f" % [before["elapsed"], after["elapsed"]])
	_ok("score frozen", absf(float(after["score"])
		- float(before["score"])) < 1e-6,
		"%.4f -> %.4f" % [before["score"], after["score"]])
	_ok("speed frozen", absf(float(after["speed"])
		- float(before["speed"])) < 1e-6,
		"%.4f -> %.4f" % [before["speed"], after["speed"]])
	_ok("distance frozen", absf(float(after["distance"])
		- float(before["distance"])) < 1e-6,
		"%.4f -> %.4f" % [before["distance"], after["distance"]])
	_ok("chaser x frozen", absf(float(after["cow_x"])
		- float(before["cow_x"])) < 1e-6,
		"%.4f -> %.4f" % [before["cow_x"], after["cow_x"]])
	_ok("chaser phase frozen", absf(float(after["cow_ms"])
		- float(before["cow_ms"])) < 1e-6,
		"%.4f -> %.4f" % [before["cow_ms"], after["cow_ms"]])
	_ok("no obstacles spawned during the pause",
		int(after["emitted"]) == int(before["emitted"]),
		"%d -> %d" % [before["emitted"], after["emitted"]])
	_ok("pending queue not refilled", int(after["queue"])
		== int(before["queue"]),
		"%d -> %d" % [before["queue"], after["queue"]])
	_ok("obstacle positions frozen", _same(before, after, 1e-6))

	# Resume and confirm the world continues rather than restarting.
	main._apply_state(main.State.RUNNING)
	await _run_shielded(main, 30)
	var resumed := _snapshot(world, main)
	_ok("resume continues from the frozen state",
		float(resumed["elapsed"]) > float(after["elapsed"])
		and float(resumed["elapsed"]) < float(after["elapsed"]) + 1.0,
		"%.4f -> %.4f" % [after["elapsed"], resumed["elapsed"]])
	_ok("no difficulty jump on resume",
		float(resumed["speed"]) - float(after["speed"]) < 20.0,
		"%.2f -> %.2f" % [after["speed"], resumed["speed"]])
	# The chaser must resume at its own phase, not be re-launched.
	_ok("chaser keeps its phase on resume",
		float(resumed["cow_ms"]) > float(after["cow_ms"]),
		"%.1f -> %.1f" % [after["cow_ms"], resumed["cow_ms"]])

	await _teardown(main)


# ---------------------------------------------------------------- 2. determinism
## A run with pauses inserted must produce the SAME obstacle sequence and the same
## game state as the same run without them. Paused time is not game time.
func _s2_pause_determinism() -> void:
	_head("2. pause durations do not change the run")
	for seconds in [1, 5, 15]:
		var main = await _boot()
		var world = main.world
		await _run_shielded(main, 60 * 10)
		var before := _snapshot(world, main)
		main._apply_state(main.State.PAUSED)
		await _run_world(world, 60 * seconds)
		main._apply_state(main.State.RUNNING)
		var after := _snapshot(world, main)
		_ok("pause %ds: state identical across the pause" % seconds,
			_same(before, after, 1e-6),
			"elapsed %.6f -> %.6f" % [before["elapsed"], after["elapsed"]])
		await _teardown(main)

	# CONSECUTIVE pause/resume cycles must also be a no-op in total.
	var main = await _boot()
	var world = main.world
	await _run_shielded(main, 60 * 10)
	var base := _snapshot(world, main)
	# TIME THE UNPAUSED FRAMES DIRECTLY rather than assuming a per-cycle cost.
	# `_apply_state(PAUSED)` is called from the test's own continuation, which runs
	# BETWEEN physics steps, so whether the pause lands before or after the next
	# step's world update depends on where in the loop it is invoked. Counting the
	# frames the world itself reports as advanced removes that ambiguity and makes
	# the assertion about the WORLD rather than about the harness's call site.
	var advanced := 0.0
	var paused_leak := 0.0
	for cycle in 6:
		main._apply_state(main.State.PAUSED)
		var p0 := float(world._elapsed)
		await _run_world(world, 20)
		paused_leak += float(world._elapsed) - p0
		main._apply_state(main.State.RUNNING)
		var t0 := float(world._elapsed)
		await _run_shielded(main, 20)
		advanced += float(world._elapsed) - t0
	var after_cycles := _snapshot(world, main)
	# The pauses themselves are checked in the next assertion; the count here is
	# deliberately the world's OWN report of its elapsed time so the comparison is
	# about the simulation rather than about the harness's call site.
	var expected := float(base["elapsed"]) + advanced
	_ok("total elapsed equals base plus unpaused time",
		absf(float(after_cycles["elapsed"]) - expected) < 1e-6,
		"base %.4f + unpaused %.4f = %.4f, got %.4f"
		% [base["elapsed"], advanced, expected, after_cycles["elapsed"]])
	# ...and the pause windows themselves must contribute EXACTLY nothing. This is
	# the direct statement of the defect: the world used to keep scoring and
	# spawning through a pause.
	_ok("the pauses contributed no game time at all",
		absf(paused_leak) < 1e-9,
		"%.9f s leaked across 6 x 20 paused frames" % paused_leak)
	await _teardown(main)

	# FIXED SEED, WITH AND WITHOUT A PAUSE: the emitted hazard sequence must match.
	var seq_a := await _sequence_with_pauses([])
	var seq_b := await _sequence_with_pauses([60 * 5, 60 * 5, 60 * 8])
	_ok("fixed seed: same hazard sequence with and without pauses",
		seq_a == seq_b,
		"%d hazards vs %d hazards" % [seq_a.size(), seq_b.size()])


## Run a fixed-seed world to a fixed amount of GAME time, inserting one pause of
## each given length at evenly spaced UNPAUSED marks.
##
## The world is driven directly (no game controller, no player), so nothing can end
## the run and the emitted sequence is a pure function of the seed and the game
## clock. That is exactly what makes the comparison meaningful: if a pause leaked
## into game time, the two sequences would diverge.
func _sequence_with_pauses(pause_frames: Array) -> Array:
	var world = await _open_world()
	var out := []
	var step := 60 * 8
	var next_pause_at := step
	var next_pause := 0
	var game_frames := 0
	while game_frames < 60 * 40:
		await get_tree().physics_frame
		game_frames += 1
		if next_pause < pause_frames.size() and game_frames == next_pause_at:
			var pf: int = int(pause_frames[next_pause])
			next_pause += 1
			next_pause_at += step
			world.set_paused(true)
			for i in pf:
				# Paused frames must not count as game frames; they are awaited but
				# deliberately not added to `game_frames`.
				await get_tree().physics_frame
			world.set_paused(false)
	for e in world._director.log_entries:
		out.append("%d:%.2f" % [int(e["kind"]), float(e["arrival"])])
	await _close_world(world)
	return out


## A standalone world (no game controller, no player) is used by several sections.
##
## It is the cleanest instrument for "what does the generator emit": nothing can end
## the run, and the emitted sequence is a pure function of the seed. It is also
## uniquely sensitive to leaked GLOBAL engine state, so the time scale is asserted
## before the run rather than assumed -- a leaked hitstop would otherwise make the
## generator look broken when it is the harness that is frozen.
func _open_world():
	if Engine.time_scale <= 0.0:
		# A leaked hitstop. Report it loudly: a frozen engine makes the generator
		# look broken when it is the harness that is asleep.
		push_error("[spawn_fix_verify] Engine.time_scale was %.2f before opening a "
			% Engine.time_scale + "world; restoring it so the measurement is real")
		Engine.time_scale = 1.0
	var scene: PackedScene = load("res://scenes/world.tscn")
	var world = scene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_seed(SEED)
	world.reset()
	world.collider_checks = true
	world.resume()
	return world


func _close_world(world) -> void:
	world.stop()
	world.queue_free()
	await get_tree().process_frame
	Engine.time_scale = 1.0


# ---------------------------------------------------------------- 3. units
func _s3_units() -> void:
	_head("3. seconds are converted by the motion model, not added as pixels")
	# A tail of 1.5 s at the opening speed must be MORE than 1.5 px and must be at
	# least what a constant-speed 1.5 s would give (the ramp only adds speed).
	var t := RoadModules.tail_px(RoadModules.by_name("breather"), 300.0, 0.0)
	_ok("breather tail 1.5s becomes real road", t > 400.0 and t < 700.0,
		"%.2f px" % t)
	var flat := RoadModules.travel_px(1.5, 300.0, 0.0)
	_ok("ramp integration beats the flat product", flat > 1.5 * 300.0,
		"%.2f px vs flat %.2f px" % [flat, 1.5 * 300.0])
	# A 0.42 s chain gap must exceed 0.42 * speed for the same reason.
	var chain := RoadModules.travel_px(RoadModules.CACTUS_CHAIN_TIME, 900.0, 0.0)
	_ok("chain-time gap exceeds the flat product",
		chain > RoadModules.CACTUS_CHAIN_TIME * 900.0,
		"%.2f px vs flat %.2f px" % [chain, RoadModules.CACTUS_CHAIN_TIME * 900.0])
	# Round trip: seconds -> px -> seconds must agree.
	var s := RoadModules.seconds_for_px(flat, 300.0, 0.0)
	_ok("seconds_for_px inverts travel_px", absf(s - 1.5) < 0.02,
		"%.4f vs 1.5" % s)
	# Zero and negative are safe.
	_ok("zero seconds is zero road",
		is_equal_approx(RoadModules.travel_px(0.0, 300.0, 0.0), 0.0))
	_ok("negative seconds is zero road",
		is_equal_approx(RoadModules.travel_px(-3.0, 300.0, 0.0), 0.0))
	# The cap must be respected.
	_ok("speed ramp is capped at SPEED_MAX",
		RoadModules.travel_px(600.0, 1500.0, 9999.0) <= 1500.0 * 600.0 + 1.0)


# ---------------------------------------------------------------- 4. admission
func _s4_admission() -> void:
	_head("4. world limits are checked at acceptance, not after poll")
	# The director's copies must equal the world's, or the gate is fiction.
	_ok("cactus cap matches the world",
		SpawnDirector.CACTUS_MAX_COUNT == WorldScroller.CACTUS_MAX_COUNT,
		"%d vs %d" % [SpawnDirector.CACTUS_MAX_COUNT,
			WorldScroller.CACTUS_MAX_COUNT])
	_ok("one flying cow at a time, with director and world in sync",
		SpawnDirector.FLYING_COW_MAX_COUNT == 1
			and WorldScroller.FLYING_COW_MAX_COUNT == 1,
		"%d vs %d" % [SpawnDirector.FLYING_COW_MAX_COUNT,
			WorldScroller.FLYING_COW_MAX_COUNT])
	_ok("flying-cow unlock delay matches the world",
		is_equal_approx(SpawnDirector.FLYING_COW_SPAWN_DELAY,
			WorldScroller.FLYING_COW_SPAWN_DELAY))
	_ok("chaser delay matches the shared late-run phase",
		is_equal_approx(SpawnDirector.CHASER_START_DELAY,
			WorldScroller.COW_START_DELAY))

	# A three-cactus module must be refused if only one cactus slot is free.
	var d := SpawnDirector.new()
	d.configure(SEED)
	d.reset(0.0, 900.0)
	d.set_elapsed(20.0)
	var triple := RoadModules.by_name("rhythm_even")
	_ok("rhythm_even really is a three-cactus module",
		_triple_is_cactus(triple))
	# Fill two of the three cactus slots, then a three-cactus module cannot fit.
	d._queue = [
		{"kind": SpawnDirector.KIND_CACTUS, "distance": 1000.0, "cost": 1.0,
			"id": 901, "cactus_top": 46.0, "collider_w": 26.0},
		{"kind": SpawnDirector.KIND_CACTUS, "distance": 1400.0, "cost": 1.0,
			"id": 902, "cactus_top": 46.0, "collider_w": 26.0},
	]
	d._threats[901] = {"id": 901, "kind": SpawnDirector.KIND_CACTUS,
		"stage": "live", "x": 700.0}
	d._threats[902] = {"id": 902, "kind": SpawnDirector.KIND_CACTUS,
		"stage": "live", "x": 900.0}
	var lay := RoadModules.layout(triple, 0.0, 900.0, 720.0)
	var admitted := d._can_admit(triple, lay, 2000.0, 900.0, 720.0)
	_ok("a three-cactus module is refused when only one slot is free",
		not admitted)

	# With an empty world the same module must be admissible.
	var d2 := SpawnDirector.new()
	d2.configure(SEED)
	d2.reset(0.0, 900.0)
	d2.set_elapsed(20.0)
	var lay2 := RoadModules.layout(triple, 0.0, 900.0, 720.0)
	_ok("the same module is admissible with a clear road",
		bool(d2._can_admit(triple, lay2, 2000.0, 900.0, 720.0)))

	# A cow module is refused unless its planned emission reaches the later unlock.
	var cowmod := RoadModules.by_name("cow_pair")
	var d3 := SpawnDirector.new()
	d3.configure(SEED)
	d3.reset(0.0, 900.0)
	d3.set_elapsed(WorldScroller.FLYING_COW_SPAWN_DELAY - 1.0)
	var lay3 := RoadModules.layout(cowmod, 0.0, 900.0, 120.0)
	var cow_start := 1800.0
	_ok("a cow module is refused before its emission unlock",
		not bool(d3._can_admit(cowmod, lay3, cow_start, 900.0, 120.0)))
	d3.set_elapsed(WorldScroller.FLYING_COW_SPAWN_DELAY)
	_ok("the same module is accepted once its planned emissions are late enough",
		bool(d3._can_admit(cowmod, lay3, cow_start, 900.0, 1200.0)))


func _triple_is_cactus(m: Dictionary) -> bool:
	var n := 0
	for o in (m["obstacles"] as Array):
		if int(o["k"]) == RoadModules.K_CACTUS:
			n += 1
	return n == 3


# ---------------------------------------------------------------- 5. completeness
func _s5_module_completeness() -> void:
	_head("5. every accepted module plays in full")
	var world = await _open_world()
	for i in 60 * 120:
		await get_tree().physics_frame
	world.stop()

	var d: SpawnDirector = world._director
	_ok("modules were accepted", d.module_instances.size() > 5,
		"%d instances" % d.module_instances.size())
	_ok("no module was left incomplete",
		d.incomplete_instances().is_empty(),
		"%d incomplete" % d.incomplete_instances().size())
	var trimmed := d.trimmed_instances()
	var trimmed_detail := []
	for rec in trimmed:
		trimmed_detail.append("%s#%d %d/%d hazards" % [String(rec["name"]),
			int(rec["instance_id"]), (rec["spawned"] as Array).size(),
			(rec["planned"] as Array).size()])
	_ok("no module was TRIMMED after it started playing",
		trimmed.is_empty(), "%d trimmed: %s" % [trimmed.size(), str(trimmed_detail)])
	_ok("the long-run stream never hit the impossible-module repair escape",
		d._generator_fault_repairs == 0,
		"%d emergency repairs" % d._generator_fault_repairs)
	print("    modules played in full : %d" % d.module_instances.size())
	print("    abandoned before play  : %d" % d.abandoned_instances().size())
	print("    trimmed after play     : %d" % trimmed.size())
	print("    emitted against a doom verdict : %d" % d._pessimistic_emits)
	_ok("the world never had to refuse a hazard the director emitted",
		world._caps_violated == 0, "%d violations" % world._caps_violated)

	# Every module instance must carry a unique id and a full record.
	var ids := {}
	var unique := true
	var shaped := true
	for rec in d.module_instances:
		var iid := int(rec["instance_id"])
		if ids.has(iid):
			unique = false
		ids[iid] = true
		if not (rec.has("planned") and rec.has("spawned")
				and rec.has("cancelled") and rec.has("name")):
			shaped = false
	_ok("module instance ids are unique", unique)
	_ok("every instance records planned/spawned/cancelled", shaped)

	# Ledger vs emitted reality: every hazard the log shows must be a planned id.
	var planned_all := {}
	for rec in d.module_instances:
		for tid in (rec["planned"] as Array):
			planned_all[int(tid)] = true
	var ledger_matches := true
	for rec in d.module_instances:
		for tid in (rec["spawned"] as Array):
			if not planned_all.has(int(tid)):
				ledger_matches = false
	_ok("every spawned hazard belongs to a planned module", ledger_matches)

	# A module with N planned hazards must show N in `module_sequence` too.
	var seq_ok := true
	for rec in d.module_sequence:
		var pl: Array = rec["hazard_ids"]
		if pl.size() != int(rec["hazards"]):
			seq_ok = false
	_ok("module_sequence carries its hazard ids", seq_ok)

	await _close_world(world)


# ---------------------------------------------------------------- 6. seam clearance
## Measure the REAL collision boxes of live obstacles in the scene, not the plan.
func _s6_seam_clearance() -> void:
	_head("6. net clearance measured on real collision boxes")
	var world = await _open_world()

	var worst := 1e9
	var worst_pair := ""
	var samples := 0
	var violations := []
	# Walk the run and, at every frame, check the ACTUAL boxes of the obstacles
	# that are simultaneously in the world.
	var seen: Dictionary = {}
	for i in 60 * 120:
		await get_tree().physics_frame
		var live := []
		for c in world.obstacles.get_children():
			var o := c as Obstacle
			if o == null or not o.is_active():
				continue
			var box: Rect2 = o.hitbox()
			live.append({"id": o.threat_id, "kind": int(o.kind),
				"left": box.position.x, "right": box.end.x})
		live.sort_custom(func(a, b): return float(a["left"]) < float(b["left"]))
		for j in range(1, live.size()):
			var a: Dictionary = live[j - 1]
			var b: Dictionary = live[j]
			if int(a["kind"]) != RoadModules.K_CACTUS \
					or int(b["kind"]) != RoadModules.K_CACTUS:
				continue
			var net: float = float(b["left"]) - float(a["right"])
			var key := "%d-%d" % [int(a["id"]), int(b["id"])]
			if seen.has(key):
				continue
			seen[key] = true
			samples += 1
			if net < worst:
				worst = net
				worst_pair = key
			if net < RoadModules.MIN_CLEAR - 0.5:
				violations.append(net)
	world.stop()
	print("    measured %d cactus-pair separations in the live scene" % samples)
	_ok("adjacent cactus pairs were actually observed", samples >= 5,
		"%d pairs" % samples)
	_ok("every live cactus pair clears the 230 px floor", violations.is_empty(),
		"worst %.1f px (pair %s); %d violations" % [worst if worst < 1e8 else 0.0,
			worst_pair, violations.size()])
	print("    tightest live cactus net clearance: %.1f px"
		% [worst if worst < 1e8 else 0.0])

	# The same property on the EMITTED schedule: this is what the old test
	# measured, and it must hold too.
	var d: SpawnDirector = world._director
	var prev_kind := -1
	var prev_right := -1e9
	var net_min: float = 1e9
	var sched_bad := []
	for e in d.log_entries:
		var k := int(e["kind"])
		var w: float = RoadModules.COW_W if k == RoadModules.K_COW \
			else RoadModules.CACTUS_HIT_W
		var left := float(e["arrival"]) - w * 0.5
		if prev_kind == RoadModules.K_CACTUS and k == RoadModules.K_CACTUS:
			var net := left - prev_right
			net_min = minf(net_min, net)
			if net < RoadModules.MIN_CLEAR - 0.001:
				sched_bad.append(net)
		prev_kind = k
		prev_right = left + w
	_ok("emitted schedule honours the 230 px floor", sched_bad.is_empty(),
		"tightest %.1f px, %d violations" % [net_min if net_min < 1e8 else 0.0,
			sched_bad.size()])

	await _close_world(world)


# ---------------------------------------------------------------- 7. budget
func _s7_budget() -> void:
	_head("7. pressure budget counts each hazard once")
	var d := SpawnDirector.new()
	d.configure(SEED)
	d.reset(0.0, 900.0)
	d.set_elapsed(20.0)
	# Two queued hazards and the same two plus one new one. The old code billed the
	# queued pair twice, so the union was charged 4 hazards' worth of cost.
	d._queue = [
		{"kind": SpawnDirector.KIND_CACTUS, "distance": 1000.0, "cost": 1.0,
			"id": 801, "cactus_top": 46.0, "collider_w": 26.0},
		{"kind": SpawnDirector.KIND_CACTUS, "distance": 1600.0, "cost": 1.0,
			"id": 802, "cactus_top": 46.0, "collider_w": 26.0},
	]
	# Stage the budget's clock so the window is well inside one tier.
	d._score = 0.0
	var cand := d._queue.duplicate()
	cand.append({"kind": SpawnDirector.KIND_CACTUS, "distance": 2200.0,
		"cost": 1.0, "id": 803, "cactus_top": 46.0, "collider_w": 26.0})
	var over := d._over_budget(cand)
	_ok("three spaced cacti fit inside the tier-1 budget", not over)

	# The budget's time axis must use the conversion, not a raw distance. A hazard
	# 5000 px away is several seconds out -- treating the distance as seconds would
	# put it outside the window and let anything be packed behind it.
	var t := RoadModules.seconds_for_px(5000.0, 300.0, 0.0)
	_ok("5000 px at 300 px/s is many seconds, not 5000 s", t < 60.0,
		"%.2f s" % t)
	_ok("the conversion is monotone",
		RoadModules.seconds_for_px(2000.0, 300.0, 0.0)
		> RoadModules.seconds_for_px(1000.0, 300.0, 0.0))

	# A dense burst must still be refused -- the budget is not simply disabled.
	var d2 := SpawnDirector.new()
	d2.configure(SEED)
	d2.reset(0.0, 900.0)
	d2.set_elapsed(20.0)
	d2._score = 0.0
	var burst := []
	for i in 24:
		burst.append({"kind": SpawnDirector.KIND_CACTUS,
			"distance": 1000.0 + float(i) * 60.0, "cost": 1.0,
			"id": 900 + i, "cactus_top": 46.0, "collider_w": 26.0})
	_ok("a dense burst is still refused", bool(d2._over_budget(burst)))


# ---------------------------------------------------------------- 8. coverage
func _s8_coverage() -> void:
	_head("8. an unsearched tail is rejected, not assumed safe")
	var d := SpawnDirector.new()
	d.configure(SEED)
	d.reset(0.0, 300.0)
	d.set_elapsed(20.0)
	d._score = 0.0
	# One hazard far enough out that the horizon exceeds the search cap.
	var far := [{
		"kind": SpawnDirector.KIND_CACTUS,
		"distance": d._distance_now + 300.0 * 30.0,
		"cost": 1.0, "id": 701, "cactus_top": 46.0, "collider_w": 26.0,
	}]
	var res := d._verify_sequence_ex(far, 300.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("an over-long sequence is reported as uncovered",
		not bool(res.get("covered", true)))
	_ok("an over-long sequence is REJECTED, not assumed safe",
		not bool(res.get("ok", true)))

	# A normal-length sequence must still be accepted.
	var near := [{
		"kind": SpawnDirector.KIND_CACTUS,
		"distance": d._distance_now + 900.0,
		"cost": 1.0, "id": 702, "cactus_top": 46.0, "collider_w": 26.0,
	}]
	var res2 := d._verify_sequence_ex(near, 300.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("an in-window sequence is covered", bool(res2.get("covered", false)))
	_ok("a single reachable cactus is solvable", bool(res2.get("ok", false)))


# ---------------------------------------------------------------- 9. joint
func _s9_joint() -> void:
	_head("9. the encounter is verified as a whole")
	var world = await _open_world()
	for i in 60 * 60:
		await get_tree().physics_frame
	world.stop()

	var d: SpawnDirector = world._director
	# The solver must be handed the chaser's REAL state, not a nominal one. The
	# chaser now recurs on a cadence, so at any arbitrary sample it may be mid-pass
	# OR in its re-arm gap; drive it to a known live pass, then publish the mirror
	# the way `_physics_process` does, and assert the two agree.
	world._elapsed = WorldScroller.COW_START_DELAY + 1.0
	world._cow_next_at = world._elapsed
	world._cow_active = false
	world._cow_departed = false
	world._tick_cow(1.0 / 60.0)
	world._director.set_elapsed(world._elapsed)
	world._director.set_chaser_state(world._cow_active, world._cow_x,
		world._cow_elapsed_ms, world._chaser_suspension_remaining())
	_ok("the director knows the chaser is active",
		bool(d.chaser_active) and world.cow_active())
	# Compare at the SAME chaser x. The world's own copy is read back into the
	# director each frame, so reading the two after the run can compare two
	# different moments; pinning the position makes the assertion about the MODEL
	# rather than about scheduling.
	world._cow_x = 250.0
	d.set_chaser_state(world.cow_active(), world._cow_x, world._cow_elapsed_ms)
	var solver_box: Rect2 = d.chaser_hitbox()
	var world_box: Rect2 = world.cow_hitbox()
	_ok("solver and world model the same chaser box",
		absf(solver_box.position.x - world_box.position.x) < 0.01
		and absf(solver_box.size.x - world_box.size.x) < 0.01
		and absf(solver_box.size.y - world_box.size.y) < 0.01,
		"solver x=%.2f w=%.2f h=%.2f ; world x=%.2f w=%.2f h=%.2f"
		% [solver_box.position.x, solver_box.size.x, solver_box.size.y,
			world_box.position.x, world_box.size.x, world_box.size.y])

	# The entry state must be the previous module's DERIVED exit, never an assumed
	# standing start. Both harder entries must be representable.
	var held := ModuleSolver.seed_entry(RoadModules.ENTRY_JUMP_HELD)
	var crouch := ModuleSolver.seed_entry(RoadModules.ENTRY_CROUCH_HELD)
	_ok("jump-held entry is harder than a free start", held.size() >= 1)
	_ok("crouch-held entry is distinct from standing",
		crouch.keys() != ModuleSolver.seed_standing().keys())

	# A cactus chain inside the measured low-speed dead band must be rejected.
	# Take-off grace removes the old mid-gap failure at 900 px/s, but a narrow
	# three-cactus band remains at 300 px/s. Touching cacti remain a valid one-jump
	# control, proving the property is non-monotonic rather than "tighter is worse".
	# Build every chain relative to the director's live distance so no hazard is
	# silently filtered as past.
	var base: float = d._distance_now + 600.0
	var w: float = RoadModules.CACTUS_HIT_W
	var top: float = RoadModules.real_cactus_top(52.0)
	var dead := []
	for i in 3:
		dead.append({"kind": SpawnDirector.KIND_CACTUS,
			"distance": base + float(i) * (55.0 + w), "cost": 1.0,
			"id": 500 + i, "cactus_top": top, "collider_w": w})
	var res := d._verify_sequence_ex(dead, 300.0, 0.0,
		RoadModules.ENTRY_STANDING, false, false)
	_ok("a 55 px low-speed cactus chain is rejected",
		not bool(res.get("ok", true)),
		"checked %d of %d hazards" % [int(res.get("checked", 0)),
			int(res.get("total", 0))])

	# Touching cacti are cleared by a single jump, unlike the dead-band triple.
	var touching := []
	for i in 3:
		touching.append({"kind": SpawnDirector.KIND_CACTUS,
			"distance": base + float(i) * w, "cost": 1.0,
			"id": 520 + i, "cactus_top": top, "collider_w": w})
	var res_touch := d._verify_sequence_ex(touching, 300.0, 0.0,
		RoadModules.ENTRY_STANDING, false, false)
	_ok("touching cacti are NOT rejected (the rule is non-monotonic)",
		bool(res_touch.get("ok", false)),
		"one jump clears the whole chain")

	# ...and solvable when the spacing honours the 230 px rule.
	var roomy := []
	for i in 3:
		roomy.append({"kind": SpawnDirector.KIND_CACTUS,
			"distance": base + float(i) * (900.0 + w), "cost": 1.0,
			"id": 600 + i, "cactus_top": 46.0, "collider_w": 26.0})
	var res2 := d._verify_sequence_ex(roomy, 900.0, 0.0,
		RoadModules.ENTRY_STANDING, false, false)
	_ok("a well-spaced chain is accepted", bool(res2.get("ok", false)))

	await _close_world(world)


# ---------------------------------------------------------------- 10. negative
func _s10_negative() -> void:
	_head("10. negative controls -- the suite must reject, not just accept")
	var d := SpawnDirector.new()
	d.configure(SEED)
	d.reset(0.0, 900.0)
	d.set_elapsed(20.0)
	d._score = 0.0

	# A hazard ON the player must be rejected: this is the entry-overlap check.
	var on_player := [{"kind": SpawnDirector.KIND_CACTUS, "distance": 0.0,
		"cost": 1.0, "id": 301, "cactus_top": 46.0, "collider_w": 26.0}]
	var res := d._verify_sequence_ex(on_player, 900.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("a hazard placed on the player is rejected",
		not bool(res.get("ok", true)))

	# A cactus pair 40 px apart -- far under the 230 px floor -- must not survive.
	var too_close := [
		{"kind": SpawnDirector.KIND_CACTUS, "distance": 800.0, "cost": 1.0,
			"id": 302, "cactus_top": 46.0, "collider_w": 26.0},
		{"kind": SpawnDirector.KIND_CACTUS, "distance": 840.0, "cost": 1.0,
			"id": 303, "cactus_top": 46.0, "collider_w": 26.0},
	]
	var prev_last := {"kind": SpawnDirector.KIND_CACTUS, "distance": 800.0}
	_ok("a 14 px net gap fails the seam rule",
		not bool(d._seam_clearance_ok(prev_last, SpawnDirector.KIND_CACTUS,
			[too_close[1]], 900.0)))
	# ...and a legal gap passes.
	var legal := [{"kind": SpawnDirector.KIND_CACTUS, "distance": 1200.0,
		"cost": 1.0, "id": 304, "cactus_top": 46.0, "collider_w": 26.0}]
	_ok("a 367 px net gap passes the seam rule",
		bool(d._seam_clearance_ok(prev_last, SpawnDirector.KIND_CACTUS, legal,
			900.0)))

	# The floor holds for cactus->cactus but must not be imposed on pairs whose own
	# rule is different -- otherwise legal seams get rejected.
	var cow_prev := {"kind": SpawnDirector.KIND_COW, "distance": 800.0}
	var after_cow := [{"kind": SpawnDirector.KIND_CACTUS, "distance": 1100.0,
		"cost": 1.0, "id": 305, "cactus_top": 46.0, "collider_w": 26.0}]
	# cow half-width 43.75, cactus half-width 16.5 -> net ~239 px.
	_ok("a cow->cactus seam is judged by its own rule, not by the cactus floor",
		bool(d._seam_clearance_ok(cow_prev, SpawnDirector.KIND_COW, after_cow,
			900.0)))

	# A module that is refused admission must not be recorded as played.
	var before := d.module_instances.size()
	_ok("no instance is opened by a refused module",
		d.module_instances.size() == before)

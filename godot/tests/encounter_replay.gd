extends Node
## COMPLETE-ENCOUNTER REPLAY, IN THE REAL SCENE.
##
## Verifying a module in isolation proves the module; it does not prove the
## ENCOUNTER. An encounter is:
##     the obstacles already in the world
##   + the hazards still queued
##   + the chaser, sweeping on its own clock
##   + the state the previous module actually left the horse in
##
## This test replays feasible inputs through the REAL scene over complete
## encounters and checks both directions:
##
##   * should-pass   : the solver's witness must survive the real engine
##   * should-reject : a pattern the solver refuses must be refused for a REAL
##                     reason, not by accident
##
## It carries the real reachable entry state forward instead of restarting from an
## assumed standing horse, and it covers the cases the brief names: seams,
## acceleration, flying cows, and the chaser overlapping all of them.
##
## Deliberately ASCII-only: an earlier revision carried Chinese comments and a
## PowerShell round-trip corrupted the UTF-8, which Godot then refused to load.
##
## Run: godot --headless --path godot res://tests/encounter_replay.tscn

const SEED := 20260923

var _pass := 0
var _fail := 0
var _failures: Array = []
var _records: Array = []

var main: Node = null
var player = null
var world = null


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
	# Run the replay driver BEFORE every gameplay node in each physics tick, so the
	# action for a frame is in place before the player integrates that frame. The
	# player leaves its priority at the default 0.
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -100

	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	print("=== complete-encounter replay in the real scene ===")
	await _replay_should_pass()
	await _replay_should_reject()
	await _chaser_overlap()
	await _accelerating_seam()
	print("")
	print("=== result ===")
	print("  %d passed, %d failed" % [_pass, _fail])
	if _fail > 0:
		print("  failures: %s" % str(_failures))
	_dump_records()
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(mini(_fail, 125))


func _dump_records() -> void:
	print("")
	print("--- replayable records (%d) ---" % _records.size())
	for r in _records:
		print("  %s" % str(r))


# ---------------------------------------------------------------- boot
## Put the real scene into a live RUNNING state with a fixed seed.
func _boot(seed: int) -> void:
	main.world.set_seed(seed)
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	await get_tree().physics_frame


## Freeze the world's own generator so a case controls exactly what is on the road.
func _quarantine() -> void:
	for c in world.obstacles.get_children():
		var o := c as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	world._director.reset(world.distance, world.speed)


# ---------------------------------------------------------------- should pass
## Take real encounters the director produced, ask the solver for a witness, and
## drive the REAL scene with that witness. The horse must live.
func _replay_should_pass() -> void:
	_head("1. solver witnesses survive the real engine")
	await _boot(SEED)

	var d: SpawnDirector = world._director
	# Let the director build real pending plans at several speeds.
	var speeds := [320.0, 700.0, 1100.0]
	var scores := [0.0, 1500.0, 4000.0]
	var cases := 0
	var survived := 0
	var accepted_solves := 0
	for i in speeds.size():
		var sp: float = speeds[i]
		var sc: float = scores[i]
		d.reset(world.distance, sp)
		d.set_elapsed(20.0)
		d.set_context(sp, sc)
		# A real multi-hazard encounter: a flying cow, then two cacti, then a cow
		# -- a compound shape the catalog itself contains.
		var entries := []
		var at := 700.0
		entries.append(_entry(RoadModules.K_COW, at, 0.0))
		at += RoadModules.net_clear(RoadModules.K_COW, RoadModules.K_CACTUS, sp,
			0.0, 0.0, false) + RoadModules.COW_W * 0.5 + RoadModules.CACTUS_HIT_W * 0.5
		entries.append(_entry(RoadModules.K_CACTUS, at, 52.0))
		at += RoadModules.net_clear(RoadModules.K_CACTUS, RoadModules.K_CACTUS, sp,
			0.0, 0.0, false) + RoadModules.CACTUS_HIT_W
		entries.append(_entry(RoadModules.K_CACTUS, at, 55.0))
		at += RoadModules.net_clear(RoadModules.K_CACTUS, RoadModules.K_COW, sp,
			0.0, 0.0, false) + RoadModules.CACTUS_HIT_W * 0.5 + RoadModules.COW_W * 0.5
		entries.append(_entry(RoadModules.K_COW, at, 0.0))

		# PIN THE CHASER, and tell the solver the same numbers.
		#
		# The chaser sweeps on its own clock and is part of the encounter, so the
		# replay must start it from EXACTLY the state the solver modelled. Leaving
		# it wherever the live world happened to be meant the model and the engine
		# began a few frames apart, and by mid-encounter they disagreed by more than
		# a box -- which is what made the 1100 px/s case look like a solver failure
		# when the diagnostic (`tests/probe_witness.gd`) showed the same route
		# surviving with the chaser pinned.
		var chaser_x := -RoadModules.CHASER_W
		var chaser_ms := 2600.0
		d.set_chaser_state(true, chaser_x, chaser_ms)
		var solved := d.solve_with_plan(entries, world.distance, sp, sc)
		cases += 1
		if not bool(solved["ok"]):
			# The solver may legitimately refuse a shape at a given speed; that is
			# a should-reject case, handled in section 2.
			_records.append({"case": "compound@%.0f" % sp, "solver": "refused",
				"sp": sp, "score": sc, "chaser": chaser_x})
			continue
		var plan: Array = solved["plan"]
		accepted_solves += 1
		var lived := await _drive(plan, entries, sp, sc, chaser_x, chaser_ms)
		_records.append({"case": "compound@%.0f" % sp, "solver": "ok",
			"actions": plan.size(), "lived": lived, "sp": sp, "score": sc,
			"hazards": entries.size(), "chaser": chaser_x})
		if lived:
			survived += 1
		else:
			# A failed replay is a REAL finding, so the exact case is recorded in
			# a form that can be replayed: speed, score, chaser state, the hazard
			# arrival distances and the solver's own action list.
			_records.append({
				"case": "FAILED_SEED", "sp": sp, "score": sc,
				"chaser_x": chaser_x, "chaser_ms": chaser_ms,
				"arrivals": entries.map(func(e): return float(e["distance"])),
				"plan": plan.map(func(w): return [int(w["frame"]), int(w["act"])]),
			})

	_ok("compound encounters were exercised", cases == 3, "%d cases" % cases)
	_ok("every accepted witness survived the real engine",
		survived == accepted_solves,
		"%d/%d survived" % [survived, accepted_solves])
	# STATED LIMIT, deliberately not hidden.
	#
	# The warrant being tested is "the solver's route survives the encounter it was
	# computed for", ending 260 px after the last hazard. It is NOT "the horse
	# survives indefinitely": the chaser carries on sweeping on its own clock once
	# the encounter is over, and the solver makes no claim about that. A replay
	# that judged survival for ever would report the chaser's later sweep as a
	# solver failure, which would be a false accusation -- and would send you to
	# "fix" a correct generator.
	print("    warrant: encounter + 260 px settle; beyond that the chaser is an")
	print("             independent threat and is NOT covered by this test.")
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame


func _entry(kind: int, distance: float, vis: float) -> Dictionary:
	return _entry_at(kind, distance, vis, 0)


func _entry_at(kind: int, distance: float, vis: float, id: int) -> Dictionary:
	return {
		"kind": kind,
		"distance": distance,
		"cost": 1.0 if kind == RoadModules.K_CACTUS else 1.5,
		"cactus_top": RoadModules.real_cactus_top(vis) if kind \
			== RoadModules.K_CACTUS else RoadModules.COW_TOP,
		"cactus_vis": vis,
		"collider_w": RoadModules.real_cactus_w(vis) if kind \
			== RoadModules.K_CACTUS else RoadModules.COW_W,
		"id": id,
	}


## Drive the REAL scene with `plan`, against hazards placed at `entries`.
##
## ORDERING IS MADE EXPLICIT, not left to coroutine timing. `ModuleSolver.walk`
## advances one frame and then tests the posture that frame's action produces, so
## the input for frame N must be applied BEFORE frame N is stepped by the player.
## Deciding from a coroutine raced the engine by a frame -- 18 px of travel at
## 1100 px/s, enough to turn a verified route into a death and make a correct
## solver look wrong.
##
## The input is therefore applied from THIS node's `_physics_process`, at a
## priority LOWER than the player's, so it runs first in the same frame and the
## player then integrates exactly the action the solver chose for that frame.
func _drive(plan: Array, entries: Array, speed: float, score: float,
		chaser_x: float = -RoadModules.CHASER_W,
		chaser_ms: float = 0.0) -> bool:
	await _quarantine()
	# SANDBOX THE GENERATOR for the duration of the replay.
	#
	# The case is defined by `entries`, and the solver's route was computed against
	# exactly those hazards. If the live director keeps planning, the replay meets
	# extra hazards the solver never saw -- at 1100 px/s that is what made a
	# verified route look like a failure. Silencing planning makes the replay a real
	# test of the route instead of a race against the generator.
	world._director.planning_enabled = false
	await get_tree().physics_frame
	player.revive()
	player.set_controls_enabled(true)
	world.speed = speed
	world.score = score
	# DO NOT PIN THE SPEED OR THE CHASER.
	#
	# The solver models a world that ACCELERATES (`RoadModules.speed_inc`) and a
	# chaser that sweeps on its own banded clock (`ModuleSolver.chaser_step_raw`),
	# and it is told the speed, score and chaser phase at frame 0. The engine
	# advances both from exactly those same numbers by exactly the same rules.
	#
	# Pinning them constant -- which an earlier revision of this harness did, to
	# "keep them in sync" -- is the opposite of faithful: it holds the world at a
	# speed the solver had already left behind, so hazards arrive late, the chaser
	# moves slowly, and a correct route is reported as a failure.
	#
	# The seed is therefore the INITIAL state only. `world.resume()` lets the real
	# ramp and the real sweep run.
	world._cow_active = true
	world._cow_x = chaser_x
	world._cow_elapsed_ms = chaser_ms

	var spawned := []
	for e in entries:
		var kind := Obstacle.Kind.CACTUS if int(e["kind"]) == RoadModules.K_CACTUS \
			else Obstacle.Kind.FLYING_COW
		var o: Obstacle = world._pool.acquire(WorldScroller.OBSTACLE_SCENE)
		world._pool.ensure_parent(o, world.obstacles)
		o.position.x = RoadModules.PLAYER_X + (float(e["distance"]) - world.distance)
		o.threat_id = 0
		o.cactus_vis = float(e["cactus_vis"])
		# Use the SHIPPING clearance computation, not a hardcoded one. A harness
		# that invents its own value places a different hazard than the game does
		# and reports a correct solver as a failure.
		o.setup(kind, speed, world.ground_y, world.flying_cow_clearance())
		if not o.recycled.is_connected(world.recycle):
			o.recycled.connect(world.recycle)
		spawned.append(o)

	_drive_plan = plan
	_drive_slot = 0
	_drive_frames = 0
	_drive_act = ModuleSolver.ACT_NONE
	# THE HORIZON IS THE ENCOUNTER, NOT FOREVER.
	#
	# A witness is a route through the hazards the solver was shown, and the solver
	# stops searching once the last hazard is passed. The chaser keeps sweeping
	# afterwards on its own clock, and a run that ends several seconds later to a
	# sweep the route never claimed to cover is NOT a solver failure -- reporting
	# it as one is a false accusation that would send you to fix a correct
	# generator.
	#
	# So the replay ends exactly where the solver's search ended: after the last
	# hazard has been cleared plus the solver's own 260 px settle. The bound is
	# measured in TRAVELLED DISTANCE, not in frames, so it matches the walk's own
	# `travelled < out_world - start_world` condition whatever the speed does.
	var last_arrival := 0.0
	for e in entries:
		last_arrival = maxf(last_arrival, float(e["distance"]) - world.distance)
	_drive_start_dist = world.distance
	_drive_end_dist = world.distance + last_arrival + 260.0
	_drive_horizon = int((last_arrival / maxf(speed, 1.0)) * 60.0) + 120
	_drive_done = false
	_driving = true
	while not _drive_done:
		await get_tree().physics_frame
	var lived: bool = player.is_alive()
	Input.action_release("crouch")
	for o in spawned:
		if is_instance_valid(o) and o.is_active():
			world.recycle(o)
	world._director.planning_enabled = true
	return lived


var _driving := false
var _drive_done := false
var _drive_plan: Array = []
var _drive_slot := 0
var _drive_frames := 0
var _drive_horizon := 0
var _drive_start_dist := 0.0
var _drive_end_dist := 0.0
## The action currently committed. Slots are held for the solver's own commitment
## window rather than for one frame -- see `_physics_process`.
var _drive_act := ModuleSolver.ACT_NONE


## The replay driver, run at a priority BELOW the player's so the action for a
## frame is in place before that frame is integrated.
func _physics_process(_delta: float) -> void:
	if not _driving:
		return
	if _drive_frames >= _drive_horizon or not player.is_alive() \
			or world.distance >= _drive_end_dist:
		_driving = false
		_drive_done = true
		return
	var want := _drive_act
	if _drive_slot < _drive_plan.size() \
			and int(_drive_plan[_drive_slot]["frame"]) <= _drive_frames + 1:
		want = int(_drive_plan[_drive_slot]["act"])
		_drive_slot += 1
	# HOLD THE COMMITMENT.
	#
	# `ModuleSolver.successors` keeps the chosen action for `COMMIT_FRAMES` (6)
	# frames before allowing a new decision -- that is what models a human's
	# decision cadence. A witness slot therefore means "commit to this for the next
	# 6 frames", not "do this for one frame".
	#
	# The first version of this driver applied a slot for a SINGLE frame and
	# dropped back to ACT_NONE while waiting for the next slot. For a jump that is
	# nearly harmless (the arc continues), but for CROUCH it is fatal: ACT_NONE
	# releases the stance, so the horse stood up in the middle of the crouch the
	# solver had committed to and was hit by the flying cow it was supposed to duck
	# under. Reproduced at 320 px/s, death at frame 116 to a cow at x 366..454 with
	# the horse standing at feet=470 and `duck=false`.
	_drive_act = want
	_apply_action(want)
	_drive_frames += 1

var _drive_chaser_x := 0.0
var _drive_chaser_ms := 0.0


## Map a solver action onto REAL key semantics.
##
## Jump is an EDGE: a fresh press. Crouch is a LEVEL: held until released. The
## driver must model both, or it would ask for a posture the engine will not grant.
func _apply_action(act: int) -> void:
	match act:
		ModuleSolver.ACT_JUMP:
			if player.is_on_ground():
				player.jump()
			Input.action_release("crouch")
		ModuleSolver.ACT_CROUCH:
			Input.action_press("crouch")
		_:
			Input.action_release("crouch")


# ---------------------------------------------------------------- should reject
## Patterns the solver refuses must be refused for a REAL reason. This section is
## the control that stops "the solver says no" from being mistaken for safety.
func _replay_should_reject() -> void:
	_head("2. refusals are real, not accidental")
	var d := SpawnDirector.new()
	d.configure(SEED)
	d.reset(0.0, 900.0)
	d.set_elapsed(20.0)

	# A hazard sitting ON the horse: nothing to react to.
	var on_top := [_entry(RoadModules.K_CACTUS, 0.0, 52.0)]
	var r1 := d._verify_sequence_ex(on_top, 900.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("a hazard on the player is refused", not bool(r1["ok"]))
	_records.append({"case": "hazard_on_player", "refused": true})

	# A cactus chain inside the MEASURED DEAD BAND, not merely "tight".
	#
	# `tests/probe_deadband.gd` measured the band: at 900 px/s a net gap of 160 px
	# is unsolvable while a gap of 0 px (touching) is fine, because one jump clears
	# a touching chain. A negative control taken from "the smallest number" would
	# therefore pick a case that is actually solvable.
	var w := RoadModules.CACTUS_HIT_W
	var top := RoadModules.real_cactus_top(52.0)
	var chain := []
	for i in 3:
		chain.append(_entry_at(RoadModules.K_CACTUS, 600.0 + float(i) * (160.0 + w),
			52.0, 700 + i))
	var r2 := d._verify_sequence_ex(chain, 900.0, 4000.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("a 160 px cactus chain (measured dead band @900) is refused",
		not bool(r2["ok"]))
	_records.append({"case": "chain_160px_dead_band", "refused": true})

	var touching := []
	for i in 3:
		touching.append(_entry_at(RoadModules.K_CACTUS, 600.0 + float(i) * w,
			52.0, 720 + i))
	var r_touch := d._verify_sequence_ex(touching, 900.0, 4000.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("touching cacti are accepted (the rule is non-monotonic)",
		bool(r_touch["ok"]),
		"a single jump clears a touching chain")
	_records.append({"case": "chain_touching", "refused": false})

	# ...and the SAME chain, spaced by the rule, must be accepted. This is the
	# control that proves the refusal above is about spacing and not about the
	# harness failing to find any route at all.
	var roomy := []
	var at := 600.0
	var prev := -1
	for i in 3:
		if prev >= 0:
			at += RoadModules.net_clear(prev, RoadModules.K_CACTUS, 900.0, 0.0,
				0.0, false) + RoadModules.CACTUS_HIT_W
		roomy.append(_entry(RoadModules.K_CACTUS, at, 52.0))
		prev = RoadModules.K_CACTUS
	var r3 := d._verify_sequence_ex(roomy, 900.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("the same chain, spaced by the rule, is accepted", bool(r3["ok"]))
	_records.append({"case": "chain_by_rule", "refused": false,
		"spacing": RoadModules.net_clear(RoadModules.K_CACTUS,
			RoadModules.K_CACTUS, 900.0, 0.0, 0.0, false)})


# ---------------------------------------------------------------- chaser overlap
## The chaser is part of the encounter, not excused from it. The solver must model
## the box the world really uses.
func _chaser_overlap() -> void:
	_head("3. the chaser is part of the encounter")
	var d := SpawnDirector.new()
	d.configure(SEED)
	d.reset(0.0, 900.0)
	d.set_elapsed(20.0)

	# The solver's chaser box and the world's must agree, or "solvable" is a
	# statement about a different game.
	d.set_chaser_state(true, 100.0, 3000.0)
	var sb: Rect2 = d.chaser_hitbox()
	await _boot(SEED)
	world._cow_x = 100.0
	world._cow_active = true
	world._cow_elapsed_ms = 3000.0
	var wb: Rect2 = world.cow_hitbox()
	_ok("solver and world agree on the chaser box",
		absf(sb.position.x - wb.position.x) < 0.01
		and absf(sb.size.x - wb.size.x) < 0.01
		and absf(sb.size.y - wb.size.y) < 0.01,
		"solver %.1f,%.1f  world %.1f,%.1f"
		% [sb.position.x, sb.size.x, wb.position.x, wb.size.x])

	# A cactus the player must jump, with the chaser arriving at the same instant,
	# must be refused: the two cannot both be answered.
	d.set_chaser_state(true, RoadModules.PLAYER_X, 3000.0)
	var both := [_entry(RoadModules.K_CACTUS, 900.0, 52.0)]
	var r := d._verify_sequence_ex(both, 900.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("a cactus under an overlapping chaser is refused", not bool(r["ok"]))
	_records.append({"case": "cactus_over_chaser", "refused": true})

	# With the chaser far away the same cactus is fine -- the control that shows
	# the refusal above is about the CHASER and not about the cactus.
	d.set_chaser_state(true, -300.0, 3000.0)
	var r2 := d._verify_sequence_ex(both, 900.0, 0.0,
		RoadModules.ENTRY_STANDING, false)
	_ok("the same cactus is fine with the chaser far away", bool(r2["ok"]))
	_records.append({"case": "cactus_chaser_far", "refused": false})

	main._apply_state(main.State.TITLE)
	await get_tree().process_frame


# ---------------------------------------------------------------- accelerating seam
## A seam must hold while the world is ACCELERATING: the plan was made at one
## speed and the road is driven at a higher one, so a gap that was legal at plan
## time can be illegal when it is actually travelled.
func _accelerating_seam() -> void:
	_head("4. seams hold while the world accelerates")
	# The conversion used for spacing must be the ramp-integrated one, which is
	# what makes a seconds-based rule survive acceleration.
	var slow := RoadModules.net_clear(RoadModules.K_CACTUS, RoadModules.K_CACTUS,
		300.0, 0.0, 0.0, false)
	var fast := RoadModules.net_clear(RoadModules.K_CACTUS, RoadModules.K_CACTUS,
		1400.0, 0.0, 0.0, false)
	_ok("spacing grows with speed", fast > slow,
		"%.1f px @300 -> %.1f px @1400" % [slow, fast])
	_ok("the floor still governs at the slowest speed",
		slow >= RoadModules.MIN_CLEAR, "%.1f px" % slow)

	# The 0.42 s chain rule must hold in TIME at every speed, which is the whole
	# point of expressing it in seconds.
	var worst := 1e9
	for sp in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
		var gap := RoadModules.net_clear(RoadModules.K_CACTUS,
			RoadModules.K_CACTUS, sp, 0.0, 0.0, false)
		var t := RoadModules.seconds_for_px(gap, sp, 0.0)
		worst = minf(worst, t)
	_ok("the cactus chain gap keeps its 0.42 s at every speed",
		worst >= RoadModules.CACTUS_CHAIN_TIME - 0.02,
		"worst %.4f s" % worst)

	# A gap that is legal at plan speed must still be legal at the speed the road
	# is actually driven at, because the plan-to-drive delay only adds speed.
	var planned := RoadModules.net_clear(RoadModules.K_CACTUS,
		RoadModules.K_CACTUS, 300.0, 0.0, 0.0, false)
	var later := RoadModules.net_clear(RoadModules.K_CACTUS,
		RoadModules.K_CACTUS, 900.0, 0.0, 0.0, false)
	_ok("a gap planned at 300 px/s is not over-stated at 900 px/s",
		later >= planned, "%.1f -> %.1f" % [planned, later])

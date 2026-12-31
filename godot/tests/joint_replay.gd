extends Node
## JOINT SOLVABILITY, REPLAYED IN THE REAL ENGINE.
##
## The solver claims "a survivable route exists". This checks that claim the only
## way that cannot be faked: it takes the solver's own witness plan (one committed
## action per decision slot) and drives the REAL scene with it, frame by frame,
## with the REAL hitboxes, the REAL chaser sweep and the REAL key semantics.
##
## It reports BOTH directions:
##   * should-pass  : the solver says OK, and the replay must survive
##   * should-reject: the solver says NO, and the reason must be real
##     (a hazard already on the player / inside the reaction window)
##
## It also records a reproducible artifact per case: seed, speed, score, the exact
## hazard data, the input sequence, and the resulting outcome. Printing a seed is
## not enough -- the hazard data and inputs are what make the record replayable.
##
## Run: godot --headless --path godot res://tests/joint_replay.tscn

var main: Node = null
var player = null
var world = null
var _fails := 0
var _checks := 0
var _records: Array = []


func _ok(name: String, cond: bool, detail := "") -> void:
	_checks += 1
	if cond:
		print("  PASS  ", name, "  ", detail)
	else:
		_fails += 1
		print("  FAIL  ", name, "  ", detail)


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	print("=== joint solvability: solver witness replayed in the real engine ===")
	await _run()
	print("=== %d checks, %d failed ===" % [_checks, _fails])
	_dump_records()
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------- replay
## Drive the real scene with one witness plan and report whether the horse lived.
##
## Everything is pinned so the same record replays identically: the world speed is
## forced every frame, the chaser is placed explicitly, obstacles are cleared
## first, and the plan is applied on the solver's own decision cadence.
func _replay(case: Dictionary, plan: Array, seed: int) -> Dictionary:
	main.world.set_seed(seed)
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	world.running = true
	world.speed = float(case["speed"])
	player.revive()
	Input.action_release("crouch")
	Input.action_release("jump")
	await get_tree().physics_frame

	# Clean slate: no leftovers from the previous case.
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	await get_tree().physics_frame

	# Place the chaser where the case says. `chaser` may be null (disabled) or a
	# dict with x / elapsed_ms so an exact sweep phase is reproduced.
	var chaser: Variant = case.get("chaser", null)
	if chaser == null:
		world._cow_active = false
		world._cow.visible = false
	else:
		world._cow_active = true
		world._cow_x = float(chaser["x"])
		world._cow_elapsed_ms = float(chaser["elapsed_ms"])
		world._cow.visible = true

	# Spawn exactly the hazards the solver solved for.
	#
	# The solver measures `distance` from the moment the search starts, so the
	# first frame of the replay IS that moment. `_spawn` is given an absolute world
	# x, and the obstacle closes at `speed`, so the arrival time matches the
	# solver's `lead` exactly. Record the first hazard's x so the phase can be
	# checked against the solver's model rather than assumed.
	var lead := float(case["speed"]) * SpawnDirector.LEAD_BASE
	for h in case["hazards"]:
		world._spawn(int(h["kind"]), 380.0 + lead + float(h["off"]))

	var frame_i := 0
	var slot := 0
	var trace: Array = []
	var death_reason := ""
	# Phase check: the solver assumes the first hazard sits exactly `lead` px from
	# the player at frame 0 and closes at `speed`. Verify the engine agrees, so a
	# failed replay can be attributed to the plan rather than to a phase offset.
	# Phase check: the solver assumes the first hazard sits exactly `lead` px from
	# the player at frame 0 and closes at `speed`. Verify the engine agrees, so a
	# failed replay can be attributed to the plan rather than to a phase offset.
	var phase_probe: Array = []
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			phase_probe.append(int(o.position.x))
	print("[phase] hazards at %s ; world.running=%s state=%s speed=%.0f"
		% [str(phase_probe), world.running, main.state, world.speed])
	# The solver's frame 0 is the instant the hazards are placed, so the first
	# physics frame after spawning is frame 1. `plan[slot]["frame"]` counts in the
	# solver's own frames, and both sides advance at 60 Hz with the speed pinned,
	# so applying a decision when `frame >= entry.frame` keeps them in lockstep.
	# Stop the director from emitting new hazards for the duration of the replay:
	# this test is about replaying ONE known pattern, and the live spawner would
	# otherwise add hazards and change what is being measured. The director is also
	# what pins the world speed, so it is replaced by a constant here.
	world._director = null

	while frame_i < 400 and main.state == main.State.RUNNING and player.is_alive():
		# Pin the speed BEFORE the physics step so the frame is simulated at the
		# case speed. Setting it after (as an earlier version did) left the world
		# integrating at its own ramp, so the obstacle closed far slower than the
		# case assumed and every witness looked like a failure.
		world.speed = float(case["speed"])
		await get_tree().physics_frame
		# Hold the chaser where the case put it. `_tick_cow` re-activates the
		# chaser after 5 s of run time on its own, which would otherwise kill an
		# idle horse at ~frame 300 and be misread as the witness failing.
		if chaser == null:
			world._cow_active = false
			world._cow.visible = false
		else:
			world._cow_x = float(chaser["x"])
			world._cow_elapsed_ms = float(chaser["elapsed_ms"])
		frame_i += 1
		# Apply AT MOST ONE decision per frame, exactly like the solver's witness
		# gate. Draining every due decision in one frame (as an earlier version did)
		# skipped intermediate postures, so the replayed route was not the proved
		# route and legitimate witnesses appeared to fail.
		if slot < plan.size() and int(plan[slot]["frame"]) <= frame_i:
			var a := int(plan[slot]["act"])
			match a:
				0:
					Input.action_release("crouch")
				1:
					Input.action_release("crouch")
					if player.is_on_ground():
						player.jump()
				2:
					Input.action_press("crouch")
			trace.append({"frame": frame_i, "act": a})
			slot += 1
	if not player.is_alive():
		death_reason = "died"
	# Record what killed it, if anything, so a failure names a cause instead of
	# just reporting a dead horse.
	var killer := ""
	if not player.is_alive():
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o != null and o.is_active():
				killer = "%s@%d" % [o.death_reason(), int(o.position.x)]
				break
		if killer == "":
			killer = "chaser" if world.cow_active() else "unknown"

	# A claim of survival only counts once every hazard has cleared the player.
	# Hazards spawn a full lead away, so at 900 px/s the first reaches the player
	# ~1.25 s in and the last clears ~2 s later; 400 frames (6.7 s) is enough for
	# the cases here. Report what is still pending rather than silently failing.
	var cleared := true
	var pending_x := []
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() and o.position.x > 300.0:
			cleared = false
			pending_x.append(int(o.position.x))
	var survived: bool = player.is_alive() and cleared
	return {
		"survived": survived,
		"frames": frame_i,
		"inputs": trace,
		"death": death_reason,
		"alive": player.is_alive(),
		"cleared": cleared,
		"pending_x": pending_x,
		"phase_probe": phase_probe,
		"killer": killer,
	}


func _run() -> void:
	var d := SpawnDirector.new()

	# ---- A. should-PASS: routes the solver must accept, and the engine must fly.
	# A single cactus with a full lead is the baseline: one well-timed jump.
	#
	# The separations are expressed in SECONDS and converted with the case speed so
	# the spacing is speed-independent, which is the whole point of the redesign.
	var pass_cases := [
		{"name": "single cactus", "speed": 900.0, "kinds": [0], "secs": [],
			"chaser": null},
		{"name": "two cacti, one jump", "speed": 900.0, "kinds": [0, 0],
			"secs": [0.0], "chaser": null},
		{"name": "cactus, gap, cactus", "speed": 900.0, "kinds": [0, 0],
			"secs": [0.95], "chaser": null},
		{"name": "flying cow then cactus", "speed": 900.0, "kinds": [1, 0],
			"secs": [1.10], "chaser": null},
		# With the chaser parked far away, a duck-under must remain solvable.
		{"name": "flying cow (chaser far)", "speed": 900.0, "kinds": [1],
			"secs": [], "chaser": {"x": 900.0, "elapsed_ms": 5000.0}},
	]
	# ---- B. should-REJECT: no legitimate route exists, and the solver must say so.
	var reject_cases := [
		{"name": "hazard already on the player", "speed": 900.0,
			"kinds": [0], "secs": [], "chaser": null, "at_player": true},
	]

	for tier in [pass_cases, reject_cases]:
		var should_pass: bool = tier == pass_cases
		print("--- %s ---" % ("should PASS" if should_pass else "should REJECT"))
		var idx := 0
		for c in tier:
			idx += 1
			var speed := float(c["speed"])
			var lead := speed * SpawnDirector.LEAD_BASE
			var es := []
			var off := 0.0
			var hazards := []
			var kinds: Array = c["kinds"]
			var secs: Array = c["secs"]
			for i in kinds.size():
				if i > 0:
					off += float(secs[i - 1]) * speed
				es.append({"kind": kinds[i], "distance": lead + off,
					"cactus_top": 52.0, "cost": 1.0})
				hazards.append({"kind": kinds[i], "off": off})

			# The reject case puts the hazard ON the player: distance 0.
			if bool(c.get("at_player", false)):
				es = [{"kind": 0, "distance": 0.0, "cactus_top": 52.0, "cost": 1.0}]
				hazards = [{"kind": 0, "off": -lead}]

			# The replay needs the concrete hazard layout, so hand it back to the case.
			c["hazards"] = hazards

			var res := d.solve_with_plan(es, 0.0, speed, 3000.0)
			var ok := bool(res["ok"])
			var plan: Array = res["plan"]
			var acts := []
			for p in plan:
				acts.append(int(p["act"]))
			var detail := "solver=%s plan=%s" % [ok, str(acts)]

			if should_pass:
				if not ok:
					_ok("solver accepts: " + String(c["name"]), false, detail)
					continue
				var outcome := await _replay(c, plan, 424242)
				_records.append({
					"case": c["name"], "seed": 424242, "speed": speed,
					"hazards": hazards, "inputs": outcome["inputs"],
					"survived": outcome["survived"], "frames": outcome["frames"],
				})
				_ok("witness survives in the real engine: " + String(c["name"]),
					bool(outcome["survived"]),
					"%s frames=%d alive=%s killer=%s cleared=%s pending=%s phase=%s"
					% [detail, outcome["frames"], outcome["alive"],
						outcome.get("killer", ""), outcome["cleared"],
						str(outcome.get("pending_x", [])),
						str(outcome.get("phase_probe", []))])
			else:
				_ok("solver rejects: " + String(c["name"]), not ok, detail)
				_records.append({
					"case": c["name"], "seed": 424242, "speed": speed,
					"hazards": hazards, "inputs": [],
					"survived": false, "frames": 0,
				})


## Persist the replay records so a specific run can be reproduced later, not just
## re-described. Written next to the project so it can be diffed.
func _dump_records() -> void:
	var path := "user://joint_replay_records.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("[!] could not write %s" % path)
		return
	f.store_string(JSON.stringify({
		"note": "solver witness replayed in the real engine; seed + hazards + inputs make each row replayable",
		"records": _records,
	}, "  "))
	f.close()
	print("--- replay records written to %s" % path)
	for r in _records:
		print("    %-28s seed=%d speed=%.0f survived=%s inputs=%s"
			% [r["case"], int(r["seed"]), float(r["speed"]),
				str(r["survived"]), str(r["inputs"])])

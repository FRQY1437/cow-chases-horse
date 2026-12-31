extends SceneTree
## Verify the EXPORTED build contains the fixes, by loading it and checking the
## shipped script bytecode for the new symbols. "The exe runs" is not proof that
## the fix shipped.

func _init() -> void:
	print("=== shipped build verification (behavioural) ===")
	# Compiled bytecode does not expose its symbol table as plain text, so the
	# shipped build is verified by BEHAVIOUR instead: load the shipped classes and
	# assert the APIs/values the fixes introduced actually answer.
	var ok := true

	# 1. The warning tracker exists and reports nothing when idle.
	var d := SpawnDirector.new()
	var has_live := d.has_method("live_threats")
	var has_spawned := d.has_method("note_spawned_threat")
	var has_resolved := d.has_method("note_threat_resolved")
	var has_clear := d.has_method("clear_threats")
	ok = ok and has_live and has_spawned and has_resolved and has_clear
	print("  %s  spawn_director threat API (live_threats / note_spawned_threat / "
		% ["OK   " if ok else "FAIL "] + "note_threat_resolved / clear_threats)")

	# 2. A spawned threat is still tracked (the P0-A fix): the director must report
	#    it even though it is no longer in the pending queue.
	d.configure(1)
	d.set_chaser_state(false, -50.0, 0.0)
	d.reset(0.0, 900.0)
	d.set_context(900.0, 3000.0)
	var lead := 900.0 * 1.25
	d._queue.append({"kind": 0, "distance": lead, "cost": 1.0, "id": 7,
		"cactus_top": 52.0, "template": "t"})
	var e := d.poll(0.0, 900.0, 3000.0)
	var spawned_id := int(e.get("id", 0))
	var live := d.live_threats(0.0, 900.0, [{"id": spawned_id, "x": 1505.0}])
	var tracked := live.size() > 0
	ok = ok and tracked
	print("  %s  spawned hazard stays tracked across the queue handover (P0-A)"
		% ["OK   " if tracked else "FAIL "])

	# 3. The player's jump physics are unchanged (the fixes must not have retuned
	#    the feel). Read from the shipped class constants rather than instantiating
	#    the node, because a `--script` run has no autoloads for it to bind to.
	var jump_ok := is_equal_approx(PlayerHorse.JUMP_STRENGTH, 500.0) \
		and is_equal_approx(PlayerHorse.GRAVITY, 800.0) \
		and is_equal_approx(PlayerHorse.AIR_STEP_MULTIPLIER, 1.8) \
		and is_equal_approx(PlayerHorse.STAND_HEIGHT, 60.0) \
		and is_equal_approx(PlayerHorse.CROUCH_HEIGHT, 35.0)
	ok = ok and jump_ok
	print("  %s  player constants unchanged (jump 500 / gravity 800 / air 1.8 / "
		% ["OK   " if jump_ok else "FAIL "] + "stand 60 / crouch 35)")

	# 4. The solver's arc matches the engine's measured apex (trajectory fix).
	var peak := 0.0
	for i in d.air_frames():
		peak = maxf(peak, d._traj[i])
	var apex_ok := absf(peak - 148.8) < 1.5
	ok = ok and apex_ok
	print("  %s  solver arc apex %.1f px (engine measures 148.8)"
		% ["OK   " if apex_ok else "FAIL ", peak])

	# 5. A ground cactus arriving at the player is genuinely lethal to a standing
	#    horse in the shipped model -- i.e. the validator is not a rubber stamp.
	var lethal := not d._is_solvable(
		[{"kind": 0, "distance": 0.0, "cactus_top": 57.0, "cost": 1.0}],
		0.0, 900.0, 2000.0)
	ok = ok and lethal
	print("  %s  shipped validator rejects an unavoidable hazard"
		% ["OK   " if lethal else "FAIL "])

	print("=== shipped build verified: %s ===" % ok)
	quit(0 if ok else 1)

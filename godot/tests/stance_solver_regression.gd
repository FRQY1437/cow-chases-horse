extends Node
## Exact finite crouch clock and stance-only flying-cow reachability regression.
## Run the real Player scene frame by frame, using the SAME six-frame commitments
## as production witnesses. No physics retuning, damage cheats, or timer top-ups.
const DT := 1.0 / 60.0
var _checks := 0
var _failures: Array[String] = []
var _done := false
var player: PlayerHorse
var _watchdog: SceneTreeTimer

func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)
		push_error("STANCE FAIL: " + name)

func _ready() -> void:
	_watchdog = get_tree().create_timer(45.0, true)
	_watchdog.timeout.connect(_on_watchdog)
	_run.call_deferred()

func _on_watchdog() -> void:
	if not _done:
		get_tree().paused = false
		push_error("STANCE_SOLVER_REGRESSION watchdog expired")
		get_tree().quit(1)

func _run() -> void:
	_check(RoadModules.CROUCH_MAX_FRAMES == 90
		and is_equal_approx(RoadModules.CROUCH_MAX_SECONDS, 1.5),
		"shared limit remains exactly 90 frames / 1.5 seconds")
	_test_clock()
	_test_handoffs_and_replay()
	_test_flying_cow_geometry()
	_test_frontier_performance()
	player = load("res://scenes/player.tscn").instantiate() as PlayerHorse
	player.position.x = RoadModules.PLAYER_X
	player.set_physics_process(false)
	add_child(player)
	await get_tree().process_frame
	_reset_player()
	_test_player_frames()
	await _test_player_pause()
	_test_held_duck_jump()
	Input.action_release("crouch")
	Input.action_release("jump")
	player.free()
	player = null
	_done = true
	_watchdog.timeout.disconnect(_on_watchdog)
	_watchdog = null
	await get_tree().process_frame
	await get_tree().process_frame
	print("STANCE_SOLVER_REGRESSION: %s (%d checks, %d failures)" % [
		"PASS" if _failures.is_empty() else "FAIL", _checks, _failures.size()])
	get_tree().quit(0 if _failures.is_empty() else 1)

## Do not override a commitment. Open slots choose an action; other frames advance
## the single committed successor, exactly like existing witness replay drivers.
func _next(key: String, desired: int) -> String:
	var successors: Array = ModuleSolver.successors(key)
	if int(key.split("|")[2]) > 0:
		return String(successors[0])
	for candidate in successors:
		if int(String(candidate).split("|")[1]) == desired:
			return String(candidate)
	_check(false, "requested action must be offered: %s -> %d" % [key, desired])
	return key

func _test_clock() -> void:
	var key := "G|0|0|0"
	for frame in range(1, 151):
		key = _next(key, ModuleSolver.ACT_CROUCH)
		_check(ModuleSolver.crouch_frames_left(key) == maxi(0, 90 - frame),
			"continued press countdown frame %d" % frame)
		_check(ModuleSolver.state_of(key) == ("C" if frame < 90 else "G"),
			"continued press posture frame %d" % frame)
		_check(ModuleSolver.crouch_blocked(key) == (frame >= 90),
			"continued press suppression frame %d" % frame)
		if frame == 1:
			_check(key.split("|").size() == 5 and key.begins_with("C|2|5|1|89"),
				"first integrated crouch preserves old four fields and spends first step")
		if frame == 89:
			_check(ModuleSolver.crouch_frames_left(key) == 1,
				"frame 89 still crouches with exactly one frame left")
		if frame == 90:
			_check(ModuleSolver.held_mask(key) == (ModuleSolver.HELD_CROUCH
				| ModuleSolver.HELD_CROUCH_BLOCKED),
				"frame 90 stands while the original press remains held and blocked")
	# Frame 150 ends exactly at a decision boundary. Actual release clears latch.
	key = _next(key, ModuleSolver.ACT_NONE)
	_check(ModuleSolver.state_of(key) == "G" and not ModuleSolver.crouch_blocked(key)
		and ModuleSolver.crouch_frames_left(key) == 0 and ModuleSolver.held_mask(key) == 0,
		"actual release clears exhausted press immediately")
	for ignored in 5:
		key = _next(key, ModuleSolver.ACT_NONE)
	key = _next(key, ModuleSolver.ACT_CROUCH)
	_check(ModuleSolver.state_of(key) == "C" and ModuleSolver.crouch_frames_left(key) == 89,
		"fresh press after release starts with 89 frames, not refreshed held timer")
	# A carried suppression latch can coexist with a jump. Holding the same crouch
	# must let AIR proceed, not snap the horse down or generate another duck.
	var airborne := "A0|2|5|5|0"
	airborne = _next(airborne, ModuleSolver.ACT_CROUCH)
	_check(ModuleSolver.state_of(airborne) == "A1" and ModuleSolver.crouch_blocked(airborne),
		"held-but-suppressed crouch carries AIR and suppression across commitment")
	var snap := _next("A12|0|0|0|0", ModuleSolver.ACT_CROUCH)
	_check(ModuleSolver.state_of(snap) == "C" and ModuleSolver.crouch_frames_left(snap) == 89,
		"fresh airborne crouch still lands immediately and spends its first step")
	_check(ModuleSolver.crouch_frames_left("C|2|0|1") == 89
		and ModuleSolver.state_of("C|2|0|1|17#origin") == "C"
		and ModuleSolver.crouch_frames_left("C|2|0|1|17#origin") == 17,
		"legacy four-field C and tagged five-field keys remain compatible")

func _walk(entry: Dictionary, start: float, finish: float, hazards: Array = []) -> Dictionary:
	# At SPEED_MAX, the production ramp leaves exactly 25px of travel per frame.
	# Production physics and fairness margins stay unchanged, even in timer probes.
	return ModuleSolver.walk(hazards, entry, start, finish, RoadModules.SPEED_MAX,
		3000.0, 0.0, true, false)

func _test_handoffs_and_replay() -> void:
	var first := _walk({"C|2|5|1|89": []}, 0.0, 75.0)
	_check(bool(first["ok"]) and int(first["frames"]) == 3
		and (first["reach"] as Dictionary).has("C|2|2|1|86"),
		"first module preserves remaining clock and unfinished commitment")
	var transported: Dictionary = JSON.parse_string(JSON.stringify(first["reach"]))
	var second := _walk(transported, 75.0, 175.0)
	_check(bool(second["ok"]) and (second["reach"] as Dictionary).has("C|2|4|1|82"),
		"serialized module handoff and new crouch commitment preserve old 82-frame clock")
	var held_plan := [{"slot": 0, "frame": 3, "act": ModuleSolver.ACT_CROUCH}]
	_check(ModuleSolver.replay(held_plan, [], "C|2|2|1|86", 75.0, 175.0,
		RoadModules.SPEED_MAX, 3000.0, 0.0, false),
		"replay understands remaining timer beyond legacy first four fields")
	# A cow occupies X throughout both frames. Remaining=3 survives those two
	# steps; remaining=2 expires during the second and MUST fail, including replay.
	var cow := [{"kind": RoadModules.K_COW, "world": 37.5,
		"collider_w": RoadModules.COW_W}]
	var still_time := _walk({"C|2|1|1|3": []}, 0.0, 50.0, cow)
	var expires := _walk({"C|2|1|1|2": []}, 0.0, 50.0, cow)
	_check(bool(still_time["ok"]) and not bool(expires["ok"])
		and int(expires["frames"]) == 2,
		"timer makes otherwise-identical carried reach sets observably different")
	var plan := [{"slot": 0, "frame": 2, "act": ModuleSolver.ACT_CROUCH}]
	_check(ModuleSolver.replay(plan, cow, "C|2|1|1|3", 0.0, 50.0,
		RoadModules.SPEED_MAX, 3000.0, 0.0, false)
		and not ModuleSolver.replay(plan, cow, "C|2|1|1|2", 0.0, 50.0,
			RoadModules.SPEED_MAX, 3000.0, 0.0, false),
		"replay cannot erase remaining clock to invent a surviving duck route")
	var before_seam := _walk({"C|2|2|1|3": []}, 0.0, 25.0, cow)
	var after_seam := _walk(before_seam["reach"], 25.0, 75.0, cow)
	_check(bool(before_seam["ok"]) and not bool(after_seam["ok"]),
		"module seam cannot renew a cow-avoidance timer that runs out two steps later")
	var blocked := _walk({"G|2|3|5|0": []}, 0.0, 75.0)
	_check((blocked["reach"] as Dictionary).has("G|2|0|5|0"),
		"expired held-press suppression survives another module while commitment is pending")
	var blocked_cow := _walk({"G|2|0|5|0": []}, 0.0, 25.0, cow)
	_check(not bool(blocked_cow["ok"]),
		"an exhausted carried press is not a fresh crouch at module entry")

func _test_flying_cow_geometry() -> void:
	var cow := [{"kind": RoadModules.K_COW, "world": RoadModules.PLAYER_X,
		"collider_w": RoadModules.COW_W}]
	var apex := 0
	var trajectory := RoadModules.trajectory()
	for index in trajectory.size():
		if trajectory[index] > trajectory[apex]:
			apex = index
	var apex_state := "A%d" % apex
	var cow_box := ModuleSolver.hazard_box(cow[0], RoadModules.PLAYER_X)
	_check(not ModuleSolver.state_box(apex_state).intersects(cow_box)
		and not ModuleSolver.state_box("G").intersects(cow_box),
		"head-line cow is vertically clear at apex and standing: this probes stance-only X")
	_check(ModuleSolver.hits_hazard("G", cow, RoadModules.PLAYER_X, 0.0, 0.0)
		and ModuleSolver.hits_hazard(apex_state, cow, RoadModules.PLAYER_X, 0.0, 0.0)
		and not ModuleSolver.hits_hazard("C", cow, RoadModules.PLAYER_X, 0.0, 0.0),
		"same-X fly cow cannot be jumped over, but C can avoid it")
	for frame in RoadModules.air_frames():
		_check(ModuleSolver.hits_hazard("A%d" % frame, cow, RoadModules.PLAYER_X, 0.0, 0.0),
			"every air frame collides with a horizontally overlapping flying cow %d" % frame)
	var radius := RoadModules.COW_HALF_W + RoadModules.STAND_HALF_W
	for sign_value in [-1.0, 1.0]:
		for distance in [radius + 1.0, 180.0, 1700.0]:
			var far_cow := [{"kind": RoadModules.K_COW,
				"world": RoadModules.PLAYER_X + sign_value * distance,
				"collider_w": RoadModules.COW_W}]
			_check(not ModuleSolver.hits_hazard("G", far_cow, RoadModules.PLAYER_X, 0.0, 0.0)
				and not ModuleSolver.hits_hazard(apex_state, far_cow, RoadModules.PLAYER_X, 0.0, 0.0),
				"remote X never causes stance damage: %s" % str(sign_value * distance))
	var cactus := [{"kind": RoadModules.K_CACTUS, "world": RoadModules.PLAYER_X,
		"collider_w": RoadModules.CACTUS_HIT_W, "cactus_top": RoadModules.CACTUS_TOP_DEFAULT}]
	_check(not ModuleSolver.hits_hazard("A0", cactus, RoadModules.PLAYER_X, 0.0, 0.0)
		and not ModuleSolver.hits_hazard("A%d" % (RoadModules.air_frames() - 1),
			cactus, RoadModules.PLAYER_X, 0.0, 0.0)
		and ModuleSolver.hits_hazard("G", cactus, RoadModules.PLAYER_X, 0.0, 0.0),
		"cactus protection lasts for the jump and expires on landing")
	_check(ModuleSolver.hits_chaser("C", RoadModules.PLAYER_X, 0.0, 0.0)
		and not ModuleSolver.hits_chaser(apex_state, RoadModules.PLAYER_X, 0.0, 0.0),
		"ground chaser still hits C and can be jumped: no cow-rule overreach")

func _reset_player() -> void:
	Input.action_release("crouch")
	Input.action_release("jump")
	player.revive()
	player.set_controls_enabled(true)

func _player_step(key: String, desired: int) -> String:
	var opens := int(key.split("|")[2]) == 0
	var next_key := _next(key, desired)
	if opens:
		match int(next_key.split("|")[1]):
			ModuleSolver.ACT_NONE:
				Input.action_release("crouch")
				Input.action_release("jump")
			ModuleSolver.ACT_CROUCH:
				Input.action_release("jump")
				Input.action_press("crouch")
			ModuleSolver.ACT_JUMP:
				Input.action_release("crouch")
				player.jump()
	player._physics_process(DT)
	return next_key

func _compare_player(key: String, label: String) -> void:
	var stance := ModuleSolver.state_of(key)
	_check(player.is_ducking() == (stance == "C"), label + " duck posture")
	_check(absf(player.crouch_time_left - float(ModuleSolver.crouch_frames_left(key)) * DT) < 0.000001,
		label + " exact countdown")
	_check(player._crouch_suppressed == ModuleSolver.crouch_blocked(key), label + " held-press latch")
	var solver_box := ModuleSolver.state_box(stance)
	var actual_box := player.hitbox()
	_check(solver_box.position.distance_to(actual_box.position) < 0.0001
		and solver_box.size.distance_to(actual_box.size) < 0.0001,
		label + " unchanged real player hitbox / trajectory")

func _test_player_frames() -> void:
	_reset_player()
	var key := "G|0|0|0"
	for frame in range(1, 133):
		key = _player_step(key, ModuleSolver.ACT_CROUCH)
		_compare_player(key, "real held duck frame %d" % frame)
		if frame in [1, 89, 90, 91, 132]:
			_check(absf(player.crouch_time_left - float(maxi(0, 90 - frame)) * DT) < 0.000001,
				"explicit real first/last/timeout boundary %d" % frame)
	for frame in 6:
		key = _player_step(key, ModuleSolver.ACT_NONE)
		_compare_player(key, "real release frame %d" % frame)
	key = _player_step(key, ModuleSolver.ACT_CROUCH)
	_compare_player(key, "real repress starts new timer")
	_check(absf(player.crouch_time_left - 89.0 / 60.0) < 0.000001,
		"real fresh repress has 89/60 seconds left")
	# Test early release before the cap, then a legal jump out of C at a slot edge.
	for ignored in 5:
		key = _player_step(key, ModuleSolver.ACT_CROUCH)
	key = _player_step(key, ModuleSolver.ACT_NONE)
	_compare_player(key, "real early release")
	_check(not player.is_ducking() and player.crouch_time_left == 0.0,
		"release before 1.5 seconds stands early")
	for ignored in 5:
		key = _player_step(key, ModuleSolver.ACT_NONE)
	for ignored in 6:
		key = _player_step(key, ModuleSolver.ACT_CROUCH)
	key = _player_step(key, ModuleSolver.ACT_JUMP)
	_compare_player(key, "real witness jump out of crouch")
	_check(player.position.y < player.ground_y and not player.is_ducking(),
		"witness jump from C starts its unchanged impulse normally")
	# At the next free slot, fresh duck while still airborne snaps to the road.
	for ignored in 5:
		key = _player_step(key, ModuleSolver.ACT_NONE)
	key = _player_step(key, ModuleSolver.ACT_CROUCH)
	_compare_player(key, "real airborne duck cancels jump")
	_check(player.is_on_ground() and player.is_ducking()
		and absf(player.crouch_time_left - 89.0 / 60.0) < 0.000001,
		"fresh duck still lands immediately, without arc/stance retuning")

func _test_player_pause() -> void:
	# Re-enable the real node's scheduler, then pause the real SceneTree before its
	# next physics update. This tests process policy, not a manually disabled node.
	var before := player.crouch_time_left
	player.set_physics_process(true)
	get_tree().paused = true
	for ignored in 8:
		await get_tree().physics_frame
	_check(player.crouch_time_left == before and player.is_ducking(),
		"real scene pause consumes no crouch countdown")
	player.set_physics_process(false)
	get_tree().paused = false
	player._physics_process(0.0)
	_check(player.crouch_time_left == before, "zero physics delta also consumes no timer")

func _test_held_duck_jump() -> void:
	_reset_player()
	Input.action_press("crouch")
	for ignored in 12:
		player._physics_process(DT)
	_check(player.is_ducking(), "real held-duck jump fixture begins in C")
	player.jump() # Deliberately KEEP crouch physically held, unlike exclusive witnesses.
	player._physics_process(DT)
	var key := "A0|2|5|5|0"
	_compare_player(key, "real simultaneous held duck + jump")
	for frame in 54:
		key = _next(key, ModuleSolver.ACT_CROUCH)
		player._physics_process(DT)
		_compare_player(key, "real jump-suppressed held duck frame %d" % frame)
	_check(player.is_on_ground() and not player.is_ducking() and player._crouch_suppressed,
		"landing with old duck still held does not re-duck or replenish timer")
	Input.action_release("crouch")
	player._physics_process(DT)
	_check(not player._crouch_suppressed, "release clears real jump suppression")
	Input.action_press("crouch")
	player._physics_process(DT)
	_check(player.is_ducking() and absf(player.crouch_time_left - 89.0 / 60.0) < 0.000001,
		"fresh duck after jump suppression receives only its first 89/60 seconds")

## A counterfactual copy of the previously read unlimited-crouch transitions is
## used ONLY for a state-count/cost baseline. It never proves a production route.
func _legacy_successors(key: String) -> Array:
	var parts := key.split("|")
	var st := String(parts[0])
	var act := int(parts[1])
	var left := int(parts[2])
	var mask := int(parts[3])
	if left > 0:
		var held_st := ModuleSolver.fall_step(st)
		if act == ModuleSolver.ACT_CROUCH:
			held_st = "C"
		elif act == ModuleSolver.ACT_JUMP and not st.begins_with("A"):
			held_st = "A0"
		var next_mask := mask & ~ModuleSolver.HELD_JUMP if act == ModuleSolver.ACT_JUMP else mask
		return ["%s|%d|%d|%d" % [held_st, act, left - 1, next_mask]]
	var out := ["%s|0|5|0" % ModuleSolver.fall_step(st), "C|2|5|1"]
	if mask & ModuleSolver.HELD_JUMP == 0 and st in ["G", "C"]:
		out.append("A0|1|5|0")
	return out

func _frontier_run(timed: bool, frames: int) -> Dictionary:
	var reach := {"G|0|0|0": true}
	var peak := reach.size()
	var began := Time.get_ticks_usec()
	for frame in frames:
		var next := {}
		for key in reach.keys():
			var choices: Array = ModuleSolver.successors(String(key)) if timed else _legacy_successors(String(key))
			for choice in choices:
				next[choice] = true
		reach = next
		peak = maxi(peak, reach.size())
	return {"peak": peak, "final": reach.size(), "us": Time.get_ticks_usec() - began}

func _test_frontier_performance() -> void:
	var old_cost := 0
	var new_cost := 0
	var old_peak := 0
	var new_peak := 0
	for trial in 5:
		var legacy := _frontier_run(false, 360)
		var timed := _frontier_run(true, 360)
		old_cost += int(legacy["us"])
		new_cost += int(timed["us"])
		old_peak = maxi(old_peak, int(legacy["peak"]))
		new_peak = maxi(new_peak, int(timed["peak"]))
	_check(new_peak > old_peak,
		"finite-clock frontier retains distinct crouch ages instead of merging away proof")
	print("STANCE_FRONTIER_BENCH frames=360 trials=5 legacy_peak=%d timed_peak=%d legacy_mean_us=%d timed_mean_us=%d" % [
		old_peak, new_peak, old_cost / 5, new_cost / 5])

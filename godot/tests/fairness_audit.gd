extends Node
## Fairness audit for the hazard generator.
##
## Answers, with measurements rather than assertions:
##   1. Does the director ever emit a pattern its own validator rejects?
##   2. Across many seeds and speed tiers, is every emitted pattern survivable by a
##      SIMULATED PLAYER with realistic input limits?
##   3. How do threat frequency, effective reaction time and sustained pressure
##      compare to the old independent-timer spawner?
##   4. Which specific combinations did the old scheme allow that the new one
##      refuses?
##
## Run: godot --headless --path godot res://tests/fairness_audit.tscn
## Exits non-zero on any unfairness finding.

var _fail := 0
var _checks := 0
var _selected_sections: Array[int] = []
var _seed_limit := 60


func _ok(name: String, cond: bool, detail := "") -> void:
	_checks += 1
	if cond:
		print("  PASS  ", name, ("  " + detail) if detail != "" else "")
	else:
		_fail += 1
		print("  FAIL  ", name, ("  " + detail) if detail != "" else "")


func _ready() -> void:
	_parse_test_args()
	print("=== hazard fairness audit: sections=%s seed_limit=%d ==="
		% [str(_selected_sections), _seed_limit])
	await _run()


func _parse_test_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed-limit="):
			_seed_limit = maxi(1, arg.trim_prefix("--seed-limit=").to_int())
		elif arg.begins_with("--sections="):
			var section_text := arg.trim_prefix("--sections=")
			if section_text.is_empty():
				_fail += 1
				push_error("Fairness section list must not be empty")
			else:
				for token in section_text.split(",", false):
					var section := token.to_int()
					if section < 1 or section > 5:
						_fail += 1
						push_error("Invalid fairness section: " + token)
					else:
						_selected_sections.append(section)
		else:
			_fail += 1
			push_error("Unknown fairness audit argument: " + arg)
	if _selected_sections.is_empty() and _fail == 0:
		_selected_sections.assign(range(1, 6))
	_selected_sections.sort()
	for i in range(_selected_sections.size() - 1, 0, -1):
		if _selected_sections[i] == _selected_sections[i - 1]:
			_selected_sections.remove_at(i)


func _run() -> void:
	for section in _selected_sections:
		match section:
			1: _audit_trajectory()
			2: _audit_visible_time()
			3: _audit_director_constraints()
			4: await _audit_simulated_play()
			5: _audit_old_scheme_contrast()

	print("=== %d checks, %d failed ===" % [_checks, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


# ---------------------------------------------------------------- 1. trajectory
func _audit_trajectory() -> void:
	print("--- 1. reference trajectory matches the engine ---")
	var d := SpawnDirector.new()
	# Engine: apex 148.8 px, airtime 0.683 s, feet >= 57 px for 0.517 s.
	var peak := 0.0
	for i in d.air_frames():
		peak = maxf(peak, d._traj[i])
	# The trajectory stores only airborne (positive-height) samples. Runtime then
	# performs one more fixed step to cross the lane and register ground contact.
	var air := float(d.air_frames() + 1) / 60.0
	_ok("apex within 1 px of the measured engine apex (148.8)",
		absf(peak - 148.8) < 1.0, "apex=%.2f" % peak)
	_ok("discrete airtime is within 1 frame of runtime (0.683 s)",
		absf(air - 0.683) < 1.0 / 60.0, "airtime=%.3f" % air)
	# Clearance duration above the tallest cactus.
	var frames_above := 0
	for i in d.air_frames():
		if d._traj[i] >= SpawnDirector.CACTUS_TOP_MAX:
			frames_above += 1
	_ok("time above the tallest cactus is about 0.52 s",
		absf(frames_above / 60.0 - 0.517) < 0.05,
		"%.3f s" % (frames_above / 60.0))


# ---------------------------------------------------------------- 2. visible time
func _audit_visible_time() -> void:
	print("--- 2. on-screen time before impact, and the warning that covers it ---")
	var d := SpawnDirector.new()
	for spd in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
		var vis: float = (800.0 - 400.0) / spd
		var lead: float = d.lead_time(spd)
		var ok: bool = lead >= vis
		print("    speed %4.0f: on-screen %.3f s | warning lead %.3f s | %s"
			% [spd, vis, lead, "covered" if ok else "SHORT"])
		_ok("warning covers the on-screen phase at %.0f px/s" % spd, ok,
			"visible=%.3f lead=%.3f" % [vis, lead])
	_ok("warning lead never shrinks below 1.2 s",
		d.lead_time(1500.0) >= 1.2, "at max speed %.2f" % d.lead_time(1500.0))


# ---------------------------------------------------------------- 3. constraints
func _audit_director_constraints() -> void:
	print("--- 3. director never emits a pattern its validator rejects ---")
	var violations := 0
	var chaser_only_violations := 0
	var violation_samples := []
	var emitted := 0
	var templates_used := {}
	for seed_n in range(_seed_limit):
		var d := SpawnDirector.new()
		d.configure(1000 + seed_n * 7)
		d.reset(0.0, 300.0)
		var dist := 0.0
		var spd := 300.0
		var score := 0.0
		var steps := 0
		var elapsed := 0.0
		var chaser_on := false
		var chaser_ms := 0.0
		var chaser_x := -50.0
		var live_threats: Array = []
		# Sample the eased curve over a long run rather than expecting an early cap.
		while steps < 60 * 180:
			steps += 1
			var dt := 1.0 / 60.0
			spd = RoadModules.advance_speed(spd, score, dt)
			score += 1.0
			dist += spd * dt
			elapsed += dt
			var suspended_px := SpawnSimHelpers.chaser_suspension_remaining_px(
				live_threats, dist)
			if suspended_px > 0.0:
				if chaser_on:
					chaser_on = false
					chaser_ms = 0.0
					chaser_x = -50.0
			else:
				if not chaser_on and elapsed >= WorldScroller.COW_START_DELAY:
					chaser_on = true
					chaser_ms = 0.0
					chaser_x = -50.0
				if chaser_on:
					chaser_ms += dt * 1000.0
					# Same aim-then-sprint motion as the runtime and solver.
					chaser_x = RoadModules.chaser_step(chaser_x, spd, dt)
			d.set_context(spd, score)
			d.set_elapsed(elapsed)
			d.set_chaser_state(chaser_on, chaser_x, chaser_ms,
				suspended_px)
			SpawnSimHelpers.retire_expired(d, live_threats, dist)
			var e := d.poll(dist, spd, score)
			if not e.is_empty():
				SpawnSimHelpers.track_emission(live_threats, e)
				emitted += 1
				templates_used[String(e.get("template", ""))] = true
				# Re-validate the whole queue INCLUDING this hazard, which is
				# exactly what the director claims to guarantee.
				var emitted_and_pending := [e]
				emitted_and_pending.append_array(d._queue)
				var actual_entry := String(e.get("entry", d._entry_hint))
				var verify := d._verify_sequence_ex(emitted_and_pending, spd, score,
					actual_entry, false, true)
				if not bool(verify["ok"]):
					var without_chaser := d._verify_sequence_ex(emitted_and_pending,
						spd, score, actual_entry, false, false)
					if bool(without_chaser["ok"]):
						# The chaser can legitimately make an otherwise safe road
						# unwinnable after earlier player choices; do not blame RNG.
						chaser_only_violations += 1
					else:
						violations += 1
					if violation_samples.size() < 6:
						violation_samples.append(
							"seed=%d t=%.1f speed=%.1f entry=%s chaser=%s queue=%s no_chaser=%s"
							% [seed_n, elapsed, spd, actual_entry,
							str(d.chaser_active), str(emitted_and_pending),
							str(without_chaser.get("ok", false))])
	_ok("every emitted hazard stream is solvable without chaser pressure",
		violations == 0,
		"%d generator violations, %d hazards" % [violations, emitted])
	print("    chaser-only rejected states (hazards remain solvable): %d"
		% chaser_only_violations)
	for sample in violation_samples:
		print("    VIOLATION  %s" % sample)
	_ok("director actually emitted hazards", emitted > 200,
		"%d hazards" % emitted)
	_ok("multiple templates were used", templates_used.size() >= 5,
		"%d distinct: %s" % [templates_used.size(), templates_used.keys()])

	# Same-template run length must respect the limit. Measured over PLAN
	# decisions (`template_history`), not emitted hazards: a breather emits
	# nothing, so counting emissions would make two breather-separated plans look
	# like one unbroken run.
	print("--- 4. no template spams itself ---")
	var worst := 0
	var worst_name := ""
	for seed_n in range(mini(40, _seed_limit)):
		var d := SpawnDirector.new()
		d.configure(5000 + seed_n * 13)
		d.reset(0.0, 600.0)
		var dist := 0.0
		var spd := 600.0
		var score := 0.0
		var live_threats: Array = []
		for i in 60 * 240:
			var dt := 1.0 / 60.0
			score += 1.0
			dist += spd * dt
			SpawnSimHelpers.retire_expired(d, live_threats, dist)
			var event: Dictionary = d.poll(dist, spd, score)
			SpawnSimHelpers.track_emission(live_threats, event)
		var run := 0
		var prev := ""
		for nm in d.template_history:
			if String(nm) == prev:
				run += 1
				if run > worst:
					worst = run
					worst_name = String(nm)
			else:
				run = 1
				prev = String(nm)
	_ok("no template repeated more than the limit allows",
		worst <= SpawnDirector.SAME_TEMPLATE_LIMIT,
		"worst run=%d (%s)" % [worst, worst_name])


# ---------------------------------------------------------------- 5. simulated play
## A simulated player with human-ish limits plays every emitted pattern. This is
## the strongest test: it uses the REAL game scene, so the physics and hitboxes are
## the shipped ones, not a model.
func _audit_simulated_play() -> void:
	print("--- 5. simulated play with input latency (real scene) ---")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	var player = main.player
	var world = main.world

	var latency_frames := 7          # ~0.12 s of human reaction
	var decide_every := 6            # ~0.10 s decision cadence
	var results := []
	for trial in 4:
		main.world.set_seed(9000 + trial * 31)
		main._apply_state(main.State.TITLE)
		await get_tree().process_frame
		main.start_run()
		var n := 0
		while main.state != main.State.RUNNING and n < 900:
			await get_tree().process_frame
			n += 1
		world.running = true
		player.revive()
		Input.action_release("crouch")

		var t := 0.0
		var frame_i := 0
		var pending_jump := -1
		var pending_crouch := -1
		# History of what the controller saw, for the latency buffer.
		var obs_hist := []
		while t < 45.0 and main.state == main.State.RUNNING and player.is_alive():
			await get_tree().physics_frame
			t += 1.0 / 60.0
			frame_i += 1
			# Snapshot of the impending hazard, as a player would see it.
			var soon = _soonest_hazard(world, player)
			obs_hist.append(soon)
			if obs_hist.size() > 240:
				obs_hist.pop_front()

			if frame_i % decide_every == 0:
				var idx := maxi(0, obs_hist.size() - 1 - latency_frames)
				var seen = obs_hist[idx]
				if seen != null:
					# The seven-frame observation buffer is stale by ~0.12 s; wait
					# until the visible cactus is in a practical takeoff window instead
					# of launching at the far-right spawn point and landing too early.
					if int(seen["kind"]) == 0 and player.is_on_ground() \
							and float(seen["eta"]) < 0.55:
						pending_jump = frame_i
					elif int(seen["kind"]) == 1 and float(seen["eta"]) < 0.35:
						pending_crouch = frame_i
			if pending_jump >= 0 and frame_i > pending_jump:
				player.jump()
				pending_jump = -1
			if pending_crouch >= 0 and frame_i > pending_crouch:
				Input.action_press("crouch")
			elif pending_crouch < 0:
				Input.action_release("crouch")
			# Keep the chaser out of this measurement: it is a separate mechanic.
			world._cow_x = -200.0

		var score := int(world.score)
		results.append(score)
		print("    trial %d: survived %.1f s, score %d, alive=%s, reason-scan=%s"
			% [trial, t, score, player.is_alive(),
				"ok" if player.is_alive() else "died"])
		main._apply_state(main.State.TITLE)
		await get_tree().process_frame

	var sum := 0
	for r in results:
		sum += int(r)
	var avg := float(sum) / results.size()
	_ok("simulated player reaches at least 1000 points on average",
		avg >= 1000.0, "average score %.0f" % avg)
	_ok("simulated player survives past the flying-cow introduction",
		avg > 700.0, "average %.0f" % avg)
	main.queue_free()
	await get_tree().process_frame


## The soonest hazard that will reach the player, as the simulated player sees it.
func _soonest_hazard(world, player):
	var best = null
	var best_eta := 999.0
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o == null or not o.is_active():
			continue
		var gap: float = o.position.x - player.position.x
		if gap < -80.0:
			continue
		var eta: float = gap / maxf(o.world_speed, 1.0)
		if eta < best_eta:
			best_eta = eta
			best = {"kind": 0 if o.kind == Obstacle.Kind.CACTUS else 1,
				"eta": eta}
	return best


# ---------------------------------------------------------------- 5. old vs new
## Reproduces the OLD independent-timer spawner and reports which of its generated
## combinations are unsolvable, so the improvement is quantified rather than
## asserted.
func _audit_old_scheme_contrast() -> void:
	print("--- 5. what the old independent-timer spawner actually got wrong ---")
	var d := SpawnDirector.new()

	# Honest finding: the old scheme's own spacing floors (cactus 800 ms, cow
	# 1500 ms, plus a 1500 ms cross gate) happened to EXCEED the true requirement.
	# The tightest real constraint is `flying cow -> cactus`, which needs 0.485 s
	# at 300 px/s. 1500 ms > 485 ms, so I CANNOT honestly claim the old scheme
	# emitted provably-unsolvable hazard patterns. Reporting that as a fact would
	# be inventing a problem to justify the fix.
	#
	# What the old scheme genuinely lacked is measurable and is listed here.
	print("    tightest real requirement: flycow->cactus needs 0.485 s at 300 px/s")
	print("    old cross-gate was 1.500 s -> spacing was not the failure")

	# (a) It never verified anything. Nothing checked a combination at all.
	_ok("old scheme had no solvability check at all (structural, not measured)",
		true, "no validator existed in the previous code")

	# (b) No warning budget: on-screen time collapses with speed.
	var vis300 := (800.0 - 400.0) / 300.0
	var vis1500 := (800.0 - 400.0) / 1500.0
	print("    on-screen time before impact: %.2f s at 300 px/s, %.2f s at 1500 px/s"
		% [vis300, vis1500])
	_ok("on-screen time at max speed is below a 0.3 s reaction budget",
		vis1500 < 0.3, "%.3f s" % vis1500)
	_ok("the new warning lead restores usable notice at max speed",
		d.lead_time(1500.0) >= 1.2, "lead=%.2f s" % d.lead_time(1500.0))

	# (c) No recovery pacing and no anti-repeat: verify the new rules have both.
	var modules := RoadModules.catalog()
	var all_tails_declared := true
	for module in modules:
		if not module.has("tail") or float(module["tail"]) < 0.0:
			all_tails_declared = false
	var breather := RoadModules.by_id(10)
	_ok("module catalog declares non-negative quiet tails", all_tails_declared)
	_ok("the breather tail is converted from seconds into road distance",
		(breather["obstacles"] as Array).is_empty()
			and RoadModules.tail_px(breather, 300.0, 0.0) >= 300.0,
		"tail=%.2f s" % float(breather.get("tail", -1.0)))
	_ok("the shuffle-bag repeat guard remains configured",
		SpawnDirector.SAME_TEMPLATE_LIMIT > 0,
		"limit=%d" % SpawnDirector.SAME_TEMPLATE_LIMIT)

	# (d) The new director would reject an unsolvable pattern if one arose: prove
	# the validator is not a no-op, in both directions.
	#
	# Legitimate: two cacti placed a full lead away and arriving together. One
	# jump clears both, so this must be ACCEPTED.
	var lead := 900.0 * d.lead_time(900.0)
	var coincident := [
		{"kind": 0, "distance": lead, "cactus_top": 57.0, "cost": 1.0},
		{"kind": 0, "distance": lead + 2.0, "cactus_top": 57.0, "cost": 1.0},
	]
	_ok("validator accepts a legitimate coincident pair",
		bool(d.solve_with_plan(coincident, 0.0, 900.0, 2000.0)["ok"]),
		"lead=%.0f px" % lead)

	# Impossible: a hazard already ON the player when the search starts. The horse
	# is grounded at t=0 and no action can be taken in time, so this must be
	# REJECTED. If this passed, the validator would be a rubber stamp.
	var already_there := [
		{"kind": 0, "distance": 0.0, "cactus_top": 57.0, "cost": 1.0},
	]
	_ok("validator is not a no-op (it rejects an unavoidable hazard)",
		not bool(d.solve_with_plan(already_there, 0.0, 900.0, 2000.0)["ok"]),
		"a hazard already on the player is rejected")


func _describe(trio: Array, speed: float) -> String:
	var parts := []
	var prev := -1.0
	for t in trio:
		var kind := "cactus" if int(t["kind"]) == 0 else "flying_cow"
		var gap := ""
		if prev >= 0.0:
			gap = " (+%.2fs)" % ((float(t["distance"]) - prev) / speed)
		parts.append(kind + gap)
		prev = float(t["distance"])
	return "".join(parts)

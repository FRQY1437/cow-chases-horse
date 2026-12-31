extends SceneTree
## Are any challenge templates effectively disabled?
##
## The solver rejects any candidate it cannot prove solvable, and the budget
## rejects any that would exceed the cap. If a template is rejected every time it
## is drawn, it is dead weight: it still costs a reroll and it never reaches the
## player. This reports how often each template is actually EMITTED against how
## often it was PLANNED, over many seeds and the whole speed ramp.

func _init() -> void:
	var planned := {}
	var emitted := {}
	var fallbacks := 0
	var total_emitted := 0
	for s in 40:
		var d := SpawnDirector.new()
		d.configure(9000 + s * 37)
		d.set_chaser_state(false, -50.0, 0.0)
		d.reset(0.0, 300.0)
		var dist := 0.0
		var sp := 300.0
		var score := 0.0
		var dt := 1.0 / 60.0
		var t := 0.0
		var seen_before := {}
		var chaser_on := false
		var chaser_ms := 0.0
		var chaser_x := -50.0
		var live_threats: Array = []
		while t < 200.0:
			sp = RoadModules.advance_speed(sp, score, dt)
			score += RoadModules.SCORE_PER_SECOND * dt
			dist += sp * dt
			t += dt
			if not chaser_on and t >= WorldScroller.COW_START_DELAY:
				chaser_on = true
				chaser_x = -50.0
				chaser_ms = 0.0
			if chaser_on:
				chaser_ms += dt * 1000.0
				chaser_x = RoadModules.chaser_step(chaser_x, sp, dt)
			d.set_context(sp, score)
			d.set_elapsed(t)
			d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
			SpawnSimHelpers.retire_expired(d, live_threats, dist)
			var before := d.template_history.size()
			var e := d.poll(dist, sp, score)
			# Every template appended to the history since the last poll was PLANNED.
			for i in range(before, d.template_history.size()):
				var nm := String(d.template_history[i])
				planned[nm] = int(planned.get(nm, 0)) + 1
			if not e.is_empty():
				SpawnSimHelpers.track_emission(live_threats, e)
				var nm2 := String(e.get("template", ""))
				emitted[nm2] = int(emitted.get(nm2, 0)) + 1
				total_emitted += 1
				if nm2 == "fallback":
					fallbacks += 1

	print("total hazards emitted: %d ; fallback: %d (%.1f%%)"
		% [total_emitted, fallbacks,
			100.0 * float(fallbacks) / maxf(1.0, float(total_emitted))])
	print("template          planned  emitted  emit/plan")
	var all_names := {}
	for k in planned:
		all_names[k] = true
	for k in emitted:
		all_names[k] = true
	var names := all_names.keys()
	names.sort()
	var dead := []
	for nm in names:
		var p := int(planned.get(nm, 0))
		var e2 := int(emitted.get(nm, 0))
		var ratio := float(e2) / maxf(1.0, float(p))
		print("%-16s %7d %8d %8.2f" % [nm, p, e2, ratio])
		# `breather` carries NO hazards by design -- it is the recovery beat, so
		# "planned but zero emitted" is its correct behaviour, not a dead template.
		if nm == "breather":
			continue
		if p > 20 and e2 == 0:
			dead.append(nm)
	# The backstop should be the exception, not the rule: if it fires for a large
	# share of hazards, the template picker is failing and the variety is fake.
	var fallback_share := 100.0 * float(fallbacks) / maxf(1.0, float(total_emitted))
	var fb_ok := fallback_share < 15.0
	print("fallback share %.1f%% (limit 15%%)  %s"
		% [fallback_share, "OK" if fb_ok else "TOO HIGH"])
	if dead.is_empty() and fb_ok:
		print("PASS  every threat template was emitted; backstop is rare")
	else:
		if not dead.is_empty():
			print("FAIL  planned but never emitted: %s" % str(dead))
	quit(0 if (dead.is_empty() and fb_ok) else 1)

extends Node
## Multi-seed check: every emission is recorded against its complete accepted
## module, and cow/cactus phase composition respects the late-run gates.

func _ready() -> void:
	var violations := 0
	var emitted := 0
	var early_flying_cows := 0
	var late_flying_cows := 0
	var dense_late_modules := 0
	var d := SpawnDirector.new()
	for seed_n in 20:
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
		var seed_emitted := 0
		while steps < 60 * 90:
			steps += 1
			var dt := 1.0 / 60.0
			spd = RoadModules.advance_speed(spd, score, dt)
			score += 1.0
			dist += spd * dt
			elapsed += dt
			if not chaser_on and elapsed >= WorldScroller.COW_START_DELAY:
				chaser_on = true
				chaser_ms = 0.0
				chaser_x = -50.0
			if chaser_on:
				chaser_ms += dt * 1000.0
				chaser_x = RoadModules.chaser_step(chaser_x, spd, dt)
			d.set_context(spd, score)
			d.set_elapsed(elapsed)
			d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
			for i in range(live_threats.size() - 1, -1, -1):
				var live: Dictionary = live_threats[i]
				if dist >= float(live["release"]):
					d.note_threat_resolved(int(live["id"]))
					live_threats.remove_at(i)
			var e := d.poll(dist, spd, score)
			if e.is_empty():
				continue
			live_threats.append({"id": int(e["id"]),
				"release": float(e["distance"]) + RoadModules.live_tail_px()})
			emitted += 1
			seed_emitted += 1
			var module := RoadModules.by_id(int(e.get("module_id", 0)))
			var module_cacti := 0
			for planned_obstacle in module.get("obstacles", []):
				if int(planned_obstacle["k"]) == RoadModules.K_CACTUS:
					module_cacti += 1
			if int(e["kind"]) == RoadModules.K_COW:
				if elapsed < WorldScroller.FLYING_COW_SPAWN_DELAY:
					early_flying_cows += 1
				else:
					late_flying_cows += 1
			if elapsed >= WorldScroller.FLYING_COW_SPAWN_DELAY \
					and module_cacti > 1:
				dense_late_modules += 1
			var recorded := false
			for instance in d.module_instances:
				var planned: Array = instance["planned"]
				var spawned: Array = instance["spawned"]
				if int(e["id"]) in planned and int(e["id"]) in spawned:
					recorded = true
					break
			if not recorded:
				violations += 1
				print("    emitted hazard missing from its full-module ledger: seed=%d t=%.2f id=%d module=%d"
					% [seed_n, elapsed, int(e["id"]), int(e.get("module_id", 0))])
		# Progress per seed keeps a stall visible instead of silent.
		print("  seed %d: emitted=%d total=%d violations=%d" % [seed_n,
			seed_emitted, emitted, violations])
	if early_flying_cows > 0:
		violations += early_flying_cows
	if dense_late_modules > 0:
		violations += dense_late_modules
	if late_flying_cows == 0:
		violations += 1
	print("=== emission guarantee ===")
	print("  emitted %d hazards, %d violations" % [emitted, violations])
	print("  flying cows before unlock=%d; after unlock=%d; dense late modules=%d"
		% [early_flying_cows, late_flying_cows, dense_late_modules])
	get_tree().quit(1 if violations > 0 else 0)

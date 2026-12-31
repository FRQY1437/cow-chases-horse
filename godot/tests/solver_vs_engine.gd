extends Node
## Ground-truth check: replay the solver's WITNESS PLAN in the real scene.
##
## The solver claims "a survivable route exists". The strongest way to check that
## claim is not to write another policy (whose bugs look like unfairness) but to
## take the exact action sequence the solver found and drive the real game with it.
## If the horse survives, the model and the engine agree.
##
## Cheap: one replay per case, not an exhaustive search.

var main: Node = null
var player = null
var world = null


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	await _run()
	# A test that can reach its end must SAY so and exit. Without this, any failure
	# that prevents `_run` from finishing leaves the process running with no output
	# -- indistinguishable from a hang, and impossible to tell apart from a real
	# regression in CI.
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(0)


func _wait_running() -> void:
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1


## Drive the real scene with the solver's plan. `plan` entries are
## 0=none 1=jump 2=crouch, one per decision slot of DECISION_FRAMES frames.
func _replay(kinds: Array, seps: Array, speed: float, plan: Array) -> bool:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	await _wait_running()
	world.speed = speed
	world.running = true
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame

	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	await get_tree().physics_frame

	# Match the solver's geometry: hazard reaches the horse at `distance`.
	var lead := speed * SpawnDirector.LEAD_BASE
	var off := 0.0
	for i in kinds.size():
		if i > 0:
			off += seps[i - 1]
		world._spawn(kinds[i], 380.0 + lead + off)

	var frame_i := 0
	var slot := 0
	var step := SpawnDirector.DECISION_FRAMES
	while frame_i < 300 and main.state == main.State.RUNNING \
			and player.is_alive():
		await get_tree().physics_frame
		world.speed = speed
		frame_i += 1
		if frame_i % step == 0:
			if slot < plan.size():
				match plan[slot]:
					0:
						Input.action_release("crouch")
					1:
						Input.action_release("crouch")
						player.jump()
					2:
						Input.action_press("crouch")
				slot += 1
	# Only count as surviving if every hazard has actually cleared the horse.
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() and o.position.x > 300.0:
			return false
	return player.is_alive()


func _run() -> void:
	print("=== solver witness replayed in the REAL scene ===")
	var d := SpawnDirector.new()
	var cases := [
		{"name": "cactus+cactus coincident", "kinds": [0, 0], "seps": [0.0]},
		{"name": "cactus+flycow coincident", "kinds": [0, 1], "seps": [0.0]},
		{"name": "flycow+cactus coincident", "kinds": [1, 0], "seps": [0.0]},
		{"name": "cactus then +40px flycow", "kinds": [0, 1], "seps": [40.0]},
		{"name": "flycow then +146px cactus", "kinds": [1, 0], "seps": [146.0]},
		{"name": "flycow then +300px cactus", "kinds": [1, 0], "seps": [300.0]},
	]
	var disagreements := 0
	var checks := 0
	for spd_v in [300.0, 600.0, 1200.0]:		var spd: float = float(spd_v)
		d._speed = spd
		d._score = 3000.0
		print("--- speed %.0f ---" % spd)
		for c in cases:
			var kinds: Array = c["kinds"]
			var seps: Array = c["seps"]
			# Explicit type: the loop variable is untyped, so `spd * const` cannot be
			# inferred. A modern GDScript build rejects the whole script for it, and
			# because the scene then loads NOTHING the run sits idle for ever instead
			# of failing loudly -- which is exactly how this file appeared to "hang".
			var base: float = spd * SpawnDirector.LEAD_BASE
			var es := []
			var off := 0.0
			for i in kinds.size():
				if i > 0:
					off += seps[i - 1]
				es.append({"kind": kinds[i], "distance": base + off,
					"cactus_top": 52.0, "cost": 1.0})
			var res := d.solve_with_plan(es, 0.0, spd, 3000.0)
			var ok := bool(res["ok"])
			var plan: Array = res["plan"]
			var survived := false
			if ok:
				survived = await _replay(kinds, seps, spd, plan)
			checks += 1
			if ok and not survived:
				disagreements += 1
			var verdict := "n/a"
			if ok:
				verdict = "survived" if survived else "DIED (solver wrong!)"
			print("    %-26s solver=%-5s plan=%-14s -> %s"
				% [c["name"], ok, str(plan), verdict])
	print("=== %d cases, %d solver-vs-engine disagreements ==="
		% [checks, disagreements])
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(1 if disagreements > 0 else 0)

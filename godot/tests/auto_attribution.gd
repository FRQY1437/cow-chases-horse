extends Node
## DISCRIMINATE the auto-driver score drop.
##
## The question from the last round: is the average ~850 (down from a reported
## ~3600) caused by (a) the auto-driver not understanding the new edge-armed crouch
## semantics, or (b) the solver emitting genuinely harder patterns?
##
## Method: run the SAME live game twice, and log HOW the horse died each time.
##   * If deaths are dominated by `flying_cow` while the driver was mid-jump (i.e.
##     it wanted to duck but could not), that is (a): a harness problem.
##   * If deaths are spread across cactus/cow/chaser with the horse standing still
##     and no input pending, that is (b): the patterns got harder.
##
## This does not change the game; it only measures it.

var main: Node = null
var _done := false


func _ready() -> void:
	get_tree().create_timer(120.0).timeout.connect(func():
		if not _done:
			_done = true
			print("[!] watchdog fired")
			get_tree().quit(1))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main.auto_play = true
	await _run()
	_done = true
	get_tree().quit(0)


func _run() -> void:
	print("=== auto-driver death attribution (live game, 6 runs) ===")
	var reasons := {}
	var jumped_when_hit := 0
	var ducked_when_hit := 0
	var total := 0
	var scores := []
	for trial in 6:
		main._apply_state(main.State.TITLE)
		await get_tree().process_frame
		main.start_run()
		var n := 0
		while main.state != main.State.RUNNING and n < 900:
			await get_tree().process_frame
			n += 1
		var player = main.player
		var world = main.world
		var t := 0.0
		var was_air := false
		var was_duck := false
		while t < 45.0 and main.state == main.State.RUNNING and player.is_alive():
			await get_tree().physics_frame
			t += 1.0 / 60.0
			was_air = not player.is_on_ground()
			was_duck = player.is_ducking()
		# Attribute the death.
		var reason := "survived"
		if not player.is_alive():
			# Which hazard is closest / overlapping?
			var pbox: Rect2 = player.hitbox()
			var best := ""
			for child in world.obstacles.get_children():
				var o := child as Obstacle
				if o == null or not o.is_active():
					continue
				var near := absf(o.position.x - player.position.x)
				if near < 90.0:
					best = String(o.death_reason())
			if best == "":
				best = "chaser" if world.cow_active() else "unknown"
			reason = best
		reasons[reason] = int(reasons.get(reason, 0)) + 1
		total += 1
		scores.append(int(world.score))
		if not player.is_alive():
			if was_air:
				jumped_when_hit += 1
			if was_duck:
				ducked_when_hit += 1
		print("  run %d: reason=%-11s score=%4d  time=%.1fs  (air=%s duck=%s)"
			% [trial, reason, int(world.score), t, was_air, was_duck])

	var sum := 0
	for s in scores:
		sum += int(s)
	print("--- attribution over %d runs ---" % total)
	for k in reasons:
		print("    %-11s %d" % [k, int(reasons[k])])
	print("    deaths while airborne: %d ; while ducking: %d"
		% [jumped_when_hit, ducked_when_hit])
	print("    average score %d" % int(sum / maxf(1.0, float(scores.size()))))

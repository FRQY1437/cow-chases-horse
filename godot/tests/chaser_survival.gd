extends Node
## Measures how survivable the run is with the chaser active, using the same
## auto-driver the capture harness uses. This answers "does the cow make runs
## unfairly short?" with measurements instead of reasoning.
##
## Prints one line per simulated run and a summary.

var main: Node = null


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	await _run()


func _run() -> void:
	main.auto_play = true
	print("=== chaser survivability (auto-driver, 6 runs x 60 s cap) ===")
	var totals: Array = []
	for trial in 6:
		main._apply_state(main.State.TITLE)
		await get_tree().process_frame
		main.start_run()
		var n := 0
		while main.state != main.State.RUNNING and n < 900:
			await get_tree().process_frame
			n += 1
		var elapsed := 0.0
		while elapsed < 60.0 and main.state == main.State.RUNNING:
			await get_tree().physics_frame
			elapsed += 1.0 / 60.0
			if not main.player.is_alive():
				# Report the exact geometry at the moment of death.
				var pb: Rect2 = main.player.hitbox()
				var cb: Rect2 = main.world.cow_hitbox()
				print("    DEATH at t=%.2f: player_box=%s cow_box=%s cow_x=%.0f on_ground=%s ducking=%s"
					% [elapsed, pb, cb, main.world._cow_x,
						main.player.is_on_ground(), main.player.is_ducking()])
				var nearest_cactus := ""
				for child in main.world.obstacles.get_children():
					var o := child as Obstacle
					if o != null and o.is_active():
						nearest_cactus += "%s@%.0f " % [
							"FLY" if o.kind == Obstacle.Kind.FLYING_COW else "CAC",
							o.position.x]
				print("    active hazards: %s" % nearest_cactus)
				break
		var score := int(main.world.score)
		var cow_on: bool = main.world.cow_active()
		totals.append(score)
		print("  run %d: score=%4d  time=%4.1fs  cow_active=%s  state=%s"
			% [trial, score, elapsed, cow_on, main.state])
		# Restart for the next trial
		if not main.player.is_alive():
			main._apply_state(main.State.GAME_OVER)
			await get_tree().process_frame
	var sum := 0
	for t in totals:
		sum += int(t)
	print("  average score %.0f over %d runs" % [float(sum) / totals.size(), totals.size()])
	print("  (the recorded human run scored 1055 in ~17.6 s and died to a CACTUS)")
	get_tree().quit(0)

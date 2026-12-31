extends Node
## Does a flying cow approach a reachable, duckable height?
##
## The flying cow's vertical position comes from `Obstacle.setup(clearance)` where
## clearance is clamped to (duck + 8 .. stand - 6). This probe reports the real
## geometry of a spawned cow versus the player's standing and ducking hitboxes,
## and whether ducking at a realistic reaction time saves the horse.

var main: Node = null


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	await _run()


func _wait_running() -> void:
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1


func _run() -> void:
	var player = main.player
	var world = main.world

	main.start_run()
	await _wait_running()
	await get_tree().physics_frame
	player.revive()
	await get_tree().physics_frame

	var lane: float = player.ground_y
	var stand_box: Rect2 = player.hitbox()
	print("player: lane y=%.1f  standing box=%s" % [lane, stand_box])

	Input.action_press("crouch")
	for i in 4:
		await get_tree().physics_frame
	var duck_box: Rect2 = player.hitbox()
	print("        ducking  box=%s" % duck_box)
	Input.action_release("crouch")
	for i in 3:
		await get_tree().physics_frame

	# Spawn several flying cows and report each one's geometry.
	print("--- flying cow geometry (5 samples) ---")
	var lowest_gap := 99999.0
	for i in 5:
		world._spawn(Obstacle.Kind.FLYING_COW)
		await get_tree().physics_frame
		var latest: Obstacle = null
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o != null and o.is_active() and o.kind == Obstacle.Kind.FLYING_COW:
				latest = o
		if latest == null:
			print("  sample %d: none" % i)
			continue
		var hb: Rect2 = latest.hitbox()
		# gap between the lane and the cow's underside
		var under: float = lane - hb.end.y
		var top: float = lane - hb.position.y
		lowest_gap = minf(lowest_gap, under)
		print("  sample %d: box=%s  underside %.1f px above lane, top %.1f px"
			% [i, hb, under, top])
		world.recycle(latest)
		await get_tree().physics_frame

	# A standing horse's head is `stand` above the lane; a ducking horse's is `duck`.
	print("standing head %.1f px above lane, ducking head %.1f px"
		% [PlayerHorse.STAND_HEIGHT, PlayerHorse.CROUCH_HEIGHT])
	print("=> a duck works only if the cow's underside is above %.1f px"
		% PlayerHorse.CROUCH_HEIGHT)
	print("=> a stand is hit only if the cow's underside is below %.1f px"
		% PlayerHorse.STAND_HEIGHT)
	if lowest_gap >= PlayerHorse.CROUCH_HEIGHT:
		print("OK: lowest cow underside (%.1f) clears the ducking head (%.1f)"
			% [lowest_gap, PlayerHorse.CROUCH_HEIGHT])
	else:
		print("PROBLEM: a cow spawns too low to duck under (%.1f < %.1f)"
			% [lowest_gap, PlayerHorse.CROUCH_HEIGHT])

	# Now the real test: can ducking actually save the player from a cow that
	# would otherwise hit? Drive the cow in at world speed and duck in time.
	print("--- duck saves the player (3 trials) ---")
	var saved := 0
	for trial in 3:
		main._apply_state(main.State.TITLE)
		await get_tree().process_frame
		main.start_run()
		await _wait_running()
		await get_tree().physics_frame
		player.revive()
		Input.action_release("crouch")
		await get_tree().physics_frame
		world._spawn(Obstacle.Kind.FLYING_COW)
		await get_tree().physics_frame
		var cow: Obstacle = null
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o != null and o.is_active() and o.kind == Obstacle.Kind.FLYING_COW:
				cow = o
		if cow == null:
			print("  trial %d: no cow" % trial)
			continue
		cow.world_speed = world.speed
		# Duck when the cow is 250 px away (a human-scale reaction distance).
		var guard := 0
		while cow.position.x > player.position.x + 250.0 and guard < 600:
			await get_tree().physics_frame
			guard += 1
		Input.action_press("crouch")
		while cow.position.x > -100.0 and guard < 1200:
			await get_tree().physics_frame
			guard += 1
		Input.action_release("crouch")
		await get_tree().physics_frame
		if player.is_alive():
			saved += 1
		print("  trial %d: alive=%s (ducked at %.0f px out, cow world_speed=%.0f)"
			% [trial, player.is_alive(), 250.0, cow.world_speed])
	print("saved %d/3" % saved)

	get_tree().quit(0)

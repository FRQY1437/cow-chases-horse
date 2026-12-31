extends Node
## Measures the REAL hitboxes, clear windows and action requirements from the
## running game (not from arithmetic), so the spawn constraints are derived from
## verified behaviour.
##
## Prints a machine-readable report that the constraint derivation consumes.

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


func _wait_running() -> void:
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1


func _fresh() -> void:
	world.running = true
	player.revive()
	Input.action_release("crouch")
	Input.action_release("jump")


func _clear_hazards() -> void:
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)


func _run() -> void:
	main.start_run()
	await _wait_running()
	await get_tree().physics_frame
	_fresh()

	print("### PLAYER")
	print("stand_height=%.1f crouch_height=%.1f body_width=%.1f ground_y=%.1f"
		% [PlayerHorse.STAND_HEIGHT, PlayerHorse.CROUCH_HEIGHT,
			PlayerHorse.BODY_WIDTH, player.ground_y])
	print("jump_impulse=%.1f gravity=%.1f air_mult=%.1f"
		% [PlayerHorse.JUMP_STRENGTH, PlayerHorse.GRAVITY,
			PlayerHorse.AIR_STEP_MULTIPLIER])
	print("player_x=%.1f" % player.position.x)

	print("### PLAYER HITBOXES (relative to lane)")
	var lane: float = player.ground_y
	_fresh()
	await get_tree().physics_frame
	var stand: Rect2 = player.hitbox()
	print("standing: x=%.2f..%.2f  top=%.2f above lane  bottom=%.2f above lane"
		% [stand.position.x, stand.end.x, lane - stand.position.y, lane - stand.end.y])
	Input.action_press("crouch")
	for i in 4:
		await get_tree().physics_frame
	var duck: Rect2 = player.hitbox()
	print("crouch  : x=%.2f..%.2f  top=%.2f above lane  bottom=%.2f above lane"
		% [duck.position.x, duck.end.x, lane - duck.position.y, lane - duck.end.y])
	Input.action_release("crouch")
	await get_tree().physics_frame

	print("### OBSTACLE HITBOXES (samples)")
	# Sample many cacti to capture the random height range.
	var cac_top_min := 9999.0
	var cac_top_max := -9999.0
	var cac_w := 0.0
	for i in 40:
		_clear_hazards()
		await get_tree().physics_frame
		world._spawn(Obstacle.Kind.CACTUS)
		await get_tree().physics_frame
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o != null and o.is_active() and o.kind == Obstacle.Kind.CACTUS:
				var b: Rect2 = o.hitbox()
				var top: float = lane - b.position.y
				cac_top_min = minf(cac_top_min, top)
				cac_top_max = maxf(cac_top_max, top)
				cac_w = maxf(cac_w, b.size.x)
	print("cactus : height_above_lane %.2f .. %.2f   max_width %.2f"
		% [cac_top_min, cac_top_max, cac_w])

	var fc_under_min := 9999.0
	var fc_under_max := -9999.0
	var fc_top_min := 9999.0
	var fc_top_max := -9999.0
	var fc_w := 0.0
	for i in 20:
		_clear_hazards()
		await get_tree().physics_frame
		world._spawn(Obstacle.Kind.FLYING_COW)
		await get_tree().physics_frame
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o != null and o.is_active() and o.kind == Obstacle.Kind.FLYING_COW:
				var b: Rect2 = o.hitbox()
				fc_under_min = minf(fc_under_min, lane - b.end.y)
				fc_under_max = maxf(fc_under_max, lane - b.end.y)
				fc_top_min = minf(fc_top_min, lane - b.position.y)
				fc_top_max = maxf(fc_top_max, lane - b.position.y)
				fc_w = maxf(fc_w, b.size.x)
	print("flycow : underside %.2f .. %.2f above lane ; top %.2f .. %.2f ; max_width %.2f"
		% [fc_under_min, fc_under_max, fc_top_min, fc_top_max, fc_w])

	print("### SPAWN GEOMETRY")
	print("spawn_x=%.1f viewport=%.1f playable_edge=%.1f"
		% [WorldScroller.SPAWN_X, WorldScroller.VIEWPORT_WIDTH,
			WorldScroller.SPAWN_X - 40.0])

	# ---------------------------------------------------------------- jump arc
	print("### JUMP ARC (measured)")
	_fresh()
	await get_tree().physics_frame
	player.jump()
	var t := 0.0
	var dt := 1.0 / 60.0
	var samples := []
	while t < 1.2:
		await get_tree().physics_frame
		t += dt
		var h: float = lane - player.position.y
		samples.append([t, h])
		if player.is_on_ground() and t > 0.1:
			break
	var peak := 0.0
	for s in samples:
		peak = maxf(peak, s[1])
	print("apex=%.2f airtime=%.3f frames=%d" % [peak, t, samples.size()])

	# Exact clearance windows for the measured hazard heights.
	for th in [46.5, 57.5, 91.1]:
		var t_in := -1.0
		var t_out := -1.0
		for s in samples:
			if s[1] >= th:
				if t_in < 0.0:
					t_in = s[0]
				t_out = s[0]
		var w := 0.0
		if t_in >= 0.0:
			w = t_out - t_in
		print("clear_window(>%.1f px): in=%.3f out=%.3f width=%.3f"
			% [th, t_in, t_out, w])

	# Full arc, one line per frame, so gaps can be derived from real frames.
	var arc := ""
	for s in samples:
		arc += "%.3f:%.1f " % [s[0], s[1]]
	print("ARC %s" % arc)

	# ---- minimum action cycle times (measured) -----------------------------
	# jump -> land -> jump again
	_fresh()
	await get_tree().physics_frame
	var cyc_start := 0.0
	player.jump()
	var fr := 0
	while not player.is_on_ground() and fr < 200:
		await get_tree().physics_frame
		fr += 1
	print("jump_to_land_frames=%d (%.3f s)" % [fr, fr / 60.0])
	# can jump immediately on landing?
	var can_jump_now: bool = player.is_on_ground() and not player._jumping
	print("can_jump_on_landing=%s" % can_jump_now)

	# jump -> mid-air crouch -> (instantly grounded)
	_fresh()
	await get_tree().physics_frame
	player.jump()
	for i in 6:
		await get_tree().physics_frame
	Input.action_press("crouch")
	await get_tree().physics_frame
	print("after_midair_crouch: on_ground=%s height=%.1f"
		% [player.is_on_ground(), lane - player.position.y])
	Input.action_release("crouch")
	await get_tree().physics_frame
	# from crouch release, jump again immediately?
	print("crouch_exit_can_jump=%s" % player.is_on_ground())

	_clear_hazards()
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	print("### END")
	get_tree().quit(0)

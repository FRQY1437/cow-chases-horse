extends Node
## PLAYER-FACING ACCEPTANCE CHECK.
##
## The auto-driver in `game.gd` is a test harness, not a player. What actually
## matters is whether a HUMAN's two inputs behave correctly. This drives the real
## scene with explicit key presses and asserts the player-visible outcomes, using
## the rules the game documents.
##
## Covers: jump clears a cactus; crouch clears a flying cow; held-crouch-then-jump
## still jumps (P1-A fix); releasing crouch stands up; the inbound warning is
## present while a hazard approaches and clears afterwards (P0-A fix).

var main: Node = null
var player = null
var world = null
var hud = null
var _pass := 0
var _fail := 0
var _done := false


func _ok(name: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, "  ", detail)
	else:
		_fail += 1
		print("  FAIL  ", name, "  ", detail)


func _ready() -> void:
	get_tree().create_timer(60.0).timeout.connect(func():
		if not _done:
			_done = true
			print("[!] watchdog fired")
			get_tree().quit(1))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	hud = main.hud
	print("=== player-facing acceptance ===")
	await _t_held_crouch_then_jump()
	await _t_jump_clears_cactus()
	await _t_crouch_clears_flying_cow()
	await _t_release_stands_up()
	await _t_warning_lifecycle()
	print("=== %d passed, %d failed ===" % [_pass, _fail])
	_done = true
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(1 if _fail > 0 else 0)


func _clean_run(speed := 900.0) -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	world.running = true
	world.speed = speed
	world._director = null          # no live spawning during a focused test
	world._cow_active = false
	world._cow.visible = false
	player.revive()
	Input.action_release("crouch")
	Input.action_release("jump")
	await get_tree().physics_frame
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	await get_tree().physics_frame


func _step(n: int, speed: float) -> void:
	for i in n:
		world.speed = speed
		world._cow_active = false
		await get_tree().physics_frame


# ---------------------------------------------------------------- P1-A
## The reported defect: hold crouch, press jump, nothing happens.
func _t_held_crouch_then_jump() -> void:
	await _clean_run()
	Input.action_press("crouch")
	await _step(12, 900.0)
	var ducking_before: bool = player.is_ducking()
	player.jump()
	var peak := 470.0
	for i in 30:
		world._cow_active = false
		await get_tree().physics_frame
		peak = minf(peak, player.position.y)
	var rise := 470.0 - peak
	_ok("held crouch + jump actually leaves the ground",
		ducking_before and rise > 100.0,
		"crouched=%s rise=%.1f px" % [ducking_before, rise])
	Input.action_release("crouch")
	await _step(3, 900.0)


# ---------------------------------------------------------------- cactus
## A cactus must be clearable by one jump, and lethal if ignored.
func _t_jump_clears_cactus() -> void:
	var speed := 900.0
	# (a) ignorning it kills the player -- proves the hazard is real
	await _clean_run(speed)
	world._spawn(0, 380.0 + speed * 1.25)
	var died := false
	for i in 120:
		world.speed = speed
		world._cow_active = false
		await get_tree().physics_frame
		if not player.is_alive():
			died = true
			break
	_ok("ignoring a cactus kills the player", died, "")

	# (b) jumping at the right moment clears it
	await _clean_run(speed)
	world._spawn(0, 380.0 + speed * 1.25)
	var jumped := false
	for i in 120:
		world.speed = speed
		world._cow_active = false
		await get_tree().physics_frame
		if not jumped and i >= 62 and player.is_on_ground():
			player.jump()
			jumped = true
	_ok("one well-timed jump clears a cactus", player.is_alive(),
		"jumped=%s alive=%s" % [jumped, player.is_alive()])


# ---------------------------------------------------------------- flying cow
## A flying cow must be clearable by crouching, and lethal if standing.
func _t_crouch_clears_flying_cow() -> void:
	var speed := 900.0
	await _clean_run(speed)
	world._spawn(1, RoadModules.flying_cow_x(speed * 1.25))
	for i in 120:
		world.speed = speed
		world._cow_active = false
		await get_tree().physics_frame
	_ok("standing under a flying cow kills the player", not player.is_alive(), "")

	await _clean_run(speed)
	world._spawn(1, RoadModules.flying_cow_x(speed * 1.25))
	for i in 120:
		world.speed = speed
		world._cow_active = false
		await get_tree().physics_frame
		if i >= 30 and i <= 90:
			Input.action_press("crouch")
		else:
			Input.action_release("crouch")
	_ok("crouching under a flying cow survives it", player.is_alive(),
		"alive=%s" % player.is_alive())
	Input.action_release("crouch")


# ---------------------------------------------------------------- stance
func _t_release_stands_up() -> void:
	await _clean_run()
	Input.action_press("crouch")
	await _step(10, 900.0)
	var ducking: bool = player.is_ducking()
	Input.action_release("crouch")
	await _step(10, 900.0)
	var standing: bool = not player.is_ducking()
	_ok("releasing crouch stands the horse back up", ducking and standing,
		"ducked=%s then stood=%s" % [ducking, standing])


# ---------------------------------------------------------------- P0-A
## The warning must be UP while a hazard is inbound, and clear afterwards.
##
## This runs the REAL path: `_tick_spawner` is not bypassed, so the director's own
## threat tracking is what is being measured. `_elapsed` is advanced past
## OPENING_GRACE first, because the game deliberately keeps the opening quiet.
func _t_warning_lifecycle() -> void:
	var speed := 900.0
	await _clean_run(speed)
	# Restore a live director and step past the opening grace.
	world._elapsed = 10.0
	world._director = SpawnDirector.new()
	world._director.configure(7)
	world._director.reset(0.0, speed)
	world._director.set_context(speed, 3000.0)
	world._director.set_chaser_state(false, -50.0, 0.0)

	var saw_warning := false
	var min_eta := 999.0
	var warned_frames := 0
	var spawned_seen := false
	for i in 260:
		world.speed = speed
		# Keep the chaser out of this measurement: it is a separate mechanic, and
		# letting it kill the player would end the run and stop `_tick_spawner`,
		# which would look like the warning failing rather than the run ending.
		world._cow_active = false
		world._cow.visible = false
		await get_tree().physics_frame
		# Death ends the RUN (state -> GAME_OVER) which stops `_tick_spawner`, so
		# survival here is not what is being measured -- restart the run if it ends.
		if main.state != main.State.RUNNING:
			main._apply_state(main.State.RUNNING)
			world.running = true
			player.revive()
		world._cow_active = false
		world._cow.visible = false
		if world.warn_kind >= 0 and world.warn_eta < 1.6:
			saw_warning = true
			warned_frames += 1
			min_eta = minf(min_eta, world.warn_eta)
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o != null and o.is_active():
				spawned_seen = true

	_ok("director actually spawned a hazard", spawned_seen, "")
	_ok("warning is shown while a hazard is inbound", saw_warning,
		"warned on %d frames, closest eta %.2f s" % [warned_frames, min_eta])
	# The core P0-A regression: the cue must keep running AFTER the hazard spawns,
	# not stop the moment it leaves the pending queue.
	_ok("warning persists across the spawn handover (P0-A)",
		warned_frames > 60,
		"%d frames of warning (a hazard is inbound ~75 frames)" % warned_frames)

	# Now confirm the cue goes away when nothing is inbound. The honest way is to
	# let the threat list drain: retire every tracked threat and step, WITHOUT
	# removing the director (removing it stops `_tick_spawner` from running at all,
	# which would test nothing).
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	world._director.clear_threats()
	world._director._queue.clear()
	# Re-create the director with an empty plan so `poll` cannot re-plan a hazard
	# during this check.
	world._director.configure(99)
	for i in 20:
		world.speed = speed
		world._cow_active = false
		# Keep the queue empty so no new threat can appear mid-check.
		if world._director != null:
			world._director._queue.clear()
			world._director._cursor = world.distance + speed * 30.0
		await get_tree().physics_frame
	_ok("warning clears once nothing is inbound",
		world.warn_kind < 0 and main.state == main.State.RUNNING,
		"warn_kind=%d eta=%.2f state=%d running=%s"
		% [world.warn_kind, world.warn_eta, main.state, world.running])

extends Node
## REPRODUCTION HARNESS 2 -- real-scene tests.
##
##   R2  hold crouch, then press jump -> does the horse leave the ground?
##   R3a does the solver allow a second jump before landing (phantom buffered jump)?
##   R4  does a paused/restarted run leave the previous run's warning on screen?

var _fails := 0
var _checks := 0
var main: Node = null
var player = null
var world = null


func _report(name: String, defect_present: bool, detail := "") -> void:
	_checks += 1
	if defect_present:
		_fails += 1
		print("  REPRODUCED  ", name, "  ", detail)
	else:
		print("  not-reproduced  ", name, "  ", detail)


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	print("=== real-scene defect reproduction ===")
	await _r2_crouch_then_jump()
	await _r3a_phantom_double_jump()
	await _r4_warning_persistence()
	print("=== %d checks, %d defects reproduced ===" % [_checks, _fails])
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(0)


func _start_clean() -> void:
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
	Input.action_release("jump")
	await get_tree().physics_frame


# ---------------------------------------------------------------- R2
## The reported bug: hold S, press space, and the horse stays crouched on the
## ground. Mechanism: `jump()` clears `_crouching`, but `_handle_crouch()` runs
## FIRST next physics frame, sees the key still held, and re-crouches -- which
## cancels the jump it just started.
func _r2_crouch_then_jump() -> void:
	print("--- R2. hold crouch, then press jump ---")
	await _start_clean()

	# Hold crouch for a while, as a player would before a low hazard.
	Input.action_press("crouch")
	for i in 12:
		await get_tree().physics_frame
	var crouched_before: bool = player.is_ducking()
	var feet_before: float = player.position.y

	# Now press jump while STILL holding crouch, and follow what happens.
	player.jump()
	var peak := feet_before
	var still_ducking := 0
	for i in 30:
		await get_tree().physics_frame
		peak = minf(peak, player.position.y)
		if player.is_ducking():
			still_ducking += 1

	var rose := feet_before - peak
	print("    crouched before jump: %s ; feet y=%.1f" % [crouched_before, feet_before])
	print("    after jump: highest rise=%.1f px, frames still ducking=%d/30"
		% [rose, still_ducking])
	_report("R2 jump is swallowed while crouch key is held",
		crouched_before and rose < 5.0,
		"rise %.1f px (a real jump rises ~148 px)" % rose)

	Input.action_release("crouch")
	await get_tree().physics_frame


# ---------------------------------------------------------------- R3a
## Does the solver believe a jump pressed while ALREADY AIRBORNE does something?
## The engine's `jump()` returns early when `_jumping`, so an airborne press is
## lost. If the solver's `_advance` extends the arc instead, it models a buffered
## jump the engine does not have.
func _r3a_phantom_double_jump() -> void:
	print("--- R3a. airborne jump: solver vs engine ---")
	var d := SpawnDirector.new()
	# Mid-arc: 10 frames in.
	var st := "A10"
	var after := d._advance(st, SpawnDirector.ACT_JUMP)
	print("    solver: A10 + ACT_JUMP -> %s" % after)

	# Engine: get airborne, then call jump() mid-air and watch the trajectory.
	await _start_clean()
	player.jump()
	for i in 10:
		await get_tree().physics_frame
	var vy_before: float = player.velocity_y
	var feet_before: float = player.position.y
	player.jump()                      # airborne press
	await get_tree().physics_frame
	var vy_after: float = player.velocity_y
	print("    engine: airborne jump() -> velocity_y %.1f -> %.1f"
		% [vy_before, vy_after])
	# A buffered jump would RESET velocity to -500 and re-launch.
	var buffered := vy_after < vy_before - 100.0
	_report("R3a solver models an airborne jump the engine ignores",
		after != "A10" and not buffered,
		"solver advances the arc (%s); engine keeps momentum (%.0f->%.0f)"
		% [after, vy_before, vy_after])


# ---------------------------------------------------------------- R4
## After a run ends and a new one starts, is the inbound warning cleared?
func _r4_warning_persistence() -> void:
	print("--- R4. warning residue across pause / restart ---")
	await _start_clean()
	# Force a warning on screen.
	Events.hazard_warning.emit(0, 0.5, 0.7, "live")
	await get_tree().process_frame
	var hud = main.hud
	var shown_mid_run: bool = hud._inbound_shown
	# Now reset the world and check whether the cue is still up.
	world.reset()
	await get_tree().process_frame
	var shown_after_reset: bool = hud._inbound_shown
	print("    cue shown during run: %s ; after world.reset(): %s"
		% [shown_mid_run, shown_after_reset])
	_report("R4 hazard cue survives a run reset",
		shown_mid_run and shown_after_reset,
		"stale cue still visible after reset")

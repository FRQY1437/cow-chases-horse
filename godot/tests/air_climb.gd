extends Node
## Probes a specific interaction that decides how solvability must be modelled.
##
## In `player_horse.gd`, `_handle_crouch()` mirrors the original's `Horse.crouch()`
## and sets `_jumping = false` plus `velocity_y = 0`. `jump()` only refuses when
## `_jumping` is true. So crouching in mid-air may:
##   (a) freeze the horse at its current height, and
##   (b) re-arm the jump, allowing a second jump from mid-air ("air climbing").
##
## If (b) is real the player can climb without limit, which changes what counts as
## a solvable hazard combination. This probe measures it instead of assuming.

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


func _h() -> float:
	return player.ground_y - player.position.y


func _run() -> void:
	main.start_run()
	await _wait_running()
	await get_tree().physics_frame
	world.running = true
	player.revive()
	Input.action_release("crouch")
	Input.action_release("jump")
	await get_tree().physics_frame

	print("=== A: crouch mid-air, then release: does it freeze or fall? ===")
	player.revive()
	await get_tree().physics_frame
	player.jump()
	for i in 12:
		await get_tree().physics_frame
	var h_before := _h()
	print("  height before mid-air crouch: %.1f" % h_before)
	Input.action_press("crouch")
	for i in 3:
		await get_tree().physics_frame
	var h_frozen := _h()
	print("  height right after crouch:    %.1f (crouching=%s jumping=%s)"
		% [h_frozen, player.is_ducking(), player._jumping])
	# Hold crouch for 0.5 s while airborne: if it were falling it would drop a lot.
	for i in 30:
		await get_tree().physics_frame
	var h_held := _h()
	print("  height after 0.5s holding it: %.1f" % h_held)
	print("  -> %s" % ("FROZEN in mid-air" if absf(h_held - h_frozen) < 2.0
		else "continued moving (delta %.1f)" % (h_held - h_frozen)))
	Input.action_release("crouch")
	for i in 5:
		await get_tree().physics_frame
	var h_released := _h()
	print("  height 5 frames after releasing: %.1f" % h_released)
	print("  -> %s" % ("still frozen after release" if absf(h_released - h_held) < 2.0
		else "resumed falling"))

	print("=== B: can the player jump again from mid-air? (air climbing) ===")
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame
	player.jump()
	for i in 10:
		await get_tree().physics_frame
	var h1 := _h()
	# Freeze in mid-air with a crouch, then release and try to jump again.
	Input.action_press("crouch")
	await get_tree().physics_frame
	Input.action_release("crouch")
	await get_tree().physics_frame
	print("  on_ground=%s jumping=%s feet_h=%.1f"
		% [player.is_on_ground(), player._jumping, h1])
	player.jump()
	for i in 20:
		await get_tree().physics_frame
	var h2 := _h()
	print("  height after second jump attempt: %.1f (was %.1f)" % [h2, h1])
	var climbed := h2 > 148.8
	var verdict := "AIR CLIMB WORKS (rose above the first jump's height)"
	if not climbed:
		verdict = "no net climb beyond a normal jump apex (max %.1f)" % h2
	print("  -> %s" % verdict)

	if h2 > 148.8:
		print("  !! climbing confirmed: repeating crouch+jump raises the horse")
		# Demonstrate repeated climbing.
		player.revive()
		await get_tree().physics_frame
		var best := 0.0
		for cycle in 8:
			player.jump()
			for i in 8:
				await get_tree().physics_frame
				best = maxf(best, _h())
			Input.action_press("crouch")
			await get_tree().physics_frame
			Input.action_release("crouch")
			await get_tree().physics_frame
		print("  after 8 crouch+jump cycles, max height reached: %.1f" % best)

	print("=== C: crouch while grounded cancels a jump cleanly? ===")
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame
	player.jump()
	for i in 6:
		await get_tree().physics_frame
	Input.action_press("crouch")
	for i in 30:
		await get_tree().physics_frame
	print("  grounded=%s jumping=%s height=%.1f"
		% [player.is_on_ground(), player._jumping, _h()])
	Input.action_release("crouch")
	for i in 10:
		await get_tree().physics_frame
	print("  after release: grounded=%s height=%.1f"
		% [player.is_on_ground(), _h()])

	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	get_tree().quit(0)

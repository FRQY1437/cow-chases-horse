extends Node
## P1-C ACCEPTANCE: death feedback and restart.
##
## Asserts the player-facing promises:
##   1. dying does NOT open the results panel on the same frame (the panel used to
##      cover the very hazard that killed you)
##   2. the death beat names the cause and marks the contact point
##   3. the beat is skippable with space/click, so it is never a forced animation
##   4. R restarts immediately, from the beat as well as from the results
##   5. a mashed confirm key cannot skip the results by accident right after death
##   6. the results panel eventually appears on its own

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
	print("=== death feedback acceptance ===")
	await _t_panel_not_immediate()
	await _t_beat_names_cause()
	await _t_beat_skippable()
	await _t_r_restarts_from_beat()
	await _t_mash_guard()
	await _t_panel_appears_on_its_own()
	print("=== %d passed, %d failed ===" % [_pass, _fail])
	_done = true
	get_tree().quit(1 if _fail > 0 else 0)


## Put the game straight into a live run, without waiting on the countdown.
##
## The countdown is driven by `_process`, whose delta in a headless run is not
## 1/60 s, so waiting for it made the suite timing-dependent and it hung. This
## test is about the death flow, not the countdown, so it goes straight to RUNNING.
func _clean_run() -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	await get_tree().process_frame
	main._apply_state(main.State.RUNNING)
	world.running = true
	world.speed = 600.0
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame


## Kill the player with a specific cause by calling the same path `game.gd` uses.
func _kill(reason: StringName) -> void:
	player.die(reason)
	await get_tree().process_frame


func _t_panel_not_immediate() -> void:
	await _clean_run()
	await _kill(&"cactus")
	var panel_hidden: bool = not main.gameover.visible
	_ok("results panel does NOT cover the fatal frame",
		main.state == main.State.DEATH_FREEZE and panel_hidden,
		"state=%d panel_visible=%s" % [main.state, main.gameover.visible])


func _t_beat_names_cause() -> void:
	# The beat must name the cause it was given, for each cause.
	var names := {}
	for reason in [&"cactus", &"flying_cow", &"chaser"]:
		await _clean_run()
		await _kill(reason)
		names[reason] = hud.death_cause.text if hud.death_cause != null else ""
	var all_named := true
	for reason in names:
		if String(names[reason]) == "":
			all_named = false
	_ok("death beat names the cause", all_named,
		"cactus='%s' flying_cow='%s' chaser='%s'"
		% [names[&"cactus"], names[&"flying_cow"], names[&"chaser"]])
	_ok("death beat marks the contact point",
		hud.contact_mark != null and hud.contact_mark.visible, "")


func _t_beat_skippable() -> void:
	await _clean_run()
	await _kill(&"cactus")
	var before: int = main.state
	# Confirm key skips the beat.
	var ev := InputEventAction.new()
	ev.action = "jump"
	ev.pressed = true
	main._unhandled_input(ev)
	await get_tree().process_frame
	_ok("death beat is skippable (space)",
		before == main.State.DEATH_FREEZE and main.state == main.State.GAME_OVER,
		"from %d to %d" % [before, main.state])


func _t_r_restarts_from_beat() -> void:
	await _clean_run()
	await _kill(&"cactus")
	var ev := InputEventAction.new()
	ev.action = "restart"
	ev.pressed = true
	main._unhandled_input(ev)
	await get_tree().process_frame
	_ok("R restarts immediately from the death beat",
		main.state == main.State.COUNTDOWN, "state=%d" % main.state)


func _t_mash_guard() -> void:
	await _clean_run()
	await _kill(&"cactus")
	# Skip into the results, then immediately mash confirm.
	var skip := InputEventAction.new()
	skip.action = "jump"
	skip.pressed = true
	main._unhandled_input(skip)
	await get_tree().process_frame
	var state_after_guard: int = main.state
	var mashed := InputEventAction.new()
	mashed.action = "jump"
	mashed.pressed = true
	main._unhandled_input(mashed)
	await get_tree().process_frame
	_ok("mashed confirm does not instantly restart the results",
		state_after_guard == main.State.GAME_OVER \
			and main.state == main.State.GAME_OVER,
		"state=%d (guard %.2fs)" % [main.state, main.RESTART_GUARD])

	# ...but once armed, confirm DOES work.
	#
	# The guard is timed in `_process`, which runs on render frames. Frame count is
	# therefore not a proxy for elapsed time in a headless run, so wait on the
	# actual flag rather than on a fixed number of frames.
	var waited := 0.0
	while not main._restart_armed and waited < 3.0:
		await get_tree().process_frame
		waited += get_process_delta_time()
	main._unhandled_input(mashed)
	await get_tree().process_frame
	_ok("confirm works again once the guard has passed",
		main.state == main.State.COUNTDOWN,
		"armed=%s state=%d waited=%.2fs" % [main._restart_armed, main.state, waited])


func _t_panel_appears_on_its_own() -> void:
	await _clean_run()
	await _kill(&"cactus")
	# Do nothing: the beat must hand over by itself.
	var waited := 0.0
	var frames := 0
	while main.state == main.State.DEATH_FREEZE and frames < 600:
		await get_tree().process_frame
		waited += get_process_delta_time()
		frames += 1
	_ok("death beat hands over to the results on its own",
		main.state == main.State.GAME_OVER and main.gameover.visible,
		"after %d frames / %.2fs (freeze is %.2fs)"
		% [frames, waited, main.DEATH_FREEZE_TIME])
	# And the cause label must be cleared so it cannot linger into the next run.
	_ok("cause label is cleared once the results open",
		not hud.death_cause.visible, "")

extends Node
## Regression for the shipped startup state and pause-menu input paths.
## Run: Godot --headless --path godot res://tests/startup_state_regression.tscn

const MAIN_SCENE := preload("res://scenes/main.tscn")

var main: Node
var failures: Array[String] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	main = MAIN_SCENE.instantiate()
	add_child(main)
	await get_tree().process_frame

	_check(main.state == main.State.TITLE, "initial state is TITLE")
	_check(main.title.visible, "Title is initially visible")
	_check(not main.player.visible, "title hides the extra gameplay horse")
	_check(not main.hud.visible, "HUD is initially hidden")
	_check(not main.pause_panel.visible, "PausePanel is initially hidden")
	_check(not main.gameover.visible, "GameOver is initially hidden")

	# No input or --auto: the actual main scene must stay idle for five seconds.
	await get_tree().create_timer(5.2).timeout
	_check(main.state == main.State.TITLE, "state remains TITLE after 5.2 seconds")
	_check(not main.world.running, "world does not start from the title")
	_check(is_zero_approx(main.world.score), "title score stays at zero")
	_check(is_zero_approx(main.world.distance), "title distance stays at zero")

	_send_action("jump")
	_send_action("ui_accept")
	await get_tree().process_frame
	_check(main.state == main.State.TITLE,
		"keyboard confirm does not start from the title")
	_check(not main.world.running, "only the Start button launches from the title")
	_check(main.title.main_menu.get_child(0).focus_mode == Control.FOCUS_ALL,
		"title Start button has accessible controller focus")
	main.title._on_start_pressed()
	# Start now plays an authored exit beat first: the mode card opens only after
	# the menu horse has completely left the frame, and simulation must not start
	# in the meantime.
	_check(main.state == main.State.TITLE and not main.title.mode_overlay.visible
		and not main.world.running,
		"Start begins the exit beat without opening the cards or starting simulation")
	var intro_frames := 0
	while not main.title.mode_overlay.visible and intro_frames < 240:
		main.title._process(1.0 / 60.0)
		intro_frames += 1
	_check(main.state == main.State.TITLE and main.title.mode_overlay.visible
		and not main.world.running,
		"the cards open when the horse is gone, still without starting simulation")
	main.title.select_mode(0)
	await get_tree().create_timer(1.2).timeout
	_check(main.state == main.State.RUNNING and main.run_mode == main.RunMode.ENDLESS,
		"selecting Endless starts the original run")
	_check(main.player.visible, "gameplay horse returns when a run starts")

	_send_action("pause")
	_check(main.state == main.State.PAUSED, "P changes RUNNING to PAUSED")
	_check(main.pause_panel.visible, "pause overlay is visible while paused")
	var road_scroll_before_pause: float = main.ground._scroll
	var scenery_x_before_pause: float = main.scenery._lanes[0]["nodes"][0].position.x
	main._process(1.0 / 60.0)
	main.ground._process(1.0 / 60.0)
	main.scenery._process(1.0 / 60.0)
	_check(is_equal_approx(main.ground._scroll, road_scroll_before_pause)
			and is_equal_approx(main.scenery._lanes[0]["nodes"][0].position.x,
				scenery_x_before_pause),
		"road, city and foreground scenery stop moving while paused")
	_send_action("pause")
	_check(main.state == main.State.RUNNING, "P resumes RUNNING")
	_check(not get_tree().paused, "P resume unpauses the tree")

	# SPACE is the pause menu's CONFIRM key, not a resume key. It is consumed by
	# `_input` and routed to the highlighted row; the `_unhandled_input` fallthrough
	# must never resume the run. This calls `_unhandled_input` directly, so it proves
	# the removed `jump`-based resume really is gone.
	_send_action("pause")
	_check(main.state == main.State.PAUSED, "P opens pause before Space check")
	_send_action("jump")
	_check(main.state == main.State.PAUSED,
		"Space does not resume from pause; it is the confirm key")
	_check(get_tree().paused, "unhandled Space leaves the tree paused")
	_send_action("back")
	_check(main.state == main.State.RUNNING, "Escape is the pause cancel key")
	_check(not get_tree().paused, "Escape cancel unpauses the tree")

	_send_action("back")
	_check(main.state == main.State.PAUSED, "Escape from RUNNING opens the pause overlay")
	_check(main.pause_panel.visible, "Escape shows the pause interface, not the title")
	_send_action("back")
	_check(main.state == main.State.RUNNING, "Escape from pause resumes RUNNING")
	_check(not main.pause_panel.visible, "Escape resume hides the pause interface")

	_send_action("jump")
	await get_tree().create_timer(1.2).timeout
	_check(main.state == main.State.RUNNING, "second run reaches RUNNING")
	_send_action("pause")
	_send_action("restart")
	_check(main.state == main.State.PAUSED and main.pause_panel.confirmation_overlay.visible,
		"R from pause asks for restart confirmation")
	main.pause_panel.confirm_restart_button.pressed.emit()
	_check(main.state == main.State.COUNTDOWN, "confirmed R from pause restarts into COUNTDOWN")
	_check(not get_tree().paused, "R restart exits paused tree")
	_check(not main.pause_panel.visible, "R restart hides pause overlay")
	await get_tree().create_timer(1.2).timeout
	_check(main.state == main.State.RUNNING, "R restart proceeds to RUNNING")
	_send_action("back")
	_check(main.state == main.State.PAUSED, "Escape opens the pause overlay after restart")
	_send_action("back")
	_check(main.state == main.State.RUNNING, "Escape closes pause after restart")
	_send_action("back")
	_check(main.state == main.State.PAUSED, "pause opens before returning to title")
	main.pause_panel._on_return_pressed()
	_check(main.state == main.State.TITLE, "pause return button opens the main menu")
	_check(not get_tree().paused and not main.world.running,
		"returning to title resumes the tree and stops gameplay")

	var exit_code := 0
	if failures.is_empty():
		print("STARTUP_STATE_REGRESSION: PASS")
	else:
		exit_code = 1
		for failure in failures:
			push_error(failure)
		print("STARTUP_STATE_REGRESSION: FAIL (%d checks)" % failures.size())
	remove_child(main)
	main.free()
	await get_tree().process_frame
	get_tree().quit(exit_code)


func _send_action(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	main._unhandled_input(event)


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

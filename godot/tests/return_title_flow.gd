extends Node

const MAIN_SCENE := preload("res://scenes/main.tscn")
var main: Node
var failures: Array[String] = []
var checks := 0


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if condition else "FAIL", label])
	if not condition:
		failures.append(label)


func _tap(button: int) -> void:
	for pressed in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _check_title(label: String) -> void:
	var title = main.title
	_check(main.state == main.State.TITLE and title.visible and title.main_menu.visible,
		label + " opens the main menu")
	_check(not title.mode_overlay.visible and not title.challenge_difficulty_overlay.visible
		and not title.settings_overlay.visible and not main.pause_panel.visible
		and not main.gameover.visible, label + " leaves no menu overlay visible")
	_check(title.cow.position.x == title.COW_IDLE_X and title.horse.position.x == title.HORSE_IDLE_X,
		label + " restores the runners' initial positions")
	_check(not get_tree().paused and not main.world.running,
		label + " releases the pause and stops the old run")
	await get_tree().process_frame
	_check(title.start_button.has_focus(), label + " restores Start focus")


func _start_through_title() -> void:
	var title = main.title
	var stage: Control = title._chase_stage
	var previous_x: float = title.horse.position.x
	_tap(JOY_BUTTON_A)
	_check(title._intro == title.Intro.RUNNING and not title.mode_overlay.visible,
		"Start begins animation while keeping the mode card closed")
	for frame in 100:
		if title.mode_overlay.visible:
			break
		title._process(1.0 / 60.0)
	_check(title.mode_overlay.visible and title.horse.position.x > stage.size.x
		and title.horse.position.x > previous_x, "the mode card opens after the horse exits")


func _run() -> void:
	main = MAIN_SCENE.instantiate()
	add_child(main)
	main.set_physics_process(false)
	await get_tree().process_frame
	await _check_title("Startup")
	_start_through_title()
	_tap(JOY_BUTTON_B)
	await _check_title("Mode card Back")

	_tap(JOY_BUTTON_DPAD_DOWN)
	_tap(JOY_BUTTON_A)
	_check(main.title.settings_overlay.visible, "controller opens Settings")
	main.title.settings_back_button.pressed.emit()
	await _check_title("Settings Back button")

	_start_through_title()
	_tap(JOY_BUTTON_A)
	main._apply_state(main.State.RUNNING)
	_tap(JOY_BUTTON_START)
	_check(main.pause_panel.visible, "controller opens the pause panel")
	for i in 3:
		_tap(JOY_BUTTON_DPAD_DOWN)
	_check(main.pause_panel.return_button.has_focus(), "controller focuses Return to Main Menu")
	_tap(JOY_BUTTON_A)
	await _check_title("Pause Return button")

	main.choose_mode(main.RunMode.CHALLENGE)
	main._apply_state(main.State.RUNNING)
	_tap(JOY_BUTTON_START)
	for i in 2:
		_tap(JOY_BUTTON_DPAD_DOWN)
	_tap(JOY_BUTTON_A)
	_check(main.pause_panel.confirmation_overlay.visible, "controller opens Restart confirmation")
	_tap(JOY_BUTTON_DPAD_DOWN)
	_tap(JOY_BUTTON_A)
	_check(main.state == main.State.COUNTDOWN and not main.pause_panel.visible
		and not main.pause_panel.confirmation_overlay.visible and not get_tree().paused,
		"controller confirms Restart and closes both pause layers")
	_check(main.run_mode == main.RunMode.CHALLENGE, "Restart preserves the current mode")

	for direction in [JOY_BUTTON_B, JOY_BUTTON_A]:
		main._apply_state(main.State.RUNNING)
		main.player.die(&"cactus")
		main._finish_death_beat()
		main._over_started_at = Time.get_ticks_msec() / 1000.0 - main.RESTART_GUARD - 0.01
		main._process(0.0)
		await get_tree().process_frame
		if direction == JOY_BUTTON_A:
			_tap(JOY_BUTTON_DPAD_RIGHT)
			_tap(JOY_BUTTON_DPAD_RIGHT)
			_check(main.gameover.return_to_title_button.has_focus(), "results focus reaches Return")
		_tap(direction)
		await _check_title("Results Return")

	main.free()
	print("RETURN_TITLE_FLOW: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	get_tree().quit(0 if failures.is_empty() else 1)

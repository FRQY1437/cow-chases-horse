extends Node
## Raw joypad events through the real Viewport/autoload/context owner, never
## synthetic keyboard bindings. Only scene/timer setup is accelerated.
const DT := 1.0 / 60.0
var main: Node
var failures: Array[String] = []
var checks := 0
var jumps := 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok: failures.append(label)

func _button(button: int, pressed: bool, device: int = 0) -> void:
	var event := InputEventJoypadButton.new()
	event.device = device
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _tap(button: int) -> void:
	_button(button, true)
	_button(button, false)

func _axis(axis: int, value: float, device: int = 0) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = device
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _key(key: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _freeze_nodes() -> void:
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)


## Step the title's own menu-intro beat until the mode card opens. Main's `_process`
## is disabled in this suite, so the title has to be advanced explicitly.
##
## The camera pan runs FIRST: entering the title asks for it, and a Start pressed
## during the pan is deliberately ignored, so the pan has to be settled before the
## exit beat can be observed.
func _run_menu_intro(title: Node) -> void:
	var frames := 0
	while not title.mode_overlay.visible and frames < 300:
		title._process(1.0 / 60.0)
		frames += 1

func _neutral() -> void:
	for button in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_START,
			JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		_button(button, false)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	Input.action_release("crouch")

func _run_setup(mode: int = 0) -> void:
	_neutral()
	main.choose_mode(mode)
	main._apply_state(main.State.RUNNING)
	_freeze_nodes()

func _arm_results() -> void:
	main._over_started_at = Time.get_ticks_msec() / 1000.0 - main.RESTART_GUARD - 0.01
	main._process(0.0)

func _run() -> void:
	SaveData.persistence_path = "res://_verification/controller_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/controller_audio.cfg"
	SaveData.records_fallback_persistence_path = "res://_verification/controller_records.cfg"
	SaveData.audio_fallback_persistence_path = "res://_verification/controller_audio_fallback.cfg"
	SaveData.auto_pause_on_focus_loss = false
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	_freeze_nodes()
	Events.player_jumped.connect(func(): jumps += 1)
	var title = main.title
	_check(get_viewport().gui_get_focus_owner() == title.start_button, "title has default Start focus")
	_check(not PadInput.focus_visible(), "title startup does not show an always-on focus box")
	_axis(JOY_AXIS_LEFT_Y, -0.8)
	_check(PadInput.focus_visible(), "left stick up reveals the transient focus box")
	_check(get_viewport().gui_get_focus_owner() == title.start_button, "left stick up keeps Start at the top")
	_axis(JOY_AXIS_LEFT_Y, 0.8)
	_check(get_viewport().gui_get_focus_owner() == title.settings_button, "left stick down selects Settings")
	_axis(JOY_AXIS_LEFT_Y, -0.8)
	_check(get_viewport().gui_get_focus_owner() == title.start_button, "left stick up returns to Start")
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_tap(JOY_BUTTON_DPAD_DOWN)
	_check(get_viewport().gui_get_focus_owner() == title.settings_button, "D-pad navigates title")
	_tap(JOY_BUTTON_A)
	_check(title.settings_overlay.visible and main.state == main.State.TITLE, "A opens shared settings only")
	var slider: HSlider = title.master_volume_slider
	slider.grab_focus()
	var volume := slider.value
	_tap(JOY_BUTTON_DPAD_LEFT)
	_check(slider.value < volume, "settings slider supports controller adjustment")
	# Left stick must adjust the focused settings row, exactly like the D-pad, and
	# must never jump the highlight to a neighbouring row.
	var master: HSlider = title.master_volume_slider
	master.grab_focus()
	var stick_volume := master.value
	_axis(JOY_AXIS_LEFT_X, -0.9)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_check(master.value < stick_volume, "left stick left lowers the focused volume row")
	_check(get_viewport().gui_get_focus_owner() == master,
		"left stick left keeps the settings row focused instead of jumping rows")
	stick_volume = master.value
	_axis(JOY_AXIS_LEFT_X, 0.9)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_check(master.value > stick_volume, "left stick right raises the focused volume row")
	title.window_mode_option.grab_focus()
	title.window_mode_option.select(1)
	var mode_index := 1
	_tap(JOY_BUTTON_DPAD_LEFT)
	_check(title.window_mode_option.selected == 0,
		"D-pad left steps the focused dropdown to the previous entry")
	_tap(JOY_BUTTON_DPAD_RIGHT)
	_check(title.window_mode_option.selected == mode_index,
		"D-pad right steps the dropdown back")
	title.window_mode_option.select(1)
	_axis(JOY_AXIS_LEFT_X, -0.9)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_check(title.window_mode_option.selected == 0,
		"left stick left steps the focused dropdown to the previous entry")
	_check(get_viewport().gui_get_focus_owner() == title.window_mode_option,
		"left stick keeps the dropdown row focused")
	_axis(JOY_AXIS_LEFT_X, 0.9)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_check(title.window_mode_option.selected == mode_index,
		"left stick right steps the dropdown back")
	title.auto_pause_check.grab_focus()
	var auto_pause: bool = title.auto_pause_check.button_pressed
	_axis(JOY_AXIS_LEFT_X, 0.9)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_check(title.auto_pause_check.button_pressed != auto_pause,
		"left stick toggles the focused checkbox row")
	title.auto_pause_check.button_pressed = auto_pause
	title.window_mode_option.grab_focus()
	_tap(JOY_BUTTON_A)
	_check(title.window_mode_option.get_popup().visible, "A opens option popup")
	_tap(JOY_BUTTON_DPAD_DOWN)
	_tap(JOY_BUTTON_B)
	_check(not title.window_mode_option.get_popup().visible and title.settings_overlay.visible,
		"B closes only nested option popup")
	_tap(JOY_BUTTON_B)
	_check(not title.settings_overlay.visible and get_viewport().gui_get_focus_owner() == title.settings_button,
		"closing settings restores originating focus")
	_check(PadInput.focus_visible(), "recent controller navigation keeps the focus box visible")
	_check(PadInput.native_status() != "inactive" or OS.get_name() != "Windows"
		or not Input.get_connected_joypads().is_empty(),
		"Windows with no SDL joypad enables the native XInput fallback")
	# XInput reports stick up as a positive Y, Godot as negative: verify the fix.
	_check(PadInput.native_axis_from_state({"lx": 0, "ly": 26000}).y < 0.0,
		"native stick up maps to Godot's negative Y (selects the previous item)")
	_check(PadInput.native_axis_from_state({"lx": 0, "ly": -26000}).y > 0.0,
		"native stick down maps to Godot's positive Y (selects the next item)")
	_check(PadInput.native_axis_from_state({"lx": 26000, "ly": 0}).x > 0.0,
		"native stick right keeps the X sign")
	_check("X" in PadInput.hint("run") and PadInput.button_label("extra") in PadInput.hint("run"),
		"run prompt advertises X as a pause button")
	_check(PadInput._command_for_button(JOY_BUTTON_START) == &"menu",
		"Menu/Options maps to the menu command")
	_check(PadInput._layout == PadInput.LAYOUT_XBOX, "Xbox/PS layout is the default")
	_check(PadInput._command_for_button(JOY_BUTTON_A) == &"accept"
		and PadInput._command_for_button(JOY_BUTTON_B) == &"back"
		and PadInput._command_for_button(JOY_BUTTON_X) == &"extra",
		"Xbox layout: south accepts, east backs, west is X")
	_check(PadInput.button_label("accept") == "A" and PadInput.button_label("back") == "B",
		"Xbox layout prints A/B")
	# Nintendo pads swap the printed south/east pair, so the physical east button
	# is the one the player reads as A and must confirm, not return.
	_check(PadInput._detect_layout("nintendo switch pro controller", "") == PadInput.LAYOUT_NINTENDO,
		"Nintendo name detects the swapped layout")
	# SDL GUID bytes for this driver are little-endian: "7e05" is 0x057e Nintendo,
	# while "5e04" is 0x045e Microsoft and must NOT be treated as Nintendo.
	_check(PadInput._detect_layout("generic pad", "030000007e0500008e02000014010000") == PadInput.LAYOUT_NINTENDO,
		"Nintendo vendor GUID detects the swapped layout")
	_check(PadInput._detect_layout("generic pad", "030000005e0400008e02000014010000") == PadInput.LAYOUT_XBOX,
		"Microsoft vendor GUID keeps the Xbox layout")
	PadInput._layout = PadInput.LAYOUT_NINTENDO
	_check(PadInput._command_for_button(JOY_BUTTON_B) == &"accept"
		and PadInput._command_for_button(JOY_BUTTON_A) == &"back"
		and PadInput._command_for_button(JOY_BUTTON_Y) == &"extra",
		"Nintendo layout: east accepts, south backs, north is X")
	_check(PadInput.button_label("accept") == "A" and PadInput.button_label("back") == "B",
		"Nintendo layout still prints the letters on the pad")
	PadInput._layout = PadInput.LAYOUT_XBOX
	title.start_button.grab_focus()
	# Settle the opening camera pan BEFORE the confirm: a Start pressed during the
	# pan is deliberately ignored, so the tap below would otherwise do nothing.
	_tap(JOY_BUTTON_A)
	# A confirm on Start begins the authored exit beat; the mode card opens only
	# once the menu horse has cleared the frame, so the intro is stepped here.
	await _run_menu_intro(title)
	_check(title.mode_overlay.visible and get_viewport().gui_get_focus_owner() == title.endless_button,
		"A opens mode selection with default Endless focus")
	_tap(JOY_BUTTON_B)
	_check(not title.mode_overlay.visible and get_viewport().gui_get_focus_owner() == title.start_button,
		"B returns from mode card and restores Start focus")
	_tap(JOY_BUTTON_A)
	await _run_menu_intro(title)
	_axis(JOY_AXIS_LEFT_X, 0.75)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_check(get_viewport().gui_get_focus_owner() == title.challenge_button, "left stick navigates mode card")
	_button(JOY_BUTTON_A, true)
	_check(main.state == main.State.TITLE and title.challenge_difficulty_overlay.visible
		and get_viewport().gui_get_focus_owner() == title.casual_button,
		"A opens Challenge difficulty with default Casual focus")
	_button(JOY_BUTTON_A, false)
	_button(JOY_BUTTON_A, true)
	_check(main.state == main.State.COUNTDOWN and main.run_mode == main.RunMode.CHALLENGE
		and main.challenge_difficulty == main.ChallengeDifficulty.CASUAL and jumps == 0,
		"second A confirms Casual without a jump")
	main._apply_state(main.State.RUNNING)
	_freeze_nodes()
	_button(JOY_BUTTON_A, true)
	_check(jumps == 0, "held confirmation cannot penetrate countdown into jump")
	_button(JOY_BUTTON_A, false)
	_tap(JOY_BUTTON_A)
	_check(jumps == 1, "fresh A jumps once in gameplay")
	for frame in 60: main.player._physics_process(DT)
	_check(main.player.is_on_ground() and jumps == 1, "held jump neither repeats nor buffers")

	for mode in [0, 1]:
		_run_setup(mode)
		_button(JOY_BUTTON_B, true)
		main.player._physics_process(DT)
		_check(main.player.is_ducking() and main.state == main.State.RUNNING,
			"mode %d: B crouches without pause/back" % mode)
		_button(JOY_BUTTON_B, false)
		main.player._physics_process(DT)
		_button(JOY_BUTTON_DPAD_DOWN, true)
		main.player._physics_process(DT)
		_check(main.player.is_ducking() and main.state == main.State.RUNNING,
			"mode %d: D-pad down is crouch, not a menu" % mode)
		_button(JOY_BUTTON_DPAD_DOWN, false)
		main.player._physics_process(DT)
		# X/X?joins Menu/Options as a pause command in both modes.
		_tap(JOY_BUTTON_X)
		_check(main.state == main.State.PAUSED, "mode %d: X pauses the run" % mode)
		_run_setup(mode)
		_tap(JOY_BUTTON_START)
		_check(main.state == main.State.PAUSED, "mode %d: Menu/Options still pauses" % mode)
		_tap(JOY_BUTTON_START)
		_check(main.state == main.State.RUNNING, "mode %d: Menu/Options resumes again" % mode)
		# X opened the pause screen, so pressing X again closes it.
		_run_setup(mode)
		_tap(JOY_BUTTON_X)
		_check(main.state == main.State.PAUSED, "mode %d: X pause entry for toggle check" % mode)
		_tap(JOY_BUTTON_X)
		_check(main.state == main.State.RUNNING, "mode %d: pressing X again cancels the pause" % mode)
		_run_setup(mode)
		var original_x: float = main.player.position.x
		_axis(JOY_AXIS_LEFT_X, -1.0)
		main.player._physics_process(DT)
		_check(main.player.position.x == original_x, "mode %d: stick cannot move runner horizontally" % mode)
		_axis(JOY_AXIS_LEFT_X, 0.0)
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.54)
		main.player._physics_process(DT)
		_check(not main.player.is_ducking(), "LT does not press below threshold")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.55)
		main.player._physics_process(DT)
		_check(main.player.is_ducking(), "LT presses at 0.55")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.43)
		main.player._physics_process(DT)
		_check(main.player.is_ducking(), "LT stays held inside release hysteresis")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.35)
		main.player._physics_process(DT)
		_check(not main.player.is_ducking(), "LT releases at 0.35")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
		for frame in 100:
			_axis(JOY_AXIS_TRIGGER_LEFT, 0.8 if frame % 2 == 0 else 0.45)
			main.player._physics_process(DT)
		_check(not main.player.is_ducking() and main.player.crouch_time_left == 0.0,
			"LT jitter/hold cannot refill 1.5-second crouch")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
		main.player._physics_process(DT)
		_button(JOY_BUTTON_B, true)
		main.player._physics_process(DT)
		_tap(JOY_BUTTON_A)
		for frame in 6: main.player._physics_process(DT)
		_check(main.player.is_ascending() and not main.player.is_ducking(), "A retains priority over held B crouch")
		_button(JOY_BUTTON_B, false)
		main.player._physics_process(DT)
		_button(JOY_BUTTON_B, true)
		main.player._physics_process(DT)
		_check(main.player.is_ducking() and main.player.is_on_ground(), "fresh B retains existing midair ground snap")
		var time_left: float = main.player.crouch_time_left
		_tap(JOY_BUTTON_START)
		_check(main.state == main.State.PAUSED and get_tree().paused and main.player.crouch_time_left == time_left,
			"Menu pauses without consuming frozen crouch time")
		var jumps_before := jumps
		_button(JOY_BUTTON_A, true)
		_check(main.state == main.State.RUNNING and jumps == jumps_before, "A Resume does not also jump")
		_freeze_nodes()
		main.player._physics_process(DT)
		_check(not main.player.is_ducking(), "resume does not restore a held B crouch")
		_button(JOY_BUTTON_A, true)
		_check(jumps == jumps_before, "held Resume A remains quarantined")
		_button(JOY_BUTTON_A, false)
		_button(JOY_BUTTON_B, false)
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
		main.player._physics_process(DT)
		_tap(JOY_BUTTON_START)
		_tap(JOY_BUTTON_START)
		_freeze_nodes()
		main.player._physics_process(DT)
		_check(main.state == main.State.RUNNING and not main.player.is_ducking(), "Menu resume does not retain LT")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
		main.player._physics_process(DT)
		_check(main.player.is_ducking(), "LT works after real release/repress")
		_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
		main.player._physics_process(DT)
		_tap(JOY_BUTTON_START)
		main.pause_panel.settings_button.grab_focus()
		_tap(JOY_BUTTON_A)
		_check(main.title.is_pause_settings_open() and get_tree().paused, "pause settings never unpause gameplay")
		_tap(JOY_BUTTON_B)
		_check(main.pause_panel.visible and get_viewport().gui_get_focus_owner() == main.pause_panel.settings_button,
			"pause settings B restores pause Settings focus")
		main.pause_panel.restart_button.grab_focus()
		_tap(JOY_BUTTON_A)
		_check(main.pause_panel.confirmation_overlay.visible and main.state == main.State.PAUSED, "restart opens confirmation")
		_tap(JOY_BUTTON_B)
		_check(not main.pause_panel.confirmation_overlay.visible and main.state == main.State.PAUSED
			and get_viewport().gui_get_focus_owner() == main.pause_panel.restart_button, "B cancels restart and restores focus")
		_tap(JOY_BUTTON_A)
		_tap(JOY_BUTTON_START)
		_check(not main.pause_panel.confirmation_overlay.visible and main.state == main.State.PAUSED,
			"Menu cannot resume behind restart confirmation")
		_tap(JOY_BUTTON_A)
		_tap(JOY_BUTTON_DPAD_DOWN)
		var before_restart := jumps
		_button(JOY_BUTTON_A, true)
		_check(main.state == main.State.COUNTDOWN and int(main.run_mode) == mode
			and main.world.distance == 0.0 and jumps == before_restart,
			"confirmed restart resets current mode without A jump penetration")
		main._apply_state(main.State.RUNNING)
		_freeze_nodes()
		_button(JOY_BUTTON_A, true)
		_check(jumps == before_restart, "restart A remains blocked until release")
		_button(JOY_BUTTON_A, false)
		_tap(JOY_BUTTON_START)
		_button(JOY_BUTTON_B, true)
		_freeze_nodes()
		main.player._physics_process(DT)
		_check(main.state == main.State.RUNNING and not PadInput.crouch_pressed()
			and not main.player.is_ducking(), "pause B returns without gameplay crouch penetration")
		_button(JOY_BUTTON_B, false)

	_run_setup(1)
	_button(JOY_BUTTON_B, true)
	Input.action_press("crouch")
	_button(JOY_BUTTON_B, false)
	main.player._physics_process(DT)
	_check(main.player.is_ducking() and Input.is_action_pressed("crouch"), "releasing pad does not release keyboard hold")
	_axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
	Input.action_release("crouch")
	main.player._physics_process(DT)
	_check(main.player.is_ducking(), "releasing keyboard does not release LT")
	PadInput._on_connection_changed(0, false)
	_check(main.state == main.State.PAUSED and not PadInput.crouch_pressed(), "active controller disconnect clears holds and safely pauses")
	PadInput._on_connection_changed(0, true)
	_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	_tap(JOY_BUTTON_START)
	_freeze_nodes()
	main.player._physics_process(DT)
	_check(main.state == main.State.RUNNING and not main.player.is_ducking(), "reconnect/resume has no automatic crouch")
	_tap(JOY_BUTTON_A)
	_check(PadInput.is_gamepad() and "A" in main.hud.controls_hint.text, "controller updates gameplay prompts")
	_key(KEY_W, true)
	_key(KEY_W, false)
	_check(not PadInput.is_gamepad() and "空格" in main.hud.controls_hint.text, "keyboard switches prompts back without disabling pad")
	PadInput._on_connection_changed(0, false)
	_check(main.state == main.State.RUNNING, "disconnecting an idle pad does not pause keyboard play")
	_tap(JOY_BUTTON_X)
	_check(PadInput.is_gamepad() and not main.invincible_mode and not main.fake_cactus_cheat_mode,
		"gamepad input switches back without entering keyboard cheats")

	# The existing Boss owner has NO vertical control lock during presentation.
	# Assert joypad input cannot skip/change its clocks, not an invented phase gate.
	for action in ["intro_approach", "phase_roar", "phase_transition", "bump_stun", "rescue_launch"]:
		_run_setup(1)
		main.world.enter_boss_arena()
		main.boss.begin_intro()
		main.boss._set_action(action, 5.0)
		_tap(JOY_BUTTON_A)
		_tap(JOY_BUTTON_B)
		_check(main.state == main.State.RUNNING and main.boss.action == action and main.boss.action_left == 5.0,
			"Boss %s cannot be skipped/restarted by A/B" % action)
	_run_setup(1)
	main._challenge_damage(&"boss_feather")
	_tap(JOY_BUTTON_B)
	main._challenge_damage(&"boss_feather")
	_check(main.hearts == 2 and main.hurt_left == main.HURT_INVULNERABILITY,
		"input never bypasses 1.2-second hurt immunity or duplicates damage")

	for mode in [0, 1]:
		_run_setup(mode)
		_button(JOY_BUTTON_A, true)
		main.player.die(&"cactus")
		_tap(JOY_BUTTON_B)
		_tap(JOY_BUTTON_X)
		_button(JOY_BUTTON_A, false)
		_tap(JOY_BUTTON_A)
		_tap(JOY_BUTTON_START)
		# Both modes now present the horse's own death beat. A challenge loss no
		# longer diverts into the Nomi rescue, so there is nothing longer to skip
		# past and the same pad assertions apply to both.
		_check(main.state == main.State.DEATH_FREEZE,
			"mode %d: pad does not skip the death presentation" % mode)
		main._finish_death_beat()
		await get_tree().process_frame
		_check(main.state == main.State.GAME_OVER and main.gameover._result_buttons.visible,
			"mode %d: ordinary/challenge result has all actions" % mode)
		_button(JOY_BUTTON_A, true)
		_tap(JOY_BUTTON_B)
		_tap(JOY_BUTTON_X)
		# Navigation must be gated too, so a held stick cannot walk the focus
		# during the short result guard.
		_axis(JOY_AXIS_LEFT_X, 0.9)
		_axis(JOY_AXIS_LEFT_X, 0.0)
		_tap(JOY_BUTTON_DPAD_RIGHT)
		_check(get_viewport().gui_get_focus_owner() != main.gameover.mode_button,
			"mode %d: result guard gates stick/D-pad navigation" % mode)
		_check(main.state == main.State.GAME_OVER, "result guard gates A/B/X and focused Retry")
		_arm_results()
		# The result buttons sit side by side, so the stick must walk between them.
		main.gameover.retry_button.grab_focus()
		_check(get_viewport().gui_get_focus_owner() == main.gameover.retry_button,
			"mode %d: results can focus Retry once armed" % mode)
		_axis(JOY_AXIS_LEFT_X, 0.9)
		_axis(JOY_AXIS_LEFT_X, 0.0)
		_check(get_viewport().gui_get_focus_owner() == main.gameover.mode_button,
			"mode %d: left stick right moves the result focus sideways" % mode)
		_axis(JOY_AXIS_LEFT_X, 0.9)
		_axis(JOY_AXIS_LEFT_X, 0.0)
		_check(get_viewport().gui_get_focus_owner() == main.gameover.return_to_title_button,
			"mode %d: left stick right reaches the title button" % mode)
		_axis(JOY_AXIS_LEFT_X, -0.9)
		_axis(JOY_AXIS_LEFT_X, 0.0)
		_check(get_viewport().gui_get_focus_owner() == main.gameover.mode_button,
			"mode %d: left stick left walks the result focus back" % mode)
		_tap(JOY_BUTTON_DPAD_LEFT)
		_check(get_viewport().gui_get_focus_owner() == main.gameover.retry_button,
			"mode %d: D-pad left moves the result focus sideways too" % mode)
		main.gameover.retry_button.grab_focus()
		_button(JOY_BUTTON_A, true)
		_check(main.state == main.State.GAME_OVER, "guard expiry never replays held A")
		_button(JOY_BUTTON_A, false)
		_button(JOY_BUTTON_A, true)
		_check(main.state == main.State.COUNTDOWN and int(main.run_mode) == mode and main.player.is_on_ground(),
			"A retries current mode without jump")
		_button(JOY_BUTTON_A, false)
		_freeze_nodes()
		main._open_results()
		_arm_results()
		_tap(JOY_BUTTON_X)
		_check(main.state == main.State.TITLE and main.title.mode_overlay.visible, "X returns directly to mode selection")
		main.choose_mode(mode)
		_freeze_nodes()
		main._open_results()
		_arm_results()
		_tap(JOY_BUTTON_B)
		_check(main.state == main.State.TITLE and not main.title.mode_overlay.visible, "B result returns to clean title")

	_neutral()
	main.choose_mode(0)
	_freeze_nodes()
	_tap(JOY_BUTTON_START)
	_tap(JOY_BUTTON_A)
	_check(main.state == main.State.COUNTDOWN and not main.player._controls_enabled,
		"paused countdown resumes countdown rather than live gameplay")
	main._apply_state(main.State.ASCENSION)
	var before_ascension := jumps
	_tap(JOY_BUTTON_A)
	_tap(JOY_BUTTON_B)
	_tap(JOY_BUTTON_X)
	_tap(JOY_BUTTON_START)
	_check(main.state == main.State.ASCENSION and jumps == before_ascension,
		"controller cannot skip ascension, jump, or start another run")
	main._apply_state(main.State.TITLE)
	PadInput._ps_labels = true # Label-only fixture, not a hardware recognition claim.
	PadInput.prompts_changed.emit()
	_check("×" in PadInput.hint("run") and "L2" in PadInput.hint("run")
		and "□" in PadInput.hint("run") and "Options" in PadInput.hint("run")
		and "□" in PadInput.hint("results"), "PlayStation prompt family exposes all required glyphs")
	PadInput._ps_labels = false
	PadInput.prompts_changed.emit()

	# Planet raw input and exit modal ownership, with deterministic physics.
	_neutral()
	main.free()
	main = null
	var planet = load("res://scenes/fake_cactus_planet.tscn").instantiate()
	# Keep this test node alive when the actual planet current_scene is replaced.
	get_tree().root.add_child(planet)
	get_tree().current_scene = planet
	await get_tree().process_frame
	planet.set_physics_process(false)
	var x_before: float = planet._horse_x
	_axis(JOY_AXIS_LEFT_X, 1.0)
	planet._physics_process(DT)
	_check(planet._horse_x > x_before, "planet left stick moves horse")
	_tap(JOY_BUTTON_B)
	var modal_x: float = planet._horse_x
	_tap(JOY_BUTTON_A) # Default cancel, never a jump.
	planet._physics_process(DT)
	_check(not planet._exit_overlay.visible and planet._horse_x == modal_x and planet._on_ground,
		"planet cancel consumes A and quarantines held movement")
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_axis(JOY_AXIS_LEFT_X, 1.0)
	planet._physics_process(DT)
	_check(planet._horse_x > modal_x, "planet movement requires neutral then fresh tilt after modal")
	_axis(JOY_AXIS_LEFT_X, 0.0)
	_tap(JOY_BUTTON_A)
	planet._physics_process(DT)
	_check(not planet._on_ground, "planet fresh A jumps")
	planet._horse_x = planet.CACTUS_X
	planet._horse_feet_y = planet._surface_y(planet._horse_x)
	planet._on_ground = true
	_tap(JOY_BUTTON_X)
	_check(planet._interaction_count == 1, "planet X interacts with existing NPC")
	_tap(JOY_BUTTON_B)
	var before: int = planet._interaction_count
	_tap(JOY_BUTTON_X)
	_check(planet._exit_overlay.visible and planet._interaction_count == before, "exit confirmation blocks world interaction")
	_tap(JOY_BUTTON_B)
	_check(not planet._exit_overlay.visible, "planet B cancels exit")
	_axis(JOY_AXIS_LEFT_X, 0.8)
	_axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
	_tap(JOY_BUTTON_B)
	_tap(JOY_BUTTON_DPAD_UP)
	_button(JOY_BUTTON_A, true)
	for frame in 4: await get_tree().process_frame
	main = get_tree().current_scene
	_check(main != null and main.has_method("start_run") and main.state == main.State.TITLE,
		"planet exit A really switches SceneTree back to runway title")
	if main != null and main.has_method("start_run"):
		_freeze_nodes()
		# The replacement title opens with its camera pan. Settle it FIRST: a Start
		# pressed during the pan is deliberately ignored, so leaving the pan running
		# would make the checks below fail for the wrong reason.
		_button(JOY_BUTTON_A, true)
		_check(main.state == main.State.TITLE and not main.player._jumping and not PadInput.crouch_pressed(),
			"scene replacement quarantines held A/LT without starting or crouching")
		_button(JOY_BUTTON_A, false)
		_tap(JOY_BUTTON_A)
		# The replacement scene's Start also plays the exit beat now.
		await _run_menu_intro(main.title)
		_axis(JOY_AXIS_LEFT_X, 0.8)
		_check(main.title.mode_overlay.visible
			and get_viewport().gui_get_focus_owner() == main.title.endless_button,
			"held planet stick cannot move focus through a new scene")
		_axis(JOY_AXIS_LEFT_X, 0.0)
		_axis(JOY_AXIS_LEFT_X, 0.8)
		_check(get_viewport().gui_get_focus_owner() == main.title.challenge_button,
			"fresh neutral-to-tilt re-arms navigation in replacement scene")
		_neutral()
		get_tree().current_scene = null
		main.free()
		main = null
	_neutral()
	get_tree().paused = false
	# Stop Ogg playback before quitting; the engine's audio thread otherwise
	# reports active playback resources at very fast test teardown.
	Audio.stop_music()
	for sound in Audio._sfx: sound.stop()
	await get_tree().create_timer(0.06).timeout
	for failure in failures: push_error(failure)
	print("CONTROLLER_REGRESSION: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	get_tree().quit(0 if failures.is_empty() else 1)

extends SceneTree
## External exported-pack acceptance probe. All controller interaction is sent as
## physical joypad events through the active Viewport, never handler/signal calls.
## Run with --main-pack ACTUAL.pck --script ABSOLUTE_PATH -- --out-dir ABSOLUTE_DIR.

var main: Node
var title: Node
var save: Node
var checks := 0
var failures: Array[String] = []
var jumps := 0


func _initialize() -> void:
	call_deferred("_probe")


func _check(ok: bool, label: String) -> bool:
	checks += 1
	print("[CONTROLLER_MENU_PACK %s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)
	return ok


func _finish() -> void:
	print("CONTROLLER_MENU_PACK_CHECKS=%d FAILURES=%d" % [checks, failures.size()])
	print("CONTROLLER_MENU_PACK: %s" % ("PASS" if failures.is_empty() else "FAIL"))
	quit(0 if failures.is_empty() else 1)


func _methods(script: Script) -> Dictionary:
	var result: Dictionary = {}
	if script != null:
		for entry in script.get_script_method_list():
			result[entry.get("name", "")] = true
	return result


func _button(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = 0
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _tap(button: int) -> void:
	_button(button, true)
	_button(button, false)


func _run_menu_intro(title: Node) -> void:
	var frames := 0
	while not title.mode_overlay.visible and frames < 300:
		title._process(1.0 / 60.0)
		frames += 1


func _axis(axis: int, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = 0
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _focus_is(control: Control) -> bool:
	return root.gui_get_focus_owner() == control


func _freeze_simulation() -> void:
	# Keep the production _input path enabled. The normal render/process loop is
	# enabled again only to let the real countdown cross into RUNNING at the end.
	main.set_process(false)
	main.set_physics_process(false)
	main.get_node("World").set_physics_process(false)
	main.get_node("World/Player").set_physics_process(false)


func _out_dir() -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--out-dir" and i + 1 < args.size():
			return args[i + 1].simplify_path()
	return ""


func _probe() -> void:
	print("CONTROLLER_MENU_PACK_RUNTIME=%s" % OS.get_executable_path())
	print("CONTROLLER_MENU_PACK_PROJECT=%s" % ProjectSettings.globalize_path("res://"))
	var out_dir := _out_dir()
	if not _check(not out_dir.is_empty() and out_dir.is_absolute_path(),
			"--out-dir is an absolute writable output directory"):
		_finish()
		return
	var mkdir_error := DirAccess.make_dir_recursive_absolute(out_dir)
	if not _check(mkdir_error == OK, "output directory is available"):
		_finish()
		return

	# Missing controller support in an old pack must fail cleanly, before loading
	# a scene whose script may reference a missing autoload.
	var pad := root.get_node_or_null("PadInput")
	if not _check(pad != null, "mounted pack provides the PadInput autoload"):
		_finish()
		return
	for path in ["res://scripts/game.gd", "res://scripts/title_screen.gd",
			"res://scripts/ui_kit.gd", "res://scenes/main.tscn"]:
		if not _check(ResourceLoader.exists(path), "mounted pack resource: %s" % path):
			_finish()
			return
	var game_script: Script = load("res://scripts/game.gd")
	var title_script: Script = load("res://scripts/title_screen.gd")
	var ui_script: Script = load("res://scripts/ui_kit.gd")
	if not _check(_methods(game_script).has("_handle_pad")
			and _methods(title_script).has("handle_pad")
			and _methods(ui_script).has("pad_menu"), "mounted production controller/menu methods"):
		_finish()
		return
	var stamp: Script = load("res://scripts/build_stamp.gd")
	if stamp != null:
		print("CONTROLLER_MENU_PACK_BUILD_ID=%s" % stamp.get_script_constant_map().get("BUILD_ID", "missing"))

	save = root.get_node_or_null("SaveData")
	var events := root.get_node_or_null("Events")
	if not _check(save != null and events != null, "production persistence and event autoloads"):
		_finish()
		return
	# res:// is read-only in exported PCKs. Never write probe preferences or
	# records beside the player's executable or into their normal user:// files.
	save.set("persistence_path", out_dir.path_join("controller_menu_pack_save.cfg"))
	save.set("audio_persistence_path", out_dir.path_join("controller_menu_pack_audio.cfg"))
	save.set("records_fallback_persistence_path", out_dir.path_join("controller_menu_pack_records.cfg"))
	save.set("audio_fallback_persistence_path", out_dir.path_join("controller_menu_pack_audio_fallback.cfg"))
	save.set("auto_pause_on_focus_loss", false)
	# Only fixture setup uses SaveData directly. All tested changes below must
	# arrive via production UI callbacks after actual controller events.
	save.call("set_window_mode", false)
	save.call("set_resolution", 0)
	save.call("set_master_volume", 0.5)
	save.call("set_music_volume", 0.5)
	save.call("set_sfx_volume", 0.5)
	# Start from a known unmuted state so the speaker assertions below are absolute
	# rather than dependent on whatever this machine last wrote.
	save.call("set_output_muted", false)
	events.connect("player_jumped", func(): jumps += 1)

	var packed: PackedScene = load("res://scenes/main.tscn")
	if not _check(packed != null, "load packed production main scene"):
		_finish()
		return
	main = packed.instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame
	_freeze_simulation()
	title = main.get_node("Title")
	var start: Button = title.get("start_button")
	var settings: Button = title.get("settings_button")
	var settings_overlay: Control = title.get("settings_overlay")
	var mode_overlay: Control = title.get("mode_overlay")
	var endless: Button = title.get("endless_button")
	var master: HSlider = title.get("master_volume_slider")
	var music: HSlider = title.get("music_volume_slider")
	var sfx: HSlider = title.get("sfx_volume_slider")
	var display: OptionButton = title.get("window_mode_option")
	var resolution: OptionButton = title.get("resolution_option")
	var auto_pause: CheckBox = title.get("auto_pause_check")
	var mute: Button = title.get("master_mute_button")
	var music_mute: Button = title.get("music_mute_button")
	var sfx_mute: Button = title.get("sfx_mute_button")
	if not _check(start != null and settings != null and settings_overlay != null
			and mode_overlay != null and endless != null and master != null
			and music != null and sfx != null and display != null and resolution != null
			and auto_pause != null, "production menu controls are constructed"):
		_finish()
		return
	if not _check(mute != null and music_mute != null and sfx_mute != null,
			"every audio row constructs its own speaker button"):
		_finish()
		return
	var states: Dictionary = game_script.get_script_constant_map().get("State", {})
	var modes: Dictionary = game_script.get_script_constant_map().get("RunMode", {})
	_check(main.get("state") == states.get("TITLE", -1) and _focus_is(start),
		"title defaults to Start focus")
	_tap(JOY_BUTTON_DPAD_DOWN)
	_check(_focus_is(settings), "D-pad Down focuses Settings")
	_axis(JOY_AXIS_LEFT_Y, -0.8)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_check(_focus_is(start), "left stick Up focuses Start")
	_axis(JOY_AXIS_LEFT_Y, 0.8)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_check(_focus_is(settings), "left stick Down focuses Settings")
	_tap(JOY_BUTTON_A)
	_check(settings_overlay.visible and not mode_overlay.visible
		and main.get("state") == states.get("TITLE", -1)
		and _focus_is(master),
		"A opens Settings and focuses the master row's first control without starting a game")

	var sliders: Array[HSlider] = [master, music, sfx]
	var speakers: Array[Button] = [mute, music_mute, sfx_mute]
	var preference_names: Array[String] = ["master_volume", "music_volume", "sfx_volume"]
	var channel_names: Array[String] = ["master", "music", "sfx"]
	for i in sliders.size():
		var slider := sliders[i]
		_check(_focus_is(slider), "%s slider reached through controller navigation" % preference_names[i])
		var before := slider.value
		_tap(JOY_BUTTON_DPAD_LEFT)
		_check(is_equal_approx(slider.value, before - slider.step)
			and is_equal_approx(float(save.get(preference_names[i])), slider.value),
			"%s Left adjusts and persists through SaveData" % preference_names[i])
		_tap(JOY_BUTTON_DPAD_RIGHT)
		_check(is_equal_approx(slider.value, before)
			and is_equal_approx(float(save.get(preference_names[i])), slider.value),
			"%s Right restores and persists through SaveData" % preference_names[i])
		_tap(JOY_BUTTON_DPAD_DOWN)
		_check(_focus_is(speakers[i]),
			"D-pad reaches the %s speaker after its slider" % preference_names[i])
		var was_muted: bool = bool(save.call("channel_muted", channel_names[i]))
		_tap(JOY_BUTTON_A)
		_check(bool(save.call("channel_muted", channel_names[i])) != was_muted
			and bool(speakers[i].get("muted"))
				== bool(save.call("channel_muted", channel_names[i])),
			"A toggles the %s mute through the production callback" % preference_names[i])
		_tap(JOY_BUTTON_A)
		_check(bool(save.call("channel_muted", channel_names[i])) == was_muted,
			"a second A restores the %s mute state" % preference_names[i])
		_tap(JOY_BUTTON_DPAD_DOWN)
	# After the third row's slider the walk continues into the display rows.
	_check(_focus_is(display), "D-pad Down reaches display OptionButton")

	_tap(JOY_BUTTON_A)
	await process_frame
	var display_popup := display.get_popup()
	_check(display_popup.visible and display_popup.get_focused_item() == 1,
		"A opens display popup on the windowed item")
	_tap(JOY_BUTTON_DPAD_UP)
	_check(display_popup.visible and display_popup.get_focused_item() == 0,
		"actual popup joypad Up moves selection to fullscreen without applying it")
	_check(save.get("fullscreen") == false, "navigating popup does not change display mode")
	_tap(JOY_BUTTON_DPAD_DOWN)
	_check(display_popup.get_focused_item() == 1, "actual popup joypad Down moves selection to windowed")
	# Accept only item 1. Never select fullscreen or change monitor output modes.
	if display_popup.get_focused_item() == 1:
		_tap(JOY_BUTTON_A)
	else:
		_tap(JOY_BUTTON_B)
	_check(not display_popup.visible and settings_overlay.visible and _focus_is(display)
		and display.selected == 1 and save.get("fullscreen") == false,
		"A selects windowed, hides child popup, and restores OptionButton focus")
	await process_frame

	_tap(JOY_BUTTON_DPAD_DOWN)
	_check(_focus_is(resolution), "controller reaches resolution OptionButton")
	_tap(JOY_BUTTON_A)
	await process_frame
	var resolution_popup := resolution.get_popup()
	_check(resolution_popup.visible and resolution_popup.get_focused_item() == 0,
		"A opens resolution popup on the existing 800x600 item")
	_tap(JOY_BUTTON_DPAD_DOWN)
	_check(resolution_popup.get_focused_item() == 1 and save.get("resolution_index") == 0,
		"resolution popup Down moves highlight without applying another size")
	_tap(JOY_BUTTON_B)
	_check(not resolution_popup.visible and settings_overlay.visible and _focus_is(resolution)
		and resolution.selected == 0 and save.get("resolution_index") == 0,
		"B closes only the child resolution popup and restores resolution focus")
	await process_frame
	_tap(JOY_BUTTON_A)
	await process_frame
	_tap(JOY_BUTTON_DPAD_DOWN)
	_tap(JOY_BUTTON_DPAD_UP)
	_check(resolution_popup.visible and resolution_popup.get_focused_item() == 0,
		"resolution popup Up returns highlight to existing 800x600")
	if resolution_popup.get_focused_item() == 0:
		_tap(JOY_BUTTON_A)
	else:
		_tap(JOY_BUTTON_B)
	_check(not resolution_popup.visible and _focus_is(resolution) and resolution.selected == 0
		and save.get("resolution_index") == 0 and save.get("fullscreen") == false,
		"A selects existing 800x600, hides popup, and restores focus")
	await process_frame

	_tap(JOY_BUTTON_DPAD_DOWN)
	_check(_focus_is(auto_pause), "controller reaches auto-pause CheckBox")
	var was_checked := auto_pause.button_pressed
	_tap(JOY_BUTTON_A)
	_check(auto_pause.button_pressed != was_checked
		and save.get("auto_pause_on_focus_loss") == auto_pause.button_pressed,
		"A toggles CheckBox and persists through existing SaveData callback")
	var persisted := ConfigFile.new()
	var persistence_error := persisted.load(String(save.get("persistence_path")))
	_check(persistence_error == OK
		and persisted.get_value("gameplay", "auto_pause_on_focus_loss", was_checked) == auto_pause.button_pressed
		and persisted.get_value("display", "fullscreen", true) == false
		and persisted.get_value("display", "resolution_index", -1) == 0,
		"settings were actually written to the supplied output directory")
	_tap(JOY_BUTTON_B)
	_check(not settings_overlay.visible and _focus_is(settings)
		and main.get("state") == states.get("TITLE", -1),
		"B closes Settings and restores its originating Settings focus")
	_tap(JOY_BUTTON_DPAD_UP)
	_check(_focus_is(start), "actual D-pad Up focuses Start from Settings")
	# Returning from Settings starts the runner entrance; await its real tween
	# before sending Start through the production controller input path.
	_tap(JOY_BUTTON_A)
	# The production Start button plays an authored exit beat; the mode card opens
	# only after the menu cast has cleared the frame.
	await _run_menu_intro(title)
	_check(mode_overlay.visible and not settings_overlay.visible and _focus_is(endless),
		"A activates Start and opens mode menu with default Endless focus")
	_tap(JOY_BUTTON_B)
	_check(not mode_overlay.visible and _focus_is(start), "B closes mode menu and restores Start focus")
	_tap(JOY_BUTTON_A)
	await _run_menu_intro(title)
	_check(mode_overlay.visible and _focus_is(endless), "A reopens mode menu on Endless")
	_button(JOY_BUTTON_A, true)
	_check(main.get("state") == states.get("COUNTDOWN", -1)
		and main.get("run_mode") == modes.get("ENDLESS", -1) and not mode_overlay.visible and jumps == 0,
		"held A selects Endless into COUNTDOWN without a jump")
	_freeze_simulation() # The production state transition re-enables player physics.
	for i in 4:
		_button(JOY_BUTTON_A, true)
	_check(main.get("state") == states.get("COUNTDOWN", -1) and jumps == 0,
		"duplicate held confirmation presses cannot jump during COUNTDOWN")

	# Cross the real wall-clock countdown with the press still held. No direct
	# state transition, no player.jump(), no synthetic action_press or keyboard.
	main.set_process(true)
	var deadline := Time.get_ticks_msec() + 3000
	while main.get("state") == states.get("COUNTDOWN", -1) and Time.get_ticks_msec() < deadline:
		await process_frame
	_freeze_simulation()
	_button(JOY_BUTTON_A, true)
	var player := main.get_node("World/Player")
	_check(main.get("state") == states.get("RUNNING", -1) and jumps == 0
		and is_zero_approx(float(player.get("velocity_y"))) and player.call("is_on_ground") == true,
		"held confirmation survives real countdown into RUNNING without jump penetration")
	_button(JOY_BUTTON_A, false)
	_check(jumps == 0, "releasing the held confirmation does not create a buffered jump")
	main.free()
	main = null
	_finish()

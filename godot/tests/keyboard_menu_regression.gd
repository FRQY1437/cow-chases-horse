extends Node
## Keyboard-only menu control: X move the highlight and SPACE confirms it, in the
## main menu, the mode/difficulty cards, the pause menu, the settings card and the
## accessibility submenu. ESC cancels the pause; SPACE never resumes it directly, it
## confirms whichever row is highlighted (X by default). Also covers the pause
## full-stop of music and wind.
##
## Run after import:
##   Godot --headless --path godot res://tests/keyboard_menu_regression.tscn
##
## These are REAL key events through `Input.parse_input_event`, not direct calls to
## the handlers, because the bug this guards against was an event being swallowed
## before any handler could see it: a handler-level test would have passed while the
## actual menus stayed dead to the keyboard.

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0

var main: Node
var _passed := 0
var _failed := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("  PASS  ", label, "  ", detail)
	else:
		_failed += 1
		printerr("  FAIL  %s  %s" % [label, detail])


func _key(code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _focus() -> Control:
	return get_viewport().gui_get_focus_owner()


func _focus_name() -> String:
	var focused := _focus()
	return "<none>" if focused == null else String(focused.name)


func _run() -> void:
	SaveData.persistence_path = "res://_verification/keyboard_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/keyboard_test_audio.cfg"
	SaveData.records_fallback_persistence_path = ""
	SaveData.audio_fallback_persistence_path = ""
	SaveData.accessibility_persistence_path = "res://_verification/keyboard_test_a11y.cfg"
	SaveData.accessibility_fallback_persistence_path = ""
	SaveData.auto_pause_on_focus_loss = false
	main = load(MAIN_SCENE).instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	await _test_cheat_does_not_eat_keys()
	await _test_title_menu()
	await _test_mode_and_difficulty_cards()
	await _test_pause_menu()
	await _test_settings_card()
	await _test_a11y_menu()
	await _test_pause_is_silent()
	await _test_wind_survives_pause_then_stop()
	await _test_pause_hint_stays_one_line()

	print("=== Keyboard menu: %d passed, %d failed ===" % [_passed, _failed])
	if _failed == 0:
		print("KEYBOARD_MENU_REGRESSION: PASS")
	else:
		printerr("KEYBOARD_MENU_REGRESSION: %d failed" % _failed)
	get_tree().quit(1 if _failed > 0 else 0)


## The regression that started all of this: the XBA invincibility cheat used to
## swallow every arrow key in EVERY state, and then every key after that, so the
## menus never received the presses and no focus wiring could help.
func _test_cheat_does_not_eat_keys() -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main._cheat_progress = 0
	var arrow := InputEventKey.new()
	arrow.keycode = KEY_DOWN
	arrow.physical_keycode = KEY_DOWN
	arrow.pressed = true
	_check("the invincibility cheat ignores arrows outside gameplay",
		not main._track_invincibility_cheat(arrow),
		"progress=%d" % main._cheat_progress)
	_check("a menu-state arrow never arms the cheat", main._cheat_progress == 0)

	# Archery: with the sequence half-typed, an unrelated key must be left alone.
	main._apply_state(main.State.RUNNING)
	main._cheat_progress = 0
	for key in [KEY_UP, KEY_DOWN]:
		var step := InputEventKey.new()
		step.keycode = key
		step.physical_keycode = key
		step.pressed = true
		main._track_invincibility_cheat(step)
	var space := InputEventKey.new()
	space.keycode = KEY_SPACE
	space.physical_keycode = KEY_SPACE
	space.pressed = true
	_check("a half-typed cheat no longer swallows an unrelated key",
		not main._track_invincibility_cheat(space))
	_check("the abandoned sequence is reset", main._cheat_progress == 0)

	# The cheat itself must still work end to end during gameplay.
	main.invincible_mode = false
	main._cheat_progress = 0
	for key in main.INVINCIBILITY_CHEAT_KEYS:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.pressed = true
		main._track_invincibility_cheat(event)
	_check("the invincibility code still toggles during a run", main.invincible_mode)
	main.invincible_mode = false
	main.world.set_invincible_mode(false)
	main._cheat_progress = 0


func _test_title_menu() -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.title._focus_start()
	await get_tree().process_frame
	var first := _focus_name()
	_key(KEY_DOWN)
	await get_tree().process_frame
	var second := _focus_name()
	_key(KEY_DOWN)
	await get_tree().process_frame
	var third := _focus_name()
	_key(KEY_UP)
	await get_tree().process_frame
	var back_up := _focus_name()
	_check("DOWN walks the main menu", first != second and second != third,
		"%s -> %s -> %s" % [first, second, third])
	_check("UP walks back", back_up == second, "%s -> %s" % [third, back_up])

	main.title.start_button.grab_focus()
	await get_tree().process_frame
	# Entering the title starts the camera pan; settle it before pressing Start,
	# since a Start during the pan is deliberately ignored.
	_key(KEY_SPACE)
	await get_tree().process_frame
	# Start now owns an authored exit beat: the cards open only after the horse has
	# cleared the frame, so they are deliberately NOT up on this frame.
	_check("SPACE on X?starts the exit beat, not the cards immediately",
		not main.title.mode_overlay.visible)
	var intro_frames := 0
	while not main.title.mode_overlay.visible and intro_frames < 240:
		main.title._process(1.0 / 60.0)
		intro_frames += 1
	_check("SPACE on X?opens the mode cards once the horse is gone",
		main.title.mode_overlay.visible)


func _test_mode_and_difficulty_cards() -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.title.show_mode_selection()
	await get_tree().process_frame
	_check("mode cards are visible", main.title.mode_overlay.visible)
	_key(KEY_RIGHT)
	await get_tree().process_frame
	_check("RIGHT reaches the challenge card", _focus() == main.title.challenge_button,
		"focus=%s" % _focus_name())
	_key(KEY_SPACE)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("SPACE on X opens the difficulty cards",
		main.title.challenge_difficulty_overlay.visible)
	_key(KEY_LEFT)
	await get_tree().process_frame
	_check("LEFT reaches the casual card", _focus() == main.title.casual_button,
		"focus=%s" % _focus_name())
	_key(KEY_SPACE)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("SPACE on X starts that run",
		main.state == main.State.COUNTDOWN and main.challenge_difficulty == 0,
		"state=%d difficulty=%d" % [main.state, main.challenge_difficulty])


func _test_pause_menu() -> void:
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("pause opens on X", _focus() == main.pause_panel.resume_button,
		"focus=%s" % _focus_name())
	_key(KEY_DOWN)
	await get_tree().process_frame
	_check("DOWN reaches X", _focus() == main.pause_panel.settings_button,
		"focus=%s" % _focus_name())
	_key(KEY_SPACE)
	await get_tree().process_frame
	await get_tree().process_frame
	var opened: bool = main.title.is_pause_settings_open()
	_check("SPACE on X opens settings from the pause menu", opened)
	if opened:
		main.title._close_settings()
		await get_tree().process_frame
	# The default highlight is X, so a bare SPACE still resumes: SPACE confirms
	# the highlighted row, and the highlighted row is the resume button.
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	main.pause_panel.resume_button.grab_focus()
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check("SPACE on the default X still resumes",
		main.state == main.State.RUNNING)

	# X?and W are JUMP keys, not confirm keys. They must only move the highlight.
	# Regression: the confirm route used to test the whole `jump` action, which also
	# binds X?and W, so arrowing up onto X silently opened the settings card.
	for code in [KEY_UP, KEY_W]:
		main._apply_state(main.State.PAUSED)
		await get_tree().process_frame
		await get_tree().process_frame
		main.pause_panel.settings_button.grab_focus()
		_key(code)
		await get_tree().process_frame
		await get_tree().process_frame
		_check("confirm key %d does not activate X" % code,
			not main.title.is_pause_settings_open() and main.state == main.State.PAUSED,
			"focus=%s state=%d" % [_focus_name(), main.state])

	# ESC cancels the pause (the documented way out), and P keeps working.
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	_key(KEY_ESCAPE)
	await get_tree().process_frame
	_check("ESC cancels the pause", main.state == main.State.RUNNING)
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	_key(KEY_P)
	await get_tree().process_frame
	_check("P cancels the pause", main.state == main.State.RUNNING)

	# Regression: SPACE inside the OPEN pause-settings card used to fall through to a
	# `jump`-based resume and start the run behind the settings UI.
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	main.title.open_pause_settings()
	await get_tree().process_frame
	await get_tree().process_frame
	_key(KEY_SPACE)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("SPACE inside the open pause settings does not resume",
		main.state == main.State.PAUSED and main.title.is_pause_settings_open(),
		"state=%d settings=%s" % [main.state, str(main.title.is_pause_settings_open())])
	main.title.cancel_pause_settings()
	await get_tree().process_frame

	# The restart modal is a menu too: SPACE confirms whichever of X / X?	# is highlighted. Default focus is X, so SPACE there must cancel (not restart),
	# and moving to X?must let SPACE actually start the new run.
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	main.pause_panel.request_restart()
	await get_tree().process_frame
	_check("restart modal focuses X by default",
		_focus() == main.pause_panel.cancel_restart_button, "focus=%s" % _focus_name())
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check("SPACE on X cancels the restart modal",
		not main.pause_panel.confirmation_overlay.visible
			and main.state == main.State.PAUSED)
	main.pause_panel.request_restart()
	await get_tree().process_frame
	main.pause_panel.confirm_restart_button.grab_focus()
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check("SPACE on X?restarts the run",
		not main.pause_panel.confirmation_overlay.visible
			and main.state != main.State.PAUSED,
		"state=%d" % main.state)


func _test_settings_card() -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.title._open_settings()
	await get_tree().process_frame
	await get_tree().process_frame
	var rows: Array = main.title._settings_controls()
	var reached := 0
	rows[0].grab_focus()
	await get_tree().process_frame
	for index in rows.size():
		var focused := _focus()
		if focused == rows[index] and focused.visible:
			reached += 1
		_key(KEY_DOWN)
		await get_tree().process_frame
	_check("DOWN reaches every settings row", reached == rows.size(),
		"%d/%d" % [reached, rows.size()])

	var slider: HSlider = null
	var box: CheckBox = null
	for row in rows:
		if slider == null and row is HSlider:
			slider = row
		if box == null and row is CheckBox:
			box = row
	slider.grab_focus()
	await get_tree().process_frame
	var before := slider.value
	_key(KEY_RIGHT)
	await get_tree().process_frame
	_check("LEFT/RIGHT adjusts a focused slider", not is_equal_approx(before, slider.value),
		"%.3f -> %.3f" % [before, slider.value])
	box.grab_focus()
	await get_tree().process_frame
	var was: bool = box.button_pressed
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check("SPACE toggles a focused checkbox", was != box.button_pressed,
		"%s -> %s" % [was, box.button_pressed])
	main.title._close_settings()
	await get_tree().process_frame


func _test_a11y_menu() -> void:
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.title._open_settings()
	await get_tree().process_frame
	main.title.a11y_button.grab_focus()
	await get_tree().process_frame
	_key(KEY_SPACE)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("SPACE opens the accessibility submenu", main.title.a11y_menu_overlay.visible)
	var rows: Array = main.title._a11y_controls()
	rows[0].grab_focus()
	await get_tree().process_frame
	var first_focus := _focus_name()
	_key(KEY_DOWN)
	await get_tree().process_frame
	_check("DOWN moves inside the accessibility submenu", _focus() == rows[1],
		"%s -> %s" % [first_focus, _focus_name()])
	var box: CheckBox = null
	for row in rows:
		if row is CheckBox:
			box = row
			break
	box.grab_focus()
	await get_tree().process_frame
	var was: bool = box.button_pressed
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check("SPACE toggles an accessibility option", was != box.button_pressed,
		"%s -> %s" % [was, box.button_pressed])
	main.title._close_settings()
	await get_tree().process_frame


## The pause screen must leave NO audio playing: the music was previously only ducked
## to -22 dB, which is still clearly audible in a quiet room.
func _test_pause_is_silent() -> void:
	# The preceding navigation test enabled narration. This checks normal-mode
	# pause/resume; blind-mode music silence has its own production regression.
	SaveData.set_screen_reader_enabled(false)
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	_check("a running game has music playing",
		Audio._music.playing and not Audio._music.stream_paused)
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	_check("pause halts the music stream outright",
		Audio.is_menu_halted() and Audio._music.stream_paused,
		"halted=%s stream_paused=%s" % [Audio.is_menu_halted(), Audio._music.stream_paused])
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	_check("resume releases the halt and plays again",
		not Audio.is_menu_halted() and not Audio._music.stream_paused and Audio._music.playing)


## `AudioStreamPlayer.stream_paused` OUTLIVES `stop()`. The music path guards against
## that, but the approach wind originally did not, so this exact sequence stranded the
## flag: pause during the 1900 m stretch (wind halted) -> leave to the title or end the
## run while halted -> the NEXT run's wind played with the stream still paused, i.e.
## silent for the whole final 100 m, which is the very silence this feature removed.
func _test_wind_survives_pause_then_stop() -> void:
	Audio.stop_music()
	Audio.stop_wind()
	Audio.start_wind()
	_check("wind starts out audible",
		Audio._wind.playing and not Audio._wind.stream_paused)

	Audio.set_wind_paused(true)
	# NOTE: Godot reports `playing == false` for a stream that is paused, so the
	# meaningful assertion is the halt itself, not `playing`.
	_check("a pause halts the wind stream",
		Audio._wind.stream_paused) 

	# Exactly what returning to the title / ending a run does while the game is halted.
	Audio.stop_wind()
	Audio.start_wind()
	_check("wind is audible again after being stopped while paused",
		Audio._wind.playing and not Audio._wind.stream_paused,
		"playing=%s stream_paused=%s" % [Audio._wind.playing, Audio._wind.stream_paused])

	# ...and the same through the real game path, not just the Audio API.
	Audio.stop_wind()
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	main.world.distance = WorldScroller.CHALLENGE_QUIET_METERS \
		* WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	Audio.set_wind_paused(true)
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	_check("returning to the title clears the wind's pause flag",
		not Audio._wind.stream_paused)
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	main.world.distance = WorldScroller.CHALLENGE_QUIET_METERS \
		* WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check("the next run's 1900 m wind is genuinely audible",
		Audio.is_wind_playing() and not Audio._wind.stream_paused,
		"playing=%s stream_paused=%s" % [Audio.is_wind_playing(), Audio._wind.stream_paused])
	Audio.stop_wind()


## The pause hint label shares a VBox with the four buttons, so its rendered height
## moves every button. `_verification/verify_root_exe.py` clicks a HARDCODED
## (398, 448) to reach X? a two-line hint pushes the buttons down ~30 px and
## that click silently lands on X?instead. A longer hint was tried and did
## exactly that, so the one-line constraint is now pinned here rather than rediscovered.
func _test_pause_hint_stays_one_line() -> void:
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	main._apply_state(main.State.PAUSED)
	await get_tree().process_frame
	await get_tree().process_frame
	# Wait out play_open()'s 0.26 s scale tween before trusting any geometry.
	await get_tree().create_timer(0.5).timeout
	await get_tree().process_frame

	var label: Label = main.pause_panel.instructions
	var return_button: Control = main.pause_panel.return_button
	var single_line_h := 40.0
	var probe := Vector2(398.0, 448.0)

	# Check every locale, because the translations are not all the same width and a
	# locale that wraps would break the coordinate only in that language.
	for language in L10n.LOCALES:
		var previous: String = L10n.locale
		L10n.set_language(language, false)
		await get_tree().process_frame
		await get_tree().process_frame
		await get_tree().create_timer(0.2).timeout
		await get_tree().process_frame
		var height: float = label.get_global_rect().size.y
		_check("the pause hint stays on one line in %s" % language,
			height <= single_line_h,
			"height=%.1f text=%s" % [height, label.text])
		L10n.set_language(previous, false)
		await get_tree().process_frame
		await get_tree().process_frame

	main._apply_state(main.State.PAUSED)
	await get_tree().create_timer(0.5).timeout
	await get_tree().process_frame
	_check("the hardcoded pause click still lands on return-to-menu button",
		return_button.get_global_rect().has_point(probe),
		"X?y=%.1f..%.1f" % [
			return_button.get_global_rect().position.y,
			return_button.get_global_rect().end.y])
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
